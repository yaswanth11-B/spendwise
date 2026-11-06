import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'capture/notification_capture_bridge.dart';
import 'models/dashboard_data.dart';
import 'services/api_client.dart';
import 'services/api_config.dart';
import 'services/debug_auth_bypass.dart';
import 'services/local_finance_store.dart';
import 'services/local_accounting.dart';
import 'services/spendwise_api.dart';
import 'widgets/auth_page.dart';
import 'widgets/candidate_entry_sheet.dart';
import 'widgets/local_recurring_payments_panel.dart';

const _navy = Color(0xFF08131F);
const _panel = Color(0xFF101E2B);
const _muted = Color(0xFF8FA1B2);
const _emerald = Color(0xFF57D6A0);
const _white = Color(0xFFF2F7F8);

void _ignoreThemeModeChange(ThemeMode mode) {}
void _ignoreVoidChange() {}

Color _parseColorValue(String value) {
  if (!RegExp(r'^#[\da-fA-F]{6}$').hasMatch(value)) return _emerald;
  return Color(0xFF000000 | int.parse(value.substring(1), radix: 16));
}

ThemeMode _themeModeFromName(String value) => switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

String _classificationLabel(String classification) => switch (classification) {
      'REFUND' => 'Refund',
      'REVERSAL' => 'Reversal',
      'TRANSFER' => 'Internal transfer',
      _ => 'Payment',
    };

String _localTransactionSubtitle(
  Map<String, Object?> record,
  String Function(Object?) accountName,
  String Function(Object?) purposeLabel,
) {
  final classification = record['classification'] ?? 'PAYMENT';
  if (classification == 'TRANSFER') {
    return 'Transfer · ${accountName(record['sourceAccountId'])} → '
        '${accountName(record['destinationAccountId'])} · '
        '${purposeLabel(record['transferPurpose'])}';
  }
  return '${_classificationLabel(classification as String)} · '
      '${record['categoryName'] ?? 'Other'} · '
      '${record['sourceKind'] ?? 'MANUAL'} · ${record['status']}';
}

String _localTransactionAmountPrefix(Map<String, Object?> record) {
  final classification = record['classification'] ?? 'PAYMENT';
  if (classification == 'TRANSFER') return '↔ ';
  if (classification == 'REFUND') return '+';
  if (classification == 'REVERSAL') {
    return record['type'] == 'INCOME' ? '−' : '+';
  }
  return record['type'] == 'INCOME' ? '+' : '−';
}

void main() {
  runApp(const SpendWiseApp());
}

class SpendWiseApp extends StatefulWidget {
  const SpendWiseApp({super.key});

  @override
  State<SpendWiseApp> createState() => _SpendWiseAppState();
}

class _SpendWiseAppState extends State<SpendWiseApp> {
  SpendWiseApi? _api;
  ThemeMode _themeMode = ThemeMode.system;
  String? _configurationError;
  String? _appearanceError;

  @override
  void initState() {
    super.initState();
    try {
      _api = SpendWiseApi();
      unawaited(_restoreThemeMode());
    } on FormatException catch (error) {
      _configurationError = error.message;
    }
  }

  Future<void> _restoreThemeMode() async {
    try {
      final preferences = await _api!.loadPreferences();
      if (!mounted) return;
      setState(() {
        _themeMode = switch (preferences.themeMode) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        };
        _appearanceError = null;
      });
    } on FormatException {
      if (mounted) {
        setState(
            () => _appearanceError = 'Saved appearance settings are invalid.');
      }
    } on PlatformException {
      if (mounted) {
        setState(() =>
            _appearanceError = 'Saved appearance settings are unavailable.');
      }
    }
  }

  void _setThemeMode(ThemeMode mode) {
    setState(() => _themeMode = mode);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpendWise',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: _themeMode,
      home: _configuredHome(),
    );
  }

  ThemeData _buildTheme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final background = dark ? _navy : const Color(0xFFF4F7F9);
    final surface = dark ? _panel : Colors.white;
    final text = dark ? _white : const Color(0xFF162431);
    final muted = dark ? _muted : const Color(0xFF5F6F7D);
    final scheme = ColorScheme.fromSeed(
      seedColor: _emerald,
      brightness: brightness,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: muted,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      fontFamily: 'Roboto',
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: _emerald.withAlpha(30),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return TextStyle(
            color: states.contains(WidgetState.selected) ? _emerald : muted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          );
        }),
      ),
      dividerColor: dark
          ? Colors.white.withAlpha(13)
          : const Color(0xFF182A3A).withAlpha(20),
    );
  }

  Widget _configuredHome() {
    if (_api == null) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _configurationError ?? 'SpendWise could not be configured.',
                textAlign: TextAlign.center,
                style:
                    TextStyle(color: Theme.of(context).colorScheme.onSurface),
              ),
            ),
          ),
        ),
      );
    }
    return SpendWiseShell(
      api: _api!,
      themeMode: _themeMode,
      appearanceError: _appearanceError,
      onThemeModeChanged: _setThemeMode,
    );
  }
}

enum _AppSection {
  dashboard,
  transactions,
  analytics,
  budgets,
  settings,
  inbox
}

class SpendWiseShell extends StatefulWidget {
  const SpendWiseShell({
    required this.api,
    this.themeMode = ThemeMode.system,
    this.onThemeModeChanged = _ignoreThemeModeChange,
    this.appearanceError,
    this.debugAuthBypassRequested = debugAuthBypassOptIn,
    super.key,
  });

  final SpendWiseApi api;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final String? appearanceError;
  final bool debugAuthBypassRequested;

  @override
  State<SpendWiseShell> createState() => _SpendWiseShellState();
}

class _SpendWiseShellState extends State<SpendWiseShell> {
  _AppSection _section = _AppSection.dashboard;
  DashboardData? _data;
  bool _restoring = true;
  bool _authenticated = false;
  bool _localOnly = false;
  bool _guestMode = false;
  bool _showAuthPage = false;
  bool _loadingData = false;
  String? _loadError;
  List<NativeCaptureCandidate> _localCandidates = const [];
  List<Map<String, Object?>> _localTransactions = const [];
  List<Map<String, Object?>> _localBudgets = const [];
  List<Map<String, Object?>> _localAccounts = const [];
  List<Map<String, Object?>> _localRecurringPayments = const [];
  final LocalFinanceStore _localFinance = LocalFinanceStore();
  Set<String> _queuedReviewActionIds = {};
  Map<String, PossibleDuplicateWarning> _possibleDuplicateWarnings = {};
  final NotificationCaptureBridge _notificationCapture =
      NotificationCaptureBridge();
  StreamSubscription<NativeCaptureCandidate>? _notificationSubscription;

  bool get _debugAuthBypassEnabled => debugAuthBypassIsAllowed(
        isDebugBuild: kDebugMode,
        requested: widget.debugAuthBypassRequested,
      );

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    try {
      if (_debugAuthBypassEnabled) {
        await _startDebugLocalMode();
        return;
      }
      if (await widget.api.hasSession) {
        await _afterSignIn();
      } else {
        await _startLocalGuestMode();
      }
    } on ApiException {
      _loadError = 'Could not restore your session.';
    } on FormatException {
      _loadError = 'Could not restore your session.';
    } on StateError {
      _loadError = 'Could not restore your session.';
    } on SocketException {
      _loadError = 'Could not connect. Check your network and try again.';
    } on TimeoutException {
      _loadError = 'The connection timed out. Please try again.';
    } on HttpException {
      _loadError = 'Could not connect. Check your network and try again.';
    } on PlatformException {
      _loadError = _debugAuthBypassEnabled
          ? 'Native local testing is unavailable.'
          : 'Could not restore your session.';
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _startDebugLocalMode() async {
    if (!mounted) return;
    setState(() {
      _authenticated = true;
      _localOnly = true;
      _guestMode = false;
      _showAuthPage = false;
      _data = null;
      _loadError = null;
      _section = _AppSection.dashboard;
    });
    await _notificationCapture.setDebugLocalOwner();
    _listenForFinancialNotifications();
    await _reloadLocalData();
    await _notificationCapture.showPendingNotifications();
  }

  Future<void> _startLocalGuestMode() async {
    await _notificationCapture.setLocalGuestOwner();
    if (!mounted) return;
    setState(() {
      _authenticated = true;
      _localOnly = true;
      _guestMode = true;
      _showAuthPage = false;
      _data = null;
      _loadError = null;
      _section = _AppSection.dashboard;
    });
    _listenForFinancialNotifications();
    await _reloadLocalData();
    await _notificationCapture.showPendingNotifications();
  }

  Future<void> _reloadLocalData() async {
    try {
      final values = await Future.wait<Object>([
        _notificationCapture.fetchLocalCandidates(),
        _localFinance.transactions(),
        _localFinance.budgets(),
        _localFinance.accounts(),
        _localFinance.recurringPayments(),
      ]);
      if (!mounted) return;
      setState(() {
        _localCandidates = values[0] as List<NativeCaptureCandidate>;
        _localTransactions = values[1] as List<Map<String, Object?>>;
        _localBudgets = values[2] as List<Map<String, Object?>>;
        _localAccounts = values[3] as List<Map<String, Object?>>;
        _localRecurringPayments = values[4] as List<Map<String, Object?>>;
        _loadError = null;
      });
    } on PlatformException {
      if (mounted) setState(() => _loadError = 'Could not load local data.');
    } on FormatException {
      if (mounted) setState(() => _loadError = 'A local record is invalid.');
    }
  }

  Future<void> _refreshLocalCandidates() async {
    await _reloadLocalData();
  }

  Future<void> _afterSignIn() async {
    if (!mounted) return;
    setState(() {
      _authenticated = true;
      _restoring = false;
      _localOnly = false;
      _guestMode = false;
      _showAuthPage = false;
      _section = _AppSection.dashboard;
    });
    final email = await widget.api.authenticatedEmail;
    if (email != null) {
      try {
        await _notificationCapture.setCaptureOwner(email);
      } on PlatformException {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Background capture is unavailable until the account is restored.',
              ),
            ),
          );
        }
      }
    }
    _listenForFinancialNotifications();
    await _recoverNativeCandidates();
    await _reloadDashboard();
  }

  void _listenForFinancialNotifications() {
    _notificationSubscription ??=
        _notificationCapture.notifications.listen(_handleCapturedNotification);
  }

  Future<void> _handleCapturedNotification(
    NativeCaptureCandidate notification,
  ) async {
    if (_localOnly) {
      if (_guestMode &&
          notification.confidence == 'HIGH' &&
          notification.state == 'AUTO_CONFIRMED_LOCAL') {
        await _saveCandidateAsLocalTransaction(notification);
      }
      await _refreshLocalCandidates();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Payment alert saved on this device only.'),
          ),
        );
      }
      return;
    }
    if (notification.confidence == 'LOW') return;
    try {
      await widget.api.enqueueCandidate(notification.candidate);
      await _notificationCapture.markCandidateQueued(notification.candidateId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            notification.confidence == 'HIGH'
                ? 'High-confidence payment saved; confirming after server checks.'
                : 'A payment alert was saved securely for review.',
          ),
        ),
      );
      await _syncQueuedCandidates();
    } on StateError catch (error) {
      if (error.message != 'This candidate is already waiting to sync.') {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not queue the payment alert for review.'),
            ),
          );
        }
      } else {
        await _notificationCapture.markCandidateQueued(
          notification.candidateId,
        );
      }
    } on ArgumentError {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('A captured alert did not pass transaction checks.'),
          ),
        );
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not securely save the payment alert.'),
          ),
        );
      }
    }
  }

  Future<void> _saveCandidateAsLocalTransaction(
    NativeCaptureCandidate candidate, {
    bool manualOverride = false,
  }) async {
    final values = candidate.candidate;
    final merchant = values['merchant'];
    final amount = values['amount'];
    final type = values['type'];
    if (merchant is! String || amount is! num || type is! String) {
      throw const FormatException('Auto-confirmed candidate is incomplete.');
    }
    final suggestedCategory = values['suggestedCategory'];
    MobileCategory? category;
    for (final item in _localFinance.categories) {
      if (item.name.toLowerCase() ==
          (suggestedCategory as String?)?.toLowerCase()) {
        category = item;
        break;
      }
    }
    category ??= _localFinance.categories.firstWhere(
      (item) => item.id == (type == 'INCOME' ? 'local:income' : 'local:other'),
    );
    await _localFinance.saveTransaction({
      'id': candidate.candidateId,
      'merchant': merchant,
      'amount': amount,
      'type': type,
      'classification': values['classification'] ??
          (values['alertKind'] == 'REFUND'
              ? 'REFUND'
              : values['alertKind'] == 'REVERSAL'
                  ? 'REVERSAL'
                  : 'PAYMENT'),
      'date': (values['sourceTransactionAt'] as String?) ??
          (values['detectedAt'] as String),
      'categoryId': category.id,
      'status': 'CONFIRMED',
      'sourceKind': manualOverride ? 'MANUAL' : values['sourceKind'],
      if (manualOverride) 'manualOverride': true,
      if (manualOverride)
        'manualOverrideAt': DateTime.now().toUtc().toIso8601String(),
      if (manualOverride)
        'manualOverrideFields': [
          'merchant',
          'amount',
          'type',
          'classification',
          'reversalOfId',
        ],
      'reversalOfId': values['reversalOfId'],
      'sourceEventId': values['sourceEventId'],
      'referenceId': values['referenceId'],
      'confidence': candidate.confidence,
      'confidenceReason': candidate.confidenceReason,
      'possibleDuplicate': candidate.possibleDuplicate,
      'alertKind': values['alertKind'] ?? 'TRANSACTION',
      'description':
          'Automatically confirmed from a supported financial alert.',
    });
  }

  Future<void> _recoverNativeCandidates() async {
    try {
      final candidates = await _notificationCapture.fetchPendingCandidates();
      for (final nativeCandidate in candidates) {
        try {
          await widget.api.enqueueCandidate(nativeCandidate.candidate);
        } on StateError catch (error) {
          if (error.message != 'This candidate is already waiting to sync.') {
            rethrow;
          }
        }
        await _notificationCapture.markCandidateQueued(
          nativeCandidate.candidateId,
        );
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not recover locally captured payment alerts.'),
          ),
        );
      }
    } on StateError {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not recover payment alerts for this account.'),
          ),
        );
      }
    } on ArgumentError {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('A saved payment alert needs manual review.'),
          ),
        );
      }
    }
  }

  Future<void> _reloadDashboard() async {
    setState(() {
      _loadingData = true;
      _loadError = null;
    });
    try {
      final data = await widget.api.loadDashboard();
      final queuedReviewIds = await widget.api.queuedReviewActionIds;
      final duplicateWarnings = await widget.api.queuedDuplicateWarnings;
      if (mounted) {
        setState(() {
          _data = data;
          _queuedReviewActionIds = queuedReviewIds;
          _possibleDuplicateWarnings = {
            for (final warning in duplicateWarnings)
              warning.transactionId: warning,
          };
        });
      }
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        await _signOut();
        return;
      }
      if (mounted) {
        setState(() => _loadError = 'Could not load your account data.');
      }
    } on SocketException {
      if (mounted) {
        setState(() => _loadError =
            'Could not connect. Check your network and try again.');
      }
    } on TimeoutException {
      if (mounted) {
        setState(() => _loadError = 'The request timed out. Please try again.');
      }
    } on HttpException {
      if (mounted) {
        setState(() => _loadError =
            'Could not connect. Check your network and try again.');
      }
    } on FormatException {
      if (mounted) {
        setState(() => _loadError = 'The server returned an invalid response.');
      }
    } on StateError {
      if (mounted) {
        setState(() => _loadError = 'Your session has expired. Sign in again.');
      }
    } on PlatformException {
      if (mounted) {
        setState(() => _loadError = 'Secure session storage is unavailable.');
      }
    } finally {
      if (mounted) setState(() => _loadingData = false);
    }
  }

  Future<void> _reviewAction(
    PendingReview item,
    String action, {
    String? merchant,
    double? amount,
    bool? isIncome,
    String? classification,
    String? reversalOfId,
  }) async {
    try {
      await widget.api.reviewTransaction(
        item.id,
        action,
        merchant: merchant,
        amount: amount,
        isIncome: isIncome ?? item.isIncome,
        classification: classification ?? item.classification,
        reversalOfId: reversalOfId,
      );
      await _reloadDashboard();
    } on ApiException catch (error) {
      if (error.statusCode >= 500) {
        _showQueuedReviewAction(item.id);
      } else {
        _showActionError();
      }
    } on SocketException {
      _showQueuedReviewAction(item.id);
    } on TimeoutException {
      _showQueuedReviewAction(item.id);
    } on HttpException {
      _showQueuedReviewAction(item.id);
    } on FormatException {
      _showActionError();
    } on StateError {
      _showActionError();
    }
  }

  void _showQueuedReviewAction(String transactionId) {
    if (!mounted) return;
    setState(() => _queuedReviewActionIds = {
          ..._queuedReviewActionIds,
          transactionId,
        });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Saved securely. It will sync when you retry.'),
      ),
    );
  }

  Future<void> _syncQueuedCandidates() async {
    if (_localOnly) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Local test candidates are never synchronized.'),
          ),
        );
      }
      return;
    }
    try {
      final duplicateWarnings = await widget.api.syncQueuedCandidates(
        onAcknowledged: (candidateId, transactionId, reviewStatus) async {
          await _notificationCapture.markCandidateSynced(
            candidateId,
            transactionId,
            reviewStatus,
          );
        },
      );
      final nativeActions = await _notificationCapture.fetchPendingActions();
      for (final action in nativeActions) {
        if (action.serverTransactionId == null || action.action == null) {
          continue;
        }
        try {
          await widget.api.enqueueReviewAction(
            action.serverTransactionId!,
            action.action!,
          );
        } on StateError catch (error) {
          if (error.message !=
              'A review action for this item is already queued.') {
            rethrow;
          }
        }
      }
      await widget.api.syncQueuedReviewActions(
        onAcknowledged: (transactionId, _, reviewStatus) async {
          await _notificationCapture.markActionSynced(
            transactionId,
            reviewStatus,
          );
        },
      );
      await _reloadDashboard();
      if (mounted) {
        var duplicateMessage = 'Pending work synced.';
        if (duplicateWarnings.isNotEmpty) {
          final first = duplicateWarnings.first;
          final matchSummary = first.matchesTruncated
              ? 'Search returned ${first.possibleDuplicateTransactionIds.length} '
                  'match(es) and was truncated.'
              : 'There are ${first.possibleDuplicateTransactionIds.length} '
                  'possible existing match(es).';
          duplicateMessage =
              '${duplicateWarnings.length} possible duplicate(s) found. '
              'Example: ${first.merchant} '
              '(${formatInr(first.amount)}). $matchSummary '
              'Check the review inbox before confirming.';
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(duplicateMessage)),
        );
      }
    } on ApiException {
      _showActionError();
    } on SocketException {
      _showActionError();
    } on TimeoutException {
      _showActionError();
    } on HttpException {
      _showActionError();
    } on FormatException {
      _showActionError();
    } on StateError {
      _showActionError();
    } on PlatformException {
      _showActionError();
    }
  }

  Future<void> _saveLocalReviewAction(
    NativeCaptureCandidate candidate,
    String action, {
    Map<String, Object?>? corrections,
  }) async {
    try {
      if (_guestMode && action == 'correct') {
        if (corrections == null) throw StateError('A correction is required.');
        final corrected = Map<String, Object?>.from(candidate.candidate)
          ..addAll(corrections);
        final correctedCandidate = NativeCaptureCandidate(
          candidateId: candidate.candidateId,
          candidate: corrected,
          state: candidate.state,
          confidence: candidate.confidence,
          confidenceReason: candidate.confidenceReason,
          referenceId: candidate.referenceId,
          possibleDuplicate: candidate.possibleDuplicate,
          reminderCount: candidate.reminderCount,
          alertKind: corrected['alertKind'] as String? ?? candidate.alertKind,
          isBankSms: candidate.isBankSms,
          action: candidate.action,
          serverTransactionId: candidate.serverTransactionId,
        );
        await _saveCandidateAsLocalTransaction(correctedCandidate,
            manualOverride: true);
        final updated = await _notificationCapture.saveLocalReviewAction(
          candidate.candidateId,
          'confirm',
        );
        if (updated == null) {
          throw StateError('The local candidate was not found.');
        }
        await _refreshLocalCandidates();
        return;
      }
      final classification = candidate.candidate['classification'] ??
          (candidate.candidate['alertKind'] == 'REFUND'
              ? 'REFUND'
              : candidate.candidate['alertKind'] == 'REVERSAL'
                  ? 'REVERSAL'
                  : 'PAYMENT');
      if (_guestMode && action == 'confirm' && classification != 'PAYMENT') {
        throw StateError(
          'Link a refund or reversal to its original payment before confirming.',
        );
      }
      if (_guestMode && action == 'confirm' && candidate.confidence == 'LOW') {
        throw StateError('Low-confidence candidates cannot be confirmed.');
      }
      final updated = await _notificationCapture.saveLocalReviewAction(
        candidate.candidateId,
        action,
      );
      if (updated == null) {
        throw StateError('The local candidate was not found.');
      }
      if (_guestMode && action == 'confirm') {
        await _saveCandidateAsLocalTransaction(updated);
      }
      await _refreshLocalCandidates();
      if (mounted) {
        final label = switch (action) {
          'confirm' => 'Confirm',
          'reject' => 'Reject',
          _ => 'Review later',
        };
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$label saved locally; not sent to a server.'),
          ),
        );
      }
    } on PlatformException {
      _showActionError();
    } on StateError {
      _showActionError();
    }
  }

  Future<void> _openCandidateEntry() async {
    final queued = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.94,
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: CandidateEntrySheet(api: widget.api),
        ),
      ),
    );
    if (queued == true && mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Candidate saved securely. Sync it from Settings.'),
        ),
      );
    }
  }

  void _showActionError() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('Could not update this review item. Try again.')),
    );
  }

  Future<void> _signOut() async {
    await _notificationSubscription?.cancel();
    _notificationSubscription = null;
    try {
      await widget.api.signOut();
    } on ApiException {
      // Local credentials are cleared by signOut even when the network is unavailable.
    } on SocketException {
      // Local credentials are cleared by signOut even when the network is unavailable.
    } on TimeoutException {
      // Local credentials are cleared by signOut even when the network is unavailable.
    } on HttpException {
      // Local credentials are cleared by signOut even when the network is unavailable.
    } finally {
      try {
        await _notificationCapture.clearCaptureOwner();
      } on PlatformException {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not clear the local capture account.'),
            ),
          );
        }
      }
      if (mounted) await _startLocalGuestMode();
    }
  }

  @override
  void dispose() {
    _notificationSubscription?.cancel();
    super.dispose();
  }

  static const _sections = [
    _SectionInfo('Dashboard', Icons.grid_view_rounded),
    _SectionInfo('Transactions', Icons.receipt_long_rounded),
    _SectionInfo('Analytics', Icons.insights_rounded),
    _SectionInfo('Budgets', Icons.pie_chart_outline_rounded),
    _SectionInfo('Settings', Icons.tune_rounded),
  ];
  static const _navigationSections = [
    _AppSection.dashboard,
    _AppSection.transactions,
    _AppSection.analytics,
    _AppSection.budgets,
    _AppSection.settings,
  ];

  @override
  Widget build(BuildContext context) {
    if (_restoring) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (_showAuthPage || !_authenticated) {
      return AuthPage(
        api: widget.api,
        onSignedIn: _afterSignIn,
        onContinueLocally: _startLocalGuestMode,
      );
    }
    if (_data == null && !_localOnly) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_off_rounded, color: _muted, size: 34),
                  const SizedBox(height: 12),
                  Text(
                    _loadError ?? 'Loading your account data…',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: _muted),
                  ),
                  const SizedBox(height: 16),
                  if (_loadingData)
                    const CircularProgressIndicator()
                  else
                    FilledButton(
                      onPressed: _reloadDashboard,
                      child: const Text('Try again'),
                    ),
                  TextButton(
                    onPressed: _signOut,
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 820;
    final page = _buildPage();

    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            if (wide) _buildRail(),
            Expanded(
              child: Column(
                children: [
                  if (_loadError != null)
                    MaterialBanner(
                      content: Text(_loadError!),
                      actions: [
                        TextButton(
                          onPressed: _localOnly
                              ? _refreshLocalCandidates
                              : _reloadDashboard,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  if (_localOnly && !_guestMode) const _LocalModeBanner(),
                  Expanded(child: page),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _navigationSections.contains(_section)
                  ? _navigationSections.indexOf(_section)
                  : 0,
              onDestinationSelected: (index) {
                setState(() => _section = _navigationSections[index]);
              },
              destinations: [
                for (final section in _sections)
                  NavigationDestination(
                    icon: Icon(section.icon),
                    label: section.label,
                  ),
              ],
            ),
    );
  }

  Widget _buildRail() {
    return Container(
      width: 238,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border:
            Border(right: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 28, 20, 34),
            child: _BrandLockup(),
          ),
          for (var index = 0; index < _sections.length; index++)
            _RailItem(
              info: _sections[index],
              selected: _section == _navigationSections[index],
              badge: index == 0
                  ? (_localOnly
                      ? _localCandidates
                          .where((candidate) =>
                              candidate.action == null ||
                              candidate.action == 'review_later')
                          .length
                      : _data?.pendingReviews)
                  : null,
              onTap: () =>
                  setState(() => _section = _navigationSections[index]),
            ),
          const Spacer(),
          const Padding(
            padding: EdgeInsets.all(18),
            child: _EnvironmentTag(),
          ),
        ],
      ),
    );
  }

  Widget _buildPage() {
    return switch (_section) {
      _AppSection.dashboard => _localOnly
          ? _guestMode
              ? _LocalGuestDashboard(
                  transactions: _localTransactions,
                  budgets: _localBudgets,
                  candidates: _localCandidates,
                  onOpenInbox: () =>
                      setState(() => _section = _AppSection.inbox),
                  onOpenTransactions: () =>
                      setState(() => _section = _AppSection.transactions),
                  onOpenBudgets: () =>
                      setState(() => _section = _AppSection.budgets),
                  onOpenSettings: () =>
                      setState(() => _section = _AppSection.settings),
                  onSignIn: () => setState(() => _showAuthPage = true),
                  onRefresh: _reloadLocalData,
                )
              : _LocalTestingDashboard(
                  candidates: _localCandidates,
                  onOpenInbox: () =>
                      setState(() => _section = _AppSection.inbox),
                  onOpenSettings: () =>
                      setState(() => _section = _AppSection.settings),
                  onRefresh: _refreshLocalCandidates,
                )
          : DashboardPage(
              data: _data!,
              onOpenInbox: () => setState(() => _section = _AppSection.inbox),
            ),
      _AppSection.inbox => _localOnly
          ? _LocalReviewInbox(
              candidates: _localCandidates,
              transactions: _localTransactions,
              onAction: _saveLocalReviewAction,
              onRefresh: _refreshLocalCandidates,
            )
          : ReviewInboxPage(
              data: _data!,
              onAction: _reviewAction,
              queuedActionIds: _queuedReviewActionIds,
              possibleDuplicateWarnings: _possibleDuplicateWarnings,
              onNewCandidate: _openCandidateEntry,
            ),
      _AppSection.transactions => _localOnly
          ? _guestMode
              ? _LocalTransactionsPage(
                  store: _localFinance,
                  transactions: _localTransactions,
                  accounts: _localAccounts,
                  onChanged: _reloadLocalData,
                )
              : _LocalTransactionsPage(
                  candidates: _localCandidates,
                  store: _localFinance,
                  transactions: _localTransactions,
                  accounts: _localAccounts,
                  onChanged: _reloadLocalData,
                )
          : TransactionsPage(
              api: widget.api,
              data: _data!,
              onRefresh: _reloadDashboard,
            ),
      _AppSection.analytics => _localOnly
          ? _guestMode
              ? _LocalAnalyticsPage(
                  transactions: _localTransactions,
                  recurringPayments: _localRecurringPayments,
                )
              : const _LocalUnavailablePage(
                  title: 'Analytics',
                  message:
                      'Analytics require local confirmed transactions. Capture-test candidates are not counted as financial activity.',
                )
          : AnalyticsPage(data: _data!),
      _AppSection.budgets => _localOnly
          ? _guestMode
              ? _LocalBudgetsPage(
                  store: _localFinance,
                  budgets: _localBudgets,
                  transactions: _localTransactions,
                  recurringPayments: _localRecurringPayments,
                  onChanged: _reloadLocalData,
                )
              : const _LocalUnavailablePage(
                  title: 'Budgets',
                  message:
                      'Budgets are not available in the capture-testing account.',
                )
          : BudgetsPage(
              api: widget.api,
              data: _data!,
              onRefresh: _reloadDashboard,
            ),
      _AppSection.settings => SettingsPage(
          api: widget.api,
          onSignOut: _signOut,
          onSignIn: () => setState(() => _showAuthPage = true),
          onSyncQueued: _syncQueuedCandidates,
          themeMode: widget.themeMode,
          onThemeModeChanged: widget.onThemeModeChanged,
          appearanceError: widget.appearanceError,
          localOnly: _localOnly,
        ),
    };
  }
}

