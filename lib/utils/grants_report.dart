// lib/utils/grants_report.dart
// Grants Report data (from the grant lines on bills) and its PDF / Excel
// export. Used by Grants & Scholarships → Grants Report: the "All Schemes"
// tab exports every scheme, a scheme's tab exports just that scheme.

import 'dart:io';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:bursary_manager/utils/pdf_theme.dart';
import 'grant_helper.dart';
import 'pdf_export_helper.dart';

/// One student's grant from a scheme for one term.
class GrantReportLine {
  final String name;
  final String admissionNo;
  final String className;
  final String period;
  double amount;
  GrantReportLine(this.name, this.admissionNo, this.className, this.period, this.amount);
}

class GrantReportScheme {
  final String name;
  final String sponsor;
  final List<GrantReportLine> lines = [];
  GrantReportScheme(this.name, this.sponsor);

  double get total => lines.fold(0.0, (s, l) => s + l.amount);
  int get students => lines.map((l) => '${l.name}|${l.admissionNo}').toSet().length;
}

class GrantReport {
  /// Schemes by amount granted, largest first.
  final List<GrantReportScheme> schemes;
  final Map<String, double> bySponsor;
  final int students;

  GrantReport._(this.schemes, this.bySponsor, this.students);

  double get total => schemes.fold(0.0, (s, g) => s + g.total);
  bool get isEmpty => schemes.isEmpty;

