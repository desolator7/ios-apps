package org.wandernavi

import org.junit.Assert.*
import org.junit.Test
import org.json.JSONObject
import okhttp3.Cookie
import okhttp3.HttpUrl.Companion.toHttpUrl

class ServerTest {
    private val host="https://example.org"
    private val login=Login(host)
    private val link="wandernavi://auth/complete?state=${login.state}&code="+"a".repeat(64)
    @Test fun strictOrigins() {
        assertEquals(host, origin("  EXAMPLE.ORG:443/ "))
        assertEquals("$host:8443", origin("example.org:8443"))
        for (invalid in listOf("http://x","https://x?y","x/test","x@y","a#b","x:99999","x%2fa","x\\y"))
            assertTrue(runCatching { origin(invalid) }.isFailure)
    }
    @Test fun loginUsesOnlyConfiguredHost() {
        assertTrue(login.url.startsWith("$host/auth/login/"))
        assertTrue(login.url.endsWith(login.verifier.digest()))
        assertFalse(login.url.contains(login.verifier))
        assertEquals(login.verifier, login.exchange(link).getString("verifier"))
    }
    @Test fun unrelatedAndAmbiguousCallbacks() {
        for (url in listOf(link+"&state=x",link.replace("auth/","login/"),link+"#",link.replace(login.state,"x"),link.replace("code=","error=")))
            assertTrue(runCatching { login.exchange(url) }.isFailure)
    }
    @Test fun expiredOrForeignCookiesAreRejected() {
        val url=host.toHttpUrl()
        val api=Api(host)
        for (suffix in listOf("","; Secure","; HttpOnly","; HttpOnly; Secure; Domain=example.org","; HttpOnly; Secure; Max-Age=0")) {
            api.saveFromResponse(url,listOf(Cookie.parse(url,"sessionid=value; Path=/$suffix")!!))
            assertNull(api.ticket())
        }
        api.saveFromResponse(url,listOf(Cookie.parse(url,"sessionid=value; Path=/; Max-Age=300; HttpOnly; Secure")!!))
        assertTrue(api.loadForRequest("https://example.org:8443".toHttpUrl()).isEmpty())
        assertNotNull(api.ticket())
    }
    @Test fun sessionContract() {
        assertFalse(Api(host).canRead)
        assertFalse(Api(host).session.optBoolean("recordingUpload"))
        assertEquals("$host#guest",Api(host).scope)
        assertEquals("$host#3",Api(host,account=json("id" to 3)).scope)
    }
    @Test fun plannerOrderAndOriginAccount() {
        val b=Bridge(plannerRequest(23,Area(),null))
        fun send(kind:String)=b.accept(json("type" to kind,"version" to 1))
        assertTrue(runCatching {send("ready")}.isFailure)
        assertEquals(23,(send("start") as JSONObject).getInt("userID"))
        assertTrue(runCatching {send("start")}.isFailure)
        send("ready")
        send("cancel")
        assertTrue(runCatching {send("saved")}.isFailure)
        b.accept(json("type" to "saved","version" to 1,"id" to 5))
        assertTrue(runCatching {send("close")}.isFailure)
    }
    @Test fun plannerPointAndCopy() {
        val point=plannerRequest(3,Area(),Item(json("lat" to 2,"lon" to 3,"name" to "Berg"),Kind.PIN))
        assertEquals("Berg",point.getJSONObject("point").getString("name"))
        assertTrue(plannerRequest(3,Area(),Item(json("id" to 3))).getBoolean("copy"))
    }
}
