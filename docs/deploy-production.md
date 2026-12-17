# Production deployment on the KZ server

Production runs on the hoster.kz VPS `kz1` (89.126.206.35, Ubuntu) so that personal data stays in
Kazakhstan (Law on Personal Data, art. 12). Staging (Render + Supabase, Frankfurt) is unchanged and
never holds real data.

```
Internet ──443──▶ Caddy (host) ─┬─ jazu.me      → /var/www/jazu (static site);
                                │                 /book/*, /booking-assets/*, /v1/public/*,
                                │                 /v1/customer/* → 127.0.0.1:3000
                                └─ api.jazu.me  → 127.0.0.1:3000 (/book/* redirects to jazu.me)
Docker Compose project "jazu" (deploy/compose.yaml):
  api       NestJS API + booking page /book/<slug>          network: backend
  migrate   one-shot: backend/migrations as masterapp_owner  network: backend
  db        PostgreSQL 17: databases masterapp and auth      network: backend
  auth      Supabase Auth (GoTrue) v2.197.0, phone OTP       networks: backend, hook
  sms-hook  GoTrue Send SMS hook → WhatsApp Cloud API        networks: hook (internal), egress
```

- Only the API is published, and only on the host's loopback (`127.0.0.1:3000`). Docker-published
  ports bypass ufw, so never publish a port on `0.0.0.0`.
- Database roles: `masterapp_owner` owns the schema and runs migrations (only the `migrate`
  container has its password). `masterapp_api` can only read and write rows. GoTrue uses
  `supabase_auth_admin` in its own `auth` database.
- Secrets live only in `/opt/jazu/app/deploy/.env` on the server (mode 600), generated there by
  `deploy/make-env.sh`. They are never in git, chats, screenshots or logs.
- Sign-in codes: the API asks GoTrue for an OTP. GoTrue calls the hook
  (`http://host.docker.internal:8081/send-sms`, an alias on the internal `hook` network; GoTrue
  accepts plain-HTTP hooks only for localhost-like names). The hook verifies GoTrue's Standard
  Webhooks signature and sends the code with a WhatsApp authentication template.
  **Note for the privacy policy:** sending the code via WhatsApp passes the phone number and the
  code to Meta, outside Kazakhstan. `site/*/privacy/` (section 6) states this, and that client
  reminders (1.11) pass the client's number, name and visit details to Meta; keep it in step
  when WhatsApp messages change. An SMS provider with KZ delivery can be added later as a fallback in the same hook.
- `PRODUCTION_PHONE_ALLOWLIST` limits sign-in to listed numbers (the WhatsApp test number reaches
  at most 5 recipients until Meta verifies the business). Production fails closed: with an empty
  or missing list the API refuses to start. Opening sign-in to everyone takes an explicit
  `PRODUCTION_OPEN_SIGN_IN=true` with the list cleared (setting both is rejected).

Commands below are marked **Mac** (Terminal on your Mac, from the repository root) or
**server** (`root@kz1`, after `ssh -i ~/.ssh/id_ed25519_jazu root@89.126.206.35`).

## 1. One-time setup

### 1.1 DNS (hoster.kz panel)

In "Управление ресурсными записями" add an **A** record: name `api`, value `89.126.206.35`.
Do not touch the existing `@`, `www` and TXT (SPF, Google, Meta) records. Check on the **Mac**:

```bash
dig +short api.jazu.me
```

It must print `89.126.206.35` before Caddy can get a certificate.

### 1.2 Docker (server)

