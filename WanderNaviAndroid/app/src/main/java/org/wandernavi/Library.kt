package org.wandernavi

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import androidx.activity.compose.*
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.vectorResource
import androidx.annotation.DrawableRes
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import org.json.*
import java.time.Year
import kotlin.math.*

@Composable fun Locate(m: WanderModel) {
    val context=LocalContext.current
    fun locate() {
        val manager=context.getSystemService(LocationManager::class.java)
        if (context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)!=PackageManager.PERMISSION_GRANTED) {
            m.problem="Erlaube den genauen Standort, um die Karte zu zentrieren."
            return
        }
        m.hint="Warte auf GPS …"
        manager.getCurrentLocation(LocationManager.GPS_PROVIDER,null,context.mainExecutor) { fix ->
            if(fix==null) m.hint="Kein Standort verfügbar." else {
                m.hint=""
                m.location=Geo(fix.latitude,fix.longitude)
                m.center(m.location!!,max(15.0,m.camera.zoom))
                m.following=true
            }
        }
    }
    val permission=rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { locate() }
    FilledTonalIconButton({ permission.launch(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION,Manifest.permission.ACCESS_FINE_LOCATION)) },
        Modifier.size(42.dp),shape=MaterialTheme.shapes.medium) { Icon(vector(R.drawable.ic_my_location),"Standort") }
}

@Composable fun vector(@DrawableRes id: Int) = ImageVector.vectorResource(id)

