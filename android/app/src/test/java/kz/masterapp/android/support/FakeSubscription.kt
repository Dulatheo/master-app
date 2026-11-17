package kz.masterapp.android.support

import android.app.Activity
import kz.masterapp.android.features.subscription.PremiumCatalog
import kz.masterapp.android.features.subscription.PremiumOffer
import kz.masterapp.android.features.subscription.PremiumOffers
import kz.masterapp.android.features.subscription.PremiumPeriod
import kz.masterapp.android.features.subscription.PremiumPurchaseResult
import kz.masterapp.android.features.subscription.SubscriptionRepository
import kz.masterapp.core.*
import java.math.BigDecimal

/** The server's plan, changed by the test; [afterPurchase] is what it reports once a purchase went through. */
class FakeSubscriptionRepository : SubscriptionRepository {
    var plan = SubscriptionPlan()
    var fails = false
    var reads = 0

    override suspend fun plan(): SubscriptionPlan {
        reads++
        if (fails) throw ApiFailure(status = 500)
        return plan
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

    private fun format(amount: BigDecimal) = "${amount.stripTrailingZeros().toPlainString()} ₸"

    override suspend fun offers(): PremiumOffers {
        if (offersFail) throw IllegalStateException("offline")
        // Like Google Play: only an eligible account is offered the free month.
        val trial = freeTrial && eligible != false
        return PremiumOffers(PremiumOffer(PremiumPeriod.Month, month, trial, ::format), PremiumOffer(PremiumPeriod.Year, year, trial, ::format))
    }

    override suspend fun trialEligibility(): Boolean? = eligible?.let { it && freeTrial }

    override suspend fun purchase(period: PremiumPeriod, account: String?, activity: Activity?): PremiumPurchaseResult {
        purchases += period to account
        if (purchaseFails) throw IllegalStateException("store")
        if (result == PremiumPurchaseResult.Purchased) onStore()
        return result
    }

    override suspend fun restore() {
        restores++
        if (restoreFails) throw IllegalStateException("store")
        onStore()
    }
}
