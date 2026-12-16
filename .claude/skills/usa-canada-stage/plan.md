# Jazu for USA and Canada — staged plan

Reference for the `usa-canada-stage` skill. This is the plan the owner approved on 2026-12-16.
How a stage is run is in `SKILL.md`; where the two differ, `SKILL.md` wins.

Notes added while running the stages:

- Migration numbers in the tables are the ones guessed at planning time. Use the next free number in
  `backend/migrations/` (A1 took 037, A2 took 038).
- A2 left one known gap for D1: `web/booking.js` rounds a percent discount to whole units and sends it as
  `expectedDiscountMinor`; the server rounds by the master's currency, so the page must do the same.
- Which stages are done is on the Trello board, not here.

## Context

Jazu is Kazakhstan-only today: tenge, UTC+5, `+7` phone masks, WhatsApp codes and reminders, ru/kk/en.
The goal is to open it to masters and their clients in the USA and Canada:

1. Make everything country-dependent dynamic (currency, timezone, phone format, date/time conventions, French).
2. Masters in US/CA sign in with Google / Apple; Kazakhstan keeps the WhatsApp code.
3. Clients of US/CA masters get their booking-page code and reminders by SMS from the verified Twilio toll-free number, with an opt-in checkbox for reminders.

Decisions already made by the user:
- One backend on the KZ server for now; a US server comes later, just before release (stage R2).
- A country picker (Kazakhstan / United States / Canada), preselected from the device region, decides sign-in method, currency and phone format.
- Android: Google only. iOS: Apple and Google. New Gradle dependencies (`androidx.credentials`, `googleid`), the Sign in with Apple entitlement, a URL scheme in `Info-*.plist` and `project.pbxproj` edits are approved for this work.
- Codes and reminders both go as SMS from the toll-free number through the Twilio Messaging API.

## How the work is run

- `feature/usa-canada` is created from `develop`. Each stage gets its own branch from it and one PR back into it.
  Stage branches are named `usa-canada/NN-short-name` (git cannot hold `feature/usa-canada/x` next to a branch called `feature/usa-canada`).
- Per stage: an **Opus 5.5** agent writes the code and runs `tools/check.sh` for the changed parts; then a **fresh (non-fork) Fable 5.2 agent at medium effort** reviews the diff with `/code-review`; findings are fixed by the Opus agent; the PR is opened with the check summary; work stops until the user has reviewed and merged it.
- The review runs as a fresh subagent inside this session (it sees only the diff and the repo, not this conversation), not as a separate app session.
- `develop` is merged into `feature/usa-canada` before each new stage branch is cut. If `develop` has taken a migration number first, the unshipped migrations on the feature branch are renumbered (they have never run in production).
- Tests that pin Almaty, `+05:00`, `₸` or `+7` change in the same PR as the code they cover.
- Kazakhstan behavior must stay the same in every stage, except the week start, which follows the device (B4/E3); each PR says how that was checked.
- Order: backend prerequisites → Android → web/SMS → iOS mirror → release. A backend stage is listed right before the first client stage that needs it.

## Design in short

- **Country is server-owned.** New column `masters.country` (`KZ` | `US` | `CA`, default `KZ`). `backend/src/countries.ts` maps country → currency (`KZT`/`USD`/`CAD`), allowed timezones, dial code, sign-in method, reminder channel. Currency always comes from the country. Timezone is `Asia/Almaty` for KZ; for US/CA the client proposes the device zone and the server accepts it only if it belongs to that country.
- **Old app versions** send `timezone: Asia/Almaty, currency: KZT` on every profile save (`core/Api.kt:138`, `BackendModels.swift:141`). The server stops trusting those fields instead of rejecting them (`schemas.ts:36` literals go away).
- **Money** stays in integer minor units. KZT keeps whole-unit rules; USD/CAD allow cents. One formatter per platform that takes minor units and a currency.
- **Master identity** moves from phone to `auth_user_id`. `masters.phone` becomes nullable (still unique when present); social masters have an email instead.
- **Social sign-in** uses native ID tokens: the app gets a Google/Apple ID token and posts it to the backend, which exchanges it with GoTrue (`grant_type=id_token`, supported by the pinned v2.197.0) and issues the usual opaque session. No GoTrue token reaches the app, as today.
- **SMS**: the existing GoTrue Send-SMS hook (`backend/src/sms-hook.ts`) routes `+1` numbers to Twilio and everything else to WhatsApp. Reminders pick the sender per master country behind the existing `ReminderSender` interface (`client-reminders.ts:49`).

## Stages

### Phase A — backend foundation

