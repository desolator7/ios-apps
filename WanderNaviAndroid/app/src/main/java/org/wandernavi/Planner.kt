package org.wandernavi

import android.annotation.SuppressLint
import android.net.Uri
import android.webkit.*
import androidx.activity.compose.*
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import kotlinx.coroutines.*
import org.json.*

fun plannerRequest(uid: Int,area: Area,item: Item?): JSONObject {
    val result=json("userID" to uid,"copy" to (item?.tour==true && !item.editable))
    when(item?.kind) {
        Kind.TOUR -> result.put("tourID",item.id)
        Kind.PLACE -> result.put("placeID",item.id)
        Kind.PIN -> result.put("point",item.center!!.asJson().put("name",item.name))
        null -> result.put("bounds",JSONArray(area.list()))
    }
    return result
}

class Bridge(private val request: JSONObject) {
    var started=false
        private set
    var ready=false
        private set
    var closed=false
        private set
    fun accept(msg: JSONObject): Any {
        require(msg.get("version")==1 && !closed)
        when(msg.str("type")) {
            "start" -> { require(!started); started=true; return request }
            "ready" -> { require(started && !ready); ready=true }
            "expired" -> { require(started); closed=true }
            "saved" -> { require(ready && msg.opt("id") is Int && msg.getInt("id")>0); closed=true }
            "close" -> { require(ready); closed=true }
            "cancel" -> require(ready)
            else -> error("Unbekannte Planeraktion")
        }
        return true
    }
}
fun WanderModel.plan(item: Item?=null) {
    val uid=api?.uid
    if(uid==null) {page=Page.SERVER;return}
    if(!online) {problem="Der Planer benötigt eine Internetverbindung.";return}
    request=plannerRequest(uid,camera.area,item)
    page=Page.PLANNER
}
fun WanderModel.saved(id: Int) = launchTask {
    val server=api ?: return@launchTask
    val detail=Item(server.get("/api/tours/$id"))
    require(detail.id==id)
    if(api===server) {
        select(detail)
        if(active!=null) changing=detail
        reload()
    }
}

@SuppressLint("SetJavaScriptEnabled")
@Composable fun Planner(m: WanderModel) {
    val server=m.api ?: return
    val context=LocalContext.current
    val page=server.host+"/?view=planner"
    var attempt by remember { mutableIntStateOf(0) }
    key(server,attempt) {
        var problem by remember { mutableStateOf<String?>(null) }
        var ready by remember { mutableStateOf(false) }
        var browser by remember { mutableStateOf<WebView?>(null) }
        var upload by remember { mutableStateOf<ValueCallback<Array<Uri>>?>(null) }
        val pick=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri->
            upload?.onReceiveValue(uri?.let { arrayOf(it) }); upload=null
        }
        fun close() {
            if (ready && problem==null) browser?.evaluateJavascript("window.dispatchEvent(new Event('wander-planner-close'))",null)
            else m.page=Page.EXPLORE
        }
        BackHandler { close() }
        DisposableEffect(Unit) {
            var active=true
            var cookies: CookieManager?=null
            val ticket=server.ticket()
            val bridge=Bridge(m.request)
            if(!WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) ||
                !WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
                problem="Aktualisiere Android System WebView, um den Planer zu verwenden."
            } else if(ticket==null || server.uid!=m.request.optInt("userID")) {
                problem="Bitte melde dich erneut an."
            } else {
                val web=WebView(context)
                WebViewCompat.setProfile(web,server.scope.digest())
                val jar=WebViewCompat.getProfile(web).cookieManager
                cookies=jar
                web.settings.apply {
                    javaScriptEnabled=true
                    domStorageEnabled=true
                    allowFileAccess=false
                    allowContentAccess=false
                    mixedContentMode=WebSettings.MIXED_CONTENT_NEVER_ALLOW
                }
                web.webViewClient=object: WebViewClient() {
                    override fun shouldOverrideUrlLoading(v: WebView,r: WebResourceRequest)=true
                    override fun onPageStarted(v: WebView,url: String?,icon: android.graphics.Bitmap?) {
                        if(url!=page) { v.stopLoading(); problem="Weiterleitung im Planer blockiert." }
                    }
                    override fun onReceivedError(v: WebView,r: WebResourceRequest,e: WebResourceError) {
                        if(r.isForMainFrame) problem="Der Planer konnte nicht geladen werden."
                    }
                }
                web.webChromeClient=object: WebChromeClient() {
                    override fun onShowFileChooser(v: WebView,callback: ValueCallback<Array<Uri>>,params: FileChooserParams): Boolean {
                        if(!ready || !active || v.url!=page || upload!=null) return false
                        upload=callback; pick.launch(arrayOf("*/*")); return true
                    }
                }
                WebViewCompat.addWebMessageListener(web,"wanderPlannerAndroid",setOf(server.host)) { v,message,source,main,reply ->
                    if(!active || !main || source.toString().trimEnd('/')!=server.host || v.url!=page || m.api!==server ||
                        v!==web || m.page!=Page.PLANNER || problem!=null) return@addWebMessageListener
                    val input=runCatching { JSONObject(message.data ?: "") }.getOrNull() ?: return@addWebMessageListener
                    val key=input.optInt("requestID")
                    if(key<1) return@addWebMessageListener
                    val value=runCatching { bridge.accept(input) }
                    reply.postMessage(json("requestID" to key,"ok" to value.isSuccess,"value" to value.getOrNull()).toString())
                    if(value.isSuccess) when(input.str("type")) {
                        "ready" -> ready=true
                        "expired" -> { m.page=Page.SERVER; m.refresh() }
                        "close" -> m.page=Page.EXPLORE
                        "saved" -> { m.page=Page.EXPLORE; m.saved(input.getInt("id")) }
                    }
                }
                browser=web
                jar.removeAllCookies {
                    if(active) jar.setCookie(server.host,"sessionid=${ticket.value}; Path=/; Secure; HttpOnly; SameSite=Lax") { ok->
                        if(active && ok) web.loadUrl(page) else if(active) problem="Die Anmeldung konnte nicht übernommen werden."
                    }
                }
            }
            onDispose {
                active=false
                upload?.onReceiveValue(null)
                browser?.stopLoading()
                cookies?.removeAllCookies(null)
                browser?.destroy()
            }
        }
        LaunchedEffect(Unit) { delay(40000); if(!ready && problem==null) problem="Keine Antwort vom Planer. Prüfe Verbindung und Serverversion." }
        Column {
            TextButton({close()}) { Text("Planer schließen") }
            Box(Modifier.fillMaxSize(),contentAlignment=Alignment.Center) {
                if(!ready || problem!=null) Column(Modifier.padding(22.dp)) {
                    Text(problem ?: "Planer wird geöffnet …")
                    if(problem!=null) Button({ attempt++ }) {Text("Erneut versuchen")}
                }
                browser?.let { web->AndroidView({web},Modifier.fillMaxSize().alpha(if(ready && problem==null) 1f else 0f),
                    update={it.visibility=if(problem!=null) android.view.View.GONE else android.view.View.VISIBLE}) }
            }
        }
    }
}