class _LocalModeBanner extends StatelessWidget {
  const _LocalModeBanner();

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        color: const Color(0xFF3B2E18),
        child: const Row(
          children: [
            Icon(Icons.developer_mode_rounded, color: Color(0xFFFFC46B)),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'DEBUG LOCAL TESTING · No server account or synchronization',
                style: TextStyle(
                  color: Color(0xFFFFDDA8),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
}

class _LocalTestingDashboard extends StatelessWidget {
  const _LocalTestingDashboard({
    required this.candidates,
    required this.onOpenInbox,
    required this.onOpenSettings,
    required this.onRefresh,
  });

  final List<NativeCaptureCandidate> candidates;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenSettings;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final pending = candidates
        .where((candidate) =>
            candidate.action == null || candidate.action == 'review_later')
        .length;
    return _SimplePage(
      title: 'Local testing account',
      subtitle: 'A device-only workspace for notification capture testing.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardHeading(
                  title: 'Development mode',
                  trailing: debugLocalAccountId,
                ),
                const SizedBox(height: 12),
                const Text(
                  'This is not a signed-in server account. Captured candidates and review actions stay in encrypted native storage on this device. No balances or server transactions are loaded or invented.',
                  style: TextStyle(color: _muted, fontSize: 12, height: 1.5),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _LocalMetric(
                        label: 'Local candidates',
                        value: '${candidates.length}',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _LocalMetric(
                        label: 'Need review',
                        value: '$pending',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardHeading(
                  title: 'Capture testing',
                  trailing: 'LOCAL ONLY',
                ),
                const SizedBox(height: 8),
                const Text(
                  'Enable notification access and review notifications from Settings. Supported events are parsed and stored locally by Android.',
                  style: TextStyle(color: _muted, fontSize: 12, height: 1.45),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 9,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: onOpenInbox,
                      icon: const Icon(Icons.fact_check_rounded),
                      label: const Text('Review candidates'),
                    ),
                    OutlinedButton.icon(
                      onPressed: onOpenSettings,
                      icon: const Icon(Icons.tune_rounded),
                      label: const Text('Notification settings'),
                    ),
                    TextButton.icon(
                      onPressed: onRefresh,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const _PanelCard(
            child: Row(
              children: [
                Icon(Icons.cloud_off_rounded, color: _muted),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Server data is intentionally unavailable in this mode.',
                    style: TextStyle(color: _muted, fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LocalMetric extends StatelessWidget {
  const _LocalMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withAlpha(8),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(label, style: const TextStyle(color: _muted, fontSize: 10)),
          ],
        ),
      );
}

class _LocalGuestDashboard extends StatelessWidget {
  const _LocalGuestDashboard({
    required this.transactions,
    required this.budgets,
    required this.candidates,
    required this.onOpenInbox,
    required this.onOpenTransactions,
    required this.onOpenBudgets,
    required this.onOpenSettings,
    required this.onSignIn,
    required this.onRefresh,
  });

  final List<Map<String, Object?>> transactions;
  final List<Map<String, Object?>> budgets;
  final List<NativeCaptureCandidate> candidates;
  final VoidCallback onOpenInbox;
  final VoidCallback onOpenTransactions;
  final VoidCallback onOpenBudgets;
  final VoidCallback onOpenSettings;
  final VoidCallback onSignIn;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final monthStart = DateTime.utc(now.year, now.month);
    final monthEnd = DateTime.utc(now.year, now.month + 1);
    final totals = LocalAccounting.totals(
      transactions,
      fromInclusive: monthStart,
      toExclusive: monthEnd,
    );
    final categories = LocalAccounting.categoryExpenses(
      transactions,
      fromInclusive: monthStart,
      toExclusive: monthEnd,
    )..removeWhere((_, amount) => amount <= 0);
    final pending = candidates
        .where((candidate) =>
            candidate.action == null || candidate.action == 'review_later')
        .length;
    final recent = [...transactions]..sort((first, second) =>
        (second['date'] as String).compareTo(first['date'] as String));

    return _SimplePage(
      title:
          'Good ${now.hour < 12 ? 'morning' : now.hour < 17 ? 'afternoon' : 'evening'}',
      subtitle: 'Your money, at a glance · ${now.month}/${now.year}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _AnalyticsMetric(
                  label: 'Income this month',
                  amount: totals.income,
                  color: _emerald,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _AnalyticsMetric(
                  label: 'Expenses this month',
                  amount: totals.expenses,
                  color: const Color(0xFFFF9B87),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _PanelCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const _CardHeading(
                  title: 'SPENDING BY CATEGORY', trailing: 'THIS MONTH'),
              const SizedBox(height: 12),
              if (categories.isEmpty)
                const _EmptyState(
                    icon: Icons.donut_small_rounded,
                    title: 'Your spending map starts here',
                    message:
                        'Confirmed expenses will appear here as they are captured or added.')
              else ...[
                _CategoryDonut(values: categories),
                const SizedBox(height: 8),
                for (final entry in (categories.entries.toList()
                      ..sort((a, b) => b.value.compareTo(a.value)))
                    .take(5))
                  _CategoryLegendRow(
                      name: entry.key,
                      amount: entry.value,
                      total: totals.expenses),
              ],
            ]),
          ),
          const SizedBox(height: 10),
          _PanelCard(
            child: Row(
              children: [
                const Icon(Icons.account_balance_wallet_outlined,
                    color: _emerald),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Net cash flow · ${formatInr(totals.net)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh',
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                        child: Text('Payment review',
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w700))),
                    Text('$pending pending',
                        style: const TextStyle(color: _muted, fontSize: 11)),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Only confirmed transactions affect your totals. Captured alerts stay pending until resolved.',
                  style: TextStyle(color: _muted, fontSize: 11),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: onOpenInbox,
                    child: const Text('Review alerts'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: _CardHeading(
                        title: 'Transactions',
                        trailing: 'LOCAL',
                      ),
                    ),
                    TextButton(
                      onPressed: onOpenTransactions,
                      child: const Text('View all'),
                    ),
                  ],
                ),
                if (recent.isEmpty)
                  const Text(
                    'Add a transaction to begin tracking your finances.',
                    style: TextStyle(color: _muted, fontSize: 11),
                  )
                else
                  for (final item in recent.take(4))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(item['merchant'] as String),
                      subtitle: Text(
                        '${item['categoryName'] ?? 'Other'} · ${item['status']}',
                      ),
                      trailing: Text(
                        '${item['type'] == 'INCOME' ? '+' : '−'}${formatInr((item['amount'] as num).toDouble())}',
                      ),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            onPressed: onOpenBudgets,
            icon: const Icon(Icons.pie_chart_outline_rounded),
            label: Text('${budgets.length} local budget(s)'),
          ),
          TextButton.icon(
              onPressed: onOpenSettings,
              icon: const Icon(Icons.tune_rounded),
              label: const Text('Settings and capture')),
        ],
      ),
    );
  }
}

class _CategoryDonut extends StatelessWidget {
  const _CategoryDonut({required this.values});
  final Map<String, double> values;

  static const _colors = [
    Color(0xFF21A981),
    Color(0xFF4D83D5),
    Color(0xFFF0A64A),
    Color(0xFF9A76D2),
    Color(0xFFE87872),
    Color(0xFF46A9B8),
  ];

  @override
  Widget build(BuildContext context) {
    final positive = values.entries.where((entry) => entry.value > 0).toList();
    final total = positive.fold<double>(0, (sum, entry) => sum + entry.value);
    final slices = positive..sort((a, b) => b.value.compareTo(a.value));
    return SizedBox(
      height: 164,
      child: Stack(alignment: Alignment.center, children: [
        CustomPaint(
            size: const Size(164, 164),
            painter:
                _DonutPainter(slices.map((e) => e.value).toList(), _colors)),
        Column(mainAxisSize: MainAxisSize.min, children: [
          Text(formatInr(total),
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const Text('confirmed spend',
              style: TextStyle(color: _muted, fontSize: 10)),
        ]),
      ]),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.values, this.colors, {this.highlighted = 0});
  final List<double> values;
  final List<Color> colors;
  final int highlighted;
  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold<double>(0, (sum, value) => sum + value);
    if (total <= 0) return;
    final rect = Offset.zero & size;
    var start = -3.141592653589793 / 2;
    for (var i = 0; i < values.length; i++) {
      final sweep = values[i] / total * 2 * 3.141592653589793;
      canvas.drawArc(
          rect.deflate(8),
          start,
          sweep,
          false,
          Paint()
            ..color = colors[i % colors.length]
            ..style = PaintingStyle.stroke
            ..strokeWidth = i == highlighted ? 25 : 18
            ..strokeCap = StrokeCap.round);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.values != values || old.highlighted != highlighted;
}

class _CategoryLegendRow extends StatelessWidget {
  const _CategoryLegendRow(
      {required this.name, required this.amount, required this.total});
  final String name;
  final double amount;
  final double total;
  @override
  Widget build(BuildContext context) {
    final pct = total <= 0 ? 0 : (amount / total * 100).round();
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          const Icon(Icons.circle, size: 9, color: _emerald),
          const SizedBox(width: 9),
          Expanded(child: Text(name, style: const TextStyle(fontSize: 12))),
          Text('$pct%', style: const TextStyle(color: _muted, fontSize: 11)),
          const SizedBox(width: 12),
          Text(formatInr(amount),
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ]));
  }
}

class _InteractiveCategoryDonut extends StatefulWidget {
  const _InteractiveCategoryDonut(
      {required this.values, this.previous = const {}});
  final Map<String, double> values;
  final Map<String, double> previous;

  @override
  State<_InteractiveCategoryDonut> createState() =>
      _InteractiveCategoryDonutState();
}

class _InteractiveCategoryDonutState extends State<_InteractiveCategoryDonut> {
  int _selected = 0;
  static const _colors = [
    Color(0xFF21A981),
    Color(0xFF4D83D5),
    Color(0xFFF0A64A),
    Color(0xFF9A76D2),
    Color(0xFFE87872),
    Color(0xFF46A9B8)
  ];
  @override
  Widget build(BuildContext context) {
    final entries = widget.values.entries
        .where((entry) => entry.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (entries.isEmpty) return const SizedBox.shrink();
    final total = entries.fold<double>(0, (s, e) => s + e.value);
    final index = _selected.clamp(0, entries.length - 1);
    final selected = entries[index];
    return Column(children: [
      SizedBox(
          height: 180,
          child: Stack(alignment: Alignment.center, children: [
            CustomPaint(
                size: const Size(180, 180),
                painter: _DonutPainter(
                    entries.map((e) => e.value).toList(), _colors,
                    highlighted: index)),
            Column(mainAxisSize: MainAxisSize.min, children: [
              Text(formatInr(selected.value),
                  style: const TextStyle(
                      fontSize: 19, fontWeight: FontWeight.w800)),
              Text(
                  '${selected.key} · ${total <= 0 ? 0 : (selected.value / total * 100).round()}%',
                  style: const TextStyle(color: _muted, fontSize: 11))
            ]),
          ])),
      for (var i = 0; i < entries.length; i++)
        InkWell(
            onTap: () => setState(() => _selected = i),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                          color: _colors[i % _colors.length],
                          shape: BoxShape.circle)),
                  const SizedBox(width: 9),
                  Expanded(
                      child: Text(entries[i].key,
                          style: const TextStyle(fontSize: 12))),
                  Text(
                      '${total <= 0 ? 0 : (entries[i].value / total * 100).round()}%',
                      style: const TextStyle(color: _muted, fontSize: 10)),
                  const SizedBox(width: 8),
                  Text(formatInr(entries[i].value),
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 12)),
                  const SizedBox(width: 5),
                  Text(
                      widget.previous.containsKey(entries[i].key)
                          ? 'vs ${formatInr(widget.previous[entries[i].key]!)}'
                          : 'No prior data',
                      style: const TextStyle(color: _muted, fontSize: 9))
                ]))),
    ]);
  }
}

class _CashFlowChart extends StatefulWidget {
  const _CashFlowChart(
      {required this.transactions, required this.start, required this.end});
  final List<Map<String, Object?>> transactions;
  final DateTime start;
  final DateTime end;
  @override
  State<_CashFlowChart> createState() => _CashFlowChartState();
}

class _CashFlowChartState extends State<_CashFlowChart> {
  int _selected = 0;
  @override
  Widget build(BuildContext context) {
    final span = widget.end.difference(widget.start).inDays.clamp(1, 366);
    final unit = span <= 8
        ? 'day'
        : span <= 120
            ? 'week'
            : 'month';
    final count = unit == 'day'
        ? span
        : unit == 'week'
            ? ((span + 6) ~/ 7)
            : ((widget.end.year - widget.start.year) * 12 +
                    widget.end.month -
                    widget.start.month +
                    1)
                .clamp(1, 12);
    final points = <({String label, double income, double expenses})>[];
    for (var i = 0; i < count; i++) {
      final a = unit == 'day'
          ? widget.start.add(Duration(days: i))
          : unit == 'week'
              ? widget.start.add(Duration(days: i * 7))
              : DateTime(widget.start.year, widget.start.month + i);
      final b = unit == 'day'
          ? a.add(const Duration(days: 1))
          : unit == 'week'
              ? a.add(const Duration(days: 7))
              : DateTime(a.year, a.month + 1);
      final lo = a.isBefore(widget.start) ? widget.start : a;
      final hi = b.isAfter(widget.end) ? widget.end : b;
      final sums = LocalAccounting.totals(widget.transactions,
          fromInclusive: lo.toUtc(), toExclusive: hi.toUtc());
      points.add((
        label: unit == 'month'
            ? '${a.month}'
            : unit == 'week'
                ? 'W${i + 1}'
                : '${a.day}',
        income: sums.income,
        expenses: sums.expenses
      ));
    }
    final idx = _selected.clamp(0, points.length - 1);
    final p = points[idx];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Expanded(
            child: Text('Selected period',
                style: TextStyle(color: _muted, fontSize: 10))),
        Text('${p.label} · ${formatInr(p.income - p.expenses)} net',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11))
      ]),
      const SizedBox(height: 8),
      SizedBox(
          height: 145,
          width: double.infinity,
          child: GestureDetector(
              onTapDown: (d) {
                final w = MediaQuery.sizeOf(context).width - 92;
                setState(() => _selected =
                    ((d.localPosition.dx / w) * points.length)
                        .floor()
                        .clamp(0, points.length - 1));
              },
              child: CustomPaint(
                  painter: _CashFlowPainter(
                      points.map((e) => e.income).toList(),
                      points.map((e) => e.expenses).toList(),
                      _selected)))),
      Row(children: [
        const Icon(Icons.circle, size: 8, color: _emerald),
        const SizedBox(width: 5),
        const Text('Income', style: TextStyle(fontSize: 10, color: _muted)),
        const SizedBox(width: 14),
        const Icon(Icons.circle, size: 8, color: Color(0xFFFF9B87)),
        const SizedBox(width: 5),
        const Text('Expenses', style: TextStyle(fontSize: 10, color: _muted)),
        const Spacer(),
        Text(
            unit == 'day'
                ? 'Daily'
                : unit == 'week'
                    ? 'Weekly'
                    : 'Monthly',
            style: const TextStyle(fontSize: 10, color: _muted))
      ]),
    ]);
  }
}

class _CashFlowPainter extends CustomPainter {
  _CashFlowPainter(this.income, this.expenses, this.selected);
  final List<double> income, expenses;
  final int selected;
  @override
  void paint(Canvas canvas, Size size) {
    if (income.isEmpty) return;
    const left = 4.0, right = 4.0, top = 8.0, bottom = 20.0;
    final chart =
        Rect.fromLTRB(left, top, size.width - right, size.height - bottom);
    final maxPositive =
        [...income, ...expenses].fold<double>(0, (a, b) => a > b ? a : b);
    final maxNegative =
        [...income, ...expenses].fold<double>(0, (a, b) => a < b ? a : b).abs();
    final scale = (maxPositive + maxNegative) <= 0
        ? 1
        : (maxPositive + maxNegative) * 1.15;
    final zeroY = chart.top + chart.height * (maxNegative / scale * 1.15);
    final grid = Paint()
      ..color = const Color(0x22182A3A)
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = chart.top + chart.height * i / 3;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), grid);
    }
    canvas.drawLine(
        Offset(chart.left, zeroY),
        Offset(chart.right, zeroY),
        Paint()
          ..color = const Color(0x553D5264)
          ..strokeWidth = 1.2);
    final group = chart.width / income.length;
    final bw = (group * .27).clamp(2.0, 12.0);
    for (var i = 0; i < income.length; i++) {
      final x = chart.left + group * (i + .5);
      final ih = chart.height * income[i].abs() / scale;
      final eh = chart.height * expenses[i].abs() / scale;
      if (i == selected) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(
                    chart.left + group * i, chart.top, group, chart.height),
                const Radius.circular(7)),
            Paint()..color = const Color(0x1021A981));
      }
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(
                  x - bw - 1, income[i] >= 0 ? zeroY - ih : zeroY, bw, ih),
              const Radius.circular(4)),
          Paint()..color = _emerald);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(
                  x + 1, expenses[i] >= 0 ? zeroY - eh : zeroY, bw, eh),
              const Radius.circular(4)),
          Paint()..color = const Color(0xFFFF9B87));
    }
  }

  @override
  bool shouldRepaint(covariant _CashFlowPainter old) =>
      old.income != income ||
      old.expenses != expenses ||
      old.selected != selected;
}

class _LocalReviewInbox extends StatelessWidget {
  const _LocalReviewInbox({
    required this.candidates,
    required this.transactions,
    required this.onAction,
    required this.onRefresh,
  });

  final List<NativeCaptureCandidate> candidates;
  final List<Map<String, Object?>> transactions;
  final Future<void> Function(NativeCaptureCandidate candidate, String action,
      {Map<String, Object?>? corrections}) onAction;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return _SimplePage(
      title: 'Local review inbox',
      subtitle:
          'Actions are saved on this device and are never server-confirmed.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onRefresh,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Refresh candidates'),
            ),
          ),
          if (candidates.isEmpty)
            const _EmptyState(
              icon: Icons.notifications_none_rounded,
              title: 'No local candidates',
              message:
                  'Enable notification access and send a supported synthetic test event to populate this inbox.',
            )
          else
            for (final candidate in candidates) ...[
              _LocalCandidateCard(
                candidate: candidate,
                transactions: transactions,
                onAction: onAction,
              ),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }
}

class _LocalCandidateCard extends StatelessWidget {
  const _LocalCandidateCard({
    required this.candidate,
    required this.transactions,
    required this.onAction,
  });

