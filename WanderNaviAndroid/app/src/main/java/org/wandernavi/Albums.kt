package org.wandernavi

import android.Manifest
import android.content.*
import android.content.pm.PackageManager
import android.graphics.*
import android.net.Uri
import android.provider.MediaStore
import android.provider.MediaStore.Images.Media
import androidx.exifinterface.media.ExifInterface
import kotlinx.coroutines.*
import okhttp3.MultipartBody
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.*
import java.io.File
import java.time.*
import java.time.format.DateTimeFormatter

val radii=linkedMapOf(50 to "50 m",250 to "250 m",1000 to "1 km",5000 to "5 km")
fun assetPath(id: Int)="/api/assets/$id"
fun previewPath(path: String,size: Int):String {
    require(path.matches(Regex("/api/assets/[1-9][0-9]*")) && size in 32..2048)
    return "$path?size=$size"
}
class Photo(val data: JSONObject) {
    val id=data.getInt("id")
    val original=data.getInt("photo_id")
    val path=assetPath(id)
    val point=data.optJSONObject("position")?.geo()
    val exact=data.optJSONObject("position")?.str("source") in setOf("gps","manual")
    val own=data.optBoolean("own")
    val assigned=data.optBoolean("assigned")
    init { require(id>0 && original>0 && (!data.has("url") || data.str("url")==path)) }
}
fun Item.albums(): List<Album> {
    if(kind==Kind.PIN) return emptyList()
    val list=mutableListOf(Album(this,raw,name))
    if(tour) {
        for((i,stop) in stops.withIndex()) if(stop.optInt("id")>0 && stop.str("role")!="shape")
            list+=Album(this,stop,stop.str("name").ifBlank { "Wegpunkt ${i+1}" },"waypoint_id")
        for (v in visits) if(v.optInt("id")>0) list+=Album(this,v,"Begehung ${v.str("date")} · #${v.getInt("id")}","visit_id")
    }
    return list
}
class Album(val parent: Item,val data: JSONObject,val name: String,val field: String="") {
    val key="$field-${data.optInt("id")}"
    val endpoint=parent.path+"/photos"
    val editable=parent.id>0 && (field=="visit_id" || parent.editable)
    val location=if(field=="waypoint_id") data.geo() else parent.center
    val paths=data.strings("photos").filter { Regex("/api/assets/[1-9][0-9]*").matches(it) }
    val pictures=paths.mapNotNull { path->parent.raw.optJSONObject("photo_info")?.optJSONObject(path)?.let {
        runCatching { Photo(it) }.getOrNull()?.takeIf { photo->photo.path==path }
    } }
    val audience=visibility[parent.raw.str("visibility")] ?: "Privat"
    val fields=if(field.isNotEmpty()) mapOf(field to data.getInt("id")) else emptyMap()
    private fun payload(action: String)=JSONObject(fields).put("action",action)
    fun library(mode: String,radius: Int,source: Int?,offset: Int): String {
        require(editable && offset>=0 && radius in radii && mode in listOf("all","mine","tour","place","nearby","route"))
        require((mode!="nearby" || location!=null) && (mode!="route" || parent.tour))
        val params=fields.toMutableMap()
        params[if(parent.tour) "tour_id" else "poi_id"]=parent.id
        if(mode in setOf("tour","place")) {require(source!=null && source>0);params["source_id"]=source}
        return "/api/photos?mode=$mode&offset=$offset&radius=$radius"+params.entries.joinToString("") { "&${it.key}=${it.value}" }
    }
    fun attach(images: List<Photo>): JSONObject {
        require(editable && images.size in 1..100 && images.none {it.assigned} &&
            images.distinctBy { it.original }.size==images.size && images.distinctBy { it.id }.size==images.size)
        return payload("attach").put("photos",JSONArray(images.map {it.id}))
    }
    fun upload(bytes: ByteArray): MultipartBody {
        require(editable && bytes.size in 1..20*1024*1024) { "Die JPEG-Kopie ist leer oder größer als 20 MiB." }
        val builder=MultipartBody.Builder().setType(MultipartBody.FORM)
        for ((key,v) in fields) builder.addFormDataPart(key,v.toString())
        return builder.addFormDataPart("photos","Foto.jpg",bytes.toRequestBody("image/jpeg".toMediaType())).build()
    }
    fun cover(p: Photo)=parent.raw.optInt("thumbnail_photo")==p.id
    fun allowCover(p: Photo)=p in pictures && parent.tour && parent.editable && field!="waypoint_id"
    fun allowDelete(p: Photo)=editable && p in pictures && (field!="" || !parent.tour || p.data.optBoolean("removable",true))
    fun change(action: String,p: Photo,point: Geo?=null,expectedLast: Boolean?=null): JSONObject {
        require(p in pictures && editable)
        when(action) {
            "thumbnail" -> {require(allowCover(p));return json("action" to action,"photo" to if(cover(p)) null else p.id)}
            "delete" -> {
                require(allowDelete(p) && expectedLast!=null)
                return payload(action).put("photo",p.id).put("expected_last",expectedLast)
            }
            "position" -> {
                require(p.own && (point!=null || p.exact))
                return payload(action).put("photo",p.id).put("position",point?.asJson() ?: JSONObject.NULL)
            }
            else -> error("Unbekannte Fotoaktion.")
        }
    }
}
fun Item.summary(): Item {
    if(!tour || !detail) return this
    val excluded=setOf("segments","waypoints","visits","photos","photo_info","original","profile","waypoint_detail")
    val data=JSONObject()
    for(key in raw.keys()) if(key !in excluded) data.put(key,raw.get(key))
    return Item(data)
}

