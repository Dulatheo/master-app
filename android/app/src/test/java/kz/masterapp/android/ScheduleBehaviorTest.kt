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
import java.time.LocalDate
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * The schedule through the real `AppViewModel`, a mock server and the real stores: day loading and its
 * read rules, the closed days, the reload after a save, the marks cache and what a sign-out clears.
 * The stores' own logic is pinned over fakes in `ScheduleViewModelTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ScheduleBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private val master = Master("master", "+77000000001", true)
    private val calls = CopyOnWriteArrayList<String>()
    @Volatile private var holdHome = false
    @Volatile private var holdDay: String? = null
    @Volatile private var failDay: String? = null
    @Volatile private var closedOnServer = listOf("2031-01-01")
    @Volatile private var daysOnServer = emptyMap<String, List<Event>>()
    private val homeHeld = CountDownLatch(1)
    private val releaseHome = CountDownLatch(1)
    private val dayHeld = CountDownLatch(1)
    private val releaseDay = CountDownLatch(1)
    private val prefs get() = ApplicationProvider.getApplicationContext<Application>().getSharedPreferences("preferences", Context.MODE_PRIVATE)

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val path = request.path!!
                calls.add("${request.method} $path")
                val body = when {
                    path == "/v1/home" -> {
                        if (holdHome) { homeHeld.countDown(); check(releaseHome.await(10, TimeUnit.SECONDS)) }
                        wireJson.encodeToString(HomePage(master, day = today().toString()))
                    }
                    path == "/v1/marked-days" -> "{\"days\":[\"2031-01-02\"]}"
                    path == "/v1/booking-requests" -> "{\"items\":[]}"
                    path == "/v1/closed-days" -> wireJson.encodeToString(ClosedDayPage(closedOnServer))
                    path.startsWith("/v1/closed-days/") -> "{\"ok\":true}"
                    path.startsWith("/v1/days/") -> {
                        val day = path.substringAfterLast('/')
                        if (day == holdDay) { dayHeld.countDown(); check(releaseDay.await(10, TimeUnit.SECONDS)) }
                        if (day == failDay) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        wireJson.encodeToString(DayPage(day, daysOnServer[day].orEmpty()))
                    }
                    path == "/v1/auth/session" -> "{\"ok\":true}"
                    else -> error("Unexpected request $path")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
    }

    @After fun teardown() { releaseHome.countDown(); releaseDay.countDown(); store.clear(); server.shutdown() }

    private fun start() {
        val endpoint = server.url("/v1").toString()
        val sessions = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        app = AppViewModel(ApplicationProvider.getApplicationContext<Application>(), sessions, endpoint)
        store.put("app", app)
    }

    private fun startAndWaitForHome() {
        start()
        // The refresh ends with the waiting list; wait for it so that no read lands in the middle of a test.
        until { session.workspace != null && !session.refreshing && calls.contains("GET /v1/booking-requests") }
        calls.clear()
    }

    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${session.error?.message}; calls=$calls")
    }

    private fun save() {
        session.mutate({ it.closeDay("2031-02-02", true) })
        until { !session.busy }
    }

    private fun row(day: String, id: String = newId()) =
        Event(id, "booking", start = startAt(LocalDate.parse(day), 600), end = startAt(LocalDate.parse(day), 660))

    private fun signOutByExpiry() {
        session.api!!.clearSession()
        session.fail(ApiFailure(status = 401))
    }

    @Test fun aDayAnswerBeforeTheFirstHomeAnswerIsDroppedEntirely() {
        holdHome = true
        start()
        val day = today().plusDays(3).toString()
        daysOnServer = mapOf(day to listOf(row(day)))
        homeHeld.await(10, TimeUnit.SECONDS)
        val job = dependencies.schedule.ensureDay(day)!!
        until { job.isCompleted }
        Assert.assertFalse(dependencies.schedule.hasLoadedDay(day))
        Assert.assertTrue(dependencies.bookings.events.isEmpty())
        releaseHome.countDown()
        until { session.workspace != null && !session.refreshing }
        // The dropped answer still made the day active, so the refresh after Home reads it for real.
        Assert.assertEquals(day, dependencies.schedule.activeDay)
        until { dependencies.schedule.hasLoadedDay(day) }
    }

    @Test fun aClosedDaysAnswerBeforeHomeIsDiscardedButTheNextSaveReadsThemAgain() {
        holdHome = true
        start()
        homeHeld.await(10, TimeUnit.SECONDS)
        dependencies.schedule.loadClosedDays()
        until { dependencies.schedule.closedLoaded }
        Assert.assertTrue(dependencies.schedule.closedDays.isEmpty())
        releaseHome.countDown()
        until { session.workspace != null && !session.refreshing }
        Assert.assertTrue(dependencies.schedule.closedDays.isEmpty())
        calls.clear()
        save()
        val put = calls.indexOf("PUT /v1/closed-days/2031-02-02")
        Assert.assertTrue(put >= 0)
        Assert.assertTrue(calls.drop(put).contains("GET /v1/closed-days"))
        Assert.assertEquals(listOf("2031-01-01"), dependencies.schedule.closedDays)
    }

    @Test fun loadingTheClosedDaysAfterHomeReplacesTheList() {
        startAndWaitForHome()
        dependencies.schedule.loadClosedDays()
        until { dependencies.schedule.closedLoaded }
        Assert.assertEquals(listOf("2031-01-01"), dependencies.schedule.closedDays)
        Assert.assertEquals(listOf("GET /v1/closed-days"), calls.toList())
    }

    @Test fun aSupersededDayFailureIsSilent() {
        startAndWaitForHome()
        val first = today().plusDays(4).toString()
        val second = today().plusDays(5).toString()
        holdDay = first
        failDay = first
        val stale = dependencies.schedule.ensureDay(first)!!
        dayHeld.await(10, TimeUnit.SECONDS)
        val latest = dependencies.schedule.ensureDay(second)!!
        releaseDay.countDown()
        until { latest.isCompleted && stale.isCompleted }
        Assert.assertTrue(dependencies.schedule.hasLoadedDay(second))
        Assert.assertNull(dependencies.schedule.dayLoadFailed)
        Assert.assertNull(session.error)
    }

    @Test fun theLatestDayFailureIsRememberedAndReported() {
        startAndWaitForHome()
        val day = today().plusDays(4).toString()
        failDay = day
        dependencies.schedule.ensureDay(day)
        until { dependencies.schedule.dayLoadFailed == day }
        Assert.assertNotNull(session.error)
        Assert.assertFalse(dependencies.schedule.hasLoadedDay(day))
    }

    @Test fun selectingTodayAgainDoesNotReadItButAnotherDayDoes() {
        startAndWaitForHome()
        dependencies.schedule.selectHomeDay(today().toString())
        Assert.assertTrue(calls.isEmpty())
        val day = today().plusDays(2).toString()
        dependencies.schedule.selectHomeDay(day)
        until { dependencies.schedule.hasLoadedDay(day) }
        Assert.assertEquals(day, dependencies.schedule.activeDay)
        Assert.assertEquals(listOf("GET /v1/days/$day"), calls.toList())
    }

    @Test fun aSaveReloadsHomeThenTheMarksThenTheVisibleAndChangedDaysThenTheRequests() {
        startAndWaitForHome()
        val shown = today().plusDays(6).toString()
        val changed = today().plusDays(7).toString()
        val forgotten = today().plusDays(8).toString()
        // The last day opened is the active one.
        for (day in listOf(forgotten, shown)) { dependencies.schedule.ensureDay(day); until { dependencies.schedule.hasLoadedDay(day) } }
        dependencies.schedule.markForRefresh(changed)
        calls.clear()
        save()
        val order = listOf("PUT /v1/closed-days/2031-02-02", "GET /v1/home", "GET /v1/marked-days", "GET /v1/days/$shown", "GET /v1/days/$changed", "GET /v1/booking-requests")
        val positions = order.map { calls.indexOf(it) }
        Assert.assertTrue("calls=$calls", positions.all { it >= 0 } && positions == positions.sorted())
        Assert.assertFalse(calls.contains("GET /v1/days/$forgotten"))
        Assert.assertFalse(dependencies.schedule.hasLoadedDay(forgotten))
        Assert.assertTrue(dependencies.schedule.hasLoadedDay(changed))
    }

    @Test fun changedDaysSurviveAFailedReload() {
        startAndWaitForHome()
        val changed = today().plusDays(7).toString()
        dependencies.schedule.markForRefresh(changed)
        failDay = changed
        save()
        Assert.assertEquals("backend.savedRefreshFailed", session.notice)
        failDay = null
        calls.clear()
        save()
        Assert.assertTrue(calls.contains("GET /v1/days/$changed"))
        calls.clear()
        save()
        Assert.assertFalse(calls.contains("GET /v1/days/$changed"))
    }

    @Test fun refreshShowsTheCachedMarksFirstThenTheAnswerAndWritesItBack() {
        prefs.edit().putString("markedDays:master", "2031-05-05").commit()
        holdHome = true
        start()
        homeHeld.await(10, TimeUnit.SECONDS)
        Assert.assertEquals(setOf("2031-05-05"), dependencies.schedule.markedDays)
        releaseHome.countDown()
        until { session.workspace != null && !session.refreshing }
        Assert.assertEquals(setOf("2031-01-02"), dependencies.schedule.markedDays)
        Assert.assertEquals("2031-01-02", prefs.getString("markedDays:master", null))
    }

    @Test fun anExpiredSessionKeepsTheMarksCacheWhileLogoutDeletesIt() {
        startAndWaitForHome()
        Assert.assertNotNull(prefs.getString("markedDays:master", null))
        signOutByExpiry()
        Assert.assertTrue(dependencies.schedule.markedDays.isEmpty())
        Assert.assertNotNull(prefs.getString("markedDays:master", null))
    }

    @Test fun logoutDeletesTheMarksCache() {
        startAndWaitForHome()
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertNull(prefs.getString("markedDays:master", null))
    }

    @Test fun signOutClearsTheLoadedDaysAndTheBookingDraftButKeepsTheScheduleDayTheSheetAndTheHighlight() {
        startAndWaitForHome()
        val day = today().plusDays(2).toString()
        dependencies.schedule.ensureDay(day)
        until { dependencies.schedule.hasLoadedDay(day) }
        dependencies.schedule.loadClosedDays()
        until { dependencies.schedule.closedLoaded }
        dependencies.schedule.scheduleDay = day
        dependencies.schedule.openTimelineDraft(day, 600)
        dependencies.schedule.highlightTimeline("block")
        dependencies.newAppointment.update { it.copy(note = "draft") }
        signOutByExpiry()
        Assert.assertFalse(dependencies.schedule.hasLoadedDay(day))
        Assert.assertNull(dependencies.schedule.activeDay)
        Assert.assertNull(dependencies.schedule.dayLoadFailed)
        Assert.assertTrue(dependencies.schedule.closedDays.isEmpty())
        Assert.assertFalse(dependencies.schedule.closedLoaded)
        Assert.assertEquals("", dependencies.newAppointment.draft.note)
        Assert.assertEquals(day, dependencies.schedule.scheduleDay)
        Assert.assertNotNull(dependencies.schedule.timelineDraft)
        Assert.assertEquals("block", dependencies.schedule.timelineHighlight)
    }

    @Test fun closingAndReopeningADaySendTheRequestAndReloadWithoutABanner() {
        startAndWaitForHome()
        val day = today().plusDays(2).toString()
        dependencies.schedule.setDayClosed(day, true)
        until { !session.busy && calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals("PUT /v1/closed-days/$day", calls.first())
        Assert.assertNull(session.banner)
        calls.clear()
        dependencies.schedule.setDayClosed(day, false)
        until { !session.busy && calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals("PUT /v1/closed-days/$day", calls.first())
    }
}