| # | Stage | Main changes |
|---|---|---|
| A1 | Country on masters | Migration `031`: `masters.country`. `countries.ts`. Profile schema: drop the `Asia/Almaty`/`KZT` literals, server derives currency and validates timezone; `home`, profile and public-profile responses return `country`, `currency`, `timezone`. Doc update in `docs/architecture.md`. In local dev and the staging fixed-code mode only, the phone sign-in accepts an optional `country`, so a US/CA test master can exist before social sign-in is built; production ignores it. |
| A2 | Money rules by currency | Migration `032`: drop `expenses.amount_minor % 100 = 0`. `discounts.ts`, `expenses.ts`, `reports.ts`: whole-unit checks and rounding only for KZT. |
| A3 | No fixed zones | `client-reminders.ts:42` (`limitMonthZone`), `subscriptions.ts:90`, the `Asia/Almaty` fallbacks in `workspace.ts`, `reports.ts`, `expenses.ts`, `push.ts` use the master's zone. `support.ts` hours/contacts per country. |
| A4 | Error keys | Russian error literals (`workspace.ts`, `customer-booking.ts`, `auth.ts`, `schemas.ts`) gain a stable `code` (a `strings.json` key) next to the message, following the pattern already used in `app.ts:90`. Old clients keep reading `message`. May be split in two PRs by file. |

### Phase B — Android: dynamic country data

