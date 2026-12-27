// lib/screens/grants/grants_report_screen.dart
// Grants & Scholarships → Grants Report: how much was granted, by scheme,
// by sponsor and per student, for a term (from the "Less: ..." bill lines).
// Tabs: "All Schemes", then one tab per scheme. Print / Export PDF / Export
// Excel act on the open tab.
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../../data/database_helper_wrapper.dart';
import '../../utils/grant_helper.dart';
import '../../utils/grants_report.dart';
import '../../utils/pdf_export_helper.dart';
import '../../widgets/term_session_filter.dart';

class GrantsReportScreen extends StatefulWidget {
  const GrantsReportScreen({super.key});

  @override
  State<GrantsReportScreen> createState() => _GrantsReportScreenState();
}

class _GrantsReportScreenState extends State<GrantsReportScreen> {
  final DatabaseHelperWrapper _db = DatabaseHelperWrapper();

  bool _loading = true;
  bool _busy = false;
  List<String> _sessions = [];
  String? _term;
  String? _session;
  GrantReport _report = GrantReport.build(const []);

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
    _report = GrantReport.build(await _db.getGrantReport(term: _term, session: _session));
    if (mounted) setState(() => _loading = false);
  }

  String get _period => GrantReport.periodLabel(_term, _session);

  /// Tab 0 = All Schemes; tab n = the n-th scheme.
  GrantReportScheme? _schemeForTab(int index) =>
      index <= 0 || index > _report.schemes.length ? null : _report.schemes[index - 1];

  bool _ensureData() {
    if (!_report.isEmpty) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No grants on bills for this period')),
    );
    return false;
  }

  Future<void> _print(int tab) async {
    if (!_ensureData()) return;
    final scheme = _schemeForTab(tab);
    setState(() => _busy = true);
    try {
      final school = await _db.getSchoolProfile() ?? {};
      final bytes = await _report.buildPdf(schoolProfile: school, period: _period, scheme: scheme).save();
      if (mounted) setState(() => _busy = false);
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: 'Grants_Report.pdf');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Print failed: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _export(int tab, {required bool excel}) async {
    if (!_ensureData()) return;
    final report = _report;
    final scheme = _schemeForTab(tab);
    final period = _period;
    final label = scheme?.name ?? 'All Schemes';
    await PdfExportHelper.exportPdf(
      context,
      fileLabel: excel ? 'Excel' : 'PDF',
      generate: ({required bool saveToDownloads}) async {
        final school = await _db.getSchoolProfile() ?? {};
        return excel
            ? report.generateExcel(
                schoolProfile: school, period: period, scheme: scheme, saveToDownloads: saveToDownloads)
            : report.generatePdf(
                schoolProfile: school, period: period, scheme: scheme, saveToDownloads: saveToDownloads);
      },
      shareSubject: 'Grants Report - $label - $period',
      successMessage: 'Grants report ($label, $period) exported.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final schemes = _report.schemes;
    return DefaultTabController(
      // A new controller whenever the set of schemes changes (new period).
      key: ValueKey(schemes.map((s) => s.name).join('|')),
      length: schemes.length + 1,
      child: Builder(builder: (context) {
        final tabs = DefaultTabController.of(context);
        final disabled = _busy || _loading;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Grants Report'),
            backgroundColor: Colors.teal,
            foregroundColor: Colors.white,
            actions: [
              IconButton(
                icon: const Icon(Icons.print),
                tooltip: 'Print',
                onPressed: disabled ? null : () => _print(tabs.index),
              ),
              IconButton(
                icon: const Icon(Icons.picture_as_pdf),
                tooltip: 'Export PDF',
                onPressed: disabled ? null : () => _export(tabs.index, excel: false),
              ),
              IconButton(
                icon: const Icon(Icons.grid_on),
                tooltip: 'Export Excel',
                onPressed: disabled ? null : () => _export(tabs.index, excel: true),
              ),
            ],
            bottom: TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white70,
              indicatorColor: Colors.white,
              tabs: [
                const Tab(text: 'All Schemes'),
                for (final s in schemes) Tab(text: s.name),
              ],
            ),
          ),
          body: Column(
            children: [
              if (_busy) const LinearProgressIndicator(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: TermSessionFilter(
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
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : TabBarView(
                        children: [
                          _allSchemesTab(tabs),
                          for (final s in schemes) _schemeTab(s),
                        ],
                      ),
              ),
            ],
          ),
        );
      }),
    );
  }

  Widget _empty() => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No grants on bills for this period.'),
        ),
      );

  Widget _allSchemesTab(TabController tabs) {
    final r = _report;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _stat('Total granted', GrantHelper.money(r.total), Colors.teal),
            _stat('Students', '${r.students}', Colors.indigo),
            _stat('Schemes used', '${r.schemes.length}', Colors.orange),
          ],
        ),
        const SizedBox(height: 20),
        if (r.isEmpty)
          _empty()
        else ...[
          const Text('By sponsor', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const Divider(),
          for (final e in (r.bySponsor.entries.toList()..sort((a, b) => b.value.compareTo(a.value))))
            ListTile(
              dense: true,
              leading: Icon(e.key == 'School' ? Icons.school : Icons.handshake, color: Colors.teal),
              title: Text(GrantReport.sponsorText(e.key)),
              trailing: Text(GrantHelper.money(e.value), style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          const SizedBox(height: 16),
          const Text('By scheme', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const Divider(),
          for (var i = 0; i < r.schemes.length; i++)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.volunteer_activism, color: Colors.teal),
                title: Text(r.schemes[i].name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${GrantReport.sponsorText(r.schemes[i].sponsor)}  •  '
                    '${r.schemes[i].students} student(s)'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(GrantHelper.money(r.schemes[i].total),
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () => tabs.animateTo(i + 1),
              ),
            ),
        ],
      ],
    );
  }

  Widget _schemeTab(GrantReportScheme s) {
    final showPeriod = _term == null || _session == null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _stat('Total granted', GrantHelper.money(s.total), Colors.teal),
            _stat('Students', '${s.students}', Colors.indigo),
            _stat('Paid by', GrantReport.sponsorText(s.sponsor), Colors.orange),
          ],
        ),
        const SizedBox(height: 20),
        const Text('Students', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        const Divider(),
        for (var i = 0; i < s.lines.length; i++)
          ListTile(
            dense: true,
            leading: CircleAvatar(
              radius: 14,
              backgroundColor: Colors.teal.shade50,
              child: Text('${i + 1}', style: TextStyle(fontSize: 11, color: Colors.teal.shade800)),
            ),
            title: Text(s.lines[i].name),
            subtitle: Text([
              s.lines[i].admissionNo,
              s.lines[i].className,
              if (showPeriod) s.lines[i].period,
            ].where((p) => p.isNotEmpty).join('  •  ')),
            trailing: Text(GrantHelper.money(s.lines[i].amount),
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        const Divider(),
        ListTile(
          dense: true,
          title: const Text('TOTAL', style: TextStyle(fontWeight: FontWeight.bold)),
          trailing: Text(GrantHelper.money(s.total), style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      ],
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
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      );
}
