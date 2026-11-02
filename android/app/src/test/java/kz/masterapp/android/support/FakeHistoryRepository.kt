package kz.masterapp.android.support

import kotlinx.coroutines.CompletableDeferred
import kz.masterapp.android.features.history.HistoryRepository
import kz.masterapp.core.*

/** An in-memory history repository that records its calls, can fail and can wait on a gate. */
class FakeHistoryRepository : HistoryRepository {
    data class Call(val period: HistoryPeriod, val filter: HistoryFilter, val cursor: String?)

    /** What the "server" answers for one call. */
    var pageFor: (Call) -> HistoryPage = { HistoryPage() }
    var fails = false
    /** When set, the next `page` waits for it: a read still in flight. */
    var gate: CompletableDeferred<Unit>? = null
    val calls = mutableListOf<Call>()

    override suspend fun page(period: HistoryPeriod, filter: HistoryFilter, cursor: String?): HistoryPage {
        val call = Call(period, filter, cursor)
        calls.add(call)
        val waiting = gate
        gate = null
        waiting?.await()
        if (fails) throw ApiFailure(status = 500)
        return pageFor(call)
    }
}
