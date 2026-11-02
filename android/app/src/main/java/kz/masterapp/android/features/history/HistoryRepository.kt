package kz.masterapp.android.features.history

import kz.masterapp.core.*

/** Appointment history in feature terms. */
interface HistoryRepository {
    /** One page of past visits; [cursor] null is the first page. */
    suspend fun page(period: HistoryPeriod, filter: HistoryFilter, cursor: String?): HistoryPage
}

class ApiHistoryRepository(private val api: Api) : HistoryRepository {
    override suspend fun page(period: HistoryPeriod, filter: HistoryFilter, cursor: String?): HistoryPage =
        api.history(period.name.lowercase(), filter.name.lowercase(), cursor)
}
