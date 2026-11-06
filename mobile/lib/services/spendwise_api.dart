import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../capture/transaction_candidate_validation.dart';
import '../models/dashboard_data.dart';
import 'api_client.dart';
import 'credential_vault.dart';

class PossibleDuplicateWarning {
  const PossibleDuplicateWarning({
    required this.candidateId,
    required this.merchant,
    required this.amount,
    required this.transactionId,
    required this.possibleDuplicateTransactionIds,
    required this.matchesTruncated,
  });

  final String candidateId;
  final String merchant;
  final double amount;
  final String transactionId;
  final List<String> possibleDuplicateTransactionIds;
  final bool matchesTruncated;
}

class MobileTransactionPage {
  const MobileTransactionPage({
    required this.transactions,
    required this.nextCursor,
  });

  final List<RecentTransaction> transactions;
  final String? nextCursor;
}

class MobileAppPreferences {
  const MobileAppPreferences({
    this.locationConsent = false,
    this.remindersEnabled = true,
    this.quietHoursStartMinute = 22 * 60,
    this.quietHoursEndMinute = 7 * 60,
    this.reminderIntervalMinutes = 24 * 60,
    this.themeMode = 'system',
  });

  final bool locationConsent;
  final bool remindersEnabled;
  final int quietHoursStartMinute;
  final int quietHoursEndMinute;
  final int reminderIntervalMinutes;
  final String themeMode;
}

class PendingQueueItem {
  const PendingQueueItem({
    required this.kind,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.removable,
  });

  final String kind;
  final String id;
  final String title;
  final String subtitle;
  final bool removable;
}

class SpendWiseApi {
  SpendWiseApi({ApiClient? client, CredentialVault? vault})
      : _client = client,
        _vault = vault ?? FlutterCredentialVault();

  static const _sessionKey = 'spendwise_mobile_session_v1';
  static const _queueKey = 'spendwise_mobile_work_queue_v2';
  static const _preferencesKey = 'spendwise_mobile_preferences_v1';
  static const _maxQueuedCandidates = 100;
  static const _maxQueuedWorkItems = 300;

  ApiClient? _client;
  ApiClient get _configuredClient => _client ??= ApiClient();
  final CredentialVault _vault;
  Map<String, Object?>? _session;
  Future<String?>? _refreshInProgress;
  Future<void> _queueTail = Future<void>.value();

  Future<bool> get hasSession async {
    final session = await _readSession();
    return session != null;
  }

  Future<String?> get authenticatedEmail async =>
      (await _readSession())?['email'] as String?;

  Future<void> register(String name, String email, String password) async {
    await _configuredClient.postJson('auth/mobile/register', {
      'name': name.trim(),
      'email': email.trim(),
      'password': password,
    });
  }

  Future<void> signIn(String email, String password) async {
    final normalizedEmail = email.trim().toLowerCase();
    final response =
        _asObject(await _configuredClient.postJson('auth/mobile/login', {
      'email': normalizedEmail,
      'password': password,
    }));
    await _saveSession(response, normalizedEmail);
  }

  Future<void> signOut() async {
    final session = await _readSession();
    try {
      if (session != null) {
        await _configuredClient.postJson('auth/mobile/logout', {
          'refreshToken': session['refreshToken'],
        });
      }
    } finally {
      _session = null;
      await _vault.delete(_sessionKey);
    }
  }

  Future<DashboardData> loadDashboard() async {
    final now = DateTime.now().toUtc();
    final month =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
    final dashboard = _asObject(await _authenticatedGet(
      'mobile/dashboard?month=$month',
    ));
    final analytics = _asObject(dashboard['analytics']);
    final recent = _asList(analytics['transactions']);
    final transactionsResponse = _asObject(
      await _authenticatedGet('mobile/transactions?limit=100'),
    );
    final accountsResponse = _asObject(
      await _authenticatedGet('mobile/financial-accounts'),
    );
    final transactionItems = _asList(transactionsResponse['transactions']);
    final reviewItems = _asList(dashboard['pendingReviews']);

    return DashboardData(
      monthlyIncome: _asDouble(analytics['income']),
      monthlyExpenses: _asDouble(analytics['expenses']),
      pendingReviews: _asInt(dashboard['pendingReviewCount']),
      budgets: _asList(analytics['budgets']).map(_budget).toList(),
      transactions: recent.map(_transaction).toList(),
      reviews: reviewItems.map(_review).toList(),
      trend: _asList(analytics['trend']).map(_trend).toList(),
      allTransactions: transactionItems.map(_transaction).toList(),
      categories:
          _asList(analytics['categories']).map(_categorySpending).toList(),
      accounts:
          _asList(accountsResponse['accounts']).map(_financialAccount).toList(),
      nextTransactionCursor: transactionsResponse['nextCursor'] as String?,
    );
  }

  Future<List<RecentTransaction>> loadTransactions({
    int limit = 100,
    String? cursor,
    String? type,
    String? classification,
    String? categoryId,
    String? search,
    DateTime? from,
    DateTime? to,
  }) async =>
      (await loadTransactionPage(
        limit: limit,
        cursor: cursor,
        type: type,
        classification: classification,
        categoryId: categoryId,
        search: search,
        from: from,
        to: to,
      ))
          .transactions;

  Future<MobileTransactionPage> loadTransactionPage({
    int limit = 100,
    String? cursor,
    String? type,
    String? classification,
    String? categoryId,
    String? search,
    DateTime? from,
    DateTime? to,
  }) async {
    final query = <String, String>{'limit': '$limit'};
    if (cursor != null) query['cursor'] = cursor;
    if (type != null) query['type'] = type;
    if (classification != null) query['classification'] = classification;
    if (categoryId != null) query['categoryId'] = categoryId;
    if (search != null && search.trim().isNotEmpty) {
      query['search'] = search.trim();
    }
    if (from != null) query['from'] = _dateOnly(from);
    if (to != null) query['to'] = _dateOnly(to);
    final encodedQuery = Uri(queryParameters: query).query;
    final response = _asObject(
      await _authenticatedGet('mobile/transactions?$encodedQuery'),
    );
    return MobileTransactionPage(
      transactions:
          _asList(response['transactions']).map(_transaction).toList(),
      nextCursor: response['nextCursor'] as String?,
    );
  }

