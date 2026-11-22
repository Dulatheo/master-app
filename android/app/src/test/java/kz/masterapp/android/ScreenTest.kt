package kz.masterapp.android

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import org.robolectric.Shadows.shadowOf
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.core.app.ApplicationProvider
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import kz.masterapp.android.support.importAvatar
import kz.masterapp.android.support.openBooking
import kz.masterapp.android.support.openProfile
import kz.masterapp.android.support.saveProfile
import kz.masterapp.core.*
import okhttp3.mockwebserver.*
import org.junit.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.time.ZonedDateTime
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w393dp-h852dp-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ScreenTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val server = MockWebServer()
    private val application = ApplicationProvider.getApplicationContext<Application>()
    private val service = Service(name = "Женская стрижка", priceMinor = 800000)
    private val client = Client(name = "Алина Сергеева", phone = "+77000000003", note = "Чувствительная кожа")
    private val profile = Profile(firstName="Айгерим",lastName="Асанова",specialization="Парикмахер",city="Алматы",services=listOf(service))
    private val event = Event(newId(),"booking",client.id,client.name,client.phone,startAt(today(),600),startAt(today(),660),listOf(service),"Стрижка до плеч. Использовать средства для чувствительной кожи.")
    @Volatile private var workspace = Workspace(Master("master","+77000000001",true,profile),listOf(client),listOf(event),bookingPage=BookingPage("m-test",true,false))
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private val profileStore get() = dependencies.profileStore
    private val loads = java.util.concurrent.atomic.AtomicInteger()
    private val requestLoads = java.util.concurrent.atomic.AtomicInteger()
    @Volatile private var requestedPhone: String? = null
    @Volatile private var bookingBody: JsonObject? = null
    @Volatile private var promotions = listOf<Promotion>()
    /** "METHOD /path" of every /v1/promotions request, in arrival order. */
    private val promotionCalls = java.util.concurrent.CopyOnWriteArrayList<String>()
    /** When set, a promotion save (not the read) waits for it after arriving. */
    @Volatile private var promotionSaveGate: java.util.concurrent.CountDownLatch? = null
    private val promotionSaveHeld = java.util.concurrent.CountDownLatch(1)
    /** The body of every `PUT /v1/booking-page`, in arrival order. */
    private val pagePuts = java.util.concurrent.CopyOnWriteArrayList<String>()
    /** When set, a booking-page save waits for it after arriving. */
    @Volatile private var pagePutGate: java.util.concurrent.CountDownLatch? = null
    private val pagePutHeld = java.util.concurrent.CountDownLatch(1)
    /** Schedule requests (home, days, bookings, breaks, closed days) in arrival order. */
    private val scheduleCalls = java.util.concurrent.CopyOnWriteArrayList<String>()
    @Volatile private var breakBody: JsonObject? = null
    @Volatile private var failBooking = false
    @Volatile private var failAvailability = false
    private val closedBodies = java.util.concurrent.CopyOnWriteArrayList<Boolean>()
    /** When set, a closed-days save waits for it after arriving. */
    @Volatile private var closedPutGate: java.util.concurrent.CountDownLatch? = null
    private val closedPutHeld = java.util.concurrent.CountDownLatch(1)
    private val notificationGets = java.util.concurrent.atomic.AtomicInteger()
    private val availabilityQueries =java.util.concurrent.CopyOnWriteArrayList<String>()
    @Volatile private var groupSettings = ClientGroupSettings.Defaults
    /** Same rules as the server: long ago, then regular, then new; blocked clients count only as blocked. */
    private fun groupOf(visitDays: List<java.time.LocalDate>, g: ClientGroupSettings): String? {
        if (visitDays.isEmpty()) return null
        val ages = visitDays.map { java.time.temporal.ChronoUnit.DAYS.between(it, today()).toInt() }
        return when {
            ages.min() > g.lapsedDays -> "lapsed"
            ages.count { it <= g.regularDays } >= g.regularVisits -> "regular"
            ages.max() <= g.newDays -> "new"
            else -> null
        }
    }
    private fun visitDays(id: String) = workspace.events.filter { it.clientId == id && it.kind == "booking" && it.status == "scheduled" && instant(it.end) <= java.time.Instant.now() }.map { dayOf(it.end) }
    private fun groupCounts(g: ClientGroupSettings) = workspace.clients.fold(ClientGroupCounts()) { c, person ->
        if (person.blocked) c.copy(blocked = c.blocked + 1) else when (groupOf(visitDays(person.id), g)) {
            "new" -> c.copy(all = c.all + 1, new = c.new + 1); "regular" -> c.copy(all = c.all + 1, regular = c.regular + 1)
            "lapsed" -> c.copy(all = c.all + 1, lapsed = c.lapsed + 1); else -> c.copy(all = c.all + 1)
        }
    }
    private val seenNotifications = mutableSetOf<String>()
    @Before fun before() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse = when {
                request.path == "/v1/clients/${client.id}/block" && request.method == "PUT" -> {
                    val blocked = request.body.readUtf8().contains("true")
                    workspace = workspace.copy(clients = workspace.clients.map { if (it.id == client.id) it.copy(blocked = blocked) else it })
                    MockResponse().setBody("{\"ok\":true}")
                }
                request.path == "/v1/profile/preview" -> MockResponse().setBody("{\"token\":\"preview\",\"affected\":[]}")
                request.path == "/v1/profile" && request.method == "PUT" -> {
                    val saved = wireJson.decodeFromString<Profile>(request.body.readUtf8())
                    workspace = workspace.copy(master = workspace.master.copy(profileComplete = true, profile = saved))
                    MockResponse().setBody(wireJson.encodeToString(ProfileResult(saved, true)))
                }
                request.path == "/v1/bookings" && request.method == "POST" -> {
                    val body = wireJson.parseToJsonElement(request.body.readUtf8()).jsonObject
                    scheduleCalls.add("POST /v1/bookings")
                    if (failBooking) MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}") else {
                        bookingBody = body
                        val start = body["starts"]!!.jsonArray[0].jsonPrimitive.content
                        val booked = wireJson.decodeFromJsonElement<List<Service>>(body["services"]!!)
                        val id = newId()
                        val clientId = body["client"]!!.jsonObject["id"]!!.jsonPrimitive.content
                        val chosen = body["discount"]?.jsonObject?.let { d ->
                            when (d["source"]!!.jsonPrimitive.content) {
                                "personal" -> workspace.clients.first { it.id == clientId }.discount!!.let { VisitDiscount("personal", it) }
                                "promotion" -> VisitDiscount.promotion(promotions.first { it.id == d["id"]!!.jsonPrimitive.content })
                                else -> VisitDiscount("custom", ClientDiscount(d["kind"]!!.jsonPrimitive.content, d["value"]!!.jsonPrimitive.long))
                            }
                        }
                        workspace = workspace.copy(events = workspace.events + event.copy(id = id, start = start,
                            end = java.time.OffsetDateTime.parse(start).plusMinutes(booked.sumOf { it.minutes }.toLong()).toString(), services = booked,
                            discount = chosen?.booked(booked.sumOf { it.priceMinor })))
                        MockResponse().setResponseCode(201).setBody(wireJson.encodeToString(BookingResult(listOf(id))))
                    }
                }
                request.path?.matches(Regex("/v1/bookings/[^/]+/(cancel|confirm)")) == true && request.method == "PUT" -> {
                    val id = request.path!!.split('/')[3]
                    val status = if (request.path!!.endsWith("confirm")) "scheduled" else "cancelled"
                    workspace = workspace.copy(events = workspace.events.map { if (it.id == id) it.copy(status = status) else it })
                    MockResponse().setBody("""{"ok":true}""")
                }
                request.path?.matches(Regex("/v1/bookings/[^/]+/note")) == true && request.method == "PUT" -> {
                    val id = request.path!!.split('/')[3]
                    val note = wireJson.parseToJsonElement(request.body.readUtf8()).jsonObject["note"]!!.jsonPrimitive.content
                    workspace = workspace.copy(events = workspace.events.map { if (it.id == id) it.copy(note = note) else it })
                    MockResponse().setBody("""{"note":${wireJson.encodeToString(note)}}""")
                }
                request.path?.matches(Regex("/v1/bookings/[^/]+/amount")) == true && request.method == "PUT" -> {
                    val id = request.path!!.split('/')[3]
                    val amount = wireJson.parseToJsonElement(request.body.readUtf8()).jsonObject["amountMinor"]!!.jsonPrimitive.longOrNull
                    workspace = workspace.copy(events = workspace.events.map { if (it.id == id) it.copy(finalMinor = amount) else it })
                    MockResponse().setBody("""{"amountMinor":$amount}""")
                }
                request.path?.matches(Regex("/v1/bookings/[^/]+/restore")) == true && request.method == "PUT" -> {
                    val id = request.path!!.split('/')[3]
                    workspace = workspace.copy(events = workspace.events.map { if (it.id == id) it.copy(status = "scheduled") else it })
                    MockResponse().setBody("""{"ok":true}""")
                }
                request.path?.matches(Regex("/v1/bookings/[^/]+/attendance")) == true && request.method == "PUT" -> {
                    val id = request.path!!.split('/')[3]
                    val noShow = request.body.readUtf8().contains("true")
                    workspace = workspace.copy(events = workspace.events.map { if (it.id == id) it.copy(status = if (noShow) "no_show" else "scheduled") else it })
                    MockResponse().setBody("""{"ok":true}""")
                }
                request.path == "/v1/workspace" -> { loads.incrementAndGet(); MockResponse().setBody(wireJson.encodeToString(workspace)) }
                request.path == "/v1/breaks" && request.method == "POST" -> {
                    val body = wireJson.parseToJsonElement(request.body.readUtf8()).jsonObject
                    scheduleCalls.add("POST /v1/breaks")
                    breakBody = body
                    val start = body["start"]!!.jsonPrimitive.content
                    val id = newId()
                    workspace = workspace.copy(events = workspace.events + Event(id, "break", start = start,
                        end = java.time.OffsetDateTime.parse(start).plusMinutes(body["minutes"]!!.jsonPrimitive.long).toString()))
                    MockResponse().setResponseCode(201).setBody(wireJson.encodeToString(IdResult(id)))
                }
                request.path?.startsWith("/v1/closed-days/") == true && request.method == "PUT" -> {
                    val day = request.path!!.substringAfterLast('/')
                    val closed = request.body.readUtf8().contains("true")
                    scheduleCalls.add("PUT /v1/closed-days/$day")
                    closedBodies.add(closed)
                    closedPutGate?.let { closedPutHeld.countDown(); it.await(10, java.util.concurrent.TimeUnit.SECONDS) }
                    workspace = workspace.copy(closedDays = workspace.closedDays.filter { it != day } + if (closed) listOf(day) else emptyList())
                    MockResponse().setBody("{\"ok\":true}")
                }
                request.path == "/v1/home" -> {
                    scheduleCalls.add("GET /v1/home")
                    loads.incrementAndGet()
                    val day = today().toString()
                    val events = workspace.events.filter { dayOf(it.start).toString() == day && it.status == "scheduled" && (it.kind == "booking" || it.kind == "break") }
                    MockResponse().setBody(wireJson.encodeToString(HomePage(workspace.master, events, day in workspace.closedDays, day)))
                }
                request.path == "/v1/marked-days" -> {
                    val days = workspace.events.filter { it.kind == "booking" && it.status == "scheduled" }.map { dayOf(it.start).toString() }.distinct().sorted()
                    MockResponse().setBody(wireJson.encodeToString(MarkedDays(days)))
                }
                request.path?.matches(Regex("/v1/days/\\d{4}-\\d{2}-\\d{2}")) == true -> {
                    val day = request.path!!.substringAfterLast('/')
                    scheduleCalls.add("GET /v1/days/$day")
                    val events = workspace.events.filter { dayOf(it.start).toString() == day && it.status != "cancelled" && it.status != "no_show" }
                    MockResponse().setBody(wireJson.encodeToString(DayPage(day, events, day in workspace.closedDays)))
                }
                request.method == "POST" && request.path == "/v1/clients" -> {
                    val created = wireJson.decodeFromJsonElement<Client>(wireJson.parseToJsonElement(request.body.readUtf8()).jsonObject["client"]!!)
                    workspace = workspace.copy(clients = workspace.clients + created)
                    MockResponse().setResponseCode(201).setBody(wireJson.encodeToString(IdResult(created.id)))
                }
                request.method == "GET" && request.path == "/v1/clients" -> {
                    val now = java.time.Instant.now()
                    val items = workspace.clients.map { person ->
                        val visits = workspace.events.filter { it.clientId == person.id && it.kind == "booking" && it.status == "scheduled" && instant(it.end) <= now }
                        ClientListItem(person.id, person.name, person.phone, person.note, person.blocked, visits.size, visits.maxByOrNull { it.end }?.end,
                            visits.minByOrNull { it.end }?.end, groupOf(visitDays(person.id), groupSettings), person.discount)
                    }
                    MockResponse().setBody(wireJson.encodeToString(ClientListPage(items, groupSettings, groupCounts(groupSettings))))
                }
                request.requestUrl?.encodedPath == "/v1/client-groups" && request.method == "GET" -> {
                    val url = request.requestUrl!!
                    val preview = url.queryParameter("newDays")?.let {
                        ClientGroupSettings(it.toInt(), url.queryParameter("regularVisits")!!.toInt(), url.queryParameter("regularDays")!!.toInt(), url.queryParameter("lapsedDays")!!.toInt())
                    }
                    MockResponse().setBody(wireJson.encodeToString(ClientGroupsPage(groupSettings, ClientGroupSettings.Defaults, groupCounts(preview ?: groupSettings))))
                }
                request.requestUrl?.encodedPath == "/v1/client-groups" && request.method == "PUT" -> {
                    groupSettings = wireJson.decodeFromString(request.body.readUtf8())
                    MockResponse().setBody(wireJson.encodeToString(ClientGroupsPage(groupSettings, ClientGroupSettings.Defaults, groupCounts(groupSettings))))
                }
                request.path == "/v1/promotions" && request.method == "GET" -> {
                    promotionCalls.add("GET /v1/promotions")
                    MockResponse().setBody(wireJson.encodeToString(PromotionsPage(promotions, today().toString())))
                }
                request.path?.startsWith("/v1/promotions") == true -> {
                    promotionCalls.add("${request.method} ${request.path}")
                    promotionSaveGate?.let { gate ->
                        promotionSaveHeld.countDown()
                        check(gate.await(10, java.util.concurrent.TimeUnit.SECONDS))
                    }
                    val id = request.path!!.split('/').getOrNull(3)
                    when {
                        request.method == "DELETE" -> { promotions = promotions.filterNot { it.id == id }; MockResponse().setBody("{\"ok\":true}") }
                        request.path!!.endsWith("/stop") -> {
                            promotions = promotions.map { if (it.id == id) it.copy(stopped = true) else it }
                            MockResponse().setBody(wireJson.encodeToString(promotions.first { it.id == id }))
                        }
                        else -> {
                            val input = wireJson.decodeFromString<PromotionInput>(request.body.readUtf8())
                            val saved = Promotion(id ?: newId(), input.name, input.kind, input.value, input.startsOn, input.endsOn)
                            promotions = promotions.filterNot { it.id == saved.id } + saved
                            MockResponse().setResponseCode(if (id == null) 201 else 200).setBody(wireJson.encodeToString(saved))
                        }
                    }
                }
                request.path?.matches(Regex("/v1/clients/[^/]+/discount")) == true -> {
                    val id = request.path!!.split('/')[3]
                    val discount = if (request.method == "DELETE") null else wireJson.decodeFromString<ClientDiscount>(request.body.readUtf8())
                    workspace = workspace.copy(clients = workspace.clients.map { if (it.id == id) it.copy(discount = discount) else it })
                    MockResponse().setBody("""{"discount":${if (discount == null) "null" else wireJson.encodeToString(discount)}}""")
                }
                request.path?.matches(Regex("/v1/clients/[^/]+")) == true && request.method == "GET" -> {
                    val id = request.path!!.split('/')[3]
                    val person = workspace.clients.first { it.id == id }
                    val now = java.time.Instant.now()
                    val mine = workspace.events.filter { it.clientId == id && it.kind == "booking" }
                    val done = mine.filter { it.status == "scheduled" && instant(it.end) <= now }.sortedBy { it.start }
                    val total = done.sumOf { it.cost }
                    val stats = ClientCardStats(done.size, total, if (done.isEmpty()) 0 else total / done.size,
                        if (done.size >= 3) 3 else null, if (done.size >= 3) done.first().services.first().name else null, done.firstOrNull()?.start, done.lastOrNull()?.start)
                    val next = mine.filter { it.active && instant(it.end) > now }.minByOrNull { it.start }
                    val item = ClientListItem(person.id, person.name, person.phone, person.note, person.blocked, done.size, done.lastOrNull()?.end, done.firstOrNull()?.end,
                        groupOf(visitDays(id), groupSettings), person.discount)
                    MockResponse().setBody(wireJson.encodeToString(ClientCardPage(item, stats, next)))
                }
                request.path?.matches(Regex("/v1/clients/[^/]+")) == true && request.method == "PUT" -> {
                    val id = request.path!!.split('/')[3]
                    val update = wireJson.decodeFromString<ClientUpdate>(request.body.readUtf8())
                    workspace = workspace.copy(clients = workspace.clients.map { if (it.id == id) it.copy(name = update.name, phone = update.phone, note = update.note) else it })
                    MockResponse().setBody("{\"ok\":true}")
                }
                request.path?.matches(Regex("/v1/clients/[^/]+/visits")) == true && request.method == "GET" -> {
                    val id = request.path!!.split('/')[3]
                    MockResponse().setBody(wireJson.encodeToString(EventPage(workspace.events.filter { it.clientId == id && it.kind == "booking" })))
                }
                request.requestUrl?.encodedPath == "/v1/history" -> {
                    val now = java.time.Instant.now()
                    val items = workspace.events.filter { event ->
                        event.kind == "booking" && when (event.status) {
                            "cancelled" -> instant(event.start) <= now
                            "scheduled", "no_show" -> instant(event.end) <= now
                            else -> false
                        }
                    }
                    val month = java.time.YearMonth.from(today())
                    val done = items.count { it.status == "scheduled" && java.time.YearMonth.from(dayOf(it.start)) == month }
                    val url = request.requestUrl!!
                    val period = HistoryPeriod.entries.firstOrNull { it.name.lowercase() == url.queryParameter("period") } ?: HistoryPeriod.ALL
                    val filter = HistoryFilter.entries.firstOrNull { it.name.lowercase() == url.queryParameter("filter") } ?: HistoryFilter.ALL
                    val all = appointmentHistory(items, period)
                    val filtered = all.filter { it.matches(filter) }
                    val offset = url.queryParameter("cursor")?.toIntOrNull() ?: 0
                    val page = filtered.drop(offset).take(20)
                    MockResponse().setBody(wireJson.encodeToString(HistoryPage(page, done,
                        if (offset + page.size < filtered.size) (offset + page.size).toString() else null,
                        HistoryStats(all.count { it.matches(HistoryFilter.DONE) }, all.count { !it.matches(HistoryFilter.DONE) }, historyRevenue(all)))))
                }
                request.method == "PUT" && request.path == "/v1/booking-page" -> {
                    val body = request.body.readUtf8()
                    pagePuts.add(body)
                    pagePutGate?.let { gate ->
                        pagePutHeld.countDown()
                        check(gate.await(10, java.util.concurrent.TimeUnit.SECONDS))
                    }
                    val setting = wireJson.decodeFromString<PageSetting>(body)
                    val current = workspace.bookingPage!!
                    val saved = current.copy(enabled = setting.enabled ?: current.enabled, autoConfirm = setting.autoConfirm ?: current.autoConfirm,
                        clientsOnly = setting.clientsOnly ?: current.clientsOnly)
                    workspace = workspace.copy(bookingPage = saved)
                    MockResponse().setBody(wireJson.encodeToString(saved))
                }
                request.method == "GET" && request.path == "/v1/booking-page" -> {
                    val now = java.time.Instant.now()
                    val month = java.time.YearMonth.from(today())
                    val done = workspace.events.count { it.kind == "booking" && it.status == "scheduled" && instant(it.end) <= now && java.time.YearMonth.from(dayOf(it.start)) == month }
                    MockResponse().setBody(wireJson.encodeToString(BookingPageView(workspace.bookingPage, done)))
                }
                request.method == "GET" && request.path == "/v1/custom-services" -> MockResponse().setBody(wireJson.encodeToString(CustomServicePage(workspace.customServices)))
                request.method == "GET" && request.path == "/v1/closed-days" -> MockResponse().setBody(wireJson.encodeToString(ClosedDayPage(workspace.closedDays)))
                request.path == "/v1/booking-requests" -> {
                    requestLoads.incrementAndGet()
                    MockResponse().setBody(wireJson.encodeToString(BookingRequestPage(workspace.events.filter { it.status == "pending" }.sortedBy { it.start })))
                }
                request.path?.startsWith("/v1/notifications") == true -> {
                    notificationGets.incrementAndGet()
                    val url = request.requestUrl!!
                    val filter = url.queryParameter("filter") ?: "all"
                    val limit = url.queryParameter("limit")?.toIntOrNull()?.coerceIn(1, 50) ?: 20
                    val cursor = url.queryParameter("cursor")
                    val all = workspace.events.mapNotNull { event ->
                        val kind = when (event.status) { "pending" -> "booking_request"; "cancelled" -> "booking_cancelled"; else -> null } ?: return@mapNotNull null
                        val id = "n-${event.id}"
                        MasterNotification(id, kind, event.createdAt ?: event.start, if (seenNotifications.contains(id)) event.createdAt ?: event.start else null, event)
                    }.sortedWith(compareByDescending<MasterNotification> { it.createdAt }.thenByDescending { it.id })
                    val sorted = all.filter { (it.kind == "booking_request" && filter != "cancellations") || (it.kind != "booking_request" && filter != "requests") }
                    val from = cursor?.let { token -> sorted.indexOfFirst { it.id == token }.let { if (it < 0) sorted.size else it + 1 } } ?: 0
                    val rest = sorted.drop(from)
                    val page = rest.take(limit)
                    seenNotifications += page.map { it.id }
                    val pending = all.count { it.kind == "booking_request" && it.event.status == "pending" }
                    MockResponse().setBody(wireJson.encodeToString(NotificationPage(page, if (rest.size > limit) page.last().id else null, all.count { it.readAt == null }, pending)))
                }
                request.path == "/v1/auth/request-code" -> { requestedPhone = wireJson.decodeFromString<RequestCode>(request.body.readUtf8()).phone; MockResponse().setBody(wireJson.encodeToString(Challenge("challenge", "2099-01-01T00:00:00Z", 60))) }
                request.path?.startsWith("/v1/availability") == true -> if (failAvailability) MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}") else MockResponse().also { availabilityQueries.add(request.path!!) }.setBody(wireJson.encodeToString(Availability(if (request.requestUrl!!.queryParameter("minutes") == "90") emptyList() else listOf(startAt(java.time.LocalDate.parse(request.requestUrl!!.queryParameter("day")),600)))))
                else -> MockResponse().setResponseCode(503).setBody("{}")
            }
        }
        server.start()
        application.getSharedPreferences("preferences",Context.MODE_PRIVATE).edit().clear().commit()
    }
    @After fun after() { promotionSaveGate?.countDown(); pagePutGate?.countDown(); closedPutGate?.countDown(); server.shutdown() }
    private fun launch(loggedIn: Boolean) {
        val store = MemorySessionStore()
        if (loggedIn) store.write(server.url("/v1").toString(),Session("test-token","2099-01-01T00:00:00Z","master"))
        compose.runOnUiThread { app = AppViewModel(application, store, server.url("/v1").toString()) }
        compose.setContent { App(dependencies, splash = false) }
        if (loggedIn) {
            compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); session.error != null || (session.workspace != null && !session.busy) }
            Assert.assertNull("Failed to load fixture: ${session.error?.message}", session.error)
        }
    }
    private fun countText(group: String) =
        compose.onNodeWithTag("count-$group").fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.Text].joinToString("") { it.text }
    private fun capture(name: String) {
        compose.waitForIdle()
        val output = File("build/screenshots/$name.png").apply { parentFile!!.mkdirs() }
        compose.runOnUiThread {
            val view = compose.activity.window.decorView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            output.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG,100,it) }
            bitmap.recycle()
        }
    }
    @Test fun introRunsOnceBeforePhoneEntry() {
        launch(false)
        compose.onNodeWithTag("phone-input").assertDoesNotExist()
        compose.onNodeWithText("Онлайн-запись в пару касаний").assertExists()
        compose.onNodeWithText("Войти").assertExists()
        capture("00-onboarding-1")
        compose.onNodeWithTag("onboarding-next").performClick()
        compose.onNodeWithText("Напомним клиенту за вас").assertExists()
        capture("00-onboarding-2")
        compose.onNodeWithTag("onboarding").performTouchInput { swipeLeft() }
        compose.onNodeWithText("Весь день — на одном экране").assertExists()
        capture("00-onboarding-3")
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithText("Напомним клиенту за вас").assertExists()
        compose.onNodeWithTag("onboarding-next").performClick()
        compose.onNodeWithTag("onboarding-next").performClick()
        compose.onNodeWithText("Видно, сколько вы заработали").assertExists()
        capture("00-onboarding-4")
        compose.onNodeWithTag("onboarding-next").performClick()
        compose.onNodeWithText("Все клиенты под рукой").assertExists()
        capture("00-onboarding-5")
        // "Skip" jumps straight to the last slide.
        compose.onNodeWithTag("onboarding-skip").performClick()
        compose.onNodeWithText("Возвращайте клиентов скидками").assertExists()
        capture("00-onboarding-6")
        compose.onNodeWithText("Начать").performClick()
        compose.onNodeWithTag("phone-input").assertExists()
        Assert.assertTrue(application.getSharedPreferences("preferences", Context.MODE_PRIVATE).getBoolean("introSeen", false))
    }
    @Test fun splashOpensContentAfterStartupConfiguration() {
        compose.runOnUiThread { app = AppViewModel(application, MemorySessionStore(), server.url("/v1").toString()) }
        // The update check answers through the main looper: run it until the answer is in, then stop the clock for the splash.
        val deadline = System.currentTimeMillis() + 10_000
        while (!dependencies.updates.checked && System.currentTimeMillis() < deadline) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle(); Thread.sleep(10)
        }
        Assert.assertTrue(dependencies.updates.checked)
        compose.mainClock.autoAdvance = false
        compose.setContent { App(dependencies) }
        compose.mainClock.advanceTimeBy(32)
        compose.waitForIdle()
        compose.onNodeWithTag("splash").assertDoesNotExist()
        compose.onNodeWithTag("onboarding").assertExists()
    }
    @Test fun splashWaitsForLoadingAndFinishesWithoutDelay() {
        val loading = androidx.compose.runtime.mutableStateOf(true)
        var finished = false
        compose.setContent {
            MasterTheme { SplashScreen(loading.value) { finished = true } }
        }
        compose.onNodeWithTag("splash").assertExists()
        compose.runOnIdle { Assert.assertFalse(finished) }
        capture("00-splash")
        compose.mainClock.autoAdvance = false
        compose.runOnIdle {
            loading.value = false
            androidx.compose.runtime.snapshots.Snapshot.sendApplyNotifications()
        }
        compose.mainClock.advanceTimeBy(32)
        compose.waitForIdle()
        compose.runOnIdle { Assert.assertTrue(finished) }
    }
    @Test fun successBannerLooksLikeDesign() {
        compose.setContent { MasterTheme { Box(Modifier.fillMaxSize().background(Soft)) { SuccessBanner("Услуга добавлена", 24.dp) {} } } }
        compose.mainClock.advanceTimeBy(1200)
        compose.onNodeWithText("Услуга добавлена").assertExists()
        capture("13-success-banner")
    }
    @Test fun historyLoadsNextTwentyWhenTwelfthRowIsVisible() {
        val past = today().minusDays(1)
        val visits = (0 until 45).map { index ->
            event.copy(id = newId(), start = startAt(past, 1200 - index * 5), end = startAt(past, 1201 - index * 5))
        }
        workspace = workspace.copy(events = visits)
        launch(true)
        compose.runOnUiThread { router.tab = 4; router.historyScreen = true }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.history.items.size == 20 && !dependencies.history.loading }
        Assert.assertEquals(45, dependencies.history.stats.done)
        compose.onNodeWithTag("history-list").performScrollToKey(visits[11].id)
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.history.items.size == 40 && !dependencies.history.loading }
        compose.onNodeWithTag("history-list").performScrollToKey(visits[31].id)
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.history.items.size == 45 && !dependencies.history.loading }
        Assert.assertNull(dependencies.history.cursor)
        Assert.assertEquals(45, dependencies.history.items.map { it.id }.toSet().size)
    }
    @Test fun completedVisitAmountIsEditedInPlaceAndReset() {
        val past = today().minusDays(1)
        val visit = event.copy(id = newId(), start = startAt(past, 600), end = startAt(past, 660))
        workspace = workspace.copy(events = workspace.events + visit)
        launch(true)
        compose.runOnUiThread { router.tab = 4; router.historyScreen = true }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("history-row-${visit.id}").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("history-row-${visit.id}").performClick()
        compose.onNodeWithTag("visit-amount-field").assertDoesNotExist()
        // The pencil next to "Стоимость" turns the price into a field grouped by thousands.
        compose.onNodeWithContentDescription("Изменить стоимость").performClick()
        compose.onNodeWithTag("visit-amount-field").performTextReplacement("12500")
        compose.onNodeWithTag("visit-amount-field").assertTextEquals("12 500")
        compose.onNodeWithTag("visit-amount-reset").assertDoesNotExist() // Nothing to reset yet.
        compose.onNodeWithTag("visit-amount-save").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && workspace.events.first { it.id == visit.id }.finalMinor == 1_250_000L }
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("visit-amount").fetchSemanticsNodes().isNotEmpty() }
        Assert.assertEquals("banner.amountSaved", session.banner?.key)
        compose.runOnUiThread { session.banner = null }
        compose.onNodeWithTag("visit-amount-field").assertDoesNotExist()
        compose.onNodeWithTag("visit-amount").assertTextEquals("12 500 ₸")
        compose.onNodeWithText("Изменено мастером").assertExists()
        capture("22-visit-amount-changed")
        // "Вернуть рассчитанную" goes back to the services minus the discount.
        compose.onNodeWithContentDescription("Изменить стоимость").performClick()
        compose.onNodeWithTag("visit-amount-reset").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && workspace.events.first { it.id == visit.id }.finalMinor == null }
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithText("Изменено мастером").fetchSemanticsNodes().isEmpty() }
        compose.runOnUiThread { session.banner = null }
    }
    @Test fun historyDetailsMarkAndRestoreNoShow() {
        val past = today().minusDays(1)
        val visit = event.copy(id = newId(), start = startAt(past, 600), end = startAt(past, 660))
        workspace = workspace.copy(events = workspace.events + visit)
        launch(true)
        compose.runOnUiThread { router.tab = 4; router.historyScreen = true }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("history-row-${visit.id}").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("history-row-${visit.id}").performClick()
        compose.onNodeWithTag("appointment-detail").assertExists()
        compose.onNodeWithText("Стрижка до плеч. Использовать средства для чувствительной кожи.", substring = true).assertExists()
        compose.onNodeWithTag("appointment-mark-no-show").performClick()
        compose.onNodeWithText("Запись будет отмечена как неявка", substring = true).assertExists()
        capture("21-history-no-show-confirm")
        compose.onNodeWithTag("appointment-confirm").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && dependencies.bookings.events.first { it.id == visit.id }.status == "no_show" }
        Assert.assertEquals("banner.noShowMarked", session.banner?.key)
        compose.onNodeWithTag("appointment-detail").assertDoesNotExist() // Closes after the change.
        capture("21-history-no-show")
        compose.onNodeWithTag("history-row-${visit.id}").performClick()
        compose.onNodeWithTag("appointment-restore-done").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && dependencies.bookings.events.first { it.id == visit.id }.status == "scheduled" }
        Assert.assertEquals("banner.statusChanged", session.banner?.key)
    }
    /** Home's calendar opens a day; its visits open the details sheet. Cancelled visits stay off Home and the timeline. */
    private fun openHomeDay(day: java.time.LocalDate) {
        if (weekStart(day) != weekStart(today())) compose.onNodeWithContentDescription("Следующая неделя").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("home-day-$day").performClick()
    }
    @Test fun homeDayListOpensDetailsAndHidesCancelledVisits() {
        val tomorrow = today().plusDays(1)
        val cancelled = event.copy(id = newId(), start = startAt(tomorrow, 600), end = startAt(tomorrow, 660), status = "cancelled")
        val upcoming = event.copy(id = newId(), start = startAt(tomorrow, 720), end = startAt(tomorrow, 780))
        workspace = workspace.copy(events = workspace.events + cancelled + upcoming)
        launch(true)
        openHomeDay(tomorrow)
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("home-row-${upcoming.id}").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("home-row-${upcoming.id}").assertExists()
        compose.onNodeWithTag("home-row-${cancelled.id}").assertDoesNotExist()
        compose.onNodeWithText("1 запись · 8 000 ₸", substring = true).assertExists()
        capture("22-home-day")
        compose.onNodeWithTag("home-row-${upcoming.id}").performClick()
        compose.onNodeWithText("Предстоит").assertExists()
        compose.onNodeWithTag("appointment-cancel").performClick()
        compose.onNodeWithText("Запись будет отменена", substring = true).assertExists()
        compose.onNodeWithText("Назад").performClick()
        compose.onNodeWithTag("appointment-cancel").assertExists()
        // Timeline: only time-occupying visits, each with time range and service.
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.waitForIdle()
        compose.runOnUiThread { router.tab = 1; dependencies.schedule.scheduleDay = tomorrow.toString() }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodes(hasText("12:00 – 13:00 · Женская стрижка") and hasAnyAncestor(hasTestTag("day-timeline"))).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("day-timeline").assertExists()
        // Adjacent days stay composed for the swipe, so match only the visible day.
        compose.onNode(hasText("10:00 – 11:00 · Женская стрижка") and hasAnyAncestor(hasTestTag("day-timeline"))).assertDoesNotExist()
        compose.onNode(hasText("12:00 – 13:00 · Женская стрижка") and hasAnyAncestor(hasTestTag("day-timeline"))).assertExists()
        capture("22-timeline-details")
    }
    @Test fun pendingRequestsPageAndActWithBanners() {
        val created = java.time.Instant.now().minusSeconds(5 * 60).toString()
        fun request(name: String, phone: String, days: Long, minute: Int, minutes: Int, price: Long, note: String) = event.copy(
            id = newId(), clientName = name, clientPhone = phone, status = "pending", note = note, customerNote = note.ifEmpty { null }, createdAt = created,
            start = startAt(today().plusDays(days), minute), end = startAt(today().plusDays(days), minute + minutes),
            services = listOf(Service(name = "Окрашивание", minutes = minutes, priceMinor = price * 100)))
        val first = request("Дана Ж.", "+77014821560", 3, 840, 120, 12000, "Хочу из тёмного в светло-русый, фото пришлю в WhatsApp")
        val second = request("Алина С.", "+77079132248", 4, 690, 90, 9000, "Если можно, чуть пораньше, к 11:00")
        val third = request("Сауле Б.", "+77752607109", 5, 960, 180, 25000, "")
        workspace = workspace.copy(events = workspace.events + first + second + third)
        launch(true)
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.bookingRequests.pending.size == 3 }
        compose.onNodeWithText("Ожидает подтверждения").assertExists()
        // Match the badge only: the Home day strip can also show a "3" (tomorrow on the 2nd).
        compose.onNode(hasText("3") and hasAnyAncestor(hasTestTag("pending-requests"))).assertExists()
        compose.onNodeWithText("+7 701 482 15 60").assertDoesNotExist() // The card has no phone or note.
        compose.onAllNodesWithText("5 мин назад").onFirst().assertExists()
        compose.onNodeWithText("листайте →").assertExists()
        capture("23-pending-requests")
        compose.onNodeWithTag("request-${first.id}").performClick()
        compose.onNodeWithTag("request-sheet").assertExists()
        compose.onNodeWithText("+7 701 482 15 60").assertExists()
        compose.onNodeWithText("Ожидает · 5 мин назад").assertExists()
        compose.onNodeWithText("Хочу из тёмного в светло-русый", substring = true).assertExists()
        capture("23-pending-request-sheet")
        // Declining asks for the client's name, then closes the sheet with the banner.
        compose.onNodeWithTag("sheet-decline").performClick()
        compose.onNodeWithText("Уверены ли вы что вы хотите отклонить запись Дана Ж.", substring = true).assertExists()
        compose.onNodeWithTag("request-sheet").assertExists()
        compose.onNodeWithTag("decline-confirm").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && dependencies.bookingRequests.pending.size == 2 }
        compose.onNodeWithTag("request-sheet").assertDoesNotExist()
        Assert.assertEquals("banner.requestDeclined", session.banner?.key)
        compose.onNodeWithTag("request-${second.id}").performTouchInput { swipeLeft() }
        compose.waitForIdle()
        capture("23-pending-requests-paged")
        compose.onNode(hasText("2") and hasAnyAncestor(hasTestTag("pending-requests"))).assertExists()
        compose.onAllNodesWithTag("request-confirm").onLast().performClick() // The card paged into view.
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && dependencies.bookingRequests.pending.size == 1 }
        Assert.assertEquals("banner.requestConfirmed", session.banner?.key)
    }
    @Test fun profileShowsReadOnlyMasterPhone() {
        launch(true)
        compose.runOnUiThread { dependencies.openProfile() }
        compose.onNodeWithTag("profile-phone").performScrollTo().assertExists()
        compose.onNodeWithText("+7 (700) 000 - 00 - 01").assertExists()
        compose.onNodeWithText("Используется для входа в приложение").assertExists()
        capture("24-profile-phone")
    }
    @Test fun profileFromMoreOffersAccountDeletionBehindAWarning() {
        launch(true)
        compose.runOnUiThread { dependencies.openProfile() }
        compose.onNodeWithTag("delete-account").performScrollTo().assertExists()
        compose.onNodeWithTag("delete-account").performClick()
        compose.onNodeWithText("Удалить аккаунт?").assertExists()
        compose.onNodeWithText("Отмена").performClick()
        compose.onNodeWithText("Удалить аккаунт?").assertDoesNotExist()
    }
    @Test fun moreShowsLinkCardAndCopyBanner() {
        launch(true)
        compose.runOnUiThread { router.tab = 4 }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithText("Клиенты записываются к вам сами").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("more-profile").assertExists()
        compose.onNodeWithText("Клиенты записываются к вам сами").assertExists()
        compose.onNodeWithText("История приёмов").assertExists()
        capture("25-more")
        compose.onNodeWithTag("more-copy").performClick()
        Assert.assertEquals("banner.linkCopied", session.banner?.key)
        compose.onNodeWithText("Ссылка скопирована").assertExists()
    }
    @Test fun appTourInMoreReplaysTheIntroAndReturnsToMore() {
        launch(true)
        openMoreWithPage()
        compose.onNodeWithTag("more-app-tour").performScrollTo().performClick()
        compose.onNodeWithText("Онлайн-запись в пару касаний").assertExists()
        // No sign-in on a replay; "Skip" works from the first slide and "Done" closes back to More.
        compose.onNodeWithTag("onboarding-skip").performClick()
        compose.onNodeWithText("Возвращайте клиентов скидками").assertExists()
        compose.onNodeWithTag("onboarding-next").performClick()
        compose.onNodeWithTag("more-profile").assertExists()
        Assert.assertEquals("main", router.route)
        // Back on the first slide also returns to More.
        compose.onNodeWithTag("more-app-tour").performScrollTo().performClick()
        compose.onNodeWithText("Онлайн-запись в пару касаний").assertExists()
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithTag("more-profile").assertExists()
    }
    private fun putBodies() = pagePuts.map { wireJson.parseToJsonElement(it).jsonObject }
    private fun oneField(name: String, value: Boolean) = buildJsonObject { put(name, value) }
    private fun switchAt(index: Int) = compose.onAllNodes(isToggleable())[index]
    private fun openMoreWithPage() {
        compose.runOnUiThread { router.tab = 4 }
        idleUntil { dependencies.bookingSettings.pageLoaded }
    }
    private fun openBookingSettings() {
        openMoreWithPage()
        compose.onNodeWithText("Настройка записей").performScrollTo().performClick()
        idleUntil { compose.onAllNodesWithText("Без подтверждения мастера").fetchSemanticsNodes().isNotEmpty() }
    }
    @Test fun turningTheBookingSwitchOnAsksFirstAndSendsOnlyAfterConfirm() {
        workspace = workspace.copy(bookingPage = BookingPage("m-test", false, false))
        launch(true)
        openBookingSettings()
        switchAt(0).performClick()
        compose.onNodeWithText("Готово").assertExists()
        Assert.assertTrue(pagePuts.isEmpty())
        compose.onNodeWithText("Отмена").performClick()
        compose.onNodeWithText("Готово").assertDoesNotExist()
        Assert.assertTrue(pagePuts.isEmpty())
        switchAt(0).performClick()
        compose.onNodeWithText("Готово").performClick()
        idleUntil { pagePuts.size == 1 && !session.busy }
        Assert.assertEquals(listOf(oneField("enabled", true)), putBodies())
        idleUntil { dependencies.bookingSettings.page?.enabled == true }
    }
    @Test fun theBookingPageRowInMoreAsksTheSameConfirmWhileThePageIsOff() {
        workspace = workspace.copy(bookingPage = BookingPage("m-test", false, false))
        launch(true)
        openMoreWithPage()
        compose.onNodeWithText("Страница записи").performScrollTo().performClick()
        compose.onNodeWithText("Готово").assertExists()
        Assert.assertTrue(pagePuts.isEmpty())
        compose.onNodeWithText("Отмена").performClick()
        compose.onNodeWithText("Готово").assertDoesNotExist()
        Assert.assertTrue(pagePuts.isEmpty())
        compose.onNodeWithText("Страница записи").performScrollTo().performClick()
        compose.onNodeWithText("Готово").performClick()
        idleUntil { pagePuts.size == 1 && !session.busy }
        Assert.assertEquals(listOf(oneField("enabled", true)), putBodies())
    }
    @Test fun turningTheBookingSwitchOffAndTheOtherSwitchesSendAtOnceWithoutADialog() {
        launch(true)
        openBookingSettings()
        switchAt(0).performClick()
        compose.onNodeWithText("Готово").assertDoesNotExist()
        idleUntil { pagePuts.size == 1 && !session.busy }
        switchAt(1).performClick()
        idleUntil { pagePuts.size == 2 && !session.busy }
        switchAt(2).performClick()
        idleUntil { pagePuts.size == 3 && !session.busy }
        Assert.assertEquals(listOf(oneField("enabled", false), oneField("autoConfirm", true), oneField("clientsOnly", true)), putBodies())
        compose.onNodeWithText("Готово").assertDoesNotExist()
    }
    @Test fun allThreeSwitchesAreDisabledWhileASaveRuns() {
        launch(true)
        openBookingSettings()
        pagePutGate = java.util.concurrent.CountDownLatch(1)
        switchAt(1).performClick()
        idleUntil { pagePutHeld.count == 0L && session.busy }
        for (index in 0..2) switchAt(index).assertIsNotEnabled()
        switchAt(2).performClick()
        switchAt(0).performClick()
        shadowOf(Looper.getMainLooper()).idle()
        compose.onNodeWithText("Готово").assertDoesNotExist()
        Assert.assertEquals(1, pagePuts.size)
        pagePutGate!!.countDown()
        idleUntil { !session.busy }
        Assert.assertEquals(1, pagePuts.size)
    }
    @Test fun openingNotificationsBeforeThePageIsLoadedReadsTheFeedAgainWhenThePageArrives() {
        launch(true)
        val before = notificationGets.get()
        compose.runOnUiThread { router.tab = 3 }
        idleUntil { dependencies.bookingSettings.pageLoaded && notificationGets.get() - before >= 2 && !dependencies.bookingRequests.loading }
        Assert.assertEquals(2, notificationGets.get() - before)
    }
    @Test fun theNotificationsFeedReadsAgainOnceWhenTheBookingListChanges() {
        launch(true)
        compose.runOnUiThread { router.tab = 3 }
        // The feed is read on opening and again when the booking page arrives; wait for both.
        idleUntil { dependencies.bookingSettings.pageLoaded && dependencies.bookingRequests.loaded && notificationGets.get() >= 2 && !dependencies.bookingRequests.loading }
        val before = notificationGets.get()
        workspace = workspace.copy(events = workspace.events + event.copy(id = newId(), start = startAt(today(), 700), end = startAt(today(), 760)))
        compose.runOnUiThread { session.refresh() }
        idleUntil { notificationGets.get() > before && !session.refreshing && !dependencies.bookingRequests.loading }
        Assert.assertEquals(1, notificationGets.get() - before)
        // An identical answer changes no key, so the feed is not read again.
        compose.runOnUiThread { session.refresh() }
        idleUntil { !session.refreshing && !dependencies.bookingRequests.loading }
        Assert.assertEquals(1, notificationGets.get() - before)
    }
    @Test fun timelineQuickCreateBooksWithGhostAndToast() {
        val tomorrow = today().plusDays(1)
        workspace = workspace.copy(events = emptyList())
        launch(true)
        compose.runOnUiThread { router.tab = 1; dependencies.schedule.scheduleDay = tomorrow.toString() }
        compose.onNodeWithTag("day-timeline").assertExists()
        compose.runOnUiThread { dependencies.schedule.openTimelineDraft(tomorrow.toString(), 600) }
        compose.onNodeWithTag("timeline-sheet").assertExists()
        compose.onNodeWithTag("timeline-ghost").assertExists()
        compose.onNodeWithText("Новая запись или перерыв").assertExists()
        compose.onNodeWithText("Записать клиента").assertIsNotEnabled()
        compose.onNodeWithTag("timeline-client").performClick()
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithText(client.name).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(client.name).performClick()
        compose.onNodeWithText("Новая запись").assertExists()
        compose.onNodeWithText("Добавить перерыв").assertDoesNotExist()
        compose.onNodeWithTag("timeline-service-${service.id}").performClick()
        compose.onNodeWithText("Создать запись").assertIsEnabled()
        capture("26-timeline-sheet")
        compose.onNodeWithTag("timeline-create").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && dependencies.schedule.timelineDraft == null }
        Assert.assertEquals("banner.appointmentAdded", session.banner?.key)
        Assert.assertTrue(session.banner!!.dark)
        // "Просмотреть" opens the day and highlights the new block.
        compose.runOnUiThread { dependencies.schedule.scheduleDay = today().toString() }
        compose.onNodeWithText("Просмотреть").performClick()
        Assert.assertEquals(tomorrow.toString(), dependencies.schedule.scheduleDay)
        Assert.assertNotNull(dependencies.schedule.timelineHighlight)
    }
    private fun openFilledForm(day: java.time.LocalDate) {
        compose.runOnUiThread {
            dependencies.openBooking(client)
            dependencies.newAppointment.update { it.copy(services = listOf(service), day = day.toString()) }
        }
        compose.waitUntil(10000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("10:00").performScrollTo().performClick()
    }
    @Test fun theFormSendsTheBookingAndReadsTheDraftDayAfterCreate() {
        val day = today().plusDays(1)
        launch(true)
        openFilledForm(day)
        scheduleCalls.clear()
        compose.onNodeWithText("Создать запись").performClick()
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); bookingBody != null && !session.busy }
        val body = bookingBody!!
        Assert.assertEquals(client.id, body["client"]!!.jsonObject["id"]!!.jsonPrimitive.content)
        Assert.assertEquals(service.id, body["services"]!!.jsonArray.single().jsonObject["id"]!!.jsonPrimitive.content)
        Assert.assertEquals(startAt(day, 600), body["starts"]!!.jsonArray.single().jsonPrimitive.content)
        Assert.assertEquals("", body["note"]!!.jsonPrimitive.content)
        Assert.assertFalse(body["remindClient"]!!.jsonPrimitive.boolean)
        Assert.assertNotNull(body["expectedWorkplaces"])
        Assert.assertNull(body["bufferMinutes"])
        Assert.assertNull(body["discount"])
        Assert.assertEquals("main", router.route)
        Assert.assertEquals("banner.appointmentAdded", session.banner?.key)
        Assert.assertTrue(dependencies.newAppointment.draft.services.isEmpty())
        val post = scheduleCalls.indexOf("POST /v1/bookings")
        Assert.assertTrue(post >= 0)
        Assert.assertTrue("calls=$scheduleCalls", scheduleCalls.drop(post).contains("GET /v1/days/$day"))
        compose.runOnUiThread { session.banner!!.action!!() }
        Assert.assertEquals(day.toString(), dependencies.schedule.scheduleDay)
        Assert.assertNotNull(dependencies.schedule.timelineHighlight)
    }
    @Test fun aFailedCreateKeepsTheFormAndTheRoute() {
        launch(true)
        openFilledForm(today().plusDays(1))
        failBooking = true
        compose.onNodeWithText("Создать запись").performClick()
        idleUntil { session.error != null && !session.busy }
        Assert.assertNull(bookingBody)
        Assert.assertEquals("booking", router.route)
        Assert.assertEquals(listOf(service.id), dependencies.newAppointment.draft.services.map { it.id })
        Assert.assertNull(session.banner)
    }
    @Test fun freeSlotsAreReadWhileASaveIsRunning() {
        launch(true)
        openFilledForm(today().plusDays(1))
        val other = today().plusDays(2).toString()
        closedPutGate = java.util.concurrent.CountDownLatch(1)
        compose.runOnUiThread { dependencies.schedule.setDayClosed(today().plusDays(9).toString(), true) }
        Assert.assertTrue(closedPutHeld.await(10, java.util.concurrent.TimeUnit.SECONDS))
        Assert.assertTrue(session.busy)
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(day = other, start = null) } }
        idleUntil { availabilityQueries.any { it.contains("day=$other") } }
        Assert.assertTrue("the save must still be running", session.busy)
        closedPutGate!!.countDown()
        idleUntil { !session.busy }
    }
    /** From the open form: the service picker, "+", the catalog's manicure at one hour, then "Добавить услугу". */
    private fun addManicureThroughTheForm() {
        compose.onNodeWithText("Выбрать услуги").performScrollTo().performClick()
        compose.onNodeWithText("Выбор услуг").assertExists()
        compose.onNodeWithContentDescription("+ Добавить услугу").performClick()
        compose.onNodeWithTag("beauty-service-suggestions").performClick()
        compose.onNodeWithTag("service-section-nails").performClick()
        compose.onNodeWithText("Маникюр").performClick()
        compose.onNodeWithText("1 ч").performClick()
        compose.onNodeWithTag("service-price").performTextReplacement("5000")
        compose.onAllNodesWithText("Добавить услугу").onLast().performClick()
    }
    @Test fun addingAServiceFromTheFormSavesTheCatalogSelectsItAndClosesThePicker() {
        launch(true)
        compose.runOnUiThread { dependencies.openBooking(client); dependencies.newAppointment.update { it.copy(start = startAt(today().plusDays(1), 600)) } }
        addManicureThroughTheForm()
        idleUntil { !session.busy && dependencies.newAppointment.draft.services.size == 1 }
        Assert.assertEquals(listOf(service.name, "Маникюр"), workspace.master.profile.services.map { it.name })
        Assert.assertEquals("Маникюр", dependencies.newAppointment.draft.services.single().name)
        Assert.assertNull(dependencies.newAppointment.draft.start)
        compose.onNodeWithText("Выбор услуг").assertDoesNotExist()
    }
    @Test fun aFullFormSavesTheNewServiceButDoesNotAddItAndKeepsThePicker() {
        launch(true)
        val full = List(20) { Service(name = "Услуга $it") }
        compose.runOnUiThread { dependencies.openBooking(client); dependencies.newAppointment.update { it.copy(services = full) } }
        addManicureThroughTheForm()
        idleUntil { !session.busy && workspace.master.profile.services.any { it.name == "Маникюр" } }
        Assert.assertEquals(full.map { it.id }, dependencies.newAppointment.draft.services.map { it.id })
        compose.onNodeWithText("Выбор услуг").assertExists()
    }
    /** Switches the open client picker to a new client and picks it. */
    private fun pickNewClient(name: String, digits: String) {
        compose.onNode(androidx.compose.ui.test.isToggleable() and androidx.compose.ui.test.hasAnySibling(androidx.compose.ui.test.hasText("Новый клиент"))).performClick()
        digits.forEach { compose.onNodeWithTag("client-phone").performTextInput(it.toString()) }
        compose.onNodeWithText("Имя").performTextInput(name)
        compose.onNodeWithText("Выбрать нового клиента").performScrollTo().performClick()
    }
    private fun assertGeneratedClient(body: JsonObject, name: String, phone: String) {
        val sent = body["client"]!!.jsonObject
        Assert.assertEquals(name, sent["name"]!!.jsonPrimitive.content)
        Assert.assertEquals(phone, sent["phone"]!!.jsonPrimitive.content)
        // The backend schema requires the id that `Client()` generated; it must not be replaced or dropped.
        java.util.UUID.fromString(sent["id"]!!.jsonPrimitive.content)
        Assert.assertNotEquals(client.id, sent["id"]!!.jsonPrimitive.content)
    }
    @Test fun aNewClientEnteredInTheFormIsSentWithItsGeneratedId() {
        val day = today().plusDays(1)
        launch(true)
        compose.runOnUiThread {
            dependencies.openBooking()
            dependencies.newAppointment.update { it.copy(services = listOf(service), day = day.toString()) }
        }
        // The card merges its label and placeholder, and the placeholder text is also a node of its own; the card comes first.
        compose.onAllNodesWithText("Выберите клиента").onFirst().performScrollTo().performClick()
        pickNewClient("Дана", "7771234567")
        val generated = dependencies.newAppointment.draft.newClient.id
        compose.waitUntil(10000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("10:00").performScrollTo().performClick()
        compose.onNodeWithText("Создать запись").performClick()
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); bookingBody != null && !session.busy }
        assertGeneratedClient(bookingBody!!, "Дана", "+77771234567")
        Assert.assertEquals(generated, bookingBody!!["client"]!!.jsonObject["id"]!!.jsonPrimitive.content)
    }
    @Test fun aNewClientEnteredInTheTimelineSheetIsSentWithItsGeneratedId() {
        val tomorrow = today().plusDays(1)
        workspace = workspace.copy(events = emptyList())
        launch(true)
        compose.runOnUiThread { router.tab = 1; dependencies.schedule.scheduleDay = tomorrow.toString() }
        compose.onNodeWithTag("day-timeline").assertExists()
        compose.runOnUiThread { dependencies.schedule.openTimelineDraft(tomorrow.toString(), 600) }
        compose.onNodeWithTag("timeline-client").performClick()
        pickNewClient("Дана", "7771234567")
        compose.onNodeWithTag("timeline-service-${service.id}").performClick()
        compose.onNodeWithTag("timeline-create").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); bookingBody != null && !session.busy }
        assertGeneratedClient(bookingBody!!, "Дана", "+77771234567")
        Assert.assertFalse(bookingBody!!["remindClient"]!!.jsonPrimitive.boolean)
        Assert.assertNull(bookingBody!!["bufferMinutes"])
        Assert.assertNull(bookingBody!!["discount"])
    }
    @Test fun anAvailabilityFailureShowsRetryAndTheSharedErrorThenRetryLoadsTheSlots() {
        launch(true)
        failAvailability = true
        compose.runOnUiThread {
            dependencies.openBooking(client)
            dependencies.newAppointment.update { it.copy(services = listOf(service), day = today().plusDays(1).toString()) }
        }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); session.error != null }
        compose.onNodeWithText("Повторить").performScrollTo().assertExists()
        compose.onNodeWithText("Создать запись").assertIsNotEnabled()
        failAvailability = false
        compose.runOnUiThread { session.error = null }
        compose.waitForIdle()
        compose.onNodeWithText("Повторить").performScrollTo().performClick()
        compose.waitUntil(10000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Повторить").assertDoesNotExist()
    }
    @Test fun aBookingAndABreakAtTheSameStartKeepTheStoredOrderOnHomeAndOnTheTimeline() {
        val shared = event.copy(start = startAt(today(), 900), end = startAt(today(), 960))
        val pause = Event(newId(), "break", start = startAt(today(), 900), end = startAt(today(), 930))
        workspace = workspace.copy(events = listOf(pause, shared))
        launch(true)
        // Home sorts by start with a stable sort: the break stays above the booking.
        compose.waitUntil(10000) { compose.onAllNodesWithText(client.name).fetchSemanticsNodes().isNotEmpty() }
        val homeBreak = compose.onNodeWithText("Перерыв").fetchSemanticsNode().boundsInRoot.top
        val homeBooking = compose.onNodeWithText(client.name).fetchSemanticsNode().boundsInRoot.top
        Assert.assertTrue("break=$homeBreak booking=$homeBooking", homeBreak < homeBooking)
        // The timeline puts the first stored row in the first lane, to the left.
        compose.runOnUiThread { router.tab = 1; dependencies.schedule.scheduleDay = today().toString() }
        compose.waitUntil(10000) { compose.onAllNodesWithText(client.name).fetchSemanticsNodes().isNotEmpty() }
        val laneBooking = compose.onAllNodesWithText(client.name).fetchSemanticsNodes().maxOf { it.boundsInRoot.left }
        val laneBreak = compose.onAllNodesWithText("Перерыв").fetchSemanticsNodes().maxByOrNull { it.boundsInRoot.top }!!.boundsInRoot.left
        Assert.assertTrue("break=$laneBreak booking=$laneBooking", laneBreak < laneBooking)
    }
    @Test fun discardingTheFormResetsTheDraftAndReturnsToMain() {
        launch(true)
        compose.runOnUiThread { dependencies.openBooking(client); dependencies.newAppointment.update { it.copy(services = listOf(service)) } }
        // The form's BackHandler exists only once the form is composed.
        compose.waitForIdle()
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithText("Отменить изменения").performClick()
        Assert.assertEquals("main", router.route)
        Assert.assertTrue(dependencies.newAppointment.draft.services.isEmpty())
    }
    @Test fun theTimelineSheetSavesABreakAndShowsTheDarkBanner() {
        val tomorrow = today().plusDays(1)
        workspace = workspace.copy(events = emptyList())
        launch(true)
        compose.runOnUiThread { router.tab = 1; dependencies.schedule.scheduleDay = tomorrow.toString() }
        compose.onNodeWithTag("day-timeline").assertExists()
        compose.runOnUiThread { dependencies.schedule.openTimelineDraft(tomorrow.toString(), 600) }
        compose.onNodeWithTag("timeline-add-break").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); breakBody != null && !session.busy && dependencies.schedule.timelineDraft == null }
        Assert.assertEquals(startAt(tomorrow, 600), breakBody!!["start"]!!.jsonPrimitive.content)
        Assert.assertEquals(60, breakBody!!["minutes"]!!.jsonPrimitive.int)
        Assert.assertEquals("banner.breakAdded", session.banner?.key)
        Assert.assertTrue(session.banner!!.dark)
    }
    @Test fun reopeningAClosedDaySendsTheRequestWithoutABannerAndReloads() {
        val tomorrow = today().plusDays(1)
        workspace = workspace.copy(events = emptyList(), closedDays = listOf(tomorrow.toString()))
        launch(true)
        compose.runOnUiThread { router.tab = 1; dependencies.schedule.scheduleDay = tomorrow.toString() }
        compose.waitUntil(10000) { compose.onAllNodesWithText("Открыть день и восстановить записи").fetchSemanticsNodes().isNotEmpty() }
        // The button is disabled while the first load holds the busy lock.
        idleUntil { !session.busy }
        scheduleCalls.clear()
        // The click action, not a touch: performScrollTo would also scroll the day pager, which then
        // settles on another day.
        compose.onNodeWithText("Открыть день и восстановить записи").assertIsEnabled().performSemanticsAction(SemanticsActions.OnClick)
        idleUntil { closedBodies.isNotEmpty() && !session.busy }
        Assert.assertEquals(listOf(false), closedBodies.toList())
        Assert.assertNull(session.banner)
        val put = scheduleCalls.indexOf("PUT /v1/closed-days/$tomorrow")
        Assert.assertTrue(put >= 0)
        Assert.assertTrue(scheduleCalls.drop(put).contains("GET /v1/home"))
    }
    @Test fun theNotificationsFeedReadsOnceMoreForABreakOnlyChange() {
        launch(true)
        compose.runOnUiThread { router.tab = 3 }
        idleUntil { dependencies.bookingSettings.pageLoaded && dependencies.bookingRequests.loaded && notificationGets.get() >= 2 && !dependencies.bookingRequests.loading }
        val before = notificationGets.get()
        val added = Event(newId(), "break", start = startAt(today(), 800), end = startAt(today(), 830))
        workspace = workspace.copy(events = workspace.events + added)
        compose.runOnUiThread { session.refresh() }
        idleUntil { notificationGets.get() > before && !session.refreshing && !dependencies.bookingRequests.loading }
        Assert.assertEquals(1, notificationGets.get() - before)
        workspace = workspace.copy(events = workspace.events.filter { it.id != added.id })
        compose.runOnUiThread { session.refresh() }
        idleUntil { notificationGets.get() - before >= 2 && !session.refreshing && !dependencies.bookingRequests.loading }
        Assert.assertEquals(2, notificationGets.get() - before)
    }
    @Test fun theNotificationsFeedReadsOnceMoreWhenOnlyTheClosedDaysChange() {
        launch(true)
        compose.runOnUiThread { router.tab = 3 }
        idleUntil { dependencies.bookingSettings.pageLoaded && dependencies.bookingRequests.loaded && notificationGets.get() >= 2 && !dependencies.bookingRequests.loading }
        val before = notificationGets.get()
        workspace = workspace.copy(closedDays = listOf(today().plusDays(3).toString()))
        compose.runOnUiThread { dependencies.schedule.loadClosedDays() }
        idleUntil { dependencies.schedule.closedDays.isNotEmpty() && notificationGets.get() > before && !dependencies.bookingRequests.loading }
        Assert.assertEquals(1, notificationGets.get() - before)
    }
    @Test fun bannerKeysFollowListChanges() {
        val a = Service(id = "a"); val b = Service(id = "b")
        Assert.assertEquals("banner.serviceAdded", listChangeKey(listOf(a), listOf(a, b), { it.id }, "service"))
        Assert.assertEquals("banner.serviceDeleted", listChangeKey(listOf(a, b), listOf(a), { it.id }, "service"))
        Assert.assertEquals("banner.addressUpdated", listChangeKey(listOf(a), listOf(a.copy(name = "x")), { it.id }, "address"))
    }
    @Test fun introSignInSkipsToPhoneEntry() {
        launch(false)
        compose.onNodeWithTag("onboarding-sign-in").performClick()
        compose.onNodeWithTag("phone-input").assertExists()
        Assert.assertTrue(dependencies.registration.introSeen)
    }
    @Test fun signedInInstallSkipsIntro() {
        launch(true)
        // A later sign-out lands on phone entry, not on the intro.
        Assert.assertTrue(dependencies.registration.introSeen)
        Assert.assertTrue(application.getSharedPreferences("preferences", Context.MODE_PRIVATE).getBoolean("introSeen", false))
    }
    @Test fun firstProfileSaveShowsAllSetScreenOnlyOnce() {
        workspace = workspace.copy(master = workspace.master.copy(profileComplete = false, profile = profile))
        launch(true)
        compose.runOnUiThread { dependencies.saveProfile() }
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && router.route == "welcome" }
        compose.onNodeWithTag("registration-done").assertExists()
        compose.onNodeWithText("Айгерим, всё готово! 🎉").assertExists()
        compose.onNodeWithText("Пригласить клиентов").assertExists()
        // The flower blooms once over about 2 s, then holds.
        compose.mainClock.autoAdvance = false
        compose.mainClock.advanceTimeBy(2500)
        capture("00-registration-done")
        compose.mainClock.autoAdvance = true
        compose.onNodeWithTag("done-schedule").performClick()
        Assert.assertEquals("main", router.route)
        Assert.assertEquals(1, router.tab)
        Assert.assertNull(session.notice)
        // Later edits are not a registration: back to the app with the usual notice.
        compose.runOnUiThread { dependencies.openProfile(); dependencies.saveProfile() }
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && router.route == "main" }
        compose.onNodeWithTag("registration-done").assertDoesNotExist()
        Assert.assertEquals("android.saved", session.notice)
    }
    @Test fun allSetScreenAddBookingOpensBookingForm() {
        workspace = workspace.copy(master = workspace.master.copy(profileComplete = false, profile = profile))
        launch(true)
        compose.runOnUiThread { dependencies.saveProfile() }
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && router.route == "welcome" }
        compose.onNodeWithTag("done-add-booking").performClick()
        Assert.assertEquals("booking", router.route)
    }
    @Test fun clientPhoneFormatsTypingAndPasteWithoutChangingPayload() {
        val clientState = androidx.compose.runtime.mutableStateOf(Client(name = "Тест", phone = ""))
        val translations = Translations(application)
        compose.setContent {
            androidx.compose.runtime.CompositionLocalProvider(LocalStrings provides { key, args -> translations.text("ru", key, *args) }) {
                MasterTheme { androidx.compose.foundation.layout.Column { ClientFields(clientState.value) { clientState.value = it } } }
            }
        }
        "7771234567".forEach { compose.onNodeWithTag("client-phone").performTextInput(it.toString()) }
        compose.onNodeWithTag("client-phone").assertTextContains("+7 (777) 123 - 45 - 67")
        Assert.assertEquals("+77771234567", normalizePhone(clientState.value.phone))
        compose.onNodeWithTag("client-phone").performTextReplacement("8 (701) 234-56-78")
        Assert.assertEquals("+77012345678", normalizePhone(clientState.value.phone))
        compose.onNodeWithTag("client-phone").performTextReplacement("+12025550123")
        Assert.assertEquals("+12025550123", normalizePhone(clientState.value.phone))
        compose.onNodeWithTag("client-phone").performTextClearance()
        Assert.assertEquals("", clientState.value.phone)
    }
    @Test fun authHasPhoneMaskAndBottomActionsWithoutSettings() {
        application.getSharedPreferences("preferences", Context.MODE_PRIVATE).edit().putBoolean("introSeen", true).commit()
        launch(false)
        compose.onNodeWithText("Получить код").assertIsNotEnabled()
        compose.onNodeWithText("Адрес сервера").assertDoesNotExist()
        compose.onNodeWithText("Eng").assertDoesNotExist()
        compose.onNodeWithText("Расписание и записи").assertExists()
        compose.onNodeWithTag("phone-input").performTextInput("+7 (700) 000-00-01")
        compose.onNodeWithText("Получить код").assertIsEnabled()
        capture("01-auth")
        val buttonTop = compose.onNodeWithText("Получить код").fetchSemanticsNode().boundsInRoot.top
        Assert.assertTrue(buttonTop > compose.onRoot().fetchSemanticsNode().boundsInRoot.height * .75f)
        compose.onNodeWithText("Получить код").performClick()
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); session.challenge != null && !session.busy }
        Assert.assertEquals("+77000000001", requestedPhone)
        compose.onNodeWithTag("sms-code").assertIsFocused().performTextInput("123")
        capture("01-sms-partial")
        compose.onNodeWithText("Подтвердить").assertIsNotEnabled()
        compose.onNodeWithTag("sms-code").performTextInput("456")
        compose.onNodeWithText("Подтвердить").assertIsEnabled()
        compose.onNodeWithText("Адрес сервера").assertDoesNotExist()
        val codeBounds = compose.onNodeWithTag("sms-code").fetchSemanticsNode().boundsInRoot
        val backBounds = compose.onNodeWithContentDescription("‹ Назад").fetchSemanticsNode().boundsInRoot
        Assert.assertTrue(backBounds.top < codeBounds.top)
        val confirmBounds = compose.onNodeWithText("Подтвердить").fetchSemanticsNode().boundsInRoot
        Assert.assertTrue("Confirm stays within screen: $confirmBounds", confirmBounds.bottom <= compose.onRoot().fetchSemanticsNode().boundsInRoot.bottom)
        capture("01-sms")
        compose.onNodeWithContentDescription("‹ Назад").performClick()
        compose.onNodeWithTag("phone-input").assertExists()
    }
    @Test fun registrationHasGroupedFieldsAvatarDatePickerAndPreservesDraftOnResume() {
        workspace = workspace.copy(master = workspace.master.copy(profileComplete = false, profile = Profile()))
        launch(true)
        compose.onNodeWithContentDescription("‹ Назад").assertDoesNotExist()
        compose.onNodeWithText("Шаг 1 из 4").assertDoesNotExist()
        compose.onNodeWithTag("registration-progress").assertContentDescriptionEquals("Шаг 1 из 4")
        compose.onNodeWithTag("registration-avatar").assertExists()
        compose.onNodeWithText("‹ Назад").assertDoesNotExist()
        compose.onNodeWithText("Далее").assertIsNotEnabled()
        capture("08-registration-empty")
        compose.onNodeWithTag("registration-first-name").performTextInput("Айгерим")
        compose.onNodeWithTag("registration-last-name").performTextInput("Асанова")
        compose.onNodeWithTag("registration-birth-date").performScrollTo().performClick()
        compose.onNodeWithText("Готово").performClick()
        Assert.assertEquals(today().minusYears(25).toString(), profileStore.draft.dateOfBirth)
        compose.onNodeWithTag("registration-email").performTextInput("test@example.com")
        val photoFile = File(application.cacheDir, "avatar-test.jpg")
        val image = Bitmap.createBitmap(32, 32, Bitmap.Config.ARGB_8888)
        image.eraseColor(android.graphics.Color.GREEN)
        photoFile.outputStream().use { image.compress(Bitmap.CompressFormat.JPEG, 90, it) }; image.recycle()
        compose.runOnUiThread { dependencies.importAvatar(android.net.Uri.fromFile(photoFile)) }
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !profileStore.photoProcessing }
        Assert.assertNull(session.error)
        Assert.assertNotNull(profileStore.draft.photos.avatar?.data)
        compose.onNodeWithText("Далее").performClick()
        compose.onNodeWithTag("registration-progress").assertContentDescriptionEquals("Шаг 2 из 4")
        compose.onNodeWithText("Мои услуги").assertExists()
        compose.onNodeWithText("Моя работа").assertDoesNotExist()
        val draft = profileStore.draft
        compose.runOnUiThread { session.refresh() }
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.refreshing }
        Assert.assertEquals(draft, profileStore.draft)
        Assert.assertEquals(1, dependencies.registration.step)
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.onNodeWithContentDescription("‹ Назад").assertDoesNotExist()
        compose.onNodeWithTag("registration-first-name").assertTextContains("Айгерим")
        compose.onNodeWithTag("registration-progress").assertContentDescriptionEquals("Шаг 1 из 4")
        capture("08-registration-filled")
        compose.onNodeWithText("Удалить фото").performScrollTo().performClick()
        Assert.assertNull(profileStore.draft.photos.avatar)
        Assert.assertTrue(session.signedIn)
        compose.onNodeWithText("Далее").performClick()
        compose.onNodeWithText("Далее").performClick()
        compose.onNodeWithTag("registration-progress").assertContentDescriptionEquals("Шаг 3 из 4")
        compose.onNodeWithText("Далее").assertIsNotEnabled()
        compose.runOnUiThread {
            val place = Workplace(city="Алматы", address="Абая 1")
            profileStore.edit(profileStore.draft.copy(workplaces=listOf(place), defaultWorkplaceId=place.id,
                workIntervals=listOf(WorkInterval(workplaceId=place.id))))
        }
        compose.onNodeWithText("Далее").performClick()
        compose.onNodeWithTag("registration-progress").assertContentDescriptionEquals("Шаг 4 из 4")
        compose.onNodeWithText("Готово").assertExists()
        compose.onNodeWithText("Далее").assertDoesNotExist()
        compose.onNodeWithText("‹ Назад").assertDoesNotExist()
    }
    @Test fun moreLinksOpenServicesWorkplaceAndHoursAfterRemovingWorkStep() {
        launch(true)
        compose.runOnUiThread { router.tab = 4 }
        compose.onNodeWithText("Мои услуги").performScrollTo().performClick()
        Assert.assertEquals(1, dependencies.registration.step)
        compose.onNodeWithTag("registration-progress").assertDoesNotExist()
        compose.onNodeWithText("Далее").assertDoesNotExist()
        compose.onNodeWithText("‹ Назад").assertDoesNotExist()
        compose.onNodeWithText("+ Добавить услугу").assertExists()
        compose.waitForIdle()
        compose.onNodeWithText("+ Добавить услугу").performClick()
        compose.onNodeWithTag("beauty-service-suggestions").performClick()
        compose.onNodeWithTag("service-section-nails").performClick()
        compose.onNodeWithText("Маникюр").performClick()
        compose.onNodeWithText("Маникюр").assertExists()
        compose.onNodeWithText("Отмена").performClick()
        // Unchanged settings close without a discard prompt.
        compose.onNodeWithContentDescription("‹ Назад").performClick()
        Assert.assertEquals("main", router.route)
        compose.onNodeWithText("Места работы").performScrollTo().performClick()
        Assert.assertEquals(2, dependencies.registration.step)
        compose.onNodeWithText("Моя работа").assertDoesNotExist()
        compose.onNodeWithTag("registration-progress").assertDoesNotExist()
        compose.runOnUiThread { router.route = "main" }
        compose.onNodeWithText("График работы").performScrollTo().performClick()
        Assert.assertEquals(3, dependencies.registration.step)
        compose.onNodeWithText("Интервалы и адреса").assertExists()
        compose.runOnUiThread {
            val place = Workplace(city="Алматы", address="Абая 1")
            profileStore.edit(profileStore.draft.copy(workplaces=listOf(place), defaultWorkplaceId=place.id,
                workIntervals=listOf(WorkInterval(workplaceId=place.id))))
        }
        compose.onNodeWithContentDescription("‹ Назад").performClick()
        compose.onNodeWithText("Отменить изменения?").assertExists()
    }
    @Test fun myServicesEditAndDeleteWithConfirmation() {
        launch(true)
        compose.runOnUiThread { router.tab = 4 }
        compose.onNodeWithText("Мои услуги").performScrollTo().performClick()
        compose.onNodeWithTag("service-${service.id}").assertExists()
        capture("13-my-services")
        compose.onNodeWithTag("service-${service.id}").performClick()
        compose.onNodeWithText("Изменить услугу").assertExists()
        compose.onNodeWithTag("service-price").performTextReplacement("9000")
        compose.onAllNodesWithText("Сохранить изменения").onLast().performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && profileStore.draft.services.single().priceMinor == 900000L }
        Assert.assertEquals(900000L, workspace.master.profile.services.single().priceMinor)
        Assert.assertEquals("banner.serviceUpdated", session.banner?.key)
        compose.onNodeWithTag("success-banner").assertExists()
        compose.onNodeWithText("Услуга изменена").assertExists()
        compose.onNodeWithText("Сохранить изменения").assertDoesNotExist()
        compose.onNodeWithTag("service-menu-${service.id}").performClick()
        compose.onNodeWithText("Удалить").performClick()
        compose.onNodeWithText("Удалить услугу «Женская стрижка»?").assertExists()
        compose.onAllNodesWithText("Удалить").onLast().performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && profileStore.draft.services.isEmpty() }
        Assert.assertTrue(workspace.master.profile.services.isEmpty())
        Assert.assertEquals("banner.serviceDeleted", session.banner?.key)
        compose.onNodeWithTag("services-empty").assertExists()
        compose.onNodeWithText("Добавьте то, на что клиенты смогут записаться").assertExists()
        capture("13-my-services-empty")
        compose.onNodeWithText("+ Добавить услугу").performClick()
        compose.onNodeWithTag("beauty-service-suggestions").performClick()
        compose.onNodeWithTag("service-section-nails").performClick()
        compose.onNodeWithText("Маникюр").performClick()
        compose.onNodeWithText("1 ч").performClick()
        compose.onNodeWithTag("service-price").performTextReplacement("5000")
        compose.onAllNodesWithText("Добавить услугу").onLast().performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && profileStore.draft.services.size == 1 }
        Assert.assertEquals("Маникюр", workspace.master.profile.services.single().name)
        Assert.assertEquals(500000L, workspace.master.profile.services.single().priceMinor)
        compose.onNodeWithContentDescription("‹ Назад").performClick()
        compose.onNodeWithText("Отменить изменения?").assertDoesNotExist()
        Assert.assertEquals("main", router.route)
    }
    @Test fun workplaceListAddsDefaultAddressAndEditsIntervals() {
        workspace = workspace.copy(master = workspace.master.copy(profileComplete = false, profile = Profile(firstName = "Айгерим")))
        launch(true)
        compose.runOnUiThread { dependencies.registration.step = 2 }
        compose.onNodeWithText("Далее").assertIsNotEnabled()
        compose.onNodeWithText("Добавить место работы").performClick()
        compose.onNodeWithTag("workplace-city").performClick()
        compose.onNodeWithTag("location-search").performTextInput("алматы")
        compose.onAllNodesWithText("Алматы").onFirst().performClick()
        compose.onNodeWithTag("workplace-address").performTextInput("Абая 1")
        compose.onNodeWithText("Сохранить изменения").performClick()
        Assert.assertEquals("Абая 1", profileStore.draft.workplaces!!.single().address)
        Assert.assertEquals(profileStore.draft.workplaces!!.single().id, profileStore.draft.defaultWorkplaceId)
        compose.onNodeWithText("Адрес по умолчанию").assertExists()
        compose.onNodeWithText("Удалить адрес").assertDoesNotExist()
        capture("09-workplaces")
        compose.onNodeWithText("Далее").performClick()
        compose.onNodeWithText("Добавить интервал").performScrollTo().performClick()
        compose.onNodeWithText("Сохранить изменения").assertIsNotEnabled()
        compose.onNodeWithText("Отмена").performClick()
        Assert.assertTrue(profileStore.draft.workIntervals!!.all { it.end <= 780 || it.start >= 840 })
        capture("10-working-intervals")
    }
    @Test fun deletingDefaultWorkplaceUsesRemainingAddressAndHidesLastDelete() {
        val a = Workplace(city="Алматы", address="Адрес А")
        val b = Workplace(city="Алматы", address="Адрес Б")
        val p = profile.copy(workplaces=listOf(a,b),defaultWorkplaceId=a.id,
            workIntervals=listOf(WorkInterval(workplaceId=a.id)))
        workspace = workspace.copy(master=workspace.master.copy(profile=p))
        launch(true)
        compose.runOnUiThread { dependencies.openProfile(2) }
        compose.onNodeWithText("Сохранить изменения").assertDoesNotExist()
        compose.onAllNodesWithText("Удалить адрес").onFirst().performClick()
        Assert.assertEquals(listOf(b), profileStore.draft.workplaces)
        Assert.assertEquals(b.id,profileStore.draft.defaultWorkplaceId)
        Assert.assertEquals(b.id,profileStore.draft.workIntervals!!.single().workplaceId)
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && workspace.master.profile.workplaces == listOf(b) }
        Assert.assertEquals("profile",router.route)
        compose.onNodeWithText("Удалить адрес").assertDoesNotExist()
        compose.onNodeWithText("Адрес по умолчанию").assertExists()
    }
    @Test fun serviceEditorSupportsPresetsCustomValuesAndPrice() {
        var saved: Service? = null
        val translations = Translations(application)
        compose.setContent {
            androidx.compose.runtime.CompositionLocalProvider(LocalStrings provides { key, args -> translations.text("ru", key, *args) }) {
                MasterTheme { androidx.compose.material3.Surface(color = Soft) { ServiceEditor(Service(), {}, { saved = it }) } }
            }
        }
        compose.onNodeWithText("Добавить услугу").assertIsNotEnabled()
        capture("11-new-service")
        compose.onNodeWithTag("beauty-service-suggestions").performClick()
        compose.onAllNodesWithText("Отмена").assertCountEquals(1)
        capture("12-service-catalog")
        compose.onNodeWithTag("service-section-nails").performClick()
        compose.onNodeWithText("Ногти").assertExists()
        compose.onNodeWithText("Отмена").assertDoesNotExist()
        capture("12-service-options")
        compose.onNodeWithText("Маникюр").performClick()
        compose.onNodeWithText("Добавить услугу").assertIsNotEnabled()
        compose.onNodeWithText("45 мин").performClick()
        compose.onNodeWithText("Добавить услугу").assertIsNotEnabled()
        compose.onNodeWithTag("service-price").performTextReplacement("0")
        compose.onNodeWithText("Добавить услугу").assertIsNotEnabled()
        compose.onNodeWithTag("service-price").performTextReplacement("7500")
        compose.onNodeWithTag("service-price").assertTextContains("7 500")
        compose.onNodeWithContentDescription("Розовый").performScrollTo().performClick()
        compose.onNodeWithText("Добавить услугу").performClick()
        Assert.assertEquals("Маникюр", saved!!.name)
        Assert.assertEquals(45, saved!!.minutes)
        Assert.assertEquals(750000L, saved!!.priceMinor)
        Assert.assertEquals("#BE185D", saved!!.color)
        compose.onNodeWithTag("beauty-service-suggestions").performClick()
        compose.onNodeWithTag("service-search").performTextInput("педик")
        compose.onNodeWithText("Педикюр").assertExists()
        compose.onNodeWithTag("service-search").performTextReplacement("")
        compose.onNodeWithText("Добавить свой вариант").performClick()
        compose.onNodeWithTag("service-custom").performTextReplacement("Уход для волос")
        compose.onNodeWithText("Готово").performClick()
        compose.onNodeWithText("+ Свой вариант").performClick()
        compose.onNodeWithTag("service-custom").performTextReplacement("3")
        compose.onNodeWithText("Готово").assertIsNotEnabled()
        compose.onNodeWithTag("service-custom").performTextReplacement("75")
        compose.onNodeWithText("Готово").performClick()
        capture("11-new-service-filled")
        compose.onNodeWithText("Добавить услугу").performClick()
        Assert.assertEquals("Уход для волос", saved!!.name)
        Assert.assertEquals(75, saved!!.minutes)
    }
    @Test fun clientCanBeBlockedAndUnblockedFromDetails() {
        launch(true)
        compose.runOnUiThread { router.selectedClient = client.id; router.route = "client" }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.clients.card != null }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithContentDescription("Изменить данные").fetchSemanticsNodes().isNotEmpty() }
        // Blocking lives in the "•••" menu and asks first.
        compose.onNodeWithContentDescription("Изменить данные").performClick()
        compose.onNodeWithTag("menu-block").performClick()
        compose.onNodeWithText("Заблокировать клиента?").assertExists()
        compose.onAllNodesWithText("Заблокировать клиента").onLast().performClick()
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && dependencies.clients.items.first().blocked }
        compose.onNodeWithText("Клиент заблокирован").assertExists()
        compose.onNodeWithTag("card-status-blocked", useUnmergedTree = true).assertExists()
        capture("04-client-card-blocked")
        // The banner unblocks in one tap.
        compose.onNodeWithText("Разблокировать").performClick()
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && !dependencies.clients.items.first().blocked }
        compose.onNodeWithText("Клиент разблокирован").assertExists()
    }
    @Test fun clientCanBeAddedFromPhoneContacts() {
        shadowOf(application).grantPermissions(android.Manifest.permission.READ_CONTACTS)
        org.robolectric.shadows.ShadowContentResolver.registerProviderInternal(android.provider.ContactsContract.AUTHORITY, object : android.content.ContentProvider() {
            override fun onCreate() = true
            override fun query(uri: android.net.Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?) =
                android.database.MatrixCursor(projection!!).apply { addRow(arrayOf(1L, "Динара Абенова", "8 705 812 34 56")) }
            override fun getType(uri: android.net.Uri): String? = null
            override fun insert(uri: android.net.Uri, values: android.content.ContentValues?): android.net.Uri? = null
            override fun delete(uri: android.net.Uri, selection: String?, selectionArgs: Array<out String>?) = 0
            override fun update(uri: android.net.Uri, values: android.content.ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
        })
        launch(true)
        compose.runOnUiThread { router.tab = 2 }
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.clients.loaded }
        capture("04-clients-contacts-button")
        compose.onNodeWithTag("clients-from-contacts").performClick()
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithText("Динара Абенова").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Динара Абенова").performClick()
        // The picked contact arrives in the confirmation sheet, masked to +7.
        compose.onNodeWithTag("contact-sheet").assertExists()
        compose.onNodeWithTag("contact-initials", useUnmergedTree = true).assertTextEquals("ДА")
        compose.onNodeWithTag("contact-phone").assertTextEquals("+7 (705) 812-34-56")
        // Incomplete data: "Добавить" only highlights the problem.
        compose.onNodeWithTag("contact-name").performTextReplacement("")
        compose.onNodeWithTag("contact-initials", useUnmergedTree = true).assertTextEquals("?")
        compose.onNodeWithTag("contact-add").performClick()
        compose.onNodeWithText("Укажите имя клиента").assertExists()
        compose.onNodeWithTag("contact-name").performTextReplacement("Динара")
        compose.onNodeWithTag("contact-phone").performTextReplacement("+7 (705) 812")
        compose.onNodeWithTag("contact-add").performClick()
        compose.onNodeWithText("Номер должен содержать 10 цифр после +7").assertExists()
        // A local number typed with 8 loses the trunk prefix.
        compose.onNodeWithTag("contact-phone").performTextReplacement("87058123456")
        compose.onNodeWithTag("contact-phone").assertTextEquals("+7 (705) 812-34-56")
        compose.onNodeWithTag("contact-error").assertDoesNotExist()
        compose.onNodeWithTag("contact-add").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && workspace.clients.any { it.name == "Динара" } }
        Assert.assertEquals("+77058123456", workspace.clients.first { it.name == "Динара" }.phone)
        compose.onNodeWithTag("contact-sheet").assertDoesNotExist()
        compose.onNodeWithText("Клиент добавлен").assertExists()
    }
    @Test fun visitNotesAreWrittenAfterTheVisitAndShownBeforeTheNext() {
        // Home offers "+ заметка" only once today's visit is over, so it ends a minute before now
        // instead of at a fixed hour; only the first minutes after midnight have no time for one.
        // One clock reading gives both the day and the minute, so midnight cannot fall between them.
        val now = ZonedDateTime.now(masterZone)
        val day = now.toLocalDate()
        val minute = now.hour * 60 + now.minute
        Assume.assumeTrue("A visit needs to have ended earlier today", minute >= 2)
        val today = event.copy(note = "", start = startAt(day, maxOf(0, minute - 61)), end = startAt(day, minute - 1))
        val earlier = event.copy(id = newId(), start = startAt(day.minusDays(14), 600), end = startAt(day.minusDays(14), 660),
            note = "Формула: 6.0 + 7.1\nВ следующий раз: чёлку короче")
        val future = event.copy(id = newId(), start = startAt(day.plusDays(3), 600), end = startAt(day.plusDays(3), 660), note = "", customerNote = "Можно пораньше?")
        workspace = workspace.copy(clients = listOf(client.copy(note = "Аллергия на аммиак")), events = listOf(earlier, today, future))
        launch(true)
        // Home: a finished visit without a note offers "+ заметка", which opens the editor directly.
        compose.onNodeWithTag("note-chip-${today.id}").performClick()
        compose.onNodeWithTag("visit-note-editor").assertExists()
        compose.onNodeWithTag("chip-visitNote.chipFormula").performClick()
        compose.onNodeWithTag("visit-note-field").performTextInput("7.1 + 8.1")
        compose.onNodeWithTag("chip-visitNote.chipNext").performClick()
        compose.onNodeWithTag("visit-note-field").assertTextEquals("Формула: 7.1 + 8.1\nВ следующий раз: ")
        compose.onNodeWithTag("visit-note-save").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && workspace.events.first { it.id == today.id }.note.isNotEmpty() }
        Assert.assertEquals("Формула: 7.1 + 8.1\nВ следующий раз:", workspace.events.first { it.id == today.id }.note)
        compose.onNodeWithText("Заметка сохранена").assertExists()
        compose.onNodeWithTag("visit-note").assertExists() // Back to viewing, the note in its block.
        compose.runOnUiThread { session.banner = null }
        // The future visit shows the client note, the last visit's note and the client's own comment.
        compose.runOnUiThread { router.selectedClient = client.id; router.route = "client" }
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("card-next").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("card-next").performClick()
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("visit-last-time").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("visit-about").assertExists()
        compose.onNodeWithText("«Можно пораньше?»").assertExists()
        compose.onNodeWithText("Пожелания клиента, детали процедуры").assertExists()
        // "В прошлый раз" is today's visit now, the latest completed one with a note.
        compose.onNodeWithTag("visit-last-time").performClick()
        compose.onNodeWithTag("visit-back").assertExists()
        compose.onNode(hasText("Формула: 7.1 + 8.1\nВ следующий раз:") and hasAnyAncestor(hasTestTag("visit-note")), useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("visit-back").performClick()
        compose.onNodeWithTag("visit-about").assertExists()
    }
    @Test fun personalDiscountIsSetOnTheClientAndAppliedToNewBookings() {
        workspace = workspace.copy(events = emptyList())
        launch(true)
        compose.runOnUiThread { router.selectedClient = client.id; router.route = "client" }
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.clients.card != null }
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithContentDescription("Изменить данные").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("client-discount").assertDoesNotExist()
        // "•••" → "Добавить персональную скидку": 10% with a note.
        compose.onNodeWithContentDescription("Изменить данные").performClick()
        compose.onNodeWithTag("menu-discount").performClick()
        compose.onNodeWithTag("client-discount-sheet").assertExists()
        compose.onNodeWithTag("discount-10").performClick()
        compose.onNodeWithTag("discount-note").performTextInput("Свой клиент")
        capture("05-discount-sheet")
        compose.onNodeWithTag("discount-save").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && workspace.clients.first().discount != null }
        Assert.assertEquals(ClientDiscount("percent", 10, "Свой клиент"), workspace.clients.first().discount)
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("client-discount").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Скидка сохранена").assertExists()
        compose.onNodeWithTag("card-discount-badge", useUnmergedTree = true).assertExists()
        capture("05-client-card-discount")
        // A new booking takes the personal discount: 8 000 ₸ − 800 ₸.
        compose.runOnUiThread { session.banner = null; dependencies.openBooking(client.copy(discount = ClientDiscount("percent", 10, "Свой клиент"))) }
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(services = listOf(service), day = today().plusDays(1).toString()) } }
        compose.waitUntil(10_000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("−800 ₸").assertExists()
        compose.onNodeWithText("7 200 ₸").assertExists()
        capture("07-booking-discount")
        // For this visit only: a custom 3 000 ₸.
        compose.onNodeWithTag("booking-discount-change").performClick()
        compose.onNodeWithTag("visit-discount-custom").performClick()
        compose.onNodeWithTag("discount-mode-false").performClick()
        compose.onNodeWithTag("discount-amount").performTextInput("9000")
        compose.onNodeWithText("Сумма не может быть больше стоимости визита.").assertExists()
        compose.onNodeWithTag("discount-amount").performTextReplacement("3000")
        compose.onNodeWithTag("discount-amount").assertTextEquals("3 000")
        compose.onNodeWithTag("visit-discount-apply").performClick()
        compose.onNodeWithText("5 000 ₸").assertExists()
        compose.onNodeWithText("10:00").performScrollTo().performClick()
        compose.onNodeWithText("Создать запись").performClick()
        // The mock server stores the body before it adds the event.
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); bookingBody != null && workspace.events.isNotEmpty() }
        val sent = bookingBody!!["discount"]!!.jsonObject
        Assert.assertEquals("custom", sent["source"]!!.jsonPrimitive.content)
        Assert.assertEquals(300_000L, sent["value"]!!.jsonPrimitive.long)
        Assert.assertEquals(300_000L, workspace.events.single().discount!!.amountMinor)
        // The details show what was given; removing the client's discount keeps it.
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && dependencies.bookings.events.any { it.discount != null } }
        Assert.assertEquals(500_000L, dependencies.bookings.events.single().cost)
    }
    @Test fun promotionsAreCreatedInMoreAndWinOverAWeakerPersonalDiscount() {
        workspace = workspace.copy(events = emptyList(), clients = listOf(client.copy(discount = ClientDiscount("percent", 10, "Свой клиент"))))
        launch(true)
        compose.runOnUiThread { router.tab = 4 }
        compose.onNodeWithText("Акции").performScrollTo().performClick()
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("promotions-empty").fetchSemanticsNodes().isNotEmpty() }
        capture("08-promotions-empty")
        // A 15% promotion for the next 30 days.
        compose.onNodeWithText("+ Создать акцию").performClick()
        compose.onNodeWithTag("promotion-name").performTextInput("Осеннее предложение")
        // "Другое" never goes above 100%; sums are grouped by thousands.
        compose.onNodeWithTag("discount-other").performClick()
        compose.onNodeWithTag("discount-percent").performTextInput("150")
        compose.onNodeWithTag("discount-percent").assertTextEquals("100")
        compose.onNodeWithTag("discount-mode-false").performClick()
        compose.onNodeWithTag("discount-amount").performTextInput("15000")
        compose.onNodeWithTag("discount-amount").assertTextEquals("15 000")
        compose.onNodeWithTag("discount-mode-true").performClick()
        compose.onNodeWithTag("discount-15").performClick()
        capture("08-promotion-editor")
        compose.onNodeWithText("Сохранить").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && promotions.isNotEmpty() }
        Assert.assertEquals(PromotionInput("Осеннее предложение", "percent", 15, today().toString(), today().plusDays(29).toString()),
            promotions.single().let { PromotionInput(it.name, it.kind, it.value, it.startsOn, it.endsOn) })
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithTag("promotion-${promotions.single().id}").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Идёт").assertExists()
        capture("08-promotions-list")
        // Booking: the promotion beats the client's 10%; 8 000 ₸ − 1 200 ₸.
        compose.runOnUiThread { session.banner = null; router.promotionsScreen = false; dependencies.openBooking(client.copy(discount = ClientDiscount("percent", 10, "Свой клиент"))) }
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(services = listOf(service), day = today().plusDays(1).toString()) } }
        compose.waitUntil(10_000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Акция «Осеннее предложение»").assertExists()
        compose.onNodeWithText("−1 200 ₸").assertExists()
        compose.onNodeWithTag("discount-hint", useUnmergedTree = true).assertTextContains("персональная −10% не применяется", substring = true)
        capture("08-booking-promotion")
        compose.onNodeWithTag("booking-discount-change").performClick()
        compose.onNodeWithText("Выгоднее").assertExists()
        capture("08-visit-discount-promotion")
        compose.onNodeWithTag("visit-discount-apply").performClick()
        // A picked promotion is dropped when the day leaves its period: the personal 10% applies again.
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(day = today().plusDays(40).toString()) } }
        compose.waitForIdle()
        compose.onNodeWithText("−800 ₸").assertExists()
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(day = today().plusDays(1).toString()) } }
        compose.waitUntil(10_000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("−1 200 ₸").assertExists()
        compose.onNodeWithText("10:00").performScrollTo().performClick()
        compose.onNodeWithText("Создать запись").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); bookingBody != null }
        Assert.assertEquals("promotion", bookingBody!!["discount"]!!.jsonObject["source"]!!.jsonPrimitive.content)
        Assert.assertEquals(promotions.single().id, bookingBody!!["discount"]!!.jsonObject["id"]!!.jsonPrimitive.content)
        Assert.assertEquals("Осеннее предложение", workspace.events.single().discount!!.label)
    }
    private fun idleUntil(check: () -> Boolean) = compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); check() }
    private fun promotionOf(name: String, from: Long, to: Long, stopped: Boolean = false) =
        Promotion(newId(), name, "percent", 15, today().plusDays(from).toString(), today().plusDays(to).toString(), stopped)
    private fun openPromotions() {
        compose.runOnUiThread { router.tab = 4 }
        compose.onNodeWithText("Акции").performScrollTo().performClick()
    }
    @Test fun finishedPromotionsAreCollapsedNewestFirstAfterActiveAndPlanned() {
        val older = promotionOf("Старая", -60, -30)
        val newer = promotionOf("Недавняя", -20, -10)
        promotions = listOf(older, promotionOf("Идущая", -1, 10), newer, promotionOf("Будущая", 5, 20))
        launch(true)
        openPromotions()
        idleUntil { compose.onAllNodesWithTag("promotion-${newer.id}").fetchSemanticsNodes().isEmpty() && compose.onAllNodesWithTag("promotions-finished").fetchSemanticsNodes().isNotEmpty() }
        val top = { text: String -> compose.onNodeWithText(text).fetchSemanticsNode().boundsInRoot.top }
        Assert.assertTrue(top("Действуют сейчас") < top("Запланированы"))
        Assert.assertTrue(top("Запланированы") < top("Завершились"))
        compose.onNode(hasText("2 ˅")).assertExists()
        compose.onAllNodesWithTag("promotion-${older.id}").assertCountEquals(0)
        compose.onAllNodesWithTag("promotion-${newer.id}").assertCountEquals(0)
        compose.onNodeWithTag("promotions-finished").performClick()
        compose.onNodeWithTag("promotion-${newer.id}").assertExists()
        compose.onNodeWithTag("promotion-${older.id}").assertExists()
        Assert.assertTrue("Newest first", compose.onNodeWithTag("promotion-${newer.id}").fetchSemanticsNode().boundsInRoot.top <
            compose.onNodeWithTag("promotion-${older.id}").fetchSemanticsNode().boundsInRoot.top)
        compose.onNode(hasText("Свернуть ˄")).assertExists()
        compose.onNodeWithTag("promotions-finished").performClick()
        compose.onAllNodesWithTag("promotion-${newer.id}").assertCountEquals(0)
        compose.onAllNodesWithTag("promotion-${older.id}").assertCountEquals(0)
    }
    @Test fun anEmptyPromotionsListShowsTheEmptyStateAndNoFinishedSection() {
        launch(true)
        openPromotions()
        idleUntil { compose.onAllNodesWithTag("promotions-empty").fetchSemanticsNodes().isNotEmpty() }
        compose.onAllNodesWithTag("promotions-finished").assertCountEquals(0)
    }
    @Test fun theEditorCannotBeLeftAndItsActionsAreDisabledWhileASaveRuns() {
        val promo = promotionOf("Идущая", -1, 10)
        promotions = listOf(promo)
        launch(true)
        openPromotions()
        idleUntil { compose.onAllNodesWithTag("promotion-${promo.id}").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("promotion-${promo.id}").performClick()
        compose.onNodeWithTag("promotion-editor").assertExists()
        compose.onNodeWithTag("promotion-stop").assertIsEnabled()
        promotionSaveGate = java.util.concurrent.CountDownLatch(1)
        compose.onNodeWithText("Сохранить").performClick()
        idleUntil { promotionSaveHeld.count == 0L && session.busy }
        // System Back goes to the editor's dialog, which must not dismiss while the save runs.
        compose.runOnUiThread { org.robolectric.shadows.ShadowDialog.getLatestDialog().onBackPressed() }
        shadowOf(Looper.getMainLooper()).idle()
        compose.onNodeWithTag("promotion-editor").assertExists()
        val editorBack = hasContentDescription("‹ Назад") and hasAnyAncestor(hasTestTag("promotion-editor"))
        compose.onNode(editorBack).performClick()
        compose.onNodeWithTag("promotion-editor").assertExists()
        compose.onNodeWithText("Сохранить").assertIsNotEnabled()
        compose.onNodeWithTag("promotion-stop").assertIsNotEnabled()
        compose.onNodeWithTag("promotion-delete").assertIsNotEnabled()
        promotionSaveGate!!.countDown()
        idleUntil { !session.busy && compose.onAllNodesWithTag("promotion-editor").fetchSemanticsNodes().isEmpty() }
        compose.onNodeWithText("Акция сохранена").assertExists()
    }
    @Test fun aStoppedPromotionHasNoStopAndANewDraftDefaultsToFifteenPercentForThirtyDays() {
        val stopped = promotionOf("Остановленная", -1, 10, stopped = true)
        promotions = listOf(stopped)
        launch(true)
        openPromotions()
        idleUntil { compose.onAllNodesWithTag("promotions-finished").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("promotions-finished").performClick()
        compose.onNodeWithTag("promotion-${stopped.id}").performClick()
        compose.onNodeWithTag("promotion-editor").assertExists()
        compose.onAllNodesWithTag("promotion-stop").assertCountEquals(0)
        compose.onNodeWithTag("promotion-delete").assertExists()
        compose.onNode(hasContentDescription("‹ Назад") and hasAnyAncestor(hasTestTag("promotion-editor"))).performClick()
        compose.onNodeWithContentDescription("Новая акция").performClick()
        compose.onNodeWithTag("promotion-name").performTextInput("Черновик")
        compose.onNodeWithText("Сохранить").performClick()
        idleUntil { !session.busy && promotions.size == 2 }
        val saved = promotions.single { it.name == "Черновик" }
        Assert.assertEquals(15L, saved.value)
        Assert.assertEquals("percent", saved.kind)
        Assert.assertEquals(today().toString(), saved.startsOn)
        Assert.assertEquals(today().plusDays(29).toString(), saved.endsOn)
    }
    @Test fun everyScreenReadsPromotionsAgainWhenItOpens() {
        promotions = listOf(promotionOf("Первая", -1, 10))
        launch(true)
        promotionCalls.clear()
        val reads = { promotionCalls.count { it == "GET /v1/promotions" } }
        compose.runOnUiThread { router.tab = 4 }
        idleUntil { reads() == 1 }
        compose.onNodeWithText("Акции").performScrollTo().performClick()
        idleUntil { reads() == 2 }
        compose.runOnUiThread { router.promotionsScreen = false }
        promotions = promotions + promotionOf("Вторая", -1, 10)
        idleUntil { reads() == 3 }
        idleUntil { compose.onAllNodes(hasText("Акции") and hasText("2")).fetchSemanticsNodes().isNotEmpty() }
        // Booking reads again for itself: the new promotion was never seen by Promotions.
        promotions = promotions + promotionOf("Завтрашняя", 1, 5).copy(value = 20)
        compose.runOnUiThread { dependencies.openBooking(client) }
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(services = listOf(service), day = today().plusDays(1).toString()) } }
        idleUntil { reads() == 4 }
        idleUntil { compose.onAllNodesWithText("Акция «Завтрашняя»").fetchSemanticsNodes().isNotEmpty() }
    }
    @Test fun clientCardShowsStatsHistoryAndSavesTheNote() {
        val visits = listOf(7L, 28L, 49L, 70L, 91L, 112L).map { d ->
            event.copy(id = newId(), start = startAt(today().minusDays(d), 600), end = startAt(today().minusDays(d), 660))
        }
        val cancelled = event.copy(id = newId(), start = startAt(today().minusDays(14), 600), end = startAt(today().minusDays(14), 660), status = "cancelled")
        val missed = event.copy(id = newId(), start = startAt(today().minusDays(21), 600), end = startAt(today().minusDays(21), 660), status = "no_show")
        val upcoming = event.copy(id = newId(), start = startAt(today().plusDays(3), 600), end = startAt(today().plusDays(3), 690))
        workspace = workspace.copy(events = visits + cancelled + missed + upcoming)
        launch(true)
        compose.runOnUiThread { router.selectedClient = client.id; router.route = "client" }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.clients.card != null && compose.onAllNodesWithTag("card-stats").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("card-next").assertExists()
        compose.onNodeWithText("6").assertExists()
        compose.onNodeWithText("визитов").assertExists()
        capture("04-client-card")
        compose.onNodeWithTag("client-card").performScrollToNode(hasTestTag("history-more"))
        compose.onNodeWithText("Показать все (8)").assertExists()
        compose.onNodeWithTag("client-card").performTouchInput { swipeUp() }
        capture("04-client-card-history")
        compose.onNodeWithTag("history-no_show").performClick()
        compose.onNodeWithTag("history-${missed.id}").assertExists()
        compose.onNodeWithTag("history-cancelled").performClick()
        compose.onNodeWithTag("history-${cancelled.id}").assertExists()
        compose.onNodeWithTag("history-all").performClick()
        // "Повторить" opens a new booking with the same client and services.
        compose.onNodeWithTag("client-card").performScrollToNode(hasTestTag("repeat-${visits[0].id}"))
        compose.onNodeWithTag("repeat-${visits[0].id}").performClick()
        compose.waitForIdle()
        Assert.assertEquals("booking", router.route)
        compose.runOnUiThread { router.route = "client" }
        // Inline note edit.
        compose.onNodeWithTag("client-card").performScrollToNode(hasTestTag("card-note"))
        compose.onNodeWithTag("card-note").performClick()
        compose.onNodeWithTag("note-field").performTextReplacement("Любит кофе без сахара")
        capture("04-client-card-note")
        compose.onNodeWithTag("note-save").performClick()
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && workspace.clients.first().note == "Любит кофе без сахара" }
        compose.onNodeWithText("Заметка сохранена").assertExists()
        // "•••" → "Изменить данные".
        compose.onNodeWithContentDescription("Изменить данные").performClick()
        capture("04-client-card-menu")
        compose.onAllNodesWithText("Изменить данные").onLast().performClick()
        compose.onNodeWithTag("client-phone").assertTextContains("+7 (700) 000 - 00 - 03")
        compose.onNodeWithTag("edit-save").assertIsEnabled()
        capture("04-client-card-edit")
    }
    @Test fun screensMatchNewNavigationAndClientDetails() {
        launch(true)
        compose.onNodeWithText("Алина Сергеева").assertExists()
        capture("02-home")
        compose.onNodeWithContentDescription("Профиль").assertDoesNotExist() // Home has no top bar.
        compose.onNodeWithTag("navigation-4").performClick()
        Assert.assertEquals(4, router.tab)
        capture("06-more")
        compose.onNodeWithText("Помощь и поддержка").performScrollTo()
        capture("06-more-bottom")
        compose.runOnUiThread { router.tab = 2 }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithText(client.name).fetchSemanticsNodes().isNotEmpty() }
        capture("04-clients")
        compose.onNodeWithTag("clients-search").performTextInput("Нет такого клиента")
        compose.onNodeWithTag("clients-no-results").assertExists()
        compose.onNodeWithTag("clients-search").performTextClearance()
        compose.onNodeWithText(client.name).assertExists()
        compose.onNodeWithText(client.name).performClick()
        compose.onNodeWithText("WhatsApp").assertExists()
        capture("04-client-detail")
        compose.onNodeWithTag("navigation-0").performClick()
        compose.onNodeWithTag("navigation-0").assertIsSelected()
        Assert.assertEquals("main", router.route)
        Assert.assertEquals(0, router.tab)
    }
    @Test fun clientGroupsFilterTheListAndSaveThresholds() {
        val people = listOf(
            Triple(Client(name = "Дана Жумабекова", phone = "+77021145863"), listOf(3L), false),
            Triple(Client(name = "Гульмира Абаева", phone = "+77056607219"), listOf(3L, 30L, 61L), false),
            Triple(Client(name = "Асель Мухамеджанова", phone = "+77779021135"), listOf(95L, 130L), false),
            Triple(Client(name = "Динара Ахметова", phone = "+77018032774"), listOf(25L, 45L), false),
            Triple(Client(name = "Ольга Ким", phone = "+77015590347", blocked = true), listOf(50L), true),
        )
        val visits = people.flatMap { (person, days, _) -> days.map { d ->
            event.copy(id = newId(), clientId = person.id, clientName = person.name, start = startAt(today().minusDays(d), 600), end = startAt(today().minusDays(d), 660))
        } }
        workspace = workspace.copy(clients = people.map { it.first }, events = visits)
        launch(true)
        compose.runOnUiThread { router.tab = 2 }
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.clients.loaded }
        compose.onNodeWithText("4 клиента · 1 новых").assertExists()
        compose.onNodeWithTag("status-new", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("status-regular", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("status-lapsed", useUnmergedTree = true).assertExists()
        compose.onNodeWithText("Ольга Ким").assertDoesNotExist() // Blocked: only under its own chip.
        capture("04-clients-groups")
        compose.onNodeWithTag("filter-Постоянные").performClick()
        compose.onNodeWithText("Не меньше 3 визитов за последние 90 дней").assertExists()
        compose.onNodeWithText("Гульмира Абаева").assertExists()
        compose.onNodeWithText("Дана Жумабекова").assertDoesNotExist()
        compose.onNodeWithTag("status-regular", useUnmergedTree = true).assertDoesNotExist() // Inside a group the pill is hidden.
        capture("04-clients-regular")
        compose.onNodeWithTag("filter-Заблокированные").performScrollTo().performClick()
        compose.onNodeWithText("Ольга Ким").assertExists()
        compose.onNodeWithText("Эти клиенты не могут записаться к вам по ссылке").assertExists()
        compose.onNodeWithTag("group-rule-edit").assertDoesNotExist()
        compose.onNodeWithTag("filter-Новые").performScrollTo().performClick()
        compose.onNodeWithTag("clients-search").performTextInput("нет такой")
        compose.onNodeWithTag("clients-no-results").assertExists()
        // "Изменить" opens the group settings in More.
        compose.onNodeWithTag("group-rule-edit").performClick()
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithText("1 клиент").fetchSemanticsNodes().isNotEmpty() }
        Assert.assertEquals(4, router.tab)
        compose.onNodeWithTag("count-new").assertTextEquals("1 клиент")
        capture("06-client-groups")
        val newCountBefore = countText("new")
        val lapsedCountBefore = countText("lapsed")
        // Long ago no longer than new: the pill turns red and saving is blocked.
        compose.onNodeWithTag("pill-LapsedDays").performClick()
        compose.onNodeWithTag("group-wheel").assertExists()
        compose.onNodeWithTag("wheel").performScrollToIndex(0)
        compose.waitForIdle()
        compose.onNodeWithTag("wheel-14").performClick()
        compose.waitForIdle()
        capture("06-client-groups-wheel")
        // On the card and in the sheet, as in the design.
        compose.onAllNodesWithText("Должно быть больше, чем у «Новых» (30 дней)").assertCountEquals(2)
        // The counts loaded before stay on the cards and in the sheet while the draft is invalid.
        compose.onAllNodesWithText("—").assertCountEquals(0)
        compose.onNodeWithText("Готово").performClick()
        compose.onNodeWithTag("groups-save").assertIsNotEnabled()
        Assert.assertEquals(newCountBefore, countText("new"))
        Assert.assertEquals(lapsedCountBefore, countText("lapsed"))
        // Reset, then a valid change is previewed and saved.
        compose.onNodeWithTag("groups-reset").performClick()
        compose.onNodeWithTag("pill-NewDays").performClick()
        // New longer than long ago: the hint speaks about the group being changed.
        compose.onNodeWithTag("wheel").performScrollToIndex(ClientGroupSettings.NewOptions.lastIndex)
        compose.waitForIdle()
        compose.onNodeWithTag("wheel-90").performClick()
        compose.waitForIdle()
        compose.onAllNodesWithText("Должно быть меньше, чем у «Давно не были» (60 дней)").assertCountEquals(2)
        compose.onAllNodesWithText("Должно быть больше, чем у «Новых» (90 дней)").assertCountEquals(0)
        compose.onAllNodesWithText("—").assertCountEquals(0)
        compose.onNodeWithTag("wheel").performScrollToIndex(0)
        compose.waitForIdle()
        compose.onNodeWithText("Готово").performClick()
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); compose.onAllNodesWithText("7 дней").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("groups-save").performClick()
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && groupSettings.newDays == 7 }
        Assert.assertEquals("banner.settingsSaved", session.banner?.key)
        Assert.assertEquals(7, dependencies.clients.groups.newDays)
    }
    @Test fun emptyClientsShowCenteredAddButton() {
        workspace = workspace.copy(clients = emptyList(), events = emptyList())
        launch(true)
        compose.runOnUiThread { router.tab = 2 }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.clients.loaded }
        compose.onNodeWithText("Клиентов пока нет").assertExists()
        val add = compose.onNodeWithTag("clients-empty-add").assertExists().fetchSemanticsNode().boundsInRoot
        val root = compose.onRoot().fetchSemanticsNode().boundsInRoot
        Assert.assertTrue("Add client is centered: $add", add.center.y in root.height * .3f..root.height * .7f)
        compose.onNodeWithTag("clients-empty-add").assertIsEnabled().assertHasClickAction()
        compose.onNodeWithText("Новый клиент").assertDoesNotExist()
        capture("04-clients-empty")
    }
    @Test fun calendarExpandsScrollsAndCollapsesIntoSelectedWeek() {
        launch(true)
        // Home: paging a week (arrow or swipe) selects the same weekday in it.
        compose.onNodeWithTag("home-day-title").assertTextContains("Сегодня", substring = true)
        compose.onNodeWithContentDescription("Следующая неделя").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("home-day-title").assertTextContains(today().plusWeeks(1).dayOfMonth.toString(), substring = true)
        compose.onNodeWithTag("home-week").performTouchInput { swipeRight() }
        compose.waitForIdle()
        compose.onNodeWithTag("home-day-title").assertTextContains("Сегодня", substring = true)
        // The handle opens the month; a picked day folds it back to that week.
        compose.onNodeWithTag("home-calendar-handle").performClick()
        compose.onNodeWithTag("home-month").assertExists().performTouchInput { swipeUp() }
        compose.onNodeWithTag("home-month").performTouchInput { swipeDown() }
        capture("02-home-month")
        val picked = today().withDayOfMonth(if (today().dayOfMonth > 15) 10 else 20)
        compose.onNodeWithTag("home-month-$picked").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("home-month").assertDoesNotExist()
        compose.onNodeWithTag("home-day-$picked").assertExists()
        compose.onNodeWithTag("home-day-title").assertTextContains(picked.dayOfMonth.toString(), substring = true)
        // "Записи" is the calendar with the day timeline only.
        compose.runOnUiThread { router.tab = 1 }
        compose.onNodeWithText("Список").assertDoesNotExist()
        compose.onNodeWithTag("week-pager").assertExists()
        compose.onNodeWithTag("day-timeline").assertExists()
        compose.onNodeWithTag("timeline-day-pager").performTouchInput { swipeLeft() }
        compose.waitForIdle()
        Assert.assertEquals(today().plusDays(1).toString(), dependencies.schedule.scheduleDay)
        compose.onNodeWithTag("timeline-day-pager").performTouchInput { swipeRight() }
        compose.waitForIdle()
        Assert.assertEquals(today().toString(), dependencies.schedule.scheduleDay)
        compose.onNode(hasText("09:00") and hasAnyAncestor(hasTestTag("day-timeline"))).assertExists()
        compose.onNode(hasText("00:00") and hasAnyAncestor(hasTestTag("day-timeline"))).assertDoesNotExist()
        capture("03-schedule-timeline")
        compose.onNodeWithContentDescription("Месяцы").performClick()
        compose.onNodeWithTag("months-calendar").assertExists()
        capture("03-schedule-months")
    }
    @Test fun bookingIsSingleFormAndInvalidatesTimeWhenDurationChanges() {
        launch(true)
        compose.runOnUiThread { dependencies.openBooking(client) }
        compose.onNodeWithText("Далее").assertDoesNotExist()
        compose.onNodeWithText("Создать запись").assertIsNotEnabled()
        capture("07-booking-empty")
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(services = listOf(service), day = today().plusDays(1).toString()) } }
        compose.waitUntil(10000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("10:00").performScrollTo().performClick()
        compose.onNodeWithText("Создать запись").assertIsEnabled()
        // Reminder shows right away (no "Дополнительные параметры"), above the note.
        compose.onNodeWithText("Дополнительные параметры").assertDoesNotExist()
        compose.onNodeWithText("Напомнить клиенту в WhatsApp").assertExists()
        compose.onNodeWithTag("booking-address").assertTextContains("Адрес:", substring = true)
        capture("07-booking-filled")
        // A break after the visit asks for times where it fits, and is sent with the booking.
        compose.onNodeWithTag("buffer-15").performScrollTo().performClick()
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); availabilityQueries.any { it.contains("buffer=15") } }
        compose.waitUntil(10000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("10:00").performScrollTo().performClick()
        compose.onNodeWithText("Создать запись").performClick()
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); bookingBody != null }
        Assert.assertEquals(15, bookingBody!!["bufferMinutes"]!!.jsonPrimitive.int)
        // The server has the booking, but the save may still be running: its success closes the form, so
        // reopening before that would be closed again.
        compose.waitUntil(15000) { shadowOf(Looper.getMainLooper()).idle(); !session.busy && router.route == "main" }
        compose.runOnUiThread { dependencies.openBooking(client) }
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(services = listOf(service), day = today().plusDays(1).toString()) } }
        compose.waitUntil(10000) { compose.onAllNodesWithText("10:00").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("10:00").performScrollTo().performClick()
        compose.runOnUiThread { dependencies.newAppointment.update { it.copy(services = listOf(service.copy(minutes = 90))) } }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); dependencies.newAppointment.draft.start == null }
        compose.onNodeWithText("Создать запись").assertIsNotEnabled()
    }
    @Test fun emptyHomePullRefreshAndNotificationsReadPreserveBookingStatus() {
        workspace = workspace.copy(events = emptyList())
        launch(true)
        compose.onNodeWithTag("home-empty").assertExists()
        compose.onNodeWithText("Записей нет").assertExists()
        compose.onNodeWithText("Отправьте ссылку клиентам — они запишутся сами").assertExists()
        compose.onNodeWithText("КЛИЕНТЫ").assertDoesNotExist()
        capture("02-home-empty")
        val previousRequests = requestLoads.get()
        val previousFeedReads = notificationGets.get()
        compose.runOnUiThread { router.tab = 3 }
        // The feed is read on opening and again when the booking page arrives. Wait for the second read too:
        // if it reached the mock after the events change below, it would mark the new row read.
        idleUntil {
            dependencies.bookingSettings.pageLoaded && notificationGets.get() - previousFeedReads >= 2 && !dependencies.bookingRequests.loading &&
                compose.onAllNodesWithTag("notifications-empty").fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithTag("notifications-empty").assertExists()
        compose.onNodeWithText("Здесь пока пусто").assertExists()
        workspace = workspace.copy(events = listOf(event.copy(status = "pending", start = startAt(today().plusDays(1),600), end = startAt(today().plusDays(1),660))))
        compose.runOnUiThread { router.tab = 0 }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); requestLoads.get() > previousRequests && dependencies.bookingRequests.pending.any { it.status == "pending" } }
        compose.onNodeWithText("Ожидает подтверждения").assertExists()
        Assert.assertTrue(dependencies.bookings.events.none { it.status == "pending" })
        val previousLoads = loads.get()
        compose.onNodeWithTag("refresh-area").performTouchInput { swipeDown() }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); loads.get() > previousLoads && !session.refreshing }
        Assert.assertNull(session.error)
        compose.runOnUiThread { router.tab = 3 }
        // The mock marks a row read when it serves it, so any later feed read zeroes the count: look at the first one.
        var unreadOnFirstRead = false
        compose.waitUntil(10000) {
            shadowOf(Looper.getMainLooper()).idle()
            compose.onAllNodesWithText(client.name).fetchSemanticsNodes().isNotEmpty().also { shown -> if (shown) unreadOnFirstRead = dependencies.bookingRequests.hasUnread }
        }
        Assert.assertTrue(unreadOnFirstRead)
        capture("05-notifications")
        Assert.assertEquals("pending", dependencies.bookingRequests.pending.single().status)
        compose.runOnUiThread { router.tab = 0 }
        compose.waitForIdle()
        compose.runOnUiThread { router.tab = 3 }
        compose.waitUntil(10000) { shadowOf(Looper.getMainLooper()).idle(); !dependencies.bookingRequests.hasUnread }
        Assert.assertEquals("pending", dependencies.bookingRequests.pending.single().status)
    }
}
