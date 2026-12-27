// BillLines: grant rows (one per covered fee) are shown as ONE line on bills —
// the grant's name when there is one, "Grants (n)" when there are several.
import 'package:flutter_test/flutter_test.dart';
import 'package:bursary_manager/utils/bill_lines.dart';

void main() {
  final fees = <Map<String, dynamic>>[
    {'feeName': 'Tuition', 'amount': 100000.0},
    {'feeName': 'Uniform', 'amount': 20000.0},
    {'feeName': 'Books', 'amount': 15000.0},
  ];
  final staffChild = <Map<String, dynamic>>[
    {'feeName': 'Less: Staff Child – Tuition', 'amount': -50000.0, 'grantEnrolmentId': 1},
  ];
  final stateGovt = <Map<String, dynamic>>[
    {'feeName': 'Less: State Govt – Tuition', 'amount': -20000.0, 'grantEnrolmentId': 2},
    {'feeName': 'Less: State Govt – Uniform', 'amount': -8000.0, 'grantEnrolmentId': 2},
  ];

  test('fees leave out grant rows', () {
    expect(BillLines.fees([...fees, ...staffChild]).map((r) => r['feeName']), ['Tuition', 'Uniform', 'Books']);
  });

  test('no grants: no line', () {
    expect(BillLines.grants(fees), isEmpty);
  });

  test('one grant: one line with its name, even if it covers several fees', () {
    expect(BillLines.grants([...fees, ...stateGovt]), [
      {'label': 'Less: State Govt', 'amount': -28000.0},
    ]);
  });

  test('several grants: one total line', () {
    final rows = [...fees, ...staffChild, ...stateGovt];
    expect(BillLines.grants(rows), [
      {'label': 'Less: Grants (2)', 'amount': -78000.0},
    ]);
    expect(BillLines.total(BillLines.grants(rows)), -78000);
  });

  test('fees then the grants line, marked', () {
    final list = BillLines.feesThenGrants([...fees, ...staffChild]);
    expect(list.map((r) => r['feeName']).toList(), ['Tuition', 'Uniform', 'Books', 'Less: Staff Child']);
    expect(list.last['isGrant'], isTrue);
  });
}
