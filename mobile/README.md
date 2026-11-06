# SpendWise Mobile

Android-first Flutter companion for the existing SpendWise Next.js backend.
The app signs in through mobile bearer-token endpoints and loads account
analytics, transactions, and pending SmartConfirm items. It does not show mock
financial data in the authenticated experience.

## Windows setup and Android runner

- Flutter stable SDK with Android support
- Android Studio with Android SDK Platform, SDK Build-Tools, Command-line Tools,
  and an emulator image (or a USB-debugging-enabled Android device)
- Java supplied by Android Studio's bundled runtime, or a supported JDK
- A running Android emulator or connected Android device
- Node.js dependencies and a configured local Next.js backend

Flutter, Dart, Java, and the Android SDK are installed in the current
development environment. The Android runner is checked in under `android/`
with application ID `com.spendwise.spendwise_mobile`. On another Windows
machine, install Flutter stable, Android Studio, an Android SDK platform and
Build Tools, then accept the Android SDK licenses:

```powershell
flutter doctor -v
flutter doctor --android-licenses
adb devices
Set-Location D:\spendwise\mobile
flutter pub get
dart format --set-exit-if-changed .\lib .\test
flutter analyze
flutter test
flutter build apk --debug
```

The runner uses Flutter's SDK defaults for compile/target SDK and minimum SDK.
The debug APK is written to
`build\app\outputs\flutter-apk\app-debug.apk`.

The main manifest declares `android.permission.INTERNET`. Debug cleartext
traffic is scoped to emulator/loopback hosts by the debug network security
configuration. Release builds have no cleartext exception.

## Backend URL

Supply the API base URL at build/run time; never put tokens or credentials in
`--dart-define`. The Android emulator can reach a development server on the
host using `10.0.2.2`:

```powershell
flutter run --dart-define=SPENDWISE_API_BASE_URL=http://10.0.2.2:3000/api
```

For a USB-connected physical Android device using a local backend, forward the
device loopback port to the development computer. This avoids exposing the
Next.js server to the LAN:

```powershell
adb reverse tcp:3000 tcp:3000
flutter run --dart-define=SPENDWISE_API_BASE_URL=http://127.0.0.1:3000/api
```

Use the deployment's HTTPS URL for staging or a device without USB forwarding.
The default cleartext HTTP URL is for local emulator development only. Both
the debug Android network policy and API client restrict HTTP to emulator or
loopback hosts. Release builds have no cleartext exception, and app startup
rejects an API base URL that is not HTTPS. Supply the deployment endpoint explicitly:

```powershell
flutter build apk --release --dart-define=SPENDWISE_API_BASE_URL=https://your-api-host.example/api
```

There is deliberately no emulator/local HTTP fallback in a release build. If
the HTTPS endpoint is omitted, the app displays a configuration error rather
than sending credentials to a development URL.

## Local-first account

When no saved server session exists, the app opens its private local account.
Local transactions, budgets, and payment-review actions are encrypted on the
device. They are not uploaded automatically when the user signs in; there is
not yet a guest-data import or conflict-resolution flow. Sign-in requires a
configured API base URL and a reachable backend. The mobile app does not show
mock cloud data when that backend is unavailable.

For a local backend, configure `DATABASE_URL`, `AUTH_SECRET`, and
`AUTH_TRUST_HOST` in the ignored repository-root `.env.local`, using
`.env.example` as a placeholder-only template. Obtain the database URL from
the database administrator for the intended non-production environment, and
generate a unique secret locally (for example with
`openssl rand -base64 32`). Do not paste secrets into chat or commit them.
For mobile sign-in, also supply `SPENDWISE_API_BASE_URL` as a Dart define when
running or building; use the local examples above for development, or the
confirmed HTTPS deployment URL when one exists. No backend URL is currently
configured in this checkout, so cloud sign-in/sync is not verified.

## Release APK signing

