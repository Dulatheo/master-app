package kz.masterapp.core

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.*
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Test
import java.time.*
import java.util.TimeZone
import kotlin.test.*

class CoreTest {
    @Test fun serviceColorsSurviveSerializationAndOldServicesHaveStableColors() {
        val old = Json.decodeFromString<Service>("""{"id":"aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa","name":"Hair","minutes":30,"priceMinor":500000}""")
        assertEquals("#7C3AED", old.resolvedColor)
        val selected = old.copy(color = "#BE185D")
        assertEquals(selected, Json.decodeFromString<Service>(Json.encodeToString(Service.serializer(), selected)))
        assertEquals("#BE185D", selected.resolvedColor)
    }

    @Test fun clientConfirmationsReadFromTheServerAndDefaultOnForAnOlderOne() {
        val event = wireJson.decodeFromString<Event>("""{"id":"e","kind":"booking","start":"2026-11-18T11:00:00.000Z","end":"2026-11-18T12:00:00.000Z","clientConfirmedAt":"2026-11-18T09:05:00.000Z"}""")
        assertEquals("2026-11-18T09:05:00.000Z", event.clientConfirmedAt)
        assertNull(wireJson.decodeFromString<Event>("""{"id":"e","kind":"booking","start":"2026-11-18T11:00:00.000Z","end":"2026-11-18T12:00:00.000Z"}""").clientConfirmedAt)
        assertEquals(PushSettings(bookingRequests = true, cancellations = false, confirmations = true),
            wireJson.decodeFromString<PushSettings>("""{"bookingRequests":true,"cancellations":false}"""))
        assertEquals(false, wireJson.decodeFromString<PushSettings>("""{"bookingRequests":true,"cancellations":true,"confirmations":false}""").confirmations)
    }

    @Test fun clientContactRoundTripsWithTheServerShape() {
        val contact = wireJson.decodeFromString<ClientContact>("""{"enabled":true,"phone":"+77017778899"}""")
        assertEquals(ClientContact(true, "+77017778899"), contact)
        assertEquals("""{"enabled":true,"phone":"+77017778899"}""", wireJson.encodeToString(ClientContact.serializer(), contact))
    }