@Composable fun Action(label: String,icon: ImageVector,click: ()->Unit) {
    Button(click,Modifier.fillMaxWidth().heightIn(min=50.dp),shape=RoundedCornerShape(10.dp),
        colors=ButtonDefaults.buttonColors(containerColor=gold,contentColor=navy)) {
        Icon(icon,null); Spacer(Modifier.width(10.dp)); Text(label,fontWeight=FontWeight.Bold)
    }
}
@Composable fun Choice(label: String,values: Map<String,String>,value: String,pick: (String)->Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton({open=true}) { Text(values[value] ?: label,maxLines=1); Icon(vector(R.drawable.ic_arrow_drop_down),null) }
        DropdownMenu(open,{open=false},Modifier.heightIn(max=360.dp)) {
            for ((k,v) in values) DropdownMenuItem({Text(v)}, {open=false;pick(k)})
        }
    }
}
@Composable fun Toggle(label: String,on: Boolean,click: ()->Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick=click).heightIn(min=48.dp),verticalAlignment=Alignment.CenterVertically) {
        Text(label,Modifier.weight(1f)); Switch(on,{click()})
    }
}
@Composable fun Home(m: WanderModel) {
    LiveEffects(m)
    if(m.preview.isNotEmpty()) {
        androidx.compose.ui.window.Dialog(onDismissRequest={m.preview=emptyList()},
            properties=androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth=false)) {
            Surface(Modifier.fillMaxSize()) {Preview(m)}
        }
    }
    if(m.page==Page.GROUPS) { Groups(m); return }
    var menu by remember { mutableStateOf(false) }
    BackHandler(m.page!=Page.EXPLORE || m.panel>0f) {
        if (m.page!=Page.EXPLORE) m.page=Page.EXPLORE
        else if (m.selected!=null) m.closeDetails() else m.panel=0f
    }
    if(m.page==Page.PLANNER) { Planner(m); return }
    m.changing?.let { next ->
        AlertDialog(onDismissRequest={m.changing=null},title={Text("Aktive Route wechseln?")},
            text={Text("Die bisherige Spur bleibt erhalten. Zu „${next.name}“ wechseln?")},
            confirmButton={TextButton({m.active=next;m.changing=null;m.frame(next);m.panel=0f}){Text("Übernehmen")}},
            dismissButton={TextButton({m.changing=null}){Text("Bisherige Route behalten")}})
    }
    if(m.page!=Page.EXPLORE) {
        Column {
            Row(verticalAlignment=Alignment.CenterVertically) {
                IconButton({m.page=Page.EXPLORE}) { Icon(vector(R.drawable.ic_arrow_back),"Zurück") }
                Text("WanderNavi",fontWeight=FontWeight.Bold)
            }
            when(m.page) {
                Page.SERVER->Account(m)
                Page.HELP->Help()
                Page.ARCHIVE->Archive(m)
                Page.PHOTOS->Gallery(m)
                Page.PEOPLE->Group(m)
                Page.OFFLINE->Packages(m)
                Page.LAYERS->LayerSettings(m)
                Page.SEARCH->Search(m)
                else -> Unit
            }
        }
        return
    }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface),verticalAlignment=Alignment.CenterVertically) {
            Box {
                IconButton({menu=true}) { Icon(vector(R.drawable.ic_menu),"Menü") }
                DropdownMenu(menu,{menu=false}) {
                    fun open(page: Page) { menu=false; m.page=page }
                    DropdownMenuItem({Text("GPX-Aufzeichnungen")},{open(Page.ARCHIVE)})
                    if(m.api?.uid!=null) DropdownMenuItem({Text("Gruppen")},{open(Page.GROUPS)},enabled=m.online)
                    DropdownMenuItem({Text("Live-Gruppe")},{open(Page.PEOPLE)})
                    m.active?.let { route ->
                        DropdownMenuItem({Text("Aktive Route anzeigen")},{menu=false;m.select(route)})
                        DropdownMenuItem({Text("Live-Route bearbeiten")},{menu=false;m.plan(route)})
                    }
                    DropdownMenuItem({Text("Offline-Karten")},{open(Page.OFFLINE)})
                    DropdownMenuItem({Text("Server und Anmeldung")},{open(Page.SERVER)})
                    DropdownMenuItem({Text("Hilfe")},{open(Page.HELP)})
                    DropdownMenuItem({Text("Aktualisieren")},{menu=false;m.refresh()},enabled=m.api!=null)
                }
            }
            Text("WanderNavi",Modifier.weight(1f),fontSize=19.sp,fontWeight=FontWeight.Bold,maxLines=1)
            IconButton({m.page=Page.SEARCH}) { Icon(vector(R.drawable.ic_search),"Ort suchen") }
            IconButton({m.toggle("photos")}) { Icon(vector(R.drawable.ic_photo),"Fotos",tint=if(m.option.on("photos")) gold else LocalContentColor.current) }
            IconButton({m.page=Page.LAYERS}) { Icon(vector(R.drawable.ic_layers),"Karten und Ebenen") }
        }
        if (m.busy || m.loading) LinearProgressIndicator(Modifier.fillMaxWidth())
        BoxWithConstraints(Modifier.weight(1f)) {
            val available=maxHeight
            val pixels=constraints.maxHeight.toFloat()
            Column {
                Box(Modifier.weight(1f)) { MapPane(m) }
                if(m.panel>0f) Column(Modifier.height(available*m.panel).fillMaxWidth().padding(horizontal=14.dp)) {
                    Box(Modifier.fillMaxWidth().height(28.dp).pointerInput(pixels) {
                        detectVerticalDragGestures(onDragEnd={if (m.panel<.13f) m.panel=0f}) { change,dy ->
                            change.consume(); m.panel=(m.panel-dy/pixels).coerceIn(.08f,.94f)
                        }
                    }.clickable { m.panel=if(m.panel>.65f) .44f else .89f },contentAlignment=Alignment.Center) {
                        Box(Modifier.size(48.dp,5.dp).background(Color.Gray,RoundedCornerShape(4.dp)))
                    }
                    val item=m.selected
                    if(item!=null) key(item) { Details(m,item) } else Browse(m)
                }
            }
        }
        RecordingBar(m)
        HorizontalDivider()
        Row(Modifier.fillMaxWidth().padding(6.dp),verticalAlignment=Alignment.CenterVertically) {
            @Composable fun RowScope.tab(title: String,icon: ImageVector,chosen: Boolean,action: ()->Unit) {
                Row(Modifier.weight(1f).height(48.dp).background(if(chosen) gold else Color.Transparent,RoundedCornerShape(12.dp))
                    .clickable(onClick=action),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.Center) {
                    val tint=if(chosen) navy else MaterialTheme.colorScheme.primary
                    Icon(icon,null,Modifier.size(19.dp),tint=tint)
                    Text(title,Modifier.padding(start=4.dp),fontSize=14.sp,maxLines=1,color=tint)
                }
            }
            tab("Touren",vector(R.drawable.ic_terrain),!m.placesTab && m.panel>0f) {m.browse(false)}
            tab("Orte",vector(R.drawable.ic_place),m.placesTab && m.panel>0f) {m.browse(true)}
            tab("Planer",vector(R.drawable.ic_edit),false) {m.plan()}
            if(m.tracker.current==null) TrackingAction(m,m.active ?: m.selected?.takeIf {it.detail},true)
        }
    }
}

