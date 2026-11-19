# Push notifications

The master's apps get a push when a client acts on the booking page: the same events as the
inbox (`GET /v1/notifications`). The backend sends them itself (`backend/src/push.ts`,
`backend/src/push-delivery.ts`): to Apple over HTTP/2 with an APNs key, to Android through FCM
HTTP v1. Setup of the keys: `docs/deploy-production.md`, 1.10.

## Events

| `type` | When | Title key | Tap opens |
|---|---|---|---|
| `booking_request` | A client booked online. The visit is `pending` (a request to confirm) or, with auto-confirm, `scheduled` | `push.bookingRequest.title` (pending) or `push.newBooking.title` (scheduled) | The home screen |
| `request_cancelled` | The client cancelled a request that was still pending | `push.requestCancelled.title` | The visit `eventId` (the visit sheet) |
| `booking_cancelled` | The client cancelled a confirmed visit | `push.bookingCancelled.title` | The visit `eventId` (the visit sheet) |
| `booking_confirmed` | The client tapped "Confirm" in the WhatsApp reminder | `push.bookingConfirmed.title` | The visit `eventId` (the visit sheet). Only to installs registered with `"confirmations":true` |

The body key is always `push.body` with three arguments, always in this order:

1. `serviceName`: the visit's services, several joined by ` + `;
2. `clientName`;
3. `eventDateTime`: the visit's start as `dd.MM HH:mm` in the master's time zone.

For example "Женская стрижка, Айгерим, 14.11 15:00" with `push.body` = `"%1$@, %2$@, %3$@"`. iOS
gets them as `loc-args` (APNs passes arguments by position only) and also by name next to `aps`;
Android gets them by name. The keys live in `localization/strings.json`, so each app shows the
push in the master's language, and a language may reorder the arguments with `%2$@`-style
positions.

A push is sent once per inbox row, only right after it was recorded (a row older than 10 minutes
is never pushed), and only for the kinds the master has turned on (`push-settings`).

## Payload

iOS (APNs, `apns-push-type: alert`, `apns-collapse-id` = `notificationId`):

```json
{
  "aps": {
    "alert": { "title-loc-key": "push.bookingRequest.title", "loc-key": "push.body", "loc-args": ["Женская стрижка", "Айгерим", "14.11 15:00"] },
    "badge": 3,
    "sound": "default",
    "thread-id": "requests"
  },
  "type": "booking_request",
  "notificationId": "8c0e…",
  "eventId": "4f2a…",
  "start": "2026-11-14T15:00:00.000+05:00",
  "timezone": "Asia/Almaty",
  "serviceName": "Женская стрижка",
  "clientName": "Айгерим",
  "eventDateTime": "14.11 15:00"
}
```

`badge` is the master's unread inbox count. `thread-id` is `requests`, `cancellations` or `confirmations`. An install registered without `"confirmations":true` (app versions before client confirmations) never gets `booking_confirmed`, and its badge leaves those out.

Android (FCM data message, high priority, no `collapse_key`: FCM keeps at most four different
keys for an offline phone, and every push is a distinct event). There is no
`notification` block: the app builds the notification itself from `strings.json`, also in the
background. Every value is a string:

```json
{
  "type": "booking_request",
  "notificationId": "8c0e…",
  "eventId": "4f2a…",
  "start": "2026-11-14T15:00:00.000+05:00",
  "timezone": "Asia/Almaty",
  "serviceName": "Женская стрижка",
  "clientName": "Айгерим",
  "eventDateTime": "14.11 15:00",
  "titleKey": "push.bookingRequest.title",
  "bodyKey": "push.body",
  "unreadCount": "3"
}
```

## API (master session)

| Method | Path | Body | Notes |
|---|---|---|---|
| `PUT` | `/v1/push-devices/current` | `{"platform":"ios","token":"<hex>","apnsEnvironment":"sandbox"\|"production"}` or `{"platform":"android","token":"<FCM token>"}`, both with an optional `"confirmations":true` from apps that show `booking_confirmed` | Registers this install for the current session. Call it after sign-in, on every launch and when the token changes. A session has one device: a new token replaces the old one. A token signed in elsewhere moves to this master |
| `DELETE` | `/v1/push-devices/current` | — | This install stops getting pushes (notifications turned off in the system settings) |
| `GET` | `/v1/bookings/:id` | — | One visit in any status (cancelled too), in the same shape as `GET /v1/days/:day` events. The tap on a cancellation push loads it, puts it into the bookings store and opens the visit sheet. 404 when it is not this master's visit |
| `PUT` | `/v1/notifications/:id/read` | — | Marks the push's `notificationId` read when the master taps it; repeating is harmless. Returns `{"unreadCount":n}` for the app icon badge; with `?confirmations=1` the count includes `booking_confirmed`. 404 when it is not this master's |
| `PUT` | `/v1/auth/session/device` | `{"deviceModel":"iPhone15,2","osVersion":"iOS 18.1","appVersion":"1.4.0 (52)"}` | Not push-specific: every signed-in app reports its phone, OS and app version after sign-in and on every launch, whether or not pushes are allowed. Stored on the session (`sessions.device_model`, `os_version`, `app_version`) for support |
| `GET` | `/v1/push-settings` | — | `{"bookingRequests":true,"cancellations":true,"confirmations":true}`; all default to `true` |
| `PUT` | `/v1/push-settings` | `{"bookingRequests":bool,"cancellations":bool,"confirmations":bool}` | Per master, for all their devices. `confirmations` is optional: a body without it (older apps) keeps the saved value |

Signing out (`DELETE /v1/auth/session`) and account deletion remove the session's devices on
the server; the apps need no extra call. An install whose session expired gets no pushes.

iOS sends `apnsEnvironment` from its build: Debug is `sandbox`, Release (TestFlight, App Store)
is `production`. If Apple rejects the token as belonging to the other host, the backend retries
there once and remembers it.

## Not done here

- The apps: permission prompt, token registration, the settings toggles on both platforms, the
  tap routing above, and the `push.*` copy in `localization/strings.json`.
- Retries: a delivery that fails (provider outage) is not retried. An invalid token is deleted.
