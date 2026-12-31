package org.wandernavi

import android.Manifest
import android.content.*
import android.content.pm.PackageManager
import android.hardware.*
import android.location.Location
import android.os.SystemClock
import android.view.Surface
import androidx.activity.compose.*
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.*
import androidx.lifecycle.compose.*
import kotlinx.coroutines.*
import org.json.JSONObject
import java.time.*
import java.time.format.DateTimeFormatter

@Composable fun TrackingAction(m: WanderModel,tour: Item?,compact: Boolean=false) {
    val context=LocalContext.current
    val tracker=m.tracker
    val permission=rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if(context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED) {
            m.problem="Zum Aufzeichnen brauchst du den genauen Standort."
        } else {
            if(tracker.current==null) { m.active=tour?.takeIf { it.navigable };m.along=0.0 }
            tracker.begin(tour,m.scope,m.api?.takeIf { m.online })
            m.following=true;m.panel=0f
        }
    }
    fun begin()=permission.launch(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION,
        Manifest.permission.ACCESS_FINE_LOCATION,Manifest.permission.POST_NOTIFICATIONS))
    val label=when {
        tracker.current!=null -> "Weiter"
        tour?.navigable==true -> "Live navigieren"
        else -> "GPX-Aufzeichnung starten"
    }
    if(compact) IconButton({begin()},enabled=tracker.ready && !tracker.closing) {
        Icon(if(tracker.current==null) Icons.Default.RadioButtonChecked else Icons.Default.PlayArrow,label,tint=pink)
    } else Action(label,Icons.Default.Navigation) {begin()}
}

// A stalled request must not keep the previous markers visible past their lifetime.
private suspend fun WanderModel.watchPositions(server: Api)=coroutineScope {
    var expiry: Job?=null
    while(isActive) {
        val start=SystemClock.elapsedRealtime()
        try {
            val people=server.list("/api/live/positions")
            ensureActive()
            if(server!==api || !online) return@coroutineScope
            expiry?.cancel()
            groupIssue=""
            positions=people.filter {
                val remaining=it.optDouble("remaining")
                (it.optInt("id")!=server.uid || start>=tracker.stoppedAt) &&
                    remaining<=120 && remaining*1000>SystemClock.elapsedRealtime()-start &&
                    it.optDouble("lat") in -90.0..90.0 && it.optDouble("lon") in -180.0..180.0
            }
            expiry=launch {
                while(positions.isNotEmpty()) {
                    val next=positions.minOf { it.getDouble("remaining")*1000 }.toLong()
                    delay((next-(SystemClock.elapsedRealtime()-start)).coerceAtLeast(1))
                    positions=positions.filter { it.getDouble("remaining")*1000>SystemClock.elapsedRealtime()-start }
                }
            }
        } catch(e: CancellationException) {throw e} catch(e: Exception) {
            ensureActive()
            if(server!==api || !online) return@coroutineScope
            expiry?.cancel()
            positions=emptyList()
            groupIssue=(e as? ApiError)?.message ?: "Live-Standorte konnten nicht geladen werden. Prüfe die Verbindung zum Server."
            if(e is ApiError && e.status==401) {
                tracker.stopSharing()
                refresh()
                return@coroutineScope
            }
        }
        delay(15000)
    }
}

