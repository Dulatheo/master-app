package kz.masterapp.core

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import kotlin.test.*

/** Run via backend/npm run test:android; fixtures live in a disposable schema and GoTrue database. */
class BackendIntegrationTest {
    @Test fun realGoTrueAndBackendRoundTrip() = runBlocking {
        val url = System.getenv("MASTERAPP_TEST_URL")
        assumeTrue("Run npm run test:android for the live integration test", url != null)
        val codes = wireJson.parseToJsonElement(File(System.getenv("MASTERAPP_TEST_CODE_PATH")).readText()).jsonObject
        val store = MemorySessionStore()
        val api = Api(url!!, true, store)
        val challenge = api.requestCode("+77000000001")
        api.verify(challenge.challengeId, codes.getValue("+77000000001").jsonPrimitive.content)
        assertFalse(api.workspace().master.profileComplete)
        val service = Service(name="Android integration",minutes=60,priceMinor=199050)
        val photo = Photo(data = java.util.Base64.getEncoder().encodeToString(File(System.getenv("MASTERAPP_TEST_PHOTO_PATH")).readBytes()))
        val profile = Profile(firstName="Android",lastName="Master",specialization="Hair",services=listOf(service),
            photos=Photos(avatar=photo),hours=Hours((0..6).toList(),540,1080,780,840,days=listOf(DayHours(5,600,900))))
        api.profile(profile)
        var workspace = api.workspace()
        assertTrue(workspace.master.profileComplete)
        assertEquals(199050L,workspace.master.profile.services.single().priceMinor)
        assertTrue(api.photo(photo.id).isNotEmpty())
        assertNull(workspace.master.profile.photos.avatar!!.data)
        assertEquals(listOf(DayHours(5,600,900)),workspace.master.profile.hours.days)
        assertEquals(600,workspace.master.profile.hours.startOn(5)); assertEquals(1080,workspace.master.profile.hours.endOn(0))
        api.profile(workspace.master.profile.copy(specialization=null,photos=Photos()))
        assertNull(api.workspace().master.profile.specialization)
        assertNull(api.workspace().master.profile.photos.avatar)
        val custom = api.createCustomService("Кератин Android")
        assertEquals(custom.id,api.createCustomService("кератин android").id)
        assertEquals(listOf(custom),api.workspace().customServices)
        val client = Client(name="Android Client",phone="+77000000003",note="Preferences")
        api.createClient(client)
        val day = today().plusDays(1).toString()
        val start = api.availability(day,60).first()
        val bookings = api.createBooking(client,listOf(service),(0..2).map { java.time.OffsetDateTime.parse(start).plusDays(it.toLong()).toString() },"Visit note")
        assertEquals(3,bookings.ids.size)
        assertNotNull(bookings.seriesId)
        assertFailsWith<ApiFailure> { api.createBooking(client,listOf(service),listOf(start),"Conflicting appointment") }.also { assertEquals(409,it.status) }
        api.cancel(bookings.ids.first())
        workspace = api.workspace()
        assertEquals(2,workspace.events.count { it.status == "scheduled" })
        assertTrue(api.availability(day,60).any { instant(it) == instant(start) })
        val breakStart = api.availability(day,30).first()
        api.createBreak(breakStart,30)
        assertEquals("",api.workspace().events.first { it.kind == "break" }.clientName)
        api.closeDay(day,true); assertTrue(api.availability(day,30).isEmpty())
        api.closeDay(day,false); assertTrue(api.availability(day,30).isNotEmpty())
        val page = api.setPage(PageSetting(enabled=true,autoConfirm=false))
        assertTrue(page.enabled)

        // Exercise the web customer's real OTP/cookie/CSRF flow, then resolve its request as the Android master.
        val web = OkHttpClient()
        var cookie: String? = null
        var csrf: String? = null
        fun post(route: String, payload: JsonObject): JsonObject {
            val request = Request.Builder().url("$url/$route").post(payload.toString().toRequestBody("application/json".toMediaType()))
            cookie?.let { request.header("Cookie",it) }; csrf?.let { request.header("X-CSRF-Token",it) }
            return web.newCall(request.build()).execute().use { response ->
                check(response.isSuccessful) { "Customer request failed: ${response.code}" }
                response.header("Set-Cookie")?.let { cookie = it.substringBefore(';') }
                wireJson.parseToJsonElement(response.body!!.string()).jsonObject
            }
        }
        val customerChallenge = post("customer/auth/request-code",buildJsonObject { put("phone","+77000000003") })
        val customer = post("customer/auth/verify",buildJsonObject { put("challengeId",customerChallenge.getValue("challengeId")); put("code",codes.getValue("+77000000003")) })
        csrf = customer.getValue("csrfToken").jsonPrimitive.content
        fun customerBooking(): String {
            val available = runBlocking { api.availability(day,60).first() }
            return post("customer/masters/${page.slug}/bookings",buildJsonObject {
                put("requestId",newId()); put("name","Web Client"); put("note","Web request")
                put("serviceIds",JsonArray(listOf(JsonPrimitive(service.id)))); put("start",available)
                put("expectedMinutes",60); put("expectedTotalMinor",service.priceMinor)
            }).getValue("id").jsonPrimitive.content
        }
        val requestId = customerBooking()
        assertEquals("pending",api.workspace().events.first { it.id == requestId }.status)
        api.confirm(requestId)
        assertEquals("scheduled",api.workspace().events.first { it.id == requestId }.status)
        val declined = customerBooking(); api.cancel(declined)
        assertEquals("cancelled",api.workspace().events.first { it.id == declined }.status)
        api.setPage(PageSetting(autoConfirm=true))
        val automatic = customerBooking()
        assertEquals("scheduled",api.workspace().events.first { it.id == automatic }.status)

        val other = Api(url,true,MemorySessionStore())
        val secondChallenge = other.requestCode("+77000000002")
        other.verify(secondChallenge.challengeId,codes.getValue("+77000000002").jsonPrimitive.content)
        assertTrue(other.workspace().clients.isEmpty()); assertTrue(other.workspace().events.isEmpty())
        assertTrue(other.workspace().customServices.isEmpty())
        assertFailsWith<ApiFailure> { other.deleteCustomService(custom.id) }.also { assertEquals(404,it.status) }
        api.deleteCustomService(custom.id); assertTrue(api.workspace().customServices.isEmpty())
        assertFailsWith<ApiFailure> { other.cancel(requestId) }.also { assertEquals(404,it.status) }
        other.logout()
        assertEquals(api.workspace().master.id,Api(url,true,store).workspace().master.id)
        api.logout(); assertNull(store.read(url)); assertNull(api.session)
    }
}
