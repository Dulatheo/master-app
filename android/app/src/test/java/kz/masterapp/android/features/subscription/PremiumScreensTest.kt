package kz.masterapp.android.features.subscription

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Composable
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import kotlinx.coroutines.runBlocking
import kz.masterapp.android.LocalLanguage
import kz.masterapp.android.LocalStrings
import kz.masterapp.android.MasterTheme
import kz.masterapp.android.Translations
import kz.masterapp.android.shared.SubscriptionStore
import kz.masterapp.android.support.FakePremiumCatalog
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.android.support.FakeSubscriptionRepository
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.time.ZoneOffset
import java.time.ZonedDateTime

/** The paywall and the success screen render their copy; screenshots go to `build/screenshots`. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w393dp-h852dp-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class PremiumScreensTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun show(content: @Composable () -> Unit) {
        // The flower and the lights move forever: the clock only moves when the test says.
        compose.mainClock.autoAdvance = false
        compose.setContent {
            val translations = Translations(compose.activity)
            CompositionLocalProvider(LocalLanguage provides "ru", LocalStrings provides { key, args -> translations.text("ru", key, *args) }) {
                MasterTheme(content)
            }
        }
        compose.mainClock.advanceTimeBy(2_000)
    }

    private fun capture(name: String) {
        val output = File("build/screenshots/$name.png").apply { parentFile!!.mkdirs() }
        compose.runOnUiThread {
            val view = compose.activity.window.decorView
            val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
            view.draw(Canvas(bitmap))
            output.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
            bitmap.recycle()
        }
    }

    @Test fun paywallShowsPricesAndTheFreeMonth() {
        val store = SubscriptionStore(FakeRequestCoordinator(), FakeSubscriptionRepository(), FakePremiumCatalog()) { "master-1" }
        val viewModel = PaywallViewModel(store)
        runBlocking { viewModel.load() }
        show { Paywall(viewModel, {}, {}) }
        compose.onNodeWithText("Первый месяц бесплатно").assertExists()
        compose.onNodeWithText("Попробовать бесплатно").assertExists()
        compose.onNodeWithText("−33%").assertExists()
        compose.onNodeWithTag("paywall-plan-monthly").performClick()
        compose.mainClock.advanceTimeBy(500)
        compose.onNodeWithText("2990 ₸ в месяц", substring = true).assertExists()
        compose.onNodeWithTag("paywall-plan-yearly").performClick()
        compose.onNodeWithText("Напоминания клиентам в WhatsApp").performClick()
        compose.mainClock.advanceTimeBy(500)
        capture("paywall")
    }

    @Test fun successShowsTheFreeMonthsDates() {
        val success = PremiumSuccess(true, PremiumPeriod.Year, "23 900 ₸", ZonedDateTime.of(2026, 12, 16, 12, 0, 0, 0, ZoneOffset.UTC))
        show { SubscriptionSuccessScreen(success, opensReport = true, onDone = {}, onShowSubscription = {}) }
        compose.onNodeWithText("Пробный месяц начался").assertExists()
        compose.onNodeWithText("16 декабря 2026").assertExists()
        compose.onNodeWithText("Открыть полный отчёт").assertExists()
        capture("subscription-success")
    }
}
