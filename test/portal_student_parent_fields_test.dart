// test/portal_student_parent_fields_test.dart
//
// Class teachers' Parent Phone 2 / Occupation / Office Address corrections
// (Teacher Sync student fields 23–25) are kept on the family's parents row.

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:bursary_manager/utils/portal_student_sync_service.dart';

void main() {
  late Database db;
  const now = '2026-11-12T10:00:00.000';

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('''CREATE TABLE students (id INTEGER PRIMARY KEY, surname TEXT, firstName TEXT, classId INTEGER,
        armId INTEGER, isActive INTEGER DEFAULT 1, parentName TEXT, parentPhone TEXT, parentEmail TEXT, parentAddress TEXT)''');
    await db.execute('CREATE TABLE classes (id INTEGER PRIMARY KEY, name TEXT)');
    await db.execute('CREATE TABLE arms (id INTEGER PRIMARY KEY, name TEXT)');
    await db.execute('''CREATE TABLE parents (id INTEGER PRIMARY KEY AUTOINCREMENT, parentName TEXT NOT NULL,
        phoneNumber TEXT NOT NULL, phoneNumber2 TEXT, homeAddress TEXT NOT NULL, occupation TEXT,
        officeAddress TEXT, emailAddress TEXT, createdAt TEXT NOT NULL, updatedAt TEXT NOT NULL)''');
  });

  tearDown(() => db.close());

  test('fields 23–25 are parents columns; phone 2 always waits for review', () {
    final f = PortalStudentSyncService.studentFields;
    expect(f[23]!.parentColumn, 'phoneNumber2');
    expect(f[24]!.parentColumn, 'occupation');
    expect(f[25]!.parentColumn, 'officeAddress');
    expect(f[23]!.review, isTrue);
    expect(f[11]!.parentColumn, isNull);
  });

  test('finds the parent by phone 1, preferring the same name, and updates it', () async {
    await db.insert('students', {'id': 1, 'parentName': 'Mrs. Felix', 'parentPhone': ' 0803 '});
    final row = {'phoneNumber': '0803', 'homeAddress': 'Ore', 'createdAt': now, 'updatedAt': now};
    await db.insert('parents', {...row, 'parentName': 'Someone Else'});
    final felix = await db.insert('parents', {...row, 'parentName': 'Mrs. Felix', 'phoneNumber2': '0700'});

    expect((await studentParent(db, 1))?['id'], felix);
    await writeStudentParent(db, 1, 'phoneNumber2', '0812', '2026-11-12T11:00:00.000');
    final p = (await db.query('parents', where: 'id = ?', whereArgs: [felix])).single;
    expect(p['phoneNumber2'], '0812');
    expect(p['updatedAt'], '2026-11-12T11:00:00.000');
    expect(await db.query('parents'), hasLength(2));
  });

  test('adds a parents row from the student when the family has none', () async {
    await db.insert('students', {'id': 2, 'parentName': 'Mr. Ade', 'parentPhone': '0805', 'parentAddress': 'Akure', 'parentEmail': ''});
    expect(await studentParent(db, 2), isNull);
    await writeStudentParent(db, 2, 'occupation', 'Farmer', now);
    final p = (await db.query('parents')).single;
    expect(p['parentName'], 'Mr. Ade');
    expect(p['phoneNumber'], '0805');
    expect(p['homeAddress'], 'Akure');
    expect(p['emailAddress'], isNull);
    expect(p['occupation'], 'Farmer');
  });

  test('does nothing when the student has no parent phone', () async {
    await db.insert('students', {'id': 3, 'parentName': 'X', 'parentPhone': '  '});
    await writeStudentParent(db, 3, 'occupation', 'Farmer', now);
    expect(await db.query('parents'), isEmpty);
  });

  group('family details (parent name, phone, email, address)', () {
    Future<void> family() async {
      await db.insert('classes', {'id': 1, 'name': 'JSS 2'});
      await db.insert('arms', {'id': 1, 'name': 'A'});
      final kid = {'parentName': 'Mrs. Okafor', 'parentPhone': '0803', 'parentAddress': 'Ore', 'classId': 1, 'armId': 1};
      await db.insert('students', {...kid, 'id': 1, 'surname': 'Okafor', 'firstName': 'Chi'});
      await db.insert('students', {...kid, 'id': 2, 'surname': 'Okafor', 'firstName': 'Ada', 'parentPhone': ' 0803 '});
      await db.insert('students', {...kid, 'id': 3, 'surname': 'Okafor', 'firstName': 'Old', 'isActive': 0});
      await db.insert('students', {...kid, 'id': 4, 'surname': 'Bello', 'firstName': 'Tunde', 'parentPhone': '0900'});
      await db.insert('parents', {'id': 7, 'parentName': 'Mrs. Okafor', 'phoneNumber': '0803', 'homeAddress': 'Ore', 'createdAt': now, 'updatedAt': now});
    }

    Future<String?> phoneOf(int id) async => (await db.query('students', where: 'id = ?', whereArgs: [id])).single['parentPhone'] as String?;

    test('fields 10–13 are family details, the rest are not', () {
      final f = PortalStudentSyncService.studentFields;
      expect([10, 11, 12, 13].every((c) => f[c]!.family), isTrue);
      expect(f.entries.where((e) => e.value.family).map((e) => e.key).toSet(), {10, 11, 12, 13});
    });

    test('lists active siblings only, for the admin note', () async {
      await family();
      final sibs = await studentSiblings(db, 1);
      expect(sibs.map((s) => s['id']), [2]);
      expect(siblingsNote(sibs), 'Also updates 1 sibling: Okafor Ada (JSS 2 A).');
      expect(siblingsNote(await studentSiblings(db, 4)), isNull);
    });

    test('a new parent phone moves the siblings and the parents row together', () async {
      await family();
      await writeFamilyDetail(db, 1, 'parentPhone', '0811', '2026-11-12T11:00:00.000');
      expect(await phoneOf(1), '0811');
      expect(await phoneOf(2), '0811', reason: 'sibling stays a sibling');
      expect(await phoneOf(3), '0803', reason: 'inactive students are left alone, as on the PC');
      expect(await phoneOf(4), '0900');
      final p = (await db.query('parents', where: 'id = 7')).single;
      expect(p['phoneNumber'], '0811', reason: "the parent's portal login keeps both children");
      expect(p['updatedAt'], '2026-11-12T11:00:00.000');
    });

    test("a phone that is another parent's leaves that parents row alone", () async {
      await family();
      await db.insert('parents', {'parentName': 'Mr. Bello', 'phoneNumber': '0900', 'homeAddress': 'Akure', 'createdAt': now, 'updatedAt': now});
      await writeFamilyDetail(db, 1, 'parentPhone', '0900', now);
      expect(await phoneOf(2), '0900');
      expect((await db.query('parents', where: 'id = 7')).single['phoneNumber'], '0803');
    });

    test('name, email and address go to the siblings and the parents row', () async {
      await family();
      await writeFamilyDetail(db, 2, 'parentName', 'Dr. Okafor', now);
      await writeFamilyDetail(db, 2, 'parentEmail', 'ok@x.ng', now);
      await writeFamilyDetail(db, 2, 'parentAddress', null, now);
      final s1 = (await db.query('students', where: 'id = 1')).single;
      expect([s1['parentName'], s1['parentEmail'], s1['parentAddress']], ['Dr. Okafor', 'ok@x.ng', null]);
      final p = (await db.query('parents', where: 'id = 7')).single;
      expect([p['parentName'], p['emailAddress'], p['homeAddress']], ['Dr. Okafor', 'ok@x.ng', '']);
    });
  });
}
