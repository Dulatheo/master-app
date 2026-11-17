package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import android.app.Activity
import kz.masterapp.android.features.subscription.PremiumCatalog
import kz.masterapp.android.features.subscription.PremiumOffers
import kz.masterapp.android.features.subscription.PremiumPeriod
import kz.masterapp.android.features.subscription.PremiumPurchaseResult
import kz.masterapp.android.features.subscription.SubscriptionRepository
import kz.masterapp.android.features.subscription.SubscriptionStatus
import kz.masterapp.android.features.subscription.status
import kz.masterapp.core.*

/**
 * The master's Jazu Premium plan, shared by the More row, the Subscription screen, the paywall and the locked
 * report. Store prices are read by the paywall itself; this holds what decides the copy. [repository] is null
 * without an `Api`. [account] is the signed-in master, to tie a purchase to them.
 */
class SubscriptionStore(
    private val requests: RequestCoordinator,
    private val repository: SubscriptionRepository?,
    val catalog: PremiumCatalog,
    val account: () -> String?,
) {
    var plan by mutableStateOf<SubscriptionPlan?>(null); private set
    /** "idle", "loading", "loaded" or "failed". */
    var phase by mutableStateOf("idle"); private set
    /** Whether the store account still gets the free month; null until the store answers. */
    var trialEligibility by mutableStateOf<Boolean?>(null); private set
    /** Store purchases are handed to the server from the first load until sign-out. */
    private var listening = false
    /** Counts plans the server returned for a delivered purchase: a read that started before one is stale. */
    private var deliveries = 0
    /** Counts sign-outs: an answer for the account signed in before is dropped. */
    private var signOuts = 0

    val status: SubscriptionStatus? get() = plan?.status
    /**
     * Premium features are off, so their entry points open the paywall instead of a request the server refuses.
     * A plan not loaded yet counts as open: the server still decides.
     */
    val isLocked: Boolean get() = status?.isLocked == true
    /** The free month is offered: the store's answer, or, until it gives one, only to a master who never subscribed. */
    val offersTrial: Boolean get() = trialEligibility ?: (status == SubscriptionStatus.Free)

    fun load(): Job? {
        repository ?: return null
        return requests.scope.launch { loadNow() }
    }

    suspend fun loadNow() {
        val repo = repository ?: return
        if (!listening) {
            listening = true
            catalog.listen(requests.scope, ::deliver)
        }
        if (plan == null) phase = "loading"
        try {
            val seen = deliveries
            val read = requests.read("subscription") { repo.plan() }
            // A purchase handed over meanwhile (at start, in the background) brought a newer plan.
            if (deliveries == seen) plan = read
            phase = "loaded"
        } catch (e: CancellationException) {
            if (plan == null) phase = "idle"
            throw e
        } catch (e: Exception) {
            // A refresh that fails keeps the plan on screen.
            if (plan == null) phase = "failed"
            if ((e as? ApiFailure)?.status == 401) requests.report(e)
        }
        if (trialEligibility == null) trialEligibility = runCatching { catalog.trialEligibility() }.getOrNull()
    }

    /** Fresh store prices: whether any plan still has the free month is the store's current answer on eligibility. */
    fun noteOffers(offers: PremiumOffers) {
        trialEligibility = offers.month.hasFreeTrial || offers.year.hasFreeTrial
    }

    /** After a purchase or a restore: the server's plan, which only the server may change. */
    suspend fun refresh() {
        trialEligibility = null
        loadNow()
    }

    /** Hands a store purchase to the server; its answer is the plan. */
    private suspend fun deliver(purchaseToken: String) {
        val repo = repository ?: throw ApiFailure(key = "backend.requestFailed")
        val account = signOuts
        val answer = repo.google(purchaseToken)
        if (account != signOuts) return
        plan = answer
        deliveries++
        phase = "loaded"
    }

    /** Buys [period] in the store and hands the purchase to the server. */
    suspend fun purchase(period: PremiumPeriod, activity: Activity?): PremiumPurchaseResult =
        catalog.purchase(period, account(), activity, ::deliver)

    /** Hands this account's store purchases to the server, then reads the plan again. True when Premium runs. */
    suspend fun restore(): Boolean {
        catalog.restore(::deliver)
        refresh()
        return status?.isRunning == true
    }

    fun reset() {
        signOuts++
        if (listening) catalog.listen(null, null)
        listening = false
        plan = null
        phase = "idle"
        trialEligibility = null
    }
}
