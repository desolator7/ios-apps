package org.wandernavi
import kotlinx.coroutines.*
import org.json.*
import org.junit.*
import org.junit.Assert.*
import org.junit.rules.TemporaryFolder
import java.io.File

class OfflineTest {
    @get:Rule val folder=TemporaryFolder()
    private fun tour(id:Int=1,photo:Int=4,revision:Int=2)=Item(JSONObject("""
        {"id":$id,"revision":$revision,"cover":"/api/tours/$id/thumbnail?v=$revision-$photo","planned":true,"visit_years":[2000],
        "segments":[{"points":[[0,0],[0.001,0.001]]}]}"""))
    private fun disk(key:String="test")=OfflineDisk(folder.root,key)
    @Test fun wholeZoomLevelsOnly() {
        val tiles=corridor(tour().lines)
        assertEquals(16,tiles.size)
        assertEquals(4,corridor(tour().lines,7).size)
        assertEquals(4,tiles.groupBy { it.z }.size)
    }
    @Test fun partialDownloadRestoresAndResumes() = runBlocking {
        var count=0
        runCatching { disk().download(tour(),{}) {if(count++>=3) error("stop");byteArrayOf(1)} }
        assertEquals(3,disk().list().single().count)
        assertTrue(disk("different").list().isEmpty())
        var resumed=0
        disk().download(tour(),{}) {resumed++;byteArrayOf(2)}
        assertEquals(13,resumed)
        assertTrue(disk().list().single().ready)
    }
    @Test fun damagedManifestPreservesSharedTiles() = runBlocking {
        val disk=disk()
        disk.download(tour(),{}) {byteArrayOf(1)}
        File(disk.dir,"3.json").writeText("?")
        disk.remove(tour())
        assertTrue(disk.inventory(tour()).ready)
    }
    @Test fun coverChangePreservesExistingTiles() = runBlocking {
        disk().download(tour(),{}) {byteArrayOf(1)}
        disk().save(tour(photo=9))
        val saved=disk().list().single()
        assertTrue(saved.ready)
        assertEquals(tour(photo=9).cover,saved.tour.cover)
    }
    @Test fun listFieldsSurviveRestart() {
        disk().save(tour())
        val t=disk().list().single().tour
        assertTrue(t.raw.getBoolean("planned"))
        assertEquals(listOf(2000),t.years())
    }
    @Test fun canonicalCoverOnly() {
        assertNull(Item(tour().raw.put("cover","https://example.org/a")).cover)
        assertNull(Item(tour().raw.put("revision",55)).cover)
        assertNotNull(tour().cover)
    }
    @Test fun cacheKeepsPinnedImage() {
        val disk=disk()
        disk.covers.mkdirs()
        val path=tour().cover!!
        val pinned=File(disk.covers,path.digest()).apply { writeText("cover") }
        val huge=File(disk.covers,"large").apply {java.io.RandomAccessFile(this,"rw").use {it.setLength(MAX_COVERS+1)}}
        disk.trim(setOf(path))
        assertTrue(pinned.isFile)
        assertFalse(huge.exists())
    }
    @Test fun separateRevisionsDoNotSharePreview() {
        assertNotEquals(tour().cover!!.digest(),tour(revision=3).cover!!.digest())
    }
    @Test fun deletionRetainsOtherRoutes() = runBlocking {
        disk().download(tour(),{}) {byteArrayOf(1)}
        disk().save(tour(2))
        disk().remove(tour())
        assertTrue(disk().list().single().ready)
        disk().remove(tour(2))
        assertEquals(0,disk().inventory(tour()).count)
    }

    @Test fun invalidPreviewsAndPendingResultsAreThrottled() = runBlocking {
        val store=CoverCache(disk())
        val url=tour().cover!!
        var calls=0
        repeat(2) {
            assertNull(store.load(url,{emptySet()},{true},{false}) {calls++;byteArrayOf(1)})
        }
        assertEquals(1,calls)
        assertFalse(File(disk().covers,url.digest()).exists())
    }
    @Test fun concurrentRowsShareOneDownload() = runBlocking {
        val store=CoverCache(disk())
        val url=tour().cover!!
        var calls=0
        val rows=List(3) {async {
            store.load(url,{emptySet()},{true},{true}) {delay(15);calls++;byteArrayOf(4)}
        }}.awaitAll()
        assertTrue(rows.all { it?.exists()==true })
        assertEquals(1,calls)
    }
    @Test fun lateDownloadCannotWriteAfterAccountSwitch() = runBlocking {
        val store=CoverCache(disk())
        val url=tour().cover!!
        var current=true
        assertNull(store.load(url,{emptySet()},{current},{true}) {current=false; byteArrayOf(7)})
        assertFalse(File(disk().covers,url.digest()).exists())
    }
    @Test fun newMapPreviewNeverFallsBackToThePreviousPhoto() = runBlocking {
        val store=CoverCache(disk())
        val old=tour().cover!!
        val map=tour(photo=0).cover!!
        assertNotNull(store.load(old,{setOf(old)},{true},{true}) {byteArrayOf(8)})
        assertNull(store.load(map,{setOf(map)},{true},{true}) {throw ApiError(202,"In Arbeit")})
        assertNull(store.load(map,{setOf(map)},{false},{true}) {error("Offline")})
        assertNull(Item(tour().raw.put("cover",JSONObject.NULL)).cover)
    }
    @Test fun updatedSummaryRetainsOverviewAndDropsGallery() {
        val item=Item(tour().raw.put("photo_info",json("a" to "b")).put("line",JSONArray("[[[10,51],[11,51]]]")))
        val summary=item.summary()
        assertFalse(summary.detail || summary.raw.has("photo_info"))
        assertEquals(item.cover,summary.cover)
        assertEquals(Geo(51.0,10.0),summary.lines.single().first())
    }
}
