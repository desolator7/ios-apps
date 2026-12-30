package org.wandernavi

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.*

fun fixture()=Item(JSONObject(Course::class.java.getResourceAsStream("/route.json")!!.bufferedReader().use {it.readText()}))

class LiveTest {
    private val a=Geo(0.0,0.0)
    private val b=Geo(0.0,.01)
    @Test fun noGapEdge() {
        val path=Course(fixture())
        assertEquals(3335.85,path.length,.01)
        assertTrue(path.project(Geo(0.0,.03))!!.offset>1100)
    }
    @Test fun remainingAndNextIgnoreNotes() {
        val path=Course(fixture())
        assertEquals(800.0,path.remaining(1111.95),.01)
        assertEquals("Hütte",path.next(0.0)?.second)
        assertNull(path.next(1120.0))
    }
    @Test fun returnLeg() {
        val path=Course(listOf(listOf(a,b,a)))
        assertTrue(path.project(Geo(0.0,.004),1800.0)!!.distance>1700)
    }
    @Test fun nearestSegment() {
        val hit=Course(listOf(listOf(a,b))).project(Geo(.001,.005))!!
        assertEquals(111.195,hit.offset,.001)
        assertEquals(.005,hit.nearest.lon,.00001)
    }
    @Test fun projectionAndProgressAreIndependent() {
        val path=Course(listOf(listOf(a,b),listOf(Geo(.00006,0.0),Geo(.00006,.01))))
        val hit=path.project(Geo(.00049,.005),550.0)!!
        assertEquals(556.0,hit.distance,1.0)
        assertEquals(.00006,hit.nearest.lat,.000001)
    }
    @Test fun antimeridian() {
        val path=Course(listOf(listOf(Geo(0.0,179.99),Geo(0.0,-179.99))))
        assertEquals(path.length*.75,path.project(Geo(.001,-179.995))!!.distance,.01)
    }
    @Test fun deviationThresholds() {
        assertTrue(Course.Hit(0.0,16.0,a).deviation(5.0))
        assertFalse(Course.Hit(0.0,16.0,a).deviation(10.0))
        assertTrue(Course.Hit(0.0,51.0,a).off(5.0))
        assertFalse(Course.Hit(0.0,500.0,a).off(101.0))
    }
    @Test fun deviationZoom() {
        val c=Camera().fit(listOf(Geo(50.0,179.99985),Geo(50.0,-179.99985)),19.0)
        assertTrue(c.zoom>15)
        assertEquals(180.0,abs(c.target.lon),.01)
    }
    @Test fun compassPriority() {
        assertEquals(0.0,heading(null,0.0,9.0,5.0,80.0,2.0)!!,0.0)
        assertEquals(9.0,heading(null,-1.0,9.0,5.0,80.0,2.0)!!,0.0)
        assertNull(heading(null,null,null,null,45.0,.2))
        assertEquals(45.0,heading(null,null,null,null,45.0,1.5)!!,0.0)
    }
    @Test fun smoothNorthCrossing() {assertEquals(360.92,heading(359.0,5.0,null,5.0,null,null)!!,.001)}
}
class TrackTest {
    private val t=Track(start=1000)
    private val a=Fix(t.id,1000,51.0,10.0,100.0)
    private val b=a.copy(time=2000,lat=51.001,alt=106.0)
    private val first=t.accept(null,a)!!.first
    private val second=first.accept(a,b)!!.first
    private val ended=second.pause(2300).copy(end=2300)
    @Test fun pauseAndGaps() {
        val next=second.accept(b,a.copy(time=123000,alt=250.0))!!
        assertEquals(second.distance,next.first.distance,.0001)
        assertEquals(6.0,next.first.ascent,.0001)
        assertEquals(1,next.second.part)
    }
    @Test fun invalidFixes() {
        assertFalse(a.fresh(34000,0,3.0))
        assertFalse(a.fresh(2000,1000,3.0))
        assertFalse(a.copy(lat=100.0).fresh(1500,0,5.0))
        assertNull(second.accept(b,a))
    }
    @Test fun stationaryUpdates() {
        val newer=a.copy(time=16000)
        assertTrue(newer.fresh(16000,1000,3.0))
        assertNull(first.accept(a,newer))
    }
    @Test fun recoveryAndGpx() {
        val resumed=second.pause(b.time).resume(7000)
        val next=resumed.accept(b,a.copy(time=8000))!!
        val data=String(gpx(listOf(a,b,next.second)))
        assertTrue("</trkseg><trkseg>" in data)
        assertEquals(2000L,next.first.time(8000))
        assertEquals(second.distance,next.first.distance,.1)
    }
    @Test fun cannotResumeFinishedTrack() { assertTrue(runCatching {ended.resume(5000)}.isFailure) }
    @Test fun preservesTargetAndAccountOnRetry() {
        val assigned=ended.assign("a#7",fixture(),4)
        assertTrue(assigned.pending("a#7"))
        assertFalse(assigned.pending("b#7"))
        assertEquals(7,assigned.revision)
        assertEquals(42,assigned.target)
    }
    @Test fun isolatedPointsNeverUpload() {
        assertFalse(first.pause(1100).resume(1300).accept(a,b)!!.first.usable)
    }
    @Test fun emptyRecordingIsNotUsable() {assertFalse(t.usable); assertEquals(0,t.count)}
    @Test fun visitOrNewVisit() {
        assertEquals("/api/visits/4/track",ended.assign("a#7",fixture(),4).payload(listOf(a,b)).first)
        assertEquals("/api/tours/42/visits",ended.assign("a#7",fixture(),null).payload(listOf(a,b)).first)
        assertTrue(runCatching {ended.assign("a#7",fixture(),5)}.isFailure)
    }
}

