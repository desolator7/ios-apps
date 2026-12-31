package org.wandernavi

import android.graphics.Bitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import androidx.room.Room
import kotlinx.coroutines.runBlocking
import org.junit.*
import org.junit.Assert.*
import java.io.File

class AppTest {
    @get:Rule val compose=createAndroidComposeRule<MainActivity>()
    @Test fun exploreAndSignIn() {
        compose.onNodeWithText("Touren").assertIsDisplayed().performClick()
        compose.onNodeWithText("Server und Anmeldung").performClick()
        compose.onNodeWithText("WanderNavi-Adresse").assertIsDisplayed()
        compose.onNodeWithContentDescription("Zurück").performClick()
        compose.onNodeWithContentDescription("Karten und Ebenen").performClick()
        compose.onNodeWithText("Aktive Route").assertExists()
        compose.onNodeWithContentDescription("Zurück").performClick()
        compose.onNodeWithText("Planer").performClick()
        compose.onNodeWithText("Server und Anmeldung").assertIsDisplayed()
    }
    @Test fun backClosesOnlyTheDisplayedRoute() {
        val model=compose.runOnIdle {
            androidx.lifecycle.ViewModelProvider(compose.activity)[WanderModel::class.java]
        }
        val route=Item(org.json.JSONObject("""{"id":7,"name":"Runde","segments":[{"points":[[11,51],[11.01,51.01]]}]}"""))
        val place=Item(org.json.JSONObject("""{"id":7,"name":"Hütte","lat":51,"lon":11}"""),Kind.PLACE)
        compose.runOnIdle { model.active=route; model.select(place) }
        compose.onNodeWithContentDescription("Details schließen").performClick()
        compose.runOnIdle {
            assertNull(model.selected)
            assertSame(route,model.active)
            model.select(Item(route.raw))
        }
        compose.onNodeWithContentDescription("Zur Tourenliste").performClick()
        compose.runOnIdle {
            assertNull(model.selected)
            assertNull(model.active)
            model.active=route
            model.select(route)
        }
        compose.runOnIdle { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.runOnIdle {
            assertNull(model.selected)
            assertNull(model.active)
        }
    }
    @Test fun offlineHelpIsAvailableWithoutAnAccount() {
        compose.onNodeWithContentDescription("Menü").performClick()
        compose.onNodeWithText("Hilfe").performClick()
        compose.onNodeWithText("Nach einem Abbruch weitergehen").performScrollTo().performClick()
        compose.onNodeWithText("Valhalla",substring=true).performScrollTo().assertIsDisplayed()
    }
    @Test fun databaseRestoresTrackAndPointTogether() = runBlocking {
        val ctx=compose.activity.applicationContext
        val name="instrumentation.db"
        ctx.deleteDatabase(name)
        val t=Track(start=100)
        val f=Fix(t.id,100,51.0,10.0,100.0)
        fun database()=Room.databaseBuilder(ctx,WanderDatabase::class.java,name).build()
        val db=database()
        db.tracks().insert(t)
        db.tracks().record(t.accept(null,f)!!.first,f)
        db.close()
        val next=database()
        assertEquals(1,next.tracks().current()?.count)
        assertEquals(f,next.tracks().points(t.id).single())
        val restored=next.tracks().current()!!.recover(f)
        val (track,fix)=restored.resume(1000).accept(f,f.copy(time=2000,lat=51.001))!!
        next.tracks().record(track,fix)
        next.close()
        val reopened=database()
        assertEquals("Luftlinie",reopened.tracks().current()!!.gaps.single().source)
        assertEquals(2,reopened.tracks().points(t.id).size)
        reopened.close()
        ctx.deleteDatabase(name)
        Unit
    }
    @Test fun savedOfflineTileIsActuallyRendered() {
        val model=compose.runOnIdle {
            androidx.lifecycle.ViewModelProvider(compose.activity)[WanderModel::class.java]
        }
        val tour=Item(org.json.JSONObject("""{"name":"Kacheltest","id":97,"revision":3,
            "segments":[{"points":[[11.0,51.74],[11.001,51.741]]}]}"""))
        val image=Bitmap.createBitmap(256,256,Bitmap.Config.ARGB_8888)
        image.eraseColor(android.graphics.Color.rgb(53,170,134))
        val png=java.io.ByteArrayOutputStream().use {out->
            image.compress(Bitmap.CompressFormat.PNG,100,out)
            out.toByteArray()
        }
        image.recycle()
        val disk=model.offline.disk
        try {
            runBlocking {
                disk.download(tour,{}) {png}
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) {model.offline.restore()}
            }
            compose.runOnIdle {model.select(tour)}
            compose.onNodeWithText("Offline bereit",substring=true).assertExists()
            val device=InstrumentationRegistry.getInstrumentation().uiAutomation
            var hasTile=false
            // Allow recompositions after native MapLibre readiness and file I/O.
            // Sleeping alone leaves the Compose test clock stopped.
            for(attempt in 0..24) {
                Thread.sleep(500)
                compose.waitForIdle()
                val screen=device.takeScreenshot()
                var matches=0
                for(y in screen.height/6..screen.height/2 step 17) {
                    for(x in screen.width/4..screen.width*3/4 step 17) {
                        val pixel=screen.getPixel(x,y)
                        // System overlays can dim an emulator screenshot. Compare the tile's
                        // colour ratios across a large area rather than a single bright pixel.
                        val green=android.graphics.Color.green(pixel)
                        val red=android.graphics.Color.red(pixel)
                        val blue=android.graphics.Color.blue(pixel)
                        if(green in 60..175 && kotlin.math.abs(red*170-53*green)<4*170 &&
                            kotlin.math.abs(blue*170-134*green)<4*170) matches++
                    }
                }
                hasTile=matches>=80
                if(hasTile || attempt==24) {
                    File(compose.activity.getExternalFilesDir(null),"offline.png").outputStream().use {
                        screen.compress(Bitmap.CompressFormat.PNG,100,it)
                    }
                }
                screen.recycle()
                if(hasTile) break
            }
            assertTrue("Offline tile was not rendered",hasTile)
        } finally {disk.remove(tour)}
    }
    @Test fun renderTourAndOfflineControls() {
        compose.runOnIdle {
            val m=androidx.lifecycle.ViewModelProvider(compose.activity)[WanderModel::class.java]
            val t=Item(org.json.JSONObject("""{"name":"Runde im Bodetal","id":13,"revision":7,"distance":12400,"duration":12900,"ascent":420,
                "segments":[{"points":[[11.041,51.74],[11.03,51.725],[11.012,51.731],[11.028,51.744],[11.041,51.74]]}]}"""))
            m.select(t)
        }
        compose.onNodeWithText("Live navigieren").assertIsDisplayed()
        compose.onNodeWithText("Offline sichern").assertExists()
        repeat(24) {
            Thread.sleep(500)
            compose.waitForIdle()
        }
        val device=InstrumentationRegistry.getInstrumentation().uiAutomation
        val file=File(compose.activity.getExternalFilesDir(null),"tour.png")
        val bitmap=device.takeScreenshot()
        file.outputStream().use {bitmap.compress(Bitmap.CompressFormat.PNG,100,it)}
        bitmap.recycle()
    }
}
