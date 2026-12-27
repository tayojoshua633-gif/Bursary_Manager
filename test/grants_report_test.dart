// GrantsReport: totals by scheme and sponsor, one line per student per term,
// and the PDF builds for All Schemes and for one scheme.
import 'package:flutter_test/flutter_test.dart';
import 'package:bursary_manager/utils/grants_report.dart';

void main() {
  Map<String, dynamic> row(String scheme, int studentId, String surname, double amount,
          {String sponsorType = 'school', String? sponsorName, String term = '1st Term'}) =>
      {
        'schemeName': scheme, 'sponsorType': sponsorType, 'sponsorName': sponsorName,
        'studentId': studentId, 'surname': surname, 'firstName': 'A', 'admissionNo': 'A$studentId',
        'className': 'JSS 1', 'armName': 'A', 'term': term, 'session': '2026/2027', 'amount': -amount,
      };

  final rows = [
    // Staff Child covers two fees for Bello: two bill lines, one report line.
    row('Staff Child', 1, 'Bello', 30000),
    row('Staff Child', 1, 'Bello', 20000),
    row('Staff Child', 2, 'Ade', 50000),
    row('State Govt', 1, 'Bello', 80000, sponsorType: 'sponsor', sponsorName: 'Lagos State'),
  ];

  test('totals by scheme, sponsor and students', () {
    final r = GrantReport.build(rows);
    expect(r.total, 180000);
    expect(r.students, 2);
    expect(r.schemes.map((s) => s.name), ['Staff Child', 'State Govt']); // largest first
    expect(r.bySponsor, {'School': 100000, 'Lagos State': 80000});

    final staff = r.schemes.first;
    expect(staff.lines.map((l) => l.name), ['Ade A', 'Bello A']); // sorted by name
    expect(staff.lines.last.amount, 50000);
    expect(staff.students, 2);
  });

  test('period labels', () {
    expect(GrantReport.periodLabel('1st Term', '2026/2027'), '1st Term 2026/2027');
    expect(GrantReport.periodLabel(null, '2026/2027'), 'All terms, 2026/2027');
    expect(GrantReport.periodLabel(null, null), 'All terms');
  });

  test('PDF builds for all schemes and for one scheme', () async {
    final r = GrantReport.build(rows);
    final school = {'name': 'Test School', 'address': 'Lagos'};
    expect((await r.buildPdf(schoolProfile: school, period: '1st Term 2026/2027').save()).length,
        greaterThan(1000));
    expect(
      (await r.buildPdf(schoolProfile: school, period: '1st Term 2026/2027', scheme: r.schemes.last).save())
          .length,
      greaterThan(1000),
    );
  });
}