The official Docker repository (Ubuntu's `docker.io` package lacks the compose plugin):

```bash
apt-get update && apt-get install -y ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" > /etc/apt/sources.list.d/docker.list
apt-get update && apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

Limit container log size (the default grows forever):

```bash
printf '{\n  "log-driver": "local",\n  "log-opts": { "max-size": "20m", "max-file": "5" }\n}\n' > /etc/docker/daemon.json && systemctl restart docker
```

```bash
docker compose version && mkdir -p /opt/jazu/app
```

### 1.3 Copy the code (Mac)

```bash
deploy/push.sh
```

It rsyncs `backend/`, `web/` and `deploy/` to `/opt/jazu/app/` and never sends `.env` files,
`node_modules` or `dist`. Your SSH key passphrase is asked as usual.

### 1.4 Secrets (server)

```bash
/opt/jazu/app/deploy/make-env.sh
```

```bash
nano /opt/jazu/app/deploy/.env
```

Fill in:

- `PRODUCTION_PHONE_ALLOWLIST`: your test numbers, `+7…` separated by commas.
- `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_ACCESS_TOKEN`: from Meta → WhatsApp → API Setup. For
  production use a permanent **System User** token with `whatsapp_business_messaging` only (the
  temporary token on the API Setup page expires in 24 hours).
- `WHATSAPP_OTP_TEMPLATE`, `WHATSAPP_OTP_TEMPLATE_LANGUAGE`: see 1.6. Until the template is
  approved, leave them empty: everything starts, but sign-in returns an error.

Save a copy of `.env` in your password manager (it is the only way to read old backups' roles and
the sessions' `AUTH_SECRET`). Do not paste it into chats.

### 1.5 Start (server)

```bash
cd /opt/jazu/app/deploy && docker compose up -d --build
```

The first run builds the image (a few minutes), initialises PostgreSQL (roles and databases from
`postgres-init/10-roles.sh`), applies the migrations and starts the API.

```bash
docker compose ps
```

`db`, `auth`, `api` should be `healthy`; `migrate` is `exited (0)`. `sms-hook` restarts until the
WhatsApp values are filled in (it refuses to start without them).

```bash
curl -s http://127.0.0.1:3000/v1/health
```

Expected: `{"status":"ok","database":"connected","authDelivery":"supabase","environment":"production"}`.

### 1.6 WhatsApp authentication template (Meta Business Manager)

WhatsApp Manager → Message templates → Create → category **Authentication**, "Copy code" button,
language Russian (`ru`), for example the name `jazu_login_code`. Meta writes the text itself
("<code> — ваш код подтверждения…"); add the security recommendation and a 5-minute expiry.
After approval put the name and language into `.env` and run:

```bash
cd /opt/jazu/app/deploy && docker compose up -d
```

```bash
docker compose logs --tail=20 sms-hook
```

It should print `send-sms hook listening on 0.0.0.0:8081 (WhatsApp template …)`. With the test
number, add every recipient (up to 5) in API Setup → "To" first.

### 1.7 Caddy: jazu.me and api.jazu.me (server)

Both site blocks live in the repository: `deploy/jazu.me.caddy` (the static site plus the client
booking page `jazu.me/book/<slug>`, proxied to the API) and `deploy/api.jazu.me.caddy` (the API;
old `api.jazu.me/book/…` links redirect to `jazu.me`). `/etc/caddy/Caddyfile` only imports them.
Keep a copy of the old Caddyfile, then install:

```bash
cp /etc/caddy/Caddyfile /etc/caddy/Caddyfile.bak-$(date +%Y%m%d)
```

```bash
cp /opt/jazu/app/deploy/jazu.me.caddy /opt/jazu/app/deploy/api.jazu.me.caddy /etc/caddy/ && printf 'import jazu.me.caddy\nimport api.jazu.me.caddy\n' > /etc/caddy/Caddyfile
```

```bash
caddy validate --config /etc/caddy/Caddyfile && systemctl reload caddy
```

If validation fails, restore the copy (`cp /etc/caddy/Caddyfile.bak-… /etc/caddy/Caddyfile`).
The API's `PUBLIC_ORIGIN` in `.env` must be `https://jazu.me`: the customer endpoints accept
requests only from the booking page's own origin. Check on the **Mac**:

```bash
curl -s https://api.jazu.me/v1/health
```

```bash
curl -sI https://jazu.me/book/test | head -1 && curl -sI https://api.jazu.me/book/test | grep -i '^location'
```

Expected: `HTTP/2 200` (or 404 for a slug that does not exist) and `location: https://jazu.me/book/test`.
The `jazu.me` site must still open as before.

### 1.8 Daily backups (server)

```bash
cp /opt/jazu/app/deploy/systemd/jazu-backup.service /opt/jazu/app/deploy/systemd/jazu-backup.timer /etc/systemd/system/
```

```bash
systemctl daemon-reload && systemctl enable --now jazu-backup.timer && systemctl start jazu-backup.service
```

```bash
ls -lh /var/backups/jazu && systemctl list-timers jazu-backup.timer
```

Every night at 04:00 Almaty time `deploy/backup.sh` writes `masterapp-*.dump` and `auth-*.dump`
(pg_dump custom format, checked with `pg_restore --list`) and `globals-*.sql` (roles) to
`/var/backups/jazu` (mode 700) and deletes files older than 14 days. A failed run shows up in
`systemctl status jazu-backup.service`.

**Off-box copy (to do).** A backup on the same disk does not survive losing the VPS. Keep a second
copy that also stays in Kazakhstan: a second small hoster.kz VPS (or another KZ provider's
storage) that pulls `/var/backups/jazu` daily over SSH with its own read-only key, ideally
encrypted (for example with `age`) before it leaves the server. Never copy backups to a foreign
cloud (iCloud, Google Drive, S3 outside KZ): they contain clients' personal data.

### 1.9 Point the apps at production

Release builds of both apps use `https://api.jazu.me/v1`; debug builds stay on staging. The iOS
`MasterApp Prod` scheme and the Android `prod` build type run production from Xcode or Android
Studio (see `ios/README.md` and `android/README.md`). Production builds share booking links as
`https://jazu.me/book/<slug>` (iOS `MasterAppBookingURL` in `Info-Release.plist`, Android
`BOOKING_URL`); debug builds derive the link from the staging API address as before.

### 1.10 Push notifications

The API sends pushes itself: to Apple over HTTP/2 with an APNs key (.p8), to Android through
Firebase Cloud Messaging (HTTP v1) with a service account. Every value is optional: without the
APNs values iOS pushes are off, without `FCM_SERVICE_ACCOUNT_BASE64` Android pushes are off. A
half-filled pair (a key ID without its key) or a value that is not base64 stops the API at start.

On the Mac, put each file into one base64 line (it goes to the clipboard, not the screen):

```bash
base64 -i ~/Downloads/AuthKey_XXXXXXXXXX.p8 | tr -d '\n' | pbcopy
```

Then on the server, in `/opt/jazu/app/deploy/.env`:

- `APNS_TEAM_ID=J99F52W3Q9`, `APNS_BUNDLE_ID=me.jazu.app`.
- `APNS_KEY_ID_PROD`, `APNS_PRIVATE_KEY_BASE64_PROD`: the key for the production APNs host
  (TestFlight and App Store builds).
- `APNS_KEY_ID_SANDBOX`, `APNS_PRIVATE_KEY_BASE64_SANDBOX`: the key for the sandbox host. Set it in
  production too: a Release build run from Xcode registers a sandbox token against `api.jazu.me`.
  A key allowed for both hosts can be used for both pairs.
- `FCM_SERVICE_ACCOUNT_BASE64`: the Firebase service account JSON (Project settings → Service
  accounts → Generate new private key), base64 like the key above.

Apply with `docker compose up -d`. Staging (Render) takes the same variables in the service's
Environment settings; the sandbox key and FCM are enough there.

Delete the downloaded `.p8` and JSON after saving them in the password manager. Never paste them
into chats.

### 1.11 WhatsApp reminders to clients

The API reminds clients on WhatsApp before a confirmed visit, at the time the master chose (1, 2
or 3 hours before, 9:00 on the visit day, 19:00 the day before or 24 hours before; by default two
hours, `backend/src/reminder-settings.ts`)
(`backend/src/client-reminders.ts`): always for visits booked on the web page, and for visits the
master booked when the master turned the switch on. It uses the same `WHATSAPP_PHONE_NUMBER_ID` and
`WHATSAPP_ACCESS_TOKEN` as the sign-in codes and its own template. Without
`WHATSAPP_REMINDER_TEMPLATE` reminders are off; the API log says which at start.

Template (WhatsApp Manager → Message templates → Create): category **Utility**, name for example
`jazu_visit_reminder`, language Russian (`ru`), no header, no buttons. Body with five variables in
this order (the API fills them; Meta asks for a sample of each):

```
Здравствуйте, {{1}}! Напоминаем о записи к мастеру {{2}} {{3}} в {{4}}. Адрес: {{5}}.
Если планы изменились, пожалуйста, сообщите мастеру.
```

| Variable | Value | Sample |
|---|---|---|
| `{{1}}` | client name as the master saved it | Айгерим |
| `{{2}}` | master's first and last name | Дана Ахметова |
| `{{3}}` | visit date in Kazakhstan time | 14 ноября |
| `{{4}}` | visit time | 15:00 |
| `{{5}}` | city and address of the visit's workplace (or the profile's), "—" if none | Алматы, Абая 10 |

