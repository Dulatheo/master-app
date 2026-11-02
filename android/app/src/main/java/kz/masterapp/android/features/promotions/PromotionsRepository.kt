package kz.masterapp.android.features.promotions

import kz.masterapp.core.*

/** Promotion data in feature terms. Callers wrap saves in `RequestCoordinator.save`. */
interface PromotionsRepository {
    /** Every promotion with the master's "today" the statuses are judged against. */
    suspend fun list(): PromotionsPage
    /** Creates ([id] null) or edits a promotion; existing bookings keep their discount. */
    suspend fun save(id: String?, input: PromotionInput): Promotion
    suspend fun stop(id: String): Promotion
    suspend fun delete(id: String)
}

class ApiPromotionsRepository(private val api: Api) : PromotionsRepository {
    override suspend fun list(): PromotionsPage = api.promotions()
    override suspend fun save(id: String?, input: PromotionInput): Promotion = api.savePromotion(id, input)
    override suspend fun stop(id: String): Promotion = api.stopPromotion(id)
    override suspend fun delete(id: String) { api.deletePromotion(id) }
}
