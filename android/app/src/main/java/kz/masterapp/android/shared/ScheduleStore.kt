package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kz.masterapp.android.features.schedule.ScheduleRepository
import kz.masterapp.core.*
import java.time.LocalDate

/** Quick-create sheet state over the calendar timeline; [day] stays fixed while the sheet is open. */
data class TimelineDraft(
    val day: String, val start: Int, val minutes: Int = 60,
    val client: Client? = null, val clientIsNew: Boolean = false,
    /** The visit's services in the order they were picked. */
    val serviceIds: List<String> = emptyList(), val open: String? = null,
) {
    val end: Int get() = start + minutes
    /** Every service takes at least 5 minutes, so a visit can't be shorter than that per service. */
    val minimumMinutes: Int get() = maxOf(15, 5 * serviceIds.size)
    val isLongEnough: Boolean get() = minutes >= minimumMinutes

    companion object {
        /**
         * Each service's length in a visit of [total] minutes. The services keep their own lengths and
         * the last ones absorb a duration changed in the sheet (each keeps at least 5 minutes).
         */
        fun lengths(minutes: List<Int>, total: Int): List<Int> {
            val result = minutes.map { maxOf(5, it) }.toMutableList()
            if (result.isEmpty()) return result
            var difference = total - result.sum()
            if (difference > 0) result[result.lastIndex] += difference
            for (index in result.indices.reversed()) {
                if (difference >= 0) break
                val cut = minOf(-difference, result[index] - 5)
                result[index] -= cut
                difference += cut
            }
            return result
        }
    }
}

/** Where the calendar dots of each master are kept between launches. */
interface MarkedDaysCache {
    fun read(masterId: String): Set<String>
    fun write(masterId: String, days: List<String>)
    fun delete(masterId: String)
}

/**
 * The days of the schedule, shared by Home, the Schedule tab and the timeline: which days are loaded,
 * the day that failed, the closed days, the calendar dots, the selected day and the quick-create draft
 * with the block that glows after a create. [repository] is null without an `Api`. Home and the marked
 * days are read by the session, which passes them to [applyHome] and [applyMarked]; the rows go to
 * [bookings] unchanged. [profile] is the master's profile from the session.
 */
