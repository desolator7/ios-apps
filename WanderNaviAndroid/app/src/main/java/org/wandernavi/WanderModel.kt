package org.wandernavi

import android.app.Application
import android.net.*
import androidx.compose.runtime.*
import androidx.datastore.preferences.core.*
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.collectLatest
import org.json.*
import java.io.File

enum class Page { EXPLORE, SERVER, HELP, LAYERS, SEARCH, OFFLINE, ARCHIVE, PEOPLE, GROUPS, PLANNER, PHOTOS }
data class Camera(val target: Geo=Geo(51.2,10.4),val zoom: Double=5.0,val width: Double=360.0,val height: Double=480.0) {
    val world get() = 512.0 * Math.pow(2.0,zoom)
    val area: Area get() {
        val w=width*180/world
        val h=height/2/world
        return Area((target.lon-w).coerceAtLeast(-180.0),latitude(target.y()+h),
            (target.lon+w).coerceAtMost(180.0),latitude(target.y()-h))
    }
    fun fit(points: List<Geo>,limit: Double=15.0): Camera {
        if (points.isEmpty()) return this
        val ref=points.first().lon
        val left=points.minOf { Math.IEEEremainder(it.lon-ref,360.0) }
        val right=points.maxOf { Math.IEEEremainder(it.lon-ref,360.0) }
        val top=points.minOf { it.y() }
        val bottom=points.maxOf { it.y() }
        val scale=minOf((width-140).coerceAtLeast(80.0)/((right-left)/360).coerceAtLeast(1e-8),
            (height-104).coerceAtLeast(80.0)/(bottom-top).coerceAtLeast(1e-8))
        return copy(Geo(latitude((top+bottom)/2),Math.IEEEremainder(ref+(left+right)/2,360.0)),
            kotlin.math.log2(scale/512).coerceIn(1.0,limit))
    }
    private fun latitude(y: Double) = Math.toDegrees(kotlin.math.atan(kotlin.math.sinh(Math.PI*(1-2*y))))
}

