package org.wandernavi

import androidx.compose.runtime.*
import org.json.JSONObject
import java.io.File

/** The navigated route may change while the GPX keeps its original assignment. */
class LiveRoute(val scope: String,val item: Item,val course: Course=Course(item),distance: Double=0.0) {
    var along by mutableDoubleStateOf(distance)
        private set
    var hit by mutableStateOf<Course.Hit?>(null)
        private set
    val geometry by lazy { item.raw.getJSONArray("segments").toString().digest() }

    fun advance(point: Geo,accuracy: Double): Boolean {
        val next=course.project(point,along)
        hit=next
        if(next==null || next.off(accuracy) || next.distance==along) return false
        along=next.distance
        return true
    }

    fun withDetails(updated: Item): LiveRoute {
        if(item.id!=updated.id || item.revision!=updated.revision || item.lines!=updated.lines)
            return LiveRoute(scope,updated)
        // Album edits retain the projection index as well as the return leg.
        return LiveRoute(scope,updated,course,along).also { it.hit=hit }
    }
}

/** At most one unfinished recording exists. Only the small cursor changes on each GPS fix. */
class NavigationDisk(private val directory: File) {
    private val route=File(directory,"route.json")
    private val cursor=File(directory,"progress.json")
    private var saved: Item?=null

    fun clear() {
        saved=null
        cursor.delete()
        route.delete()
    }

    fun save(track: Track,nav: LiveRoute,distance: Double) {
        require(track.end==null && nav.scope==track.originScope && nav.item.navigable && nav.item.detail)
        require(distance in 0.0..nav.course.length)
        if(saved!==nav.item) {
            directory.mkdirs()
            route.atomic(nav.item.raw.toString().toByteArray())
            saved=nav.item
        }
        val state=json("recording" to track.id,"scope" to nav.scope,"id" to nav.item.id,
            "revision" to nav.item.revision,"geometry" to nav.geometry,"along" to distance)
        cursor.atomic(state.toString().toByteArray())
    }

    fun restore(track: Track,scope: String): LiveRoute? {
        if(track.end!=null || track.originScope!=scope || !cursor.exists() || !route.exists()) return null
        return runCatching {
            val state=JSONObject(cursor.readText())
            if(state.str("recording")!=track.id || state.str("scope")!=scope) return null
            val item=Item(JSONObject(route.readText()))
            if(!item.navigable || !item.detail || item.id!=state.getInt("id") ||
                item.revision!=state.getInt("revision")) return null
            val nav=LiveRoute(scope,item,distance=state.getDouble("along"))
            if(nav.geometry!=state.str("geometry") || nav.along !in 0.0..nav.course.length) return null
            saved=item
            nav
        }.getOrNull()
    }
}
