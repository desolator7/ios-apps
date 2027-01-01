package org.wandernavi

import android.Manifest
import android.app.*
import android.content.*
import android.content.pm.*
import android.location.*
import android.os.*
import androidx.compose.runtime.*
import androidx.core.app.NotificationCompat
import androidx.room.Room
import androidx.compose.runtime.snapshots.Snapshot
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*
import org.json.JSONObject
import java.io.File

class WanderApp: Application() {
    val tracker by lazy { Tracker(this) }
}
class Tracker(private val app: Application) {
    val dao=Room.databaseBuilder(app,WanderDatabase::class.java,"tracks.db").build().tracks()
    private val worker=CoroutineScope(SupervisorJob()+Dispatchers.Main.immediate)
    private val serialize=Mutex()
    val uploads=RecordingUploads(dao)
    private val navigationDisk=NavigationDisk(File(app.noBackupFilesDir,"navigation"))
    var navigation by mutableStateOf<LiveRoute?>(null)
        private set
    private var checkpointFailed=false
    var current by mutableStateOf<Track?>(null)
        private set
    var ready by mutableStateOf(false)
    var finished by mutableStateOf<Track?>(null)
    var fix by mutableStateOf<Location?>(null)
    val points=mutableStateListOf<Fix>()
    var warning by mutableStateOf("")
    private var routingApi: Api?=null
    private var routingJob: Job?=null
    var routing by mutableStateOf(false)
        private set
    var closing by mutableStateOf(false)
        private set
    private var service: TrackingService?=null
    private var sharing: Api?=null
    private var handle: String?=null
    private var timeout: Job?=null
    private var deadline=0L
    private var expires=0L
    private var lastSent=0L
    private var sending=false
    var starting by mutableStateOf(false)
        private set
    var stoppedAt by mutableLongStateOf(0L)
        private set
    var audience by mutableStateOf<JSONObject?>(null)
        private set
    init {
        run {
            val t=dao.current()
            if(t!=null) {
                val list=dao.points(t.id)
                points.addAll(list)
                val restored=t.recover(list.lastOrNull())
                dao.update(restored)
                navigation=withContext(Dispatchers.IO) {
                    restored.originScope?.let { navigationDisk.restore(restored,it) }
                }
                current=restored
            } else withContext(Dispatchers.IO) { navigationDisk.clear() }
            ready=true
        }
    }
    private fun run(action: suspend ()->Unit)=worker.launch {
        try {serialize.withLock { action() }} catch(e: Exception) {
            warning="Die Aufzeichnung konnte nicht gespeichert werden. Prüfe den freien Speicher."
            stopSharing()
            service?.stopSelf()
            current=current?.pause(System.currentTimeMillis())
        }
    }
    fun activate(scope: String,item: Item?) {
        val track=current
        if(track!=null && scope!=track.originScope) return
        val old=navigation?.takeIf { it.scope==scope }
        val next=item?.let { old?.withDetails(it) ?: LiveRoute(scope,it) }
        navigation=next
        if(track!=null) run {
            if(track.id==current?.id && next===navigation) checkpoint(track)
        }
    }

    private suspend fun checkpoint(track: Track?) {
        val nav=navigation?.takeIf { it.scope==track?.originScope && it.item.detail && it.item.navigable }
        val distance=nav?.along
        try {
            withContext(Dispatchers.IO) {
                if(track==null || nav==null || distance==null) navigationDisk.clear()
                else navigationDisk.save(track,nav,distance)
            }
            checkpointFailed=false
        } catch(e: java.io.IOException) {
            // A navigation cache failure must not stop Room recording measured points.
            if(!checkpointFailed) warning="Die aktive Route konnte nicht gespeichert werden. Die GPX wird weiter aufgezeichnet."
            checkpointFailed=true
        }
    }

