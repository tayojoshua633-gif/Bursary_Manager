// lib/screens/students/student_data_sheet_screen.dart

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/database_helper_wrapper.dart';
import '../../models/student.dart';
import '../../utils/navigation_helper.dart';
import '../../utils/pdf_export_helper.dart';
import '../../utils/student_data_sheet.dart';
import 'student_details_screen.dart';

/// Student Data Sheet: every active student's details in rows and columns,
/// with missing details flagged, filtered by class/arm, with print and PDF
/// export. Opens full width (no sidebar — see SidebarScaffold.fullWidthPageIds).
class StudentDataSheetScreen extends StatefulWidget {
  const StudentDataSheetScreen({super.key});

  static const pageId = 'student_management/data_sheet';

  @override
  State<StudentDataSheetScreen> createState() => _StudentDataSheetScreenState();
}

class _StudentDataSheetScreenState extends State<StudentDataSheetScreen> {
  static const _columnsPrefKey = 'student_data_sheet_columns';
  static const _rowHeight = 40.0;
  static const _headerHeight = 44.0;
  static const _snWidth = 50.0;
  static const _nameWidth = 220.0;
  static const _missingWidth = 80.0;

  final DatabaseHelperWrapper _db = DatabaseHelperWrapper();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _leftVertical = ScrollController();
  final ScrollController _rightVertical = ScrollController();
  final ScrollController _horizontal = ScrollController();
  bool _syncingScroll = false;

  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _filtered = [];
  List<Map<String, dynamic>> _classes = [];
  List<Map<String, dynamic>> _arms = [];
  List<String> _columnKeys = StudentDataSheet.mainColumnKeys;
  int? _classId; // null = all classes
  int? _armId; // null = all arms
  bool _missingOnly = false;
  String _searchQuery = '';
  bool _loading = true;
  bool _busy = false;
  Map<String, dynamic> _currentUser = {};

  List<DataSheetColumn> get _cols => StudentDataSheet.columnsFor(_columnKeys);

  @override
  void initState() {
    super.initState();
    _leftVertical.addListener(() => _syncVertical(_leftVertical, _rightVertical));
    _rightVertical.addListener(() => _syncVertical(_rightVertical, _leftVertical));
    _loadPreferences();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _leftVertical.dispose();
    _rightVertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  /// Keeps the frozen name column and the scrolling detail columns in step.
  void _syncVertical(ScrollController from, ScrollController to) {
    if (_syncingScroll || !to.hasClients) return;
    if ((to.offset - from.offset).abs() < 0.5) return;
    _syncingScroll = true;
    to.jumpTo(from.offset.clamp(0.0, to.position.maxScrollExtent));
    _syncingScroll = false;
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final user = {
        'id': prefs.getInt('userId') ?? 0,
        'userType': prefs.getString('userType') ?? 'bursar',
        'username': prefs.getString('username') ?? 'User',
      };
      final saved = prefs.getStringList(_columnsPrefKey);
      final known = StudentDataSheet.columns.map((c) => c.key).toSet();
      if (!mounted) return;
      setState(() {
        _currentUser = user;
        if (saved != null) {
          final keys = saved.where(known.contains).toList();
          if (keys.isNotEmpty) _columnKeys = keys;
        }
      });
      _applyFilters();
    } catch (e) {
      debugPrint('Error loading data sheet preferences: $e');
    }
  }

