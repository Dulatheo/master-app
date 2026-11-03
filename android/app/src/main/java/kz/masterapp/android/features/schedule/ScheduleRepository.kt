package kz.masterapp.android.features.schedule

import kz.masterapp.core.*

/** The master's schedule in feature terms: one day, the closed days and breaks. Home and the marked days stay with the session. */
interface ScheduleRepository {
    suspend fun day(day: String): DayPage
    suspend fun closedDays(): List<String>
    suspend fun setDayClosed(day: String, closed: Boolean)
    /** Creates a break and returns its id. */
    suspend fun createBreak(start: String, minutes: Int): String
}

class ApiScheduleRepository(private val api: Api) : ScheduleRepository {
    override suspend fun day(day: String): DayPage = api.day(day)
    override suspend fun closedDays(): List<String> = api.closedDays()
    override suspend fun setDayClosed(day: String, closed: Boolean) { api.closeDay(day, closed) }
    override suspend fun createBreak(start: String, minutes: Int): String = api.createBreak(start, minutes).id
}
