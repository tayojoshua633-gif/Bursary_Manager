// Grants & Scholarships engine: grant lines on bills, totals, re-saves,
// stacking, periods, Fee Tracker netting and previews.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:bursary_manager/db/database_helper.dart';
import 'package:bursary_manager/db/grants_db.dart';
import 'package:bursary_manager/utils/fee_priority_helper.dart';

void main() {
  const dbName = 'grants_engine_test.db';
  final helper = DatabaseHelper();
  late Database db;
  late int studentId;
  late int tuition, uniform, books;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final path = p.join(await getDatabasesPath(), dbName);
    if (File(path).existsSync()) File(path).deleteSync();
    await helper.switchDatabase(dbName);
    db = await helper.database;

    studentId = await db.insert('students', {
      'admissionNo': 'T001', 'surname': 'Okafor', 'firstName': 'Ada', 'gender': 'F',
      'dob': '2015-01-01', 'classId': 1, 'armId': 1, 'address': 'x',
      'parentName': 'P', 'parentPhone': '1',
    });
    Future<int> fee(String n, double a) => db.insert('fee_items',
        {'name': n, 'defaultAmount': a, 'term': '1st Term', 'session': '2026/2027'});
    tuition = await fee('Tuition', 100000);
    uniform = await fee('Uniform', 20000);
    books = await fee('Books', 15000);
  });

  tearDownAll(() async {
    final path = p.join(await getDatabasesPath(), dbName);
    await helper.closeAndReset();
    if (File(path).existsSync()) File(path).deleteSync();
  });

  Future<int> saveBill(double tuitionAmount, {String term = '1st Term'}) {
    final lines = [
      {'feeItemId': tuition, 'amount': tuitionAmount, 'label': 'Tuition'},
      {'feeItemId': uniform, 'amount': 20000.0, 'label': 'Uniform'},
      {'feeItemId': books, 'amount': 15000.0, 'label': 'Books'},
    ];
    return helper.insertBill({
      'studentId': studentId,
      'totalAmount': tuitionAmount + 35000,
      'previousBalance': 0,
      'term': term,
      'session': '2026/2027',
      'billDate': DateTime.now().toIso8601String(),
    }, lines);
  }

  Future<double> total(int billId) async =>
      ((await db.query('student_bills', where: 'id = ?', whereArgs: [billId])).first['totalAmount'] as num)
          .toDouble();

  Future<List<Map<String, dynamic>>> grantRows(int billId) => db.query('student_fee_breakdown',
      where: 'billId = ? AND grantEnrolmentId IS NOT NULL', whereArgs: [billId]);

  test('bill without grants is untouched', () async {
    final billId = await saveBill(100000);
    expect(await total(billId), 135000);
    expect(await grantRows(billId), isEmpty);
  });

  late int halfTuitionScheme;
  late int enrolmentId;

  test('50% of tuition only: one Less line, total reduced', () async {
    halfTuitionScheme = await helper.insertGrantScheme({
      'name': 'Staff Child', 'grantType': 'percent', 'value': 50,
      'coverage': 'only', 'feeNames': ['tuition '], // name matching ignores case/spaces
    });
    final r = await helper.insertGrantEnrolments([
      {'schemeId': halfTuitionScheme, 'studentId': studentId,
        'startTerm': '1st Term', 'startSession': '2026/2027'},
    ]);
    enrolmentId = (r['ids'] as List).first as int;

    // Existing bill: preview shows the change, apply makes it.
    final preview = await helper.previewGrantChanges([studentId]);
    expect(preview, hasLength(1));
    expect(preview.first['grantNew'], 50000);
    expect(preview.first['newTotal'], 85000);
    await helper.applyGrantsToBills([preview.first['billId'] as int]);

    final billId = preview.first['billId'] as int;
    final rows = await grantRows(billId);
    expect(rows, hasLength(1));
    expect(rows.first['amount'], -50000);
    expect(rows.first['label'], 'Less: Staff Child – Tuition');
    expect(rows.first['grantFeeItemId'], tuition);
    expect(await total(billId), 85000);

    // Applying again changes nothing (idempotent).
    expect(await helper.previewGrantChanges([studentId]), isEmpty);
  });

  test('re-saving the bill keeps the grant and follows a tuition change', () async {
    final billId = await saveBill(120000); // overrides the same term's bill
    final rows = await grantRows(billId);
    expect(rows, hasLength(1));
    expect(rows.first['amount'], -60000);
    expect(await total(billId), 155000 - 60000);
  });

  test('second grant stacks on what is left and never goes below zero', () async {
    final fixed = await helper.insertGrantScheme({
      'name': 'State Govt', 'sponsorType': 'sponsor', 'sponsorName': 'Lagos State',
      'grantType': 'fixed', 'value': 500000, 'coverage': 'all',
    });
    await helper.insertGrantEnrolments([
      {'schemeId': fixed, 'studentId': studentId, 'startTerm': '1st Term', 'startSession': '2026/2027'},
    ]);
    final billId = await saveBill(120000);
    expect(await total(billId), 0); // 155,000 fees fully covered, not negative
    final sum = (await grantRows(billId)).fold<double>(0, (s, r) => s + (r['amount'] as num));
    expect(sum, -155000);

    // Fee Tracker netting: every fee nets to zero, grant rows removed.
    final breakdown = await helper.getBillBreakdown(billId);
    final net = FeePriorityHelper.netOfGrants(breakdown);
    expect(net.every((r) => r['grantEnrolmentId'] == null), isTrue);
    expect(net.fold<double>(0, (s, r) => s + (r['amount'] as num)), 0);

    // Report: 60,000 (Staff Child) + 95,000 (State Govt)
    final report = await helper.getGrantReport(term: '1st Term', session: '2026/2027');
    final byScheme = <String, double>{};
    for (final r in report) {
      byScheme[r['schemeName'] as String] = (byScheme[r['schemeName']] ?? 0) + (r['amount'] as num);
    }
    expect(byScheme, {'Staff Child': 60000, 'State Govt': 95000});

    // Clean up the stacked scheme for later tests.
    final e = await helper.getGrantEnrolments(schemeId: fixed);
    await helper.deleteGrantEnrolment(e.first['id'] as int);
    await helper.applyGrantsToBills([billId]);
    expect(await total(billId), 95000);
  });

  test('grant ending after 1st Term does not apply to 2nd Term', () async {
    await helper.updateGrantEnrolment(enrolmentId, {'endTerm': '1st Term', 'endSession': '2026/2027'},
        action: 'Ended after 1st Term 2026/2027', by: 'test');
    final second = await saveBill(100000, term: '2nd Term');
    expect(await grantRows(second), isEmpty);
    expect(await total(second), 135000);
  });

  test('switching a scheme off removes it on recalculation', () async {
    await helper.updateGrantScheme(halfTuitionScheme, {'isActive': 0});
    final preview = await helper.previewGrantChanges([studentId], fromTerm: '1st Term', fromSession: '2026/2027');
    expect(preview, hasLength(1));
    expect(preview.first['grantNew'], 0);
    await helper.applyGrantsToBills([preview.first['billId'] as int]);
    expect(await total(preview.first['billId'] as int), 155000);
  });

  test('overlapping enrolment in the same scheme is skipped', () async {
    final r = await helper.insertGrantEnrolments([
      {'schemeId': halfTuitionScheme, 'studentId': studentId,
        'startTerm': '1st Term', 'startSession': '2026/2027'},
    ]);
    expect(r['inserted'], 0);
    expect(r['skipped'], 1);
  });

  test('edit can move a student to another scheme, but not onto one twice', () async {
    final bursary = await helper.insertGrantScheme({
      'name': 'Bursary', 'grantType': 'fixed', 'value': 10000, 'coverage': 'all',
    });
    // Move the (ended) Staff Child enrolment to Bursary, open-ended.
    await helper.updateGrantEnrolment(enrolmentId,
        {'schemeId': bursary, 'endTerm': null, 'endSession': null},
        action: 'Moved from Staff Child to Bursary', by: 'test');
    final moved = (await helper.getGrantEnrolments(studentId: studentId))
        .firstWhere((e) => e['id'] == enrolmentId);
    expect(moved['schemeId'], bursary);
    expect(moved['history'].toString(), contains('Moved from Staff Child to Bursary'));

    // A second Bursary enrolment for overlapping terms is refused on edit too.
    final other = await helper.insertGrantEnrolments([
      {'schemeId': halfTuitionScheme, 'studentId': studentId,
        'startTerm': '1st Term', 'startSession': '2027/2028'},
    ]);
    final otherId = (other['ids'] as List).first as int;
    expect(
      () => helper.updateGrantEnrolment(otherId, {'schemeId': bursary}),
      throwsA(isA<StateError>()),
    );
  });
}
