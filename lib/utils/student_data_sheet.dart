// lib/utils/student_data_sheet.dart
// Student Data Sheet (Student Management): every active student's details in
// one table, with missing details flagged. Holds the column definitions, the
// row building (student + family parents row) and the PDF print/export.

import 'package:bursary_manager/utils/pdf_theme.dart';
import 'dart:io';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'pdf_export_helper.dart';

/// One choosable detail column. [value] returns '' when the detail is missing.
class DataSheetColumn {
  final String key;
  final String label;

  /// Shown by default (the "main" details).
  final bool main;

  /// Width on screen, in logical pixels.
  final double width;

  /// Relative width in the PDF.
  final double pdfFlex;
  final String Function(Map<String, dynamic> row) value;

  const DataSheetColumn(
    this.key,
    this.label, {
    required this.value,
    this.main = false,
    this.width = 130,
    this.pdfFlex = 1.0,
  });
}

class StudentDataSheet {
  /// Shown for missing values in the PDF. Plain ASCII: the PDF's built-in
  /// Helvetica has no glyph for an em dash.
  static const blank = '-';

  static String _text(Map<String, dynamic> r, String key) => (r[key] ?? '').toString().trim();

  static String studentName(Map<String, dynamic> s) =>
      '${s['surname'] ?? ''} ${s['firstName'] ?? ''} ${s['otherName'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String classArm(Map<String, dynamic> s) =>
      [_text(s, 'className'), _text(s, 'armName')].where((v) => v.isNotEmpty).join(' ');

  static DateTime? _parseDate(String value) {
    if (value.isEmpty) return null;
    final date = DateTime.tryParse(value);
    if (date != null) return date;
    // Older records store unpadded dates such as "2010-7-30".
    final loose = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(value);
    return loose == null ? null : DateTime(int.parse(loose[1]!), int.parse(loose[2]!), int.parse(loose[3]!));
  }

  static String formatDate(String value) {
    if (value.isEmpty) return '';
    final date = _parseDate(value);
    return date != null ? DateFormat('dd/MM/yyyy').format(date) : value;
  }

