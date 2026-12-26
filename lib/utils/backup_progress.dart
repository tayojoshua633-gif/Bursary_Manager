// lib/utils/backup_progress.dart
import 'dart:math' as math;
import 'package:flutter/foundation.dart';

enum BackupStage { preparing, uploading, confirming }

/// Where a running online backup is, for the progress bars on the Online
/// Backup screen. While preparing, [done]/[total] count files added to the
/// zip (total 0 = still copying the database); while uploading, bytes sent.
@immutable
class BackupProgress {
  const BackupProgress(this.stage, {this.done = 0, this.total = 0});

  final BackupStage stage;
  final int done;
  final int total;

  /// 0–1, or null when there is nothing to measure yet (spinning bar).
  double? get fraction {
    if (stage == BackupStage.confirming) return null;
    if (total <= 0) return null;
    // All files added: the zip is being compressed, which isn't measured.
    if (stage == BackupStage.preparing && done >= total) return null;
    return (done / total).clamp(0.0, 1.0);
  }
}

/// The progress of the Google Drive and central-server uploads. Each is
/// null when no upload of that kind is running.
class BackupProgressTracker {
  static final ValueNotifier<BackupProgress?> drive = ValueNotifier(null);
  static final ValueNotifier<BackupProgress?> central = ValueNotifier(null);

  /// A file-count callback for [DBBackupHelper.buildBackupArchiveBytes]
  /// that reports into [target] as the "preparing" stage.
  static void Function(int done, int total) preparingInto(
          ValueNotifier<BackupProgress?> target) =>
      (done, total) => target.value =
          BackupProgress(BackupStage.preparing, done: done, total: total);

  /// Sends [bytes] as 64 KB pieces, reporting into [target] as each piece is
  /// taken by the connection, then "confirming" once all are sent — the
  /// server still has to store the file before it answers.
  static Stream<List<int>> countedUpload(
    Uint8List bytes,
    ValueNotifier<BackupProgress?> target,
  ) async* {
    const chunk = 64 * 1024;
    final total = bytes.length;
    target.value = BackupProgress(BackupStage.uploading, total: total);
    for (var start = 0; start < total; start += chunk) {
      final end = math.min(start + chunk, total);
      yield Uint8List.sublistView(bytes, start, end);
      // Runs when the connection asks for the next piece, i.e. this one
      // has been handed over.
      target.value = end >= total
          ? const BackupProgress(BackupStage.confirming)
          : BackupProgress(BackupStage.uploading, done: end, total: total);
    }
  }
}
