import 'dart:math';

import 'package:crypto/crypto.dart';

import 'transaction_candidate_validation.dart';

class ParsedFinancialAlert {
  const ParsedFinancialAlert({
    required this.candidate,
    required this.needsReview,
  });

  final Map<String, Object?> candidate;
  final bool needsReview;
}

class FinancialAlertParser {
  static final _sensitiveContent = RegExp(
    r'\b(?:otp|one[- ]time(?: password| code)?|pin|password|cvv|cvc|passcode|secret|verification code|security code)\b',
    caseSensitive: false,
  );
  static final _transactionMarker = RegExp(
    r'\b(?:debited|credited|withdrawn|spent|paid|purchase|received|refund|refunded|reversed|reversal|credit|debit)\b',
    caseSensitive: false,
  );
  static final _money = RegExp(
    r'(?:\bINR\b|\bRs\.?)\s*([\d,]+(?:\.\d{1,2})?)|₹\s*([\d,]+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );
  static final _isoTimestamp = RegExp(
    r'\b\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?(?:Z|[+-]\d{2}:\d{2})\b',
  );

  const FinancialAlertParser._();

  static ParsedFinancialAlert? parse({
    required String text,
    required String sourceKind,
    required DateTime detectedAt,
    String? sourceEventId,
  }) {
    if (text.isEmpty ||
        text.length > 12000 ||
        !{'SMS', 'NOTIFICATION'}.contains(sourceKind) ||
        _sensitiveContent.hasMatch(text)) {
      return null;
    }

    final markers = _transactionMarker.allMatches(text).toList();
    if (markers.isEmpty) return null;
    if (_money.allMatches(text).length != 1) return null;

    final amountMatch = _nearestTransactionAmount(text, markers);
    if (amountMatch == null) return null;
    final rawAmount = amountMatch.group(1) ?? amountMatch.group(2);
    if (rawAmount == null || !isValidFormattedAmount(rawAmount)) return null;
    final amount = double.tryParse(rawAmount.replaceAll(',', ''));
    if (amount == null) return null;

    final marker = _nearestMarker(amountMatch, markers);
    if (marker == null) return null;
    final type = _transactionType(text, marker);
    if (type == null) return null;
    final merchant = _extractMerchant(text, marker);
    if (merchant == null) return null;

    final isoMatch = _isoTimestamp.firstMatch(text);
    final sourceTimeText = isoMatch?.group(0);
    if (sourceTimeText != null && !isValidOffsetTimestamp(sourceTimeText)) {
      return null;
    }
    final stableEventId = sourceEventId != null &&
            sourceEventId.length <= 120 &&
            RegExp(r'^[A-Za-z0-9._:-]+$').hasMatch(sourceEventId)
        ? sourceEventId
        : null;
    final candidateId = stableEventId == null
        ? _fallbackCandidateId(detectedAt)
        : 'evt:${sha256.convert(stableEventId.codeUnits)}';

    final candidate = <String, Object?>{
      'candidateId': candidateId,
      'sourceKind': sourceKind,
      if (stableEventId != null) 'sourceEventId': stableEventId,
      'merchant': merchant,
      'amount': amount,
      'currency': 'INR',
      'type': type,
      if (sourceTimeText != null) 'sourceTransactionAt': sourceTimeText,
      'detectedAt': detectedAt.toUtc().toIso8601String(),
      'locationConsent': false,
    };

    return ParsedFinancialAlert(candidate: candidate, needsReview: true);
  }

  static String? _transactionType(String text, RegExpMatch marker) {
    final normalized = text.toLowerCase();
    final hasReversal =
        RegExp(r'\b(?:reversed|reversal)\b').hasMatch(normalized);
    if (hasReversal) {
      if (RegExp(
        r'\b(?:debit(?:ed)?|withdrawn|spent|paid|purchase)\b.{0,80}\b(?:reversed|reversal)\b',
      ).hasMatch(normalized)) {
        return 'INCOME';
      }
      if (RegExp(
        r'\b(?:credit(?:ed)?|received)\b.{0,80}\b(?:reversed|reversal)\b',
      ).hasMatch(normalized)) {
        return 'EXPENSE';
      }
      return null;
    }
    final markerText = marker.group(0)!.toLowerCase();
    if (markerText.contains('credit') ||
        markerText.contains('receiv') ||
        markerText.contains('refund')) {
      return 'INCOME';
    }
    if (markerText.contains('debit') ||
        markerText.contains('withdrawn') ||
        markerText.contains('spent') ||
        markerText.contains('paid') ||
        markerText.contains('purchase')) {
      return 'EXPENSE';
    }
    return null;
  }

  static RegExpMatch? _nearestTransactionAmount(
    String text,
    List<RegExpMatch> markers,
  ) {
    RegExpMatch? selected;
    var closestDistance = 61;
    for (final amount in _money.allMatches(text)) {
      for (final marker in markers) {
        final distance = marker.start > amount.end
            ? marker.start - amount.end
            : amount.start > marker.end
                ? amount.start - marker.end
                : 0;
        if (distance < closestDistance && distance <= 60) {
          selected = amount;
          closestDistance = distance;
        }
      }
    }
    return selected;
  }

  static RegExpMatch? _nearestMarker(
    RegExpMatch amount,
    List<RegExpMatch> markers,
  ) {
    RegExpMatch? selected;
    var closestDistance = 61;
    for (final marker in markers) {
      final distance = marker.start > amount.end
          ? marker.start - amount.end
          : amount.start > marker.end
              ? amount.start - marker.end
              : 0;
      if (distance < closestDistance && distance <= 60) {
        selected = marker;
        closestDistance = distance;
      }
    }
    return selected;
  }

  static String? _extractMerchant(String text, RegExpMatch marker) {
    final start = marker.end;
    final end = (start + 130).clamp(0, text.length).toInt();
    final suffix = text.substring(start, end);
    final location = RegExp(
      r"\b(?:at|towards|to|from)\s+([A-Za-z][A-Za-z0-9 &.'-]{1,60})",
      caseSensitive: false,
    ).firstMatch(suffix);
    if (location == null) return null;
    var merchant = location.group(1)!.trim();
    merchant = merchant
        .split(RegExp(
          r'\s+(?:on|at|ref(?:erence)?|utr|txn|transaction|available balance|bal)\b',
          caseSensitive: false,
        ))
        .first
        .trim()
        .replaceAll(RegExp(r'[.,;:]+$'), '');
    if (merchant.length < 2 ||
        merchant.length > 60 ||
        RegExp(
          r'^(?:your account|account|a/?c|bank account|upi|available balance)$',
          caseSensitive: false,
        ).hasMatch(merchant)) {
      return null;
    }
    return merchant;
  }

  static String _fallbackCandidateId(DateTime detectedAt) {
    final random = Random.secure();
    return 'local:${detectedAt.microsecondsSinceEpoch}:${random.nextInt(0x7fffffff)}';
  }
}
