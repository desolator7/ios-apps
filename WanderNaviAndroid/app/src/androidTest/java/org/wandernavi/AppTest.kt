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
    @Test fun renderTourAndOfflineControls() {
        compose.runOnIdle {
            val m=androidx.lifecycle.ViewModelProvider(compose.activity)[WanderModel::class.java]
            val t=Item(org.json.JSONObject("""{"name":"Runde im Bodetal","id":13,"revision":7,"distance":12400,"duration":12900,"ascent":420,
                "segments":[{"points":[[11.041,51.74],[11.03,51.725],[11.012,51.731],[11.028,51.744],[11.041,51.74]]}]}"""))
            m.select(t)
        }
        compose.onNodeWithText("Live navigieren").assertIsDisplayed()
        compose.onNodeWithText("Offline sichern").assertExists()
        Thread.sleep(12000)
        val device=InstrumentationRegistry.getInstrumentation().uiAutomation
        val file=File(compose.activity.getExternalFilesDir(null),"tour.png")
        val bitmap=device.takeScreenshot()
        file.outputStream().use {bitmap.compress(Bitmap.CompressFormat.PNG,100,it)}
        bitmap.recycle()
    }
}
