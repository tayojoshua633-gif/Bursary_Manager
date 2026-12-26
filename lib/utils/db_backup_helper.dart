import 'dart:async';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'backup_progress.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import '../db/database_helper.dart';
import 'central_backup_helper.dart';
import 'db_snapshot_helper.dart';

class DBBackupHelper {
  static const String _backupFolderName = "BursaryBackups";
  static const String _backupEmail = "tysolutionsmultimediatech@gmail.com";

  // Prefix used when storing SharedPreferences values inside the settings table
  static const String _prefPrefix = 'pref_';

  // Maps each preference key to its type so we can round-trip it correctly.
  // Device-specific values (login session, server URL, backup directory) are
  // intentionally omitted — they should not be copied across devices.
  static const Map<String, String> _prefKeyTypes = {
    'backup_reminders_enabled'    : 'bool',
    'backup_transaction_threshold': 'int',
    'backup_warning_days'         : 'int',
    'backup_critical_days'        : 'int',
    'auto_logout_minutes'         : 'int',
    'usb_printer_paper_size'      : 'string',
    'thermal_printer_paper_size'  : 'string',
    'default_printer'             : 'string',
    'recent_printers'             : 'string',
    'printer_paper_sizes'         : 'string',
  };

  /// Returns full database path of whichever database is currently active
  /// (a Read-Only device may have switched to a linked school's file).
  static Future<String> _getDatabasePath() async =>
      DatabaseHelper().currentDbPath;

  /// Returns folder for backups (in Downloads/BursaryBackups or custom directory)
  static Future<Directory> _getBackupFolder() async {
    // Check if user has set a custom backup directory
    final prefs = await SharedPreferences.getInstance();
    final customDirectory = prefs.getString('custom_backup_directory');

    if (customDirectory != null && customDirectory.isNotEmpty) {
      // Use custom directory
      final directory = Directory(customDirectory);

      // Create folder if it doesn't exist
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }

      return directory;
    }

    // Use default directory
    Directory? directory;

    if (Platform.isAndroid) {
      // Try to get external storage directory
      directory = await getExternalStorageDirectory();
      if (directory != null) {
        // Create custom path in Downloads area
        final backupPath = '/storage/emulated/0/Download/$_backupFolderName';
        directory = Directory(backupPath);
      }
    } else {
      // For iOS or other platforms, use app documents
      directory = await getApplicationDocumentsDirectory();
    }

    // Create folder if it doesn't exist
    if (!await directory!.exists()) {
      await directory.create(recursive: true);
    }

