import Foundation

/// Creates the session, the router, the stores and the long-lived ViewModels once. The real backend client
/// gives repositories that talk to the API; without one, everything runs on mocks (previews, tests).
/// It never publishes: views observe the object they read, not this one.
@MainActor
final class AppDependencies: ObservableObject {
    let updates: AppUpdateModel
    let session: AuthSession
    let router: AppRouter
    let registration: RegistrationFlow
    let profile: ProfileStore
    let notificationPreferences: NotificationPreferences
    let push: PushCenter
    /// The session holds its host weakly, so it is kept here.
    private let sessionHost: AppSessionHost
    let clientsStore: ClientsStore
    let promotionsStore: PromotionsStore
    let breaksStore: BreaksStore
    let bookingsStore: BookingsStore
    let scheduleStore: ScheduleStore
    let newAppointmentStore: NewAppointmentStore
    let bookingSettingsStore: BookingSettingsStore
    let historyStore: HistoryStore
    let bookingRequestsStore: BookingRequestsStore
    /// Expenses are read by their own screen only, so there is no store: each open screen gets a ViewModel over this.
    let expensesRepository: ExpensesRepository
    let clientContactRepository: ClientContactRepository
    let reminderSettings: ReminderSettingsStore
    let reportsRepository: ReportsRepository
    let subscriptionStore: SubscriptionStore
    /// It lives as long as the app does, so the quick-create draft survives a rebuild of the views.
    let scheduleViewModel: ScheduleViewModel
    let newAppointmentViewModel: NewAppointmentViewModel

    init(backend: BackendClient? = nil) {
        updates = AppUpdateModel(backend: backend)
        let session = AuthSession(backend: backend)
        self.session = session

        let router = AppRouter()
        let registration = RegistrationFlow(router: router)
        let pushRepository: PushRepository = backend.map { BackendPushRepository(backend: $0, requests: session) } ?? MockPushRepository()
        let notificationPreferences = NotificationPreferences(repository: pushRepository, requests: session)
        let profile = backend.map { ProfileStore(repository: BackendProfileRepository(backend: $0), requests: session, isRemote: true) }
            ?? ProfileStore(repository: MockProfileRepository(), requests: session, isRemote: false)

        let clients = backend.map { ClientsStore(repository: BackendClientsRepository(backend: $0, requests: session), requests: session, isRemote: true) }
            ?? ClientsStore(repository: MockClientsRepository(), requests: session, isRemote: false, seed: ClientMocks.all)

        let promotions = backend.map { PromotionsStore(repository: BackendPromotionsRepository(backend: $0, requests: session), requests: session, isRemote: true) }
            ?? PromotionsStore(repository: MockPromotionsRepository(), requests: session, isRemote: false)

        let breaks = BreaksStore()

        let bookingsRepository: BookingsRepository
        if let backend { bookingsRepository = BackendBookingsRepository(backend: backend, requests: session) } else { bookingsRepository = MockBookingsRepository() }
        // A cancelled booking leaves the requests; the stores are read from the session once it holds them.
        let bookings = BookingsStore(
            repository: bookingsRepository, requests: session, isRemote: backend != nil,
            previewIDs: Set(HomeMocks.todayAppointments.map(\.id)), breaks: breaks,
            onCancelled: { [weak session] id in
                guard let stores = session?.stores else { return }
                stores.bookingRequests.removeAfterDecision(id, hasPending: !stores.bookings.pendingBookings.isEmpty)
            })

        let scheduleRepository: ScheduleRepository
        if let backend { scheduleRepository = BackendScheduleRepository(backend: backend, requests: session) } else { scheduleRepository = MockScheduleRepository() }
        let schedule = ScheduleStore(
            repository: scheduleRepository, requests: session, isRemote: backend != nil, bookings: bookings, breaks: breaks,
            previewAppointments: backend == nil ? HomeMocks.todayAppointments : [],
            previewBreaks: backend == nil ? ScheduleMocks.todayEntries.filter(\.isBreak) : [],
            profile: profile, isOnHome: { [weak router] in router?.screen == .home })

        let newAppointment = NewAppointmentStore(
            requests: session, isRemote: backend != nil, bookings: bookings, clients: clients, breaks: breaks,
            schedule: schedule, profile: profile)

        let bookingSettings = backend.map { BookingSettingsStore(repository: BackendBookingSettingsRepository(backend: $0, requests: session), requests: session, isRemote: true, bookings: bookings) }
            ?? BookingSettingsStore(repository: MockBookingSettingsRepository(), requests: session, isRemote: false, bookings: bookings)

        let history = backend != nil
            ? HistoryStore(repository: BackendHistoryRepository(requests: session), requests: session, isRemote: true, bookings: bookings)
            : HistoryStore(repository: MockHistoryRepository(), requests: session, isRemote: false, bookings: bookings)

        let bookingRequests = backend.map { BookingRequestsStore(repository: BackendNotificationsRepository(backend: $0, requests: session), requests: session, isRemote: true, bookings: bookings) }
            ?? BookingRequestsStore(repository: MockNotificationsRepository(), requests: session, isRemote: false, bookings: bookings)

        expensesRepository = backend.map { BackendExpensesRepository(backend: $0, requests: session) } ?? MockExpensesRepository()
        clientContactRepository = backend.map { BackendClientContactRepository(backend: $0, requests: session) } ?? MockClientContactRepository()
        reminderSettings = ReminderSettingsStore(repository: backend.map { BackendReminderSettingsRepository(backend: $0, requests: session) } ?? MockReminderSettingsRepository(), requests: session)
        reportsRepository = backend == nil ? MockReportsRepository() : BackendReportsRepository(requests: session)
        let subscription = backend.map { backend in
            SubscriptionStore(repository: BackendSubscriptionRepository(backend: backend, requests: session), catalog: StoreKitPremiumCatalog(),
                              account: { [weak backend] in backend?.credential?.masterID })
        } ?? SubscriptionStore(repository: MockSubscriptionRepository(), catalog: MockPremiumCatalog())
        subscriptionStore = subscription

        self.router = router
        self.registration = registration
        self.profile = profile
        self.notificationPreferences = notificationPreferences
        let push = PushCenter(repository: pushRepository, session: session, router: router, bookings: bookings, preferences: notificationPreferences)
        self.push = push
        let host = AppSessionHost(router: router, registration: registration, profile: profile, notifications: notificationPreferences, push: push)
        sessionHost = host
        session.host = host
        clientsStore = clients
        promotionsStore = promotions
        breaksStore = breaks
        bookingsStore = bookings
        scheduleStore = schedule
        newAppointmentStore = newAppointment
        bookingSettingsStore = bookingSettings
        historyStore = history
        bookingRequestsStore = bookingRequests
        scheduleViewModel = ScheduleViewModel(schedule: schedule, newAppointment: newAppointment, bookings: bookings, breaks: breaks)
        newAppointmentViewModel = NewAppointmentViewModel(store: newAppointment, schedule: schedule, promotions: promotions, profile: profile)

        session.attach(SessionStores(
            clients: clients, promotions: promotions, breaks: breaks, bookings: bookings, schedule: schedule,
            newAppointment: newAppointment, bookingSettings: bookingSettings, history: history, bookingRequests: bookingRequests,
            subscription: subscription))
    }
}