Keep promotional words out of the text, or Meta files it as Marketing (dearer, and clients can
mute it). After approval, in `/opt/jazu/app/deploy/.env`:

```
WHATSAPP_REMINDER_TEMPLATE=jazu_visit_reminder
WHATSAPP_REMINDER_TEMPLATE_LANGUAGE=ru
```

and run `docker compose up -d`.

**With the "Confirm" and "Cancel" buttons.** A second template, for example
`jazu_visit_reminder_2`, same category, language and variables, with this body and two
**Quick reply** buttons, in this order: `Подтвердить`, `Отменить` (the API fills each button's
payload when it sends):

```
Здравствуйте, {{1}}! Напоминаем о записи {{3}} в {{4}}.
Мастер: {{2}}
Адрес: {{5}}
Пожалуйста, подтвердите или отмените запись кнопкой ниже.
```

The taps come to the webhook (1.11.1), so set that up first. After approval:

```
WHATSAPP_REMINDER_TEMPLATE=jazu_visit_reminder_2
WHATSAPP_REMINDER_BUTTONS=true
```

Change both together: buttons with a template that has none, or the reverse, make Meta refuse
every reminder. "Confirm" records the client's answer (`client_reminders.client_reply`), and the
master gets a "client confirmed" notification and push (app versions that know it); "Cancel"
cancels the visit at once, like a cancellation on the web page, and the master gets the
cancellation notification and push. The client gets a short answer to each tap (in the template's
language, `WHATSAPP_REMINDER_TEMPLATE_LANGUAGE`: `whatsapp.reply.*` in `localization/strings.json`,
which the image copies), and an automatic
"nobody reads this number" answer to anything they type (once in 6 hours per number). These are
plain messages inside the 24-hour window the client opened: Meta does not charge for them. A tap
works only from the number the reminder went to, only until the visit starts, and only while the
visit is at the time the reminder named.

