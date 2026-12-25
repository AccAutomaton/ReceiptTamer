import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/constants/app_constants.dart';
import '../../core/services/log_config.dart';
import '../../core/services/log_service.dart';

/// Call while holding the ledger coordinator, including the post-commit check.
/// Chat copies and inactive rollback files live outside these two directories.
abstract final class ReceiptMedia {
  static Future<int> change(
    Database db,
    String table,
    int? id,
    Future<int> Function(Transaction) action, {
    String? replacement,
    bool all = false,
  }) async {
    final previous = <String>{};
    final count = await db.transaction((tx) async {
      final rows = await tx.query(
        table,
        columns: [AppConstants.colImagePath],
        where: all ? null : 'id = ?',
        whereArgs: all ? null : [id],
      );
      for (final row in rows) {
        final path = row[AppConstants.colImagePath];
        if (path is String && path.isNotEmpty && path != replacement) {
          previous.add(path);
        }
      }
      return action(tx);
    });
    if (count > 0) await reclaim(db, previous);
    return count;
  }

  static Future<void> reclaim(
    Database db,
    Set<String> candidates, {
    Directory? directory,
  }) async {
    if (candidates.isEmpty) return;
    try {
      final root = directory ?? await getApplicationDocumentsDirectory();
      final folders = {
        p.join(root.path, AppConstants.imagesFolder),
        p.join(root.path, AppConstants.pdfsFolder),
      };
      // Older restores may use a relative path. Conservatively retain a
      // matching basename even when the spelling of the parent changed.
      final names = <String>{};
      for (final table in [
        AppConstants.ordersTable,
        AppConstants.invoicesTable,
      ]) {
        for (final row in await db.query(
          table,
          columns: [AppConstants.colImagePath],
        )) {
          final value = row[AppConstants.colImagePath] as String;
          names.add(p.basename(value.replaceAll('\\', '/')));
        }
      }
      final hasJournal = (await db.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='assistant_journal'",
      )).isNotEmpty;
      for (final value in candidates) {
        final file = File(
          p.isAbsolute(value) ? value : p.join(root.path, value),
        );
        final name = p.basename(file.path);
        if (names.contains(name) || !folders.contains(file.parent.path)) {
          continue;
        }
        if (await FileSystemEntity.type(file.parent.path, followLinks: false) !=
                FileSystemEntityType.directory ||
            await FileSystemEntity.type(file.path, followLinks: false) !=
                FileSystemEntityType.file) {
          continue;
        }
        if (hasJournal &&
            (await db.query(
              'assistant_journal',
              columns: ['seq'],
              where: 'instr(payload, ?) > 0',
              whereArgs: [name],
              limit: 1,
            )).isNotEmpty) {
          continue;
        }
        try {
          await file.delete();
        } on FileSystemException {
          logService.w(LogConfig.moduleFile, '清理文件暂缓');
        }
      }
    } catch (_) {
      // A read or filesystem failure must never undo or misreport a commit.
      logService.w(LogConfig.moduleFile, '清理文件暂缓');
    }
  }
}