Release builds require a private Android keystore. Generate one outside the
repository; `keytool` prompts for passwords instead of putting them in shell
history:

```powershell
keytool -genkeypair -v `
  -keystore "$env:USERPROFILE\spendwise-release.jks" `
  -alias spendwise `
  -keyalg RSA -keysize 2048 -validity 10000
```

Create `mobile\android\key.properties` locally with `storeFile` (an absolute
path to the keystore), `storePassword`, `keyAlias`, and `keyPassword`. The file
and keystore are ignored by Git. Never commit or share them. Release builds
fail clearly if signing is not configured; debug builds do not need this file.
Build a signed APK with:

```powershell
flutter build apk --release `
  --dart-define=SPENDWISE_API_BASE_URL=https://your-api-host.example/api
```

Use the real HTTPS API URL supplied for your environment; the example hostname
is a placeholder.

## Temporary debug local-auth mode

For native capture and transaction-review testing without backend credentials,
run only a debug build with the explicit Dart define:

```powershell
flutter run --debug --dart-define=SPENDWISE_DEBUG_AUTH_BYPASS=true
```

The app opens the existing dashboard shell in the clearly labeled
`local-test-account-v1` workspace. This is not a server identity: native
candidates and local Confirm/Reject/Review later actions stay in the
device-encrypted candidate store, are shown as unsynchronized, and are never
sent to the backend. No balances or server transactions are fabricated. Use
Settings to grant Android notification access and posting permission through
Android UI.

The bypass is accepted only when Flutter reports a debug build. Native local
account activation also checks Android's debuggable application flag, and
native synchronization acknowledgements are rejected for that account.
Release/profile builds always use the existing secure login flow, even if the
Dart define is supplied. Do not add a preference, credential, or token to
activate this mode. Omitting the define keeps the normal authentication flow
in debug builds as well.

## Authentication and account data

- Registration uses `POST /api/auth/mobile/register`; the response is generic
  for new and existing email addresses. After the confirmation, the user must
  sign in explicitly.
- Login, rotating refresh, and logout use the corresponding
  `/api/auth/mobile/{login,refresh,logout}` endpoints. Access and refresh
  credentials are persisted with `flutter_secure_storage`; requests use the
  access token in the `Authorization: Bearer` header. Tokens are never placed
  in URLs or logged. Access credentials expire after 15 minutes; refresh
  credentials have a 30-day absolute expiry and are rotated. Reuse of a
  consumed refresh token revokes that device session; if a rotation response
  is lost, the user may need to sign in again.
- The dashboard calls `/api/mobile/dashboard` and
  `/api/mobile/transactions`. The backend derives the user only from the
  verified token and scopes returned records to that user.
- Manual candidates use the existing Prisma `MANUAL` transaction source kind
  and remain `NEEDS_REVIEW`; they are not included in confirmed totals until
  explicitly confirmed.
- Confirm, correct, and review-later actions call
  `/api/transactions/{id}/smart-confirm`. Corrections currently edit merchant
  and INR amount while retaining the detected transaction type.
- A bounded queue in `flutter_secure_storage` can hold structured AutoPilot
  candidates and review actions, survive app restarts, refresh expired access
  tokens, and retry idempotent `/api/autopilot/sync` batches. It rejects
  unrecognized fields so raw message content and credentials cannot be queued.
  HIGH-confidence candidates are locally auto-confirmed and synced without an
  approval notification; MEDIUM candidates require review; plausible LOW
  candidates remain local-only and cannot be confirmed or synced.
- Possible-duplicate responses are retained locally and highlighted in the
  Review Inbox with the number of matching records. The candidate itself
  remains a review item; fingerprint matches are warnings, not deduplication.
- Settings shows queued work counts and provides a manual retry control.
  Review actions are queued when a network or server error occurs, then removed
  after a successful retry; confirmed/corrected items are not reverted by
  repeating a stale action.
