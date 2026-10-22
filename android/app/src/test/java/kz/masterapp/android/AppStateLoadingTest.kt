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
    @Volatile private var expired = false
    private val held = CountDownLatch(1)
    private val release = CountDownLatch(1)
    private val paths = CopyOnWriteArrayList<String>()

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path!!
                paths.add(path)
                if (expired) return MockResponse().setResponseCode(401).setBody("{\"message\":\"Expired\"}")
                val body = when {
                    path == "/v1/home" -> wireJson.encodeToString(HomePage(master, day = today().toString()))
                    path == "/v1/marked-days" -> "{\"days\":[]}"
                    path == "/v1/booking-requests" -> "{\"items\":[]}"
                    request.requestUrl?.encodedPath == "/v1/history" -> wireJson.encodeToString(HistoryPage(visits)) // Paged: ?period=…&limit=…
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
        val session = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        state = AppState(ApplicationProvider.getApplicationContext<Application>(), session, endpoint)
        store.put("state", state)
        until { state.workspace != null && !state.refreshing }
    }
    @After fun teardown() { release.countDown(); store.clear(); server.shutdown() }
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
        until { !state.refreshing && state.clientsLoaded }
        person = person.copy(name = "Updated")
        state.refresh()
        until { !state.refreshing && state.workspace!!.clients.single().name == "Updated" }
        state.tab = 0
        val day = today().plusDays(5).toString()
        state.ensureDay(day)
        until { state.hasLoadedDay(day) }
        val visit = Event(newId(), "booking", start = startAt(java.time.LocalDate.parse(day), 600), end = startAt(java.time.LocalDate.parse(day), 660))
        visits = listOf(visit)
        state.refresh(day)
        until { !state.refreshing && state.workspace!!.events.any { it.id == visit.id } }
        val past = visit.copy(id = newId(), start = startAt(today().minusDays(2), 600), end = startAt(today().minusDays(2), 660))
        visits = listOf(past)
        state.history = true
        state.refresh()
        until { !state.refreshing && state.workspace!!.events.any { it.id == past.id } }
        Assert.assertTrue(paths.any { it.startsWith("/v1/history?") })
    }

    @Test fun delayedReadCannotUndoSuccessfulMutation() {
        state.loadClients()
        until { state.clientsLoaded }
        holdClients = true
        val oldRead = state.loadClients()!!
        until { held.count == 0L }
        state.mutate({ it.blockClient(person.id, true) })
        until { !state.busy && state.workspace!!.clients.single().blocked }
        release.countDown()
        until { oldRead.isCompleted }
        Assert.assertTrue(state.workspace!!.clients.single().blocked)
    }

    @Test fun delayedReadCannotRepopulateSignedOutState() {
        holdClients = true
        val oldRead = state.loadClients()!!
        until { held.count == 0L }
        state.logout()
        until { !state.busy && !state.signedIn }
        release.countDown()
        until { oldRead.isCompleted }
        Assert.assertNull(state.workspace)
        Assert.assertFalse(state.clientsLoaded)
    }

    @Test fun unauthorizedReadStillClearsTheSession() {
        state.loadClients()
        until { state.clientsLoaded }
        expired = true
        state.refresh()
        until { !state.refreshing && !state.signedIn }
        Assert.assertNull(state.workspace)
        Assert.assertFalse(state.clientsLoaded)
    }

    @Test fun savingRefreshesOnlyTheVisibleDay() {
        val days = (1L..8L).map { today().plusDays(it).toString() }
        for (day in days) { state.ensureDay(day); until { state.hasLoadedDay(day) } }
        paths.clear()
        state.mutate({ it.blockClient(person.id, true) })
        until { !state.busy }
        Assert.assertEquals(listOf("/v1/days/${days.last()}"), paths.filter { it.startsWith("/v1/days/") })
        Assert.assertFalse(state.hasLoadedDay(days.first()))
    }
}