  Future<void> _saveColumns() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_columnsPrefKey, _columnKeys);
    } catch (e) {
      debugPrint('Error saving data sheet columns: $e');
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        _db.getActiveStudents(),
        _db.getAllParents(),
        _db.getClasses(),
        _db.getArms(),
      ]);
      final classes = results[2].map((c) => Map<String, dynamic>.from(c)).toList();
      final rows = StudentDataSheet.buildRows(students: results[0], parents: results[1], classes: classes);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _classes = classes;
        _arms = results[3].map((a) => Map<String, dynamic>.from(a)).toList();
        if (_classId != null && !_classes.any((c) => c['id'] == _classId)) {
          _classId = null;
          _armId = null;
        }
        _loading = false;
      });
      _applyFilters();
    } catch (e) {
      debugPrint('Error loading student data sheet: $e');
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Error loading students: $e'), backgroundColor: Colors.red));
    }
  }

  List<Map<String, dynamic>> get _armsForClass =>
      _classId == null ? const [] : _arms.where((a) => a['classId'] == _classId).toList();

  void _applyFilters() {
    final query = _searchQuery.trim().toLowerCase();
    final cols = _cols;
    setState(() {
      _filtered = _rows.where((r) {
        if (_classId != null && r['classId'] != _classId) return false;
        if (_armId != null && r['armId'] != _armId) return false;
        if (_missingOnly && StudentDataSheet.missingCount(r, cols) == 0) return false;
        if (query.isEmpty) return true;
        return StudentDataSheet.studentName(r).toLowerCase().contains(query) ||
            (r['admissionNo'] ?? '').toString().toLowerCase().contains(query) ||
            (r['parentName'] ?? '').toString().toLowerCase().contains(query);
      }).toList();
    });
  }

  String get _filterLabel {
    if (_classId == null) return 'All Classes';
    final cls = _classes.firstWhere((c) => c['id'] == _classId, orElse: () => const {});
    final className = (cls['name'] ?? '').toString();
    if (_armId == null) return '$className - All Arms';
    final arm = _arms.firstWhere((a) => a['id'] == _armId, orElse: () => const {});
    return '$className ${arm['name'] ?? ''}'.trim();
  }

  String get _exportLabel => _missingOnly ? '$_filterLabel (missing details only)' : _filterLabel;

  bool _ensureRows() {
    if (_filtered.isNotEmpty) return true;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No students for this selection')));
    return false;
  }

  Future<void> _print() async {
    if (!_ensureRows()) return;
    setState(() => _busy = true);
    try {
      final cols = _cols;
      final schoolProfile = await _db.getSchoolProfile();
      final pdf = StudentDataSheet.buildDocument(
        rows: _filtered,
        cols: cols,
        filterLabel: _exportLabel,
        schoolProfile: schoolProfile ?? {},
      );
      final bytes = await pdf.save();
      if (mounted) setState(() => _busy = false);
      await Printing.layoutPdf(
        onLayout: (_) async => bytes,
        name: 'Student_Data_Sheet.pdf',
        format: StudentDataSheet.pageFormatFor(cols),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Print failed: $e'), backgroundColor: Colors.red));
    }
  }

  Future<void> _exportPdf() async {
    if (!_ensureRows()) return;
    final rows = List<Map<String, dynamic>>.from(_filtered);
    final cols = _cols;
    final label = _exportLabel;
    await PdfExportHelper.exportPdf(
      context,
      generate: ({required bool saveToDownloads}) async {
        final schoolProfile = await _db.getSchoolProfile();
        return StudentDataSheet.generatePdf(
          rows: rows,
          cols: cols,
          filterLabel: label,
          schoolProfile: schoolProfile ?? {},
          saveToDownloads: saveToDownloads,
        );
      },
      shareSubject: 'Student Data Sheet - $label',
      successMessage: 'Student data sheet ($label, ${rows.length} students) exported.',
    );
  }

  Future<void> _chooseColumns() async {
    final selected = _columnKeys.toSet();
    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Choose Columns'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => setDialogState(
                        () => selected
                          ..clear()
                          ..addAll(StudentDataSheet.mainColumnKeys),
                      ),
                      child: const Text('Main only'),
                    ),
                    TextButton(
                      onPressed: () => setDialogState(
                        () => selected
                          ..clear()
                          ..addAll(StudentDataSheet.columns.map((c) => c.key)),
                      ),
                      child: const Text('Select all'),
                    ),
                    TextButton(onPressed: () => setDialogState(selected.clear), child: const Text('Clear')),
                  ],
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: StudentDataSheet.columns
                        .map(
                          (c) => CheckboxListTile(
                            dense: true,
                            value: selected.contains(c.key),
                            title: Text(c.label),
                            subtitle: c.main ? const Text('Main') : null,
                            onChanged: (v) =>
                                setDialogState(() => v == true ? selected.add(c.key) : selected.remove(c.key)),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(
                      context,
                      StudentDataSheet.columns.map((c) => c.key).where(selected.contains).toList(),
                    ),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _columnKeys = result);
    _saveColumns();
    _applyFilters();
  }

  void _openStudent(Map<String, dynamic> row) {
    NavigationHelper.pushWithSidebar(
      context,
      page: StudentDetailsScreen(student: Student.fromMap(row)),
      currentUser: _currentUser,
      pageId: 'student_management/students',
    ).then((_) {
      if (mounted) _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Student Data Sheet'),
        actions: [
          IconButton(
            icon: const Icon(Icons.view_column_outlined),
            onPressed: _loading ? null : _chooseColumns,
            tooltip: 'Choose Columns',
          ),
          IconButton(
            icon: const Icon(Icons.print),
            onPressed: _busy || _loading ? null : _print,
            tooltip: 'Print (Document Printer)',
          ),
          IconButton(
            icon: const Icon(Icons.picture_as_pdf),
            onPressed: _busy || _loading ? null : _exportPdf,
            tooltip: 'Export PDF',
          ),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loading ? null : _load, tooltip: 'Refresh'),
        ],
      ),
      body: Column(
        children: [
          _buildFilters(),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _rows.isEmpty
                ? _buildEmptyState('No Active Students', 'Registered students will appear here.')
                : _filtered.isEmpty
                ? _buildEmptyState('No Results', 'No student matches this class/arm, filter or search.')
                : _buildTable(),
          ),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    final cols = _cols;
    final withMissing = _filtered.where((r) => StudentDataSheet.missingCount(r, cols) > 0).length;
    final classArms = _armsForClass;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        border: Border(bottom: BorderSide(color: Colors.green.shade100)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 190,
            child: DropdownButtonFormField<int?>(
              key: ValueKey('class-$_classId-${_classes.length}'),
              initialValue: _classId,
              isExpanded: true,
              decoration: _fieldDecoration('Class'),
              items: [
                const DropdownMenuItem<int?>(value: null, child: Text('All Classes')),
                ..._classes.map(
                  (c) => DropdownMenuItem<int?>(
                    value: c['id'] as int?,
                    child: Text((c['name'] ?? '').toString(), overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (v) {
                setState(() {
                  _classId = v;
                  _armId = null;
                });
                _applyFilters();
              },
            ),
          ),
          SizedBox(
            width: 160,
            child: DropdownButtonFormField<int?>(
              key: ValueKey('arm-$_classId'),
              initialValue: _armId,
              isExpanded: true,
              decoration: _fieldDecoration('Arm'),
              items: [
                const DropdownMenuItem<int?>(value: null, child: Text('All Arms')),
                ...classArms.map(
                  (a) => DropdownMenuItem<int?>(
                    value: a['id'] as int?,
                    child: Text((a['name'] ?? '').toString(), overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: _classId == null
                  ? null
                  : (v) {
                      setState(() => _armId = v);
                      _applyFilters();
                    },
            ),
          ),
          SizedBox(
            width: 260,
            child: TextField(
              controller: _searchController,
              onChanged: (v) {
                _searchQuery = v;
                _applyFilters();
              },
              decoration: _fieldDecoration('Search name, adm. no or parent').copyWith(
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          _searchQuery = '';
                          _applyFilters();
                        },
                      )
                    : null,
              ),
            ),
          ),
          FilterChip(
            label: const Text('Missing details only'),
            selected: _missingOnly,
            selectedColor: Colors.red.shade100,
            onSelected: (v) {
              setState(() => _missingOnly = v);
              _applyFilters();
            },
          ),
          OutlinedButton.icon(
            onPressed: _loading ? null : _chooseColumns,
            icon: const Icon(Icons.view_column_outlined, size: 18),
            label: Text('Columns (${cols.length}/${StudentDataSheet.columns.length})'),
          ),
          _statChip('Students', _filtered.length, Colors.green),
          _statChip('Complete', _filtered.length - withMissing, Colors.teal),
          _statChip('Missing details', withMissing, Colors.red),
          FilledButton.icon(
            onPressed: _busy || _loading ? null : _print,
            icon: const Icon(Icons.print, size: 18),
            label: const Text('Print'),
          ),
          OutlinedButton.icon(
            onPressed: _busy || _loading ? null : _exportPdf,
            icon: const Icon(Icons.picture_as_pdf, size: 18),
            label: const Text('Export PDF'),
          ),
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration(String label) => InputDecoration(
    labelText: label,
    isDense: true,
    filled: true,
    fillColor: Colors.white,
    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
  );

  Widget _statChip(String label, int count, MaterialColor color) {
    return Chip(
      visualDensity: VisualDensity.compact,
      backgroundColor: color.shade50,
      side: BorderSide(color: color.shade200),
      label: Text(
        '$label: $count',
        style: TextStyle(fontWeight: FontWeight.w600, color: color.shade800),
      ),
    );
  }

  /// Sticky header row; S/N, name and missing count frozen on the left; the
  /// detail columns scroll horizontally. Both sides scroll vertically together.
  Widget _buildTable() {
    final cols = _cols;
    final detailWidth = cols.fold<double>(0, (sum, c) => sum + c.width);
    final border = BorderSide(color: Colors.grey.shade300);

    Widget headerCell(String text, double width, {bool center = false}) => Container(
      width: width,
      height: _headerHeight,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: center ? Alignment.center : Alignment.centerLeft,
      decoration: BoxDecoration(
        color: Colors.green.shade100,
        border: Border(right: border, bottom: border),
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: center ? TextAlign.center : TextAlign.left,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    Color rowColor(int index) => index.isEven ? Colors.white : Colors.grey.shade50;

    Widget cell(Widget child, double width, Color color, {bool center = false}) => Container(
      width: width,
      height: _rowHeight,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: center ? Alignment.center : Alignment.centerLeft,
      decoration: BoxDecoration(
        color: color,
        border: Border(right: border, bottom: border),
      ),
      child: child,
    );

    final frozen = SizedBox(
      width: _snWidth + _nameWidth + _missingWidth,
      child: Column(
        children: [
          Row(
            children: [
              headerCell('S/N', _snWidth, center: true),
              headerCell('Student Name', _nameWidth),
              headerCell('Missing', _missingWidth, center: true),
            ],
          ),
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
              child: ListView.builder(
                controller: _leftVertical,
                itemCount: _filtered.length,
                itemExtent: _rowHeight,
                itemBuilder: (context, i) {
                  final r = _filtered[i];
                  final missing = StudentDataSheet.missingCount(r, cols);
                  final bg = rowColor(i);
                  return Row(
                    children: [
                      cell(Text('${i + 1}'), _snWidth, bg, center: true),
                      cell(
                        InkWell(
                          onTap: () => _openStudent(r),
                          child: Tooltip(
                            message: 'Open ${StudentDataSheet.studentName(r)}',
                            child: Text(
                              StudentDataSheet.studentName(r),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w600, color: Colors.green.shade900),
                            ),
                          ),
                        ),
                        _nameWidth,
                        bg,
                      ),
                      cell(
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: missing == 0 ? Colors.green.shade100 : Colors.red.shade100,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            missing == 0 ? 'None' : '$missing',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: missing == 0 ? Colors.green.shade800 : Colors.red.shade800,
                            ),
                          ),
                        ),
                        _missingWidth,
                        bg,
                        center: true,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );

    // Explicit controllers: on desktop a controller-less Scrollbar has no
    // PrimaryScrollController attached, so its thumb never moves or drags.
    // The vertical bar wraps the horizontal viewport so it stays at the screen
    // edge; it listens to the nested row list (depth 1).
    final details = Scrollbar(
      controller: _rightVertical,
      thumbVisibility: true,
      notificationPredicate: (n) => n.depth == 1,
      child: Scrollbar(
        controller: _horizontal,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _horizontal,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: detailWidth,
            child: Column(
              children: [
                Row(children: cols.map((c) => headerCell(c.label, c.width)).toList()),
                Expanded(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                    child: ListView.builder(
                      controller: _rightVertical,
                      itemCount: _filtered.length,
                      itemExtent: _rowHeight,
                      itemBuilder: (context, i) {
                        final r = _filtered[i];
                        final bg = rowColor(i);
                        return Row(
                          children: cols.map((c) {
                            final v = c.value(r);
                            if (v.isEmpty) {
                              return cell(
                                Text(
                                  'Missing',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontStyle: FontStyle.italic,
                                    color: Colors.red.shade400,
                                  ),
                                ),
                                c.width,
                                Colors.red.shade50,
                              );
                            }
                            return cell(
                              Tooltip(
                                message: v,
                                waitDuration: const Duration(milliseconds: 600),
                                child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis),
                              ),
                              c.width,
                              bg,
                            );
                          }).toList(),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(elevation: 2, child: frozen),
        Expanded(child: details),
      ],
    );
  }

  Widget _buildEmptyState(String title, String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.table_chart_outlined, size: 64, color: Colors.grey.shade400),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.grey.shade700),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey.shade600),
            ),
          ],
        ),
      ),
    );
  }
}
