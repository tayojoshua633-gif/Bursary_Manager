// Transportation: a student stays on their route every term until removed.
// Each saved bill gets the Transportation line; one-term edits are kept;
// removing takes off what the bill actually charged.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:bursary_manager/db/database_helper.dart';
import 'package:bursary_manager/db/grants_db.dart';

void main() {
  const dbName = 'transport_standing_test.db';
  const session = '2026/2027';
  final helper = DatabaseHelper();
  late Database db;
  late int studentId;
  late int tuition;
  late int routeA, routeB;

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
    tuition = await db.insert('fee_items',
        {'name': 'Tuition', 'defaultAmount': 100000, 'term': '1st Term', 'session': session});
    routeA = await helper.insertTransportRoute({'name': 'Route A', 'fare': 20000, 'isActive': 1});
    routeB = await helper.insertTransportRoute({'name': 'Route B', 'fare': 30000, 'isActive': 1});
  });

  tearDownAll(() async {
    final path = p.join(await getDatabasesPath(), dbName);
    await helper.closeAndReset();
    if (File(path).existsSync()) File(path).deleteSync();
  });

  /// Saves a bill with tuition only, as a regenerated class bill would.
  Future<int> saveBill(String term, {List<Map<String, dynamic>> extra = const []}) {
    final lines = [
      {'feeItemId': tuition, 'amount': 100000.0, 'label': 'Tuition'},
      ...extra,
    ];
    final sum = lines.fold<double>(0, (t, l) => t + (l['amount'] as num).toDouble());
    return helper.insertBill({
      'studentId': studentId,
      'totalAmount': sum,
      'previousBalance': 0,
      'term': term,
      'session': session,
      'billDate': DateTime.now().toIso8601String(),
    }, lines);
  }

  Future<double> total(int billId) async =>
      ((await db.query('student_bills', where: 'id = ?', whereArgs: [billId])).first['totalAmount'] as num)
          .toDouble();

  Future<List<Map<String, dynamic>>> transportLines(int billId) => db.rawQuery('''
        SELECT sfb.* FROM student_fee_breakdown sfb
        JOIN fee_items fi ON fi.id = sfb.feeItemId
        WHERE sfb.billId = ? AND fi.name = 'Transportation' ''', [billId]);

  late int bill1;

  test('allocating without a bill is allowed; the fare comes with the bill', () async {
    final updated = await helper.allocateStudentToRoute(
        studentId: studentId, routeId: routeA, term: '1st Term', session: session);
    expect(updated, 0);

    bill1 = await saveBill('1st Term');
    expect(await total(bill1), 120000);
    final lines = await transportLines(bill1);
    expect(lines, hasLength(1));
    expect(lines.first['label'], 'Transportation - Route A');
    expect(lines.first['amount'], 20000);
  });

  test('the next term\'s bill gets the fare too, without allocating again', () async {
    final bill2 = await saveBill('2nd Term');
    expect(await total(bill2), 120000);
    final alloc = await helper.getStudentTransportAllocation(studentId, '2nd Term', session);
    expect(alloc!['routeName'], 'Route A');
    expect(alloc['fareCharged'], 20000);
    expect(alloc['startTerm'], '1st Term');
  });

  test('an amount edited on one bill is kept for that bill only', () async {
    final feeItemId = (await transportLines(bill1)).first['feeItemId'] as int;
    await saveBill('1st Term', extra: [
      {'feeItemId': feeItemId, 'amount': 15000.0, 'label': 'Transportation'},
    ]);
    expect(await total(bill1), 115000);
    final lines = await transportLines(bill1);
    expect(lines.single['amount'], 15000);
    expect(lines.single['label'], 'Transportation - Route A');

    final bill3 = await saveBill('3rd Term');
    expect(await total(bill3), 120000);
  });

  test('a student\'s own fare is used every term', () async {
    final updated = await helper.allocateStudentToRoute(
        studentId: studentId, routeId: routeA, term: '2nd Term', session: session, fare: 18000);
    expect(updated, 2); // 2nd and 3rd term bills
    final bill2 = (await helper.getBillForStudent(studentId, '2nd Term', session))!['id'] as int;
    expect(await total(bill2), 118000);
    // 1st term keeps its one-off amount and the joining term stays 1st Term.
    expect(await total(bill1), 115000);
    final alloc = await helper.getStudentTransportAllocation(studentId, '2nd Term', session);
    expect(alloc!['startTerm'], '1st Term');
    expect(alloc['fare'], 18000);
  });

  test('changing route replaces the fare from that term on', () async {
    await helper.allocateStudentToRoute(
        studentId: studentId, routeId: routeB, term: '3rd Term', session: session);
    final bill2 = (await helper.getBillForStudent(studentId, '2nd Term', session))!['id'] as int;
    final bill3 = (await helper.getBillForStudent(studentId, '3rd Term', session))!['id'] as int;
    expect(await total(bill2), 118000);
    expect(await total(bill3), 130000);
    expect((await transportLines(bill3)).single['label'], 'Transportation - Route B');
    expect(await helper.countActiveAllocationsForRoute(routeB), 1);
    expect(await helper.countActiveAllocationsForRoute(routeA), 0);
  });

  test('removing takes off what the bill charged, earlier terms keep theirs', () async {
    final bill3 = (await helper.getBillForStudent(studentId, '3rd Term', session))!['id'] as int;
    final feeItemId = (await transportLines(bill3)).first['feeItemId'] as int;
    // One-off edit on the 3rd term bill, then remove from 3rd term.
    await saveBill('3rd Term', extra: [
      {'feeItemId': feeItemId, 'amount': 25000.0, 'label': 'Transportation'},
    ]);
    expect(await total(bill3), 125000);

    await helper.removeStudentFromRoute(studentId, '3rd Term', session);
    expect(await total(bill3), 100000);
    expect(await transportLines(bill3), isEmpty);
    expect(await helper.getStudentTransportAllocation(studentId, '3rd Term', session), isNull);

    // 2nd term keeps its charge, even when its bill is rebuilt without it.
    final bill2 = (await helper.getBillForStudent(studentId, '2nd Term', session))!['id'] as int;
    await saveBill('2nd Term');
    expect(await total(bill2), 118000);

    // New bills no longer get transport.
    final next = await helper.insertBill({
      'studentId': studentId, 'totalAmount': 100000.0, 'previousBalance': 0,
      'term': '1st Term', 'session': '2027/2028', 'billDate': DateTime.now().toIso8601String(),
    }, [
      {'feeItemId': tuition, 'amount': 100000.0, 'label': 'Tuition'},
    ]);
    expect(await total(next), 100000);
  });

  test('a switched-off route doesn\'t charge new bills', () async {
    await helper.allocateStudentToRoute(
        studentId: studentId, routeId: routeA, term: '2nd Term', session: '2027/2028');
    await helper.updateTransportRoute(routeA, {'isActive': 0});
    final bill = await helper.insertBill({
      'studentId': studentId, 'totalAmount': 100000.0, 'previousBalance': 0,
      'term': '2nd Term', 'session': '2027/2028', 'billDate': DateTime.now().toIso8601String(),
    }, [
      {'feeItemId': tuition, 'amount': 100000.0, 'label': 'Tuition'},
    ]);
    expect(await total(bill), 100000);
    await helper.updateTransportRoute(routeA, {'isActive': 1});
  });

  test('a grant covering transport follows the fare', () async {
    final scheme = await helper.insertGrantScheme({
      'name': 'Free Bus', 'grantType': 'percent', 'value': 100,
      'coverage': 'only', 'feeNames': ['Transportation'],
    });
    await helper.insertGrantEnrolments([
      {'schemeId': scheme, 'studentId': studentId, 'startTerm': '3rd Term', 'startSession': '2027/2028'},
    ]);
    await helper.allocateStudentToRoute(
        studentId: studentId, routeId: routeB, term: '3rd Term', session: '2027/2028');
    final bill = await helper.insertBill({
      'studentId': studentId, 'totalAmount': 100000.0, 'previousBalance': 0,
      'term': '3rd Term', 'session': '2027/2028', 'billDate': DateTime.now().toIso8601String(),
    }, [
      {'feeItemId': tuition, 'amount': 100000.0, 'label': 'Tuition'},
    ]);
    expect(await total(bill), 100000); // 30,000 fare less 30,000 grant
    await helper.removeStudentFromRoute(studentId, '3rd Term', '2027/2028');
    expect(await total(bill), 100000);
    final grants = await db.query('student_fee_breakdown',
        where: 'billId = ? AND grantEnrolmentId IS NOT NULL', whereArgs: [bill]);
    expect(grants, isEmpty);
  });
}
