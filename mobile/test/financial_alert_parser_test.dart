import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/capture/financial_alert_parser.dart';

void main() {
  group('FinancialAlertParser', () {
    final detectedAt = DateTime.utc(2026, 10, 27, 16, 45);

    test('parses a debit into an uncertain structured candidate only', () {
      const raw =
          'INR 1,234.50 debited at Green Basket on 2026-10-27T16:30:00+05:30';
      final result = FinancialAlertParser.parse(
        text: raw,
        sourceKind: 'SMS',
        sourceEventId: 'message:1234',
        detectedAt: detectedAt,
      );

      expect(result, isNotNull);
      expect(result!.needsReview, isTrue);
      expect(result.candidate, containsPair('merchant', 'Green Basket'));
      expect(result.candidate, containsPair('amount', 1234.5));
      expect(result.candidate, containsPair('type', 'EXPENSE'));
      expect(result.candidate, containsPair('sourceEventId', 'message:1234'));
      expect(
        result.candidate,
        containsPair(
          'sourceTransactionAt',
          '2026-10-27T16:30:00+05:30',
        ),
      );
      expect(result.candidate, isNot(contains('text')));
      expect(result.candidate.values, isNot(contains(raw)));
    });

    test('classifies refunds and credits as uncertain income', () {
      final result = FinancialAlertParser.parse(
        text: 'Rs. 250.00 refunded at Corner Shop',
        sourceKind: 'NOTIFICATION',
        detectedAt: detectedAt,
      );

      expect(result, isNotNull);
      expect(result!.candidate['type'], 'INCOME');
      expect(result.needsReview, isTrue);
    });

    test(
        'parses valid Indian grouping and conservatively treats a debit reversal as income',
        () {
      final grouped = FinancialAlertParser.parse(
        text: 'INR 1,23,456.78 debited at Market Square',
        sourceKind: 'SMS',
        detectedAt: detectedAt,
      );
      final reversal = FinancialAlertParser.parse(
        text: 'INR 85.00 debit reversed at Metro Shop',
        sourceKind: 'SMS',
        detectedAt: detectedAt,
      );

      expect(grouped?.candidate['amount'], 123456.78);
      expect(reversal?.candidate['type'], 'INCOME');
      expect(reversal?.needsReview, isTrue);
    });

    test(
        'rejects ambiguous reversal direction, multiple amounts, malformed amounts, and invalid dates',
        () {
      for (final text in [
        'INR 85.00 reversal at Metro Shop',
        'INR 85.00 debited at Metro Shop. Balance INR 500.00',
        'INR 1,2,34.00 debited at Metro Shop',
        'INR 85.00 debited at Metro Shop on 2026-02-31T12:00:00Z',
        'INR 85.00 debited at Metro Shop. Your verification code is 483921',
      ]) {
        expect(
          FinancialAlertParser.parse(
            text: text,
            sourceKind: 'SMS',
            detectedAt: detectedAt,
          ),
          isNull,
          reason: text,
        );
      }
    });

    test('keeps fallback candidates distinct when source IDs are absent', () {
      const raw = '₹450.00 spent at Metro Station';
      final first = FinancialAlertParser.parse(
        text: raw,
        sourceKind: 'NOTIFICATION',
        detectedAt: detectedAt,
      );
      final retry = FinancialAlertParser.parse(
        text: raw,
        sourceKind: 'NOTIFICATION',
        detectedAt: detectedAt,
      );

      expect(first?.candidate['candidateId'], startsWith('local:'));
      expect(retry?.candidate['candidateId'], startsWith('local:'));
      expect(first?.candidate['candidateId'],
          isNot(retry?.candidate['candidateId']));
    });

    test('ignores balance-only and credential-bearing messages', () {
      expect(
        FinancialAlertParser.parse(
          text: 'Available balance is INR 5,000.00',
          sourceKind: 'SMS',
          detectedAt: detectedAt,
        ),
        isNull,
      );
      expect(
        FinancialAlertParser.parse(
          text: 'INR 50 debited at Store. Never share your OTP or PIN.',
          sourceKind: 'SMS',
          detectedAt: detectedAt,
        ),
        isNull,
      );
    });
  });
}
