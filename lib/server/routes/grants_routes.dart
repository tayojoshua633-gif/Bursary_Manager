// lib/server/routes/grants_routes.dart
// Grants & Scholarships: schemes, enrolments, bill preview/apply, report.
// Mounted at /api/grants/
import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import '../../db/database_helper.dart';
import '../../db/grants_db.dart';

class GrantsRoutes {
  final DatabaseHelper _db = DatabaseHelper();

  Response _json(Object? data) =>
      Response.ok(jsonEncode(data), headers: {'Content-Type': 'application/json'});

  Response _badRequest(String message) => Response(400,
      body: jsonEncode({'error': message}), headers: {'Content-Type': 'application/json'});

  Response _error(Object e) => Response.internalServerError(
      body: jsonEncode({'error': '$e'}), headers: {'Content-Type': 'application/json'});

  Future<Map<String, dynamic>> _body(Request request) async {
    final raw = await request.readAsString();
    if (raw.trim().isEmpty) return {};
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  List<int> _ints(dynamic list) =>
      (list as List? ?? []).map((e) => (e as num).toInt()).toList();

  Router get router {
    final router = Router();

    // ---- schemes ----
    router.get('/schemes', (Request request) async {
      try {
        final activeOnly = request.url.queryParameters['activeOnly'] == '1';
        return _json(await _db.getGrantSchemes(activeOnly: activeOnly));
      } catch (e) {
        return _error(e);
      }
    });

    router.post('/schemes', (Request request) async {
      try {
        final id = await _db.insertGrantScheme(await _body(request));
        return _json({'success': true, 'id': id});
      } catch (e) {
        return _error(e);
      }
    });

    router.put('/schemes/<id>', (Request request, String id) async {
      try {
        final schemeId = int.tryParse(id);
        if (schemeId == null) return _badRequest('Invalid scheme ID');
        await _db.updateGrantScheme(schemeId, await _body(request));
        return _json({'success': true});
      } catch (e) {
        return _error(e);
      }
    });

    router.delete('/schemes/<id>', (Request request, String id) async {
      try {
        final schemeId = int.tryParse(id);
        if (schemeId == null) return _badRequest('Invalid scheme ID');
        await _db.deleteGrantScheme(schemeId);
        return _json({'success': true});
      } on StateError catch (e) {
        return _badRequest(e.message);
      } catch (e) {
        return _error(e);
      }
    });

    // ---- enrolments ----
    router.post('/enrolments/list', (Request request) async {
      try {
        final b = await _body(request);
        return _json(await _db.getGrantEnrolments(
          schemeId: (b['schemeId'] as num?)?.toInt(),
          studentId: (b['studentId'] as num?)?.toInt(),
        ));
      } catch (e) {
        return _error(e);
      }
    });

    router.post('/enrolments', (Request request) async {
      try {
        final b = await _body(request);
        final rows = (b['rows'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        return _json(await _db.insertGrantEnrolments(rows));
      } catch (e) {
        return _error(e);
      }
    });

    router.put('/enrolments/<id>', (Request request, String id) async {
      try {
        final enrolmentId = int.tryParse(id);
        if (enrolmentId == null) return _badRequest('Invalid enrolment ID');
        final b = await _body(request);
        await _db.updateGrantEnrolment(
          enrolmentId,
          Map<String, dynamic>.from(b['data'] as Map? ?? {}),
          action: b['action'] as String?,
          by: b['by'] as String?,
        );
        return _json({'success': true});
      } catch (e) {
        return _error(e);
      }
    });

    router.delete('/enrolments/<id>', (Request request, String id) async {
      try {
        final enrolmentId = int.tryParse(id);
        if (enrolmentId == null) return _badRequest('Invalid enrolment ID');
        await _db.deleteGrantEnrolment(enrolmentId);
        return _json({'success': true});
      } catch (e) {
        return _error(e);
      }
    });

    // ---- bills ----
    router.post('/preview', (Request request) async {
      try {
        final b = await _body(request);
        return _json(await _db.previewGrantChanges(
          _ints(b['studentIds']),
          fromTerm: b['fromTerm'] as String?,
          fromSession: b['fromSession'] as String?,
        ));
      } catch (e) {
        return _error(e);
      }
    });

    router.post('/apply', (Request request) async {
      try {
        final b = await _body(request);
        final changed = await _db.applyGrantsToBills(_ints(b['billIds']));
        return _json({'success': true, 'changed': changed});
      } catch (e) {
        return _error(e);
      }
    });

    router.post('/report', (Request request) async {
      try {
        final b = await _body(request);
        return _json(await _db.getGrantReport(
          term: b['term'] as String?,
          session: b['session'] as String?,
        ));
      } catch (e) {
        return _error(e);
      }
    });

    return router;
  }
}
