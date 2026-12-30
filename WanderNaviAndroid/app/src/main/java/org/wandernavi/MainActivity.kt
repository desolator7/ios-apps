package org.wandernavi

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.activity.compose.*
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*
import org.json.JSONObject

class MainActivity : ComponentActivity() {
    private val model by viewModels<WanderModel>()
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val night = isSystemInDarkTheme()
            MaterialTheme(colorScheme = if (night) darkColorScheme(primary = Color(0xffffc327),
                onPrimary = Color(0xff101921), background = Color(0xff101921), surface = Color(0xff192b36))
                else lightColorScheme(primary = Color(0xff734e00), background = Color(0xfffffdf5),
                    surface = Color(0xfffffdf5), onSurface = Color(0xff101921))) {
                Surface(Modifier.fillMaxSize()) {
                    Box(Modifier.safeDrawingPadding()) { Home(model) }
                    model.problem?.let {
                        AlertDialog(onDismissRequest = { model.problem=null }, text = { Text(it) },
                            confirmButton = { TextButton({ model.problem=null }) { Text("OK") } })
                    }
                }
            }
        }
        intent.dataString?.let(model::callback)
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.dataString?.let(model::callback)
    }
}

open class AccountModel(app: Application): AndroidViewModel(app) {
    val vault = Vault(app)
    var api by mutableStateOf<Api?>(null)
    var info by mutableStateOf(JSONObject())
    var problem by mutableStateOf<String?>(null)
    var busy by mutableStateOf(false)
    var online by mutableStateOf(false)
    private var attempt: Login? = null
    val scope get() = api?.scope ?: "device"
    fun launchTask(block: suspend () -> Unit) = viewModelScope.launch {
        try { block() } catch (e: CancellationException) { throw e }
        catch (e: Exception) {
            problem = when(e) {
                is ApiError -> e.message
                is java.io.IOException -> "Verbindung fehlgeschlagen. Prüfe Internet und Serveradresse."
                is IllegalArgumentException -> e.message?.takeUnless {it.startsWith("Failed requirement")}
                    ?: "Prüfe deine Eingaben und den aktuellen Serverstand."
                else -> "Die Daten konnten nicht verarbeitet werden."
            }
        }
    }
    open suspend fun accountChanged() {}
    open suspend fun reload() {}
    private suspend fun install(next: Api, connected: Boolean) {
        val changed = next.scope != scope
        if (connected) vault.write(next)
        api = next
        info = next.session
        online = connected
        if (changed) accountChanged()
        if (connected && next.canRead) reload()
    }
    fun restore() = launchTask {
        val saved = vault.read() ?: return@launchTask
        install(saved,false)
        refresh()
    }
    fun refresh() {
        val current = api ?: return
        connect(current.host, current)
    }
    fun connect(address: String, previous: Api? = null, path: String? = null, credentials: JSONObject? = null) {
        if (busy) return
        busy = true
        attempt = null
        launchTask {
            try {
                val host = origin(address)
                require(api?.uid == null || host == api?.host)
                val next = Api(host,previous?.takeIf { it.host==host }?.ticket()?.toString().orEmpty())
                next.session()
                if (path != null && credentials != null) {
                    next.post(path,credentials)
                    next.session()
                    require(next.uid != null) { "Anmeldung fehlgeschlagen." }
                }
                install(next,true)
            } catch (e: Exception) {
                if (previous != null) online = false
                throw e
            } finally { busy = false }
        }
    }
    fun startLogin(): String = Login(api!!.host).also { attempt = it }.url
    fun callback(raw: String) {
        val pending = attempt ?: return
        attempt = null
        if (pending.host != api?.host) return
        launchTask { connect(pending.host,path="/api/auth/exchange",credentials=pending.exchange(raw)) }
    }
    fun logout() {
        val current = api ?: return
        busy = true
        launchTask {
            try {
                attempt = null
                (getApplication<Application>() as WanderApp).tracker.stopSharing()
                runCatching { withTimeout(4500) { current.post("/api/logout",json()) } }
                val cleared = Api(current.host)
                vault.write(cleared)
                install(cleared,false)
            } finally { busy = false }
            refresh()
        }
    }
}


@Composable fun Account(m: WanderModel) {
    val context = LocalContext.current
    var host by remember(m.api?.host) { mutableStateOf(m.api?.host.orEmpty()) }
    var name by remember(host) { mutableStateOf("") }
    var entered by remember(host) { mutableStateOf("") }
    val network = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
        if (allowed) m.connect(host,m.api) else m.problem = "Lokaler Zugriff wurde abgelehnt."
    }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Server und Anmeldung", style=MaterialTheme.typography.titleLarge)
        OutlinedTextField(host,{host=it},label={Text("WanderNavi-Adresse")}, singleLine=true,
            enabled=m.api?.uid==null, modifier=Modifier.fillMaxWidth())
        Button({ m.connect(host,m.api?.takeIf { it.host==host }) },enabled=!m.busy && host.isNotBlank()) {
            Text(if (m.api?.host==host) "Verbindung prüfen" else "Speichern und verbinden")
        }
        if (android.os.Build.VERSION.SDK_INT >= 37 && !m.online && host.isNotBlank())
            TextButton({ network.launch("android.permission.ACCESS_LOCAL_NETWORK") }) { Text("Zugriff auf lokalen Server erlauben") }
        if (m.busy) LinearProgressIndicator()
        m.api?.takeIf { host == it.host }?.let { api ->
            when {
                api.uid != null -> {
                    Text("Angemeldet als ${api.user!!.str("name")}")
                    OutlinedButton(m::logout, enabled=!m.busy) { Text("Abmelden") }
                }
                m.info.str("auth") == "local" -> {
                    OutlinedTextField(name,{name=it},label={Text("Benutzername")},singleLine=true)
                    OutlinedTextField(entered,{entered=it},label={Text("Passwort")},singleLine=true,
                        visualTransformation=PasswordVisualTransformation())
                    Button({
                        m.connect(host,path="/api/login",credentials=json("username" to name,"password" to entered))
                        entered = ""
                    },enabled=name.isNotBlank() && entered.isNotEmpty() && !m.busy) { Text("Anmelden") }
                }
                m.info.optBoolean("appLogin") -> Button({
                    CustomTabsIntent.Builder().build().launchUrl(context,Uri.parse(m.startLogin()))
                },enabled=!m.busy) { Text("Mit Authentik anmelden") }
                m.online -> Text("Der Server unterstützt die App-Anmeldung noch nicht.")
            }
            TextButton({ context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(api.host))) }) { Text("Web-App öffnen") }
        }
        Text("Ver. ${BuildConfig.VERSION_NAME}",style=MaterialTheme.typography.labelSmall)
    }
}