@Composable fun LiveEffects(m: WanderModel) {
    val lifecycle=LocalLifecycleOwner.current.lifecycle
    val tracker=m.tracker
    val context=LocalContext.current
    val service=context.getSystemService(SensorManager::class.java)
    val fix=tracker.fix
    val route=m.active
    val course=remember(route) {route?.let(::Course)}
    val server=m.api
    val show=m.page==Page.PEOPLE || (m.page==Page.EXPLORE && m.option.on("group") && m.preview.isEmpty())
    LaunchedEffect(server,m.online) {
        tracker.verifyAudience(server)
        if(m.online) m.launchTask {tracker.sync(m)}
        else tracker.stopSharing()
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { tracker.checkExpiry() }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { m.positions=emptyList() }
    LaunchedEffect(tracker.stoppedAt) {
        if(tracker.stoppedAt>0) m.positions=m.positions.filter { it.optInt("id")!=server?.uid }
    }
    LaunchedEffect(show,server,m.online,lifecycle) {
        m.positions=emptyList()
        m.groupIssue=""
        if(!show || !m.online || server?.uid==null || server.session.rows("groups").isEmpty()) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { m.watchPositions(server) }
    }
    LaunchedEffect(fix,route) {
        m.hit=null
        if(fix==null) return@LaunchedEffect
        val point=Geo(fix.latitude,fix.longitude)
        m.location=point
        if(m.following) m.center(point,maxOf(15.0,m.camera.zoom))
        if(fix.hasBearing() && fix.hasSpeed() && m.direction==null)
            m.direction=heading(null,null,null,null,fix.bearing.toDouble(),fix.speed.toDouble())
        val result=course?.project(point,m.along)
        m.hit=result
        if(result!=null && !result.off(fix.accuracy.toDouble())) m.along=result.distance
        delay((fix.time+30000-System.currentTimeMillis()).coerceAtLeast(0))
        m.hit=null
    }
    val visible=m.page==Page.EXPLORE && m.location!=null
    DisposableEffect(lifecycle,visible) {
        val listener=object:SensorEventListener {
            val rotation=FloatArray(9)
            val aligned=FloatArray(9)
            val attitude=FloatArray(3)
            override fun onAccuracyChanged(sensor: Sensor?,accuracy: Int) {}
            override fun onSensorChanged(e:SensorEvent) {
                SensorManager.getRotationMatrixFromVector(rotation,e.values)
                val axes=when(context.display?.rotation) {
                    Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
                    Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
                    Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
                    else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
                }
                SensorManager.remapCoordinateSystem(rotation,axes.first,axes.second,aligned)
                val magnetic=(Math.toDegrees(SensorManager.getOrientation(aligned,attitude)[0].toDouble())+360)%360
                val p=m.location ?: return
                val delta=GeomagneticField(p.lat.toFloat(),p.lon.toFloat(),0f,System.currentTimeMillis()).declination
                val pos=tracker.fix
                m.direction=heading(m.direction,(magnetic+delta+360)%360,magnetic,
                    if(e.accuracy>0) 0.0 else null,pos?.bearing?.toDouble(),pos?.speed?.toDouble())
            }
        }
        val observer=LifecycleEventObserver { _,event->
            if(visible && event==Lifecycle.Event.ON_RESUME) {
                service.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)?.let {
                    service.registerListener(listener,it,SensorManager.SENSOR_DELAY_UI)
                }
            } else if(event==Lifecycle.Event.ON_PAUSE) service.unregisterListener(listener)
        }
        lifecycle.addObserver(observer)
        onDispose {service.unregisterListener(listener);lifecycle.removeObserver(observer)}
    }
    if(tracker.warning.isNotEmpty()) AlertDialog(onDismissRequest={tracker.warning=""},text={Text(tracker.warning)},
        confirmButton={TextButton({tracker.warning=""}) {Text("OK")}})
    tracker.finished?.let { track-> Assignment(m,track) }
}
@Composable fun RecordingBar(m: WanderModel) {
    val tracker=m.tracker
    val current=tracker.current ?: return
    val active=m.active
    val course=remember(active) { active?.let(::Course) }
    val fix=tracker.fix
    var stop by remember { mutableStateOf(false) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(current.running) {while(current.running!=null){now=System.currentTimeMillis();delay(1000)}}
    Surface(color=MaterialTheme.colorScheme.surfaceContainer) {
        Column(Modifier.fillMaxWidth().padding(8.dp)) {
            if(active!=null && course!=null) {
                Text(active.name,Modifier.clickable { m.select(active) },maxLines=1)
                val next=course.next(m.along)
                val seconds=course.remaining(m.along)
                val arrival=LocalTime.now().plusSeconds(seconds.toLong()).format(DateTimeFormatter.ofPattern("HH:mm"))
                Text(listOfNotNull("${distance(course.length-m.along)} übrig",
                    next?.let { "${it.second} in ${distance(it.first-m.along)}" },if(seconds>0) "Ankunft $arrival" else null)
                    .joinToString(" · "),style=MaterialTheme.typography.bodyMedium,maxLines=2)
            }
            val estimate=when {
                tracker.routing -> "Valhalla berechnet die Lücke …"
                current.interrupted && current.running==null -> "Mit „Weiter“ wird die Lücke geschätzt."
                current.interrupted -> "Warte auf den ersten neuen Standort …"
                else -> current.gapLabel()
            }
            if(estimate!=null) Text(estimate,style=MaterialTheme.typography.bodySmall)
            val gap=m.hit
            if(gap!=null && fix!=null && gap.deviation(fix.accuracy.toDouble())) {
                Text((if(gap.off(fix.accuracy.toDouble())) "Abseits der Route · " else "")+distance(gap.offset)+" Luftlinie zur Route",
                    Modifier.clickable {
                        m.following=false
                        m.move=m.camera.fit(listOf(Geo(fix.latitude,fix.longitude),gap.nearest),19.0)
                    }.padding(vertical=5.dp),color=MaterialTheme.colorScheme.error)
            }
            Text("${duration(current.time(now)/1000.0)} · ${distance(current.totalDistance())} · ↗ ${current.ascent.toInt()} m · "+
                when { current.running==null->"Pausiert";fix==null || now-fix.time>30000->"Warte auf GPS";else->"GPS ±${fix.accuracy.toInt()} m" },
                style=MaterialTheme.typography.bodySmall)
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween,verticalAlignment=Alignment.CenterVertically) {
                if(tracker.audience!=null) TextButton(tracker::stopSharing) { Text("Teilen beenden") }
                else TextButton({m.page=Page.PEOPLE}) {Text("Live teilen")}
                if(active!=null) IconButton({m.plan(active)}) {Icon(Icons.Default.Edit,"Live-Route bearbeiten")}
                if(current.running==null) TrackingAction(m,active,true)
                else IconButton({tracker.pause()}) {Icon(Icons.Default.Pause,"Pause")}
                IconButton({stop=true},enabled=!tracker.closing) {Icon(Icons.Default.Stop,"Aufzeichnung beenden",tint=pink)}
            }
        }
    }
    if(stop) AlertDialog(onDismissRequest={stop=false},title={Text("Aufzeichnung beenden?")},
        text={Text("Die Standortfreigabe endet. Anschließend kannst du die GPX zuordnen oder lokal speichern.")},
        confirmButton={TextButton({stop=false;tracker.pause(true)}){Text("Beenden")}},
        dismissButton={TextButton({stop=false}){Text("Abbrechen")}})
}

