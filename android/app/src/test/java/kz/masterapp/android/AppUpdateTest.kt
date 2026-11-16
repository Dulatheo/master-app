package kz.masterapp.android

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.runBlocking
import kz.masterapp.android.features.appupdate.AppUpdateRepository
import kz.masterapp.android.features.appupdate.AppUpdateViewModel
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AppUpdateTest {
    private val prefs = ApplicationProvider.getApplicationContext<Context>().getSharedPreferences("update-test", Context.MODE_PRIVATE)
    private fun response(version: String, mode: String = "optional") =
        AppUpdateResponse(AppUpdateOffer(mode, version, "https://play.google.com/store/apps/details?id=me.jazu.app", emptyMap()))

    /** Answers from [answers] in order; `null` stands for a failed request, [hang] for one that never answers. */
    private class FakeRepository(vararg answers: AppUpdateResponse?) : AppUpdateRepository {
        val queue = ArrayDeque(answers.toList())
        var calls = 0
        var hang = false
        override suspend fun configuration(version: String): AppUpdateResponse {
            calls++
            if (hang) awaitCancellation()
            return queue.removeFirst() ?: throw ApiFailure(key = "backend.network")
        }
    }

    @Before fun clear() { prefs.edit().clear().commit() }

    @Test fun skipSurvivesRestartButCannotHideNewOrRequiredVersion() {
        val first = AppUpdateViewModel(null, prefs, "1.0.0", "test")
        first.apply(response("1.1.0")); assertNotNull(first.offer)
        first.skip(); assertNull(first.offer)
        val next = AppUpdateViewModel(null, prefs, "1.0.0", "test")
        next.apply(response("1.1.0")); assertNull(next.offer)
        next.apply(response("1.1.1")); assertNotNull(next.offer)
        next.apply(response("1.1.0", "required")); assertNotNull(next.offer)
        next.skip(); assertNotNull(next.offer)
        next.apply(AppUpdateResponse()); assertNull(next.offer)
    }

    @Test fun offlineLaunchReplaysTheCachedAnswerAndRetriesAfterFailure() = runBlocking {
        var now = 0L
        val online = FakeRepository(response("1.1.0", "required"))
        val first = AppUpdateViewModel(online, prefs, "1.0.0", "test") { now }
        first.check()
        assertTrue(first.checked); assertEquals("required", first.offer?.mode)

        // Next launch offline: the cached required gate still holds.
        val offline = FakeRepository(null, AppUpdateResponse())
        val next = AppUpdateViewModel(offline, prefs, "1.0.0", "test") { now }
        next.check()
        assertTrue(next.checked); assertEquals("required", next.offer?.mode)
        // A failed request does not start the 60 s pause: the next resume asks again.
        now += 1_000
        next.check()
        assertEquals(2, offline.calls); assertNull(next.offer)
        // A successful one does.
        now += 1_000
        next.check()
        assertEquals(2, offline.calls)
    }

    @Test fun noCacheAndNoAnswerOpensTheGate() = runBlocking {
        val hanging = FakeRepository().apply { hang = true }
        val model = AppUpdateViewModel(hanging, prefs, "1.0.0", "test")
        model.check()
        assertTrue(model.checked); assertNull(model.offer)
    }

    @Test fun versionsAreSentAsMajorMinorPatch() {
        assertEquals("1.0.0", canonicalAppVersion("1.0.0-prod"))
        assertEquals("1.1.0", canonicalAppVersion("1.1"))
        assertEquals("2.0.0", canonicalAppVersion("2-debug"))
        assertEquals("1.2.3", canonicalAppVersion("1.2.3.4"))
    }
}