| # | Stage | Main changes |
|---|---|---|
| B1 | Region model | `core/`: `Region` (country, currency, zone, dial code) read from the master/profile response, held next to `AuthSession`; no UI change. Stop sending defaulted `timezone`/`currency`. |
| B2 | Currency | `money(minor, currency)` replaces `money()` in `core/Models.kt:21`; the `grouped(x) + " ₸"` path, literal `₸` (`Discounts.kt:116`, `ExpensesScreen.kt:327`, `ServiceEditor.kt`, `ServicesList.kt`), price input (cents for USD/CAD), `ClientDiscount.amountOf` rounding, `ReportsScreen.compact()`. `₸` removed from copy keys (placeholder instead). |
| B3 | Timezone | `masterZone` (`core/Models.kt:19`) becomes the master's zone; `today()`, `dayOf()`, `timeOf()`, `startAt()` and the direct uses follow it. |
| B4 | Time and week conventions | First day of the week in every in-app calendar comes from the device settings, for all countries (`Calendars.kt:29` `weekdayKeys`; the API's Monday-based `Hours.weekdays` indexes stay as they are, only the display order changes). 12-hour clock for US/CA (`timeOf`, `minuteLabel`), date patterns through locale skeletons instead of hand-written day-first patterns. |
| B5 | Phone fields | `KazakhPhone`/`KazakhstanPhoneMask`/`contactPhoneFormat` (`PhoneFields.kt`, `Auth.kt:40-64`) become one country-aware formatter (KZ `+7`, US/CA `+1 (xxx) xxx-xxxx`); `normalizePhone` 8→7 only for KZ; displays (`requestPhone`, profile, appointment). |
| B6 | Workplace and timezone | A debug-only country switch on the auth screen (uses the A1 dev/staging parameter) so US/CA screens can be tested. Registration for US/CA: free-text city and state/province instead of the KZ list (`Locations.kt`, `WorkplaceEditor.kt`), timezone taken from the device with a picker to change it in the profile. Phone row hidden when the master has no phone. |
| B7 | Error keys | Show server errors by `code` when present (A4). |
| B8 | French copy | `fr` (Canadian French) values for all keys in `localization/strings.json` and `android-strings.json`, in 3–4 PRs by key prefix (Android falls back to `en`, so partial sets are safe). Drafted by Claude, for the user or a native speaker to proofread. |
| B9 | French enabled | Language picker (`More.kt:150,164`), default language from the device instead of `ru` (`AppLanguage.kt:10`), French plural rule (`Plural.kt` and its two copies merged), `Locations.kt:107`, `AppInfo.kt` site URL, support pages (`Models.kt:198`, `support.ts`). |

### Phase C — social sign-in for masters

| # | Stage | Main changes |
|---|---|---|
| C1 | Masters without a phone | Migration `033`: `masters.phone` nullable, `masters.email`. `auth.ts` session check accepts `user.id === auth_user_id` without a phone for social masters; allowlist by email for dev/staging; `supabase-auth.ts:5` and `workspace.ts:260` types. Phone masters unchanged. |
| C2 | ID-token sign-in endpoint | First step: prove against local GoTrue v2.197.0 that the ID-token grant works with email sign-up off, several client IDs as audiences, and nonces; adjust the design if not. `POST /v1/auth/social {provider, idToken, nonce, country, authorizationCode?}` → GoTrue `token?grant_type=id_token` → master upsert by `auth_user_id` with the chosen country → session. GoTrue Google/Apple provider env in `deploy/compose.yaml` and local GoTrue (`local-gotrue.ts`), off unless configured. For Apple the backend exchanges `authorizationCode` for a refresh token and stores it encrypted (as `session-vault.ts` does), signing the client secret from the `.p8` on demand. Rate limits. US/CA cannot use the WhatsApp route and KZ cannot use the social one. |
| C3 | Account deletion for social masters | `account-deletion.ts`: confirm with a fresh ID token instead of a phone code; revoke the Apple token on deletion (App Store rule). |
| C4 | Android country picker and Google sign-in | The real country picker on the first screen (replaces the debug switch), preselected from the device region. Credential Manager + `googleid` dependencies; "Continue with Google" on the auth screen when the country is US/CA; `AuthSession` gains `signInWithGoogle`; deletion confirmation; WhatsApp copy hidden for US/CA. |

### Phase D — clients: booking page and SMS

| # | Stage | Main changes |
|---|---|---|
| D1 | Web reads master's region | `web/booking.js`: currency and timezone from the public profile instead of `ru-KZ`/`KZT`/`Asia/Almaty`/`+05:00` literals. |
| D2 | Web copy and languages | Booking-page copy moves out of `index.html`/`booking.js` into `strings.json` keys (ru/kk/en/fr), language from the browser with the master's country as fallback; error text by `code` (A4) instead of exact-match Russian. |
| D3 | Web phone input | `web/phone-input.js` formats by the master's country (`+7` or `+1`); a US number is no longer turned into `+7…`. |
| D4 | Twilio code delivery | `sms-hook.ts`: `+1` numbers → Twilio Messaging API (text in en/fr), others → WhatsApp. New env in `.env.example` and `deploy/`. Customer auth for a US/CA master accepts only `+1` numbers. |
| D5 | Reminder consent | Migration `034`: `sms_consents` (phone, master, source, consented/revoked timestamps). Unticked "Text me appointment reminders" checkbox on the booking page for US/CA masters, exactly as `site/en/sms-terms` and `sms-opt-in` describe; booking works without it. |
| D6 | Twilio reminders | `TwilioReminderSender` behind `ReminderSender`; chosen by master country; sent only to numbers with consent (web checkbox, or the master's per-visit toggle as the terms state); message language per recipient; signed inbound webhook records STOP/START. |
| D7 | Android: SMS instead of WhatsApp | For US/CA: reminder toggle copy, `sms:` instead of `wa.me` on the client card, support contact, quota wording. |

### Phase E — iOS mirror (same rules as Android, AGENTS rule 7)

| # | Stage | Main changes |
|---|---|---|
| E1 | Region model | `BackendProfile` reads server values; stop sending defaults (`BackendModels.swift:71-72,141`). |
| E2 | Currency | `BookingCalendar.money` takes minor units + currency; bypasses in `DiscountViews.swift`, `ExpenseEditor.swift`, `AddServiceView.swift`, `ClientDetailView.swift:623`. |
| E3 | Timezone and conventions | `BookingCalendar.calendar` from the master's zone; `parseDay` `+05:00` (`BackendModels.swift:44`); first day of the week from the device settings instead of the fixed `firstWeekday = 2` (`BookingModels.swift:89-97`); 12h for US/CA (`TimeRangeSheet.swift:126`). |
| E4 | Phone fields | `PhoneFormat.swift`, `PhoneEntryStepView.swift`, `AddContactSheet.swift`, `BackendContact.normalizedPhone`. |
| E5 | Workplace and timezone | Same as B6 (`LocationPickerView.swift`, registration). |
| E6 | French + error keys | `tools/gen_localizable_xcstrings.py` `LANGUAGES`, `AppLanguage`, `knownRegions`, `Strings.swift:505`, `SupportViewModel`, `AppInfo`, `durationMinutes` parser; errors by `code`. |
| E7 | Country picker and Sign in with Apple | Country picker as in C4. `AuthenticationServices`, entitlement, auth screen, deletion confirmation. |
| E8 | Google sign-in | `ASWebAuthenticationSession` + PKCE with the iOS client ID (no SDK). The callback scheme is added to `Info-*.plist` only if the system sheet turns out to need it. |
| E9 | SMS instead of WhatsApp | Same as D7. |

### Phase R — release

| # | Stage | Main changes |
|---|---|---|
| R1 | Site | French pages and `sms-terms`/`sms-opt-in`/privacy in `site/`; privacy text matches where data really is. |
| R2 | US server | Second deployment from `deploy/`; apps pick the API URL by country; booking links for US/CA masters point to it. Planned in detail when the server is bought. |
| R3 | Stores | Availability in US and Canada, English/French listings. |

## What the user does on their side

Secrets go into `deploy/.env` on the server and `backend/.env` locally, never into chat or git. Exact console steps are re-checked against the providers' current docs when the stage starts.

**Google (needed before C2/C4, iOS client before E8)**
1. Google Cloud Console → create a project "Jazu" → Google Auth Platform: fill in branding (name, support email, jazu.me, privacy and terms URLs), audience External, then publish to production.
2. Create three OAuth clients:
   - **Web application** — its client ID is the "server client ID" the Android app requests tokens for; keep its secret for the server.
   - **Android** — package name of the app, with SHA-1 fingerprints: the debug keystore, the upload key, and the Play App Signing key (Play Console → Setup → App signing). One Android client per fingerprint.
   - **iOS** — the app's bundle ID.
3. Give Claude the three client IDs (not secret); put the web client secret in `deploy/.env`.

**Apple (needed before C3/E7)**
1. developer.apple.com → Identifiers → the app's App ID → enable **Sign in with Apple**; regenerate provisioning profiles (or let Xcode automatic signing do it).
2. Keys → create a key with **Sign in with Apple** enabled for that App ID; download the `.p8` once; note the Key ID and Team ID. The backend uses it to revoke tokens on account deletion. If GoTrue turns out to need a static Apple secret (checked in C2), that secret expires every 6 months and C2 adds a script for it.
3. Put Key ID, Team ID and the `.p8` contents in `deploy/.env`.

**Staging (hosted Supabase, before testing C2 there)**: in the Supabase dashboard of `masterapp-staging` → Authentication → Sign In / Providers, enable Google (all three client IDs, web secret) and Apple (bundle ID). `backend/staging/` and `render.yaml` stay untouched unless you ask.

**Twilio (needed before D4/D6)**
1. Console → confirm the toll-free number's verification status is **Approved** and that the submitted use case covers both one-time passcodes and appointment reminders, with `https://jazu.me/en/sms-opt-in/` as the opt-in proof. If it covers reminders only, submit an update before D4.
2. Create a **Messaging Service**, add the toll-free number to it, keep the default STOP/HELP handling.
3. Messaging → Geo permissions: only United States and Canada.
4. Create an **API key** (Account → API keys); put Account SID, API key SID + secret and the Messaging Service SID in `deploy/.env`.
5. After D6 is deployed: set the Messaging Service inbound webhook to the URL the PR names.
6. Set a usage alert / spending limit.

**Stores (R3)**: Play Console and App Store Connect → add United States and Canada, add English (US) and French (Canada) listings; App Store privacy answers updated for email collection.

## Assumptions (say so if any is wrong)

- Canada uses CAD; USD/CAD show cents (`$12.50`), tenge stays whole (`12 000 ₸`).
- US/CA masters are not asked for a phone number; their email comes from Google/Apple.
- A master cannot change country after sign-up.
- The first day of the week in calendars follows the device settings in every country (a KZ master whose phone is set to Sunday-first will see Sunday first). US/CA: 12-hour clock; app language follows the device (en/fr), still changeable in More.
- French is Canadian French, drafted by Claude.
- Codes are routed by the client's number: `+1` numbers get SMS, all others WhatsApp. Clients of US/CA masters must have a `+1` number. Reminders are routed by the master's country.

## Verification

- Every PR: `tools/check.sh` for the changed parts (backend `npm test`; Android unit tests + `assembleDebug`; iOS build + `run-host-tests.sh`), summary in the PR; new unit tests for each formatter and rule in both a KZ and a US case.
- Backend auth stages: tests against local GoTrue with a test ID-token issuer; KZ phone flow tests untouched and green.
- Android/iOS UI stages: run in the emulator/simulator as a KZ master (unchanged screens) and as a US master (local backend or staging fixed-code mode with the A1 country parameter, until C4/E7 give the real path).
- SMS stages: Twilio test credentials in tests; staging runs in fixed-code mode and never calls the hook, so the real-SMS check is one message to the user's own US/CA number from a local backend with the real Twilio keys before D4 and D6 are merged, and again on production behind the phone allowlist.
- Before Phase R: full pass on staging — US master signs in with Google on Android and Apple on iOS, creates a service in USD, a client books on the web in English and French, receives the code and a reminder by SMS, replies STOP and gets no further reminders.