  Future<RecentTransaction> createTransaction({
    required String merchant,
    required double amount,
    required bool isIncome,
    required DateTime date,
    String? categoryId,
    String? description,
    String classification = 'PAYMENT',
    String? sourceAccountId,
    String? destinationAccountId,
    String? transferPurpose,
    String? reversalOfId,
    String? accountId,
    String? transactionKind,
    String? currency,
    String? sourceReferenceHash,
  }) async {
    final response = _asObject(await _authenticatedPost(
      'mobile/transactions',
      {
        'merchant': merchant.trim(),
        'amount': amount,
        'type': isIncome ? 'INCOME' : 'EXPENSE',
        'classification': classification,
        'date': date.toUtc().toIso8601String(),
        if (categoryId != null) 'categoryId': categoryId,
        if (sourceAccountId != null) 'sourceAccountId': sourceAccountId,
        if (destinationAccountId != null)
          'destinationAccountId': destinationAccountId,
        if (transferPurpose != null) 'transferPurpose': transferPurpose,
        if (reversalOfId != null) 'reversalOfId': reversalOfId,
        if (accountId != null) 'accountId': accountId,
        if (transactionKind != null) 'transactionKind': transactionKind,
        if (currency != null) 'currency': currency,
        if (sourceReferenceHash != null)
          'sourceReferenceHash': sourceReferenceHash,
        if (description != null && description.trim().isNotEmpty)
          'description': description.trim(),
      },
    ));
    return _transaction(response['transaction']);
  }

  Future<FinancialAccount> createFinancialAccount({
    required String name,
    required String accountType,
    double? openingBalance,
    DateTime? openingBalanceDate,
  }) async {
    if ((openingBalance == null) != (openingBalanceDate == null)) {
      throw ArgumentError(
        'Opening balance and as-of date must be supplied together.',
      );
    }
    final response = _asObject(await _authenticatedPost(
      'mobile/financial-accounts',
      {
        'name': name.trim(),
        'accountType': accountType,
        if (openingBalance != null) 'openingBalance': openingBalance,
        if (openingBalanceDate != null)
          'openingBalanceDate': openingBalanceDate.toUtc().toIso8601String(),
      },
    ));
    return _financialAccount(response['account']);
  }

  Future<FinancialAccount> updateFinancialAccount({
    required String id,
    required String name,
    required String accountType,
    double? openingBalance,
    DateTime? openingBalanceDate,
    bool clearOpeningBalance = false,
  }) async {
    if (!clearOpeningBalance &&
        ((openingBalance == null) != (openingBalanceDate == null))) {
      throw ArgumentError(
          'Opening balance and as-of date must be updated together.');
    }
    final response = _asObject(await _authenticatedPatch(
      'mobile/financial-accounts/${Uri.encodeComponent(id)}',
      {
        'name': name.trim(),
        'accountType': accountType,
        if (clearOpeningBalance) ...{
          'openingBalance': null,
          'openingBalanceDate': null,
        } else if (openingBalance != null && openingBalanceDate != null) ...{
          'openingBalance': openingBalance,
          'openingBalanceDate': openingBalanceDate.toUtc().toIso8601String(),
        },
      },
    ));
    return _financialAccount(response['account']);
  }

  Future<void> deleteFinancialAccount(String id) async {
    await _authenticatedDelete(
      'mobile/financial-accounts/${Uri.encodeComponent(id)}',
    );
  }

  Future<RecentTransaction> updateTransaction({
    required String id,
    String? merchant,
    double? amount,
    bool? isIncome,
    DateTime? date,
    String? categoryId,
    bool clearCategory = false,
    String? description,
    String? classification,
    String? sourceAccountId,
    String? destinationAccountId,
    String? transferPurpose,
    String? reversalOfId,
    String? accountId,
    String? transactionKind,
    String? currency,
    bool clearAccountId = false,
    bool clearTransferDetails = false,
    bool clearReversalLink = false,
  }) async {
    final body = <String, Object?>{};
    if (merchant != null) body['merchant'] = merchant.trim();
    if (amount != null) body['amount'] = amount;
    if (isIncome != null) body['type'] = isIncome ? 'INCOME' : 'EXPENSE';
    if (classification != null) body['classification'] = classification;
    if (date != null) body['date'] = date.toUtc().toIso8601String();
    if (categoryId != null || clearCategory) {
      body['categoryId'] = categoryId;
    }
    if (description != null) body['description'] = description.trim();
    if (sourceAccountId != null) body['sourceAccountId'] = sourceAccountId;
    if (clearTransferDetails) {
      body['sourceAccountId'] = null;
      body['destinationAccountId'] = null;
      body['transferPurpose'] = null;
    }
    if (destinationAccountId != null) {
      body['destinationAccountId'] = destinationAccountId;
    }
    if (transferPurpose != null) body['transferPurpose'] = transferPurpose;
    if (reversalOfId != null) body['reversalOfId'] = reversalOfId;
    if (accountId != null) body['accountId'] = accountId;
    if (clearAccountId) body['accountId'] = null;
    if (transactionKind != null) body['transactionKind'] = transactionKind;
    if (currency != null) body['currency'] = currency;
    if (clearReversalLink) body['reversalOfId'] = null;
    if (body.isEmpty) throw ArgumentError('Provide a transaction change.');
    final response = _asObject(await _authenticatedPatch(
      'mobile/transactions/${Uri.encodeComponent(id)}',
      body,
    ));
    return _transaction(response['transaction']);
  }

  Future<void> deleteTransaction(String id) async {
    await _authenticatedDelete(
      'mobile/transactions/${Uri.encodeComponent(id)}',
    );
  }

  Future<List<MobileCategory>> loadCategories() async {
    final response = _asObject(await _authenticatedGet('mobile/categories'));
    return _asList(response['categories']).map(_category).toList();
  }

  Future<MobileCategory> createCategory({
    required String name,
    String color = '#57D6A0',
  }) async {
    final response = _asObject(await _authenticatedPost(
      'mobile/categories',
      {'name': name.trim(), 'color': color},
    ));
    return _category(response['category']);
  }

  Future<MobileCategory> updateCategory({
    required String id,
    String? name,
    String? color,
  }) async {
    final body = <String, Object?>{};
    if (name != null) body['name'] = name.trim();
    if (color != null) body['color'] = color;
    if (body.isEmpty) throw ArgumentError('Provide a category change.');
    final response = _asObject(await _authenticatedPatch(
      'mobile/categories/${Uri.encodeComponent(id)}',
      body,
    ));
    return _category(response['category']);
  }

  Future<void> deleteCategory(String id) async {
    await _authenticatedDelete(
      'mobile/categories/${Uri.encodeComponent(id)}',
    );
  }

  Future<List<BudgetProgress>> loadBudgets({DateTime? month}) async {
    final requestedMonth = _monthOnly(month ?? DateTime.now().toUtc());
    final response = _asObject(
      await _authenticatedGet(
        'mobile/budgets?month=${Uri.encodeQueryComponent(requestedMonth)}',
      ),
    );
    return _asList(response['budgets']).map(_budget).toList();
  }

  Future<void> saveBudget({
    String? id,
    required String categoryId,
    required DateTime month,
    required double limit,
  }) async {
    final body = <String, Object?>{
      'categoryId': categoryId,
      'month': _monthOnly(month),
      'limit': limit,
    };
    if (id == null) {
      await _authenticatedPost('mobile/budgets', body);
    } else {
      await _authenticatedPatch(
        'mobile/budgets/${Uri.encodeComponent(id)}',
        body,
      );
    }
  }

