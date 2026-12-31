package org.wandernavi

import android.graphics.Paint
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.android.asCoroutineDispatcher
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.*
import androidx.compose.ui.unit.*
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.*
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.*
import okhttp3.Request
import org.json.*
import org.maplibre.android.MapLibre
import org.maplibre.android.maps.*
import org.maplibre.android.camera.*
import org.maplibre.android.geometry.LatLng
import kotlin.math.*

val gold=Color(0xffffc327)
val navy=Color(0xff101921)
val pink=Color(0xffee4163)
val blue=Color(0xff1676eb)
val green=Color(0xff168c64)

// Only public, unmodified style documents are shared. A hybrid style gets its own copy.
private val styles=java.util.concurrent.ConcurrentHashMap<String,String>()
private fun vectorStyle(key: String): JSONObject {
    val cached=styles[key]
    if(cached!=null) return JSONObject(cached)
    val url="https://tiles.openfreemap.org/styles/$key"
    return transport.newCall(Request.Builder().url(url).build()).execute().use {
        if(!it.isSuccessful) throw java.io.IOException("HTTP ${it.code}")
        val raw=requireNotNull(it.body).string()
        val document=JSONObject(raw)
        require(document.has("sources") && document.has("layers"))
        styles[key]=raw
        document
    }
}

private fun styleDarkMap(style: JSONObject) {
    val lines=mapOf(
        "waterway" to "#4086ac","highway_path" to "#c5c2a8","highway_minor" to "#687e8b",
        "highway_major_inner" to "#98a6ac","highway_major_subtle" to "#70818c",
        "highway_motorway_inner" to "#b59977","highway_motorway_subtle" to "#897662",
        "railway" to "#7e8290","railway_minor" to "#7e8290","railway_transit" to "#7e8290"
    )
    val layers=style.rows("layers")
    for(layer in layers) {
        val paint=layer.optJSONObject("paint") ?: JSONObject().also { layer.put("paint",it) }
        val id=layer.str("id")
        when(layer.str("type")) {
            "background" -> paint.put("background-color","#111c25")
            "fill" -> when(id) {
                "building" -> paint.put("fill-color","#4b6071").put("fill-outline-color","#8195a3")
                "water" -> paint.put("fill-color","#164766")
                "landuse_park" -> paint.put("fill-color","#294b3b")
                "landcover_wood" -> {
                    paint.remove("fill-pattern")
                    paint.put("fill-color","#1a4037").put("fill-opacity",0.9)
                }
            }
            "line" -> lines[id]?.let { paint.put("line-color",it) }
            "symbol" -> if(layer.optJSONObject("layout")?.has("text-field")==true) {
                paint.put("text-color",if(id=="water_name") "#9bd8f6" else "#dce6eb")
                    .put("text-halo-color","#101921").put("text-halo-width",1.3)
            }
        }
    }
    if(style.getJSONObject("sources").has("openmaptiles") && layers.none { it.str("source-layer")=="housenumber" }) {
        style.getJSONArray("layers").put(json(
            "id" to "house-numbers","type" to "symbol","source" to "openmaptiles","source-layer" to "housenumber",
            "minzoom" to 17,"layout" to json("text-field" to JSONArray(listOf("get","housenumber")),
                "text-font" to JSONArray(listOf("Noto Sans Regular")),"text-size" to 11),
            "paint" to json("text-color" to "#dce6eb","text-halo-color" to "#101921","text-halo-width" to 1)
        ))
    }
}

private suspend fun style(base: Int,dark: Boolean,offline: Pair<String,Int>?): String = withContext(Dispatchers.IO) {
    val vector=base==0 || base==1 || base==3
    val style=if(vector) {
        val key=when { base==0 -> "bright"; dark || base==3 -> "dark"; else -> "liberty" }
        vectorStyle(key)
    } else json("version" to 8, "sources" to json(),"layers" to JSONArray())
    if(base==1 && dark) styleDarkMap(style)
    val all=style.rows("layers")
    val ordered=JSONArray()
    if (base in 2..4) {
        val topo=base==4
        val tile=if(topo) "file://${offline!!.first}/{z}-{x}-{y}.png" else
            "https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2025_3857/default/g/{z}/{y}/{x}.jpg"
        style.getJSONObject("sources").put("imagery",json("type" to "raster","tileSize" to 256,
            "tiles" to JSONArray(listOf(tile)),"minzoom" to (if(topo) 12 else 0),
            "maxzoom" to (if(topo) offline!!.second else 14)))
        ordered.put(json("id" to "background-photo","type" to "raster","source" to "imagery"))
    }
    for (layer in all) {
        if (base==3 && layer.str("type") !in listOf("symbol","line")) continue
        val layout=layer.optJSONObject("layout")
        if (layout?.has("text-field")==true && layout.get("text-field").toString().contains("name")) {
            layout.put("text-field", JSONArray().put("coalesce").put(JSONArray(listOf("get","name:de")))
                .put(JSONArray(listOf("get","name"))).put(""))
        }
        ordered.put(layer)
    }
    style.put("layers",ordered).toString()
}

