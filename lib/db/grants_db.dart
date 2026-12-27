// lib/db/grants_db.dart
// Grants & Scholarships (Stage 1).
//
// A grant SCHEME (e.g. "Staff Child – 50% Tuition") is enrolled against
// students (grant_enrolments, with a start and optional end term). When a
// student's term bill is saved, applyGrantsToBillTxn() adds one negative
// "Less: <scheme> – <fee>" row per covered fee to student_fee_breakdown and
// lowers student_bills.totalAmount by the same amount. Grant rows are marked
// with grantEnrolmentId / grantSchemeId / grantFeeItemId so they can be
// recomputed (idempotently) and so the Fee Tracker can net them off the fee
// they reduce.
//
// Rules: a grant only reduces the current term's fees (never the previous
// balance), never takes a fee below 0, and several grants apply one after
// another on what is left.
import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'database_helper.dart';

const List<String> grantTermNames = ['1st Term', '2nd Term', '3rd Term'];

/// Creates the grant tables and the extra breakdown columns. Safe to call
/// repeatedly (fresh install and upgrade).
Future<void> createGrantTables(Database db) async {
  await db.execute('''
    CREATE TABLE IF NOT EXISTS grant_schemes (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      description TEXT,
      sponsorType TEXT NOT NULL DEFAULT 'school',
      sponsorName TEXT,
      grantType TEXT NOT NULL DEFAULT 'percent',
      value REAL NOT NULL DEFAULT 0,
      coverage TEXT NOT NULL DEFAULT 'all',
      feeNames TEXT,
      maxPerTerm REAL,
      defaultDuration TEXT NOT NULL DEFAULT 'until_removed',
      isActive INTEGER NOT NULL DEFAULT 1,
      createdAt TEXT,
      updatedAt TEXT
    )
  ''');
  await db.execute('''
    CREATE TABLE IF NOT EXISTS grant_enrolments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      schemeId INTEGER NOT NULL,
      studentId INTEGER NOT NULL,
      startTerm TEXT NOT NULL,
      startSession TEXT NOT NULL,
      endTerm TEXT,
      endSession TEXT,
      note TEXT,
      reference TEXT,
      history TEXT,
      createdBy TEXT,
      createdAt TEXT,
      updatedAt TEXT
    )
  ''');
  for (final col in [
    'grantEnrolmentId INTEGER',
    'grantSchemeId INTEGER',
    'grantFeeItemId INTEGER',
  ]) {
    try {
      await db.execute('ALTER TABLE student_fee_breakdown ADD COLUMN $col');
    } catch (_) {
      // column already exists
    }
  }
  await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_grant_enrolments_student ON grant_enrolments(studentId)');
}

