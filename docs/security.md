# MasterApp security

## What we protect

| Data | Where | Risk |
|---|---|---|
| Phone numbers and names of a master's clients, notes, visit history | `clients`, `calendar_events` | A master sees another master's clients; personal data leak |
| Master and booking-site client sessions | `sessions`, `customer_sessions`, Keychain (iOS), encrypted storage (Android) | Account takeover |
| GoTrue tokens | `session-vault.ts` (encrypted on the server; the client only gets an opaque handle) | Supabase account takeover |
| Sign-in codes | `auth_challenges`, GoTrue | Signing in with someone else's number |
| Profile photos | `profile_photos` | Access to another master's photos |
| Secrets | `backend/.env`, Render environment variables, `deploy/.env` on the production server | Full access to the DB and Auth; WhatsApp sending |

## Invariants (a violation is a blocker)

1. **Master isolation.** Every query on a master's data contains `WHERE ... master_id = $N`, where `$N` is `req.masterId` from `SessionGuard`, never a value from the request body or URL. This includes JOINs (`c.master_id = e.master_id`).
2. **Booking-site client isolation.** `/v1/customer/...` queries are scoped to `req.customerId`. A client sees only their own bookings.
3. **All input is validated by a zod schema** before use. Sizes are bounded (`max`), schemas are `.strict()`.
4. **Parameterized SQL only.** No template strings with user data inside SQL. Only constants from code (column and table names) may be interpolated.
5. **Sessions:** the DB stores only the token hash; the token is issued once. Never log tokens, codes or phone numbers.
6. **Web booking (cookies):** mutating client requests are protected by `CustomerOriginGuard` (Origin check) and a CSRF token. Any new `/v1/customer/...` or `/v1/public/...` endpoint that changes data must go through these guards.
7. **Rate limits** on code requests (per number and per IP) and on attempts (5) are never relaxed.
8. **Secrets** live only in env. Git holds only `backend/.env.example` with no real values. Production secrets are generated on the server by `deploy/make-env.sh` and never leave it.
9. **Clients accept HTTPS only** (`Info-*.plist`, `network_security_config.xml`). Do not add ATS / cleartext exceptions.
10. **The staging `fixed-code` mode** (any number, code `000000`) is never enabled outside the dedicated staging project.

## Sensitive paths

Changes to these files require a dedicated security review:

```
backend/src/auth.ts
backend/src/customer-auth.ts
backend/src/supabase-auth.ts
backend/src/local-gotrue.ts
backend/src/session-vault.ts
backend/src/sms-hook.ts
backend/src/customer-booking.ts
backend/src/photos.ts
backend/src/app.ts
backend/src/config.ts
backend/migrations/
backend/staging/
render.yaml
deploy/
web/
ios/MasterApp/MasterApp/App/BackendClient.swift
ios/MasterApp/MasterApp/App/InstallationSessionReset.swift
ios/MasterApp/MasterApp/App/Info-*.plist
ios/MasterApp/MasterApp/Auth/
android/core/src/main/kotlin/kz/masterapp/core/Api.kt
android/app/src/main/java/kz/masterapp/android/Auth.kt
android/app/src/main/AndroidManifest.xml
android/app/src/main/res/xml/
```

## Security review checklist

- [ ] New or changed SQL filters by `master_id` / `customer_id` taken from the session.
- [ ] Any ID from the URL or body (client, booking, photo, promotion) is checked to belong to the current master — no access to someone else's object by guessing a UUID.
- [ ] Input goes through a zod schema with length and count limits.
- [ ] No SQL built from user data.
- [ ] New endpoints sit behind the right guard (`SessionGuard`, `CustomerSessionGuard`, `CustomerOriginGuard`); public ones return only what the booking page needs.
- [ ] Logs, errors and responses contain no other people's phone numbers, tokens, codes or internal DB details.
- [ ] A migration does not widen access and does not lose data.
- [ ] On clients: tokens only in Keychain (iOS) or encrypted via `SecureSessions` (Android, AES-GCM), never in plain text in `UserDefaults` / `SharedPreferences`; HTTPS only.
- [ ] No new secrets in code, tests or fixtures (test numbers `+7700000000X` are fine).

## Automated checks

- `gitleaks` — secrets in changes.
- `semgrep` — common vulnerabilities, plus project rules for the invariants above
  (`tools/orch/semgrep/`).
- `npm audit` (in `backend/`) — vulnerable dependencies.

The agent pipeline runs all three before every commit, and a dedicated security review when a
change touches a path from "Sensitive paths" (`tools/orch/README.md`, "Security"). Keep that list
current: the pipeline reads it from this file. `tools/orch/orch security` runs the same checks on
any branch.
