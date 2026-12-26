// lib/utils/student_population_report.dart
// Student Population (Student Management): counts of ACTIVE students, boys
// and girls, per arm, per class, per school division and in total. Holds the
// pure aggregation plus the PDF and Excel builders used by the screen.

import 'package:bursary_manager/utils/pdf_theme.dart';
import 'dart:io';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'pdf_export_helper.dart';

/// Boys / girls / other (gender not recognised) for one group.
class PopulationCount {
  int boys = 0;
  int girls = 0;
  int other = 0;

  int get total => boys + girls + other;

  void add(PopulationCount c) {
    boys += c.boys;
    girls += c.girls;
    other += c.other;
  }

  void addGender(Object? gender) {
    switch (StudentPopulationReport.genderOf(gender)) {
      case 'boy':
        boys++;
      case 'girl':
        girls++;
      default:
        other++;
    }
  }
}

class ArmPopulation {
  final String name;
  final PopulationCount count = PopulationCount();
  ArmPopulation(this.name);
}

class ClassPopulation {
  final int? classId;
  final String name;
  final List<ArmPopulation> arms = [];
  final PopulationCount count = PopulationCount();
  ClassPopulation(this.classId, this.name);
}

class DivisionPopulation {
  /// null = classes not allocated to any division.
  final int? divisionId;
  final String name;
  final List<ClassPopulation> classes = [];
  final PopulationCount count = PopulationCount();
  DivisionPopulation(this.divisionId, this.name);
}

class StudentPopulation {
  final List<DivisionPopulation> divisions;
  final PopulationCount total;
  StudentPopulation(this.divisions, this.total);

  bool get hasOther => total.other > 0;
  int get classCount => divisions.fold(0, (n, d) => n + d.classes.length);
}

class StudentPopulationReport {
  static const unallocatedName = 'Unallocated';

  /// 'boy', 'girl' or 'other'. Accepts Male/M/Boy and Female/F/Girl in any case.
  static String genderOf(Object? gender) {
    final g = (gender ?? '').toString().trim().toLowerCase();
    if (g == 'male' || g == 'm' || g == 'boy' || g == 'boys') return 'boy';
    if (g == 'female' || g == 'f' || g == 'girl' || g == 'girls') return 'girl';
    return 'other';
  }

  /// Builds the population tree from active students.
  ///
  /// [classes] gives the class display order; [classDivision] maps classId to
  /// divisionId. Divisions keep [divisions]' order (sortOrder, name). Classes
  /// and divisions with no active student are left out; classes without a
  /// division go under "Unallocated" at the end, so the grand total always
  /// equals the number of active students.
  static StudentPopulation build({
    required List<Map<String, dynamic>> students,
    required List<Map<String, dynamic>> classes,
    required List<Map<String, dynamic>> arms,
    required List<Map<String, dynamic>> divisions,
    required Map<int, int> classDivision,
  }) {
    final classOrder = <int, int>{};
    final classNames = <int, String>{};
    for (var i = 0; i < classes.length; i++) {
      final id = classes[i]['id'] as int?;
      if (id == null) continue;
      classOrder[id] = i;
      classNames[id] = (classes[i]['name'] ?? '').toString();
    }
    final armNames = <int, String>{
      for (final a in arms)
        if (a['id'] is int) a['id'] as int: (a['name'] ?? '').toString(),
    };

    // classId -> armKey -> count
    final byClass = <int?, Map<String, PopulationCount>>{};
    for (final s in students) {
      final classId = s['classId'] as int?;
      final armId = s['armId'] as int?;
      final armName = armNames[armId] ?? (s['armName'] ?? '').toString();
      final arms = byClass.putIfAbsent(classId, () => {});
      arms.putIfAbsent(armName, () => PopulationCount()).addGender(s['gender']);
    }

    final divisionById = <int, DivisionPopulation>{};
    final orderedDivisions = <DivisionPopulation>[];
    for (final d in divisions) {
      final id = d['id'] as int?;
      if (id == null) continue;
      final div = DivisionPopulation(id, (d['name'] ?? '').toString());
      divisionById[id] = div;
      orderedDivisions.add(div);
    }
    final unallocated = DivisionPopulation(null, unallocatedName);

    final classIds = byClass.keys.toList()
      ..sort((a, b) {
        final oa = classOrder[a] ?? 1 << 30;
        final ob = classOrder[b] ?? 1 << 30;
        return oa != ob ? oa.compareTo(ob) : (a ?? 0).compareTo(b ?? 0);
      });

    for (final classId in classIds) {
      final name = classNames[classId] ?? 'Unknown Class';
      final cls = ClassPopulation(classId, name);
      final armEntries = byClass[classId]!.entries.toList()
        ..sort((a, b) {
          // Students with no arm last.
          if (a.key.isEmpty != b.key.isEmpty) return a.key.isEmpty ? 1 : -1;
          return a.key.compareTo(b.key);
        });
      for (final e in armEntries) {
        final arm = ArmPopulation(e.key.isEmpty ? 'No Arm' : e.key);
        arm.count.add(e.value);
        cls.arms.add(arm);
        cls.count.add(e.value);
      }
      final div = divisionById[classDivision[classId]] ?? unallocated;
      div.classes.add(cls);
      div.count.add(cls.count);
    }

    final result = [
      ...orderedDivisions.where((d) => d.classes.isNotEmpty),
      if (unallocated.classes.isNotEmpty) unallocated,
    ];
    final total = PopulationCount();
    for (final d in result) {
      total.add(d.count);
    }
    return StudentPopulation(result, total);
  }

