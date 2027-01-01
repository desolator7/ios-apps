package org.wandernavi

import org.json.*
import java.time.*
import java.text.Collator
import java.util.Locale
import kotlin.math.*

data class Geo(val lat: Double, val lon: Double, val elevation: Double? = null, val seconds: Double? = null) {
    init { require(lat in -90.0..90.0 && lon in -180.0..180.0) }
    fun distance(p: Geo): Double {
        val x = sin(Math.toRadians(p.lat-lat)/2).pow(2) + cos(Math.toRadians(lat))*cos(Math.toRadians(p.lat))*
            sin(Math.toRadians(p.lon-lon)/2).pow(2)
        return 12_742_000 * asin(sqrt(x.coerceIn(0.0,1.0)))
    }
    fun y() = (1 - asinh(tan(Math.toRadians(lat.coerceIn(-85.05112878,85.05112878)))) / PI)/2
    fun asJson() = json("lat" to lat,"lon" to lon)
}
fun JSONObject.geo() = Geo(getDouble("lat"),getDouble("lon"))

class PhotoPoint(val point: Geo,val path: String) {
    val mercatorY=point.y()
}
fun photoPoints(sources: List<JSONObject>): List<PhotoPoint> {
    val byId=sortedMapOf<Int,Photo>()
    for(info in sources) for(path in info.keys()) {
        val photo=runCatching { Photo(info.getJSONObject(path)) }.getOrNull() ?: continue
        if(photo.path==path) byId[photo.id]=photo
    }
    val seen=mutableSetOf<Pair<Int,Geo>>()
    return byId.values.mapNotNull { photo ->
        val point=photo.point ?: return@mapNotNull null
        if(seen.add(photo.original to point)) PhotoPoint(point,photo.path) else null
    }
}

class PhotoGroup(val point: Geo,val x: Double,val y: Double) {
    val paths=mutableListOf<String>()
}
fun Camera.groupPhotos(photos: List<PhotoPoint>): List<PhotoGroup> {
    // Camera dimensions and projected distances are in dp, before display scaling.
    val radius=40.0
    val margin=20.0
    val padding=radius+margin
    val scale=world
    val centerY=target.y()
    val groups=mutableListOf<PhotoGroup>()
    val cells=mutableMapOf<Pair<Int,Int>,MutableList<Int>>()
    for(photo in photos) {
        val x=width/2+Math.IEEEremainder(photo.point.lon-target.lon,360.0)*scale/360
        val y=height/2+(photo.mercatorY-centerY)*scale
        if(x < -padding || y < -padding || x>width+padding || y>height+padding) continue
        val col=floor(x/radius).toInt()
        val row=floor(y/radius).toInt()
        // Grid boundaries must not decide which of two nearby anchors wins.
        var first=groups.size
        for(i in col-1..col+1) for(j in row-1..row+1) {
            val indices=cells[i to j] ?: continue
            for(index in indices) {
                if(index>=first) break
                val dx=groups[index].x-x
                val dy=groups[index].y-y
                if(dx*dx+dy*dy<radius*radius) first=index
            }
        }
        if(first==groups.size) {
            cells.getOrPut(col to row) { mutableListOf() }.add(first)
            groups.add(PhotoGroup(photo.point,x,y))
        }
        groups[first].paths.add(photo.path)
    }
    return groups.filter { it.x>=-margin && it.y>=-margin && it.x<=width+margin && it.y<=height+margin }
}

