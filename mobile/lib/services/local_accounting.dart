/// Shared, deterministic accounting rules for local finance screens.
/// Amounts are accumulated as paise to avoid floating point drift.
class LocalAccounting {
  const LocalAccounting._();

  static LocalAccountingTotals totals(
    Iterable<Map<String, Object?>> transactions, {
    DateTime? fromInclusive,
    DateTime? toExclusive,
  }) {
    var incomePaise = 0;
    var expensePaise = 0;
    for (final transaction in confirmed(transactions)) {
      final date =
          DateTime.tryParse(transaction['date'] as String? ?? '')?.toUtc();
      if (date == null ||
          (fromInclusive != null && date.isBefore(fromInclusive.toUtc())) ||
          (toExclusive != null && !date.isBefore(toExclusive.toUtc()))) {
        continue;
      }
      final paise = _amountPaise(transaction);
      incomePaise += _incomeDelta(transaction, paise);
      expensePaise += _expenseDelta(transaction, paise);
    }
    return LocalAccountingTotals(
      income: incomePaise / 100,
      expenses: expensePaise / 100,
    );
  }

  static Map<String, double> categoryExpenses(
    Iterable<Map<String, Object?>> transactions, {
    DateTime? fromInclusive,
    DateTime? toExclusive,
  }) {
    final paiseByCategory = <String, int>{};
    for (final transaction in confirmed(transactions)) {
      final date =
          DateTime.tryParse(transaction['date'] as String? ?? '')?.toUtc();
      if (date == null ||
          (fromInclusive != null && date.isBefore(fromInclusive.toUtc())) ||
          (toExclusive != null && !date.isBefore(toExclusive.toUtc()))) {
        continue;
      }
      final category = transaction['categoryName'] as String?;
      if (category == null || category.isEmpty) continue;
      final delta = _expenseDelta(transaction, _amountPaise(transaction));
      if (delta != 0) {
        paiseByCategory.update(category, (total) => total + delta,
            ifAbsent: () => delta);
      }
    }
    return {
      for (final entry in paiseByCategory.entries) entry.key: entry.value / 100,
    };
  }

  /// Calculates a device-local account balance only when its starting point
  /// and all confirmed activity since then are attributable to that account.
  /// Legacy accounts without an explicit opening balance stay unknown.
  static LocalAccountLedger accountLedger(
    Map<String, Object?> account,
    Iterable<Map<String, Object?>> transactions, {
    DateTime? asOf,
  }) {
    final accountId = account['id'];
    final opening = account['openingBalance'];
    final openingAt =
        DateTime.tryParse(account['openingBalanceDate'] as String? ?? '');
    final known = account['openingBalanceKnown'] == true &&
        opening is num &&
        opening.isFinite &&
        openingAt != null;
    final start = openingAt?.toUtc();
    final end = (asOf ?? DateTime.now()).toUtc();
    var deltaPaise = 0;
    var incomePaise = 0;
    var expensePaise = 0;
    var missingAttribution = false;
    final records = transactions.toList(growable: false);
    final byId = {for (final record in records) record['id']: record};

    for (final transaction in confirmed(records)) {
      final date =
          DateTime.tryParse(transaction['date'] as String? ?? '')?.toUtc();
      if (date == null || date.isAfter(end)) continue;
      final classification = transaction['classification'] ?? 'PAYMENT';
      final amount = _amountPaise(transaction);
      if (classification == 'TRANSFER') {
        if (transaction['sourceAccountId'] == accountId &&
            (start == null || !date.isBefore(start))) {
          deltaPaise -= amount;
        }
        if (transaction['destinationAccountId'] == accountId &&
            (start == null || !date.isBefore(start))) {
          deltaPaise += amount;
        }
        continue;
      }

      final original = transaction['reversalOfId'] is String
          ? byId[transaction['reversalOfId']]
          : null;
      Object? attributedAccount = transaction['accountId'];
      if (attributedAccount == null &&
          (classification == 'REFUND' || classification == 'REVERSAL') &&
          original != null) {
        attributedAccount = original['accountId'];
      }
      if (start != null && !date.isBefore(start) && attributedAccount == null) {
        missingAttribution = true;
      }
      if (attributedAccount != accountId ||
          (start != null && date.isBefore(start))) {
        continue;
      }

      if (classification == 'REFUND') {
        deltaPaise += amount;
        expensePaise -= amount;
      } else if (classification == 'REVERSAL') {
        final originalType = original?['type'] ?? transaction['type'];
        if (originalType == 'EXPENSE') {
          deltaPaise += amount;
          expensePaise -= amount;
        } else {
          deltaPaise -= amount;
          incomePaise -= amount;
        }
      } else if (transaction['type'] == 'INCOME') {
        deltaPaise += amount;
        incomePaise += amount;
      } else if (transaction['type'] == 'EXPENSE') {
        deltaPaise -= amount;
        expensePaise += amount;
      }
    }

    final openingPaise = known ? (opening * 100).round() : 0;
    final balanceKnown = known && !missingAttribution;
    return LocalAccountLedger(
      balancePaise: balanceKnown ? openingPaise + deltaPaise : null,
      netChangePaise: deltaPaise,
      incomePaise: incomePaise,
      expensePaise: expensePaise,
      missingAttribution: missingAttribution,
      openingBalanceMissing: !known,
    );
  }

