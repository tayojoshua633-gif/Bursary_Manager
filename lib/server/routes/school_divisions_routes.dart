// lib/server/routes/school_divisions_routes.dart
// School divisions (Primary, JSS, SSS...) and their class allocations.
// Mounted at /api/divisions/ — ported from DSM's assessment setup routes.
import 'dart:convert';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import '../../db/database_helper.dart';

class SchoolDivisionsRoutes {
  final DatabaseHelper _db = DatabaseHelper();

  Response _json(Object? data) =>
      Response.ok(jsonEncode(data), headers: {'Content-Type': 'application/json'});

  Response _badRequest(String message) => Response(400,
      body: jsonEncode({'error': message}), headers: {'Content-Type': 'application/json'});

  Response _error(Object e) => Response.internalServerError(
      body: jsonEncode({'error': '$e'}), headers: {'Content-Type': 'application/json'});

  Router get router {
    final router = Router();

    router.get('/', (Request request) async {
      try {
        return _json(await _db.getAllSchoolDivisions());
      } catch (e) {
        return _error(e);
      }
    });

    router.post('/', (Request request) async {
      try {
        final data = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
        final id = await _db.insertSchoolDivision(data);
        return _json({'success': true, 'id': id});
      } catch (e) {
        return _error(e);
      }
    });

    // Literal paths before parameterized ones
    router.post('/restore-defaults', (Request request) async {
      try {
        await _db.restoreDefaultDivisions();
        return _json({'success': true});
      } catch (e) {
        return _error(e);
      }
    });

    router.get('/by-class/<classId>', (Request request, String classId) async {
      try {
        final id = int.tryParse(classId);
        if (id == null) return _badRequest('Invalid class ID');
        return _json(await _db.getDivisionByClass(id));
      } catch (e) {
        return _error(e);
      }
    });

    router.put('/<id>', (Request request, String id) async {
      try {
        final divisionId = int.tryParse(id);
        if (divisionId == null) return _badRequest('Invalid division ID');
        final data = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
        await _db.updateSchoolDivision(divisionId, data);
        return _json({'success': true});
      } catch (e) {
        return _error(e);
      }
    });

    router.delete('/<id>', (Request request, String id) async {
      try {
        final divisionId = int.tryParse(id);
        if (divisionId == null) return _badRequest('Invalid division ID');
        await _db.deleteSchoolDivision(divisionId);
        return _json({'success': true});
      } catch (e) {
        return _error(e);
      }
    });

    router.get('/<divisionId>/classes', (Request request, String divisionId) async {
      try {
        final id = int.tryParse(divisionId);
        if (id == null) return _badRequest('Invalid division ID');
        return _json(await _db.getClassesByDivision(id));
      } catch (e) {
        return _error(e);
      }
    });

    router.post('/<divisionId>/classes', (Request request, String divisionId) async {
      try {
        final id = int.tryParse(divisionId);
        if (id == null) return _badRequest('Invalid division ID');
        final body = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
        await _db.setDivisionClasses(id, List<int>.from(body['classIds'] ?? const []));
        return _json({'success': true});
      } catch (e) {
        return _error(e);
      }
    });

    return router;
  }
}
