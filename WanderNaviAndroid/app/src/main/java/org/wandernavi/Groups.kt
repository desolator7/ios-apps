package org.wandernavi

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import org.json.JSONObject

private val modes=linkedMapOf("moderated" to "Moderiert","open" to "Offen")
private val sections=listOf("Einladungen" to setOf("invited"),"Meine Gruppen" to setOf("admin","member"),
    "Meine Anfragen" to setOf("requested"),"Gruppen entdecken" to setOf("none"))
private fun JSONObject.joined()=str("status") in setOf("admin","member")
private fun JSONObject.summary(): String {
    val size=getInt("count")
    return modes[str("mode")]+ " · "+if(size==1) "1 Mitglied" else "$size Mitglieder"
}
private data class Decision(val title: String,val action: String,val user: Int?=null)

@Composable fun Groups(m: WanderModel) {
    val api=m.api
    if(api==null || api.uid==null || !m.online) {
        BackHandler { m.page=Page.EXPLORE }
        Column(Modifier.padding(16.dp)) {
            Text("Für Gruppen brauchst du eine Verbindung und ein angemeldetes Konto.")
            TextButton({m.page=Page.EXPLORE}) { Text("Zurück") }
        }
        return
    }
    key(api.scope) { GroupDirectory(m,api) }
}

@Composable private fun GroupDirectory(m: WanderModel,api: Api) {
    var groups by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    var selected by remember { mutableStateOf<JSONObject?>(null) }
    var editing by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf<Decision?>(null) }
    val current=selected
    fun back() {
        if(busy) return
        if(editing) editing=false else if(current!=null) selected=null else m.page=Page.EXPLORE
    }
    fun request(group: JSONObject?,body: JSONObject?=null) {
        if(busy || m.api!==api) return
        busy=true
        m.launchTask {
            try {
                val path=if(group==null) "/api/groups" else "/api/groups/"+group.getInt("id")
                val updated=if(group==null && body==null) {
                    val items=api.get(path).rows("groups")
                    if(m.api!==api) return@launchTask
                    groups=items
                    items
                } else {
                    val result=if(body==null) api.get(path)
                        else api.post(path,body.put("expected_user_id",api.uid))
                    if(m.api!==api) return@launchTask
                    selected=result
                    editing=false
                    groups=(groups.filter { it.getInt("id")!=result.getInt("id") }+result).sortedBy { it.str("name") }
                    listOf(result)
                }
                // A request may also have been approved while the account stayed signed in.
                val previous=api.session.rows("groups").associate { it.getInt("id") to it.str("name") }
                if(updated.any { item ->
                    val name=if(item.joined()) item.str("name") else null
                    previous[item.getInt("id")]!=name
                }) m.refresh()
            } finally { busy=false }
        }
    }
    fun act(action: String,user: Int?=null) {
        val body=json("action" to action)
        if(user!=null) body.put("user_id",user)
        request(current,body)
    }
    BackHandler { back() }
    LaunchedEffect(Unit) { request(null) }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
            IconButton(::back,enabled=!busy) { Icon(Icons.AutoMirrored.Filled.ArrowBack,"Zurück") }
            Text(when {
                editing && current==null -> "Gruppe erstellen"
                editing -> "Gruppe bearbeiten"
                else -> current?.str("name") ?: "Gruppen"
            },Modifier.weight(1f),style=MaterialTheme.typography.titleLarge)
            if(!editing) IconButton({request(current)},enabled=!busy) {Icon(Icons.Default.Refresh,"Aktualisieren")}
        }
        if(busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        key(current?.getInt("id"),editing) {
            if(editing) {
                GroupForm(current,busy) { fields -> request(current,fields) }
            } else if(current==null) {
                LazyColumn(contentPadding=PaddingValues(16.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                    item { Button({editing=true},enabled=!busy) { Text("Gruppe erstellen") } }
                    if(!busy && groups.isEmpty()) item { Text("Noch keine Gruppen vorhanden.") }
                    for((title,states) in sections) {
                        val entries=groups.filter { it.str("status") in states }
                        if(entries.isEmpty()) continue
                        item { Text(title,style=MaterialTheme.typography.titleMedium) }
                        items(entries,key={it.getInt("id")}) { group ->
                            ListItem(headlineContent={ Text(group.str("name")) },
                                supportingContent={
                                    Column {
                                        Text(group.summary()+if(group.str("status")=="admin") " · Admin" else "")
                                        val pending=group.optInt("pending")
                                        if(pending>0) Text(if(pending==1) "1 Anfrage" else "$pending Anfragen",color=MaterialTheme.colorScheme.primary)
                                    }
                                },trailingContent={Icon(Icons.Default.ChevronRight,null)},
                                modifier=Modifier.clickable(enabled=!busy) {request(group)})
                        }
                    }
                }
            } else {
                GroupDetails(current,api.uid,busy,{editing=true},::act,
                    {request(current,json("action" to "invite","username" to it))},{confirm=it})
            }
        }
    }
    confirm?.let { decision ->
        AlertDialog(onDismissRequest={confirm=null},title={Text(decision.title)},
            text={if(decision.action=="leave") Text("Deine Freigaben für die Gruppe bleiben bestehen.")},
            confirmButton={TextButton({confirm=null;act(decision.action,decision.user)}) {Text("Bestätigen")}},
            dismissButton={TextButton({confirm=null}) {Text("Abbrechen")}})
    }
}

