package kz.masterapp.android.support

import kz.masterapp.android.features.reports.ReportsRepository
import kz.masterapp.core.*
import java.time.YearMonth

/** An in-memory report repository that can fail; a month without a page answers empty, as the server does. */
class FakeReportsRepository : ReportsRepository {
    var today = "2026-11-04"
    val pages = mutableMapOf<String, ReportMonth>()
    var fails: ApiFailure? = null
    val calls = mutableListOf<String>()

    fun empty(month: String) = ReportMonth(month, today, 0, 0, 0, 0,
        (5L downTo 0L).map { ReportTrendPoint(YearMonth.parse(month).minusMonths(it).toString(), 0) },
        ReportVisits(0, 0, 0, 0, 0), ReportLoad(List(7) { 0 }, null), ReportClients(0, 0, if (month == today.take(7)) 0 else null), emptyList())

    override suspend fun month(month: String?): ReportMonth {
        val key = month ?: today.take(7)
        calls.add(key)
        fails?.let { throw it }
        return pages[key] ?: empty(key)
    }
}
