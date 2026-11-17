import Foundation

/// The master's Jazu Premium plan as the server reports it (`GET /v1/subscription`). The server decides
/// alone: the app shows this and locks what the API refuses.
struct SubscriptionPlan: Decodable, Equatable {
    enum Tier: String, Decodable { case free, trial, premium, expired }
    enum Store: String, Decodable { case apple, google }

    var tier: Tier
    /// When the master first subscribed; nil on Free.
    var startedAt: Date?
    /// When the paid or free period ends (or ended); nil on Free.
    var expiresAt: Date?
    /// Whether the store charges again at `expiresAt`.
    var autoRenew: Bool
    var store: Store?
    var productId: String?
    /// Automatic WhatsApp reminders sent this calendar month against the monthly limit; nil from a server that
    /// does not count them.
    var reminders: ReminderUsage?

    static let free = SubscriptionPlan(tier: .free, startedAt: nil, expiresAt: nil, autoRenew: false, store: nil, productId: nil)

    var status: SubscriptionStatus {
        switch tier {
        case .free: return .free
        case .expired: return .expired
        case .trial, .premium:
            // A running period the master turned off in the store keeps working until it ends.
            if !autoRenew { return .canceled }
            return tier == .trial ? .trial : .active
        }
    }

    /// Month or year, read from the store product; nil when the product does not say.
    var period: PremiumPeriod? { productId.flatMap(PremiumPeriod.init(productId:)) }
}

/// Reminders counted this month (Kazakhstan time), as the server counts them against the limit.
struct ReminderUsage: Decodable, Equatable {
    var used: Int
    var limit: Int

    var isFull: Bool { used >= limit }
    /// How far along the month's limit, from 0 to 1.
    var fraction: Double { limit > 0 ? min(1, Double(used) / Double(limit)) : 0 }
}

/// What the Subscription screen and the More row show.
enum SubscriptionStatus: Equatable {
    case free, trial, active, canceled, expired

    /// Premium features work.
    var isRunning: Bool { self == .trial || self == .active || self == .canceled }
    /// Nothing runs: tapping the More row opens the paywall.
    var isLocked: Bool { !isRunning }
}

enum PremiumPeriod: String, CaseIterable, Identifiable {
    case year, month
    var id: String { rawValue }

    /// The App Store products (App Store Connect → Subscriptions, one group).
    var appleProductID: String {
        switch self {
        case .month: return "me.jazu.app.premium.monthly"
        case .year: return "me.jazu.app.premium.yearly"
        }
    }

    init?(productId: String) {
        let id = productId.lowercased()
        if id.contains("year") || id.contains("annual") { self = .year } else if id.contains("month") { self = .month } else { return nil }
    }

    var other: PremiumPeriod { self == .year ? .month : .year }
}

/// One plan's price from the store, formatted in the store's currency.
struct PremiumOffer: Equatable {
    var period: PremiumPeriod
    var price: Decimal
    /// The store gives the first month free on this plan (an introductory free trial is set up for it).
    var hasFreeTrial: Bool
    /// Formats an amount in the store's currency, without kopecks when there are none.
    var format: (Decimal) -> String

    var displayPrice: String { format(price) }

    static func == (lhs: PremiumOffer, rhs: PremiumOffer) -> Bool { lhs.period == rhs.period && lhs.price == rhs.price && lhs.hasFreeTrial == rhs.hasFreeTrial }
}

/// The paywall's prices: both plans, or nil while they load.
struct PremiumOffers: Equatable {
    var month: PremiumOffer
    var year: PremiumOffer

    func offer(_ period: PremiumPeriod) -> PremiumOffer { period == .year ? year : month }

    /// Twelve monthly payments: what the yearly plan is compared with.
    var twelveMonths: String { month.format(month.price * 12) }
    /// The yearly price spread over twelve months, rounded to whole units.
    var yearPerMonth: String {
        var value = year.price / 12, rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return year.format(rounded)
    }
    /// Whole percent the yearly plan saves against twelve months; nil when it saves nothing.
    var yearSavingPercent: Int? {
        let full = month.price * 12
        guard full > 0 else { return nil }
        let percent = Int(((1 - NSDecimalNumber(decimal: year.price / full).doubleValue) * 100).rounded())
        return percent > 0 ? percent : nil
    }
}

/// The seven Premium features, in the paywall's order.
enum PremiumFeature: CaseIterable, Identifiable {
    case reminders, report, promotions, discounts, groups, workplaces, branding
    var id: Self { self }

    var title: String {
        switch self {
        case .reminders: return L("premium.feature.reminders")
        case .report: return L("premium.feature.report")
        case .promotions: return L("premium.feature.promotions")
        case .discounts: return L("premium.feature.discounts")
        case .groups: return L("premium.feature.groups")
        case .workplaces: return L("premium.feature.workplaces")
        case .branding: return L("premium.feature.branding")
        }
    }

    var detail: String {
        switch self {
        case .reminders: return L("premium.feature.remindersDetail")
        case .report: return L("premium.feature.reportDetail")
        case .promotions: return L("premium.feature.promotionsDetail")
        case .discounts: return L("premium.feature.discountsDetail")
        case .groups: return L("premium.feature.groupsDetail")
        case .workplaces: return L("premium.feature.workplacesDetail")
        case .branding: return L("premium.feature.brandingDetail")
        }
    }
}

enum SubscriptionFormat {
    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    /// "16 декабря 2026".
    static func date(_ date: Date) -> String {
        date.formatted(BookingCalendar.formatStyle.locale(locale).day().month(.wide).year())
    }

    /// "16 декабря" when it is this year, else with the year (the More row is short).
    static func shortDate(_ date: Date, now: Date = Date()) -> String {
        let calendar = BookingCalendar.calendar
        guard calendar.component(.year, from: date) == calendar.component(.year, from: now) else { return self.date(date) }
        return date.formatted(BookingCalendar.formatStyle.locale(locale).day().month(.wide))
    }
}
