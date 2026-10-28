# MasterApp test environment: Supabase + Render

The configuration is prepared in the repository. Having these files does not yet mean the server is deployed: it needs Supabase Auth settings, secrets in Render and a first successful deploy.

- Supabase project: `masterapp-staging`.
- Project URL: `https://wofsssommirmgsywnawc.supabase.co`.
- Region: `eu-central-1`, Frankfurt.
- Render: one Web Service, Frankfurt region, Free plan.
- Data: only made-up clients and bookings, separate tester accounts.

The apps and the site talk to our NestJS API. Data is stored in Supabase PostgreSQL. Testing uses a separate sign-in mode with the code `000000`; the normal Supabase Auth mode is also kept. The apps do not need to be rewritten to connect to Supabase directly. The production environment in Kazakhstan will be separate.

## 1. Supabase settings

Open the created project.

1. In the Data API settings, turn off **Enable Data API**. MasterApp uses a direct PostgreSQL connection. Do not add the `masterapp` schema to the list of exposed schemas.
2. In **Settings → API Keys**, find the **Publishable key** (`sb_publishable_…`). If the project shows only legacy keys, `anon` works, but not `service_role` and not a secret key. Save the value for Render; do not send it in chats together with other secrets.
3. Click **Connect → Session pooler** and copy the PostgreSQL string on port **5432**. Substitute the password set when the project was created. Special characters in the password must be URL-encoded. Copy the pooler address from the dashboard; do not build it by hand.
4. Do not use the Transaction pooler on port 6543: our backend uses persistent connections and session settings.

String format (this is a template, not a real password):

```text
postgresql://postgres.wofsssommirmgsywnawc:PASSWORD@POOLER_HOST:5432/postgres
```

The code checks that the Auth project and the database match and enables TLS with certificate verification. If a certificate trust error occurs, add the trusted Supabase certificate to `DATABASE_SSL_CA` instead of disabling TLS verification.

Tables are created automatically on first start in the **masterapp** schema; they can be viewed in the Table Editor by selecting that schema. Supabase keeps authentication accounts in the **auth** schema. The local database from the Mac does not need to be moved.

## 2. Current test sign-in: any number and code 000000

In Render → the `masterapp-staging` service → Environment, set `STAGING_AUTH_MODE=fixed-code`, save, and deploy the current version of the `feature/staging` branch. With Auto Sync off, changing only `render.yaml` does not update the existing service's settings: add the variable manually or run Manual Sync.

- The mode is allowed only with `APP_ENV=staging` and only for the Supabase project `wofsssommirmgsywnawc`. All other environment and TLS checks remain mandatory. `NODE_ENV=production` describes how Node.js runs; the test environment is defined by `APP_ENV`.
- A master on iOS/Android and a site client can enter any valid international number (`+` and 7 to 15 digits). Tap «Получить код» (Get code), then enter **000000**. No SMS is sent; the SQL Editor is no longer needed to sign in.
- `STAGING_PHONE_ALLOWLIST` and the list in the SQL Hook are not used in this mode. They do not need to be deleted.
- Supabase Auth is not called in this mode, and no accounts are created in its Authentication section. Test accounts are stored in `masterapp.masters` and `masterapp.customers`, sessions in the app's tables. Existing profiles, links and GoTrue bindings are kept.
- This does not verify phone ownership: anyone who knows a number can sign in to the corresponding test account. Use made-up data; do not move a real client base here.
- A request is valid for 5 minutes and can be used once; 5 wrong attempts are allowed. 60 seconds between requests; the limits of 10 per number / 50 per IP per hour are kept. A session lasts at most 30 days.
- `/v1/health` shows `authDelivery: "staging-fixed-code"`.

To return to Supabase Auth, set `STAGING_AUTH_MODE=supabase`, restore an explicit `STAGING_PHONE_ALLOWLIST` and restart the server. Test sessions are then no longer accepted; those accounts will need a verified sign-in through GoTrue. Do not carry test sessions into production.

## 2a. Alternative mode: Supabase Auth with an SQL Hook

These steps are needed only with `STAGING_AUTH_MODE=supabase`. They are not needed for the `fixed-code` mode.

In the Phone form, the dashboard requires Twilio keys even when test numbers are filled in. This environment uses a Send SMS Hook instead: Supabase generates and checks a real one-time code, while delivery is replaced with the private table `staging_auth.sms_inbox`. No real SMS is sent. This does not prove ownership of a real phone number, so we use only separate test accounts.

