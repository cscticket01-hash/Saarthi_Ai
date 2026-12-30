import 'windows_appearance.dart';
import 'package:flutter/material.dart';

class WindowsFeeEditorRow {
  const WindowsFeeEditorRow({required this.id, required this.name, required this.amount,
    required this.onDelete, this.frequency = 'monthly', this.onFrequency});
  final int id;
  final TextEditingController name;
  final TextEditingController amount;
  final String frequency;
  final ValueChanged<String>? onFrequency;
  final VoidCallback onDelete;
}

/// Presentation only. Persistence, protected editing and school identity belong
/// to the owner screen; rows have stable IDs while names are freely editable.
class WindowsFeeSettingsLayout extends StatelessWidget {
  const WindowsFeeSettingsLayout({super.key, this.scrollController, required this.classes, required this.selectedClass,
    required this.session, required this.sessions, required this.loading, required this.failed,
    required this.saving, required this.editing, required this.rows, required this.onClass,
    required this.onSession, required this.onAdd, this.onCopyFromClass, required this.onChanged, required this.onSave,
    required this.onEdit, required this.onCancel, required this.onRetry});
  final ScrollController? scrollController;
  final List<String> classes, sessions;
  final String selectedClass, session;
  final bool loading, failed, saving, editing;
  final List<WindowsFeeEditorRow> rows;
  final ValueChanged<String> onClass, onSession;
  final VoidCallback onAdd, onChanged, onSave, onEdit, onCancel, onRetry;
  final VoidCallback? onCopyFromClass;
  static Color get _teal => WindowsAppearance.primary;
  static Color get _muted => WindowsAppearance.foreground(Colors.white60);
  static Color get _border => WindowsAppearance.outline(Colors.white24);

