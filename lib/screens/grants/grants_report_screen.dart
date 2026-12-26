// lib/screens/grants/grants_report_screen.dart
// Grants & Scholarships → Grants Report: how much was granted, by scheme,
// by sponsor and per student, for a term (from the "Less: ..." bill lines).
import 'package:flutter/material.dart';
import '../../data/database_helper_wrapper.dart';
import '../../utils/grant_helper.dart';
import '../../widgets/term_session_filter.dart';

class GrantsReportScreen extends StatefulWidget {
  const GrantsReportScreen({super.key});

  @override
  State<GrantsReportScreen> createState() => _GrantsReportScreenState();
}

class _GrantsReportScreenState extends State<GrantsReportScreen> {
  final DatabaseHelperWrapper _db = DatabaseHelperWrapper();

  bool _loading = true;
  List<String> _sessions = [];
  String? _term;
  String? _session;
  List<Map<String, dynamic>> _rows = [];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _term = await _db.getActiveTerm();
    _session = (await _db.getActiveSession())?['sessionName']?.toString();
    _sessions = TermSessionFilter.sessionNames(await _db.getAllSessions(), _session);
    await _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    _rows = await _db.getGrantReport(term: _term, session: _session);
    if (mounted) setState(() => _loading = false);
  }

  double _amount(Map<String, dynamic> r) => (r['amount'] as num?)?.toDouble() ?? 0;

  @override
  Widget build(BuildContext context) {
    final total = _rows.fold<double>(0, (s, r) => s + _amount(r));
    final students = _rows.map((r) => r['studentId']).toSet().length;

    // scheme -> student -> amount
    final Map<String, Map<String, dynamic>> byScheme = {};
    final Map<String, double> bySponsor = {};
    for (final r in _rows) {
      final scheme = (r['schemeName'] ?? 'Deleted scheme').toString();
      final g = byScheme.putIfAbsent(scheme, () => {
            'sponsor': GrantHelper.sponsorLabel(r),
            'total': 0.0,
            'students': <String, Map<String, dynamic>>{},
          });
      g['total'] = (g['total'] as double) + _amount(r);
      final key = '${r['studentId']}|${r['term']}|${r['session']}';
      final st = (g['students'] as Map<String, Map<String, dynamic>>).putIfAbsent(key, () => {
            'name': GrantHelper.studentName(r),
            'admissionNo': r['admissionNo'],
            'class': [r['className'], r['armName']]
                .where((p) => p != null && p.toString().isNotEmpty)
                .join(' '),
            'period': '${r['term']} ${r['session']}',
            'amount': 0.0,
          });
      st['amount'] = (st['amount'] as double) + _amount(r);

      final sponsor = GrantHelper.sponsorLabel(r);
      bySponsor[sponsor] = (bySponsor[sponsor] ?? 0) + _amount(r);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Grants Report'),
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TermSessionFilter(
            sessions: _sessions,
            session: _session,
            term: _term,
            allowAll: true,
            onSessionChanged: (v) {
              _session = v;
              _load();
            },
            onTermChanged: (v) {
              _term = v;
              _load();
            },
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _stat('Total granted', GrantHelper.money(total), Colors.teal),
                _stat('Students', '$students', Colors.indigo),
                _stat('Schemes used', '${byScheme.length}', Colors.orange),
              ],
            ),
            const SizedBox(height: 20),
            if (_rows.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No grants on bills for this period.')),
              )
            else ...[
              const Text('By sponsor', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const Divider(),
              for (final e in (bySponsor.entries.toList()..sort((a, b) => b.value.compareTo(a.value))))
                ListTile(
                  dense: true,
                  leading: Icon(e.key == 'School' ? Icons.school : Icons.handshake, color: Colors.teal),
                  title: Text(e.key == 'School' ? 'School (waived)' : e.key),
                  trailing: Text(GrantHelper.money(e.value), style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
              const SizedBox(height: 16),
              const Text('By scheme', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              const Divider(),
              for (final e in byScheme.entries)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ExpansionTile(
                    leading: const Icon(Icons.volunteer_activism, color: Colors.teal),
                    title: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${e.value['sponsor']}  •  '
                        '${(e.value['students'] as Map).length} bill(s)'),
                    trailing: Text(GrantHelper.money(e.value['total'] as double),
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    children: [
                      for (final st in (e.value['students'] as Map<String, Map<String, dynamic>>).values)
                        ListTile(
                          dense: true,
                          title: Text(st['name'] as String),
                          subtitle: Text([
                            st['admissionNo'],
                            st['class'],
                            if (_term == null || _session == null) st['period'],
                          ].where((p) => p != null && p.toString().isNotEmpty).join('  •  ')),
                          trailing: Text(GrantHelper.money(st['amount'] as double)),
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, String value, Color color) => Container(
        width: 200,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
            const SizedBox(height: 4),
            Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      );
}
