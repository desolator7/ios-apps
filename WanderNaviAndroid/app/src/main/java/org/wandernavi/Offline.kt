package org.wandernavi

import android.graphics.BitmapFactory
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.*
import okhttp3.Request
import org.json.*
import java.io.File
import java.nio.file.*
import kotlin.math.*

const val MAX_PACK=60L*1024*1024
const val MAX_COVERS=8L*1024*1024
data class Tile(val z: Int,val x: Int,val y: Int) {
    val name get()="$z-$x-$y.png"
    val url get()="https://a.tile.opentopomap.org/$z/$x/$y.png"
}
fun corridor(lines: List<List<Geo>>,limit: Int=1200): List<Tile> {
    val result=mutableListOf<Tile>()
    for(z in 12..15) {
        val n=1 shl z
        val level=linkedSetOf<Tile>()
        for(line in lines) {
            if(line.size<2) continue
            var previous: Geo?=null
            for(p in line) {
                require(abs(p.lat)<=85.051129) { "Die Route liegt außerhalb der Karte." }
                val prev=previous ?: p
                val dx=Math.IEEEremainder(prev.lon-p.lon,360.0)*n/360
                val dy=(prev.y()-p.y())*n
                val steps=ceil(hypot(dx,dy)*4).toInt().coerceAtLeast(1)
                val radius=500*n/(40_075_016.69*cos(Math.toRadians(p.lat)))+.125
                for(i in 0 until steps) {
                    val x=(p.lon+180)*n/360+dx*i/steps
                    val y=p.y()*n+dy*i/steps
                    for(tx in floor(x-radius).toInt()..floor(x+radius).toInt())
                        for(ty in max(0,floor(y-radius).toInt())..min(n-1,floor(y+radius).toInt())) {
                            level.add(Tile(z,Math.floorMod(tx,n),ty))
                            if(result.size+level.size>limit) {
                                require(result.isNotEmpty()) { "Die Strecke überschreitet das Kachellimit." }
                                return result
                            }
                        }
                }
                previous=p
            }
        }
        result.addAll(level)
    }
    require(result.isNotEmpty()) { "Die Tour hat keine vollständige Strecke." }
    return result
}

