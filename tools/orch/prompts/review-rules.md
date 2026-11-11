# Review rules of this repository

This is the digest of AGENTS.md, docs/security.md, docs/architecture.md and docs/code-style.md
that a reviewer checks against. It is complete for a review: do not open those documents. Only
when a finding depends on a detail this digest does not cover (a module's exact place in the
target architecture, a known iOS/Android difference kept on purpose), look up that one section
with `grep -n` or `sed -n`, not the whole file.

The repository: an app for beauty-salon masters in Kazakhstan. `backend/` (NestJS, PostgreSQL
through `pg` with raw SQL, zod, Supabase Auth), `ios/` (SwiftUI, iOS 16.4+, no dependencies),
`android/` (Kotlin, Compose; `core/` is the API and models, `app/` the UI), `web/` (the booking
page, plain HTML/CSS/JS), `site/` (static legal and landing pages), `localization/strings.json`
(UI copy for every platform).

## Core rules (a broken one is a high finding)

1. No new god object or catch-all class. New logic goes into the feature's module (store,
   ViewModel, repository).
2. Every SQL query on a master's data is scoped to their `master_id`, including JOINs.
3. Client input is validated with a zod schema (`body: unknown` → `schema.parse`). Parameterized
   SQL only (`$1`), never string concatenation of user data.
4. No secrets in code, tests, fixtures or logs. Never log phone numbers, codes or tokens.
5. UI copy only through `localization/strings.json` (and the `Strings.*` wrappers on iOS); no
   user-facing string inline in code. New copy has ru, en and kk.
6. The DB schema changes only through a new migration `backend/migrations/NNN_name.sql`;
   existing migrations are never edited.
7. iOS and Android behave the same: a business rule changed on one platform is changed on the
   other in the same change, or the gap is stated.
8. No new dependency (npm, SPM, Gradle) unless the task asks for it.
9. `render.yaml`, `backend/staging/`, `Info-*.plist`, keys and certificates change only when
   the task asks for it.
10. English only in code, comments and docs; Russian and Kazakh only as UI copy and test data.

## Security invariants (a violation is a blocker)

1. Master isolation: `WHERE ... master_id = $N` with `$N` = `req.masterId` from `SessionGuard`,
   never a value from the body or URL. Any client, booking, photo or promotion id from the
   request is checked to belong to the current master.
2. Booking-site client isolation: `/v1/customer/...` queries are scoped to `req.customerId`.
3. All input goes through a zod schema, `.strict()`, with `max` limits on strings and lists.
4. Only code constants (column and table names) may be interpolated into SQL.
5. The DB stores only a session token's hash; tokens, sign-in codes and phone numbers never
   reach logs, errors or responses meant for someone else.
6. A mutating `/v1/customer/...` or `/v1/public/...` endpoint goes through `CustomerOriginGuard`
   and the CSRF token. New endpoints sit behind the right guard (`SessionGuard`,
   `CustomerSessionGuard`); public ones return only what the booking page needs.
7. Rate limits on code requests and attempts are never relaxed.
8. Secrets live only in env (`backend/.env`; git has only `.env.example`).
9. Clients use HTTPS only: no ATS or cleartext exceptions. Tokens are stored only in the Keychain
   (iOS) or encrypted through `SecureSessions` (Android), never in `UserDefaults` or
   `SharedPreferences` in plain text.
10. A migration must not widen access or lose data (add, then move, then drop in a later one).

## Architecture rules a reviewer checks

Backend:
- Controllers in `app.ts` hold no logic: route → one service call with `masterId`/`customerId`.
- A service takes `body: unknown` and parses it itself. New domain logic goes into its own
  domain file, not onto the end of `workspace.ts`.
- Errors the user sees are `HttpException` with the right status (400, 404, 409, 429). Time is
  `luxon` in Kazakhstan time. A new rule or endpoint comes with a `node --test` test.

iOS (MVVM + Repository; `Features/Clients/` is the reference module):
- View renders and forwards actions; it never calls `BackendClient` or a repository.
- ViewModel: `@MainActor final class ... : ObservableObject` with `@Published private(set)` state,
  dependencies through `init`. Repository: a feature protocol with `async throws` methods in
  feature terms, `BackendXRepository` and `MockXRepository`.
- Data several features read lives in a `Core/Stores` store. Requests go through
  `RequestCoordinator` (busy lock, `lastError`, sign-out on 401, dropping stale reads).
- A feature does not import another feature's internals; navigation goes through `AppRouter`.
- `async/await`, no completion handlers or Combine for new logic. Dates and money through
  `BookingCalendar`; never `Calendar.current` or the phone's time zone for business logic.
  Colors, fonts and spacing from `DesignSystem/` tokens. Network logging only via `HTTPDebugLog`.
- A new or moved `.swift` file is listed in `project.pbxproj` (and in
  `ios/MasterApp/Tests/host-test-sources.txt` when tests compile it), or it is not built.

Android (ViewModel + Repository + shared stores; `features/clients/` is the reference module):
- A Screen never calls `Api` or a repository. A ViewModel is a plain `ViewModel`, created through
  a `@Composable fun xViewModel(dependencies: AppDependencies)` factory; no DI library.
- A repository is a feature interface with `suspend` methods; `ApiXRepository` has no state and
  no UI copy. Shared data lives in a `shared/` store that takes a `RequestCoordinator`.
- Requests go through `RequestCoordinator` (`read`, `write`, `save`, `report`). A save that reads
  inside itself checks a reset counter so a sign-out cannot bring old data back.
- Networking and models live in `core/` (plain Kotlin), UI in `app/`. API errors are `ApiFailure`
  with a localization key.

Web and site: no bundlers or frameworks. `site/` copy lives in its HTML; a change to one
language is repeated in the other two.

Code style: write code the way the surrounding code is written. A comment explains why, not
what. No commented-out code, debug output or `TODO` without an area tag (`// TODO(arch): ...`).
Refactoring and behavior changes are separate. Style remarks these rules do not require are not
findings.
