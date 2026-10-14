package kz.masterapp.core

import org.junit.Test
import java.time.Instant
import kotlin.test.assertEquals

class HistoryTest {
    private val now = Instant.parse("2026-10-14T07:00:00Z") // 12:00 in Almaty
    private fun event(id: String, daysAgo: Long, minute: Int, price: Long, status: String = "scheduled", kind: String = "booking"): Event {
        val start = startAt(now.atZone(masterZone).toLocalDate().minusDays(daysAgo), minute)
        return Event(id, kind, start = start, end = startAt(now.atZone(masterZone).toLocalDate().minusDays(daysAgo), minute + 60),
            services = listOf(Service(name = "Cut", priceMinor = price)), status = status)
    }

    @Test fun historyKeepsOnlyFinishedAndCancelledPastBookings() {
        val events = listOf(
            event("done", 0, 600, 600000), event("running", 0, 11 * 60 + 30, 500000), event("future", -1, 600, 500000),
            event("pending", 1, 600, 500000, "pending"), event("break", 1, 840, 0, kind = "break"),
            event("cancelled", 2, 600, 900000, "cancelled"), event("cancelledFuture", -2, 600, 900000, "cancelled"),
            event("older", 10, 600, 1200000), event("oldest", 60, 600, 1500000),
        )
        val week = appointmentHistory(events, HistoryPeriod.WEEK, now)
        assertEquals(listOf("done", "cancelled"), week.map { it.id })
        assertEquals(600000, historyRevenue(week))
        assertEquals(listOf("cancelled"), week.filter { it.matches(HistoryFilter.CANCELLED) }.map { it.id })
        assertEquals(listOf("done"), week.filter { it.matches(HistoryFilter.DONE) }.map { it.id })
        assertEquals(listOf("done", "cancelled", "older"), appointmentHistory(events, HistoryPeriod.MONTH, now).map { it.id })
        val all = appointmentHistory(events, HistoryPeriod.ALL, now)
        assertEquals(listOf("done", "cancelled", "older", "oldest"), all.map { it.id })
        assertEquals(3300000, historyRevenue(all))
    }

    @Test fun noShowsStayInHistoryWithoutRevenue() {
        val events = listOf(event("done", 0, 600, 600000), event("missed", 1, 600, 500000, "no_show"),
            event("missedFuture", -1, 600, 500000, "no_show"), event("cancelled", 2, 600, 900000, "cancelled"))
        val week = appointmentHistory(events, HistoryPeriod.WEEK, now)
        assertEquals(listOf("done", "missed", "cancelled"), week.map { it.id })
        assertEquals(600000, historyRevenue(week))
        assertEquals(listOf("missed"), week.filter { it.matches(HistoryFilter.NO_SHOW) }.map { it.id })
        assertEquals(listOf("done"), week.filter { it.matches(HistoryFilter.DONE) }.map { it.id })
    }
}