private fun JSONArray.line() = List(length()) { i ->
    val p = getJSONArray(i)
    Geo(p.getDouble(1),p.getDouble(0),p.optDouble(2).takeIf(Double::isFinite),p.optDouble(3).takeIf(Double::isFinite))
}
data class Area(val west: Double=-180.0,val south: Double=-85.0,val east: Double=180.0,val north: Double=85.0) {
    fun list() = listOf(west, south, east, north)
    operator fun contains(p: Geo) = p.lat in south..north && p.lon in west..east
    fun crosses(a: Geo,b: Geo): Boolean {
        var lo=0.0
        var hi=1.0
        fun clip(x: Double,y: Double,l: Double,r: Double): Boolean {
            if (x==y) return x in l..r
            val start=(l-x)/(y-x)
            val end=(r-x)/(y-x)
            lo=max(lo,min(start,end))
            hi=min(hi,max(start,end))
            return lo<=hi
        }
        return clip(a.lat,b.lat,south,north) && clip(a.lon,b.lon,west,east)
    }
}
enum class Kind { TOUR, PLACE, PIN }
class Item(val raw: JSONObject,val kind: Kind=Kind.TOUR) {
    val tour = kind==Kind.TOUR
    val id = raw.optInt("id")
    val revision = raw.optInt("revision")
    val name = raw.str("name").ifBlank { raw.str("category").ifBlank { "Ohne Namen" } }
    val editable = raw.optBoolean("editable")
    val center = if (!tour) raw.geo() else null
    val segments = raw.rows("segments")
    val stops = raw.rows("waypoints")
    val detail = raw.has("segments")
    val lines = if (detail) segments.map { it.getJSONArray("points").line() } else raw.optJSONArray("line")?.let { a ->
        List(a.length()) { a.getJSONArray(it).line() }
    }.orEmpty()
    val navigable = lines.any { it.size>1 }
    val primary = raw.str("primary")
    val collected = if (primary.isEmpty()) null else raw.optJSONObject("values")?.optBoolean(primary) ?: false
    val goalKey = raw.optInt("category_id") to raw.str("goal").let {
        if(it.isEmpty()) "place:$id" else "goal:$it"
    }
    val cover = raw.str("cover").takeIf { id>0 && revision>0 &&
        Regex("/api/tours/$id/thumbnail[?]v=$revision-(0|[1-9][0-9]*)").matches(it) }
    val path = if (tour) "/api/tours/$id" else "/api/pois/$id"
    val location = raw.str("location")
    val search = listOf(name,location,raw.str("description"),raw.str("category"))
    val visits = raw.rows("visits")
    fun intersects(bounds: Area) = center?.let { it in bounds } ?: lines.any { line ->
        line.any { it in bounds } || (1 until line.size).any { bounds.crosses(line[it-1],line[it]) }
    }
    fun years(status: String=""): List<Int> {
        if (status!="Geplant") {
            val visits = raw.optJSONArray("visit_years")?.let { a -> List(a.length()) { a.getInt(it) } }.orEmpty()
            if (visits.isNotEmpty()) return visits
            raw.str("last_visit").take(4).toIntOrNull()?.let { return listOf(it) }
        }
        if (status!="Tourenbuch" && raw.optBoolean("planned"))
            raw.str("planned_date").take(4).toIntOrNull()?.let { return listOf(it) }
        val stamp=raw.str("created_at")
        val year = runCatching { Instant.parse(stamp).atZone(ZoneId.systemDefault()).year }.getOrNull()
        return listOfNotNull(year ?: stamp.take(4).toIntOrNull())
    }
}
class WaypointMarker(val point: Geo,val symbol: String,val title: String,val stop: JSONObject?=null,val endpoint: Boolean=true) {
    val note=stop?.str("role")=="note"
}

private fun Geo.near(other: Geo?)=other!=null && abs(lon-other.lon)+abs(lat-other.lat)<.00015
private fun Item.isLoop()=raw.optBoolean("is_loop",lines.firstOrNull()?.firstOrNull()?.near(lines.lastOrNull()?.lastOrNull())==true)

