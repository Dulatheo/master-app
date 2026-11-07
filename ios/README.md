# MasterApp: iOS with a real database

## Server

The app connects to `https://masterapp-staging.onrender.com/v1`. The address is set in `Info-Debug.plist` and `Info-Release.plist`, so it works for Run, Profile (Instruments) and Archive, and when the app is opened on a phone without Xcode. Before publishing to the App Store, replace the address in `Info-Release.plist` with production. The app accepts HTTPS only; a local server on the Mac is not used.

Use `+77000000001` to sign in as a master and `+77000000002` as a booking-site client. After requesting a code, run `backend/staging/read-code.sql` in the Supabase SQL Editor. No SMS is sent; the numbers' access lasts 7 days from when the Hook was configured. [Staging guide](../backend/STAGING.md).

The master's links and QR codes point to Render. If the first request hangs after idling, open [health](https://masterapp-staging.onrender.com/v1/health), wait for a response and sign in again.

## 1. Run the app in Xcode

1. Open `ios/MasterApp/MasterApp.xcodeproj`.
2. At the top of Xcode, choose the **MasterApp** scheme and an iPhone simulator, e.g. **iPhone 17 Pro Max**, or a connected iPhone.
3. Press **▶ Run** or **Command+R**. A normal run uses the Debug configuration.
4. Wait for the phone entry screen.

## 2. Sign in with a test number

1. The screen already shows the **+7** prefix. Enter the remaining **7000000001** — the full number is **+77000000001**.
2. Tap **«Получить код»** ("Get code").
3. Run `backend/staging/read-code.sql` in the Supabase SQL Editor and find the code for this number.
4. Enter the six digits in the app and confirm.

Each sign-in request is valid for 5 minutes; a new request is available after 60 seconds. The code is checked by a real GoTrue; no SMS is sent. After five wrong attempts a new code is required, and there are hourly rate limits too.

SMS and Telegram currently send nothing. Only two test numbers are allowed: **+77000000001** and **+77000000002**. A real number will not work yet.

## 3. Set up the profile and save the first booking

1. On first sign-in, complete the profile setup. Enter a name; made-up details are fine for testing.
2. Add a service, e.g. «Маникюр» (manicure), **60 minutes**, **7 000 ₸**.
3. Choose working days and hours. A regular break must fall inside the working day.
4. On the last step tap **«Готово»** ("Done"). The app waits for the server to confirm.
5. In **«Клиенты»** (Clients), add a test client, e.g. "Test client" with the number **+77000000003**. This is the client's contact; no messages are sent to it.
6. Create a booking: choose the client, a service, a future working day and a free time, then save.
7. Check the booking in the schedule and on the client card. Home shows only today's bookings, so tomorrow's visit will not be there.

To check persistence, quit the app in the simulator and launch it again. No new code is needed: the session is stored in Keychain, iOS's secure storage. Clients, profile and bookings load from the server.

The sign-out button revokes the current session but does not delete clients or bookings. After signing out, a new code is required to sign in. A session lasts 30 days from sign-in; there is no automatic renewal yet.

## 4. What else to check

- **Photos:** in «Ещё» (More), open profile editing, choose an avatar and add up to six work photos. Save, restart the app — the photos should load again. To delete the avatar tap «Удалить фото» ("Delete photo"), and for a work photo tap the cross on its card; then save the profile. If you close editing without saving, photo changes are not sent to the server.
- **Cancellation:** cancel one visit and confirm. It disappears from the active schedule and the time frees up; the client card keeps a cancellation mark. The other visits of a series remain.
- **Break:** add a one-off break. The server will not allow booking a client during it.
- **Closing a day:** close a date. New bookings become unavailable, existing ones stay visible. Open the date again.
- **Changing the schedule:** move the start of work or remove a working day that already has a booking. The saved visit stays visible on the timeline; new bookings must match the updated schedule.
- **Connection error:** turn off the internet on the device or Mac and try to add a client. The app shows an error; an unfinished save must not look successful. Turn the internet back on and retry.
- **Saved, but refresh failed:** if the server already confirmed a booking but the follow-up load failed, a notice with a refresh button appears. There is no need to create the booking again.

In this version, working time is always computed in **Asia/Almaty**, even if the phone's time zone is different. Prices are shown in tenge. Availability is computed from the loaded schedule, and the server checks it again on save — another request may have taken the slot.

