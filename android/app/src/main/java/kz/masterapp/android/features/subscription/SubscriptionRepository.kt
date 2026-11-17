package kz.masterapp.android.features.subscription

import kz.masterapp.core.*

/** The master's plan in feature terms. */
interface SubscriptionRepository {
    suspend fun plan(): SubscriptionPlan
}

class ApiSubscriptionRepository(private val api: Api) : SubscriptionRepository {
    override suspend fun plan(): SubscriptionPlan = api.subscription()
}
