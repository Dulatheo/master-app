package kz.masterapp.core

import java.time.Instant

enum class HistoryPeriod(val key: String) { WEEK("history.periodWeek"), MONTH("history.periodMonth"), ALL("history.periodAll") }
enum class HistoryFilter(val key: String) { ALL("history.filterAll"), DONE("history.filterDone"), CANCELLED("history.filterCancelled"), NO_SHOW("history.filterNoShow") }

/**
 * Past appointments only: finished confirmed visits (attended or no-show) and
 * cancellations whose start has passed, newest first. Unconfirmed requests
 * never become history.
 */
fun appointmentHistory(events: List<Event>, period: HistoryPeriod, now: Instant = Instant.now()): List<Event> {
    val today = now.atZone(masterZone).toLocalDate()
    val from = when (period) {
        HistoryPeriod.WEEK -> today.minusDays(6)
        HistoryPeriod.MONTH -> today.minusMonths(1)
        HistoryPeriod.ALL -> null
    }?.atStartOfDay(masterZone)?.toInstant()
    return events.filter { event ->
        event.kind == "booking" && when (event.status) {
            "cancelled" -> instant(event.start) <= now
            "scheduled", "no_show" -> instant(event.end) <= now
            else -> false
        } && (from == null || instant(event.start) >= from)
    }.sortedByDescending { instant(it.start) }
}

fun Event.matches(filter: HistoryFilter): Boolean = when (filter) {
    HistoryFilter.ALL -> true
    HistoryFilter.DONE -> status == "scheduled"
    HistoryFilter.CANCELLED -> status == "cancelled"
    HistoryFilter.NO_SHOW -> status == "no_show"
}

/** Only attended visits earn money; cancellations and no-shows do not. */
fun historyRevenue(events: List<Event>): Long = events.filter { it.matches(HistoryFilter.DONE) }.sumOf { it.cost }
