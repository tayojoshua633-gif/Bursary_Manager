// lib/screens/grants/grant_beneficiaries_screen.dart
// Grants & Scholarships → Beneficiaries: who is on which grant, and
// extend / end / edit / remove enrolments.
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../data/database_helper_wrapper.dart';
import '../../db/grants_db.dart';
import '../../utils/grant_helper.dart';
import 'grant_enrol_screen.dart';

class GrantBeneficiariesScreen extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  const GrantBeneficiariesScreen({super.key, required this.currentUser});

  @override
  State<GrantBeneficiariesScreen> createState() => _GrantBeneficiariesScreenState();
}

class _GrantBeneficiariesScreenState extends State<GrantBeneficiariesScreen> {
  final DatabaseHelperWrapper _db = DatabaseHelperWrapper();
  final TextEditingController _search = TextEditingController();

  bool _loading = true;
  List<Map<String, dynamic>> _enrolments = [];
  List<Map<String, dynamic>> _schemes = [];
  List<String> _sessions = [];
  int? _schemeFilter;
  String _statusFilter = 'Current';
  TermRef _current = const TermRef('1st Term', '');

  String get _user => (widget.currentUser['username'] ?? 'User').toString();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final term = await _db.getActiveTerm();
    final session = (await _db.getActiveSession())?['sessionName']?.toString() ?? '';
    _current = TermRef(term, session);
    _sessions = (await _db.getAllSessions())
        .map((s) => (s['sessionName'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toList();
    _schemes = await _db.getGrantSchemes();
    _enrolments = await _db.getGrantEnrolments();
    if (mounted) setState(() => _loading = false);
  }

  List<Map<String, dynamic>> get _visible {
    final q = _search.text.trim().toLowerCase();
    return _enrolments.where((e) {
      if (_schemeFilter != null && e['schemeId'] != _schemeFilter) return false;
      final status = GrantHelper.status(e, _current).$1;
      if (_statusFilter == 'Current' && !(status == 'Active' || status == 'Ending this term')) {
        return false;
      }
      if (_statusFilter != 'Current' && _statusFilter != 'All' && status != _statusFilter) return false;
      if (q.isEmpty) return true;
      final hay = '${GrantHelper.studentName(e)} ${e['admissionNo'] ?? ''} ${e['className'] ?? ''}'
          .toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  Future<void> _enrol() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => GrantEnrolScreen(currentUser: widget.currentUser)),
    );
    if (changed == true) await _load();
  }

  Future<void> _updateAllBills() async {
    final ids = _enrolments.map((e) => e['studentId'] as int).toSet().toList();
    if (ids.isEmpty) return;
    await GrantHelper.reviewAndApply(context,
        studentIds: ids, from: _current, title: 'Update this term\'s bills?');
  }

  // ---------------- actions ----------------
  Future<void> _extend(Map<String, dynamic> e) async {
    final start = GrantHelper.startOf(e);
    final end = GrantHelper.endOf(e);
    final base = end ?? _current;
    final choice = await showDialog<TermRef?>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Extend grant'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, base.plus(1)),
            child: Text('Add 1 term (ends ${base.plus(1)})'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, base.plus(3)),
            child: Text('Add 1 session (ends ${base.plus(3)})'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, const TermRef('', '')),
            child: const Text('Until removed (no end)'),
          ),
          SimpleDialogOption(
            onPressed: () async {
              final picked = await _pickTerm(ctx, 'New end term', base.plus(1));
              if (ctx.mounted) Navigator.pop(ctx, picked);
            },
            child: const Text('Choose end term…'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    final noEnd = choice.term.isEmpty;
    if (!noEnd && choice.key < start.key) {
      _snack('The end term cannot be before the start term (${start.toString()}).');
      return;
    }
    await _db.updateGrantEnrolment(
      e['id'] as int,
      {'endTerm': noEnd ? null : choice.term, 'endSession': noEnd ? null : choice.session},
      action: noEnd ? 'Extended: until removed' : 'Extended to $choice',
      by: _user,
    );
    await _afterChange(e, from: start);
  }

  Future<void> _end(Map<String, dynamic> e) async {
    final start = GrantHelper.startOf(e);
    final keepCurrent = start.key <= _current.key;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('End grant for ${GrantHelper.studentName(e)}'),
        children: [
          if (keepCurrent)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'after'),
              child: Text('End after this term ($_current)\nKeeps the grant on this term\'s bill.'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'before'),
            child: Text('End before this term\nRemoves the grant from $_current onwards.'),
          ),
        ],
      ),
    );
    if (choice == null) return;

