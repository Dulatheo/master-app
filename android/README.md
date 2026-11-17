# MasterApp for Android

A native Kotlin + Jetpack Compose app connected to the same NestJS API and PostgreSQL as iOS. No new server or database is needed. Signing in with the same number on the same server shows the shared profile, services, clients and bookings.

Minimum version: Android 8.0 (API 26). Build: Android SDK 36, JDK 21, Gradle 8.13 (the wrapper is in the repository). The UI is light with green accents; copy is in Russian, Kazakh and English.

## Server

The debug build uses `https://masterapp-staging.onrender.com/v1`. Open the `master-app/android` folder in Android Studio, wait for Gradle Sync and press Run — on an emulator or on a phone with USB debugging enabled. Another HTTPS address can be set via `MASTERAPP_DEBUG_API_URL` in `local.properties` or as a Gradle parameter; the app rejects HTTP and local addresses.

Test numbers: `+77000000001` (master) and `+77000000002` (booking-site client). After requesting a code, run `backend/staging/read-code.sql` in the Supabase SQL Editor. Codes are not sent by SMS; the numbers' access lasts 7 days from when the Hook was configured. [Full guide](../backend/STAGING.md).

Free Render goes to sleep: open [health](https://masterapp-staging.onrender.com/v1/health), wait for a response and retry the request in the app. Links and QR codes from the profile point to Render. Sessions are separated by API address, so changing it may require signing in again.

## What is implemented

- Sign-in by code through the existing API/GoTrue; session restore; sign-out with server-side session revocation.
- Profile setup and editing: name, specialization, experience, avatar, up to six work/diploma/workplace photos, services, prices, address, working days and break. Photos are downscaled before upload.
- Home: today's bookings, value of scheduled services, the next visit, requests with confirmation and cancellation.
- Schedule: month and week, list and timeline, free intervals, one-off breaks, closing and opening a day. Overlapping events are shown in separate columns.
- Booking an existing or new client, multiple services, a custom price and duration per visit, server-side free intervals, a note, a series every four weeks (up to 13 visits).
- Clients: search, categories, creation separate from booking, client card, notes, upcoming and past visits, call and WhatsApp.
- Online booking: enabling publication, link and QR, an auto-confirmation switch. Requests from the existing web app are visible on Android.
- The notifications section shows real pending requests and cancellations. Refresh by swiping down or when returning to the app. The check mark marks notifications as read on this device without confirming requests.
- Russian, Kazakh and English; the chosen language and schedule view are saved.

Working dates are computed in UTC+5, as in the current Kazakhstan API, regardless of the phone's time zone and its time zone database version.

History and totals are computed from server bookings. These are visit values, not confirmed payments. A "new" client has fewer than two past visits, a "regular" one has two or more; "long time no see" means the last past visit was more than 90 days ago.

Android keeps MasterApp's workflows and brand colors but uses standard Material 3 components: NavigationBar, TopAppBar, OutlinedTextField, SegmentedButton, DatePickerDialog, ListItem, Card, Switch and standard buttons. iOS screenshots serve as a reference for content and logic, not as a visual template. The schedule calendar and timeline are specialized app elements; the booking form stays on one screen. Push, real SMS, reminders, payments and subscriptions are not connected yet — these are shared limitations of the current product. Clients still book through the web link; the Android app is for masters.

## Checking with iOS and web

1. Sign in on iOS and Android with the same number on the same server.
2. Create a client and a booking on Android; refresh Home on iOS. The data should match.
3. On Android, open «Ещё» (More) and enable online booking with manual confirmation.
4. Open the link in a browser and book as a client with another allowed test number.
5. Refresh Android: the request appears on Home and in notifications. Confirm it.
6. Check cancellation, freeing up time, series, breaks and closed days.
7. Close and reopen the Android app: no new code is needed while the session is valid.

## Build and tests

From the `android` folder:

```sh
./gradlew :app:assembleDebug :app:lintDebug :core:test :app:testDebugUnitTest
```

APK: `app/build/outputs/apk/debug/app-debug.apk`. It can also be copied to a phone and installed manually after allowing installs from that source.

- `core:test`: tests for URLs, money, time zone, retries, overlaps, serialization, resubmission and session isolation.
- `app:testDebugUnitTest`: Robolectric + Compose — local screen and navigation tests, no emulator. Test screen images: `app/build/screenshots/`.
- `app:lintDebug`: Android lint. HTTP is forbidden in all builds.

For an end-to-end check with real PostgreSQL, GoTrue and NestJS, from the `backend` folder:

```sh
npm run test:android
```

This needs a running local PostgreSQL and an installed GoTrue binary (`npm run auth:setup`); the main API does not need to be running. The test creates a random schema and a separate temporary auth database, starts the API and GoTrue on free ports, checks the Kotlin client and removes only its own test data when done. It also covers web-client requests and manual and automatic confirmation. Without this command the live test is skipped in a normal `core:test`.

## Structure

- `app/` — Compose screens, Android Keystore, photo upload, device settings.
- `core/` — Kotlin models, API, address validation, time and calculations; JVM tests without Android.
- `../localization/strings.json` — strings shared by iOS/Android, copied into assets at build time.
- `app/src/main/assets/android-strings.json` — additional Android copy and current explanations of server features.

The token is stored encrypted with AES-GCM using an Android Keystore key, bound to the API address and excluded from backup/device transfer. PostgreSQL passwords, the GoTrue key and SMS secrets are not in the app. A network error does not drop the sign-in; a 401 from the protected API requires signing in again. After a server-confirmed save, a refresh error is shown separately from an error in the save itself.

## Before publishing

Environments are chosen by build type, at build time; the address is not shown on the sign-in screen:

| Build type | Server | Application ID | Use |
|---|---|---|---|
| `debug` | dev: `https://masterapp-staging.onrender.com/v1` (override with `MASTERAPP_DEBUG_API_URL`) | `me.jazu.app.debug` | everyday development, test data only |
| `prod` | production: `https://api.jazu.me/v1`, booking links `https://jazu.me/book/<slug>` (`BOOKING_URL`) | `me.jazu.app.prod` | checking production from Android Studio; signed with the debug key, not debuggable |
| `release` | production: `https://api.jazu.me/v1` (override with `-PMASTERAPP_API_URL`) | `me.jazu.app` | Google Play |

In Android Studio: Build → Select Build Variant → `prod` for the `app` module. From the command line:

```sh
./gradlew :app:installProd
./gradlew :app:bundleRelease
```

### Release signing (Google Play upload key)

Google Play accepts only a release bundle signed with the upload key. The keystore and its passwords never go into
git or chat: keep the `.jks` file outside the repository (and backed up; losing it means asking Google to reset the
upload key) and name it in `local.properties`:

```properties
MASTERAPP_UPLOAD_STORE_FILE=/Users/you/keys/jazu-upload.jks
MASTERAPP_UPLOAD_STORE_PASSWORD=...
MASTERAPP_UPLOAD_KEY_ALIAS=upload
MASTERAPP_UPLOAD_KEY_PASSWORD=...
MASTERAPP_VERSION_CODE=1   # raise it for every upload to Google Play
```

Create the keystore once (it asks for the passwords):

```sh
keytool -genkeypair -v -keystore ~/keys/jazu-upload.jks -alias upload -keyalg RSA -keysize 4096 -validity 10000
```

Then `./gradlew :app:bundleRelease` writes `app/build/outputs/bundle/release/app-release.aab`, signed with that key.
Enroll in Play App Signing when uploading: Google keeps the app signing key and the upload key only proves the
upload is yours. Without these properties the release bundle is unsigned and Google Play rejects it.

### Push notifications (Firebase)

Pushes come through Firebase Cloud Messaging, without `google-services.json` and the google-services plugin: the
Firebase values are Gradle properties, set in `local.properties` (not in git) or with `-P`. Take them from the
Firebase console → Project settings: the project ID, the sender ID (Cloud Messaging → Sender ID), the Web API key,
and the App ID of each of the three Android apps.

```properties
MASTERAPP_FIREBASE_PROJECT_ID=...
MASTERAPP_FIREBASE_SENDER_ID=...
MASTERAPP_FIREBASE_API_KEY=...
MASTERAPP_FIREBASE_APP_ID=1:...:android:...        # me.jazu.app (release)
MASTERAPP_FIREBASE_APP_ID_DEBUG=1:...:android:...  # me.jazu.app.debug
MASTERAPP_FIREBASE_APP_ID_PROD=1:...:android:...   # me.jazu.app.prod
```

A build without them works as before, only without pushes. The payload, the tap targets and the API are in
`docs/push-notifications.md`.

The three apps install side by side. Each keeps its own sign-in (the session is bound to the API address). The production API, an SMS provider, legal documents and account deletion are separate tasks before publishing. The debug APK can be tested now; it is not a finished Google Play release.