  static Iterable<Map<String, Object?>> confirmed(
    Iterable<Map<String, Object?>> transactions,
  ) {
    final rows = transactions.toList(growable: false);
    final seenIds = <Object?>{};
    final seenHashes = <String>{};
    final unique = rows.where((row) {
      if (row['status'] != 'CONFIRMED' ||
          row['duplicate'] == true ||
          row['possibleDuplicate'] == true) {
        return false;
      }
      final id = row['id'];
      if (id != null && !seenIds.add(id)) {
        return false;
      }
      final hash = row['sourceReferenceHash'];
      if (hash is String &&
          hash.trim().isNotEmpty &&
          !seenHashes.add(hash.trim().toLowerCase())) {
        return false;
      }
      return true;
    }).toList(growable: false);
    final byId = {for (final row in unique) row['id']: row};
    final adjustmentsByOriginal = <Object?, List<Map<String, Object?>>>{};
    for (final row in unique) {
      if (row['classification'] == 'REFUND' ||
          row['classification'] == 'REVERSAL') {
        adjustmentsByOriginal
            .putIfAbsent(row['reversalOfId'], () => [])
            .add(row);
      }
    }
    final invalidOriginals = <Object?>{};
    for (final entry in adjustmentsByOriginal.entries) {
      final original = byId[entry.key];
      final adjustments = entry.value;
      if (original == null ||
          (original['classification'] ?? 'PAYMENT') != 'PAYMENT' ||
          original['status'] != 'CONFIRMED') {
        invalidOriginals.addAll(adjustments.map((row) => row['id']));
        continue;
      }
      final originalType = original['type'];
      final refunds =
          adjustments.where((row) => row['classification'] == 'REFUND');
      final reversals = adjustments
          .where((row) => row['classification'] == 'REVERSAL')
          .toList();
      final compatible = adjustments.every((row) =>
          (row['classification'] != 'REFUND' ||
              (originalType == 'EXPENSE' && row['type'] == 'INCOME')) &&
          (row['classification'] != 'REVERSAL' ||
              row['type'] == originalType) &&
          (row['accountId'] == null ||
              row['accountId'] == original['accountId']));
      final total =
          adjustments.fold<int>(0, (sum, row) => sum + _amountPaise(row));
      final refundTotal =
          refunds.fold<int>(0, (sum, row) => sum + _amountPaise(row));
      final originalPaise = _amountPaise(original);
      if (!compatible ||
          total > originalPaise ||
          reversals.length > 1 ||
          (reversals.isNotEmpty &&
              refundTotal + _amountPaise(reversals.single) != originalPaise)) {
        invalidOriginals.addAll(adjustments.map((row) => row['id']));
      }
    }
    return unique.where((row) => !invalidOriginals.contains(row['id']));
  }

  static int _amountPaise(Map<String, Object?> transaction) {
    final amount = transaction['amount'];
    if (amount is! num || !amount.isFinite || amount <= 0) return 0;
    return (amount * 100).round();
  }

  static int _incomeDelta(Map<String, Object?> transaction, int paise) {
    final classification = transaction['classification'] ?? 'PAYMENT';
    if (classification == 'TRANSFER' || classification == 'REFUND') return 0;
    if (classification == 'REVERSAL') {
      return transaction['type'] == 'INCOME' ? -paise : 0;
    }
    return transaction['type'] == 'INCOME' ? paise : 0;
  }

  static int _expenseDelta(Map<String, Object?> transaction, int paise) {
    final classification = transaction['classification'] ?? 'PAYMENT';
    if (classification == 'TRANSFER') return 0;
    if (classification == 'REFUND') return -paise;
    if (classification == 'REVERSAL') {
      return transaction['type'] == 'EXPENSE' ? -paise : 0;
    }
    return transaction['type'] == 'EXPENSE' ? paise : 0;
  }
}

class LocalAccountingTotals {
  const LocalAccountingTotals({required this.income, required this.expenses});

  final double income;
  final double expenses;

  double get net => income - expenses;
}

class LocalAccountLedger {
  const LocalAccountLedger({
    required this.balancePaise,
    required this.netChangePaise,
    required this.incomePaise,
    required this.expensePaise,
    required this.missingAttribution,
    required this.openingBalanceMissing,
  });

  final int? balancePaise;
  final int netChangePaise;
  final int incomePaise;
  final int expensePaise;
  final bool missingAttribution;
  final bool openingBalanceMissing;

  double? get balance => balancePaise == null ? null : balancePaise! / 100;
  double get netChange => netChangePaise / 100;
  double get income => incomePaise / 100;
  double get expenses => expensePaise / 100;
}