@Composable fun Browse(m: WanderModel) {
    val o=m.option
    val isPlace=m.placesTab
    val key=if(isPlace) "pq" else "tq"
    var filters by remember(isPlace) { mutableStateOf(false) }
    val guest=m.api?.uid==null
    val items=remember(isPlace,o,m.places,m.tours,m.camera.area,m.online,m.offline.packs) {
        if (isPlace) m.shownPlaces.filter { !o.on("placeArea") || it.intersects(m.camera.area) }
        else o.sorted(m.shownTours.filter { !o.on("tourArea") || it.intersects(m.camera.area) },guest)
    }
    LazyColumn(verticalArrangement=Arrangement.spacedBy(8.dp)) {
        if(m.api==null || m.api?.canRead==false && m.online) item {
            Action("Server und Anmeldung",vector(R.drawable.ic_login)) {m.page=Page.SERVER}
        }
        item {
            Row(verticalAlignment=Alignment.CenterVertically) {
                OutlinedTextField(o.text(key),{m.set(key,it)},Modifier.weight(1f),singleLine=true,
                    label={Text(if(isPlace) "Orte durchsuchen" else "Touren durchsuchen")})
                IconButton({filters=!filters;m.panel=.9f}) { Icon(vector(R.drawable.ic_tune),"Filter und Sortierung") }
            }
        }
        if(filters) item { Filters(m) }
        item { Text("${items.size} "+if(isPlace) "Orte" else "Touren",style=MaterialTheme.typography.labelMedium) }
        items(items,key={it.id}) { item ->
            Row(Modifier.fillMaxWidth().clickable {m.select(item)}.padding(vertical=7.dp),verticalAlignment=Alignment.CenterVertically) {
                if(item.tour) TourCover(m,item) else Icon(if(item.collected==true) vector(R.drawable.ic_check_circle) else vector(R.drawable.ic_location_on),
                    null,tint=if(item.collected==true) green else MaterialTheme.colorScheme.primary)
                Column(Modifier.weight(1f).padding(horizontal=10.dp)) {
                    Text(item.name,fontWeight=FontWeight.SemiBold)
                    if(item.tour) Metrics(item) else Text(item.raw.str("category"))
                    Text(listOf(item.location,visibility[item.raw.str("visibility")],when {
                        item.raw.optBoolean("planned")->"Geplant"
                        item.raw.optBoolean("open_stage")->"Teiletappe"
                        item.raw.optInt("completed")>0->"Begangen"
                        else->""
                    }).filterNotNull().filter { it.isNotBlank() }.joinToString(" · "),style=MaterialTheme.typography.bodySmall)
                }
                Icon(vector(R.drawable.ic_chevron_right),null)
            }
            HorizontalDivider()
        }
    }
}
@Composable fun Filters(m: WanderModel) {
    val o=m.option
    val guest=m.api?.uid==null
    @Composable fun option(k: String,all: String,values: Map<String,String>) {
        Choice(all,mapOf("" to all)+values,o.text(k)) {m.set(k,it)}
    }
    val area=if(m.placesTab) "placeArea" else "tourArea"
    Column {
        Toggle("Nur im Kartenausschnitt",o.on(area)){m.toggle(area)}
        if(m.placesTab) {
            Choice("Kategorie",mapOf("0" to "Alle Kategorien")+m.places.associate {
                it.raw.str("category_id") to it.raw.str("category") },o.number("category").toString()) {m.set("category",it.toInt())}
            if (!guest) option("stamps","Alle Stempel",mapOf("Gesammelt" to "Gesammelt",
                "Offen" to "Offene Ziele","Standort" to "Offene Standorte"))
        } else {
            if (!guest) {
                option("status","Alle",listOf("Geplant","Tourenbuch","Eigene").associateWith {it})
                option("visibility","Alle Sichtbarkeiten",visibility)
            }
            option("activity","Alle Sportarten",sports)
            val year=Year.now().value
            val years=(m.tours.flatMap { it.years()+it.years("Geplant") }+listOf(year,year-1)).distinct().sortedDescending()
            Choice("Jahr",mapOf("-1" to "Dieses und letztes Jahr","0" to "Alle Jahre")+years.associate { it.toString() to it.toString() },
                o.number("year").toString()){m.set("year",it.toInt())}
            Text("Sortierung",fontWeight=FontWeight.Bold)
            val order=o.order(guest)
            val remaining=sortKeys.filterKeys { k-> order.none { it.removePrefix("-")==k } &&
                (!guest || k !in setOf("last_visit","planned_date","completed")) }
            fun update(list: List<String>) = m.set("order",list.joinToString(","))
            for((i,field) in order.withIndex()) {
                val k=field.removePrefix("-")
                fun replace(v: String) = update(order.toMutableList().apply { set(i,v) })
                Row(verticalAlignment=Alignment.CenterVertically) {
                    Choice("Kriterium",remaining+(k to sortKeys.getValue(k)),k){replace(it)}
                    IconButton({replace(if(k==field) "-$k" else k)}) {
                        Icon(if(k==field) vector(R.drawable.ic_arrow_upward) else vector(R.drawable.ic_arrow_downward),"Reihenfolge umkehren")
                    }
                    if(order.size>1) IconButton({update(order-field)}) {Icon(vector(R.drawable.ic_close),"Entfernen")}
                }
            }
            if(remaining.isNotEmpty()) Choice("+ Kriterium",remaining,""){update(order+it)}
            TextButton({m.options(o.reset())}) {Text("Alle Filter zurücksetzen")}
        }
    }
}
@Composable fun Metrics(t: Item) {
    Text(listOf(distance(t.raw.optDouble("distance",0.0)),duration(t.raw.optDouble("duration",0.0)),
        "↗ ${t.raw.optInt("ascent")} m").joinToString("    "),style=MaterialTheme.typography.bodyMedium)
}
@Composable private fun WaypointNumber(number: String,endpoint: Boolean=false) {
    Box(Modifier.sizeIn(minWidth=26.dp,minHeight=26.dp)
        .background(if(endpoint) Color(0xff123d4c) else gold,RoundedCornerShape(50)).padding(horizontal=3.dp),
        contentAlignment=Alignment.Center) {
        Text(number,color=if(endpoint) Color.White else navy,fontWeight=FontWeight.Bold,fontSize=15.sp)
    }
}