/// Lower-case, single-spaced fee name used to match covered fees by name
/// (fee items are re-created every term, so ids differ between terms).
String normalizeFeeName(String? name) =>
    (name ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

List<String> decodeFeeNames(dynamic raw) {
  if (raw == null) return [];
  try {
    final list = jsonDecode(raw.toString());
    if (list is List) return list.map((e) => e.toString()).toList();
  } catch (_) {}
  return [];
}

extension GrantsDb on DatabaseHelper {
  // ----------------------------------------------------------------
  // SCHEMES
  // ----------------------------------------------------------------
  Future<List<Map<String, dynamic>>> getGrantSchemes({bool activeOnly = false}) async {
    final db = await database;
    return db.rawQuery('''
      SELECT gs.*,
        (SELECT COUNT(*) FROM grant_enrolments ge WHERE ge.schemeId = gs.id) AS enrolmentCount
      FROM grant_schemes gs
      ${activeOnly ? 'WHERE gs.isActive = 1' : ''}
      ORDER BY gs.isActive DESC, gs.name COLLATE NOCASE ASC
    ''');
  }

  Map<String, dynamic> _schemeRow(Map<String, dynamic> data) {
    final row = <String, dynamic>{};
    for (final k in [
      'name', 'description', 'sponsorType', 'sponsorName', 'grantType',
      'value', 'coverage', 'maxPerTerm', 'defaultDuration', 'isActive',
    ]) {
      if (data.containsKey(k)) row[k] = data[k];
    }
    if (data.containsKey('feeNames')) {
      final f = data['feeNames'];
      row['feeNames'] = f is String ? f : jsonEncode(f ?? []);
    }
    return row;
  }

  Future<int> insertGrantScheme(Map<String, dynamic> data) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();
    return db.insert('grant_schemes', {
      ..._schemeRow(data),
      'createdAt': now,
      'updatedAt': now,
    });
  }

  Future<int> updateGrantScheme(int id, Map<String, dynamic> data) async {
    final db = await database;
    return db.update(
      'grant_schemes',
      {..._schemeRow(data), 'updatedAt': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Deletes a scheme that has no enrolments. Schemes with students must be
  /// switched off instead (so past bills keep a named grant).
  Future<int> deleteGrantScheme(int id) async {
    final db = await database;
    final used = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM grant_enrolments WHERE schemeId = ?', [id]);
    if (((used.first['c'] as num?) ?? 0) > 0) {
      throw StateError('This scheme has enrolled students. Switch it off instead of deleting it.');
    }
    return db.delete('grant_schemes', where: 'id = ?', whereArgs: [id]);
  }

  // ----------------------------------------------------------------
  // ENROLMENTS
  // ----------------------------------------------------------------
  Future<List<Map<String, dynamic>>> getGrantEnrolments({int? schemeId, int? studentId}) async {
    final db = await database;
    final where = <String>[];
    final args = <dynamic>[];
    if (schemeId != null) {
      where.add('ge.schemeId = ?');
      args.add(schemeId);
    }
    if (studentId != null) {
      where.add('ge.studentId = ?');
      args.add(studentId);
    }
    return db.rawQuery('''
      SELECT ge.*,
        gs.name AS schemeName, gs.grantType, gs.value, gs.coverage, gs.feeNames,
        gs.sponsorType, gs.sponsorName, gs.isActive AS schemeActive,
        s.surname, s.firstName, s.otherName, s.admissionNo, s.isActive AS studentActive,
        s.classId, s.armId, c.name AS className, a.name AS armName
      FROM grant_enrolments ge
      JOIN grant_schemes gs ON gs.id = ge.schemeId
      LEFT JOIN students s ON s.id = ge.studentId
      LEFT JOIN classes c ON c.id = s.classId
      LEFT JOIN arms a ON a.id = s.armId
      ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
      ORDER BY s.surname COLLATE NOCASE, s.firstName COLLATE NOCASE, ge.id
    ''', args);
  }

  /// Enrols each row ({schemeId, studentId, startTerm, startSession,
  /// endTerm?, endSession?, note?, reference?, createdBy?}). A student whose
  /// existing enrolment in the same scheme overlaps the new period is
  /// skipped. Returns {'inserted': n, 'skipped': n, 'ids': [...]}.
  Future<Map<String, dynamic>> insertGrantEnrolments(List<Map<String, dynamic>> rows) async {
    final db = await database;
    final now = DateTime.now().toIso8601String();
    final ids = <int>[];
    int skipped = 0;

    await db.transaction((txn) async {
      for (final r in rows) {
        final schemeId = r['schemeId'] as int;
        final studentId = r['studentId'] as int;
        final newStart = DatabaseHelper.termSortKey(r['startTerm'], r['startSession']);
        final newEnd = _endKey(r['endTerm'], r['endSession']);

        final existing = await txn.query('grant_enrolments',
            where: 'schemeId = ? AND studentId = ?', whereArgs: [schemeId, studentId]);
        final overlaps = existing.any((e) {
          final s = DatabaseHelper.termSortKey(e['startTerm'] as String, e['startSession'] as String);
          final en = _endKey(e['endTerm'], e['endSession']);
          return s <= newEnd && newStart <= en;
        });
        if (overlaps) {
          skipped++;
          continue;
        }

        ids.add(await txn.insert('grant_enrolments', {
          'schemeId': schemeId,
          'studentId': studentId,
          'startTerm': r['startTerm'],
          'startSession': r['startSession'],
          'endTerm': r['endTerm'],
          'endSession': r['endSession'],
          'note': r['note'],
          'reference': r['reference'],
          'createdBy': r['createdBy'],
          'history': jsonEncode([
            {'at': now, 'by': r['createdBy'], 'action': 'Enrolled'},
          ]),
          'createdAt': now,
          'updatedAt': now,
        }));
      }
    });

    return {'inserted': ids.length, 'skipped': skipped, 'ids': ids};
  }

  /// Updates start/end/note/reference. [action] (e.g. "Extended to 3rd Term
  /// 2027/2028") is appended to the enrolment's history.
  Future<int> updateGrantEnrolment(int id, Map<String, dynamic> data,
      {String? action, String? by}) async {
    final db = await database;
    final rows = await db.query('grant_enrolments', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return 0;
    final now = DateTime.now().toIso8601String();

    List history = [];
    try {
      history = jsonDecode((rows.first['history'] ?? '[]').toString()) as List;
    } catch (_) {}
    if (action != null) history.add({'at': now, 'by': by, 'action': action});

    final row = <String, dynamic>{};
    for (final k in ['schemeId', 'startTerm', 'startSession', 'endTerm', 'endSession', 'note', 'reference']) {
      if (data.containsKey(k)) row[k] = data[k];
    }

    // Same rule as enrolling: a student can't be on the same scheme twice
    // for overlapping terms.
    final merged = {...rows.first, ...row};
    final newStart = DatabaseHelper.termSortKey(merged['startTerm'] as String, merged['startSession'] as String);
    final newEnd = _endKey(merged['endTerm'], merged['endSession']);
    final others = await db.query('grant_enrolments',
        where: 'schemeId = ? AND studentId = ? AND id != ?',
        whereArgs: [merged['schemeId'], merged['studentId'], id]);
    final overlaps = others.any((e) {
      final s = DatabaseHelper.termSortKey(e['startTerm'] as String, e['startSession'] as String);
      return s <= newEnd && newStart <= _endKey(e['endTerm'], e['endSession']);
    });
    if (overlaps) {
      throw StateError('This student is already on that scheme for some of those terms.');
    }

    return db.update(
      'grant_enrolments',
      {...row, 'history': jsonEncode(history), 'updatedAt': now},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteGrantEnrolment(int id) async {
    final db = await database;
    return db.delete('grant_enrolments', where: 'id = ?', whereArgs: [id]);
  }

  // ----------------------------------------------------------------
  // BILL PREVIEW / APPLY
  // ----------------------------------------------------------------

  /// Bills of [studentIds] (optionally only terms from [fromTerm]/[fromSession]
  /// onwards) with the grant they carry now and the grant they would carry
  /// if recalculated from the current enrolments. Only bills whose grant
  /// would change are returned.
  Future<List<Map<String, dynamic>>> previewGrantChanges(
    List<int> studentIds, {
    String? fromTerm,
    String? fromSession,
  }) async {
    if (studentIds.isEmpty) return [];
    final db = await database;
    final fromKey = (fromTerm != null && fromSession != null)
        ? DatabaseHelper.termSortKey(fromTerm, fromSession)
        : null;

    final result = <Map<String, dynamic>>[];
    for (final chunk in _chunks(studentIds, 400)) {
      final ph = List.filled(chunk.length, '?').join(',');
      final bills = await db.rawQuery('''
        SELECT b.id, b.studentId, b.term, b.session, b.totalAmount, b.previousBalance,
          s.surname, s.firstName, s.otherName, s.admissionNo
        FROM student_bills b
        LEFT JOIN students s ON s.id = b.studentId
        WHERE b.studentId IN ($ph)
      ''', chunk);

      for (final b in bills) {
        final term = (b['term'] ?? '').toString();
        final session = (b['session'] ?? '').toString();
        if (fromKey != null && DatabaseHelper.termSortKey(term, session) < fromKey) continue;

        final billId = b['id'] as int;
        final current = await db.rawQuery(
          'SELECT COALESCE(SUM(amount), 0) AS t FROM student_fee_breakdown '
          'WHERE billId = ? AND grantEnrolmentId IS NOT NULL',
          [billId],
        );
        final grantNow = -((current.first['t'] as num?)?.toDouble() ?? 0);
        final lines = await _computeGrantLines(db, billId);
        final grantNew = lines.fold<double>(0, (s, l) => s - (l['amount'] as double));
        if ((grantNow - grantNew).abs() < 0.005) continue;

        final paid = await db.rawQuery(
          'SELECT COALESCE(SUM(amount), 0) AS t FROM payments WHERE studentId = ? AND term = ? AND session = ?',
          [b['studentId'], term, session],
        );
        final total = (b['totalAmount'] as num?)?.toDouble() ?? 0;
        result.add({
          'billId': billId,
          'studentId': b['studentId'],
          'studentName': _studentName(b),
          'admissionNo': b['admissionNo'],
          'term': term,
          'session': session,
          'totalAmount': total,
          'newTotal': total + grantNow - grantNew,
          'grantNow': grantNow,
          'grantNew': grantNew,
          'paid': (paid.first['t'] as num?)?.toDouble() ?? 0,
        });
      }
    }
    result.sort((a, b) {
      final k = DatabaseHelper.termSortKey(a['term'], a['session'])
          .compareTo(DatabaseHelper.termSortKey(b['term'], b['session']));
      return k != 0 ? k : (a['studentName'] as String).compareTo(b['studentName'] as String);
    });
    return result;
  }

  /// Recalculates the grant rows on each bill. Returns how many bills changed.
  Future<int> applyGrantsToBills(List<int> billIds) async {
    final db = await database;
    int changed = 0;
    await db.transaction((txn) async {
      for (final id in billIds) {
        if (await applyGrantsToBillTxn(txn, id)) changed++;
      }
    });
    return changed;
  }

  /// Recalculates the grant rows of one bill inside [ex] (a Database or a
  /// Transaction). Bills with no grant before or after are left untouched.
  /// Returns true when the bill changed.
  Future<bool> applyGrantsToBillTxn(DatabaseExecutor ex, int billId) async {
    final oldRows = await ex.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS t, COUNT(*) AS c FROM student_fee_breakdown '
      'WHERE billId = ? AND grantEnrolmentId IS NOT NULL',
      [billId],
    );
    final oldCount = (oldRows.first['c'] as num?)?.toInt() ?? 0;
    final oldSum = (oldRows.first['t'] as num?)?.toDouble() ?? 0;

    final lines = await _computeGrantLines(ex, billId);
    if (oldCount == 0 && lines.isEmpty) return false;

    final newSum = lines.fold<double>(0, (s, l) => s + (l['amount'] as double));

    await ex.delete('student_fee_breakdown',
        where: 'billId = ? AND grantEnrolmentId IS NOT NULL', whereArgs: [billId]);
    for (final l in lines) {
      await ex.insert('student_fee_breakdown', {'billId': billId, ...l});
    }
    if ((newSum - oldSum).abs() >= 0.005) {
      await ex.rawUpdate(
        'UPDATE student_bills SET totalAmount = totalAmount + ? WHERE id = ?',
        [newSum - oldSum, billId],
      );
    }
    return true;
  }

  /// The grant rows a bill should carry, from its fee rows and the
  /// student's enrolments that are active in the bill's term.
  Future<List<Map<String, dynamic>>> _computeGrantLines(DatabaseExecutor ex, int billId) async {
    final billRows = await ex.query('student_bills', where: 'id = ?', whereArgs: [billId], limit: 1);
    if (billRows.isEmpty) return [];
    final bill = billRows.first;
    final term = (bill['term'] ?? '').toString();
    final session = (bill['session'] ?? '').toString();
    if (term.isEmpty || session.isEmpty) return [];
    final billKey = DatabaseHelper.termSortKey(term, session);

    final enrolments = await ex.rawQuery('''
      SELECT ge.id AS enrolmentId, ge.startTerm, ge.startSession, ge.endTerm, ge.endSession,
        gs.id AS schemeId, gs.name, gs.grantType, gs.value, gs.coverage, gs.feeNames, gs.maxPerTerm
      FROM grant_enrolments ge
      JOIN grant_schemes gs ON gs.id = ge.schemeId
      WHERE ge.studentId = ? AND gs.isActive = 1
      ORDER BY ge.id ASC
    ''', [bill['studentId']]);

    final active = enrolments.where((e) {
      final s = DatabaseHelper.termSortKey(e['startTerm'] as String, e['startSession'] as String);
      return s <= billKey && billKey <= _endKey(e['endTerm'], e['endSession']);
    }).toList();
    if (active.isEmpty) return [];

    final feeRows = await ex.rawQuery('''
      SELECT sfb.id, sfb.feeItemId, sfb.amount, sfb.label, fi.name AS feeItemName
      FROM student_fee_breakdown sfb
      LEFT JOIN fee_items fi ON fi.id = sfb.feeItemId
      WHERE sfb.billId = ? AND sfb.grantEnrolmentId IS NULL
      ORDER BY sfb.id ASC
    ''', [billId]);

    final fees = feeRows
        .where((r) => ((r['amount'] as num?)?.toDouble() ?? 0) > 0)
        .map((r) {
          final itemName = (r['feeItemName'] ?? '').toString().trim();
          final label = (r['label'] ?? '').toString().trim();
          return {
            'feeItemId': r['feeItemId'] as int? ?? 0,
            'name': itemName.isNotEmpty ? itemName : (label.isNotEmpty ? label : 'Fee'),
            'label': label,
            'remaining': (r['amount'] as num).toDouble(),
          };
        })
        .toList();

    final lines = <Map<String, dynamic>>[];
    for (final e in active) {
      final coverage = (e['coverage'] ?? 'all').toString();
      final names = decodeFeeNames(e['feeNames']).map(normalizeFeeName).toSet();

      bool covers(Map<String, dynamic> f) {
        if (coverage == 'all') return true;
        final match = names.contains(normalizeFeeName(f['name'] as String)) ||
            names.contains(normalizeFeeName(f['label'] as String));
        return coverage == 'only' ? match : !match;
      }

      final covered = fees.where((f) => covers(f) && (f['remaining'] as double) > 0).toList();
      final base = covered.fold<double>(0, (s, f) => s + (f['remaining'] as double));
      if (base <= 0) continue;

      final value = (e['value'] as num?)?.toDouble() ?? 0;
      double deduction;
      switch ((e['grantType'] ?? 'percent').toString()) {
        case 'full':
          deduction = base;
          break;
        case 'fixed':
          deduction = value;
          break;
        default:
          deduction = base * value.clamp(0, 100) / 100;
      }
      final cap = (e['maxPerTerm'] as num?)?.toDouble();
      if (cap != null && cap > 0 && deduction > cap) deduction = cap;
      if (deduction > base) deduction = base;
      deduction = _round2(deduction);
      if (deduction <= 0) continue;

      // Share the deduction across covered fees in proportion to what is left.
      double allocated = 0;
      for (int i = 0; i < covered.length; i++) {
        final f = covered[i];
        final remaining = f['remaining'] as double;
        double share = i == covered.length - 1
            ? deduction - allocated
            : _round2(deduction * remaining / base);
        if (share > remaining) share = remaining;
        if (share <= 0) continue;
        allocated += share;
        f['remaining'] = remaining - share;
        lines.add({
          'feeItemId': 0,
          'amount': -share,
          'label': 'Less: ${e['name']} – ${f['name']}',
          'grantEnrolmentId': e['enrolmentId'],
          'grantSchemeId': e['schemeId'],
          'grantFeeItemId': f['feeItemId'],
        });
      }
    }
    return lines;
  }

  // ----------------------------------------------------------------
  // REPORT
  // ----------------------------------------------------------------
  /// One row per grant line on bills of [term]/[session] (all terms when
  /// null): scheme, sponsor, student, class and the amount granted (positive).
  Future<List<Map<String, dynamic>>> getGrantReport({String? term, String? session}) async {
    final db = await database;
    final where = <String>['sfb.grantEnrolmentId IS NOT NULL'];
    final args = <dynamic>[];
    if (term != null && term.isNotEmpty) {
      where.add('b.term = ?');
      args.add(term);
    }
    if (session != null && session.isNotEmpty) {
      where.add('b.session = ?');
      args.add(session);
    }
    return db.rawQuery('''
      SELECT sfb.grantSchemeId AS schemeId, sfb.grantEnrolmentId AS enrolmentId,
        -sfb.amount AS amount, sfb.label, b.id AS billId, b.term, b.session, b.studentId,
        gs.name AS schemeName, gs.sponsorType, gs.sponsorName,
        s.surname, s.firstName, s.otherName, s.admissionNo,
        c.name AS className, a.name AS armName
      FROM student_fee_breakdown sfb
      JOIN student_bills b ON b.id = sfb.billId
      LEFT JOIN grant_schemes gs ON gs.id = sfb.grantSchemeId
      LEFT JOIN students s ON s.id = b.studentId
      LEFT JOIN classes c ON c.id = s.classId
      LEFT JOIN arms a ON a.id = s.armId
      WHERE ${where.join(' AND ')}
      ORDER BY gs.name COLLATE NOCASE, s.surname COLLATE NOCASE, s.firstName COLLATE NOCASE
    ''', args);
  }

  // ----------------------------------------------------------------
  // helpers
  // ----------------------------------------------------------------
  static int _endKey(dynamic endTerm, dynamic endSession) {
    if (endTerm == null || endSession == null) return 1 << 30;
    final t = endTerm.toString();
    final s = endSession.toString();
    if (t.isEmpty || s.isEmpty) return 1 << 30;
    return DatabaseHelper.termSortKey(t, s);
  }

  static double _round2(double v) => (v * 100).roundToDouble() / 100;

  static String _studentName(Map<String, dynamic> r) => [
        r['surname'],
        r['firstName'],
        r['otherName'],
      ].where((p) => p != null && p.toString().trim().isNotEmpty).join(' ');

  static Iterable<List<int>> _chunks(List<int> list, int size) sync* {
    for (int i = 0; i < list.length; i += size) {
      yield list.sublist(i, i + size > list.length ? list.length : i + size);
    }
  }
}
