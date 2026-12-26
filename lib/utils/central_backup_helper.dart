// lib/utils/central_backup_helper.dart
import 'dart:async';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../db/database_helper.dart';
import 'backup_progress.dart';
import 'db_snapshot_helper.dart';
import 'license_helper.dart';
import 'school_sync_registry.dart';

/// Pushes a copy of every backup to Tysolutions' central server. Purposes:
/// (1) support can look at a school's data without asking for a file
/// manually, and (2) it's the source Read-Only devices sync from — see
/// SchoolSyncClient.
///
/// Best-effort only — every failure is swallowed so this never blocks or
/// breaks whatever local operation triggered it.
class CentralBackupHelper {
  /// Shared by every client of the central backup API (uploads and the
  /// sync-key endpoints alike) so the host isn't duplicated per file.
  static const String apiBaseUrl = 'https://backups.tysolutions.com.ng/api';
  static const String _uploadUrl = '$apiBaseUrl/upload.php';

  // Proves the request came from this app, not a random visitor — shared by
  // every install, not a per-school secret. Must match config.php's
  // api_secret on the server. Exposed publicly so SyncKeyClient and
  // SchoolSyncClient can reuse it instead of duplicating the literal.
  static const String apiSecret = '571c6607bdc5f6c575d56e950c5ad844dae36bd922d81777bcb54472742a0f2e';
  static const String _apiSecret = apiSecret;

  /// Uploads [filePath] to the central backup server for the currently
  /// active license. Returns true only on a confirmed 200 from the server.
  /// Thin wrapper over [_uploadBackupWithReason] for callers that only need
  /// the bool (fire-and-forget call sites).
  static Future<bool> uploadBackup(String filePath) async =>
      (await _uploadBackupWithReason(filePath))['success'] as bool;

  // ── Last upload outcome (shown on the Online Backup screen) ──────────────
  static const String _lastSuccessAtPref = 'central_upload_last_at';
  static const String _lastAttemptAtPref = 'central_upload_last_attempt_at';
  static const String _lastErrorPref = 'central_upload_last_error';

  /// Bumped after every upload attempt so an open screen can refresh its
  /// central-backup status without polling.
  static final ValueNotifier<int> uploadEvent = ValueNotifier<int>(0);

