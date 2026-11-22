package kz.masterapp.core

import kotlinx.serialization.Serializable
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.*
import java.time.format.DateTimeFormatter
import java.util.UUID

fun newId(): String = UUID.randomUUID().toString()
// The Kazakhstan API currently supports only UTC+05:00. A fixed offset also keeps
// Android devices with pre-2024 timezone databases from scheduling an hour late.
// Extend this alongside the server contract when adding other regions.
val masterZone: ZoneId = ZoneOffset.ofHours(5)
fun today(): LocalDate = LocalDate.now(masterZone)
fun instant(value: String): Instant = OffsetDateTime.parse(value).toInstant()
fun dayOf(value: String): LocalDate = instant(value).atZone(masterZone).toLocalDate()
fun timeOf(value: String): String = instant(value).atZone(masterZone).format(DateTimeFormatter.ofPattern("HH:mm"))
fun startAt(day: LocalDate, minutes: Int): String = day.atStartOfDay(masterZone).plusMinutes(minutes.toLong()).toOffsetDateTime().format(DateTimeFormatter.ISO_OFFSET_DATE_TIME)
fun minuteLabel(minutes: Int): String = "%02d:%02d".format(minutes / 60, minutes % 60)
/** "12 000 ₸", "1 990.5 ₸": thousands separated by a space, as in the iOS app. */
fun money(minor: Long): String = java.text.DecimalFormat("#,##0.##", java.text.DecimalFormatSymbols(java.util.Locale.ROOT).apply { groupingSeparator = ' ' })
    .format(BigDecimal.valueOf(minor, 2)) + " ₸"
fun priceInput(minor: Long): String = BigDecimal.valueOf(minor, 2).stripTrailingZeros().toPlainString()
fun parsePrice(value: String): Long? = runCatching {
    BigDecimal(value.trim().replace(',', '.')).setScale(2, RoundingMode.UNNECESSARY)
        .movePointRight(2).longValueExact().takeIf { it in 0..1_000_000_000L }
}.getOrNull()
fun normalizePhone(value: String): String? {
    val digits = value.filter(Char::isDigit)
    val normalized = if (digits.length == 11 && digits.startsWith('8')) "7" + digits.drop(1) else digits
    return ("+" + normalized).takeIf { it.matches(Regex("\\+[1-9][0-9]{7,14}")) }
}

