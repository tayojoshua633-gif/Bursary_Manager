// lib/screens/grants/grant_schemes_screen.dart
// Grants & Scholarships → Grant Schemes: create, edit, switch off.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/database_helper_wrapper.dart';
import '../../db/grants_db.dart';
import '../../utils/grant_helper.dart';

class GrantSchemesScreen extends StatefulWidget {
  const GrantSchemesScreen({super.key});

  @override
  State<GrantSchemesScreen> createState() => _GrantSchemesScreenState();
}

class _GrantSchemesScreenState extends State<GrantSchemesScreen> {
  final DatabaseHelperWrapper _db = DatabaseHelperWrapper();

  bool _loading = true;
  List<Map<String, dynamic>> _schemes = [];
  List<String> _currentFeeNames = [];
  TermRef _current = const TermRef('1st Term', '');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final term = await _db.getActiveTerm();
    final session = (await _db.getActiveSession())?['sessionName']?.toString() ?? '';
    _current = TermRef(term, session);

    final items = await _db.getFeeItems(term: term, session: session);
    final names = <String>{};
    for (final i in items) {
      final n = (i['name'] ?? '').toString().trim();
      if (n.isNotEmpty) names.add(n);
    }
    _currentFeeNames = names.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    _schemes = await _db.getGrantSchemes();
    if (mounted) setState(() => _loading = false);
  }

  /// Covered fee names that don't exist in the current term.
  List<String> _missingFees(Map<String, dynamic> s) {
    if ((s['coverage'] ?? 'all') == 'all') return [];
    final current = _currentFeeNames.map(normalizeFeeName).toSet();
    return GrantHelper.feeNames(s).where((n) => !current.contains(normalizeFeeName(n))).toList();
  }

  Future<void> _openForm([Map<String, dynamic>? scheme]) async {
    final saved = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _SchemeFormDialog(scheme: scheme, currentFeeNames: _currentFeeNames),
    );
    if (saved == null) return;

    if (scheme == null) {
      await _db.insertGrantScheme(saved);
    } else {
      await _db.updateGrantScheme(scheme['id'] as int, saved);
    }
    await _load();
    if (!mounted) return;

    // Changing a scheme that has students can change their current bills.
    if (scheme != null && ((scheme['enrolmentCount'] as num?) ?? 0) > 0) {
      final enrolments = await _db.getGrantEnrolments(schemeId: scheme['id'] as int);
      if (!mounted) return;
      await GrantHelper.reviewAndApply(
        context,
        studentIds: enrolments.map((e) => e['studentId'] as int).toSet().toList(),
        from: _current,
        title: 'Update this term\'s bills?',
      );
    }
  }

  Future<void> _toggleActive(Map<String, dynamic> s) async {
    final turningOff = (s['isActive'] ?? 1) == 1;
    await _db.updateGrantScheme(s['id'] as int, {'isActive': turningOff ? 0 : 1});
    await _load();
    if (!mounted) return;
    if (((s['enrolmentCount'] as num?) ?? 0) > 0) {
      final enrolments = await _db.getGrantEnrolments(schemeId: s['id'] as int);
      if (!mounted) return;
      await GrantHelper.reviewAndApply(
        context,
        studentIds: enrolments.map((e) => e['studentId'] as int).toSet().toList(),
        from: _current,
        title: turningOff ? 'Remove grant from this term\'s bills?' : 'Add grant to this term\'s bills?',
      );
    }
  }

  Future<void> _delete(Map<String, dynamic> s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete scheme?'),
        content: Text('Delete "${s['name']}"? This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _db.deleteGrantScheme(s['id'] as int);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e is StateError ? e.message : 'Could not delete: $e'),
        backgroundColor: Colors.red,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Grant Schemes'),
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('New Scheme'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _schemes.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'No grant schemes yet.\nTap "New Scheme" to create one, e.g. "Staff Child – 50% Tuition".',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                    itemCount: _schemes.length,
                    itemBuilder: (_, i) => _schemeCard(_schemes[i]),
                  ),
                ),
    );
  }

  Widget _schemeCard(Map<String, dynamic> s) {
    final active = (s['isActive'] ?? 1) == 1;
    final missing = _missingFees(s);
    final count = (s['enrolmentCount'] as num?)?.toInt() ?? 0;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.volunteer_activism, color: active ? Colors.teal : Colors.grey),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    s['name']?.toString() ?? '',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: active ? null : Colors.grey,
                    ),
                  ),
                ),
                if (!active)
                  const Chip(label: Text('Off'), visualDensity: VisualDensity.compact),
                PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'edit') _openForm(s);
                    if (v == 'toggle') _toggleActive(s);
                    if (v == 'delete') _delete(s);
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(value: 'toggle', child: Text(active ? 'Switch off' : 'Switch on')),
                    if (count == 0) const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 34),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(GrantHelper.describe(s), style: const TextStyle(fontSize: 13)),
                  const SizedBox(height: 2),
                  Text(
                    'Sponsor: ${GrantHelper.sponsorLabel(s)}  •  '
                    'Default: ${GrantHelper.durations[s['defaultDuration']] ?? 'Until removed'}  •  '
                    '$count student(s)',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                  if (missing.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      '⚠ Covers ${missing.map((m) => '"$m"').join(', ')}, which '
                      '${missing.length == 1 ? "doesn't" : "don't"} exist in $_current. '
                      'Edit the scheme to tick the new fee name.',
                      style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------
// Create / edit form
// ----------------------------------------------------------------
class _SchemeFormDialog extends StatefulWidget {
  final Map<String, dynamic>? scheme;
  final List<String> currentFeeNames;

  const _SchemeFormDialog({this.scheme, required this.currentFeeNames});

  @override
  State<_SchemeFormDialog> createState() => _SchemeFormDialogState();
}

class _SchemeFormDialogState extends State<_SchemeFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _sponsorName;
  late final TextEditingController _value;
  late final TextEditingController _cap;
  String _sponsorType = 'school';
  String _grantType = 'percent';
  String _coverage = 'all';
  String _duration = 'until_removed';
  bool _active = true;
  final Set<String> _fees = {};

  @override
  void initState() {
    super.initState();
    final s = widget.scheme ?? {};
    _name = TextEditingController(text: s['name']?.toString() ?? '');
    _description = TextEditingController(text: s['description']?.toString() ?? '');
    _sponsorName = TextEditingController(text: s['sponsorName']?.toString() ?? '');
    final v = (s['value'] as num?)?.toDouble();
    _value = TextEditingController(
        text: v == null ? '' : (v % 1 == 0 ? v.toStringAsFixed(0) : v.toString()));
    final cap = (s['maxPerTerm'] as num?)?.toDouble();
    _cap = TextEditingController(
        text: cap == null ? '' : (cap % 1 == 0 ? cap.toStringAsFixed(0) : cap.toString()));
    _sponsorType = (s['sponsorType'] ?? 'school').toString();
    _grantType = (s['grantType'] ?? 'percent').toString();
    _coverage = (s['coverage'] ?? 'all').toString();
    final d = (s['defaultDuration'] ?? 'until_removed').toString();
    _duration = GrantHelper.durations.containsKey(d) && d != 'custom' ? d : 'until_removed';
    _active = (s['isActive'] ?? 1) == 1;
    _fees.addAll(GrantHelper.feeNames(s));
  }

  @override
  void dispose() {
    for (final c in [_name, _description, _sponsorName, _value, _cap]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    if (_coverage != 'all' && _fees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tick at least one fee.')),
      );
      return;
    }
    Navigator.pop(context, {
      'name': _name.text.trim(),
      'description': _description.text.trim(),
      'sponsorType': _sponsorType,
      'sponsorName': _sponsorType == 'sponsor' ? _sponsorName.text.trim() : null,
      'grantType': _grantType,
      'value': _grantType == 'full' ? 100.0 : double.parse(_value.text.trim()),
      'coverage': _coverage,
      'feeNames': _coverage == 'all' ? <String>[] : _fees.toList(),
      'maxPerTerm': _cap.text.trim().isEmpty ? null : double.tryParse(_cap.text.trim()),
      'defaultDuration': _duration,
      'isActive': _active ? 1 : 0,
    });
  }

  @override
  Widget build(BuildContext context) {
    // Current-term fees plus any saved names no longer present.
    final current = widget.currentFeeNames;
    final currentNorm = current.map(normalizeFeeName).toSet();
    final missing = _fees.where((f) => !currentNorm.contains(normalizeFeeName(f))).toList();

    return AlertDialog(
      title: Text(widget.scheme == null ? 'New Grant Scheme' : 'Edit Grant Scheme'),
      content: SizedBox(
        width: 520,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'Scheme name',
                    hintText: 'e.g. Staff Child Scholarship',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a name' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _description,
                  decoration: const InputDecoration(
                    labelText: 'Description (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                _label('Who pays for it?'),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'school', label: Text('School waives it')),
                    ButtonSegment(value: 'sponsor', label: Text('Outside sponsor')),
                  ],
                  selected: {_sponsorType},
                  onSelectionChanged: (v) => setState(() => _sponsorType = v.first),
                ),
                if (_sponsorType == 'sponsor') ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _sponsorName,
                    decoration: const InputDecoration(
                      labelText: 'Sponsor name',
                      hintText: 'e.g. Lagos State Government',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        _sponsorType == 'sponsor' && (v ?? '').trim().isEmpty ? 'Enter the sponsor' : null,
                  ),
                ],
                const SizedBox(height: 16),
                _label('Grant'),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'percent', label: Text('% off')),
                    ButtonSegment(value: 'fixed', label: Text('Amount off')),
                    ButtonSegment(value: 'full', label: Text('Full waiver')),
                  ],
                  selected: {_grantType},
                  onSelectionChanged: (v) => setState(() => _grantType = v.first),
                ),
                if (_grantType != 'full') ...[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _value,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                    decoration: InputDecoration(
                      labelText: _grantType == 'percent' ? 'Percentage' : 'Amount per term',
                      suffixText: _grantType == 'percent' ? '%' : null,
                      prefixText: _grantType == 'fixed' ? '₦ ' : null,
                      border: const OutlineInputBorder(),
                    ),
                    validator: (v) {
                      final n = double.tryParse((v ?? '').trim());
                      if (n == null || n <= 0) return 'Enter a value above 0';
                      if (_grantType == 'percent' && n > 100) return 'Cannot be more than 100%';
                      return null;
                    },
                  ),
                ],
                const SizedBox(height: 16),
                _label('Which fees does it cover?'),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'all', label: Text('All fees')),
                    ButtonSegment(value: 'only', label: Text('Only these')),
                    ButtonSegment(value: 'except', label: Text('All except')),
                  ],
                  selected: {_coverage},
                  onSelectionChanged: (v) => setState(() => _coverage = v.first),
                ),
                if (_coverage != 'all') ...[
                  const SizedBox(height: 8),
                  Text(
                    _coverage == 'only'
                        ? 'Tick the fees this grant reduces:'
                        : 'Tick the fees this grant does NOT cover:',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                  ),
                  const SizedBox(height: 6),
                  if (current.isEmpty && missing.isEmpty)
                    const Text('No fee items in the current term yet.',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final name in current)
                        FilterChip(
                          label: Text(name),
                          selected: _fees.any((f) => normalizeFeeName(f) == normalizeFeeName(name)),
                          onSelected: (on) => setState(() {
                            _fees.removeWhere((f) => normalizeFeeName(f) == normalizeFeeName(name));
                            if (on) _fees.add(name);
                          }),
                        ),
                      for (final name in missing)
                        FilterChip(
                          label: Text('$name (not this term)'),
                          selected: true,
                          avatar: Icon(Icons.warning_amber, size: 16, color: Colors.orange.shade800),
                          onSelected: (_) => setState(() => _fees.remove(name)),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                TextFormField(
                  controller: _cap,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: const InputDecoration(
                    labelText: 'Maximum per term (optional)',
                    prefixText: '₦ ',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _duration,
                  decoration: const InputDecoration(
                    labelText: 'Default duration for new students',
                    border: OutlineInputBorder(),
                  ),
                  items: GrantHelper.durations.entries
                      .where((e) => e.key != 'custom')
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  onChanged: (v) => setState(() => _duration = v ?? 'until_removed'),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Scheme is on'),
                  subtitle: const Text('When off, it is not applied to any bill.'),
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, foregroundColor: Colors.white),
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
      );
}
