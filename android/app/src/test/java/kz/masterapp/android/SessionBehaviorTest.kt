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
 * Pins the session through the real `AppState`, a mock server and the real stores: sign-in, startup,
 * refresh and its retry, sign-out, and what a 401 keeps that a sign-out clears.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SessionBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var state: AppState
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
        state = AppState(ApplicationProvider.getApplicationContext<Application>(), sessions, endpoint)
        store.put("state", state)
    }

    private fun startAndWaitForHome() {
        start()
        // The refresh ends with the waiting list, which lands after the refresh is over.
        until { state.workspace != null && !state.refreshing && state.bookingRequests.pending.isNotEmpty() }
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
        Assert.fail("Timed out; error=${state.error?.message}; calls=$calls")
    }

    /** Lets anything that would be sent get sent, to show that nothing is. */
    private fun settle() = repeat(15) { shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30)); Thread.sleep(10) }

    private fun homeCalls() = calls.count { it == "GET /v1/home" }

    private fun openScreens() {
        state.tab = 4; state.historyScreen = true; state.showBookingQr = true; state.bookingSettingsScreen = true
        state.selectedClient = "c"; state.groupsScreen = true; state.promotionsScreen = true; state.route = "client"
        state.pendingAddressChange = Profile() to AddressPreview("token", emptyList())
    }

    private fun signIn() {
        state.requestCode("+77000000001")
        until { !state.busy && state.challenge != null }
        calls.clear()
    }

    // Sign-in

    @Test fun anInvalidPhoneSendsNothing() {
        start(signedIn = false)
        state.requestCode("12")
        Assert.assertEquals("addClient.phoneRequired", state.error?.key)
        Assert.assertFalse(state.busy)
        settle()
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun aValidPhoneSendsTheNormalizedNumberAndKeepsTheChallenge() {
        start(signedIn = false)
        state.requestCode("8 (701) 555-12-34")
        until { !state.busy && state.challenge != null }
        Assert.assertEquals("+77015551234", wireJson.decodeFromString<RequestCode>(bodies["POST /v1/auth/request-code"]!!).phone)
        Assert.assertEquals("+77015551234", state.phone)
        Assert.assertEquals("challenge", state.challenge?.challengeId)
        Assert.assertTrue(state.retryAt.isAfter(Instant.now().plusSeconds(30)))
        state.resetChallenge()
        Assert.assertNull(state.challenge)
    }

    @Test fun verifyWithoutAChallengeAsksForANewCode() {
        start(signedIn = false)
        state.verify("1234")
        until { !state.busy }
        Assert.assertEquals("backend.requestCodeAgain", state.error?.key)
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun aRejectedCodeKeepsTheChallengeAndStaysSignedOut() {
        start(signedIn = false)
        signIn()
        rejectCode = true
        state.verify("0000")
        until { !state.busy }
        Assert.assertFalse(state.signedIn)
        Assert.assertNotNull(state.error)
        Assert.assertNotNull(state.challenge)
        Assert.assertEquals(listOf("POST /v1/auth/verify"), calls)
    }

    @Test fun aGoodCodeSignsInAndReloadsWhileBusy() {
        start(signedIn = false)
        signIn()
        state.verify("1234")
        Assert.assertTrue(state.busy)
        until { !state.busy }
        Assert.assertTrue(state.signedIn)
        Assert.assertNull(state.challenge)
        Assert.assertEquals(master.id, state.workspace?.master?.id)
        Assert.assertEquals(listOf("POST /v1/auth/verify", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
    }

    // Startup

    @Test fun aSessionStoreThatThrowsSignsOutWithTheKeychainError() {
        start(storage = object : SessionStore {
            override fun read(server: String): Session? = throw ApiFailure(key = "backend.keychain")
            override fun write(server: String, session: Session?) {}
        })
        Assert.assertEquals("backend.keychain", state.error?.key)
        Assert.assertNull(state.api)
        Assert.assertFalse(state.signedIn)
        settle()
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun withoutAStoredSessionNothingIsSent() {
        start(signedIn = false)
        Assert.assertFalse(state.signedIn)
        Assert.assertNull(state.error)
        settle()
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun aStoredSessionRefreshesHomeThenTheMarksThenTheRequests() {
        start()
        Assert.assertTrue(state.signedIn)
        Assert.assertTrue(state.introSeen)
        // The waiting list is launched at the end of the refresh, so it can arrive after the refresh is over.
        until { state.workspace != null && !state.refreshing && calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals(listOf("GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
        Assert.assertEquals(setOf("2031-01-02"), state.schedule.markedDays)
    }

    // Refresh

    @Test fun aSecondRefreshWhileOneRunsSendsNoSecondHome() {
        holdHome = true
        start()
        Assert.assertTrue(homeHeld.await(10, TimeUnit.SECONDS))
        state.refresh()
        state.refresh()
        releaseHome.countDown()
        until { state.workspace != null && !state.refreshing }
        Assert.assertEquals(1, homeCalls())
    }

    @Test fun aConnectionErrorIsRetriedOnceQuietlyThenShown() {
        homeDisconnects = true
        start()
        until { homeCalls() >= 1 }
        Assert.assertNull(state.error)
        until { state.error != null && !state.refreshing }
        Assert.assertEquals("backend.connection", state.error?.key)
        Assert.assertTrue(homeCalls() >= 2)
        Assert.assertNull(state.workspace)
    }

    @Test fun aConnectionErrorThatClearsOnTheRetryShowsNoError() {
        homeDisconnects = true
        start()
        until { homeCalls() >= 1 }
        homeDisconnects = false
        until { state.workspace != null && !state.refreshing }
        Assert.assertNull(state.error)
    }

    @Test fun aServerErrorIsNotRetried() {
        homeStatus = 500
        start()
        until { state.error != null && !state.refreshing }
        settle()
        Assert.assertEquals(500, state.error?.status)
        Assert.assertEquals(1, homeCalls())
        Assert.assertTrue(state.signedIn)
    }

    // Sign-out

    @Test fun logoutClearsTheScreensTheDataAndTheCachedMarks() {
        startAndWaitForHome()
        Assert.assertTrue(prefs.contains(marksKey))
        openScreens()
        state.logout()
        until { !state.busy && !state.signedIn }
        Assert.assertEquals("DELETE /v1/auth/session", calls.first())
        Assert.assertNull(state.workspace)
        Assert.assertEquals("main", state.route)
        Assert.assertEquals(0, state.tab)
        Assert.assertNull(state.selectedClient)
        Assert.assertEquals(Profile(), state.editProfile)
        Assert.assertFalse(state.historyScreen)
        Assert.assertFalse(state.showBookingQr)
        Assert.assertFalse(state.bookingSettingsScreen)
        Assert.assertFalse(state.groupsScreen)
        Assert.assertFalse(state.promotionsScreen)
        Assert.assertNull(state.pendingAddressChange)
        Assert.assertTrue(state.bookingRequests.pending.isEmpty())
        Assert.assertFalse(prefs.contains(marksKey))
    }

    @Test fun aFailedLogoutShowsTheErrorAndStaysSignedIn() {
        startAndWaitForHome()
        openScreens()
        logoutStatus = 500
        state.logout()
        until { !state.busy }
        Assert.assertEquals(500, state.error?.status)
        Assert.assertTrue(state.signedIn)
        Assert.assertNotNull(state.workspace)
        Assert.assertTrue(state.showBookingQr)
        Assert.assertEquals(4, state.tab)
        Assert.assertTrue(prefs.contains(marksKey))
    }

    // 401

    private fun assertExpiredSessionKeepsTheOpenScreenState() {
        Assert.assertFalse(state.signedIn)
        Assert.assertNull(state.workspace)
        Assert.assertEquals("main", state.route)
        Assert.assertEquals(Profile(), state.editProfile)
        Assert.assertFalse(state.groupsScreen)
        Assert.assertFalse(state.promotionsScreen)
        Assert.assertNull(state.pendingAddressChange)
        // What a successful sign-out clears stays after a 401.
        Assert.assertEquals(4, state.tab)
        Assert.assertTrue(state.historyScreen)
        Assert.assertTrue(state.showBookingQr)
        Assert.assertTrue(state.bookingSettingsScreen)
        Assert.assertEquals("c", state.selectedClient)
        Assert.assertEquals(listOf(waiting), state.bookingRequests.pending)
        Assert.assertTrue(prefs.contains(marksKey))
    }

    @Test fun expiredSessionKeepsTheOpenScreenState() {
        startAndWaitForHome()
        Assert.assertEquals(listOf(waiting), state.bookingRequests.pending)
        openScreens()
        expired = true
        state.refresh()
        until { !state.refreshing && !state.signedIn }
        assertExpiredSessionKeepsTheOpenScreenState()
    }

    @Test fun anExpiredSessionReachedThroughLogoutGoesTheSameWay() {
        startAndWaitForHome()
        openScreens()
        logoutStatus = 401
        state.logout()
        until { !state.busy && !state.signedIn }
        assertExpiredSessionKeepsTheOpenScreenState()
    }

    // Errors and banners

    @Test fun aFailureThatIsNotAnApiFailureBecomesTheGenericError() {
        startAndWaitForHome()
        state.fail(IllegalStateException("boom"))
        Assert.assertEquals("backend.requestFailed", state.error?.key)
        Assert.assertTrue(state.signedIn)
    }

    @Test fun eachBannerGetsANewIdAndKeepsItsArguments() {
        startAndWaitForHome()
        state.showBanner("banner.first", args = listOf<Any>("a", 2))
        val first = state.banner!!
        state.showBanner("banner.second")
        val second = state.banner!!
        Assert.assertEquals("banner.first", first.key)
        Assert.assertEquals(listOf<Any>("a", 2), first.args)
        Assert.assertEquals("banner.second", second.key)
        Assert.assertNotEquals(first.id, second.id)
    }
}
