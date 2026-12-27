// BillLines: grant rows (one per covered fee) are shown as one line per grant.
import 'package:flutter_test/flutter_test.dart';
import 'package:bursary_manager/utils/bill_lines.dart';

void main() {
  final rows = <Map<String, dynamic>>[
    {'feeName': 'Tuition', 'amount': 100000.0},
    {'feeName': 'Uniform', 'amount': 20000.0},
    {'feeName': 'Books', 'amount': 15000.0},
    {'feeName': 'Less: Staff Child – Tuition', 'amount': -50000.0, 'grantEnrolmentId': 1},
    {'feeName': 'Less: State Govt – Tuition', 'amount': -20000.0, 'grantEnrolmentId': 2},
    {'feeName': 'Less: State Govt – Uniform', 'amount': -8000.0, 'grantEnrolmentId': 2},
  ];

  test('fees leave out grant rows', () {
    expect(BillLines.fees(rows).map((r) => r['feeName']), ['Tuition', 'Uniform', 'Books']);
  });

  test('one line per grant, named by scheme and the fees it covers', () {
    expect(BillLines.grants(rows), [
      {'label': 'Less: Staff Child (Tuition)', 'amount': -50000.0},
      {'label': 'Less: State Govt (Tuition, Uniform)', 'amount': -28000.0},
    ]);
    expect(BillLines.total(BillLines.grants(rows)), -78000);
  });

  test('more than three fees are counted, not listed', () {
    final many = [
      for (final f in ['A', 'B', 'C', 'D'])
        {'label': 'Less: Bursary – $f', 'amount': -1.0, 'grantEnrolmentId': 9},
    ];
    expect(BillLines.grants(many).single['label'], 'Less: Bursary (4 fees)');
  });

  test('fees then grants, with grant lines marked', () {
    final list = BillLines.feesThenGrants(rows);
    expect(list.map((r) => r['feeName']).toList(), [
      'Tuition', 'Uniform', 'Books',
      'Less: Staff Child (Tuition)', 'Less: State Govt (Tuition, Uniform)',
    ]);
    expect(list.last['isGrant'], isTrue);
  });
}
