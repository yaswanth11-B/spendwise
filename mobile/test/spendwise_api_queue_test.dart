import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/services/api_client.dart';
import 'package:spendwise_mobile/services/credential_vault.dart';
import 'package:spendwise_mobile/services/spendwise_api.dart';

class MemoryCredentialVault implements CredentialVault {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  late HttpServer server;
  late ApiClient client;
  late MemoryCredentialVault vault;
  var smartConfirmCalls = 0;
  var smartConfirmFailuresRemaining = 0;
  var syncCalls = 0;
  var syncFailuresRemaining = 0;
  var syncReviewStatus = 'NEEDS_REVIEW';
  var duplicateResponse = false;
  String? loginMethod;
  String? loginPath;
  String? loginContentType;
  Map<String, Object?>? loginBody;
  String? syncAuthorization;
  String? smartConfirmAction;
  String? smartConfirmIdempotencyKey;
  Map<String, Object?>? syncedCandidate;

  setUp(() async {
    smartConfirmCalls = 0;
    smartConfirmFailuresRemaining = 0;
    syncCalls = 0;
    syncFailuresRemaining = 0;
    syncReviewStatus = 'NEEDS_REVIEW';
    duplicateResponse = false;
    loginMethod = null;
    loginPath = null;
    loginContentType = null;
    loginBody = null;
    syncAuthorization = null;
    smartConfirmAction = null;
    smartConfirmIdempotencyKey = null;
    syncedCandidate = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final bodyText = await utf8.decoder.bind(request).join();
      request.response.headers.contentType = ContentType.json;
      final body = bodyText.isEmpty
          ? <String, Object?>{}
          : jsonDecode(bodyText) as Map<String, Object?>;
      switch (request.uri.path) {
        case '/api/auth/mobile/login':
          loginMethod = request.method;
          loginPath = request.uri.path;
          loginContentType = request.headers.contentType?.mimeType;
          loginBody = body;
          request.response.write(jsonEncode({
            'accessToken': _token('A'),
            'refreshToken': _token('B'),
            'expiresIn': 900,
          }));
          break;
        case '/api/auth/mobile/refresh':
          request.response.write(jsonEncode({
            'accessToken': _token('C'),
            'refreshToken': _token('D'),
            'expiresIn': 900,
          }));
          break;
        case '/api/autopilot/sync':
          syncCalls += 1;
          syncAuthorization =
              request.headers.value(HttpHeaders.authorizationHeader);
          final candidates = body['candidates'] as List<Object?>;
          syncedCandidate = candidates.first as Map<String, Object?>;
          if (syncFailuresRemaining > 0) {
            syncFailuresRemaining -= 1;
            request.response.statusCode = HttpStatus.serviceUnavailable;
            request.response.write('{"error":"Unavailable"}');
          } else {
            request.response.write(jsonEncode({
              'results': candidates
                  .map((candidate) => {
                        'candidateId':
                            (candidate as Map<String, Object?>)['candidateId'],
                        'transactionId': transactionId,
                        'reviewStatus': syncReviewStatus,
                        'possibleDuplicate': duplicateResponse,
                        'possibleDuplicateMatchesTruncated': duplicateResponse,
                        'possibleDuplicateTransactionIds': duplicateResponse
                            ? ['cbbbbbbbbbbbbbbbbbbbbbbbb']
                            : [],
                      })
                  .toList(),
            }));
          }
          break;
        case '/api/transactions/$transactionId/smart-confirm':
          smartConfirmCalls += 1;
          smartConfirmAction = body['action'] as String?;
          smartConfirmIdempotencyKey = body['idempotencyKey'] as String?;
          if (smartConfirmFailuresRemaining > 0) {
            smartConfirmFailuresRemaining -= 1;
            request.response.statusCode = HttpStatus.serviceUnavailable;
            request.response.write('{"error":"Unavailable"}');
          } else if (smartConfirmCalls == 1) {
            request.response.statusCode = HttpStatus.unauthorized;
            request.response.write('{"error":"Unauthorized"}');
          } else if (smartConfirmAction == 'reject') {
            request.response.write(
              '{"transaction":{"reviewStatus":"REJECTED"},"reviewStatus":"REJECTED"}',
            );
          } else {
            request.response
                .write('{"transaction":{"reviewStatus":"CONFIRMED"}}');
          }
          break;
        default:
          request.response.statusCode = HttpStatus.notFound;
          request.response.write('{"error":"Not found"}');
          break;
      }
      await request.response.close();
    });
    client = ApiClient(baseUrl: 'http://127.0.0.1:${server.port}/api');
    vault = MemoryCredentialVault();
  });

  tearDown(() async {
    client.close();
    await server.close(force: true);
  });

  test('mobile sign-in posts the expected JSON credentials contract', () async {
    final service = SpendWiseApi(client: client, vault: vault);

    await service.signIn('Person@Example.com', 'test-password');

    expect(loginMethod, 'POST');
    expect(loginPath, '/api/auth/mobile/login');
    expect(loginContentType, 'application/json');
    expect(loginBody, {
      'email': 'person@example.com',
      'password': 'test-password',
    });
  });

  test(
      'candidate queue survives API service recreation and clears only after acknowledgement',
      () async {
    final firstService = SpendWiseApi(client: client, vault: vault);
    await firstService.signIn('person@example.com', 'password');
    await firstService.enqueueCandidate(_candidate('event:stable-1'));

    final restartedService = SpendWiseApi(
      client: client,
      vault: vault,
    );
    expect(await restartedService.queuedCandidateCount, 1);
    final acknowledgements = <String>[];
    await restartedService.syncQueuedCandidates(
      onAcknowledged: (candidateId, id, status) async {
        acknowledgements.add('$candidateId:$id:$status');
      },
    );
    expect(await restartedService.queuedCandidateCount, 0);
    expect(
      acknowledgements,
      ['event:stable-1:$transactionId:NEEDS_REVIEW'],
    );
    expect(syncCalls, 1);
    expect(syncAuthorization, startsWith('Bearer '));
    expect(syncAuthorization, hasLength(50));
    expect(vault.values.values.join(), isNot(contains('raw message')));
  });

  test('high-confidence offline candidates retry until server confirmation',
      () async {
    syncFailuresRemaining = 1;
    syncReviewStatus = 'CONFIRMED';
    final service = SpendWiseApi(client: client, vault: vault);
    await service.signIn('person@example.com', 'password');
    final highConfidence = _candidate('event:auto-confirm')
      ..['sourceTransactionAt'] = '2026-10-27T16:40:00.000Z'
      ..['confidence'] = 'HIGH'
      ..['confidenceReason'] = 'complete_parse_unique_reference'
      ..['referenceId'] = 'UPI123456'
      ..['alertKind'] = 'TRANSACTION'
      ..['suggestedCategory'] = 'Food & Dining';
    await service.enqueueCandidate(highConfidence);

    await expectLater(
      service.syncQueuedCandidates(),
      throwsA(isA<ApiException>()),
    );
    expect(await service.queuedCandidateCount, 1);
    expect(syncedCandidate?['confidence'], 'HIGH');
    expect(syncedCandidate?['referenceId'], 'UPI123456');

    final recovered = SpendWiseApi(client: client, vault: vault);
    final acknowledgements = <String>[];
    await recovered.syncQueuedCandidates(
      onAcknowledged: (candidateId, id, status) async {
        acknowledgements.add('$candidateId:$id:$status');
      },
    );

    expect(syncCalls, 2);
    expect(await recovered.queuedCandidateCount, 0);
    expect(acknowledgements, ['event:auto-confirm:$transactionId:CONFIRMED']);
  });

  test('manual candidate kind and strict timezone timestamp validation',
      () async {
    final service = SpendWiseApi(client: client, vault: vault);
    await service.signIn('person@example.com', 'password');
    final manual = _candidate('manual:queued-1')
      ..['sourceKind'] = 'MANUAL'
      ..remove('sourceEventId');
    await service.enqueueCandidate(manual);
    final invalid = _candidate('manual:invalid-time')
      ..['sourceKind'] = 'MANUAL'
      ..remove('sourceEventId')
      ..['sourceTransactionAt'] = '2026-02-31T12:00:00Z';

    await expectLater(service.enqueueCandidate(invalid), throwsArgumentError);
    expect(await service.queuedCandidateCount, 1);
  });

  test('candidate queue rejects unstructured message content', () async {
    final service = SpendWiseApi(client: client, vault: vault);
    await service.signIn('person@example.com', 'password');
    final candidate = _candidate('event:untrusted-content')
      ..['rawText'] = 'INR 42.50 debited at Metro Store';

    await expectLater(
      service.enqueueCandidate(candidate),
      throwsArgumentError,
    );
    expect(await service.queuedCandidateCount, 0);
  });

  test(
      'queued review action survives recreation and refreshes before idempotent retry',
      () async {
    final firstService = SpendWiseApi(client: client, vault: vault);
    await firstService.signIn('person@example.com', 'password');
    const id = transactionId;
    await firstService.enqueueReviewAction(id, 'confirm');

    final restartedService = SpendWiseApi(
      client: client,
      vault: vault,
    );
    expect(await restartedService.queuedReviewActionIds, {id});
    final acknowledgements = <String>[];
    await restartedService.syncQueuedReviewActions(
      onAcknowledged: (transactionId, action, reviewStatus) async {
        acknowledgements.add('$transactionId:$action:$reviewStatus');
      },
    );
    expect(await restartedService.queuedReviewActionIds, isEmpty);
    expect(smartConfirmCalls, 2);
    expect(acknowledgements, ['$id:confirm:CONFIRMED']);
    expect(smartConfirmIdempotencyKey, matches(RegExp(r'^[a-f0-9]{64}$')));
  });

  test(
      'rejection remains queued through auth refresh and clears only on server acknowledgement',
      () async {
    final service = SpendWiseApi(client: client, vault: vault);
    await service.signIn('person@example.com', 'password');
    await service.enqueueReviewAction(
      transactionId,
      'reject',
      reason: 'Synthetic rejection',
    );

    final beforeRetry = jsonDecode(
      vault.values['spendwise_mobile_work_queue_v2']!,
    ) as List<Object?>;
    final queuedRequest = (beforeRetry.single
        as Map<String, Object?>)['request'] as Map<String, Object?>;
    final stableKey = queuedRequest['idempotencyKey'];

    final restartedService = SpendWiseApi(client: client, vault: vault);
    final acknowledgements = <String>[];
    await restartedService.syncQueuedReviewActions(
      onAcknowledged: (id, action, status) async {
        acknowledgements.add('$id:$action:$status');
      },
    );

    expect(await restartedService.queuedReviewActionIds, isEmpty);
    expect(smartConfirmCalls, 2);
    expect(smartConfirmAction, 'reject');
    expect(smartConfirmIdempotencyKey, stableKey);
    expect(acknowledgements, ['$transactionId:reject:REJECTED']);
  });

  test('offline rejection retry reuses its persisted idempotency key',
      () async {
    smartConfirmFailuresRemaining = 1;
    final service = SpendWiseApi(client: client, vault: vault);
    await service.signIn('person@example.com', 'password');
    await service.enqueueReviewAction(transactionId, 'reject');

    final encodedQueue = vault.values['spendwise_mobile_work_queue_v2']!;
    final queued = (jsonDecode(encodedQueue) as List<Object?>).single
        as Map<String, Object?>;
    final key = (queued['request'] as Map<String, Object?>)['idempotencyKey'];

    await expectLater(
      service.syncQueuedReviewActions(),
      throwsA(isA<ApiException>()),
    );
    expect(await service.queuedReviewActionIds, {transactionId});

    final restartedService = SpendWiseApi(client: client, vault: vault);
    final acknowledgements = <String>[];
    await restartedService.syncQueuedReviewActions(
      onAcknowledged: (id, action, status) async {
        acknowledgements.add('$id:$action:$status');
      },
    );

    expect(smartConfirmIdempotencyKey, key);
    expect(acknowledgements, ['$transactionId:reject:REJECTED']);
    expect(await restartedService.queuedReviewActionIds, isEmpty);
  });

  test('sync exposes possible duplicate matches instead of hiding the warning',
      () async {
    duplicateResponse = true;
    final service = SpendWiseApi(client: client, vault: vault);
    await service.signIn('person@example.com', 'password');
    await service.enqueueCandidate(_candidate('event:possible-duplicate'));

    final warnings = await service.syncQueuedCandidates();

    expect(warnings, hasLength(1));
    expect(warnings.single.merchant, 'Metro Store');
    expect(warnings.single.amount, 42.5);
    expect(warnings.single.transactionId, transactionId);
    expect(
      warnings.single.possibleDuplicateTransactionIds,
      ['cbbbbbbbbbbbbbbbbbbbbbbbb'],
    );
    expect(warnings.single.matchesTruncated, isTrue);
    expect(await service.queuedCandidateCount, 0);

    final restartedService = SpendWiseApi(client: client, vault: vault);
    expect(await restartedService.queuedDuplicateWarnings, hasLength(1));
    expect(
      (await restartedService.queuedDuplicateWarnings).single.matchesTruncated,
      isTrue,
    );
    await restartedService.reviewTransaction(transactionId, 'confirm');
    expect(await restartedService.queuedDuplicateWarnings, isEmpty);
  });

  test('preferences persist securely and queued work can be managed', () async {
    final service = SpendWiseApi(client: client, vault: vault);
    await service.signIn('person@example.com', 'password');
    final defaults = await service.loadPreferences();
    expect(defaults.locationConsent, isFalse);
    expect(defaults.remindersEnabled, isTrue);

    await service.savePreferences(const MobileAppPreferences(
      locationConsent: true,
      remindersEnabled: true,
      quietHoursStartMinute: 21 * 60,
      quietHoursEndMinute: 6 * 60 + 30,
    ));
    await service.enqueueCandidate(_candidate('event:remove-me'));
    final restarted = SpendWiseApi(client: client, vault: vault);
    expect((await restarted.loadPreferences()).locationConsent, isTrue);
    expect((await restarted.loadPreferences()).quietHoursStartMinute, 21 * 60);
    expect(await restarted.pendingQueueItems, hasLength(1));
    await restarted.removeQueuedWork('candidate', 'event:remove-me');
    expect(await restarted.pendingQueueItems, isEmpty);
  });
}

Map<String, Object?> _candidate(String candidateId) => {
      'candidateId': candidateId,
      'sourceKind': 'NOTIFICATION',
      'sourceEventId': candidateId,
      'merchant': 'Metro Store',
      'amount': 42.5,
      'currency': 'INR',
      'type': 'EXPENSE',
      'detectedAt': '2026-10-27T16:45:00.000Z',
      'locationConsent': false,
    };

const transactionId = 'caaaaaaaaaaaaaaaaaaaaaaaa';

String _token(String character) => List.filled(43, character).join();
