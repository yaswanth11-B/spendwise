# SpendWise Mobile Implementation and Final Device Report

Validation date: 2026-11-05

## Status

The latest debug APK was built, installed, and launched on the physical
Motorola G54 5G. Its five main tabs and Payment Review opened successfully.
A synthetic bank-message notification was accepted by the debug receiver,
parsed, persisted locally, and submitted for notification posting. Replaying
the same event ID was rejected as a duplicate.

This does not establish support for real bank notification formats or
successful live server synchronization. Android reported active SpendWise
notification records and the review channel, but a notification-shade visual
check was blocked because UIAutomator could not obtain the system UI idle
state. Process-death recovery was also not established: the app process was
still present after an `am force-stop` attempt.

## Final APK

| Property | Result |
|---|---|
| Artifact | [app-debug.apk](./build/app/outputs/flutter-apk/app-debug.apk) |
| Build timestamp | 2026-11-05 16:37:21 UTC (22:07:21 +05:30) |
| Size | 197,935,708 bytes |
| SHA-256 | `16E782AE04FD35E9C814E6A9D916083835348198F29D697656D88182CA5EF2C1` |
| Package | `com.spendwise.spendwise_mobile` |
| Build mode | Debug; local authentication bypass explicitly enabled |
| Install | `adb install -r` succeeded; installed base APK SHA-256 matched the local build |
| Launch | MainActivity was foreground; no AndroidRuntime fatal exception was found in the inspected log window |

This is a debug/testing artifact, not a release APK. It contains no real
credentials. The bypass remains guarded to debug builds and is not enabled in
release/profile builds.

## Automated tests passed

| Check | Result |
|---|---|
| `flutter analyze` | Passed; no issues |
| `flutter test` | Passed; 36 tests |
| Android `testDebugUnitTest` | Passed; 8 tests, 0 failures |
| Android `connectedDebugAndroidTest` | Passed; 8 tests on the physical Moto G54 in the preceding run. Native source was unchanged by the subsequent Settings-copy-only edit; this suite was not rerun after the final APK build. |
| Mobile API route tests | Passed; 15 tests |
| Focused ESLint on mobile API routes and validation | Passed |
| `npx tsc --noEmit` | Passed |
| `flutter build apk --debug --dart-define=SPENDWISE_DEBUG_AUTH_BYPASS=true` | Passed; produced the APK above |

No live backend, Neon database, migration, or deployment was used.

## Physical-device tests passed

Device identity: Motorola G54 5G (`moto_g54_5G`, serial `ZD222G5CNX`),
Android 16 / SDK 36. A separate offline emulator was listed by ADB and was
not used.

- The final APK installed and launched on the phone.
- Dashboard, Transactions, Analytics, Budgets, and Settings were opened on the
  final build. Payment Review was also opened and displayed local candidates.
- Settings showed the local development mode and the supported messaging-app
  notification guidance on the final build.
- Android reported `POST_NOTIFICATIONS` as granted and listed
  `com.spendwise.spendwise_mobile/.SpendWiseNotificationListener` in
  `enabled_notification_listeners`. No permission was granted through ADB.
- Android's notification diagnostics listed the `transaction_review` channel
  and active SpendWise notification records.
- Light, Dark, and System theme selection were visually inspected in the
  preceding device run. The app process was not demonstrably terminated, so
  theme persistence after actual process death is not claimed.

### Synthetic capture on the final APK

With the debug receiver and the user-enabled Android permissions, a synthetic
bank alert was sent using the supported Google Messages package. The test
content was artificial and was not a real financial notification. Safe
`SpendWiseCapture` logs showed, in order:

1. `synthetic receiver invoked`
2. `synthetic validation passed`
3. `synthetic parsing result=accepted`
4. `synthetic candidate persistence=inserted`
5. `synthetic candidate persisted; notification posted`

Replaying the same event ID produced
`synthetic candidate persistence=duplicate`. The local Payment Review showed
the new candidate and marked it pending local review/not synchronized. Earlier
physical checks exercised Confirm locally, Reject locally, and Review later;
the outcomes explicitly stated they were not sent to the server. No local
action was represented as server-confirmed.

