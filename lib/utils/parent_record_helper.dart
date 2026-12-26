// lib/utils/parent_record_helper.dart
// Keeps the parents list and the students' own parent details in step.
// A family is identified by the parent's phone 1 (students.parentPhone ==
// parents.phoneNumber), the same rule the student edit screen uses.

import '../data/database_helper_wrapper.dart';

class ParentRecordHelper {
  /// From [parents], the record whose phone 1 is [phone], preferring the one
  /// with the same name (spelling/case may differ). Null when none matches.
  static Map<String, dynamic>? pickByPhone(
    List<Map<String, dynamic>> parents,
    String phone, {
    String? preferName,
  }) {
    final p = phone.trim();
    if (p.isEmpty) return null;
    // A fresh list of the declared type: the rows may arrive as a narrower
    // runtime type, which firstWhere's orElse would then reject.
    final samePhone = List<Map<String, dynamic>>.from(
      parents.where((r) => (r['phoneNumber'] ?? '').toString().trim() == p),
    );
    if (samePhone.isEmpty) return null;
    final name = preferName?.trim().toLowerCase();
    return samePhone.firstWhere(
      (r) => (r['parentName'] ?? '').toString().trim().toLowerCase() == name,
      orElse: () => samePhone.first,
    );
  }

  /// The parents record for [phone], or null.
  static Future<Map<String, dynamic>?> findByPhone(
    DatabaseHelperWrapper db,
    String phone, {
    String? preferName,
  }) async {
    final p = phone.trim();
    if (p.isEmpty) return null;
    return pickByPhone(await db.searchParents(p), p, preferName: preferName);
  }

  /// For students imported without the parent form (batch upload): adds the
  /// family's parents record if there is none for [phone]; otherwise only
  /// fills its blank email/home address, never overwriting what is there.
  static Future<void> ensureForStudent(
    DatabaseHelperWrapper db, {
    required String parentName,
    required String phone,
    String? email,
    String? address,
  }) async {
    final name = parentName.trim();
    final p = phone.trim();
    if (name.isEmpty || p.isEmpty) return;
    final e = (email ?? '').trim();
    final a = (address ?? '').trim();

    final existing = await findByPhone(db, p, preferName: name);
    if (existing == null) {
      await db.insertParent({
        'parentName': name,
        'phoneNumber': p,
        'homeAddress': a,
        'emailAddress': e.isEmpty ? null : e,
      });
      return;
    }
    final fill = <String, dynamic>{
      if (e.isNotEmpty && (existing['emailAddress'] ?? '').toString().trim().isEmpty) 'emailAddress': e,
      if (a.isNotEmpty && (existing['homeAddress'] ?? '').toString().trim().isEmpty) 'homeAddress': a,
    };
    if (fill.isNotEmpty) await db.updateParent(existing['id'] as int, fill);
  }

  /// After a parent is edited in Parents Management: copies the new name,
  /// phone 1, email and home address to every student (active or not) whose
  /// parent phone is the parent's previous phone 1, so the children stay
  /// linked even when phone 1 changed. Returns how many students changed.
  static Future<int> syncLinkedStudents(
    DatabaseHelperWrapper db, {
    required String oldPhone,
    required String parentName,
    required String phone,
    required String email,
    required String address,
  }) async {
    final old = oldPhone.trim();
    if (old.isEmpty) return 0;
    final students = await db.getStudents(includeInactive: true);
    final linked = students.where((s) => (s['parentPhone'] ?? '').toString().trim() == old);
    final data = {
      'parentName': parentName.trim(),
      'parentPhone': phone.trim(),
      'parentEmail': email.trim(),
      'parentAddress': address.trim(),
    };
    var count = 0;
    for (final s in linked) {
      await db.updateStudent(s['id'] as int, data);
      count++;
    }
    return count;
  }
}