  final NativeCaptureCandidate candidate;
  final List<Map<String, Object?>> transactions;
  final Future<void> Function(NativeCaptureCandidate candidate, String action,
      {Map<String, Object?>? corrections}) onAction;

  Future<void> _correctAdjustment(BuildContext context) async {
    final classification = candidate.candidate['classification'] ??
        (candidate.alertKind == 'REFUND' ? 'REFUND' : 'REVERSAL');
    final originals = transactions.where((row) {
      if (row['status'] != 'CONFIRMED' ||
          (row['classification'] ?? 'PAYMENT') != 'PAYMENT' ||
          (classification == 'REFUND' && row['type'] != 'EXPENSE')) {
        return false;
      }
      final linked = LocalAccounting.confirmed(transactions).where(
        (adjustment) => adjustment['reversalOfId'] == row['id'],
      );
      final appliedPaise = linked.fold<int>(
        0,
        (sum, adjustment) =>
            sum + (((adjustment['amount'] as num) * 100).round()),
      );
      final originalPaise = ((row['amount'] as num?) ?? 0) * 100;
      final hasReversal = linked.any(
        (adjustment) => adjustment['classification'] == 'REVERSAL',
      );
      return !hasReversal && appliedPaise < originalPaise;
    });
    final selected = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (context) {
        String? originalId = candidate.candidate['reversalOfId'] as String?;
        return StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
                  title: const Text('Link adjustment'),
                  content: DropdownButtonFormField<String>(
                    initialValue:
                        originals.any((row) => row['id'] == originalId)
                            ? originalId
                            : null,
                    decoration:
                        const InputDecoration(labelText: 'Original payment'),
                    items: [
                      for (final original in originals)
                        DropdownMenuItem<String>(
                          value: original['id'] as String,
                          child: Text(
                            '${original['merchant']} · ${formatInr((original['amount'] as num).toDouble())}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => originalId = value),
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel')),
                    FilledButton(
                      onPressed: originalId == null
                          ? null
                          : () => Navigator.pop(context, {
                                'classification': classification,
                                'type': classification == 'REFUND'
                                    ? 'INCOME'
                                    : originals.firstWhere((row) =>
                                        row['id'] == originalId)['type'],
                                'reversalOfId': originalId,
                              }),
                      child: const Text('Save link'),
                    ),
                  ],
                ));
      },
    );
    if (selected != null) {
      await onAction(candidate, 'correct', corrections: selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final amount = candidate.candidate['amount'] as num?;
    final merchant =
        candidate.candidate['merchant'] as String? ?? 'Merchant unclear';
    final direction = switch (candidate.candidate['type']) {
      'INCOME' => 'Income',
      'EXPENSE' => 'Expense',
      _ => 'Direction unclear',
    };
    final alertLabel = switch (candidate.alertKind) {
      'REFUND' => 'Refund',
      'REVERSAL' => 'Reversal',
      _ => candidate.isBankSms ? 'Bank SMS alert' : 'Payment alert',
    };
    final action = candidate.action;
    final automaticConfirmation = candidate.state == 'AUTO_CONFIRMED_LOCAL' ||
        candidate.state == 'AUTO_CONFIRMED_PENDING_SYNC';
    final canReview =
        !automaticConfirmation && (action == null || action == 'review_later');
    final actionLabel = switch (action) {
      'confirm' => 'Confirmed locally — not sent to server',
      'reject' => 'Rejected locally — not sent to server',
      'review_later' => 'Review later saved locally — reminder remains active',
      _ when automaticConfirmation =>
        'Auto-confirmed locally — not sent to server',
      _ when candidate.confidence == 'LOW' =>
        'Held for review — not synchronized',
      _ => 'Pending local review — not synchronized',
    };
    return _PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  merchant,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 8),
              if (amount != null)
                Text(
                  '${direction == 'Income' ? '+' : direction == 'Expense' ? '−' : ''}${formatInr(amount.toDouble())}',
                  style: const TextStyle(
                    color: _emerald,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            '$alertLabel · $direction · ${candidate.confidence} confidence · ${candidate.possibleDuplicate ? 'Possible duplicate' : 'Unique event'}',
            style: const TextStyle(color: _muted, fontSize: 10),
          ),
          const SizedBox(height: 8),
          Text(actionLabel,
              style: const TextStyle(color: Color(0xFFFFDDA8), fontSize: 11)),
          if (candidate.confidence == 'LOW' ||
              candidate.possibleDuplicate ||
              automaticConfirmation) ...[
            const SizedBox(height: 6),
            Text(
              candidate.confidenceReason.replaceAll('_', ' '),
              style: const TextStyle(color: _muted, fontSize: 10),
            ),
          ],
          if (canReview) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (candidate.confidence != 'LOW')
                  FilledButton.tonal(
                    onPressed: () => onAction(candidate, 'confirm'),
                    child: const Text('Confirm locally'),
                  ),
                OutlinedButton(
                  onPressed: () => onAction(candidate, 'reject'),
                  child: const Text('Reject locally'),
                ),
                TextButton(
                  onPressed: () => onAction(candidate, 'review_later'),
                  child: const Text('Review later'),
                ),
                if (candidate.alertKind == 'REFUND' ||
                    candidate.alertKind == 'REVERSAL')
                  TextButton.icon(
                    onPressed: () => _correctAdjustment(context),
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: const Text('Link original'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LocalTransactionsPage extends StatefulWidget {
  const _LocalTransactionsPage({
    required this.store,
    required this.transactions,
    required this.accounts,
    required this.onChanged,
    this.candidates = const [],
  });

  final LocalFinanceStore store;
  final List<Map<String, Object?>> transactions;
  final List<Map<String, Object?>> accounts;
  final List<NativeCaptureCandidate> candidates;
  final Future<void> Function() onChanged;

  @override
  State<_LocalTransactionsPage> createState() => _LocalTransactionsPageState();
}

class _LocalTransactionsPageState extends State<_LocalTransactionsPage> {
  final TextEditingController _searchController = TextEditingController();
  bool _working = false;
  String? _error;
  String _search = '';
  String _typeFilter = 'All types';
  String _categoryFilter = 'All categories';
  String _accountFilter = 'All accounts';
  String _statusFilter = 'All statuses';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Map<String, Object?>> _filterTransactions(
      List<Map<String, Object?>> records) {
    final query = _search.trim().toLowerCase();
    return records.where((r) {
      final name =
          '${r['merchant'] ?? ''} ${r['categoryName'] ?? ''} ${r['description'] ?? ''}'
              .toLowerCase();
      if (query.isNotEmpty && !name.contains(query)) {
        return false;
      }
      if (_categoryFilter != 'All categories' &&
          r['categoryName'] != _categoryFilter) {
        return false;
      }
      if (_accountFilter != 'All accounts' &&
          r['sourceAccountId'] != _accountFilter &&
          r['destinationAccountId'] != _accountFilter &&
          r['accountId'] != _accountFilter) {
        return false;
      }
      final classification = r['classification'] ?? 'PAYMENT';
      final kind = classification == 'TRANSFER'
          ? 'Transfer'
          : classification == 'REFUND'
              ? 'Refund'
              : classification == 'REVERSAL'
                  ? 'Reversal'
                  : r['type'] == 'INCOME'
                      ? 'Income'
                      : 'Expense';
      if (_typeFilter != 'All types' && kind != _typeFilter) {
        return false;
      }
      if (_statusFilter != 'All statuses' &&
          r['status'] != _statusFilter.toUpperCase()) {
        return false;
      }
      return true;
    }).toList();
  }

  String _accountName(Object? id) =>
      widget.accounts
          .where((account) => account['id'] == id)
          .map((account) => account['name'] as String)
          .firstOrNull ??
      'Account unavailable';

  String _purposeLabel(Object? purpose) => switch (purpose) {
        'PERSONAL' => 'Personal',
        'BILL_SPLIT' => 'Bill split',
        'SAVINGS' => 'Savings',
        'INVESTMENT' => 'Investment',
        'DEBT_PAYMENT' => 'Debt payment',
        'OTHER' => 'Other',
        _ => 'Purpose unavailable',
      };

  Future<void> _showDetails(Map<String, Object?> record) async {
    final classification = record['classification'] ?? 'PAYMENT';
    final isTransfer = classification == 'TRANSFER';
    final date = DateTime.tryParse(record['date'] as String? ?? '');
    final description = record['description'] as String?;
    final details = <Widget>[
      if (isTransfer) ...[
        Text('From · ${_accountName(record['sourceAccountId'])}'),
        const SizedBox(height: 8),
        Text('To · ${_accountName(record['destinationAccountId'])}'),
        const SizedBox(height: 8),
        Text('Purpose · ${_purposeLabel(record['transferPurpose'])}'),
      ] else ...[
        Text('Merchant or source · ${record['merchant']}'),
        const SizedBox(height: 8),
        Text('Category · ${record['categoryName'] ?? 'Other'}'),
        const SizedBox(height: 8),
        Text(
            'Account · ${record['accountId'] == null ? 'Unknown' : _accountName(record['accountId'])}'),
      ],
      if (description != null && description.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Note · $description'),
      ],
      if (date != null) ...[
        const SizedBox(height: 8),
        Text('Date · ${date.day}/${date.month}/${date.year}'),
      ],
      const SizedBox(height: 8),
      Text('Status · ${record['status']}'),
      if (record['confidence'] case final String confidence) ...[
        const SizedBox(height: 8),
        Text(
            'Capture confidence · $confidence${record['confidenceReason'] == null ? '' : ' · ${(record['confidenceReason'] as String).replaceAll('_', ' ')}'}'),
      ],
      if (record['sourceKind'] case final String sourceKind) ...[
        const SizedBox(height: 8),
        Text('Captured from · $sourceKind'),
      ],
      if (record['possibleDuplicate'] == true) ...[
        const SizedBox(height: 8),
        const Text(
            'Duplicate warning · compare this record with existing activity.'),
      ],
      if (record['reversalOfId'] case final String originalId) ...[
        const SizedBox(height: 8),
        Text('Linked original · $originalId'),
      ],
    ];
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(isTransfer
            ? 'Internal transfer · ${formatInr((record['amount'] as num).toDouble())}'
            : '${_classificationLabel(classification as String)} · ${formatInr((record['amount'] as num).toDouble())}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: details,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _edit({Map<String, Object?>? record}) async {
    final categoryId = record?['categoryId'] as String?;
    final date =
        DateTime.tryParse(record?['date'] as String? ?? '') ?? DateTime.now();
    final transaction = record == null
        ? null
        : RecentTransaction(
            id: record['id'] as String,
            merchant: record['merchant'] as String,
            category: widget.store.categories
                    .where((category) => category.id == categoryId)
                    .map((category) => category.name)
                    .firstOrNull ??
                'Other',
            categoryId: categoryId,
            amount: (record['amount'] as num).toDouble(),
            isIncome: record['type'] == 'INCOME',
            dateLabel: '${date.day}/${date.month}/${date.year}',
            date: date,
            icon: Icons.receipt_long_rounded,
            color: 0xFF57D6A0,
            classification: record['classification'] as String? ?? 'PAYMENT',
            sourceAccountId: record['sourceAccountId'] as String?,
            destinationAccountId: record['destinationAccountId'] as String?,
            transferPurpose: record['transferPurpose'] as String?,
            reversalOfId: record['reversalOfId'] as String?,
            accountId: record['accountId'] as String?,
          );
    final existingTransactions = widget.transactions
        .where((item) => item['status'] == 'CONFIRMED')
        .map((item) {
      final itemDate =
          DateTime.tryParse(item['date'] as String? ?? '') ?? DateTime.now();
      return RecentTransaction(
        id: item['id'] as String,
        merchant: item['merchant'] as String,
        category: item['categoryName'] as String? ?? 'Other',
        amount: (item['amount'] as num).toDouble(),
        isIncome: item['type'] == 'INCOME',
        dateLabel: '',
        date: itemDate,
        icon: Icons.receipt_long_rounded,
        color: 0xFF57D6A0,
        classification: item['classification'] as String? ?? 'PAYMENT',
      );
    }).toList();
    final draft = await showModalBottomSheet<_TransactionDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _TransactionEditorSheet(
        categories: widget.store.categories,
        accounts: widget.accounts
            .map((item) => FinancialAccount(
                  id: item['id'] as String,
                  name: item['name'] as String,
                  accountType: item['accountType'] as String,
                ))
            .toList(),
        existingTransactions: existingTransactions,
        transaction: transaction,
      ),
    );
    if (draft == null || !mounted) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final category = widget.store.categories
          .where((item) => item.id == draft.categoryId)
          .firstOrNull;
      await widget.store.saveTransaction({
        ...?record,
        'id': record?['id'] ??
            'local:transaction:${DateTime.now().microsecondsSinceEpoch}',
        'merchant': draft.merchant,
        'amount': draft.amount,
        'type': draft.isIncome ? 'INCOME' : 'EXPENSE',
        'classification': draft.classification,
        'date': draft.date.toUtc().toIso8601String(),
        'categoryId': draft.categoryId,
        'categoryName': category?.name ?? 'Other',
        'status': 'CONFIRMED',
        'sourceKind': 'MANUAL',
        'manualOverride': true,
        'manualOverrideAt': DateTime.now().toUtc().toIso8601String(),
        'manualOverrideFields': const [
          'merchant',
          'amount',
          'type',
          'classification',
          'date',
          'categoryId',
          'accountId',
        ],
        'alertKind': record?['alertKind'] ?? 'TRANSACTION',
        'description': draft.description,
        'sourceAccountId': draft.sourceAccountId,
        'destinationAccountId': draft.destinationAccountId,
        'transferPurpose': draft.transferPurpose,
        'reversalOfId': draft.reversalOfId,
        'accountId': draft.accountId,
      });
      await widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(record == null
                  ? 'Transaction saved locally.'
                  : 'Transaction updated locally.')),
        );
      }
    } on PlatformException {
      if (mounted) {
        setState(() => _error = 'Could not save the local transaction.');
      }
    } on ArgumentError {
      if (mounted) {
        setState(() => _error = 'Transaction details are invalid.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _addAccount() async {
    await _editAccount();
  }

  Future<void> _editAccount({Map<String, Object?>? account}) async {
    final draft = await showDialog<_FinancialAccountDraft>(
      context: context,
      builder: (context) => _FinancialAccountEditorDialog(
        account: account == null
            ? null
            : FinancialAccount(
                id: account['id'] as String,
                name: account['name'] as String,
                accountType: account['accountType'] as String,
                openingBalance: account['openingBalance'] is num
                    ? (account['openingBalance'] as num).toDouble()
                    : null,
                openingBalanceDate: DateTime.tryParse(
                    account['openingBalanceDate'] as String? ?? ''),
              ),
      ),
    );
    if (draft == null || !mounted) return;
    try {
      await widget.store.saveFinancialAccount({
        ...?account,
        'id': account?['id'] ??
            'local:account:${DateTime.now().microsecondsSinceEpoch}',
        'name': draft.name,
        'accountType': draft.accountType,
        'openingBalanceKnown': draft.openingBalance != null,
        if (draft.openingBalance != null) ...{
          'openingBalance': draft.openingBalance,
          'openingBalanceDate':
              draft.openingBalanceDate!.toUtc().toIso8601String(),
        },
      });
      await widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(account == null
              ? 'Account saved on this device.'
              : 'Account updated on this device.'),
        ));
      }
    } on PlatformException {
      if (mounted) setState(() => _error = 'Could not save the local account.');
    } on ArgumentError {
      if (mounted) setState(() => _error = 'Account details are invalid.');
    }
  }

  Future<void> _deleteAccount(Map<String, Object?> account) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete account?'),
        content: Text(
          'Delete ${account['name']}? Any account used by a transfer must remain until that transfer is resolved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    try {
      await widget.store.deleteFinancialAccount(account['id'] as String);
      await widget.onChanged();
    } on PlatformException {
      if (mounted) setState(() => _error = 'Could not delete this account.');
    } on StateError {
      if (mounted) {
        setState(() => _error =
            'This account is linked to recorded activity. Reassign or resolve that activity first.');
      }
    }
  }

  Future<void> _showAccountHistory(Map<String, Object?> account) async {
    final id = account['id'];
    final activity = widget.transactions.where((transaction) =>
        transaction['accountId'] == id ||
        transaction['sourceAccountId'] == id ||
        transaction['destinationAccountId'] == id);
    final ledger = LocalAccounting.accountLedger(account, widget.transactions);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${account['name']} · account activity'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ledger.balance == null
                  ? (ledger.openingBalanceMissing
                      ? 'Balance unavailable · add a known opening balance to calculate it.'
                      : 'Balance unavailable · some confirmed activity has no account attribution.')
                  : 'Available balance · ${formatInr(ledger.balance!)}'),
              const SizedBox(height: 10),
              Text('Recorded account income · ${formatInr(ledger.income)}'),
              Text('Recorded account expenses · ${formatInr(ledger.expenses)}'),
              const Divider(height: 20),
              if (activity.isEmpty)
                const Text('No account activity is recorded.')
              else
                SizedBox(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final transfer in activity) ...[
                          Text(
                            transfer['classification'] == 'TRANSFER'
                                ? '${_accountName(transfer['sourceAccountId'])} → ${_accountName(transfer['destinationAccountId'])}'
                                : '${transfer['merchant']} · ${transfer['type']}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            '${formatInr((transfer['amount'] as num).toDouble())} · ${transfer['classification'] == 'TRANSFER' ? _purposeLabel(transfer['transferPurpose']) : (transfer['categoryName'] ?? 'Other')} · ${transfer['status']}',
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(Map<String, Object?> record) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete transaction?'),
        content: const Text('This removes the transaction from this device.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    try {
      await widget.store.deleteTransaction(record['id'] as String);
      await widget.onChanged();
    } on PlatformException {
      if (mounted) {
        setState(() => _error = 'Could not delete the local transaction.');
      }
    } on StateError {
      if (mounted) {
        setState(() => _error = 'This transaction was already removed.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final transactions = [...widget.transactions]..sort((first, second) =>
        (second['date'] as String).compareTo(first['date'] as String));
    final visible = _filterTransactions(transactions);
    final visibleTotals = LocalAccounting.totals(visible);
    final pending = widget.candidates
        .where((candidate) =>
            candidate.action == null || candidate.action == 'review_later')
        .length;
    return _SimplePage(
      title: 'Transactions',
      subtitle: 'Private records stored on this device.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: _working ? null : () => _edit(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add transaction'),
          ),
          OutlinedButton.icon(
            onPressed: _working ? null : _addAccount,
            icon: const Icon(Icons.account_balance_wallet_outlined),
            label: const Text('Add account'),
          ),
          if (widget.accounts.isNotEmpty) ...[
            const SizedBox(height: 10),
            const _CardHeading(title: 'Accounts', trailing: 'LOCAL'),
            for (final account in widget.accounts)
              _PanelCard(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () => _showAccountHistory(account),
                  title: Text(account['name'] as String),
                  subtitle: Text(
                    '${account['accountType']} · Tap to view recorded transfers',
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) {
                      if (action == 'edit') {
                        unawaited(_editAccount(account: account));
                      } else if (action == 'delete') {
                        unawaited(_deleteAccount(account));
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ),
              ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          if (pending > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('$pending captured alert(s) still need review.',
                  style: const TextStyle(color: _muted, fontSize: 11)),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search merchant, category or note',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _search.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _search = '');
                      }),
              filled: true,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                  borderSide: BorderSide.none),
            ),
            onChanged: (value) => setState(() => _search = value),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            _LedgerFilter<String>(
                value: _typeFilter,
                values: const [
                  'All types',
                  'Income',
                  'Expense',
                  'Transfer',
                  'Refund',
                  'Reversal'
                ],
                label: 'Type',
                onChanged: (v) => setState(() => _typeFilter = v)),
            _LedgerFilter<String>(
                value: _statusFilter,
                values: const [
                  'All statuses',
                  'CONFIRMED',
                  'NEEDS_REVIEW',
                  'REJECTED'
                ],
                display: (v) => v == 'NEEDS_REVIEW'
                    ? 'Needs review'
                    : v == 'All statuses'
                        ? v
                        : v.toLowerCase(),
                label: 'Status',
                onChanged: (v) => setState(() => _statusFilter = v)),
            _LedgerFilter<String>(
                value: _categoryFilter,
                values: [
                  'All categories',
                  ...widget.store.categories.map((c) => c.name)
                ],
                label: 'Category',
                onChanged: (v) => setState(() => _categoryFilter = v)),
            if (widget.accounts.isNotEmpty)
              _LedgerFilter<String>(
                  value: _accountFilter,
                  values: [
                    'All accounts',
                    ...widget.accounts.map((a) => a['id'] as String)
                  ],
                  label: 'Account',
                  display: (v) => v == 'All accounts' ? v : _accountName(v),
                  onChanged: (v) => setState(() => _accountFilter = v)),
          ]),
          const SizedBox(height: 10),
          _PanelCard(
              child: Row(children: [
            Expanded(
                child: Text('${visible.length} records',
                    style: const TextStyle(fontWeight: FontWeight.w700))),
            Text(
                '${formatInr(visibleTotals.income)} in · ${formatInr(visibleTotals.expenses)} out',
                style: const TextStyle(color: _muted, fontSize: 10))
          ])),
          const SizedBox(height: 8),
          if (visible.isEmpty)
            const _PanelCard(
              child: _EmptyState(
                icon: Icons.receipt_long_rounded,
                title: 'No matching transactions',
                message:
                    'Adjust your search or filters, add a transaction, or review captured payment alerts.',
              ),
            )
          else
            for (var i = 0; i < visible.length; i++) ...[
              if (i == 0 ||
                  _differentLedgerDay(visible[i - 1]['date'] as String?,
                      visible[i]['date'] as String?))
                Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 5),
                    child: Text(
                        _ledgerDateLabel(visible[i]['date'] as String? ?? ''),
                        style: const TextStyle(
                            color: _muted,
                            fontSize: 11,
                            fontWeight: FontWeight.w700))),
              Builder(builder: (context) {
                final record = visible[i];
                return _PanelCard(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: () => _showDetails(record),
                    leading: CircleAvatar(
                        backgroundColor: _emerald.withAlpha(25),
                        child: Icon(
                            record['classification'] == 'TRANSFER'
                                ? Icons.swap_horiz_rounded
                                : record['type'] == 'INCOME'
                                    ? Icons.south_west_rounded
                                    : Icons.north_east_rounded,
                            color: record['type'] == 'INCOME'
                                ? _emerald
                                : Theme.of(context).colorScheme.primary,
                            size: 18)),
                    title: Text(
                        record['classification'] == 'TRANSFER'
                            ? 'Internal transfer'
                            : record['merchant'] as String,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    subtitle: Text(_localTransactionSubtitle(
                        record, _accountName, _purposeLabel)),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                                '${_localTransactionAmountPrefix(record)}${formatInr((record['amount'] as num).toDouble())}',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: record['type'] == 'INCOME'
                                        ? _emerald
                                        : null)),
                            Text('${record['status']}',
                                style:
                                    const TextStyle(color: _muted, fontSize: 9))
                          ]),
                      PopupMenuButton<String>(
                          onSelected: (value) {
                            if (value == 'edit') {
                              unawaited(_edit(record: record));
                            }
                            if (value == 'delete') {
                              unawaited(_delete(record));
                            }
                          },
                          itemBuilder: (context) => const [
                                PopupMenuItem(
                                    value: 'edit', child: Text('Edit')),
                                PopupMenuItem(
                                    value: 'delete', child: Text('Delete'))
                              ])
                    ]),
                    onLongPress: () => _showDetails(record),
                    titleAlignment: ListTileTitleAlignment.center,
                    isThreeLine: true,
                    // Edit and delete remain available from the row menu.
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                );
              }),
            ],
        ],
      ),
    );
  }
}

