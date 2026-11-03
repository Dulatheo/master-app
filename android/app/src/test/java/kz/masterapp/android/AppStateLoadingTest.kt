package kz.masterapp.android

import android.app.Application
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kz.masterapp.core.*
import kotlinx.serialization.encodeToString
import okhttp3.mockwebserver.*
import org.junit.*
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.CopyOnWriteArrayList

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AppStateLoadingTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var state: AppState
    private val master = Master("master", "+77000000001", true)
    @Volatile private var person = Client(id = newId(), name = "Client", phone = "+77000000003")
    @Volatile private var visits = emptyList<Event>()
    @Volatile private var holdClients = false
    @Volatile private var holdHistory = false
    @Volatile private var failHistory = false
    @Volatile private var expired = false
    @Volatile private var holdPreview = false
    @Volatile private var addressAffectsVisits = true
    @Volatile private var holdHome = false
    private val held = CountDownLatch(1)
    private val release = CountDownLatch(1)
    private val heldHistory = CountDownLatch(1)
    private val releaseHistory = CountDownLatch(1)
    private val heldPreview = CountDownLatch(1)
    private val releasePreview = CountDownLatch(1)
    private val heldHome = CountDownLatch(1)
    private val releaseHome = CountDownLatch(1)
    private val paths = CopyOnWriteArrayList<String>()

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path!!
                paths.add(path)
                if (expired) return MockResponse().setResponseCode(401).setBody("{\"message\":\"Expired\"}")
                val body = when {
                    path == "/v1/home" -> {
                        if (holdHome) {
                            holdHome = false
                            heldHome.countDown()
                            check(releaseHome.await(10, TimeUnit.SECONDS))
                        }
                        wireJson.encodeToString(HomePage(master, day = today().toString()))
                    }
                    path == "/v1/marked-days" -> "{\"days\":[]}"
                    path == "/v1/booking-requests" -> "{\"items\":[]}"
                    request.requestUrl?.encodedPath == "/v1/history" -> {
                        // Decided on arrival, so a request that was held before the failure was switched on still succeeds.
                        val fails = failHistory
                        if (holdHistory) {
                            holdHistory = false
                            heldHistory.countDown()
                            check(releaseHistory.await(10, TimeUnit.SECONDS))
                        }
                        if (fails) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        wireJson.encodeToString(HistoryPage(visits)) // Paged: ?period=…&limit=…
                    }
                    path.startsWith("/v1/days/") -> wireJson.encodeToString(DayPage(path.substringAfterLast('/'), visits))
                    path == "/v1/clients" -> {
                        val snapshot = wireJson.encodeToString(ClientListPage(listOf(ClientListItem(person.id, person.name, person.phone, blocked = person.blocked))))
                        if (holdClients) {
                            holdClients = false
                            held.countDown()
                            check(release.await(10, TimeUnit.SECONDS))
                        }
                        snapshot
                    }
                    path.endsWith("/block") -> { person = person.copy(blocked = true); "{\"ok\":true}" }
                    path == "/v1/auth/session" -> "{\"ok\":true}"
                    path == "/v1/profile/preview" -> {
                        if (holdPreview) {
                            holdPreview = false
                            heldPreview.countDown()
                            check(releasePreview.await(10, TimeUnit.SECONDS))
                        }
                        // Moving a workplace touches a booked visit, so the save waits for confirmation.
                        val affected = if (addressAffectsVisits) listOf(AddressImpact(newId(), person.id, person.name, startAt(today().plusDays(1), 600))) else emptyList()
                        wireJson.encodeToString(AddressPreview("token", affected))
                    }
                    path == "/v1/profile" -> wireJson.encodeToString(ProfileResult(Profile(firstName = "Saved"), true))
                    else -> error("Unexpected request $path")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
        val endpoint = server.url("/v1").toString()
        val session = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        state = AppState(ApplicationProvider.getApplicationContext<Application>(), session, endpoint)
        store.put("state", state)
        until { state.workspace != null && !state.refreshing }
    }
    @After fun teardown() { release.countDown(); releaseHistory.countDown(); releasePreview.countDown(); releaseHome.countDown(); store.clear(); server.shutdown() }
    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${state.error?.message}")
    }

    @Test fun refreshReloadsClientsAndTheSelectedDay() {
        state.tab = 2
        state.refresh()
        until { !state.refreshing && state.clients.loaded }
        person = person.copy(name = "Updated")
        state.refresh()
        until { !state.refreshing && state.clients.items.single().name == "Updated" }
        state.tab = 0
        val day = today().plusDays(5).toString()
        state.schedule.ensureDay(day)
        until { state.schedule.hasLoadedDay(day) }
        val visit = Event(newId(), "booking", start = startAt(java.time.LocalDate.parse(day), 600), end = startAt(java.time.LocalDate.parse(day), 660))
        visits = listOf(visit)
        state.refresh(day)
        until { !state.refreshing && state.bookings.events.any { it.id == visit.id } }
        val past = visit.copy(id = newId(), start = startAt(today().minusDays(2), 600), end = startAt(today().minusDays(2), 660))
        visits = listOf(past)
        state.historyScreen = true
        state.refresh()
        until { !state.refreshing && state.bookings.events.any { it.id == past.id } }
        Assert.assertTrue(paths.any { it.startsWith("/v1/history?") })
    }

    @Test fun delayedReadCannotUndoSuccessfulMutation() {
        state.clients.load()
        until { state.clients.loaded }
        holdClients = true
        val oldRead = state.clients.load()!!
        until { held.count == 0L }
        state.mutate({ it.blockClient(person.id, true) })
        until { !state.busy && state.clients.items.single().blocked }
        release.countDown()
        until { oldRead.isCompleted }
        Assert.assertTrue(state.clients.items.single().blocked)
    }

    @Test fun historySpinnerClearsWhenSaveRefreshFailsDuringLoad() {
        val first = state.history.load()!!
        until { first.isCompleted && !state.history.loading }
        holdHistory = true
        val inFlight = state.history.load()!!
        until { heldHistory.count == 0L }
        // The save's re-read of history takes over the load in flight, then fails.
        failHistory = true
        state.mutate({ it.blockClient(person.id, true) })
        until { !state.busy }
        failHistory = false
        releaseHistory.countDown()
        until { inFlight.isCompleted }
        Assert.assertFalse("A load dropped by a failed refresh keeps the spinner", state.history.loading)
    }

    @Test fun delayedReadCannotRepopulateSignedOutState() {
        holdClients = true
        val oldRead = state.clients.load()!!
        until { held.count == 0L }
        state.logout()
        until { !state.busy && !state.signedIn }
        release.countDown()
        until { oldRead.isCompleted }
        Assert.assertNull(state.workspace)
        Assert.assertFalse(state.clients.loaded)
    }

    @Test fun logoutDropsPendingAddressChange() {
        state.openProfile()
        state.saveProfile()
        until { !state.busy && state.pendingAddressChange != null }
        state.logout()
        until { !state.busy && !state.signedIn }
        Assert.assertNull("The next account must not see or confirm this save", state.pendingAddressChange)
    }

    @Test fun profileSaveInFlightWhenSessionEndsLeavesNoConfirmation() {
        state.openProfile()
        holdPreview = true
        state.saveProfile()
        until { heldPreview.count == 0L }
        // What any request answered with 401 does while the save waits.
        state.api!!.clearSession()
        state.fail(ApiFailure(401, "backend.sessionExpired"))
        Assert.assertFalse(state.signedIn)
        releasePreview.countDown()
        until { !state.busy }
        Assert.assertNull("A save from the ended session must not set a confirmation", state.pendingAddressChange)
    }

    @Test fun reloadAfterProfileSaveCannotRepopulateEndedSession() {
        addressAffectsVisits = false
        state.openProfile()
        holdHome = true
        state.saveProfile()
        until { heldHome.count == 0L }
        // What any request answered with 401 does while the save's reload waits.
        state.api!!.clearSession()
        state.fail(ApiFailure(401, "backend.sessionExpired"))
        releaseHome.countDown()
        until { !state.busy }
        Assert.assertNull("A reload from the ended session must not bring its workspace back", state.workspace)
    }

    @Test fun unauthorizedReadStillClearsTheSession() {
        state.clients.load()
        until { state.clients.loaded }
        expired = true
        state.refresh()
        until { !state.refreshing && !state.signedIn }
        Assert.assertNull(state.workspace)
        Assert.assertFalse(state.clients.loaded)
    }

    @Test fun savingRefreshesOnlyTheVisibleDay() {
        val days = (1L..8L).map { today().plusDays(it).toString() }
        for (day in days) { state.schedule.ensureDay(day); until { state.schedule.hasLoadedDay(day) } }
        paths.clear()
        state.mutate({ it.blockClient(person.id, true) })
        until { !state.busy }
        Assert.assertEquals(listOf("/v1/days/${days.last()}"), paths.filter { it.startsWith("/v1/days/") })
        Assert.assertFalse(state.schedule.hasLoadedDay(days.first()))
    }
}