fun Item.containsPhoto(original: Int): Boolean {
    val info=raw.optJSONObject("photo_info") ?: return false
    return info.keys().asSequence().any { info.optJSONObject(it)?.optInt("photo_id")==original }
}

private suspend fun WanderModel.refreshLocations(server: Api,changed: Item,original: Int) {
    // When GPS is removed, each album has its own server-supplied fallback.
    val affected=places.filter { it.path!=changed.path && it.containsPhoto(original) }.toSet()
    if(affected.isNotEmpty()) {
        val fresh=server.list("/api/pois").associateBy { it.getInt("id") }
        if(api!==server) return
        places=places.mapNotNull { old ->
            if(old !in affected) old else fresh[old.id]?.let { Item(it,Kind.PLACE) }
        }
        if(selected in affected) selected=places.find { it.id==selected?.id }
    }
    val routes=(listOfNotNull(active,selected?.takeIf { it.tour })+offline.packs.map { it.tour })
        .distinctBy { it.id to it.revision }.filter { it.path!=changed.path && it.containsPhoto(original) }
    for(route in routes) {
        if(api!==server) return
        val fresh=Item(server.get(route.path))
        if(api!==server) return
        if(route.id!=fresh.id || route.revision!=fresh.revision) continue
        if(active===route) active=fresh
        if(selected===route) selected=fresh
        offline.patch(fresh)
    }
}

suspend fun WanderModel.changedAlbum(server: Api,album: Album,result: JSONObject,moved: Int?=null) {
    val item=Item(result,album.parent.kind)
    require(item.id==album.parent.id)
    if(api!==server) return
    fun matches(p: Item?)=p?.kind==item.kind && p.id==item.id
    if(matches(selected)) selected=item
    if(matches(active) && active?.revision==item.revision) active=item
    if(item.tour) {
        offline.patch(item)
        if(api===server) tours=tours.map {if(matches(it)) item.summary() else it}
    } else places=places.map {if(matches(it)) item else it}
    if(api===server && moved!=null) {
        photos=JSONObject()
        try {
            refreshLocations(server,item,moved)
        } catch(e: java.io.IOException) {
            if(api===server) hint="Einige Aufnahmeorte konnten nicht aktualisiert werden."
        }
    }
    if(api===server && option.on("photos")) loadPhotos()
}