class _LedgerFilter<T> extends StatelessWidget {
  const _LedgerFilter(
      {required this.value,
      required this.values,
      required this.label,
      required this.onChanged,
      this.display});
  final T value;
  final List<T> values;
  final String label;
  final ValueChanged<T> onChanged;
  final String Function(T)? display;
  @override
  Widget build(BuildContext context) => DropdownButton<T>(
        value: value,
        underline: const SizedBox.shrink(),
        borderRadius: BorderRadius.circular(14),
        items: values
            .map((v) => DropdownMenuItem<T>(
                value: v,
                child: Text(display?.call(v) ?? v.toString(),
                    overflow: TextOverflow.ellipsis)))
            .toList(),
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
        hint: Text(label),
      );
}

bool _differentLedgerDay(String? first, String? second) {
  final a = DateTime.tryParse(first ?? '')?.toLocal();
  final b = DateTime.tryParse(second ?? '')?.toLocal();
  if (a == null || b == null) return a != b;
  return a.year != b.year || a.month != b.month || a.day != b.day;
}

String _ledgerDateLabel(String value) {
  final date = DateTime.tryParse(value)?.toLocal();
  if (date == null) return 'Date unavailable';
  final today = DateTime.now();
  if (date.year == today.year &&
      date.month == today.month &&
      date.day == today.day) {
    return 'Today';
  }
  final yesterday = today.subtract(const Duration(days: 1));
  if (date.year == yesterday.year &&
      date.month == yesterday.month &&
      date.day == yesterday.day) {
    return 'Yesterday';
  }
  return '${date.day}/${date.month}/${date.year}';
}

class _SectionInfo {
  const _SectionInfo(this.label, this.icon);

  final String label;
  final IconData icon;
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.info,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final _SectionInfo info;
  final bool selected;
  final int? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
      child: Material(
        color: selected ? _emerald.withAlpha(22) : Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Icon(
                  info.icon,
                  size: 19,
                  color: selected
                      ? _emerald
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    info.label,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (badge != null) _CountBadge(count: badge!, compact: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DashboardPage extends StatelessWidget {
  const DashboardPage({
    required this.data,
    required this.onOpenInbox,
    super.key,
  });

  final DashboardData data;
  final VoidCallback onOpenInbox;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1120;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageHeader(
          title: 'Your dashboard',
          subtitle: 'Confirmed account activity at a glance.',
          trailing: const _EnvironmentTag(),
        ),
        const SizedBox(height: 22),
        _SummaryCards(data: data),
        const SizedBox(height: 20),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: _SpendingCard(data: data)),
              const SizedBox(width: 16),
              Expanded(
                flex: 4,
                child: _ReviewCard(
                  count: data.pendingReviews,
                  onOpenInbox: onOpenInbox,
                ),
              ),
            ],
          )
        else ...[
          _ReviewCard(count: data.pendingReviews, onOpenInbox: onOpenInbox),
          const SizedBox(height: 16),
          _SpendingCard(data: data),
        ],
        const SizedBox(height: 20),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: _RecentTransactions(data: data)),
              const SizedBox(width: 16),
              Expanded(flex: 4, child: _BudgetCard(budgets: data.budgets)),
            ],
          )
        else ...[
          _BudgetCard(budgets: data.budgets),
          const SizedBox(height: 16),
          _RecentTransactions(data: data),
        ],
      ],
    );

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 12, wide ? 34 : 18, 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: content,
        ),
      ),
    );
  }
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5)),
              const SizedBox(height: 4),
              Text(subtitle,
                  style: const TextStyle(color: _muted, fontSize: 13)),
            ],
          ),
        ),
        if (wide && trailing != null) trailing!,
        if (!wide)
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Theme.of(context).dividerColor),
            ),
            child: Icon(
              Icons.notifications_none_rounded,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              size: 21,
            ),
          ),
      ],
    );
  }
}

class _SummaryCards extends StatelessWidget {
  const _SummaryCards({required this.data});

  final DashboardData data;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _SummaryCard(
            title: 'INCOME THIS MONTH',
            amount: data.monthlyIncome,
            icon: Icons.south_west_rounded,
            color: _emerald,
            note: 'Across all sources',
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _SummaryCard(
            title: 'SPENDING THIS MONTH',
            amount: data.monthlyExpenses,
            icon: Icons.north_east_rounded,
            color: const Color(0xFFFF9B87),
            note: 'Confirmed expenses',
          ),
        ),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.title,
    required this.amount,
    required this.icon,
    required this.color,
    required this.note,
  });

  final String title;
  final double amount;
  final IconData icon;
  final Color color;
  final String note;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 420;
    return Container(
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: _muted,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 14 : 20),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatInr(amount),
              style: TextStyle(
                  fontSize: compact ? 21 : 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7),
            ),
          ),
          const SizedBox(height: 6),
          Text(note, style: const TextStyle(color: _muted, fontSize: 10)),
        ],
      ),
    );
  }
}

class _SpendingCard extends StatelessWidget {
  const _SpendingCard({required this.data});

  final DashboardData data;

  @override
  Widget build(BuildContext context) {
    final visibleTrend = data.trend.length > 7
        ? data.trend.sublist(data.trend.length - 7)
        : data.trend;
    return _PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardHeading(
              title: 'Spending overview', trailing: 'THIS MONTH'),
          const SizedBox(height: 24),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Total outflow',
                      style: TextStyle(color: _muted, fontSize: 11)),
                  const SizedBox(height: 4),
                  Text(formatInr(data.monthlyExpenses),
                      style: const TextStyle(
                          fontSize: 24, fontWeight: FontWeight.w800)),
                ],
              ),
              const Spacer(),
              const Text('Last 7 months',
                  style: TextStyle(color: _muted, fontSize: 10)),
            ],
          ),
          const SizedBox(height: 18),
          _MiniBarChart(
              values: visibleTrend.map((month) => month.expenses).toList()),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final month in visibleTrend)
                _ChartLabel(_monthLabel(month.month)),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniBarChart extends StatelessWidget {
  const _MiniBarChart({required this.values});

  final List<double> values;

  @override
  Widget build(BuildContext context) {
    final maxValue = values.fold<double>(
      0,
      (maximum, value) => value > maximum ? value : maximum,
    );
    if (values.isEmpty || maxValue <= 0) {
      return const SizedBox(
        height: 112,
        child: Center(
          child: Text('Not enough confirmed activity yet',
              style: TextStyle(color: _muted, fontSize: 11)),
        ),
      );
    }
    return SizedBox(
      height: 112,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var index = 0; index < values.length; index++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: FractionallySizedBox(
                  heightFactor:
                      (values[index] / maxValue).clamp(0.08, 1).toDouble(),
                  alignment: Alignment.bottomCenter,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: index == values.length - 1
                          ? _emerald
                          : _emerald.withAlpha(43),
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(6)),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChartLabel extends StatelessWidget {
  const _ChartLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(label, style: const TextStyle(color: _muted, fontSize: 9));
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.count, required this.onOpenInbox});

  final int count;
  final VoidCallback onOpenInbox;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF17362F), Color(0xFF132B30)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _emerald.withAlpha(45)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
                color: _emerald.withAlpha(25),
                borderRadius: BorderRadius.circular(13)),
            child:
                const Icon(Icons.fact_check_rounded, color: _emerald, size: 21),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$count transactions need review',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text('Confirm or correct before they count.',
                    style: TextStyle(color: Color(0xFFAAC6BC), fontSize: 10)),
              ],
            ),
          ),
          Column(
            children: [
              _CountBadge(count: count),
              const SizedBox(height: 8),
              TextButton(
                onPressed: onOpenInbox,
                child: const Text('Review'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecentTransactions extends StatelessWidget {
  const _RecentTransactions({required this.data});

  final DashboardData data;

  @override
  Widget build(BuildContext context) {
    return _PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardHeading(
              title: 'Recent transactions', trailing: 'CONFIRMED'),
          const SizedBox(height: 10),
          if (data.transactions.isEmpty)
            const _EmptyState(
                icon: Icons.receipt_long_rounded,
                title: 'No transactions yet',
                message: 'Your activity will appear here.')
          else
            for (final transaction in data.transactions)
              _TransactionTile(
                transaction: transaction,
                accounts: data.accounts,
              ),
        ],
      ),
    );
  }
}

class _TransactionTile extends StatelessWidget {
  const _TransactionTile({
    required this.transaction,
    this.accounts = const [],
    this.onEdit,
    this.onDelete,
  });

  final RecentTransaction transaction;
  final List<FinancialAccount> accounts;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  String _accountName(String? id) =>
      accounts
          .where((account) => account.id == id)
          .map((account) => account.name)
          .firstOrNull ??
      'Account unavailable';

  String _purposeLabel(String? purpose) => switch (purpose) {
        'PERSONAL' => 'Personal',
        'BILL_SPLIT' => 'Bill split',
        'SAVINGS' => 'Savings',
        'INVESTMENT' => 'Investment',
        'DEBT_PAYMENT' => 'Debt payment',
        'OTHER' => 'Other',
        _ => 'Purpose unavailable',
      };

  Future<void> _showDetails(BuildContext context) async {
    final classificationLabel = switch (transaction.classification) {
      'REFUND' => 'Refund',
      'REVERSAL' => 'Reversal',
      'TRANSFER' => 'Internal transfer',
      _ => transaction.isIncome ? 'Income' : 'Expense',
    };
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(transaction.classification == 'TRANSFER'
            ? 'Internal transfer'
            : transaction.merchant),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$classificationLabel · ${formatInr(transaction.amount)}',
            ),
            if (transaction.classification == 'TRANSFER') ...[
              const SizedBox(height: 8),
              Text('From · ${_accountName(transaction.sourceAccountId)}'),
              const SizedBox(height: 8),
              Text('To · ${_accountName(transaction.destinationAccountId)}'),
              const SizedBox(height: 8),
              Text('Purpose · ${_purposeLabel(transaction.transferPurpose)}'),
            ] else ...[
              const SizedBox(height: 8),
              Text('Category · ${transaction.category}'),
            ],
            const SizedBox(height: 8),
            Text('Date · ${transaction.dateLabel}'),
            if (transaction.reviewStatus != 'CONFIRMED') ...[
              const SizedBox(height: 8),
              Text('Status · ${transaction.reviewStatus}'),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = Color(transaction.color);
    final isPositive = transaction.classification == 'REFUND' ||
        (transaction.classification == 'REVERSAL' && !transaction.isIncome) ||
        (transaction.classification == 'PAYMENT' && transaction.isIncome);
    final amountPrefix = transaction.classification == 'TRANSFER'
        ? '↔'
        : isPositive
            ? '+'
            : '−';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: InkWell(
        onTap: () => _showDetails(context),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withAlpha(23),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  transaction.icon,
                  size: 18,
                  color: color,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      transaction.classification == 'TRANSFER'
                          ? 'Internal transfer'
                          : transaction.merchant,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      transaction.classification == 'TRANSFER'
                          ? 'Transfer · ${_accountName(transaction.sourceAccountId)} → ${_accountName(transaction.destinationAccountId)} · ${_purposeLabel(transaction.transferPurpose)}'
                          : transaction.needsReview
                              ? '${transaction.category} · Needs review'
                              : '${_classificationLabel(transaction.classification)} · ${transaction.category} · ${transaction.dateLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _muted, fontSize: 9),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$amountPrefix${formatInr(transaction.amount)}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: isPositive || transaction.classification == 'TRANSFER'
                      ? _emerald
                      : Theme.of(context).colorScheme.onSurface,
                ),
              ),
              if (onEdit != null || onDelete != null)
                PopupMenuButton<String>(
                  tooltip: 'Transaction actions',
                  onSelected: (action) {
                    if (action == 'edit') onEdit?.call();
                    if (action == 'delete') onDelete?.call();
                  },
                  itemBuilder: (context) => [
                    if (onEdit != null)
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('Edit'),
                      ),
                    if (onDelete != null)
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete'),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({required this.budgets});

  final List<BudgetProgress> budgets;

  @override
  Widget build(BuildContext context) {
    return _PanelCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeading(
              title: 'Budget progress', trailing: _currentMonthLabel()),
          const SizedBox(height: 17),
          if (budgets.isEmpty)
            const _EmptyState(
                icon: Icons.pie_chart_outline_rounded,
                title: 'No budgets yet',
                message: 'Create a budget to track spending.')
          else
            for (final budget in budgets) _BudgetRow(budget: budget),
        ],
      ),
    );
  }
}

class _BudgetRow extends StatelessWidget {
  const _BudgetRow({required this.budget});

  final BudgetProgress budget;

  @override
  Widget build(BuildContext context) {
    final color = Color(budget.color);
    return Padding(
      padding: const EdgeInsets.only(bottom: 17),
      child: Column(
        children: [
          Row(
            children: [
              Icon(budget.icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(budget.name,
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w600))),
              Text(formatInr(budget.spent),
                  style: const TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w700)),
              Text(' / ${formatInr(budget.limit)}',
                  style: const TextStyle(color: _muted, fontSize: 9)),
            ],
          ),
          const SizedBox(height: 9),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: budget.progress,
              minHeight: 6,
              backgroundColor: Colors.white.withAlpha(12),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}

class ReviewInboxPage extends StatelessWidget {
  const ReviewInboxPage({
    required this.data,
    required this.onAction,
    required this.queuedActionIds,
    required this.possibleDuplicateWarnings,
    required this.onNewCandidate,
    super.key,
  });

  final DashboardData data;
  final Future<void> Function(
    PendingReview item,
    String action, {
    String? merchant,
    double? amount,
    bool? isIncome,
    String? classification,
    String? reversalOfId,
  }) onAction;
  final Set<String> queuedActionIds;
  final Map<String, PossibleDuplicateWarning> possibleDuplicateWarnings;
  final VoidCallback onNewCandidate;

  @override
  Widget build(BuildContext context) {
    return _SimplePage(
      title: 'Review inbox',
      subtitle: 'Check uncertain transactions before they count.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: onNewCandidate,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add candidate'),
            ),
          ),
          const SizedBox(height: 12),
          if (data.reviews.isEmpty)
            const _EmptyState(
              icon: Icons.task_alt_rounded,
              title: 'You’re all caught up',
              message: 'New items needing a check will show here.',
            )
          else
            _PanelCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _CardHeading(
                      title: '${data.reviews.length} pending items',
                      trailing: 'NOT IN TOTALS'),
                  const SizedBox(height: 18),
                  for (var index = 0; index < data.reviews.length; index++) ...[
                    _ReviewTile(
                      item: data.reviews[index],
                      onAction: onAction,
                      queued: queuedActionIds.contains(data.reviews[index].id),
                      possibleDuplicateWarning:
                          possibleDuplicateWarnings[data.reviews[index].id],
                      possibleDuplicateMatches:
                          data.allTransactions.where((transaction) {
                        return possibleDuplicateWarnings[data.reviews[index].id]
                                ?.possibleDuplicateTransactionIds
                                .contains(transaction.id) ??
                            false;
                      }).toList(),
                      existingTransactions: data.allTransactions,
                    ),
                    if (index < data.reviews.length - 1)
                      const Divider(height: 28),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ReviewCorrectionDraft {
  const _ReviewCorrectionDraft({
    required this.merchant,
    required this.amount,
    required this.isIncome,
    required this.classification,
    this.reversalOfId,
  });

  final String merchant;
  final double amount;
  final bool isIncome;
  final String classification;
  final String? reversalOfId;
}

class _ReviewCorrectionDialog extends StatefulWidget {
  const _ReviewCorrectionDialog({
    required this.item,
    required this.existingTransactions,
  });

  final PendingReview item;
  final List<RecentTransaction> existingTransactions;

  @override
  State<_ReviewCorrectionDialog> createState() =>
      _ReviewCorrectionDialogState();
}

class _ReviewCorrectionDialogState extends State<_ReviewCorrectionDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _merchantController;
  late final TextEditingController _amountController;
  late String? _reversalOfId;

  @override
  void initState() {
    super.initState();
    _merchantController = TextEditingController(text: widget.item.merchant);
    _amountController =
        TextEditingController(text: widget.item.amount.toStringAsFixed(2));
    _reversalOfId = widget.item.reversalOfId;
  }

  @override
  void dispose() {
    _merchantController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final adjustment = widget.item.classification == 'REFUND' ||
        widget.item.classification == 'REVERSAL';
    final eligibleOriginals = widget.existingTransactions.where((transaction) =>
        transaction.reviewStatus == 'CONFIRMED' &&
        transaction.classification == 'PAYMENT' &&
        transaction.id != widget.item.id &&
        (widget.item.classification != 'REFUND' || !transaction.isIncome));
    return AlertDialog(
      title: const Text('Correct transaction'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _merchantController,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Merchant'),
              validator: (value) => value?.trim().isNotEmpty ?? false
                  ? null
                  : 'Enter a merchant.',
            ),
            TextFormField(
              controller: _amountController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount (INR)'),
              validator: (value) {
                final amount = double.tryParse(value?.trim() ?? '');
                return amount != null &&
                        amount.isFinite &&
                        amount > 0 &&
                        amount <= 9999999999.99 &&
                        (amount * 100 - (amount * 100).round()).abs() < 1e-7
                    ? null
                    : 'Enter a valid amount to two decimal places.';
              },
            ),
            if (adjustment)
              DropdownButtonFormField<String>(
                initialValue: eligibleOriginals
                        .any((transaction) => transaction.id == _reversalOfId)
                    ? _reversalOfId
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Original payment',
                ),
                items: [
                  for (final transaction in eligibleOriginals)
                    DropdownMenuItem(
                      value: transaction.id,
                      child: Text(
                        '${transaction.merchant} · ${formatInr(transaction.amount)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                validator: (value) =>
                    value == null ? 'Choose the original payment.' : null,
                onChanged: (value) => setState(() => _reversalOfId = value),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            final original = eligibleOriginals
                .where((transaction) => transaction.id == _reversalOfId)
                .firstOrNull;
            final isIncome = widget.item.classification == 'REFUND'
                ? true
                : widget.item.classification == 'REVERSAL'
                    ? original?.isIncome ?? widget.item.isIncome
                    : widget.item.isIncome;
            Navigator.pop(
              context,
              _ReviewCorrectionDraft(
                merchant: _merchantController.text.trim(),
                amount: double.parse(_amountController.text.trim()),
                isIncome: isIncome,
                classification: widget.item.classification,
                reversalOfId: adjustment ? _reversalOfId : null,
              ),
            );
          },
          child: const Text('Save correction'),
        ),
      ],
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    required this.item,
    required this.onAction,
    required this.queued,
    required this.possibleDuplicateWarning,
    required this.possibleDuplicateMatches,
    required this.existingTransactions,
  });

  final PendingReview item;
  final bool queued;
  final PossibleDuplicateWarning? possibleDuplicateWarning;
  final List<RecentTransaction> possibleDuplicateMatches;
  final List<RecentTransaction> existingTransactions;
  final Future<void> Function(
    PendingReview item,
    String action, {
    String? merchant,
    double? amount,
    bool? isIncome,
    String? classification,
    String? reversalOfId,
  }) onAction;

  Future<void> _showCorrection(BuildContext context) async {
    final result = await showDialog<_ReviewCorrectionDraft>(
      context: context,
      builder: (context) => _ReviewCorrectionDialog(
        item: item,
        existingTransactions: existingTransactions,
      ),
    );
    if (result != null) {
      await onAction(
        item,
        'correct',
        merchant: result.merchant,
        amount: result.amount,
        isIncome: result.isIncome,
        classification: result.classification,
        reversalOfId: result.reversalOfId,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final detected = item.detectedAt?.toLocal();
    final duplicateWarning = possibleDuplicateWarning;
    final detail = detected == null
        ? 'Detected time unavailable'
        : 'Detected ${detected.day}/${detected.month}/${detected.year}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: _emerald.withAlpha(20),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.help_outline_rounded,
                  color: _emerald, size: 19),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.merchant,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(detail,
                      style: const TextStyle(color: _muted, fontSize: 9)),
                ],
              ),
            ),
            Text(
              '${item.isIncome ? '+' : '−'}${formatInr(item.amount)}',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (queued)
          const Text(
            'Action saved securely · Sync from Settings',
            style: TextStyle(color: _emerald, fontSize: 10),
          ),
        if (duplicateWarning != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  duplicateWarning.matchesTruncated
                      ? 'Possible duplicate · Match search was truncated. Compare available records before confirming.'
                      : 'Possible duplicate · ${duplicateWarning.possibleDuplicateTransactionIds.length} possible existing match(es):',
                  style: const TextStyle(
                    color: Color(0xFFFFC875),
                    fontSize: 10,
                  ),
                ),
              ),
              for (final match in possibleDuplicateMatches)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 8),
                  child: Text(
                    '${match.merchant} · ${formatInr(match.amount)} · ${match.dateLabel}',
                    style: const TextStyle(color: _muted, fontSize: 10),
                  ),
                ),
              if (possibleDuplicateMatches.length <
                  duplicateWarning.possibleDuplicateTransactionIds.length)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 8),
                  child: Text(
                    '${duplicateWarning.possibleDuplicateTransactionIds.length - possibleDuplicateMatches.length} possible match(es) are outside the currently loaded transaction list.',
                    style: const TextStyle(color: _muted, fontSize: 10),
                  ),
                ),
            ],
          ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton.icon(
              onPressed: queued ? null : () => onAction(item, 'confirm'),
              icon: const Icon(Icons.check_rounded, size: 16),
              label: const Text('Confirm'),
            ),
            TextButton.icon(
              onPressed: queued ? null : () => _showCorrection(context),
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('Correct'),
            ),
            TextButton.icon(
              onPressed: queued ? null : () => onAction(item, 'review_later'),
              icon: const Icon(Icons.schedule_rounded, size: 16),
              label: const Text('Review later'),
            ),
          ],
        ),
      ],
    );
  }
}

class TransactionsPage extends StatefulWidget {
  const TransactionsPage({
    required this.api,
    required this.data,
    required this.onRefresh,
    super.key,
  });

  final SpendWiseApi api;
  final DashboardData data;
  final Future<void> Function() onRefresh;

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  static const _allCategories = 'All categories';
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  List<MobileCategory> _availableCategories = const [];
  List<FinancialAccount> _availableAccounts = const [];
  List<RecentTransaction>? _remoteTransactions;
  String? _remoteNextCursor;
  bool _filtersLoading = false;
  bool _loadingMore = false;
  String? _filterError;
  int _requestGeneration = 0;
  String _search = '';
  String _type = 'All types';
  String _category = _allCategories;
  String _sort = 'Newest first';
  DateTimeRange? _dateRange;

  @override
  void initState() {
    super.initState();
    _availableAccounts = widget.data.accounts;
    unawaited(_loadCategories());
  }