    if (choice == 'after') {
      await _db.updateGrantEnrolment(e['id'] as int,
          {'endTerm': _current.term, 'endSession': _current.session},
          action: 'Ended after $_current', by: _user);
    } else {
      final last = _current.plus(-1);
      if (last.key < start.key) {
        // Never active before this term: remove the enrolment entirely.
        await _db.deleteGrantEnrolment(e['id'] as int);
      } else {
        await _db.updateGrantEnrolment(e['id'] as int,
            {'endTerm': last.term, 'endSession': last.session},
            action: 'Ended after $last', by: _user);
      }
    }
    await _afterChange(e, from: _current);
  }

  Future<void> _edit(Map<String, dynamic> e) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _EditEnrolmentDialog(
          enrolment: e, schemes: _schemes, sessions: _sessions, current: _current),
    );
    if (result == null) return;
    final oldStart = GrantHelper.startOf(e);
    final newScheme = _schemes.where((s) => s['id'] == result['schemeId']).firstOrNull;
    final moved = result['schemeId'] != e['schemeId'];
    try {
      await _db.updateGrantEnrolment(e['id'] as int, result,
          action: moved ? 'Moved from ${e['schemeName']} to ${newScheme?['name'] ?? 'another scheme'}' : 'Edited',
          by: _user);
    } catch (err) {
      if (!mounted) return;
      final msg = err.toString().replaceFirst(RegExp(r'^(Bad state|Exception): '), '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: Colors.red),
      );
      return;
    }
    final newStart = TermRef(result['startTerm'] as String, result['startSession'] as String);
    await _afterChange(e, from: oldStart.key < newStart.key ? oldStart : newStart);
  }

  Future<void> _delete(Map<String, dynamic> e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove from grant?'),
        content: Text(
          'Remove ${GrantHelper.studentName(e)} from "${e['schemeName']}" completely?\n\n'
          'To stop a grant but keep its history on past bills, use "End grant" instead.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _db.deleteGrantEnrolment(e['id'] as int);
    // All terms: the grant lines on every bill it was applied to.
    await _afterChange(e, from: null, title: 'Remove the grant from existing bills?');
  }

  Future<void> _afterChange(Map<String, dynamic> e,
      {required TermRef? from, String title = 'Update bills?'}) async {
    await _load();
    if (!mounted) return;
    await GrantHelper.reviewAndApply(context,
        studentIds: [e['studentId'] as int], from: from, title: title);
  }

  void _showHistory(Map<String, dynamic> e) {
    List history = [];
    try {
      history = jsonDecode((e['history'] ?? '[]').toString()) as List;
    } catch (_) {}
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('History – ${GrantHelper.studentName(e)}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if ((e['reference'] ?? '').toString().isNotEmpty) Text('Reference: ${e['reference']}'),
              if ((e['note'] ?? '').toString().isNotEmpty) Text('Note: ${e['note']}'),
              const SizedBox(height: 8),
              if (history.isEmpty) const Text('No history recorded.'),
              for (final h in history.reversed)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.history, size: 18),
                  title: Text('${h['action'] ?? ''}'),
                  subtitle: Text('${(h['at'] ?? '').toString().replaceFirst('T', ' ').split('.').first}'
                      '${h['by'] != null ? '  •  ${h['by']}' : ''}'),
                ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  Future<TermRef?> _pickTerm(BuildContext ctx, String title, TermRef initial) {
    return showDialog<TermRef>(
      context: ctx,
      builder: (_) => _TermPickerDialog(title: title, initial: initial, sessions: _sessions),
    );
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  // ---------------- UI ----------------
  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Grant Beneficiaries'),
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Apply grants to this term\'s bills',
            icon: const Icon(Icons.sync),
            onPressed: _loading ? null : _updateAllBills,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
        onPressed: _schemes.isEmpty ? null : _enrol,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Enrol Students'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      SizedBox(
                        width: 260,
                        child: TextField(
                          controller: _search,
                          decoration: const InputDecoration(
                            hintText: 'Search name, admission no, class',
                            prefixIcon: Icon(Icons.search),
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      SizedBox(
                        width: 240,
                        child: DropdownButtonFormField<int?>(
                          initialValue: _schemeFilter,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Scheme',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem<int?>(value: null, child: Text('All schemes')),
                            ..._schemes.map((s) => DropdownMenuItem<int?>(
                                value: s['id'] as int, child: Text(s['name'].toString()))),
                          ],
                          onChanged: (v) => setState(() => _schemeFilter = v),
                        ),
                      ),
                      SizedBox(
                        width: 200,
                        child: DropdownButtonFormField<String>(
                          initialValue: _statusFilter,
                          decoration: const InputDecoration(
                            labelText: 'Status',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: const ['Current', 'Ending this term', 'Starts later', 'Ended', 'Scheme off', 'All']
                              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (v) => setState(() => _statusFilter = v ?? 'Current'),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${visible.length} enrolment(s)  •  Current term: $_current',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                    ),
                  ),
                ),
                Expanded(
                  child: _schemes.isEmpty
                      ? const Center(child: Text('Create a grant scheme first (Grant Schemes page).'))
                      : visible.isEmpty
                          ? const Center(child: Text('No students match.'))
                          : RefreshIndicator(
                              onRefresh: _load,
                              child: ListView.builder(
                                padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                                itemCount: visible.length,
                                itemBuilder: (_, i) => _tile(visible[i]),
                              ),
                            ),
                ),
              ],
            ),
    );
  }

  Widget _tile(Map<String, dynamic> e) {
    final (status, color) = GrantHelper.status(e, _current);
    final cls = [e['className'], e['armName']]
        .where((p) => p != null && p.toString().isNotEmpty)
        .join(' ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.15),
          child: Icon(Icons.school, color: color),
        ),
        title: Text(
          GrantHelper.studentName(e) +
              ((e['studentActive'] ?? 1) == 0 ? '  (inactive)' : ''),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${e['admissionNo'] ?? ''}${cls.isNotEmpty ? '  •  $cls' : ''}\n'
          '${e['schemeName']}  •  ${GrantHelper.period(e)}',
        ),
        isThreeLine: true,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(status, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.bold)),
            ),
            PopupMenuButton<String>(
              onSelected: (v) {
                switch (v) {
                  case 'extend':
                    _extend(e);
                  case 'end':
                    _end(e);
                  case 'edit':
                    _edit(e);
                  case 'history':
                    _showHistory(e);
                  case 'delete':
                    _delete(e);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'extend', child: Text('Extend')),
                PopupMenuItem(value: 'end', child: Text('End grant')),
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'history', child: Text('History')),
                PopupMenuItem(value: 'delete', child: Text('Remove completely')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------
// Dialogs
// ----------------------------------------------------------------
class _TermPickerDialog extends StatefulWidget {
  final String title;
  final TermRef initial;
  final List<String> sessions;
  const _TermPickerDialog({required this.title, required this.initial, required this.sessions});

  @override
  State<_TermPickerDialog> createState() => _TermPickerDialogState();
}

class _TermPickerDialogState extends State<_TermPickerDialog> {
  late String _term = widget.initial.term;
  late String _session = widget.initial.session;

  @override
  Widget build(BuildContext context) {
    final sessions = {...widget.sessions, _session, widget.initial.plus(3).session}.toList()..sort();
    return AlertDialog(
      title: Text(widget.title),
      content: TermSessionPicker(
        term: _term,
        session: _session,
        sessions: sessions,
        onChanged: (t, s) => setState(() {
          _term = t;
          _session = s;
        }),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, TermRef(_term, _session)),
          child: const Text('OK'),
        ),
      ],
    );
  }
}

