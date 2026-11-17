package kz.masterapp.android.features.subscription

import android.app.Activity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kz.masterapp.android.shared.SubscriptionStore
import kz.masterapp.core.ApiFailure
import java.time.ZonedDateTime

/**
 * The paywall: store prices, the chosen plan, the open feature row, and purchase and restore. One per
 * presentation; the screen runs its suspend functions (the same rules as iOS `PaywallViewModel`).
 */
class PaywallViewModel(
    val store: SubscriptionStore,
    selected: PremiumPeriod = PremiumPeriod.Year,
    private val now: () -> ZonedDateTime = { ZonedDateTime.now() },
) {
    enum class Phase { Loading, Ready, Failed }
    enum class Busy { Buying, Restoring }

    /**
     * After a purchase the paywall turns into the success screen ([Purchased]); a restore shows a banner after the
     * paywall closes ([Done]) or over it ([Notice]). Banners carry a localization key.
     */
    sealed interface Outcome {
        data class Purchased(val success: PremiumSuccess) : Outcome
        data class Done(val key: String) : Outcome
        data class Notice(val key: String) : Outcome
    }

    var phase by mutableStateOf(Phase.Loading); private set
    var offers by mutableStateOf<PremiumOffers?>(null); private set
    var selected by mutableStateOf(selected); private set
    var openFeature by mutableStateOf<PremiumFeature?>(null); private set
    var busy by mutableStateOf<Busy?>(null); private set
    /** A failed purchase or restore, as a localization key shown in an alert. */
    var errorKey by mutableStateOf<String?>(null)

    /** The chosen plan starts with the free month: the account is eligible and the plan has one. */
    val offersTrial: Boolean get() = store.offersTrial && (offers?.offer(selected)?.hasFreeTrial ?: true)
    val leadKey: String get() = if (store.status == SubscriptionStatus.Expired || store.status == SubscriptionStatus.Canceled) "paywall.leadBack" else "paywall.leadNew"
    val canBuy: Boolean get() = phase == Phase.Ready && busy == null

    val ctaKey: String get() = when {
        busy == Busy.Buying -> "paywall.ctaBuying"
        phase == Phase.Loading -> "paywall.ctaLoading"
        phase == Phase.Failed -> "paywall.ctaFailed"
        offersTrial -> "paywall.ctaTrial"
        else -> "paywall.ctaBuy"
    }

    /** "Сегодня — бесплатно. С 16 декабря — 23 900 ₸ в год." or the charge today; empty while prices load. */
    fun terms(text: (String, Array<out Any>) -> String, language: String): String {
        val offer = offers?.offer(selected) ?: return ""
        val price = text(if (selected == PremiumPeriod.Year) "paywall.perYear" else "paywall.perMonth", arrayOf(offer.displayPrice))
        if (!offersTrial) return text("paywall.termsPaid", arrayOf(price))
        val today = now()
        return text("paywall.termsTrial", arrayOf(SubscriptionFormat.shortDate(today.plusMonths(1), language, today), price))
    }

    suspend fun load() {
        if (offers == null) phase = Phase.Loading
        if (store.plan == null || store.trialEligibility == null) runCatching { store.loadNow() }.onFailure { if (it is CancellationException) throw it }
        try {
            val fresh = store.catalog.offers()
            store.noteOffers(fresh)
            offers = fresh
            phase = Phase.Ready
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (offers == null) phase = Phase.Failed
        }
    }

    fun toggle(feature: PremiumFeature) {
        openFeature = if (openFeature == feature) null else feature
    }

    fun select(period: PremiumPeriod) {
        if (busy != null) return
        selected = period
    }

    /** Buys the chosen plan; on success returns what the success screen shows. */
    suspend fun purchase(activity: Activity?): Outcome? {
        val offers = offers
        if (!canBuy || offers == null) return null
        val trial = offersTrial
        val period = selected
        busy = Busy.Buying
        try {
            when (store.purchase(period, activity)) {
                PremiumPurchaseResult.Purchased -> {
                    store.refresh()
                    // Only the server grants Premium: until it reports the plan running, the purchase waits.
                    val until = SubscriptionFormat.parse(store.plan?.expiresAt, now().zone)
                    if (store.status?.isRunning != true || until == null) {
                        errorKey = "paywall.pending"
                        return null
                    }
                    return Outcome.Purchased(PremiumSuccess(trial, period, offers.offer(period).displayPrice, until))
                }
                PremiumPurchaseResult.Pending -> errorKey = "paywall.pending"
                PremiumPurchaseResult.Cancelled -> {}
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            errorKey = failureKey(e)
        } finally {
            busy = null
        }
        return null
    }

    /** A refusal from the server says why (another account's purchase); anything else is a failed purchase. */
    private fun failureKey(error: Exception) = if (isRefusal(error)) (error as ApiFailure).key else "paywall.failed"


    /** Asks the store for earlier purchases; closes the paywall when Premium is back. */
    suspend fun restore(): Outcome? {
        if (busy != null) return null
        busy = Busy.Restoring
        try {
            return if (store.restore()) Outcome.Done("paywall.restored") else Outcome.Notice("paywall.nothingToRestore")
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            errorKey = failureKey(e)
            return null
        } finally {
            busy = null
        }
    }
}

/** What the "subscription started" screen shows. */
data class PremiumSuccess(
    /** The purchase began with the free month. */
    val trial: Boolean,
    val period: PremiumPeriod,
    /** The plan's price, "23 900 ₸"; the screen adds "a year" or "a month". */
    val price: String,
    /** When the free month or the paid period ends: the first or next charge. */
    val until: ZonedDateTime,
)