  /// Age in whole years today from the date of birth; '' (missing) when the
  /// date of birth is missing, unreadable or in the future.
  static String age(Map<String, dynamic> r, {DateTime? today}) {
    final dob = _parseDate(_text(r, 'dob'));
    if (dob == null) return '';
    final now = today ?? DateTime.now();
    var years = now.year - dob.year;
    if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) years--;
    return years < 0 ? '' : '$years';
  }

  static String _disability(Map<String, dynamic> r) {
    final has = r['hasDisability'];
    if (has == null) return '';
    if (has == 0) return 'No';
    final details = _text(r, 'disabilityDetails');
    return details.isEmpty ? 'Yes' : 'Yes - $details';
  }

  /// Every detail column, in display order. Parent phone 2, occupation and
  /// office address come from the family's parents row (see [buildRows]).
  static final List<DataSheetColumn> columns = [
    DataSheetColumn(
      'admissionNo',
      'Adm. No',
      main: true,
      width: 110,
      pdfFlex: 1.0,
      value: (r) => _text(r, 'admissionNo'),
    ),
    DataSheetColumn('classArm', 'Class/Arm', main: true, width: 110, pdfFlex: 0.9, value: classArm),
    DataSheetColumn('otherName', 'Other Name', width: 120, value: (r) => _text(r, 'otherName')),
    DataSheetColumn('gender', 'Gender', main: true, width: 80, pdfFlex: 0.6, value: (r) => _text(r, 'gender')),
    DataSheetColumn(
      'dob',
      'Date of Birth',
      main: true,
      width: 105,
      pdfFlex: 0.8,
      value: (r) => formatDate(_text(r, 'dob')),
    ),
    DataSheetColumn('age', 'Age', main: true, width: 60, pdfFlex: 0.4, value: (r) => age(r)),
    DataSheetColumn(
      'dateOfAdmission',
      'Date of Adm.',
      width: 105,
      pdfFlex: 0.8,
      value: (r) => formatDate(_text(r, 'dateOfAdmission')),
    ),
    DataSheetColumn('address', 'Home Address', main: true, width: 200, pdfFlex: 2.0, value: (r) => _text(r, 'address')),
    DataSheetColumn('nationality', 'Nationality', width: 110, pdfFlex: 0.8, value: (r) => _text(r, 'nationality')),
    DataSheetColumn(
      'stateOfOrigin',
      'State of Origin',
      main: true,
      width: 120,
      pdfFlex: 0.9,
      value: (r) => _text(r, 'stateOfOrigin'),
    ),
    DataSheetColumn('lga', 'LGA', main: true, width: 120, pdfFlex: 0.9, value: (r) => _text(r, 'lga')),
    DataSheetColumn(
      'parentName',
      'Parent/Guardian',
      main: true,
      width: 170,
      pdfFlex: 1.6,
      value: (r) => _text(r, 'parentName'),
    ),
    DataSheetColumn(
      'parentPhone',
      'Parent Phone',
      main: true,
      width: 120,
      pdfFlex: 1.0,
      value: (r) => _text(r, 'parentPhone'),
    ),
    DataSheetColumn(
      'parentPhone2',
      'Parent Phone 2',
      main: true,
      width: 120,
      pdfFlex: 1.0,
      value: (r) => _text(r, 'parentPhone2'),
    ),
    DataSheetColumn(
      'parentEmail',
      'Parent Email',
      main: true,
      width: 180,
      pdfFlex: 1.5,
      value: (r) => _text(r, 'parentEmail'),
    ),
    DataSheetColumn(
      'parentAddress',
      'Parent Address',
      width: 200,
      pdfFlex: 2.0,
      value: (r) => _text(r, 'parentAddress'),
    ),
    DataSheetColumn(
      'parentOccupation',
      'Parent Occupation',
      width: 140,
      pdfFlex: 1.1,
      value: (r) => _text(r, 'parentOccupation'),
    ),
    DataSheetColumn(
      'parentOfficeAddress',
      'Office Address',
      width: 200,
      pdfFlex: 2.0,
      value: (r) => _text(r, 'parentOfficeAddress'),
    ),
    DataSheetColumn(
      'photo',
      'Photo',
      width: 70,
      pdfFlex: 0.5,
      value: (r) => _text(r, 'photoPath').isEmpty ? '' : 'Yes',
    ),
    DataSheetColumn('genotype', 'Genotype', width: 90, pdfFlex: 0.6, value: (r) => _text(r, 'genotype')),
    DataSheetColumn('bloodGroup', 'Blood Group', width: 95, pdfFlex: 0.6, value: (r) => _text(r, 'bloodGroup')),
    DataSheetColumn('disability', 'Disability', width: 140, pdfFlex: 1.0, value: _disability),
    DataSheetColumn('allergies', 'Allergies', width: 140, pdfFlex: 1.0, value: (r) => _text(r, 'allergies')),
    DataSheetColumn(
      'medicalConditions',
      'Medical Conditions',
      width: 150,
      pdfFlex: 1.1,
      value: (r) => _text(r, 'medicalConditions'),
    ),
    DataSheetColumn('medication', 'Medication', width: 140, pdfFlex: 1.0, value: (r) => _text(r, 'medication')),
    DataSheetColumn(
      'emergencyContactName',
      'Emergency Contact',
      width: 160,
      pdfFlex: 1.3,
      value: (r) => _text(r, 'emergencyContactName'),
    ),
    DataSheetColumn(
      'emergencyContactPhone',
      'Emergency Phone',
      width: 125,
      pdfFlex: 1.0,
      value: (r) => _text(r, 'emergencyContactPhone'),
    ),
  ];

  static List<String> get mainColumnKeys => columns.where((c) => c.main).map((c) => c.key).toList();

  static List<DataSheetColumn> columnsFor(Iterable<String> keys) {
    final set = keys.toSet();
    return columns.where((c) => set.contains(c.key)).toList();
  }

  /// Active students joined with their family's parents row — the one whose
  /// phone 1 is the student's parentPhone, preferring the same name (as the
  /// student edit screen finds it). Student fields win; the parents row fills
  /// email/address gaps and supplies phone 2, occupation and office address.
  /// Sorted by class (in [classes] order), arm, then name.
  static List<Map<String, dynamic>> buildRows({
    required List<Map<String, dynamic>> students,
    required List<Map<String, dynamic>> parents,
    required List<Map<String, dynamic>> classes,
  }) {
    final byPhone = <String, List<Map<String, dynamic>>>{};
    for (final p in parents) {
      final phone = (p['phoneNumber'] ?? '').toString().trim();
      if (phone.isNotEmpty) byPhone.putIfAbsent(phone, () => []).add(p);
    }
    final classOrder = {for (var i = 0; i < classes.length; i++) classes[i]['id']: i};

    final rows = students.map((s) {
      final row = Map<String, dynamic>.from(s);
      final phone = _text(s, 'parentPhone');
      final candidates = byPhone[phone] ?? const [];
      Map<String, dynamic>? parent;
      if (candidates.isNotEmpty) {
        final name = _text(s, 'parentName').toLowerCase();
        parent = candidates.firstWhere(
          (p) => (p['parentName'] ?? '').toString().trim().toLowerCase() == name,
          orElse: () => candidates.first,
        );
      }
      String fromParent(String key) => parent == null ? '' : (parent[key] ?? '').toString().trim();
      row['parentPhone2'] = fromParent('phoneNumber2');
      row['parentOccupation'] = fromParent('occupation');
      row['parentOfficeAddress'] = fromParent('officeAddress');
      if (_text(row, 'parentEmail').isEmpty) row['parentEmail'] = fromParent('emailAddress');
      if (_text(row, 'parentAddress').isEmpty) row['parentAddress'] = fromParent('homeAddress');
      return row;
    }).toList();

    rows.sort((a, b) {
      final ca = classOrder[a['classId']] ?? 1 << 30;
      final cb = classOrder[b['classId']] ?? 1 << 30;
      if (ca != cb) return ca.compareTo(cb);
      final arm = _text(a, 'armName').compareTo(_text(b, 'armName'));
      if (arm != 0) return arm;
      return studentName(a).toLowerCase().compareTo(studentName(b).toLowerCase());
    });
    return rows;
  }

  /// How many of [cols] are missing for [row].
  static int missingCount(Map<String, dynamic> row, List<DataSheetColumn> cols) =>
      cols.where((c) => c.value(row).isEmpty).length;

  // ------------------------------------------------------------------
  // PDF
  // ------------------------------------------------------------------

  /// A4 landscape, or A3 landscape when many columns are chosen.
  static PdfPageFormat pageFormatFor(List<DataSheetColumn> cols) =>
      (cols.length > 12 ? PdfPageFormat.a3 : PdfPageFormat.a4).landscape;

  static pw.Document buildDocument({
    required List<Map<String, dynamic>> rows,
    required List<DataSheetColumn> cols,
    required String filterLabel,
    required Map<String, dynamic> schoolProfile,
  }) {
    final pdf = pw.Document(theme: PdfAppTheme.theme);
    final withMissing = rows.where((r) => missingCount(r, cols) > 0).length;

    pdf.addPage(
      pw.MultiPage(
        pageFormat: pageFormatFor(cols),
        margin: const pw.EdgeInsets.all(20),
        header: (context) => context.pageNumber == 1
            ? pw.SizedBox()
            : pw.Container(
                margin: const pw.EdgeInsets.only(bottom: 6),
                child: pw.Text(
                  'Student Data Sheet - $filterLabel (continued)',
                  style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
                ),
              ),
        build: (context) => [
          _buildHeader(schoolProfile, filterLabel),
          pw.SizedBox(height: 8),
          pw.Text(
            'Students: ${rows.length}   |   Complete: ${rows.length - withMissing}   |   '
            'With missing details: $withMissing   (shaded cells are missing)',
            style: const pw.TextStyle(fontSize: 8.5),
          ),
          pw.SizedBox(height: 8),
          _buildTable(rows, cols),
        ],
        footer: (context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Page ${context.pageNumber} of ${context.pagesCount}',
            style: pw.TextStyle(fontSize: 7, color: PdfColors.grey600),
          ),
        ),
      ),
    );
    return pdf;
  }

  static Future<String> generatePdf({
    required List<Map<String, dynamic>> rows,
    required List<DataSheetColumn> cols,
    required String filterLabel,
    required Map<String, dynamic> schoolProfile,
    required bool saveToDownloads,
  }) async {
    final pdf = buildDocument(rows: rows, cols: cols, filterLabel: filterLabel, schoolProfile: schoolProfile);
    final output = await PdfExportDirectoryHelper.resolve(saveToDownloads: saveToDownloads);
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final scope = filterLabel.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
    final file = File('${output.path}/Student_Data_Sheet_${scope}_$timestamp.pdf');
    await file.writeAsBytes(await pdf.save());
    return file.path;
  }

  static pw.Widget _buildHeader(Map<String, dynamic> schoolProfile, String filterLabel) {
    final schoolName = (schoolProfile['name'] ?? 'School Name').toString();
    final address = (schoolProfile['address'] ?? '').toString();
    return pw.Column(
      children: [
        pw.Text(
          schoolName.toUpperCase(),
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          textAlign: pw.TextAlign.center,
        ),
        if (address.isNotEmpty) ...[
          pw.SizedBox(height: 3),
          pw.Text(address, style: const pw.TextStyle(fontSize: 9), textAlign: pw.TextAlign.center),
        ],
        pw.SizedBox(height: 6),
        pw.Divider(thickness: 1.5),
        pw.SizedBox(height: 4),
        pw.Text('STUDENT DATA SHEET', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 3),
        pw.Text(filterLabel, style: const pw.TextStyle(fontSize: 10)),
        pw.SizedBox(height: 2),
        pw.Text(
          'Generated: ${DateFormat('MMM d, yyyy - h:mm a').format(DateTime.now())}',
          style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
      ],
    );
  }

  static pw.Widget _buildTable(List<Map<String, dynamic>> rows, List<DataSheetColumn> cols) {
    final headers = ['S/N', 'Student Name', ...cols.map((c) => c.label), 'Missing'];
    final widths = <int, pw.TableColumnWidth>{
      0: const pw.FixedColumnWidth(22),
      1: const pw.FlexColumnWidth(1.8),
      for (var i = 0; i < cols.length; i++) i + 2: pw.FlexColumnWidth(cols[i].pdfFlex),
      cols.length + 2: const pw.FixedColumnWidth(34),
    };
    const missingFill = PdfColor.fromInt(0xFFFADBD8);

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
      columnWidths: widths,
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: PdfColors.grey300),
          children: headers
              .map(
                (h) => pw.Container(
                  padding: const pw.EdgeInsets.all(3),
                  alignment: pw.Alignment.center,
                  child: pw.Text(
                    h,
                    style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold),
                    textAlign: pw.TextAlign.center,
                  ),
                ),
              )
              .toList(),
        ),
        ...rows.asMap().entries.map((entry) {
          final r = entry.value;
          final missing = missingCount(r, cols);
          return pw.TableRow(
            children: [
              _cell('${entry.key + 1}', center: true),
              _cell(studentName(r)),
              ...cols.map((c) {
                final v = c.value(r);
                return v.isEmpty ? _cell(blank, center: true, fill: missingFill) : _cell(v);
              }),
              _cell('$missing', center: true, bold: missing > 0),
            ],
          );
        }),
      ],
    );
  }

  static pw.Widget _cell(String text, {bool center = false, PdfColor? fill, bool bold = false}) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(2.5),
      color: fill,
      alignment: center ? pw.Alignment.center : pw.Alignment.centerLeft,
      child: pw.Text(
        text,
        style: pw.TextStyle(fontSize: 6.5, fontWeight: bold ? pw.FontWeight.bold : null),
        textAlign: center ? pw.TextAlign.center : pw.TextAlign.left,
      ),
    );
  }
}