## 5. Current limitations

- Photos are saved with the profile and loaded after sign-in. Originals are downscaled to 1600 pixels on the long side; these are images for the app, not an archive of source photos. If a photo failed to upload, long-press it and choose retry. Such an error does not remove the photo from the profile.
- Client web booking works: in «Ещё» (More) enable «Онлайн-запись» (Online booking), then copy the link or show the QR code. [Step-by-step check](../backend/README.md#client-booking-by-link).
- Web requests require confirmation by default: refresh Home or «Уведомления» (Notifications) and tap «Подтвердить» / «Отменить запись» (Confirm / Cancel booking). Requests reserve the time and are marked in the schedule. In the online booking settings, the «Без подтверждения мастера» ("Without master confirmation") switch enables automatic confirmation for new requests only.
- In profile editing, under «Моя работа» (My work), photos are split into work, diplomas and workplace (up to 6 in total). They are shown on a separate master profile page when the name/avatar on the site is tapped.
- No real SMS, Telegram codes, reminders, push notifications or payments. New requests appear after the app refreshes its data.
- Notification settings are local, for the current session only. Notifications are not sent.
- A client's visit list comes from the database, but completing a visit and recording payments are not implemented yet. Demo totals and history are hidden in the normal app. The "regular" and "long time no see" client categories are not computed yet.
- New changes cannot be saved without a connection to the API. There is no queue for sending later and no persistent on-device copy of the client base yet.
- A release needs a production HTTPS address and real code delivery.

## For developers

`App/BackendClient.swift` handles requests, Keychain, and retrying requests with the same identifier after an ambiguous network error. `App/BackendModels.swift` maps API models to screen models. `Core/Session/AuthSession.swift` signs in and out and runs the request rules; the stores in `Core/Stores` and the feature folders save changes through the API — see [architecture](../docs/architecture.md).

Environments are chosen by build configuration:

| Scheme / configuration | Server | Use |
|---|---|---|
| `MasterApp` (Run uses Debug) | dev: `https://masterapp-staging.onrender.com/v1` (`Info-Debug.plist`) | everyday development, test data only |
| `MasterApp Prod` (Run uses Release) | production: `https://api.jazu.me/v1` (`Info-Release.plist`); booking links `https://jazu.me/book/<slug>` (`MasterAppBookingURL`) | checking production from Xcode; no HTTP debug log |
| Archive (Release, both schemes) | production | TestFlight and the App Store |

Pick the scheme next to the Run button in Xcode. Both schemes install the same app (one bundle ID), so switching replaces it; the session is stored per server address, so the other environment asks you to sign in again. Never run production with the Debug configuration: it writes request and response bodies to the HTTP debug log.

The address can also be overridden with the `MASTERAPP_API_URL` launch variable (only while launched from Xcode); it must be HTTPS and include `/v1`. If no address is set, the app shows a configuration error. HTTP is allowed only for the loopback servers of `npm run test:ios` tests (DEBUG flag); in the app itself App Transport Security blocks it.

The demo `AppDependencies()` (no backend, mocks) remains for SwiftUI Previews and older checks. The normal `RootView()` always creates the dependencies with a `BackendClient`; an arbitrary sign-in code does not bypass it.

From the `backend` folder:

```sh
npm test
npm run test:ios
```

The first command tests the server. The second, on macOS, compiles the real iOS state code, starts a separate API with a temporary PostgreSQL schema and checks the interaction, network errors and existing schedule logic. User tables are not cleared. The UI itself is checked separately in the simulator.

### Host tests without a server

The tests in `MasterApp/Tests/` are standalone programs with `@main`; there is no XCTest target. To run the ones that need no database, API or simulator, on macOS:

```sh
ios/MasterApp/Tests/run-host-tests.sh
```

The script can be started from any folder. It compiles each test with `swiftc` together with the app sources it needs, runs it and prints `PASS <name>`; on a failure it prints the test's output and `FAIL <name>` and stops. `BackendIntegrationTests` needs a real API and runs only through `npm run test:ios`.

`MasterApp/Tests/host-test-sources.txt` lists the app files compiled into every host test, one per line, relative to `MasterApp/MasterApp`. It is shared by `run-host-tests.sh` and `backend/scripts/test-ios.mjs`. When you add, move or rename a file that the tests use, update this list as well as `project.pbxproj`.