class ScheduleStore(
    private val requests: RequestCoordinator,
    private val repository: ScheduleRepository?,
    private val bookings: BookingsStore,
    private val profile: () -> Profile?,
    private val marks: MarkedDaysCache,
) {
    /** Dates with a scheduled visit, drawn as calendar dots. Cached per master. */
    var markedDays by mutableStateOf<Set<String>>(emptySet()); private set
    private var loadedDays by mutableStateOf<Set<String>>(emptySet())
    /** A day whose request failed. Until then a day missing from the loaded days is still loading. */
    var dayLoadFailed by mutableStateOf<String?>(null); private set
    private var dayJob: Job? = null
    private var dayGeneration = 0
    /** The day Home and the Schedule share; a save reloads it. */
    var activeDay: String? = null; private set
    private var changedDays = emptySet<String>()
    /** True once [loadClosedDays] was answered, so that a save reads the closed days again. */
    var closedLoaded = false; private set
    /** True after the first Home answer; before it a day answer or a closed-days answer has nowhere to go. */
    private var homeLoaded = false
    /** The closed days in the order the answers brought them. */
    var closedDays by mutableStateOf<List<String>>(emptyList()); private set
    /** The day shown on the Schedule tab. */
    var scheduleDay by mutableStateOf(today().toString())
    var timelineDraft by mutableStateOf<TimelineDraft?>(null); private set
    /** A just-created timeline block glows for a moment. */
    var timelineHighlight by mutableStateOf<String?>(null); private set

    private val connected: ScheduleRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    // Reads

    fun hasLoadedDay(day: String) = day in loadedDays

    fun selectHomeDay(day: String) {
        activeDay = day
        if (day != today().toString() || !hasLoadedDay(day)) ensureDay(day)
    }

    fun ensureDay(day: String): Job? {
        val repo = repository ?: return null
        activeDay = day
        val generation = ++dayGeneration
        if (day !in loadedDays) dayLoadFailed = null
        dayJob?.cancel()
        return requests.scope.launch {
            try { applyDay(requests.read("day:$day") { repo.day(day) }) }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (generation == dayGeneration) { dayLoadFailed = day; requests.report(e) } }
        }.also { dayJob = it }
    }

    fun loadClosedDays() {
        val repo = repository ?: return
        requests.scope.launch {
            try { applyClosed(requests.read("closed-days") { repo.closedDays() }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
        }
    }

    // Saves

    /** The reload brings the new state; there is no banner. */
    fun setDayClosed(day: String, closed: Boolean) = requests.write({ connected.setDayClosed(day, closed) })

    /** The day is read again by the reload that follows the save. */
    fun markForRefresh(day: String) { changedDays = changedDays + day }

    // Timeline draft

    /** Tap on a free spot: 60 minutes by default, not past closing. */
    fun openTimelineDraft(day: String, start: Int) {
        val end = profile()?.workRange(LocalDate.parse(day))?.let { it.last + 1 } ?: (start + 60)
        timelineDraft = TimelineDraft(day, start, minutes = (end - start).coerceIn(15, 60))
    }

    fun updateTimelineDraft(change: (TimelineDraft) -> TimelineDraft) { timelineDraft?.let { timelineDraft = change(it) } }

    fun closeTimelineDraft() { timelineDraft = null }

    fun highlightTimeline(id: String) {
        timelineHighlight = id
        requests.scope.launch { delay(2600); if (timelineHighlight == id) timelineHighlight = null }
    }

    // Updates from the session

    /** The day half of the Home answer. */
    fun applyHome(page: HomePage) {
        closedDays = closedDaysAfter(closedDays, page.day, page.closed)
        bookings.applyHome(page.day, page.events)
        loadedDays = loadedDays + page.day
        homeLoaded = true
    }

    /** A day answer; dropped entirely before the first Home answer. */
    fun applyDay(page: DayPage) {
        if (!homeLoaded) return
        closedDays = closedDaysAfter(closedDays, page.day, page.closed)
        bookings.applyDay(page.day, page.events)
        loadedDays = loadedDays + page.day
    }

    /** The closed days replace the list only after Home; the save reload reads them again either way. */
    fun applyClosed(days: List<String>) {
        if (homeLoaded) closedDays = days
        closedLoaded = true
    }

    fun applyMarked(days: List<String>, masterId: String) {
        markedDays = days.toSet()
        marks.write(masterId, days)
    }

    // The reload after a save

    /** Forgets the days that are not visible and returns those to read again, besides [homeDay]. */
    fun beginSaveRefresh(homeDay: String): List<String> {
        val visible = setOfNotNull(homeDay, activeDay) + changedDays
        loadedDays = loadedDays.intersect(visible)
        return visible.filter { it != homeDay }
    }

    /** Reads a day inside a save, without the read rules. */
    suspend fun dayDuringSave(day: String): DayPage = connected.day(day)

    suspend fun closedDaysDuringSave(): List<String> = connected.closedDays()

    /** The save reload succeeded as a whole. */
    fun finishSaveRefresh() { changedDays = emptySet() }

    // Sign-out

    fun showCachedMarks(masterId: String) { markedDays = marks.read(masterId) }

    /** Logout deletes the cached dots; a 401 sign-out keeps them. */
    fun forgetMarks(masterId: String) = marks.delete(masterId)

    /** Sign-out: no day, dot or closed day of this master stays. The draft and the highlight do. */
    fun reset() {
        dayJob?.cancel()
        markedDays = emptySet()
        loadedDays = emptySet(); dayLoadFailed = null; activeDay = null; changedDays = emptySet()
        closedDays = emptyList(); closedLoaded = false; homeLoaded = false
    }
}

private fun closedDaysAfter(days: List<String>, day: String, closed: Boolean) = days.filter { it != day } + if (closed) listOf(day) else emptyList()
