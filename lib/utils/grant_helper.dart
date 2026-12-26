// lib/utils/grant_helper.dart
// Shared helpers for the Grants & Scholarships pages: term arithmetic,
// durations, enrolment status, scheme descriptions and the "update these
// bills?" preview dialog.
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/database_helper_wrapper.dart';
import '../db/database_helper.dart';
import '../db/grants_db.dart';

class TermRef {
  final String term;
  final String session;
  const TermRef(this.term, this.session);

  int get key => DatabaseHelper.termSortKey(term, session);

  static TermRef fromKey(int key) {
    final year = key ~/ 3;
    return TermRef(grantTermNames[key % 3], '$year/${year + 1}');
  }

  /// The term [n] terms after this one (n may be negative).
  TermRef plus(int n) => fromKey(key + n);

  /// 3rd Term of this term's session.
  TermRef get endOfSession => fromKey((key ~/ 3) * 3 + 2);

  @override
  String toString() => '$term $session';
}

class GrantHelper {
  static final NumberFormat _money = NumberFormat('#,##0.00');
  static String money(num v) => '₦${_money.format(v)}';

  static const Map<String, String> durations = {
    'until_removed': 'Until removed',
    '1_term': '1 term',
    'rest_of_session': 'Rest of this session',
    '1_session': '1 session (3 terms)',
    '2_sessions': '2 sessions (6 terms)',
    'custom': 'Custom end term',
  };

  /// End term for [duration] starting at [start]; null means "until removed".
  static TermRef? endFor(String duration, TermRef start, {TermRef? custom}) {
    switch (duration) {
      case '1_term':
        return start;
      case 'rest_of_session':
        return start.endOfSession;
      case '1_session':
        return start.plus(2);
      case '2_sessions':
        return start.plus(5);
      case 'custom':
        return custom;
      default:
        return null;
    }
  }

  static String sponsorLabel(Map<String, dynamic> s) {
    if ((s['sponsorType'] ?? 'school') == 'school') return 'School';
    final name = (s['sponsorName'] ?? '').toString().trim();
    return name.isEmpty ? 'Outside sponsor' : name;
  }

  static List<String> feeNames(Map<String, dynamic> s) => decodeFeeNames(s['feeNames']);

  /// e.g. "50% off · Tuition only" / "₦50,000.00 off · all fees except Uniform"
  static String describe(Map<String, dynamic> s) {
    final value = (s['value'] as num?)?.toDouble() ?? 0;
    final amount = switch ((s['grantType'] ?? 'percent').toString()) {
      'full' => 'Full waiver',
      'fixed' => '${money(value)} off',
      _ => '${value % 1 == 0 ? value.toStringAsFixed(0) : value.toString()}% off',
    };
    final names = feeNames(s);
    final cover = switch ((s['coverage'] ?? 'all').toString()) {
      'only' => names.isEmpty ? 'no fees chosen' : '${names.join(', ')} only',
      'except' => names.isEmpty ? 'all fees' : 'all fees except ${names.join(', ')}',
      _ => 'all fees',
    };
    final cap = (s['maxPerTerm'] as num?)?.toDouble();
    return '$amount · $cover${cap != null && cap > 0 ? ' · max ${money(cap)}/term' : ''}';
  }

  static String studentName(Map<String, dynamic> r) => [r['surname'], r['firstName'], r['otherName']]
      .where((p) => p != null && p.toString().trim().isNotEmpty)
      .join(' ');

  static TermRef startOf(Map<String, dynamic> e) =>
      TermRef(e['startTerm'] as String, e['startSession'] as String);

  static TermRef? endOf(Map<String, dynamic> e) {
    final t = e['endTerm'] as String?;
    final s = e['endSession'] as String?;
    if (t == null || s == null || t.isEmpty || s.isEmpty) return null;
    return TermRef(t, s);
  }

  static String period(Map<String, dynamic> e) {
    final end = endOf(e);
    return '${startOf(e)} → ${end == null ? 'Until removed' : end.toString()}';
  }

  /// Active / Ending this term / Ended / Starts later / Scheme off
  static (String, Color) status(Map<String, dynamic> e, TermRef current) {
    if ((e['schemeActive'] ?? 1) == 0) return ('Scheme off', Colors.grey);
    final start = startOf(e).key;
    final end = endOf(e)?.key;
    if (current.key < start) return ('Starts later', Colors.blue);
    if (end != null && current.key > end) return ('Ended', Colors.grey);
    if (end != null && current.key == end) return ('Ending this term', Colors.orange);
    return ('Active', Colors.green);
  }

  /// Shows which bills would change for [studentIds] (from [from] onwards,
  /// or all terms when null) and applies on confirmation. Returns the number
  /// of bills updated (0 when nothing changed or the user said "Not now").
  static Future<int> reviewAndApply(
    BuildContext context, {
    required List<int> studentIds,
    TermRef? from,
    String title = 'Update bills?',
  }) async {
    final db = DatabaseHelperWrapper();
    final messenger = ScaffoldMessenger.of(context);
    final preview = await db.previewGrantChanges(
      studentIds,
      fromTerm: from?.term,
      fromSession: from?.session,
    );
    if (preview.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('No existing bills need updating.')));
      return 0;
    }
    if (!context.mounted) return 0;

    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${preview.length} existing bill(s) will change. '
                'Bills generated later get the grant automatically.',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: preview.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final p = preview[i];
                    final total = (p['totalAmount'] as num).toDouble();
                    final newTotal = (p['newTotal'] as num).toDouble();
                    final paid = (p['paid'] as num).toDouble();
                    final credit = paid - newTotal;
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${p['studentName']}  •  ${p['term']} ${p['session']}'),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${money(total)} → ${money(newTotal)}'
                              '  (${newTotal < total ? '−' : '+'}${money((total - newTotal).abs())})'),
                          if (paid > 0 && credit > 0.005)
                            Text(
                              'Already paid ${money(paid)}: leaves ${money(credit)} credit',
                              style: const TextStyle(color: Colors.orange),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Update ${preview.length} bill(s)'),
          ),
        ],
      ),
    );
    if (apply != true) return 0;

    final changed = await db.applyGrantsToBills(preview.map((p) => p['billId'] as int).toList());
    messenger.showSnackBar(SnackBar(
      content: Text('$changed bill(s) updated'),
      backgroundColor: Colors.green,
    ));
    return changed;
  }
}