val serviceColors = listOf("#0F766E", "#2563EB", "#7C3AED", "#BE185D", "#B45309", "#15803D", "#4338CA", "#B91C1C")
fun defaultServiceColor(id: String): String = serviceColors[(id.take(2).toIntOrNull(16) ?: 0) % serviceColors.size]
@Serializable data class Service(val id: String = newId(), val name: String = "", val minutes: Int = 60, val priceMinor: Long = 0, val color: String? = null) {
    val resolvedColor: String get() = color?.takeIf { it.matches(Regex("#[0-9a-fA-F]{6}")) } ?: defaultServiceColor(id)
}
@Serializable data class Photo(val id: String = newId(), val data: String? = null)
@Serializable data class Photos(val avatar: Photo? = null)
@Serializable data class DayHours(val weekday: Int, val start: Int, val end: Int)
/** [days] overrides start..end for individual weekdays (Monday = 0). */
@Serializable data class Hours(val weekdays: List<Int> = listOf(0,1,2,3,4), val start: Int = 540, val end: Int = 1080, val breakStart: Int = 780, val breakEnd: Int = 840,
    val days: List<DayHours> = emptyList()) {
    fun startOn(weekday: Int): Int = days.firstOrNull { it.weekday == weekday }?.start ?: start
    fun endOn(weekday: Int): Int = days.firstOrNull { it.weekday == weekday }?.end ?: end
}
@Serializable data class Profile(
    val workplaces: List<Workplace>? = null, val defaultWorkplaceId: String? = null, val workIntervals: List<WorkInterval>? = null,
    val firstName: String = "", val lastName: String = "", val email: String = "", val dateOfBirth: String? = null,
    val specialization: String? = null, val experienceIndex: Int? = null,
    val city: String = "", val region: String = "", val address: String = "", val apartment: String = "", val floor: String = "", val entrance: String = "", val additionalInfo: String = "",
    val timezone: String = "Asia/Almaty", val currency: String = "KZT", val services: List<Service> = emptyList(), val hours: Hours = Hours(), val photos: Photos = Photos(),
) { val name: String get() = "$firstName $lastName".trim() }
@Serializable data class Master(val id: String, val phone: String, val profileComplete: Boolean = false, val profile: Profile = Profile())
@Serializable data class Client(
    val id: String = newId(), val name: String = "", val phone: String = "", val note: String = "", val blocked: Boolean = false,
    @kotlinx.serialization.Transient val visitCount: Int = 0, @kotlinx.serialization.Transient val lastVisitAt: String? = null,
    /** "new" / "regular" / "lapsed", decided by the server from completed visits; null when in no group. */
    @kotlinx.serialization.Transient val group: String? = null, @kotlinx.serialization.Transient val firstVisitAt: String? = null,
    /** "Персональная скидка"; read from the server, never sent with the client. */
    val discount: ClientDiscount? = null,
)
/** A percent (1–100) or a fixed sum in minor units for one client. */
@Serializable data class ClientDiscount(val kind: String, val value: Long, val note: String = "") {
    val isPercent: Boolean get() = kind == "percent"
    /** Off a visit of [totalMinor], in whole tenge and never more than the visit (as the server counts). */
    fun amountOf(totalMinor: Long): Long {
        if (totalMinor <= 0) return 0
        val raw = if (isPercent) Math.round(totalMinor * value / 100.0 / 100.0) * 100 else value
        return raw.coerceIn(0, totalMinor)
    }
}
/** What a booking was given: kept even if the client's discount changes later. */
@Serializable data class BookingDiscount(val kind: String, val value: Long, val source: String, val amountMinor: Long,
    /** The promotion's name, kept even if the promotion is later deleted. */
    val label: String? = null)
/** "Акции": a discount for all clients on visits within [startsOn, endsOn] (inclusive, the master's days). */
@Serializable data class Promotion(val id: String, val name: String, val kind: String, val value: Long, val startsOn: String, val endsOn: String,
    val stopped: Boolean = false) {
    val discount: ClientDiscount get() = ClientDiscount(kind, value)
    /** "active", "planned" or "finished" against the master's [today]. */
    fun status(today: String) = when { stopped || endsOn < today -> "finished"; startsOn > today -> "planned"; else -> "active" }
    fun covers(day: String) = !stopped && startsOn <= day && day <= endsOn
}
@Serializable data class PromotionsPage(val items: List<Promotion>, val today: String)
/** The fixed categories of Expenses, in the apps' order. The server keeps the code; the apps own copy, icon and color. */
val expenseCategories = listOf("materials", "rent", "advertising", "education", "tools", "transport", "other")
/**
 * One expense as it occurs in the month that was read ([occursOn]). A monthly one ([repeatMonthly]) has the same id in every
 * month; [stoppedOn] is the day "Stop repeating" was pressed, and its month is the last with an occurrence.
 */
