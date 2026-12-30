package org.wandernavi

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.*
import java.io.IOException
import java.security.*
import java.util.Base64
import javax.crypto.*
import javax.crypto.spec.GCMParameterSpec

val Context.preferences by preferencesDataStore("wander")
fun JSONObject.str(key: String) = if (isNull(key)) "" else optString(key)
fun JSONArray.objects() = List(length()) { getJSONObject(it) }
fun JSONObject.rows(key: String) = optJSONArray(key)?.objects().orEmpty()
fun JSONObject.strings(key: String) = optJSONArray(key)?.let { a -> List(a.length()) { a.getString(it) } }.orEmpty()
fun json(vararg entries: Pair<String, Any?>) = JSONObject().apply {
    for ((k,v) in entries) put(k, v ?: JSONObject.NULL)
}
fun ByteArray.hex() = joinToString("") { "%02x".format(it) }
fun String.digest() = MessageDigest.getInstance("SHA-256").digest(toByteArray()).hex()
private fun randomHex(size: Int) = ByteArray(size).apply { SecureRandom().nextBytes(this) }.hex()
fun origin(address: String): String {
    val raw = address.trim().let { if ("://" in it) it else "https://$it" }
    require(Regex("https://[a-z0-9-]+(?:[.][a-z0-9-]+)*(?::[0-9]+)?/?", RegexOption.IGNORE_CASE).matches(raw)) {
        "Bitte eine HTTPS-Adresse ohne Pfad oder Zugangsdaten eingeben."
    }
    return raw.toHttpUrl().toString().removeSuffix("/")
}

data class Login(val host: String, val state: String = randomHex(16), val verifier: String = randomHex(32)) {
    val url get() = "$host/auth/login/?app_state=$state&app_challenge=${verifier.digest()}"
    fun exchange(callback: String): JSONObject {
        val fields = callback.removePrefix("wandernavi://auth/complete?").split('&')
        val params = fields.associate { it.substringBefore('=') to it.substringAfter('=') }
        require(callback.startsWith("wandernavi://auth/complete?") && fields.size == 2 &&
            params["state"] == state && params.size == 2 && fields.all { it.count { c -> c == '=' } == 1 }) {
            "Die Antwort passt nicht zum Anmeldeversuch."
        }
        val code = params["code"].orEmpty()
        require(code.matches(Regex("[0-9a-f]{64}"))) {
            if (params["error"] == "denied") "Die Freigabe für WanderNavi fehlt." else "Anmeldung fehlgeschlagen. Bitte erneut versuchen."
        }
        return json("code" to code, "verifier" to verifier)
    }
}

class Vault(private val context: Context) {
    private val keyName = "wander-session"
    private val pref = stringPreferencesKey("connection")
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return store.getKey(keyName, null) as? SecretKey ?: KeyGenerator.getInstance("AES","AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(keyName, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes("GCM").setEncryptionPaddings("NoPadding").build())
            generateKey()
        }
    }
    suspend fun read(): Api? = withContext(Dispatchers.IO) {
        val raw = context.preferences.data.first()[pref] ?: return@withContext null
        val data = Base64.getDecoder().decode(raw)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 0, 12))
        val saved = JSONObject(String(cipher.doFinal(data,12,data.size-12)))
        Api(origin(saved.getString("origin")), saved.str("ticket"), saved.optJSONObject("account"))
    }
    suspend fun write(api: Api) = withContext(Dispatchers.IO) {
        val data = json("origin" to api.host, "ticket" to api.ticket()?.toString(), "account" to api.user)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,key())
        val raw = Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(data.toString().toByteArray()))
        context.preferences.edit { it[pref] = raw }
    }
}

class ApiError(val status: Int, message: String): IOException(message)
val transport = OkHttpClient.Builder().followRedirects(false).followSslRedirects(false).build()

class Api(val host: String, saved: String = "", account: JSONObject? = null) : CookieJar {
    private val site = host.toHttpUrl()
    private val cookies = mutableMapOf<String,Cookie>()
    private val client = transport.newBuilder().cookieJar(this).build()
    @Volatile var session = json("user" to account)
        private set
    val user get() = session.optJSONObject("user")
    val uid get() = user?.optInt("id")
    val scope get() = "$host#${uid ?: "guest"}"
    val canRead get() = uid != null || session.optBoolean("public")
    init {
        require(host == origin(host))
        Cookie.parse(site,saved)?.let { saveFromResponse(site, listOf(it)) }
    }
    @Synchronized override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        if (url.host != site.host || url.port != site.port || !url.isHttps) return
        for (c in cookies) if (c.name in setOf("sessionid","csrftoken") && c.hostOnly && c.domain == site.host &&
            c.path == "/" && c.secure && (c.name != "sessionid" || c.httpOnly)) this.cookies[c.name] = c
    }
    @Synchronized override fun loadForRequest(url: HttpUrl): List<Cookie> =
        cookies.values.filter { it.matches(url) && url.port == site.port && it.expiresAt > System.currentTimeMillis() }
    fun ticket() = loadForRequest(site).firstOrNull { it.name == "sessionid" && it.persistent }
    suspend fun session() {
        val info = get("/api/session")
        require(info.str("auth") in listOf("oidc","local") && info.str("csrf").isNotEmpty()) { "Kein gültiger WanderNavi-Server." }
        require(info.optJSONObject("user") == null || ticket() != null) { "Das sichere Sitzungscookie fehlt." }
        session = info
    }
    suspend fun get(path: String) = JSONObject(String(bytes(path)))
    suspend fun list(path: String) = JSONArray(String(bytes(path))).objects()
    suspend fun post(path: String, data: JSONObject) =
        JSONObject(String(bytes(path, data.toString().toRequestBody("application/json".toMediaType()))))
    suspend fun bytes(path: String, body: RequestBody? = null): ByteArray = withContext(Dispatchers.IO) {
        require(path.startsWith("/api/") && ".." !in path && '\\' !in path)
        val url = (host+path).toHttpUrl()
        require(url.isHttps && url.host == site.host && url.port == site.port && url.encodedPath.startsWith("/api/"))
        val req = Request.Builder().url(url)
        if (body != null) {
            val csrf = session.getString("csrf")
            req.header("X-CSRFToken",csrf).header("Origin",host).post(body)
        }
        client.newCall(req.build()).execute().use { r ->
            if (!r.isSuccessful || r.code == 202) {
                val detail = runCatching { JSONObject(r.peekBody(4096).string()).str("error") }.getOrNull()
                throw ApiError(r.code, detail?.takeIf { it.isNotBlank() } ?: "Serveranfrage fehlgeschlagen (${r.code}).")
            }
            r.body!!.bytes()
        }
    }
}
