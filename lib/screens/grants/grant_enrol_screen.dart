// lib/screens/grants/grant_enrol_screen.dart
// Enrol students into a grant scheme. Start defaults to the current term,
// duration defaults to the scheme's default.
import 'package:flutter/material.dart';
import '../../data/database_helper_wrapper.dart';
import '../../utils/grant_helper.dart';
import 'grant_beneficiaries_screen.dart' show TermSessionPicker;

class GrantEnrolScreen extends StatefulWidget {
  final Map<String, dynamic> currentUser;
  const GrantEnrolScreen({super.key, required this.currentUser});

  @override
  State<GrantEnrolScreen> createState() => _GrantEnrolScreenState();
}

class _GrantEnrolScreenState extends State<GrantEnrolScreen> {
  final DatabaseHelperWrapper _db = DatabaseHelperWrapper();
  final TextEditingController _search = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final TextEditingController _reference = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  List<Map<String, dynamic>> _schemes = [];
  List<Map<String, dynamic>> _students = [];
  List<Map<String, dynamic>> _classes = [];
  List<Map<String, dynamic>> _enrolments = [];
  List<String> _sessions = [];

  int? _schemeId;
  int? _classFilter;
  String _duration = 'until_removed';
  bool _showDates = false;
  TermRef _current = const TermRef('1st Term', '');
  late TermRef _start = _current;
  TermRef? _customEnd;
  final Set<int> _selected = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _note.dispose();
    _reference.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final term = await _db.getActiveTerm();
    final session = (await _db.getActiveSession())?['sessionName']?.toString() ?? '';
    _current = TermRef(term, session);
    _start = _current;
    _schemes = await _db.getGrantSchemes(activeOnly: true);
    _students = await _db.getActiveStudentsWithDetails();
    _classes = await _db.getClasses();
    _enrolments = await _db.getGrantEnrolments();
    _sessions = (await _db.getAllSessions())
        .map((s) => (s['sessionName'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toList();
    if (_schemes.length == 1) _pickScheme(_schemes.first['id'] as int);
    if (mounted) setState(() => _loading = false);
  }

  void _pickScheme(int? id) {
    _schemeId = id;
    final s = _schemes.where((x) => x['id'] == id).firstOrNull;
    final d = (s?['defaultDuration'] ?? 'until_removed').toString();
    _duration = GrantHelper.durations.containsKey(d) ? d : 'until_removed';
  }

  TermRef? get _end => GrantHelper.endFor(_duration, _start, custom: _customEnd);

  List<String> get _sessionOptions => {
        ..._sessions,
        _current.session,
        _start.session,
        _current.plus(3).session,
        _current.plus(6).session,
        if (_customEnd != null) _customEnd!.session,
      }.toList()
        ..sort();

  /// Students already on the chosen scheme for a period overlapping the new one.
  Set<int> get _alreadyEnrolled {
    if (_schemeId == null) return {};
    final s = _start.key;
    final e = _end?.key ?? (1 << 30);
    return _enrolments.where((x) {
      if (x['schemeId'] != _schemeId) return false;
      final xs = GrantHelper.startOf(x).key;
      final xe = GrantHelper.endOf(x)?.key ?? (1 << 30);
      return xs <= e && s <= xe;
    }).map((x) => x['studentId'] as int).toSet();
  }

  List<Map<String, dynamic>> get _visibleStudents {
    final q = _search.text.trim().toLowerCase();
    return _students.where((s) {
      if (_classFilter != null && s['classId'] != _classFilter) return false;
      if (q.isEmpty) return true;
      return '${GrantHelper.studentName(s)} ${s['admissionNo'] ?? ''}'.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _save() async {
    if (_schemeId == null || _selected.isEmpty) return;
    final end = _end;
    if (_duration == 'custom' && end == null) {
      _snack('Choose the end term.');
      return;
    }
    if (end != null && end.key < _start.key) {
      _snack('The end term cannot be before the start term.');
      return;
    }

    setState(() => _saving = true);
    final user = (widget.currentUser['username'] ?? 'User').toString();
    final rows = _selected
        .map((id) => {
              'schemeId': _schemeId,
              'studentId': id,
              'startTerm': _start.term,
              'startSession': _start.session,
              'endTerm': end?.term,
              'endSession': end?.session,
              'note': _note.text.trim(),
              'reference': _reference.text.trim(),
              'createdBy': user,
            })
        .toList();

    try {
      final result = await _db.insertGrantEnrolments(rows);
      final inserted = (result['inserted'] as num?)?.toInt() ?? 0;
      final skipped = (result['skipped'] as num?)?.toInt() ?? 0;
      if (!mounted) return;
      _snack('$inserted student(s) enrolled'
          '${skipped > 0 ? ', $skipped skipped (already on this scheme)' : ''}');

      if (inserted > 0) {
        await GrantHelper.reviewAndApply(
          context,
          studentIds: _selected.toList(),
          from: _start,
          title: _start.key < _current.key
              ? 'Apply the grant to existing bills (including past terms)?'
              : 'Apply the grant to existing bills?',
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        _snack('Could not enrol: $e');
      }
    }
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Enrol Students on a Grant'),
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
      ),
      bottomNavigationBar: _loading
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: (_saving || _schemeId == null || _selected.isEmpty) ? null : _save,
                  icon: const Icon(Icons.check),
                  label: Text(_selected.isEmpty
                      ? 'Select students to enrol'
                      : 'Enrol ${_selected.length} student(s)'),
                ),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _schemes.isEmpty
              ? const Center(child: Text('No active grant schemes. Create one on the Grant Schemes page.'))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _setupCard(),
                    const SizedBox(height: 12),
                    _studentsCard(),
                  ],
                ),
    );
  }

  Widget _setupCard() {
    final scheme = _schemes.where((s) => s['id'] == _schemeId).firstOrNull;
    final end = _end;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<int>(
              initialValue: _schemeId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Grant scheme', border: OutlineInputBorder()),
              items: _schemes
                  .map((s) => DropdownMenuItem(value: s['id'] as int, child: Text(s['name'].toString())))
                  .toList(),
              onChanged: (v) => setState(() => _pickScheme(v)),
            ),
            if (scheme != null) ...[
              const SizedBox(height: 6),
              Text('${GrantHelper.describe(scheme)}  •  Sponsor: ${GrantHelper.sponsorLabel(scheme)}',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
            ],
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              key: ValueKey('dur-$_schemeId'),
              initialValue: _duration,
              decoration: const InputDecoration(labelText: 'Duration', border: OutlineInputBorder()),
              items: GrantHelper.durations.entries
                  .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                  .toList(),
              onChanged: (v) => setState(() {
                _duration = v ?? 'until_removed';
                if (_duration == 'custom') {
                  _customEnd ??= _start.endOfSession;
                  _showDates = true;
                }
              }),
            ),
            const SizedBox(height: 8),
            Text(
              'Starts: $_start   •   Ends: ${end == null ? 'Until removed' : end.toString()}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (_start.key < _current.key)
              Text('Starts before the current term: past bills will be offered for update.',
                  style: TextStyle(fontSize: 12, color: Colors.orange.shade800)),
            TextButton.icon(
              onPressed: () => setState(() => _showDates = !_showDates),
              icon: Icon(_showDates ? Icons.expand_less : Icons.expand_more),
              label: const Text('Change dates'),
            ),
            if (_showDates) ...[
              const Text('Start term', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 6),
              TermSessionPicker(
                term: _start.term,
                session: _start.session,
                sessions: _sessionOptions,
                onChanged: (t, s) => setState(() => _start = TermRef(t, s)),
              ),
              if (_duration == 'custom') ...[
                const SizedBox(height: 10),
                const Text('Ends after', style: TextStyle(fontSize: 12)),
                const SizedBox(height: 6),
                TermSessionPicker(
                  term: (_customEnd ?? _start).term,
                  session: (_customEnd ?? _start).session,
                  sessions: _sessionOptions,
                  onChanged: (t, s) => setState(() => _customEnd = TermRef(t, s)),
                ),
              ],
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _reference,
                    decoration: const InputDecoration(
                      labelText: 'Reference (optional)',
                      hintText: 'e.g. approval letter no.',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _note,
                    decoration: const InputDecoration(
                      labelText: 'Note (optional)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _studentsCard() {
    final visible = _visibleStudents;
    final already = _alreadyEnrolled;
    final selectable = visible.where((s) => !already.contains(s['id'])).map((s) => s['id'] as int).toList();
    final allSelected = selectable.isNotEmpty && selectable.every(_selected.contains);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('Students', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ),
                TextButton.icon(
                  onPressed: selectable.isEmpty
                      ? null
                      : () => setState(() {
                            if (allSelected) {
                              _selected.removeAll(selectable);
                            } else {
                              _selected.addAll(selectable);
                            }
                          }),
                  icon: Icon(allSelected ? Icons.deselect : Icons.select_all, size: 18),
                  label: Text(allSelected ? 'Clear shown' : 'Select shown'),
                ),
              ],
            ),
            Text('${_selected.length} selected', style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 240,
                  child: DropdownButtonFormField<int?>(
                    initialValue: _classFilter,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Class', isDense: true, border: OutlineInputBorder()),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('All classes')),
                      ..._classes.map((c) =>
                          DropdownMenuItem<int?>(value: c['id'] as int, child: Text(c['name'].toString()))),
                    ],
                    onChanged: (v) => setState(() => _classFilter = v),
                  ),
                ),
                SizedBox(
                  width: 260,
                  child: TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                      hintText: 'Search name or admission no',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (visible.isEmpty)
              const Padding(padding: EdgeInsets.all(12), child: Text('No students match.')),
            for (final s in visible)
              Builder(builder: (_) {
                final id = s['id'] as int;
                final isAlready = already.contains(id);
                final cls = [s['className'], s['armName']]
                    .where((p) => p != null && p.toString().isNotEmpty)
                    .join(' ');
                return CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: isAlready ? true : _selected.contains(id),
                  onChanged: isAlready
                      ? null
                      : (v) => setState(() => v == true ? _selected.add(id) : _selected.remove(id)),
                  title: Text(GrantHelper.studentName(s)),
                  subtitle: Text('${s['admissionNo'] ?? ''}${cls.isNotEmpty ? '  •  $cls' : ''}'
                      '${isAlready ? '  •  already on this scheme' : ''}'),
                );
              }),
          ],
        ),
      ),
    );
  }
}
