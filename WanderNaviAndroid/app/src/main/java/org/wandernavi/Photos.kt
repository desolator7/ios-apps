package org.wandernavi

import android.Manifest
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Size
import androidx.activity.compose.*
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import kotlinx.coroutines.*
import org.json.*

private suspend fun Api.image(path: String,size: Int) = withContext(Dispatchers.IO) {
    val data=bytes(previewPath(path,size))
    BitmapFactory.decodeByteArray(data,0,data.size)
}
@Composable private fun Picture(m: WanderModel,path: String?,modifier: Modifier,local: DevicePhoto?=null,large: Boolean=false) {
    val ctx=LocalContext.current
    val api=m.api
    val bitmap by produceState<Bitmap?>(null,path,local,api,large) {
        value=null
        try {
            value=if(local!=null) withContext(Dispatchers.IO) {ctx.contentResolver.loadThumbnail(local.uri,Size(300,300),null)}
            else if(path!=null) api?.image(path,if(large) 1600 else 320) else null
        } catch(e: CancellationException){throw e} catch(_:Exception){value=null}
    }
    Box(modifier.background(MaterialTheme.colorScheme.surfaceVariant),contentAlignment=Alignment.Center) {
        val image=bitmap
        if(image!=null) Image(image.asImageBitmap(),"Foto",Modifier.fillMaxSize(),contentScale=if(large) ContentScale.Fit else ContentScale.Crop)
        else Icon(vector(R.drawable.ic_image),"Bild nicht verfügbar")
    }
}
@Composable fun Preview(m: WanderModel) {
    var index by remember(m.preview){mutableIntStateOf(0)}
    BackHandler {m.preview=emptyList()}
    Column {
        Row(verticalAlignment=Alignment.CenterVertically) {
            IconButton({m.preview=emptyList()}) {Icon(vector(R.drawable.ic_close),"Schließen")}
            Text("${index+1} von ${m.preview.size}",Modifier.weight(1f))
            IconButton({index--},enabled=index>0) {Icon(vector(R.drawable.ic_chevron_left),"Vorheriges Bild")}
            IconButton({index++},enabled=index<m.preview.lastIndex) {Icon(vector(R.drawable.ic_chevron_right),"Nächstes Bild")}
        }
        m.preview.getOrNull(index)?.let { Picture(m,it,Modifier.fillMaxSize(),large=true) }
    }
}