fun Camera.screen(p: Geo,d: Float)=Offset(
    ((width/2+Math.IEEEremainder(p.lon-target.lon,360.0)*world/360)*d).toFloat(),
    ((height/2+(p.y()-target.y())*world)*d).toFloat())
data class Pin(val p: Geo,val symbol: String,val color: Color,val label: String="",val angle: Double?=null,
    val waypoint: WaypointMarker?=null,val tap: (()->Unit)?=null)
data class Trail(val line: List<Geo>,val color: Color,val size: Float=3f,val dashed: Boolean=false,val item: Item?=null)

// MapLibre requires the Android main looper even when the frame clock is supplied by a test.
private val mapDispatcher by lazy { Handler(Looper.getMainLooper()).asCoroutineDispatcher().immediate }

@Composable fun TileMap(base: Int, camera: Camera,move: Camera?,pins: List<Pin>,trails: List<Trail>,
    offline: Pair<String,Int>?=null,onMove: (Camera)->Unit,onGesture: ()->Unit={},onError: ()->Unit={},
    onPoint: ((Geo)->Unit)?=null,onTrail: (Item)->Unit={}) {
    val context=LocalContext.current
    val lifecycle=LocalLifecycleOwner.current.lifecycle
    val density=LocalDensity.current.density
    val dark=isSystemInDarkTheme()
    val view=remember {
        MapLibre.getInstance(context)
        val options=MapLibreMapOptions.createFromAttributes(context).textureMode(true)
        MapView(context,options).also { it.onCreate(null) }
    }
    val alive=remember(view) {java.util.concurrent.atomic.AtomicBoolean(true)}
    var map by remember { mutableStateOf<MapLibreMap?>(null) }
    val update by rememberUpdatedState(onMove)
    val gesture by rememberUpdatedState(onGesture)
    val error by rememberUpdatedState(onError)
    val pick by rememberUpdatedState<(Geo)->Unit> { geo ->
        if (onPoint!=null) onPoint(geo) else {
            val touch=camera.screen(geo,density)
            val pin=pins.asReversed().filter { it.tap!=null }.minByOrNull { (touch-camera.screen(it.p,density)).getDistance() }
            if (pin!=null && (touch-camera.screen(pin.p,density)).getDistance()<26*density) pin.tap?.invoke()
            else {
                var minGap=18*density
                var nearest: Item?=null
                for (trail in trails) if (trail.item!=null) {
                    var a: Offset?=null
                    for (g in trail.line) {
                        val b=camera.screen(g,density)
                        if (a!=null) {
                            val delta=b-a
                            val v=touch-a
                            val t=((v.x*delta.x+v.y*delta.y)/delta.getDistanceSquared().coerceAtLeast(.001f)).coerceIn(0f,1f)
                            val gap=(v-delta*t).getDistance()
                            if(gap<minGap) { minGap=gap; nearest=trail.item }
                        }
                        a=b
                    }
                }
                nearest?.let(onTrail)
            }
        }
    }
    DisposableEffect(view,lifecycle) {
        alive.set(true)
        val observer=LifecycleEventObserver { _,event -> when(event) {
            Lifecycle.Event.ON_START -> view.onStart()
            Lifecycle.Event.ON_RESUME -> view.onResume()
            Lifecycle.Event.ON_PAUSE -> view.onPause()
            Lifecycle.Event.ON_STOP -> view.onStop()
            else -> Unit
        } }
        lifecycle.addObserver(observer)
        view.getMapAsync { engine ->
            if(!alive.get()) return@getMapAsync
            engine.uiSettings.apply {
                isRotateGesturesEnabled=false; isTiltGesturesEnabled=false
                isCompassEnabled=false; isLogoEnabled=false; isAttributionEnabled=false
            }
            engine.setMaxZoomPreference(19.0)
            fun changed() {
                val pos=engine.cameraPosition
                val point=pos.target ?: return
                if(view.width>0 && view.height>0) update(Camera(Geo(point.latitude,Math.IEEEremainder(point.longitude,360.0)),pos.zoom,
                    (view.width/density).toDouble(),(view.height/density).toDouble()))
            }
            engine.addOnCameraMoveStartedListener { if (it==1) gesture() }
            engine.addOnCameraMoveListener { changed() }
            engine.addOnCameraIdleListener { changed() }
            view.addOnLayoutChangeListener { _,_,_,_,_,_,_,_,_ -> changed() }
            engine.addOnMapClickListener { pick(Geo(it.latitude,Math.IEEEremainder(it.longitude,360.0))); true }
            engine.moveCamera(CameraUpdateFactory.newLatLngZoom(LatLng(camera.target.lat,camera.target.lon),camera.zoom))
            map=engine
            changed()
        }
        onDispose {
            alive.set(false)
            lifecycle.removeObserver(observer)
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) view.onPause()
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) view.onStop()
            view.onDestroy()
        }
    }
    var retry by remember {mutableIntStateOf(0)}
    var failed by remember {mutableStateOf(false)}
    LaunchedEffect(map,base,dark,offline,retry) {
        val engine=map ?: return@LaunchedEffect
        failed=false
        for(attempt in 0..2) {
            try {
                val spec=style(base,dark,offline)
                withContext(mapDispatcher) {
                    if(!alive.get()) return@withContext
                    if(BuildConfig.DEBUG) android.util.Log.d("WanderMap","Loading style $base")
                    engine.setStyle(Style.Builder().fromJson(spec)) {
                        if(BuildConfig.DEBUG) android.util.Log.d("WanderMap","Loaded style $base")
                    }
                }
                return@LaunchedEffect
            } catch(e: CancellationException) {throw e}
            catch(e: Exception) {
                if(BuildConfig.DEBUG) android.util.Log.d("WanderMap","Style $base: ${e.javaClass.simpleName}")
                if(attempt<2) delay(1000L shl attempt)
                else if(alive.get()) { failed=true;error() }
            }
        }
    }
    LaunchedEffect(map,move) {
        if(move!=null) withContext(mapDispatcher) {
            if(alive.get()) map?.moveCamera(CameraUpdateFactory.newLatLngZoom(LatLng(move.target.lat,move.target.lon),move.zoom))
        }
    }
    Box(Modifier.fillMaxSize()) {
        AndroidView(factory={view},modifier=Modifier.fillMaxSize())
        Canvas(Modifier.fillMaxSize()) {
            val text=Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign=Paint.Align.CENTER; isFakeBoldText=true }
            fun label(s: String,point: Offset,sz: Float,color: Color,border: Boolean=false) {
                text.textSize=sz*density
                if (border) {
                    text.style=Paint.Style.STROKE; text.strokeWidth=3*density; text.color=Color.White.toArgb()
                    drawContext.canvas.nativeCanvas.drawText(s,point.x,point.y,text)
                }
                text.style=Paint.Style.FILL; text.color=color.toArgb()
                drawContext.canvas.nativeCanvas.drawText(s,point.x,point.y,text)
            }
            for (trail in trails) {
                if (trail.line.size<2) continue
                val path=Path()
                for ((i,p) in trail.line.withIndex()) {
                    val pt=camera.screen(p,density)
                    if (i==0) path.moveTo(pt.x,pt.y) else path.lineTo(pt.x,pt.y)
                }
                val dash=if (trail.dashed) PathEffect.dashPathEffect(floatArrayOf(8*density,5*density)) else null
                fun stroke(c: Color,w: Float) = drawPath(path,c,style=Stroke(w*density,cap=StrokeCap.Round,join=StrokeJoin.Round,pathEffect=dash))
                if (trail.size>=4f) stroke(if (trail.color==gold) navy else Color.White,trail.size+2)
                stroke(trail.color,trail.size)
            }
            for (pin in pins) {
                val p=camera.screen(pin.p,density)
                if (p.x !in -80f..size.width+80 || p.y !in -80f..size.height+80) continue
                val marker=pin.waypoint
                if(marker!=null) {
                    drawCircle(Color.White,16*density,p)
                    if(!marker.endpoint) drawCircle(navy,14.5f*density,p)
                    drawCircle(pin.color,(if(marker.endpoint) 14f else 12.5f)*density,p)
                    val font=if(pin.symbol.length>=3) 11f else 14f
                    label(pin.symbol,p+Offset(0f,font*.35f*density),font,if(marker.endpoint) Color.White else navy)
                    if(marker.note) {
                        val badge=p+Offset(12*density,-12*density)
                        drawCircle(Color.White,8*density,badge)
                        drawCircle(Color(0xff08658c),7*density,badge)
                        label("i",badge+Offset(0f,4*density),12f,Color.White)
                    }
                    if(pin.label.isNotEmpty()) label(pin.label.take(35),p+Offset(0f,29*density),12f,navy,true)
                    continue
                }
                drawCircle(Color.White,12*density,p)
                drawCircle(pin.color,10*density,p)
                if(pin.angle!=null) {
                    val canvas=drawContext.canvas.nativeCanvas
                    canvas.save()
                    canvas.rotate(pin.angle.toFloat(),p.x,p.y)
                    label("▲",p+Offset(0f,4*density),14f,Color.White)
                    canvas.restore()
                } else label(pin.symbol,p+Offset(0f,4*density),12f,Color.White)
                if(pin.label.isNotEmpty()) label(pin.label.take(35),p-Offset(0f,16*density),12f,navy,true)
            }
        }
        if(failed) FilledTonalButton({retry++},Modifier.align(Alignment.TopCenter).padding(10.dp)) {
            Text("Karte erneut laden")
        }
    }
}

