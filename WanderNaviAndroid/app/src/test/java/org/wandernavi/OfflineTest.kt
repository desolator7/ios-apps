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
}
