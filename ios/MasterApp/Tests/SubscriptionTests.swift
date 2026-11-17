import Foundation

/// Host-side checks of Jazu Premium on iOS: the plan the server sends and what it shows, the paywall's prices,
/// terms, purchase and restore over the mock store, and the locked report a Free master gets.
@main
struct SubscriptionTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            guard let date = BackendDate.parse(string) else { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: string)) }
            return date
        }
        return decoder
    }()

    private static func plan(_ json: String) -> SubscriptionPlan {
        try! decoder.decode(SubscriptionPlan.self, from: Data(json.utf8))
    }

    @MainActor
    static func main() async {
        // The server's plan and what it shows.
        let free = plan(#"{"tier":"free","startedAt":null,"expiresAt":null,"autoRenew":false,"store":null,"productId":null}"#)
        check(free == .free && free.status == .free && free.status.isLocked, "A new master is on Free")
        let trial = plan(#"{"tier":"trial","startedAt":"2026-11-16T10:00:00.000Z","expiresAt":"2026-12-16T10:00:00.000Z","autoRenew":true,"store":"apple","productId":"me.jazu.app.premium.yearly"}"#)
        check(trial.status == .trial && trial.period == .year && trial.store == .apple && trial.startedAt != nil, "A free month is a trial of the chosen plan")
        var canceled = trial
        canceled.autoRenew = false
        check(canceled.status == .canceled && canceled.status.isRunning, "A trial turned off in the store keeps working until it ends")
        let premium = plan(#"{"tier":"premium","startedAt":null,"expiresAt":"2026-12-16T10:00:00Z","autoRenew":true,"store":"google","productId":"premium"}"#)
        check(premium.status == .active && premium.period == nil, "A Google plan without a period still runs")
        check(plan(#"{"tier":"expired","startedAt":null,"expiresAt":"2026-11-01T10:00:00Z","autoRenew":false,"store":"apple","productId":"me.jazu.app.premium.monthly"}"#).status == .expired,
              "An ended subscription is expired")
        check(PremiumPeriod(productId: "me.jazu.app.premium.monthly") == .month && PremiumPeriod.year.other == .month, "Periods come from the product id")
        check(free.reminders == nil, "A server that does not count reminders still gives a plan")
        let counted = plan(#"{"tier":"premium","startedAt":null,"expiresAt":"2026-12-16T10:00:00Z","autoRenew":true,"store":"apple","productId":null,"reminders":{"used":150,"limit":150}}"#)
        check(counted.reminders == ReminderUsage(used: 150, limit: 150) && counted.reminders?.isFull == true && counted.reminders?.fraction == 1,
              "The month's reminders come with the plan, and the limit is reached at 150")
        check(ReminderUsage(used: 30, limit: 150).fraction == 0.2 && !ReminderUsage(used: 30, limit: 150).isFull, "30 of 150 is a fifth of the limit")

        // Prices: the yearly plan against twelve months.
        let offers = MockPremiumCatalog.offers
        check(offers.yearSavingPercent == 33, "23 900 a year saves 33% against 2 990 a month")
        check(offers.twelveMonths.contains("35") && offers.twelveMonths.contains("880"), "Twelve months cost 35 880")
        check(offers.yearPerMonth.contains("1") && offers.yearPerMonth.contains("992"), "The yearly plan is 1 992 a month, rounded")

        // The store: Free, then a purchase the server confirms.
        let repository = MockSubscriptionRepository()
        let catalog = MockPremiumCatalog()
        let store = SubscriptionStore(repository: repository, catalog: catalog)
        check(store.offersTrial == false, "Nothing is offered before the plan loads")
        check(!store.isLocked, "Before the plan loads nothing is locked: the server decides")
        await store.load()
        check(store.phase == .loaded && store.status == .free && store.offersTrial, "A Free master who never subscribed gets the free month")
        check(store.isLocked, "Premium features open the paywall on Free")

        let now = BookingCalendar.calendar.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 12))!
        let paywall = PaywallViewModel(store: store, now: { now })
        check(paywall.ctaTitle == Strings.Paywall.ctaLoading && !paywall.canBuy, "Nothing can be bought while prices load")
        await paywall.load()
        check(paywall.phase == .ready && paywall.selected == .year && paywall.canBuy, "Prices load and the yearly plan is chosen")
        check(paywall.ctaTitle == Strings.Paywall.ctaTrial, "An eligible master is offered the free month")
        let firstCharge = SubscriptionFormat.shortDate(BookingCalendar.calendar.date(byAdding: .month, value: 1, to: now)!, now: now)
        check(firstCharge == SubscriptionFormat.shortDate(BookingCalendar.calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!, now: now),
              "The first charge is a month after today")
        check(paywall.terms == Strings.Paywall.termsTrial(from: firstCharge, price: Strings.Paywall.perYear(offers.year.displayPrice)),
              "The terms name the first charge after the free month")
        paywall.toggle(.report)
        check(paywall.openFeature == .report, "A feature row opens")
        paywall.toggle(.groups)
        check(paywall.openFeature == .groups, "Only one feature row is open at a time")
        paywall.toggle(.groups)
        check(paywall.openFeature == nil, "Tapping the open row closes it")
        paywall.select(.month)
        check(paywall.terms == Strings.Paywall.termsTrial(from: firstCharge, price: Strings.Paywall.perMonth(offers.month.displayPrice)), "The terms follow the chosen plan")

        // A plan without a free month set up in the store never promises one.
        catalog.freeTrial = [.year]
        let yearOnly = PaywallViewModel(store: store, now: { now })
        await yearOnly.load()
        check(yearOnly.offersTrial && yearOnly.ctaTitle == Strings.Paywall.ctaTrial, "The yearly plan keeps its free month")
        yearOnly.select(.month)
        check(!yearOnly.offersTrial && yearOnly.ctaTitle == Strings.Paywall.ctaBuy
              && yearOnly.terms == Strings.Paywall.termsPaid(Strings.Paywall.perMonth(offers.month.displayPrice)), "The monthly plan without one charges today")
        catalog.freeTrial = [.month, .year]

        catalog.result = .cancelled
        check(await paywall.purchase() == nil && paywall.errorMessage == nil, "A cancelled purchase keeps the paywall open, without an error")
        catalog.result = .pending
        check(await paywall.purchase() == nil && paywall.errorMessage == Strings.Paywall.pending, "A purchase awaiting approval says so")
        paywall.errorMessage = nil
        catalog.result = .purchased
        // The store charged, but the server has not granted Premium: no success screen, the purchase waits.
        check(await paywall.purchase() == nil && paywall.errorMessage == Strings.Paywall.pending && store.status == .free,
              "A purchase the server has not confirmed shows no success")
        paywall.errorMessage = nil
        catalog.onPurchase = { period in
            repository.current = SubscriptionPlan(tier: .trial, startedAt: now, expiresAt: now.addingTimeInterval(30 * 86_400), autoRenew: true,
                                                  store: .apple, productId: period.appleProductID)
        }
        catalog.eligible = false
        let expected = PremiumSuccess(trial: true, period: .month, price: Strings.Paywall.perMonth(offers.month.displayPrice), until: now.addingTimeInterval(30 * 86_400))
        check(await paywall.purchase() == .purchased(expected), "A purchase with the free month opens the success screen with the server's end date")
        check(store.status == .trial && store.plan?.period == .month && !store.offersTrial, "The plan is read again from the server after a purchase")
        check(repository.reported.last == StorePurchase(signedTransaction: "mock.month", signedRenewalInfo: nil), "The purchase goes to the server")
        repository.refusal = BackendError.server(409, "taken")
        check(await paywall.purchase() == nil && paywall.errorMessage == "taken", "A purchase that is another master's shows the server's reason")
        repository.refusal = nil
        paywall.errorMessage = nil

        // Restore: nothing found keeps the paywall open; a running plan closes it.
        let owned = StorePurchase(signedTransaction: "mock.owned", signedRenewalInfo: "mock.renewal")
        catalog.owned = [owned]
        check(await paywall.restore() == .done(Strings.Paywall.restored) && catalog.restoreCount == 1 && repository.reported.last == owned,
              "Restore hands the store's purchases to the server and finds the running plan")
        catalog.owned = []
        repository.current = .free
        let again = PaywallViewModel(store: store)
        await again.load()
        check(await again.restore() == .notice(Strings.Paywall.nothingToRestore), "Restore without purchases says nothing was found")
        check(again.ctaTitle == Strings.Paywall.ctaBuy, "A master who already used the free month is offered Premium only")
        catalog.fails = true
        check(await again.restore() == nil && again.errorMessage == Strings.Paywall.failed, "A store failure is shown")
        let failing = PaywallViewModel(store: store)
        await failing.load()
        check(failing.phase == .failed && failing.ctaTitle == Strings.Paywall.ctaFailed && !failing.canBuy, "Prices that fail to load block the purchase")
        catalog.fails = false

        // A failed read keeps the plan on screen; sign-out clears it.
        repository.fails = true
        await store.load()
        check(store.phase == .loaded && store.plan == .free, "A failed refresh keeps the last plan")
        store.reset()
        check(store.plan == nil && store.phase == .idle && store.trialEligibility == nil, "Sign-out clears the plan")
        await store.load()
        check(store.phase == .failed && store.status == nil, "A first read that fails shows the error state")

        // The locked report: Free gets the money figures only.
        let locked = try! decoder.decode(ReportMonth.self, from: Data(#"{"month":"2026-11","today":"2026-11-16","locked":true,"incomeMinor":120000,"expensesMinor":20000,"profitMinor":100000,"previousIncomeMinor":90000}"#.utf8))
        check(locked.locked && locked.profitMinor == 100_000 && locked.trend.isEmpty && locked.visits.done == 0, "A locked month decodes without its details")
        let reports = MockReportsRepository(seed: false, today: { "2026-11-16" })
        reports.pages["2026-11"] = locked
        let report = ReportsViewModel(repository: reports)
        await report.load()
        check(report.isLocked && !report.isEmpty, "A locked month shows its lock, not the empty state")
        let old = try! decoder.decode(ReportMonth.self, from: Data(#"{"month":"2026-11","today":"2026-11-16","incomeMinor":1,"expensesMinor":0,"profitMinor":1,"previousIncomeMinor":0,"trend":[],"visits":{"done":1,"cancelled":0,"noShow":0,"averageMinor":1,"noShowLossMinor":0},"load":{"weekdays":[0,0,0,0,0,0,1],"busiest":null},"clients":{"new":1,"returning":0,"lapsed":0},"topServices":[]}"#.utf8))
        check(!old.locked && old.visits.done == 1, "A full month without the flag is unlocked")

        // The mock session runs on Free with the mock store.
        let state = AppDependencies()
        await state.subscriptionStore.load()
        check(state.subscriptionStore.status == .free, "The mock session is on Free")
        state.session.logOut()
        check(state.subscriptionStore.plan == nil, "Sign-out resets the subscription store")
        print("SubscriptionTests passed")
    }
}