@Composable fun Gallery(m: WanderModel) {
    val item=m.selected ?: return
    val server=m.api ?: return
    val albums=remember(item) {item.albums()}
    var key by remember(item.id) { mutableStateOf("") }
    val album=albums.find {it.key==key} ?: albums.firstOrNull() ?: return
    var add by remember { mutableStateOf(false) }
    var selected by remember(album) { mutableStateOf<Photo?>(null) }
    when {
        add -> {BackHandler {add=false}; AddPhotos(m,server,album) {add=false}}
        selected!=null -> {BackHandler {selected=null}; PhotoActions(m,server,album,selected!!) {selected=null}}
        else -> Column(Modifier.padding(12.dp)) {
            Text("Fotos",style=MaterialTheme.typography.titleLarge)
            Choice("Album",albums.associate {it.key to it.name},album.key){key=it}
            if(album.editable && server.uid!=null) Action("Fotos hinzufügen",vector(R.drawable.ic_add_photo_alternate)){add=true}
            if(album.paths.isEmpty()) Text("In diesem Album sind keine Fotos.")
            LazyVerticalGrid(GridCells.Adaptive(105.dp),contentPadding=PaddingValues(vertical=10.dp)) {
                items(album.paths) {path->
                    val p=album.pictures.find { it.path==path }
                    Box(Modifier.padding(3.dp)) {
                        Picture(m,path,Modifier.fillMaxWidth().aspectRatio(1f).clickable {m.preview=listOf(path)+(album.paths-path)})
                        if(p!=null) {
                            if(album.cover(p)) Icon(vector(R.drawable.ic_star),"Vorschaubild",Modifier.align(Alignment.TopStart).background(navy),tint=gold)
                            if(server.uid!=null) FilledIconButton({selected=p},Modifier.align(Alignment.BottomEnd)) {
                                Icon(vector(R.drawable.ic_more_horiz),"Fotoaktionen")
                            }
                        }
                    }
                }
            }
        }
    }
}
@Composable private fun PhotoActions(m: WanderModel,server: Api,album: Album,p: Photo,close: ()->Unit) {
    var action by remember { mutableStateOf("") }
    var assignments by remember(p) { mutableStateOf<JSONObject?>(null) }
    var expectedLast by remember(p) { mutableStateOf<Boolean?>(null) }
    var target by remember {mutableStateOf<Album?>(null)}
    var root by remember {mutableStateOf<Item?>(null)}
    var position by remember { mutableStateOf(p.point) }
    var busy by remember { mutableStateOf(false) }
    var confirm by remember {mutableStateOf(false)}
    LaunchedEffect(p) {
        try {assignments=server.get(p.path+"/assignments")} catch(_:java.io.IOException) {assignments=null}
    }
    val dest=target ?: album
    fun update() {
        busy=true
        m.launchTask {
            try {
                require(server===m.api)
                val data=if(action=="attach") dest.attach(listOf(p)) else album.change(action,p,position,expectedLast)
                val result=try {
                    server.post(dest.endpoint,data)
                } catch(e: ApiError) {
                    if(e.status!=409 || action!="delete") throw e
                    assignments=null
                    expectedLast=null
                    action=""
                    if(server===m.api) {
                        m.problem="Die Zuordnungen haben sich geändert. Prüfe sie und bestätige das Entfernen erneut."
                        assignments=server.get(p.path+"/assignments")
                    }
                    return@launchTask
                }
                m.changedAlbum(server,dest,result,p.original.takeIf { action=="position" })
                if (server===m.api && dest.parent.path!=album.parent.path)
                    m.changedAlbum(server,album,server.get(album.parent.path))
                close()
            } finally {busy=false}
        }
    }
    Column(Modifier.verticalScroll(rememberScrollState()).padding(14.dp)) {
        TextButton(close){Text("Zurück zum Album")}
        Picture(m,p.path,Modifier.fillMaxWidth().height(220.dp).clickable {m.preview=listOf(p.path)},large=true)
        Text(p.data.str("taken_at").take(10))
        Text("Zuordnungen",style=MaterialTheme.typography.titleMedium)
        val links=assignments
        if(links==null) Text("Zuordnungen nicht verfügbar.")
        else for(link in links.rows("items")) Text(link.str("name")+" · "+visibility[link.str("visibility")].orEmpty())
        fun choose(type: String) {action=type;target=null;confirm=true}
        if(album.allowCover(p)) TextButton({choose("thumbnail")},enabled=!busy) {
            Text(if(album.cover(p)) "Nur Karte verwenden" else "Als Vorschaubild verwenden")
        }
        if(album.editable && p.own) {
            TextButton({action="position";target=null},enabled=!busy){Text("Aufnahmeort ändern")}
            if(p.exact) TextButton({position=null;choose("position")},enabled=!busy){Text("Aufnahmeort entfernen")}
            if(action=="position") {
                val center=position ?: album.location ?: m.camera.target
                var camera by remember {mutableStateOf(Camera(center,15.0))}
                Box(Modifier.fillMaxWidth().height(270.dp)) {
                    TileMap(0,camera,null,listOfNotNull(position?.let {Pin(it,"●",pink)}),emptyList(),onMove={camera=it},onPoint={position=it})
                }
                TextButton({confirm=true},enabled=position!=null && !busy){Text("Markierten Ort übernehmen")}
            }
        }
        if(album.parent.editable) {
            TextButton({action="attach";target=null},enabled=!busy){Text("Auch zuordnen")}
            if(action=="attach") {
                val all=m.tours+m.places.filter {it.editable}
                var query by remember { mutableStateOf("") }
                OutlinedTextField(query,{query=it},label={Text("Tour oder Ort suchen")})
                Choice("Ziel auswählen",all.filter {it.name.contains(query,true)}.associate {it.path to it.name},root?.path.orEmpty()) { path->
                    m.launchTask {
                        val t=all.first {it.path==path}
                        val full=Item(server.get(t.path),t.kind)
                        require(full.id==t.id)
                        root=full;target=null
                    }
                }
                val choices=root?.albums()?.filter {it.editable && (it.parent.path!=album.parent.path || it.key!=album.key)}.orEmpty()
                if(choices.isNotEmpty()) Choice("Zielalbum",choices.associate {it.key to it.name},target?.key.orEmpty()) {k->
                    target=choices.first {it.key==k};confirm=true
                }
            }
        }
        val last=links?.opt("last") as? Boolean
        if(album.allowDelete(p)) TextButton({
            expectedLast=last
            choose("delete")
        },enabled=last!=null && !busy){Text("Aus Album entfernen")}
    }
    if(confirm) {
        val title=when(action) {
            "delete" -> if(expectedLast==true) "Letzte Zuordnung entfernen und Foto endgültig löschen?" else "Foto aus diesem Album entfernen?"
            "position" -> "Aufnahmeort in allen Galerien ändern?"
            "attach" -> "Foto auch „${dest.name}“ zuordnen?"
            else -> "Tourvorschau ändern?"
        }
        AlertDialog(onDismissRequest={confirm=false},title={Text(title)},text={Text("Sichtbarkeit · ${dest.audience}")},
            confirmButton={TextButton({confirm=false;update()}){Text("Bestätigen")}},
            dismissButton={TextButton({confirm=false;position=p.point}){Text("Abbrechen")}})
    }
}
@Composable private fun AddPhotos(m: WanderModel,server: Api,album: Album,close: ()->Unit) {
    val ctx=LocalContext.current
    var device by remember {mutableStateOf(false)}
    var mode by remember {mutableStateOf("all")}
    var radius by remember {mutableIntStateOf(250)}
    var source by remember {mutableStateOf<Int?>(null)}
    var offset by remember {mutableIntStateOf(0)}
    var next by remember {mutableStateOf<Int?>(null)}
    var gps by remember {mutableStateOf(false)}
    var epoch by remember {mutableIntStateOf(0)}
    var remote by remember {mutableStateOf<List<Photo>>(emptyList())}
    var local by remember {mutableStateOf<List<DevicePhoto>>(emptyList())}
    val chosen=remember {mutableStateListOf<Photo>()}
    val files=remember {mutableStateListOf<DevicePhoto>()}
    var loading by remember {mutableStateOf(false)}
    var busy by remember {mutableStateOf(false)}
    var confirm by remember {mutableStateOf(false)}
    var message by remember {mutableStateOf("")}
    val permission=rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {epoch++}
    LifecycleResumeEffect(device) {if(device){epoch++;files.clear()};onPauseOrDispose {}}
    val spatial=mode in setOf("nearby","route")
    val sources=if(mode=="tour") m.tours else m.places
    LaunchedEffect(device,mode,radius,source,offset,epoch) {
        next=null;message="";local=emptyList();remote=emptyList();loading=false
        if(mode in setOf("tour","place") && source==null) return@LaunchedEffect
        if(device && !ctx.readAllowed()) {message="Wähle die Fotos aus, die WanderNavi durchsuchen darf.";return@LaunchedEffect}
        loading=true
        try {
            if(device) {
                val page=ctx.devicePhotos(album,mode,radius,offset)
                local=page.first;next=page.second
            } else {
                val page=server.get(album.library(mode,radius,source,offset))
                remote=page.rows("items").map {Photo(it)}
                if(!page.isNull("next")) next=page.getInt("next")
            }
            if(local.isEmpty() && remote.isEmpty()) message=if(device && spatial)
                "Keine Treffer. Prüfe die Freigabe der Aufnahmeorte oder wähle „Alle Fotos“." else "Keine Treffer"
        } catch(e: CancellationException){throw e} catch(e:Exception){message="Fotos konnten nicht geladen werden."}
        finally {loading=false}
    }
    val count=chosen.size+files.size
    Column(Modifier.padding(horizontal=14.dp)) {
        Row {
            TextButton(close,enabled=!busy){Text("Zurück")}
            Choice("Quelle",mapOf("server" to "WanderNavi","device" to "Gerät"),if(device) "device" else "server") {
                device=it=="device";mode="all";offset=0;files.clear();chosen.clear();source=null
            }
        }
        if(device) TextButton({
            permission.launch(arrayOf(Manifest.permission.READ_MEDIA_IMAGES,Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED,
                Manifest.permission.ACCESS_MEDIA_LOCATION))
        }) {Text("Fotofreigabe ändern")}
        val modes=linkedMapOf("all" to "Alle Fotos")
        if(album.location!=null) modes["nearby"]="Im Umkreis"
        if(album.parent.tour) modes["route"]="Entlang der Tour"
        if(!device) modes.putAll(mapOf("mine" to "Meine Fotos","tour" to "Aus Tour","place" to "Von Ort"))
        Row {
            Choice("Suche",modes,mode){mode=it;source=null;offset=0}
            if(spatial) Choice("Umkreis",radii.mapKeys {it.key.toString()},radius.toString()){radius=it.toInt();offset=0}
        }
        if(mode in setOf("tour","place")) Choice("Quelle auswählen",sources.filter {it.editable}.associate {it.id.toString() to it.name},
            source?.toString().orEmpty()){source=it.toInt();offset=0}
        if(loading || busy) LinearProgressIndicator()
        if(message.isNotEmpty()) Text(message)
        LazyVerticalGrid(GridCells.Adaptive(98.dp),modifier=Modifier.weight(1f)) {
            items(if(device) local.size else remote.size) { i->
                val file=local.getOrNull(i)
                val photo=remote.getOrNull(i)
                val exists=photo?.assigned==true
                val isSelected=if(device) file in files else chosen.any {it.original==photo?.original}
                Box(Modifier.padding(3.dp)) {
                    Picture(m,photo?.path,Modifier.fillMaxWidth().aspectRatio(1f).clickable(!busy && !exists) {
                        if(isSelected) {files.remove(file);chosen.removeAll {it.original==photo?.original}}
                        else if(count<100) {if(device && file!=null) files.add(file) else if(photo!=null) chosen.add(photo)}
                    },file)
                    if(exists || isSelected) Icon(vector(R.drawable.ic_check_circle),if(exists)"Bereits zugeordnet" else "Ausgewählt",
                        Modifier.background(navy),tint=if(exists) androidx.compose.ui.graphics.Color.LightGray else gold)
                }
            }
        }
        Row {
            if(offset>0) TextButton({offset=0}) {Text("Anfang")}
            next?.let { n->TextButton({offset=n}) {Text("Weitere Fotos")} }
        }
        if(device) Toggle("Aufnahmeort mitsenden",gps){gps=!gps}
        if(count>0 && !busy) Action("$count Fotos hinzufügen",vector(R.drawable.ic_add_photo_alternate)){confirm=true}
    }
    if(confirm) AlertDialog(onDismissRequest={confirm=false},title={Text("$count Fotos zu „${album.name}“ hinzufügen?")},
        text={Text("Sichtbarkeit · ${album.audience}. "+if(device && !gps) "Die JPEG-Kopien enthalten keine GPS-Daten."
            else "Wer das Album sehen kann, sieht auch die verfügbaren Aufnahmeorte.")},
        confirmButton={TextButton({
            confirm=false;busy=true
            val selectedFiles=files.toList()
            val images=chosen.toList()
            val withGps=gps
            m.launchTask {
                try {
                    require(m.api===server)
                    if(images.isNotEmpty()) m.changedAlbum(server,album,server.post(album.endpoint,album.attach(images)))
                    for(file in selectedFiles) {
                        val body=album.upload(ctx.jpeg(file,withGps))
                        require(m.api===server)
                        val updated=JSONObject(String(server.bytes(album.endpoint,body)))
                        files.remove(file)
                        m.changedAlbum(server,album,updated)
                    }
                    close()
                } finally {busy=false}
            }
        }) {Text("Bestätigen")}},dismissButton={TextButton({confirm=false}) {Text("Abbrechen")}})
}