**With "Write to the master" as well.** A third template, `jazu_visit_reminder_2_contact`: the
same body variables, the same two Quick reply buttons in the same order, then a **Visit website**
button `Написать мастеру`, URL type **Dynamic**, `https://jazu.me/c/{{1}}` (sample
`https://jazu.me/c/AbCdEf123456`). The body may end with "Если есть вопросы — напишите мастеру."
Submit it only once `https://jazu.me/c/AbCdEf123456` answers (it shows the "not taking messages"
page), that is after this API version and the Caddy route for `/c/*` (`deploy/jazu.me.caddy`) are
live. After approval:

```
WHATSAPP_REMINDER_CONTACT_TEMPLATE=jazu_visit_reminder_2_contact
```

Masters turn the button on in the app (More → Booking settings → "Write to the master" in reminders) and give the number clients
may write to; the API then sends their reminders with this template. The link carries a random
code per master, not the number: `/c/<code>` redirects to `https://wa.me/<number>` while the
master keeps the button on, and otherwise shows a short "not taking messages" page in the
template's language. Turning it off or changing the number also applies to reminders already
sent.

Check `docker compose logs api | grep -i reminder`: it prints
`WhatsApp reminders to clients: on.` and later `client reminders: sent N, failed M.` A failure
shows only Meta's error code (for example 131026: the number is not on WhatsApp). Each reminder is
recorded in the `client_reminders` table and goes out at most once.
Right before sending, the visit is checked again: one cancelled, moved or switched off in the
meantime is marked `skipped`. Every reminder, web bookings included, counts toward three limits:
40 per master in any 24 hours, 5 per client in any 24 hours, and 150 per master in a calendar
month of the master's time zone (Kazakhstan time for Kazakhstan masters). One over a limit is not sent, then or later. A visit booked on
the web page is reminded at the number the client confirmed with a code, not at the client card's
number, which the master can edit. Links are removed from the names and the address, so a master
cannot use the company's number for spam.

