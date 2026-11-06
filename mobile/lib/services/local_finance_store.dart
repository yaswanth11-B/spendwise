import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/dashboard_data.dart';

class LocalFinanceStore {
  static const _channel = MethodChannel(
    'com.spendwise.mobile/notification_capture',
  );
  static const _categories = <MobileCategory>[
    MobileCategory(id: 'local:food', name: 'Food & dining', color: '#57D6A0'),
    MobileCategory(id: 'local:shopping', name: 'Shopping', color: '#E8B66B'),
    MobileCategory(id: 'local:transport', name: 'Transport', color: '#78A9E8'),
    MobileCategory(
        id: 'local:utilities', name: 'Bills & utilities', color: '#C28CE0'),
    MobileCategory(id: 'local:health', name: 'Health', color: '#E78F8F'),
    MobileCategory(id: 'local:income', name: 'Income', color: '#57D6A0'),
    MobileCategory(id: 'local:other', name: 'Other', color: '#8FA1B2'),
  ];

  List<MobileCategory> get categories => _categories;

  Future<List<Map<String, Object?>>> transactions() =>
      _loadRecords('transaction');

  Future<List<Map<String, Object?>>> budgets() => _loadRecords('budget');

  Future<List<Map<String, Object?>>> accounts() => _loadRecords('account');

  Future<List<Map<String, Object?>>> recurringPayments() =>
      _loadRecords('recurring');

  Future<void> saveRecurringPayment(Map<String, Object?> payment) async {
    final id = payment['id'];
    final description = payment['description'];
    final amount = payment['amount'];
    final frequency = payment['frequency'];
    final startDate = payment['startDate'];
    final nextDueDate = payment['nextDueDate'];
    final endDate = payment['endDate'];
    final active = payment['isActive'] ?? true;
    final start = startDate is String ? DateTime.tryParse(startDate) : null;
    final nextDue =
        nextDueDate is String ? DateTime.tryParse(nextDueDate) : null;
    final end = endDate is String ? DateTime.tryParse(endDate) : null;
    if (id is! String ||
        id.isEmpty ||
        description is! String ||
        description.trim().isEmpty ||
        description.trim().length > 120 ||
        amount is! num ||
        !amount.isFinite ||
        amount <= 0 ||
        amount > 9999999999.99 ||
        (amount * 100 - (amount * 100).round()).abs() > 0.0000001 ||
        !{'WEEKLY', 'MONTHLY', 'YEARLY'}.contains(frequency) ||
        start is! DateTime ||
        nextDue is! DateTime ||
        (endDate != null && end is! DateTime) ||
        (end != null && end.isBefore(start)) ||
        active is! bool) {
      throw ArgumentError('Local recurring payment details are invalid.');
    }
    final existing = await recurringPayments();
    final duplicate = existing.any((item) =>
        item['id'] != id &&
        (item['description'] as String).trim().toLowerCase() ==
            description.trim().toLowerCase() &&
        ((item['amount'] as num) * 100).round() == (amount * 100).round() &&
        item['frequency'] == frequency &&
        item['startDate'] == startDate);
    if (duplicate) {
      throw StateError('A matching recurring payment already exists.');
    }
    await _saveRecord('recurring', id, {
      ...payment,
      'description': description.trim(),
      'isActive': active,
    });
  }

  Future<void> deleteRecurringPayment(String id) =>
      _deleteRecord('recurring', id);

  Future<void> saveFinancialAccount(Map<String, Object?> account) async {
    final id = account['id'];
    final name = account['name'];
    final accountType = account['accountType'];
    if (id is! String ||
        id.isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        name.trim().length > 80 ||
        !{'CASH', 'CHECKING', 'SAVINGS', 'CREDIT', 'INVESTMENT', 'OTHER'}
            .contains(accountType) ||
        (account['openingBalanceKnown'] == true &&
            (account['openingBalance'] is! num ||
                !(account['openingBalance'] as num).isFinite ||
                ((account['openingBalance'] as num) * 100 -
                            ((account['openingBalance'] as num) * 100).round())
                        .abs() >
                    0.0000001 ||
                DateTime.tryParse(
                        account['openingBalanceDate'] as String? ?? '') ==
                    null))) {
      throw ArgumentError('Local financial account details are invalid.');
    }
    await _saveRecord('account', id, account);
  }