@Serializable data class Expense(val id: String, val amountMinor: Long, val category: String, val note: String = "", val spentOn: String,
    val repeatMonthly: Boolean = false, val stoppedOn: String? = null, val occursOn: String = spentOn) {
    val stopped: Boolean get() = repeatMonthly && stoppedOn != null
}
@Serializable data class ExpenseCategoryTotal(val category: String, val totalMinor: Long)
/** One month ("YYYY-MM") of Expenses, newest first, with the master's today. */
@Serializable data class ExpenseMonth(val month: String, val today: String, val totalMinor: Long, val categories: List<ExpenseCategoryTotal>, val items: List<Expense>)
@Serializable data class ReportTrendPoint(val month: String, val incomeMinor: Long)
@Serializable data class ReportVisits(val done: Int, val cancelled: Int, val noShow: Int, val averageMinor: Long, val noShowLossMinor: Long)
/** The fullest three-hour slot; [weekday] 0 is Monday. */
@Serializable data class ReportBusiestSlot(val weekday: Int, val startHour: Int, val endHour: Int)
/** Completed visits per weekday, Monday first. */
@Serializable data class ReportLoad(val weekdays: List<Int>, val busiest: ReportBusiestSlot? = null)
/** [lapsed] is a count as of today, so only the current month has it. */
@Serializable data class ReportClients(val new: Int, val returning: Int, val lapsed: Int? = null)
@Serializable data class ReportService(val name: String, val color: String? = null, val count: Int, val totalMinor: Long)
/**
 * One month ("YYYY-MM") of the report, with the master's today; [trend] is six months ending with this one.
 * On Free the month is [locked]: only the money figures come back and the details decode as an empty month.
 */
@Serializable data class ReportMonth(val month: String, val today: String, val incomeMinor: Long, val expensesMinor: Long = 0, val profitMinor: Long = incomeMinor - expensesMinor,
    val previousIncomeMinor: Long = 0, val trend: List<ReportTrendPoint> = emptyList(), val visits: ReportVisits = ReportVisits(0, 0, 0, 0, 0),
    val load: ReportLoad = ReportLoad(List(7) { 0 }), val clients: ReportClients = ReportClients(0, 0), val topServices: List<ReportService> = emptyList(),
    val locked: Boolean = false)
/**
 * The master's Jazu Premium plan as the server reports it (`GET /v1/subscription`): [tier] is "free", "trial", "premium"
 * or "expired" (a subscription that ran out or was refunded). The server decides alone; the app shows this.
 */
/** [reminders] is null from a server that does not count them. */
@Serializable data class SubscriptionPlan(val tier: String = "free", val startedAt: String? = null, val expiresAt: String? = null,
    val autoRenew: Boolean = false, val store: String? = null, val productId: String? = null, val reminders: ReminderUsage? = null)
/** Automatic WhatsApp reminders this calendar month (Kazakhstan time), as the server counts them against the limit. */
@Serializable data class ReminderUsage(val used: Int, val limit: Int) {
    val isFull: Boolean get() = used >= limit
    /** How far along the month's limit, from 0 to 1. */
    val fraction: Float get() = if (limit > 0) minOf(1f, used.toFloat() / limit) else 0f
}
/** A save: [repeat] is "none", "monthly" (also resumes a stopped one) or "stopped" (keeps a monthly one stopped). */
@Serializable data class ExpenseInput(val amountMinor: Long, val category: String, val spentOn: String, val note: String, val repeat: String)
@Serializable data class PromotionInput(val name: String, val kind: String, val value: Long, val startsOn: String, val endsOn: String)
@Serializable data class ClientListItem(val id: String, val name: String, val phone: String, val note: String = "", val blocked: Boolean = false, val visitCount: Int = 0,
    val lastVisitAt: String? = null, val firstVisitAt: String? = null, val group: String? = null, val discount: ClientDiscount? = null) {
    fun asClient() = Client(id, name, phone, note, blocked, visitCount, lastVisitAt, group, firstVisitAt, discount)
}
/** Thresholds of the master's client groups ("Группы клиентов"). */
@Serializable data class ClientGroupSettings(val newDays: Int = 30, val regularVisits: Int = 3, val regularDays: Int = 90, val lapsedDays: Int = 60) {
    /** Long ago must be longer than new, or a client could be both. */
    val valid: Boolean get() = lapsedDays > newDays
    companion object {
        val Defaults = ClientGroupSettings()
        private fun options(range: IntRange, step: Int, extra: Int) = (range step step).toList().plus(range.last).plus(extra).distinct().sorted()
        /** Wheel values: steps of 1 visit or 7 days; the default and the maximum are always offered. */
        val NewOptions = options(7..90, 7, 30)
        val RegularVisitOptions = (2..12).toList()
        val RegularDayOptions = options(30..365, 7, 90)
        val LapsedOptions = options(14..365, 7, 60)
    }
}
@Serializable data class ClientGroupCounts(val all: Int = 0, val new: Int = 0, val regular: Int = 0, val lapsed: Int = 0, val blocked: Int = 0) {
    fun of(group: String) = when (group) { "new" -> new; "regular" -> regular; "lapsed" -> lapsed; "blocked" -> blocked; else -> all }
}
@Serializable data class ClientGroupsPage(val settings: ClientGroupSettings, val defaults: ClientGroupSettings = ClientGroupSettings.Defaults, val counts: ClientGroupCounts)
/** GET /clients/:id — totals over completed visits and the next visit. */
@Serializable data class ClientCardStats(val visitCount: Int = 0, val totalMinor: Long = 0, val averageMinor: Long = 0, val intervalWeeks: Int? = null,
    val topService: String? = null, val firstVisitAt: String? = null, val lastVisitAt: String? = null)