    fun begin(item: Item?,scope: String,server: Api?) {
        if(!ready || closing || current?.running!=null) return
        val initial=item?.takeIf { !scope.endsWith("#guest") }
        val snapshot=initial?.let { t-> json("id" to t.id,"name" to t.name,"revision" to t.revision,
            "activity" to t.raw.str("activity"),"segments" to org.json.JSONArray(),"visits" to t.raw.optJSONArray("visits")) }
        run {
            val old=current
            if(old?.running!=null) return@run
            val track=old?.resume(System.currentTimeMillis()) ?: Track(originScope=scope,original=snapshot?.toString())
            if(old==null) dao.insert(track) else dao.update(track)
            current=track
            routingApi=server?.takeIf {it.uid!=null && it.scope==track.originScope}
            app.startForegroundService(Intent(app,TrackingService::class.java))
            if(old==null) checkpoint(track)
        }
    }
    fun connected(s: TrackingService) {service=s}
    fun disconnected(s: TrackingService) {
        if(s===service) {
            service=null
            if(current?.running!=null) pause(interrupted=true)
        }
    }
    fun pause(stop: Boolean=false,interrupted: Boolean=false) {
        if(stop && routing && !closing) {
            closing=true
            pause()
            worker.launch {
                routingJob?.join()
                closing=false
                pause(true)
            }
            return
        }
        stopSharing()
        run {
            val track=current ?: return@run
            val now=System.currentTimeMillis()
            val next=if(interrupted) track.recover(points.lastOrNull())
                else track.pause(now).copy(end=now.takeIf {stop})
            if(stop && next.count==0) dao.remove(next) else dao.update(next)
            // The archive chooser and the recording bar must observe the same transition.
            Snapshot.withMutableSnapshot {
                fix=null
                if(stop) {
                    points.clear()
                    finished=next.takeIf {it.count>0}
                }
                current=if(stop) null else next
            }
            if(stop) {
                routingApi=null
                checkpoint(null)
            }
            service?.stopSelf()
        }
    }
    fun receive(location: Location) {
        run {
            val track=current ?: return@run
            val sample=Fix(track.id,location.time,location.latitude,location.longitude,
                location.altitude.takeIf { location.hasAltitude() })
            if(track.running==null || location.time<track.running || !location.hasAccuracy() ||
                !sample.fresh(System.currentTimeMillis(),fix?.time ?: 0L,location.accuracy.toDouble())) return@run
            track.accept(points.lastOrNull(),sample)?.let { (next,row)->
                dao.record(next,row)
                Snapshot.withMutableSnapshot {
                    points.add(row)
                    current=next
                }
                if(next.gaps.size>track.gaps.size) route(next,next.gaps.last())
            }
            val nav=navigation
            if(nav!=null && nav.scope==track.originScope && nav.advance(sample.point(),location.accuracy.toDouble()))
                checkpoint(track)
            fix=location
            send(location)
        }
    }
    private fun route(track: Track,gap: Gap) {
        val server=routingApi?.takeIf {it.scope==track.originScope} ?: return
        routing=true
        routingJob=worker.launch {
            try {
                val activity=track.original?.let { JSONObject(it).str("activity") }.orEmpty()
                val response=server.post("/api/route",gap.request(activity))
                val resolved=withContext(Dispatchers.Default) {gap.resolve(response)}
                if(!resolved.routed) return@launch
                serialize.withLock {
                    val latest=current?.takeIf {it.id==track.id && it.gaps.lastOrNull()==gap} ?: return@withLock
                    val next=latest.copy(gaps=latest.gaps.dropLast(1)+resolved)
                    dao.update(next)
                    current=next
                }
            } catch(e: CancellationException) {throw e}
            catch(_: Exception) {
                // The straight connection was committed atomically with the first new fix.
            } finally {routing=false}
        }
    }
    fun verifyAudience(api: Api?) {
        if(api?.scope!=routingApi?.scope) routingApi=null
        val group=audience ?: return
        if(api?.scope!=sharing?.scope || api?.session?.rows("groups")?.none { it.optInt("id")==group.optInt("id") }!=false) stopSharing()
        else checkExpiry()
    }
    fun share(server: Api,group: JSONObject) {
        if(starting || audience!=null || current?.running==null || server.uid==null || group !in server.session.rows("groups")) return
        starting=true
        sharing=server
        audience=group
        worker.launch {
            val start=SystemClock.elapsedRealtime()
            try {
                val liveHandle=server.post("/api/live/start",json("group" to group.getInt("id"),
                    "expected_user_id" to server.uid)).getString("handle")
                if(audience!==group || sharing!==server || current?.running==null) {
                    if(audience===group) stopSharing()
                    server.post("/api/live/stop",json("handle" to liveHandle,"expected_user_id" to server.uid))
                    return@launch
                }
                handle=liveHandle
                deadline=start+8*3600*1000L
                schedule(start)
                fix?.let { send(it) }
            } catch(e: Exception) {
                if(audience===group) {
                    warning="Freigabe konnte nicht starten. "+((e as? ApiError)?.message ?: "Prüfe die Verbindung zum Server.")
                    stopSharing()
                }
            } finally {starting=false}
        }
    }
    fun checkExpiry() {
        if(handle==null || SystemClock.elapsedRealtime()<expires) return
        warning=if(expires==deadline) "Die Freigabe ist nach acht Stunden abgelaufen."
            else "Zwei Minuten ohne aktuelle Position. Die Freigabe ist abgelaufen."
        stopSharing()
    }
    private fun schedule(start: Long) {
        timeout?.cancel()
        expires=minOf(deadline,start+120000)
        timeout=worker.launch {delay(expires-SystemClock.elapsedRealtime());checkExpiry()}
    }
    private fun send(pos: Location) {
        checkExpiry()
        val server=sharing ?: return
        val key=handle ?: return
        val start=SystemClock.elapsedRealtime()
        if(sending || current?.running==null || (lastSent>0 && start-lastSent<15000) || System.currentTimeMillis()-pos.time>30000) return
        sending=true
        worker.launch {
            try {
                val reply=server.post("/api/live/update",json("handle" to key,"expected_user_id" to server.uid,
                    "lat" to pos.latitude,"lon" to pos.longitude,"accuracy" to pos.accuracy))
                require(reply.getBoolean("ok"))
                if(handle!=key) return@launch
                checkExpiry()
                if(handle==key) {lastSent=SystemClock.elapsedRealtime();schedule(start)}
            } catch(e: Exception) {
                if(handle==key) {
                    if(e is ApiError && e.status==404) {
                        warning="Die Standortfreigabe ist nicht mehr aktiv."
                        stoppedAt=SystemClock.elapsedRealtime()
                        handle=null
                    } else warning="Freigabe beendet. "+((e as? ApiError)?.message ?: "Prüfe die Verbindung zum Server.")
                    stopSharing()
                }
            } finally {sending=false}
        }
    }
    fun stopSharing() {
        val server=sharing
        val key=handle
        timeout?.cancel()
        audience=null;sharing=null;handle=null;lastSent=0L
        if(server!=null && key!=null) worker.launch {
            // Ignore our own marker in reads started before the stop completes.
            stoppedAt=Long.MAX_VALUE
            try {require(server.post("/api/live/stop",json("handle" to key,"expected_user_id" to server.uid)).getBoolean("ok"))}
            catch(e: Exception) {
                if((e as? ApiError)?.status!=404 && audience==null && warning.isEmpty())
                    warning="Senden gestoppt. Die letzte Position kann noch bis zu zwei Minuten sichtbar sein."
            } finally {stoppedAt=SystemClock.elapsedRealtime()}
        }
    }
}

