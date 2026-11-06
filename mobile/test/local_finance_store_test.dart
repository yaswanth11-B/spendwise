import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/services/local_finance_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.spendwise.mobile/notification_capture');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final saved = <Map<String, Object?>>[];
  var transactionRecords = <Map<String, Object?>>[];

  setUp(() {
    saved.clear();
    transactionRecords = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'fetchLocalFinanceRecords') {
        final kind = (call.arguments as Map)['recordKind'];
        if (kind == 'account') {
          return [
            jsonEncode({
              'id': 'local:account:checking',
              'name': 'Checking',
              'accountType': 'CHECKING',
            }),
            jsonEncode({
              'id': 'local:account:savings',
              'name': 'Savings',
              'accountType': 'SAVINGS',
            }),
          ];
        }
        return transactionRecords.map(jsonEncode).toList();
      }
      if (call.method == 'saveLocalFinanceRecord') {
        final arguments = Map<String, Object?>.from(call.arguments as Map);
        saved.add(jsonDecode(arguments['payload'] as String));
        return null;
      }
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('saves transfers with two distinct local accounts and purpose',
      () async {
    final store = LocalFinanceStore();
    await store.saveTransaction({
      'id': 'local:transaction:transfer',
      'merchant': 'Move to savings',
      'amount': 250,
      'type': 'EXPENSE',
      'classification': 'TRANSFER',
      'sourceAccountId': 'local:account:checking',
      'destinationAccountId': 'local:account:savings',
      'transferPurpose': 'SAVINGS',
      'categoryId': null,
      'date': '2026-10-12T10:00:00.000Z',
      'status': 'CONFIRMED',
    });

    expect(saved.single, containsPair('classification', 'TRANSFER'));
    expect(saved.single,
        containsPair('sourceAccountId', 'local:account:checking'));
    expect(saved.single,
        containsPair('destinationAccountId', 'local:account:savings'));
    expect(saved.single, containsPair('transferPurpose', 'SAVINGS'));
    expect(saved.single['categoryId'], isNull);
  });

  test('accepts only locally owned account attribution for ordinary payments',
      () async {
    final store = LocalFinanceStore();
    await store.saveTransaction({
      'id': 'local:transaction:accounted',
      'merchant': 'Grocer',
      'amount': 50,
      'type': 'EXPENSE',
      'classification': 'PAYMENT',
      'accountId': 'local:account:checking',
      'date': '2026-10-12T10:00:00.000Z',
      'categoryId': 'local:food',
      'status': 'CONFIRMED',
    });
    expect(saved.single['accountId'], 'local:account:checking');

    await expectLater(
      store.saveTransaction({
        'id': 'local:transaction:foreign-account',
        'merchant': 'Grocer',
        'amount': 50,
        'type': 'EXPENSE',
        'classification': 'PAYMENT',
        'accountId': 'remote:account:unknown',
        'date': '2026-10-12T10:00:00.000Z',
        'categoryId': 'local:food',
        'status': 'CONFIRMED',
      }),
      throwsArgumentError,
    );
    expect(saved, hasLength(1));
  });

  test('does not overwrite persisted manual corrections on a later parse',
      () async {
    transactionRecords = [
      {
        'id': 'captured:1',
        'merchant': 'Corrected merchant',
        'amount': 450,
        'type': 'EXPENSE',
        'classification': 'PAYMENT',
        'categoryId': 'local:food',
        'status': 'CONFIRMED',
        'sourceKind': 'MANUAL',
        'manualOverride': true,
      },
    ];
    await LocalFinanceStore().saveTransaction({
      'id': 'captured:1',
      'merchant': 'Parser merchant',
      'amount': 450,
      'type': 'EXPENSE',
      'classification': 'PAYMENT',
      'categoryId': 'local:food',
      'status': 'CONFIRMED',
      'sourceKind': 'NOTIFICATION',
    });
    expect(saved, isEmpty);
  });

  test('rejects source event hashes repeated with different casing', () async {
    transactionRecords = [
      {
        'id': 'captured:first',
        'sourceReferenceHash': 'ABCDEF123',
      },
    ];
    await expectLater(
      LocalFinanceStore().saveTransaction({
        'id': 'captured:second',
        'merchant': 'Shop',
        'amount': 20,
        'type': 'EXPENSE',
        'classification': 'PAYMENT',
        'date': '2026-10-12T10:00:00.000Z',
        'status': 'CONFIRMED',
        'sourceReferenceHash': 'abcdef123',
      }),
      throwsStateError,
    );
    expect(saved, isEmpty);
  });

  test('rejects transfers whose source and destination are the same', () async {
    final store = LocalFinanceStore();
    await expectLater(
      store.saveTransaction({
        'id': 'local:transaction:bad-transfer',
        'merchant': 'Invalid transfer',
        'amount': 250,
        'type': 'EXPENSE',
        'classification': 'TRANSFER',
        'sourceAccountId': 'local:account:checking',
        'destinationAccountId': 'local:account:checking',
        'transferPurpose': 'SAVINGS',
        'date': '2026-10-12T10:00:00.000Z',
        'status': 'CONFIRMED',
      }),
      throwsArgumentError,
    );
    expect(saved, isEmpty);
  });

  test('refunds link to a confirmed expense and inherit its category',
      () async {
    transactionRecords = [
      {
        'id': 'local:transaction:purchase',
        'merchant': 'Cafe House',
        'amount': 125,
        'type': 'EXPENSE',
        'classification': 'PAYMENT',
        'categoryId': 'local:food',
        'categoryName': 'Food & dining',
        'status': 'CONFIRMED',
      },
    ];
    final store = LocalFinanceStore();
    await store.saveTransaction({
      'id': 'local:transaction:refund',
      'merchant': 'Cafe House refund',
      'amount': 25,
      'type': 'INCOME',
      'classification': 'REFUND',
      'reversalOfId': 'local:transaction:purchase',
      'categoryId': 'local:shopping',
      'categoryName': 'Shopping',
      'date': '2026-10-12T10:00:00.000Z',
      'status': 'CONFIRMED',
    });

    expect(saved.single['categoryId'], 'local:food');
    expect(saved.single['categoryName'], 'Food & dining');
  });

  test('does not let an original payment shrink below confirmed refunds',
      () async {
    transactionRecords = [
      {
        'id': 'local:transaction:refund',
        'merchant': 'Cafe House refund',
        'amount': 80,
        'type': 'INCOME',
        'classification': 'REFUND',
        'reversalOfId': 'local:transaction:purchase',
        'categoryId': 'local:food',
        'status': 'CONFIRMED',
      },
    ];
    final store = LocalFinanceStore();

    await expectLater(
      store.saveTransaction({
        'id': 'local:transaction:purchase',
        'merchant': 'Cafe House',
        'amount': 79,
        'type': 'EXPENSE',
        'classification': 'PAYMENT',
        'categoryId': 'local:food',
        'date': '2026-10-12T10:00:00.000Z',
        'status': 'CONFIRMED',
      }),
      throwsArgumentError,
    );
    expect(saved, isEmpty);
  });

  test('allows partial refunds but only one final reversal and no later refund',
      () async {
    transactionRecords = [
      {
        'id': 'purchase',
        'merchant': 'Shop',
        'amount': 100,
        'type': 'EXPENSE',
        'classification': 'PAYMENT',
        'categoryId': 'local:shopping',
        'status': 'CONFIRMED',
      },
      {
        'id': 'refund-1',
        'amount': 25,
        'type': 'INCOME',
        'classification': 'REFUND',
        'reversalOfId': 'purchase',
        'status': 'CONFIRMED',
      },
      {
        'id': 'refund-2',
        'amount': 25,
        'type': 'INCOME',
        'classification': 'REFUND',
        'reversalOfId': 'purchase',
        'status': 'CONFIRMED',
      },
    ];
    final store = LocalFinanceStore();
    await store.saveTransaction({
      'id': 'reversal-1',
      'merchant': 'Shop reversal',
      'amount': 50,
      'type': 'EXPENSE',
      'classification': 'REVERSAL',
      'reversalOfId': 'purchase',
      'date': '2026-10-12T10:00:00.000Z',
      'status': 'CONFIRMED',
    });
    expect(saved.single['amount'], 50);
    transactionRecords.add(saved.single);
    await expectLater(
        store.saveTransaction({
          'id': 'reversal-2',
          'merchant': 'Duplicate reversal',
          'amount': 50,
          'type': 'EXPENSE',
          'classification': 'REVERSAL',
          'reversalOfId': 'purchase',
          'date': '2026-10-12T10:00:00.000Z',
          'status': 'CONFIRMED',
        }),
        throwsArgumentError);
    await expectLater(
        store.saveTransaction({
          'id': 'refund-3',
          'merchant': 'Late refund',
          'amount': 1,
          'type': 'INCOME',
          'classification': 'REFUND',
          'reversalOfId': 'purchase',
          'date': '2026-10-12T10:00:00.000Z',
          'status': 'CONFIRMED',
        }),
        throwsArgumentError);
  });

  test('rejects a refund after a full reversal without an earlier refund',
      () async {
    transactionRecords = [
      {
        'id': 'purchase',
        'merchant': 'Shop',
        'amount': 1000,
        'type': 'EXPENSE',
        'classification': 'PAYMENT',
        'categoryId': 'local:shopping',
        'status': 'CONFIRMED',
      },
      {
        'id': 'reversal',
        'merchant': 'Shop reversal',
        'amount': 1000,
        'type': 'EXPENSE',
        'classification': 'REVERSAL',
        'reversalOfId': 'purchase',
        'status': 'CONFIRMED',
      },
    ];
    await expectLater(
      LocalFinanceStore().saveTransaction({
        'id': 'late-refund',
        'merchant': 'Shop refund',
        'amount': 1000,
        'type': 'INCOME',
        'classification': 'REFUND',
        'reversalOfId': 'purchase',
        'date': '2026-10-12T10:00:00.000Z',
        'status': 'CONFIRMED',
      }),
      throwsArgumentError,
    );
    expect(saved, isEmpty);
  });

  test('cannot delete a payment while a linked adjustment exists', () async {
    transactionRecords = [
      {
        'id': 'local:transaction:refund',
        'reversalOfId': 'local:transaction:purchase',
        'classification': 'REFUND',
        'status': 'CONFIRMED',
      },
    ];

    await expectLater(
      LocalFinanceStore().deleteTransaction('local:transaction:purchase'),
      throwsStateError,
    );
  });

  test('validates and prevents duplicate local recurring payment rules',
      () async {
    final store = LocalFinanceStore();
    final existing = {
      'id': 'local:recurring:internet',
      'description': 'Home Internet',
      'amount': 999,
      'frequency': 'MONTHLY',
      'startDate': '2026-11-01',
      'nextDueDate': '2026-12-01',
      'isActive': true,
    };
    transactionRecords = [existing];

    await expectLater(
      store.saveRecurringPayment({
        ...existing,
        'id': 'local:recurring:duplicate',
      }),
      throwsStateError,
    );
    expect(saved, isEmpty);

    await store.saveRecurringPayment({...existing, 'amount': 1099});
    expect(saved.single['frequency'], 'MONTHLY');
    expect(saved.single['nextDueDate'], '2026-12-01');
  });
}
