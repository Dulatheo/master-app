# MasterApp: local server and PostgreSQL

For a separate cloud environment, see the [Supabase + Render guide](STAGING.md). The local setup below does not need to change for it.

To distribute test builds, staging supports `STAGING_AUTH_MODE=fixed-code`: any valid international number and the code `000000`, with no SMS and no GoTrue calls. The mode is restricted to the dedicated staging project; local sign-in below is unchanged. These are test accounts without proof of number ownership.

Master registration has four steps: «О вас» (About you), «Мои услуги» (My services), «Место работы» (Workplace), «График работы» (Working hours). The suggestion catalog targets beauty-salon specialists; custom service names are allowed. The `specialization` and `experienceIndex` fields are no longer collected and are optional in the API, but are still accepted from older apps for compatibility. The public profile no longer publishes the old specialization. Work, diploma and workplace photos are edited together with the workplace. No DB migration is needed: the JSONB profile structure and the photos table are kept.

This is the first working stage of the backend for Kazakhstan. It already has an API and persistent storage. The server runs on your Mac; no hosting or domain is needed for this stage.

**iOS is connected to this server.** Sign-in, profile and photos, services, schedule, clients, bookings, cancellation, one-off breaks and closed days use the API and PostgreSQL. There is a [step-by-step guide](../ios/README.md) for checking in the simulator. Client web booking also works through this server. Real SMS, Telegram, payments and reminder delivery are not connected yet.

## 1. What PostgreSQL is

PostgreSQL is a program that stores data on disk and lets you find and change it. Think of several related tables:

- `masters` — master accounts and their work profiles.
- `clients` — each master's clients.
- `calendar_events` — bookings and one-off breaks.
- `closed_days` — days closed for new bookings.
- `auth_challenges` — binds a sign-in request to a number and account type; GoTrue checks the code.
- `sessions` — active sign-in sessions.
- `profile_photos` — compressed profile and work photos.
- `booking_pages` — the master's permanent link and online booking permission.
- `customers`, `customer_sessions` — separate accounts and sessions for booking-site visitors.

One row in `clients` is one client of a specific master. `id` is the row's permanent unique identifier. `master_id` links the client to their master. That is why two masters can have the same person in their lists while their notes and bookings stay separate.

The flow: **iOS or web → our API → PostgreSQL**. The app sends a request to the server. The server checks who is signed in, validates the data and runs the database query. The app never receives the database password and never connects to it directly.

SQL is the database query language. You do not need to know it to run the project. Below are two safe read-only examples so you can see the tables yourself.

Closing the app or stopping the API does not delete the database. Its files are currently in `backend/.local/postgres`. This is local development: there are no backups outside your Mac yet.

## 2. What is already set up on this Mac

- PostgreSQL 17 installed via Homebrew.
- A separate `masterapp` database on `127.0.0.1:54329`.
- The server is written in TypeScript and NestJS.
- `.env` contains random local passwords. The file is excluded from Git.
- Tables and booking-overlap constraints are created.

`127.0.0.1` means "this computer". A port is the entry number of a specific program: the API uses `3000`, PostgreSQL uses `54329`.

## 3. Running the API and Supabase Auth

The first time you switch to this branch, run from the `backend` folder:

```sh
npm run db:start
npm run db:backup
npm run db:migrate
npm run auth:setup
```

`auth:setup` installs a pinned **Supabase Auth v2.197.0** with SHA-256 verification and creates a separate `masterapp_auth` database with its own non-admin user. Automatic installation targets Apple Silicon. Other platforms need the official binary of the same version and the `GOTRUE_BINARY` variable.

The migration does not delete profiles, clients or bookings. Old sessions are no longer accepted: confirm the same phone again to link the existing account to GoTrue. The master's link and data identifiers are preserved.

For a normal run, in the first Terminal window:

```sh
npm run db:start
npm run auth:start
```

Leave this window open: GoTrue shows the test numbers and codes for the current run here. In a second window, also from `backend`:

```sh
npm start
# For a physical iPhone, instead of npm start: npm run start:lan
```

`npm start` builds the TypeScript first, checks that GoTrue is reachable and starts the API. GoTrue listens only on `127.0.0.1:9999`; the iPhone talks to the API on port 3000. The Auth port does not need to be exposed for local testing.

