package org.wandernavi

import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.SocketTimeoutException

class MaintenanceTest {
    @get:Rule val folder=TemporaryFolder()
    private val shared=JSONObject(javaClass.getResourceAsStream("/maintenance.json")!!.bufferedReader().use {it.readText()})
    private val scope="a#7"
    private fun numbers(key: String)=shared.getJSONArray(key).run { List(length()) { getInt(it) } }

    @Test fun sharedMissingHeight() {
        val heights=shared.getJSONArray("heights")
        var track=Track(start=0)
        var last: Fix?=null
        for(i in 0 until heights.length()) {
            val altitude=if(heights.isNull(i)) null else heights.getDouble(i)
            val sample=Fix(track.id,1000L*i,51.0+i*.001,10.0,altitude)
            track=track.accept(last,sample)!!.first
            last=sample
        }
        assertEquals(heights.length(),track.count)
        assertEquals(shared.getDouble("ascent"),track.ascent,.001)
        assertEquals(120.0,track.anchor!!,.001)
    }

    @Test fun sharedMarkerPositions() {
        val info=JSONObject()
        for(photo in shared.rows("photos").reversed())
            info.put(assetPath(photo.getInt("id")),photo.put("position",photo.geo().asJson()))
        val markers=photoPoints(listOf(info)).map { it.path }
        assertEquals(numbers("markerIDs").map(::assetPath),markers)
    }

    @Test fun sharedOpenGoals() {
        val places=shared.rows("goals").map { point ->
            val name=if(point.getInt("id")==2) "Winter" else "Sommer"
            Item(point.put("lat",51).put("lon",11).put("name",name).put("primary","stamp")
                .put("values",json("stamp" to point.getBoolean("done"))),Kind.PLACE)
        }
        val open=Options().change("stamps","Offen")
        assertEquals(numbers("openIDs"),open.filterPlaces(places).map { it.id })
        val winter=open.change("pq","Winter")
        assertTrue(winter.filterPlaces(places).isEmpty())
        assertEquals(2,winter.change("stamps","Standort").filterPlaces(places).single().id)
        val other=Item(JSONObject(places[1].raw.toString()).put("id",9).put("category_id",6),Kind.PLACE)
        assertSame(other,winter.filterPlaces(places+other).single())
    }

    @Test fun sharedUploadRecovery() {
        val outcomes=numbers("statuses").map { code ->
            uploadOutcome(if(code==200) null else ApiError(code,"Failure")).name.lowercase()
        }
        assertEquals(shared.strings("results"),outcomes)
        assertEquals(UploadOutcome.RETRY,uploadOutcome(SocketTimeoutException()))
    }

    private class Queue(var track: Track): Tracks {
        override suspend fun pending(scope: String)=listOf(track).filter { it.pending(scope) }
        override suspend fun points(id: String)=emptyList<Fix>()
        override suspend fun update(t: Track) { track=t }
        override suspend fun insert(t: Track) { error("Unexpected insert") }
        override suspend fun append(fix: Fix) { error("Unexpected fix") }
        override suspend fun remove(t: Track) { error("Unexpected delete") }
        override suspend fun current(): Track?=null
        override fun archive(): Flow<List<Track>> = emptyFlow()
    }

    @Test fun retryKeepsRecordingAndStopsOnAccountChange() = runBlocking {
        val pending=Track(start=0,end=1,usable=true).assign(scope,fixture(),4)
        val db=Queue(pending)
        val sent=mutableListOf<Track>()
        val delays=mutableListOf<Long>()
        val uploads=RecordingUploads(db) { delays.add(it) }
        var online=true
        withTimeout(2000) {
            uploads.watch(scope,{online},{track,_->
                sent.add(track)
                when(sent.size) {
                    1 -> throw SocketTimeoutException()
                    2 -> throw ApiError(503,"Busy")
                    3 -> fixture()
                    else -> error("Duplicate upload")
                }
            },{online=false})
        }
        assertEquals(listOf(90000L,90000L),delays)
        assertEquals(listOf(pending,pending,pending),sent)
        assertEquals("uploaded",db.track.state)
        assertNull(uploads.uploading)

        db.track=pending
        online=true
        RecordingUploads(db) { online=false }.watch(scope,{online},{_,_-> throw ApiError(503,"Busy") },{fail()})
        assertEquals(pending,db.track)
        uploads.watch(scope,{true},{_,_->throw ApiError(401,"Login")},{fail()})
        assertEquals(pending,db.track)
    }

    @Test fun restoreReturnLegSeparatelyFromAssignment() {
        val disk=NavigationDisk(folder.root)
        val initial=fixture()
        val track=Track(start=1,originScope=scope,original=initial.raw.toString())
        val changed=Item(JSONObject("""{"id":11,"revision":3,"segments":[{"points":[[0,0],[0.01,0],[0,0]]}]}"""))
        val route=LiveRoute(scope,changed,distance=1800.0)
        assertTrue(route.advance(Geo(0.0,.004),5.0))
        assertTrue(route.along>1700)
        assertSame(route.course,route.withDetails(Item(JSONObject(changed.raw.toString()))).course)
        disk.save(track,route,route.along)
        val restarted=NavigationDisk(folder.root)
        val recovered=track.recover(null)
        val restored=restarted.restore(recovered,scope)!!
        assertEquals(11,restored.item.id)
        assertEquals(42,JSONObject(recovered.original!!).getInt("id"))
        assertEquals(route.along,restored.along,.001)
        assertTrue(restored.advance(Geo(0.0,.003),5.0))
        assertTrue(restored.along>route.along)
        assertNull(restarted.restore(recovered,"b#7"))
        assertNull(restarted.restore(recovered.copy(originScope="b#7"),"b#7"))
        assertNull(restarted.restore(recovered.copy(id="other"),scope))
        assertNull(restarted.restore(recovered.copy(end=7),scope))
        val file=File(folder.root,"route.json")
        file.writeText(changed.raw.put("revision",4).toString())
        assertNull(restarted.restore(recovered,scope))
        changed.raw.put("revision",3).getJSONArray("segments").getJSONObject(0)
            .getJSONArray("points").getJSONArray(1).put(0,.02)
        file.writeText(changed.raw.toString())
        assertNull(restarted.restore(recovered,scope))
        restarted.clear()
        assertFalse(file.exists())
    }
}
