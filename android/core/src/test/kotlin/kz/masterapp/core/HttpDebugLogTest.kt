package kz.masterapp.core

import kotlinx.coroutines.runBlocking
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Test
import java.io.IOException
import kotlin.test.*

class HttpDebugLogTest {
    @Test fun nestedSecretsAndNonJsonAreNotPrinted() {
        val result = HttpDebugLog.body("""{"services":[{"name":"Haircut","priceMinor":100}],"nested":[{"access_token":"SECRET","code":"654321","phone":"+77000000001","data":"PHOTO"}]}""".toByteArray())
        for (secret in listOf("SECRET", "654321", "+77000000001", "PHOTO")) assertFalse(result.contains(secret))
        assertTrue(result.contains("Haircut")); assertTrue(result.contains("100"))
        assertFalse(HttpDebugLog.body("<html>SECRET</html>".toByteArray()).contains("SECRET"))
    }
    @Test fun logsSanitizeCopiesAndReleaseRemainsSilent() = runBlocking {
        for (debug in listOf(true, false)) {
            val logs = mutableListOf<String>()
            var sent = ""
            val http = OkHttpClient.Builder().addInterceptor { chain ->
                sent = Buffer().also { chain.request().body!!.writeTo(it) }.readUtf8()
                Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(400).message("Bad request")
                    .body("""{"message":"Invalid code","token":"SECRET"}""".toResponseBody("application/json".toMediaType())).build()
            }.build()
            val api = Api("https://example.com/v1", debug, MemorySessionStore(), http, logs::add)
            assertFailsWith<ApiFailure> { api.verify("challenge", "654321") }
            assertTrue(sent.contains("654321")) // Redaction must not modify the actual request.
            if (debug) {
                assertTrue(logs.joinToString().contains("<-- 400"))
                assertTrue(logs.joinToString().contains("Invalid code"))
                assertFalse(logs.joinToString().contains("654321")); assertFalse(logs.joinToString().contains("SECRET"))
            } else assertTrue(logs.isEmpty())
        }
    }
    @Test fun transportFailuresAreLoggedWithoutRawExceptionDetails() = runBlocking {
        val logs = mutableListOf<String>()
        val http = OkHttpClient.Builder().addInterceptor { throw IOException("SECRET") }.build()
        val api = Api("https://example.com/v1", true, MemorySessionStore(), http, logs::add)
        assertEquals("backend.connection", assertFailsWith<ApiFailure> { api.requestCode("+77000000001") }.key)
        assertTrue(logs.joinToString().contains("IOException")); assertFalse(logs.joinToString().contains("SECRET"))
    }
}