Open the [server health check](http://127.0.0.1:3000/v1/health). Expected:

```json
{"status":"ok","database":"connected","authDelivery":"supabase","environment":"local"}
```

The check now confirms that both PostgreSQL and GoTrue are reachable. If Auth is down it returns 503; sign-in does not fall back to the old stub.

## 4. A first check without SQL: the third window

Open a third Terminal window:

```sh
cd /Users/dulatheo/Desktop/APPS/MastersApp/master-app/backend
npm run demo
```

Then:

1. The command requests a code for a separate test master `+77000000002`.
2. In the `npm run auth:start` window, find the line `+77000000002 → ...` with a six-digit code.
3. Copy just the six digits into the demo window and press Enter.
4. The script saves a test profile in Almaty, a «Маникюр» (manicure) service for 7 000 ₸, a client and a booking in the nearest suitable slot starting tomorrow.
5. The script queries the API again and shows the number of clients and events.

A second run reads the data this example already created. It does not overwrite an existing profile or create another demo booking if one already exists.

To check persistence: stop the API in its window with **Control+C**, run `npm start` again, then repeat `npm run demo` in the demo window. The data will still be there. At least 60 seconds must pass between code requests.

The number `+77000000001` is meant for iOS and manual experiments in Postman. No messages are **sent** to either number; only local test accounts are used. After the demo the script revokes its session, so a new run needs a code again. iOS keeps the session in the secure Keychain store: a new code is needed after sign-out, revocation or session expiry (30 days).

## 5. Looking at the data directly in PostgreSQL

In a separate Terminal window, from the `backend` folder:

```sh
npm run db:shell
```

You will see the `masterapp=#` prompt. Now type SQL commands; end each query with a semicolon.

Show tables:

```sql
\dt
```

Show the created clients:

```sql
SELECT name, phone, note FROM clients ORDER BY created_at DESC;
```

Show calendar events in Almaty time:

```sql
SELECT kind, starts_at AT TIME ZONE 'Asia/Almaty' AS almaty_time, status
FROM calendar_events
ORDER BY starts_at;
```

Leave the database shell:

```sql
\q
```

Here you look at the database as a local developer and see the data of every test master. Through the API, access is limited to the signed-in master's account.

## 6. Manual testing with Postman

Import `MasterApp.local.postman_collection.json` from this folder via **Import**. The collection already contains sample requests.

1. Run «01 — Запросить код» (Request code).
2. Read the code in the `npm run auth:start` window. Enter it into `code` in the collection's Variables.
3. Run «02 — Проверить код» (Verify code). The token is saved to a collection variable automatically.
4. Run the profile, client, availability and booking-creation requests in order. For availability, set a future date in `day` in the `2026-09-20` format, replacing the example with a real day.
5. «07 — Прочитать сохранённые данные» (Read saved data) shows the profile, clients and calendar.

If there is no free time, the availability request returns an empty list. Choose another day. Repeating a booking creation with the same `requestId` and the same data returns the previous result. When editing the data for a new booking, request availability again first — the collection will issue a new request ID.

The token is a temporary access key to the account. Do not send an export of the collection with a filled-in token to other people. The token in the repository file is empty.

## 7. Sign-in via Supabase Auth (GoTrue)

- `POST /v1/auth/request-code` accepts a number from `DEV_PHONE_ALLOWLIST` and calls GoTrue `/otp`. The code is never included in the API response.
- `POST /v1/auth/verify` passes the code to GoTrue `/verify`. Our API neither generates nor checks codes itself.
- The API stores GoTrue's short-lived JWT and refresh token encrypted with AES-256-GCM. The key is derived from `AUTH_SECRET`, and the ciphertext is bound to a specific session and its type. Do not change `AUTH_SECRET` without a plan for users to sign in again.
- iOS receives an opaque session key for Keychain. The site receives an HttpOnly cookie and separate CSRF protection. GoTrue's JWT/refresh token are never given to the browser and never reach localStorage.
- Every protected request is checked through GoTrue `/user`. Before the JWT expires the server refreshes it through `/token`; a PostgreSQL row lock prevents concurrent use of the refresh token.
- An app session lasts at most 30 days. Refreshing the JWT does not extend this. If GoTrue fails, 503 is returned and the session is kept; for an invalid session, 401 and a new sign-in is required.
- `DELETE /v1/auth/session` and `DELETE /v1/customer/session` delete the current app session and call GoTrue `/logout?scope=local`. If GoTrue is unavailable, the local session is still deleted; remote revocation is not guaranteed until the JWT/GoTrue policies expire.
- Number verification is bound to the account type: a client's request code cannot be exchanged for a master session. Sessions are separated too. A new code request for the same phone cancels the previous one regardless of account type.
- API limits: 60 seconds between requests for one phone, at most 10 requests per phone and 50 per IP per hour, 5 wrong attempts per request. A request expires after 5 minutes. GoTrue applies its own limits on top.

**Local codes:** `auth:start` uses GoTrue's official `GOTRUE_SMS_TEST_OTP` mechanism. For each allowed phone a code is chosen at random when Auth starts and stays the same until restart, at most 24 hours. Tap «Получить код» (Get code) before each check — one request cannot be confirmed twice. No SMS is sent. Static test codes must not be used in a public version.

**Data:** GoTrue accounts and tokens live in the separate `masterapp_auth` database; app data lives in `masterapp`. The API talks to Auth only over HTTP, never to its tables. `SUPABASE_AUTH_URL` defaults to `http://127.0.0.1:9999`. For Supabase behind an API gateway, use the URL with `/auth/v1` and `SUPABASE_PUBLISHABLE_KEY`; the admin key is not needed. Switching the Auth project requires a separate migration of user bindings.

**Hosting in Kazakhstan:** the Auth service and both databases can move to our own infrastructure in KZ. This branch implements the local integration; production is still blocked. For a public launch we separately connect an SMS provider, disable test numbers/codes, and set up HTTPS, secrets, limits and GoTrue updates. A cloud Supabase project is not needed for the local setup.

Official sources: [Supabase Auth](https://github.com/supabase/auth), [architecture](https://supabase.com/docs/guides/auth/architecture), [self-hosting](https://supabase.com/docs/guides/self-hosting).

## 8. API and storage rules

Routes available after sign-in:

- `GET /v1/workspace` — a full snapshot. The apps no longer request it on sign-in.
- `GET /v1/home` — the first screen: the master, today's scheduled bookings and breaks, whether the day is closed. Response: `{ master, events, closed, day }`.
- `GET /v1/marked-days` — dates that have a scheduled booking: `{ days }`. The calendar draws dots from the saved list and replaces it with this response.
- `GET /v1/days/YYYY-MM-DD` — one day's bookings, pending requests and breaks, plus `closed`.
- `GET /v1/clients` — the client list with `visitCount` and `lastVisitAt` for filters. `GET /v1/clients/:id/visits` — one client's visits.
- `GET /v1/history?period=week|month|all&filter=all|done|cancelled|no_show&limit=20&cursor=...` — past visits in pages (1–50, default 20), `nextCursor`, `monthDone` and `stats` for the whole period: `done`, `cancelled` (including no-shows), `revenue` in minor currency units. Sorted by visit time and ID, descending. `GET /v1/booking-page` — the booking page and `monthDone`. `GET /v1/custom-services` and `GET /v1/closed-days` — when the corresponding screen opens.
- `GET /v1/booking-requests` — only requests still awaiting the master's decision. Home requests them separately. Response: `{ items }`, with the same event fields as `workspace.events`, by visit time.
- `GET /v1/availability` computes free time from the selected day's bookings, not the whole calendar.
- `GET /v1/notifications?filter=all|requests|cancellations&limit=20&cursor=` — the feed of client actions: a request, a request cancellation, a booking cancellation, and with `confirmations=1` (apps that know it) a confirmation from the WhatsApp reminder (`booking_confirmed`; `filter=confirmations` shows only those). Without `confirmations=1` these are left out of the feed and of `unreadCount`. Events carry `clientConfirmedAt` when the client confirmed the visit at its current time. Pages go by event time. `nextCursor` is empty on the last page. `unreadCount` is the number of unread items for this master. `pendingCount` is the number of requests still awaiting a decision. The first response returns new rows as unread and then marks them read: a repeated request already returns `readAt`.
- `PUT /v1/profile` — save the profile text fields, services and schedule.
- `GET /v1/photos/:id` — get the current master's photo after sign-in.
- `POST /v1/clients` — create a client.
- `GET /v1/availability?day=YYYY-MM-DD&minutes=60` — get free time.
- `POST /v1/bookings` — create a visit or several visits in one operation.
- `PUT /v1/bookings/:id/cancel` — cancel one booking.
- `POST /v1/breaks` — add a one-off break.
- `PUT /v1/closed-days/YYYY-MM-DD` — close or open a day; body `{"closed":true}` or `{"closed":false}`.

Request shapes for the main requests are in the Postman collection and in `src/schemas.ts`. A break takes a `requestId`, a `start` with a time zone, and `minutes`.

Weekday: Monday = 0, Sunday = 6. Working hours are set in minutes since midnight: 10:00 = 600. Only `Asia/Almaty` and `KZT` are supported for now; other regions would need time and currency settings extended and tested.

The `priceMinor` price is stored as an integer in tiyn: **7 000 ₸ = 700 000 tiyn**. Event dates are stored as `timestamptz`, and working hours are computed in the master's time zone. The service's price, duration and name are copied into the booking: changing the service catalog does not rewrite an old visit.

The server checks working days, the break, closed dates and occupancy. A booking start is chosen in 15-minute steps from the start of the working day. A series is created entirely or not at all. For a series every 4 weeks, the app must send the computed list of dates; the server checks each visit. At most 13 visits per request.

A transaction is several changes saved together. For example, if one visit of a series conflicts, the other visits and the new client from that request are not partially saved. A PostgreSQL constraint additionally protects the calendar from overlaps under concurrent requests.

Cancellation keeps the event with status `cancelled` and frees the time. Closing a day forbids new bookings while keeping already created events. Viewing free time does not reserve a slot: on creation the server checks availability again.

`remindClient` turns on the WhatsApp reminder before the visit (`src/client-reminders.ts`), at `reminderLead` (`hours1`, `hours2`, `hours3`, `morning`, `evening`, `day`; optional, see `src/reminder-settings.ts`) or else the master's default from `GET/PUT /v1/reminder-settings` (`{"lead":…}`, two hours until set). A visit booked after its reminder time is reminded at once if it is still more than an hour away (the switch is off by default in the apps, always on for web bookings, and nothing is sent until `WHATSAPP_REMINDER_TEMPLATE` is set, see `docs/deploy-production.md` 1.11). With `WHATSAPP_REMINDER_BUTTONS=true` the reminder has "Confirm" and "Cancel" buttons; their taps come to `/v1/whatsapp/webhook` (`src/whatsapp-replies.ts`): "Cancel" cancels the visit like a web cancellation. `GET/PUT /v1/client-contact` (`{"enabled":bool,"phone":"+7…"}`, `src/client-contact.ts`) turns on the reminder's "Write to the master" link button, `https://jazu.me/c/<code>`, which redirects to the master's WhatsApp; it needs `WHATSAPP_REMINDER_CONTACT_TEMPLATE`. A past booking does not yet mean a confirmed visit or a received payment.

### Photos

A profile can have one avatar and up to six work photos. In `PUT /v1/profile` the `photos` field looks like `{"avatar":{"id":"UUID","data":"BASE64"},"portfolio":[{"id":"UUID","data":"BASE64"}]}`. A new image needs a new UUID. When re-saving an already uploaded photo, `{"id":"UUID"}` is enough. To delete the avatar, send `"avatar":null`; to clear the portfolio, an empty array. If the `photos` field is missing altogether, existing photos are kept — this is needed for compatibility with the old app and the demo script.

iOS downscales an image to 1600 pixels on the long side and compresses it to a JPEG of at most 1 MiB. The API accepts JPEG/PNG of at most 1 MiB per file, verifies it decodes, downscales it again and strips the original metadata, including EXIF. The `workspace` and `profile` responses contain only identifiers; the images themselves are loaded by separate requests with the master's token. Another account's photo is not accessible even with a known ID. The device uses only an in-memory cache for the current session.

Photos and the other profile fields are saved in one transaction. An error in any image cancels the whole save, and a successful deletion also removes the bytes from the table. Repeating the same request after a lost response does not create copies. Changing content under an existing ID is forbidden; a replacement needs a new ID.

At the local stage, compressed images live in PostgreSQL (`bytea`), so they are included in `npm run db:backup`. At most seven 1 MiB images per master. Before scaling, the bytes can move to object storage in the right region while keeping identifiers and access checks. Restoring an old backup also restores the images that existed when it was made.

## 9. Changing tables, tests and backups

A migration is a set of database structure changes saved in the project. The first file is `migrations/001_initial.sql`; `002_profile_photos.sql` adds photos, `003_customer_booking.sql` client booking, `004_booking_approval.sql` manual request confirmation. For later changes we add a new file with the next number instead of rewriting an applied one. To run:

```sh
npm run db:migrate
```

A repeated run skips applied migrations and does not clear data.

Automated tests against a real PostgreSQL:

```sh
npm test
```

The tests create a separate temporary schema and check sign-in, account separation, booking overlaps, cancellation, series, closed days, repeated requests and persistence after an API restart. Your tables are not cleared.

On a Mac with Xcode, also check how the iOS code works with the real API and PostgreSQL:

```sh
npm run test:ios
```

The command starts its own test API and a temporary database schema. It checks session restore, data persistence, cancelling one booking of a series, account separation, network errors, retrying a request after a lost response and Almaty time calculations. It also runs the existing schedule logic checks. The checks do not drive simulator screens; those need to be checked separately following the iOS guide.

Create a local backup:

```sh
npm run db:backup
npm run auth:backup
```

The path to the `.dump` file appears in the console. Backups are kept in `.local/backups`. Separate backup storage to protect against losing the Mac will be set up later.

Stop the database, after stopping the API:

```sh
npm run db:stop
```

Keep both databases, `.env` and `.local/gotrue.json`: the latter contains the Auth database password and the token signing key. These files hold secrets and must never be published.

Do not delete `.local` if you want to keep local data. This folder, `.env` and backups are not sent to Git.

## 10. Installing on another Mac

You need Homebrew and Node.js 22.12 or newer. From the `backend` folder:

```sh
brew install postgresql@17
npm ci
npm run setup
npm run auth:setup
npm run auth:start
# In a second window: npm start
```

`setup` creates `.env` with random local passwords, a separate database and tables. Running it again keeps existing data. If PostgreSQL is installed in a non-standard location, set the `PG_BIN` variable to the folder with its programs.

For those who already use Docker there is `compose.yaml`: it runs only PostgreSQL on the same port. First create `.env` from the example and replace the passwords; then `docker compose up -d db` and `npm run db:migrate`. Do not run the native database and Docker on the same port at once. Docker is not needed on this Mac for the current setup.

## 11. If something does not start

- **`ECONNREFUSED`, port 54329:** run `npm run db:start`.
- **`ECONNREFUSED`, port 3000:** run `npm start` and leave the window open.
- **`EADDRINUSE`, port 3000:** the API is probably already running in another window. Check `/v1/health`.
- **429 when requesting a code:** wait at least 60 seconds; for the hourly limit, until it expires.
- **503 / sign-in service unavailable:** run `npm run auth:start` in a separate window. After 24 hours, restart it to get new test codes.
- **401:** check the code and its expiry, or sign in again to get a session.
- **409 when booking:** the time is taken, the day is closed, a non-working hour is selected, or a request ID was reused with different data. The response text gives the reason.
- **Local configuration error:** use the `.env` created by `npm run setup`; the local test mode does not start in production.

## 12. What comes after this stage

The iOS connection is done: request code → verify → store the token in Keychain → load `workspace`. Data is shown after the server confirms. When the connection is lost the app shows an error; a confirmed save is not lost if the next screen refresh fails. There is no offline change queue yet.

Next — client editing, completing a visit, a real code provider, a test server in Kazakhstan, HTTPS and backups. The current server is designed for local testing: a public launch needs these improvements. Buying a server does not replace them by itself.

References: [PostgreSQL tutorial](https://www.postgresql.org/docs/17/tutorial.html), [NestJS first steps](https://docs.nestjs.com/first-steps).


## Client booking by link

The web page lives in `web/` and is served by the same server as the API. No separate dependency install or web server is needed.

### How to check

1. In the `backend` folder run `npm run db:start` and `npm run db:migrate`. In a separate window run `npm run auth:start`, then in yet another window `npm start` (or `npm run start:lan` for a physical iPhone). Migrations add tables while keeping existing data.
2. In a current iOS build, go to **«Ещё» → «Онлайн-запись»** (More → Online booking) and turn on the switch. Until then the page is unavailable. The master must have a saved profile and at least one service.
3. With a normal run, copy a link like `http://localhost:3000/book/m-…` and open it in a browser **on the same Mac**. It points to the local server. For a physical iPhone, use `npm run start:lan` and the Mac's address (see [Server for testing from a physical iPhone](#server-for-testing-from-a-physical-iphone)).
4. On the first screen, choose a service: the calendar opens automatically. Tap a date, choose a time and tap «Далее» (Next). For several services, go back via «Изменить или добавить услугу» (Change or add a service).
5. Enter the phone **+77000000002**, first name, last name and optionally a comment. After «Далее» (Next) a separate code screen opens. Find the code in the `npm run auth:start` window and confirm it: the request is saved and its status page opens. If this phone is already verified in the browser, no new code is needed.
6. By default the request **awaits the master's confirmation** and reserves the time. Refresh Home or «Уведомления» (Notifications) on iOS: the request card has «Подтвердить» (Confirm) and «Отменить запись» (Cancel booking). After the decision, the status on the client page refreshes automatically every 15 seconds while it is open. There is also a manual refresh button.
7. In «Ещё» (More) / booking page settings, the **«Без подтверждения мастера»** ("Without master confirmation") switch enables automatic confirmation of new web bookings. It does not change requests already pending. Visits confirmed earlier keep their status after the migration.
8. On the result page, the client can cancel their future visit after confirming the action. A link like `/book/m-…#booking/…` returns to a specific booking after a page reload; access requires the same verified phone. Visit history is not shown on the site.

Tapping the compact name and avatar opens a separate master profile: the address, directions to find the master, work, diplomas and workplace photos. On iOS, photo categories are chosen under «Место работы» (Workplace); the limit is 6 photos in total. These details are not shown on the start screen.

After online booking is turned off, new visitors cannot see the profile and photos or book. Clients who booked earlier can still open a saved link to a specific visit and cancel it. The master's link stays the same.

### What is implemented

- Only the name, specialization, city, address and workplace details, photos, services and free slots are published. Email, date of birth, private notes, phone numbers and the client base are never shown to visitors.
- Booking for the next 90 days, taking into account the working schedule, regular/one-off breaks, closed days and occupied slots. Prices and durations are checked against the current services on the server.
- Repeating one request after a network error does not create a duplicate. Two concurrent bookings for overlapping times do not both go through.
- A client is linked to the master's existing contact by verified phone; the personal notes and name in the master's base are not overwritten. The client's wish goes into the visit card.
- Client authentication is separate from masters. Sign-in is kept for 30 days in an HttpOnly cookie; deleting the cookie, another browser, sign-out or expiry require a new code. The session is not extended automatically.
- The cookie cannot be read from JavaScript; changes additionally check the request origin and the CSRF token. Tokens are not stored in localStorage. App session keys are stored as hashes; GoTrue tokens are encrypted on the server.
- The site has only a page for a specific booking with the status `pending`, `scheduled` or `cancelled`. Access to someone else's booking is closed. A past visit time does not count as a confirmed visit.
- Requests and confirmed visits block time equally for iOS and web. Cancellation frees the slot. A cancelled or already started request cannot be confirmed. There are no push notifications yet; the app refreshes data when returning to the app screen or manually.
- The web UI at this stage is in Russian. The iOS switch is translated into Russian, Kazakh and English.

### Routes

- `PUT /v1/booking-page` with `{ "enabled": true }` — publishing by the master (Bearer session); `GET /v1/workspace` returns `bookingPage: { slug, enabled, autoConfirm }`. The same PUT accepts `{ "autoConfirm": true }` regardless of publication.
- `GET /v1/public/masters/:slug` — the public profile; `/photos/:id` — a published photo; `/availability?day=YYYY-MM-DD&services=id1,id2` — free time.
- `POST /v1/customer/auth/request-code`, `/verify` — separate client sign-in. Verify sets the cookie and returns the phone, session expiry and `csrfToken`.
- `GET /v1/customer/session` — restore the sign-in and CSRF token; `DELETE` — sign out.
- `POST /v1/customer/masters/:slug/bookings` — booking. Fields: `requestId`, `serviceIds`, `start`, `name`, `note`, `expectedTotalMinor`, `expectedMinutes`. Totals must match the server, otherwise 409 and the services are checked again.
- `GET /v1/customer/bookings/:id` — the status of one's own specific visit; `PUT /v1/customer/bookings/:id/cancel` — cancel one future visit.
- `PUT /v1/bookings/:id/confirm` — the master confirms a pending request; `/cancel` — declines. Both routes require the master's Bearer session.

Mutating client requests accept JSON; after sign-in the `X-CSRF-Token` header is required. All client routes of the site use the same origin as the API.

This is a local version with test numbers. Before general access we need real code delivery, HTTPS and server hosting; the current configuration deliberately forbids a public launch with GoTrue test codes. The `start:lan` mode is meant only for a trusted private network and does not replace public hosting.


## Server for testing from a physical iPhone

Stop the normal server with Control+C and run `npm run start:lan` from the `backend` folder. The command allows access from private and link-local addresses of the local network (including `169.254.x.x`) only for this run and prints the Mac's address for Xcode and Safari. PostgreSQL stays on loopback; its settings do not change. Number verification and allowed test phones are kept. Session keys and codes are not given out to stray HTTP requests.

If Safari or the app shows `Local development network only.`, the connection reached the server but the phone's address was rejected by the filter. In the server terminal, the line `[LAN] Blocked non-local connection from …` shows the rejected address. After changing server code, restart `npm run start:lan`: a running process does not pick up changes automatically.

The mode requires `NODE_ENV=development`. In production it is forbidden even with `DEV_ALLOW_LAN=true`; a normal run with `HOST=0.0.0.0` without this explicit flag is also forbidden. Do not expose the port through a router or tunnel. To return to testing on the Mac only, stop the process and run `npm start`.

### Multiple workplaces

The `009_workplaces.sql` migration moves the current address of a completed profile into the first, default address, and working hours into intervals, keeping breaks and per-day individual hours. Existing bookings get a snapshot of the previous address. On staging the migration runs through the normal `start:staging`; locally — `npm run db:migrate`. These commands do not run when building the mobile apps.

The profile now has `workplaces`, `defaultWorkplaceId`, `workIntervals`. An interval contains either a weekday or a specific date, start/end minutes and a `workplaceId`. Intervals for a specific date fully replace the weekly schedule for that date. A day off on a single date is set with the existing day-closing feature. Overlaps are forbidden; a booking must fit entirely within one interval. The address is chosen by time, regardless of the service.

`POST /v1/profile/preview` returns the list of affected future bookings and a confirmation token. `PUT /v1/profile?confirmationToken=…` re-checks the list under the master's lock and saves the profile and the bookings' new addresses in one transaction. If a new booking arrives between the preview and the save, the old confirmation is rejected: the list must be reviewed again. Past bookings keep their address. The only address cannot be deleted, and an address being deleted must be replaced in the intervals. An interval cannot be removed if it would leave an existing booking without an address.

`calendar_events.workplace` stores a snapshot of the visit's address. `workplace_changes` stores only the addresses and intervals before/after a change, for the warning on the web. The banner is shown for affected times for 7 days after the change, not on the first profile fill-in. The availability response contains `locations` by start time and, for the web, `changedStarts`. Booking creation checks the expected address (`expectedWorkplace` on the web, `expectedWorkplaces` for a master's series) so that a schedule change while the form is being filled in does not go unnoticed.

Recommended rollout order: backend with the migration → new iOS/Android builds. Old clients can read the profile, but their changes to the old address or schedule after the switch to multiple workplaces are rejected with a request to update the app.

### Service colors

A service in the profile and in a booking snapshot contains `color` in the `#RRGGBB` format. The server checks the format and converts the color to upper case. iOS and Android offer the same eight-color palette. If the color is missing, the server keeps the service's previous color or assigns a stable color from the first two hex characters of its ID. Old app versions that do not send the field do not reset the saved color.

The `010_service_colors.sql` migration assigns colors to existing services and booking snapshots. For a service removed from the catalog, the same stable algorithm is used. Price, name, order and duration do not change. New web bookings get the color from the master's catalog. Bookings store a snapshot of the color: a later change of the service color applies to new bookings. If there are several services, the card and timeline use the color of the first; breaks stay neutral.

Rollout order: backend with the migration, then mobile builds. Until the server is updated, the old strict API will reject the new `color` field.