  @override
  void didUpdateWidget(covariant TransactionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data &&
        _search.isEmpty &&
        _type == 'All types' &&
        _category == _allCategories &&
        _dateRange == null) {
      _remoteTransactions = null;
      _remoteNextCursor = null;
    }
    if (oldWidget.data.accounts != widget.data.accounts) {
      _availableAccounts = widget.data.accounts;
    }
  }

  List<RecentTransaction> get _sourceTransactions =>
      _remoteTransactions ??
      (widget.data.allTransactions.isNotEmpty
          ? widget.data.allTransactions
          : widget.data.transactions);

  List<String> get _categories {
    final names = {
      ..._availableCategories.map((category) => category.name),
      ..._sourceTransactions.map((transaction) => transaction.category),
    }.toList()
      ..sort();
    return names;
  }

  String? get _selectedCategoryId {
    if (_category == _allCategories) return null;
    for (final category in _availableCategories) {
      if (category.name == _category) return category.id;
    }
    for (final transaction in _sourceTransactions) {
      if (transaction.category == _category) return transaction.categoryId;
    }
    return null;
  }

  List<RecentTransaction> get _filteredTransactions {
    final search = _search.trim().toLowerCase();
    final results = _sourceTransactions.where((transaction) {
      if (search.isNotEmpty &&
          !transaction.merchant.toLowerCase().contains(search)) {
        return false;
      }
      if (_type == 'Income' && transaction.isIncome == false) return false;
      if (_type == 'Expense' && transaction.isIncome == true) return false;
      if (_type == 'Transfers' && transaction.classification != 'TRANSFER') {
        return false;
      }
      if (_type == 'Refunds' && transaction.classification != 'REFUND') {
        return false;
      }
      if (_type == 'Reversals' && transaction.classification != 'REVERSAL') {
        return false;
      }
      if (_category != _allCategories && transaction.category != _category) {
        return false;
      }
      if (_dateRange != null) {
        final date = transaction.date;
        if (date == null ||
            date.isBefore(_dateRange!.start) ||
            date.isAfter(DateTime(
              _dateRange!.end.year,
              _dateRange!.end.month,
              _dateRange!.end.day,
              23,
              59,
              59,
              999,
            ))) {
          return false;
        }
      }
      return true;
    }).toList();

    results.sort((left, right) {
      return switch (_sort) {
        'Oldest first' =>
          (left.date ?? DateTime(1970)).compareTo(right.date ?? DateTime(1970)),
        'Amount: high to low' => right.amount.compareTo(left.amount),
        'Amount: low to high' => left.amount.compareTo(right.amount),
        _ =>
          (right.date ?? DateTime(1970)).compareTo(left.date ?? DateTime(1970)),
      };
    });
    return results;
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadCategories() async {
    try {
      final categories = await widget.api.loadCategories();
      if (mounted) setState(() => _availableCategories = categories);
      if (_category != _allCategories) {
        await _loadFilteredTransactions();
      }
    } on ApiException {
      if (mounted) {
        setState(() => _filterError =
            'Categories could not be loaded. Existing transaction filters remain available.');
      }
    } on SocketException {
      if (mounted) {
        setState(() =>
            _filterError = 'Categories could not be loaded while offline.');
      }
    } on TimeoutException {
      if (mounted) {
        setState(() => _filterError = 'Category loading timed out.');
      }
    } on HttpException {
      if (mounted) {
        setState(() =>
            _filterError = 'Categories could not be loaded while offline.');
      }
    } on FormatException {
      if (mounted) {
        setState(
            () => _filterError = 'The server returned invalid category data.');
      }
    } on StateError {
      if (mounted) {
        setState(() => _filterError =
            'Your session expired. Sign in again to load categories.');
      }
    }
  }

  void _scheduleSearch() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(_loadFilteredTransactions()),
    );
  }

  Future<void> _loadFilteredTransactions({bool loadMore = false}) async {
    if (!mounted) return;
    final requestGeneration = ++_requestGeneration;
    final hasServerFilter = _search.trim().isNotEmpty ||
        _type != 'All types' ||
        _selectedCategoryId != null ||
        _dateRange != null;
    if (!hasServerFilter && !loadMore) {
      if (mounted) {
        setState(() {
          _remoteTransactions = null;
          _remoteNextCursor = null;
          _filterError = null;
          _filtersLoading = false;
          _loadingMore = false;
        });
      }
      return;
    }
    final cursor = loadMore
        ? (_remoteTransactions == null
            ? widget.data.nextTransactionCursor
            : _remoteNextCursor)
        : null;
    if (loadMore && cursor == null) return;
    setState(() {
      _filtersLoading = !loadMore;
      _loadingMore = loadMore;
      _filterError = null;
    });
    try {
      final page = await widget.api.loadTransactionPage(
        cursor: cursor,
        classification: switch (_type) {
          'Transfers' => 'TRANSFER',
          'Refunds' => 'REFUND',
          'Reversals' => 'REVERSAL',
          _ => null,
        },
        type: switch (_type) {
          'Income' => 'INCOME',
          'Expense' => 'EXPENSE',
          _ => null,
        },
        categoryId: _selectedCategoryId,
        search: _search,
        from: _dateRange?.start,
        to: _dateRange?.end,
      );
      if (!mounted || requestGeneration != _requestGeneration) return;
      setState(() {
        if (loadMore) {
          final existing = _remoteTransactions ??
              (widget.data.allTransactions.isNotEmpty
                  ? widget.data.allTransactions
                  : widget.data.transactions);
          _remoteTransactions = [...existing, ...page.transactions];
        } else {
          _remoteTransactions = page.transactions;
        }
        _remoteNextCursor = page.nextCursor;
        _filtersLoading = false;
        _loadingMore = false;
      });
    } on ApiException catch (error) {
      if (!mounted || requestGeneration != _requestGeneration) return;
      setState(() {
        _filtersLoading = false;
        _loadingMore = false;
        _filterError = error.statusCode == 401
            ? 'Your session expired. Sign in again to filter transactions.'
            : 'Could not load matching transactions. Retry or clear filters.';
      });
    } on SocketException {
      _setFilterError(
          requestGeneration, 'Could not connect to filter transactions.');
    } on TimeoutException {
      _setFilterError(requestGeneration, 'Transaction filtering timed out.');
    } on HttpException {
      _setFilterError(
          requestGeneration, 'Could not connect to filter transactions.');
    } on FormatException {
      _setFilterError(
          requestGeneration, 'The server returned invalid transaction data.');
    } on StateError {
      _setFilterError(
          requestGeneration, 'Your session expired. Sign in again.');
    }
  }

  void _setFilterError(int requestGeneration, String message) {
    if (!mounted || requestGeneration != _requestGeneration) return;
    setState(() {
      _filtersLoading = false;
      _loadingMore = false;
      _filterError = message;
    });
  }

  Future<void> _selectDateRange() async {
    final now = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 1),
      initialDateRange: _dateRange,
    );
    if (selected != null && mounted) {
      setState(() => _dateRange = selected);
      unawaited(_loadFilteredTransactions());
    }
  }

  Future<void> _addTransaction() async {
    final draft = await showModalBottomSheet<_TransactionDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _TransactionEditorSheet(
        categories: _availableCategories,
        accounts: _availableAccounts,
        existingTransactions:
            (_remoteTransactions ?? widget.data.allTransactions)
                .where((item) => !item.needsReview)
                .toList(),
      ),
    );
    if (draft == null || !mounted) return;
    try {
      await widget.api.createTransaction(
        merchant: draft.merchant,
        amount: draft.amount,
        isIncome: draft.isIncome,
        date: draft.date,
        categoryId: draft.categoryId,
        description: draft.description,
        classification: draft.classification,
        sourceAccountId: draft.sourceAccountId,
        destinationAccountId: draft.destinationAccountId,
        transferPurpose: draft.transferPurpose,
        reversalOfId: draft.reversalOfId,
        accountId: draft.accountId,
        currency: 'INR',
      );
      await widget.onRefresh();
      if (mounted) _showTransactionMessage('Transaction added.');
    } on ApiException catch (error) {
      _showTransactionError(error.statusCode == 409
          ? 'A matching transaction already exists. Review it before adding again.'
          : 'Could not add the transaction.');
    } on SocketException {
      _showTransactionError('Could not connect. Transaction was not saved.');
    } on TimeoutException {
      _showTransactionError(
          'The request timed out. Check the transaction list before retrying.');
    } on HttpException {
      _showTransactionError('Could not connect. Transaction was not saved.');
    } on FormatException {
      _showTransactionError(
          'The server returned an invalid transaction response.');
    } on StateError {
      _showTransactionError('Your session expired. Sign in again.');
    }
  }

  Future<void> _addAccount() async {
    final draft = await showDialog<_FinancialAccountDraft>(
      context: context,
      builder: (context) => const _FinancialAccountEditorDialog(),
    );
    if (draft == null || !mounted) return;
    try {
      final account = await widget.api.createFinancialAccount(
        name: draft.name,
        accountType: draft.accountType,
        openingBalance: draft.openingBalance,
        openingBalanceDate: draft.openingBalanceDate,
      );
      if (mounted) {
        setState(() => _availableAccounts = [..._availableAccounts, account]);
        _showTransactionMessage('Financial account added.');
      }
    } on ApiException {
      _showTransactionError('Could not add the financial account.');
    } on SocketException {
      _showTransactionError('Could not connect. Account was not saved.');
    } on TimeoutException {
      _showTransactionError('The request timed out. Check the account list.');
    } on HttpException {
      _showTransactionError('Could not connect. Account was not saved.');
    } on FormatException {
      _showTransactionError('The server returned an invalid account response.');
    } on StateError {
      _showTransactionError('Your session expired. Sign in again.');
    }
  }

  Future<void> _editTransaction(RecentTransaction transaction) async {
    final id = transaction.id;
    if (id == null) {
      _showTransactionError('This transaction cannot be edited.');
      return;
    }
    final draft = await showModalBottomSheet<_TransactionDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _TransactionEditorSheet(
        categories: _availableCategories,
        accounts: _availableAccounts,
        existingTransactions:
            (_remoteTransactions ?? widget.data.allTransactions)
                .where((item) => !item.needsReview)
                .toList(),
        transaction: transaction,
      ),
    );
    if (draft == null || !mounted) return;
    try {
      await widget.api.updateTransaction(
        id: id,
        merchant: draft.merchant,
        amount: draft.amount,
        isIncome: draft.isIncome,
        date: draft.date,
        categoryId: draft.categoryId,
        clearCategory: draft.categoryId == null,
        description: draft.description.isEmpty ? null : draft.description,
        classification: draft.classification,
        sourceAccountId: draft.sourceAccountId,
        destinationAccountId: draft.destinationAccountId,
        transferPurpose: draft.transferPurpose,
        reversalOfId: draft.reversalOfId,
        accountId: draft.accountId,
        clearAccountId: draft.accountId == null,
        clearTransferDetails: draft.classification != 'TRANSFER',
        clearReversalLink: draft.classification != 'REFUND' &&
            draft.classification != 'REVERSAL',
      );
      await widget.onRefresh();
      if (mounted) _showTransactionMessage('Transaction updated.');
    } on ApiException catch (error) {
      _showTransactionError(error.statusCode == 404
          ? 'This transaction is no longer available.'
          : 'Could not update the transaction.');
    } on SocketException {
      _showTransactionError('Could not connect. Transaction was not updated.');
    } on TimeoutException {
      _showTransactionError(
          'The request timed out. Check the transaction list before retrying.');
    } on HttpException {
      _showTransactionError('Could not connect. Transaction was not updated.');
    } on FormatException {
      _showTransactionError(
          'The server returned an invalid transaction response.');
    } on StateError {
      _showTransactionError('Your session expired. Sign in again.');
    }
  }

  Future<void> _deleteTransaction(RecentTransaction transaction) async {
    final id = transaction.id;
    if (id == null) {
      _showTransactionError('This transaction cannot be deleted.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete transaction?'),
        content: Text(
          'Delete ${transaction.merchant} · ${formatInr(transaction.amount)}? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.api.deleteTransaction(id);
      await widget.onRefresh();
      if (mounted) _showTransactionMessage('Transaction deleted.');
    } on ApiException catch (error) {
      _showTransactionError(error.statusCode == 404
          ? 'This transaction is no longer available.'
          : 'Could not delete the transaction.');
    } on SocketException {
      _showTransactionError('Could not connect. Transaction was not deleted.');
    } on TimeoutException {
      _showTransactionError(
          'The request timed out. Check the transaction list before retrying.');
    } on HttpException {
      _showTransactionError('Could not connect. Transaction was not deleted.');
    } on StateError {
      _showTransactionError('Your session expired. Sign in again.');
    }
  }

  Future<void> _editAccount(FinancialAccount account) async {
    final draft = await showDialog<_FinancialAccountDraft>(
      context: context,
      builder: (context) => _FinancialAccountEditorDialog(account: account),
    );
    if (draft == null || !mounted) return;
    try {
      final updated = await widget.api.updateFinancialAccount(
        id: account.id,
        name: draft.name,
        accountType: draft.accountType,
        openingBalance: draft.openingBalance,
        openingBalanceDate: draft.openingBalanceDate,
        clearOpeningBalance: draft.openingBalance == null,
      );
      if (mounted) {
        setState(() {
          _availableAccounts = [
            for (final current in _availableAccounts)
              if (current.id == updated.id) updated else current,
          ];
        });
        _showTransactionMessage('Financial account updated.');
      }
    } on ApiException {
      _showTransactionError('Could not update the financial account.');
    } on SocketException {
      _showTransactionError('Could not connect. Account was not updated.');
    } on TimeoutException {
      _showTransactionError('The request timed out. Check the account list.');
    } on HttpException {
      _showTransactionError('Could not connect. Account was not updated.');
    } on FormatException {
      _showTransactionError('The server returned an invalid account response.');
    } on StateError {
      _showTransactionError('Your session expired. Sign in again.');
    }
  }

  Future<void> _deleteAccount(FinancialAccount account) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete financial account?'),
        content: Text(
          'Delete ${account.name}? Accounts used by transfers cannot be deleted until those transfers are resolved.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    try {
      await widget.api.deleteFinancialAccount(account.id);
      if (mounted) {
        setState(() => _availableAccounts =
            _availableAccounts.where((item) => item.id != account.id).toList());
        _showTransactionMessage('Financial account deleted.');
      }
    } on ApiException catch (error) {
      _showTransactionError(error.statusCode == 409
          ? 'This account is used by a transfer. Resolve the transfer first.'
          : 'Could not delete the financial account.');
    } on SocketException {
      _showTransactionError('Could not connect. Account was not deleted.');
    } on TimeoutException {
      _showTransactionError('The request timed out. Check the account list.');
    } on HttpException {
      _showTransactionError('Could not connect. Account was not deleted.');
    } on StateError {
      _showTransactionError('Your session expired. Sign in again.');
    }
  }

  void _showTransactionMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _showTransactionError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final categories = [_allCategories, ..._categories];
    return _SimplePage(
      title: 'Transactions',
      subtitle:
          'Search, filter, and review your latest server transactions. Tap a row for details.',
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _addAccount,
                  icon: const Icon(Icons.account_balance_wallet_outlined),
                  label: const Text('Add account'),
                ),
                FilledButton.icon(
                  onPressed: _addTransaction,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Add transaction'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _PanelCard(
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (value) {
                    setState(() => _search = value);
                    _scheduleSearch();
                  },
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: 'Search merchant',
                    suffixIcon: _search.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _search = '');
                              unawaited(_loadFilteredTransactions());
                            },
                            icon: const Icon(Icons.close_rounded),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final type in [
                      'All types',
                      'Income',
                      'Expense',
                      'Transfers',
                      'Refunds',
                      'Reversals',
                    ])
                      ChoiceChip(
                        label: Text(type),
                        selected: _type == type,
                        onSelected: (_) {
                          setState(() => _type = type);
                          unawaited(_loadFilteredTransactions());
                        },
                      ),
                    SizedBox(
                      width: 190,
                      child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _category,
                        decoration: const InputDecoration(
                          labelText: 'Category',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        items: [
                          for (final category in categories)
                            DropdownMenuItem(
                              value: category,
                              child: Text(
                                category,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _category = value);
                            unawaited(_loadFilteredTransactions());
                          }
                        },
                      ),
                    ),
                    SizedBox(
                      width: 190,
                      child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _sort,
                        decoration: const InputDecoration(
                          labelText: 'Sort',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'Newest first',
                            child: Text('Newest first'),
                          ),
                          DropdownMenuItem(
                            value: 'Oldest first',
                            child: Text('Oldest first'),
                          ),
                          DropdownMenuItem(
                            value: 'Amount: high to low',
                            child: Text('Amount: high to low'),
                          ),
                          DropdownMenuItem(
                            value: 'Amount: low to high',
                            child: Text('Amount: low to high'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) setState(() => _sort = value);
                        },
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _selectDateRange,
                      icon: const Icon(Icons.date_range_rounded, size: 18),
                      label: Text(_dateRange == null
                          ? 'Date range'
                          : '${_dateRange!.start.day}/${_dateRange!.start.month} – ${_dateRange!.end.day}/${_dateRange!.end.month}'),
                    ),
                    if (_dateRange != null)
                      IconButton(
                        tooltip: 'Clear date range',
                        onPressed: () => setState(() => _dateRange = null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        _requestGeneration++;
                        setState(() {
                          _remoteTransactions = null;
                          _remoteNextCursor = null;
                        });
                        await widget.onRefresh();
                        if (_search.isNotEmpty ||
                            _type != 'All types' ||
                            _category != _allCategories ||
                            _dateRange != null) {
                          await _loadFilteredTransactions();
                        }
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Refresh'),
                    ),
                  ],
                ),
                if (_filtersLoading)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(minHeight: 2),
                  ),
                if (_filterError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _filterError!,
                            style: const TextStyle(
                              color: Color(0xFFFF9B87),
                              fontSize: 11,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              unawaited(_loadFilteredTransactions()),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (_availableAccounts.isNotEmpty) ...[
            const SizedBox(height: 10),
            _PanelCard(
              child: Column(
                children: [
                  const _CardHeading(
                    title: 'Financial accounts',
                    trailing: 'ACCOUNT MANAGEMENT',
                  ),
                  for (final account in _availableAccounts)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(account.name),
                      subtitle: Text(account.accountType),
                      trailing: PopupMenuButton<String>(
                        onSelected: (action) {
                          if (action == 'edit') {
                            unawaited(_editAccount(account));
                          } else if (action == 'delete') {
                            unawaited(_deleteAccount(account));
                          }
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem(value: 'edit', child: Text('Edit')),
                          PopupMenuItem(value: 'delete', child: Text('Delete')),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          _PanelCard(
            child: _filteredTransactions.isEmpty
                ? const _EmptyState(
                    icon: Icons.receipt_long_rounded,
                    title: 'No matching transactions',
                    message:
                        'Adjust or clear your filters. Only server-confirmed account activity is shown.',
                  )
                : Column(
                    children: [
                      _CardHeading(
                        title:
                            '${_filteredTransactions.length} transaction${_filteredTransactions.length == 1 ? '' : 's'}',
                        trailing: 'LATEST ${_sourceTransactions.length}',
                      ),
                      const SizedBox(height: 8),
                      for (final transaction in _filteredTransactions)
                        _TransactionTile(
                          transaction: transaction,
                          accounts: _availableAccounts,
                          onEdit: transaction.needsReview
                              ? null
                              : () => _editTransaction(transaction),
                          onDelete: transaction.needsReview
                              ? null
                              : () => _deleteTransaction(transaction),
                        ),
                      if ((_remoteTransactions == null
                              ? widget.data.nextTransactionCursor
                              : _remoteNextCursor) !=
                          null)
                        Align(
                          alignment: Alignment.center,
                          child: TextButton.icon(
                            onPressed: _loadingMore
                                ? null
                                : () => unawaited(
                                      _loadFilteredTransactions(loadMore: true),
                                    ),
                            icon: _loadingMore
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.expand_more_rounded),
                            label: Text(
                              _loadingMore ? 'Loading…' : 'Load more',
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _MonthlyFlowChart extends StatefulWidget {
  const _MonthlyFlowChart({required this.trend});
  final List<MonthlyTrend> trend;
  @override
  State<_MonthlyFlowChart> createState() => _MonthlyFlowChartState();
}

class _MonthlyFlowChartState extends State<_MonthlyFlowChart> {
  int _selected = -1;
  @override
  Widget build(BuildContext context) {
    final data = widget.trend;
    if (data.isEmpty) return const SizedBox.shrink();
    final index =
        _selected < 0 ? data.length - 1 : _selected.clamp(0, data.length - 1);
    final point = data[index];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Expanded(
            child: Text('Monthly cash flow',
                style: TextStyle(color: _muted, fontSize: 10))),
        Text('${point.month} · ${formatInr(point.income - point.expenses)} net',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700))
      ]),
      const SizedBox(height: 8),
      SizedBox(
          height: 150,
          width: double.infinity,
          child: GestureDetector(
              onTapDown: (event) {
                final w = MediaQuery.sizeOf(context).width - 92;
                setState(() => _selected =
                    ((event.localPosition.dx / w) * data.length)
                        .floor()
                        .clamp(0, data.length - 1));
              },
              child: CustomPaint(
                  painter: _CashFlowPainter(data.map((m) => m.income).toList(),
                      data.map((m) => m.expenses).toList(), index)))),
      Row(children: [
        const Icon(Icons.circle, size: 8, color: _emerald),
        const SizedBox(width: 5),
        const Text('Income', style: TextStyle(color: _muted, fontSize: 10)),
        const SizedBox(width: 14),
        const Icon(Icons.circle, size: 8, color: Color(0xFFFF9B87)),
        const SizedBox(width: 5),
        const Text('Expenses', style: TextStyle(color: _muted, fontSize: 10)),
        const Spacer(),
        Text('${data.first.month} — ${data.last.month}',
            style: const TextStyle(color: _muted, fontSize: 9))
      ]),
    ]);
  }
}

class AnalyticsPage extends StatelessWidget {
  const AnalyticsPage({required this.data, super.key});

  final DashboardData data;

  @override
  Widget build(BuildContext context) {
    final sortedCategories = data.categories
        .where((category) => category.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final categoryValues = {
      for (final category in sortedCategories)
        if (category.value > 0) category.name: category.value,
    };
    final positiveCategoryTotal =
        categoryValues.values.fold<double>(0, (sum, value) => sum + value);
    final trend = data.trend;
    final previousMonth = trend.length > 1 ? trend[trend.length - 2] : null;
    final monthlyMerchantSpend = <String, double>{};
    final now = DateTime.now();
    for (final tx in data.allTransactions) {
      if (tx.reviewStatus != 'CONFIRMED' ||
          tx.classification != 'PAYMENT' ||
          tx.isIncome) {
        continue;
      }
      final date = tx.date;
      if (date == null || date.year != now.year || date.month != now.month) {
        continue;
      }
      monthlyMerchantSpend.update(tx.merchant, (sum) => sum + tx.amount,
          ifAbsent: () => tx.amount);
    }
    final merchantRanking = monthlyMerchantSpend.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return _SimplePage(
      title: 'Analytics',
      subtitle: 'Account insights from confirmed transactions only.',
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _AnalyticsMetric(
                  label: 'Income this month',
                  amount: data.monthlyIncome,
                  color: _emerald,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _AnalyticsMetric(
                  label: 'Expenses this month',
                  amount: data.monthlyExpenses,
                  color: const Color(0xFFFF9B87),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: _PanelCard(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                  const Text('NET SAVINGS',
                      style: TextStyle(color: _muted, fontSize: 10)),
                  const SizedBox(height: 6),
                  Text(formatInr(data.monthlyIncome - data.monthlyExpenses),
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800))
                ]))),
            const SizedBox(width: 8),
            Expanded(
                child: _PanelCard(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                  const Text('SAVINGS RATE',
                      style: TextStyle(color: _muted, fontSize: 10)),
                  const SizedBox(height: 6),
                  Text(
                      data.monthlyIncome <= 0
                          ? '—'
                          : '${((data.monthlyIncome - data.monthlyExpenses) / data.monthlyIncome * 100).round()}%',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800))
                ]))),
          ]),
          const SizedBox(height: 14),
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardHeading(
                  title: 'INCOME VS EXPENSES',
                  trailing: '12 MONTHS',
                ),
                const SizedBox(height: 18),
                if (data.trend.isEmpty)
                  const _EmptyState(
                    icon: Icons.insights_rounded,
                    title: 'Trend data unavailable',
                    message:
                        'Monthly analytics will appear when the account has confirmed activity.',
                  )
                else
                  _MonthlyFlowChart(trend: data.trend),
                const Text(
                  'Monthly confirmed income and expenses from server analytics. Select a month in the chart for its net movement.',
                  style: TextStyle(color: _muted, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _PanelCard(
            child: Row(children: [
              const Icon(Icons.compare_arrows_rounded, color: _emerald),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Text('Previous-month comparison',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 12)),
                    Text(
                        previousMonth == null
                            ? 'More confirmed history is needed for a comparison.'
                            : previousMonth.expenses <= 0
                                ? data.monthlyExpenses > 0
                                    ? 'Spending is up from ${previousMonth.month}, which recorded no expense activity.'
                                    : 'Neither month has confirmed expense activity.'
                                : 'Spending ${data.monthlyExpenses >= previousMonth.expenses ? 'increased' : 'decreased'} by ${formatInr((data.monthlyExpenses - previousMonth.expenses).abs())} from ${previousMonth.month}.',
                        style: const TextStyle(color: _muted, fontSize: 11)),
                  ])),
            ]),
          ),
          const SizedBox(height: 14),
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardHeading(
                  title: 'Category spending',
                  trailing: 'CURRENT MONTH',
                ),
                const SizedBox(height: 16),
                if (sortedCategories.isEmpty)
                  const _EmptyState(
                    icon: Icons.pie_chart_outline_rounded,
                    title: 'No expense categories yet',
                    message:
                        'Category spending will appear from confirmed expense transactions.',
                  )
                else ...[
                  _InteractiveCategoryDonut(values: categoryValues),
                  for (final entry in sortedCategories.take(6))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 13),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                              '${positiveCategoryTotal <= 0 ? 0 : (entry.value / positiveCategoryTotal * 100).round()}% · ${formatInr(entry.value)}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 11)),
                        ],
                      ),
                    ),
                ],
                const Text(
                  'Monthly category totals are calculated by the server from confirmed transactions.',
                  style: TextStyle(color: _muted, fontSize: 10),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _PanelCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const _CardHeading(
                    title: 'WAYS TO SAVE', trailing: 'SERVER CALCULATED DATA'),
                const SizedBox(height: 8),
                if (sortedCategories.isEmpty)
                  const Text(
                      'Category insights appear after confirmed expenses are recorded.',
                      style: TextStyle(color: _muted, fontSize: 11))
                else
                  Text(
                      '${sortedCategories.first.name} is the largest category at ${formatInr(sortedCategories.first.value)}. A 10% reduction would save about ${formatInr(sortedCategories.first.value * .1)} in a similar month.',
                      style: const TextStyle(fontSize: 12, height: 1.4)),
              ])),
          const SizedBox(height: 14),
          _PanelCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const _CardHeading(
                    title: 'TOP MERCHANTS', trailing: 'CURRENT MONTH'),
                const SizedBox(height: 6),
                if (merchantRanking.isEmpty)
                  const Text(
                      'No loaded confirmed merchant payments for this month.',
                      style: TextStyle(color: _muted, fontSize: 11))
                else ...[
                  for (final merchant in merchantRanking.take(5))
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(merchant.key),
                        trailing: Text(formatInr(merchant.value))),
                  const Text(
                      'Ranked from the currently loaded confirmed transaction records.',
                      style: TextStyle(color: _muted, fontSize: 10)),
                ]
              ])),
        ],
      ),
    );
  }
}