class _EditEnrolmentDialog extends StatefulWidget {
  final Map<String, dynamic> enrolment;
  final List<Map<String, dynamic>> schemes;
  final List<String> sessions;
  final TermRef current;
  const _EditEnrolmentDialog(
      {required this.enrolment, required this.schemes, required this.sessions, required this.current});

  @override
  State<_EditEnrolmentDialog> createState() => _EditEnrolmentDialogState();
}

class _EditEnrolmentDialogState extends State<_EditEnrolmentDialog> {
  late int _schemeId = widget.enrolment['schemeId'] as int;
  late TermRef _start = GrantHelper.startOf(widget.enrolment);
  late TermRef? _end = GrantHelper.endOf(widget.enrolment);
  late final TextEditingController _note =
      TextEditingController(text: widget.enrolment['note']?.toString() ?? '');
  late final TextEditingController _reference =
      TextEditingController(text: widget.enrolment['reference']?.toString() ?? '');

  @override
  void dispose() {
    _note.dispose();
    _reference.dispose();
    super.dispose();
  }

  List<String> get _sessions => {
        ...widget.sessions,
        _start.session,
        if (_end != null) _end!.session,
        widget.current.plus(3).session,
        widget.current.plus(6).session,
      }.toList()
        ..sort();

  @override
  Widget build(BuildContext context) {
    final invalid = _end != null && _end!.key < _start.key;
    return AlertDialog(
      title: Text('Edit – ${GrantHelper.studentName(widget.enrolment)}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<int>(
                initialValue: _schemeId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Grant scheme', border: OutlineInputBorder()),
                items: [
                  for (final s in widget.schemes)
                    if (s['isActive'] != 0 || s['id'] == widget.enrolment['schemeId'])
                      DropdownMenuItem(
                        value: s['id'] as int,
                        child: Text('${s['name']}${s['isActive'] == 0 ? ' (switched off)' : ''}',
                            overflow: TextOverflow.ellipsis),
                      ),
                ],
                onChanged: (v) => setState(() => _schemeId = v ?? _schemeId),
              ),
              Builder(builder: (_) {
                final s = widget.schemes.where((x) => x['id'] == _schemeId).firstOrNull;
                if (s == null) return const SizedBox(height: 12);
                return Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 12),
                  child: Text(GrantHelper.describe(s),
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                );
              }),
              const Text('Starts', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              TermSessionPicker(
                term: _start.term,
                session: _start.session,
                sessions: _sessions,
                onChanged: (t, s) => setState(() => _start = TermRef(t, s)),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Until removed (no end term)'),
                value: _end == null,
                onChanged: (v) => setState(() => _end = v == true ? null : _start.endOfSession),
              ),
              if (_end != null) ...[
                const Text('Ends after', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TermSessionPicker(
                  term: _end!.term,
                  session: _end!.session,
                  sessions: _sessions,
                  onChanged: (t, s) => setState(() => _end = TermRef(t, s)),
                ),
              ],
              if (invalid)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('The end term cannot be before the start term.',
                      style: TextStyle(color: Colors.red, fontSize: 12)),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _reference,
                decoration: const InputDecoration(
                  labelText: 'Reference (e.g. letter no.)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _note,
                decoration: const InputDecoration(labelText: 'Note', border: OutlineInputBorder()),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: invalid
              ? null
              : () => Navigator.pop(context, {
                    'schemeId': _schemeId,
                    'startTerm': _start.term,
                    'startSession': _start.session,
                    'endTerm': _end?.term,
                    'endSession': _end?.session,
                    'note': _note.text.trim(),
                    'reference': _reference.text.trim(),
                  }),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Term + session dropdowns side by side.
class TermSessionPicker extends StatelessWidget {
  final String term;
  final String session;
  final List<String> sessions;
  final void Function(String term, String session) onChanged;

  const TermSessionPicker({
    super.key,
    required this.term,
    required this.session,
    required this.sessions,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final list = {...sessions, session}.where((s) => s.isNotEmpty).toList()..sort();
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: grantTermNames.contains(term) ? term : grantTermNames.first,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Term', isDense: true, border: OutlineInputBorder()),
            items: grantTermNames.map((t) => DropdownMenuItem(value: t, child: Text(t))).toList(),
            onChanged: (v) => onChanged(v ?? term, session),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: DropdownButtonFormField<String>(
            key: ValueKey(list.join('|')),
            initialValue: session.isEmpty ? null : session,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Session', isDense: true, border: OutlineInputBorder()),
            items: list.map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
            onChanged: (v) => onChanged(term, v ?? session),
          ),
        ),
      ],
    );
  }
}
