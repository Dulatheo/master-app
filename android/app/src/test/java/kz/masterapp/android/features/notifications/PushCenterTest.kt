package kz.masterapp.android.features.notifications

import android.app.Application
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.serialization.encodeToString
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.push.pushText
import kz.masterapp.android.support.FakeSessionHost
import kz.masterapp.android.support.requestEvent
import kz.masterapp.core.*
import okhttp3.mockwebserver.*
import org.junit.*
import org.junit.Assert.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.time.Instant
import java.time.ZoneId
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit

/**
 * `PushCenter` over a mock server and a fake phone: the requests a ready session makes, the token following
 * the permission, what a tap opens (reading a visit only when it is not loaded), the toggles, and the banner's
 * one-month snooze kept on the phone. iOS pins the same rules in `PushCenterTests.swift`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PushCenterTest {
    private class FakePlatform : PushPlatform {
        var enabled = true
        var cleared = 0
        override fun notificationsEnabled() = enabled
        override val asksPermission = false
        override suspend fun token(): String? = "fcm-token"
        override fun clearShown() { cleared++ }
        override fun deviceInfo() = DeviceInfo("Pixel 8", "Android 15", "0.1.0 (1)")
    }

    private val server = MockWebServer()
    private val master = Master("master", "+77000000001", true)
    private val calls = CopyOnWriteArrayList<String>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val platform = FakePlatform()
    private val missing = "11111111-1111-4111-8111-111111111111"
    private val notification = "22222222-2222-4222-8222-222222222222"
    private lateinit var dependencies: AppDependencies
    @Volatile private var deviceFailures = 0
    @Volatile private var registerFailures = 0
    @Volatile private var bookingDelayMs = 0L
    private val push get() = dependencies.push

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path!!
                calls.add("${request.method} $path " + request.body.readUtf8())
                if (path == "/v1/auth/session/device" && deviceFailures > 0) { deviceFailures--; return MockResponse().setResponseCode(500) }
                if (path == "/v1/push-devices/current" && request.method == "PUT" && registerFailures > 0) { registerFailures--; return MockResponse().setResponseCode(500) }
                if (path == "/v1/bookings/$missing" && bookingDelayMs > 0) return MockResponse().setBody(wireJson.encodeToString(requestEvent(missing, status = "cancelled")))
                    .setBodyDelay(bookingDelayMs, TimeUnit.MILLISECONDS)
                val body = when {
                    path == "/v1/home" -> wireJson.encodeToString(HomePage(master, day = today().toString()))
                    path == "/v1/marked-days" -> "{\"days\":[]}"
                    path == "/v1/booking-requests" -> "{\"items\":[]}"
                    path == "/v1/push-settings" && request.method == "GET" -> "{\"bookingRequests\":false,\"cancellations\":true}"
                    path == "/v1/push-settings" -> request.body.let { "{\"bookingRequests\":true,\"cancellations\":false}" }
                    path == "/v1/notifications/$notification/read?confirmations=1" -> "{\"unreadCount\":3}"
                    path == "/v1/bookings/$missing" -> wireJson.encodeToString(requestEvent(missing, status = "cancelled"))
                    path.startsWith("/v1/days/") -> wireJson.encodeToString(DayPage(path.substringAfterLast('/')))
                    path == "/v1/push-devices/current" || path == "/v1/auth/session/device" || path == "/v1/auth/session" -> "{\"ok\":true}"
                    else -> error("Unexpected request $path")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
        val endpoint = server.url("/v1").toString()
        val storage = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        val app = ApplicationProvider.getApplicationContext<Application>()
        app.getSharedPreferences("preferences", 0).edit().clear().commit()
        dependencies = AppDependencies(app, storage, endpoint, scope, FakeSessionHost(), platform)
        dependencies.session.refresh()
        until { dependencies.session.workspace != null && !dependencies.session.refreshing }
        calls.clear()
    }

    @After fun teardown() { scope.cancel(); server.shutdown() }

    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30))
            if (check()) return
            Thread.sleep(10)
        }
        fail("Timed out; calls=$calls")
    }

    private fun idle() { repeat(5) { shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30)); Thread.sleep(20) } }

    @Test fun aReadySessionReportsThePhoneReadsTheTogglesAndRegistersTheToken() {
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        assertTrue(calls.any { it.startsWith("PUT /v1/auth/session/device") && it.contains("\"deviceModel\":\"Pixel 8\"") })
        assertTrue(calls.any { it.contains("\"platform\":\"android\"") && it.contains("\"token\":\"fcm-token\"") })
        assertEquals(PushSettings(bookingRequests = false, cancellations = true), push.settings)
        assertFalse(push.permissionOff)

        // The next return to the app reports nothing again; only the token is sent.
        calls.clear()
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        assertFalse(calls.any { it.contains("auth/session/device") || it.contains("push-settings") })
    }

    @Test fun aRevokedPermissionRemovesTheDeviceOnceAndShowsTheBanner() {
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        platform.enabled = false
        calls.clear()
        push.sessionReady()
        until { calls.any { it.startsWith("DELETE /v1/push-devices/current") } && !push.refreshing }
        assertTrue(push.permissionOff && push.showsBanner())
        calls.clear()
        push.sessionReady()
        idle()
        assertFalse("Removed once", calls.any { it.contains("push-devices") })
    }

    @Test fun theBannerHidesForAMonthAndTheSnoozeStaysOnThePhone() {
        platform.enabled = false
        push.sessionReady()
        until { push.permissionOff }
        val now = Instant.parse("2026-11-12T10:00:00Z")
        push.dismissBanner(now)
        val month = now.atZone(ZoneId.systemDefault()).plusMonths(1).toInstant()
        assertFalse(push.showsBanner(now.plusSeconds(86_400 * 20L)))
        assertTrue(push.showsBanner(month))
        // A new app process reads the same date.
        val again = PushCenter(dependencies.session, null, dependencies.router, dependencies.bookings, dependencies.history,
            ApplicationProvider.getApplicationContext<Application>().getSharedPreferences("preferences", 0), platform)
        assertEquals(month, again.bannerHiddenUntil)
    }

    @Test fun aCancellationTapMarksItReadAndReadsOnlyAVisitThatIsNotLoaded() {
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        calls.clear()
        push.didTap(PushTap.of("booking_cancelled", notification, missing)!!)
        until { push.openedVisit != null }
        assertEquals(missing, push.openedVisit?.id)
        assertTrue(calls.any { it.startsWith("PUT /v1/notifications/$notification/read") })
        assertTrue(calls.any { it.startsWith("GET /v1/bookings/$missing") })

        // Now it is in the list: a second tap reads nothing.
        push.openedVisit = null
        calls.clear()
        push.didTap(PushTap.of("request_cancelled", null, missing)!!)
        until { push.openedVisit != null }
        assertFalse(calls.any { it.contains("/bookings/") })
    }

    @Test fun aNewBookingTapOpensHome() {
        dependencies.router.selectTab(3)
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        push.didTap(PushTap.of("booking_request", notification, missing)!!)
        until { dependencies.router.tab == 0 }
        assertNull(push.openedVisit)
    }

    @Test fun aTapBeforeTheTabsAreUpWaitsForThem() {
        push.didTap(PushTap.of("booking_cancelled", null, missing)!!)
        idle()
        assertNull(push.openedVisit)
        push.sessionReady()
        until { push.openedVisit != null }
    }

    @Test fun savedTogglesTakeTheServersAnswer() {
        var saved = false
        push.saveSettings(PushSettings(bookingRequests = true, cancellations = false)) { saved = true }
        until { saved }
        assertTrue(calls.any { it.startsWith("PUT /v1/push-settings") && it.contains("\"cancellations\":false") })
        assertEquals(PushSettings(bookingRequests = true, cancellations = false), push.settings)
    }

    @Test fun signOutForgetsTheSessionButNotTheSnooze() {
        push.dismissBanner()
        val until = push.bannerHiddenUntil
        push.sessionDidEnd()
        assertEquals(until, push.bannerHiddenUntil)
        assertEquals(PushSettings(), push.settings)
        assertEquals(1, platform.cleared)
    }

    @Test fun aFailedDeviceReportIsSentAgainOnTheNextReturn() {
        deviceFailures = 1
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        calls.clear()
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/auth/session/device") } && !push.refreshing }
        calls.clear()
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        assertFalse("Reported once it succeeded", calls.any { it.contains("auth/session/device") })
    }

    @Test fun aRegistrationWhoseAnswerWasLostIsStillRemovedOnRevoke() {
        registerFailures = 1
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        platform.enabled = false
        push.sessionReady()
        until { calls.any { it.startsWith("DELETE /v1/push-devices/current") } && !push.refreshing }
    }

    @Test fun deviceRequestsNeverOverlap() {
        // Device requests wait at this gate until the test lets them answer.
        val gate = java.util.concurrent.Semaphore(0)
        val device = CopyOnWriteArrayList<String>()
        server.dispatcher.let { inner ->
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    if (request.path == "/v1/push-devices/current") {
                        device.add("${request.method} ${request.body.clone().readUtf8()}")
                        gate.acquire()
                    }
                    return inner.dispatch(request)
                }
            }
        }
        try {
            push.sessionReady()
            until { device.size == 1 }
            // The permission goes off and the master returns while the token is being stored: the removal waits
            // for it, then follows.
            platform.enabled = false
            push.sessionReady()
            idle()
            assertEquals(1, device.size)
            gate.release()
            until { device.size == 2 }
            assertTrue(device[1].startsWith("DELETE"))
            // The permission comes back while the removal runs: the token is stored again after it.
            platform.enabled = true
            push.sessionReady()
            idle()
            assertEquals(2, device.size)
            gate.release()
            until { device.size == 3 }
            assertTrue(device[2].startsWith("PUT") && device[2].contains("fcm-token"))
            gate.release()
            until { !push.refreshing }
            idle()
            assertEquals(3, device.size)
        } finally { gate.release(10) }
    }

    @Test fun aVisitThatAnswersAfterSignOutIsDropped() {
        push.sessionReady()
        until { calls.any { it.startsWith("PUT /v1/push-devices/current") } && !push.refreshing }
        bookingDelayMs = 700
        push.didTap(PushTap.of("booking_cancelled", null, missing)!!)
        until { calls.any { it.startsWith("GET /v1/bookings/$missing") } }
        dependencies.session.logout()
        until { !dependencies.session.signedIn }
        Thread.sleep(900)
        idle()
        assertNull(push.openedVisit)
        assertTrue(dependencies.bookings.events.none { it.id == missing })
    }

    @Test fun tapsAcceptOnlyKnownTypesAndUuidIds() {
        assertNull(PushTap.of("other", null, null))
        assertNull(PushTap.of(null, notification, missing))
        assertNull(PushTap.of("booking_cancelled", "../auth/session", "x")!!.eventId)
        assertTrue(PushTap.of("booking_cancelled", null, missing)!!.opensVisit)
        assertFalse(PushTap.of("booking_request", null, missing)!!.opensVisit)
    }

    @Test fun pushBodiesFillPositionalAndPlainPlaceholders() {
        assertEquals("Стрижка, Айгерим, 14.11 15:00", pushText("%1\$@, %2\$@, %3\$@", listOf("Стрижка", "Айгерим", "14.11 15:00")))
        assertEquals("Айгерим — Стрижка", pushText("%2\$@ — %1\$@", listOf("Стрижка", "Айгерим", "")))
        assertEquals("a b", pushText("%@ %@", listOf("a", "b")))
    }
}
