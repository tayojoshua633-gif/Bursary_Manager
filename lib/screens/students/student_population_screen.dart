// lib/screens/students/student_population_screen.dart

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../../data/database_helper_wrapper.dart';
import '../../utils/pdf_export_helper.dart';
import '../../utils/student_population_report.dart';

/// Student Population: number of ACTIVE students (boys & girls) per class,
/// per school division and in total. Tap a class to see its arms. Print,
/// PDF and Excel export follow the current division filter and arm toggle.
class StudentPopulationScreen extends StatefulWidget {
  static const pageId = 'student_management/population';

  const StudentPopulationScreen({super.key});

  @override
  State<StudentPopulationScreen> createState() => _StudentPopulationScreenState();
}

class _StudentPopulationScreenState extends State<StudentPopulationScreen> {
  final DatabaseHelperWrapper _db = DatabaseHelperWrapper();

  StudentPopulation? _all;
  // Division filter: null = all divisions; -1 = Unallocated.
  int? _divisionFilter;
  bool _showArms = false;
  bool _loading = true;
  bool _busy = false;
  final Set<int?> _expanded = {};

  static const int _unallocatedKey = -1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        _db.getActiveStudents(),
        _db.getClasses(),
        _db.getArms(),
        _db.getAllSchoolDivisions(),
      ]);
      final divisions = results[3];
      final classDivision = <int, int>{};
      for (final d in divisions) {
        final divisionId = d['id'] as int?;
        if (divisionId == null) continue;
        for (final alloc in await _db.getClassesByDivision(divisionId)) {
          final classId = alloc['classId'] as int?;
          if (classId != null) classDivision[classId] = divisionId;
        }
      }
      final population = StudentPopulationReport.build(
        students: results[0],
        classes: results[1],
        arms: results[2],
        divisions: divisions,
        classDivision: classDivision,
      );
      if (!mounted) return;
      setState(() {
        _all = population;
        // Drop a filter whose division no longer has active students.
        if (_divisionFilter != null && _divisionOptions().every((d) => _keyOf(d) != _divisionFilter)) {
          _divisionFilter = null;
        }
        _loading = false;
      });
    } catch (e) {
      debugPrint('Error loading student population: $e');
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error loading student population: $e'), backgroundColor: Colors.red),
      );
    }
  }

  int _keyOf(DivisionPopulation d) => d.divisionId ?? _unallocatedKey;

  List<DivisionPopulation> _divisionOptions() => _all?.divisions ?? const [];

  /// The population after the division filter.
  StudentPopulation? get _view {
    final all = _all;
    if (all == null || _divisionFilter == null) return all;
    final divisions = all.divisions.where((d) => _keyOf(d) == _divisionFilter).toList();
    final total = PopulationCount();
    for (final d in divisions) {
      total.add(d.count);
    }
    return StudentPopulation(divisions, total);
  }

  String? get _divisionName {
    if (_divisionFilter == null) return null;
    for (final d in _divisionOptions()) {
      if (_keyOf(d) == _divisionFilter) return d.name;
    }
    return null;
  }

  bool _ensureData() {
    final v = _view;
    if (v != null && v.total.total > 0) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No active students to report')),
    );
    return false;
  }

  Future<void> _print() async {
    if (!_ensureData()) return;
    setState(() => _busy = true);
    try {
      final schoolProfile = await _db.getSchoolProfile();
      final pdf = StudentPopulationReport.buildPdf(
        population: _view!,
        schoolProfile: schoolProfile ?? {},
        showArms: _showArms,
        divisionName: _divisionName,
      );
      final bytes = await pdf.save();
      if (mounted) setState(() => _busy = false);
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: 'Student_Population.pdf');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Print failed: $e'), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _export({required bool excel}) async {
    if (!_ensureData()) return;
    final population = _view!;
    final showArms = _showArms;
    final divisionName = _divisionName;
    final label = StudentPopulationReport.scopeLabel(divisionName);
    await PdfExportHelper.exportPdf(
      context,
      fileLabel: excel ? 'Excel' : 'PDF',
      generate: ({required bool saveToDownloads}) async {
        final schoolProfile = await _db.getSchoolProfile() ?? {};
        return excel
            ? StudentPopulationReport.generateExcel(
                population: population,
                schoolProfile: schoolProfile,
                showArms: showArms,
                saveToDownloads: saveToDownloads,
                divisionName: divisionName,
              )
            : StudentPopulationReport.generatePdf(
                population: population,
                schoolProfile: schoolProfile,
                showArms: showArms,
                saveToDownloads: saveToDownloads,
                divisionName: divisionName,
              );
      },
      shareSubject: 'Student Population - $label',
      successMessage: 'Student population ($label, ${population.total.total} students) exported.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _busy || _loading;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Student Population'),
        actions: [
          IconButton(
            icon: const Icon(Icons.print),
            onPressed: disabled ? null : _print,
            tooltip: 'Print',
          ),
          IconButton(
            icon: const Icon(Icons.picture_as_pdf),
            onPressed: disabled ? null : () => _export(excel: false),
            tooltip: 'Export PDF',
          ),
          IconButton(
            icon: const Icon(Icons.grid_on),
            onPressed: disabled ? null : () => _export(excel: true),
            tooltip: 'Export Excel',
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : (_all == null || _all!.total.total == 0)
                    ? _buildEmpty()
                    : _buildContent(_view!),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.groups_outlined, size: 64, color: Colors.grey[400]),
          const SizedBox(height: 12),
          const Text('No Active Students', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text('Active students will be counted here.', style: TextStyle(color: Colors.grey[600])),
        ],
      ),
    );
  }

  Widget _buildContent(StudentPopulation p) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _buildFilters(),
        const SizedBox(height: 12),
        _buildSummary(p),
        const SizedBox(height: 12),
        _buildTable(p),
      ],
    );
  }

  Widget _buildFilters() {
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 260,
          child: DropdownButtonFormField<int?>(
            key: ValueKey(_divisionFilter),
            initialValue: _divisionFilter,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'School Division',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('All Divisions')),
              for (final d in _divisionOptions())
                DropdownMenuItem<int?>(value: _keyOf(d), child: Text(d.name)),
            ],
            onChanged: (v) => setState(() => _divisionFilter = v),
          ),
        ),
        FilterChip(
          label: const Text('Show arms'),
          selected: _showArms,
          onSelected: (v) => setState(() {
            _showArms = v;
            _expanded.clear();
          }),
        ),
      ],
    );
  }

  Widget _buildSummary(StudentPopulation p) {
    Widget card(String label, int value, Color color, IconData icon) {
      return SizedBox(
        width: 170,
        child: Card(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: color.withValues(alpha: 0.15),
                  child: Icon(icon, color: color),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: TextStyle(fontSize: 12, color: Colors.grey[700])),
                      Text('$value',
                          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        card('Total Active', p.total.total, Colors.teal, Icons.groups),
        card('Boys', p.total.boys, Colors.blue, Icons.male),
        card('Girls', p.total.girls, Colors.pink, Icons.female),
        if (p.hasOther) card('Unspecified', p.total.other, Colors.orange, Icons.help_outline),
        card('Classes', p.classCount, Colors.indigo, Icons.class_outlined),
      ],
    );
  }

  Widget _buildTable(StudentPopulation p) {
    final rows = <Widget>[
      _row('Division / Class', null, p.hasOther, header: true),
    ];
    for (final d in p.divisions) {
      rows.add(Container(
        color: Colors.teal.withValues(alpha: 0.12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Text(
          d.name.toUpperCase(),
          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.teal[900]),
        ),
      ));
      for (final c in d.classes) {
        final expanded = _showArms || _expanded.contains(c.classId);
        rows.add(_row(
          c.name,
          c.count,
          p.hasOther,
          indent: 12,
          bold: _showArms,
          leading: _showArms
              ? null
              : Icon(expanded ? Icons.expand_more : Icons.chevron_right, size: 18, color: Colors.grey[600]),
          onTap: _showArms
              ? null
              : () => setState(() {
                    if (!_expanded.remove(c.classId)) _expanded.add(c.classId);
                  }),
        ));
        if (expanded) {
          for (final a in c.arms) {
            rows.add(_row(a.name, a.count, p.hasOther,
                indent: 40, color: Colors.grey.withValues(alpha: 0.06), small: true));
          }
        }
      }
      rows.add(_row('${d.name} Subtotal', d.count, p.hasOther,
          bold: true, color: Colors.grey.withValues(alpha: 0.15)));
    }
    rows.add(_row('GRAND TOTAL', p.total, p.hasOther,
        bold: true, color: Colors.teal.withValues(alpha: 0.25)));

    return Card(
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            rows[i],
          ],
        ],
      ),
    );
  }

  Widget _row(
    String label,
    PopulationCount? c,
    bool hasOther, {
    bool header = false,
    bool bold = false,
    bool small = false,
    double indent = 0,
    Color? color,
    Widget? leading,
    VoidCallback? onTap,
  }) {
    final style = TextStyle(
      fontWeight: header || bold ? FontWeight.bold : FontWeight.normal,
      fontSize: small ? 13 : 14,
    );
    Widget num(String v) => SizedBox(
          width: 64,
          child: Text(v, textAlign: TextAlign.center, style: style),
        );
    final values = header
        ? ['Boys', 'Girls', if (hasOther) 'Unspec.', 'Total']
        : ['${c!.boys}', '${c.girls}', if (hasOther) '${c.other}', '${c.total}'];

    return Material(
      color: header ? Colors.grey.withValues(alpha: 0.25) : (color ?? Colors.transparent),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.only(left: 12 + indent, right: 8, top: 10, bottom: 10),
          child: Row(
            children: [
              if (leading != null) ...[leading, const SizedBox(width: 4)],
              Expanded(child: Text(label, style: style)),
              ...values.map(num),
            ],
          ),
        ),
      ),
    );
  }
}