  Future<void> saveTransaction(Map<String, Object?> transaction) async {
    final id = transaction['id'];
    final merchant = transaction['merchant'];
    final amount = transaction['amount'];
    final type = transaction['type'];
    final date = transaction['date'];
    final categoryId = transaction['categoryId'];
    final status = transaction['status'];
    final classification = transaction['classification'] ?? 'PAYMENT';
    final validatedTransaction = Map<String, Object?>.from(transaction);
    final currentRecords = await transactions();
    final prior = currentRecords.where((item) => item['id'] == id).firstOrNull;
    if (prior?['manualOverride'] == true &&
        transaction['sourceKind'] != 'MANUAL') {
      // A later parse of the same candidate must not erase a user's correction.
      return;
    }
    if (id is! String ||
        id.isEmpty ||
        merchant is! String ||
        merchant.trim().isEmpty ||
        merchant.trim().length > 120 ||
        amount is! num ||
        !amount.isFinite ||
        amount <= 0 ||
        amount > 9999999999.99 ||
        (amount * 100 - (amount * 100).round()).abs() > 0.0000001 ||
        !{'INCOME', 'EXPENSE'}.contains(type) ||
        !{'PAYMENT', 'REFUND', 'REVERSAL', 'TRANSFER'}
            .contains(classification) ||
        date is! String ||
        DateTime.tryParse(date) == null ||
        !{'CONFIRMED', 'NEEDS_REVIEW', 'REJECTED'}.contains(status) ||
        (categoryId != null &&
            !_categories.any((category) => category.id == categoryId))) {
      throw ArgumentError('Local transaction details are invalid.');
    }
    if (classification == 'TRANSFER') {
      final sourceId = transaction['sourceAccountId'];
      final destinationId = transaction['destinationAccountId'];
      final purpose = transaction['transferPurpose'];
      final localAccounts = await accounts();
      if (sourceId is! String ||
          destinationId is! String ||
          sourceId == destinationId ||
          !localAccounts.any((account) => account['id'] == sourceId) ||
          !localAccounts.any((account) => account['id'] == destinationId) ||
          !{
            'PERSONAL',
            'BILL_SPLIT',
            'SAVINGS',
            'INVESTMENT',
            'DEBT_PAYMENT',
            'OTHER',
          }.contains(purpose) ||
          transaction['categoryId'] != null) {
        throw ArgumentError('Local transfer details are invalid.');
      }
    } else if (transaction['sourceAccountId'] != null ||
        transaction['destinationAccountId'] != null ||
        transaction['transferPurpose'] != null) {
      throw ArgumentError('Account details are only valid for transfers.');
    } else if (transaction['accountId'] != null) {
      final localAccounts = await accounts();
      if (!localAccounts
          .any((account) => account['id'] == transaction['accountId'])) {
        throw ArgumentError('Choose an account owned by this local workspace.');
      }
    }
    if (classification == 'REFUND' || classification == 'REVERSAL') {
      final originalId = transaction['reversalOfId'];
      if (originalId is! String) {
        throw ArgumentError(
            'Refunds and reversals require the original payment.');
      }
      final records = currentRecords;
      final original = records
          .where((item) =>
              item['id'] == originalId &&
              item['status'] == 'CONFIRMED' &&
              (item['classification'] ?? 'PAYMENT') == 'PAYMENT')
          .firstOrNull;
      if (original == null ||
          (classification == 'REFUND' &&
              (original['type'] != 'EXPENSE' || type != 'INCOME')) ||
          (classification == 'REVERSAL' && original['type'] != type)) {
        throw ArgumentError('The linked original payment is incompatible.');
      }
      if (transaction['accountId'] != null &&
          transaction['accountId'] != original['accountId']) {
        throw ArgumentError(
            'A linked adjustment must use its original account.');
      }
      if (original['accountId'] != null) {
        final localAccounts = await accounts();
        if (!localAccounts
            .any((account) => account['id'] == original['accountId'])) {
          throw ArgumentError(
              'The original account is unavailable in this local workspace.');
        }
        validatedTransaction['accountId'] = original['accountId'];
      }
      validatedTransaction['categoryId'] = original['categoryId'];
      validatedTransaction['categoryName'] =
          original['categoryName'] ?? 'Other';
      final alreadyAdjusted = records
          .where((item) =>
              item['id'] != id &&
              item['reversalOfId'] == originalId &&
              item['status'] == 'CONFIRMED')
          .fold<int>(0,
              (sum, item) => sum + (((item['amount'] as num) * 100).round()));
      final amountPaise = (amount * 100).round();
      final originalPaise = ((original['amount'] as num) * 100).round();
      final priorReversal = records.any((item) =>
          item['id'] != id &&
          item['reversalOfId'] == originalId &&
          item['classification'] == 'REVERSAL' &&
          item['status'] == 'CONFIRMED');
      if ((classification == 'REVERSAL' && priorReversal) ||
          (classification == 'REFUND' && priorReversal) ||
          alreadyAdjusted + amountPaise > originalPaise ||
          (classification == 'REVERSAL' &&
              alreadyAdjusted + amountPaise != originalPaise)) {
        throw ArgumentError('Adjustments cannot exceed the original payment.');
      }
    } else if (transaction['reversalOfId'] != null) {
      throw ArgumentError('Only refunds or reversals can link a payment.');
    }
    if (classification == 'PAYMENT') {
      final records = currentRecords;
      final adjustments = records.where((item) =>
          item['reversalOfId'] == id && item['status'] == 'CONFIRMED');
      final adjustmentTotal = adjustments.fold<double>(
        0,
        (sum, item) => sum + (item['amount'] as num).toDouble(),
      );
      if (adjustmentTotal > amount ||
          adjustments.any((item) =>
              (item['classification'] == 'REFUND' && type != 'EXPENSE') ||
              (item['classification'] == 'REVERSAL' && item['type'] != type) ||
              (item['accountId'] != null &&
                  item['accountId'] != transaction['accountId']) ||
              item['categoryId'] != transaction['categoryId'])) {
        throw ArgumentError(
          'The original payment conflicts with its confirmed adjustments.',
        );
      }
    }
    final referenceHash = transaction['sourceReferenceHash'];
    if (referenceHash is String && referenceHash.isNotEmpty) {
      final records = currentRecords;
      if (records.any((item) =>
          item['id'] != id &&
          item['sourceReferenceHash'] is String &&
          (item['sourceReferenceHash'] as String).trim().toLowerCase() ==
              referenceHash.trim().toLowerCase())) {
        throw StateError('This captured event was already recorded.');
      }
    }
    await _saveRecord('transaction', id, validatedTransaction);
  }