  /// Last upload outcome — uploads run silently in the background, so
  /// without this a failing one goes unnoticed. `lastError` is null when
  /// the most recent attempt succeeded.
  static Future<({DateTime? lastSuccessAt, DateTime? lastAttemptAt, String? lastError})>
      getStatus() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      lastSuccessAt: DateTime.tryParse(prefs.getString(_lastSuccessAtPref) ?? ''),
      lastAttemptAt: DateTime.tryParse(prefs.getString(_lastAttemptAtPref) ?? ''),
      lastError: prefs.getString(_lastErrorPref),
    );
  }

  /// Start time of the newest upload that succeeded in this session. An
  /// older upload that finishes later (uploads can overlap) must not
  /// overwrite that success with its own failure — the server already has
  /// newer data.
  static DateTime? _newestSuccessStart;

  static Future<void> _recordAttempt(DateTime startedAt, {String? error}) async {
    if (_newestSuccessStart != null && startedAt.isBefore(_newestSuccessStart!)) {
      return;
    }
    if (error == null) _newestSuccessStart = startedAt;
    try {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().toIso8601String();
      await prefs.setString(_lastAttemptAtPref, now);
      if (error == null) {
        await prefs.setString(_lastSuccessAtPref, now);
        await prefs.remove(_lastErrorPref);
      } else {
        await prefs.setString(_lastErrorPref, error);
      }
    } catch (_) {}
    uploadEvent.value++;
  }

  /// Same upload, but returns *why* it failed instead of collapsing every
  /// cause into a bare `false`. Used by [triggerAutoUpload] so a user-facing
  /// "Sync Now" button can show the real reason instead of a generic
  /// "check your internet connection" for every possible failure.
  /// Also records the outcome for [getStatus].
  static Future<Map<String, dynamic>> _uploadBackupWithReason(String filePath,
      {DateTime? startedAt}) async {
    final start = startedAt ?? DateTime.now();
    final result = await _uploadBackupOnce(filePath);
    await _recordAttempt(start,
        error: result['success'] == true ? null : '${result['message']}');
    return result;
  }

  /// Reports into [BackupProgressTracker.central] while uploading.
  static Future<Map<String, dynamic>> _uploadBackupOnce(String filePath) async {
    final client = http.Client();
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        debugPrint('[CentralBackup] aborted: file does not exist: $filePath');
        return {'success': false, 'message': 'Backup file not found on this device.'};
      }

      final license = await DatabaseHelper().getActiveLicense();
      final licenseKey = license?['licenseKey'] as String?;
      if (licenseKey == null || licenseKey.isEmpty) {
        debugPrint('[CentralBackup] aborted: no active license found');
        return {'success': false, 'message': 'No active license found on this device.'};
      }

      final schoolName = (license?['schoolName'] as String?) ?? '';
      final schoolCode = (license?['schoolCode'] as String?) ?? '';
      final licenseExpiry = license?['expiryDate'] as String?;
      final deviceId = await LicenseHelper.getDeviceId();
      final stats = await _gatherSchoolStats();
      final appVersion = await _getAppVersion();
      final fileBytes = await file.readAsBytes();

      final request = http.MultipartRequest('POST', Uri.parse(_uploadUrl))
        ..headers['X-Api-Secret'] = _apiSecret
        ..fields['product'] = 'BM'
        ..fields['license_key'] = licenseKey
        ..fields['school_code'] = schoolCode
        ..fields['entity_name'] = schoolName
        ..fields['device_id'] = deviceId
        ..fields['app_version'] = appVersion
        ..fields['real_entity_name'] = stats.realSchoolName ?? ''
        ..fields['entity_address'] = stats.address ?? ''
        ..fields['entity_phone'] = stats.phone ?? ''
        ..fields['entity_email'] = stats.email ?? ''
        ..fields['active_students'] = stats.activeStudents.toString()
        ..fields['active_staff'] = stats.activeStaff.toString()
        ..fields['license_expiry'] = licenseExpiry ?? ''
        // Sent in pieces so the Online Backup screen can show how far it got.
        ..files.add(http.MultipartFile(
          'backup',
          BackupProgressTracker.countedUpload(fileBytes, BackupProgressTracker.central),
          fileBytes.length,
          filename: p.basename(filePath),
        ));

      // On timeout the client is closed (finally), which really stops the
      // upload — a bare .timeout() only stopped waiting while it carried on.
      final streamedResponse =
          await client.send(request).timeout(_uploadTimeout(fileBytes.length));
      if (streamedResponse.statusCode != 200) {
        final body = await streamedResponse.stream.bytesToString();
        debugPrint('[CentralBackup] server rejected upload: HTTP ${streamedResponse.statusCode} — $body');
        return {
          'success': false,
          'message': 'Server rejected the upload (HTTP ${streamedResponse.statusCode}).',
        };
      }
      debugPrint('[CentralBackup] upload succeeded for license $licenseKey');
      return {'success': true, 'message': 'Synced to central backup.'};
    } on TimeoutException {
      debugPrint('[CentralBackup] upload timed out');
      return {'success': false, 'message': 'Upload timed out — connection may be too slow.'};
    } on SocketException catch (e) {
      debugPrint('[CentralBackup] upload socket error: $e');
      return {'success': false, 'message': 'No internet connection.'};
    } catch (e, st) {
      debugPrint('[CentralBackup] upload threw: $e');
      debugPrint('$st');
      return {'success': false, 'message': 'Upload failed: $e'};
    } finally {
      client.close();
      BackupProgressTracker.central.value = null;
    }
  }

  /// How long an upload may take before it is given up: a minute for the
  /// server to answer, plus time to send the file at a slow ~25 KB/s. A
  /// fixed 30 s limit "timed out" larger databases on slow connections.
  static Duration _uploadTimeout(int bytes) =>
      Duration(seconds: 60 + bytes ~/ (25 * 1024));

  /// Silent background push. Safe to call after any significant DB write.
  /// Never runs on a Read-Only device — its active database may be a
  /// linked school's cached copy, not this device's own data, and pushing
  /// that would misattribute someone else's edits to the wrong subscriber.
  /// Returns `{success, message}` — see [_uploadBackupWithReason].
  static Future<Map<String, dynamic>> triggerAutoUpload() async {
    if (await SchoolSyncRegistry.isReadOnlyMode()) {
      return {'success': false, 'message': 'This device is in Read-Only mode.'};
    }
    final startedAt = DateTime.now();
    if (!await hasInternetConnection()) {
      debugPrint('[CentralBackup] aborted: no network interface active');
      const message = 'No internet connection detected on this device.';
      await _recordAttempt(startedAt, error: message);
      return {'success': false, 'message': message};
    }

    try {
      BackupProgressTracker.central.value =
          const BackupProgress(BackupStage.preparing);
      final database = await DatabaseHelper().database;

      final dir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final tempPath = p.join(dir.path, 'central_upload_$ts.db');

      // VACUUM INTO writes a complete, consistent snapshot of the database
      // in one atomic step, regardless of any pending WAL activity. This
      // replaces a checkpoint-then-raw-file-copy approach that could
      // silently upload an incomplete snapshot (missing very recent writes)
      // whenever the WAL checkpoint didn't fully complete — e.g. because
      // something else briefly had the database open at that moment. That
      // was the root cause of data appearing to "disappear" on Read-Only
      // devices until a later sync happened to catch a fully-checkpointed
      // copy. VACUUM INTO errors if the target file already exists, but
      // tempPath is freshly timestamped each call so that never collides.
      await snapshotDatabaseTo(database, tempPath);

      final result = await _uploadBackupWithReason(tempPath, startedAt: startedAt);
      try {
        File(tempPath).deleteSync();
      } catch (_) {}
      return result;
    } catch (e) {
      BackupProgressTracker.central.value = null;
      debugPrint('[CentralBackup] auto-upload threw: $e');
      final message = 'Sync failed: $e';
      await _recordAttempt(startedAt, error: message);
      return {'success': false, 'message': message};
    }
  }

  static Future<bool> hasInternetConnection() async {
    try {
      final results = await Connectivity().checkConnectivity();
      return results.any((r) => r != ConnectivityResult.none);
    } catch (_) {
      return false;
    }
  }

  static Future<String> _getAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return '${info.version}+${info.buildNumber}';
    } catch (_) {
      return '';
    }
  }

  /// Pulls a quick snapshot of the school's current data for display on the
  /// support admin panel. Best-effort — any failure just leaves fields blank.
  static Future<_SchoolStats> _gatherSchoolStats() async {
    String? realSchoolName;
    String? address;
    String? phone;
    String? email;
    int activeStudents = 0;
    int activeStaff = 0;

    try {
      final database = await DatabaseHelper().database;

      final profileRows = await database.query('school_profile', limit: 1);
      if (profileRows.isNotEmpty) {
        final profile = profileRows.first;
        realSchoolName = profile['name'] as String?;
        address = profile['address'] as String?;
        phone = profile['phone'] as String?;
        email = profile['email'] as String?;
      }

      final studentsResult = await database.rawQuery(
        'SELECT COUNT(*) AS cnt FROM students WHERE isActive = 1',
      );
      activeStudents = Sqflite.firstIntValue(studentsResult) ?? 0;

      final staffResult = await database.rawQuery(
        'SELECT COUNT(*) AS cnt FROM staff WHERE isActive = 1',
      );
      activeStaff = Sqflite.firstIntValue(staffResult) ?? 0;
    } catch (_) {
      // Non-fatal — the upload still proceeds with whatever was gathered.
    }

    return _SchoolStats(
      realSchoolName: realSchoolName,
      address: address,
      phone: phone,
      email: email,
      activeStudents: activeStudents,
      activeStaff: activeStaff,
    );
  }
}

class _SchoolStats {
  final String? realSchoolName;
  final String? address;
  final String? phone;
  final String? email;
  final int activeStudents;
  final int activeStaff;

  const _SchoolStats({
    required this.realSchoolName,
    required this.address,
    required this.phone,
    required this.email,
    required this.activeStudents,
    required this.activeStaff,
  });
}