  Future<void> deleteBudget(String id) async {
    await _authenticatedDelete(
      'mobile/budgets/${Uri.encodeComponent(id)}',
    );
  }

  Future<void> reviewTransaction(
    String transactionId,
    String action, {
    String? merchant,
    double? amount,
    bool? isIncome,
    String? classification,
    String? reversalOfId,
    String? reason,
  }) async {
    await enqueueReviewAction(
      transactionId,
      action,
      merchant: merchant,
      amount: amount,
      isIncome: isIncome,
      classification: classification,
      reversalOfId: reversalOfId,
      reason: reason,
    );
    await syncQueuedReviewActions();
    if (action != 'review_later') {
      await dismissDuplicateWarning(transactionId);
    }
  }

  Future<void> enqueueCandidate(Map<String, Object?> candidate) async {
    const allowed = {
      'candidateId',
      'sourceKind',
      'sourceEventId',
      'merchant',
      'amount',
      'currency',
      'type',
      'classification',
      'sourceTransactionAt',
      'detectedAt',
      'locationConsent',
      'latitude',
      'longitude',
      'confidence',
      'confidenceReason',
      'referenceId',
      'alertKind',
      'suggestedCategory',
    };
    if (candidate.keys.any((key) => !allowed.contains(key))) {
      throw ArgumentError('Only structured transaction fields may be queued.');
    }
    _validateCandidate(candidate);
    final session = await _readSession();
    if (session == null) {
      throw StateError('Sign in before queueing transactions.');
    }
    await _serializeQueue(() async {
      final queue = await _readQueue();
      if (queue.any((entry) =>
          entry['ownerEmail'] == session['email'] &&
          entry['kind'] == 'candidate' &&
          _asObject(entry['candidate'])['candidateId'] ==
              candidate['candidateId'])) {
        throw StateError('This candidate is already waiting to sync.');
      }
      if (queue.where((entry) => entry['kind'] == 'candidate').length >=
              _maxQueuedCandidates ||
          queue.length >= _maxQueuedWorkItems) {
        throw StateError('The offline queue is full. Sync before adding more.');
      }
      queue.add({
        'kind': 'candidate',
        'ownerEmail': session['email'],
        'candidate': Map<String, Object?>.from(candidate),
      });
      await _writeQueue(queue);
    });
  }

  Future<void> enqueueReviewAction(
    String transactionId,
    String action, {
    String? merchant,
    double? amount,
    bool? isIncome,
    String? classification,
    String? reversalOfId,
    String? reason,
  }) async {
    const actions = {'confirm', 'correct', 'review_later', 'reject'};
    if (!actions.contains(action) ||
        !RegExp(r'^c[a-z0-9]{20,30}$').hasMatch(transactionId)) {
      throw ArgumentError('The review action is invalid.');
    }
    final request = <String, Object?>{
      'action': action,
      'idempotencyKey': _newIdempotencyKey(),
    };
    if (action == 'correct') {
      if (merchant == null ||
          merchant.trim().isEmpty ||
          merchant.trim().length > 120 ||
          amount == null ||
          !amount.isFinite ||
          amount <= 0 ||
          amount > 9999999999.99 ||
          (amount * 100 - (amount * 100).round()).abs() > 0.0000001 ||
          isIncome == null) {
        throw ArgumentError('Correction details are invalid.');
      }
      request.addAll({
        'merchant': merchant.trim(),
        'amount': amount,
        'currency': 'INR',
        'type': isIncome ? 'INCOME' : 'EXPENSE',
      });
      if (classification != null) {
        if (!{'PAYMENT', 'REFUND', 'REVERSAL'}.contains(classification)) {
          throw ArgumentError('Correction classification is invalid.');
        }
        request['classification'] = classification;
      }
      if (reversalOfId != null) {
        if (!RegExp(r'^c[a-z0-9]{20,30}$').hasMatch(reversalOfId)) {
          throw ArgumentError('Original transaction is invalid.');
        }
        request['reversalOfId'] = reversalOfId;
      }
      if ((classification == 'REFUND' || classification == 'REVERSAL') &&
          reversalOfId == null) {
        throw ArgumentError('An original payment is required.');
      }
    }
    if (action == 'reject' && reason != null) {
      if (reason.trim().isEmpty || reason.trim().length > 240) {
        throw ArgumentError('The rejection reason is invalid.');
      }
      request['reason'] = reason.trim();
    } else if (reason != null) {
      throw ArgumentError('A rejection reason is only valid for rejection.');
    }
    final session = await _readSession();
    if (session == null) {
      throw StateError('Sign in before queueing review actions.');
    }
    await _serializeQueue(() async {
      final queue = await _readQueue();
      if (queue.any((entry) =>
          entry['ownerEmail'] == session['email'] &&
          entry['kind'] == 'review_action' &&
          entry['transactionId'] == transactionId)) {
        throw StateError('A review action for this item is already queued.');
      }
      if (queue.length >= _maxQueuedWorkItems) {
        throw StateError('The offline queue is full. Sync before adding more.');
      }
      queue.add({
        'kind': 'review_action',
        'ownerEmail': session['email'],
        'transactionId': transactionId,
        'request': request,
      });
      await _writeQueue(queue);
    });
  }

  Future<int> get queuedWorkCount async {
    final session = await _readSession();
    if (session == null) return 0;
    final queue = await _readQueue();
    return queue
        .where((entry) => entry['ownerEmail'] == session['email'])
        .length;
  }

  Future<MobileAppPreferences> loadPreferences() async {
    final encoded = await _vault.read(_preferencesKey);
    if (encoded == null) return const MobileAppPreferences();
    final values = _asObject(jsonDecode(encoded));
    final locationConsent = values['locationConsent'];
    final remindersEnabled = values['remindersEnabled'];
    final quietHoursStartMinute = values['quietHoursStartMinute'];
    final quietHoursEndMinute = values['quietHoursEndMinute'];
    final reminderIntervalMinutes =
        values['reminderIntervalMinutes'] ?? 24 * 60;
    final themeMode = values['themeMode'] ?? 'system';
    if (values.keys.toSet().difference({
          'locationConsent',
          'remindersEnabled',
          'quietHoursStartMinute',
          'quietHoursEndMinute',
          'reminderIntervalMinutes',
          'themeMode',
        }).isNotEmpty ||
        locationConsent is! bool ||
        remindersEnabled is! bool ||
        quietHoursStartMinute is! int ||
        quietHoursStartMinute < 0 ||
        quietHoursStartMinute >= 24 * 60 ||
        quietHoursEndMinute is! int ||
        quietHoursEndMinute < 0 ||
        quietHoursEndMinute >= 24 * 60 ||
        reminderIntervalMinutes is! int ||
        !{24 * 60, 3 * 24 * 60, 7 * 24 * 60}
            .contains(reminderIntervalMinutes) ||
        themeMode is! String ||
        !{'system', 'light', 'dark'}.contains(themeMode)) {
      throw const FormatException('Saved app preferences are invalid.');
    }
    return MobileAppPreferences(
      locationConsent: locationConsent,
      remindersEnabled: remindersEnabled,
      quietHoursStartMinute: quietHoursStartMinute,
      quietHoursEndMinute: quietHoursEndMinute,
      reminderIntervalMinutes: reminderIntervalMinutes,
      themeMode: themeMode,
    );
  }

