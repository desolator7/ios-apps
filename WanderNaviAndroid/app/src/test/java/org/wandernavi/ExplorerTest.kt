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
        assertFalse(Options().change("stamps","Gesammelt").matches(p))
        assertEquals(28,osm.size)
    }
    @Test fun detailsPreferSegments() {
        val item=Item(JSONObject("""{"segments":[{"points":[[12,52,10,0],[12,53,15,12]]}],"line":[[[1,1]]]}"""))
        assertEquals(Geo(52.0,12.0,10.0,0.0),item.lines.first().first())
    }
}
