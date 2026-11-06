import 'dart:async';

import 'package:flutter/services.dart';

class NativeCaptureCandidate {
  const NativeCaptureCandidate({
    required this.candidateId,
    required this.candidate,
    required this.state,
    required this.confidence,
    required this.confidenceReason,
    required this.referenceId,
    required this.possibleDuplicate,
    required this.reminderCount,
    required this.alertKind,
    required this.isBankSms,
    this.action,
    this.serverTransactionId,
  });

  final String candidateId;
  final Map<String, Object?> candidate;
  final String state;
  final String confidence;
  final String confidenceReason;
  final String? referenceId;
  final bool possibleDuplicate;
  final int reminderCount;
  final String alertKind;
  final bool isBankSms;
  final String? action;
  final String? serverTransactionId;

  static NativeCaptureCandidate? fromPlatformEvent(Object? event) {
    if (event is! Map<Object?, Object?>) return null;
    final candidateId = event['candidateId'];
    final sourceEventId = event['sourceEventId'];
    final sourcePackage = event['sourcePackage'];
    final merchant = event['merchant'];
    final amount = event['amount'];
    final currency = event['currency'];
    final type = event['type'];
    final detectedAt = event['detectedAt'];
    final state = event['state'];
    final sourceTransactionAt = event['sourceTransactionAt'];
    final action = event['action'];
    final serverTransactionId = event['serverTransactionId'];
    final confidence = event['confidence'];
    final confidenceReason = event['confidenceReason'];
    final suggestedCategory = event['suggestedCategory'];
    final referenceId = event['referenceId'];
    final possibleDuplicate = event['possibleDuplicate'];
    final reminderCount = event['reminderCount'];
    final alertKind = event['alertKind'] ?? 'TRANSACTION';
    final classification = event['classification'] ??
        (alertKind == 'REFUND'
            ? 'REFUND'
            : alertKind == 'REVERSAL'
                ? 'REVERSAL'
                : 'PAYMENT');
    final captureSource = event['captureSource'] ?? 'NOTIFICATION';
    final isBankSms = captureSource == 'BANK_SMS_NOTIFICATION';
    if (candidateId is! String ||
        !RegExp(r'^native:[a-f0-9]{64}$').hasMatch(candidateId) ||
        sourceEventId is! String ||
        !RegExp(r'^notification:[a-f0-9]{64}$').hasMatch(sourceEventId) ||
        sourcePackage is! String ||
        (!isBankSms && captureSource != 'NOTIFICATION') ||
        (!isBankSms && !_supportedPackages.contains(sourcePackage)) ||
        (isBankSms && !_supportedSmsPackages.contains(sourcePackage)) ||
        (merchant != null &&
            (merchant is! String ||
                merchant.trim().length < 2 ||
                merchant.length > 80)) ||
        (amount != null &&
            (amount is! num ||
                !amount.isFinite ||
                amount <= 0 ||
                amount > 9999999999.99)) ||
        currency != 'INR' ||
        (type != null && type != 'INCOME' && type != 'EXPENSE') ||
        detectedAt is! String ||
        DateTime.tryParse(detectedAt) == null ||
        state is! String ||
        !{
          'PENDING_SYNC',
          'SYNC_QUEUED',
          'NEEDS_REVIEW',
          'ACTION_QUEUED',
          'ACTION_SYNCED',
          'AUTO_CONFIRMED_PENDING_SYNC',
          'AUTO_CONFIRMED_LOCAL',
        }.contains(state) ||
        (action != null &&
            action is String &&
            action.isNotEmpty &&
            !{'confirm', 'reject', 'review_later'}.contains(action)) ||
        (action != null && action is! String) ||
        (serverTransactionId != null && serverTransactionId is! String)) {
      return null;
    }
    if (confidence is! String ||
        !{'HIGH', 'MEDIUM', 'LOW'}.contains(confidence) ||
        confidenceReason is! String ||
        !_confidenceReasons.contains(confidenceReason) ||
        referenceId is! String ||
        referenceId.length > 32 ||
        possibleDuplicate is! bool ||
        reminderCount is! int ||
        alertKind is! String ||
        !{'TRANSACTION', 'REFUND', 'REVERSAL'}.contains(alertKind) ||
        classification is! String ||
        !{'PAYMENT', 'REFUND', 'REVERSAL'}.contains(classification) ||
        (alertKind == 'REFUND' && classification != 'REFUND') ||
        (alertKind == 'REVERSAL' && classification != 'REVERSAL') ||
        reminderCount < 0 ||
        reminderCount > 3) {
      return null;
    }
    if (confidence == 'LOW') {
      final validLowAction = state == 'ACTION_QUEUED' &&
          action != null &&
          {'reject', 'review_later'}.contains(action);
      if ((state != 'NEEDS_REVIEW' && !validLowAction) ||
          merchant != null && merchant is! String ||
          amount != null && amount is! num ||
          type != null && type != 'INCOME' && type != 'EXPENSE') {
        return null;
      }
    } else if (merchant is! String ||
        amount is! num ||
        type != 'INCOME' && type != 'EXPENSE') {
      return null;
    }
    if (suggestedCategory != null && suggestedCategory is! String ||
        suggestedCategory is String &&
            suggestedCategory.isNotEmpty &&
            !_suggestedCategories.contains(suggestedCategory)) {
      return null;
    }
    if (confidence == 'HIGH' &&
        (state != 'AUTO_CONFIRMED_PENDING_SYNC' &&
                state != 'AUTO_CONFIRMED_LOCAL' &&
                state != 'ACTION_SYNCED' ||
            referenceId.isEmpty ||
            sourceTransactionAt == null ||
            captureSource == 'NOTIFICATION' &&
                !_supportedPackages.contains(sourcePackage) ||
            captureSource == 'BANK_SMS_NOTIFICATION' &&
                !_supportedSmsPackages.contains(sourcePackage))) {
      return null;
    }
    if (sourceTransactionAt != null &&
        (sourceTransactionAt is! String ||
            DateTime.tryParse(sourceTransactionAt) == null)) {
      return null;
    }
    return NativeCaptureCandidate(
      candidateId: candidateId,
      state: state,
      confidence: confidence,
      confidenceReason: confidenceReason,
      referenceId: referenceId.isEmpty ? null : referenceId,
      possibleDuplicate: possibleDuplicate,
      reminderCount: reminderCount,
      alertKind: alertKind,
      isBankSms: isBankSms,
      action: action is String && action.isNotEmpty ? action : null,
      serverTransactionId:
          serverTransactionId is String && serverTransactionId.isNotEmpty
              ? serverTransactionId
              : null,
      candidate: {
        'candidateId': candidateId,
        'sourceKind': isBankSms ? 'SMS' : 'NOTIFICATION',
        'sourceEventId': sourceEventId,
        if (merchant is String) 'merchant': merchant.trim(),
        if (amount is num) 'amount': amount.toDouble(),
        'currency': 'INR',
        if (type is String) 'type': type,
        if (sourceTransactionAt != null)
          'sourceTransactionAt': sourceTransactionAt,
        'detectedAt': DateTime.parse(detectedAt).toUtc().toIso8601String(),
        'locationConsent': false,
        'confidence': confidence,
        'confidenceReason': confidenceReason,
        if (referenceId.isNotEmpty) 'referenceId': referenceId,
        'alertKind': alertKind,
        'classification': classification,
        if (suggestedCategory is String && suggestedCategory.isNotEmpty)
          'suggestedCategory': suggestedCategory,
      },
    );
  }

