import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/main.dart';
import 'package:spendwise_mobile/services/api_client.dart';
import 'package:spendwise_mobile/services/debug_auth_bypass.dart';
import 'package:spendwise_mobile/services/credential_vault.dart';
import 'package:spendwise_mobile/services/spendwise_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const nativeChannel =
      MethodChannel('com.spendwise.mobile/notification_capture');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final candidate = <String, Object?>{
    'candidateId': 'native:${'a' * 64}',
    'sourceEventId': 'notification:${'b' * 64}',
    'sourcePackage': 'com.phonepe.app',
    'merchant': 'Local Cafe',
    'amount': 75.0,
    'currency': 'INR',
    'type': 'EXPENSE',
    'detectedAt': '2026-02-20T12:00:00.000Z',
    'state': 'PENDING_SYNC',
    'referenceId': '',
    'confidence': 'MEDIUM',
    'confidenceReason': 'missing_transaction_reference_and_timestamp',
    'possibleDuplicate': false,
    'reminderCount': 0,
    'action': '',
    'serverTransactionId': '',
  };
  Map<String, Object?> storedCandidate = candidate;

  setUp(() {
    storedCandidate = candidate;
    messenger.setMockMethodCallHandler(nativeChannel, (call) async {
      switch (call.method) {
        case 'setDebugLocalOwner':
        case 'setLocalGuestOwner':
          return null;
        case 'fetchLocalCandidates':
          return [storedCandidate];
        case 'fetchLocalFinanceRecords':
          return <String>[];
        case 'saveLocalReviewAction':
          final args = call.arguments as Map<Object?, Object?>;
          storedCandidate = {
            ...storedCandidate,
            'state': 'ACTION_QUEUED',
            'action': args['action'],
          };
          return storedCandidate;
        case 'showPendingNotifications':
        case 'isEnabled':
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(nativeChannel, null);
  });

  SpendWiseApi api(_MemoryVault vault) => SpendWiseApi(
        client: ApiClient(baseUrl: 'http://127.0.0.1:3000/api'),
        vault: vault,
      );

  test('debug bypass requires both a debug build and explicit opt-in', () {
    expect(
      debugAuthBypassIsAllowed(isDebugBuild: true, requested: true),
      isTrue,
    );
    expect(
      debugAuthBypassIsAllowed(isDebugBuild: true, requested: false),
      isFalse,
    );
  });

  test('release and profile builds cannot enable the bypass with a define', () {
    expect(
      debugAuthBypassIsAllowed(isDebugBuild: false, requested: true),
      isFalse,
    );
  });

  test('local account identifier is stable and non-sensitive', () {
    expect(debugLocalAccountId, 'local-test-account-v1');
    expect(debugLocalAccountId, isNot(contains('@')));
  });

  testWidgets('debug bypass opens local dashboard and reads native candidates',
      (tester) async {
    final vault = _MemoryVault();
    await tester.pumpWidget(
      MaterialApp(
        home: SpendWiseShell(api: api(vault), debugAuthBypassRequested: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(vault.readCount, 0);
    expect(find.text('Local testing account'), findsOneWidget);
    expect(find.textContaining('DEBUG LOCAL TESTING'), findsOneWidget);
    expect(find.text('No server account or synchronization'), findsNothing);
    expect(
        find.text('Sign in securely to view your account data.'), findsNothing);

    await tester.ensureVisible(find.text('Review candidates'));
    await tester.tap(find.text('Review candidates'));
    await tester.pumpAndSettle();
    expect(find.text('Local Cafe'), findsOneWidget);
    expect(find.textContaining('not synchronized'), findsOneWidget);
  });

  testWidgets('local review action remains visibly un-synchronized',
      (tester) async {
    final vault = _MemoryVault();
    await tester.pumpWidget(
      MaterialApp(
        home: SpendWiseShell(api: api(vault), debugAuthBypassRequested: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Review candidates'));
    await tester.tap(find.text('Review candidates'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Confirm locally'));
    await tester.tap(find.text('Confirm locally'));
    await tester.pumpAndSettle();

    expect(storedCandidate['action'], 'confirm');
    expect(find.text('Confirmed locally — not sent to server'), findsOneWidget);
    expect(find.text('Confirm locally'), findsNothing);
  });

  testWidgets('local account exposes all product sections without fake data',
      (tester) async {
    final vault = _MemoryVault();
    await tester.pumpWidget(
      MaterialApp(
        home: SpendWiseShell(api: api(vault), debugAuthBypassRequested: true),
      ),
    );
    await tester.pumpAndSettle();

    for (final section in [
      'Transactions',
      'Analytics',
      'Budgets',
      'Settings'
    ]) {
      await tester.tap(find.text(section).last);
      await tester.pumpAndSettle();
      expect(find.text(section), findsWidgets);
    }

    expect(find.textContaining('not available in the local testing account'),
        findsNothing);
    expect(find.textContaining('No server transactions shown'), findsNothing);
    expect(find.textContaining('Local testing account'), findsNothing);
  });

  testWidgets('missing session opens private local account without an API URL',
      (tester) async {
    final vault = _MemoryVault();
    await tester.pumpWidget(
      MaterialApp(
        home: SpendWiseShell(
          api: SpendWiseApi(vault: vault),
          debugAuthBypassRequested: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The redesigned guest dashboard uses a time-aware greeting and financial
    // summary. The previous account-title labels were removed with that UI;
    // verify the current guest content and device-only transaction surface.
    expect(find.textContaining('Your money, at a glance'), findsOneWidget);
    expect(find.text('Welcome back'), findsNothing);
    expect(vault.readCount, greaterThan(0));
    await tester.tap(find.text('Transactions').last);
    await tester.pumpAndSettle();
    expect(find.text('Private records stored on this device.'), findsOneWidget);
  });

  testWidgets('settings persist reminders and consent without async setState',
      (tester) async {
    final vault = _MemoryVault();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            api: api(vault),
            onSignOut: () {},
            onSyncQueued: () async {},
            localOnly: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final remindersTile = find.ancestor(
      of: find.text('Enable review reminders'),
      matching: find.byType(SwitchListTile),
    );
    await tester.ensureVisible(remindersTile);
    await tester.tap(remindersTile);
    await tester.pumpAndSettle();
    var saved = jsonDecode(vault.values['spendwise_mobile_preferences_v1']!)
        as Map<String, dynamic>;
    expect(saved['remindersEnabled'], isFalse);

    final consentTile = find.ancestor(
      of: find.text('Remember location consent'),
      matching: find.byType(SwitchListTile),
    );
    await tester.ensureVisible(consentTile);
    await tester.tap(consentTile);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save preference'));
    await tester.pumpAndSettle();
    saved = jsonDecode(vault.values['spendwise_mobile_preferences_v1']!)
        as Map<String, dynamic>;
    expect(saved['locationConsent'], isTrue);
    expect(saved['remindersEnabled'], isFalse);
  });

  testWidgets('appearance preference persists and updates the app theme',
      (tester) async {
    final vault = _MemoryVault();
    ThemeMode? selectedTheme;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            api: api(vault),
            onSignOut: () {},
            onSyncQueued: () async {},
            onThemeModeChanged: (mode) => selectedTheme = mode,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<ThemeMode>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark').last);
    await tester.pumpAndSettle();

    final saved = jsonDecode(vault.values['spendwise_mobile_preferences_v1']!)
        as Map<String, dynamic>;
    expect(saved['themeMode'], 'dark');
    expect(selectedTheme, ThemeMode.dark);
  });
}

class _MemoryVault implements CredentialVault {
  int readCount = 0;
  final Map<String, String> values = {};

  @override
  Future<void> delete(String key) async {}

  @override
  Future<String?> read(String key) async {
    readCount++;
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}
