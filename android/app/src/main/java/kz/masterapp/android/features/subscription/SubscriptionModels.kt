package kz.masterapp.android.features.subscription

import kz.masterapp.core.SubscriptionPlan
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.roundToInt

/** What the Subscription screen and the More row show (the same rules as iOS `SubscriptionPlan.status`). */
enum class SubscriptionStatus {
    Free, Trial, Active, Canceled, Expired;

    /** Premium features work. */
    val isRunning: Boolean get() = this == Trial || this == Active || this == Canceled
    /** Nothing runs: tapping the More row opens the paywall. */
    val isLocked: Boolean get() = !isRunning
}

val SubscriptionPlan.status: SubscriptionStatus get() = when (tier) {
    "trial", "premium" -> when {
        // A running period the master turned off in the store keeps working until it ends.
        !autoRenew -> SubscriptionStatus.Canceled
        tier == "trial" -> SubscriptionStatus.Trial
        else -> SubscriptionStatus.Active
    }
    "expired" -> SubscriptionStatus.Expired
    else -> SubscriptionStatus.Free
}

/** Month or year, read from the store product; null when the product does not say. */
val SubscriptionPlan.period: PremiumPeriod? get() = productId?.let(PremiumPeriod::fromProductId)

enum class PremiumPeriod(
    /** The base plan of the Google Play subscription [PlayPremiumCatalog.PRODUCT_ID]. */
    val basePlanId: String,
) {
    Year("yearly"), Month("monthly");

    val other: PremiumPeriod get() = if (this == Year) Month else Year

    companion object {
        fun fromProductId(productId: String): PremiumPeriod? {
            val id = productId.lowercase()
            return when {
                "year" in id || "annual" in id -> Year
                "month" in id -> Month
                else -> null
            }
        }
    }
}

/** One plan's price from the store, formatted in the store's currency. */
class PremiumOffer(
    val period: PremiumPeriod,
    val price: BigDecimal,
    /** The store gives this account the first month free on this plan. */
    val hasFreeTrial: Boolean,
    /** Formats an amount in the store's currency, without kopecks when there are none. */
    val format: (BigDecimal) -> String,
) {
    val displayPrice: String get() = format(price)
    override fun equals(other: Any?) = other is PremiumOffer && other.period == period && other.price.compareTo(price) == 0 && other.hasFreeTrial == hasFreeTrial
    override fun hashCode() = period.hashCode() * 31 + price.stripTrailingZeros().hashCode()
}

/** The paywall's prices: both plans. */
data class PremiumOffers(val month: PremiumOffer, val year: PremiumOffer) {
    fun offer(period: PremiumPeriod) = if (period == PremiumPeriod.Year) year else month

    /** Twelve monthly payments: what the yearly plan is compared with. */
    val twelveMonths: String get() = month.format(month.price * BigDecimal(12))
    /** The yearly price spread over twelve months, rounded to whole units. */
    val yearPerMonth: String get() = year.format(year.price.divide(BigDecimal(12), 0, RoundingMode.HALF_UP))
    /** Whole percent the yearly plan saves against twelve months; null when it saves nothing. */
    val yearSavingPercent: Int? get() {
        val full = month.price * BigDecimal(12)
        if (full.signum() <= 0) return null
        val percent = ((1 - year.price.toDouble() / full.toDouble()) * 100).roundToInt()
        return percent.takeIf { it > 0 }
    }
}

/** The seven Premium features, in the paywall's order, as localization keys. */
enum class PremiumFeature(val titleKey: String, val detailKey: String) {
    Reminders("premium.feature.reminders", "premium.feature.remindersDetail"),
    Report("premium.feature.report", "premium.feature.reportDetail"),
    Promotions("premium.feature.promotions", "premium.feature.promotionsDetail"),
    Discounts("premium.feature.discounts", "premium.feature.discountsDetail"),
    Groups("premium.feature.groups", "premium.feature.groupsDetail"),
    Workplaces("premium.feature.workplaces", "premium.feature.workplacesDetail"),
    Branding("premium.feature.branding", "premium.feature.brandingDetail"),
}

object SubscriptionFormat {
    private fun locale(language: String) = Locale.forLanguageTag(language)

    /** "16 декабря 2026". */
    fun date(date: ZonedDateTime, language: String): String = date.format(DateTimeFormatter.ofPattern("d MMMM yyyy", locale(language)))

    /** "16 декабря" when it is this year, else with the year (the More row is short). */
    fun shortDate(date: ZonedDateTime, language: String, now: ZonedDateTime = ZonedDateTime.now(date.zone)): String =
        if (date.year == now.year) date.format(DateTimeFormatter.ofPattern("d MMMM", locale(language))) else date(date, language)

    /** The server's ISO timestamp in the phone's zone; null when absent or unreadable. */
    fun parse(iso: String?, zone: ZoneId = ZoneId.systemDefault()): ZonedDateTime? =
        iso?.let { runCatching { Instant.parse(it).atZone(zone) }.getOrNull() }
}
