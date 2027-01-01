package org.wandernavi
import org.junit.Assert.*
import org.junit.Test
import org.json.*

class ExplorerTest {
    private val t=Item(JSONObject("""{"id":11,"name":"Weg","visit_years":[2017],"planned_date":"2026-03-01","planned":true,"completed":1,"line":[[[-10,0],[10,0]]]}"""))
    @Test fun viewportCrossesEdgesButNotGaps() {
        val area=Area(-1.0,-1.0,1.0,1.0)
        assertTrue(t.intersects(area))
        assertFalse(Item(JSONObject("""{"line":[[[-10,0]],[[10,0]]]}""")).intersects(area))
    }
    @Test fun fitIncludesWaypoints() {
        val points=listOf(Geo(50.2,10.3),Geo(51.5,10.0),Geo(50.0,11.3))
        val area=Camera().fit(points).area
        assertTrue(points.all {it in area})
    }
    @Test fun waypointMarkersAndRows() {
        fun stop(id: Int,lon: Double,role: String="via",name: String="")=
            json("id" to id,"lat" to 0,"lon" to lon,"role" to role,"name" to name)
        fun route(points: List<JSONObject>,loop: Boolean=false)=
            Item(json("line" to JSONArray("[[[0,0],[1,0]]]"),"waypoints" to JSONArray(points),"is_loop" to loop))
        val item=route(listOf(stop(1,0.0,"shape"),stop(2,.2,"shape"),stop(3,.4,"note"),
            stop(4,.7,"via","Hütte"),stop(5,1.0),stop(6,1.0,"note")))
        assertEquals(listOf("S","3","4","Z","6"),item.waypointMarkers().map { it.symbol })
        assertEquals("Wegpunkt 3",item.waypointMarkers()[1].title)
        assertTrue(item.waypointMarkers()[1].note)
        assertEquals(listOf(3,4,5,6),item.waypointRows().map { it.getInt("id") })
        val single=route(listOf(stop(1,.4))).waypointMarkers()
        assertEquals(listOf("S","Z","1"),single.map { it.symbol })
        assertNull(single.first().stop)
        assertEquals(listOf("S","Z"),route(listOf(stop(1,1.0))).waypointMarkers().map { it.symbol })
        val loop=listOf(stop(1,0.0),stop(2,.5),stop(3,0.0,"via","Ziel"))
        assertEquals(listOf("S/Z","2"),route(loop,true).waypointMarkers().map { it.symbol })
        assertEquals(listOf(1,2),route(loop,true).waypointRows().map { it.getInt("id") })
        loop.last().put("photos",JSONArray().put("/api/assets/1"))
        assertEquals(listOf(1,2,3),route(loop,true).waypointRows().map { it.getInt("id") })
    }
    @Test fun photoGroupsStayStableWhilePanning() {
        val camera=Camera(Geo(0.0,0.0),width=400.0,height=300.0)
        val degrees=360/camera.world
        fun photo(id: Int,x: Int,original: Int=id)=assetPath(id) to json("id" to id,"photo_id" to original,
            "position" to Geo(0.0,(x-200)*degrees).asJson())
        val points=photoPoints(listOf(json(photo(4,94),photo(3,64),photo(5,104,2)),json(photo(2,104),photo(1,124))))
        fun pan(offset: Double)=camera.copy(target=Geo(0.0,-offset*degrees)).groupPhotos(points)
        val expected=listOf(listOf(1,2,4).map(::assetPath),listOf(assetPath(3)))
        for(step in 0..160) {
            val groups=pan(step/2.0)
            assertEquals(expected,groups.map { it.paths })
            assertEquals(124+step/2.0,groups.first().x,1e-8)
        }
        assertEquals(expected.first(),pan(-139.0).single().paths)
        assertTrue(pan(-200.0).isEmpty())
        val zoomed=camera.copy(target=Geo(0.0,-100*degrees),zoom=camera.zoom+1)
        assertEquals(3,zoomed.groupPhotos(points).size)
    }
    @Test fun visitsAndPlansUseDifferentYears() {
        assertFalse(Options().matches(t,2026))
        assertTrue(Options().change("status","Geplant").matches(t,2026))
        assertTrue(Options().change("year",2017).matches(t,2026))
    }
    @Test fun currentAndPreviousYear() {
        assertEquals(listOf(2017),t.years())
        assertEquals(listOf(2026),t.years("Geplant"))
        assertTrue(Options().matches(t,2018))
    }
    @Test fun resetKeepsOrderAndPlaceSettings() {
        val options=Options().change("year",2001).change("places",true).change("order","name").reset()
        assertTrue(options.on("places"))
        assertEquals(-1,options.number("year"))
        assertEquals(listOf("name"),options.order(false))
    }
    @Test fun guestCriteriaExcludePersonalFields() {
        assertEquals(listOf("-created_at"),Options().order(false))
        assertEquals(listOf("name"),Options().change("order","name,-name,last_visit").order(true))
    }
    @Test fun multipleCriteriaKeepMissingValuesLast() {
        val x=Item(json("location" to "A","distance" to 3,"id" to 2))
        val y=Item(json("location" to "A","distance" to 4,"id" to 3))
        val z=Item(json("location" to "A","distance" to 4,"id" to 4))
        assertEquals(listOf(z,y,x,t),Options().change("order","-location,-distance").sorted(listOf(t,x,y,z),false))
    }
    @Test fun stampUsesPrimaryField() {
        val p=Item(json("primary" to "stamp","values" to json("other" to true),"lat" to 2,"lon" to 1),Kind.PLACE)
        assertEquals(false,p.collected)
        assertTrue(Options().change("stamps","Gesammelt").filterPlaces(listOf(p)).isEmpty())
        assertEquals(28,osm.size)
    }
    @Test fun detailsPreferSegments() {
        val item=Item(JSONObject("""{"segments":[{"points":[[12,52,10,0],[12,53,15,12]]}],"line":[[[1,1]]]}"""))
        assertEquals(Geo(52.0,12.0,10.0,0.0),item.lines.first().first())
    }
}
