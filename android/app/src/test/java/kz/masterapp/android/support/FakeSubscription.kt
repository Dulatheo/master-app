package kz.masterapp.android.support

import android.app.Activity
import kz.masterapp.android.features.subscription.PremiumCatalog
import kz.masterapp.android.features.subscription.PremiumOffer
import kz.masterapp.android.features.subscription.PremiumOffers
import kz.masterapp.android.features.subscription.PremiumPeriod
import kz.masterapp.android.features.subscription.PremiumPurchaseResult
import kz.masterapp.android.features.subscription.PurchaseDelivery
import kz.masterapp.android.features.subscription.isRefusal
import kotlinx.coroutines.CoroutineScope
import kz.masterapp.android.features.subscription.SubscriptionRepository
import kz.masterapp.core.*
import java.math.BigDecimal

/** The server's plan, changed by the test, and the purchase tokens reported to it. */
class FakeSubscriptionRepository : SubscriptionRepository {
    var plan = SubscriptionPlan()
    var fails = false
    var reads = 0
    val reported = mutableListOf<String>()
    /** What reporting a purchase fails with, as the server answers it. */
    var refusal: ApiFailure? = null

    /** Runs inside a read, before it answers. */
    var beforeRead: suspend () -> Unit = {}

    override suspend fun plan(): SubscriptionPlan {
        reads++
        if (fails) throw ApiFailure(status = 500)
        val answer = plan
        beforeRead()
        return answer
    }

    /** Runs inside a purchase report, before it answers. */
    var beforeGoogle: suspend () -> Unit = {}

    override suspend fun google(purchaseToken: String): SubscriptionPlan {
        reported += purchaseToken
        refusal?.let { throw it }
        val answer = plan
        beforeGoogle()
        return answer
    }
}

/** A store with tenge prices: 2 990 ₸ a month, 23 900 ₸ a year, both with the free month unless told otherwise. */
class FakePremiumCatalog : PremiumCatalog {
    var month = BigDecimal(2990)
    var year = BigDecimal(23900)
    var freeTrial = true
    var eligible: Boolean? = true
    var offersFail = false
    var result = PremiumPurchaseResult.Purchased
    var purchaseFails = false
    var restoreFails = false
    /** Runs when a purchase or a restore reaches the store: what the server learns from it. */
    var onStore: () -> Unit = {}
    val purchases = mutableListOf<Pair<PremiumPeriod, String?>>()
    var restores = 0
    /** The account's purchase tokens, handed over on restore; a purchase hands over "token.<base plan>". */
    var owned = listOf<String>()
    var listener: PurchaseDelivery? = null

    private fun format(amount: BigDecimal) = "${amount.stripTrailingZeros().toPlainString()} ₸"

    override suspend fun offers(): PremiumOffers {
        if (offersFail) throw IllegalStateException("offline")
        // Like Google Play: only an eligible account is offered the free month.
        val trial = freeTrial && eligible != false
        return PremiumOffers(PremiumOffer(PremiumPeriod.Month, month, trial, ::format), PremiumOffer(PremiumPeriod.Year, year, trial, ::format))
    }

    override suspend fun trialEligibility(): Boolean? = eligible?.let { it && freeTrial }

    /** Like Google Play: a purchase counts once the server has it; a refusal is thrown, other failures leave it pending. */
    override suspend fun purchase(period: PremiumPeriod, account: String?, activity: Activity?, deliver: PurchaseDelivery): PremiumPurchaseResult {
        purchases += period to account
        if (purchaseFails) throw IllegalStateException("store")
        if (result != PremiumPurchaseResult.Purchased) return result
        onStore()
        return try {
            deliver("token.${period.basePlanId}")
            result
        } catch (e: Exception) {
            if (isRefusal(e)) throw e
            PremiumPurchaseResult.Pending
        }
    }

    override suspend fun restore(deliver: PurchaseDelivery) {
        restores++
        if (restoreFails) throw IllegalStateException("store")
        onStore()
        owned.forEach { deliver(it) }
    }

    override fun listen(scope: CoroutineScope?, deliver: PurchaseDelivery?) {
        listener = deliver
    }
}
