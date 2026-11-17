package kz.masterapp.android.features.subscription

import kz.masterapp.core.*

/** The master's plan in feature terms. */
interface SubscriptionRepository {
    suspend fun plan(): SubscriptionPlan
    /** Reports a Google Play purchase; the server checks it with Google, acknowledges it and returns the plan. */
    suspend fun google(purchaseToken: String): SubscriptionPlan
}

class ApiSubscriptionRepository(private val api: Api) : SubscriptionRepository {
    override suspend fun plan(): SubscriptionPlan = api.subscription()
    override suspend fun google(purchaseToken: String): SubscriptionPlan = api.googlePurchase(purchaseToken)
}
