// lib/utils/bill_lines.dart
// Splits a bill's breakdown rows into fee lines and grant lines for display.
//
// The database keeps one grant row per covered fee ("Less: Staff Child –
// Tuition", marked by grantEnrolmentId) so the Fee Tracker knows which fee a
// grant reduces. On bills and screens the grant is shown below the Current
// Term Bill, like Previous Balance, as ONE line for all grants together:
//
//   Current Term Bill                    ₦135,000.00   (fees only)
//   Less: Staff Child                    −₦50,000.00   (one grant: its name)
//   Previous Credit                      −₦15,000.00
//   Grand Total                           ₦70,000.00
//
// With two or more grants the line reads "Less: Grants (2)" and is their
// total. Which grant covers which fee is on the Beneficiaries page and in
// the Grants Report.

class BillLines {
  BillLines._();

  static bool isGrant(Map<String, dynamic> row) => row['grantEnrolmentId'] != null;

  /// The bill's real fee lines (grant rows left out).
  static List<Map<String, dynamic>> fees(Iterable<Map<String, dynamic>> rows) =>
      rows.where((r) => !isGrant(r)).toList();

  /// The bill's grants as a single line (empty list when there are none):
  /// {'label': 'Less: Staff Child', 'amount': -50000.0} for one grant, or
  /// {'label': 'Less: Grants (2)', 'amount': -78000.0} for several.
  static List<Map<String, dynamic>> grants(Iterable<Map<String, dynamic>> rows) {
    final schemes = <Object, String>{};
    var amount = 0.0;
    for (final r in rows) {
      if (!isGrant(r)) continue;
      final raw = (r['label'] ?? r['savedLabel'] ?? r['feeName'] ?? r['name'] ?? '').toString();
      var text = raw.startsWith('Less: ') ? raw.substring(6) : raw;
      final dash = text.lastIndexOf(' – ');
      if (dash > 0) text = text.substring(0, dash);
      schemes.putIfAbsent(r['grantEnrolmentId'] as Object, () => text.trim().isEmpty ? 'Grant' : text.trim());
      amount += (r['amount'] as num?)?.toDouble() ?? 0;
    }
    if (schemes.isEmpty) return [];
    final label = schemes.length == 1 ? 'Less: ${schemes.values.single}' : 'Less: Grants (${schemes.length})';
    return [<String, dynamic>{'label': label, 'amount': amount}];
  }

  /// Fee lines followed by the grants line, for simple lists (thermal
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