data class DevicePhoto(val uri: Uri,val date: Long?,val point: Geo?)
fun Context.readAllowed()=listOf(Manifest.permission.READ_MEDIA_IMAGES,Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
    .any {checkSelfPermission(it)==PackageManager.PERMISSION_GRANTED}
private fun Context.coordinate(uri: Uri): Geo? {
    if(checkSelfPermission(Manifest.permission.ACCESS_MEDIA_LOCATION)!=PackageManager.PERMISSION_GRANTED) return null
    return runCatching {
        contentResolver.openInputStream(MediaStore.setRequireOriginal(uri))?.use { file->
            ExifInterface(file).latLong?.let {Geo(it[0],it[1])}
        }
    }.getOrNull()
}
class PhotoSearch(album: Album,private val mode: String,private val radius: Int) {
    private val course=if(mode=="route") Course(album.parent.lines) else null
    private val center=if(mode=="route") album.parent.stops.firstOrNull()?.geo() else album.location
    fun includes(point: Geo?): Boolean {
        if(mode=="all") return true
        point ?: return false
        val delta=course?.project(point)?.offset ?: center?.distance(point) ?: return false
        return delta<=radius
    }
}
suspend fun Context.devicePhotos(album: Album,mode: String,radius: Int,offset: Int): Pair<List<DevicePhoto>,Int?> = withContext(Dispatchers.IO) {
    val result=mutableListOf<DevicePhoto>()
    if(!readAllowed()) return@withContext result to null
    val search=PhotoSearch(album,mode,radius)
    var next:Int?=null
    val columns=arrayOf(Media._ID,Media.DATE_TAKEN)
    contentResolver.query(Media.EXTERNAL_CONTENT_URI,columns,null,null,Media.DATE_TAKEN+" DESC, "+Media._ID+" DESC")?.use { rows->
        rows.moveToPosition(offset-1)
        while(rows.moveToNext()) {
            ensureActive()
            val uri=ContentUris.withAppendedId(Media.EXTERNAL_CONTENT_URI,rows.getLong(0))
            val p=if(mode=="all") null else coordinate(uri)
            if(search.includes(p)) result.add(DevicePhoto(uri,rows.getLong(1).takeIf {it>0},p))
            if(result.size>=48 || rows.position>=offset+399) {
                if(!rows.isLast) next=rows.position+1
                break
            }
        }
    }
    result to next
}
suspend fun Context.jpeg(photo: DevicePhoto,share: Boolean)=withContext(Dispatchers.IO) {
    val source=ImageDecoder.createSource(contentResolver,photo.uri)
    val bitmap=ImageDecoder.decodeBitmap(source) { decoder,info,_->
        val side=maxOf(info.size.width,info.size.height)
        if(side>3000) decoder.setTargetSize((info.size.width*3000/side).coerceAtLeast(1),(info.size.height*3000/side).coerceAtLeast(1))
        decoder.allocator=ImageDecoder.ALLOCATOR_SOFTWARE
    }
    val file=File.createTempFile("photo-",".jpg",cacheDir)
    try {
        file.outputStream().use {check(bitmap.compress(Bitmap.CompressFormat.JPEG,90,it))}
        val metadata=ExifInterface(file)
        photo.date?.let { date ->
            val stamp=Instant.ofEpochMilli(date).atOffset(ZoneOffset.UTC).format(DateTimeFormatter.ofPattern("yyyy:MM:dd HH:mm:ss"))
            metadata.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL,stamp)
            metadata.setAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL,"+00:00")
        }
        if(share) coordinate(photo.uri)?.let {metadata.setLatLong(it.lat,it.lon)}
        metadata.saveAttributes()
        file.readBytes()
    } finally {bitmap.recycle();file.delete()}
}
