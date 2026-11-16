package kz.masterapp.android

import android.app.Application
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kz.masterapp.android.features.clients.ClientsViewModel
import kz.masterapp.core.*
import okhttp3.mockwebserver.*
import org.junit.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Pins what the Clients module does through the real session coordinator, the real store and
 * repository, and a mock server: request order, callbacks, banners, the busy lock and sign-out.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ClientsBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private lateinit var vm: ClientsViewModel
    private val master = Master("master", "+77000000001", true)
    @Volatile private var person = Client(id = newId(), name = "Client", phone = "+77000000003")
    @Volatile private var deleted = false
    private val otherId = newId()
    @Volatile private var rosterGroups: ClientGroupSettings? = null
    @Volatile private var rosterCounts: ClientGroupCounts? = null
    @Volatile private var savedGroups = ClientGroupSettings.Defaults
    @Volatile private var failGroups = false
    @Volatile private var failHome = false
    @Volatile private var holdRoster = false
    @Volatile private var holdGroupsSave = false
    private val heldRoster = CountDownLatch(1)
    private val releaseRoster = CountDownLatch(1)
    private val heldGroupsSave = CountDownLatch(1)
    private val releaseGroupsSave = CountDownLatch(1)
    /** "METHOD /path[?query]" in arrival order. */
    private val calls = CopyOnWriteArrayList<String>()
    /** The last body per "METHOD /path". */
    private val bodies = ConcurrentHashMap<String, String>()

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val url = request.requestUrl!!
                val key = "${request.method} ${url.encodedPath}"
                calls.add(key + (url.encodedQuery?.let { "?$it" } ?: ""))
                bodies[key] = request.body.readUtf8()
                val id = person.id
                val body = when (key) {
                    "GET /v1/home" -> {
                        if (failHome) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        wireJson.encodeToString(HomePage(master, day = today().toString()))
                    }
                    "GET /v1/marked-days" -> "{\"days\":[]}"
                    "GET /v1/booking-requests" -> "{\"items\":[]}"
                    "GET /v1/clients" -> {
                        val rows = if (deleted) emptyList() else listOf(ClientListItem(id, person.name, person.phone, blocked = person.blocked))
                        val snapshot = wireJson.encodeToString(ClientListPage(rows, rosterGroups, rosterCounts))
                        if (holdRoster) {
                            holdRoster = false
                            heldRoster.countDown()
                            check(releaseRoster.await(10, TimeUnit.SECONDS))
                        }
                        snapshot
                    }
                    "GET /v1/clients/$id" -> wireJson.encodeToString(ClientCardPage(ClientListItem(id, person.name, person.phone, blocked = person.blocked), ClientCardStats(0, 0L, 0L, null, null, null, null), null))
                    "GET /v1/clients/$otherId" -> wireJson.encodeToString(ClientCardPage(ClientListItem(otherId, "Other", "+77000000004"), ClientCardStats(0, 0L, 0L, null, null, null, null), null))
                    "PUT /v1/clients/$id", "PUT /v1/clients/$id/discount", "DELETE /v1/clients/$id/discount", "DELETE /v1/auth/session" -> "{\"ok\":true}"
                    "DELETE /v1/clients/$id" -> { deleted = true; "{\"ok\":true}" }
                    "PUT /v1/clients/$id/block" -> { person = person.copy(blocked = bodies[key]!!.contains("true")); "{\"ok\":true}" }
                    "POST /v1/clients" -> return MockResponse().setResponseCode(201).setBody(wireJson.encodeToString(IdResult(newId())))
                    "GET /v1/client-groups" -> {
                        if (failGroups) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        wireJson.encodeToString(ClientGroupsPage(savedGroups, ClientGroupSettings.Defaults, ClientGroupCounts(all = 1, new = 1)))
                    }
                    "PUT /v1/client-groups" -> {
                        if (holdGroupsSave) {
                            holdGroupsSave = false
                            heldGroupsSave.countDown()
                            check(releaseGroupsSave.await(10, TimeUnit.SECONDS))
                        }
                        savedGroups = wireJson.decodeFromString(bodies[key]!!)
                        wireJson.encodeToString(ClientGroupsPage(savedGroups, ClientGroupSettings.Defaults, ClientGroupCounts(all = 1, new = 1)))
                    }
                    else -> error("Unexpected request $key")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
        val endpoint = server.url("/v1").toString()
        val sessions = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        app = AppViewModel(ApplicationProvider.getApplicationContext<Application>(), sessions, endpoint)
        store.put("app", app)
        vm = ClientsViewModel(dependencies.clients, dependencies.bookings, dependencies.newAppointment, session)
        startupLoaded()
        calls.clear()
    }

    @After fun teardown() {
        releaseRoster.countDown(); releaseGroupsSave.countDown()
        store.clear(); server.shutdown()
    }

    /**
     * Waits until the first load is over: Home is applied and the booking-requests read has returned, not
     * only reached the server. A read still in flight when the test starts a write would read again.
     */
    private fun startupLoaded() {
        until { session.workspace != null && !session.refreshing && calls.contains("GET /v1/booking-requests") }
        val requests = dependencies.bookingRequests.load()
        until { requests?.isCompleted != false }
    }

    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            // Moves the paused clock too, so a delay() in a waiting read (readCurrent polls every 25 ms) can fire.
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30))
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${session.error?.message}")
    }

    private fun loadRoster() {
        val job = vm.load()!!
        until { job.isCompleted && vm.loaded }
        calls.clear()
    }

    /** What a save sends after its own requests: the reload of Home and the open screens. */
    private fun reloadCalls(withClients: Boolean = true) =
        listOf("GET /v1/home", "GET /v1/marked-days") + (if (withClients) listOf("GET /v1/clients") else emptyList()) + "GET /v1/booking-requests"

    @Test fun firstLoadShowsTheSpinnerOnceAndALaterOneKeepsTheRows() {
        val first = vm.load()!!
        Assert.assertTrue(vm.loading)
        until { first.isCompleted && !vm.loading }
        Assert.assertEquals(listOf(person.id), vm.clients.map { it.id })
        val second = vm.load()!!
        Assert.assertFalse("A refresh keeps the rows without a spinner", vm.loading)
        until { second.isCompleted }
        Assert.assertEquals(1, vm.clients.size)
    }

    @Test fun aListWithoutThresholdsKeepsTheSavedOnesAndTheCountsFollowTheList() {
        rosterGroups = ClientGroupSettings(7, 3, 90, 60)
        rosterCounts = ClientGroupCounts(all = 1, new = 1)
        loadRoster()
        Assert.assertEquals(7, vm.groups.newDays)
        Assert.assertEquals(1, vm.counts!!.new)
        rosterGroups = null
        rosterCounts = null
        val job = vm.load()!!
        until { job.isCompleted }
        Assert.assertEquals("Thresholds stay when the list carries none", 7, vm.groups.newDays)
        Assert.assertNull("Counts always follow the list", vm.counts)
    }

    @Test fun openingAnotherCardClearsThePreviousOneAndTheReadReplacesTheRow() {
        loadRoster()
        person = person.copy(name = "Renamed")
        val first = vm.loadCard(person.id)!!
        until { first.isCompleted }
        Assert.assertNotNull(vm.card(person.id))
        Assert.assertEquals("The card read replaces the roster row", "Renamed", vm.client(person.id)!!.name)
        val second = vm.loadCard(otherId)!!
        Assert.assertNull("The previous card is dropped at once", vm.card(person.id))
        until { second.isCompleted }
        Assert.assertNotNull(vm.card(otherId))
    }

    @Test fun noteSaveUpdatesThenRereadsTheCardThenReloadsAndBannersAfterTheCallback() {
        loadRoster()
        val client = vm.client(person.id)!!
        var saved = false
        var bannerWhenSaved: String? = "unset"
        vm.saveNote(client, "  Likes tea  ") { saved = true; bannerWhenSaved = session.banner?.key }
        // A second save while the first runs sends nothing.
        vm.saveNote(client, "Ignored") { Assert.fail("Ignored while busy") }
        until { saved && !session.busy }
        Assert.assertEquals(listOf("PUT /v1/clients/${person.id}", "GET /v1/clients/${person.id}") + reloadCalls(), calls.toList())
        val sent = wireJson.parseToJsonElement(bodies["PUT /v1/clients/${person.id}"]!!).jsonObject
        Assert.assertEquals("Client", sent["name"]!!.jsonPrimitive.content)
        Assert.assertEquals("+77000000003", sent["phone"]!!.jsonPrimitive.content)
        Assert.assertEquals("Likes tea", sent["note"]!!.jsonPrimitive.content)
        Assert.assertNull("The callback runs before the banner", bannerWhenSaved)
        Assert.assertEquals("banner.noteSaved", session.banner?.key)
    }

    @Test fun detailsSaveSendsTheTrimmedNameNormalizedPhoneAndNote() {
        loadRoster()
        var saved = false
        vm.saveDetails(vm.client(person.id)!!, "  Dana  ", "+77010000005", "  Note  ") { saved = true }
        until { saved && !session.busy }
        val sent = wireJson.parseToJsonElement(bodies["PUT /v1/clients/${person.id}"]!!).jsonObject
        Assert.assertEquals("Dana", sent["name"]!!.jsonPrimitive.content)
        Assert.assertEquals("+77010000005", sent["phone"]!!.jsonPrimitive.content)
        Assert.assertEquals("Note", sent["note"]!!.jsonPrimitive.content)
        Assert.assertEquals("banner.clientUpdated", session.banner?.key)
    }

    @Test fun discountIsSavedOrRemovedThenTheCardIsReadAgain() {
        loadRoster()
        val client = vm.client(person.id)!!
        var saved = false
        vm.saveDiscount(client, ClientDiscount("percent", 10, "Regular")) { saved = true }
        until { saved && !session.busy }
        Assert.assertEquals(listOf("PUT /v1/clients/${person.id}/discount", "GET /v1/clients/${person.id}") + reloadCalls(), calls.toList())
        val sent = wireJson.parseToJsonElement(bodies["PUT /v1/clients/${person.id}/discount"]!!).jsonObject
        Assert.assertEquals("percent", sent["kind"]!!.jsonPrimitive.content)
        Assert.assertEquals("10", sent["value"]!!.jsonPrimitive.content)
        Assert.assertEquals("Regular", sent["note"]!!.jsonPrimitive.content)
        Assert.assertEquals("banner.discountSaved", session.banner?.key)
        calls.clear()
        session.banner = null
        saved = false
        vm.saveDiscount(client, null) { saved = true }
        until { saved && !session.busy }
        Assert.assertEquals("DELETE /v1/clients/${person.id}/discount", calls.first())
        Assert.assertEquals("banner.discountRemoved", session.banner?.key)
    }

    @Test fun deletingRemovesTheRowBannersAndLeavesTheCard() {
        loadRoster()
        var left = false
        vm.delete(vm.client(person.id)!!) { left = true }
        until { left && !session.busy }
        Assert.assertEquals("DELETE /v1/clients/${person.id}", calls.first())
        Assert.assertEquals("banner.clientDeleted", session.banner?.key)
        Assert.assertNull(vm.client(person.id))
    }

    @Test fun blockingBannersThenReloadsAndReadsTheCardLast() {
        loadRoster()
        vm.setBlocked(vm.client(person.id)!!, true)
        // The card read runs after the save, outside it: wait until its answer is applied, not only sent.
        // A read still in flight when the next save starts reads again after that save, a third card read.
        until { !session.busy && vm.card(person.id)?.client?.blocked == true }
        Assert.assertEquals(listOf("PUT /v1/clients/${person.id}/block") + reloadCalls() + "GET /v1/clients/${person.id}", calls.toList())
        Assert.assertTrue(bodies["PUT /v1/clients/${person.id}/block"]!!.contains("\"blocked\":true"))
        Assert.assertEquals("banner.clientBlocked", session.banner?.key)
        Assert.assertTrue(vm.client(person.id)!!.blocked)
        session.banner = null
        vm.setBlocked(vm.client(person.id)!!, false)
        until { !session.busy && vm.card(person.id)?.client?.blocked == false }
        Assert.assertEquals(2, calls.count { it == "GET /v1/clients/${person.id}" })
        Assert.assertEquals("banner.clientUnblocked", session.banner?.key)
    }

    @Test fun addingThroughTheDialogSendsNoReadOnlyFieldsAndShowsNoBanner() {
        loadRoster()
        var dismissed = false
        vm.addClient(Client(name = "  Dana  ", phone = "+77010000005")) { dismissed = true }
        until { dismissed && !session.busy }
        val sent = wireJson.parseToJsonElement(bodies["POST /v1/clients"]!!).jsonObject
        val contact = sent["client"]!!.jsonObject
        Assert.assertEquals("Dana", contact["name"]!!.jsonPrimitive.content)
        Assert.assertEquals("+77010000005", contact["phone"]!!.jsonPrimitive.content)
        Assert.assertFalse(contact.containsKey("blocked"))
        Assert.assertFalse(contact.containsKey("discount"))
        Assert.assertTrue(sent.containsKey("requestId"))
        Assert.assertNull(session.banner)
        Assert.assertEquals("POST /v1/clients", calls.first())
    }

    @Test fun addingAContactSendsPlusSevenAndShowsTheBanner() {
        loadRoster()
        var dismissed = false
        vm.addContact("  Dina ", "7058123456") { dismissed = true }
        until { dismissed && !session.busy }
        val contact = wireJson.parseToJsonElement(bodies["POST /v1/clients"]!!).jsonObject["client"]!!.jsonObject
        Assert.assertEquals("Dina", contact["name"]!!.jsonPrimitive.content)
        Assert.assertEquals("+77058123456", contact["phone"]!!.jsonPrimitive.content)
        Assert.assertEquals("banner.clientAdded", session.banner?.key)
    }

    @Test fun nothingIsInsertedLocallyAndTheRowArrivesThroughTheReload() {
        loadRoster()
        var dismissed = false
        vm.addClient(Client(name = "Dana", phone = "+77010000005")) { dismissed = true }
        until { dismissed && !session.busy }
        // The mock roster does not know the new client: only the server's answer is shown.
        Assert.assertEquals(listOf(person.id), vm.clients.map { it.id })
        Assert.assertTrue(calls.contains("GET /v1/clients"))
    }

    @Test fun groupsPageSendsThePreviewQueryAndOnlyTheSavedPageUpdatesThresholds() {
        val preview = ClientGroupSettings(14, 3, 90, 60)
        runBlocking { vm.groupsPage(preview) }
        Assert.assertEquals("GET /v1/client-groups?newDays=14&regularVisits=3&regularDays=90&lapsedDays=60", calls.last())
        Assert.assertEquals(ClientGroupSettings.Defaults, vm.groups)
        savedGroups = ClientGroupSettings(21, 3, 90, 60)
        runBlocking { vm.groupsPage() }
        Assert.assertEquals("GET /v1/client-groups", calls.last())
        Assert.assertEquals(21, vm.groups.newDays)
    }

    @Test fun aFailedGroupsReadGoesToTheCallerNotTheSharedAlert() {
        failGroups = true
        try {
            runBlocking { vm.groupsPage() }
            Assert.fail("The failure must reach the caller")
        } catch (e: ApiFailure) {
            Assert.assertEquals(500, e.status)
        }
        Assert.assertNull(session.error)
    }

    @Test fun groupsSaveRereadsTheRosterOnlyWhenLoadedAndSkipsTheReload() {
        loadRoster()
        var saved = false
        vm.saveGroups(ClientGroupSettings(7, 3, 90, 60)) { saved = true }
        // A second save while the first runs sends nothing.
        vm.saveGroups(ClientGroupSettings(8, 3, 90, 60)) { Assert.fail("Ignored while busy") }
        until { saved && !session.busy }
        Assert.assertEquals(listOf("PUT /v1/client-groups", "GET /v1/clients"), calls.toList())
        Assert.assertEquals(7, vm.groups.newDays)
        Assert.assertEquals("banner.settingsSaved", session.banner?.key)
    }

    @Test fun groupsSaveWithoutALoadedRosterSendsOnlyThePut() {
        var saved = false
        vm.saveGroups(ClientGroupSettings(7, 3, 90, 60)) { saved = true }
        until { saved && !session.busy }
        Assert.assertEquals(listOf("PUT /v1/client-groups"), calls.toList())
        Assert.assertFalse(vm.loaded)
    }

    @Test fun groupsSaveThatOutlivesTheSessionInItsRosterReadAppliesNothing() {
        rosterGroups = ClientGroupSettings(30, 3, 90, 60)
        rosterCounts = ClientGroupCounts(all = 1, new = 1)
        loadRoster()
        holdRoster = true
        var saved = false
        vm.saveGroups(ClientGroupSettings(7, 3, 90, 60)) { saved = true }
        until { heldRoster.count == 0L }
        // What any request answered with 401 does while the save waits.
        session.api!!.clearSession()
        session.fail(ApiFailure(401, "backend.sessionExpired"))
        releaseRoster.countDown()
        until { !session.busy }
        Assert.assertTrue("The previous account's rows must not come back", vm.clients.isEmpty())
        Assert.assertFalse(vm.loaded)
        Assert.assertNull(vm.counts)
        Assert.assertEquals(ClientGroupSettings.Defaults, vm.groups)
        Assert.assertFalse(saved)
        Assert.assertNull(session.banner)
    }

    @Test fun groupsSaveThatOutlivesTheSessionInItsPutAppliesNothing() {
        holdGroupsSave = true
        var saved = false
        vm.saveGroups(ClientGroupSettings(7, 3, 90, 60)) { saved = true }
        until { heldGroupsSave.count == 0L }
        session.api!!.clearSession()
        session.fail(ApiFailure(401, "backend.sessionExpired"))
        releaseGroupsSave.countDown()
        until { !session.busy }
        Assert.assertEquals(ClientGroupSettings.Defaults, vm.groups)
        Assert.assertFalse(saved)
        Assert.assertNull(session.banner)
    }

    @Test fun aFailedReloadAfterAClientSaveIsANoticeNotAnError() {
        loadRoster()
        failHome = true
        var saved = false
        vm.saveNote(vm.client(person.id)!!, "Note") { saved = true }
        until { saved && !session.busy }
        Assert.assertEquals("backend.savedRefreshFailed", session.notice)
        Assert.assertNull(session.error)
    }

    @Test fun signOutClearsEverythingTheStoreHolds() {
        rosterGroups = ClientGroupSettings(7, 3, 90, 60)
        rosterCounts = ClientGroupCounts(all = 1, new = 1)
        router.groupsScreen = true
        loadRoster()
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertTrue(vm.clients.isEmpty())
        Assert.assertFalse(vm.loaded)
        Assert.assertFalse(vm.loading)
        Assert.assertEquals(ClientGroupSettings.Defaults, vm.groups)
        Assert.assertNull(vm.counts)
        Assert.assertFalse(router.groupsScreen)
    }
}