  static String scopeLabel(String? divisionName) => divisionName ?? 'All Divisions';

  // ===========================================================================
  // PDF
  // ===========================================================================

  static pw.Document buildPdf({
    required StudentPopulation population,
    required Map<String, dynamic> schoolProfile,
    required bool showArms,
    String? divisionName,
  }) {
    final pdf = pw.Document(theme: PdfAppTheme.theme);
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          _pdfHeader(schoolProfile, divisionName),
          pw.SizedBox(height: 12),
          _pdfSummary(population),
          pw.SizedBox(height: 12),
          _pdfTable(population, showArms),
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
    required StudentPopulation population,
    required Map<String, dynamic> schoolProfile,
    required bool showArms,
    required bool saveToDownloads,
    String? divisionName,
  }) async {
    final pdf = buildPdf(
      population: population,
      schoolProfile: schoolProfile,
      showArms: showArms,
      divisionName: divisionName,
    );
    final output = await PdfExportDirectoryHelper.resolve(saveToDownloads: saveToDownloads);
    final file = File('${output.path}/${_fileBase(divisionName)}.pdf');
    await file.writeAsBytes(await pdf.save());
    return file.path;
  }

  static String _fileBase(String? divisionName) {
    final scope = scopeLabel(divisionName).replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    return 'Student_Population_${scope}_$timestamp';
  }

  static pw.Widget _pdfHeader(Map<String, dynamic> schoolProfile, String? divisionName) {
    final schoolName = (schoolProfile['name'] ?? 'School Name').toString();
    final address = (schoolProfile['address'] ?? '').toString();
    final phone = (schoolProfile['phone'] ?? '').toString();
    final email = (schoolProfile['email'] ?? '').toString();

    return pw.Column(
      children: [
        pw.Text(
          schoolName.toUpperCase(),
          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          textAlign: pw.TextAlign.center,
        ),
        if (address.isNotEmpty) ...[
          pw.SizedBox(height: 3),
          pw.Text(address, style: const pw.TextStyle(fontSize: 9), textAlign: pw.TextAlign.center),
        ],
        if (phone.isNotEmpty || email.isNotEmpty) ...[
          pw.SizedBox(height: 3),
          pw.Text(
            [if (phone.isNotEmpty) 'Tel: $phone', if (email.isNotEmpty) email].join(' | '),
            style: const pw.TextStyle(fontSize: 8),
            textAlign: pw.TextAlign.center,
          ),
        ],
        pw.SizedBox(height: 8),
        pw.Divider(thickness: 2),
        pw.SizedBox(height: 6),
        pw.Text('STUDENT POPULATION', style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        pw.Text('Active Students - ${scopeLabel(divisionName)}', style: const pw.TextStyle(fontSize: 11)),
        pw.SizedBox(height: 3),
        pw.Text(
          'Generated: ${DateFormat('MMM d, yyyy - h:mm a').format(DateTime.now())}',
          style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
      ],
    );
  }

  static pw.Widget _pdfSummary(StudentPopulation p) {
    pw.Widget item(String label, String value) => pw.Column(
          children: [
            pw.Text(label, style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
            pw.SizedBox(height: 3),
            pw.Text(value,
                style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: PdfColors.teal800)),
          ],
        );
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      decoration: pw.BoxDecoration(
        color: PdfColors.teal50,
        border: pw.Border.all(color: PdfColors.teal200),
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
        children: [
          item('Total Active', '${p.total.total}'),
          item('Boys', '${p.total.boys}'),
          item('Girls', '${p.total.girls}'),
          if (p.hasOther) item('Unspecified', '${p.total.other}'),
          item('Classes', '${p.classCount}'),
        ],
      ),
    );
  }

  static pw.Widget _pdfTable(StudentPopulation p, bool showArms) {
    final headers = ['Division / Class', 'Boys', 'Girls', if (p.hasOther) 'Unspec.', 'Total'];

    pw.TableRow row(String label, PopulationCount c,
        {PdfColor? color, bool bold = false, double indent = 0}) {
      final style = pw.TextStyle(fontSize: 8.5, fontWeight: bold ? pw.FontWeight.bold : null);
      pw.Widget num(int v) => pw.Container(
            padding: const pw.EdgeInsets.all(4),
            alignment: pw.Alignment.center,
            child: pw.Text('$v', style: style),
          );
      return pw.TableRow(
        decoration: color != null ? pw.BoxDecoration(color: color) : null,
        children: [
          pw.Container(
            padding: pw.EdgeInsets.only(left: 4 + indent, top: 4, bottom: 4, right: 4),
            child: pw.Text(label, style: style),
          ),
          num(c.boys),
          num(c.girls),
          if (p.hasOther) num(c.other),
          num(c.total),
        ],
      );
    }

    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      columnWidths: {
        0: const pw.FlexColumnWidth(3),
        for (var i = 1; i < headers.length; i++) i: const pw.FixedColumnWidth(60),
      },
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: PdfColors.grey300),
          children: headers
              .map((h) => pw.Container(
                    padding: const pw.EdgeInsets.all(5),
                    alignment: h == headers.first ? pw.Alignment.centerLeft : pw.Alignment.center,
                    child: pw.Text(h, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                  ))
              .toList(),
        ),
        for (final d in p.divisions) ...[
          pw.TableRow(
            decoration: const pw.BoxDecoration(color: PdfColors.teal50),
            children: [
              pw.Container(
                padding: const pw.EdgeInsets.all(4),
                child: pw.Text(d.name.toUpperCase(),
                    style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.teal900)),
              ),
              for (var i = 1; i < headers.length; i++) pw.SizedBox(),
            ],
          ),
          for (final c in d.classes) ...[
            row(c.name, c.count, indent: 8, bold: showArms),
            if (showArms)
              for (final a in c.arms) row(a.name, a.count, indent: 20, color: PdfColors.grey50),
          ],
          row('${d.name} Subtotal', d.count, bold: true, color: PdfColors.grey200),
        ],
        row('GRAND TOTAL', p.total, bold: true, color: PdfColors.teal100),
      ],
    );
  }

  // ===========================================================================
  // EXCEL
  // ===========================================================================

  static Future<String> generateExcel({
    required StudentPopulation population,
    required Map<String, dynamic> schoolProfile,
    required bool showArms,
    required bool saveToDownloads,
    String? divisionName,
  }) async {
    final excel = Excel.createExcel();
    const sheetName = 'Student Population';
    final sheet = excel[sheetName];
    if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

    final p = population;
    final headers = ['Division', 'Class', if (showArms) 'Arm', 'Boys', 'Girls', if (p.hasOther) 'Unspecified', 'Total'];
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
        cell.value = v is int ? IntCellValue(v) : TextCellValue(v.toString());
        if (bold) cell.cellStyle = CellStyle(bold: true);
      }
      r++;
    }

    List<Object> counts(PopulationCount c) => [c.boys, c.girls, if (p.hasOther) c.other, c.total];

    title((schoolProfile['name'] ?? 'School Name').toString().toUpperCase(), bold: true, size: 16);
    final address = (schoolProfile['address'] ?? '').toString();
    if (address.isNotEmpty) title(address, size: 10);
    title('STUDENT POPULATION - Active Students - ${scopeLabel(divisionName)}', bold: true, size: 13);
    title('Generated: ${DateFormat('MMM d, yyyy - h:mm a').format(DateTime.now())}', size: 9);
    r++;

    writeRow(headers, bold: true);
    for (final d in p.divisions) {
      for (final c in d.classes) {
        if (showArms) {
          for (final a in c.arms) {
            writeRow([d.name, c.name, a.name, ...counts(a.count)]);
          }
          writeRow([d.name, '${c.name} Total', '', ...counts(c.count)], bold: true);
        } else {
          writeRow([d.name, c.name, ...counts(c.count)]);
        }
      }
      writeRow(['${d.name} Subtotal', '', if (showArms) '', ...counts(d.count)], bold: true);
    }
    writeRow(['GRAND TOTAL', '', if (showArms) '', ...counts(p.total)], bold: true);

    sheet.setColumnWidth(0, 22);
    sheet.setColumnWidth(1, 22);
    for (var i = 2; i <= lastCol; i++) {
      sheet.setColumnWidth(i, 12);
    }

    final output = await PdfExportDirectoryHelper.resolve(saveToDownloads: saveToDownloads);
    final file = File('${output.path}/${_fileBase(divisionName)}.xlsx');
    final bytes = excel.encode();
    if (bytes != null) await file.writeAsBytes(bytes);
    return file.path;
  }
}