class _AnalyticsMetric extends StatelessWidget {
  const _AnalyticsMetric({
    required this.label,
    required this.amount,
    required this.color,
  });

  final String label;
  final double amount;
  final Color color;

  @override
  Widget build(BuildContext context) => _PanelCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(color: _muted, fontSize: 11)),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatInr(amount),
                style: TextStyle(
                  color: color,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      );
}

class BudgetsPage extends StatefulWidget {
  const BudgetsPage({
    required this.api,
    required this.data,
    required this.onRefresh,
    super.key,
  });

  final SpendWiseApi api;
  final DashboardData data;
  final Future<void> Function() onRefresh;

  @override
  State<BudgetsPage> createState() => _BudgetsPageState();
}

class _BudgetsPageState extends State<BudgetsPage> {
  late DateTime _month;
  List<BudgetProgress> _budgets = const [];
  List<MobileCategory> _categories = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    _month = DateTime.utc(now.year, now.month);
    _budgets = widget.data.budgets;
    unawaited(_loadBudgetData());
  }

  Future<void> _loadBudgetData() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait<Object>([
        widget.api.loadBudgets(month: _month),
        widget.api.loadCategories(),
      ]);
      if (!mounted) return;
      setState(() {
        _budgets = results[0] as List<BudgetProgress>;
        _categories = results[1] as List<MobileCategory>;
        _loading = false;
      });
    } on ApiException catch (error) {
      _setBudgetError(error.statusCode == 401
          ? 'Your session expired. Sign in again.'
          : 'Could not load budgets and categories.');
    } on SocketException {
      _setBudgetError('Could not connect to load your budgets.');
    } on TimeoutException {
      _setBudgetError('Loading budgets timed out.');
    } on HttpException {
      _setBudgetError('Could not connect to load your budgets.');
    } on FormatException {
      _setBudgetError('The server returned invalid budget data.');
    } on StateError {
      _setBudgetError('Your session expired. Sign in again.');
    }
  }

  void _setBudgetError(String message) {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = message;
    });
  }

  Future<void> _selectMonth() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _month,
      firstDate: DateTime(DateTime.now().year - 10),
      lastDate: DateTime(DateTime.now().year + 1),
      helpText: 'Choose a month',
    );
    if (selected == null || !mounted) return;
    setState(() => _month = DateTime.utc(selected.year, selected.month));
    await _loadBudgetData();
  }

  Future<void> _editBudget({BudgetProgress? budget}) async {
    if (_categories.isEmpty) {
      _setBudgetError('Create a category before adding a budget.');
      return;
    }
    final draft = await showModalBottomSheet<_BudgetDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _BudgetEditorSheet(
        categories: _categories,
        month: _month,
        budget: budget,
      ),
    );
    if (draft == null || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.saveBudget(
        id: budget?.id,
        categoryId: draft.categoryId,
        month: draft.month,
        limit: draft.limit,
      );
      setState(() => _month = draft.month);
      await _loadBudgetData();
      await widget.onRefresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content:
                Text(budget == null ? 'Budget created.' : 'Budget updated.'),
          ),
        );
      }
    } on ApiException catch (error) {
      _setBudgetError(error.statusCode == 404
          ? 'The selected category or budget is no longer available.'
          : error.statusCode == 409
              ? 'A budget already exists for that category and month.'
              : 'Could not save this budget.');
    } on SocketException {
      _setBudgetError('Could not connect. Budget was not saved.');
    } on TimeoutException {
      _setBudgetError(
          'The request timed out. Check your budgets before retrying.');
    } on HttpException {
      _setBudgetError('Could not connect. Budget was not saved.');
    } on FormatException {
      _setBudgetError('The server returned an invalid budget response.');
    } on StateError {
      _setBudgetError('Your session expired. Sign in again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _deleteBudget(BudgetProgress budget) async {
    final id = budget.id;
    if (id == null) {
      _setBudgetError('This budget cannot be deleted from the current data.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete budget?'),
        content: Text('Delete the ${budget.name} budget for this month?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.deleteBudget(id);
      await _loadBudgetData();
      await widget.onRefresh();
    } on ApiException catch (error) {
      _setBudgetError(error.statusCode == 404
          ? 'This budget is no longer available.'
          : 'Could not delete this budget.');
    } on SocketException {
      _setBudgetError('Could not connect. Budget was not deleted.');
    } on TimeoutException {
      _setBudgetError(
          'The request timed out. Check your budgets before retrying.');
    } on HttpException {
      _setBudgetError('Could not connect. Budget was not deleted.');
    } on StateError {
      _setBudgetError('Your session expired. Sign in again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalLimit =
        _budgets.fold<double>(0, (total, budget) => total + budget.limit);
    final totalSpent =
        _budgets.fold<double>(0, (total, budget) => total + budget.spent);
    final remaining = totalLimit - totalSpent;

    return _SimplePage(
      title: 'Budgets',
      subtitle: 'Track category limits against confirmed spending.',
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _AnalyticsMetric(
                  label: 'Total budget',
                  amount: totalLimit,
                  color: _emerald,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _AnalyticsMetric(
                  label: 'Remaining',
                  amount: remaining,
                  color: remaining < 0
                      ? const Color(0xFFFF9B87)
                      : const Color(0xFF82B7FF),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton.icon(
                onPressed: _selectMonth,
                icon: const Icon(Icons.calendar_month_rounded, size: 18),
                label: Text(
                  '${_month.year}-${_month.month.toString().padLeft(2, '0')}',
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed:
                    _saving || _categories.isEmpty ? null : () => _editBudget(),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add budget'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_error != null)
            _PanelCard(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: Color(0xFFFF9B87),
                        fontSize: 12,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _loadBudgetData,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          const SizedBox(height: 12),
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CardHeading(
                  title: 'Category budgets',
                  trailing:
                      '${_month.year}-${_month.month.toString().padLeft(2, '0')}',
                ),
                const SizedBox(height: 16),
                if (!_loading && _budgets.isEmpty)
                  const _EmptyState(
                    icon: Icons.pie_chart_outline_rounded,
                    title: 'No budgets configured',
                    message:
                        'Create a category budget to compare limits with confirmed spending.',
                  )
                else
                  for (final budget in _budgets)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Icon(
                                budget.icon,
                                color: Color(budget.color),
                                size: 18,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  budget.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              Text(
                                '${formatInr(budget.spent)} / ${formatInr(budget.limit)}',
                                style: const TextStyle(fontSize: 11),
                              ),
                              PopupMenuButton<String>(
                                enabled: !_saving,
                                tooltip: 'Budget actions',
                                onSelected: (action) {
                                  if (action == 'edit') {
                                    unawaited(_editBudget(budget: budget));
                                  } else if (action == 'delete') {
                                    unawaited(_deleteBudget(budget));
                                  }
                                },
                                itemBuilder: (context) => const [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text('Edit'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text('Delete'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 9),
                          LinearProgressIndicator(
                            value: budget.progress,
                            minHeight: 7,
                            borderRadius: BorderRadius.circular(10),
                            backgroundColor: Colors.white.withAlpha(13),
                            valueColor: AlwaysStoppedAnimation(
                              budget.spent > budget.limit
                                  ? const Color(0xFFFF9B87)
                                  : Color(budget.color),
                            ),
                          ),
                          if (budget.spent > budget.limit)
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Text(
                                  'Over budget',
                                  style: TextStyle(
                                    color: Color(0xFFFF9B87),
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                Text(
                  'Spent across these budgets: ${formatInr(totalSpent)}. Values reflect server-confirmed transactions only.',
                  style: const TextStyle(color: _muted, fontSize: 10),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BudgetDraft {
  const _BudgetDraft({
    required this.categoryId,
    required this.month,
    required this.limit,
  });

  final String categoryId;
  final DateTime month;
  final double limit;
}

class _BudgetEditorSheet extends StatefulWidget {
  const _BudgetEditorSheet({
    required this.categories,
    required this.month,
    this.budget,
  });

  final List<MobileCategory> categories;
  final DateTime month;
  final BudgetProgress? budget;

  @override
  State<_BudgetEditorSheet> createState() => _BudgetEditorSheetState();
}

class _BudgetEditorSheetState extends State<_BudgetEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _limitController;
  late String _categoryId;
  late DateTime _month;

  @override
  void initState() {
    super.initState();
    _limitController = TextEditingController(
      text: widget.budget?.limit.toStringAsFixed(2) ?? '',
    );
    _categoryId = widget.budget?.categoryId ?? '';
    _month = widget.month;
  }

  @override
  void dispose() {
    _limitController.dispose();
    super.dispose();
  }

  Future<void> _selectMonth() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _month,
      firstDate: DateTime(DateTime.now().year - 10),
      lastDate: DateTime(DateTime.now().year + 1),
      helpText: 'Choose a month',
    );
    if (selected != null && mounted) {
      setState(() => _month = DateTime.utc(selected.year, selected.month));
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      _BudgetDraft(
        categoryId: _categoryId,
        month: _month,
        limit: double.parse(_limitController.text.trim()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selectedCategory = widget.categories.any(
      (category) => category.id == _categoryId,
    )
        ? _categoryId
        : '';
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.budget == null ? 'Create budget' : 'Edit budget',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: selectedCategory,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Choose a category'),
                  ),
                  for (final category in widget.categories)
                    DropdownMenuItem(
                      value: category.id,
                      child: Text(category.name),
                    ),
                ],
                validator: (value) => value == null || value.isEmpty
                    ? 'Select a category.'
                    : null,
                onChanged: (value) {
                  if (value != null) setState(() => _categoryId = value);
                },
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _selectMonth,
                icon: const Icon(Icons.calendar_month_rounded, size: 18),
                label: Text(
                  'Month · ${_month.year}-${_month.month.toString().padLeft(2, '0')}',
                ),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _limitController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(
                    RegExp(r'^\d{0,10}(?:\.\d{0,2})?$'),
                  ),
                ],
                decoration: const InputDecoration(
                  labelText: 'Monthly limit',
                  prefixText: '₹ ',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final limit = double.tryParse(value?.trim() ?? '');
                  if (limit == null ||
                      !limit.isFinite ||
                      limit <= 0 ||
                      limit > 9999999999.99) {
                    return 'Enter a valid budget limit greater than zero.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _save,
                child: Text(
                  widget.budget == null ? 'Create budget' : 'Save changes',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocalAnalyticsPage extends StatefulWidget {
  const _LocalAnalyticsPage(
      {required this.transactions, this.recurringPayments = const []});

  final List<Map<String, Object?>> transactions;
  final List<Map<String, Object?>> recurringPayments;

  @override
  State<_LocalAnalyticsPage> createState() => _LocalAnalyticsPageState();
}

class _LocalAnalyticsPageState extends State<_LocalAnalyticsPage> {
  String _period = 'This month';
  DateTimeRange? _customRange;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final start = _period == 'Custom range' && _customRange != null
        ? DateTime(_customRange!.start.year, _customRange!.start.month,
            _customRange!.start.day)
        : switch (_period) {
            'This week' =>
              DateTime(now.year, now.month, now.day - now.weekday + 1),
            'Last month' => DateTime(now.year, now.month - 1),
            'Last 3 months' => DateTime(now.year, now.month - 2),
            'This year' => DateTime(now.year),
            _ => DateTime(now.year, now.month),
          };
    final end = _period == 'Custom range' && _customRange != null
        ? DateTime(_customRange!.end.year, _customRange!.end.month,
            _customRange!.end.day + 1)
        : _period == 'Last month'
            ? DateTime(now.year, now.month)
            : DateTime(now.year, now.month, now.day + 1);
    final previousStart = _period == 'Last month'
        ? DateTime(now.year, now.month - 2)
        : start.subtract(end.difference(start));
    final totals = LocalAccounting.totals(widget.transactions,
        fromInclusive: start.toUtc(), toExclusive: end.toUtc());
    final previous = LocalAccounting.totals(widget.transactions,
        fromInclusive: previousStart.toUtc(), toExclusive: start.toUtc());
    final categorySpending = LocalAccounting.categoryExpenses(
        widget.transactions,
        fromInclusive: start.toUtc(),
        toExclusive: end.toUtc());
    final priorCategories = LocalAccounting.categoryExpenses(
        widget.transactions,
        fromInclusive: previousStart.toUtc(),
        toExclusive: start.toUtc());
    final ordered = categorySpending.entries
        .where((entry) => entry.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final positiveCategorySpend =
        ordered.fold<double>(0, (sum, entry) => sum + entry.value);
    final categoryIncreases = categorySpending.entries
        .map((entry) => MapEntry(
            entry.key, entry.value - (priorCategories[entry.key] ?? 0)))
        .where((entry) => entry.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final merchantSpend = <String, double>{};
    final merchantCount = <String, int>{};
    for (final tx in LocalAccounting.confirmed(widget.transactions)) {
      if (tx['type'] != 'EXPENSE' ||
          (tx['classification'] ?? 'PAYMENT') != 'PAYMENT') {
        continue;
      }
      final date = DateTime.tryParse(tx['date'] as String? ?? '')?.toLocal();
      if (date == null || date.isBefore(start) || !date.isBefore(end)) continue;
      final name = tx['merchant'] as String? ?? 'Unknown merchant';
      merchantSpend.update(name, (v) => v + (tx['amount'] as num).toDouble(),
          ifAbsent: () => (tx['amount'] as num).toDouble());
      merchantCount.update(name, (count) => count + 1, ifAbsent: () => 1);
    }
    final merchants = merchantSpend.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final recurringMonthly = widget.recurringPayments
        .where((item) => item['isActive'] != false)
        .fold<double>(0, (sum, item) {
      final amount = (item['amount'] as num?)?.toDouble() ?? 0;
      return sum +
          switch (item['frequency']) {
            'WEEKLY' => amount * 52 / 12,
            'YEARLY' => amount / 12,
            _ => amount,
          };
    });
    return _SimplePage(
      title: 'Analytics',
      subtitle: 'Financial intelligence from confirmed activity.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(
            initialValue: _period,
            decoration: const InputDecoration(labelText: 'Period'),
            items: const [
              'This week',
              'This month',
              'Last month',
              'Last 3 months',
              'This year',
              'Custom range',
            ].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) async {
              if (v == null) return;
              if (v == 'Custom range') {
                final selected = await showDateRangePicker(
                  context: context,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now(),
                  initialDateRange: _customRange,
                );
                if (selected != null && mounted) {
                  setState(() {
                    _period = v;
                    _customRange = selected;
                  });
                }
              } else {
                setState(() {
                  _period = v;
                  _customRange = null;
                });
              }
            }),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: _AnalyticsMetric(
                  label: 'Income', amount: totals.income, color: _emerald)),
          const SizedBox(width: 10),
          Expanded(
              child: _AnalyticsMetric(
                  label: 'Expenses',
                  amount: totals.expenses,
                  color: const Color(0xFFFF9B87)))
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child: _PanelCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                const Text('NET SAVINGS',
                    style: TextStyle(color: _muted, fontSize: 10)),
                const SizedBox(height: 6),
                Text(formatInr(totals.net),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w800))
              ]))),
          const SizedBox(width: 8),
          Expanded(
              child: _PanelCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                const Text('SAVINGS RATE',
                    style: TextStyle(color: _muted, fontSize: 10)),
                const SizedBox(height: 6),
                Text(
                    totals.income <= 0
                        ? '—'
                        : '${(totals.net / totals.income * 100).round()}%',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w800))
              ])))
        ]),
        const SizedBox(height: 10),
        _PanelCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _CardHeading(
            title: 'CASH FLOW',
            trailing: 'INCOME VS EXPENSES',
          ),
          const SizedBox(height: 12),
          if (totals.income == 0 && totals.expenses == 0)
            const _EmptyState(
              icon: Icons.show_chart_rounded,
              title: 'Trend lines need real activity',
              message:
                  'Confirmed income and expenses will be compared over this period.',
            )
          else
            _CashFlowChart(
              transactions: widget.transactions,
              start: start,
              end: end,
            ),
          const SizedBox(height: 8),
          Text(
              totals.expenses <= 0
                  ? 'Average daily spending appears when expenses are recorded.'
                  : 'Average daily spend · ${formatInr(totals.expenses / (end.difference(start).inDays.clamp(1, 366)))}',
              style: const TextStyle(color: _muted, fontSize: 10)),
        ])),
        if (widget.recurringPayments.isNotEmpty) ...[
          const SizedBox(height: 10),
          _PanelCard(
              child: Row(children: [
            const Icon(Icons.event_repeat_rounded, color: _emerald),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const Text('Configured recurring commitments',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  Text(
                      '${formatInr(recurringMonthly)} estimated per month · active rules',
                      style: const TextStyle(color: _muted, fontSize: 10)),
                ])),
          ])),
        ],
        const SizedBox(height: 10),
        _PanelCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _CardHeading(title: 'PERIOD COMPARISON', trailing: 'PREVIOUS'),
          const SizedBox(height: 8),
          Text(previous.expenses <= 0
              ? 'More history is needed for a spending comparison.'
              : 'Spending ${totals.expenses >= previous.expenses ? 'increased' : 'decreased'} by ${formatInr((totals.expenses - previous.expenses).abs())}.'),
          const SizedBox(height: 4),
          Text('Previous period · ${formatInr(previous.expenses)}',
              style: const TextStyle(color: _muted, fontSize: 11))
        ])),
        const SizedBox(height: 10),
        _PanelCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _CardHeading(
              title: 'CATEGORY INTELLIGENCE', trailing: 'CONFIRMED'),
          const SizedBox(height: 8),
          if (ordered.isEmpty)
            const _EmptyState(
                icon: Icons.insights_rounded,
                title: 'No confirmed spending in this period',
                message:
                    'Captured transactions appear here after confirmation.')
          else ...[
            _InteractiveCategoryDonut(
                values: categorySpending, previous: priorCategories),
          ]
        ])),
        const SizedBox(height: 10),
        _PanelCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _CardHeading(
              title: 'WAYS TO SAVE', trailing: 'BASED ON YOUR DATA'),
          const SizedBox(height: 8),
          if (ordered.isEmpty)
            const Text(
                'Confirmed activity will reveal specific savings opportunities.',
                style: TextStyle(color: _muted, fontSize: 12))
          else
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  '${ordered.first.key} leads this period at ${formatInr(ordered.first.value)} (${positiveCategorySpend <= 0 ? 0 : (ordered.first.value / positiveCategorySpend * 100).round()}% of positive category spend). Reducing it by 10% would save approximately ${formatInr(ordered.first.value * .1)} over a similar period.',
                  style: const TextStyle(fontSize: 12, height: 1.4)),
              if (categoryIncreases.isNotEmpty &&
                  (priorCategories[categoryIncreases.first.key] ?? 0) > 0) ...[
                const SizedBox(height: 10),
                Text(
                    '${categoryIncreases.first.key} increased by ${formatInr(categoryIncreases.first.value)} versus the previous period. Returning to its previous level would save that amount.',
                    style: const TextStyle(fontSize: 12, height: 1.4)),
              ],
            ])
        ])),
        const SizedBox(height: 10),
        _PanelCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const _CardHeading(title: 'TOP MERCHANTS', trailing: 'BY SPEND'),
          const SizedBox(height: 5),
          if (merchants.isEmpty)
            const Text('Merchant rankings need confirmed expenses.',
                style: TextStyle(color: _muted, fontSize: 11))
          else
            for (final e in merchants.take(5))
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(e.key),
                  subtitle: Text(
                      '${merchantCount[e.key]} confirmed payment${merchantCount[e.key] == 1 ? '' : 's'}',
                      style: const TextStyle(fontSize: 10)),
                  trailing: Text(formatInr(e.value)))
        ])),
        const SizedBox(height: 8),
        const Text(
            'Transfers are excluded; pending, rejected, duplicate, and review-later records do not affect these figures. Refunds and reversals follow the shared accounting rules.',
            style: TextStyle(color: _muted, fontSize: 10)),
      ]),
    );
  }
}

/*
class _OLD_LocalAnalyticsPage extends StatelessWidget {
    final totals = LocalAccounting.totals(transactions);
    final categorySpending = LocalAccounting.categoryExpenses(transactions);
    return _SimplePage(
      title: 'Analytics',
      subtitle: 'Calculated on this device from confirmed local transactions.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _AnalyticsMetric(
                  label: 'Confirmed income',
                  amount: totals.income,
                  color: _emerald,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _AnalyticsMetric(
                  label: 'Confirmed expenses',
                  amount: totals.expenses,
                  color: const Color(0xFFFF9B87),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _AnalyticsMetric(
            label: 'Net recorded activity',
            amount: totals.net,
            color: totals.net >= 0 ? _emerald : const Color(0xFFFF9B87),
          ),
          const SizedBox(height: 10),
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardHeading(
                  title: 'Expense categories',
                  trailing: 'CONFIRMED',
                ),
                const SizedBox(height: 8),
                if (categorySpending.isEmpty)
                  const Text(
                    'Category totals appear after confirmed expenses are recorded.',
                    style: TextStyle(color: _muted, fontSize: 11),
                  )
                else
                  for (final entry in categorySpending.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(entry.key),
                      trailing: Text(formatInr(entry.value)),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Pending, rejected, and review-later candidates are excluded. Transfers are excluded from income and expenses; linked refunds and reversals adjust confirmed totals.',
            style: TextStyle(color: _muted, fontSize: 10),
          ),
        ],
      ),
    );
  }
}
*/

