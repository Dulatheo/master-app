package kz.masterapp.android.shared

import android.app.Application
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.serialization.encodeToString
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.support.FakeSessionHost
import kz.masterapp.core.*
import okhttp3.mockwebserver.*
import org.junit.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit

/**
 * `AuthSession` wired by `AppDependencies` over a mock server, with a fake host in place of `AppSessionHost`:
 * what the session tells its host, what it reads from the host's navigation, and that the stores are
 * attached and answer to the session.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AuthSessionTest {
    private val server = MockWebServer()
    private val master = Master("master", "+77000000001", true)
    private val calls = CopyOnWriteArrayList<String>()
    private val host = FakeSessionHost()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var dependencies: AppDependencies
    @Volatile private var expired = false

    private val session get() = dependencies.session

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path!!
                calls.add("${request.method} $path")
                if (expired) return MockResponse().setResponseCode(401).setBody("{\"message\":\"Expired\"}")
                val body = when {
                    path == "/v1/home" -> wireJson.encodeToString(HomePage(master, day = today().toString()))
                    path == "/v1/marked-days" -> "{\"days\":[]}"
                    path == "/v1/booking-requests" -> "{\"items\":[]}"
                    path == "/v1/clients" -> wireJson.encodeToString(ClientListPage())
                    path.startsWith("/v1/days/") -> wireJson.encodeToString(DayPage(path.substringAfterLast('/')))
                    path.endsWith("/block") || path == "/v1/auth/session" -> "{\"ok\":true}"
                    else -> error("Unexpected request $path")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
        val endpoint = server.url("/v1").toString()
        val storage = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        dependencies = AppDependencies(ApplicationProvider.getApplicationContext<Application>(), storage, endpoint, scope, host)
    }

    @After fun teardown() { scope.cancel(); server.shutdown() }

    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30))
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${session.error?.message}; calls=$calls")
    }

    private fun refreshAndWait() {
        session.refresh()
        until { !session.refreshing && session.workspace != null }
    }

    @Test fun theSessionRestoresFromTheStorage() {
        Assert.assertTrue(session.signedIn)
        Assert.assertNotNull(session.api)
        Assert.assertNull(session.workspace)
        Assert.assertEquals(0, calls.size)
    }

    @Test fun startRefreshesASignedInSessionAndMarksTheIntroSeen() {
        Assert.assertFalse(dependencies.registration.introSeen)
        dependencies.start()
        until { session.workspace != null && !session.refreshing }
        Assert.assertTrue(dependencies.registration.introSeen)
        Assert.assertEquals("GET /v1/home", calls.first())
    }

    @Test fun theHostIsToldAboutEveryHomeAnswerWithTheWorkspaceItReplaced() {
        refreshAndWait()
        Assert.assertEquals(1, host.loaded.size)
        Assert.assertEquals(master.id, host.loaded[0].first.master.id)
        Assert.assertNull(host.loaded[0].second)
        refreshAndWait()
        until { host.loaded.size == 2 }
        Assert.assertEquals(master.id, host.loaded[1].second?.master?.id)
        Assert.assertEquals(master.id, session.workspace?.master?.id)
    }

    @Test fun theProfileLambdaReadsTheWorkspace() {
        Assert.assertNull(dependencies.profile())
        refreshAndWait()
        Assert.assertEquals(master.profile, dependencies.profile())
    }

    @Test fun aRefreshReadsTheHostsNavigation() {
        host.tab = 2
        refreshAndWait()
        until { calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals(listOf("GET /v1/home", "GET /v1/marked-days", "GET /v1/clients", "GET /v1/booking-requests"), calls.toList())
    }

    @Test fun aSaveReloadReadsADayMarkedForRefresh() {
        refreshAndWait()
        until { calls.contains("GET /v1/booking-requests") }
        calls.clear()
        val day = today().plusDays(3).toString()
        dependencies.schedule.markForRefresh(day)
        session.mutate({ it.blockClient("c", true) })
        until { !session.busy }
        Assert.assertEquals(
            listOf("PUT /v1/clients/c/block", "GET /v1/home", "GET /v1/marked-days", "GET /v1/days/$day", "GET /v1/booking-requests"),
            calls.toList(),
        )
    }

    @Test fun anExpiredSessionEndsOnceWithoutLoggingOut() {
        refreshAndWait()
        expired = true
        // A store reports to the session it was built with, so its 401 signs the master out.
        dependencies.clients.load()
        until { !session.signedIn }
        Assert.assertEquals(listOf(false), host.ended)
        Assert.assertNull(session.workspace)
    }

    @Test fun aLogoutEndsTheSessionOnceAsALogout() {
        refreshAndWait()
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertEquals(listOf(true), host.ended)
        Assert.assertNull(session.workspace)
        Assert.assertNull(session.api?.session)
    }

    @Test fun endingAfterAnAccountDeletionEndsLocallyAsALogoutWithoutCallingTheServer() {
        refreshAndWait()
        until { calls.contains("GET /v1/booking-requests") }
        calls.clear()
        session.endAfterAccountDeletion()
        Assert.assertFalse(session.signedIn)
        Assert.assertNull(session.workspace)
        Assert.assertEquals(listOf(true), host.ended)
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun theStoresReadThroughTheSessionsApi() {
        refreshAndWait()
        val job = dependencies.clients.load()!!
        until { job.isCompleted }
        Assert.assertTrue(dependencies.clients.loaded)
        Assert.assertTrue(calls.contains("GET /v1/clients"))
    }
}