Until Meta verifies the business, the test number reaches only the recipients listed in API Setup.

#### 1.11.1 WhatsApp webhook

Meta sends incoming messages and button taps to `https://api.jazu.me/v1/whatsapp/webhook`
(`backend/src/whatsapp-webhook.ts`): the reminder buttons' taps and anything clients type
(`backend/src/whatsapp-replies.ts`, see 1.11). Without `WHATSAPP_APP_SECRET` the webhook answers 404.

1. In `/opt/jazu/app/deploy/.env`:
   - `WHATSAPP_APP_SECRET`: Meta for Developers → your app → App settings → Basic → App secret.
   - `WHATSAPP_WEBHOOK_VERIFY_TOKEN`: a random string you make yourself, at least 32 letters or
     digits (`openssl rand -hex 32`). `make-env.sh` fills one in on a new server.

   Keep both in the password manager. Run `docker compose up -d`;
   `docker compose logs api | grep -i webhook` prints `WhatsApp webhook: on.`
2. Check it from anywhere before going to Meta (it must print `12345`):

   ```bash
   curl "https://api.jazu.me/v1/whatsapp/webhook?hub.mode=subscribe&hub.verify_token=<token>&hub.challenge=12345"
   ```

3. Meta for Developers → your app → WhatsApp → Configuration → Webhook: Callback URL
   `https://api.jazu.me/v1/whatsapp/webhook`, Verify token: the same string → **Verify and save**.
4. Under **Webhook fields**, subscribe to `messages`.
5. If no updates arrive after that, subscribe the app to the WhatsApp Business Account once
   (the WABA id is on WhatsApp → API Setup):

   ```bash
   curl -X POST "https://graph.facebook.com/v23.0/<WABA id>/subscribed_apps" -H "Authorization: Bearer <WHATSAPP_ACCESS_TOKEN>"
   ```

Every update must carry Meta's `X-Hub-Signature-256`, computed with the app secret; anything else
is refused with 401. If the token or the secret leaks, make a new one, change it in `.env` and in
Meta, and press **Verify and save** again.

### 1.12 Support contacts

The apps' "Help & support" screen (also on the sign-in and registration screens) reads its
contacts from the public `GET /v1/support`. Without settings it uses the defaults in
`backend/src/support.ts`. To change them without an app release, set any of these in
`/opt/jazu/app/deploy/.env` and run `docker compose up -d`:

```
SUPPORT_WHATSAPP=+77001234567
SUPPORT_EMAIL=support@jazu.me
SUPPORT_HOURS=10:00–20:00 (GMT+5)
SUPPORT_SITE_ORIGIN=https://jazu.me
```