  Future<void> savePreferences(MobileAppPreferences preferences) async {
    if (preferences.quietHoursStartMinute < 0 ||
        preferences.quietHoursStartMinute >= 24 * 60 ||
        preferences.quietHoursEndMinute < 0 ||
        preferences.quietHoursEndMinute >= 24 * 60) {
      throw ArgumentError('Quiet hours are invalid.');
    }
    if (!{24 * 60, 3 * 24 * 60, 7 * 24 * 60}
        .contains(preferences.reminderIntervalMinutes)) {
      throw ArgumentError('Reminder interval is invalid.');
    }
    if (!{'system', 'light', 'dark'}.contains(preferences.themeMode)) {
      throw ArgumentError('Theme mode is invalid.');
    }
    await _vault.write(
      _preferencesKey,
      jsonEncode({
        'locationConsent': preferences.locationConsent,
        'remindersEnabled': preferences.remindersEnabled,
        'quietHoursStartMinute': preferences.quietHoursStartMinute,
        'quietHoursEndMinute': preferences.quietHoursEndMinute,
        'reminderIntervalMinutes': preferences.reminderIntervalMinutes,
        'themeMode': preferences.themeMode,
      }),
    );
  }

  Future<List<PendingQueueItem>> get pendingQueueItems async {
    final session = await _readSession();
    if (session == null) return [];
    final queue = await _readQueue();
    return queue
        .where((entry) => entry['ownerEmail'] == session['email'])
        .map((entry) {
      switch (entry['kind']) {
        case 'candidate':
          final candidate = _asObject(entry['candidate']);
          return PendingQueueItem(
            kind: 'candidate',
            id: candidate['candidateId'] as String,
            title: candidate['merchant'] as String,
            subtitle:
                'INR ${(candidate['amount'] as num).toStringAsFixed(2)} · Candidate awaiting sync',
            removable: true,
          );
        case 'review_action':
          final action = _asObject(entry['request'])['action'] as String;
          return PendingQueueItem(
            kind: 'review_action',
            id: entry['transactionId'] as String,
            title: 'Review action: ${action.replaceAll('_', ' ')}',
            subtitle: 'Transaction ${entry['transactionId']} · Waiting to sync',
            removable: true,
          );
        case 'possible_duplicate':
          return PendingQueueItem(
            kind: 'possible_duplicate',
            id: entry['transactionId'] as String,
            title: 'Possible duplicate: ${entry['merchant']}',
            subtitle:
                'INR ${(entry['amount'] as num).toStringAsFixed(2)} · Review before confirming',
            removable: true,
          );
        default:
          throw const FormatException('The local queue contains unknown work.');
      }
    }).toList(growable: false);
  }

  Future<void> removeQueuedWork(String kind, String id) async {
    if (!{'candidate', 'review_action', 'possible_duplicate'}.contains(kind)) {
      throw ArgumentError('The queue item type is invalid.');
    }
    final session = await _readSession();
    if (session == null) throw StateError('Sign in before managing the queue.');
    await _serializeQueue(() async {
      final queue = await _readQueue();
      queue.removeWhere((entry) {
        if (entry['ownerEmail'] != session['email'] || entry['kind'] != kind) {
          return false;
        }
        if (kind == 'candidate') {
          return _asObject(entry['candidate'])['candidateId'] == id;
        }
        return entry['transactionId'] == id;
      });
      await _writeQueue(queue);
    });
  }

  Future<Set<String>> get queuedReviewActionIds async {
    final session = await _readSession();
    if (session == null) return {};
    final queue = await _readQueue();
    return queue
        .where((entry) =>
            entry['ownerEmail'] == session['email'] &&
            entry['kind'] == 'review_action')
        .map((entry) => entry['transactionId'] as String)
        .toSet();
  }

  Future<List<PossibleDuplicateWarning>> get queuedDuplicateWarnings async {
    final session = await _readSession();
    if (session == null) return [];
    final queue = await _readQueue();
    return queue
        .where((entry) =>
            entry['ownerEmail'] == session['email'] &&
            entry['kind'] == 'possible_duplicate')
        .map((entry) => PossibleDuplicateWarning(
              candidateId: entry['candidateId'] as String,
              merchant: entry['merchant'] as String,
              amount: (entry['amount'] as num).toDouble(),
              transactionId: entry['transactionId'] as String,
              possibleDuplicateTransactionIds:
                  (entry['possibleDuplicateTransactionIds'] as List<Object?>)
                      .whereType<String>()
                      .toList(growable: false),
              matchesTruncated: entry['matchesTruncated'] == true,
            ))
        .toList(growable: false);
  }

  Future<void> dismissDuplicateWarning(String transactionId) async {
    final session = await _readSession();
    if (session == null) return;
    await _serializeQueue(() async {
      final queue = await _readQueue();
      queue.removeWhere((entry) =>
          entry['ownerEmail'] == session['email'] &&
          entry['kind'] == 'possible_duplicate' &&
          entry['transactionId'] == transactionId);
      await _writeQueue(queue);
    });
  }