    @Test fun serverPolicyRejectsPublicCleartextAndCredentials() {
        for (url in listOf("http://10.0.2.2:3000/v1", "http://MacBook-Pro-Dulat.local:3000/v1", "http://192.168.1.5:3000/v1",
            "http://example.com/v1", "http://172.32.0.1/v1", "http://mac.local.evil/v1", "https://user:secret@example.com/v1", "https://example.com/v1?token=x", "https://example.com/v1#x", "https://example.com")) assertNull(validApiUrl(url, true), url)
        assertNull(validApiUrl("http://127.0.0.1:3000/v1", false))
        assertNotNull(validApiUrl("https://api.example.kz/v1", false))
    }
    @Test fun pricePreservesTiynAndRejectsRoundingOrOverflow() {
        assertEquals(199050L, parsePrice("1990,50"))
        assertEquals(0L, parsePrice("0"))
        assertNull(parsePrice("1.999")); assertNull(parsePrice("-1")); assertNull(parsePrice("10000000.01"))
        assertEquals("1 990.5 ₸", money(199050))
        assertEquals("12 000 ₸", money(1200000))
    }
    @Test fun datesAlwaysUseAlmatyAndIncludeSeconds() {
        val previous = TimeZone.getDefault()
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("America/Los_Angeles"))
            assertEquals("2030-01-02T09:00:00+05:00", startAt(LocalDate.of(2030,1,2), 540))
            assertEquals(LocalDate.of(2030,1,2), dayOf("2030-01-01T20:00:00Z"))
        } finally { TimeZone.setDefault(previous) }
    }
    @Test fun breaksRespectPendingEventsClosedDaysAndWorkdayOffsets() {
        val day = LocalDate.of(2030,1,2)
        val profile = Profile(hours = Hours(listOf(2), 550, 730, 600, 630))
        val event = Event("event", "booking", start = startAt(day,580), end = startAt(day,610), status = "pending")
        val w = Workspace(Master("m", "+77000000001", true, profile), events = listOf(event))
        val slots = breakSlots(w,day,30,Instant.EPOCH)
        assertTrue(startAt(day,550) in slots)
        assertFalse(startAt(day,565) in slots)
        assertTrue(startAt(day,610) in slots) // Personal breaks may overlap the regular break.
        assertTrue(breakSlots(w.copy(closedDays = listOf(day.toString())),day,30,Instant.EPOCH).isEmpty())
        assertTrue(breakSlots(w,day.plusDays(1),30,Instant.EPOCH).isEmpty())
    }
    @Test fun workplaceIntervalsRespectBoundariesAndDateOverrides() {
        val date = LocalDate.of(2030,1,2)
        val a = Workplace(city="Алматы", address="А")
        val b = Workplace(city="Алматы", address="Б")
        val p = Profile(workplaces=listOf(a,b), defaultWorkplaceId=a.id, workIntervals=listOf(
            WorkInterval(weekday=2,start=600,end=720,workplaceId=a.id),
            WorkInterval(weekday=2,start=780,end=900,workplaceId=b.id)))
        assertEquals(a, p.workplaceAt(startAt(date,660),60))
        assertNull(p.workplaceAt(startAt(date,675),60))
        assertEquals(b, p.workplaceAt(startAt(date,780),60))
        val exception = p.copy(workIntervals=p.workIntervals!! + WorkInterval(date=date.toString(), start=960,end=1080,workplaceId=b.id))
        assertNull(exception.workplaceAt(startAt(date,600),30))
        assertEquals(b,exception.workplaceAt(startAt(date,960),30))
        val w = Workspace(Master("m","+77000000001",true,exception))
        val slots = breakSlots(w,date,60,Instant.EPOCH)
        assertEquals(startAt(date,960),slots.first())
        assertEquals(startAt(date,1020),slots.last())
    }
    @Test fun overlappingTimelineUsesLanesButTouchingEventsReuseThem() {
        fun event(id: String, from: Int, to: Int) = Event(id,"booking",start=startAt(LocalDate.of(2030,1,2),from),end=startAt(LocalDate.of(2030,1,2),to))
        val lanes = timelineLanes(listOf(event("a",540,600),event("b",570,630),event("c",600,660),event("d",660,700)))
        assertEquals(listOf(0,1,0,0),lanes.map { it.index }); assertEquals(listOf(2,2,2,1),lanes.map { it.count })
    }
    @Test fun nullableBreakClientAndIncompleteProfileDecode() {
        val w = wireJson.decodeFromString<Workspace>("""{"master":{"id":"m","phone":"+77000000001","profile":{},"profileComplete":false},"events":[{"id":"e","kind":"break","clientId":null,"clientName":null,"clientPhone":null,"start":"2030-01-01T04:00:00Z","end":"2030-01-01T05:00:00Z","services":[]}]}""")
        assertEquals("",w.events.single().clientName); assertEquals("",w.master.profile.firstName)
    }
    private fun withApi(test: suspend (Api, MockWebServer, MemorySessionStore) -> Unit) = runBlocking {
        MockWebServer().use { server ->
            server.start()
            val store = MemorySessionStore()
            val url = server.url("/v1").toString()
            store.write(url, Session("token", "2099-01-01T00:00:00Z", "master"))
            test(Api(url,true,store), server, store)
        }
    }
    @Test fun reminderTimeGoesWithTheBookingOnlyWhenTheReminderIsOnAndTheDefaultRoundTrips() = withApi { api, server, _ ->
        val client = Client(id = "aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa", name = "Асем", phone = "+77011234567")
        val service = Service(id = "bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb", name = "Маникюр", minutes = 60, priceMinor = 700000)
        repeat(2) { server.enqueue(MockResponse().setResponseCode(201).setBody("""{"ids":["e"]}""")) }
        api.createBooking(client, listOf(service), listOf("2026-11-18T11:00:00.000Z"), "", remindClient = true, reminderLead = "evening")
        assertEquals("evening", wireJson.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject["reminderLead"]?.jsonPrimitive?.content)
        api.createBooking(client, listOf(service), listOf("2026-11-18T12:00:00.000Z"), "", remindClient = false, reminderLead = "evening")
        assertNull(wireJson.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject["reminderLead"])
        server.enqueue(MockResponse().setBody("""{"lead":"morning"}"""))
        assertEquals(ReminderSettings("morning"), api.reminderSettings())
        assertEquals("/v1/reminder-settings", server.takeRequest().path)
        server.enqueue(MockResponse().setBody("""{"lead":"day"}"""))
        assertEquals("day", api.saveReminderSettings(ReminderSettings("day")).lead)
        assertEquals("""{"lead":"day"}""", server.takeRequest().body.readUtf8())
        assertEquals(6, reminderLeads.size)
    }
    @Test fun expensesReadAMonthAndSendTheirSaves() = withApi { api, server, _ ->
        server.enqueue(MockResponse().setBody("""{"month":"2026-11","today":"2026-11-04","totalMinor":12240000,
            "categories":[{"category":"rent","totalMinor":12000000},{"category":"transport","totalMinor":240000}],
            "items":[{"id":"a","amountMinor":12000000,"category":"rent","note":"Аренда кресла","spentOn":"2026-10-31","repeatMonthly":true,"stoppedOn":"2026-11-03","occursOn":"2026-11-30"},
            {"id":"b","amountMinor":240000,"category":"transport","note":"","spentOn":"2026-11-04","repeatMonthly":false,"stoppedOn":null,"occursOn":"2026-11-04"}]}"""))
        val month = api.expenses("2026-11")
        assertEquals("/v1/expenses?month=2026-11", server.takeRequest().path)
        assertEquals(listOf("2026-11-30", "2026-11-04"), month.items.map { it.occursOn })
        assertTrue(month.items[0].stopped); assertFalse(month.items[1].stopped)
        server.enqueue(MockResponse().setBody("""{"month":"2026-11","today":"2026-11-04","totalMinor":0,"categories":[],"items":[]}"""))
        api.expenses(null)
        assertEquals("/v1/expenses", server.takeRequest().path)
        val saved = """{"id":"a","amountMinor":12000000,"category":"rent","note":"","spentOn":"2026-10-31","repeatMonthly":true,"stoppedOn":null}"""
        server.enqueue(MockResponse().setResponseCode(201).setBody(saved))
        assertEquals("2026-10-31", api.saveExpense(null, ExpenseInput(12_000_000, "rent", "2026-10-31", "", "monthly")).occursOn)
        val created = server.takeRequest()
        assertEquals("POST" to "/v1/expenses", created.method to created.path)
        assertEquals("monthly", wireJson.parseToJsonElement(created.body.readUtf8()).jsonObject["repeat"]!!.jsonPrimitive.content)
        server.enqueue(MockResponse().setBody(saved)); api.saveExpense("a", ExpenseInput(12_000_000, "rent", "2026-10-31", "", "stopped"))
        assertEquals("PUT" to "/v1/expenses/a", server.takeRequest().let { it.method to it.path })
        server.enqueue(MockResponse().setBody(saved)); api.stopExpense("a")
        assertEquals("PUT" to "/v1/expenses/a/stop", server.takeRequest().let { it.method to it.path })
        server.enqueue(MockResponse().setBody("""{"ok":true}""")); api.deleteExpense("a")
        assertEquals("DELETE" to "/v1/expenses/a", server.takeRequest().let { it.method to it.path })
    }
    @Test fun accountDeletionRequestsACodeAndConfirmsItWithoutLoggingOut() = withApi { api, server, store ->
        server.enqueue(MockResponse().setBody("""{"challengeId":"c1","expiresAt":"2026-11-10T12:05:00Z","retryAfterSeconds":60}"""))
        val challenge = api.accountDeletionCode()
        val codeRequest = server.takeRequest()
        assertEquals("POST" to "/v1/account/deletion-code", codeRequest.method to codeRequest.path)
        assertEquals("Bearer token", codeRequest.getHeader("Authorization"))
        assertEquals(60, challenge.retryAfterSeconds)
        assertNotNull(api.session)
        server.enqueue(MockResponse().setBody("""{"ok":true}"""))
        api.deleteAccount(challenge.challengeId, "123456")
        val deleteRequest = server.takeRequest()
        assertEquals("POST" to "/v1/account/delete", deleteRequest.method to deleteRequest.path)
        val body = wireJson.parseToJsonElement(deleteRequest.body.readUtf8()).jsonObject
        assertEquals("c1", body["challengeId"]!!.jsonPrimitive.content)
        assertEquals("123456", body["code"]!!.jsonPrimitive.content)
        assertNull(api.session); assertNull(store.read(api.baseUrl))
        assertEquals(2, server.requestCount)
    }
    @Test fun accountDeletionErrorsKeepTheSession() = withApi { api, server, store ->
        server.enqueue(MockResponse().setResponseCode(429).setBody("""{"statusCode":429,"message":"Too many","key":"account.deleteCodeRateLimited"}"""))
        val limited = assertFailsWith<ApiFailure> { api.accountDeletionCode() }
        assertEquals(429 to "account.deleteCodeRateLimited", limited.status to limited.key)
        server.enqueue(MockResponse().setResponseCode(400).setBody("""{"statusCode":400,"message":"Bad code","key":"account.deleteCodeInvalid"}"""))
        val invalid = assertFailsWith<ApiFailure> { api.deleteAccount("c1", "123456") }
        assertEquals(400 to "account.deleteCodeInvalid", invalid.status to invalid.key)
        assertNotNull(api.session); assertNotNull(store.read(api.baseUrl))
    }
    @Test fun mutationsReuseIdAfterAmbiguousFailureAndResetAfterSuccess() = withApi { api, server, _ ->
        val client = Client(name="Test",phone="+77000000002")
        server.enqueue(MockResponse().setResponseCode(503).setBody("{}"))
        assertFailsWith<ApiFailure> { api.createClient(client) }
        val first = wireJson.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject
        server.enqueue(MockResponse().setBody("""{"id":"${client.id}"}"""))
        api.createClient(client)
        val second = wireJson.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject
        assertEquals(first["requestId"],second["requestId"])
        server.enqueue(MockResponse().setBody("""{"id":"${client.id}"}""")); api.createClient(client)
        val third = wireJson.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject
        assertNotEquals(second["requestId"],third["requestId"])
    }
    @Test fun unauthorizedClearsSessionButTemporaryFailureDoesNot() = withApi { api, server, store ->
        server.enqueue(MockResponse().setResponseCode(503).setBody("{}"))
        assertFailsWith<ApiFailure> { api.workspace() }; assertNotNull(api.session); assertNotNull(store.read(api.baseUrl))
        server.enqueue(MockResponse().setResponseCode(401).setBody("{}"))
        assertFailsWith<ApiFailure> { api.workspace() }; assertNull(api.session); assertNull(store.read(api.baseUrl))
    }
    @Test fun profileSerializesRequiredNullsWithoutInvalidOptionalPhotoFields() = withApi { api, server, _ ->
        server.enqueue(MockResponse().setBody("""{"profile":{},"profileComplete":true}"""))
        api.profile(Profile(firstName="Test",photos=Photos(avatar=Photo(data="jpeg"))))
        val request = server.takeRequest()
        assertEquals("Bearer token",request.getHeader("Authorization"))
        val body = wireJson.parseToJsonElement(request.body.readUtf8()).jsonObject
        assertEquals(JsonNull,body["dateOfBirth"]); assertEquals(JsonNull,body["specialization"])
        assertFalse(body.getValue("photos").jsonObject.getValue("avatar").jsonObject.containsKey("category"))
        server.enqueue(MockResponse().setBody("""{"profile":{},"profileComplete":true}""")); api.profile(Profile(firstName="Test"))
        assertEquals(JsonNull,wireJson.parseToJsonElement(server.takeRequest().body.readUtf8()).jsonObject.getValue("photos").jsonObject["avatar"])
    }
    @Test fun sessionsDoNotLeakToOtherServersAndRedirectsAreNotFollowed() = withApi { api, server, store ->
        assertNull(Api("https://other.example.kz/v1",false,store).session)
        server.enqueue(MockResponse().setResponseCode(302).setHeader("Location","https://other.example.kz/v1/workspace"))
        val error = assertFailsWith<ApiFailure> { api.workspace() }
        assertEquals(302,error.status)
    }
}
