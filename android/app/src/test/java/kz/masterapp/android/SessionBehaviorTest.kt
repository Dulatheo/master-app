package kz.masterapp.android

import android.app.Application
import android.content.Context
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.serialization.encodeToString
import kz.masterapp.core.*
import okhttp3.mockwebserver.*
import org.junit.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Pins the session through the real `AppViewModel`, a mock server and the real stores: sign-in, startup,
 * refresh and its retry, sign-out, and what a 401 keeps that a sign-out clears.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SessionBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private val profileStore get() = dependencies.profileStore
    private val master = Master("master", "+77000000001", true)
    /** "METHOD /path" in arrival order. */
    private val calls = CopyOnWriteArrayList<String>()
    private val bodies = ConcurrentHashMap<String, String>()
    @Volatile private var holdHome = false
    @Volatile private var homeStatus: Int? = null
    @Volatile private var homeDisconnects = false
    @Volatile private var rejectCode = false
    @Volatile private var logoutStatus = 200
    @Volatile private var expired = false
    private val homeHeld = CountDownLatch(1)
    private val releaseHome = CountDownLatch(1)
    private val prefs get() = ApplicationProvider.getApplicationContext<Application>().getSharedPreferences("preferences", Context.MODE_PRIVATE)
    private val marksKey = "markedDays:${master.id}"

    @Before fun setup() {
        prefs.edit().clear().commit()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val key = "${request.method} ${request.requestUrl!!.encodedPath}"
                calls.add(key)
                bodies[key] = request.body.readUtf8()
                if (expired) return MockResponse().setResponseCode(401).setBody("{\"message\":\"Expired\"}")
                val body = when (key) {
                    "GET /v1/home" -> {
                        // The connection drops while the body is read, which the client reports as backend.connection.
                        if (homeDisconnects) return MockResponse().setBody("{\"truncated\":true}").setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY)
                        homeStatus?.let { return MockResponse().setResponseCode(it).setBody("{\"message\":\"Failed\"}") }
                        if (holdHome) { holdHome = false; homeHeld.countDown(); check(releaseHome.await(10, TimeUnit.SECONDS)) }
                        wireJson.encodeToString(HomePage(master, day = today().toString()))
                    }
                    "GET /v1/marked-days" -> "{\"days\":[\"2031-01-02\"]}"
                    "GET /v1/booking-requests" -> wireJson.encodeToString(BookingRequestPage(listOf(waiting)))
                    "POST /v1/auth/request-code" -> wireJson.encodeToString(Challenge("challenge", "2099-01-01T00:00:00Z", 60))
                    "POST /v1/auth/verify" -> {
                        if (rejectCode) return MockResponse().setResponseCode(400).setBody("{\"message\":\"Bad code\"}")
                        wireJson.encodeToString(AuthResponse("token", "2099-01-01T00:00:00Z", master))
                    }
                    "DELETE /v1/auth/session" -> {
                        if (logoutStatus != 200) return MockResponse().setResponseCode(logoutStatus).setBody("{\"message\":\"Failed\"}")
                        "{\"ok\":true}"
                    }
                    else -> error("Unexpected request $key")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
    }

    @After fun teardown() { releaseHome.countDown(); store.clear(); server.shutdown() }

    private val waiting = Event("waiting", "booking", clientName = "Client", start = startAt(today().plusDays(1), 600), end = startAt(today().plusDays(1), 660), status = "pending")

    private fun start(storage: SessionStore? = null, signedIn: Boolean = true) {
        val endpoint = server.url("/v1").toString()
        val sessions = storage ?: MemorySessionStore().apply { if (signedIn) write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        app = AppViewModel(ApplicationProvider.getApplicationContext<Application>(), sessions, endpoint)
        store.put("app", app)
    }

    private fun startAndWaitForHome() {
        start()
        // The refresh ends with the waiting list, which lands after the refresh is over.
        until { session.workspace != null && !session.refreshing && dependencies.bookingRequests.pending.isNotEmpty() }
        calls.clear()
    }

    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            // Moves the paused clock too, so the quiet retry's delay and the polling reads can fire.
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30))
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${session.error?.message}; calls=$calls")
    }

    /** Lets anything that would be sent get sent, to show that nothing is. */
    private fun settle() = repeat(15) { shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30)); Thread.sleep(10) }

    private fun homeCalls() = calls.count { it == "GET /v1/home" }

    private fun openScreens() {
        router.tab = 4; router.historyScreen = true; router.showBookingQr = true; router.bookingSettingsScreen = true
        router.selectedClient = "c"; router.groupsScreen = true; router.promotionsScreen = true; router.route = "client"
        profileStore.pendingAddressChange = Profile() to AddressPreview("token", emptyList())
    }

    private fun signIn() {
        session.requestCode("+77000000001")
        until { !session.busy && session.challenge != null }
        calls.clear()
    }

    // Sign-in

    @Test fun anInvalidPhoneSendsNothing() {
        start(signedIn = false)
        session.requestCode("12")
        Assert.assertEquals("addClient.phoneRequired", session.error?.key)
        Assert.assertFalse(session.busy)
        settle()
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun aValidPhoneSendsTheNormalizedNumberAndKeepsTheChallenge() {
        start(signedIn = false)
        session.requestCode("8 (701) 555-12-34")
        until { !session.busy && session.challenge != null }
        Assert.assertEquals("+77015551234", wireJson.decodeFromString<RequestCode>(bodies["POST /v1/auth/request-code"]!!).phone)
        Assert.assertEquals("+77015551234", session.phone)
        Assert.assertEquals("challenge", session.challenge?.challengeId)
        Assert.assertTrue(session.retryAt.isAfter(Instant.now().plusSeconds(30)))
        session.resetChallenge()
        Assert.assertNull(session.challenge)
    }

    @Test fun verifyWithoutAChallengeAsksForANewCode() {
        start(signedIn = false)
        session.verify("1234")
        until { !session.busy }
        Assert.assertEquals("backend.requestCodeAgain", session.error?.key)
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun aRejectedCodeKeepsTheChallengeAndStaysSignedOut() {
        start(signedIn = false)
        signIn()
        rejectCode = true
        session.verify("0000")
        until { !session.busy }
        Assert.assertFalse(session.signedIn)
        Assert.assertNotNull(session.error)
        Assert.assertNotNull(session.challenge)
        Assert.assertEquals(listOf("POST /v1/auth/verify"), calls)
    }

    @Test fun aGoodCodeSignsInAndReloadsWhileBusy() {
        start(signedIn = false)
        signIn()
        session.verify("1234")
        Assert.assertTrue(session.busy)
        until { !session.busy }
        Assert.assertTrue(session.signedIn)
        Assert.assertNull(session.challenge)
        Assert.assertEquals(master.id, session.workspace?.master?.id)
        Assert.assertEquals(listOf("POST /v1/auth/verify", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
    }

    // Startup

    @Test fun aSessionStoreThatThrowsSignsOutWithTheKeychainError() {
        start(storage = object : SessionStore {
            override fun read(server: String): Session? = throw ApiFailure(key = "backend.keychain")
            override fun write(server: String, session: Session?) {}
        })
        Assert.assertEquals("backend.keychain", session.error?.key)
        Assert.assertNull(session.api)
        Assert.assertFalse(session.signedIn)
        settle()
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun withoutAStoredSessionNothingIsSent() {
        start(signedIn = false)
        Assert.assertFalse(session.signedIn)
        Assert.assertNull(session.error)
        settle()
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun aStoredSessionRefreshesHomeThenTheMarksThenTheRequests() {
        start()
        Assert.assertTrue(session.signedIn)
        Assert.assertTrue(dependencies.registration.introSeen)
        // The waiting list is launched at the end of the refresh, so it can arrive after the refresh is over.
        until { session.workspace != null && !session.refreshing && calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals(listOf("GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
        Assert.assertEquals(setOf("2031-01-02"), dependencies.schedule.markedDays)
    }

    // Refresh

    @Test fun aSecondRefreshWhileOneRunsSendsNoSecondHome() {
        holdHome = true
        start()
        Assert.assertTrue(homeHeld.await(10, TimeUnit.SECONDS))
        session.refresh()
        session.refresh()
        releaseHome.countDown()
        until { session.workspace != null && !session.refreshing }
        Assert.assertEquals(1, homeCalls())
    }

    @Test fun aConnectionErrorIsRetriedOnceQuietlyThenShown() {
        homeDisconnects = true
        start()
        until { homeCalls() >= 1 }
        Assert.assertNull(session.error)
        until { session.error != null && !session.refreshing }
        Assert.assertEquals("backend.connection", session.error?.key)
        Assert.assertTrue(homeCalls() >= 2)
        Assert.assertNull(session.workspace)
    }

    @Test fun aConnectionErrorThatClearsOnTheRetryShowsNoError() {
        homeDisconnects = true
        start()
        until { homeCalls() >= 1 }
        homeDisconnects = false
        until { session.workspace != null && !session.refreshing }
        Assert.assertNull(session.error)
    }

    @Test fun aServerErrorIsNotRetried() {
        homeStatus = 500
        start()
        until { session.error != null && !session.refreshing }
        settle()
        Assert.assertEquals(500, session.error?.status)
        Assert.assertEquals(1, homeCalls())
        Assert.assertTrue(session.signedIn)
    }

    // Sign-out

    @Test fun logoutClearsTheScreensTheDataAndTheCachedMarks() {
        startAndWaitForHome()
        Assert.assertTrue(prefs.contains(marksKey))
        openScreens()
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertEquals("DELETE /v1/auth/session", calls.first())
        Assert.assertNull(session.workspace)
        Assert.assertEquals("main", router.route)
        Assert.assertEquals(0, router.tab)
        Assert.assertNull(router.selectedClient)
        Assert.assertEquals(Profile(), profileStore.draft)
        Assert.assertFalse(router.historyScreen)
        Assert.assertFalse(router.showBookingQr)
        Assert.assertFalse(router.bookingSettingsScreen)
        Assert.assertFalse(router.groupsScreen)
        Assert.assertFalse(router.promotionsScreen)
        Assert.assertNull(profileStore.pendingAddressChange)
        Assert.assertTrue(dependencies.bookingRequests.pending.isEmpty())
        Assert.assertFalse(prefs.contains(marksKey))
    }

    @Test fun aFailedLogoutShowsTheErrorAndStaysSignedIn() {
        startAndWaitForHome()
        openScreens()
        logoutStatus = 500
        session.logout()
        until { !session.busy }
        Assert.assertEquals(500, session.error?.status)
        Assert.assertTrue(session.signedIn)
        Assert.assertNotNull(session.workspace)
        Assert.assertTrue(router.showBookingQr)
        Assert.assertEquals(4, router.tab)
        Assert.assertTrue(prefs.contains(marksKey))
    }

    // 401

    private fun assertExpiredSessionKeepsTheOpenScreenState() {
        Assert.assertFalse(session.signedIn)
        Assert.assertNull(session.workspace)
        Assert.assertEquals("main", router.route)
        Assert.assertEquals(Profile(), profileStore.draft)
        Assert.assertFalse(router.groupsScreen)
        Assert.assertFalse(router.promotionsScreen)
        Assert.assertNull(profileStore.pendingAddressChange)
        // What a successful sign-out clears stays after a 401.
        Assert.assertEquals(4, router.tab)
        Assert.assertTrue(router.historyScreen)
        Assert.assertTrue(router.showBookingQr)
        Assert.assertTrue(router.bookingSettingsScreen)
        Assert.assertEquals("c", router.selectedClient)
        Assert.assertEquals(listOf(waiting), dependencies.bookingRequests.pending)
        Assert.assertTrue(prefs.contains(marksKey))
    }

    @Test fun expiredSessionKeepsTheOpenScreenState() {
        startAndWaitForHome()
        Assert.assertEquals(listOf(waiting), dependencies.bookingRequests.pending)
        openScreens()
        expired = true
        session.refresh()
        until { !session.refreshing && !session.signedIn }
        assertExpiredSessionKeepsTheOpenScreenState()
    }

    @Test fun anExpiredSessionReachedThroughLogoutGoesTheSameWay() {
        startAndWaitForHome()
        openScreens()
        logoutStatus = 401
        session.logout()
        until { !session.busy && !session.signedIn }
        assertExpiredSessionKeepsTheOpenScreenState()
    }

    // Errors and banners

    @Test fun aFailureThatIsNotAnApiFailureBecomesTheGenericError() {
        startAndWaitForHome()
        session.fail(IllegalStateException("boom"))
        Assert.assertEquals("backend.requestFailed", session.error?.key)
        Assert.assertTrue(session.signedIn)
    }

    @Test fun eachBannerGetsANewIdAndKeepsItsArguments() {
        startAndWaitForHome()
        session.showBanner("banner.first", args = listOf<Any>("a", 2))
        val first = session.banner!!
        session.showBanner("banner.second")
        val second = session.banner!!
        Assert.assertEquals("banner.first", first.key)
        Assert.assertEquals(listOf<Any>("a", 2), first.args)
        Assert.assertEquals("banner.second", second.key)
        Assert.assertNotEquals(first.id, second.id)
    }
}