@Composable fun Group(m: WanderModel) {
    val tracker=m.tracker
    val api=m.api
    val context=LocalContext.current
    var target by remember(api,m.online,tracker.current?.running) {mutableStateOf<JSONObject?>(null)}
    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp)) {
        Text("Live-Gruppe",style=MaterialTheme.typography.titleLarge)
        if(api?.uid==null) { Text("Bitte melde dich zuerst an.");return@Column }
        if(!m.online) { Text("Für Live-Standorte brauchst du eine Internetverbindung.");return@Column }
        val audience=tracker.audience
        if(audience!=null) {
            val current=api.session.rows("groups").firstOrNull { it.getInt("id")==audience.getInt("id") } ?: audience
            Button(tracker::stopSharing) {Text("Freigabe beenden · ${current.str("name")}")}
        }
        else if(tracker.current?.running==null) Text("Starte eine Aufzeichnung, um deinen Standort zu teilen.")
        else if(api.session.rows("groups").isEmpty()) Text("Dein Konto gehört keiner Gruppe an.")
        else for(g in api.session.rows("groups")) {
            OutlinedButton({target=g},enabled = !tracker.starting) {Text("Mit ${g.str("name")} teilen")}
        }
        HorizontalDivider()
        if(m.groupIssue.isNotEmpty()) Text(m.groupIssue,color=MaterialTheme.colorScheme.error)
        else if(m.positions.isEmpty()) Text("Keine aktuellen Positionen")
        for (p in m.positions) TextButton({
            m.page=Page.EXPLORE;m.set("group",true);m.following=false;m.center(p.geo())
        }) {Text("${p.str("name")} · ${p.str("group")} · ±${p.optInt("accuracy")} m")}
        TextButton({context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT,api.host+"/live/"),"Gruppenansicht teilen"))}) {Text("Link zur Gruppenansicht")}
    }
    target?.let { group ->
        AlertDialog(onDismissRequest={target=null},title={Text("Standort mit „${group.str("name")}“ teilen?")},
            text={Text("Auch neue Mitglieder sehen deinen Namen, deinen genauen Standort und die GPS-Genauigkeit. Diese Freigabe ersetzt eine laufende Freigabe. Sie läuft auch bei gesperrtem Bildschirm und endet bei einer Pause, nach spätestens acht Stunden oder zwei Minuten ohne Aktualisierung.")},
            confirmButton={TextButton({
                target=null
                if(api!=null && api===m.api && m.online) tracker.share(api,group)
            }){Text("Jetzt teilen")}},
            dismissButton={TextButton({target=null}){Text("Abbrechen")}})
    }
}
