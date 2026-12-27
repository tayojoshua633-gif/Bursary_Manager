// lib/utils/bill_lines.dart
// Splits a bill's breakdown rows into fee lines and grant lines for display.
//
// The database keeps one grant row per covered fee ("Less: Staff Child –
// Tuition", marked by grantEnrolmentId) so the Fee Tracker knows which fee a
// grant reduces. On bills and screens the grant is shown below the Current
// Term Bill, like Previous Balance, as ONE line per grant:
//
//   Current Term Bill                    ₦135,000.00   (fees only)
//   Less: Staff Child (Tuition)          −₦50,000.00
//   Previous Credit                      −₦15,000.00
//   Grand Total                           ₦70,000.00

class BillLines {
  BillLines._();

  static bool isGrant(Map<String, dynamic> row) => row['grantEnrolmentId'] != null;

  /// The bill's real fee lines (grant rows left out).
  static List<Map<String, dynamic>> fees(Iterable<Map<String, dynamic>> rows) =>
      rows.where((r) => !isGrant(r)).toList();

  /// One line per grant on the bill: {'label': 'Less: Staff Child (Tuition)',
  /// 'amount': -50000.0}. Amounts are negative. Order follows the bill.
  static List<Map<String, dynamic>> grants(Iterable<Map<String, dynamic>> rows) {
    final groups = <Object, _Grant>{};
    for (final r in rows) {
      if (!isGrant(r)) continue;
      final raw = (r['label'] ?? r['savedLabel'] ?? r['feeName'] ?? r['name'] ?? '').toString();
      final g = groups.putIfAbsent(r['grantEnrolmentId'] as Object, () => _Grant());
      var text = raw.startsWith('Less: ') ? raw.substring(6) : raw;
      final dash = text.lastIndexOf(' – ');
      if (dash > 0) {
        g.fees.add(text.substring(dash + 3).trim());
        text = text.substring(0, dash);
      }
      g.scheme ??= text.trim().isEmpty ? 'Grant' : text.trim();
      g.amount += (r['amount'] as num?)?.toDouble() ?? 0;
    }
    return groups.values.map((g) {
      final fees = g.fees.toSet().toList();
      final which = fees.isEmpty
          ? ''
          : fees.length <= 3
              ? ' (${fees.join(', ')})'
              : ' (${fees.length} fees)';
      return <String, dynamic>{'label': 'Less: ${g.scheme}$which', 'amount': g.amount};
    }).toList();
  }

  /// Fee lines followed by one line per grant, for simple lists (thermal
  /// prints, comparisons). Grant lines carry their label under [nameKey] and
  /// 'isGrant': true.
  static List<Map<String, dynamic>> feesThenGrants(Iterable<Map<String, dynamic>> rows,
          {String nameKey = 'feeName'}) =>
      [
        ...fees(rows),
        for (final g in grants(rows)) {nameKey: g['label'], 'amount': g['amount'], 'isGrant': true},
      ];

  /// Sum of the lines' amounts (negative for grant lines).
  static double total(Iterable<Map<String, dynamic>> lines) =>
      lines.fold(0.0, (s, l) => s + ((l['amount'] as num?)?.toDouble() ?? 0));
}

class _Grant {
  String? scheme;
  final List<String> fees = [];
  double amount = 0;
}
