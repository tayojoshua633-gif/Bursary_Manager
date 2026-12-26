import 'package:flutter_test/flutter_test.dart';
import 'package:bursary_manager/utils/student_data_sheet.dart';

void main() {
  final classes = [
    {'id': 2, 'name': 'JSS 1'},
    {'id': 1, 'name': 'JSS 2'},
  ];

  Map<String, dynamic> student(int id, String surname, int classId, {String phone = '080', String parent = 'Mr A'}) => {
        'id': id,
        'admissionNo': 'A$id',
        'surname': surname,
        'firstName': 'Kid',
        'gender': 'Male',
        'dob': '2012-3-4',
        'classId': classId,
        'armId': 1,
        'className': classId == 2 ? 'JSS 1' : 'JSS 2',
        'armName': 'A',
        'address': '1 Road',
        'parentName': parent,
        'parentPhone': phone,
        'parentEmail': '',
      };

  test('parents row fills phone 2, occupation and email, preferring the same name', () {
    final rows = StudentDataSheet.buildRows(
      students: [student(1, 'Bello', 2)],
      parents: [
        {'parentName': 'Mrs B', 'phoneNumber': '080', 'phoneNumber2': 'wrong'},
        {'parentName': 'Mr A', 'phoneNumber': ' 080 ', 'phoneNumber2': '081', 'occupation': 'Trader', 'emailAddress': 'a@x.com'},
      ],
      classes: classes,
    );
    expect(rows.single['parentPhone2'], '081');
    expect(rows.single['parentOccupation'], 'Trader');
    expect(rows.single['parentEmail'], 'a@x.com');
  });

  test('rows sort by class order, then name', () {
    final rows = StudentDataSheet.buildRows(
      students: [student(1, 'Zed', 1), student(2, 'Yusuf', 2), student(3, 'Ade', 2)],
      parents: const [],
      classes: classes,
    );
    expect(rows.map((r) => r['surname']), ['Ade', 'Yusuf', 'Zed']);
  });

  test('missing count only covers the chosen columns', () {
    final row = StudentDataSheet.buildRows(students: [student(1, 'Bello', 2)], parents: const [], classes: classes).single;
    final main = StudentDataSheet.columnsFor(StudentDataSheet.mainColumnKeys);
    // Main: state, LGA, parent phone 2 and parent email are empty.
    expect(StudentDataSheet.missingCount(row, main), 4);
    expect(StudentDataSheet.missingCount(row, StudentDataSheet.columnsFor(['admissionNo', 'dob'])), 0);
    expect(StudentDataSheet.columnsFor(['dob']).single.value(row), '04/03/2012');
  });

  test('age comes from the date of birth, after the Date of Birth column', () {
    final today = DateTime(2026, 3, 4);
    expect(StudentDataSheet.age({'dob': '2012-3-4'}, today: today), '14');
    expect(StudentDataSheet.age({'dob': '2012-03-05'}, today: today), '13');
    expect(StudentDataSheet.age({'dob': ''}, today: today), '');
    expect(StudentDataSheet.age({'dob': '2030-01-01'}, today: today), '');
    final keys = StudentDataSheet.columns.map((c) => c.key).toList();
    expect(keys.indexOf('age'), keys.indexOf('dob') + 1);
    expect(StudentDataSheet.mainColumnKeys, contains('age'));
  });
}
