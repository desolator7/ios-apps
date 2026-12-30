package org.wandernavi

import androidx.room.TypeConverter
import org.json.JSONArray
import org.json.JSONObject

/** A section between two measured samples. Never invent GPS times or elevations. */
data class Gap(val index: Int,val line: List<Geo>,val routed: Boolean=false) {
    val source get()=if(routed) "Valhalla" else "Luftlinie"
    val metres=line.zipWithNext().sumOf { (a,b)->a.distance(b) }

    fun request(activity: String)=json("activity" to activity.ifBlank {"hike"},
        "waypoints" to JSONArray(listOf(line.first(),line.last()).map {
            it.asJson().put("mode","snap").put("role","via")
        }))

    fun resolve(response: JSONObject): Gap {
        val segment=response.rows("segments").singleOrNull() ?: return this
        if(segment.str("mode")!="snap") return this
        val path=segment.getJSONArray("points")
        if(path.length()<2) return this
        val route=List(path.length()) {
            val p=path.getJSONArray(it)
            Geo(p.getDouble(1),p.getDouble(0))
        }
        if(route.first().distance(line.first())>=2 || route.last().distance(line.last())>=2) return this
        return Gap(index,listOf(line.first())+route.drop(1).dropLast(1)+line.last(),true)
    }

    fun gpx()=buildString {
        append("<trkseg>")
        for(p in line) {
            append("""<trkpt lat="${p.lat}" lon="${p.lon}"><src>WanderNavi · geschätzt · $source</src></trkpt>""")
        }
        append("</trkseg>")
    }
}

class GapStorage {
    @TypeConverter fun encode(gaps: List<Gap>)=JSONArray(gaps.map { gap->
        json("index" to gap.index,"routed" to gap.routed,"line" to JSONArray(gap.line.map {it.asJson()}))
    }).toString()
    @TypeConverter fun decode(value: String)=JSONArray(value).objects().map {
        Gap(it.getInt("index"),it.rows("line").map {p->p.geo()},it.getBoolean("routed"))
    }
}