@Serializable data class ClientCardPage(val client: ClientListItem, val stats: ClientCardStats, val next: Event? = null)
@Serializable data class ClientUpdate(val name: String, val phone: String, val note: String)
data class ClientList(val items: List<Client>, val groups: ClientGroupSettings?, val counts: ClientGroupCounts?)
@Serializable data class Event(
    val id: String, val kind: String, val clientId: String? = null, val clientName: String = "", val clientPhone: String = "",
    val start: String, val end: String, val services: List<Service> = emptyList(), val note: String = "", val remindClient: Boolean = false,
    val status: String = "scheduled", val seriesId: String? = null, val workplace: Workplace? = null,
    /** When the booking or the client's request was made ("5 мин назад"), and what the client wrote. */
    val createdAt: String? = null, val customerNote: String? = null,
    val discount: BookingDiscount? = null,
    /** When the client tapped "Confirm" in the WhatsApp reminder for this visit's current time; null otherwise. */
    val clientConfirmedAt: String? = null,
    /** What a completed visit came to when the master changed it; null: services minus the discount. */
    val finalMinor: Long? = null,
) {
    /** Before the discount. */
    val fullCost: Long get() = services.sumOf { it.priceMinor }
    /** The services minus the discount, as booked. */
    val calculatedCost: Long get() = fullCost - (discount?.amountMinor ?: 0)
    /** What the client pays; every total in the app counts this. */
    val cost: Long get() = finalMinor ?: calculatedCost
    val minutes: Long get() = Duration.between(instant(start), instant(end)).toMinutes()
    /** Occupies time on the timeline: not cancelled and not a no-show. */
    val active: Boolean get() = status != "cancelled" && status != "no_show"
}
@Serializable data class BookingPage(val slug: String, val enabled: Boolean = false, val autoConfirm: Boolean = false, val clientsOnly: Boolean = false)
@Serializable data class CustomService(val id: String, val name: String)
@Serializable data class MasterNotification(val id: String, val kind: String, val createdAt: String, val readAt: String? = null, val event: Event)
@Serializable data class NotificationPage(val items: List<MasterNotification> = emptyList(), val nextCursor: String? = null, val unreadCount: Int = 0, val pendingCount: Int = 0)
@Serializable data class BookingRequestPage(val items: List<Event> = emptyList())
@Serializable data class HomePage(val master: Master, val events: List<Event> = emptyList(), val closed: Boolean = false, val day: String)
@Serializable data class DayPage(val day: String, val events: List<Event> = emptyList(), val closed: Boolean = false)
@Serializable data class MarkedDays(val days: List<String> = emptyList())
@Serializable data class ClientListPage(val items: List<ClientListItem> = emptyList(), val groups: ClientGroupSettings? = null, val counts: ClientGroupCounts? = null)
@Serializable data class EventPage(val items: List<Event> = emptyList())
@Serializable data class HistoryStats(val done: Int = 0, val cancelled: Int = 0, val revenue: Long = 0)
@Serializable data class HistoryPage(val items: List<Event> = emptyList(), val monthDone: Int = 0, val nextCursor: String? = null, val stats: HistoryStats = HistoryStats())
@Serializable data class BookingPageView(val bookingPage: BookingPage? = null, val monthDone: Int = 0)
@Serializable data class CustomServicePage(val items: List<CustomService> = emptyList())
@Serializable data class ClosedDayPage(val days: List<String> = emptyList())
@Serializable data class Workspace(val master: Master, val clients: List<Client> = emptyList(), val events: List<Event> = emptyList(), val closedDays: List<String> = emptyList(),
    val bookingPage: BookingPage? = null, val customServices: List<CustomService> = emptyList())
