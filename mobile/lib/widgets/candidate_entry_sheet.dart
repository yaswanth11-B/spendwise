import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../capture/financial_alert_parser.dart';
import '../capture/transaction_candidate_validation.dart';
import '../services/spendwise_api.dart';

class CandidateEntrySheet extends StatefulWidget {
  const CandidateEntrySheet({
    required this.api,
    super.key,
  });

  final SpendWiseApi api;

  @override
  State<CandidateEntrySheet> createState() => _CandidateEntrySheetState();
}

class _CandidateEntrySheetState extends State<CandidateEntrySheet> {
  final _formKey = GlobalKey<FormState>();
  final _merchant = TextEditingController();
  final _amount = TextEditingController();
  final _sourceTime = TextEditingController();
  final _alertText = TextEditingController();
  var _manualEntry = true;
  var _sourceKind = 'SMS';
  var _type = 'EXPENSE';
  var _working = false;
  String? _candidateId;
  String? _message;
  bool _isError = false;

  @override
  void dispose() {
    _merchant.dispose();
    _amount.dispose();
    _sourceTime.dispose();
    _alertText.dispose();
    super.dispose();
  }

  void _parseAlert() {
    final parsed = FinancialAlertParser.parse(
      text: _alertText.text,
      sourceKind: _sourceKind,
      detectedAt: DateTime.now(),
    );
    if (parsed == null) {
      setState(() {
        _candidateId = null;
        _message =
            'Could not safely parse this as one transaction. Enter its details manually instead.';
        _isError = true;
      });
      return;
    }

    final candidate = parsed.candidate;
    setState(() {
      _candidateId = candidate['candidateId'] as String;
      _merchant.text = candidate['merchant'] as String;
      _amount.text = (candidate['amount'] as num).toStringAsFixed(2);
      _type = candidate['type'] as String;
      _sourceTime.text = candidate['sourceTransactionAt'] as String? ?? '';
      _message =
          'Parsed on this device only. Check and correct every field before queueing.';
      _isError = false;
    });
  }

  Future<void> _queueCandidate() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _working = true;
      _message = null;
    });
    final sourceTime = _sourceTime.text.trim();
    final candidateId = _candidateId ?? _newManualId();
    try {
      await widget.api.enqueueCandidate({
        'candidateId': candidateId,
        'sourceKind': _manualEntry ? 'MANUAL' : _sourceKind,
        'merchant': _merchant.text.trim(),
        'amount': double.parse(_amount.text.trim().replaceAll(',', '')),
        'currency': 'INR',
        'type': _type,
        if (sourceTime.isNotEmpty) 'sourceTransactionAt': sourceTime,
        'detectedAt': DateTime.now().toUtc().toIso8601String(),
        'locationConsent': false,
      });
      if (mounted) Navigator.of(context).pop(true);
    } on StateError catch (error) {
      if (mounted) {
        setState(() {
          _message = error.message.toString();
          _isError = true;
        });
      }
    } on ArgumentError {
      if (mounted) {
        setState(() {
          _message = 'Check the transaction details and try again.';
          _isError = true;
        });
      }
    } on FormatException {
      if (mounted) {
        setState(() {
          _message = 'Check the transaction details and try again.';
          _isError = true;
        });
      }
    } on PlatformException {
      if (mounted) {
        setState(() {
          _message =
              'Secure local storage is unavailable. The item was not saved.';
          _isError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  String _newManualId() {
    final randomPart = Random.secure().nextInt(0x7fffffff);
    return 'manual:${DateTime.now().microsecondsSinceEpoch}:$randomPart';
  }

  @override
  Widget build(BuildContext context) {
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Add transaction candidate',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'This is a manual candidate, not confirmed activity. It stays out of totals until you review it.',
                  style: TextStyle(color: Color(0xFF8FA1B2), fontSize: 12),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Enter manually'),
                      selected: _manualEntry,
                      onSelected: (selected) {
                        if (!selected) return;
                        setState(() {
                          _manualEntry = true;
                          _candidateId = null;
                          _message = null;
                        });
                      },
                    ),
                    ChoiceChip(
                      label: const Text('Parse an alert locally'),
                      selected: !_manualEntry,
                      onSelected: (selected) {
                        if (!selected) return;
                        setState(() {
                          _manualEntry = false;
                          _candidateId = null;
                          _message = null;
                        });
                      },
                    ),
                  ],
                ),
                if (!_manualEntry) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _sourceKind,
                    decoration:
                        const InputDecoration(labelText: 'Alert source'),
                    items: const [
                      DropdownMenuItem(value: 'SMS', child: Text('SMS alert')),
                      DropdownMenuItem(
                        value: 'NOTIFICATION',
                        child: Text('Bank notification'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _sourceKind = value);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _alertText,
                    minLines: 3,
                    maxLines: 5,
                    maxLength: 12000,
                    decoration: const InputDecoration(
                      labelText: 'Alert text (processed on this device)',
                      helperText:
                          'Never paste OTPs, UPI PINs, passwords, or unrelated messages.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _parseAlert,
                    icon: const Icon(Icons.manage_search_rounded),
                    label: const Text('Parse and inspect fields'),
                  ),
                  const SizedBox(height: 14),
                ],
                if (_candidateId != null)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Parsed candidate · Review required · Not in totals',
                      style: TextStyle(
                        color: Color(0xFFFFC875),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                TextFormField(
                  controller: _merchant,
                  maxLength: 120,
                  decoration: const InputDecoration(
                    labelText: 'Merchant or description',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a merchant or description'
                      : null,
                ),
                TextFormField(
                  controller: _amount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Amount (INR)',
                    prefixText: '₹ ',
                  ),
                  validator: (value) =>
                      value == null || !isValidFormattedAmount(value)
                          ? 'Enter a valid INR amount with up to 2 decimals'
                          : null,
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'EXPENSE',
                      label: Text('Expense'),
                      icon: Icon(Icons.north_east_rounded),
                    ),
                    ButtonSegment(
                      value: 'INCOME',
                      label: Text('Income / refund'),
                      icon: Icon(Icons.south_west_rounded),
                    ),
                  ],
                  selected: {_type},
                  onSelectionChanged: (selection) =>
                      setState(() => _type = selection.first),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _sourceTime,
                  keyboardType: TextInputType.datetime,
                  decoration: const InputDecoration(
                    labelText: 'Source transaction time (optional)',
                    hintText: '2026-10-29T18:30:00+05:30',
                    helperText: 'Include Z or an explicit timezone offset.',
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) return null;
                    return isValidOffsetTimestamp(value.trim())
                        ? null
                        : 'Enter a real ISO timestamp with timezone offset';
                  },
                ),
                if (_message != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _message!,
                    style: TextStyle(
                      color: _isError
                          ? const Color(0xFFFF9B87)
                          : const Color(0xFF57D6A0),
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: _working ? null : _queueCandidate,
                  icon: _working
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_alt_rounded),
                  label: const Text('Save securely to sync queue'),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Alert text is never saved or uploaded. Only the corrected structured fields are queued.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF8FA1B2), fontSize: 10),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
