import 'package:flutter_test/flutter_test.dart';
import 'package:bursary_manager/utils/parent_record_helper.dart';

void main() {
  final parents = [
    {'id': 1, 'parentName': 'MR. ADE BELLO', 'phoneNumber': '08011111111'},
    {'id': 2, 'parentName': 'MRS. BELLO', 'phoneNumber': ' 08022222222 '},
    {'id': 3, 'parentName': 'MR ADE BELLO', 'phoneNumber': '08022222222'},
  ];

  test('same phone matches even when the name is spelled differently', () {
    final p = ParentRecordHelper.pickByPhone(parents, '08011111111', preferName: 'MR ADE BELLO');
    expect(p?['id'], 1);
  });

  test('prefers the same name (any case) among parents sharing a phone', () {
    final p = ParentRecordHelper.pickByPhone(parents, '08022222222 ', preferName: 'mr ade bello');
    expect(p?['id'], 3);
  });

  test('a phone that only partly matches is not the same family', () {
    expect(ParentRecordHelper.pickByPhone(parents, '0801111111'), isNull);
    expect(ParentRecordHelper.pickByPhone(parents, '  '), isNull);
  });
}