@Composable private fun Waypoints(m: WanderModel,item: Item) {
    val rows=remember(item) { item.waypointRows() }
    if(rows.isEmpty()) return
    Text("Wegpunkte · ${rows.size}",style=MaterialTheme.typography.titleMedium)
    for((i,stop) in rows.withIndex()) {
        Row(Modifier.fillMaxWidth().clickable { m.following=false; m.center(stop.geo(),17.0); m.panel=.3f }
            .heightIn(min=48.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)) {
            WaypointNumber((i+1).toString())
            Column(Modifier.weight(1f)) {
                Text(stop.str("name").ifBlank { "Wegpunkt ${i+1}" },fontWeight=FontWeight.SemiBold)
                val description=stop.str("description")
                if(description.isNotBlank()) Text(description,style=MaterialTheme.typography.bodySmall)
            }
            if(stop.str("role")=="note") Icon(vector(R.drawable.ic_info),"Hinweis",Modifier.size(18.dp))
            Icon(vector(R.drawable.ic_place),"Auf der Karte zeigen",Modifier.size(18.dp))
        }
    }
}

@Composable fun Details(m: WanderModel,item: Item) {
    val marker=m.waypoint
    val stop=marker?.stop
    if(marker!=null && stop!=null) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                IconButton(m::closeDetails) { Icon(vector(R.drawable.ic_arrow_back),"Zur Tour") }
                WaypointNumber(marker.symbol,marker.endpoint)
                Text(marker.title,Modifier.weight(1f),style=MaterialTheme.typography.titleMedium)
                if(marker.note) Icon(vector(R.drawable.ic_info),"Hinweis")
            }
            if(stop.str("description").isNotBlank()) Text(stop.str("description"))
            val photos=stop.strings("photos")
            if(photos.isNotEmpty()) OutlinedButton({m.preview=photos}) { Icon(vector(R.drawable.ic_photo),null);Text("Fotos") }
            if(m.online && m.api?.uid!=null) OutlinedButton({m.plan(Item(stop,Kind.PIN))}) { Text("Im Planer öffnen") }
        }
        return
    }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom=18.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment=Alignment.CenterVertically) {
            if(item.tour) IconButton(m::closeDetails) {Icon(vector(R.drawable.ic_arrow_back),"Zur Tourenliste")}
            Text(item.name,Modifier.weight(1f),fontSize=23.sp,fontWeight=FontWeight.Bold)
            if(!item.tour) IconButton(m::closeDetails) {Icon(vector(R.drawable.ic_close),"Details schließen")}
        }
        if(item.tour) Metrics(item) else {
            Text(listOf(item.raw.str("category"),item.location).filter { it.isNotEmpty() }.joinToString(" · "))
            if (item.collected!=null && m.api?.uid!=null) Action(if (item.collected) "Stempel entfernen" else "Stempel sammeln",vector(R.drawable.ic_verified)) {m.stamp(item)}
        }
        if(item.detail) {
            if(m.tracker.current==null) TrackingAction(m,item)
            else if(item.navigable && item!==m.active) OutlinedButton({m.changing=item}) {Text("Als aktive Route übernehmen")}
            if(item.navigable) OfflineControl(m,item)
        }
        if(m.online && m.api?.uid!=null) OutlinedButton({m.plan(item)}) {
            Text(if(!item.tour) "Im Planer öffnen" else if(item.editable) "Bearbeiten" else "Kopie planen")
        }
        if(m.online && item.kind!=Kind.PIN) OutlinedButton({m.page=Page.PHOTOS}) {Icon(vector(R.drawable.ic_photo),null);Text("Fotos")}
        if(item.raw.str("description").isNotBlank()) Text(item.raw.str("description"))
        if(item.tour) {
            Text(listOfNotNull(sports[item.raw.str("activity")],visibility[item.raw.str("visibility")],item.location,
                item.raw.str("planned_date"),item.raw.str("last_visit")).filter { it.isNotEmpty() }.joinToString(" · "))
            val profile=item.lines.flatten().mapNotNull { it.elevation }
            if(profile.size>1) {
                Text("Höhenprofil · ${profile.min().toInt()} – ${profile.max().toInt()} m")
                Canvas(Modifier.fillMaxWidth().height(92.dp)) {
                    val bottom=profile.min()
                    val range=(profile.max()-bottom).coerceAtLeast(1.0)
                    var i=0
                    for(line in item.lines) {
                        val path=Path()
                        var start=true
                        for(p in line) {
                            val e=p.elevation ?: continue
                            val x=(i++)*size.width/(profile.size-1)
                            val y=size.height*(1-(e-bottom)/range).toFloat()
                            if(start) path.moveTo(x,y) else path.lineTo(x,y)
                            start=false
                        }
                        drawPath(path,green,style=androidx.compose.ui.graphics.drawscope.Stroke(2.dp.toPx()))
                    }
                }
            }
            Waypoints(m,item)
        }
    }
}