    return directory;
  }

  /// Request storage permissions for Android
  static Future<bool> _requestStoragePermission() async {
    if (Platform.isAndroid) {
      // Check Android version
      final androidInfo = await _getAndroidVersion();
      
      if (androidInfo >= 13) {
        // Android 13+ doesn't need storage permission for Downloads
        return true;
      } else {
        // Request storage permission for older Android
        var status = await Permission.storage.status;
        if (!status.isGranted) {
          status = await Permission.storage.request();
        }
        return status.isGranted;
      }
    }
    return true; // iOS doesn't need this permission
  }

  /// Get Android version
  static Future<int> _getAndroidVersion() async {
    if (Platform.isAndroid) {
      final version = await Process.run('getprop', ['ro.build.version.sdk']);
      return int.tryParse(version.stdout.toString().trim()) ?? 0;
    }
    return 0;
  }

  /// Get school name from database
  static Future<String> _getSchoolName() async {
    try {
      final db = DatabaseHelper();
      final database = await db.database;
      final result = await database.query('school_profile', limit: 1);
      
      if (result.isNotEmpty) {
        return result.first['name'] as String? ?? 'School';
      }
      return 'School';
    } catch (_) {
      return 'School';
    }
  }

  /// Generate backup filename with school name and timestamp
  static Future<String> _generateBackupFilename() async {
    final schoolName = await _getSchoolName();
    final now = DateTime.now();
    final dateFormat = DateFormat('yyyy-MM-dd_HHmmss');
    final timestamp = dateFormat.format(now);
    
    // Clean school name for filename (remove special characters)
    final cleanName = schoolName.replaceAll(RegExp(r'[^\w\s-]'), '').replaceAll(' ', '_');
    
    return '${cleanName}_Backup_$timestamp.db';
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Preferences ↔ DB settings table helpers
  // ─────────────────────────────────────────────────────────────────────────

  /// Writes all important SharedPreferences into the `settings` DB table so
  /// they are captured inside the .db backup file.
  static Future<void> _snapshotPrefsToDb() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final database = await DatabaseHelper().database;

      for (final entry in _prefKeyTypes.entries) {
        final key = entry.key;
        final type = entry.value;
        String? value;

        switch (type) {
          case 'bool':
            final v = prefs.getBool(key);
            if (v != null) value = v.toString();
            break;
          case 'int':
            final v = prefs.getInt(key);
            if (v != null) value = v.toString();
            break;
          case 'string':
            value = prefs.getString(key);
            break;
        }

        if (value != null) {
          await database.insert(
            'settings',
            {'key': '$_prefPrefix$key', 'value': value},
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    } catch (_) {
      // Non-fatal — backup continues even if the snapshot fails
    }
  }

  /// Reads all `pref_*` rows from an already-open [db] and writes them back
  /// into SharedPreferences.
  static Future<void> _applyPrefsFromOpenDb(Database db) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rows = await db.query(
        'settings',
        where: 'key LIKE ?',
        whereArgs: ['$_prefPrefix%'],
      );

      for (final row in rows) {
        final fullKey = row['key'] as String;
        final value   = row['value'] as String?;
        if (value == null) continue;

        final key  = fullKey.substring(_prefPrefix.length);
        final type = _prefKeyTypes[key];
        if (type == null) continue;

        switch (type) {
          case 'bool':
            await prefs.setBool(key, value == 'true');
            break;
          case 'int':
            final intVal = int.tryParse(value);
            if (intVal != null) await prefs.setInt(key, intVal);
            break;
          case 'string':
            await prefs.setString(key, value);
            break;
        }
      }
    } catch (_) {
      // Non-fatal
    }
  }

  /// Opens the backup file as a read-only DB and applies its preferences to
  /// SharedPreferences. Used after a full restore.
  static Future<void> _restorePrefsFromBackupFile(String backupFilePath) async {
    try {
      final db = await openDatabase(backupFilePath, readOnly: true);
      await _applyPrefsFromOpenDb(db);
      await db.close();
    } catch (_) {
      // Non-fatal
    }
  }

  /// ================================
  /// BACKUP DATABASE (Enhanced)
  /// ================================
  static Future<Map<String, dynamic>> backupDatabase() async {
    try {
      // Request permission
      final hasPermission = await _requestStoragePermission();
      if (!hasPermission) {
        return {
          'success': false,
          'message': 'Storage permission denied',
          'filePath': null,
        };
      }

      // Snapshot SharedPreferences into the settings table before copying the file
      // so that user preferences travel with the backup.
      await _snapshotPrefsToDb();

      // Get paths
      final backupFolder = await _getBackupFolder();
      final filename = await _generateBackupFilename();
      final backupPath = join(backupFolder.path, filename);

      // VACUUM INTO writes a complete, consistent snapshot in one atomic
      // step, regardless of any pending WAL activity — this replaces a
      // checkpoint-then-raw-file-copy approach that could silently produce
      // an incomplete backup (missing very recent writes) whenever the WAL
      // checkpoint didn't fully complete, e.g. because something else
      // briefly had the database open at that moment. VACUUM INTO errors if
      // the target file already exists; _generateBackupFilename()'s
      // second-precision timestamp makes that effectively impossible for a
      // manually-triggered backup, but guard it anyway.
      final destFile = File(backupPath);
      if (await destFile.exists()) await destFile.delete();

      final database = await DatabaseHelper().database;
      await snapshotDatabaseTo(database, backupPath);

      // Best-effort copy to the central support server — never blocks or
      // fails the backup itself if it doesn't succeed.
      unawaited(CentralBackupHelper.uploadBackup(backupPath));

      return {
        'success': true,
        'message': 'Backup created successfully',
        'filePath': backupPath,
        'filename': filename,
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Backup failed: $e',
        'filePath': null,
      };
    }
  }

  /// ================================
  /// CREATE ONLINE BACKUP ARCHIVE (database + photos)
  /// ================================
  /// Used by the Online Backup (Google Drive) screen and CloudSyncHelper so
  /// the uploaded file also carries staff/student photos and the school
  /// logo, not just the raw .db.
  ///
  /// Zip layout: `database.db`, `photos/students/…`, `photos/staff/…`,
  /// `photos/logo/…`. Photos are collected from the paths stored in the
  /// database, so wherever a photo was saved it is picked up.
  ///
  /// [keepLocalCopy] false writes the zip to the temp folder for the caller
  /// to delete, so frequent auto-backups don't pile up in the backup folder.
  /// [sendToCentral] also sends the .db snapshot to the central support
  /// server (fire-and-forget), as [backupDatabase] does.
  ///
  /// Reports into [BackupProgressTracker.drive] while the zip is built; the
  /// Drive upload that follows takes it over (or it is cleared on failure).
  static Future<Map<String, dynamic>> createOnlineBackupArchive({
    bool keepLocalCopy = true,
    bool sendToCentral = true,
  }) async {
    final result = await _createOnlineBackupArchive(
        keepLocalCopy: keepLocalCopy, sendToCentral: sendToCentral);
    if (result['success'] != true) BackupProgressTracker.drive.value = null;
    return result;
  }

  static Future<Map<String, dynamic>> _createOnlineBackupArchive({
    required bool keepLocalCopy,
    required bool sendToCentral,
  }) async {
    final progress = BackupProgressTracker.preparingInto(BackupProgressTracker.drive);
    progress(0, 0);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final snapshotPath = join(Directory.systemTemp.path, 'bm_online_snapshot_$ts.db');
    var snapshotHandedOff = false;
    try {
      if (keepLocalCopy && !await _requestStoragePermission()) {
        return {'success': false, 'message': 'Storage permission denied', 'filePath': null};
      }

      await _snapshotPrefsToDb();
      final database = await DatabaseHelper().database;
      await snapshotDatabaseTo(database, snapshotPath);

      final archive = Archive();
      final dbBytes = await File(snapshotPath).readAsBytes();
      archive.addFile(ArchiveFile('database.db', dbBytes.length, dbBytes));

      // Every photo path (zip folder, path) is listed first, so progress
      // can say "n of total" while they are added.
      final photos = <(String, String)>[];
      for (final table in ['students', 'staff']) {
        try {
          final rows = await database.rawQuery(
              "SELECT photoPath FROM $table WHERE photoPath IS NOT NULL AND photoPath != ''");
          for (final row in rows) {
            final path = row['photoPath'] as String?;
            if (path != null && path.isNotEmpty) photos.add((table, path));
          }
        } catch (_) {}
      }
      try {
        final logo = await database.rawQuery(
            "SELECT logoPath FROM school_profile WHERE logoPath IS NOT NULL AND logoPath != '' LIMIT 1");
        final path = logo.isEmpty ? null : logo.first['logoPath'] as String?;
        if (path != null && path.isNotEmpty) photos.add(('logo', path));
      } catch (_) {}

      // Missing, duplicate or unreadable photos are skipped, never failing
      // the backup.
      final added = <String>{};
      progress(0, photos.length);
      for (var i = 0; i < photos.length; i++) {
        final (folder, path) = photos[i];
        final entry = 'photos/$folder/${basename(path.replaceAll('\\', '/'))}';
        try {
          final file = File(path);
          if (!added.contains(entry) && await file.exists()) {
            final bytes = await file.readAsBytes();
            archive.addFile(ArchiveFile(entry, bytes.length, bytes));
            added.add(entry);
          }
        } catch (_) {}
        progress(i + 1, photos.length);
      }

      final zipBytes = ZipEncoder().encode(archive);
      if (zipBytes == null || zipBytes.isEmpty) {
        return {'success': false, 'message': 'Failed to create backup archive', 'filePath': null};
      }

      final schoolName = await _getSchoolName();
      final cleanName =
          schoolName.replaceAll(RegExp(r'[^\w\s-]'), '').replaceAll(' ', '_');
      final timestamp = DateFormat('yyyy-MM-dd_HHmmss').format(DateTime.now());
      final filename = '${cleanName}_Backup_$timestamp.zip';
      final folderPath =
          keepLocalCopy ? (await _getBackupFolder()).path : Directory.systemTemp.path;
      final backupPath = join(folderPath, filename);
      await File(backupPath).writeAsBytes(zipBytes);

      // The central server expects a plain .db, so it gets the snapshot,
      // deleted once the upload finishes either way.
      if (sendToCentral) {
        snapshotHandedOff = true;
        unawaited(CentralBackupHelper.uploadBackup(snapshotPath).whenComplete(() {
          try { File(snapshotPath).deleteSync(); } catch (_) {}
        }));
      }

      return {
        'success': true,
        'message': 'Backup created successfully',
        'filePath': backupPath,
        'filename': filename,
        'photoCount': added.length,
      };
    } catch (e) {
      return {'success': false, 'message': 'Backup failed: $e', 'filePath': null};
    } finally {
      if (!snapshotHandedOff) {
        try { File(snapshotPath).deleteSync(); } catch (_) {}
      }
    }
  }

  /// Extracts `database.db` from an online-backup archive (BM's own, or a
  /// DSM backup zip) to [tempDbPath]
  /// and puts its photos in place on this device (under the app documents
  /// folder). Photo/logo paths in the extracted database that don't exist
  /// on this device are pointed at the restored files, so a backup from
  /// another phone or PC shows its photos here. Returns [tempDbPath] on
  /// success, or null if the archive has no `database.db` entry.
  static Future<String?> extractDatabaseFromArchive(
      String zipPath, String tempDbPath) async {
    try {
      final bytes = await File(zipPath).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      final appDir = await getApplicationDocumentsDirectory();
      const localFolders = {
        'students': 'student_photos',
        'staff': 'staff_photos',
        'logo': 'school_logo',
      };
      // folder -> { file name -> restored local path }
      final restored = <String, Map<String, String>>{};
      bool dbFound = false;

      for (final file in archive) {
        if (!file.isFile) continue;
        final content = file.content as List<int>;

        if (file.name == 'database.db') {
          await File(tempDbPath).writeAsBytes(content);
          dbFound = true;
        } else if (file.name.startsWith('photos/')) {
          var parts = file.name.split('/');
          // DSM backups keep the logo at the top: photos/school_logo.png
          if (parts.length == 2 && parts[1].startsWith('school_logo')) {
            parts = ['photos', 'logo', parts[1]];
          }
          if (parts.length != 3) continue;
          final localFolder = localFolders[parts[1]];
          if (localFolder == null || parts[2].isEmpty) continue;
          final dest = File(join(appDir.path, localFolder, parts[2]));
          await dest.parent.create(recursive: true);
          await dest.writeAsBytes(content);
          (restored[parts[1]] ??= {})[parts[2]] = dest.path;
        }
      }

      if (!dbFound) return null;
      if (restored.isNotEmpty) await _relinkPhotoPaths(tempDbPath, restored);
      return tempDbPath;
    } catch (_) {
      return null;
    }
  }

  /// Rewrites photo/logo paths in [dbPath] that don't resolve on this device
  /// to the matching file restored from the archive (matched by file name).
  static Future<void> _relinkPhotoPaths(
      String dbPath, Map<String, Map<String, String>> restored) async {
    Database? db;
    try {
      db = await openDatabase(dbPath);
      Future<void> relink(String table, String column, String folder) async {
        final files = restored[folder];
        if (files == null) return;
        final rows = await db!.rawQuery(
            "SELECT rowid AS rid, $column AS path FROM $table WHERE $column IS NOT NULL AND $column != ''");
        for (final row in rows) {
          final path = row['path'] as String;
          if (File(path).existsSync()) continue;
          final local = files[basename(path.replaceAll('\\', '/'))];
          if (local == null) continue;
          await db.rawUpdate(
              'UPDATE $table SET $column = ? WHERE rowid = ?', [local, row['rid']]);
        }
      }

      for (final table in ['students', 'staff']) {
        try { await relink(table, 'photoPath', table); } catch (_) {}
      }
      try { await relink('school_profile', 'logoPath', 'logo'); } catch (_) {}
    } catch (e) {
      debugPrint('_relinkPhotoPaths error: $e');
    } finally {
      await db?.close();
    }
  }

  /// ================================
  /// SEND BACKUP VIA EMAIL
  /// ================================
  static Future<bool> sendBackupViaEmail(String backupFilePath) async {
    try {
      final schoolName = await _getSchoolName();
      final now = DateTime.now();
      final dateFormat = DateFormat('yyyy-MM-dd HH:mm:ss');
      final timestamp = dateFormat.format(now);
      
      // Email subject
      final subject = '$schoolName BACKUP - $timestamp';
      
      // Email body
      final body = '''
Hello,

This is an automated backup from $schoolName Bursary Manager.

Backup Details:
- School: $schoolName
- Date: ${DateFormat('EEEE, MMMM d, yyyy').format(now)}
- Time: ${DateFormat('h:mm a').format(now)}
- File: ${basename(backupFilePath)}

Please find the backup file attached.

---
Sent from Bursary Manager App
      ''';

      // Create mailto URL with attachment
      // Note: mailto doesn't support attachments directly
      // We'll open email app and user needs to attach manually
      final Uri emailUri = Uri(
        scheme: 'mailto',
        path: _backupEmail,
        query: _encodeQueryParameters({
          'subject': subject,
          'body': body,
        }),
      );

      // Launch email app
      if (await canLaunchUrl(emailUri)) {
        await launchUrl(emailUri);
        return true;
      } else {
        return false;
      }
    } catch (_) {
      return false;
    }
  }

  /// ================================
  /// BACKUP AND EMAIL (Combined)
  /// ================================
  static Future<Map<String, dynamic>> backupAndEmail() async {
    try {
      // Step 1: Create backup
      final backupResult = await backupDatabase();
      
      if (!backupResult['success']) {
        return backupResult;
      }

      // Step 2: Send via email
      final filePath = backupResult['filePath'] as String;
      final emailSent = await sendBackupViaEmail(filePath);

      if (emailSent) {
        return {
          'success': true,
          'message': 'Backup created and email opened successfully',
          'filePath': filePath,
          'filename': backupResult['filename'],
          'emailOpened': true,
        };
      } else {
        return {
          'success': true,
          'message': 'Backup created but could not open email app',
          'filePath': filePath,
          'filename': backupResult['filename'],
          'emailOpened': false,
        };
      }
    } catch (e) {
      return {
        'success': false,
        'message': 'Operation failed: $e',
        'filePath': null,
      };
    }
  }

  /// Helper to encode query parameters
  static String _encodeQueryParameters(Map<String, String> params) {
    return params.entries
        .map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}')
        .join('&');
  }

  /// ================================
  /// RESTORE DATABASE FROM FILE PATH
  /// ================================
  static Future<Map<String, dynamic>> restoreDatabase(String backupFilePath) async {
    try {
      final dbPath = await _getDatabasePath();
      final backupFile = File(backupFilePath);
      final destFile = File(dbPath);

      if (!await backupFile.exists()) {
        return {
          'success': false,
          'message': 'Backup file not found',
        };
      }

      // Validate it's a database file
      if (!backupFilePath.endsWith('.db')) {
        return {
          'success': false,
          'message': 'Invalid backup file. Must be a .db file',
        };
      }

      // Close and reset database connection properly
      try {
        await DatabaseHelper().closeAndReset();
      } catch (_) {
        // Database might not be open, continue
      }

      // Copy backup to database location
      await destFile.writeAsBytes(await backupFile.readAsBytes());

      // Re-apply preferences stored inside the backup to SharedPreferences
      await _restorePrefsFromBackupFile(backupFilePath);

      return {
        'success': true,
        'message': 'Database restored successfully. Please restart the app to complete the restore.',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Restore failed: $e',
      };
    }
  }

  /// ================================
  /// PICK AND RESTORE FROM FILE (NEW!)
  /// ================================
  static Future<Map<String, dynamic>> pickAndRestoreBackup() async {
    try {
      // Open file picker - use FileType.any for better compatibility
      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        dialogTitle: 'Select Backup File (.db)',
        allowMultiple: false,
      );

      if (result == null || result.files.isEmpty) {
        return {
          'success': false,
          'message': 'No file selected',
          'cancelled': true,
        };
      }

      // Get the file path
      final filePath = result.files.single.path;
      
      if (filePath == null) {
        return {
          'success': false,
          'message': 'Could not access file path',
        };
      }

      // Validate file exists
      final file = File(filePath);
      if (!await file.exists()) {
        return {
          'success': false,
          'message': 'Selected file does not exist',
        };
      }

      // Get file info
      final fileName = basename(filePath);
      
      // Validate it's a .db file
      if (!fileName.toLowerCase().endsWith('.db')) {
        return {
          'success': false,
          'message': 'Please select a .db backup file',
        };
      }

      // Get file stats for confirmation
      final stat = await file.stat();

      // Return file info for user confirmation before restore
      return {
        'success': true,
        'message': 'File selected',
        'needsConfirmation': true,
        'filePath': filePath,
        'fileName': fileName,
        'fileSize': stat.size,
        'fileDate': stat.modified,
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'File picker error: $e',
      };
    }
  }

  /// ================================
  /// CONFIRM AND RESTORE FROM PICKED FILE
  /// ================================
  static Future<Map<String, dynamic>> confirmRestoreFromFile(String filePath) async {
    return await restoreDatabase(filePath);
  }

  /// ================================
  /// GET ALL BACKUPS FROM BACKUP FOLDER
  /// ================================
  static Future<List<Map<String, dynamic>>> getAllBackups() async {
    try {
      final backupFolder = await _getBackupFolder();
      final files = await backupFolder.list().toList();
      
      final backups = <Map<String, dynamic>>[];
      
      for (var file in files) {
        if (file is File && file.path.endsWith('.db')) {
          final stat = await file.stat();
          backups.add({
            'name': basename(file.path),
            'path': file.path,
            'size': stat.size,
            'date': stat.modified,
          });
        }
      }
      
      // Sort by date (newest first)
      backups.sort((a, b) => (b['date'] as DateTime).compareTo(a['date'] as DateTime));
      
      return backups;
    } catch (_) {
      return [];
    }
  }

  /// ================================
  /// DELETE BACKUP
  /// ================================
  static Future<bool> deleteBackupFile(String backupFilePath) async {
    try {
      final file = File(backupFilePath);

      if (await file.exists()) {
        await file.delete();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// ================================
  /// GET BACKUP FOLDER PATH
  /// ================================
  static Future<String> getBackupFolderPath() async {
    final folder = await _getBackupFolder();
    return folder.path;
  }

  /// ================================
  /// CHECK IF BACKUP EXISTS
  /// ================================
  static Future<bool> hasBackups() async {
    final backups = await getAllBackups();
    return backups.isNotEmpty;
  }

  /// ================================
  /// GET BACKUP FILE SIZE (formatted)
  /// ================================
  static String formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(2)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  /// ================================
  /// VALIDATE BACKUP FILE
  /// ================================
  static Future<bool> isValidBackupFile(String filePath) async {
    try {
      final file = File(filePath);
      
      // Check if file exists
      if (!await file.exists()) return false;
      
      // Check file extension
      if (!filePath.endsWith('.db')) return false;
      
      // Check file size (should be > 0)
      final stat = await file.stat();
      if (stat.size == 0) return false;
      
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Selective restore: Restore only specific tables from backup.
  ///
  /// [treatEmptyAsSuccess]: by default (false, the existing behavior every
  /// other caller relies on), restoring zero non-empty tables is reported
  /// as a failure — a reasonable safety signal when restoring your own
  /// backup file (usually means the wrong/corrupt file was picked). But a
  /// linked school's backup can be *legitimately* empty (a brand new school
  /// with no data entered yet) — for that caller (SchoolSyncClient), pass
  /// true so a structurally valid but empty backup counts as success.
  static Future<Map<String, dynamic>> selectiveRestoreDatabase(
    String backupFilePath,
    List<String> tablesToRestore, {
    bool treatEmptyAsSuccess = false,
  }) async {
    try {
      if (tablesToRestore.isEmpty) {
        return {
          'success': false,
          'message': 'No tables selected for restore',
        };
      }

      final backupFile = File(backupFilePath);

      if (!await backupFile.exists()) {
        return {
          'success': false,
          'message': 'Backup file not found',
        };
      }

      // Validate it's a database file
      if (!backupFilePath.endsWith('.db')) {
        return {
          'success': false,
          'message': 'Invalid backup file. Must be a .db file',
        };
      }

      // Close current database connection
      try {
        await DatabaseHelper().closeAndReset();
      } catch (_) {
        // Database might not be open, continue
      }

      // Open the destination through DatabaseHelper's own versioned getter,
      // NOT a bare openDatabase(dbPath) — a bare open skips onCreate/
      // onUpgrade entirely, so a brand-new destination file (e.g. a linked
      // school being synced for the very first time) would open with zero
      // tables. Every delete/insert in the loop below would then fail with
      // "no such table", get caught, and (with treatEmptyAsSuccess) the
      // whole sync would still report success despite writing nothing —
      // the destination silently never having a schema to receive data
      // into in the first place. Going through the real getter guarantees
      // the schema exists (freshly created, or upgraded) before any table
      // is touched.
      final currentDb = await DatabaseHelper().database;
      final backupDb = await openDatabase(backupFilePath, readOnly: true);

      int restoredTables = 0;
      int totalRecords = 0;
      final failedTables = <String>[];

      for (String tableName in tablesToRestore) {
        try {
          // Get all data from backup table
          final backupData = await backupDb.query(tableName);

          if (backupData.isEmpty) {
            continue; // Skip empty tables
          }

          // Delete + insert wrapped in one transaction: if the insert fails
          // partway through (a single bad row is enough — a constraint
          // violation, a type mismatch, a schema difference between the
          // source and destination), the delete is rolled back too. Without
          // this, a failed insert left the table permanently empty (deleted,
          // never repopulated) while the overall restore still reported
          // success — silent data loss that only a fresh, non-conflicting
          // backup would ever "fix". A table that fails to update now keeps
          // its previous data instead of losing it.
          await currentDb.transaction((txn) async {
            await txn.delete(tableName);
            final batch = txn.batch();
            for (var row in backupData) {
              batch.insert(tableName, row);
            }
            await batch.commit(noResult: true);
          });

          // If the settings table was just restored, re-apply pref_ rows to SharedPreferences
          if (tableName == 'settings') {
            await _applyPrefsFromOpenDb(currentDb);
          }

          restoredTables++;
          totalRecords += backupData.length;
        } catch (e) {
          // Previous data for this table is preserved (transaction rolled
          // back) — not silently wiped.
          debugPrint('Warning: Could not restore table $tableName (kept previous data): $e');
          failedTables.add(tableName);
        }
      }

      // Close only the temporary read-only backup connection. currentDb is
      // DatabaseHelper()'s shared singleton — closing it here would leave
      // the singleton holding a reference to an already-closed connection,
      // breaking the very next access anywhere else in the app. It's left
      // open for whoever accesses DatabaseHelper().database next.
      await backupDb.close();

      if (restoredTables == 0 && !treatEmptyAsSuccess) {
        return {
          'success': false,
          'message': 'No tables were successfully restored',
        };
      }

      final warning = failedTables.isEmpty
          ? ''
          : ' ${failedTables.length} table(s) could not be updated and kept their previous data: ${failedTables.join(', ')}.';

      return {
        'success': true,
        'message': (restoredTables == 0
                ? 'Backup is valid but contains no data yet.'
                : 'Restored $restoredTables table(s) with $totalRecords record(s). Please restart the app.') +
            warning,
        'tablesRestored': restoredTables,
        'recordsRestored': totalRecords,
        'failedTables': failedTables,
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Selective restore failed: $e',
      };
    }
  }
}