class _LocalBudgetsPage extends StatefulWidget {
  const _LocalBudgetsPage({
    required this.store,
    required this.budgets,
    required this.transactions,
    required this.recurringPayments,
    required this.onChanged,
  });

  final LocalFinanceStore store;
  final List<Map<String, Object?>> budgets;
  final List<Map<String, Object?>> transactions;
  final List<Map<String, Object?>> recurringPayments;
  final Future<void> Function() onChanged;

  @override
  State<_LocalBudgetsPage> createState() => _LocalBudgetsPageState();
}

class _LocalBudgetsPageState extends State<_LocalBudgetsPage> {
  bool _working = false;
  String? _error;

  Future<void> _edit({Map<String, Object?>? record}) async {
    final now = DateTime.now();
    final month = DateTime.tryParse('${record?['month'] ?? ''}-01') ??
        DateTime.utc(now.year, now.month);
    final categoryId = record?['categoryId'] as String?;
    final category = widget.store.categories
        .where((item) => item.id == categoryId)
        .firstOrNull;
    final budget = record == null || category == null
        ? null
        : BudgetProgress(
            id: record['id'] as String,
            categoryId: category.id,
            name: category.name,
            spent: 0,
            limit: (record['limit'] as num).toDouble(),
            color: _parseColorValue(category.color).toARGB32(),
            icon: Icons.category_outlined,
          );
    final draft = await showModalBottomSheet<_BudgetDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _BudgetEditorSheet(
        categories: widget.store.categories,
        month: month,
        budget: budget,
      ),
    );
    if (draft == null || !mounted) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await widget.store.saveBudget({
        ...?record,
        'id': record?['id'] ??
            'local:budget:${DateTime.now().microsecondsSinceEpoch}',
        'categoryId': draft.categoryId,
        'month':
            '${draft.month.year.toString().padLeft(4, '0')}-${draft.month.month.toString().padLeft(2, '0')}',
        'limit': draft.limit,
      });
      await widget.onChanged();
    } on PlatformException {
      if (mounted) setState(() => _error = 'Could not save this local budget.');
    } on ArgumentError {
      if (mounted) setState(() => _error = 'Budget details are invalid.');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  double _spent(Map<String, Object?> budget) {
    final month = budget['month'] as String;
    final start = DateTime.tryParse('$month-01')?.toUtc();
    if (start == null) return 0;
    final end = DateTime.utc(start.year, start.month + 1);
    final categoryId = budget['categoryId'];
    final inCategory =
        widget.transactions.where((item) => item['categoryId'] == categoryId);
    final category = widget.store.categories
        .where((item) => item.id == categoryId)
        .firstOrNull;
    if (category == null) return 0;
    return LocalAccounting.categoryExpenses(
          inCategory,
          fromInclusive: start,
          toExclusive: end,
        )[category.name] ??
        0;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final month = '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}';
    final currentBudgets =
        widget.budgets.where((item) => item['month'] == month).toList();
    final allocatedTotal = currentBudgets.fold<double>(
        0, (sum, item) => sum + (item['limit'] as num).toDouble());
    final spentTotal =
        currentBudgets.fold<double>(0, (sum, item) => sum + _spent(item));
    return _SimplePage(
      title: 'Budgets',
      subtitle: 'Local monthly category limits. Only confirmed expenses count.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            onPressed: _working ? null : () => _edit(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Create budget'),
          ),
          if (currentBudgets.isNotEmpty) ...[
            const SizedBox(height: 10),
            _PanelCard(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const _CardHeading(
                      title: 'MONTHLY CONTROL', trailing: 'CONFIRMED SPEND'),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                        child: Text('${formatInr(spentTotal)} spent',
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w800))),
                    Text(
                        spentTotal > allocatedTotal
                            ? '${formatInr(spentTotal - allocatedTotal)} over'
                            : '${formatInr(allocatedTotal - spentTotal)} left',
                        style: TextStyle(
                            color: spentTotal > allocatedTotal
                                ? const Color(0xFFFF9B87)
                                : _muted,
                            fontSize: 12))
                  ]),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                      value: allocatedTotal <= 0
                          ? 0
                          : (spentTotal / allocatedTotal)
                              .clamp(0, 1)
                              .toDouble()),
                  const SizedBox(height: 5),
                  Text(
                      '${allocatedTotal <= 0 ? 0 : (spentTotal / allocatedTotal * 100).round()}% of ${formatInr(allocatedTotal)} allocated',
                      style: const TextStyle(color: _muted, fontSize: 11)),
                ])),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          if (currentBudgets.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: _PanelCard(
                child: _EmptyState(
                  icon: Icons.pie_chart_outline_rounded,
                  title: 'No budgets this month',
                  message: 'Create a local category budget to track spending.',
                ),
              ),
            )
          else
            for (final budget in currentBudgets)
              Builder(builder: (context) {
                final category = widget.store.categories
                    .where((item) => item.id == budget['categoryId'])
                    .firstOrNull;
                final limit = (budget['limit'] as num).toDouble();
                final spent = _spent(budget);
                final remaining = limit - spent;
                final periodStart = DateTime.utc(now.year, now.month);
                final periodEnd = DateTime.utc(now.year, now.month + 1);
                final categoryId = budget['categoryId'];
                final qualifyingRecords =
                    LocalAccounting.confirmed(widget.transactions).where((t) {
                  if (t['categoryId'] != categoryId ||
                      t['type'] != 'EXPENSE' ||
                      (t['classification'] ?? 'PAYMENT') == 'TRANSFER') {
                    return false;
                  }
                  final date =
                      DateTime.tryParse(t['date'] as String? ?? '')?.toUtc();
                  return date != null &&
                      !date.isBefore(periodStart) &&
                      date.isBefore(periodEnd);
                }).length;
                final daysInMonth = periodEnd.difference(periodStart).inDays;
                final canForecast =
                    qualifyingRecords >= 3 && now.day >= 3 && spent > 0;
                final projection =
                    canForecast ? spent / now.day * daysInMonth : null;
                final progress = limit <= 0 ? 0.0 : spent / limit;
                final over = spent >= limit;
                final near = progress >= .8;
                return _PanelCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              category?.name ?? 'Category',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                          PopupMenuButton<String>(
                            onSelected: (value) {
                              if (value == 'edit') {
                                unawaited(_edit(record: budget));
                              } else if (value == 'delete') {
                                unawaited(_delete(budget));
                              }
                            },
                            itemBuilder: (context) => const [
                              PopupMenuItem(value: 'edit', child: Text('Edit')),
                              PopupMenuItem(
                                  value: 'delete', child: Text('Delete')),
                            ],
                          ),
                        ],
                      ),
                      Text(
                        '${formatInr(spent)} spent of ${formatInr(limit)} · ${remaining >= 0 ? '${formatInr(remaining)} remaining' : '${formatInr(-remaining)} over budget'}',
                        style: const TextStyle(color: _muted, fontSize: 11),
                      ),
                      const SizedBox(height: 8),
                      if (near)
                        Padding(
                            padding: const EdgeInsets.only(bottom: 7),
                            child: Row(children: [
                              Icon(
                                  over
                                      ? Icons.warning_rounded
                                      : Icons.trending_up_rounded,
                                  size: 15,
                                  color: const Color(0xFFFF9B87)),
                              const SizedBox(width: 6),
                              Expanded(
                                  child: Text(
                                      over
                                          ? 'Budget exceeded by ${formatInr(-remaining)}'
                                          : '${(progress * 100).round()}% used · approaching the limit',
                                      style: const TextStyle(
                                          color: Color(0xFFFF9B87),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700)))
                            ])),
                      LinearProgressIndicator(
                        value: limit <= 0 ? 0 : progress.clamp(0, 1).toDouble(),
                        color: over
                            ? const Color(0xFFE36363)
                            : near
                                ? const Color(0xFFF0A64A)
                                : _emerald,
                      ),
                      const SizedBox(height: 6),
                      Text(
                          canForecast
                              ? 'Pace forecast · ${formatInr(projection!)} by month end'
                              : 'Forecast appears after at least 3 confirmed category transactions this month.',
                          style: const TextStyle(color: _muted, fontSize: 10)),
                    ],
                  ),
                );
              }),
          LocalRecurringPaymentsPanel(
            store: widget.store,
            items: widget.recurringPayments,
            onChanged: widget.onChanged,
          ),
        ],
      ),
    );
  }

  Future<void> _delete(Map<String, Object?> budget) async {
    try {
      await widget.store.deleteBudget(budget['id'] as String);
      await widget.onChanged();
    } on PlatformException {
      if (mounted) {
        setState(() => _error = 'Could not delete the local budget.');
      }
    } on StateError {
      if (mounted) setState(() => _error = 'This budget was already removed.');
    }
  }
}

class _LocalUnavailablePage extends StatelessWidget {
  const _LocalUnavailablePage({
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => _SimplePage(
        title: title,
        subtitle: 'Unavailable in the local testing account.',
        child: _PanelCard(
          child: _EmptyState(
            icon: Icons.cloud_off_rounded,
            title: '$title require an authenticated account',
            message: message,
          ),
        ),
      );
}

class _TransactionDraft {
  const _TransactionDraft({
    required this.merchant,
    required this.amount,
    required this.description,
    required this.isIncome,
    required this.date,
    required this.categoryId,
    required this.classification,
    required this.sourceAccountId,
    required this.destinationAccountId,
    required this.transferPurpose,
    required this.reversalOfId,
    required this.accountId,
  });

  final String merchant;
  final double amount;
  final String description;
  final bool isIncome;
  final DateTime date;
  final String? categoryId;
  final String classification;
  final String? sourceAccountId;
  final String? destinationAccountId;
  final String? transferPurpose;
  final String? reversalOfId;
  final String? accountId;
}

class _FinancialAccountDraft {
  const _FinancialAccountDraft({
    required this.name,
    required this.accountType,
    required this.openingBalance,
    required this.openingBalanceDate,
  });

  final String name;
  final String accountType;
  final double? openingBalance;
  final DateTime? openingBalanceDate;
}

class _FinancialAccountEditorDialog extends StatefulWidget {
  const _FinancialAccountEditorDialog({this.account});

  final FinancialAccount? account;

  @override
  State<_FinancialAccountEditorDialog> createState() =>
      _FinancialAccountEditorDialogState();
}

class _FinancialAccountEditorDialogState
    extends State<_FinancialAccountEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _openingBalanceController = TextEditingController();
  String _accountType = 'OTHER';
  DateTime _openingBalanceDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.account?.name ?? '';
    _accountType = widget.account?.accountType ?? 'OTHER';
    if (widget.account?.openingBalance != null) {
      _openingBalanceController.text =
          widget.account!.openingBalance!.toStringAsFixed(2);
      _openingBalanceDate =
          widget.account!.openingBalanceDate ?? DateTime.now();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _openingBalanceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.account == null
            ? 'Add financial account'
            : 'Edit financial account'),
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Account name'),
                validator: (value) => (value?.trim().isNotEmpty ?? false)
                    ? null
                    : 'Enter an account name.',
              ),
              DropdownButtonFormField<String>(
                initialValue: _accountType,
                decoration: const InputDecoration(labelText: 'Account type'),
                items: const [
                  DropdownMenuItem(value: 'CASH', child: Text('Cash')),
                  DropdownMenuItem(value: 'CHECKING', child: Text('Checking')),
                  DropdownMenuItem(value: 'SAVINGS', child: Text('Savings')),
                  DropdownMenuItem(value: 'CREDIT', child: Text('Credit')),
                  DropdownMenuItem(
                    value: 'INVESTMENT',
                    child: Text('Investment'),
                  ),
                  DropdownMenuItem(value: 'OTHER', child: Text('Other')),
                ],
                onChanged: (value) =>
                    setState(() => _accountType = value ?? 'OTHER'),
              ),
              TextFormField(
                controller: _openingBalanceController,
                onChanged: (_) => setState(() {}),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Opening balance (optional)',
                  helperText:
                      'Leave blank when the starting balance is unknown.',
                  prefixText: '₹ ',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) return null;
                  final amount = double.tryParse(value.trim());
                  return amount == null || !amount.isFinite
                      ? 'Enter a valid balance.'
                      : null;
                },
              ),
              if (_openingBalanceController.text.trim().isNotEmpty)
                TextButton.icon(
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _openingBalanceDate,
                      firstDate: DateTime(1990),
                      lastDate: DateTime.now(),
                    );
                    if (picked != null && mounted) {
                      setState(() => _openingBalanceDate = picked);
                    }
                  },
                  icon: const Icon(Icons.calendar_today_rounded),
                  label: Text(
                    'Balance as of ${_openingBalanceDate.day}/${_openingBalanceDate.month}/${_openingBalanceDate.year}',
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!_formKey.currentState!.validate()) return;
              Navigator.pop(
                context,
                _FinancialAccountDraft(
                  name: _nameController.text.trim(),
                  accountType: _accountType,
                  openingBalance: _openingBalanceController.text.trim().isEmpty
                      ? null
                      : double.parse(_openingBalanceController.text.trim()),
                  openingBalanceDate:
                      _openingBalanceController.text.trim().isEmpty
                          ? null
                          : DateTime(
                              _openingBalanceDate.year,
                              _openingBalanceDate.month,
                              _openingBalanceDate.day,
                              12),
                ),
              );
            },
            child:
                Text(widget.account == null ? 'Save account' : 'Save changes'),
          ),
        ],
      );
}

class _TransactionEditorSheet extends StatefulWidget {
  const _TransactionEditorSheet({
    required this.categories,
    this.accounts = const [],
    this.existingTransactions = const [],
    this.transaction,
  });

  final List<MobileCategory> categories;
  final List<FinancialAccount> accounts;
  final List<RecentTransaction> existingTransactions;
  final RecentTransaction? transaction;

  @override
  State<_TransactionEditorSheet> createState() =>
      _TransactionEditorSheetState();
}

