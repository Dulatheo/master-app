package kz.masterapp.android.shared

import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

/** The timeline's time rules: the work range, regular breaks, conflicts in stored order and the first free start. */
class TimelineSlotsTest {
    // A Monday and a Saturday far in the future, so that nothing is in the past.
    private val monday = LocalDate.of(2031, 3, 3)
    private val saturday = LocalDate.of(2031, 3, 8)
    private val profile = Profile()

    private fun row(id: String, kind: String, from: Int, to: Int, name: String = "", status: String = "scheduled", date: LocalDate = monday) =
        Event(id, kind, clientName = name, start = startAt(date, from), end = startAt(date, to), status = status)

    @Test fun theWorkRangeIsTheDaysHoursAndNullOnADayOff() {
        assertEquals(540 until 1080, profile.workRange(monday))
        assertNull(profile.workRange(saturday))
    }

    @Test fun theClassicLunchIsTheRegularBreak() {
        assertEquals(listOf(780 until 840), profile.regularBreaks(monday))
        assertTrue(profile.copy(hours = Hours(breakStart = 0, breakEnd = 0)).regularBreaks(monday).isEmpty())
    }

    @Test fun conflictsListTheRowsInStoredOrderThenTheRegularBreaks() {
        val rows = listOf(
            row("a", "booking", 660, 720, "Anna"),
            row("b", "break", 600, 630),
            row("c", "booking", 630, 675, "Bela"),
        )
        assertEquals(listOf("Anna 11:00–12:00", "break 10:00–10:30", "Bela 10:30–11:15"),
            timelineConflicts(rows, profile, monday.toString(), 600, 720, "break"))
        assertEquals(listOf("Anna 11:00–12:00", "break 13:00–14:00"),
            timelineConflicts(rows, profile, monday.toString(), 700, 800, "break"))
    }

    @Test fun cancelledRowsAndOtherDaysDoNotConflict() {
        val rows = listOf(
            row("a", "booking", 600, 660, "Anna", status = "cancelled"),
            row("b", "booking", 600, 660, "Bela", date = monday.plusDays(1)),
        )
        assertTrue(timelineConflicts(rows, profile, monday.toString(), 600, 660, "break").isEmpty())
    }

    @Test fun theFirstFreeHourStartsAtNoonAndSkipsBusyTimeAndTheLunch() {
        assertEquals(720, firstFreeTimelineStart(emptyList(), profile, monday.toString()))
        val rows = listOf(row("a", "booking", 720, 780, "Anna"))
        assertEquals(840, firstFreeTimelineStart(rows, profile, monday.toString()))
    }

    @Test fun withoutAFreeHourTheFirstFreeQuarterIsTaken() {
        val rows = listOf(row("a", "booking", 540, 1065, "Anna"))
        assertEquals(1065, firstFreeTimelineStart(rows, profile, monday.toString()))
    }

    @Test fun aDayOffHasNoFreeStart() {
        assertNull(firstFreeTimelineStart(emptyList(), profile, saturday.toString()))
    }
}
