package org.wandernavi

import androidx.room.*
import kotlinx.coroutines.flow.Flow
import okhttp3.MultipartBody
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.time.*
import java.util.UUID
import kotlin.math.abs

@Entity
@TypeConverters(GapStorage::class)
data class Track(
    @PrimaryKey val id: String=UUID.randomUUID().toString(),
    val start: Long=System.currentTimeMillis(),
    val day: String=Instant.ofEpochMilli(start).atZone(ZoneId.systemDefault()).toLocalDate().toString(),
    val originScope: String?=null, val original: String?=null,
    val running: Long?=start, val elapsed: Long=0, val end: Long?=null,
    val distance: Double=0.0,val ascent: Double=0.0,val anchor: Double?=null,
    val segment: Int=0,val count: Int=0,val usable: Boolean=false,
    val interrupted: Boolean=false,val gaps: List<Gap> = emptyList(),
    val owner: String?=null,val target: Int?=null,val revision: Int?=null,
    val visit: Int?=null,val title: String?=null,val state: String="",val issue: String=""
) {
    fun time(now: Long)=elapsed+(running?.let { (now-it).coerceAtLeast(0) } ?: 0)
    fun pause(now: Long)=copy(running=null,elapsed=time(now),interrupted=false)
    fun recover(last: Fix?): Track {
        if(running==null) return this
        return pause(last?.time ?: start).copy(interrupted=interrupted || last?.part==segment)
    }
    fun totalDistance()=distance+gaps.sumOf {it.metres}
    fun gapLabel()=gaps.takeIf {it.isNotEmpty()}?.let {items->
        "Geschätzte Strecke mit "+items.map {it.source}.distinct().sorted().joinToString(" und ")
    }
    fun resume(now: Long): Track { require(end==null && running==null);return copy(running=now,segment=segment+1,anchor=null) }
    fun accept(last: Fix?,fix: Fix): Pair<Track,Fix>? {
        if(running==null || fix.time<running || last!=null && fix.time<=last.time) return null
        val gap=last==null || last.part!=segment || fix.time-last.time>120000
        val delta=if(gap) 0.0 else fix.point().distance(last!!.point())
        if(!gap && delta<5) return null
        val marker=if(gap) null else anchor
        val shift=if(marker!=null && fix.alt!=null) fix.alt-marker else 0.0
        val update=fix.alt==null || marker==null || abs(shift)>=5
        val part=if(last?.part==segment && gap) segment+1 else segment
        val bridge=if(interrupted && last!=null && last.point().distance(fix.point())>0) {
            Gap(count,listOf(Geo(last.lat,last.lon),Geo(fix.lat,fix.lon)))
        } else null
        return copy(count=count+1,segment=part,usable=usable || !gap || bridge!=null,distance=distance+delta,
            interrupted=false,gaps=if(bridge!=null) gaps+bridge else gaps,
            ascent=ascent+if(update) shift.coerceAtLeast(0.0) else 0.0,anchor=if(update) fix.alt else marker) to fix.copy(part=part)
    }
    fun assign(scope: String,t: Item,visitId: Int?): Track {
        require(end!=null && usable && state!="uploaded" && !scope.endsWith("#guest") && t.detail && t.id>0 && t.revision>0)
        require(visitId==null || t.visits.any { it.optInt("id")==visitId && it.isNull("track") }) { "Die Begehung ist bereits belegt." }
        return copy(owner=scope,target=t.id,revision=t.revision,visit=visitId,title=t.name,state="pending",issue="")
    }
    fun pending(scope: String)=state=="pending" && scope==owner
    fun payload(points: List<Fix>): Pair<String,MultipartBody> {
        require(usable && state=="pending" && points.size==count)
        val form=MultipartBody.Builder().setType(MultipartBody.FORM).addFormDataPart("recording_id",id)
            .addFormDataPart("revision",revision!!.toString())
        val url=if(visit==null) {
            form.addFormDataPart("date",day);"/api/tours/$target/visits"
        } else {
            form.addFormDataPart("tour_id",target!!.toString());"/api/visits/$visit/track"
        }
        val data=gpx(points,gaps)
        require(data.size<=16*1024*1024) { "Die GPX-Datei ist größer als 16 MiB." }
        return url to form.addFormDataPart("track","Tour.gpx",data.toRequestBody("application/gpx+xml".toMediaType())).build()
    }
}
@Entity(primaryKeys=["track","time"],foreignKeys=[ForeignKey(entity=Track::class,parentColumns=["id"],
    childColumns=["track"],onDelete=ForeignKey.CASCADE)])
data class Fix(val track: String,val time: Long,val lat: Double,val lon: Double,val alt: Double?,val part: Int=0) {
    fun point()=Geo(lat,lon,alt)
    fun fresh(now: Long,last: Long,accuracy: Double)=accuracy in 0.0..50.0 && now-time in -2000..30000 &&
        time>last && lat in -90.0..90.0 && lon in -180.0..180.0 && alt?.isFinite()!=false
}
fun gpx(points: List<Fix>,gaps: List<Gap> = emptyList())=buildString {
    append("""<?xml version="1.0" encoding="UTF-8"?><gpx xmlns="http://www.topografix.com/GPX/1/1" version="1.1" creator="WanderNavi Android"><trk>""")
    var current: Int?=null
    val bridges=gaps.associateBy {it.index}
    for ((i,p) in points.withIndex()) {
        if(p.part!=current) {
            if(current!=null) append("</trkseg>")
            bridges[i]?.let {append(it.gpx())}
            append("<trkseg>");current=p.part
        }
        append("""<trkpt lat="${p.lat}" lon="${p.lon}">""")
        if(p.alt!=null) append("<ele>${p.alt}</ele>")
        append("<time>${Instant.ofEpochMilli(p.time)}</time></trkpt>")
    }
    if(current!=null) append("</trkseg>")
    append("</trk></gpx>")
}.toByteArray()

@Dao interface Tracks {
    @Insert suspend fun insert(t: Track)
    @Update suspend fun update(t: Track)
    @Insert suspend fun append(fix: Fix)
    @Delete suspend fun remove(t: Track)
    @Query("SELECT * FROM Track WHERE end IS NULL LIMIT 1") suspend fun current(): Track?
    @Query("SELECT * FROM Track WHERE end IS NOT NULL ORDER BY start DESC") fun archive(): Flow<List<Track>>
    @Query("SELECT * FROM Track WHERE state='pending' AND owner=:scope ORDER BY start") suspend fun pending(scope: String): List<Track>
    @Query("SELECT * FROM Fix WHERE track=:id ORDER BY time") suspend fun points(id: String): List<Fix>
    @Transaction suspend fun record(t: Track,fix: Fix) { append(fix);update(t) }
}
@Database(entities=[Track::class,Fix::class],version=1,exportSchema=false)
abstract class WanderDatabase: RoomDatabase() { abstract fun tracks(): Tracks }