@Composable fun MapPane(m: WanderModel) {
    val o=m.option
    val server=m.api
    val zoom=m.camera.zoom
    val area=m.camera.area
    var nearby by remember(server) { mutableStateOf<List<Item>>(emptyList()) }
    LaunchedEffect(server,m.online,area,o.text("categories"),o.number("osm")) {
        val keys=o.keys("categories").filter { it in osm }
        if (!m.online || server?.canRead!=true || keys.isEmpty() || zoom<o.number("osm")) { nearby=emptyList(); return@LaunchedEffect }
        delay(350)
        try {
            nearby=server.list("/api/osm?bbox="+area.list().joinToString(",")+"&categories="+keys.joinToString(",")).map { Item(it,Kind.PIN) }
        } catch(e: CancellationException) { throw e } catch(e: Exception) { nearby=emptyList(); m.hint="OSM-Orte nicht verfügbar" }
    }
    LaunchedEffect(o.on("photos"),server) { if(o.on("photos")) m.launchTask { m.loadPhotos() } }
    val trails=mutableListOf<Trail>()
    val pins=mutableListOf<Pin>()
    val selected=m.selected
    val active=m.active
    val tours=remember(m.tours,m.online,m.offline.packs,o) { m.shownTours }
    val places=remember(m.places,o) { m.shownPlaces }
    if (o.on("tours") && zoom>=o.number("tour")) for (t in tours) {
        if (t.id==active?.id || selected?.tour==true && selected.id==t.id) continue
        for (line in t.lines) trails.add(Trail(line,Color(0xff8456ba),item=t))
        if (zoom>=o.number("tourNames")) t.lines.firstOrNull()?.firstOrNull()?.let { p ->
            pins.add(Pin(p,"△",navy,t.name) { m.select(t) })
        }
    }
    if(o.on("places") && zoom>=o.number("place")) for (p in places) {
        val symbol=when(p.raw.str("icon").ifBlank { p.raw.str("category_icon") }) {
            "star"->"★"; "mountain"->"▲"; "coffee"->"☕"; "flag"->"⚑"; "house"->"⌂"; "stamp"->"✪"; else->"●"
        }
        pins.add(Pin(p.center!!,if(p.collected==true) "✓" else symbol,if(p.collected==true) green else Color(0xff5c6670),
            if(zoom>=o.number("placeNames")) p.name else "") { m.select(p) })
    }
    for (p in nearby) pins.add(Pin(p.center!!,osm[p.raw.str("category")]?.take(1) ?: "i",Color(0xff0b76a7),
        if(zoom>=o.number("osmNames")) p.name else "") { m.select(p) })
    val routes=listOfNotNull(active?.takeIf { o.on("route") },selected).distinctBy { Triple(it.kind,it.id,it.revision) }
    for (item in routes) {
        if (!item.tour) { pins.add(Pin(item.center!!,"●",pink,item.name) { m.select(item) }); continue }
        item.lines.forEachIndexed { i,line ->
            trails.add(Trail(line,if(active==null || item===active) gold else Color(0xff8456ba),5f,
                item.segments.getOrNull(i)?.str("mode")=="straight",item))
        }
        val markers=remember(item) { item.waypointMarkers() }
        for(marker in markers) {
            pins.add(Pin(marker.point,marker.symbol,if(marker.endpoint) Color(0xff123d4c) else gold,
                if(zoom>=14) marker.title else "",waypoint=marker) { m.selectWaypoint(item,marker) })
        }
    }
    if (o.on("photos")) {
        val points=remember(tours,places,active,selected,m.photos) {
            photoPoints(tours.mapNotNull { m.photos.optJSONObject(it.id.toString()) }+
                (places+listOfNotNull(active,selected)).mapNotNull { it.raw.optJSONObject("photo_info") })
        }
        val groups=remember(points,m.camera) { m.camera.groupPhotos(points) }
        for(group in groups) {
            val label=if(group.paths.size>1) "${group.paths.size} Fotos" else ""
            pins.add(Pin(group.point,"▣",navy,label) { m.preview=group.paths.toList() })
        }
    }
    if(o.on("track")) {
        val trace=remember(m.tracker.current?.count,m.tracker.current?.id) {
            m.tracker.points.groupBy { it.part }.values.map {points->points.map {it.point()} }
        }
        for(line in trace) trails.add(Trail(line,pink,4f,true))
        for(gap in m.tracker.current?.gaps.orEmpty()) trails.add(Trail(gap.line,Color(0xFFD86615),4f,true))
    }
    if(o.on("group")) m.positions.forEach { p->pins.add(Pin(p.geo(),"●",blue,p.str("name")) {m.page=Page.PEOPLE}) }
    m.location?.let { location->
        val hit=m.hit
        val fix=m.tracker.fix
        if(hit!=null && fix!=null && hit.deviation(fix.accuracy.toDouble()))
            trails.add(Trail(listOf(location,hit.nearest),Color(0xff9a1429),3f,true))
        pins.add(Pin(location,"●",blue,angle=m.direction))
    }
    val pack=m.offline.find(active ?: selected)?.takeIf { it.ready }
    val base=when {
        pack!=null && (!m.online || o.number("base")==4) -> 4
        o.number("base")==4 -> 0
        else -> o.number("base")
    }
    Box(Modifier.fillMaxSize()) {
        TileMap(base,m.camera,m.move,pins,trails,pack?.let {m.offline.disk.dir.absolutePath to it.zoom},onMove={m.camera=it},onGesture={m.following=false;m.move=null},
            onTrail=m::select)
        Column(Modifier.align(Alignment.CenterEnd).padding(10.dp),verticalArrangement=Arrangement.spacedBy(6.dp)) {
            @Composable fun tool(icon: androidx.compose.ui.graphics.vector.ImageVector,title: String,click: ()->Unit) {
                FilledTonalIconButton(click,Modifier.size(42.dp),shape=MaterialTheme.shapes.medium,
                    colors=IconButtonDefaults.filledTonalIconButtonColors(containerColor=MaterialTheme.colorScheme.surface)) {
                    Icon(icon,title)
                }
            }
            tool(Icons.Default.Add,"Vergrößern") { m.center(m.camera.target,zoom+1) }
            tool(Icons.Default.Remove,"Verkleinern") { m.center(m.camera.target,zoom-1) }
            tool(Icons.Default.ZoomOutMap,"Übersicht",m::overview)
            Locate(m)
        }
        Column(Modifier.align(Alignment.TopStart)) {
            if(m.hint.isNotBlank()) Text(m.hint,Modifier.background(MaterialTheme.colorScheme.surface).clickable { m.hint="" }.padding(6.dp),
                style=MaterialTheme.typography.labelSmall)
        }
        Credits(base)
    }
}
@Composable fun BoxScope.Credits(base: Int) {
    val uri=LocalUriHandler.current
    val (label,url)=when(base) {
        2,3 -> "EOxCloudless 2025 · EOX · CC BY-NC-SA 4.0\nModifizierte Copernicus Sentinel-Daten 2025" to "https://cloudless.eox.at/documentation/license"
        4 -> "OpenTopoMap · © OSM, SRTM · CC BY-SA" to "https://opentopomap.org/about"
        else -> "OpenFreeMap · OpenMapTiles · © OpenStreetMap" to "https://openfreemap.org/"
    }
    val colors=MaterialTheme.colorScheme
    Column(Modifier.align(Alignment.BottomEnd).background(colors.surface.copy(alpha=.95f)).padding(horizontal=4.dp)) {
        Text(label,Modifier.clickable { uri.openUri(url) },fontSize=9.sp,lineHeight=11.sp,color=colors.onSurface)
        if(base==3) Text("OpenFreeMap · OpenMapTiles · © OpenStreetMap",Modifier.clickable {uri.openUri("https://openfreemap.org/")},fontSize=9.sp,lineHeight=11.sp,color=colors.onSurface)
    }
}
