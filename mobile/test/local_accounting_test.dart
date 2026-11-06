import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/services/local_accounting.dart';

void main() {
  final date = DateTime.utc(2026, 11, 6).toIso8601String();

  Map<String, Object?> record({
    required String classification,
    required String type,
    required num amount,
    String status = 'CONFIRMED',
    String? categoryId = 'food',
    String? categoryName = 'Food',
    bool duplicate = false,
  }) =>
      {
        'id': '$classification-$type-$amount-$status',
        'date': date,
        'classification': classification,
        'type': type,
        'amount': amount,
        'status': status,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'duplicate': duplicate,
      };

  test('all local views use confirmed accounting and linked adjustments', () {
    final rows = [
      record(classification: 'PAYMENT', type: 'INCOME', amount: 500),
      record(classification: 'PAYMENT', type: 'EXPENSE', amount: 100),
      record(
        classification: 'TRANSFER',
        type: 'EXPENSE',
        amount: 250,
        categoryId: null,
        categoryName: null,
      ),
      record(classification: 'REFUND', type: 'INCOME', amount: 25),
      record(classification: 'REVERSAL', type: 'EXPENSE', amount: 10),
      record(classification: 'REVERSAL', type: 'INCOME', amount: 30),
      record(
        classification: 'PAYMENT',
        type: 'EXPENSE',
        amount: 900,
        status: 'NEEDS_REVIEW',
      ),
      record(
        classification: 'PAYMENT',
        type: 'EXPENSE',
        amount: 900,
        status: 'REJECTED',
      ),
      record(
        classification: 'PAYMENT',
        type: 'EXPENSE',
        amount: 900,
        duplicate: true,
      ),
    ];

    final totals = LocalAccounting.totals(rows);
    expect(totals.income, 500);
    expect(totals.expenses, 100);
    expect(totals.net, 400);
    expect(LocalAccounting.categoryExpenses(rows), {'Food': 100});
  });

  test('linked partial refunds and reversal cancel only the original expense',
      () {
    final rows = [
      {
        ...record(classification: 'PAYMENT', type: 'EXPENSE', amount: 100),
        'id': 'purchase',
        'accountId': 'checking',
      },
      {
        ...record(classification: 'REFUND', type: 'INCOME', amount: 20),
        'id': 'refund-a',
        'reversalOfId': 'purchase',
        'accountId': 'checking',
      },
      {
        ...record(classification: 'REFUND', type: 'INCOME', amount: 30),
        'id': 'refund-b',
        'reversalOfId': 'purchase',
        'accountId': 'checking',
      },
      {
        ...record(classification: 'REVERSAL', type: 'EXPENSE', amount: 50),
        'id': 'reversal',
        'reversalOfId': 'purchase',
        'accountId': 'checking',
      },
    ];
    final totals = LocalAccounting.totals(rows);
    expect(totals.expenses, 0);
    expect(totals.income, 0);
    expect(LocalAccounting.categoryExpenses(rows), {'Food': 0});
    final ledger = LocalAccounting.accountLedger({
      'id': 'checking',
      'openingBalanceKnown': true,
      'openingBalance': 500,
      'openingBalanceDate': '2026-11-01T00:00:00Z',
    }, rows, asOf: DateTime.utc(2026, 11, 7));
    expect(ledger.balance, 500);
  });

  test('refund, reversal, duplicate and unlinked adjustment scenarios A-H', () {
    List<Map<String, Object?>> paymentCase(List<Map<String, Object?>> extras) =>
        [
          {
            ...record(classification: 'PAYMENT', type: 'EXPENSE', amount: 1000),
            'id': 'p',
            'accountId': 'checking',
          },
          ...extras,
        ];
    Map<String, Object?> adjustment(String id, String kind, num amount,
            {String? link, String type = 'INCOME'}) =>
        {
          ...record(classification: kind, type: type, amount: amount),
          'id': id,
          'reversalOfId': link,
          'accountId': 'checking',
        };
    final opening = {
      'id': 'checking',
      'openingBalanceKnown': true,
      'openingBalance': 5000,
      'openingBalanceDate': '2026-11-01T00:00:00Z',
    };
    double expenses(List<Map<String, Object?>> rows) =>
        LocalAccounting.totals(rows).expenses;

    expect(expenses(paymentCase([adjustment('r1', 'REFUND', 300, link: 'p')])),
        700);
    expect(
        expenses(paymentCase([
          adjustment('r1', 'REFUND', 300, link: 'p'),
          adjustment('r2', 'REFUND', 200, link: 'p'),
        ])),
        500);
    expect(expenses(paymentCase([adjustment('r1', 'REFUND', 1000, link: 'p')])),
        0);
    final reversed = paymentCase([
      adjustment('v1', 'REVERSAL', 1000, link: 'p', type: 'EXPENSE'),
    ]);
    expect(expenses(reversed), 0);
    expect(LocalAccounting.totals(reversed).income, 0);

    final duplicateRefund = adjustment('r2', 'REFUND', 300, link: 'p')
      ..['sourceReferenceHash'] = 'same-event';
    final originalRefund = adjustment('r1', 'REFUND', 300, link: 'p')
      ..['sourceReferenceHash'] = 'SAME-EVENT';
    expect(expenses(paymentCase([originalRefund, duplicateRefund])), 700);

    final transfer = [
      {
        ...record(
            classification: 'TRANSFER',
            type: 'EXPENSE',
            amount: 500,
            categoryId: null,
            categoryName: null),
        'id': 't',
        'sourceAccountId': 'checking',
        'destinationAccountId': 'savings',
      },
    ];
    final checking = LocalAccounting.accountLedger(opening, transfer);
    final savings = LocalAccounting.accountLedger({
      'id': 'savings',
      'openingBalanceKnown': true,
      'openingBalance': 2000,
      'openingBalanceDate': '2026-11-01T00:00:00Z',
    }, transfer);
    expect(checking.balance! + savings.balance!, 7000);
    expect(LocalAccounting.totals(transfer).income, 0);
    expect(LocalAccounting.totals(transfer).expenses, 0);

    final unlinked = paymentCase([adjustment('unlinked', 'REFUND', 300)]);
    expect(expenses(unlinked), 1000);
    expect(LocalAccounting.accountLedger(opening, unlinked).balance, 4000);
  });

  test('period boundaries are inclusive start and exclusive end', () {
    final before = {
      ...record(classification: 'PAYMENT', type: 'EXPENSE', amount: 9),
      'date': '2026-10-31T23:59:59.999Z'
    };
    final start =
        record(classification: 'PAYMENT', type: 'EXPENSE', amount: 20);
    final end = {
      ...record(classification: 'PAYMENT', type: 'EXPENSE', amount: 70),
      'date': '2026-12-01T00:00:00.000Z'
    };
    final totals = LocalAccounting.totals(
      [before, start, end],
      fromInclusive: DateTime.utc(2026, 11),
      toExclusive: DateTime.utc(2026, 12),
    );
    expect(totals.expenses, 20);
  });

  test(
      'account ledger requires an explicit baseline and includes both transfer sides',
      () {
    final rows = [
      {
        ...record(classification: 'TRANSFER', type: 'EXPENSE', amount: 500),
        'sourceAccountId': 'checking',
        'destinationAccountId': 'savings'
      },
      {
        ...record(classification: 'PAYMENT', type: 'EXPENSE', amount: 80),
        'accountId': 'checking'
      },
      {
        ...record(classification: 'PAYMENT', type: 'INCOME', amount: 20),
        'accountId': 'savings'
      },
    ];
    final checking = LocalAccounting.accountLedger({
      'id': 'checking',
      'openingBalanceKnown': true,
      'openingBalance': 1000,
      'openingBalanceDate': '2026-11-01T00:00:00Z',
    }, rows, asOf: DateTime.utc(2026, 11, 7));
    final savings = LocalAccounting.accountLedger({
      'id': 'savings',
      'openingBalanceKnown': true,
      'openingBalance': 300,
      'openingBalanceDate': '2026-11-01T00:00:00Z',
    }, rows, asOf: DateTime.utc(2026, 11, 7));
    expect(checking.balance, 420);
    expect(savings.balance, 820);
    expect(LocalAccounting.totals(rows).expenses, 80);
    expect(LocalAccounting.totals(rows).income, 20);
  });

  test('legacy account balance remains unknown without opening balance', () {
    final result = LocalAccounting.accountLedger(
      {'id': 'legacy'},
      [
        {
          ...record(classification: 'PAYMENT', type: 'EXPENSE', amount: 50),
          'accountId': 'legacy'
        },
      ],
    );
    expect(result.balance, isNull);
    expect(result.openingBalanceMissing, isTrue);
  });
}
