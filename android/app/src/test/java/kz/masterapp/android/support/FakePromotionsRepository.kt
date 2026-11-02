package kz.masterapp.android.support

import kz.masterapp.android.features.promotions.PromotionsRepository
import kz.masterapp.core.*

/** An in-memory promotions repository that records its calls and can fail. */
class FakePromotionsRepository : PromotionsRepository {
    var promotions = emptyList<Promotion>()
    var today = "2026-11-02"
    var fails = false
    val calls = mutableListOf<String>()
    val inputs = mutableListOf<PromotionInput>()

    private fun enter(call: String) {
        calls.add(call)
        if (fails) throw ApiFailure(status = 500)
    }

    override suspend fun list(): PromotionsPage {
        enter("list")
        return PromotionsPage(promotions, today)
    }

    override suspend fun save(id: String?, input: PromotionInput): Promotion {
        enter("save:${id ?: "new"}")
        inputs.add(input)
        return Promotion(id ?: "created", input.name, input.kind, input.value, input.startsOn, input.endsOn)
    }

    override suspend fun stop(id: String): Promotion {
        enter("stop:$id")
        return promotions.firstOrNull { it.id == id }?.copy(stopped = true)
            ?: Promotion(id, "Unknown", "percent", 10, today, today, stopped = true)
    }

    override suspend fun delete(id: String) { enter("delete:$id") }
}