@Composable fun LayerSettings(m: WanderModel) {
    val o=m.option
    Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp)) {
        Text("Karten und Ebenen",style=MaterialTheme.typography.titleLarge)
        Choice("Karte",mapNames.take(if(m.offline.find(m.active ?: m.selected)?.ready==true) 5 else 4).mapIndexed { i,k->i.toString() to k }.toMap(),o.number("base").toString()) {m.set("base",it.toInt())}
        layers.forEach { (k,v)->Toggle(v,o.on(k)) {m.toggle(k)} }
        Text("Zoomstufen",style=MaterialTheme.typography.titleMedium)
        for ((key,name) in listOf("tour" to "Touren","place" to "Orte","osm" to "OSM-Orte")) {
            Text(name)
            Row {
                for (field in listOf(key,key+"Names")) {
                    val label=if(field==key) "Symbole" else "Namen"
                    val values=(0..(if(field==key)19 else 20)).associate { it.toString() to "$label "+when(it){0->"immer";20->"aus";else->"ab $it"} }
                    Choice(label,values,o.number(field).toString()) {m.set(field,it.toInt())}
                }
            }
        }
        Text("OpenStreetMap",style=MaterialTheme.typography.titleMedium)
        for ((k,label) in osm) Toggle(label,k in o.keys("categories")) {m.toggleKey("categories",k)}
    }
}