  /// Builds the report from getGrantReport() rows (one per grant line on a
  /// bill; amounts are negative there and shown positive here).
  factory GrantReport.build(List<Map<String, dynamic>> rows) {
    final schemes = <String, GrantReportScheme>{};
    final lines = <String, GrantReportLine>{};
    final bySponsor = <String, double>{};
    final students = <Object?>{};
    for (final r in rows) {
      final amount = ((r['amount'] as num?)?.toDouble() ?? 0).abs();
      final schemeName = (r['schemeName'] ?? 'Deleted scheme').toString();
      final sponsor = GrantHelper.sponsorLabel(r);
      final scheme = schemes.putIfAbsent(schemeName, () => GrantReportScheme(schemeName, sponsor));
      final key = '$schemeName|${r['studentId']}|${r['term']}|${r['session']}';
      final existing = lines[key];
      if (existing != null) {
        existing.amount += amount;
      } else {
        final line = GrantReportLine(
          GrantHelper.studentName(r),
          (r['admissionNo'] ?? '').toString(),
          [r['className'], r['armName']].where((p) => p != null && p.toString().isNotEmpty).join(' '),
          '${r['term']} ${r['session']}',
          amount,
        );
        lines[key] = line;
        scheme.lines.add(line);
      }
      bySponsor[sponsor] = (bySponsor[sponsor] ?? 0) + amount;
      students.add(r['studentId']);
    }
    for (final s in schemes.values) {
      s.lines.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    final list = schemes.values.toList()..sort((a, b) => b.total.compareTo(a.total));
    return GrantReport._(list, bySponsor, students.length);
  }

  static String periodLabel(String? term, String? session) {
    if (term == null && session == null) return 'All terms';
    if (term == null) return 'All terms, $session';
    if (session == null) return '$term, all sessions';
    return '$term $session';
  }

  static String sponsorText(String sponsor) => sponsor == 'School' ? 'School (waived)' : sponsor;

  static final _money = NumberFormat('#,##0.00');
  static String _n(double v) => 'N${_money.format(v)}';

  static String _fileBase(String? schemeName) {
    final scope = (schemeName ?? 'All_Schemes').replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    return 'Grants_Report_${scope}_$timestamp';
  }

  /// [scheme] null = all schemes.
  pw.Document buildPdf({
    required Map<String, dynamic> schoolProfile,
    required String period,
    GrantReportScheme? scheme,
  }) {
    final pdf = pw.Document(theme: PdfAppTheme.theme);
    final shown = scheme == null ? schemes : [scheme];
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          _pdfHeader(schoolProfile, period, scheme),
          pw.SizedBox(height: 12),
          _pdfSummary(scheme),
          if (scheme == null) ...[
            pw.SizedBox(height: 14),
            pw.Text('By sponsor', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headers: ['Sponsor', 'Amount'],
              data: [
                for (final e in (bySponsor.entries.toList()..sort((a, b) => b.value.compareTo(a.value))))
                  [sponsorText(e.key), _n(e.value)],
              ],
              headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 9),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.teal100),
              cellAlignments: {1: pw.Alignment.centerRight},
            ),
          ],
          for (final s in shown) ...[
            pw.SizedBox(height: 14),
            pw.Text(
              scheme == null ? '${s.name}  (${sponsorText(s.sponsor)})' : 'Students',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headers: ['S/N', 'Student', 'Adm. No', 'Class', 'Term', 'Amount'],
              data: [
                for (var i = 0; i < s.lines.length; i++)
                  [
                    '${i + 1}',
                    s.lines[i].name,
                    s.lines[i].admissionNo,
                    s.lines[i].className,
                    s.lines[i].period,
                    _n(s.lines[i].amount),
                  ],
                ['', 'TOTAL', '', '', '', _n(s.total)],
              ],
              headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.teal100),
              cellAlignments: {0: pw.Alignment.center, 5: pw.Alignment.centerRight},
              columnWidths: {
                0: const pw.FixedColumnWidth(26),
                1: const pw.FlexColumnWidth(3),
                2: const pw.FlexColumnWidth(1.4),
                3: const pw.FlexColumnWidth(1.4),
                4: const pw.FlexColumnWidth(1.8),
                5: const pw.FlexColumnWidth(1.6),
              },
            ),
          ],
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

  Future<String> generatePdf({
    required Map<String, dynamic> schoolProfile,
    required String period,
    required bool saveToDownloads,
    GrantReportScheme? scheme,
  }) async {
    final pdf = buildPdf(schoolProfile: schoolProfile, period: period, scheme: scheme);
    final output = await PdfExportDirectoryHelper.resolve(saveToDownloads: saveToDownloads);
    final file = File('${output.path}/${_fileBase(scheme?.name)}.pdf');
    await file.writeAsBytes(await pdf.save());
    return file.path;
  }

  pw.Widget _pdfHeader(Map<String, dynamic> schoolProfile, String period, GrantReportScheme? scheme) {
    final schoolName = (schoolProfile['name'] ?? 'School Name').toString();
    final address = (schoolProfile['address'] ?? '').toString();
    final phone = (schoolProfile['phone'] ?? '').toString();
    final email = (schoolProfile['email'] ?? '').toString();
    return pw.Column(
      children: [
        pw.Text(schoolName.toUpperCase(),
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold), textAlign: pw.TextAlign.center),
        if (address.isNotEmpty) ...[
          pw.SizedBox(height: 3),
          pw.Text(address, style: const pw.TextStyle(fontSize: 9), textAlign: pw.TextAlign.center),
        ],
        if (phone.isNotEmpty || email.isNotEmpty) ...[
          pw.SizedBox(height: 3),
          pw.Text([if (phone.isNotEmpty) 'Tel: $phone', if (email.isNotEmpty) email].join(' | '),
              style: const pw.TextStyle(fontSize: 8), textAlign: pw.TextAlign.center),
        ],
        pw.SizedBox(height: 8),
        pw.Divider(thickness: 2),
        pw.SizedBox(height: 6),
        pw.Text('GRANTS & SCHOLARSHIPS REPORT',
            style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.Text(
          scheme == null ? 'All Schemes - $period' : '${scheme.name} (${sponsorText(scheme.sponsor)}) - $period',
          style: const pw.TextStyle(fontSize: 11),
        ),
        pw.SizedBox(height: 3),
        pw.Text('Generated: ${DateFormat('MMM d, yyyy - h:mm a').format(DateTime.now())}',
            style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
      ],
    );
  }

  pw.Widget _pdfSummary(GrantReportScheme? scheme) {
    pw.Widget tile(String label, String value) => pw.Expanded(
          child: pw.Container(
            margin: const pw.EdgeInsets.symmetric(horizontal: 3),
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: PdfColors.teal50,
              border: pw.Border.all(color: PdfColors.teal200),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
            ),
            child: pw.Column(children: [
              pw.Text(label, style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
              pw.SizedBox(height: 3),
              pw.Text(value, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
            ]),
          ),
        );
    return pw.Row(children: [
      tile('Total granted', _n(scheme?.total ?? total)),
      tile('Students', '${scheme?.students ?? students}'),
      if (scheme == null) tile('Schemes used', '${schemes.length}') else tile('Grants on bills', '${scheme.lines.length}'),
    ]);
  }

  /// [scheme] null = all schemes (with a Scheme and Sponsor column).
  Future<String> generateExcel({
    required Map<String, dynamic> schoolProfile,
    required String period,
    required bool saveToDownloads,
    GrantReportScheme? scheme,
  }) async {
    final excel = Excel.createExcel();
    final sheetName = scheme == null ? 'All Schemes' : _sheetName(scheme.name);
    final sheet = excel[sheetName];
    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

    final all = scheme == null;
    final headers = ['S/N', if (all) 'Scheme', if (all) 'Sponsor', 'Student', 'Adm. No', 'Class', 'Term', 'Amount'];
    final lastCol = headers.length - 1;
    var r = 0;

    void title(String text, {bool bold = false, int size = 11}) {
      sheet.merge(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: r),
          CellIndex.indexByColumnRow(columnIndex: lastCol, rowIndex: r));
      final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: r));
      cell.value = TextCellValue(text);
      cell.cellStyle = CellStyle(bold: bold, fontSize: size, horizontalAlign: HorizontalAlign.Center);
      r++;
    }

    void writeRow(List<Object> values, {bool bold = false}) {
      for (var i = 0; i < values.length; i++) {
        final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: i, rowIndex: r));
        final v = values[i];
        cell.value = v is int
            ? IntCellValue(v)
            : v is double
                ? DoubleCellValue(v)
                : TextCellValue(v.toString());
        if (bold) cell.cellStyle = CellStyle(bold: true);
      }
      r++;
    }

    title((schoolProfile['name'] ?? 'School Name').toString().toUpperCase(), bold: true, size: 16);
    final address = (schoolProfile['address'] ?? '').toString();
    if (address.isNotEmpty) title(address, size: 10);
    title(
      'GRANTS & SCHOLARSHIPS REPORT - ${all ? 'All Schemes' : '${scheme.name} (${sponsorText(scheme.sponsor)})'} - $period',
      bold: true,
      size: 13,
    );
    title('Generated: ${DateFormat('MMM d, yyyy - h:mm a').format(DateTime.now())}', size: 9);
    r++;

    writeRow(headers, bold: true);
    var sn = 0;
    for (final s in all ? schemes : [scheme]) {
      for (final l in s.lines) {
        sn++;
        writeRow([
          sn,
          if (all) s.name,
          if (all) sponsorText(s.sponsor),
          l.name,
          l.admissionNo,
          l.className,
          l.period,
          l.amount,
        ]);
      }
      if (all) writeRow(['', '${s.name} Total', ...List.filled(lastCol - 2, ''), s.total], bold: true);
    }
    // Label in column 1, amount in the last column.
    writeRow(['', all ? 'GRAND TOTAL' : 'TOTAL', ...List.filled(lastCol - 2, ''), scheme?.total ?? total],
        bold: true);

    if (all) {
      r++;
      writeRow(['', 'By sponsor'], bold: true);
      for (final e in (bySponsor.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))) {
        writeRow(['', sponsorText(e.key), ...List.filled(lastCol - 2, ''), e.value]);
      }
    }

    for (var i = 0; i <= lastCol; i++) {
      sheet.setColumnWidth(i, i == 0 ? 6 : (headers[i] == 'Student' || headers[i] == 'Scheme') ? 28 : 16);
    }

    final output = await PdfExportDirectoryHelper.resolve(saveToDownloads: saveToDownloads);
    final file = File('${output.path}/${_fileBase(scheme?.name)}.xlsx');
    final bytes = excel.encode();
    if (bytes != null) await file.writeAsBytes(bytes);
    return file.path;
  }

  /// Excel sheet names: max 31 characters, no : \ / ? * [ ]
  static String _sheetName(String name) {
    var clean = name.replaceAll(RegExp(r'[:\\/?*\[\]]'), ' ').trim();
    if (clean.isEmpty) clean = 'Scheme';
    return clean.length > 31 ? clean.substring(0, 31) : clean;
  }
}