class TrackingService: Service(),LocationListener {
    private val tracker get()=(application as WanderApp).tracker
    private val manager get()=getSystemService(LocationManager::class.java)
    override fun onBind(intent: Intent?)=null
    override fun onStartCommand(intent: Intent?,flags: Int,startId: Int): Int {
        if(intent?.action=="pause") {tracker.pause();return START_NOT_STICKY}
        if(tracker.current?.running==null) {stopSelf();return START_NOT_STICKY}
        tracker.connected(this)
        try {
            val channel="tracking"
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(channel,"GPX-Aufzeichnung",NotificationManager.IMPORTANCE_LOW))
            val open=PendingIntent.getActivity(this,0,Intent(this,MainActivity::class.java),PendingIntent.FLAG_IMMUTABLE)
            val pause=PendingIntent.getService(this,1,Intent(this,TrackingService::class.java).setAction("pause"),PendingIntent.FLAG_IMMUTABLE)
            val notification=NotificationCompat.Builder(this,channel).setSmallIcon(android.R.drawable.ic_menu_mylocation)
                .setContentTitle("WanderNavi zeichnet deine Strecke auf").setContentIntent(open)
                .setOngoing(true).addAction(0,"Pause",pause).build()
            startForeground(12,notification,ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            if(checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED ||
                !manager.isProviderEnabled(LocationManager.GPS_PROVIDER)) throw SecurityException()
            manager.requestLocationUpdates(LocationManager.GPS_PROVIDER,2000L,0f,this,Looper.getMainLooper())
        } catch(e: Exception) {unavailable()}
        return START_NOT_STICKY
    }
    private fun unavailable() {
        tracker.warning="GPS-Aufzeichnung pausiert. Prüfe Standort und Berechtigungen."
        tracker.pause()
    }
    override fun onProviderDisabled(provider: String) { unavailable() }
    override fun onLocationChanged(location: Location) {tracker.receive(location)}
    override fun onDestroy() {
        manager.removeUpdates(this)
        tracker.disconnected(this)
        super.onDestroy()
    }
}