@Composable fun Search(m: WanderModel) {
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Item>>(emptyList()) }
    var message by remember { mutableStateOf("") }
    LaunchedEffect(query) {
        results=emptyList()
        if(!m.online) {message="Für die Ortssuche brauchst du eine Verbindung.";return@LaunchedEffect}
        message="Mindestens drei Zeichen eingeben."
        if(query.trim().length<3) return@LaunchedEffect
        delay(300)
        try {
            results=m.api!!.list("/api/geocode?q="+Uri.encode(query.trim())).map {Item(it,Kind.PIN)}
            message=if(results.isEmpty()) "Keine Treffer" else ""
        } catch(e: CancellationException){ throw e } catch(e: Exception){message="Ortssuche fehlgeschlagen."}
    }
    Column(Modifier.padding(16.dp)) {
        OutlinedTextField(query,{query=it.take(100)},Modifier.fillMaxWidth(),singleLine=true,label={Text("Adresse oder Ort")})
        Text(message)
        for(p in results) TextButton({m.select(p)}) {Text(p.name)}
    }
}
@Composable fun Thumbnail(m: WanderModel,item: Item) {
    Canvas(Modifier.size(64.dp,54.dp).background(Color(0xffe6eedf),RoundedCornerShape(8.dp))) {
        val cam=Camera(width=180.0,height=155.0).fit(item.lines.flatten())
        for(line in item.lines) {
            val path=Path()
            for ((i,p) in line.withIndex()) {
                val v=cam.screen(p,size.width/180)
                if(i==0) path.moveTo(v.x,v.y) else path.lineTo(v.x,v.y)
            }
            drawPath(path,navy,style=androidx.compose.ui.graphics.drawscope.Stroke(1.5.dp.toPx()))
        }
    }
}