  InputDecoration _input(String hint, {String? prefix}) => InputDecoration(
    hintText: hint,
    prefixIcon: prefix == null ? null : Center(child: Text(prefix.trim(), style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)))),
    prefixIconConstraints: prefix == null ? null : const BoxConstraints(minWidth: 38, maxWidth: 38),
    hintStyle: TextStyle(fontFamily: 'Segoe UI', color: _muted),
    prefixStyle: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)), isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    filled: true, fillColor: WindowsAppearance.background(const Color(0xFF0D171C)),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: _border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: _border)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: _teal, width: 1.5)),
  );

  Widget _selector(BuildContext context, {required String label, required String value,
    required List<String> options, required ValueChanged<String> onChanged}) => InputDecorator(
      decoration: _input(label).copyWith(labelText: label, labelStyle: TextStyle(fontFamily: 'Segoe UI', color: _muted)),
      child: DropdownButtonHideUnderline(child: DropdownButton<String>(
        value: options.contains(value) ? value : null, isExpanded: true, isDense: true,
        dropdownColor: WindowsAppearance.background(const Color(0xFF172229)), style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: WindowsAppearance.foreground(Colors.white)),
        items: options.map((item) => DropdownMenuItem(value: item, child: Text(item))).toList(),
        onChanged: saving || loading ? null : (value) { if (value != null) onChanged(value); },
      )),
    );

  Widget _backButton(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      key: const ValueKey('fees-back'),
      onPressed: saving ? null : () => Navigator.maybePop(context),
      icon: const Icon(Icons.arrow_back_rounded, size: 19),
      label: const Text('Back', style: TextStyle(fontWeight: FontWeight.w700)),
    ),
  );

  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context); return Scaffold(
    backgroundColor: WindowsAppearance.background(const Color(0xFF0B141A)),
    body: SafeArea(child: LayoutBuilder(builder: (context, constraints) {WindowsAppearance.watch(context);
      final wide = constraints.maxWidth >= 1000 && MediaQuery.textScalerOf(context).scale(16) < 25;
      final content = _content(context, wide);
      return Row(children: [
        if (wide) SizedBox(width: 210, child: Container(
          decoration: BoxDecoration(
            color: WindowsAppearance.background(const Color(0xFF111B21)),
            border: Border(right: BorderSide(color: _border)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
              child: _backButton(context),
            ),
            Expanded(child: ListView(children: classes.map((item) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              child: Material(color: item == selectedClass ? _teal.withValues(alpha: 0.16) : Colors.transparent,
                borderRadius: BorderRadius.circular(10), child: ListTile(selected: item == selectedClass,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                title: Text(item, style: TextStyle(fontFamily: 'Segoe UI', color: item == selectedClass ? _teal : _muted,
                  fontWeight: item == selectedClass ? FontWeight.w800 : FontWeight.normal)),
                onTap: saving || loading ? null : () => onClass(item))),
            )).toList())),
          ]),
        )),
        Expanded(child: content),
      ]);
    })),
  ); }

  double _sumFrequency(String freq) {
    var sum = 0.0;
    for (final r in rows) {
      if (r.frequency == freq) {
        sum += double.tryParse(r.amount.text.trim()) ?? 0.0;
      }
    }
    return sum;
  }

  Widget _content(BuildContext context, bool wide) {
    final monthlyTotal = _sumFrequency('monthly');
    final annualTotal = _sumFrequency('annual') + _sumFrequency('once');
    return Column(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(wide ? 36 : 16, 18, wide ? 36 : 16, 10),
        child: Row(children: [
          if (!wide) Padding(padding: const EdgeInsets.only(right: 8), child: _backButton(context)),
          Expanded(
            child: Text(
              '$selectedClass — Fee Structure',
              style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 22, fontWeight: FontWeight.w800),
            ),
          ),
          SizedBox(
            width: wide ? 210 : 160,
            child: _selector(context, label: 'Academic session', value: session, options: sessions, onChanged: onSession),
          ),
        ]),
      ),
      Expanded(child: loading ? Center(child: CircularProgressIndicator(color: _teal))
        : failed ? Center(child: FilledButton(onPressed: onRetry, child: const Text('Retry loading fees')))
        : SingleChildScrollView(controller: scrollController, padding: EdgeInsets.fromLTRB(wide ? 36 : 16, 8, wide ? 36 : 16, 16),
          child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1150),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (!wide) ...[
                _selector(context, label: 'Class', value: selectedClass, options: classes, onChanged: onClass),
                const SizedBox(height: 14),
              ],
              Container(padding: EdgeInsets.all(wide ? 20 : 14),
                decoration: BoxDecoration(color: WindowsAppearance.background(const Color(0xFF111B21)), borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: _border)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Fees', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 16, fontWeight: FontWeight.w700)),
                      if (editing) Wrap(spacing: 8, children: [
                        if (onCopyFromClass != null)
                          OutlinedButton.icon(key: const ValueKey('copy-fee-class'), onPressed: saving ? null : onCopyFromClass,
                            style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)), foregroundColor: _teal, side: BorderSide(color: _border)),
                            icon: const Icon(Icons.copy_all_rounded, size: 17), label: const Text('Copy from Class')),
                        OutlinedButton.icon(key: const ValueKey('add-fee'), onPressed: saving ? null : onAdd,
                          style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)), foregroundColor: _teal, side: BorderSide(color: _teal)),
                          icon: const Icon(Icons.add, size: 18), label: const Text('Add fee')),
                      ]),
                    ],
                  ),
                  Divider(height: 24, color: _border),
                  if (wide) Padding(padding: const EdgeInsets.only(left: 44, bottom: 10), child: Row(children: [
                    Expanded(flex: 7, child: Text('Fee name', style: TextStyle(fontFamily: 'Segoe UI', color: _muted))),
                    const SizedBox(width: 20), Expanded(flex: 3, child: Text('Amount', style: TextStyle(fontFamily: 'Segoe UI', color: _muted))),
                    const SizedBox(width: 18), SizedBox(width: 150, child: Text('Billing', style: TextStyle(fontFamily: 'Segoe UI', color: _muted))),
                    const SizedBox(width: 12), SizedBox(width: 48, child: Text('Action', style: TextStyle(fontFamily: 'Segoe UI', color: _muted))),
                  ])),
                  if (rows.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text('No fee rows. Use Add fee to create one.', style: TextStyle(fontFamily: 'Segoe UI', color: _muted))),
                  for (var i = 0; i < rows.length; i++) Padding(key: ValueKey('fee-row-${rows[i].id}'),
                    padding: const EdgeInsets.only(bottom: 10), child: _row(rows[i], i, wide)),
                ]),
              ),
            ]),
          )),
        )),
      Container(
        padding: EdgeInsets.symmetric(horizontal: wide ? 36 : 16, vertical: 12),
        decoration: BoxDecoration(
          color: WindowsAppearance.background(const Color(0xFF111B21)),
          border: Border(top: BorderSide(color: _border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 16,
                runSpacing: 6,
                children: [
                  Text('Monthly Total: ₹${monthlyTotal.toStringAsFixed(0)}',
                    style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontWeight: FontWeight.w800, fontSize: 14)),
                  Text('Annual / One-time: ₹${annualTotal.toStringAsFixed(0)}',
                    style: TextStyle(fontFamily: 'Segoe UI', color: _muted, fontWeight: FontWeight.w600, fontSize: 13)),
                ],
              ),
            ),
            if (editing)
              TextButton(onPressed: saving ? null : onCancel, child: Text('Cancel', style: TextStyle(fontFamily: 'Segoe UI', color: _muted))),
            const SizedBox(width: 8),
            FilledButton.icon(onPressed: saving ? null : editing ? onSave : onEdit,
              style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)), backgroundColor: WindowsAppearance.primary, foregroundColor: WindowsAppearance.onPrimary,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
              icon: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(editing ? Icons.save_outlined : Icons.lock_open, size: 18),
              label: Text(saving ? 'Saving...' : editing ? 'Save changes' : 'Edit Fee Structure')),
          ],
        ),
      ),
    ]);
  }

  Widget _row(WindowsFeeEditorRow row, int index, bool wide) {
    final name = editing ? TextField(key: ValueKey('fee-name-${row.id}'), controller: row.name,
      enabled: !saving, maxLength: 100, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
      onChanged: (_) => onChanged(), decoration: _input('Enter fee name').copyWith(counterText: ''))
      : Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text(row.name.text, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white))));
    final amount = editing ? TextField(key: ValueKey('fee-amount-${row.id}'), controller: row.amount,
      enabled: !saving, keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)), onChanged: (_) => onChanged(), decoration: _input('Amount', prefix: '₹ '))
      : Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Text('₹ ${row.amount.text.isEmpty ? '0' : row.amount.text}', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white))));
    final cadence = SizedBox(width: 150, child: DropdownButtonFormField<String>(
      key: ValueKey('fee-billing-${row.id}'),
      value: const {'monthly', 'annual', 'once'}.contains(row.frequency) ? row.frequency : 'monthly',
      isExpanded: true,
      decoration: _input('Billing'),
      items: const [
        DropdownMenuItem(value: 'monthly', child: Text('Monthly')),
        DropdownMenuItem(value: 'annual', child: Text('Annual')),
        DropdownMenuItem(value: 'once', child: Text('One-time')),
      ],
      onChanged: saving || !editing ? null : (v) {
        if (v != null) row.onFrequency?.call(v);
      },
    ));
    final action = SizedBox(width: 48, child: editing ? IconButton(key: ValueKey('delete-fee-${row.id}'),
      tooltip: 'Delete fee row ${index + 1}', onPressed: saving ? null : row.onDelete,
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
        foregroundColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.hovered) || states.contains(WidgetState.focused)
              ? const Color(0xFFFF6B7A)
              : _muted),
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.hovered)
              ? const Color(0xFFFF6B7A).withValues(alpha: 0.14)
              : Colors.transparent),
        side: WidgetStateProperty.resolveWith((states) =>
          BorderSide(color: states.contains(WidgetState.hovered)
              ? const Color(0xFFFF6B7A).withValues(alpha: 0.45)
              : _border.withValues(alpha: 0.5))),
      ),
      icon: const Icon(Icons.delete_outline, size: 19)) : const SizedBox());
    if (!wide) return Container(padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(border: Border.all(color: _border), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 10),
        Row(children: [Expanded(child: amount), const SizedBox(width: 12), Expanded(child: cadence), if (editing) ...[const SizedBox(width: 12), action]]) ]));
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      SizedBox(width: 44, child: Text('${index + 1}'.padLeft(2, '0'), style: TextStyle(fontFamily: 'Segoe UI', color: _muted))),
      Expanded(flex: 7, child: name), const SizedBox(width: 20), Expanded(flex: 3, child: amount),
      const SizedBox(width: 18), cadence, const SizedBox(width: 12), action,
    ]);
  }
}