  Future<List<PossibleDuplicateWarning>> syncQueuedCandidates({
    Future<void> Function(
      String candidateId,
      String transactionId,
      String reviewStatus,
    )? onAcknowledged,
  }) async {
    final session = await _readSession();
    if (session == null) {
      throw StateError('Sign in before syncing transactions.');
    }
    final warnings = <PossibleDuplicateWarning>[];
    while (true) {
      final queue = (await _readQueue())
          .where((entry) =>
              entry['ownerEmail'] == session['email'] &&
              entry['kind'] == 'candidate')
          .toList();
      if (queue.isEmpty) return warnings;
      final batch = queue.take(25).toList();
      final response = _asObject(await _authenticatedPost('autopilot/sync', {
        'candidates':
            batch.map((entry) => entry['candidate']).toList(growable: false),
      }));
      final results = _asList(response['results']).map(_asObject).toList();
      final acknowledged = results
          .map((result) => result['candidateId'])
          .whereType<String>()
          .toSet();
      final batchIds = batch
          .map((entry) => _asObject(entry['candidate'])['candidateId'])
          .whereType<String>()
          .toSet();
      acknowledged.retainAll(batchIds);
      if (onAcknowledged != null) {
        for (final result in results) {
          final candidateId = result['candidateId'];
          final transactionId = result['transactionId'];
          final reviewStatus = result['reviewStatus'];
          if (candidateId is String &&
              transactionId is String &&
              reviewStatus is String &&
              {
                'NEEDS_REVIEW',
                'CONFIRMED',
                'REJECTED',
              }.contains(reviewStatus) &&
              acknowledged.contains(candidateId)) {
            await onAcknowledged(candidateId, transactionId, reviewStatus);
          }
        }
      }
      final batchWarnings = <PossibleDuplicateWarning>[];
      for (final result in results) {
        if (result['possibleDuplicate'] != true ||
            result['transactionId'] is! String) {
          continue;
        }
        Map<String, Object?>? candidate;
        for (final entry in batch) {
          final item = _asObject(entry['candidate']);
          if (item['candidateId'] == result['candidateId']) {
            candidate = item;
            break;
          }
        }
        if (candidate == null) continue;
        final warning = PossibleDuplicateWarning(
          candidateId: candidate['candidateId'] as String,
          merchant: candidate['merchant'] as String,
          amount: (candidate['amount'] as num).toDouble(),
          transactionId: result['transactionId'] as String,
          possibleDuplicateTransactionIds: _asList(
            result['possibleDuplicateTransactionIds'] ?? const [],
          ).whereType<String>().toList(growable: false),
          matchesTruncated: result['possibleDuplicateMatchesTruncated'] == true,
        );
        warnings.add(warning);
        batchWarnings.add(warning);
      }
      if (acknowledged.isEmpty) {
        throw const FormatException(
            'The sync response did not acknowledge candidates.');
      }
      await _serializeQueue(() async {
        final current = await _readQueue();
        current.removeWhere((entry) {
          return entry['ownerEmail'] == session['email'] &&
              entry['kind'] == 'candidate' &&
              acknowledged.contains(
                _asObject(entry['candidate'])['candidateId'],
              );
        });
        for (final warning in batchWarnings) {
          current.removeWhere((entry) =>
              entry['ownerEmail'] == session['email'] &&
              entry['kind'] == 'possible_duplicate' &&
              entry['transactionId'] == warning.transactionId);
          current.add({
            'kind': 'possible_duplicate',
            'ownerEmail': session['email'],
            'candidateId': warning.candidateId,
            'merchant': warning.merchant,
            'amount': warning.amount,
            'transactionId': warning.transactionId,
            'possibleDuplicateTransactionIds':
                warning.possibleDuplicateTransactionIds,
            'matchesTruncated': warning.matchesTruncated,
          });
        }
        await _writeQueue(current);
      });
      if (acknowledged.length != batchIds.length) {
        throw const FormatException(
          'The sync response acknowledged only part of the batch; remaining items are queued.',
        );
      }
    }
  }

  Future<void> syncQueuedReviewActions({
    Future<void> Function(
      String transactionId,
      String action,
      String? reviewStatus,
    )? onAcknowledged,
  }) async {
    final session = await _readSession();
    if (session == null) {
      throw StateError('Sign in before syncing review actions.');
    }
    while (true) {
      final queue = await _readQueue();
      Map<String, Object?>? action;
      for (final entry in queue) {
        if (entry['ownerEmail'] == session['email'] &&
            entry['kind'] == 'review_action') {
          action = entry;
          break;
        }
      }
      final queuedAction = action;
      if (queuedAction == null) return;
      final transactionId = queuedAction['transactionId'];
      if (transactionId is! String ||
          !RegExp(r'^c[a-z0-9]{20,30}$').hasMatch(transactionId)) {
        throw const FormatException('The local review action is invalid.');
      }
      final request = _asObject(queuedAction['request']);
      final requestAction = request['action'];
      if (requestAction is! String ||
          !{'confirm', 'correct', 'review_later', 'reject'}
              .contains(requestAction)) {
        throw const FormatException('The local review action is invalid.');
      }
      if (request['idempotencyKey'] is! String) {
        request['idempotencyKey'] = _newIdempotencyKey();
        await _serializeQueue(() async {
          final current = await _readQueue();
          final index = current.indexWhere((entry) =>
              entry['ownerEmail'] == session['email'] &&
              entry['kind'] == 'review_action' &&
              entry['transactionId'] == transactionId);
          if (index >= 0) {
            current[index]['request'] = request;
            await _writeQueue(current);
          }
        });
      }
      final response = _asObject(await _authenticatedPost(
        'transactions/${Uri.encodeComponent(transactionId)}/smart-confirm',
        request,
      ));
      final transaction = response['transaction'];
      final status = response['reviewStatus'] ??
          (transaction is Map ? transaction['reviewStatus'] : null);
      final expectedStatus = switch (requestAction) {
        'confirm' => 'CONFIRMED',
        'reject' => 'REJECTED',
        _ => null,
      };
      if (expectedStatus != null && status != expectedStatus) {
        throw const FormatException(
          'The server did not resolve the requested transaction action.',
        );
      }
      if (onAcknowledged != null) {
        await onAcknowledged(
          transactionId,
          requestAction,
          status is String ? status : null,
        );
      }
      await _serializeQueue(() async {
        final current = await _readQueue();
        current.removeWhere((entry) =>
            entry['ownerEmail'] == session['email'] &&
            ((entry['kind'] == 'review_action' &&
                    entry['transactionId'] == transactionId) ||
                (requestAction != 'review_later' &&
                    entry['kind'] == 'possible_duplicate' &&
                    entry['transactionId'] == transactionId)));
        await _writeQueue(current);
      });
    }
  }

  Future<int> _queueCount(String kind) async {
    final session = await _readSession();
    if (session == null) return 0;
    final queue = await _readQueue();
    return queue
        .where((entry) =>
            entry['ownerEmail'] == session['email'] && entry['kind'] == kind)
        .length;
  }

  Future<int> get queuedCandidateCount => _queueCount('candidate');
  Future<int> get queuedReviewActionCount => _queueCount('review_action');
  Future<int> get queuedDuplicateWarningCount async =>
      (await queuedDuplicateWarnings).length;

  Future<List<Map<String, Object?>>> _readQueue() async {
    final encoded = await _vault.read(_queueKey);
    if (encoded == null) {
      final legacyEncoded =
          await _vault.read('spendwise_mobile_candidate_queue_v1');
      if (legacyEncoded == null) return [];
      final legacyEntries = _decodeQueue(legacyEncoded)
          .map((entry) => {
                ...entry,
                'kind': entry['kind'] ?? 'candidate',
              })
          .toList();
      _validateQueue(legacyEntries);
      if (legacyEntries.length > _maxQueuedCandidates) {
        throw const FormatException(
            'The local sync queue exceeds its safe limit.');
      }
      await _writeQueue(legacyEntries);
      await _vault.delete('spendwise_mobile_candidate_queue_v1');
      return legacyEntries;
    }
    final entries = _decodeQueue(encoded);
    _validateQueue(entries);
    if (entries.length > _maxQueuedWorkItems) {
      throw const FormatException(
          'The local sync queue exceeds its safe limit.');
    }
    return entries;
  }