  static const _supportedPackages = {
    'com.google.android.apps.nbu.paisa.user',
    'com.phonepe.app',
    'net.one97.paytm',
    'in.org.npci.upiapp',
  };
  static const _supportedSmsPackages = {
    'com.google.android.apps.messaging',
    'com.samsung.android.messaging',
    'com.android.messaging',
    'com.android.mms',
    'com.motorola.messaging',
    'com.miui.sms',
  };
  static const _confidenceReasons = {
    'complete_parse_unique_reference',
    'possible_duplicate_requires_review',
    'plausible_transaction_incomplete',
    'missing_transaction_reference',
    'missing_transaction_timestamp',
    'missing_transaction_reference_and_timestamp',
    'automatic_confirmation_disabled',
    'missing_or_invalid_transaction_amount',
    'unclear_transaction_direction',
    'merchant_not_identified',
    'refund_or_reversal_requires_accounting_review',
  };
  static const _suggestedCategories = {
    'Food & Dining',
    'Transport',
    'Shopping',
    'Bills & Utilities',
    'Entertainment',
    'Health',
    'Income',
    'Other',
  };
}

class NotificationCaptureBridge {
  static const _methods =
      MethodChannel('com.spendwise.mobile/notification_capture');
  static const _events =
      EventChannel('com.spendwise.mobile/notification_events');