A malformed value stops the API at start with a message naming the variable. The static pages
`site/support/` (Kazakh, the App Store Support URL), `site/ru/support/` and `site/en/support/` carry the
same contacts in their HTML: update them in the same change.

### 1.13 Store review account

App Store and Google Play reviewers cannot receive the WhatsApp code, so one number gets a fixed
code through GoTrue's test OTP. GoTrue sends nothing for it; the API still applies its own limits
(one code a minute, 10 an hour, 5 attempts). In `/opt/jazu/app/deploy/.env`:

```
REVIEW_TEST_OTP=77001234567:482915
REVIEW_TEST_OTP_VALID_UNTIL=2026-12-31T00:00:00Z
```

- The number is written without `+`. With a closed sign-in it must also be in
  `PRODUCTION_PHONE_ALLOWLIST` (with `+`).
- Use a random code, never `123456`. Several numbers: `num:code,num:code`.
- The code works only until `REVIEW_TEST_OTP_VALID_UNTIL` (UTC). Without it the code is off. Set it
  for the review period and extend it before the next submission.
- Apply with `docker compose up -d auth` (and `api` if the allowlist changed). A malformed value
  stops GoTrue at start.
- While it is on, anyone with the code signs in to that account: the reviewer sees its clients and
  can delete it (the deletion flow is part of the review). Prefer a separate number with demo
  data whose clients have non-existent numbers, so reminders reach nobody.
- In App Store Connect (App Review Information) and Google Play Console (App content → App
  access) give the number as the user name and the code as the password, with a note that sign-in
  normally uses a WhatsApp code.

### 1.14 Store purchases (Jazu Premium)

The server grants Premium only from what the stores report (`backend/src/subscriptions.ts`).

**Products and the free month.** Both plans get the first month free (site Terms, section 6). The
apps show the free month, "Try for free" and the trial terms only for a plan whose store offer is a
free trial, so set it up on each plan:

- App Store Connect → the app → Subscriptions: one group with `me.jazu.app.premium.monthly` and
  `me.jazu.app.premium.yearly`. On **each** product: Subscription Prices → Introductory Offers →
  Free, 1 month, all countries. Apple gives it once per group.
- Play Console → Monetization → Subscriptions → `premium`: base plans `monthly` and `yearly`. On
  **each**, an offer with a free trial of 1 month for new customers (who never had this
  subscription).

**App Store.** App Store Connect → the app → App Information → App Store Server Notifications:
version 2, `https://api.jazu.me/v1/app-store/notifications` for both Production and Sandbox.
Nothing else: Apple signs the data, and the server checks it against Apple's root certificate.

**Google Play.** The app sends the purchase token; the server reads the purchase from the Google
Play Developer API and acknowledges it there (Google refunds a purchase left unacknowledged for
three days). Without these values `POST /v1/subscriptions/google` answers 503 and Android purchases
wait.

1. Google Cloud (the project linked to Play Console): enable the *Google Play Android Developer
   API*, create a service account and a JSON key for it.
2. Play Console → Users and permissions → invite the service account's e-mail with, for this app,
   *View financial data* and *Manage orders and subscriptions*.
3. Real-time developer notifications: in Google Cloud create a Pub/Sub topic (for example
   `play-notifications`) and give `google-play-developer-notifications@system.gserviceaccount.com`
   the *Pub/Sub Publisher* role on it. Play Console → the app → Monetization setup → Real-time
   developer notifications: that topic, *Subscriptions, voided purchases and all one-time
   products*; *Send test notification* should arrive.
4. On the topic, a **push** subscription to `https://api.jazu.me/v1/google-play/notifications` with
   *Enable authentication*: a service account for Pub/Sub to sign as (it may be a separate one
   without any role) and the audience `https://api.jazu.me/v1/google-play/notifications`. Pub/Sub's
   own service agent needs *Service Account Token Creator* on that account.
