# MasterApp

An app for beauty-salon professionals ("masters") in Kazakhstan: their schedule, their clients,
and an online booking page for those clients. One API serves every client: the iOS and Android
apps for masters and the booking web page for their clients.

## How it fits together

```mermaid
flowchart LR
    ios["iOS app<br/>SwiftUI"]
    android["Android app<br/>Jetpack Compose"]
    web["Booking web page<br/>plain HTML, CSS, JS"]
    api["backend<br/>NestJS API, /v1"]
    db[("PostgreSQL")]
    auth["Supabase Auth<br/>sign-in codes"]
    strings["localization/strings.json<br/>ru, en, kk"]

    ios -- HTTPS --> api
    android -- HTTPS --> api
    web -- HTTPS --> api
    api -- "serves the page" --> web
    api --> db
    api --> auth
    strings -. "UI copy" .-> ios
    strings -. "UI copy" .-> android
```

- The apps never reach the database: everything goes through the API.
- Every query on a master's data is scoped to that master, so one master never sees another's
  clients.
- Staging runs on Render and Supabase; debug builds of the apps point to it.

| Folder | What it is | Stack |
|---|---|---|
| [`backend/`](backend/) | the API, and it serves the booking page | Node 22, NestJS, PostgreSQL (raw SQL), zod, Supabase Auth |
| [`ios/`](ios/) | the master's app | SwiftUI, iOS 16.4+, no third-party dependencies |
| [`android/`](android/) | the master's app | Kotlin, Jetpack Compose, Material 3 |
| [`web/`](web/) | the client's booking page | plain HTML, CSS and JS |
| [`localization/`](localization/) | UI copy for every platform | `strings.json`, the single source |
| [`tools/orch/`](tools/orch/) | the agent pipeline that writes, checks and reviews changes | Bash; Claude, Codex, Copilot CLIs |

## Running it

The backend runs locally on your Mac with its own PostgreSQL and Supabase Auth. The first setup
is in [backend/README.md](backend/README.md). After it, from `backend/`, start the database and
Supabase Auth in one terminal (leave it open: it shows the test sign-in codes):

```bash
npm run db:start && npm run auth:start
```

and the API in another; `http://127.0.0.1:3000/v1/health` then answers `"status":"ok"`:

```bash
npm start
```

| Part | Build | Tests |
|---|---|---|
| Backend | `cd backend && npm run build` | `npm test` (needs the local DB and auth) |
| iOS | `cd ios/MasterApp && xcodebuild -project MasterApp.xcodeproj -scheme MasterApp -destination 'generic/platform=iOS Simulator' build -quiet` | `ios/MasterApp/Tests/run-host-tests.sh` |
| Android | `cd android && ./gradlew assembleDebug` | `./gradlew :core:test :app:testDebugUnitTest` |
| UI copy | edit `localization/strings.json`, then `python3 tools/gen_localizable_xcstrings.py` | |

## How changes are made

Most changes go through **orch**, a pipeline of AI agents in [`tools/orch/`](tools/orch/). Claude
writes the code, Codex reviews it, a human approves the plan, and Copilot reviews the pull
request. The script itself runs the checks and security scans, commits and opens the PR.

```mermaid
flowchart LR
    task([Task]) --> plan["Claude plans<br/>Codex reviews the plan"]
    plan --> approve{"You approve<br/>in the GitHub issue"}
    approve --> build["Claude implements"]
    build --> checks["Checks and<br/>Codex review"]
    checks -- "findings" --> build
    checks --> security["Security scans"]
    security --> pr["Commit and PR"]
    pr --> copilot["Copilot reviews,<br/>Claude fixes and replies"]
    copilot --> human([You merge])
```

```bash
tools/orch/orch quick "Show the client's phone on the booking card"
tools/orch/orch feature "Let clients cancel a booking from the web page"
tools/orch/orch bug "Booking with a discount shows the full price"
tools/orch/orch refactor "Move promotions out of AppState"
```

The full picture, with every step, the review loop and the Copilot rounds, is in
[tools/orch/README.md](tools/orch/README.md).

## Documentation

- [AGENTS.md](AGENTS.md): the rules for anyone changing the code, people or agents.
- [docs/architecture.md](docs/architecture.md): the current and the target architecture, and the
  iOS and Android migration plans.
- [docs/code-style.md](docs/code-style.md): code style for every platform.
- [docs/security.md](docs/security.md): what we protect, the invariants and the review checklist.
- [backend/README.md](backend/README.md) and [backend/STAGING.md](backend/STAGING.md): running the
  backend locally and on staging.
