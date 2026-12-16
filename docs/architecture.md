# MasterApp architecture

This document describes **how things are now** and **how they should be** (the target architecture). New code follows the target architecture. Existing code moves to it gradually, one module at a time (see "iOS migration plan" and "Android migration plan").

## Overview

```
iOS (SwiftUI) ─┐
Android (Compose) ─┼──HTTPS──▶ backend (NestJS) ──▶ PostgreSQL
web/ (client booking) ─┘                  └──▶ Supabase Auth (GoTrue): sign-in codes
```

- Clients never talk to the database directly, only through `/v1/...`.
- Staging (dev): Render (`render.yaml`) + Supabase. Debug builds of the apps point to staging.
- App environments are chosen by build type, never by a switch inside the app: iOS Debug → staging, Release (scheme `MasterApp Prod`, archives) → `https://api.jazu.me/v1`; Android `debug` → staging, `prod` and `release` → production.
- Production: Docker Compose on the VPS in Kazakhstan (`deploy/`, runbook `docs/deploy-production.md`): API, PostgreSQL, GoTrue and the WhatsApp send-SMS hook (`backend/src/sms-hook.ts`) behind Caddy at `api.jazu.me`. Personal data stays in Kazakhstan.
- UI copy for every platform: `localization/strings.json` → iOS `Localizable.xcstrings` (generator `tools/gen_localizable_xcstrings.py`); Android reads the JSON from assets at build time.
- Time: the backend computes working dates in the master's stored time zone (`Asia/Almaty` for every Kazakhstan master); the apps compute them in Kazakhstan time (iOS — `Asia/Almaty` via `BookingCalendar`, Android — UTC+5). Never use the phone's time zone for business logic.
- Country: each master has a server-owned `masters.country` (`KZ`, `US`, `CA`; every existing master is `KZ`). `backend/src/countries.ts` maps it to the currency and the allowed time zones, and profile saves store the country's currency and an allowed zone whatever the client sends. Kazakhstan is unchanged: `Asia/Almaty` and `KZT`. Money is stored in minor units; the country's `moneyStep` decides the precision: whole tenge in Kazakhstan (amount discounts, expenses and a visit's final amount must be multiples of 100; service prices were never checked; percent discounts and the report's average check round to whole tenge), cents in the US and Canada. The API enforces it; the database only checks bounds. Reports, expenses, push, client reminders and WhatsApp replies take the stored profile zone if it is one `countries.ts` knows (any country's allowed zones), else the country's default (`masterTimezone`, `masterTimezoneSql` in `countries.ts`, the same rule in code and SQL); the monthly reminder limit counts the master's own calendar month. The schedule and the booking page (`workspace.ts`, `customer-booking.ts`) use `timezoneFor`, which also requires the zone to be allowed for the country; the two agree for every profile saved since countries were added. The support contacts (`support.ts`) are still Kazakhstan's.

## Backend

**Current (and staying this way):**

```
backend/src/
  main.ts             startup
  app.ts              all controllers (thin: route → service call) and app assembly
  config.ts           configuration from env
  database.ts         pg pool
  auth.ts             master sign-in: codes, sessions, SessionGuard
  account-deletion.ts Master account deletion: confirmation code (the sign-in OTP: GoTrue, WhatsApp in production), request limits and open codes shared with sign-in, data removal (AccountDeletionService)
  customer-auth.ts    booking-site client sign-in: cookie session, CSRF, Origin check
  session-vault.ts    server-side encryption of GoTrue tokens
  workspace.ts        master data: clients, bookings, schedule, history, promotions
  customer-booking.ts public booking by link
  schemas.ts, discounts.ts, workplaces.ts, client-groups.ts, ...  schemas and domain rules
  expenses.ts         Expenses: the master's expenses by month, monthly repeats (ExpensesService)
  reports.ts          Monthly report: money, visits, workload, clients, top services; derived, nothing stored (ReportsService)
  push.ts             Push notifications: devices per session, the master's push settings, sending the inbox events after commit (PushService); see docs/push-notifications.md
  client-reminders.ts WhatsApp reminders to clients two hours before a visit: a minute job started in main.ts, each reminder claimed once in client_reminders; visits back to back for one client are a chain with one reminder, the others `covered`, kept covered when moved inside the chain (ClientRemindersService)
  push-delivery.ts    APNs (HTTP/2, .p8 token auth) and FCM HTTP v1 delivery with node:http2, node:crypto and fetch; push settings from env
backend/migrations/NNN_*.sql   DB schema, applied in order
```

Rules:
- A controller holds no logic: it takes `masterId`/`customerId` from the request and calls a service.
- A service accepts `body: unknown` and validates it with a zod schema itself.
- SQL is written by hand, with `$1, $2` parameters only. Every query on a master's data filters by `master_id`.
- New domain logic goes into its own domain file (like `discounts.ts`), not onto the end of `workspace.ts`. `workspace.ts` (~650 lines) is a candidate for splitting, but not now.

## iOS

### Current

- `RootView` owns an `AppDependencies(backend: BackendClient())` (the session, the router, the registration flow, the profile and the other stores, and the long-lived ViewModels) and hands each object to every screen via `@EnvironmentObject` (`.appEnvironment(dependencies)`). `AppDependencies` never publishes: a view observes the object it reads. Previews create `AppDependencies()`: everything then runs on mocks (`session.usesBackend == false`, `Mocks/`).
- The former god object `AppState` is gone. Navigation is `AppRouter`, onboarding and registration progress are `RegistrationFlow`, the profile draft and its save are `ProfileStore`, and the push toggles are `NotificationPreferences` (saved on the server). Push on the phone (permission, APNs token, taps, the icon badge and Home's "notifications are off" banner) is `PushCenter`, fed by `AppDelegate`. `AppSessionHost` connects the session's sign-in, restore and sign-out steps to them.
- `App/BackendClient.swift` is the shared HTTP client (`get`, `send`, `delete`, `create`), with the session in Keychain behind the `SessionStore` protocol. This layer is fine and stays.
- `DesignSystem/` holds shared components and tokens (`Color+Tokens`, `Font+Tokens`, `Spacing`). Also stays.
- Screens live in feature folders (`Clients/`, `Schedule/`, `Home/`...), and most go through a ViewModel. The legacy views (Home, More, the registration steps) observe the stores they read straight from the environment.
- The Xcode project (objectVersion 56) lists files explicitly: **a new or moved file must be added to `project.pbxproj`**, or it will not be part of the build. Verify with an `xcodebuild` build.

What is left of the old problem: some screens (Home, More, the registration steps) still read and call the stores directly, without a ViewModel. They move behind ViewModels feature by feature.

### Target architecture: MVVM + Repository (lightweight Clean)

```
MasterApp/
  App/                       entry point, RootView, dependency assembly
    AppDependencies.swift    creates repositories (real or mock) once
    AppEnvironment.swift     `.appEnvironment(dependencies)` injects the session, the router and the shared stores
    AppSessionHost.swift     connects the session's sign-in, restore and sign-out steps to the router, the flow and the profile
  Core/
    Networking/              BackendClient, BackendModels, BackendError,
                             RequestCoordinator — the shared request rules (busy lock, errors, 401, stale reads)
    Session/                 AuthSession — who is signed in, sign-in/out
    Navigation/              AppRouter — root screen and cross-feature navigation
    Stores/                  data shared by several features (ClientsStore — clients; BookingsStore — bookings;
                             BreaksStore — breaks; ScheduleStore — days, closed days, free slots;
                             NewAppointmentStore — the booking sheet, service catalog, booking creation;
                             ProfileStore — the profile draft and its save)
  DesignSystem/              unchanged
  Features/
    Clients/
      ClientsListView.swift
      ClientDetailView.swift
      ClientsListViewModel.swift     screen state and actions
      ClientDetailViewModel.swift
      ClientGroupsViewModel.swift
      ClientsRepository.swift        protocol + BackendClientsRepository
      MockClientsRepository.swift    for previews and tests
      Models/                        feature models, if needed
    Schedule/                        ScheduleView, ScheduleViewModel (timeline quick-create draft), TimelineFormat
    NewAppointment/                  NewAppointmentView, NewAppointmentViewModel, Models/ (booking models)
    Registration/                    RegistrationFlow (intro, steps, "All set"), ProfileRepository + BackendProfileRepository, MockProfileRepository
    Account/                         AccountDeletionViewModel (the code step of "Delete account" in Profile; the `CodeVerificationSource` of `VerificationCodeStepView` with `.deleteAccount`), AccountDeletionRepository + BackendAccountDeletionRepository, MockAccountDeletionRepository; no store; a confirmed deletion ends the session through `AuthSession.endAfterAccountDeletion` (no `DELETE auth/session`); 400 and 429 keep the master signed in. Android: the same flow in `features/account/`
    Notifications/                   also NotificationPreferences (the push toggles), PushCenter and PushRepository (push on the phone)
    Expenses/                        ExpensesView, ExpenseEditor, ExpensesViewModel (one per open screen), ExpensesRepository; no store: only this screen reads expenses
    Reports/                         ReportsView, ReportsViewModel (one per open screen), ReportsRepository, MockReportsRepository, ReportModels; no store: only this screen reads the report; opens a month's Expenses through a view the caller provides
  Resources/                 Strings, Localizable.xcstrings
```

**Layers and dependencies** (arrow means "knows about"):

```
View ──▶ ViewModel ──▶ Repository (protocol) ◀── BackendXRepository ──▶ BackendClient
                  └──▶ UseCase (only when there is real business logic)
                  └──▶ Core/Stores, AuthSession, AppRouter (shared state)
```

Rules:

1. **View** — rendering only, plus forwarding actions to the ViewModel. Never calls `BackendClient` or repositories.
2. **ViewModel** — `@MainActor final class XViewModel: ObservableObject` with `@Published private(set)` state and action methods. One ViewModel per screen or per tightly related group of screens. Dependencies come in through `init`. (Minimum iOS is 16.4, hence `ObservableObject` rather than `@Observable`.)
3. **Repository** — a feature protocol (`ClientsRepository`) with `async throws` methods in feature terms, not HTTP terms. `BackendClientsRepository` translates them into `BackendClient` calls and feature models. `MockClientsRepository` replaces today's `usesBackend == false` mode: mocks live in repositories, not in `if`s inside the logic.
4. **UseCase** — only for non-trivial rules that are needed in several places or deserve their own tests: free-slot calculation, creating a booking with its checks, applying discounts and promotions. No "call the repository" wrappers.
5. **Shared state** — small separate objects in `Core/`: `AuthSession` (session), `AppRouter` (navigation), `BookingsStore` (bookings seen by Home, Schedule and Clients), `ScheduleStore` (days and free slots seen by Home, Schedule and the booking sheet). Passed via `environmentObject` or `init`. No new god object.
6. **A feature does not import another feature's internals.** Navigating to another feature goes through `AppRouter`; shared data goes through `Core/Stores`.
7. **Dependency assembly** happens in `AppDependencies` (created in `RootView`). Previews and tests get `AppDependencies()` with mocks. A view that reads a published value observes that object (`@EnvironmentObject` or `@ObservedObject`), never `AppDependencies`, which does not publish.

The reference module is `Features/Clients/` (built first). New modules repeat its structure and naming.

### iOS migration plan (strangler)

One module per PR. After each PR the app builds and works, and behavior does not change.

| # | Module | What left `AppState` |
|---|---|---|
| 1 | **Clients** (reference, by hand) | clients, client card, groups, discounts, blocking |
| 2 | Promotions | promotions |
| 3 | History | history, stats, pagination |
| 4 | Booking settings | booking page, custom services, auto-confirm |
| 5 | Notifications | incoming requests, confirmation |
| 6 | `Core/Stores/BookingsStore` | the shared booking list, cancellation, no-show, notes |
| 7 | Schedule + New appointment | day, free slots (`FreeSlots`), booking creation, breaks, closed days — done: `ScheduleStore`, `BreaksStore`, `NewAppointmentStore` in `Core/Stores`; `ScheduleViewModel`, `NewAppointmentViewModel` |
| 8a | Session | sign-in, restore, workspace refresh, sign-out, busy/error/sync state, the `RequestCoordinator`, store assembly — done: `AuthSession` in `Core/Session`, `AppDependencies` in `App` |
| 8b | Router + Registration | navigation, onboarding, registration, the profile save (and `AuthSession.setBusy`), the notification toggles; then `AppState` is deleted — done: `AppRouter` in `Core/Navigation`, `RegistrationFlow`, `ProfileStore` (`RequestCoordinator.hold` replaces `setBusy`), `NotificationPreferences`, `AppSessionHost`; `AppState` is deleted |

The iOS migration is finished. Rules that stay:
- Before moving logic, pin its behavior with a test (in `ios/MasterApp/Tests/`) if there is none.
- Mark a temporary shortcut with `// TODO(arch): ...` so it can be found later.
- Requests keep the session rules (busy lock, `lastError`, sign-out on 401, dropping stale reads) by going through `RequestCoordinator`. `AuthSession` implements it; repositories and stores take it in `init`.
- Data that other features also read (the client roster) lives in a `Core/Stores` store, not in the feature's ViewModel. A store that derives its answers from another one (`ScheduleStore` and `NewAppointmentStore` from `ProfileStore`) forwards its `objectWillChange`.
- Views read `isBusy`, `lastError` and the other session state from `AuthSession`, and navigation from `AppRouter` (both `@EnvironmentObject`). Small sheets that only save may call the shared store directly instead of a ViewModel.
- When you move a file, update `project.pbxproj` and `ios/MasterApp/Tests/host-test-sources.txt` (read by both test runners).

A module is done when: its properties and methods have left the legacy shared object; its Views talk only to their ViewModel; a `Mock...Repository` exists and previews work; the build and tests pass.

## Android

### Current

- `core/` is plain Kotlin: `Api`, models, tests with MockWebServer. This layer stays.
- `app/` holds the Compose screens (one file per section, in the root package `kz.masterapp.android`) and the root `AppViewModel`, an `AndroidViewModel` that owns `AppDependencies`. The former god object `AppState` is gone (see "Android migration plan"): navigation is `AppRouter`, the one-time intro and the registration step are `RegistrationFlow`, the profile draft and its save are `ProfileStore` (with `ProfileViewModel`), and `AppSessionHost` connects the session's sign-in and sign-out steps to them. Push is `PushCenter` (`features/notifications`): the FCM token, the push toggles, taps and Home's "notifications are off" banner; `push/` holds the Firebase setup and the messaging service that builds each notification.
- Done so far: the Clients module (module 1). The client roster, client card, group thresholds and every client save left `AppState` for `shared/ClientsStore`, `features/clients/ClientsViewModel` and `ClientsRepository`. Promotions (module 2): the list, the master's today and every promotion save left for `shared/PromotionsStore`, `features/promotions/PromotionsViewModel` and `PromotionsRepository`. History (module 3): the pages, stats, cursor and paging left for `shared/HistoryStore`, `features/history/HistoryViewModel` and `HistoryRepository`; the page's bookings are merged into the booking list by `BookingsStore`. Booking settings (module 4): the booking page, the custom services and the three switches left `AppState` and the workspace for `shared/BookingSettingsStore`, `features/bookingsettings/BookingSettingsViewModel` and `BookingSettingsRepository`; More, Notifications, the "All set" screen and the service picker read the store. Notifications (module 5): the pending requests of Home, the feed with its unread and pending counts, and the decisions on requests left `AppState` for `shared/BookingRequestsStore`, `features/notifications/NotificationsViewModel` and `NotificationsRepository`; `NotificationsScreen` moved to the feature. The store is shared because Home, the tab bar's unread dot and the save reload read it. Android has no notification preferences, and the feed filter stays in the screen. Bookings (module 6): the booking list (`workspace.events`), `monthDone`, the client visits, cancel, confirm, no-show, restore and the visit note left `AppState` for `shared/BookingsStore`, `features/bookings/BookingsViewModel` and `BookingsRepository`; `AppointmentSheet` and `EventCard` call the ViewModel. `Workspace.events` stays in the `core` model but is no longer filled. Schedule + New appointment (module 7): the loaded days, the failed day, the closed days, the calendar dots (cached per master), the Schedule tab's day, the timeline draft and highlight left `AppState` for `shared/ScheduleStore`; break creation for `shared/BreaksStore`; the booking draft, "Repeat" and booking creation (the form and the timeline sheet) for `shared/NewAppointmentStore`; the timeline's time rules for `shared/TimelineSlots`. The screens moved to `features/schedule` (`ScheduleScreen`, `TimelineCreate`) and `features/newappointment` (`NewAppointmentScreen`) and talk to `ScheduleViewModel` and `NewAppointmentViewModel`; Home reads `ScheduleViewModel`. The session's `applyHome` passes the page to `ScheduleStore`, and its refresh and reload call the store's hooks in the same request order. `Workspace.closedDays` stays in the `core` model but is no longer filled; the Notifications feed reloads on `ScheduleStore.closedDays` instead. The break rows stay in the one combined list of `BookingsStore` (see the known differences below).
- Session (module 8a): sign-in, restore, the Home and marked-days reads of a refresh and of the reload after a save, sign-out, the busy, error, notice and banner state, and the `RequestCoordinator` rules (busy lock, stale reads, sign-out on 401, reload after a save) left `AppState` for `shared/AuthSession`. `AppDependencies` (root package) builds the session and the stores once, in dependency order, and attaches the stores to the session (`AuthSession.attach`); the ViewModel factories are `xViewModel(dependencies: AppDependencies)` and pass `dependencies.session` as the coordinator. `bookings`, `history` and `bookingSettings` refer to each other, so their callbacks are lambdas that read the property when they run, never bound references. `SecureSessions` moved to `shared/SecureSessions`. `SessionHost` is the part of the navigation and registration state the session reads and resets (`tab`, `route`, `historyScreen`, `selectedClient`; `sessionDidLoadHome` opens registration for an incomplete profile; `sessionDidEnd(loggedOut)` resets the screens); module 8b implements it in `AppSessionHost`.
- Router + Registration (module 8b, the last one): the rest of `AppState` is gone and the class is deleted. Navigation (`tab`, `route`, `selectedClient` and the More sub-screen flags `groupsScreen`, `promotionsScreen`, `historyScreen`, `bookingSettingsScreen`, `showBookingQr`) went to `shared/AppRouter`; the one-time intro and the registration step to `features/registration/RegistrationFlow`; the profile draft, the photo import, the address-change confirmation and the two saves (`save`, `saveServices`) to `shared/ProfileStore` over `ProfileRepository`, which goes through `RequestCoordinator` (`save`, `reload`, `showNotice`) instead of `AuthSession.perform`, `epoch` or `reloadAfterSave`; the language to `AppLanguage`. `AppViewModel` is the only thing `MainActivity` creates: it owns `AppDependencies`, passes its `viewModelScope` to the session (so the coroutines still start on `Main.immediate` and end with the Activity's ViewModel store) and calls `AppDependencies.start()` after everything is wired. Screens take `dependencies: AppDependencies`, read session state from `dependencies.session` and navigation from `dependencies.router`, and reach any store through a ViewModel (`ProfileViewModel`, and new members of the existing ones: Home's pending list is in `NotificationsViewModel`, `monthDone` in `BookingsViewModel`, the booking link in `BookingSettingsViewModel`, opening the form from the schedule or a client in `ScheduleViewModel` and `ClientsViewModel`). The getters and forwarders to the session and stores are removed. Known differences from iOS that this module kept on purpose: a profile save whose reload fails shows the error alert (iOS: a warning); `saveServices` has no reset check and no reload; a sign-out resets neither the registration step nor the remembered "stay in editor" choice of the address confirmation; a photo error is assigned to the session's `error` directly, not through the request rules (a `fail()` could advance the epoch and drop a 401 still in flight); routes are strings (`"main"`, `"profile"`, `"welcome"`, `"booking"`, `"client"`), not a `Screen` type; the intro flag and the language live in the `"preferences"` file.

### Target architecture: ViewModel + Repository + shared stores

```
app/src/main/java/kz/masterapp/android/
  shared/                    request rules and data shared by several features
    RequestCoordinator.kt    the interface features use for reads, saves and errors (iOS: Core/Networking)
    AuthSession.kt           sign-in, restore, refresh and reload, sign-out, busy/error/notice/banner, implements RequestCoordinator; SessionHost and SessionStores (iOS: Core/Session/AuthSession)
    SecureSessions.kt        the encrypted session storage (iOS: Keychain)
    ClientsStore.kt          the roster, group settings and open card (iOS: Core/Stores/ClientsStore)
    PromotionsStore.kt       the promotions and the master's today (iOS: Core/Stores/PromotionsStore)
    HistoryStore.kt          the loaded history pages, cursor, stats, period and filter (iOS: Features/History/HistoryStore)
    BookingSettingsStore.kt  the booking page and custom services (iOS: Core/Stores/BookingSettingsStore)
    BookingRequestsStore.kt  Home's pending requests, the notifications feed and its counts (iOS: Core/Stores/BookingRequestsStore)
    BookingsStore.kt         the booking list, the month's completed visits and the actions on one booking (iOS: Core/Stores/BookingsStore)
    ScheduleStore.kt         the loaded days, closed days, calendar dots, the Schedule tab's day and the timeline draft (iOS: Core/Stores/ScheduleStore)
    BreaksStore.kt           break creation and break queries; the rows stay in BookingsStore (iOS: Core/Stores/BreaksStore)
    NewAppointmentStore.kt   the booking draft, "Repeat" and booking creation (iOS: Core/Stores/NewAppointmentStore)
    AppRouter.kt             tab, route, selected client and the More sub-screen flags (iOS: Core/Navigation/AppRouter)
    ProfileStore.kt          the profile draft, photo import, address-change confirmation, profile and catalog saves (iOS: Core/Stores/ProfileStore)
    TimelineSlots.kt         pure time rules of the timeline: work range, conflicts, first free start (iOS: FreeSlots)
  features/
    clients/                 the reference module: repeat its structure and naming
      ClientsRepository.kt   interface + ApiClientsRepository over core.Api
      ClientsViewModel.kt    screen state, filters, actions with their banners, clientsViewModel(state)
      ClientsScreen.kt, ClientDetailScreen.kt, ClientGroupsScreen.kt, AddContactSheet.kt
    promotions/              module 2, same structure
      PromotionsRepository.kt, PromotionsViewModel.kt, PromotionsScreen.kt
    history/                 module 3, same structure
      HistoryRepository.kt, HistoryViewModel.kt, HistoryScreen.kt
    bookingsettings/         module 4, same structure
      BookingSettingsRepository.kt, BookingSettingsViewModel.kt, BookingSettingsScreen.kt
    notifications/           module 5, same structure
      NotificationsRepository.kt, NotificationsViewModel.kt, NotificationsScreen.kt
    bookings/                module 6: repository and ViewModel (the appointment sheet stays in the root package, it is shared UI)
      BookingsRepository.kt, BookingsViewModel.kt
    schedule/                module 7: Home's day list, the Schedule tab, the timeline and its quick-create sheet
      ScheduleRepository.kt, ScheduleViewModel.kt, ScheduleScreen.kt, TimelineCreate.kt
    newappointment/          module 7: the new appointment form
      NewAppointmentRepository.kt, NewAppointmentViewModel.kt, NewAppointmentScreen.kt
    expenses/                Expenses: no shared store (only this screen reads them); the ViewModel's open() starts each visit afresh
      ExpensesRepository.kt, ExpensesViewModel.kt, ExpensesScreen.kt
    reports/                 Report: no shared store (only this screen reads it); opens a month's expenses and the lapsed clients through AppRouter
      ReportsRepository.kt, ReportsViewModel.kt, ReportsScreen.kt
    registration/            module 8b: the profile draft, registration steps and the catalog save
      ProfileRepository.kt, ProfileViewModel.kt, RegistrationFlow.kt (the intro and the step; iOS: Features/Registration/RegistrationFlow)
    account/                 "Delete account" in Profile: no store; the ViewModel keeps the warning and the code step and feeds VerificationCodeStep with DeleteAccount; a confirmed delete ends the session through AuthSession.endAfterAccountDeletion (no DELETE auth/session); 400 and 429 keep the master signed in
      AccountDeletionRepository.kt, AccountDeletionViewModel.kt, AccountDeletionScreen.kt (iOS: Features/Account)
  VerificationCodeStep.kt    the shared code entry screen with CodeVerificationType (CreateAccount for sign-in, DeleteAccount); data and actions come from the caller, it shows no errors (iOS: DesignSystem/VerificationCodeStepView)
  AppDependencies.kt         creates the session, the router, the stores and the host once and wires them; start() runs the first refresh (iOS: App/AppDependencies)
  AppViewModel.kt            the Activity's ViewModel that owns AppDependencies and its coroutine scope
  AppSessionHost.kt          SessionHost over the router, the registration flow and the profile store (iOS: App/AppSessionHost)
  AppLanguage.kt             the UI language in the "preferences" file (iOS: LocalizationManager)
  ClientPicker.kt            the client picker and client fields, shared UI of the form, the timeline sheet and the clients feature
  Design.kt, Plural.kt, ...  shared UI helpers stay in the root package
app/src/test/java/kz/masterapp/android/
  SessionBehaviorTest.kt     pins sign-in, startup, refresh, sign-out and the 401 path through the real AppViewModel and a mock server
  SessionLoadingTest.kt      pins the refresh's choice of what to re-read and the stale answers after a sign-out
  ClientsBehaviorTest.kt     pins the behavior through the real AppViewModel and a mock server
  ProfileBehaviorTest.kt     pins the profile save, the address confirmation, the catalog save and the photo import
  NavigationBehaviorTest.kt  pins the tab bar, the booking link and opening the form
  PromotionsBehaviorTest.kt
  HistoryBehaviorTest.kt
  BookingSettingsBehaviorTest.kt
  NotificationsBehaviorTest.kt
  BookingsBehaviorTest.kt
  ScheduleBehaviorTest.kt
  features/clients/ClientsViewModelTest.kt
  features/promotions/PromotionsViewModelTest.kt
  features/history/HistoryViewModelTest.kt
  features/account/AccountDeletionViewModelTest.kt
  features/bookingsettings/BookingSettingsViewModelTest.kt
  features/notifications/NotificationsViewModelTest.kt
  features/bookings/BookingsViewModelTest.kt
  features/schedule/ScheduleViewModelTest.kt
  features/newappointment/NewAppointmentViewModelTest.kt
  features/registration/ProfileViewModelTest.kt
  AppSessionHostTest.kt
  shared/AppRouterTest.kt, shared/ProfileStoreTest.kt
  shared/TimelineSlotsTest.kt
  shared/AuthSessionTest.kt  AppDependencies + AuthSession over a mock server and FakeSessionHost
  support/                   FakeRequestCoordinator, FakeSessionHost, FakeClientsRepository, FakePromotionsRepository, FakeHistoryRepository, FakeBookingSettingsRepository, FakeNotificationsRepository, FakeBookingsRepository, FakeScheduleRepository (with FakeMarkedDaysCache), FakeNewAppointmentRepository, FakeProfileRepository, AppActions
```

Rules:

1. **Screen** (`@Composable`): rendering plus forwarding actions to the ViewModel. It never calls `Api` or a repository. Drafts that belong to one screen (search text, a filter, an unsaved form) stay in the screen as `remember` / `rememberSaveable`.
2. **ViewModel**: a plain `androidx.lifecycle.ViewModel` with read-only state properties backed by Compose state, and action methods. Dependencies come in through the constructor. One ViewModel per feature or tightly related group of screens.
3. **No DI library.** A ViewModel is created by a `@Composable fun xViewModel(dependencies: AppDependencies)` that calls `viewModel(factory = viewModelFactory { initializer { XViewModel(dependencies.xStore, dependencies.session) } })`. `AppDependencies` is the one place that builds the session and the stores.
4. **Repository**: a feature interface with `suspend` methods in feature terms; `ApiXRepository(api: Api)` translates them into `core.Api` calls. It has no state and no UI copy.
5. **Shared store** (`shared/`): data that other features also read (the client roster is read by Booking and the visit sheet) lives in a store, not in the ViewModel. A store takes a `RequestCoordinator` and a repository, owns the state and the generation counters, and has no UI copy. Success banners are the ViewModel's job.
6. **Requests go through `RequestCoordinator`**:
   - `read(key)` for a screen read: it waits for a running save, and a stale or superseded answer is dropped;
   - `write` for a save followed by the reload of Home and the open screens;
   - `save` for a save without that reload;
   - `report` for a failed read.
7. **A save that reads inside itself** (after its `PUT`, it calls the API directly) skips the read rules, so the store captures a reset counter when the save starts and throws `CancellationException` if `reset()` ran meanwhile. Otherwise the answer of a sign-out-overtaken save would bring the previous account's data back.
8. **A feature does not import another feature's internals.** Shared data goes through `shared/`. Navigation and the other cross-feature state live in `AppRouter`.
9. There is no legacy god object to park leftovers in. New cross-feature logic goes into a `shared/` store or the feature's module; do not add a catch-all class.

### Android tests

- `ClientsBehaviorTest` (Robolectric + MockWebServer): the real `AppViewModel` (which owns `AppDependencies`), store and repository. It pins request order, callbacks, banners, the busy lock and sign-out races. Write one first, against the entry points that exist today, before moving a module's code; when the code moves, point it at the new actions without changing the assertions.
- `ClientsViewModelTest`: the ViewModel and store over `FakeClientsRepository` and `FakeRequestCoordinator`. The fake coordinator runs reads at once and a save followed by its callback; it does **not** model the busy lock or the reload, which only the real-coordinator test covers. `kotlinx-coroutines-test` is not a dependency, so the fake injects an unconfined scope.
- Existing screen tests (`ScreenTest`) and `SessionLoadingTest` drive the app through `AppViewModel` and its `dependencies`; when state moves, only the receiver changes (`dependencies.clients.loaded`, `dependencies.router.tab`).
- Run: `cd android && ./gradlew :core:test :app:testDebugUnitTest`.

### Android migration plan (strangler)

The same module table as iOS; one module per PR. After each PR the app builds and works, and behavior does not change.

| # | Module | What leaves `AppState` | Status |
|---|---|---|---|
| 1 | **Clients** (reference) | clients, client card, groups, discounts, blocking | done: `ClientsStore`, `ClientsViewModel`, `ClientsRepository`; `groupsScreen` and `selectedClient` went to `AppRouter` and Book and Repeat open the form through `ClientsViewModel.startBooking` (module 8b); Repeat reads `NewAppointmentStore` through `ClientsViewModel` |
| 2 | Promotions | promotions | done: `PromotionsStore`, `PromotionsViewModel`, `PromotionsRepository` |
| 3 | History | history, stats, pagination | done: `HistoryStore`, `HistoryViewModel`, `HistoryRepository` |
| 4 | Booking settings | booking page, custom services, auto-confirm | done: `BookingSettingsStore`, `BookingSettingsViewModel`, `BookingSettingsRepository`; `ServiceEditor` takes the store and the busy flag instead of `AppState` |
| 5 | Notifications | incoming requests, confirmation | done: `BookingRequestsStore`, `NotificationsViewModel`, `NotificationsRepository`; Home's pending list, confirm and decline use `NotificationsViewModel` (module 8b) |
| 6 | Bookings store | the shared booking list, client visits, cancellation, no-show, notes | done: `BookingsStore`, `BookingsViewModel`, `BookingsRepository`; `monthDone` is read through `BookingsViewModel` (module 8b) |
| 7 | Schedule + New appointment | day, free slots, booking creation, breaks, closed days | done: `ScheduleStore`, `BreaksStore`, `NewAppointmentStore`, `ScheduleViewModel`, `NewAppointmentViewModel`, `ScheduleRepository`, `NewAppointmentRepository`; opening the form is `ScheduleViewModel.startBooking` and `AppRouter.openBooking`, and the catalog save is `ProfileStore.saveServices` (module 8b) |
| 8a | Session | sign-in, restore, workspace refresh, sign-out, busy/error/sync state, `RequestCoordinator`, store assembly | done: `AuthSession` (with `SessionHost`, `SessionStores`), `SecureSessions`, `AppDependencies` |
| 8b | Router + Registration | navigation, onboarding, registration, the profile save; then `AppState` is deleted | done: `AppRouter`, `RegistrationFlow`, `ProfileStore`, `ProfileViewModel`, `ProfileRepository`, `AppSessionHost`, `AppLanguage`, `AppViewModel`; `AppState` is deleted (no `NotificationPreferences`: Android has no notification toggles) |

Rules that stay:
- Before moving logic, pin its behavior with a test if there is none.
- Rule 7 of AGENTS.md: a business rule changed on one platform is repeated on the other. Known differences from iOS that the Clients module kept on purpose: Android does not insert a created client locally (it appears through the reload), does not clear the card on sign-out, has no card generation, and re-reads the card and reloads after a discount save. Known differences from iOS that the History module kept on purpose: Android clears the stats on sign-out (iOS keeps them), URL-encodes the cursor (iOS does not), marks history loaded only when a workspace exists, has no `isRemote` or mock mode, and a superseded 401 still signs the master out. Known differences from iOS that the Booking settings module kept on purpose: Android ignores the answer of a page save and relies on the reload; a custom service is added and deleted with `save` (no reload), where iOS uses `write`; a created service is deduplicated by id only and there is no empty-name early return (the UI blocks it); after a sign-out during an add, the service is not inserted but `onAdded` still runs (`ClientsStore` cancels and skips its callback); there is no `isRemote` or mock mode and no `adoptCustomServices`; a 401 sign-out leaves the settings screen and QR flags set (a successful logout clears them). Known differences from iOS that the Notifications module kept on purpose: the feed and its counts live in `BookingRequestsStore`, not in the ViewModel (a sign-out clears them); a 401 sign-out keeps the previous master's feed, counts and pending list in memory until they are re-read, while a successful logout clears them but leaves `loading` set if a feed load was in flight; a superseded feed error is still reported; the feed is not a coordinator read (no wait for a save, no session check); a decision on a feed row takes the busy lock and is followed by the full reload (iOS: no lock, no shared error, a failure reloads the feed); the optimistic row and count change applies even when the save is ignored because another runs, and is not rolled back on failure; a decision on a feed row does not remove the request from Home's list (the reload does); there are no notification preferences, the filter is not kept across tab switches, and there is no `isRemote` or mock mode. Known differences from iOS that the Bookings module kept on purpose: cancel, no-show and restore do not change the list locally (the reload does); cancel does not notify the requests store; visits are replaced by `clientId`, not by phone, and are not upserted; visits and history pages are ignored before the first Home answer; a day answer drops a pending row of that day it does not contain (Home's answer keeps it); a note save also updates the history list and has no reset check; `EventCard` confirm does not drop the request from the waiting list or mark it confirmed; breaks stay in the booking list (see the Schedule module below); there is no `isRemote` or mock mode. Known differences from iOS that the Schedule + New appointment module kept on purpose: breaks live in the one combined row list of `BookingsStore` (iOS keeps a separate `breaks` list), because the server's interleaving of bookings and breaks decides the conflict text, equal starts on Home and the timeline lanes, and `BreaksStore` only creates a break and answers the break queries; the free slots of the form are read straight from the repository, not through the coordinator's read rules (no wait for a save, no stale drop; the request is cancelled only when the screen's effect key changes) and are not cached in the store; a created booking or break is not inserted locally (it appears through the reload); the closed days live in `ScheduleStore`, and a closed-days answer that arrives before the first Home answer is discarded while the save reload still reads them again; a sign-out keeps the Schedule tab's day, the timeline sheet and the highlighted block; there is no `isRemote` or mock mode. Known differences from iOS that the Session module kept on purpose: a second refresh while one runs is ignored (iOS joins the running one); `marked-days` and the booking requests are read one after another (iOS reads them in parallel); there is no separate restore, `isRestoringSession` or `startupError` (a startup failure uses the shared `error`); a connection error on Home gets one quiet retry after 1.5 s; the data is cleared only after the server accepts the logout; a 401 keeps the booking requests, the calendar dots, the tab, the selected client and the History, QR and booking-settings flags (a successful logout clears them); a save's warning is the `notice` (iOS: `syncWarning`); `verify` runs the full reload after a save while still busy; the banner state lives in the session (iOS keeps banners outside `AuthSession`); `AuthSession` calls `core.Api` directly, with no session repository.
- A module is done when its properties and methods have left `AppState`; its screens talk only to their ViewModel; a fake repository exists and the ViewModel has unit tests; the build and tests pass. Android has no previews, so there is no mock repository in `main`.

## Web

`web/` is a static booking page (`index.html`, `booking.js`, `booking.css`) served by the backend at `/book/:slug`; it talks to `/v1/public/...` and `/v1/customer/...`. No bundlers or frameworks, and it stays that way.

## Site

`site/` is the public product site for `jazu.me`: the landing page and the Privacy Policy and Terms of Use that the App Store, Google Play, Meta (WhatsApp Business) and the personal data law require. It is static HTML/CSS with no JavaScript, no bundlers and no frameworks, served as plain files by the web server in front of the backend.

- One page per language and path: Kazakh at `/` (the default), Russian at `/ru/`, English at `/en/`; old `/kk/…` links redirect to `/…`; each has `privacy/`, `terms/` and `support/`. Pages link to each other with `hreflang`.
- Unlike the apps, the copy lives in the HTML itself rather than in `localization/strings.json`: these are long legal and marketing texts that no app screen shows, and keeping them as plain pages lets search engines and store reviewers read them without a build step. A change to one language must be repeated in the other two.
- Shared styles are in `site/site.css` (palette taken from `web/booking.css`); icons are copies of `web/icons/`.
- The legal texts are drafts until a lawyer has reviewed them. When the app starts collecting new personal data or sends it to a new third party, update `privacy/` in all three languages in the same change.
- Paths used by the site (`kk`, `ru`, `en`, `privacy`, `terms`, `support`, `icons`, `site.css`, `robots.txt`) must stay unavailable as master booking slugs if booking links move to `jazu.me/<slug>`.
