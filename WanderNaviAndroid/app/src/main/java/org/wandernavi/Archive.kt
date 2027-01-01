package org.wandernavi

import android.content.*
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import kotlinx.coroutines.*
import org.json.JSONObject
import java.io.File

@Composable fun Assignment(m: WanderModel,t: Track) {
    val tracker=m.tracker
    val current=m.scope
    val api=m.api
    var confirm by remember { mutableStateOf(false) }
    var target by remember(current) { mutableStateOf(t.original?.takeIf { t.originScope==current }?.let { Item(JSONObject(it)) }) }
    var visit by remember(current) { mutableStateOf<Int?>(null) }
    var search by remember { mutableStateOf("") }
    var selecting by remember { mutableStateOf(false) }
    var discard by remember { mutableStateOf(false) }
    val chosen=target
    fun close() {tracker.finished=null}
    AlertDialog(onDismissRequest={ close() },title={Text("GPX-Aufzeichnung · ${t.day}")},text={
        Column(Modifier.verticalScroll(rememberScrollState())) {
            Text("${distance(t.totalDistance())} · ${duration(t.elapsed/1000.0)}")
            t.gapLabel()?.let {Text(it)}
            when {
                discard->Text("Diese Aufnahme dauerhaft vom Gerät löschen?")
                !t.usable->Text("Die Spur enthält noch keinen Abschnitt mit mindestens zwei Punkten.")
                api?.uid==null->Text("Zur Zuordnung melde dich später unter „Server und Anmeldung“ an.")
                confirm && chosen!=null->Text("Private GPX mit dem Konto ${api.user?.str("name")} auf ${api.host} der Tour „${chosen.name}“ zuordnen? "+
                    if(visit==null) "Eine neue Begehung vom ${t.day} entfernt die Tour aus „Geplant“." else "Die Begehung #$visit erhält diese Spur.")
                else->{
                    Text("${api.user?.str("name")} · ${api.host}")
                    OutlinedButton({selecting=!selecting}) {Text(chosen?.name ?: "Tour auswählen")}
                    if(selecting) {
                        OutlinedTextField(search,{search=it},label={Text("Tour suchen")},singleLine=true)
                        val tours=(m.offline.packs.map {it.tour}+m.tours).distinctBy { it.id }
                        for (item in tours.filter { it.name.contains(search,true) }.take(50)) {
                            TextButton({
                                m.launchTask {
                                    val detail=if(m.online) Item(api.get(item.path)) else item
                                    require(detail.detail && detail.id==item.id && current==m.scope) { "Die Tour ist offline nicht verfügbar." }
                                    target=detail;visit=null;selecting=false
                                }
                            }) {Text(item.name)}
                        }
                    } else if(chosen!=null) {
                        val entries=mapOf("" to "Neue Begehung · ${t.day}")+chosen.visits.filter { it.isNull("track") }.associate {
                            it.str("id") to "${it.str("date")} · #${it.optInt("id")}" }
                        Choice("Begehung",entries,visit?.toString().orEmpty()) {visit=it.toIntOrNull()}
                    }
                }
            }
        }
    },confirmButton={
        Column {
            if(discard) TextButton({m.launchTask {tracker.uploads.edit(t,true); close()}}){Text("Endgültig löschen")}
            else if(chosen!=null && t.usable && api?.uid!=null && !selecting) Button({
                if(!confirm) confirm=true else m.launchTask {
                    require(m.scope==current)
                    tracker.uploads.edit(t.assign(current,chosen,visit))
                    close()
                }
            }) {Text(if(confirm) "Zuordnen" else "Tour zuordnen")}
            if(!discard && !confirm) {
                TextButton({close()}) { Text("GPX unzugeordnet speichern") }
                TextButton({discard=true}) { Text("Verwerfen") }
            }
        }
    },dismissButton={if(confirm || discard) TextButton({confirm=false;discard=false}){Text("Zurück")}})
}
@Composable fun Archive(m: WanderModel) {
    val tracker=m.tracker
    val ctx=LocalContext.current
    val records by remember {tracker.dao.archive()}.collectAsState(initial=emptyList())
    var delete by remember {mutableStateOf<Track?>(null)}
    var opened by remember {mutableStateOf<String?>(null)}
    var export by remember {mutableStateOf<Track?>(null)}
    val save=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/gpx+xml")) { uri->
        val item=export
        if(uri!=null && item!=null) m.launchTask {
            withContext(Dispatchers.IO) {ctx.contentResolver.openOutputStream(uri)!!.use { it.write(gpx(tracker.dao.points(item.id),item.gaps)) }}
        }
        export=null
    }
    LazyColumn(Modifier.padding(14.dp)) {
        item {Text("GPX-Aufzeichnungen",style=MaterialTheme.typography.titleLarge)}
        if(records.isEmpty()) item {Text("Keine gespeicherten Aufzeichnungen")}
        items(records,key={it.id}) { t->
            val same=m.scope==t.owner
            val unlocked=t.id!=tracker.uploads.uploading
            TextButton({opened=if(opened==t.id) null else t.id}) {Text(if(opened==t.id) "Karte schließen" else "Spur auf Karte anzeigen")}
            if(opened==t.id) TrackMap(m,t)
            Text("${t.day} · ${distance(t.totalDistance())} · ${duration(t.elapsed/1000.0)}",style=MaterialTheme.typography.titleMedium)
            t.gapLabel()?.let {Text(it)}
            Text(when {
                !unlocked -> "Übertragung läuft"
                t.state.isBlank() -> "Unzugeordnet"
                !same -> "Anderem Konto zugeordnet"
                t.state=="pending" -> "Übertragung vorgemerkt · ${t.title}"
                t.state=="review" -> "${t.title} · ${t.issue}"
                else -> "Übertragen · ${t.title}"
            })
            if(unlocked && same && t.state=="pending") {
                TextButton({m.launchTask {m.refresh()}}) {Text("Erneut versuchen")}
            }
            if(unlocked && same && t.state in listOf("pending","review")) TextButton({
                m.launchTask {tracker.uploads.edit(t.copy(owner=null,target=null,visit=null,title=null,revision=null,state="",issue=""))}
            }) {Text("Übertragung abbrechen")}
            if(unlocked && (t.state=="" || same && t.state=="review"))
                TextButton({tracker.finished=t}) { Text(if(t.state=="review") "Zuordnung prüfen" else "Tour zuordnen") }
            Row {
                TextButton({
                    m.launchTask {
                        val file=withContext(Dispatchers.IO) {
                            val dir=File(ctx.cacheDir,"exports").apply {mkdirs()}
                            dir.listFiles()?.filter { System.currentTimeMillis()-it.lastModified()>86400000 }?.forEach {it.delete()}
                            File(dir,t.id+".gpx").apply {atomic(gpx(tracker.dao.points(t.id),t.gaps))}
                        }
                        val uri=FileProvider.getUriForFile(ctx,ctx.packageName+".tracks",file)
                        ctx.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("application/gpx+xml")
                            .putExtra(Intent.EXTRA_STREAM,uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),"GPX teilen"))
                    }
                }) {Text("GPX teilen")}
                TextButton({export=t;save.launch("WanderNavi-${t.day}.gpx")}){Text("Sichern")}
                TextButton({delete=t},enabled=unlocked) {Text("Löschen")}
            }
            HorizontalDivider()
        }
    }
    delete?.let { item->
        AlertDialog(onDismissRequest={delete=null},title={Text("Lokale Aufnahme löschen?")},
            text={Text("Die Datei und vorgemerkte Übertragungen werden entfernt. Bereits gespeicherte Begehungen bleiben erhalten.")},
            confirmButton={TextButton({m.launchTask {tracker.uploads.edit(item,true)};delete=null}){Text("Löschen")}},
            dismissButton={TextButton({delete=null}){Text("Abbrechen")}})
    }
}