5. In `/opt/jazu/app/deploy/.env`: `GOOGLE_PLAY_SERVICE_ACCOUNT_BASE64` (the JSON key from step 1,
   base64 on one line as in 1.10), `GOOGLE_PLAY_PUSH_AUDIENCE` (the audience from step 4) and
   `GOOGLE_PLAY_PUSH_EMAIL` (the account Pub/Sub signs as). Apply with `docker compose up -d`.

Notifications without Google's token for that audience and account are refused with 401. License
testers' purchases count like real ones, as Sandbox purchases do on iOS.

## 2. Updating

**Mac**, after the change is merged into `main` and checked out:

```bash
deploy/push.sh
```

**Server:**

```bash
cd /opt/jazu/app/deploy && /opt/jazu/app/deploy/backup.sh && docker compose up -d --build
```

The backup runs first because `migrate` applies new migrations before the new API starts.
A migration error stops the update: `migrate` exits non-zero and the new API is not started.
Read `docker compose logs migrate`, check `docker compose ps`, and roll back (section 3) if the
API is down.

## 3. Rollback

Code only (no migration in between): check out the previous commit on the Mac, run
`deploy/push.sh`, then `docker compose up -d --build` on the server.

If a migration already ran, restore the database from the backup taken before the update (section 4).

## 4. Restore from a backup (server)

Stop the API so nothing writes meanwhile, then restore the app database (and, if needed, `auth`):

```bash
cd /opt/jazu/app/deploy && docker compose stop api sms-hook auth
```

```bash
docker compose exec -T db pg_restore -U postgres -d masterapp --clean --if-exists --no-owner --role=masterapp_owner < /var/backups/jazu/masterapp-YYYYMMDDTHHMMSSZ.dump
```

```bash
docker compose exec -T db pg_restore -U postgres -d auth --clean --if-exists --no-owner --role=supabase_auth_admin < /var/backups/jazu/auth-YYYYMMDDTHHMMSSZ.dump
```

```bash
docker compose up -d
```

`up` re-runs `migrate`, which also re-grants the API role. On a brand-new server, first run 1.2–1.5
with the **same** `.env` (so the role passwords match), then restore as above.

Test a restore once after setup, and then every few months: a backup that was never restored is
not known to work.

## 5. Everyday commands (server)

```bash
cd /opt/jazu/app/deploy && docker compose ps
```

```bash
docker compose logs --tail=100 api
```

```bash
docker compose exec db psql -U postgres -d masterapp
```

Logs contain no phone numbers, codes or tokens by design; keep it that way when adding logging.
GoTrue cannot redact the phone number from its own log lines, so `deploy/compose.yaml` fixes
`GOTRUE_LOG_LEVEL: fatal`; it is not read from `.env` or the shell, so no setting there can bring
the phone numbers back. Sign-in failures show up in `docker compose logs sms-hook`.
If GoTrue itself must be diagnosed, add the explicit override file for one run:

```bash
docker compose -f compose.yaml -f compose.gotrue-debug.yaml up -d --force-recreate auth
```

Never add `compose.gotrue-debug.yaml` to `COMPOSE_FILE` in `.env`.

When done, recreate it with the default. The old container's log, with the phone numbers in it,
is deleted together with the container:

```bash
docker compose up -d --force-recreate auth
```

## 6. Later

- Shorter booking links `jazu.me/<slug>` (without `/book/`): proxy paths that are not site files
  to the API. Reserved site paths (`kk`, `en`, `privacy`, `terms`, `icons`, `site.css`,
  `robots.txt`) must then not be valid slugs.
- SMS fallback in `backend/src/sms-hook.ts` once a KZ SMS provider is chosen.
- Off-box backup copy in Kazakhstan (1.8).
- Open sign-in after Meta business verification and the privacy policy update: clear
  `PRODUCTION_PHONE_ALLOWLIST`, set `PRODUCTION_OPEN_SIGN_IN=true`, `docker compose up -d`.