  Future<bool> get isEnabled async =>
      await _methods.invokeMethod<bool>('isEnabled') ?? false;

  Future<void> openSettings() => _methods.invokeMethod<void>('openSettings');

  Future<bool> requestNotificationPermission() async =>
      await _methods.invokeMethod<bool>('requestNotificationPermission') ??
      false;

  Future<void> showPendingNotifications() =>
      _methods.invokeMethod<void>('showPendingNotifications');

  Future<void> setCaptureOwner(String email) =>
      _methods.invokeMethod<void>('setCaptureOwner', {'email': email});

  Future<void> setDebugLocalOwner() =>
      _methods.invokeMethod<void>('setDebugLocalOwner');

  Future<void> setLocalGuestOwner() =>
      _methods.invokeMethod<void>('setLocalGuestOwner');

  Future<void> clearCaptureOwner() =>
      _methods.invokeMethod<void>('clearCaptureOwner');

  Future<List<NativeCaptureCandidate>> fetchLocalCandidates() async =>
      _decodeList(await _methods.invokeMethod<List<Object?>>(
        'fetchLocalCandidates',
      ));

  Future<NativeCaptureCandidate?> saveLocalReviewAction(
    String candidateId,
    String action,
  ) async {
    final event = await _methods.invokeMapMethod<Object?, Object?>(
      'saveLocalReviewAction',
      {'candidateId': candidateId, 'action': action},
    );
    return NativeCaptureCandidate.fromPlatformEvent(event);
  }

  Future<List<NativeCaptureCandidate>> fetchPendingCandidates() async =>
      _decodeList(await _methods.invokeMethod<List<Object?>>(
        'fetchPendingCandidates',
      ));

  Future<List<NativeCaptureCandidate>> fetchPendingActions() async =>
      _decodeList(await _methods.invokeMethod<List<Object?>>(
        'fetchPendingActions',
      ));

  Future<NativeCaptureCandidate?> fetchCandidate(String candidateId) async {
    final event = await _methods.invokeMapMethod<Object?, Object?>(
      'fetchCandidate',
      {'candidateId': candidateId},
    );
    return NativeCaptureCandidate.fromPlatformEvent(event);
  }

  Future<bool> markCandidateQueued(String candidateId) async =>
      await _methods.invokeMethod<bool>(
        'markCandidateQueued',
        {'candidateId': candidateId},
      ) ??
      false;

  Future<bool> markCandidateSynced(
    String candidateId,
    String transactionId,
    String reviewStatus,
  ) async =>
      await _methods.invokeMethod<bool>('markCandidateSynced', {
        'candidateId': candidateId,
        'transactionId': transactionId,
        'reviewStatus': reviewStatus,
      }) ??
      false;

  Future<bool> markActionSynced(
    String transactionId,
    String? reviewStatus,
  ) async =>
      await _methods.invokeMethod<bool>('markTransactionActionSynced', {
        'transactionId': transactionId,
        'reviewStatus': reviewStatus,
      }) ??
      false;

  Future<bool> archiveResolvedCandidate(String candidateId) async =>
      await _methods.invokeMethod<bool>(
        'archiveResolvedCandidate',
        {'candidateId': candidateId},
      ) ??
      false;

  Future<void> updateReminderPreferences({
    required bool remindersEnabled,
    required int quietHoursStartMinute,
    required int quietHoursEndMinute,
    required int reminderIntervalMinutes,
  }) =>
      _methods.invokeMethod<void>('setReminderPreferences', {
        'remindersEnabled': remindersEnabled,
        'quietHoursStartMinute': quietHoursStartMinute,
        'quietHoursEndMinute': quietHoursEndMinute,
        'reminderIntervalMinutes': reminderIntervalMinutes,
      });

  Stream<NativeCaptureCandidate> get notifications => _events
      .receiveBroadcastStream()
      .map(NativeCaptureCandidate.fromPlatformEvent)
      .where((event) => event != null)
      .cast<NativeCaptureCandidate>();

  List<NativeCaptureCandidate> _decodeList(List<Object?>? values) =>
      (values ?? const [])
          .map(NativeCaptureCandidate.fromPlatformEvent)
          .whereType<NativeCaptureCandidate>()
          .toList(growable: false);
}