fun File.atomic(data: ByteArray) {
    val temp=File.createTempFile("write-",".part",parentFile)
    try {
        temp.writeBytes(data)
        Files.move(temp.toPath(),toPath(),StandardCopyOption.ATOMIC_MOVE,StandardCopyOption.REPLACE_EXISTING)
    } finally { temp.delete() }
}
data class Pack(val tour: Item,val tiles: List<Tile>,val count: Int,val bytes: Long) {
    val ready get()=count==tiles.size && count>0 && bytes<=MAX_PACK
    val zoom get()=tiles.maxOf { it.z }
}
class OfflineDisk(root: File,scope: String) {
    val dir=File(root,scope.digest())
    val covers=File(dir,"covers")
    private fun manifest(id: Int)=File(dir,"$id.json")
    fun inventory(tour: Item): Pack {
        val tiles=corridor(tour.lines)
        val lengths=tiles.map { File(dir,it.name).length() }
        return Pack(tour,tiles,lengths.count { it>0 },lengths.sum())
    }
    fun list(): List<Pack> = dir.listFiles().orEmpty().filter { it.extension=="json" }.mapNotNull { f ->
        runCatching {
            val item=Item(JSONObject(f.readText()))
            require(item.id>0 && item.detail && manifest(item.id)==f)
            inventory(item)
        }.getOrNull()
    }.sortedBy { it.tour.name }
    fun save(item: Item) {
        require(item.detail && item.id>0)
        dir.mkdirs()
        manifest(item.id).atomic(item.raw.toString().toByteArray())
    }
    fun clean() {
        val all=list()
        val files=dir.listFiles().orEmpty()
        if(files.count { it.extension=="json" }!=all.size) return
        val keep=all.flatMap { it.tiles }.map { it.name }.toSet()
        files.filter { it.extension=="png" && it.name !in keep }.forEach { it.delete() }
        trim(all.mapNotNull { it.tour.cover }.toSet())
    }
    fun remove(item: Item) { check(manifest(item.id).delete()); clean() }
    fun trim(pinned: Set<String>) {
        val paths=pinned.map { it.digest() }.toSet()
        var bytes=0L
        covers.listFiles().orEmpty().filter { it.name !in paths && it.extension!="part" }
            .sortedByDescending { it.lastModified() }.forEach { file->
                bytes+=file.length()
                if(bytes>MAX_COVERS) file.delete()
            }
    }
    suspend fun download(t: Item,progress: (Pack)->Unit,fetch: suspend (Tile)->ByteArray) {
        var pack=inventory(t)
        save(t)
        clean()
        progress(pack)
        for(tile in pack.tiles) {
            currentCoroutineContext().ensureActive()
            val out=File(dir,tile.name)
            if(out.length()>0) continue
            require(dir.usableSpace>10*1024*1024) { "Zu wenig freier Speicher. Bitte später fortsetzen." }
            val image=fetch(tile)
            require(image.isNotEmpty() && pack.bytes+image.size<=MAX_PACK) { "Das Paket überschreitet 60 MiB." }
            currentCoroutineContext().ensureActive()
            out.atomic(image)
            pack=pack.copy(count=pack.count+1,bytes=pack.bytes+image.size)
            progress(pack)
        }
    }
}
private val tileLock=Mutex()
private var lastRequest=0L
private suspend fun tileImage(tile: Tile)=tileLock.withLock {
    delay(500-(android.os.SystemClock.elapsedRealtime()-lastRequest))
    lastRequest=android.os.SystemClock.elapsedRealtime()
    val req=Request.Builder().url(tile.url).header("User-Agent","WanderNavi Android/${BuildConfig.VERSION_NAME}").build()
    transport.newCall(req).execute().use { r ->
        require(r.isSuccessful) { if(r.code==429) "OpenTopoMap begrenzt den Download. Bitte später fortsetzen." else "Kachel nicht verfügbar." }
        val image=r.body!!.bytes()
        val info=BitmapFactory.Options().apply {inJustDecodeBounds=true}
        BitmapFactory.decodeByteArray(image,0,image.size,info)
        require(info.outWidth==256 && info.outHeight==256 && info.outMimeType=="image/png") { "Ungültige Kartenkachel." }
        image
    }
}
/** Keyed by the complete, revision-specific preview URL within one account. */
class CoverCache(private val disk: OfflineDisk) {
    private val lock=Mutex()
    private val pending=mutableMapOf<String,Long>()

    suspend fun load(path: String,pinned: ()->Set<String>,allowed: ()->Boolean,valid: (ByteArray)->Boolean,
                     fetch: suspend ()->ByteArray): File? = lock.withLock {
        val file=File(disk.covers,path.digest())
        if(file.exists()) {
            file.setLastModified(System.currentTimeMillis())
            return@withLock file
        }
        val now=System.currentTimeMillis()
        if(!allowed() || (pending[path] ?: 0)>now) return@withLock null
        val data=try { fetch() } catch (_: java.io.IOException) {null}
        currentCoroutineContext().ensureActive()
        if(!allowed()) return@withLock null
        if(data==null || data.size>256*1024 || !valid(data)) {
            pending[path]=System.currentTimeMillis()+60000
            return@withLock null
        }
        pending.remove(path)
        disk.covers.mkdirs()
        file.atomic(data)
        disk.trim(pinned())
        file
    }
}

