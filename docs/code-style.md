# MasterApp code style

The main rule: **write code the way the surrounding code is written.** Below are the conventions the project already follows. Formatting that a tool can check is not described here.

## General

- Code, identifiers, comments, commit messages and documentation — English only. Russian and Kazakh appear only as UI copy in `localization/` and as test data (e.g. words for the profanity filter).
- A comment explains **why**, not what. An example from the project: `// No-shows earn nothing, so they leave today's list and its totals.`
- Public types and non-obvious properties get a one- or two-line `///` doc comment.
- No commented-out code, debug output, or `TODO` without an area tag (`// TODO(arch): ...`).
- Refactoring and behavior changes go in separate commits.

## Swift (iOS)

- Minimum iOS 16.4, Swift 5. No third-party dependencies, and none get added.
- UI state: `ObservableObject` + `@Published private(set) var` — changed from outside only through methods. Classes holding UI state are `@MainActor` and `final`.
- Concurrency: `async/await`, errors via `throws`. No completion handlers or Combine for new logic. The one allowed Combine use is forwarding a store's `objectWillChange` into a ViewModel or another store.
- Copy: only `Strings.<Section>.<key>` (wrappers in `Resources/Strings.swift` over the keys of `localization/strings.json`). New copy: key in `strings.json` (ru, en, kk) → wrapper in `Strings.swift` → `python3 tools/gen_localizable_xcstrings.py`.
- Colors, fonts, spacing — only tokens from `DesignSystem/` (`Color+Tokens`, `Font+Tokens`, `Spacing`). Recurring UI elements go into `DesignSystem/`.
- Dates and money — through `BookingCalendar` (`time`, `display`, `money`, `calendar`). Do not create your own `DateFormatter` or use `Calendar.current` for business logic.
- Network logs — only through `HTTPDebugLog` (it hides phones, codes and tokens and runs only in DEBUG). Do not add `print` with client data.
- Naming per the target architecture: `XView`, `XViewModel`, `XRepository` (protocol), `BackendXRepository`, `MockXRepository`.
- SwiftUI previews run on mocks and never hit the network.

## Kotlin (Android)

- Jetpack Compose + Material 3. Networking and models live in the `core/` module (plain Kotlin, no Android), UI in `app/`.
- Concurrency — coroutines (`suspend`, `viewModelScope`). API errors — `ApiFailure` with a localization key.
- Copy — keys from `localization/strings.json`, same as iOS.
- Tests for `core/` — JUnit + MockWebServer.

## TypeScript (backend)

- NestJS: controllers in `app.ts` are one line each, "route → service method". Logic lives in services and domain files.
- Input: a service method takes `body: unknown` and parses it with a zod schema (`schemas.ts` or the domain's schema). Schemas are `.strict()`, strings use `trim()` and `max(...)`.
- SQL: `pg` with `$1` parameters, no ORM, never concatenating user data into strings. Response column names are `camelCase` via `AS "camelCase"`.
- User-facing errors — `HttpException` with a clear message and the right HTTP status (400, 404, 409, 429).
- Time — `luxon` in Kazakhstan time.
- Tests — `node --test` in `backend/test/*.test.ts`. A new rule or endpoint means a new test.

## Migrations

- A new file `backend/migrations/NNN_short_name.sql` with the next number. Existing migrations are never changed.
- A migration must not lose data: add first, then move, and drop in a separate later migration.
