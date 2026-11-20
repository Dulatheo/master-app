import Combine
import Foundation

/// The "New appointment" sheet: the free times it offers, the service catalog, the promotions that apply
/// to the chosen date, and the save. The form's fields stay in the View. The bookings themselves are
/// created by NewAppointmentStore.
/// What closing "Add service" led to.
enum AddedServiceOutcome: Equatable {
    /// Nothing was added: nothing was saved.
    case unchanged
    /// The profile was saved; [selectable] is the added service in the refreshed catalog, if it is there.
    case saved(selectable: MockService?)
    /// The save failed; the services were rolled back and the reason is in the shared error alert.
    case failed
}

@MainActor
final class NewAppointmentViewModel: ObservableObject {
    private let store: NewAppointmentStore
    private let schedule: ScheduleStore
    private let promotionsStore: PromotionsStore
    private let profile: ProfileStore
    private var storeChanges: AnyCancellable?
    private var scheduleChanges: AnyCancellable?
    private var promotionsChanges: AnyCancellable?

    init(store: NewAppointmentStore, schedule: ScheduleStore, promotions: PromotionsStore, profile: ProfileStore) {
        self.store = store
        self.schedule = schedule
        self.promotionsStore = promotions
        self.profile = profile
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        scheduleChanges = schedule.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        promotionsChanges = promotions.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var isRemote: Bool { store.isRemote }
    var catalog: [MockService] { store.catalog }

    /// The profile's services, read when "Add service" opens to tell later what it added.
    var profileServices: [MockService] { profile.draft.services }

    /// "Add service" appends to the profile draft; this persists it. [before] is the services when the sheet opened.
    func saveAddedService(before: [MockService]) async -> AddedServiceOutcome {
        guard let added = profile.draft.services.first(where: { new in !before.contains { $0.id == new.id } }) else { return .unchanged }
        if await profile.save(profile.draft) {
            return .saved(selectable: catalog.first { $0.id == added.id })
        }
        profile.draft.services = before
        return .failed
    }

    /// Promotions a visit on [date] can use.
    func promotions(on date: Date) -> [Promotion] { promotionsStore.promotions(on: date) }
    var allPromotions: [Promotion] { promotionsStore.promotions }
    func loadPromotions() async { await promotionsStore.load() }

    /// Free starts of a visit: what the server last answered, or the local calculation in the mock session.
    func availableStarts(on date: Date, minutes: Int, buffer: Int) -> [Date] {
        if isRemote { return schedule.cachedStarts(on: date, minutes: minutes, buffer: buffer) }
        return schedule.availableStarts(on: date, minutes: minutes, buffer: buffer)
    }

    func loadAvailability(on date: Date, minutes: Int, buffer: Int) async {
        await schedule.loadAvailability(on: date, minutes: minutes, buffer: buffer)
    }

    /// The first day within 60 days after [date] that has a free start, or nil.
    func nextDayWithSlots(after date: Date, minutes: Int, buffer: Int) async -> Date? {
        for offset in 1...60 {
            guard let day = BookingCalendar.calendar.date(byAdding: .day, value: offset, to: date) else { continue }
            if isRemote { await schedule.loadAvailability(on: day, minutes: minutes, buffer: buffer) }
            if !availableStarts(on: day, minutes: minutes, buffer: buffer).isEmpty { return day }
        }
        return nil
    }

    /// Saves one booking. False when the save failed or the time is no longer free; the reason is in the shared error alert.
    func create(client: Client, services: [BookingService], start: Date, note: String, remindClient: Bool, bufferMinutes: Int,
                discount: BookingDiscountChoice?, reminderLead: ReminderLead? = nil) async -> Bool {
        await store.saveBookings(client: client, services: services, starts: [start], note: note, remindClient: remindClient,
                                 bufferMinutes: bufferMinutes, discount: discount, reminderLead: reminderLead)
    }
}
