package org.wandernavi
import org.json.*
import org.junit.Assert.*
import org.junit.Test

class AlbumTest {
    private val source=JSONObject("""{"id":10,"url":"/api/assets/10","photo_id":5,"own":true,"removable":false}""")
    private fun fixture(editable:Boolean=true,kind:Kind=Kind.TOUR):List<Album> {
        val raw=JSONObject("""{"id":7,"lat":51,"lon":11,"thumbnail_photo":10,"photos":["/api/assets/10"],
            "waypoints":[{"lat":51,"lon":11,"id":2,"photos":["/api/assets/10"]},{"id":-3},{"id":3,"role":"shape"}],
            "visits":[{"id":4,"photos":["/api/assets/10"]}]}""")
        return Item(raw.put("editable",editable).put("photo_info",json(assetPath(10) to source)),kind).albums()
    }
    private fun invalid(block:()->Unit) { assertThrows(IllegalArgumentException::class.java, block) }
    @Test fun targetsIncludeOnlySavedDestinations() {
        assertEquals(listOf("-7","waypoint_id-2","visit_id-4"),fixture().map {it.key})
        assertTrue(fixture(kind=Kind.PIN).isEmpty())
    }
    @Test fun visitHasIndependentRights() {
        val (tour,stop,visit)=fixture(false)
        assertFalse(tour.editable || stop.editable)
        assertTrue(visit.editable)
        assertFalse(visit.allowCover(visit.pictures.single()))
    }
    @Test fun libraryIncludesTargetAndSource() {
        val query=fixture().last().library("tour",250,6,20)
        assertTrue(listOf("visit_id=4","source_id=6","tour_id=7","offset=20").all { it in query })
    }
    @Test fun nearbyRequiresAPoint() {
        invalid {fixture().first().library("nearby",50,null,0)}
        assertTrue("radius=50" in fixture()[1].library("nearby",50,null,0))
    }
    @Test fun libraryValidatesPlaceFilter() {
        val place=fixture(kind=Kind.PLACE).single()
        assertTrue("poi_id=7" in place.library("all",1000,null,0))
        invalid {place.library("route",1000,null,0)}
        invalid {place.library("place",1000,null,0)}
        invalid {place.library("mine",70,null,0)}
    }
    @Test fun visitCoverHasNoVisitScope() {
        val v=fixture().last()
        val p=v.change("thumbnail",v.pictures.single())
        assertFalse(p.has("visit_id"))
        assertTrue(p.has("photo") && p.isNull("photo"))
    }
    @Test fun waypointPositionUsesCoordinatesOnly() {
        val w=fixture()[1]
        val p=w.pictures.single()
        invalid {w.change("position",p)}
        val body=w.change("position",p,Geo(51.0,12.0))
        assertEquals(2,body.getInt("waypoint_id"))
        assertEquals(2,body.getJSONObject("position").length())
        assertFalse(w.allowCover(p))
    }
    @Test fun foreignPhotoLocationIsProtected() {
        source.put("own",false)
        val a=fixture().first()
        invalid {a.change("position",a.pictures.single(),Geo(10.0,2.0))}
    }
    @Test fun deleteChecksRemovalPermission() {
        val (tour,_,visit)=fixture()
        invalid {tour.change("delete",tour.pictures.single(),expectedLast=true)}
        invalid {visit.change("delete",visit.pictures.single())}
        for(last in listOf(false,true)) {
            val payload=visit.change("delete",visit.pictures.single(),expectedLast=last)
            assertEquals(10,payload.getInt("photo"))
            assertEquals(last,payload.get("expected_last"))
        }
    }
    @Test fun affectedAlbumsUsePhotoIdentity() {
        val place=fixture(kind=Kind.PLACE).single().parent
        assertTrue(place.containsPhoto(5))
        assertTrue(fixture().first().parent.containsPhoto(5))
        assertFalse(place.containsPhoto(10))
    }
    @Test fun spatialSearchIncludesPointAndRouteButDoesNotBridgeGaps() {
        val near=PhotoSearch(fixture(kind=Kind.PLACE).single(),"nearby",50)
        assertTrue(near.includes(Geo(51.0,11.0001)))
        assertFalse(near.includes(Geo(51.0,11.01)))
        assertFalse(near.includes(null))
        val along=PhotoSearch(org.wandernavi.fixture().albums().first(),"route",50)
        assertTrue(along.includes(Geo(0.0,0.015)))
        assertTrue(along.includes(Geo(0.0,0.045)))
        assertFalse(along.includes(Geo(0.0,0.03)))
    }
    @Test fun attachmentUsesAuthorizedAsset() {
        val body=fixture().first().attach(listOf(Photo(source)))
        assertEquals(10,body.getJSONArray("photos").getInt(0))
    }
    @Test fun duplicatePhotosAndAssignmentsAreRejected() {
        val tour=fixture().first()
        invalid {tour.attach(listOf(Photo(source),Photo(json("id" to 12,"photo_id" to 5))))}
        invalid {tour.attach(listOf(Photo(source.put("assigned",true))))}
    }
    @Test fun previewsRequireCanonicalPaths() {
        assertEquals("/api/assets/10?size=160",previewPath(assetPath(10),160))
        listOf("/api/assets/01","/api/assets/10?x","//host/api/assets/10").forEach {invalid {previewPath(it,160)}}
        invalid {previewPath(assetPath(1),0)}
    }
    @Test fun wrongAssetIsIgnored() {
        source.put("url","/api/assets/9")
        assertTrue(fixture().first().pictures.isEmpty())
    }
    @Test fun uploadContainsOnlyJpegAndDestination() {
        val w=fixture()[1]
        val parts=w.upload(byteArrayOf(1,2,3)).parts
        assertEquals(2,parts.size)
        assertEquals("image/jpeg",parts.last().body.contentType().toString())
        invalid {w.upload(byteArrayOf())}
    }
}
