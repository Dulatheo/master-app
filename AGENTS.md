# MasterApp — rules for AI agents

An app for beauty-salon professionals ("masters") in Kazakhstan: schedule, clients, online booking.
Monorepo, one API for every client.

| Folder | What it is | Stack |
|---|---|---|
| `backend/` | API + serves the booking web page | Node 22, NestJS, PostgreSQL (`pg`, raw SQL), zod, Supabase Auth (GoTrue) |
| `ios/` | Master's app | SwiftUI, iOS 16.4+, no third-party dependencies |
| `android/` | Master's app | Kotlin, Jetpack Compose, Material 3; `core/` — API and models, `app/` — UI |
| `web/` | Client-facing booking page | Plain HTML/CSS/JS, served by the backend |
| `site/` | Product landing and legal pages for jazu.me (ru/kk/en) | Static HTML/CSS, no JS, served as files by the web server |
| `localization/` | UI copy for every platform | `strings.json` (ru/en/kk) — the single source |
| `deploy/` | Production on the KZ server: Docker Compose, Caddy, backups | see `docs/deploy-production.md` |

Details: [architecture](docs/architecture.md), [code style](docs/code-style.md), [security](docs/security.md).
Read `docs/architecture.md` before changing code structure or adding a dependency.

## Commands

- **Backend:** `cd backend && npm run build` (type check), `npm test` (needs the local DB: `npm run db:start`, `npm run auth:start`).
- **iOS:** `cd ios/MasterApp && xcodebuild -project MasterApp.xcodeproj -scheme MasterApp -destination 'generic/platform=iOS Simulator' build -quiet`.
  The Xcode project lists files explicitly: add every new or moved `.swift` file to `project.pbxproj`, or it will not be compiled.
  There is no XCTest target: tests in `ios/MasterApp/Tests/` are standalone programs with `@main`, compiled by `swiftc` together with the sources they need. `ios/MasterApp/Tests/run-host-tests.sh` runs the tests that need no server; `backend/scripts/test-ios.mjs` (`npm run test:ios`) also runs the integration test against the real API. Both compile the app files listed in `ios/MasterApp/Tests/host-test-sources.txt`; update it when you move or add files.
- **Android:** `cd android && ./gradlew :core:test :app:testDebugUnitTest` (unit tests; plain `test` also builds the release variant, which needs `-PMASTERAPP_API_URL`), `./gradlew assembleDebug` (build).
- **Copy:** edit `localization/strings.json`, then run `python3 tools/gen_localizable_xcstrings.py`. Android reads the JSON at build time.
- **Releases:** push `release/<version>` (both apps), `release-ios/…`, `release-android/…`, or `staging/…`, `staging-ios/…`, `staging-android/…` for test builds; nothing publishes from `main`. See [releases](docs/releases.md).
- **Agent pipeline:** `tools/orch/orch quick|feature|bug|refactor|epic "<task>"` (see `tools/orch/README.md`); `tools/orch/orch security` scans a branch; `tools/orch/test/smoke.sh` tests it.

**Checks run locally:** `tools/check.sh` runs what CI ran, for the parts the branch changed against `origin/main` (backend: `npm test`; android: unit tests + `assembleDebug`; ios: simulator build + `run-host-tests.sh`; `localization/` runs both apps); `--all` or part names (`backend android ios`) choose them. Run it before opening or merging a PR and put its summary in the PR. The GitHub Actions workflows in `.github/workflows/` are manual-only (`workflow_dispatch`) because the Actions minutes ran out; to bring CI back, restore their `pull_request`/`push` triggers. When the GoTrue version in `backend/scripts/auth-local.mjs` changes, update it and its checksum in `ci.yml` too.

Run the checks for the part you changed. If a check cannot run (no DB, no simulator), say so in your report instead of claiming tests passed.

## Core rules

1. **No new god object.** `AppState` is gone on both platforms. New logic goes into the feature's module (store, ViewModel, repository), following the target architecture in `docs/architecture.md`; do not add a catch-all class.
2. **Every SQL query on a master's data is scoped to their `master_id`.** No exceptions: this is what keeps one master from seeing another's clients.
3. **Client input is validated with a zod schema** (`body: unknown` → `schema.parse`). Parameterized SQL only (`$1`), never string concatenation.
4. **No secrets in code or logs.** Configuration goes through `backend/.env` (only `.env.example` is in git). Do not log phone numbers, codes or tokens.
5. **UI copy only through `localization/strings.json`** and the `Strings.*` wrappers (iOS). No user-facing strings inline in code.
6. **The DB schema changes only through a new migration** `backend/migrations/NNN_name.sql`. Never edit existing migrations.
7. **iOS and Android behave the same.** If you change a business rule on one platform, note that it must be repeated on the other.
8. **Do not add dependencies** (npm, SPM, Gradle) unless explicitly asked.
9. **Do not change** `render.yaml`, `backend/staging/`, `Info-*.plist`, keys or certificates unless explicitly asked.
10. **English only** for code, comments, commit messages and documentation. Russian and Kazakh appear only as UI copy in `localization/`, as test data, and in the plans `tools/orch` puts into GitHub issues for the human to read.

## Handing in work

- Small changes in one area. Refactoring separate from behavior changes.
- At the end: what was done, which checks ran and their results, what was not verified.
