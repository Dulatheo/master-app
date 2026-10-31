# MasterApp architecture

This document describes **how things are now** and **how they should be** (the target architecture). New code follows the target architecture. Existing code moves to it gradually, one module at a time (see "iOS migration plan").

## Overview

```
iOS (SwiftUI) ─┐
Android (Compose) ─┼──HTTPS──▶ backend (NestJS) ──▶ PostgreSQL
web/ (client booking) ─┘                  └──▶ Supabase Auth (GoTrue): sign-in codes
```

- Clients never talk to the database directly, only through `/v1/...`.
- Staging: Render (`render.yaml`) + Supabase. Debug builds of the apps point to staging.
- UI copy for every platform: `localization/strings.json` → iOS `Localizable.xcstrings` (generator `tools/gen_localizable_xcstrings.py`); Android reads the JSON from assets at build time.
- Time: working dates are computed in Kazakhstan time (iOS — `Asia/Almaty` via `BookingCalendar`, Android — UTC+5). Never use the phone's time zone for business logic.

## Backend

**Current (and staying this way):**

```
backend/src/
  main.ts             startup
  app.ts              all controllers (thin: route → service call) and app assembly
  config.ts           configuration from env
  database.ts         pg pool
  auth.ts             master sign-in: codes, sessions, SessionGuard
  customer-auth.ts    booking-site client sign-in: cookie session, CSRF, Origin check
  session-vault.ts    server-side encryption of GoTrue tokens
  workspace.ts        master data: clients, bookings, schedule, history, promotions
  customer-booking.ts public booking by link
  schemas.ts, discounts.ts, workplaces.ts, client-groups.ts, ...  schemas and domain rules
backend/migrations/NNN_*.sql   DB schema, applied in order
```

Rules:
- A controller holds no logic: it takes `masterId`/`customerId` from the request and calls a service.
- A service accepts `body: unknown` and validates it with a zod schema itself.
- SQL is written by hand, with `$1, $2` parameters only. Every query on a master's data filters by `master_id`.
- New domain logic goes into its own domain file (like `discounts.ts`), not onto the end of `workspace.ts`. `workspace.ts` (~650 lines) is a candidate for splitting, but not now.

## iOS

### Current

- `RootView` creates an `AppDependencies(backend: BackendClient())` (the session, the stores and the long-lived ViewModels) and a single `AppState` on top of it, and hands them to every screen via `@EnvironmentObject`. Previews create `AppState(backend: nil)`: everything then runs on mocks (`session.usesBackend == false`, `Mocks/`).
- `App/AppState.swift` is what is left of the former god object: navigation (`screen`, `go`), onboarding, registration and the profile save, plus read-only accessors to the stores for legacy views. Both go in module 8b.
- `App/BackendClient.swift` is the shared HTTP client (`get`, `send`, `delete`, `create`), with the session in Keychain behind the `SessionStore` protocol. This layer is fine and stays.
- `DesignSystem/` holds shared components and tokens (`Color+Tokens`, `Font+Tokens`, `Spacing`). Also stays.
- Screens live in feature folders (`Clients/`, `Schedule/`, `Home/`...), but have no logic of their own: they read and call `appState` directly.
- The Xcode project (objectVersion 56) lists files explicitly: **a new or moved file must be added to `project.pbxproj`**, or it will not be part of the build. Verify with an `xcodebuild` build.

The problem: any feature change touches the shared object, screens cannot be tested in isolation, and both agents and humans have to keep 1400 lines in their head.

### Target architecture: MVVM + Repository (lightweight Clean)

```
MasterApp/
  App/                       entry point, RootView, dependency assembly
    AppDependencies.swift    creates repositories (real or mock) once
    AppEnvironment.swift     `.appEnvironment(state)` injects AppState and the shared stores
  Core/
    Networking/              BackendClient, BackendModels, BackendError,
                             RequestCoordinator — the shared request rules (busy lock, errors, 401, stale reads)
    Session/                 AuthSession — who is signed in, sign-in/out (formerly part of AppState)
    Navigation/              AppRouter — root screen and cross-feature navigation
    Stores/                  data shared by several features (ClientsStore — clients; BookingsStore — bookings;
                             BreaksStore — breaks; ScheduleStore — days, closed days, free slots;
                             NewAppointmentStore — the booking sheet, service catalog, booking creation)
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
7. **Dependency assembly** happens in `AppDependencies` (created in `RootView`). Previews get `AppDependencies.preview` with mocks.

The reference module is `Features/Clients/` (built first). New modules repeat its structure and naming.

### iOS migration plan (strangler)

One module per PR. After each PR the app builds and works, and behavior does not change.

| # | Module | What leaves `AppState` |
|---|---|---|
| 1 | **Clients** (reference, by hand) | clients, client card, groups, discounts, blocking |
| 2 | Promotions | promotions |
| 3 | History | history, stats, pagination |
| 4 | Booking settings | booking page, custom services, auto-confirm |
| 5 | Notifications | incoming requests, confirmation |
| 6 | `Core/Stores/BookingsStore` | the shared booking list, cancellation, no-show, notes |
| 7 | Schedule + New appointment | day, free slots (`FreeSlots`), booking creation, breaks, closed days — done: `ScheduleStore`, `BreaksStore`, `NewAppointmentStore` in `Core/Stores`; `ScheduleViewModel`, `NewAppointmentViewModel` |
| 8a | Session | sign-in, restore, workspace refresh, sign-out, busy/error/sync state, the `RequestCoordinator`, store assembly — done: `AuthSession` in `Core/Session`, `AppDependencies` in `App` |
| 8b | Router + Registration | navigation, onboarding, registration, the profile save (and `AuthSession.setBusy`), the notification toggles; then `AppState` is deleted |

Rules during the migration:
- No new code in `AppState`.
- Before moving logic, pin its behavior with a test (in `ios/MasterApp/Tests/`) if there is none.
- Until module 8b is extracted, new ViewModels may temporarily get what they lack from `AppState`. Mark those spots with `// TODO(arch): ...` so they can be found later.
- Requests keep the session rules (busy lock, `lastError`, sign-out on 401, dropping stale reads) by going through `RequestCoordinator`. `AuthSession` implements it; repositories and stores take it in `init`.
- Data that other features also read (the client roster) lives in a `Core/Stores` store, not in the feature's ViewModel. `AppState` keeps a reference to it and forwards its `objectWillChange`, so legacy views that still observe `AppState` redraw.
- Views read `isBusy`, `lastError` and the other session state from `AuthSession` (an `@EnvironmentObject`); navigation is still read from `AppState` until module 8b. Small sheets that only save may call the shared store directly instead of a ViewModel.
- When you move a file, update `project.pbxproj` and `ios/MasterApp/Tests/host-test-sources.txt` (read by both test runners).

A module is done when: its properties and methods are removed from `AppState`; its Views talk only to their ViewModel; a `Mock...Repository` exists and previews work; the build and tests pass.

## Android

**Current:** `core/` (plain Kotlin: `Api`, models, tests with MockWebServer) and `app/` (Compose screens, one file per section, and a single `AppState` — an `AndroidViewModel` of ~660 lines with the same responsibilities as on iOS).

**Target:** the same scheme as iOS — a ViewModel per feature, a Repository on top of `core.Api`, shared stores for the session and bookings. The migration starts after iOS and follows the same module table. Until then the same rule applies: no new code in `AppState.kt`.

## Web

`web/` is a static booking page (`index.html`, `booking.js`, `booking.css`) served by the backend at `/book/:slug`; it talks to `/v1/public/...` and `/v1/customer/...`. No bundlers or frameworks, and it stays that way.
