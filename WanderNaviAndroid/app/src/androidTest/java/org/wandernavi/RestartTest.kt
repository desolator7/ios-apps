package org.wandernavi

import android.location.Location
import androidx.lifecycle.ViewModelProvider
import org.json.JSONObject
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.*
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import java.io.File

/**
 * Two separate instrumentations with a real process stop between them.
 * Run only on a fresh emulator launched by the workflow.
 */
class RestartTest {
    @get:Rule val compose=createAndroidComposeRule<MainActivity>()
    private val instrumentation get()=InstrumentationRegistry.getInstrumentation()
    private val tracker get()=(instrumentation.targetContext.applicationContext as WanderApp).tracker
    private val marker get()=File(instrumentation.targetContext.filesDir,"restart-test")
    private val model get()=ViewModelProvider(compose.activity)[WanderModel::class.java]
    @Before fun enabled() {
        Assume.assumeTrue(InstrumentationRegistry.getArguments().getString("restart")=="emulator")
        compose.waitUntil(15000) {tracker.ready}
    }
    private fun sample(lat: Double) {
        val fix=Location("gps").apply {
            time=System.currentTimeMillis()
            latitude=lat
            longitude=10.0
            accuracy=3f
        }
        instrumentation.runOnMainSync { tracker.receive(fix) }
        val deadline=System.currentTimeMillis()+8000
        while(System.currentTimeMillis()<deadline) {
            if(tracker.points.any {it.lat==lat} && tracker.fix?.latitude==lat) return
            Thread.sleep(100)
        }
        fail("No durable sample at $lat")
    }
    @Test fun startInBackground() {
        assertNull(tracker.current)
        compose.runOnIdle {
            model.active=Item(JSONObject("""{"id":42,"revision":7,"segments":[{"points":[[10,51],[10,51.01]]}]}"""))
        }
        compose.onNodeWithContentDescription("Live navigieren").performClick()
        compose.waitUntil(15000) {tracker.current?.running!=null}
        Thread.sleep(1200)
        sample(51.0)
        compose.runOnIdle {
            model.active=Item(JSONObject("""{"id":11,"revision":3,"segments":[{"points":[[10,51],[10.001,51.001],[10,51.001],[10,51]]}]}"""))
        }
        val activity=compose.activity
        instrumentation.runOnMainSync {activity.moveTaskToBack(true)}
        Thread.sleep(1200)
        sample(51.001)
        assertNotNull(tracker.current?.running)
        assertTrue(tracker.navigation!!.along>180.0)
        marker.writeText(tracker.current!!.id)
        // The workflow terminates the process while the recording is still running.
        Thread.sleep(60000)
        fail("Process stop was not issued")
    }
    @Test fun continueAfterRestart() {
        val id=marker.readText()
        val before=tracker.current!!
        assertEquals(id,before.id)
        assertNull(before.running)
        assertTrue(before.interrupted)
        assertEquals(42,JSONObject(before.original!!).getInt("id"))
        compose.runOnIdle {
            assertEquals(11,model.active?.id)
            assertTrue(model.along>180.0)
            assertSame(tracker.navigation?.course,model.course)
        }
        assertTrue(tracker.points.any {it.lat==51.001})
        compose.onNodeWithContentDescription("Weiter").performClick()
        compose.waitUntil(15000) {tracker.current?.running!=null}
        Thread.sleep(1200)
        sample(51.002)
        val after=tracker.current!!
        assertEquals(id,after.id)
        assertEquals("Luftlinie",after.gaps.single().source)
        assertEquals(before.count,after.gaps.single().index)
        assertTrue(after.count>before.count)
        assertTrue(String(gpx(tracker.points,after.gaps)).contains("geschätzt · Luftlinie"))
        instrumentation.runOnMainSync {tracker.pause(true)}
        compose.waitUntil(15000) {tracker.current==null && tracker.finished!=null}
        compose.runOnIdle {assertEquals(id,tracker.finished?.id)}
        val archived=runBlocking {tracker.dao.archive().first().single {it.id==id}}
        assertNotNull(archived.end)
        assertEquals(after.gaps,archived.gaps)
        assertEquals(archived.count,runBlocking {tracker.dao.points(id).size})
        marker.delete()
    }
}