// Map numbers retain the original index, including hidden shaping points.
fun Item.waypointMarkers(): List<WaypointMarker> {
    val start=lines.firstOrNull()?.firstOrNull()
    val end=lines.lastOrNull()?.lastOrNull()
    val loop=isLoop()
    var first=stops.indexOfFirst { it.str("role")!="note" }
    var last=stops.indexOfLast { it.str("role")!="note" }
    if(first>=0 && first==last) {
        val point=stops[first].geo()
        if(start!=null && !point.near(start)) first=-1
        if(first==last || !point.near(end)) last=-1
    }
    val markers=mutableListOf<WaypointMarker>()
    if(start!=null && first<0) markers.add(WaypointMarker(start,if(loop) "S/Z" else "S",if(loop) "Start und Ziel" else "Start"))
    if(end!=null && last<0 && !loop) markers.add(WaypointMarker(end,"Z","Ziel"))
    for((i,stop) in stops.withIndex()) {
        val endpoint=i==first || i==last
        if((stop.str("role")=="shape" && !endpoint) || (loop && i==last && first>=0)) continue
        val symbol=when { !endpoint -> (i+1).toString(); loop -> "S/Z"; i==first -> "S"; else -> "Z" }
        markers.add(WaypointMarker(stop.geo(),symbol,stop.str("name").ifBlank { "Wegpunkt ${i+1}" },stop,endpoint))
    }
    return markers
}

// The list numbers visible rows. Keep a return stop with its own information.
fun Item.waypointRows(): List<JSONObject> {
    val visible=stops.filter { it.str("role")!="shape" }
    if(!isLoop()) return visible
    val route=stops.filter { it.str("role")!="note" }
    if(route.size<3) return visible
    val start=route.first()
    val end=route.last()
    if(start.str("role")=="shape" || start.geo()!=end.geo()) return visible
    val name=end.str("name").trim()
    val placeholder=Regex("""(?i)(Wegpunkt|Formpunkt)\s+\d+|-?\d{1,3}\.\d+,\s*-?\d{1,3}\.\d+""")
    val details=(name.isNotEmpty() && name!=start.str("name") && name!="Ziel" &&
        (!end.isNull("poi_id") || !placeholder.matches(name))) ||
        (end.str("description").isNotBlank() && end.str("description")!=start.str("description")) ||
        (!end.isNull("poi_id") && end.optInt("poi_id")!=start.optInt("poi_id")) || end.strings("photos").isNotEmpty()
    return if(details) visible else visible.filterNot { it===end }
}

val sports = linkedMapOf("hike" to "Wandern","bike" to "Radfahren","mtb" to "Mountainbike","ebike" to "E-Bike","other" to "Sonstiges")
val visibility = linkedMapOf("private" to "Privat","group" to "Gruppe","public" to "Öffentlich")
val sortKeys = linkedMapOf("created_at" to "Erstellt","updated_at" to "Geändert","name" to "Name",
    "location" to "Region","distance" to "Strecke","ascent" to "Aufstieg","descent" to "Abstieg",
    "duration" to "Dauer","activity" to "Sportart","planned_date" to "Termin","last_visit" to "Letzte Begehung","completed" to "Begehungen")
