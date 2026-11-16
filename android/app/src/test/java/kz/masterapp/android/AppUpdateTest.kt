package kz.masterapp.android

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kz.masterapp.android.features.appupdate.AppUpdateViewModel
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class AppUpdateTest {
    @Test fun skipSurvivesRestartButCannotHideNewOrRequiredVersion() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val prefs = context.getSharedPreferences("update-test", Context.MODE_PRIVATE)
        prefs.edit().clear().commit()
        fun response(version: String, mode: String = "optional") = AppUpdateResponse(AppUpdateOffer(mode, version, "https://play.google.com/store/apps/details?id=me.jazu.app", emptyMap()))
        val first = AppUpdateViewModel(null, prefs, "1.0.0")
        first.apply(response("1.1.0")); assertNotNull(first.offer)
        first.skip(); assertNull(first.offer)
        val next = AppUpdateViewModel(null, prefs, "1.0.0")
        next.apply(response("1.1.0")); assertNull(next.offer)
        next.apply(response("1.1.1")); assertNotNull(next.offer)
        next.apply(response("1.1.0", "required")); assertNotNull(next.offer)
        next.skip(); assertNotNull(next.offer)
        next.apply(AppUpdateResponse()); assertNull(next.offer)
    }
}
