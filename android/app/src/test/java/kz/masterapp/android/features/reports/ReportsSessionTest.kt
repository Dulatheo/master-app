package kz.masterapp.android.features.reports

import android.app.Application
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.features.expenses.ExpensesViewModel
import kz.masterapp.android.features.expenses.expensesViewModel
import kz.masterapp.android.support.FakeSessionHost
import kz.masterapp.core.*
import okhttp3.mockwebserver.*
import org.junit.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** Report and expenses pages live in their ViewModels, so a new session must get new ones before its first frame. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ReportsSessionTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val server = MockWebServer()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var dependencies: AppDependencies

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) = MockResponse().setBody("{\"ok\":true}")
        }
        server.start()
        val endpoint = server.url("/v1").toString()
        val storage = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", "master")) }
        compose.runOnUiThread {
            dependencies = AppDependencies(ApplicationProvider.getApplicationContext<Application>(), storage, endpoint, scope, FakeSessionHost())
        }
    }

    @After fun teardown() { scope.cancel(); server.shutdown() }

    @Test fun aNewSessionGetsItsOwnReportAndExpenses() {
        var shown by mutableStateOf(true)
        var report: ReportsViewModel? = null
        var expenses: ExpensesViewModel? = null
        compose.setContent { if (shown) { report = reportsViewModel(dependencies); expenses = expensesViewModel(dependencies) } }
        compose.waitForIdle()
        val firstReport = report
        val firstExpenses = expenses
        Assert.assertNotNull(firstReport)

        compose.runOnUiThread { shown = false }
        compose.waitForIdle()
        compose.runOnUiThread { shown = true }
        compose.waitForIdle()
        Assert.assertSame("Coming back in one session keeps the month", firstReport, report)
        Assert.assertSame(firstExpenses, expenses)

        compose.runOnUiThread { shown = false; dependencies.session.logout() }
        compose.waitUntil(10_000) { shadowOf(Looper.getMainLooper()).idle(); !dependencies.session.busy && !dependencies.session.signedIn }
        compose.runOnUiThread { shown = true }
        compose.waitForIdle()
        Assert.assertNotSame("The next account must not see this report", firstReport, report)
        Assert.assertNotSame("The next account must not see these expenses", firstExpenses, expenses)
    }
}
