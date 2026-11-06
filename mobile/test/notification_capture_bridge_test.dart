import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/capture/notification_capture_bridge.dart';

void main() {
  group('NativeCaptureCandidate.fromPlatformEvent', () {
    test('accepts a validated structured bridge event', () {
      final result = NativeCaptureCandidate.fromPlatformEvent({
        'candidateId': 'native:${'a' * 64}',
        'sourceEventId': 'notification:${'b' * 64}',
        'sourcePackage': 'com.phonepe.app',
        'merchant': 'Market Square',
        'amount': 250.0,
        'currency': 'INR',
        'type': 'EXPENSE',
        'detectedAt': '2026-11-05T10:00:00Z',
        'state': 'PENDING_SYNC',
        'action': '',
        'serverTransactionId': '',
        'referenceId': '',
        'confidence': 'MEDIUM',
        'confidenceReason': 'missing_transaction_reference_and_timestamp',
        'suggestedCategory': '',
        'reminderCount': 0,
        'possibleDuplicate': false,
        'alertKind': 'TRANSACTION',
        'captureSource': 'NOTIFICATION',
      });

      expect(result, isNotNull);
      expect(result!.candidateId, 'native:${'a' * 64}');
      expect(result.candidate['merchant'], 'Market Square');
      expect(result.candidate['sourcePackage'], isNull);
    });

    test('rejects malformed, oversized, and missing events', () {
      expect(NativeCaptureCandidate.fromPlatformEvent(null), isNull);
      expect(
        NativeCaptureCandidate.fromPlatformEvent({
          'sourcePackage': 'com.phonepe.app',
          'candidateId': 'native:bad',
          'merchant': 'x' * 4001,
        }),
        isNull,
      );
      expect(
        NativeCaptureCandidate.fromPlatformEvent({
          'candidateId': 'native:${'a' * 64}',
          'sourceEventId': 'notification:${'b' * 64}',
          'sourcePackage': 'com.unknown.package',
          'merchant': 'Market Square',
          'amount': 250.0,
          'currency': 'INR',
          'type': 'EXPENSE',
          'detectedAt': 'not a timestamp',
          'state': 'PENDING_SYNC',
          'action': '',
          'serverTransactionId': '',
          'referenceId': '',
          'confidence': 'MEDIUM',
          'confidenceReason': 'missing_transaction_reference_and_timestamp',
          'suggestedCategory': '',
          'reminderCount': 0,
          'possibleDuplicate': false,
          'alertKind': 'TRANSACTION',
          'captureSource': 'NOTIFICATION',
        }),
        isNull,
      );
    });

    test('accepts a structured candidate from a supported SMS notification app',
        () {
      final result = NativeCaptureCandidate.fromPlatformEvent({
        'candidateId': 'native:${'c' * 64}',
        'sourceEventId': 'notification:${'d' * 64}',
        'sourcePackage': 'com.google.android.apps.messaging',
        'merchant': 'Cafe House',
        'amount': 125.0,
        'currency': 'INR',
        'type': 'EXPENSE',
        'detectedAt': '2026-11-05T10:00:00Z',
        'state': 'PENDING_SYNC',
        'action': '',
        'serverTransactionId': '',
        'referenceId': '',
        'confidence': 'MEDIUM',
        'confidenceReason': 'missing_transaction_reference_and_timestamp',
        'suggestedCategory': 'Food & Dining',
        'reminderCount': 0,
        'possibleDuplicate': false,
        'alertKind': 'TRANSACTION',
        'captureSource': 'BANK_SMS_NOTIFICATION',
      });

      expect(result, isNotNull);
      expect(result!.isBankSms, isTrue);
      expect(result.candidate['sourceKind'], 'SMS');
    });

    test('holds plausible incomplete events locally without inventing fields',
        () {
      final result = NativeCaptureCandidate.fromPlatformEvent({
        'candidateId': 'native:${'e' * 64}',
        'sourceEventId': 'notification:${'f' * 64}',
        'sourcePackage': 'com.google.android.apps.messaging',
        'merchant': null,
        'amount': null,
        'currency': 'INR',
        'type': null,
        'detectedAt': '2026-11-05T10:00:00Z',
        'state': 'NEEDS_REVIEW',
        'action': '',
        'serverTransactionId': '',
        'referenceId': '',
        'confidence': 'LOW',
        'confidenceReason': 'missing_or_invalid_transaction_amount',
        'suggestedCategory': '',
        'reminderCount': 0,
        'possibleDuplicate': false,
        'alertKind': 'TRANSACTION',
        'captureSource': 'BANK_SMS_NOTIFICATION',
      });

      expect(result, isNotNull);
      expect(result!.candidate, isNot(contains('amount')));
      expect(result.candidate, isNot(contains('merchant')));
      expect(result.confidence, 'LOW');
    });

    test('accepts local reject and review-later state for LOW candidates', () {
      final event = <String, Object?>{
        'candidateId': 'native:${'a' * 64}',
        'sourceEventId': 'notification:${'b' * 64}',
        'sourcePackage': 'com.google.android.apps.messaging',
        'merchant': null,
        'amount': null,
        'currency': 'INR',
        'type': null,
        'detectedAt': '2026-11-05T10:00:00Z',
        'state': 'ACTION_QUEUED',
        'action': 'reject',
        'serverTransactionId': '',
        'referenceId': '',
        'confidence': 'LOW',
        'confidenceReason': 'missing_or_invalid_transaction_amount',
        'suggestedCategory': '',
        'reminderCount': 0,
        'possibleDuplicate': false,
        'alertKind': 'TRANSACTION',
        'captureSource': 'BANK_SMS_NOTIFICATION',
      };

      expect(NativeCaptureCandidate.fromPlatformEvent(event), isNotNull);
      expect(
        NativeCaptureCandidate.fromPlatformEvent({
          ...event,
          'action': 'confirm',
        }),
        isNull,
      );
    });
  });
}