  void _validateQueue(List<Map<String, Object?>> entries) {
    const candidateKeys = {
      'candidateId',
      'sourceKind',
      'sourceEventId',
      'merchant',
      'amount',
      'currency',
      'type',
      'sourceTransactionAt',
      'detectedAt',
      'locationConsent',
      'latitude',
      'longitude',
      'confidence',
      'confidenceReason',
      'referenceId',
      'alertKind',
      'suggestedCategory',
    };
    for (final entry in entries) {
      if (entry['ownerEmail'] is! String) {
        throw const FormatException(
            'The local queue contains an invalid owner.');
      }
      if (entry['kind'] == 'candidate') {
        if (entry.keys.toSet().difference({
          'kind',
          'ownerEmail',
          'candidate',
        }).isNotEmpty) {
          throw const FormatException(
              'The local queue contains unsupported candidate fields.');
        }
        final candidate = _asObject(entry['candidate']);
        if (candidate.keys.any((key) => !candidateKeys.contains(key))) {
          throw const FormatException(
              'The local queue contains unsupported candidate fields.');
        }
        _validateCandidate(candidate);
      } else if (entry['kind'] == 'review_action') {
        if (entry.keys.toSet().difference({
          'kind',
          'ownerEmail',
          'transactionId',
          'request',
        }).isNotEmpty) {
          throw const FormatException(
              'The local queue contains unsupported action fields.');
        }
        final transactionId = entry['transactionId'];
        final request = _asObject(entry['request']);
        final action = request['action'];
        if (transactionId is! String ||
            !RegExp(r'^c[a-z0-9]{20,30}$').hasMatch(transactionId) ||
            !{'confirm', 'correct', 'review_later', 'reject'}
                .contains(action)) {
          throw const FormatException(
              'The local queue contains an invalid review action.');
        }
        final idempotencyKey = request['idempotencyKey'];
        if (idempotencyKey != null &&
            (idempotencyKey is! String ||
                !RegExp(r'^[A-Za-z0-9._:-]{8,128}$')
                    .hasMatch(idempotencyKey))) {
          throw const FormatException(
              'The local review action has an invalid idempotency key.');
        }
        if (action == 'correct' &&
            (request.keys.toSet().difference({
                  'action',
                  'idempotencyKey',
                  'merchant',
                  'amount',
                  'currency',
                  'type',
                }).isNotEmpty ||
                request['merchant'] is! String ||
                (request['merchant'] as String).trim().isEmpty ||
                (request['merchant'] as String).length > 120 ||
                request['amount'] is! num ||
                !(request['amount'] as num).isFinite ||
                (request['amount'] as num) <= 0 ||
                (request['amount'] as num) > 9999999999.99 ||
                (((request['amount'] as num) * 100 -
                            ((request['amount'] as num) * 100).round())
                        .abs() >
                    0.0000001) ||
                request['currency'] != 'INR' ||
                !{'INCOME', 'EXPENSE'}.contains(request['type']))) {
          throw const FormatException(
              'The local queue contains an invalid correction.');
        }
        if (action == 'reject' &&
            (request.keys.toSet().difference({
                  'action',
                  'idempotencyKey',
                  'reason',
                }).isNotEmpty ||
                (request['reason'] != null &&
                    (request['reason'] is! String ||
                        (request['reason'] as String).trim().isEmpty ||
                        (request['reason'] as String).length > 240)))) {
          throw const FormatException('The local rejection reason is invalid.');
        }
        if (action != 'correct' &&
            action != 'reject' &&
            request.keys
                .toSet()
                .difference({'action', 'idempotencyKey'}).isNotEmpty) {
          throw const FormatException(
              'The local queue contains unsupported action fields.');
        }
      } else if (entry['kind'] == 'possible_duplicate') {
        final transactionId = entry['transactionId'];
        final candidateId = entry['candidateId'];
        final merchant = entry['merchant'];
        final amount = entry['amount'];
        final matches = entry['possibleDuplicateTransactionIds'];
        if (entry.keys.toSet().difference({
              'kind',
              'ownerEmail',
              'candidateId',
              'merchant',
              'amount',
              'transactionId',
              'possibleDuplicateTransactionIds',
              'matchesTruncated',
            }).isNotEmpty ||
            transactionId is! String ||
            !RegExp(r'^c[a-z0-9]{20,30}$').hasMatch(transactionId) ||
            candidateId is! String ||
            candidateId.isEmpty ||
            candidateId.length > 100 ||
            merchant is! String ||
            merchant.trim().isEmpty ||
            merchant.length > 120 ||
            amount is! num ||
            !amount.isFinite ||
            amount <= 0 ||
            amount > 9999999999.99 ||
            (amount * 100 - (amount * 100).round()).abs() > 0.0000001 ||
            matches is! List ||
            matches.length > 10 ||
            entry['matchesTruncated'] is! bool ||
            matches.any((match) =>
                match is! String ||
                !RegExp(r'^c[a-z0-9]{20,30}$').hasMatch(match))) {
          throw const FormatException('The local duplicate notice is invalid.');
        }
      } else {
        throw const FormatException(
            'The local queue contains an unknown work item.');
      }
    }
  }

  Future<void> _writeQueue(List<Map<String, Object?>> queue) =>
      _vault.write(_queueKey, jsonEncode(queue));

  String _newIdempotencyKey() {
    final random = Random.secure();
    return List<int>.generate(32, (_) => random.nextInt(256))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  Future<void> _serializeQueue(Future<void> Function() operation) {
    final result = _queueTail.then((_) => operation());
    _queueTail = result.catchError((Object _) {});
    return result;
  }

  Future<Object?> _authenticatedGet(String path) async {
    final token = await _accessToken();
    try {
      return await _configuredClient.getJson(path, bearerToken: token);
    } on ApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      final refreshed = await _refresh();
      if (refreshed == null) rethrow;
      return _configuredClient.getJson(path, bearerToken: refreshed);
    }
  }