class RecoveryTest {
    private val t=Track(start=100)
    private val a=Fix(t.id,1000,51.0,10.0,100.0)
    private val b=a.copy(time=240000,lat=51.001,alt=106.0)
    private val first=t.accept(null,a)!!.first
    private val resumed=first.recover(a).resume(200000)
    private val next=resumed.accept(a,b)!!
    private val gap=next.first.gaps.single()
    private val fixture=JSONObject(Gap::class.java.getResourceAsStream("/recovery.json")!!.bufferedReader().use {it.readText()})
    @Test fun trueInterruptionUsesFirstNewFix() {
        assertNull(resumed.accept(a,a.copy(time=199000)))
        assertEquals(1,gap.index)
        assertTrue(next.first.usable)
        assertFalse(next.first.interrupted)
        assertEquals(0.0,next.first.distance,0.0)
        assertEquals(0.0,next.first.ascent,0.0)
        assertEquals(40900L,next.first.time(b.time))
        assertEquals(111.195,next.first.totalDistance(),0.01)
        assertEquals(1,next.first.accept(next.second,b.copy(time=241000,lat=51.002))!!.first.gaps.size)
    }
    @Test fun manualPauseAndGpsLossStaySeparate() {
        assertTrue(first.pause(1200).recover(a).resume(2000).accept(a,b)!!.first.gaps.isEmpty())
        assertTrue(first.accept(a,b)!!.first.gaps.isEmpty())
        assertTrue(first.pause(1200).resume(2000).recover(a).resume(2100).accept(a,b)!!.first.gaps.isEmpty())
    }
    @Test fun anotherInterruptionBeforeAFixKeepsTheOriginalPoint() {
        assertEquals(gap,resumed.recover(a).resume(211000).accept(a,b)!!.first.gaps.single())
        assertTrue(resumed.accept(a,b.copy(lat=a.lat))!!.first.gaps.isEmpty())
    }
    @Test fun routedConnectionRoundTripUsesMeasuredEndpoints() {
        val mapped=gap.resolve(fixture)
        assertEquals("bike",gap.request("bike").getString("activity"))
        assertEquals(2,gap.request("").getJSONArray("waypoints").length())
        assertTrue(mapped.metres>gap.metres)
        assertEquals(3,mapped.line.size)
        val codec=GapStorage()
        assertEquals(listOf(mapped),codec.decode(codec.encode(listOf(mapped))))
        val data=String(gpx(listOf(a,next.second),listOf(mapped)))
        assertTrue("geschätzt · Valhalla" in data)
        assertEquals(2,"<time>".toRegex().findAll(data).count())
        assertEquals(3,"<trkseg>".toRegex().findAll(data).count())
    }
    @Test fun failedOrMismatchedRouteLeavesTheStraightEstimateIntact() {
        assertEquals(gap,gap.resolve(JSONObject()))
        assertEquals(gap,gap.resolve(fixture.put("segments",fixture.getJSONArray("segments").apply {
            getJSONObject(0).getJSONArray("points").getJSONArray(0).put(0,0.0)
        })))
        assertTrue("geschätzt · Luftlinie" in String(gpx(listOf(a,next.second),listOf(gap))))
    }
}