1. Open the project's [SQL Editor](https://supabase.com/dashboard/project/wofsssommirmgsywnawc/sql/new).
2. Copy the whole [staging/sms-hook.sql](staging/sms-hook.sql) file, paste it into a new query and click **Run** as the `postgres` role. It creates private tables, a function and two made-up test numbers: `+77000000001` and `+77000000002`. The numbers' access lasts 7 days. Numbers from the old Test Phone Numbers field are not needed.
3. Open [Account → Access Tokens](https://supabase.com/dashboard/account/tokens) and create a temporary Personal Access Token for this setup. Copy it; do not send it in a chat or commit it to Git. This is a separate admin token; the publishable key does not work here.
4. In your Terminal on the Mac, run:

```sh
node /Users/dulatheo/Desktop/APPS/MastersApp/master-app/backend/scripts/configure-staging-auth.mjs
```

5. The script asks you to paste the token: the input is hidden; press Enter. The token is kept only in the process's memory. The script checks the project name and, through the official Management API, enables Phone and the SQL Hook while keeping phone confirmation mandatory. The code is 6 digits, valid for 300 seconds. The old list of fixed test OTPs is cleared so it cannot bypass the Hook.
6. Wait for the **Готово** (Done) message and revoke the temporary token on the Access Tokens page. If you get an HTTP error, report only the status; do not substitute fake Twilio data. The script does not print API responses, which may contain secrets.

The script uses the official API instead of the problematic Dashboard form. Until it has been run with your access and a first sign-in has been checked, the cloud setup is not considered confirmed. In the dashboard the Hook appears as `public.masterapp_staging_sms`.

After Render starts, set `STAGING_PHONE_ALLOWLIST` to:

```text
+77000000001,+77000000002
```

In the app, request a code for one of these numbers. Then run [staging/read-code.sql](staging/read-code.sql) in the SQL Editor to get the latest valid code. Enter it in the app within 5 minutes. A repeated request changes the code, and the previous one no longer works. The table keeps only the latest code per number; expired rows are removed on the next successful delivery, and the viewing query hides them right away. The code is never returned through the MasterApp API and is not accessible to the `anon`/`authenticated` roles.

The project owner extends testing in the SQL Editor:

```sql
update staging_auth.allowed_phones
set valid_until = now() + interval '7 days'
where phone in ('+77000000001', '+77000000002');
```

Access to new codes is checked both in the Hook and in `STAGING_PHONE_ALLOWLIST`. To revoke access completely, remove the number from both lists and restart the API: sessions created earlier will then be rejected too. The test Hook is not carried into production. Before a real launch, delivery must be replaced with an SMS provider, test accounts disabled and test codes removed.

## 3. Creating the Render Web Service

First, the changes including `render.yaml` must be committed and pushed to the repository branch you select in Render. A file on the Mac is not yet visible to Render.

1. Sign in to Render and connect the `master-app` repository.
2. Choose **New → Blueprint**, this repository and the `feature/staging` branch.
3. Use `render.yaml` at the repository root.
4. Check: one Web Service `masterapp-staging`, Frankfurt region, **Free** plan, no separate Render database.
5. Enter the three values the Blueprint asks for:
   - `DATABASE_URL` — the Session pooler string with the password.
   - `SUPABASE_PUBLISHABLE_KEY` — the project's publishable key or legacy anon key.
   - `STAGING_PHONE_ALLOWLIST` — allowed numbers, comma-separated, with `+`.
6. Review the configuration and start creating the service.

Render generates `AUTH_SECRET`. Do not change it after launch unless necessary: it protects stored sessions. Keys must never end up in Git, the mobile apps, the site URL or screenshots.

The other settings are already set: `APP_ENV=staging`, `NODE_ENV=production`, `HOST=0.0.0.0`, `ENABLE_TEST_AUTH=false`, an Auth address ending in `/auth/v1`. The server gets its port and public address from Render. `PUBLIC_ORIGIN` is needed only when moving to our own HTTPS domain; give the address without a path.

Do not set **Root Directory = backend**: the server must also see the sibling `web/` folder. The Blueprint commands change into the right folder themselves:

```sh
npm --prefix backend ci --include=dev && npm --prefix backend run build
npm --prefix backend run start:staging
```

Free has no pre-deploy command, so startup applies migrations first and then starts the API. Migrations run in a transaction and are locked against concurrent application by several processes. An error stops the startup. Before later table changes that affect needed test data, make a backup.

Automatic code deploys are off. After creating the Blueprint, also set **Blueprint → Settings → Auto Sync → No** so that changes to `render.yaml` itself do not trigger an update automatically. Deploy a new code version via **Manual Deploy → Deploy latest commit**, and Blueprint changes via **Manual Sync**. This configuration does not build iOS and Android updates.

## 4. Checking the first launch

Render issues an HTTPS address for the service; the actual name may differ from `masterapp-staging.onrender.com`.

1. Open `<Render address>/v1/health`. Expected: `status: ok`, `database: connected`, `authDelivery: staging-fixed-code`, `environment: staging` (or `authDelivery: supabase` in the normal Auth mode).
2. Share only the public Render address. It will go into the iOS/Android test builds. **The Supabase Project URL must not be used in place of our API's address.**
3. Sign in with any valid test number and the code `000000`, fill in the master profile and add a service.
4. Enable online booking and open the link from another phone over mobile internet.
5. Create a booking as a client, confirm it as the master; check cancellation, overlapping times and signing in again.
6. Restart Render and check that the data persists. Stop the local API on the Mac: the cloud environment should keep working.

Free Render sleeps after 15 minutes without requests. Waking up takes about a minute and may exceed the app's timeout. Open `/v1/health` in a browser first, wait for a response and sign in again. For regular checks without this pause, a paid service can be chosen later.

## Limits of the current stage

- The database and Auth are not in Kazakhstan. This environment is for testing.
- One API process and a small number of database connections are used.
- For now the connection uses the project's `postgres` role through the session pooler. This is a separate test project; production needs a separate API user with minimal privileges and a separate migrations user.
- MasterApp does not change Supabase Auth tables. `anon` and `authenticated` have had access to the app's schema and its tables revoked; the automatic Data API should also be turned off in the dashboard.
- The browser Origin check is bound to the server's public address. Behind Render only the nearest proxy is trusted; IP detection for rate limits should be verified after the first cloud launch.
- Code tests on the Mac do not replace checking TLS, migrations, code delivery/verification and sessions in a real Supabase project.

Official guides: [PostgreSQL connection](https://supabase.com/docs/guides/database/connecting-to-postgres), [disabling the Data API](https://supabase.com/docs/guides/api/securing-your-api#disable-the-data-api), [Auth settings](https://supabase.com/docs/reference/api/v1-update-auth-service-config), [Render Blueprint](https://render.com/docs/blueprint-spec), [Render Free](https://render.com/docs/free).