  Future<Object?> _authenticatedPost(
    String path,
    Map<String, Object?> body,
  ) async {
    final token = await _accessToken();
    try {
      return await _configuredClient.postJson(path, body, bearerToken: token);
    } on ApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      final refreshed = await _refresh();
      if (refreshed == null) rethrow;
      return _configuredClient.postJson(path, body, bearerToken: refreshed);
    }
  }

  Future<Object?> _authenticatedPatch(
    String path,
    Map<String, Object?> body,
  ) async {
    final token = await _accessToken();
    try {
      return await _configuredClient.patchJson(path, body, bearerToken: token);
    } on ApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      final refreshed = await _refresh();
      if (refreshed == null) rethrow;
      return _configuredClient.patchJson(path, body, bearerToken: refreshed);
    }
  }

  Future<void> _authenticatedDelete(String path) async {
    final token = await _accessToken();
    try {
      await _configuredClient.deleteJson(path, bearerToken: token);
    } on ApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      final refreshed = await _refresh();
      if (refreshed == null) rethrow;
      await _configuredClient.deleteJson(path, bearerToken: refreshed);
    }
  }

  Future<String> _accessToken() async {
    final session = await _readSession();
    if (session == null) throw StateError('Sign in to continue.');
    final expiry = DateTime.tryParse(session['expiresAt'] as String? ?? '');
    if (expiry == null ||
        expiry.isBefore(DateTime.now().add(const Duration(seconds: 30)))) {
      final refreshed = await _refresh();
      if (refreshed == null) {
        throw StateError('Your session has expired. Sign in again.');
      }
      return refreshed;
    }
    return session['accessToken'] as String;
  }

  Future<String?> _refresh() {
    final running = _refreshInProgress;
    if (running != null) return running;
    final future = _performRefresh();
    _refreshInProgress = future;
    return future.whenComplete(() {
      _refreshInProgress = null;
    });
  }

  Future<String?> _performRefresh() async {
    final session = await _readSession();
    if (session == null) return null;
    try {
      final response =
          _asObject(await _configuredClient.postJson('auth/mobile/refresh', {
        'refreshToken': session['refreshToken'],
      }));
      await _saveSession(response, session['email'] as String);
      return _session!['accessToken'] as String;
    } on ApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      _session = null;
      await _vault.delete(_sessionKey);
      return null;
    }
  }

  Future<void> _saveSession(Map<String, Object?> response, String email) async {
    final accessToken = response['accessToken'];
    final refreshToken = response['refreshToken'];
    final expiresIn = response['expiresIn'];
    if (accessToken is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(accessToken) ||
        refreshToken is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(refreshToken) ||
        expiresIn is! num ||
        !expiresIn.isFinite ||
        expiresIn <= 0) {
      throw const FormatException('The authentication response is incomplete.');
    }
    final nextSession = <String, Object?>{
      'email': email,
      'accessToken': accessToken,
      'refreshToken': refreshToken,
      'expiresAt': DateTime.now()
          .add(Duration(seconds: expiresIn.toInt()))
          .toIso8601String(),
    };
    await _vault.write(_sessionKey, jsonEncode(nextSession));
    _session = nextSession;
  }

  Future<Map<String, Object?>?> _readSession() async {
    if (_session != null) return _session;
    final encoded = await _vault.read(_sessionKey);
    if (encoded == null) return null;
    try {
      final session = _asObject(jsonDecode(encoded));
      if (session['email'] is! String ||
          session['accessToken'] is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{43}$')
              .hasMatch(session['accessToken'] as String) ||
          session['refreshToken'] is! String ||
          !RegExp(r'^[A-Za-z0-9_-]{43}$')
              .hasMatch(session['refreshToken'] as String) ||
          session['expiresAt'] is! String ||
          DateTime.tryParse(session['expiresAt'] as String) == null) {
        await _vault.delete(_sessionKey);
        return null;
      }
      _session = session;
      return _session;
    } on FormatException {
      await _vault.delete(_sessionKey);
      return null;
    }
  }

  static List<Map<String, Object?>> _decodeQueue(String encoded) {
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! List) throw const FormatException();
      return decoded.map(_asObject).toList();
    } on FormatException {
      throw const FormatException('The local sync queue is unreadable.');
    }
  }

  static void _validateCandidate(Map<String, Object?> candidate) {
    final id = candidate['candidateId'];
    final merchant = candidate['merchant'];
    final amount = candidate['amount'];
    final sourceKind = candidate['sourceKind'];
    final type = candidate['type'];
    final classification = candidate['classification'] ??
        (candidate['alertKind'] == 'REFUND'
            ? 'REFUND'
            : candidate['alertKind'] == 'REVERSAL'
                ? 'REVERSAL'
                : 'PAYMENT');
    final currency = candidate['currency'];
    final detectedAt = candidate['detectedAt'];
    final consent = candidate['locationConsent'];
    final sourceEventId = candidate['sourceEventId'];
    final latitude = candidate['latitude'];
    final longitude = candidate['longitude'];
    final confidence = candidate['confidence'];
    final confidenceReason = candidate['confidenceReason'];
    final referenceId = candidate['referenceId'];
    final alertKind = candidate['alertKind'];
    final suggestedCategory = candidate['suggestedCategory'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 100 ||
        !RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(id) ||
        merchant is! String ||
        merchant.trim().isEmpty ||
        merchant.length > 120 ||
        !isValidInrAmount(amount) ||
        !(const <String>{
          'SMS',
          'NOTIFICATION',
          'STATEMENT_IMPORT',
          'MANUAL',
        }).contains(sourceKind) ||
        !(const <String>{'INCOME', 'EXPENSE'}).contains(type) ||
        !(const <String>{'PAYMENT', 'REFUND', 'REVERSAL'})
            .contains(classification) ||
        currency != 'INR' ||
        !isValidOffsetTimestamp(detectedAt) ||
        (candidate.containsKey('sourceTransactionAt') &&
            !isValidOffsetTimestamp(candidate['sourceTransactionAt'])) ||
        consent is! bool ||
        (confidence != null &&
            !(const <String>{'HIGH', 'MEDIUM'}).contains(confidence)) ||
        (confidenceReason != null &&
            (confidenceReason is! String ||
                !{
                  'complete_parse_unique_reference',
                  'possible_duplicate_requires_review',
                  'plausible_transaction_incomplete',
                  'missing_transaction_reference',
                  'missing_transaction_timestamp',
                  'missing_transaction_reference_and_timestamp',
                  'automatic_confirmation_disabled',
                  'refund_or_reversal_requires_accounting_review',
                }.contains(confidenceReason))) ||
        (referenceId != null &&
            (referenceId is! String ||
                referenceId.length > 32 ||
                !RegExp(r'^[A-Za-z0-9-]+$').hasMatch(referenceId))) ||
        (alertKind != null &&
            !(const <String>{'TRANSACTION', 'REFUND', 'REVERSAL'})
                .contains(alertKind)) ||
        (suggestedCategory != null &&
            !(const <String>{
              'Food & Dining',
              'Transport',
              'Shopping',
              'Bills & Utilities',
              'Entertainment',
              'Health',
              'Income',
              'Other',
            }).contains(suggestedCategory)) ||
        (candidate.containsKey('sourceEventId') &&
            (sourceEventId is! String ||
                sourceEventId.isEmpty ||
                sourceEventId.length > 120 ||
                !RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(sourceEventId)))) {
      throw ArgumentError('The transaction candidate is invalid.');
    }
    if (confidence == 'HIGH' &&
        (classification != 'PAYMENT' ||
            sourceKind != 'SMS' && sourceKind != 'NOTIFICATION' ||
            referenceId is! String ||
            referenceId.isEmpty ||
            !isValidOffsetTimestamp(candidate['sourceTransactionAt']) ||
            sourceEventId is! String)) {
      throw ArgumentError('High-confidence evidence is incomplete.');
    }

    final hasLatitude = latitude is num;
    final hasLongitude = longitude is num;
    final latitudeValue = hasLatitude ? latitude.toDouble() : null;
    final longitudeValue = hasLongitude ? longitude.toDouble() : null;
    if (hasLatitude != hasLongitude ||
        ((hasLatitude || hasLongitude) && !consent) ||
        (latitudeValue != null &&
            (latitudeValue < -90 ||
                latitudeValue > 90 ||
                longitudeValue! < -180 ||
                longitudeValue > 180)) ||
        (latitude != null && !hasLatitude) ||
        (longitude != null && !hasLongitude)) {
      throw ArgumentError('The consented location is invalid.');
    }
  }

  static Map<String, Object?> _asObject(Object? value) {
    if (value is Map<String, Object?>) return value;
    if (value is Map) return Map<String, Object?>.from(value);
    throw const FormatException('The API returned an unexpected response.');
  }

  static List<Object?> _asList(Object? value) {
    if (value is List<Object?>) return value;
    throw const FormatException('The API returned an unexpected list.');
  }

  static double _asDouble(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    throw const FormatException('The API returned an invalid amount.');
  }

  static int _asInt(Object? value) {
    if (value is int && value >= 0) return value;
    throw const FormatException('The API returned an invalid count.');
  }

  static BudgetProgress _budget(Object? value) {
    final item = _asObject(value);
    return BudgetProgress(
      name: item['category'] as String? ?? 'Budget',
      spent: _asDouble(item['spent']),
      limit: _asDouble(item['limit']),
      color: _parseColor(item['color']),
      icon: _iconFor(item['category'] as String?),
      id: item['id'] as String?,
      categoryId: item['categoryId'] as String?,
    );
  }

  static MobileCategory _category(Object? value) {
    final item = _asObject(value);
    final id = item['id'];
    final name = item['name'];
    final color = item['color'];
    if (id is! String || name is! String || color is! String) {
      throw const FormatException('The API returned an invalid category.');
    }
    return MobileCategory(id: id, name: name, color: color);
  }

  static FinancialAccount _financialAccount(Object? value) {
    final item = _asObject(value);
    final openingBalance = item['openingBalance'];
    final openingBalanceDate = item['openingBalanceDate'];
    final parsedOpeningBalanceDate = openingBalanceDate is String
        ? DateTime.tryParse(openingBalanceDate)?.toLocal()
        : null;
    final openingBalanceIsKnown = openingBalance is num &&
        openingBalance.isFinite &&
        parsedOpeningBalanceDate != null;
    return FinancialAccount(
      id: item['id'] as String,
      name: item['name'] as String,
      accountType: item['accountType'] as String,
      openingBalance: openingBalanceIsKnown ? openingBalance.toDouble() : null,
      openingBalanceDate:
          openingBalanceIsKnown ? parsedOpeningBalanceDate : null,
    );
  }

  static CategorySpending _categorySpending(Object? value) {
    final item = _asObject(value);
    return CategorySpending(
      id: item['id'] as String?,
      name: item['name'] as String,
      value: _asDouble(item['value']),
      color: _parseColor(item['color']),
    );
  }

  static RecentTransaction _transaction(Object? value) {
    final item = _asObject(value);
    final category = item['category'];
    final categoryName = category is Map
        ? category['name'] as String? ?? 'Uncategorized'
        : category as String? ?? 'Uncategorized';
    final colorValue = category is Map ? category['color'] : item['color'];
    return RecentTransaction(
      id: item['id'] as String?,
      merchant: item['merchant'] as String? ?? 'Transaction',
      category: categoryName,
      amount: _asDouble(item['amount']),
      isIncome: item['type'] == 'INCOME',
      dateLabel: _dateLabel(item['date']),
      date: item['date'] is String
          ? DateTime.tryParse(item['date'] as String)?.toLocal()
          : null,
      categoryId: category is Map ? category['id'] as String? : null,
      icon: _iconFor(categoryName),
      color: _parseColor(colorValue),
      needsReview: item['reviewStatus'] == 'NEEDS_REVIEW',
      classification: item['classification'] as String? ?? 'PAYMENT',
      sourceAccountId: item['sourceAccountId'] as String?,
      destinationAccountId: item['destinationAccountId'] as String?,
      transferPurpose: item['transferPurpose'] as String?,
      reversalOfId: item['reversalOfId'] as String?,
      accountId: item['accountId'] as String?,
      transactionKind: item['transactionKind'] as String?,
      currency: item['currency'] as String?,
      sourceKind: item['sourceKind'] as String?,
      sourceReferenceHash: item['sourceReferenceHash'] as String?,
      manualOverrideAt: item['manualOverrideAt'] is String
          ? DateTime.tryParse(item['manualOverrideAt'] as String)?.toLocal()
          : null,
      manualOverrideFields: item['manualOverrideFields'] is List
          ? (item['manualOverrideFields'] as List)
              .whereType<String>()
              .toList(growable: false)
          : const [],
      reviewStatus: item['reviewStatus'] as String? ?? 'CONFIRMED',
    );
  }

  static PendingReview _review(Object? value) {
    final item = _asObject(value);
    return PendingReview(
      id: item['id'] as String,
      merchant: item['merchant'] as String,
      amount: _asDouble(item['amount']),
      isIncome: item['type'] == 'INCOME',
      date: DateTime.parse(item['date'] as String),
      detectedAt: item['detectedAt'] is String
          ? DateTime.parse(item['detectedAt'] as String)
          : null,
      sourceKind: item['sourceKind'] as String?,
      classification: item['classification'] as String? ?? 'PAYMENT',
      reversalOfId: item['reversalOfId'] as String?,
    );
  }

  static MonthlyTrend _trend(Object? value) {
    final item = _asObject(value);
    return MonthlyTrend(
      month: item['month'] as String,
      expenses: _asDouble(item['expenses']),
      income: _asDouble(item['income']),
    );
  }

  static int _parseColor(Object? value) {
    if (value is String && RegExp(r'^#[\da-fA-F]{6}$').hasMatch(value)) {
      return 0xFF000000 | int.parse(value.substring(1), radix: 16);
    }
    return 0xFF57D6A0;
  }

  static IconData _iconFor(String? category) {
    final value = category?.toLowerCase() ?? '';
    if (value.contains('food') || value.contains('dining')) {
      return Icons.restaurant_rounded;
    }
    if (value.contains('transport') || value.contains('travel')) {
      return Icons.directions_car_rounded;
    }
    if (value.contains('shop')) return Icons.shopping_bag_rounded;
    if (value.contains('income') || value.contains('salary')) {
      return Icons.account_balance_wallet_rounded;
    }
    return Icons.receipt_long_rounded;
  }

  static String _dateLabel(Object? value) {
    if (value is! String) return 'Date unavailable';
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return 'Date unavailable';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  static String _dateOnly(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  static String _monthOnly(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}';
}