@Serializable data class Challenge(val challengeId: String, val expiresAt: String, val retryAfterSeconds: Int)
/** "Help & support" contacts (`GET /v1/support`); [hours] is shown as is, [pages] is the support page per app language. */
@Serializable data class SupportContacts(val whatsapp: String, val email: String, val hours: String, val pages: SupportPages)
@Serializable data class SupportPages(val ru: String, val kk: String, val en: String)
@Serializable data class AuthResponse(val token: String, val expiresAt: String, val master: Master)
@Serializable data class Session(val token: String, val expiresAt: String, val masterId: String)
@Serializable data class Availability(val starts: List<String>)
@Serializable data class BookingResult(val ids: List<String>, val seriesId: String? = null)
@Serializable data class IdResult(val id: String)
@Serializable data class ProfileResult(val profile: Profile, val profileComplete: Boolean)
@Serializable data class OkResult(val ok: Boolean = true)
/** Which events push to the master's phones; the server keeps them, both on until turned off. */
/** [confirmations]: the client confirmed a visit from the WhatsApp reminder; a server without it means on. */
@Serializable data class PushSettings(val bookingRequests: Boolean = true, val cancellations: Boolean = true, val confirmations: Boolean = true)
/** The phone a session runs on, kept on the server's session row. */
/** The "Message me" button in the clients' WhatsApp reminders; [phone] is "+7…", by default the sign-in number. */
/**
 * When the WhatsApp reminder goes out: the master's default (`GET/PUT /v1/reminder-settings`).
 * [lead] is one of [reminderLeads]; the server's `backend/src/reminder-settings.ts` explains each.
 */
@Serializable data class ReminderSettings(val lead: String = "hours2")
val reminderLeads = listOf("hours1", "hours2", "hours3", "morning", "evening", "day")
@Serializable data class ClientContact(val enabled: Boolean = false, val phone: String = "")
@Serializable data class DeviceInfo(val deviceModel: String, val osVersion: String, val appVersion: String)
@Serializable data class UnreadCount(val unreadCount: Int = 0)
@Serializable data class RequestCode(val phone: String)
@Serializable data class VerifyCode(val challengeId: String, val code: String)
@Serializable data class NewClient(val requestId: String, val client: Client)
@Serializable data class NewBooking(val requestId: String, val client: Client, val services: List<Service>, val starts: List<String>, val note: String, val remindClient: Boolean = false)
@Serializable data class NewBreak(val requestId: String, val start: String, val minutes: Int)
@Serializable data class CloseDay(val closed: Boolean)
@Serializable data class PageSetting(val enabled: Boolean? = null, val autoConfirm: Boolean? = null, val clientsOnly: Boolean? = null)

// With per-day hours the break only applies on the days it fits into.
fun validHours(h: Hours): Boolean = h.weekdays.isNotEmpty() && h.start in 0..1439 && h.end in 1..1440 && h.end > h.start &&
    h.breakStart in 0..1440 && h.breakEnd in 0..1440 && h.breakEnd >= h.breakStart &&
    h.days.size <= 7 && h.days.map { it.weekday }.toSet().size == h.days.size &&
    h.days.all { it.weekday in 0..6 && it.start in 0..1439 && it.end in 1..1440 && it.end > it.start } &&
    (h.breakEnd == h.breakStart || h.days.isNotEmpty() || (h.breakStart >= h.start && h.breakEnd <= h.end))