class Offline(private val model: WanderModel) {
    private val lock=Mutex()
    private val root=File(model.app.noBackupFilesDir,"offline")
    var disk=OfflineDisk(root,model.scope)
        private set
    var packs by mutableStateOf<List<Pack>>(emptyList())
    var downloading by mutableStateOf<Int?>(null)
    private var job: Job?=null
    private var cache=CoverCache(disk)
    fun find(t: Item?)=packs.firstOrNull { it.tour.id==t?.id && it.tour.revision==t.revision }
    suspend fun restore() {
        job?.cancelAndJoin()
        disk=OfflineDisk(root,model.scope)
        packs=emptyList()
        cache=CoverCache(disk)
        update(disk)
    }
    private suspend fun update(source: OfflineDisk) {
        val all=withContext(Dispatchers.IO) { source.list() }
        if (source===disk) packs=all
    }
    fun pause() { job?.cancel() }
    fun download(t: Item) {
        if(downloading!=null) return
        val source=disk
        downloading=t.id
        job=model.launchTask {
            try {
                withContext(Dispatchers.IO) {
                    lock.withLock {
                        source.download(t,{ pack ->
                            if(source===disk) packs=packs.filterNot { it.tour.id==pack.tour.id }+pack
                        },::tileImage)
                    }
                }
                cover(t)
            } finally {
                withContext(NonCancellable) { update(source); downloading=null }
            }
        }
    }
    fun delete(t: Item)=model.launchTask {
        val source=disk
        withContext(Dispatchers.IO) { lock.withLock {source.remove(t)} }
        update(source)
        if(!model.online && model.selected?.id==t.id) model.selected=null
        if(find(model.active)==null && model.option.number("base")==4) model.set("base",0)
    }
    suspend fun patch(t: Item) {
        if(find(t)==null) return
        val source=disk
        withContext(Dispatchers.IO) { lock.withLock {
            if(source.list().any { it.tour.id==t.id && it.tour.revision==t.revision }) source.save(t)
        } }
        update(source)
        cover(t)
    }
    suspend fun cover(t: Item): File? {
        val path=t.cover ?: return null
        val source=cache
        val server=model.api ?: return null
        return withContext(Dispatchers.IO) {
            source.load(path,{packs.mapNotNull {it.tour.cover}.toSet()},
                {source===cache && server===model.api && model.online && server.canRead},
                {bytes->
                    val info=BitmapFactory.Options().apply {inJustDecodeBounds=true}
                    BitmapFactory.decodeByteArray(bytes,0,bytes.size,info)
                    info.outWidth in 1..2048 && info.outHeight in 1..2048 &&
                        BitmapFactory.decodeByteArray(bytes,0,bytes.size)!=null
                }) {server.bytes(path)}
        }
    }
}
@Composable fun TourCover(m: WanderModel,t: Item) = key(m.scope,t.cover) {
    val image by produceState<android.graphics.Bitmap?>(null,t.cover,m.scope,m.online) {
        if(t.cover==null) return@produceState
        repeat(2) {
            val file=m.offline.cover(t)
            if (file!=null) {
                value=withContext(Dispatchers.IO) {BitmapFactory.decodeFile(file.path)}
                return@produceState
            }
            if (m.online) delay(61000)
        }
    }
    val bitmap=image
    if(bitmap==null || t.cover==null) Thumbnail(m,t)
    else Image(bitmap.asImageBitmap(),t.name,Modifier.size(64.dp,54.dp),contentScale=ContentScale.Crop)
}
@Composable fun OfflineControl(m: WanderModel,t: Item) {
    val store=m.offline
    val pack=store.find(t)
    var confirm by remember { mutableStateOf("") }
    if(pack!=null) Text(if(pack.ready) "Offline bereit · ${pack.count} Kacheln" else "${pack.count} von ${pack.tiles.size} Kacheln")
    Row(horizontalArrangement=Arrangement.spacedBy(6.dp)) {
        if(store.downloading==t.id) OutlinedButton(store::pause) { Text("Pausieren") }
        else if(pack?.ready!=true) OutlinedButton({confirm="download"},enabled=store.downloading==null && m.online) {
            Icon(Icons.Default.Download,null); Text(if(pack==null) "Offline sichern" else "Fortsetzen")
        }
        if(pack!=null) TextButton({confirm="delete"},enabled=store.downloading==null) { Text("Entfernen") }
    }
    if(confirm.isNotEmpty()) {
        val delete=confirm=="delete"
        AlertDialog(onDismissRequest={confirm=""},title={Text(if(delete) "Offline-Paket entfernen?" else "Offline sichern?")},
            text={Text(if(delete) "Die Tour bleibt auf dem Server." else "Bis zu 1.200 Kacheln und 60 MiB. OpenTopoMap erhält den Kartenausschnitt. Eine ältere lokale Version wird ersetzt. Lass die App beim Laden geöffnet.")},
            confirmButton={TextButton({if(delete) store.delete(t) else store.download(t);confirm=""}) {Text(if(delete) "Entfernen" else "Laden")}},
            dismissButton={TextButton({confirm=""}){Text("Abbrechen")}})
    }
}
@Composable fun Packages(m: WanderModel) {
    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp)) {
        Text("Offline-Karten",style=MaterialTheme.typography.titleLarge)
        if(m.offline.packs.isEmpty()) Text("Wähle bei einer Tour „Offline sichern“.")
        for (pack in m.offline.packs) key(pack.tour.id) {
            TextButton({m.select(pack.tour)}) { Text(pack.tour.name) }
            OfflineControl(m,pack.tour)
            HorizontalDivider()
        }
    }
}
