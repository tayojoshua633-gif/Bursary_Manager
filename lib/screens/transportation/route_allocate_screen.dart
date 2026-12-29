import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../data/database_helper_wrapper.dart';

/// Puts a student on a route (or takes them off). A student stays on their
/// route every term until removed, and each bill gets their fare.
class RouteAllocateScreen extends StatefulWidget {
  final int studentId;
  final String studentName;
  final String term;
  final String session;

  const RouteAllocateScreen({
    super.key,
    required this.studentId,
    required this.studentName,
    required this.term,
    required this.session,
  });

  @override
  State<RouteAllocateScreen> createState() => _RouteAllocateScreenState();
}

class _RouteAllocateScreenState extends State<RouteAllocateScreen> {
  final DatabaseHelperWrapper _db = DatabaseHelperWrapper();
  final _currency = NumberFormat.currency(locale: 'en_NG', symbol: '₦');
  final _fareCtrl = TextEditingController();

  bool _loading = true;
  bool _saving = false;
  List<Map<String, dynamic>> _routes = [];
  Map<String, dynamic>? _currentAllocation;
  int? _selectedRouteId;

  /// On a route now (not just a charge from an earlier term).
  bool get _onRoute => _currentAllocation?['standing'] == true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _fareCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);

    _routes = await _db.getTransportRoutes(includeInactive: true);
    _currentAllocation = await _db.getStudentTransportAllocation(
      widget.studentId,
      widget.term,
      widget.session,
    );
    _selectedRouteId = _onRoute ? _currentAllocation!['routeId'] as int? : null;
    final customFare = _onRoute ? (_currentAllocation!['customFare'] as num?) : null;
    _fareCtrl.text = customFare == null ? '' : _plain(customFare);

    if (mounted) setState(() => _loading = false);
  }

  String _plain(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  Map<String, dynamic>? get _selectedRoute {
    for (final r in _routes) {
      if (r['id'] == _selectedRouteId) return r;
    }
    return null;
  }

  /// Routes to choose from: switched-on routes, plus the student's current
  /// route even if it has been switched off.
  List<Map<String, dynamic>> get _choices => _routes
      .where((r) => r['isActive'] == 1 || (_onRoute && r['id'] == _currentAllocation!['routeId']))
      .toList();

  String _friendlyError(Object e) {
    final msg = e.toString();
    for (final prefix in ['Exception: ', 'Bad state: ']) {
      if (msg.startsWith(prefix)) return msg.substring(prefix.length);
    }
    return msg;
  }

  Future<void> _save() async {
    if (_selectedRouteId == null) {
      if (_onRoute) await _remove();
      return;
    }

    final fareText = _fareCtrl.text.trim().replaceAll(',', '');
    double? fare;
    if (fareText.isNotEmpty) {
      fare = double.tryParse(fareText);
      if (fare == null || fare < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a valid fare, or leave it empty to use the route\'s fare.')),
        );
        return;
      }
    }

    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final billsUpdated = await _db.allocateStudentToRoute(
        studentId: widget.studentId,
        routeId: _selectedRouteId!,
        term: widget.term,
        session: widget.session,
        fare: fare,
      );
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(billsUpdated > 0
            ? 'Route saved. The transport fare is on the ${widget.term} bill and will be on every new bill.'
            : 'Route saved. The transport fare will be added when the bill is generated.'),
      ));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(_friendlyError(e))));
    }
  }

  Future<void> _remove() async {
    final routeName = _currentAllocation?['routeName'] ?? 'the route';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove from Route?'),
        content: Text(
          'Take ${widget.studentName} off "$routeName"?\n\n'
          'The transport fare comes off the ${widget.term}, ${widget.session} bill and any later bill. '
          'Earlier terms keep what they were charged.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _db.removeStudentFromRoute(widget.studentId, widget.term, widget.session);
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Removed from the route. The transport fare is off the bill.')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(_friendlyError(e))));
    }
  }

  Widget _currentCard() {
    final a = _currentAllocation!;
    final ownFare = a['customFare'] != null;
    final routeOff = a['routeActive'] != null && a['routeActive'] != 1;
    return Card(
      color: Colors.teal.shade50,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.directions_bus, color: Colors.teal.shade700),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'On "${a['routeName']}" since ${a['startTerm']}, ${a['startSession']}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Fare: ${_currency.format(a['fare'] ?? 0)}'
                    '${ownFare ? ' (own fare; route fare ${_currency.format(a['routeFare'] ?? 0)})' : ' (route fare)'}',
                  ),
                  if (a['chargedOnBill'] == true)
                    Text('${widget.term} bill: ${_currency.format(a['fareCharged'] ?? 0)}'),
                  if (routeOff)
                    Text(
                      'This route is switched off, so new bills don\'t get the fare.',
                      style: TextStyle(color: Colors.orange.shade900),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = _selectedRoute;
    return Scaffold(
      appBar: AppBar(title: Text('Allocate Route — ${widget.studentName}')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('From ${widget.term}, ${widget.session}', style: const TextStyle(color: Colors.grey)),
                const SizedBox(height: 4),
                Text(
                  'The student stays on the route every term until removed, '
                  'and each bill gets the Transportation fare.',
                  style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
                ),
                const SizedBox(height: 16),
                if (_onRoute) _currentCard(),
                const SizedBox(height: 16),
                DropdownButtonFormField<int?>(
                  initialValue: _selectedRouteId,
                  decoration: const InputDecoration(
                    labelText: 'Route',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('-- Not Assigned --')),
                    ..._choices.map((r) => DropdownMenuItem<int?>(
                          value: r['id'] as int,
                          child: Text(
                            '${r['name']} (${_currency.format(r['fare'] ?? 0)})'
                            '${r['isActive'] == 1 ? '' : ' (switched off)'}',
                          ),
                        )),
                  ],
                  onChanged: (v) => setState(() => _selectedRouteId = v),
                ),
                if (route != null) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: _fareCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                    decoration: InputDecoration(
                      labelText: 'Fare for this student (optional)',
                      prefixText: '₦',
                      helperText: 'Leave empty to use the route\'s fare (${_currency.format(route['fare'] ?? 0)}). '
                          'An amount here is used every term.',
                      helperMaxLines: 2,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                Row(
                  children: [
                    if (_onRoute)
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving ? null : _remove,
                          style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                          child: const Text('Remove'),
                        ),
                      ),
                    if (_onRoute) const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _saving ? null : _save,
                        child: Text(_saving ? 'Saving...' : 'Save'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
