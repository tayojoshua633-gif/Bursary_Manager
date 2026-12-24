import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Editable "Fee Assignments" section for the Import Preview screens
/// (Fee Items and Special Fee Items).
///
/// Each row in [assignments] is a map with at least `className`, `armName`,
/// `feeItemName` and `amount`. The widget edits the maps IN PLACE:
///   * `selected` (bool) - false when the user unticks the fee
///   * `amount` (num)    - updated when the user edits the amount
/// The import code must skip rows where `selected == false`.
class ImportAssignmentEditor extends StatefulWidget {
  final List<Map<String, dynamic>> assignments;
  final MaterialColor color;

  const ImportAssignmentEditor({
    super.key,
    required this.assignments,
    this.color = Colors.indigo,
  });

  @override
  State<ImportAssignmentEditor> createState() => _ImportAssignmentEditorState();
}

class _ImportAssignmentEditorState extends State<ImportAssignmentEditor> {
  final Map<String, List<Map<String, dynamic>>> _groups = {};
  final Map<Map<String, dynamic>, TextEditingController> _ctrls = {};

  @override
  void initState() {
    super.initState();
    for (final a in widget.assignments) {
      a['selected'] = a['selected'] ?? true;
      final className = a['className'] as String? ?? 'Unknown';
      final armName = a['armName'] as String?;
      final key = (armName != null && armName.isNotEmpty)
          ? '$className — $armName'
          : className;
      _groups.putIfAbsent(key, () => []).add(a);

      final amount = (a['amount'] as num?)?.toDouble() ?? 0;
      _ctrls[a] = TextEditingController(text: _plain(amount));
    }
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _plain(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  String _fmt(double val) {
    final digits = val.toStringAsFixed(0).split('');
    final buffer = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0 && digits[i - 1] != '-') {
        buffer.write(',');
      }
      buffer.write(digits[i]);
    }
    return '₦$buffer';
  }

  bool _isSelected(Map<String, dynamic> a) => a['selected'] != false;

  double _amount(Map<String, dynamic> a) =>
      (a['amount'] as num?)?.toDouble() ?? 0;

  void _setAll(Iterable<Map<String, dynamic>> rows, bool value) {
    setState(() {
      for (final a in rows) {
        a['selected'] = value;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.assignments;
    final selectedCount = all.where(_isSelected).length;
    final allSelected = selectedCount == all.length;
    final c = widget.color;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.school, color: c.shade700),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Fee Assignments (${_groups.length} class/arm)',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
            TextButton.icon(
              onPressed: () => _setAll(all, !allSelected),
              icon: Icon(allSelected ? Icons.deselect : Icons.select_all, size: 18),
              label: Text(allSelected ? 'Clear All' : 'Select All'),
            ),
          ],
        ),
        Text(
          '$selectedCount of ${all.length} fee(s) selected  •  tick the fees to import and edit amounts if needed',
          style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
        ),
        const Divider(),
        ..._groups.entries.map((entry) => _buildGroup(entry.key, entry.value)),
      ],
    );
  }

  Widget _buildGroup(String label, List<Map<String, dynamic>> rows) {
    final c = widget.color;
    final selected = rows.where(_isSelected).toList();
    final allOn = selected.length == rows.length;
    final someOn = selected.isNotEmpty && !allOn;
    final total = selected.fold<double>(0, (sum, a) => sum + _amount(a));

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(4, 4, 14, 4),
            decoration: BoxDecoration(
              color: c.shade50,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
            ),
            child: Row(
              children: [
                Checkbox(
                  value: allOn ? true : (someOn ? null : false),
                  tristate: true,
                  onChanged: (_) => _setAll(rows, !allOn),
                ),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: c.shade900,
                      fontSize: 14,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: selected.isEmpty ? Colors.grey.shade200 : Colors.green.shade100,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    selected.isEmpty ? 'Skipped' : 'Total: ${_fmt(total)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: selected.isEmpty ? Colors.grey.shade700 : Colors.green.shade800,
                    ),
                  ),
                ),
              ],
            ),
          ),
          ...rows.map(_buildRow),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _buildRow(Map<String, dynamic> a) {
    final on = _isSelected(a);
    final feeName = a['feeItemName'] as String? ?? 'Unknown';

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 14, 2),
      child: Row(
        children: [
          Checkbox(
            value: on,
            onChanged: (v) => setState(() => a['selected'] = v ?? false),
          ),
          Expanded(
            child: Text(
              feeName,
              style: TextStyle(
                fontSize: 13,
                color: on ? null : Colors.grey,
                decoration: on ? null : TextDecoration.lineThrough,
              ),
            ),
          ),
          SizedBox(
            width: 120,
            child: TextField(
              controller: _ctrls[a],
              enabled: on,
              textAlign: TextAlign.right,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              decoration: const InputDecoration(
                prefixText: '₦ ',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                border: OutlineInputBorder(),
              ),
              onChanged: (text) => setState(() {
                a['amount'] = double.tryParse(text.trim()) ?? 0;
              }),
            ),
          ),
        ],
      ),
    );
  }
}
