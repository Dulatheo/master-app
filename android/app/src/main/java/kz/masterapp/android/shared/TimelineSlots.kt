package kz.masterapp.android.shared

import kz.masterapp.core.*
import java.time.Instant
import java.time.LocalDate

// The time rules of the timeline's quick create. They take the row list in its stored order and sort nothing.

/** The working span of [date] as minutes of the day, or null on a day off. */
fun Profile.workRange(date: LocalDate): IntRange? {
    val spans = intervalsOn(date)
    if (workIntervals != null) return if (spans.isEmpty()) null else spans.minOf { it.start } until spans.maxOf { it.end }
    val weekday = date.dayOfWeek.value - 1
    return if (weekday in hours.weekdays) hours.startOn(weekday) until hours.endOn(weekday) else null
}

/** Regular breaks: gaps between work intervals, or the classic lunch break. */
fun Profile.regularBreaks(date: LocalDate): List<IntRange> {
    if (workIntervals != null) {
        val spans = intervalsOn(date).sortedBy { it.start }
        return spans.zipWithNext().mapNotNull { (a, b) -> if (a.end < b.start) a.end until b.start else null }
    }
    return if (hours.breakEnd > hours.breakStart) listOf(hours.breakStart until hours.breakEnd) else emptyList()
}

fun minuteOf(value: String): Int = instant(value).atZone(masterZone).let { it.hour * 60 + it.minute }

fun timelineIsPast(day: String, minute: Int): Boolean = instant(startAt(LocalDate.parse(day), minute)) <= Instant.now()

/** "Асем Есилбаева 10:00–11:45" / "перерыв 14:00–15:00" for everything overlapping start..end, in the order of [rows]. */
fun timelineConflicts(rows: List<Event>, profile: Profile, day: String, start: Int, end: Int, breakWord: String): List<String> {
    val date = LocalDate.parse(day)
    val result = mutableListOf<String>()
    rows.filter { it.active && dayOf(it.start) == date }.forEach { e ->
        val s = minuteOf(e.start); val f = s + e.minutes.toInt()
        if (s < end && f > start) result += (if (e.kind == "break") breakWord else e.clientName) + " ${minuteLabel(s)}–${minuteLabel(f)}"
    }
    profile.regularBreaks(date).filter { it.first < end && it.last + 1 > start }
        .forEach { result += "$breakWord ${minuteLabel(it.first)}–${minuteLabel(it.last + 1)}" }
    return result
}

/** "+": the first free hour from 12:00 (not in the past), else the first free 15 minutes. */
fun firstFreeTimelineStart(rows: List<Event>, profile: Profile, day: String): Int? {
    val range = profile.workRange(LocalDate.parse(day)) ?: return null
    val close = range.last + 1
    val candidates = (maxOf(720, range.first) until close step 15) + (range.first until minOf(720, close) step 15)
    fun free(s: Int, length: Int) = s + length <= close && !timelineIsPast(day, s) && timelineConflicts(rows, profile, day, s, s + length, "").isEmpty()
    return candidates.firstOrNull { free(it, 60) } ?: candidates.firstOrNull { free(it, 15) }
}