class _TransactionEditorSheetState extends State<_TransactionEditorSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _merchantController;
  late final TextEditingController _amountController;
  late final TextEditingController _descriptionController;
  late DateTime _date;
  late bool _isIncome;
  late String _categoryId;
  late String _classification;
  String? _sourceAccountId;
  String? _destinationAccountId;
  String? _transferPurpose;
  String? _reversalOfId;
  String? _accountId;
  bool _categoryChanged = false;

  @override
  void initState() {
    super.initState();
    final transaction = widget.transaction;
    _merchantController =
        TextEditingController(text: transaction?.merchant ?? '');
    _amountController = TextEditingController(
      text: transaction?.amount.toStringAsFixed(2) ?? '',
    );
    _descriptionController = TextEditingController();
    final date = transaction?.date ?? DateTime.now();
    _date = DateTime(date.year, date.month, date.day, 12);
    _isIncome = transaction?.isIncome ?? false;
    _categoryId = transaction?.categoryId ?? '';
    _classification = transaction?.classification ?? 'PAYMENT';
    _sourceAccountId = transaction?.sourceAccountId;
    _destinationAccountId = transaction?.destinationAccountId;
    _transferPurpose = transaction?.transferPurpose;
    _reversalOfId = transaction?.reversalOfId;
    _accountId = transaction?.accountId;
  }

  @override
  void dispose() {
    _merchantController.dispose();
    _amountController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(DateTime.now().year - 10),
      lastDate: DateTime(DateTime.now().year + 1),
    );
    if (selected != null && mounted) {
      setState(() =>
          _date = DateTime(selected.year, selected.month, selected.day, 12));
    }
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final amount = double.parse(_amountController.text.trim());
    final categoryId = _categoryChanged
        ? (_categoryId.isEmpty ? null : _categoryId)
        : widget.transaction?.categoryId;
    Navigator.pop(
      context,
      _TransactionDraft(
        merchant: _classification == 'TRANSFER'
            ? 'Internal transfer'
            : _merchantController.text.trim(),
        amount: amount,
        description: _descriptionController.text.trim(),
        isIncome: _isIncome,
        date: _date,
        categoryId: categoryId,
        classification: _classification,
        sourceAccountId: _sourceAccountId,
        destinationAccountId: _destinationAccountId,
        transferPurpose: _transferPurpose,
        reversalOfId: _reversalOfId,
        accountId: _classification == 'TRANSFER' ? null : _accountId,
      ),
    );
  }

  Widget _accountDropdown({
    required String label,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) {
    final isSource = label == 'From account';
    final selectedAccount =
        widget.accounts.any((account) => account.id == value) ? value : null;
    return DropdownButtonFormField<String>(
      initialValue: selectedAccount,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (final account in widget.accounts)
          DropdownMenuItem(value: account.id, child: Text(account.name)),
      ],
      validator: (selected) {
        if (selected == null) return 'Add and choose a financial account.';
        if ((isSource && selected == _destinationAccountId) ||
            (!isSource && selected == _sourceAccountId)) {
          return 'Choose two different accounts.';
        }
        return null;
      },
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    final transaction = widget.transaction;
    final categoryStillAvailable = _categoryId.isEmpty ||
        widget.categories.any((category) => category.id == _categoryId);
    final categoryValue = categoryStillAvailable ? _categoryId : '';
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          24 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      transaction == null
                          ? 'Add transaction'
                          : 'Edit transaction',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('Expense'),
                    icon: Icon(Icons.north_east_rounded),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('Income'),
                    icon: Icon(Icons.south_west_rounded),
                  ),
                ],
                selected: {_isIncome},
                onSelectionChanged: (selection) =>
                    setState(() => _isIncome = selection.first),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: _classification,
                decoration: const InputDecoration(
                  labelText: 'Transaction classification',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'PAYMENT', child: Text('Payment')),
                  DropdownMenuItem(value: 'REFUND', child: Text('Refund')),
                  DropdownMenuItem(value: 'REVERSAL', child: Text('Reversal')),
                  DropdownMenuItem(
                    value: 'TRANSFER',
                    child: Text('Internal transfer'),
                  ),
                ],
                onChanged: (value) => setState(() {
                  _classification = value ?? 'PAYMENT';
                  if (_classification != 'TRANSFER') {
                    _sourceAccountId = null;
                    _destinationAccountId = null;
                    _transferPurpose = null;
                  } else {
                    _categoryId = '';
                    _categoryChanged = true;
                  }
                  if (_classification != 'REFUND' &&
                      _classification != 'REVERSAL') {
                    _reversalOfId = null;
                  }
                }),
              ),
              if (_classification == 'TRANSFER') ...[
                const SizedBox(height: 12),
                _accountDropdown(
                  label: 'From account',
                  value: _sourceAccountId,
                  onChanged: (value) =>
                      setState(() => _sourceAccountId = value),
                ),
                const SizedBox(height: 10),
                _accountDropdown(
                  label: 'To account',
                  value: _destinationAccountId,
                  onChanged: (value) =>
                      setState(() => _destinationAccountId = value),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String?>(
                  initialValue: _transferPurpose,
                  decoration: const InputDecoration(
                    labelText: 'Transfer purpose',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                        value: 'PERSONAL', child: Text('Personal')),
                    DropdownMenuItem(
                        value: 'BILL_SPLIT', child: Text('Bill split')),
                    DropdownMenuItem(value: 'SAVINGS', child: Text('Savings')),
                    DropdownMenuItem(
                        value: 'INVESTMENT', child: Text('Investment')),
                    DropdownMenuItem(
                        value: 'DEBT_PAYMENT', child: Text('Debt payment')),
                    DropdownMenuItem(value: 'OTHER', child: Text('Other')),
                  ],
                  validator: (value) => _classification == 'TRANSFER' &&
                          (value == null || value.isEmpty)
                      ? 'Choose a transfer purpose.'
                      : null,
                  onChanged: (value) =>
                      setState(() => _transferPurpose = value),
                ),
              ],
              if (_classification != 'TRANSFER' &&
                  widget.accounts.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue:
                      widget.accounts.any((account) => account.id == _accountId)
                          ? _accountId
                          : null,
                  decoration: const InputDecoration(
                    labelText: 'Account (optional)',
                    border: OutlineInputBorder(),
                    helperText: 'Leave unselected when the account is unknown.',
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                        value: null, child: Text('Unknown')),
                    for (final account in widget.accounts)
                      DropdownMenuItem(
                          value: account.id, child: Text(account.name)),
                  ],
                  onChanged: (value) => setState(() => _accountId = value),
                ),
              ],
              if (_classification == 'REFUND' ||
                  _classification == 'REVERSAL') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _reversalOfId,
                  decoration: const InputDecoration(
                    labelText: 'Original payment',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final item in widget.existingTransactions.where(
                      (item) =>
                          item.classification == 'PAYMENT' &&
                          item.id != transaction?.id &&
                          (_classification != 'REFUND' || !item.isIncome),
                    ))
                      DropdownMenuItem(
                        value: item.id,
                        child: Text(
                          '${item.merchant} · ${formatInr(item.amount)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  validator: (value) =>
                      value == null ? 'Choose the original payment.' : null,
                  onChanged: (value) => setState(() => _reversalOfId = value),
                ),
              ],
              const SizedBox(height: 14),
              if (_classification != 'TRANSFER')
                TextFormField(
                  controller: _merchantController,
                  maxLength: 120,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Merchant or source',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) {
                    final text = value?.trim() ?? '';
                    if (text.isEmpty) return 'Enter a merchant or source.';
                    if (text.length > 120) {
                      return 'Use 120 characters or fewer.';
                    }
                    return null;
                  },
                ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _amountController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(
                    RegExp(r'^\d*\.?\d{0,2}'),
                  ),
                ],
                decoration: const InputDecoration(
                  labelText: 'Amount',
                  prefixText: '₹ ',
                  border: OutlineInputBorder(),
                ),
                validator: (value) {
                  final amount = double.tryParse(value?.trim() ?? '');
                  if (amount == null ||
                      !amount.isFinite ||
                      amount <= 0 ||
                      amount > 9999999999.99) {
                    return 'Enter a valid amount greater than zero.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              if (_classification != 'TRANSFER')
                DropdownButtonFormField<String>(
                  initialValue: categoryValue,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('Uncategorized'),
                    ),
                    for (final category in widget.categories)
                      DropdownMenuItem(
                        value: category.id,
                        child: Text(category.name),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() {
                        _categoryId = value;
                        _categoryChanged = true;
                      });
                    }
                  },
                ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _selectDate,
                icon: const Icon(Icons.calendar_today_rounded, size: 18),
                label: Text(
                  'Date · ${_date.day.toString().padLeft(2, '0')}/${_date.month.toString().padLeft(2, '0')}/${_date.year}',
                ),
              ),
              if (transaction == null) ...[
                const SizedBox(height: 14),
                TextFormField(
                  controller: _descriptionController,
                  maxLength: 500,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _save,
                child: Text(
                    transaction == null ? 'Save transaction' : 'Save changes'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryDraft {
  const _CategoryDraft({required this.name, required this.color});

  final String name;
  final String color;
}

class _CategoryEditorDialog extends StatefulWidget {
  const _CategoryEditorDialog({this.category});

  final MobileCategory? category;

  @override
  State<_CategoryEditorDialog> createState() => _CategoryEditorDialogState();
}

class _CategoryEditorDialogState extends State<_CategoryEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _colorController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.category?.name ?? '');
    _colorController = TextEditingController(
      text: widget.category?.color ?? '#57D6A0',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _colorController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop(
      context,
      _CategoryDraft(
        name: _nameController.text.trim(),
        color: _colorController.text.trim().toUpperCase(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(
          widget.category == null ? 'Add category' : 'Edit category',
        ),
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                maxLength: 80,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (value) {
                  final name = value?.trim() ?? '';
                  if (name.isEmpty) return 'Enter a category name.';
                  if (name.length > 80) return 'Use 80 characters or fewer.';
                  return null;
                },
              ),
              TextFormField(
                controller: _colorController,
                maxLength: 7,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Color',
                  hintText: '#57D6A0',
                ),
                validator: (value) =>
                    RegExp(r'^#[\da-fA-F]{6}$').hasMatch(value?.trim() ?? '')
                        ? null
                        : 'Enter a hex color such as #57D6A0.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _save,
            child: const Text('Save'),
          ),
        ],
      );
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    required this.api,
    required this.onSignOut,
    this.onSignIn = _ignoreVoidChange,
    required this.onSyncQueued,
    this.themeMode = ThemeMode.system,
    this.onThemeModeChanged = _ignoreThemeModeChange,
    this.appearanceError,
    this.localOnly = false,
    super.key,
  });

  final SpendWiseApi api;
  final VoidCallback onSignOut;
  final VoidCallback onSignIn;
  final Future<void> Function() onSyncQueued;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeModeChanged;
  final String? appearanceError;
  final bool localOnly;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  late Future<MobileAppPreferences> _preferences;
  late Future<List<PendingQueueItem>> _queue;
  late Future<bool> _notificationAccess;
  late Future<List<MobileCategory>> _categories;
  final NotificationCaptureBridge _notificationCapture =
      NotificationCaptureBridge();
  bool _savingPreferences = false;
  Future<void> _preferenceSaveTail = Future<void>.value();
  MobileAppPreferences? _latestPreferenceDraft;
  int _pendingPreferenceSaves = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _preferences = widget.api.loadPreferences();
    _queue = widget.api.pendingQueueItems;
    _notificationAccess = _notificationCapture.isEnabled;
    _categories = widget.localOnly
        ? Future.value(const <MobileCategory>[])
        : widget.api.loadCategories();
    unawaited(_restoreNativeReminderSettings());
  }

  Future<void> _restoreNativeReminderSettings() async {
    try {
      final preferences = await widget.api.loadPreferences();
      await _notificationCapture.updateReminderPreferences(
        remindersEnabled: preferences.remindersEnabled,
        quietHoursStartMinute: preferences.quietHoursStartMinute,
        quietHoursEndMinute: preferences.quietHoursEndMinute,
        reminderIntervalMinutes: preferences.reminderIntervalMinutes,
      );
    } on PlatformException {
      if (mounted) {
        _showSettingsError('Native reminder settings could not be restored.');
      }
    } on FormatException {
      if (mounted) {
        _showSettingsError('Saved reminder settings are invalid.');
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() {
        _notificationAccess = _notificationCapture.isEnabled;
      });
    }
  }

  Future<void> _openNotificationAccessSettings() async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enable payment notification access?'),
        content: const Text(
          'SpendWise will inspect notifications only from supported payment apps. Parsing stays on this device. Raw notification text is not queued or uploaded. You can revoke access in Android Settings at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open Android Settings'),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      await _notificationCapture.openSettings();
    } on PlatformException {
      _showSettingsError('Could not open Android notification settings.');
    }
  }

  Future<void> _requestNotificationPermission() async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Allow SpendWise review notifications?'),
        content: const Text(
          'SpendWise can show locally parsed, unconfirmed payment candidates with Confirm, Reject, and Review later actions. Actions are saved on this device first. Notification permission can be revoked in Android Settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    try {
      final granted =
          await _notificationCapture.requestNotificationPermission();
      if (granted) {
        await _notificationCapture.showPendingNotifications();
      }
      _showSettingsError(
        granted
            ? 'Review notifications are allowed.'
            : 'Notifications are off. Enable them in Android Settings to receive review actions.',
      );
    } on PlatformException {
      _showSettingsError('Could not request notification permission.');
    }
  }

  Future<void> _savePreferences(
    MobileAppPreferences current, {
    bool? locationConsent,
    bool? remindersEnabled,
    int? quietHoursStartMinute,
    int? quietHoursEndMinute,
    int? reminderIntervalMinutes,
    String? themeMode,
  }) async {
    final base = _latestPreferenceDraft ?? current;
    final next = MobileAppPreferences(
      locationConsent: locationConsent ?? base.locationConsent,
      remindersEnabled: remindersEnabled ?? base.remindersEnabled,
      quietHoursStartMinute:
          quietHoursStartMinute ?? base.quietHoursStartMinute,
      quietHoursEndMinute: quietHoursEndMinute ?? base.quietHoursEndMinute,
      reminderIntervalMinutes:
          reminderIntervalMinutes ?? base.reminderIntervalMinutes,
      themeMode: themeMode ?? base.themeMode,
    );
    _latestPreferenceDraft = next;
    _pendingPreferenceSaves++;
    if (mounted) {
      setState(() {
        _savingPreferences = true;
      });
    }

    final previousSave = _preferenceSaveTail;
    final save = previousSave.then((_) async {
      try {
        await widget.api.savePreferences(next);
        if (themeMode != null) {
          widget.onThemeModeChanged(_themeModeFromName(next.themeMode));
        }
        if (mounted) {
          setState(() {
            _preferences = Future.value(next);
          });
        }
        try {
          await _notificationCapture.updateReminderPreferences(
            remindersEnabled: next.remindersEnabled,
            quietHoursStartMinute: next.quietHoursStartMinute,
            quietHoursEndMinute: next.quietHoursEndMinute,
            reminderIntervalMinutes: next.reminderIntervalMinutes,
          );
        } on PlatformException {
          _showSettingsError(
            'Saved securely, but Android reminder settings could not be applied.',
          );
        }
      } on PlatformException {
        _showSettingsError('Secure settings storage is unavailable.');
      } on ArgumentError {
        _showSettingsError('That setting is invalid. Please try again.');
      } finally {
        _pendingPreferenceSaves--;
        if (_pendingPreferenceSaves == 0) {
          _latestPreferenceDraft = null;
        }
        if (mounted) {
          setState(() {
            _savingPreferences = _pendingPreferenceSaves > 0;
          });
        }
      }
    });
    _preferenceSaveTail = save;
    await save;
  }

  void _showSettingsError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _chooseQuietHour(
    MobileAppPreferences preferences, {
    required bool start,
  }) async {
    final minute = start
        ? preferences.quietHoursStartMinute
        : preferences.quietHoursEndMinute;
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minute ~/ 60, minute: minute % 60),
    );
    if (selected == null || !mounted) return;
    final selectedMinute = selected.hour * 60 + selected.minute;
    await _savePreferences(
      preferences,
      quietHoursStartMinute: start ? selectedMinute : null,
      quietHoursEndMinute: start ? null : selectedMinute,
    );
  }

  Future<void> _showQueueManager(List<PendingQueueItem> items) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.92,
        builder: (context, scrollController) => ListView(
          controller: scrollController,
          padding: const EdgeInsets.all(18),
          children: [
            const Text(
              'Pending local work',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              'Items are encrypted in secure storage. Remove affects only this device queue.',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            if (items.isEmpty)
              const _EmptyState(
                icon: Icons.task_alt_rounded,
                title: 'Queue is empty',
                message: 'New offline work will appear here.',
              )
            else
              for (final item in items)
                Material(
                  color: Colors.transparent,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.title),
                    subtitle: Text(item.subtitle),
                    trailing: IconButton(
                      tooltip: 'Remove from this device',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: item.removable
                          ? () => _confirmRemoveQueuedWork(item)
                          : null,
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmRemoveQueuedWork(PendingQueueItem item) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove queued item?'),
        content: const Text(
          'This removes the item from this device only. If it has not synced, it will not be sent to SpendWise.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (remove != true) return;
    try {
      await widget.api.removeQueuedWork(item.kind, item.id);
      if (!mounted) return;
      setState(() {
        _queue = widget.api.pendingQueueItems;
      });
      Navigator.of(context).pop();
    } on PlatformException {
      _showSettingsError('Could not update secure local storage.');
    } on StateError {
      _showSettingsError('Sign in again before managing queued work.');
    }
  }

  static String _clockLabel(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

  Future<void> _retrySync() async {
    await widget.onSyncQueued();
    if (mounted) {
      setState(() {
        _queue = widget.api.pendingQueueItems;
      });
    }
  }

  Future<void> _saveCategory({MobileCategory? category}) async {
    final draft = await showDialog<_CategoryDraft>(
      context: context,
      builder: (context) => _CategoryEditorDialog(category: category),
    );
    if (draft == null || !mounted) return;
    try {
      if (category == null) {
        await widget.api.createCategory(
          name: draft.name,
          color: draft.color,
        );
      } else {
        await widget.api.updateCategory(
          id: category.id,
          name: draft.name,
          color: draft.color,
        );
      }
      if (mounted) {
        setState(() => _categories = widget.api.loadCategories());
        _showSettingsError(
          category == null ? 'Category created.' : 'Category updated.',
        );
      }
    } on ApiException catch (error) {
      _showSettingsError(error.statusCode == 409
          ? 'A category with that name already exists.'
          : 'Could not save this category.');
    } on SocketException {
      _showSettingsError('Could not connect. Category was not saved.');
    } on TimeoutException {
      _showSettingsError(
          'The request timed out. Check categories before retrying.');
    } on HttpException {
      _showSettingsError('Could not connect. Category was not saved.');
    } on FormatException {
      _showSettingsError('The server returned an invalid category response.');
    } on StateError {
      _showSettingsError('Your session expired. Sign in again.');
    }
  }

  Future<void> _deleteCategory(MobileCategory category) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete category?'),
        content: Text(
          'Delete ${category.name}? Categories used by transactions or budgets may not be removable.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.api.deleteCategory(category.id);
      if (mounted) {
        setState(() => _categories = widget.api.loadCategories());
        _showSettingsError('Category deleted.');
      }
    } on ApiException catch (error) {
      _showSettingsError(error.statusCode == 409
          ? 'This category is used by transactions or budgets and cannot be deleted.'
          : 'Could not delete this category.');
    } on SocketException {
      _showSettingsError('Could not connect. Category was not deleted.');
    } on TimeoutException {
      _showSettingsError(
          'The request timed out. Check categories before retrying.');
    } on HttpException {
      _showSettingsError('Could not connect. Category was not deleted.');
    } on StateError {
      _showSettingsError('Your session expired. Sign in again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return _SimplePage(
      title: 'Settings',
      subtitle: 'Appearance, privacy controls, reminders, and pending work.',
      child: Column(
        children: [
          _PanelCard(
            child: FutureBuilder<MobileAppPreferences>(
              future: _preferences,
              builder: (context, snapshot) {
                final preferences = snapshot.data;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _CardHeading(
                      title: 'Appearance',
                      trailing: 'SYSTEM · LIGHT · DARK',
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<ThemeMode>(
                      initialValue: widget.themeMode,
                      decoration: const InputDecoration(
                        labelText: 'Theme',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: ThemeMode.system,
                          child: Text('Use device setting'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.light,
                          child: Text('Light'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.dark,
                          child: Text('Dark'),
                        ),
                      ],
                      onChanged: preferences == null || _savingPreferences
                          ? null
                          : (mode) {
                              if (mode != null) {
                                unawaited(_savePreferences(
                                  preferences,
                                  themeMode: mode.name,
                                ));
                              }
                            },
                    ),
                    if (widget.appearanceError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        widget.appearanceError!,
                        style: const TextStyle(color: Color(0xFFFF9B87)),
                      ),
                    ],
                    if (snapshot.hasError)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'Could not load appearance preferences.',
                          style: TextStyle(color: Color(0xFFFF9B87)),
                        ),
                      ),
                    if (_savingPreferences)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(minHeight: 2),
                      ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          if (!widget.localOnly) ...[
            _PanelCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: _CardHeading(
                          title: 'Categories',
                          trailing: 'ACCOUNT',
                        ),
                      ),
                      IconButton(
                        tooltip: 'Add category',
                        onPressed: () => _saveCategory(),
                        icon: const Icon(Icons.add_rounded),
                      ),
                    ],
                  ),
                  FutureBuilder<List<MobileCategory>>(
                    future: _categories,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Padding(
                          padding: EdgeInsets.all(8),
                          child: LinearProgressIndicator(minHeight: 2),
                        );
                      }
                      if (snapshot.hasError) {
                        return Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Could not load categories.',
                                style: TextStyle(
                                  color: Color(0xFFFF9B87),
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => setState(
                                () => _categories = widget.api.loadCategories(),
                              ),
                              child: const Text('Retry'),
                            ),
                          ],
                        );
                      }
                      final categories = snapshot.data ?? const [];
                      if (categories.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Text(
                            'No categories yet. Add categories to organize transactions and budgets.',
                            style: TextStyle(color: _muted, fontSize: 11),
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final category in categories)
                            Material(
                              color: Colors.transparent,
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  Icons.circle,
                                  size: 15,
                                  color: _parseColorValue(category.color),
                                ),
                                title: Text(category.name),
                                trailing: PopupMenuButton<String>(
                                  tooltip: 'Category actions',
                                  onSelected: (action) {
                                    if (action == 'edit') {
                                      unawaited(
                                          _saveCategory(category: category));
                                    } else if (action == 'delete') {
                                      unawaited(_deleteCategory(category));
                                    }
                                  },
                                  itemBuilder: (context) => const [
                                    PopupMenuItem(
                                      value: 'edit',
                                      child: Text('Edit'),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Delete'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          _PanelCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _CardHeading(
                    title: 'Backend configuration', trailing: 'ACCOUNT API'),
                const SizedBox(height: 15),
                const Text(
                  'Account data loads from your authenticated connection. Financial account data is not cached on this device.',
                  style: TextStyle(color: _muted, fontSize: 12, height: 1.5),
                ),
                const SizedBox(height: 14),
                SelectableText(
                  ApiConfig.baseUrl,
                  style: const TextStyle(
                      color: _emerald, fontSize: 11, fontFamily: 'monospace'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _PanelCard(
            child: FutureBuilder<MobileAppPreferences>(
              future: _preferences,
              builder: (context, snapshot) {
                final preferences = snapshot.data;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _CardHeading(
                      title: 'Capture status',
                      trailing: 'OPTIONAL',
                    ),
                    const SizedBox(height: 10),
                    FutureBuilder<bool>(
                      future: _notificationAccess,
                      builder: (context, accessSnapshot) {
                        final enabled = accessSnapshot.data ?? false;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Material(
                              color: Colors.transparent,
                              child: SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                value: enabled,
                                onChanged: (_) {
                                  unawaited(_openNotificationAccessSettings());
                                },
                                title: const Text('Payment notifications'),
                                subtitle: Text(
                                  enabled
                                      ? 'Android notification access is enabled. Supported alerts are parsed locally.'
                                      : 'Off by default. Enable access in Android Settings to parse supported payment alerts.',
                                ),
                              ),
                            ),
                            if (accessSnapshot.hasError)
                              const Text(
                                'Could not check notification access status.',
                                style: TextStyle(color: Color(0xFFFF9B87)),
                              ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: _openNotificationAccessSettings,
                                child: const Text(
                                  'Manage Android notification access',
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: _requestNotificationPermission,
                                icon: const Icon(
                                  Icons.notifications_active_outlined,
                                  size: 16,
                                ),
                                label: const Text(
                                  'Enable review notifications',
                                ),
                              ),
                            ),
                            const Text(
                              'Supported messaging-app notifications are parsed locally for explicit transaction alerts. No SMS permission is used; unsupported or ambiguous messages are ignored.',
                              style: TextStyle(
                                color: _muted,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const Divider(),
                    const Text(
                      'Optional location context',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Material(
                      color: Colors.transparent,
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: preferences?.locationConsent ?? false,
                        onChanged: preferences == null || _savingPreferences
                            ? null
                            : (enabled) {
                                unawaited(_setLocationConsent(
                                  preferences,
                                  enabled,
                                ));
                              },
                        title: const Text('Remember location consent'),
                        subtitle: const Text(
                          'Off by default. This build never accesses location; this preference does not enable capture.',
                        ),
                      ),
                    ),
                    if (snapshot.hasError)
                      const Text(
                        'Could not read saved preferences.',
                        style: TextStyle(color: Color(0xFFFF9B87)),
                      ),
                    if (_savingPreferences)
                      const LinearProgressIndicator(minHeight: 2),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          _PanelCard(
            child: FutureBuilder<MobileAppPreferences>(
              future: _preferences,
              builder: (context, snapshot) {
                final preferences = snapshot.data;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _CardHeading(
                      title: 'Review reminders',
                      trailing: 'ANDROID BEST EFFORT',
                    ),
                    Material(
                      color: Colors.transparent,
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: preferences?.remindersEnabled ?? false,
                        onChanged: preferences == null || _savingPreferences
                            ? null
                            : (enabled) {
                                unawaited(_savePreferences(
                                  preferences,
                                  remindersEnabled: enabled,
                                ));
                              },
                        title: const Text('Enable review reminders'),
                        subtitle: const Text(
                          'New candidates notify immediately. Unresolved items can remind after 10 minutes, then at the interval below.',
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: DropdownButtonFormField<int>(
                        initialValue:
                            preferences?.reminderIntervalMinutes ?? 24 * 60,
                        decoration: const InputDecoration(
                          labelText: 'Later reminder interval',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 24 * 60,
                            child: Text('Every day'),
                          ),
                          DropdownMenuItem(
                            value: 3 * 24 * 60,
                            child: Text('Every 3 days'),
                          ),
                          DropdownMenuItem(
                            value: 7 * 24 * 60,
                            child: Text('Every week'),
                          ),
                        ],
                        onChanged: preferences == null || _savingPreferences
                            ? null
                            : (minutes) {
                                if (minutes != null) {
                                  unawaited(_savePreferences(
                                    preferences,
                                    reminderIntervalMinutes: minutes,
                                  ));
                                }
                              },
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: preferences == null || _savingPreferences
                                ? null
                                : () => _chooseQuietHour(
                                      preferences,
                                      start: true,
                                    ),
                            child: Text(
                              'Quiet from ${_clockLabel(preferences?.quietHoursStartMinute ?? 22 * 60)}',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: preferences == null || _savingPreferences
                                ? null
                                : () => _chooseQuietHour(
                                      preferences,
                                      start: false,
                                    ),
                            child: Text(
                              'Until ${_clockLabel(preferences?.quietHoursEndMinute ?? 7 * 60)}',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Quiet hours use this device’s local time. Android may delay reminders during battery saving or background restrictions.',
                      style: TextStyle(color: _muted, fontSize: 10),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          _PanelCard(
            child: FutureBuilder<List<PendingQueueItem>>(
              future: _queue,
              builder: (context, snapshot) {
                final items = snapshot.data ?? const <PendingQueueItem>[];
                final candidates =
                    items.where((item) => item.kind == 'candidate').length;
                final actions =
                    items.where((item) => item.kind == 'review_action').length;
                final warnings = items
                    .where((item) => item.kind == 'possible_duplicate')
                    .length;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _CardHeading(
                      title: 'Pending work',
                      trailing: 'LOCAL ONLY · NO SYNC',
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.localOnly
                          ? 'Local capture candidates are stored by Android and remain in this test account. Server synchronization is disabled.'
                          : snapshot.hasError
                              ? 'Could not read the local queue.'
                              : '$candidates candidates · $actions actions · $warnings duplicate notices',
                      style: const TextStyle(color: _muted, fontSize: 11),
                    ),
                    if (!widget.localOnly) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: snapshot.hasError || items.isEmpty
                                ? null
                                : () => _showQueueManager(items),
                            icon: const Icon(Icons.list_alt_rounded),
                            label: const Text('Manage queue'),
                          ),
                          FilledButton.icon(
                            onPressed: items.isEmpty ? null : _retrySync,
                            icon: const Icon(Icons.sync_rounded),
                            label: const Text('Retry sync'),
                          ),
                        ],
                      ),
                    ],
                    if (snapshot.hasError)
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _queue = widget.api.pendingQueueItems;
                          });
                        },
                        child: const Text('Retry reading queue'),
                      ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          const _PanelCard(
            child: Row(
              children: [
                Icon(Icons.privacy_tip_outlined, color: _emerald, size: 20),
                SizedBox(width: 11),
                Expanded(
                  child: Text(
                    'Alert text is parsed locally and discarded. No raw SMS/notification content or credentials are queued.',
                    style: TextStyle(color: _muted, fontSize: 11, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (widget.localOnly)
            Column(
              children: [
                const Text(
                  'Your local data stays on this device. Sign in only when you want cloud backup and cross-device sync.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _muted, fontSize: 11),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: widget.onSignIn,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: const Text('Sign in or create an account'),
                ),
              ],
            )
          else
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: widget.onSignOut,
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Sign out'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _setLocationConsent(
    MobileAppPreferences preferences,
    bool enabled,
  ) async {
    if (enabled) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Location consent'),
          content: const Text(
            'Location capture is not available in this app build. Saving this preference does not request device permission or collect coordinates. You can turn it off at any time.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save preference'),
            ),
          ],
        ),
      );
      if (accepted != true) return;
    }
    await _savePreferences(preferences, locationConsent: enabled);
  }
}

class _SimplePage extends StatelessWidget {
  const _SimplePage({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 820;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(wide ? 34 : 18, 18, wide ? 34 : 18, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PageHeader(title: title, subtitle: subtitle),
              const SizedBox(height: 22),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _PanelCard extends StatelessWidget {
  const _PanelCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: child,
    );
  }
}

class _CardHeading extends StatelessWidget {
  const _CardHeading({required this.title, required this.trailing});

  final String title;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w700))),
        Text(trailing,
            style: const TextStyle(
                color: _muted,
                fontSize: 8,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.7)),
      ],
    );
  }
}

class _BrandLockup extends StatelessWidget {
  const _BrandLockup();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 35,
          height: 35,
          decoration: BoxDecoration(
              color: _emerald.withAlpha(25),
              borderRadius: BorderRadius.circular(12)),
          child: const Icon(Icons.account_balance_wallet_rounded,
              color: _emerald, size: 19),
        ),
        const SizedBox(width: 10),
        const Text('SpendWise',
            style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4)),
      ],
    );
  }
}

class _EnvironmentTag extends StatelessWidget {
  const _EnvironmentTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: _emerald.withAlpha(17),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: _emerald.withAlpha(40)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 6, color: _emerald),
          SizedBox(width: 7),
          Text('ACCOUNT VIEW',
              style: TextStyle(
                  color: _emerald,
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7)),
        ],
      ),
    );
  }
}

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count, this.compact = false});

  final int count;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: compact ? 23 : 31,
      height: compact ? 23 : 31,
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: _emerald,
          borderRadius: BorderRadius.circular(compact ? 8 : 10)),
      child: Text('$count',
          style: const TextStyle(
              color: _navy, fontSize: 11, fontWeight: FontWeight.w900)),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Icon(icon, color: _muted, size: 26),
            const SizedBox(height: 10),
            Text(title,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 5),
            Text(message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _muted, fontSize: 10)),
          ],
        ),
      ),
    );
  }
}

String formatInr(double amount) {
  final fixed = amount.abs().toStringAsFixed(2).split('.');
  final rounded = fixed[0];
  final grouped = StringBuffer();
  for (var index = 0; index < rounded.length; index++) {
    if (index > 0) {
      final remaining = rounded.length - index;
      if (remaining == 3 || (remaining > 3 && (remaining - 3) % 2 == 0)) {
        grouped.write(',');
      }
    }
    grouped.write(rounded[index]);
  }
  return '₹$grouped${fixed[1] == '00' ? '' : '.${fixed[1]}'}';
}

String _monthLabel(String value) {
  final parts = value.split('-');
  if (parts.length != 2) return value;
  final month = int.tryParse(parts[1]);
  const names = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  if (month == null || month < 1 || month > 12) return value;
  return names[month - 1];
}

String _currentMonthLabel() {
  final now = DateTime.now();
  return '${_monthLabel('${now.year}-${now.month.toString().padLeft(2, '0')}').toUpperCase()} ${now.year}';
}
