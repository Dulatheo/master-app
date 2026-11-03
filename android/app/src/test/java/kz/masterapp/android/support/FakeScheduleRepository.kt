package kz.masterapp.android.support

import kz.masterapp.android.features.schedule.ScheduleRepository
import kz.masterapp.android.shared.MarkedDaysCache
import kz.masterapp.core.*

/** An in-memory schedule repository that records its calls and can fail. */
class FakeScheduleRepository : ScheduleRepository {
    /** What the "server" answers for each day. */
    var days: Map<String, DayPage> = emptyMap()
    var closed: List<String> = emptyList()
    var createdBreakId = "break-1"
    var fails = false
    /** "day:D", "closedDays", "close:D:true", "break:START:MINUTES" in call order. */
    val calls = mutableListOf<String>()

    private fun record(call: String) {
        calls.add(call)
        if (fails) throw ApiFailure(status = 500)
    }

    override suspend fun day(day: String): DayPage { record("day:$day"); return days[day] ?: DayPage(day) }
    override suspend fun closedDays(): List<String> { record("closedDays"); return closed }
    override suspend fun setDayClosed(day: String, closed: Boolean) = record("close:$day:$closed")
    override suspend fun createBreak(start: String, minutes: Int): String { record("break:$start:$minutes"); return createdBreakId }
}

/** The calendar dots cache in memory. */
class FakeMarkedDaysCache : MarkedDaysCache {
    val stored = mutableMapOf<String, List<String>>()
    override fun read(masterId: String): Set<String> = stored[masterId].orEmpty().toSet()
    override fun write(masterId: String, days: List<String>) { stored[masterId] = days }
    override fun delete(masterId: String) { stored.remove(masterId) }
}