@Composable private fun TrackMap(m: WanderModel,t: Track) {
    val fixes by produceState<List<Fix>?>(null,t.id) {value=m.tracker.dao.points(t.id)}
    val points=fixes ?: return
    val paths=remember(points,t.gaps) {
        points.groupBy {it.part}.values.map { line->Trail(line.map {it.point()},pink,4f,true) }+
            t.gaps.map {Trail(it.line,androidx.compose.ui.graphics.Color(0xFFD86615),4f,true)}
    }
    val start=points.firstOrNull() ?: return
    val end=points.last()
    val pins=listOf(Pin(start.point(),"S",green),Pin(end.point(),"Z",pink))
    val pack=m.offline.packs.find {p->p.ready && t.originScope==m.scope &&
        t.original?.let { JSONObject(it).optInt("id") }==p.tour.id }
    val base=if(pack!=null && !m.online) 4 else m.option.number("base").coerceIn(0,3)
    BoxWithConstraints(Modifier.fillMaxWidth().height(270.dp)) {
        val framed=remember(paths,maxWidth,maxHeight) {
            Camera(width=maxWidth.value.toDouble(),height=maxHeight.value.toDouble()).fit(paths.flatMap {it.line},18.0)
        }
        var camera by remember(framed) {mutableStateOf(framed)}
        TileMap(base,camera,framed,pins,paths,offline=pack?.let {m.offline.disk.dir.absolutePath to it.zoom},onMove={camera=it})
        Credits(base)
    }
    Text("${t.count} GPS-Punkte · ${paths.size-t.gaps.size} GPS-Abschnitte · ↗ ${t.ascent.toInt()} m",
        style=MaterialTheme.typography.bodySmall)
}