  Future<void> saveBudget(Map<String, Object?> budget) async {
    final id = budget['id'];
    final categoryId = budget['categoryId'];
    final month = budget['month'];
    final limit = budget['limit'];
    if (id is! String ||
        id.isEmpty ||
        !_categories.any((category) => category.id == categoryId) ||
        month is! String ||
        !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month) ||
        limit is! num ||
        !limit.isFinite ||
        limit <= 0 ||
        limit > 9999999999.99 ||
        (limit * 100 - (limit * 100).round()).abs() > 0.0000001) {
      throw ArgumentError('Local budget details are invalid.');
    }
    await _saveRecord('budget', id, budget);
  }

  Future<void> deleteTransaction(String id) async {
    final records = await transactions();
    if (records.any((record) => record['reversalOfId'] == id)) {
      throw StateError(
        'Resolve linked refunds or reversals before deleting this payment.',
      );
    }
    await _deleteRecord('transaction', id);
  }

  Future<void> deleteBudget(String id) => _deleteRecord('budget', id);

  Future<void> deleteFinancialAccount(String id) async {
    final records = await transactions();
    if (records.any((transaction) =>
        transaction['sourceAccountId'] == id ||
        transaction['destinationAccountId'] == id ||
        transaction['accountId'] == id)) {
      throw StateError('The account is still used by a transaction.');
    }
    await _deleteRecord('account', id);
  }

  Future<List<Map<String, Object?>>> _loadRecords(String kind) async {
    final encoded = await _channel.invokeListMethod<String>(
      'fetchLocalFinanceRecords',
      {'recordKind': kind},
    );
    return (encoded ?? const <String>[])
        .map((value) => jsonDecode(value))
        .whereType<Map<String, dynamic>>()
        .map((record) => Map<String, Object?>.from(record))
        .toList();
  }

  Future<void> _saveRecord(
    String kind,
    String id,
    Map<String, Object?> record,
  ) =>
      _channel.invokeMethod<void>('saveLocalFinanceRecord', {
        'recordKind': kind,
        'recordId': id,
        'payload': jsonEncode(record),
      });

  Future<void> _deleteRecord(String kind, String id) async {
    final deleted = await _channel.invokeMethod<bool>(
      'deleteLocalFinanceRecord',
      {'recordKind': kind, 'recordId': id},
    );
    if (deleted != true) throw StateError('The local record no longer exists.');
  }
}