@Composable private fun GroupForm(group: JSONObject?,busy: Boolean,save: (JSONObject)->Unit) {
    var name by remember { mutableStateOf(group?.str("name").orEmpty()) }
    var mode by remember { mutableStateOf(group?.str("mode") ?: "moderated") }
    LazyColumn(contentPadding=PaddingValues(16.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
        item { OutlinedTextField(name,{name=it},Modifier.fillMaxWidth(),enabled=!busy,
            label={Text("Gruppenname")},singleLine=true) }
        item { Choice("Beitritt",modes,mode) {mode=it} }
        item { Text(if(mode=="open") "Alle angemeldeten Personen können beitreten." else "Admins entscheiden über Beitrittsanfragen.") }
        item { Button({
            val body=json("name" to name.trim(),"mode" to mode)
            if(group!=null) body.put("action","update")
            save(body)
        },enabled=!busy && name.isNotBlank() && name.length<=150) {Text(if(group==null) "Gruppe erstellen" else "Speichern")} }
    }
}

@Composable private fun GroupDetails(group: JSONObject,account: Int?,busy: Boolean,edit: ()->Unit,
    act: (String,Int?)->Unit,invite: (String)->Unit,confirm: (Decision)->Unit) {
    var name by remember(group) { mutableStateOf("") }
    val members=group.rows("members")
    val admin=group.str("status")=="admin"
    val last=admin && members.count { it.optBoolean("admin") }==1
    LazyColumn(contentPadding=PaddingValues(16.dp),verticalArrangement=Arrangement.spacedBy(10.dp)) {
        item { Text(group.summary()) }
        when(group.str("status")) {
            "none" -> item { Button({act("join",null)},enabled=!busy) {
                Text(if(group.str("mode")=="open") "Beitreten" else "Beitritt anfragen")
            } }
            "requested" -> item { OutlinedButton({act("withdraw",null)},enabled=!busy) {Text("Anfrage zurückziehen")} }
            "invited" -> item {
                Button({act("accept",null)},enabled=!busy) {Text("Einladung annehmen")}
                TextButton({act("decline",null)},enabled=!busy) {Text("Einladung ablehnen")}
            }
        }
        if(admin) {
            item { OutlinedButton(edit,enabled=!busy) {Text("Gruppe bearbeiten")} }
            val requests=group.rows("requests")
            if(requests.isNotEmpty()) item { Text("Beitrittsanfragen",style=MaterialTheme.typography.titleMedium) }
            items(requests) { p ->
                Text(p.str("name"))
                Row {
                    TextButton({act("approve",p.getInt("id"))},enabled=!busy) {Text("Annehmen")}
                    TextButton({act("reject",p.getInt("id"))},enabled=!busy) {Text("Ablehnen")}
                }
            }
            item {
                OutlinedTextField(name,{name=it},Modifier.fillMaxWidth(),enabled=!busy,
                    label={Text("Genauer Benutzername")},singleLine=true)
                Button({invite(name.trim())},enabled=!busy && name.isNotBlank() && name.length<=301) {Text("Einladung senden")}
            }
            items(group.rows("invitations")) { p ->
                Row(verticalAlignment=Alignment.CenterVertically) {
                    Text(p.str("name"),Modifier.weight(1f))
                    TextButton({act("revoke",p.getInt("id"))},enabled=!busy) {Text("Zurückziehen")}
                }
            }
        }
        if(group.joined()) {
            item { Text("Mitglieder",style=MaterialTheme.typography.titleMedium) }
            items(members,key={it.getInt("id")}) { p ->
                val id=p.getInt("id")
                val other=p.str("name")
                val manager=p.optBoolean("admin")
                Row(verticalAlignment=Alignment.CenterVertically) {
                    Text(other+if(manager) " · Admin" else "",Modifier.weight(1f))
                    if(admin && id!=account) Box {
                        var menu by remember {mutableStateOf(false)}
                        IconButton({menu=true},enabled=!busy) {Icon(Icons.Default.MoreVert,"Mitglied verwalten")}
                        DropdownMenu(menu,{menu=false}) {
                            if(manager) DropdownMenuItem({Text("Adminrechte entziehen")},{
                                menu=false;confirm(Decision("$other die Adminrechte entziehen?","demote",id))
                            }) else {
                                DropdownMenuItem({Text("Zum Admin machen")},{
                                    menu=false;confirm(Decision("$other zum Admin machen?","promote",id))
                                })
                                DropdownMenuItem({Text("Entfernen")},{
                                    menu=false;confirm(Decision("$other aus der Gruppe entfernen?","remove",id))
                                })
                            }
                        }
                    }
                }
            }
            item {
                if(last) Text("Ernenne vor dem Austritt ein weiteres Mitglied zum Admin.",style=MaterialTheme.typography.bodySmall)
                TextButton({confirm(Decision("Gruppe verlassen?","leave"))},enabled=!last && !busy) {Text("Gruppe verlassen")}
            }
        }
    }
}
