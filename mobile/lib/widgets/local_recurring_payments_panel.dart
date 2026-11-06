import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/local_finance_store.dart';

class LocalRecurringPaymentsPanel extends StatefulWidget {
  const LocalRecurringPaymentsPanel({
    required this.store,
    required this.items,
    required this.onChanged,
    super.key,
  });

  final LocalFinanceStore store;
  final List<Map<String, Object?>> items;
  final Future<void> Function() onChanged;

  @override
  State<LocalRecurringPaymentsPanel> createState() =>
      _LocalRecurringPaymentsPanelState();
}

class _LocalRecurringPaymentsPanelState
    extends State<LocalRecurringPaymentsPanel> {
  String? _error;
  bool _working = false;

  Future<void> _edit({Map<String, Object?>? item}) async {
    final draft = await showDialog<_RecurringPaymentDraft>(
      context: context,
      builder: (context) => _RecurringPaymentEditor(item: item),
    );
    if (draft == null || !mounted) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final nextDue = _day(draft.nextDueDate);
      await widget.store.saveRecurringPayment({
        ...?item,
        'id': item?['id'] ??
            'local:recurring:${DateTime.now().microsecondsSinceEpoch}',
        'description': draft.description,
        'amount': draft.amount,
        'frequency': draft.frequency,
        'startDate': item?['startDate'] ?? nextDue,
        'nextDueDate': nextDue,
        'isActive': item?['isActive'] ?? true,
      });
      await widget.onChanged();
    } on PlatformException {
      if (mounted) {
        setState(() => _error = 'Could not save this local payment.');
      }
    } on ArgumentError {
      if (mounted) {
        setState(() => _error = 'Recurring payment details are invalid.');
      }
    } on StateError catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _delete(Map<String, Object?> item) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete recurring payment?'),
        content: Text('Delete ${item['description']} from this device?'),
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
      await widget.store.deleteRecurringPayment(item['id'] as String);
      await widget.onChanged();
    } on PlatformException {
      if (mounted) {
        setState(() => _error = 'Could not delete this local payment.');
      }
    }
  }

  Future<void> _setActive(Map<String, Object?> item, bool active) async {
    try {
      await widget.store.saveRecurringPayment({...item, 'isActive': active});
      await widget.onChanged();
    } on PlatformException {
      if (mounted) {
        setState(() => _error = 'Could not update this local payment.');
      }
    } on ArgumentError {
      if (mounted) {
        setState(() => _error = 'Recurring payment details are invalid.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 18),
          const _RecurringHeading(),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: _working ? null : () => _edit(),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add recurring payment'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(color: Colors.red)),
            ),
          if (widget.items.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Track weekly, monthly, or yearly payments on this device.',
                style: TextStyle(fontSize: 11),
              ),
            )
          else
            for (final item in widget.items)
              Card(
                child: ListTile(
                  title: Text(item['description'] as String),
                  subtitle: Text(
                    '₹${(item['amount'] as num).toStringAsFixed(2)} · ${_frequencyName(item['frequency'] as String)} · Next ${_displayDate(item['nextDueDate'] as String)} · ${item['isActive'] == true ? 'Active' : 'Paused'}',
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) {
                      if (action == 'edit') unawaited(_edit(item: item));
                      if (action == 'delete') unawaited(_delete(item));
                      if (action == 'pause') unawaited(_setActive(item, false));
                      if (action == 'resume') unawaited(_setActive(item, true));
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: item['isActive'] == true ? 'pause' : 'resume',
                        child:
                            Text(item['isActive'] == true ? 'Pause' : 'Resume'),
                      ),
                      const PopupMenuItem(value: 'edit', child: Text('Edit')),
                      const PopupMenuItem(
                          value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ),
              ),
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Due dates are reminders only. SpendWise does not initiate payments or create transactions automatically.',
              style: TextStyle(fontSize: 10),
            ),
          ),
        ],
      );
}

class _RecurringHeading extends StatelessWidget {
  const _RecurringHeading();

  @override
  Widget build(BuildContext context) => const Text(
        'Recurring payments',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      );
}

class _RecurringPaymentDraft {
  const _RecurringPaymentDraft({
    required this.description,
    required this.amount,
    required this.frequency,
    required this.nextDueDate,
  });

  final String description;
  final double amount;
  final String frequency;
  final DateTime nextDueDate;
}

class _RecurringPaymentEditor extends StatefulWidget {
  const _RecurringPaymentEditor({this.item});

  final Map<String, Object?>? item;

  @override
  State<_RecurringPaymentEditor> createState() =>
      _RecurringPaymentEditorState();
}

class _RecurringPaymentEditorState extends State<_RecurringPaymentEditor> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _description;
  late final TextEditingController _amount;
  late String _frequency;
  late DateTime _nextDue;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _description = TextEditingController(
      text: item?['description'] as String? ?? '',
    );
    _amount = TextEditingController(
      text: item?['amount'] is num
          ? (item!['amount'] as num).toStringAsFixed(2)
          : '',
    );
    _frequency = item?['frequency'] as String? ?? 'MONTHLY';
    _nextDue = DateTime.tryParse(item?['nextDueDate'] as String? ?? '') ??
        DateTime.now();
  }

  @override
  void dispose() {
    _description.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.item == null
            ? 'Add recurring payment'
            : 'Edit recurring payment'),
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _description,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Name or payee'),
                validator: (value) => (value?.trim().isNotEmpty ?? false)
                    ? null
                    : 'Enter a name or payee.',
              ),
              TextFormField(
                controller: _amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                ],
                decoration: const InputDecoration(
                    labelText: 'Amount', prefixText: '₹ '),
                validator: (value) {
                  final parsed = double.tryParse(value?.trim() ?? '');
                  return parsed != null && parsed.isFinite && parsed > 0
                      ? null
                      : 'Enter an amount greater than zero.';
                },
              ),
              DropdownButtonFormField<String>(
                initialValue: _frequency,
                decoration: const InputDecoration(labelText: 'Frequency'),
                items: const [
                  DropdownMenuItem(value: 'WEEKLY', child: Text('Weekly')),
                  DropdownMenuItem(value: 'MONTHLY', child: Text('Monthly')),
                  DropdownMenuItem(value: 'YEARLY', child: Text('Yearly')),
                ],
                onChanged: (value) =>
                    setState(() => _frequency = value ?? 'MONTHLY'),
              ),
              TextButton.icon(
                onPressed: () async {
                  final date = await showDatePicker(
                    context: context,
                    initialDate: _nextDue,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (date != null && mounted) {
                    setState(() => _nextDue = date);
                  }
                },
                icon: const Icon(Icons.calendar_today_rounded),
                label: Text('Next payment · ${_displayDate(_day(_nextDue))}'),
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
              final amount = double.parse(_amount.text.trim());
              if ((amount * 100 - (amount * 100).round()).abs() > 0.0000001) {
                return;
              }
              Navigator.pop(
                context,
                _RecurringPaymentDraft(
                  description: _description.text.trim(),
                  amount: amount,
                  frequency: _frequency,
                  nextDueDate: _nextDue,
                ),
              );
            },
            child: const Text('Save'),
          ),
        ],
      );
}

String _day(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _displayDate(String value) {
  final date = DateTime.tryParse(value);
  if (date == null) return value;
  return '${date.day}/${date.month}/${date.year}';
}

String _frequencyName(String value) => switch (value) {
      'WEEKLY' => 'Weekly',
      'YEARLY' => 'Yearly',
      _ => 'Monthly',
    };