fun breakSlots(workspace: Workspace, day: LocalDate, minutes: Int, now: Instant = Instant.now()): List<String> {
    val profile = workspace.master.profile
    val h = profile.hours
    val weekday = day.dayOfWeek.value - 1
    if (minutes !in 5..720 || day.toString() in workspace.closedDays) return emptyList()
    val spans = if (profile.workIntervals != null) profile.intervalsOn(day).map { it.start to it.end }
        else if (weekday in h.weekdays) listOf(h.startOn(weekday) to h.endOn(weekday)) else emptyList()
    return spans.flatMap { (open, close) -> if (close - minutes < open) emptyList() else (open..close - minutes step 15).map { startAt(day, it) } }.filter { value ->
        val start = instant(value); val end = start.plusSeconds(minutes * 60L)
        start > now && workspace.events.none { it.active && start < instant(it.end) && end > instant(it.start) }
    }
}



@Serializable data class Workplace(val id: String = newId(), val name: String = "", val city: String = "", val region: String = "",
    val address: String = "", val apartment: String = "", val floor: String = "", val entrance: String = "", val additionalInfo: String = "") {
    val label: String get() = listOf(name, city, address, apartment).filter { it.isNotBlank() }.joinToString(", ")
    fun fields(p: Profile) = p.copy(city=city, region=region, address=address, apartment=apartment, floor=floor, entrance=entrance, additionalInfo=additionalInfo)
}
@Serializable data class WorkInterval(val id: String = newId(), val weekday: Int = 0, val date: String? = null, val start: Int = 540, val end: Int = 1080, val workplaceId: String)
@Serializable data class AddressImpact(val id: String, val clientId: String, val clientName: String, val start: String, val oldWorkplace: Workplace? = null, val newWorkplace: Workplace? = null)
@Serializable data class AddressPreview(val token: String, val affected: List<AddressImpact>)
fun Profile.intervalsOn(day: LocalDate): List<WorkInterval> {
    val all = workIntervals.orEmpty()
    return all.filter { it.date == day.toString() }.ifEmpty { all.filter { it.date == null && it.weekday == day.dayOfWeek.value - 1 } }.sortedBy { it.start }
}
fun Profile.workplaceAt(start: String?, minutes: Int): Workplace? {
    if (start == null) return null
    val local = instant(start).atZone(masterZone)
    val minute = local.hour * 60 + local.minute
    val interval = intervalsOn(local.toLocalDate()).firstOrNull { minute >= it.start && minute + minutes <= it.end }
    return workplaces?.firstOrNull { it.id == interval?.workplaceId }
}

/** The discount picked for a new booking: the client's own ("personal"), a promotion, or a one-off one ("custom"). */
data class VisitDiscount(val source: String, val discount: ClientDiscount, val promotion: Promotion? = null) {
    fun booked(totalMinor: Long) = BookingDiscount(discount.kind, discount.value, source, discount.amountOf(totalMinor), promotion?.name)
    companion object {
        fun promotion(promotion: Promotion) = VisitDiscount("promotion", promotion.discount, promotion)
        /** Discounts never add up: the one taking the most off wins; ties keep the personal discount, then the earlier promotion. */
        fun best(personal: ClientDiscount?, promotions: List<Promotion>, totalMinor: Long): VisitDiscount? {
            val options = listOfNotNull(personal?.let { VisitDiscount("personal", it) }) + promotions.map { promotion(it) }
            var best: VisitDiscount? = null; var bestOff = 0L
            for (option in options) { val off = option.discount.amountOf(totalMinor); if (off > bestOff) { best = option; bestOff = off } }
            return best
        }
    }
}