- The Review Inbox can create a manual candidate or parse a pasted alert
  locally. Parsed merchant, amount, type, and source timestamp remain editable
  before saving. Only the structured candidate is kept in secure storage; alert
  text is not queued or uploaded. Manually entered candidates remain unresolved
  until confirmed.

## Mobile dashboard and management

The authenticated app has five primary destinations: Dashboard, Transactions,
Analytics, Budgets, and Settings. The Dashboard links to the Review Inbox.
Settings includes System/Light/Dark appearance selection (stored with the
app's secure preferences) and account category management.

- Analytics uses server-calculated monthly totals, trends, and category
  spending. It does not derive balances from pending review candidates.
- Transactions supports merchant search, type/category/date filters, local
  sorting, cursor-based loading, manual creation, editing, and deletion.
  Requests require a live authenticated connection; manual transaction writes
  are not queued for offline retry.
- Budgets supports month selection and category budget creation, editing, and
  deletion. Budget and category changes also require a live connection.
- Categories can be created, renamed/recolored, or deleted from Settings.
  Categories referenced by transactions or budgets cannot be deleted.
- The debug local-auth workspace remains isolated from these server-backed
  features. It shows no fabricated financial totals and never submits its
  local notification candidates or actions.

The mobile API uses bearer-authenticated, user-scoped routes:

| Route | Supported operations |
|---|---|
| `/api/mobile/transactions` | `GET` with `limit`, `cursor`, `type`, `reviewStatus`, `categoryId`, `search`, `from`, and `to`; `POST` to create |
| `/api/mobile/transactions/{id}` | `GET`, `PATCH`, and `DELETE` |
| `/api/mobile/categories` | `GET` and `POST` |
| `/api/mobile/categories/{id}` | `PATCH` and `DELETE` |
| `/api/mobile/budgets?month=YYYY-MM` | `GET` and `POST` |
| `/api/mobile/budgets/{id}` | `PATCH` and `DELETE` |

These are mobile bearer-token endpoints; the app does not call web-session
routes for CRUD. API filters and mutations derive ownership from the verified
access token, not request-body user IDs. No database schema change or
migration is required for these routes.

No migration from this repository's PostgreSQL chain has been applied to Neon
staging. A developer must review the target database and migration history,
then authorize the appropriate staging migration process before mobile
registration, authentication, sync, or review endpoints can be used against
that environment. This app setup does not connect to Neon or apply migrations.

## Capture support and privacy limitations

| Provider/source | Detection | Current support |
|---|---|---|
| Google Pay (`com.google.android.apps.nbu.paisa.user`) | Android notification listener | Locally parses only supported generic amount/direction/merchant formats; not provider-certified |
| PhonePe (`com.phonepe.app`) | Android notification listener | Locally parses only supported generic formats; not provider-certified |
| Paytm (`net.one97.paytm`) | Android notification listener | Locally parses only supported generic formats; not provider-certified |
| BHIM (`in.org.npci.upiapp`) | Android notification listener | Locally parses only supported generic formats; not provider-certified |
| Bank transaction SMS notifications | Android notification listener | Supported messaging-app packages only; strict local debit/credit/refund/reversal patterns; no SMS permission |

Notification access is off until the user enables it from Settings. Android
requires the user to grant notification-listener access in system Settings;
the app does not silently grant or bypass it. The native
`NotificationListenerService` filters the supported package allowlist, parses
a small set of provider-specific formats locally, and persists only validated
candidate fields in app-private SQLite. Candidate payloads are encrypted with
AES-GCM using an Android Keystore key; Android backup is disabled for this app.
A keyed account scope prevents one signed-in account from reading another
account's local candidates. Raw notification bodies exist only transiently
during parsing and are never persisted, logged, or uploaded. Flutter retrieves
structured candidates over a method channel and mirrors them into its existing
secure offline queue; the event channel is only an optional real-time update.

Bank SMS detection reads only message notifications posted by supported SMS
client packages (`com.google.android.apps.messaging`,
`com.samsung.android.messaging`, `com.android.messaging`, `com.android.mms`,
`com.motorola.messaging`, and `com.miui.sms`) with Android's message category.
The installed Android 16 test device's SMS role holder was Google Messages.
The listener does not request `READ_SMS` or `RECEIVE_SMS`; it does require the
user-enabled notification-listener access. Parsing requires exactly one INR
amount, explicit transaction context, and a clear direction. Deterministic
merchant normalization, category suggestions, and debit/credit/refund/reversal
classification are applied only when supported by the message. OTP/credential-
bearing text and promotions are rejected. Plausible but incomplete financial
alerts may be held as LOW-confidence local review candidates with unknown
fields left empty; unrelated or unrecognized non-financial messages are
ignored. Refunds and reversals remain explicitly marked in the encrypted
candidate; the structured record contains no original message text. Formats
are generic, not bank-certified, and actual bank messages must be validated
with a user-authorized, redacted sample before claiming broad bank coverage.

Automatic confirmation is deliberately conservative and configurable in the
native confidence engine. By default, HIGH requires a valid amount, clear
direction, identified merchant, unique reference, source transaction timestamp,
and no local duplicate evidence. It is stored as locally auto-confirmed and
does not create an approval notification. MEDIUM covers incomplete confidence
evidence or a possible duplicate and requires review. LOW covers missing or
invalid amount, unclear direction, or missing merchant; plausible alerts are
held locally only and never enter server sync. Each decision stores a short
reason code. Duplicate matching first uses a hashed reference when present;
otherwise it compares exact INR amount and direction, normalized merchant,
and transaction time within five minutes. Matching candidates are retained
for review, never merged or silently discarded. Same-reference conflicts
also require review. The sync API independently checks for matching
user transactions before accepting an automatic confirmation; server matching is
limited to amount, direction, normalized merchant, and the five-minute time
window because no reference-fingerprint database field is introduced.

Supported candidates create grouped Android review notifications when the
user grants notification permission. Confirm, Reject, and Review later actions
are handled by a native receiver and written to the encrypted local record
before feedback appears; an action does not launch the Flutter dashboard.
Confirm, Reject, and Review later are synchronized by the authenticated
Flutter app. Confirm and Reject become resolved only after a matching server
acknowledgement; rejection uses the new `REJECTED` state and an auditable,
per-user idempotency record. Rejection remains locally queued until that
acknowledgement arrives.

Reminders use inexact `AlarmManager.setAndAllowWhileIdle` alarms: candidate
notification immediately, a 10-minute reminder, and then a configurable
daily/3-day/weekly interval. Pending reminders are grouped, respect local quiet
hours, and are restored by a boot receiver. Doze, vendor battery management,
notification permission, and reboot timing can delay delivery; exact timing
is not guaranteed. Reminders default to enabled for signed-in users and can
be disabled in Settings. Android 13+ posting
permission is requested only after the user explicitly chooses the review
notification control. Android may suppress ordinary delivery after force-stop;
force-stop is not a supported recovery test.

- SMS-body access remains disabled. This implementation processes only
  transaction-like notifications from the supported messaging-app package
  list and requests no SMS permission. Other SMS clients and non-notification
  messages are not read.
- Notification correction is not available as a notification action. The
  action set is Confirm, Reject, and Review later.
- Confirm and Review later are queued locally and synchronized when the user
  opens the authenticated app and retries sync. Reject is now supported by
  the SmartConfirm API, but the same authenticated app sync is currently
  required.
- Native WorkManager synchronization is not implemented. The access and
  rotating refresh tokens are held by the Dart `flutter_secure_storage`
  credential vault; no native or headless worker currently has an approved
  access path to that vault. A safe background-sync change requires a
  registered headless Flutter WorkManager dispatcher that uses the existing
  secure-storage plugin and refresh lifecycle, plus account-bound unique work
  cancellation on sign-out. Do not copy tokens to ordinary preferences or
  native worker input data.
- No local account-data cache is provided. Financial records are fetched online
  to avoid storing additional account data on-device; the secure queue retains
  only candidate fields and pending review operations.
- No raw SMS or notification text is sent or stored. Do not extend the sync
  payload with message text, OTPs, UPI PINs, banking passwords, or unrelated
  content. Location must remain opt-in and must never be treated as proof of a
  merchant's location.
- Location consent is saved but the app does not access location.
- Native parser and quiet-hours tests run with
  `.\android\gradlew.bat :app:testDebugUnitTest`. Five native instrumentation
  tests also passed on a physical Moto G54 running Android 16 via
  `.\android\gradlew.bat :app:connectedDebugAndroidTest`. They covered
  encrypted SQLite persistence across store recreation, account scoping,
  duplicate event/fingerprint behavior, locally persisted repeated
  confirm/reject actions, notification action construction/action-broadcast
  dispatch, scheduled alarm state, and invocation of the boot-restoration
  receiver. The reboot path was simulated by calling the boot receiver in the
  instrumentation process; the device was not physically rebooted. Normal
  process death/restart with a real bank/payment notification, actual
  notification-listener access flow, and vendor battery behavior have not
  been verified on-device. Notification posting itself is asserted when the
  device has already granted `POST_NOTIFICATIONS`; tests do not alter the
  user's permission. On the connected Moto G54, the user granted
  `POST_NOTIFICATIONS` for Android user 0, but SpendWise notification-listener
  access is still absent from `enabled_notification_listeners`. A debug
  synthetic-capture broadcast was delivered, but no SpendWise notification
  appeared; native-account scoping or the listener setting still needs
  verification. Actual `NotificationListenerService` delivery from a payment
  app is unverified. APK compilation and instrumentation do not prove Play
  Store readiness or approval.

### Debug device verification

From `D:\spendwise\mobile`, install the debug APK:

```powershell
adb install -r .\build\app\outputs\flutter-apk\app-debug.apk
adb shell monkey -p com.spendwise.spendwise_mobile 1
```

Sign in first so native candidates are scoped to the current account. Enable
notification access from Settings → Payment notifications → Manage Android
notification access. This opens Android's system panel:

```powershell
adb shell am start -a android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS
```

Enable review-notification permission separately from Settings → Enable
review notifications. The app-notification settings can also be opened with:

```powershell
adb shell am start -a android.settings.APP_NOTIFICATION_SETTINGS `
  --es android.provider.extra.APP_PACKAGE com.spendwise.spendwise_mobile
```

The user must grant these settings in Android UI; do not grant them using
ADB. After granting them, inspect state with the following commands. The
channel may not exist until the app has posted its first review notification.
Use standard redacted `dumpsys` output only; do not add `--noredact`.

```powershell
# Runtime notification-posting permission (expect granted=true after consent).
adb shell dumpsys package com.spendwise.spendwise_mobile | findstr /i "POST_NOTIFICATIONS"

# Notification listener access (the result must contain
# com.spendwise.spendwise_mobile/.SpendWiseNotificationListener).
adb shell settings get secure enabled_notification_listeners

# Registered listener service and bind permission.
adb shell dumpsys package com.spendwise.spendwise_mobile | findstr /i "SpendWiseNotificationListener BIND_NOTIFICATION_LISTENER_SERVICE"

# Channel configuration, if it has been created.
adb shell dumpsys notification | findstr /i "com.spendwise.spendwise_mobile transaction_review"

# Current app process; empty output means no process is running.
adb shell pidof com.spendwise.spendwise_mobile
```

The synthetic-only receiver below is included in debug builds, not release
builds. It uses synthetic values only:

```powershell
adb shell am broadcast -n com.spendwise.spendwise_mobile/.SpendWiseSyntheticCaptureReceiver `
  -a com.spendwise.mobile.DEBUG_SYNTHETIC_CAPTURE `
  --es providerPackage com.phonepe.app `
  --es eventId phase-a2-sample-001 `
  --es title "PhonePe" `
  --es body "You paid Rs. 125.00 to Cafe House" `
  --el detectedAtMillis 1793880000000
```

Check service registration and safe diagnostic logs without dumping
notification contents:

```powershell
adb shell dumpsys package com.spendwise.spendwise_mobile | findstr /i "SpendWiseNotificationListener"
adb logcat -c
adb logcat -v brief -s SpendWiseCapture:V SpendWiseReview:W
```

To exercise ordinary process recovery (not Android force-stop), send a
synthetic event, terminate only a background process, and reopen SpendWise:

```powershell
adb shell am kill com.spendwise.spendwise_mobile
adb shell pidof com.spendwise.spendwise_mobile
adb shell monkey -p com.spendwise.spendwise_mobile 1
```

Notification-listener binding may keep or promptly restart an Android process;
if a PID is still present, that command did not establish process death.
Verify that the PID changes or is absent before treating the run as a process
restart test.

These are distinct scenarios: closing the Flutter activity does not prove
process termination; `am kill` requests ordinary process termination but the
notification listener can be rebound/restarted; a device reboot requires a
separate reboot-and-unlock check; Android force-stop suppresses ordinary
background delivery and is not a valid recovery test. Device reboot must be
performed by the device owner, not automated as part of this verification.

After sign-in, native candidates are copied into the secure Flutter queue.
Tap Confirm, Reject, or Review later in the review notification: feedback
should indicate the action is only saved on-device and must not open the
dashboard. Sync from the authenticated app and verify that only a server
acknowledgement marks Confirm or Reject resolved. Repeat while offline, then
restore connectivity and retry. Do not use `adb shell am force-stop` to test
ordinary background delivery. Reboot recovery should be checked separately
by adding a pending synthetic item, rebooting normally, unlocking, and
verifying restored notifications. SpendWise notification-listener access, visible synthetic notification
actions, real payment-app event delivery, ordinary
process-death recovery, offline-to-online rejection synchronization, and
physical reboot recovery remain unverified until performed on the user's
device with consented settings.

## Database deployment prerequisite

The backend schema already contains the AutoPilot and mobile-auth models. These
two latest feature migrations need particular review before staging deployment:

1. `20261026230000_autopilot_smartconfirm_data_model`
2. `20261026235000_mobile_auth`
3. `20261105180000_smartconfirm_rejections`

Before staging deployment, review the complete migration chain in the root
README against the target database's actual schema and `_prisma_migrations`
history, confirm a recoverable backup, and explicitly approve deployment.
Do not run `prisma migrate reset`. Only after approval, use the reviewed
deployment workflow; do not apply migrations from this mobile setup guide.

## Source layout

- `lib/main.dart` — responsive authenticated dashboard, navigation, review and
  transaction views, and theme.
- `lib/widgets/auth_page.dart` — sign-in and generic registration form.
- `lib/widgets/candidate_entry_sheet.dart` — manual candidate entry and
  local-only alert parsing with editable fields.
- `lib/capture/financial_alert_parser.dart` and
  `transaction_candidate_validation.dart` — conservative local parsing and
  structured candidate validation.
- `lib/models/dashboard_data.dart` — typed account-data view models.
- `lib/services/api_config.dart` and `api_client.dart` — environment URL and
  bounded-time HTTP JSON transport.
- `lib/services/spendwise_api.dart` — mobile auth lifecycle, secure token
  storage, account API calls, SmartConfirm actions, and bounded structured
  candidate queue.
- `lib/data/mock_dashboard_data.dart` — retained illustrative sample data; it
  is not used to render authenticated account screens.