val layers = linkedMapOf("tours" to "Touren","places" to "Orte","photos" to "Fotos","route" to "Aktive Route","track" to "GPX-Spur","group" to "Live-Gruppe")
val mapNames = listOf("Standard","OpenFreeMap","Satellit","Hybrid","Offline-Topokarte")
val osm = linkedMapOf(
    "viewpoint" to "Aussichtspunkte",
    "summit" to "Gipfel",
    "mountain-pass" to "Pässe",
    "water" to "Trinkwasser",
    "shelter" to "Unterstände",
    "hut" to "Hütten",
    "picnic" to "Picknickplätze",
    "toilets" to "Toiletten",
    "food-drinks" to "Einkehr",
    "bakery" to "Bäckereien",
    "grocery-store" to "Lebensmittel",
    "hotel" to "Unterkünfte",
    "campsite" to "Campingplätze",
    "shower" to "Duschen",
    "attraction" to "Sehenswürdigkeiten",
    "climbing" to "Klettern",
    "barrier" to "Barrieren",
    "railway-station" to "Bahnhöfe",
    "bus-stop" to "Bushaltestellen",
    "tram-stop" to "Straßenbahn",
    "subway-stop" to "U-Bahn",
    "ferry" to "Fähren",
    "bicycle-parking" to "Fahrradstellplätze",
    "bicycle-rental" to "Fahrradverleih",
    "bicycle-shop" to "Fahrradläden",
    "parking" to "Parkplätze",
    "garage" to "Werkstätten",
    "gas-station" to "Tankstellen",
)
class Options(private val state: JSONObject = JSONObject()) {
    override fun toString() = state.toString()
    fun change(key: String,value: Any?) = Options(JSONObject(toString()).put(key,value))
    fun text(k: String) = state.str(k)
    fun on(k: String) = state.optBoolean(k,k in listOf("tours","route","track"))
    fun number(k: String) = state.optInt(k,when(k) {
        "year" -> -1
        "osm" -> 12
        "placeNames" -> 13
        "tourNames","osmNames" -> 20
        else -> 0
    })
    fun keys(k: String) = text(k).split(',').filter(String::isNotBlank)
    fun order(guest: Boolean) = keys("order").filter { key ->
        val field=key.removePrefix("-")
        field in sortKeys && (!guest || field !in listOf("completed","planned_date","last_visit"))
    }.distinctBy { it.removePrefix("-") }.ifEmpty { listOf("-created_at") }
    fun reset() = Options(JSONObject(toString()).apply {
        listOf("tq","tourArea","year","status","activity","visibility").forEach { remove(it) }
    })
    fun filterPlaces(places: List<Item>): List<Item> {
        // A collected alternative can be outside the search or the viewport.
        val stamps=text("stamps")
        val completed=if(stamps=="Offen") places.asSequence().filter { it.collected==true }.map { it.goalKey }.toSet()
            else emptySet()
        val category=number("category")
        val query=text("pq").trim()
        return places.filter { place ->
            (category==0 || place.raw.optInt("category_id")==category) &&
                place.search.any { it.contains(query,true) } && when(stamps) {
                    "Offen" -> place.collected==false && place.goalKey !in completed
                    "Standort" -> place.collected==false
                    "Gesammelt" -> place.collected==true
                    else -> true
                }
        }
    }
    fun matches(item: Item,year: Int=Year.now().value): Boolean {
        if (item.search.none { it.contains(text("tq").trim(),true) }) return false
        for (k in listOf("activity","visibility")) if (text(k).isNotEmpty() && text(k)!=item.raw.str(k)) return false
        val status = text("status")
        if (when(status) {
            "Geplant" -> !item.raw.optBoolean("planned")
            "Tourenbuch" -> item.raw.optInt("completed")==0
            "Eigene" -> !item.raw.optBoolean("owner")
            else -> false
        }) return false
        val years=item.years(status)
        return when(val filter=number("year")) {
            0 -> true
            -1 -> years.isEmpty() || years.any { it in year-1..year }
            else -> years.isEmpty() || filter in years
        }
    }
    fun sorted(items: List<Item>,guest: Boolean): List<Item> {
        val collator=Collator.getInstance(Locale.GERMAN).apply { strength=Collator.PRIMARY }
        val fields=order(guest)
        return items.sortedWith { a,b ->
            for (field in fields) {
                val k=field.removePrefix("-")
                fun value(i: Item) = if (k=="activity") sports[i.raw.str(k)].orEmpty() else i.raw.str(k)
                val u=value(a)
                val v=value(b)
                if (u.isBlank()!=v.isBlank()) return@sortedWith if (u.isBlank()) 1 else -1
                val cmp=if (k in listOf("distance","ascent","descent","duration","completed"))
                    a.raw.optDouble(k).compareTo(b.raw.optDouble(k)) else collator.compare(u,v)
                if (cmp!=0) return@sortedWith if (field.startsWith("-")) -cmp else cmp
            }
            b.id.compareTo(a.id)
        }
    }
}
fun distance(m: Double) = if(m<1000) "${m.roundToInt()} m" else "%.1f km".format(Locale.GERMANY,m/1000)
fun duration(seconds: Double) = "${seconds.toInt()/3600} h ${seconds.toInt()/60%60} min"