class WanderModel(val app: Application): AccountModel(app) {
    val tracker=(app as WanderApp).tracker
    var groupIssue by mutableStateOf("")
    var direction by mutableStateOf<Double?>(null)
    var hit by mutableStateOf<Course.Hit?>(null)
    val navigation get()=tracker.navigation?.takeIf { it.scope==scope }
    val along get()=navigation?.along ?: 0.0
    val course get()=navigation?.course
    val offline=Offline(this)
    var page by mutableStateOf(Page.EXPLORE)
    var request=JSONObject()
    var selected by mutableStateOf<Item?>(null)
    var waypoint by mutableStateOf<WaypointMarker?>(null)
        private set
    var active: Item?
        get()=navigation?.item
        set(value) {tracker.activate(scope,value)}
    var changing by mutableStateOf<Item?>(null)
    var placesTab by mutableStateOf(false)
    var panel by mutableFloatStateOf(0f)
    var camera by mutableStateOf(Camera())
    var move by mutableStateOf<Camera?>(null)
    var following by mutableStateOf(false)
    var tours by mutableStateOf<List<Item>>(emptyList())
    var places by mutableStateOf<List<Item>>(emptyList())
    var photos by mutableStateOf(JSONObject())
    var option by mutableStateOf(Options())
    var loading by mutableStateOf(false)
    var positions by mutableStateOf<List<JSONObject>>(emptyList())
    var hint by mutableStateOf("")
    var preview by mutableStateOf<List<String>>(emptyList())
    var location by mutableStateOf<Geo?>(null)
    private var detailJob: Job?=null
    private val network=app.getSystemService(ConnectivityManager::class.java)
    private val callback=object: ConnectivityManager.NetworkCallback() {
        override fun onAvailable(n: Network) { viewModelScope.launch { if(!online) refresh() } }
        override fun onLost(n: Network) { viewModelScope.launch {
            online=false
            positions=emptyList()
            tracker.stopSharing()
        } }
    }
    private val pref get()=stringPreferencesKey("map-"+scope.digest())
    val shownTours get()=(if(!online) offline.packs.map { it.tour } else tours).filter { option.matches(it) }
    val shownPlaces get()=option.filterPlaces(places)
    init {
        network.registerDefaultNetworkCallback(callback)
        launchTask {
            snapshotFlow { if(online) api else null }.collectLatest { server ->
                if(server!=null) tracker.uploads.watch(server,{ api===server && online }) {
                    launchTask { if(api===server && online) reload() }
                }
            }
        }
        restore()
    }
    override fun onCleared() { network.unregisterNetworkCallback(callback); super.onCleared() }
    fun options(new: Options) {
        option=new
        val key=pref
        launchTask { app.preferences.edit { it[key]=new.toString() } }
    }
    fun set(key: String,v: Any?) = options(option.change(key,v))
    fun toggle(key: String) = set(key,!option.on(key))
    fun toggleKey(key: String,v: String) {
        val items=option.keys(key)
        set(key,(if (v in items) items-v else items+v).joinToString(","))
    }
    override suspend fun accountChanged() {
        tracker.verifyAudience(api)
        groupIssue=""
        detailJob?.cancel()
        waypoint=null
        tours=emptyList(); places=emptyList(); selected=null; changing=null; preview=emptyList()
        if(tracker.current==null) active=null
        photos=JSONObject(); positions=emptyList(); panel=0f; page=Page.EXPLORE; hint=""
        option=Options(JSONObject(app.preferences.data.first()[pref] ?: "{}"))
        offline.restore()
    }
    override suspend fun reload() {
        val server=api ?: return
        val newTours=server.list("/api/tours").map { Item(it) }
        val newPlaces=server.list("/api/pois").map { Item(it,Kind.PLACE) }
        if (api!==server) return
        tours=newTours
        places=newPlaces
        if(selected?.kind==Kind.PLACE) selected=places.find { it.id==selected?.id }
        hint=""
        if (option.on("photos")) loadPhotos()
    }
    suspend fun loadPhotos() {
        val server=api ?: return
        if (!server.canRead || !online || !option.on("photos")) return
        val data=server.get("/api/tours/photos")
        if (server===api) photos=data
    }
    fun closeDetails() {
        val item=selected ?: return
        if(waypoint!=null) { waypoint=null; return }
        detailJob?.cancel()
        loading=false
        if(item.tour && active?.id==item.id && tracker.current==null) active=null
        selected=null
    }
    fun browse(places: Boolean) {
        detailJob?.cancel()
        waypoint=null
        page=Page.EXPLORE
        if (placesTab==places && selected==null && panel>0f) panel=0f else panel=.48f
        selected=null
        placesTab=places
        set(if (places) "places" else "tours",true)
    }
    fun center(p: Geo,zoom: Double=15.0) { move=camera.copy(target=p,zoom=zoom.coerceIn(1.0,19.0)) }
    fun frame(item: Item,height: Double=camera.height) {
        following=false
        move=camera.copy(height=height).fit(item.lines.flatten()+item.stops.map { it.geo() }+listOfNotNull(item.center))
    }
    fun select(item: Item) {
        detailJob?.cancel()
        waypoint=null
        val previous=panel
        selected=item; page=Page.EXPLORE; panel=.44f; placesTab=!item.tour
        frame(item,camera.height/(1-previous)*(1-panel))
        loading=false
        if (!item.tour || item.detail || !online) return
        val server=api ?: return
        loading=true
        detailJob=launchTask {
            try {
                val detail=Item(server.get(item.path))
                if (api===server && selected===item && detail.id==item.id) { selected=detail; frame(detail) }
            } finally { if (selected===item || selected?.id==item.id) loading=false }
        }
    }
    fun selectWaypoint(item: Item,marker: WaypointMarker) {
        select(item)
        if(marker.stop==null) return
        waypoint=marker
        center(marker.point,maxOf(camera.zoom,15.0))
    }
    fun stamp(item: Item) = launchTask {
        val server=api ?: return@launchTask
        val data=server.post(item.path+"/values",json("expected_user_id" to server.uid,
            "expected_version" to item.raw.getInt("version"),"values" to json(item.primary to (item.collected!=true))))
        if(server===api) {
            val changed=Item(data,Kind.PLACE)
            places=places.map { if(it.id==item.id) changed else it }
            if(selected===item) selected=changed
        }
    }
    fun overview() {
        following=false
        move=camera.fit((active ?: selected)?.let { it.lines.flatten()+it.stops.map { p->p.geo() } }.orEmpty()
            .ifEmpty { shownTours.flatMap { it.lines.flatten() }+shownPlaces.mapNotNull { it.center } })
    }
}
