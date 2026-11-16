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

/**
 * The session's loading rules through the real `AppViewModel`, a mock server and the real stores: what a
 * refresh re-reads for the open screen, and reads that are in flight when a save or a sign-out lands.
 * The profile save's own races are in `ProfileBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SessionLoadingTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private val master = Master("master", "+77000000001", true)
    @Volatile private var person = Client(id = newId(), name = "Client", phone = "+77000000003")
    @Volatile private var visits = emptyList<Event>()
    @Volatile private var holdClients = false
    @Volatile private var holdHistory = false
    @Volatile private var failHistory = false
    @Volatile private var expired = false
    private val held = CountDownLatch(1)
    private val release = CountDownLatch(1)
    private val heldHistory = CountDownLatch(1)
    private val releaseHistory = CountDownLatch(1)
    private val paths = CopyOnWriteArrayList<String>()

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val path = request.path!!
                paths.add(path)
                if (expired) return MockResponse().setResponseCode(401).setBody("{\"message\":\"Expired\"}")
                val body = when {
                    path == "/v1/home" -> wireJson.encodeToString(HomePage(master, day = today().toString()))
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
                    else -> error("Unexpected request $path")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
        val endpoint = server.url("/v1").toString()
        val sessions = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        app = AppViewModel(ApplicationProvider.getApplicationContext<Application>(), sessions, endpoint)
        store.put("app", app)
        until { session.workspace != null && !session.refreshing }
    }
    @After fun teardown() { release.countDown(); releaseHistory.countDown(); store.clear(); server.shutdown() }
    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${session.error?.message}")
    }

    @Test fun refreshReloadsClientsAndTheSelectedDay() {
        router.tab = 2
        session.refresh()
        until { !session.refreshing && dependencies.clients.loaded }
        person = person.copy(name = "Updated")
        session.refresh()
        until { !session.refreshing && dependencies.clients.items.single().name == "Updated" }
        router.tab = 0
        val day = today().plusDays(5).toString()
        dependencies.schedule.ensureDay(day)
        until { dependencies.schedule.hasLoadedDay(day) }
        val visit = Event(newId(), "booking", start = startAt(java.time.LocalDate.parse(day), 600), end = startAt(java.time.LocalDate.parse(day), 660))
        visits = listOf(visit)
        session.refresh(day)
        until { !session.refreshing && dependencies.bookings.events.any { it.id == visit.id } }
        val past = visit.copy(id = newId(), start = startAt(today().minusDays(2), 600), end = startAt(today().minusDays(2), 660))
        visits = listOf(past)
        router.historyScreen = true
        session.refresh()
        until { !session.refreshing && dependencies.bookings.events.any { it.id == past.id } }
        Assert.assertTrue(paths.any { it.startsWith("/v1/history?") })
    }

    @Test fun delayedReadCannotUndoSuccessfulMutation() {
        dependencies.clients.load()
        until { dependencies.clients.loaded }
        holdClients = true
        val oldRead = dependencies.clients.load()!!
        until { held.count == 0L }
        session.mutate({ it.blockClient(person.id, true) })
        until { !session.busy && dependencies.clients.items.single().blocked }
        release.countDown()
        until { oldRead.isCompleted }
        Assert.assertTrue(dependencies.clients.items.single().blocked)
    }

    @Test fun historySpinnerClearsWhenSaveRefreshFailsDuringLoad() {
        val first = dependencies.history.load()!!
        until { first.isCompleted && !dependencies.history.loading }
        holdHistory = true
        val inFlight = dependencies.history.load()!!
        until { heldHistory.count == 0L }
        // The save's re-read of history takes over the load in flight, then fails.
        failHistory = true
        session.mutate({ it.blockClient(person.id, true) })
        until { !session.busy }
        failHistory = false
        releaseHistory.countDown()
        until { inFlight.isCompleted }
        Assert.assertFalse("A load dropped by a failed refresh keeps the spinner", dependencies.history.loading)
    }

    @Test fun delayedReadCannotRepopulateSignedOutState() {
        holdClients = true
        val oldRead = dependencies.clients.load()!!
        until { held.count == 0L }
        session.logout()
        until { !session.busy && !session.signedIn }
        release.countDown()
        until { oldRead.isCompleted }
        Assert.assertNull(session.workspace)
        Assert.assertFalse(dependencies.clients.loaded)
    }

    @Test fun unauthorizedReadStillClearsTheSession() {
        dependencies.clients.load()
        until { dependencies.clients.loaded }
        expired = true
        session.refresh()
        until { !session.refreshing && !session.signedIn }
        Assert.assertNull(session.workspace)
        Assert.assertFalse(dependencies.clients.loaded)
    }

    @Test fun savingRefreshesOnlyTheVisibleDay() {
        val days = (1L..8L).map { today().plusDays(it).toString() }
        for (day in days) { dependencies.schedule.ensureDay(day); until { dependencies.schedule.hasLoadedDay(day) } }
        paths.clear()
        session.mutate({ it.blockClient(person.id, true) })
        until { !session.busy }
        Assert.assertEquals(listOf("/v1/days/${days.last()}"), paths.filter { it.startsWith("/v1/days/") })
        Assert.assertFalse(dependencies.schedule.hasLoadedDay(days.first()))
    }
}