The notification receiver and parser do not log the synthetic body. The
notification shade itself could not be inspected: UIAutomator repeatedly
reported that it could not get the system UI idle state. Therefore notification
posting and active system notification records are verified, but a human
visual confirmation in the notification shade is not.

## Notification capture and privacy limits

- The listener preserves the existing UPI provider allowlist and considers
  supported messaging apps only for Android message-category notifications.
- Parsing is local and conservative: it requires explicit transaction
  direction, a single INR amount, and merchant/beneficiary details; ambiguous,
  promotional, balance-only, and OTP/credential-like messages are rejected.
- No `READ_SMS` or `RECEIVE_SMS` permission was added. Message bodies are
  transient parser input and are not persisted, logged, or uploaded.
- Encrypted native storage, account scoping, event deduplication, and local
  action persistence remain in place.
- The SMS format checks used synthetic fixtures/events only. Real bank alerts,
  every supported messaging app, and provider-specific formats were not
  validated.
- A prior screenshot containing unrelated picture-in-picture imagery was
  deleted. Remaining screenshots under `build/device-evidence` are not proof
  of the final Settings copy unless stated above.

## Backend tests passed and synchronization limits

The 15 mobile API route tests are automated tests, not live backend tests.
There was no configured authenticated server session for device-to-server
validation. No Neon connection or production database operation was made.
The debug local account intentionally does not synchronize candidates or
actions.

One data-model limitation remains: native candidates retain `alertKind`
(`TRANSACTION`, `REFUND`, or `REVERSAL`) locally, but the mobile API payload
does not transmit that subtype and the server sync schema does not persist it.
The transaction direction is sent, but the server record cannot distinguish
a refund or reversal from another income/expense without a compatible API and
data-model change. No such schema change or migration was attempted.

## Not tested

- Real bank notification formats or any real financial notification.
- Human-visible notification-shade appearance for the final synthetic event.
- Live authenticated transaction synchronization or backend confirmation.
- Process-death recovery, notification-listener reconnection, reboot recovery,
  or force-stop recovery. The app PID remained present after the force-stop
  command, so that attempt did not establish process termination.
- Notification timing under Doze, vendor battery restrictions, or reboot.
- Theme persistence after verified process termination.
- Every transaction/budget form, filter, validation/error state, or complete
  end-to-end UI interaction sequence.
- A release APK.

## Files changed for bank-alert capture

- [android/app/src/main/kotlin/com/spendwise/spendwise_mobile/ProviderNotificationParser.kt](./android/app/src/main/kotlin/com/spendwise/spendwise_mobile/ProviderNotificationParser.kt)
- [android/app/src/main/kotlin/com/spendwise/spendwise_mobile/SpendWiseNotificationListener.kt](./android/app/src/main/kotlin/com/spendwise/spendwise_mobile/SpendWiseNotificationListener.kt)
- [android/app/src/main/kotlin/com/spendwise/spendwise_mobile/SpendWiseSyntheticCaptureReceiver.kt](./android/app/src/main/kotlin/com/spendwise/spendwise_mobile/SpendWiseSyntheticCaptureReceiver.kt)
- [android/app/src/main/kotlin/com/spendwise/spendwise_mobile/NativeTransactionCandidate.kt](./android/app/src/main/kotlin/com/spendwise/spendwise_mobile/NativeTransactionCandidate.kt)
- [lib/capture/notification_capture_bridge.dart](./lib/capture/notification_capture_bridge.dart)
- [lib/main.dart](./lib/main.dart)
- [test/notification_capture_bridge_test.dart](./test/notification_capture_bridge_test.dart)
- [android/app/src/test/kotlin/com/spendwise/spendwise_mobile/ProviderNotificationParserTest.kt](./android/app/src/test/kotlin/com/spendwise/spendwise_mobile/ProviderNotificationParserTest.kt)
- [android/app/src/androidTest/kotlin/com/spendwise/spendwise_mobile/NativeCandidateStoreTest.kt](./android/app/src/androidTest/kotlin/com/spendwise/spendwise_mobile/NativeCandidateStoreTest.kt)
- [README.md](./README.md)

No production authentication configuration, database schema, credentials, or
Neon resources were changed.
