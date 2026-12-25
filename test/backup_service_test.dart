import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:archive/archive_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/ledger_reader.dart';
import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/models/backup_metadata.dart';
import 'package:receipt_tamer/data/services/backup_service.dart';
import 'package:receipt_tamer/presentation/widgets/settings/backup_dialog.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('BackupService', () {
    late Directory rootDirectory;
    late Directory appDirectory;
    late Directory tempDirectory;
    late Directory imagesDirectory;
    late Directory pdfsDirectory;
    late String databasePath;
    late String backupPath;
    late _LiveDatabaseHarness liveDatabase;
    late BackupService service;

    setUp(() async {
      rootDirectory = await Directory.systemTemp.createTemp(
        'receipt_tamer_backup_service_test_',
      );
      appDirectory = Directory(p.join(rootDirectory.path, 'documents'))
        ..createSync(recursive: true);
      tempDirectory = Directory(p.join(rootDirectory.path, 'cache'))
        ..createSync(recursive: true);
      imagesDirectory = Directory(
        p.join(appDirectory.path, AppConstants.imagesFolder),
      )..createSync(recursive: true);
      pdfsDirectory = Directory(
        p.join(appDirectory.path, AppConstants.pdfsFolder),
      )..createSync(recursive: true);
      final databaseDirectory = Directory(p.join(rootDirectory.path, 'db'))
        ..createSync(recursive: true);
      databasePath = p.join(databaseDirectory.path, AppConstants.databaseName);
      backupPath = p.join(rootDirectory.path, 'baseline.zip');

      liveDatabase = _LiveDatabaseHarness(databasePath);
      final database = await liveDatabase.open();
      await _createProductionSchema(database);
      await AssistantSchema.install(database);
      await _seedBaseline(
        database,
        imagesDirectory: imagesDirectory,
        pdfsDirectory: pdfsDirectory,
      );

      service = BackupService(
        appDocumentsDirectoryProvider: () async => appDirectory,
        temporaryDirectoryProvider: () async => tempDirectory,
        databasePathProvider: () async => databasePath,
        openCurrentDatabase: liveDatabase.open,
        closeCurrentDatabase: liveDatabase.close,
        appVersionProvider: () async => '0.5.2',
      );
      final backup = await service.createBackup(backupPath);
      expect(backup.success, isTrue, reason: backup.errorMessage);
    });

    tearDown(() async {
      await liveDatabase.close();
      if (await rootDirectory.exists()) {
        await rootDirectory.delete(recursive: true);
      }
    });

    Future<({File chat, File undo})> privateCopies(Database db) async {
      final history = ChatHistory(
        AssistantJournal(database: db, directory: appDirectory),
      );
      final folder = await history.attachmentFolder();
      const id = 'ff3f0517-557a-41ec-a625-111b38c53171';
      final chat = await File(
        p.join(folder.path, '$id.png'),
      ).writeAsBytes([1, 2, 3]);
      final undo = await File(
        p.join(appDirectory.path, 'assistant_history', '$id.pdf'),
      ).writeAsBytes([4, 5]);
      await history.append('user', '保留这段对话', {
        'files': [
          {'file_id': id, 'ext': '.png'},
        ],
      });
      return (chat: chat, undo: undo);
    }

    test(
      'rejects missing, corrupt, incomplete, and count-mismatched databases',
      () async {
        final valid = await service.validateBackup(backupPath);
        expect(valid.isValid, isTrue, reason: valid.errorMessage);

        final manifestOnlyPath = p.join(
          rootDirectory.path,
          'manifest_only.zip',
        );
        await _writeArchiveVariant(
          backupPath,
          manifestOnlyPath,
          keepEntry: (name) => name == 'manifest.json',
        );
        final manifestOnly = await service.validateBackup(manifestOnlyPath);
        expect(manifestOnly.isValid, isFalse);
        expect(manifestOnly.errorMessage, contains('缺少 database/'));

        final corruptPath = p.join(rootDirectory.path, 'corrupt_database.zip');
        await _writeArchiveVariant(
          backupPath,
          corruptPath,
          replacementDatabase: utf8.encode('not a sqlite database'),
        );
        final corrupt = await service.validateBackup(corruptPath);
        expect(corrupt.isValid, isFalse);
        expect(corrupt.errorMessage, contains('不是有效的 SQLite'));

        final incompleteDatabasePath = p.join(
          rootDirectory.path,
          'incomplete.db',
        );
        final incompleteDatabase = await databaseFactoryFfi.openDatabase(
          incompleteDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        );
        await incompleteDatabase.execute('''
          CREATE TABLE ${AppConstants.ordersTable} (
            ${AppConstants.colId} INTEGER PRIMARY KEY AUTOINCREMENT,
            ${AppConstants.colImagePath} TEXT NOT NULL,
            ${AppConstants.colShopName} TEXT,
            ${AppConstants.colAmount} REAL,
            ${AppConstants.colOrderDate} TEXT,
            ${AppConstants.colMealTime} TEXT,
            ${AppConstants.colOrderNumber} TEXT,
            ${AppConstants.colCreatedAt} TEXT NOT NULL,
            ${AppConstants.colUpdatedAt} TEXT NOT NULL
          )
        ''');
        await incompleteDatabase.execute(
          'PRAGMA user_version = ${AppConstants.databaseVersion}',
        );
        await incompleteDatabase.close();
        final incompletePath = p.join(rootDirectory.path, 'incomplete.zip');
        await _writeStandaloneBackup(
          incompletePath,
          databaseBytes: await File(incompleteDatabasePath).readAsBytes(),
          metadata: BackupMetadata(
            appVersion: '0.5.2',
            databaseVersion: AppConstants.databaseVersion,
            backupTime: DateTime.utc(2026, 7, 17).toIso8601String(),
            orderCount: 0,
            invoiceCount: 0,
          ),
        );
        final incomplete = await service.validateBackup(incompletePath);
        expect(incomplete.isValid, isFalse);
        expect(incomplete.errorMessage, contains('缺少必需表'));

        final mismatchPath = p.join(rootDirectory.path, 'count_mismatch.zip');
        await _writeArchiveVariant(
          backupPath,
          mismatchPath,
          manifestTransform: (manifest) {
            manifest['order_count'] = (manifest['order_count'] as int) + 1;
            return manifest;
          },
        );
        final mismatch = await service.validateBackup(mismatchPath);
        expect(mismatch.isValid, isFalse);
        expect(mismatch.errorMessage, contains('订单数量与 manifest.json 不符'));

        final missingAttachmentPath = p.join(
          rootDirectory.path,
          'missing_attachment.zip',
        );
        await _writeArchiveVariant(
          backupPath,
          missingAttachmentPath,
          entryNameTransform: (name) =>
              name == 'images/receipt.png' ? 'images/unreferenced.png' : name,
        );
        final missingAttachment = await service.validateBackup(
          missingAttachmentPath,
        );
        expect(missingAttachment.isValid, isFalse);
        expect(missingAttachment.errorMessage, contains('引用的附件缺失'));

        final emptyAttachmentPath = p.join(
          rootDirectory.path,
          'empty_attachment.zip',
        );
        await _writeArchiveVariant(
          backupPath,
          emptyAttachmentPath,
          entryReplacements: {'pdfs/invoice.pdf': <int>[]},
        );
        final emptyAttachment = await service.validateBackup(
          emptyAttachmentPath,
        );
        expect(emptyAttachment.isValid, isFalse);
        expect(emptyAttachment.errorMessage, contains('引用的附件为空'));

        final orderPdfDatabasePath = p.join(rootDirectory.path, 'order_pdf.db');
        final orderPdfDatabase = await databaseFactoryFfi.openDatabase(
          orderPdfDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        );
        await _createProductionSchema(orderPdfDatabase);
        await orderPdfDatabase.insert(AppConstants.ordersTable, {
          AppConstants.colImagePath: p.join(rootDirectory.path, 'order.pdf'),
          AppConstants.colShopName: 'Invalid PDF order',
          AppConstants.colCreatedAt: '2026-07-17T08:00:00.000',
          AppConstants.colUpdatedAt: '2026-07-17T08:00:00.000',
        });
        await orderPdfDatabase.close();
        final orderPdfBackupPath = p.join(rootDirectory.path, 'order_pdf.zip');
        await _writeStandaloneBackup(
          orderPdfBackupPath,
          databaseBytes: await File(orderPdfDatabasePath).readAsBytes(),
          metadata: BackupMetadata(
            appVersion: '0.5.2',
            databaseVersion: AppConstants.databaseVersion,
            backupTime: DateTime.utc(2026, 7, 17).toIso8601String(),
            orderCount: 1,
            invoiceCount: 0,
            pdfCount: 1,
          ),
          pdfs: {
            'order.pdf': [1, 2, 3],
          },
        );
        final orderPdf = await service.validateBackup(orderPdfBackupPath);
        expect(orderPdf.isValid, isFalse);
        expect(orderPdf.errorMessage, contains('images/order.pdf'));
      },
    );

    test('跨多块的旧版压缩附件可往返，原件损坏时还原不得替换现有账本', () async {
      final bytes = Uint8List(1024 * 1024 + 17);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = i % 251;
      }
      final legacy = p.join(rootDirectory.path, 'compressed.zip');
      await _writeArchiveVariant(
        backupPath,
        legacy,
        entryReplacements: {'images/receipt.png': bytes},
      );
      final restored = await service.restoreBackup(
        legacy,
        RestoreMode.overwrite,
      );
      expect(restored.success, isTrue, reason: restored.errorMessage);
      final db = await liveDatabase.open();
      final restoredFile = File(
        (await db.query('orders')).single['image_path'] as String,
      );
      expect(await restoredFile.readAsBytes(), bytes);
      final identity = await AssistantSchema.identity(db);

      final created = await service.createBackup(backupPath);
      expect(created.success, isTrue, reason: created.errorMessage);
      final file = File(backupPath);
      final zip = await file.readAsBytes();
      final directory = ZipDirectory()..read(InputMemoryStream(zip));
      final entry = directory.fileHeaders.singleWhere(
        (header) => header.filename.startsWith('images/'),
      );
      zip[entry.localHeaderOffset + entry.compressedSize ~/ 2] ^= 1;
      await file.writeAsBytes(zip);
      expect((await service.validateBackup(backupPath)).isValid, isFalse);
      final invalid = await service.restoreBackup(
        backupPath,
        RestoreMode.overwrite,
      );
      expect(invalid.success, isFalse);
      expect(await AssistantSchema.identity(db), identity);
      expect(await restoredFile.readAsBytes(), bytes);
      expect(await tempDirectory.list().toList(), isEmpty);
    });

    test('备份不能用现有的异常账目覆盖一份可还原备份', () async {
      final original = await File(backupPath).readAsBytes();
      final db = await liveDatabase.open();
      await db.update('orders', {'amount': 'bad amount'});
      final result = await service.createBackup(backupPath);
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('金额'));
      expect(await File(backupPath).readAsBytes(), original);
    });

    test('拒绝 SQLite 结构正常但业务字段损坏的单据，两种还原均保留原账本和附件', () async {
      final source = ZipDecoder().decodeBytes(
        await File(backupPath).readAsBytes(),
      );
      final original = source
          .findFile('database/${AppConstants.databaseName}')!
          .content;
      final file = File(p.join(rootDirectory.path, 'damaged.db'));
      final zip = p.join(rootDirectory.path, 'damaged.zip');
      final live = await liveDatabase.open();
      final generation = LedgerCoordinator.generation;
      final identity = await AssistantSchema.identity(live);
      await _addPrivateReceipt(live);
      for (final (table, column, value, reason) in [
        ('orders', 'amount', 'bad amount', '金额'),
        ('orders', 'order_date', null, '订单日期'),
        ('orders', 'order_date', '2026-02-29', '订单日期'),
        ('orders', 'meal_time', 'unknown', '用餐时段'),
        ('invoices', 'invoice_date', '2026-07-01T25:00:00', '开票日期'),
        ('invoices', 'total_amount', -1.0, '金额'),
        ('invoices', 'total_amount', 12.345, '金额'),
        ('invoices', 'seller_name', utf8.encode('unexpected blob'), '字段类型'),
      ]) {
        await file.writeAsBytes(original);
        final broken = await databaseFactoryFfi.openDatabase(
          file.path,
          options: OpenDatabaseOptions(singleInstance: false),
        );
        await broken.update(table, {column: value});
        await broken.close();
        await _writeArchiveVariant(
          backupPath,
          zip,
          replacementDatabase: await file.readAsBytes(),
        );
        final result = await service.validateBackup(zip);
        expect(result.isValid, isFalse, reason: column);
        expect(result.errorMessage, contains(reason));
        for (final mode in RestoreMode.values) {
          final restored = await service.restoreBackup(zip, mode);
          expect(restored.success, isFalse, reason: column);
          expect(restored.errorMessage, contains(reason));
        }
      }
      expect(LedgerCoordinator.generation, generation);
      expect(await AssistantSchema.identity(live), identity);
      expect(await _count(live, 'assistant_journal'), 1);
      expect((await live.query('orders')).single['amount'], 12.5);
      expect(
        await File(p.join(imagesDirectory.path, 'receipt.png')).readAsBytes(),
        [1, 2, 3, 4],
      );
      expect(await tempDirectory.list().toList(), isEmpty);
    });

    test(
      'create backup fails and removes output for a missing media reference',
      () async {
        final database = await liveDatabase.open();
        await database.update(AppConstants.ordersTable, {
          AppConstants.colImagePath: p.join(
            imagesDirectory.path,
            'missing.png',
          ),
        });
        final invalidOutputPath = p.join(
          rootDirectory.path,
          'invalid_created_backup.zip',
        );

        final result = await service.createBackup(invalidOutputPath);

        expect(result.success, isFalse);
        expect(result.errorMessage, contains('未通过完整性校验'));
        expect(await File(invalidOutputPath).exists(), isFalse);
      },
    );

    test(
      'backup validation failure preserves the existing verified ZIP',
      () async {
        final previous = await File(backupPath).readAsBytes();
        await File(
          p.join(imagesDirectory.path, 'receipt.png'),
        ).writeAsBytes([]);
        final result = await service.createBackup(backupPath);
        expect(result.success, isFalse);
        expect(await File(backupPath).readAsBytes(), previous);
        expect((await service.validateBackup(backupPath)).isValid, isTrue);
      },
    );

    test('create backup rejects live database and media paths', () async {
      final originalImage = File(p.join(imagesDirectory.path, 'receipt.png'));

      final databaseResult = await service.createBackup(databasePath);
      final imageResult = await service.createBackup(originalImage.path);
      final nestedPdfOutput = p.join(pdfsDirectory.path, 'unsafe.zip');
      final pdfResult = await service.createBackup(nestedPdfOutput);

      expect(databaseResult.success, isFalse);
      expect(databaseResult.errorMessage, contains('不能覆盖当前数据库'));
      expect(imageResult.success, isFalse);
      expect(imageResult.errorMessage, contains('图片数据目录'));
      expect(pdfResult.success, isFalse);
      expect(pdfResult.errorMessage, contains('PDF 数据目录'));
      expect(await originalImage.readAsBytes(), [1, 2, 3, 4]);
      expect(await File(nestedPdfOutput).exists(), isFalse);
      final database = await liveDatabase.open();
      expect(await _count(database, AppConstants.ordersTable), 1);
    });

    test(
      'v3 snapshot excludes local history, deleted content, orphan files and device paths',
      () async {
        final db = await liveDatabase.open();
        await db.execute('ALTER TABLE orders ADD COLUMN private_ocr TEXT');
        await db.update('orders', {'private_ocr': 'SECRET_OCR'});
        await _addPrivateReceipt(db);
        await File(
          p.join(imagesDirectory.path, 'obsolete.png'),
        ).writeAsString('SECRET_IMAGE');
        await File(
          p.join(pdfsDirectory.path, 'removed.pdf'),
        ).writeAsString('SECRET_PDF');
        final output = p.join(rootDirectory.path, 'clean.zip');
        final result = await service.createBackup(output);
        expect(result.success, isTrue, reason: result.errorMessage);
        expect(result.metadata!.version, '2.0');
        expect(result.metadata!.imageCount, 1);
        expect(result.metadata!.pdfCount, 1);
        expect(
          db.isOpen,
          isTrue,
          reason: 'The live DB must remain open during a snapshot',
        );
        expect(await _count(db, 'assistant_journal'), 1);
        final zip = ZipDecoder().decodeBytes(
          await File(output).readAsBytes(),
          verify: true,
        );
        const entry = 'database/${AppConstants.databaseName}';
        expect(
          zip.map((item) => item.name),
          unorderedEquals([
            'manifest.json',
            entry,
            'images/receipt.png',
            'pdfs/invoice.pdf',
          ]),
        );
        final bytes = zip.findFile(entry)!.content;
        expect(latin1.decode(bytes), isNot(contains('SECRET_')));
        final snapshot = await File(
          p.join(rootDirectory.path, 'inspection.db'),
        ).writeAsBytes(bytes);
        final copy = await openDatabase(
          snapshot.path,
          readOnly: true,
          singleInstance: false,
        );
        try {
          final schema = await copy.rawQuery(
            "SELECT name FROM sqlite_master WHERE type IN ('table','trigger') AND name NOT LIKE 'sqlite_%'",
          );
          expect(
            schema.map((r) => r['name']),
            unorderedEquals(['orders', 'invoices', 'invoice_order_relations']),
          );
          final order = (await copy.query('orders')).single;
          expect(order, isNot(contains('private_ocr')));
          expect(order['image_path'], 'receipt.png');
          expect(await copy.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        } finally {
          await copy.close();
        }
      },
    );

    test(
      'fresh and migrated live ledgers install local schema exactly once per identity',
      () async {
        for (final version in [0, 1, 2, 3]) {
          final file = p.join(rootDirectory.path, 'ledger_$version.db');
          if (version > 0) {
            final old = await openDatabase(file);
            await _createProductionSchema(
              old,
              databaseVersion: version,
              createUniqueOrderIndex: version >= 2,
            );
            await _seedBaseline(
              old,
              imagesDirectory: imagesDirectory,
              pdfsDirectory: pdfsDirectory,
            );
            await old.close();
          }
          final db = await DatabaseHelper().openLedger(file);
          final identity = await AssistantSchema.identity(db);
          expect(identity, isNotEmpty);
          expect(await db.getVersion(), AppConstants.databaseVersion);
          expect(
            await _count(db, 'invoice_order_relations'),
            version == 0 ? 0 : 1,
          );
          expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
          await db.close();
          final reopened = await DatabaseHelper().openLedger(file);
          expect(await AssistantSchema.identity(reopened), identity);
          await reopened.close();
        }
      },
    );

    test(
      'legacy v2 restoration imports only business fields and never executes imported triggers',
      () async {
        final file = p.join(rootDirectory.path, 'v2.db');
        final db = await openDatabase(file);
        await _createProductionSchema(db, databaseVersion: 2);
        await _seedBaseline(
          db,
          imagesDirectory: imagesDirectory,
          pdfsDirectory: pdfsDirectory,
        );
        await db.update('orders', {'image_path': 'old/receipt.png'});
        await db.execute('CREATE TABLE private_data(value TEXT)');
        await db.execute('ALTER TABLE orders ADD COLUMN private_ocr TEXT');
        await db.execute(
          '''CREATE TRIGGER untrusted BEFORE UPDATE ON orders
        BEGIN SELECT RAISE(ABORT,'unexpected write to untrusted table'); END''',
        );
        await db.close();
        final zip = p.join(rootDirectory.path, 'legacy_v2.zip');
        await _writeStandaloneBackup(
          zip,
          databaseBytes: await File(file).readAsBytes(),
          metadata: BackupMetadata(
            appVersion: '0.4.2',
            databaseVersion: 2,
            backupTime: DateTime.utc(2026).toIso8601String(),
            orderCount: 1,
            invoiceCount: 1,
            imageCount: 2,
            pdfCount: 1,
          ),
          images: {
            'receipt.png': [1, 2, 3, 4],
            'unreferenced.png': [9],
          },
          pdfs: {
            'invoice.pdf': [5, 6, 7],
          },
        );
        expect((await service.validateBackup(zip)).needsVersionWarning, isTrue);
        final previous = await AssistantSchema.identity(
          await liveDatabase.open(),
        );
        final generation = LedgerCoordinator.generation;
        final result = await service.restoreBackup(zip, RestoreMode.overwrite);
        expect(result.success, isTrue, reason: result.errorMessage);
        final restored = await liveDatabase.open();
        expect(await restored.getVersion(), AppConstants.databaseVersion);
        expect(await AssistantSchema.identity(restored), isNot(previous));
        expect(
          (await restored.query('assistant_runtime')).single['snapshot'],
          isNull,
        );
        expect(await _count(restored, 'assistant_episodes'), 0);
        expect(LedgerCoordinator.generation, generation + 1);
        expect(
          await restored.rawQuery(
            "SELECT name FROM sqlite_master WHERE name IN ('private_data','untrusted')",
          ),
          isEmpty,
        );
        expect(
          (await restored.query('orders')).single,
          isNot(contains('private_ocr')),
        );
        expect(await _count(restored, 'invoice_order_relations'), 1);
        expect(
          await File(p.join(imagesDirectory.path, 'unreferenced.png')).exists(),
          isFalse,
        );
      },
    );

    test(
      'rejects higher-version databases without changing live history or identity',
      () async {
        final future = AppConstants.databaseVersion + 1;
        final file = p.join(rootDirectory.path, 'future.db');
        final db = await openDatabase(file);
        await _createProductionSchema(db, databaseVersion: future);
        await db.close();
        final zip = p.join(rootDirectory.path, 'future.zip');
        await _writeStandaloneBackup(
          zip,
          databaseBytes: await File(file).readAsBytes(),
          metadata: BackupMetadata(
            appVersion: '99.0',
            databaseVersion: future,
            backupTime: DateTime.utc(2026).toIso8601String(),
          ),
        );
        final validation = await service.validateBackup(zip);
        expect(validation.isDatabaseVersionHigher, isTrue);
        expect(validation.canRestore, isFalse);
        final live = await liveDatabase.open();
        await _addPrivateReceipt(live);
        final previous = await AssistantSchema.identity(live);
        final generation = LedgerCoordinator.generation;
        for (final mode in RestoreMode.values) {
          expect((await service.restoreBackup(zip, mode)).success, isFalse);
        }
        expect(await AssistantSchema.identity(live), previous);
        expect(await _count(live, 'assistant_journal'), 1);
        expect(LedgerCoordinator.generation, generation);
      },
    );

    test('重复增量还原不改变聊天、偏好、模型状态或回滚点', () async {
      final db = await liveDatabase.open();
      await _addPrivateReceipt(db);
      await db.insert('assistant_timeline', {
        'kind': 'tool',
        'body': '已保存',
        'at_ms': 1,
        'data': '{}',
        'batch': 'b',
      });
      final previous = await AssistantSchema.identity(db);
      final generation = LedgerCoordinator.generation;
      final result = await service.restoreBackup(
        backupPath,
        RestoreMode.incremental,
      );
      expect(result.success, isTrue, reason: result.errorMessage);
      expect(await AssistantSchema.identity(db), previous);
      expect(LedgerCoordinator.generation, generation);
      expect((await db.query('assistant_timeline')).single['batch'], 'b');
      expect(
        (await db.query('assistant_runtime')).single['snapshot'],
        'SECRET_AGENT_STATE',
      );
      for (final table in [
        'assistant_episodes',
        'assistant_journal',
        'assistant_preferences',
      ]) {
        expect(await _count(db, table), 1);
      }
    });

    test('增量合并实际写入后隔离旧上下文与回滚，保留本机聊天、附件和偏好', () async {
      final db = await liveDatabase.open();
      await db.delete('invoice_order_relations');
      final reader = LedgerReader(database: db);
      final link = (await reader.ask('全部订单'))!.links.single;
      final generation = LedgerCoordinator.generation;
      final previous = await AssistantSchema.identity(db);
      await _addPrivateReceipt(db);
      final copies = await privateCopies(db);
      final old = await File(
        p.join(imagesDirectory.path, 'old.png'),
      ).writeAsBytes([0]);
      await db.update('assistant_journal', {
        'kind': 'order',
        'payload': jsonEncode({
          'row': {'image_path': old.path},
        }),
      });
      await db.insert('assistant_timeline', {
        'kind': 'tool',
        'body': '已保存',
        'at_ms': 2,
        'data': jsonEncode({
          'tool': 'add_order',
          'result': {'id': 1, 'name': '面馆', 'amount_cents': 2750},
        }),
        'batch': 'b',
      });
      await db.execute(
        '''CREATE TRIGGER block_reset BEFORE DELETE ON assistant_journal
        BEGIN SELECT RAISE(ABORT,'cannot reset'); END''',
      );
      final failed = await service.restoreBackup(
        backupPath,
        RestoreMode.incremental,
      );
      expect(failed.success, isFalse);
      expect(await old.exists(), isTrue);
      expect(await copies.undo.exists(), isTrue);
      expect(await copies.chat.exists(), isTrue);
      expect(await AssistantSchema.identity(db), previous);
      expect(
        (await db.query('assistant_runtime')).single['snapshot'],
        'SECRET_AGENT_STATE',
      );
      expect(await _count(db, 'assistant_episodes'), 1);
      expect(await _count(db, 'assistant_journal'), 1);
      expect(await _count(db, 'invoice_order_relations'), 0);
      expect((await db.query('assistant_timeline')).last['batch'], 'b');
      expect(LedgerCoordinator.generation, generation);
      expect(await link.route(), '/orders/1');
      await db.execute('DROP TRIGGER block_reset');
      final result = await service.restoreBackup(
        backupPath,
        RestoreMode.incremental,
      );
      expect(result.success, isTrue, reason: result.errorMessage);
      expect(await AssistantSchema.identity(db), previous);
      expect((await db.query('assistant_runtime')).single['snapshot'], isNull);
      expect(await _count(db, 'assistant_journal'), 0);
      expect(await old.exists(), isFalse);
      expect(await copies.undo.exists(), isFalse);
      expect(await copies.chat.exists(), isTrue);
      expect(await _count(db, 'assistant_preferences'), 1);
      expect(await _count(db, 'assistant_episodes'), 0);
      expect(await _count(db, 'invoice_order_relations'), 1);
      expect(await _count(db, 'assistant_order_basis'), 1);
      for (final table in [
        'assistant_replay_basis',
        'assistant_replay_pending',
        'assistant_pending_links',
      ]) {
        expect(await _count(db, table), 0, reason: table);
      }
      expect(LedgerCoordinator.generation, generation + 1);
      expect(await link.route(), isNull);
      expect(reader.links, isEmpty);
      expect((await reader.ask('打开第一笔'))!.links, isEmpty);
      expect(
        await (await reader.ask('全部订单'))!.links.single.route(),
        '/orders/1',
      );
      await liveDatabase.close();
      final reopened = ChatHistory(
        AssistantJournal(
          database: await liveDatabase.open(),
          directory: appDirectory,
        ),
      );
      final messages = await reopened.load();
      expect(messages.map((entry) => entry.kind), [
        'user',
        ChatEntry.archivedChangeKind,
        'clear',
      ]);
      expect(messages.first.body, '保留这段对话');
      final archived = messages[1];
      expect(archived.isTool, isTrue);
      expect(archived.hasLedgerChange, isTrue);
      expect(archived.data['result']['amount_cents'], 2750);
      expect(archived.hasRollbackPoint, isFalse);
      await expectLater(
        reopened.rewind(archived, messages.last.id),
        throwsA(isA<JournalConflict>()),
      );
      expect(await copies.chat.exists(), isTrue);
      expect(await reopened.context(), isEmpty);
    });

    test(
      'invalid overwrite is non-destructive and valid overwrite restores paths',
      () async {
        var database = await liveDatabase.open();
        final copies = await privateCopies(database);
        final other = await File(
          p.join(copies.undo.parent.path, 'custom.pdf'),
        ).writeAsBytes([7]);
        await database.insert(AppConstants.ordersTable, {
          AppConstants.colImagePath: '',
          AppConstants.colShopName: 'Later order',
          AppConstants.colAmount: 9.0,
          AppConstants.colOrderDate: '2026-07-02',
          AppConstants.colMealTime: 'lunch',
          AppConstants.colOrderNumber: 'LATER-1',
          AppConstants.colCreatedAt: '2026-07-02T10:00:00.000',
          AppConstants.colUpdatedAt: '2026-07-02T10:00:00.000',
        });
        await File(
          p.join(imagesDirectory.path, 'extra.png'),
        ).writeAsBytes([99]);
        final originalReceiptPath = p.join(imagesDirectory.path, 'receipt.png');
        await File(originalReceiptPath).writeAsBytes([8, 8, 8]);

        final manifestOnlyPath = p.join(
          rootDirectory.path,
          'manifest_only.zip',
        );
        await _writeArchiveVariant(
          backupPath,
          manifestOnlyPath,
          keepEntry: (name) => name == 'manifest.json',
        );
        final rejected = await service.restoreBackup(
          manifestOnlyPath,
          RestoreMode.overwrite,
        );
        expect(rejected.success, isFalse);
        expect(await copies.chat.exists(), isTrue);
        expect(await copies.undo.exists(), isTrue);
        database = await liveDatabase.open();
        expect(await _count(database, AppConstants.ordersTable), 2);
        expect(
          await File(p.join(imagesDirectory.path, 'extra.png')).exists(),
          isTrue,
        );

        final restored = await service.restoreBackup(
          backupPath,
          RestoreMode.overwrite,
        );
        expect(restored.success, isTrue, reason: restored.errorMessage);
        expect(await copies.chat.exists(), isFalse);
        expect(await copies.undo.exists(), isFalse);
        expect(await other.exists(), isTrue);
        database = await liveDatabase.open();
        expect(await _count(database, AppConstants.ordersTable), 1);
        expect(await _count(database, AppConstants.invoicesTable), 1);
        expect(
          await _count(database, AppConstants.invoiceOrderRelationsTable),
          1,
        );
        final order = (await database.query(AppConstants.ordersTable)).single;
        final invoice = (await database.query(
          AppConstants.invoicesTable,
        )).single;
        final restoredOrderPath = order[AppConstants.colImagePath] as String;
        final restoredInvoicePath =
            invoice[AppConstants.colImagePath] as String;
        expect(restoredOrderPath, isNot(originalReceiptPath));
        expect(restoredInvoicePath, p.join(pdfsDirectory.path, 'invoice.pdf'));
        expect(await File(restoredOrderPath).readAsBytes(), [1, 2, 3, 4]);
        expect(await File(restoredInvoicePath).readAsBytes(), [5, 6, 7]);
        expect(await File(originalReceiptPath).exists(), isFalse);
        expect(
          await File(p.join(imagesDirectory.path, 'extra.png')).exists(),
          isFalse,
        );
      },
    );

    test(
      'overwrite fails fast when a database sidecar cannot be removed',
      () async {
        final blockedSidecar = Directory('$databasePath-shm');
        await blockedSidecar.create();

        final result = await service.restoreBackup(
          backupPath,
          RestoreMode.overwrite,
        );

        expect(result.success, isFalse);
        expect(result.errorMessage, contains('sidecar'));
        expect(await blockedSidecar.exists(), isTrue);
        final database = await liveDatabase.open();
        expect(await _count(database, AppConstants.ordersTable), 1);
        expect(await _count(database, AppConstants.invoicesTable), 1);
      },
    );

    test(
      'atomic database replacement failure preserves the old bundle',
      () async {
        final originalReceiptPath = p.join(imagesDirectory.path, 'receipt.png');
        await File(originalReceiptPath).writeAsBytes([8, 8, 8]);
        final originalImageCount = await _fileCount(imagesDirectory);
        final failingReplacementService = BackupService(
          appDocumentsDirectoryProvider: () async => appDirectory,
          temporaryDirectoryProvider: () async => tempDirectory,
          databasePathProvider: () async => databasePath,
          openCurrentDatabase: liveDatabase.open,
          closeCurrentDatabase: liveDatabase.close,
          appVersionProvider: () async => '0.5.2',
          atomicDatabaseFileReplacer: (stagedDatabase, liveDatabase) async {
            throw const FileSystemException('simulated atomic replace failure');
          },
        );

        final generation = LedgerCoordinator.generation;
        final result = await failingReplacementService.restoreBackup(
          backupPath,
          RestoreMode.overwrite,
        );
        expect(LedgerCoordinator.generation, generation);

        expect(result.success, isFalse);
        expect(result.errorMessage, contains('无法安全原子替换数据库'));
        final database = await liveDatabase.open();
        expect(await _count(database, AppConstants.ordersTable), 1);
        final order = (await database.query(AppConstants.ordersTable)).single;
        expect(order[AppConstants.colImagePath], originalReceiptPath);
        expect(await File(originalReceiptPath).readAsBytes(), [8, 8, 8]);
        expect(await _fileCount(imagesDirectory), originalImageCount);
        final restoreArtifacts = await File(databasePath).parent
            .list()
            .where((entity) => p.basename(entity.path).contains('.restore_'))
            .toList();
        expect(restoreArtifacts, isEmpty);
      },
    );

    test(
      'post-rename replacement error keeps the committed database and media',
      () async {
        final originalReceiptPath = p.join(imagesDirectory.path, 'receipt.png');
        await File(originalReceiptPath).writeAsBytes([8, 8, 8]);
        final database = await liveDatabase.open();
        await database.update(AppConstants.ordersTable, {
          AppConstants.colShopName: 'Current-only shop',
        });

        final postRenameFailureService = BackupService(
          appDocumentsDirectoryProvider: () async => appDirectory,
          temporaryDirectoryProvider: () async => tempDirectory,
          databasePathProvider: () async => databasePath,
          openCurrentDatabase: liveDatabase.open,
          closeCurrentDatabase: liveDatabase.close,
          appVersionProvider: () async => '0.5.2',
          atomicDatabaseFileReplacer: (stagedDatabase, liveDatabase) async {
            await stagedDatabase.rename(liveDatabase.path);
            throw StateError('simulated post-rename failure');
          },
        );

        final generation = LedgerCoordinator.generation;
        final result = await postRenameFailureService.restoreBackup(
          backupPath,
          RestoreMode.overwrite,
        );
        expect(LedgerCoordinator.generation, generation + 1);

        expect(result.success, isTrue, reason: result.errorMessage);
        expect(
          result.warningMessage,
          contains('simulated post-rename failure'),
        );
        final restoredDatabase = await liveDatabase.open();
        final order = (await restoredDatabase.query(
          AppConstants.ordersTable,
        )).single;
        expect(order[AppConstants.colShopName], 'Backup shop');
        final restoredReceiptPath = order[AppConstants.colImagePath] as String;
        expect(restoredReceiptPath, isNot(originalReceiptPath));
        expect(await File(restoredReceiptPath).readAsBytes(), [1, 2, 3, 4]);
        expect(await File(originalReceiptPath).exists(), isFalse);
        final invoice = (await restoredDatabase.query(
          AppConstants.invoicesTable,
        )).single;
        expect(
          await File(
            invoice[AppConstants.colImagePath] as String,
          ).readAsBytes(),
          [5, 6, 7],
        );
        final restoreArtifacts = await File(databasePath).parent
            .list()
            .where((entity) => p.basename(entity.path).contains('.restore_'))
            .toList();
        expect(restoreArtifacts, isEmpty);
      },
    );

    test(
      'post-commit verification failure preserves the new database bundle',
      () async {
        final copies = await privateCopies(await liveDatabase.open());
        final originalReceiptPath = p.join(imagesDirectory.path, 'receipt.png');
        await File(originalReceiptPath).writeAsBytes([8, 8, 8]);
        var rejectDatabaseOpen = false;
        final verificationFailureService = BackupService(
          appDocumentsDirectoryProvider: () async => appDirectory,
          temporaryDirectoryProvider: () async => tempDirectory,
          databasePathProvider: () async => databasePath,
          openCurrentDatabase: () async {
            if (rejectDatabaseOpen) {
              throw StateError('simulated post-commit verification failure');
            }
            return liveDatabase.open();
          },
          closeCurrentDatabase: () async {
            await liveDatabase.close();
            rejectDatabaseOpen = true;
          },
          appVersionProvider: () async => '0.5.2',
        );

        final generation = LedgerCoordinator.generation;
        final result = await verificationFailureService.restoreBackup(
          backupPath,
          RestoreMode.overwrite,
        );
        expect(LedgerCoordinator.generation, generation + 1);

        expect(result.success, isFalse);
        expect(result.errorMessage, contains('覆盖还原已提交'));
        expect(await copies.chat.exists(), isTrue);
        expect(await copies.undo.exists(), isTrue);
        expect(
          result.errorMessage,
          contains('simulated post-commit verification failure'),
        );
        final committedDatabase = await liveDatabase.open();
        final order = (await committedDatabase.query(
          AppConstants.ordersTable,
        )).single;
        final committedReceiptPath = order[AppConstants.colImagePath] as String;
        expect(committedReceiptPath, isNot(originalReceiptPath));
        expect(await File(committedReceiptPath).readAsBytes(), [1, 2, 3, 4]);
        final invoice = (await committedDatabase.query(
          AppConstants.invoicesTable,
        )).single;
        expect(
          await File(
            invoice[AppConstants.colImagePath] as String,
          ).readAsBytes(),
          [5, 6, 7],
        );
      },
    );

    test('migrates a v1 backup and enforces one invoice per order', () async {
      final legacyDatabasePath = p.join(rootDirectory.path, 'legacy_v1.db');
      final legacyDatabase = await databaseFactoryFfi.openDatabase(
        legacyDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await _createProductionSchema(
        legacyDatabase,
        databaseVersion: 1,
        createUniqueOrderIndex: false,
      );
      final orderId = await legacyDatabase.insert(AppConstants.ordersTable, {
        AppConstants.colImagePath: '',
        AppConstants.colShopName: 'Legacy shop',
        AppConstants.colAmount: 20.0,
        AppConstants.colOrderDate: '2025-01-01',
        AppConstants.colMealTime: 'dinner',
        AppConstants.colOrderNumber: 'LEGACY-1',
        AppConstants.colCreatedAt: '2025-01-01T08:00:00.000',
        AppConstants.colUpdatedAt: '2025-01-01T08:00:00.000',
      });
      final olderInvoiceId = await legacyDatabase
          .insert(AppConstants.invoicesTable, {
            AppConstants.colImagePath: '',
            AppConstants.colInvoiceNumber: 'LEGACY-OLD',
            AppConstants.colInvoiceDate: '2025-01-01T00:00:00.000',
            AppConstants.colTotalAmount: 20.0,
            AppConstants.colSellerName: 'Legacy shop',
            AppConstants.colCreatedAt: '2025-01-01T09:00:00.000',
            AppConstants.colUpdatedAt: '2025-01-01T09:00:00.000',
          });
      final newerInvoiceId = await legacyDatabase
          .insert(AppConstants.invoicesTable, {
            AppConstants.colImagePath: '',
            AppConstants.colInvoiceNumber: 'LEGACY-NEW',
            AppConstants.colInvoiceDate: '2025-01-02T00:00:00.000',
            AppConstants.colTotalAmount: 20.0,
            AppConstants.colSellerName: 'Legacy shop',
            AppConstants.colCreatedAt: '2025-01-02T09:00:00.000',
            AppConstants.colUpdatedAt: '2025-01-02T09:00:00.000',
          });
      await legacyDatabase.insert(AppConstants.invoiceOrderRelationsTable, {
        AppConstants.colInvoiceId: olderInvoiceId,
        AppConstants.colOrderId: orderId,
      });
      await legacyDatabase.insert(AppConstants.invoiceOrderRelationsTable, {
        AppConstants.colInvoiceId: newerInvoiceId,
        AppConstants.colOrderId: orderId,
      });
      await legacyDatabase.insert(AppConstants.invoiceOrderRelationsTable, {
        AppConstants.colInvoiceId: 999999,
        AppConstants.colOrderId: orderId,
      });
      await legacyDatabase.close();

      final legacyBackupPath = p.join(rootDirectory.path, 'legacy_v1.zip');
      await _writeStandaloneBackup(
        legacyBackupPath,
        databaseBytes: await File(legacyDatabasePath).readAsBytes(),
        metadata: BackupMetadata(
          appVersion: '0.4.0',
          databaseVersion: 1,
          backupTime: DateTime.utc(2025, 1, 2).toIso8601String(),
          orderCount: 1,
          invoiceCount: 2,
        ),
      );

      final validation = await service.validateBackup(legacyBackupPath);
      expect(validation.isValid, isTrue, reason: validation.errorMessage);
      expect(validation.canRestore, isTrue);

      final restored = await service.restoreBackup(
        legacyBackupPath,
        RestoreMode.overwrite,
      );
      expect(restored.success, isTrue, reason: restored.errorMessage);

      final database = await liveDatabase.open();
      final versionRows = await database.rawQuery('PRAGMA user_version');
      expect(versionRows.single.values.single, AppConstants.databaseVersion);
      final relations = await database.query(
        AppConstants.invoiceOrderRelationsTable,
      );
      expect(relations, hasLength(1));
      expect(relations.single[AppConstants.colInvoiceId], newerInvoiceId);
      expect(await database.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      await expectLater(
        database.insert(AppConstants.invoiceOrderRelationsTable, {
          AppConstants.colInvoiceId: olderInvoiceId,
          AppConstants.colOrderId: orderId,
        }),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('同名原件冲突后覆盖再两次合并，复用正确图片和 PDF 并保留合法重复行', () async {
      final db = await liveDatabase.open();
      final order = Map<String, Object?>.of((await db.query('orders')).single)
        ..remove('id');
      final invoice = Map<String, Object?>.of(
        (await db.query('invoices')).single,
      )..remove('id');
      final image = File(p.join(imagesDirectory.path, 'invoice.png'));
      await image.writeAsBytes([5, 4, 3, 2, 1]);
      invoice['image_path'] = image.path;
      final invoiceId = await db.insert('invoices', invoice);
      final orderId = await db.insert('orders', order);
      await db.insert('invoice_order_relations', {
        'invoice_id': invoiceId,
        'order_id': orderId,
      });
      final backup = await service.createBackup(backupPath);
      expect(backup.success, isTrue, reason: backup.errorMessage);
      for (final file in [
        File(order['image_path'] as String),
        image,
        File(p.join(pdfsDirectory.path, 'invoice.pdf')),
      ]) {
        await file.writeAsBytes([0, 0, 0]);
      }
      final overwrite = await service.restoreBackup(
        backupPath,
        RestoreMode.overwrite,
      );
      expect(overwrite.success, isTrue, reason: overwrite.errorMessage);
      final restored = await liveDatabase.open();
      final generation = LedgerCoordinator.generation;
      final originalOrders = await restored.query('orders', orderBy: 'id');
      final originalInvoices = await restored.query('invoices', orderBy: 'id');
      final relations = await restored.query(
        'invoice_order_relations',
        orderBy: 'order_id',
      );
      expect(originalOrders, hasLength(2));
      expect(originalInvoices, hasLength(2));
      expect(relations, hasLength(2));
      for (var i = 0; i < 2; i++) {
        final result = await service.restoreBackup(
          backupPath,
          RestoreMode.incremental,
        );
        expect(result.success, isTrue, reason: result.errorMessage);
        expect(result.warningMessage, isNull);
        expect(await restored.query('orders', orderBy: 'id'), originalOrders);
        expect(
          await restored.query('invoices', orderBy: 'id'),
          originalInvoices,
        );
        expect(
          await restored.query('invoice_order_relations', orderBy: 'order_id'),
          relations,
        );
        expect(await _fileCount(imagesDirectory), 2);
        expect(await _fileCount(pdfsDirectory), 1);
        expect(LedgerCoordinator.generation, generation);
      }
    });

    test('附件同名同长度但内容不同的两笔记录仍分别保留', () async {
      final db = await liveDatabase.open();
      await File(
        p.join(imagesDirectory.path, 'receipt.png'),
      ).writeAsBytes([4, 3, 2, 1]);
      for (var i = 0; i < 2; i++) {
        final result = await service.restoreBackup(
          backupPath,
          RestoreMode.incremental,
        );
        expect(result.success, isTrue, reason: result.errorMessage);
        expect(await _count(db, 'orders'), 2);
        expect(await _count(db, 'invoices'), 1);
        expect(await _fileCount(imagesDirectory), 2);
      }
    });

    test(
      'incremental restore is idempotent and maps conflicting media paths',
      () async {
        var database = await liveDatabase.open();
        await database.delete(AppConstants.invoiceOrderRelationsTable);
        await database.delete(AppConstants.invoicesTable);
        await database.delete(AppConstants.ordersTable);
        final conflictingPath = p.join(imagesDirectory.path, 'receipt.png');
        await File(conflictingPath).writeAsBytes([8, 8, 8]);
        await database.insert(AppConstants.ordersTable, {
          AppConstants.colImagePath: conflictingPath,
          AppConstants.colShopName: 'Existing order',
          AppConstants.colAmount: 3.0,
          AppConstants.colOrderDate: '2026-07-10',
          AppConstants.colMealTime: 'dinner',
          AppConstants.colOrderNumber: 'EXISTING-1',
          AppConstants.colCreatedAt: '2026-07-10T10:00:00.000',
          AppConstants.colUpdatedAt: '2026-07-10T10:00:00.000',
        });

        final firstRestore = await service.restoreBackup(
          backupPath,
          RestoreMode.incremental,
        );
        expect(firstRestore.success, isTrue, reason: firstRestore.errorMessage);

        database = await liveDatabase.open();
        expect(await _count(database, AppConstants.ordersTable), 2);
        expect(await _count(database, AppConstants.invoicesTable), 1);
        expect(
          await _count(database, AppConstants.invoiceOrderRelationsTable),
          1,
        );
        final importedOrder = (await database.query(
          AppConstants.ordersTable,
          where: '${AppConstants.colShopName} = ?',
          whereArgs: ['Backup shop'],
        )).single;
        final importedPath = importedOrder[AppConstants.colImagePath] as String;
        expect(importedPath, isNot(conflictingPath));
        expect(await File(importedPath).exists(), isTrue);
        expect(await File(importedPath).readAsBytes(), [1, 2, 3, 4]);
        expect(await File(conflictingPath).readAsBytes(), [8, 8, 8]);

        final imageCountAfterFirstRestore = await _fileCount(imagesDirectory);
        final secondRestore = await service.restoreBackup(
          backupPath,
          RestoreMode.incremental,
        );
        expect(
          secondRestore.success,
          isTrue,
          reason: secondRestore.errorMessage,
        );

        database = await liveDatabase.open();
        expect(await _count(database, AppConstants.ordersTable), 2);
        expect(await _count(database, AppConstants.invoicesTable), 1);
        expect(
          await _count(database, AppConstants.invoiceOrderRelationsTable),
          1,
        );
        expect(await _fileCount(imagesDirectory), imageCountAfterFirstRestore);
        final importedAgain = (await database.query(
          AppConstants.ordersTable,
          where: '${AppConstants.colShopName} = ?',
          whereArgs: ['Backup shop'],
        )).single;
        expect(importedAgain[AppConstants.colImagePath], importedPath);
      },
    );

    test(
      'post-commit progress errors do not turn an incremental restore into failure',
      () async {
        final database = await liveDatabase.open();
        await database.delete(AppConstants.invoiceOrderRelationsTable);
        await database.delete(AppConstants.invoicesTable);
        await database.delete(AppConstants.ordersTable);

        final result = await service.restoreBackup(
          backupPath,
          RestoreMode.incremental,
          onProgress: (progress) {
            if (progress >= 0.9) {
              throw StateError('simulated post-commit progress failure');
            }
          },
        );

        expect(result.success, isTrue, reason: result.errorMessage);
        expect(await _count(database, AppConstants.ordersTable), 1);
        expect(await _count(database, AppConstants.invoicesTable), 1);
        expect(
          await _count(database, AppConstants.invoiceOrderRelationsTable),
          1,
        );
      },
    );

    test('incremental relation conflicts return a visible warning', () async {
      final database = await liveDatabase.open();
      final orderId =
          (await database.query(
                AppConstants.ordersTable,
                columns: [AppConstants.colId],
              )).single[AppConstants.colId]
              as int;
      await database.delete(AppConstants.invoiceOrderRelationsTable);
      final conflictingInvoiceId = await database
          .insert(AppConstants.invoicesTable, {
            AppConstants.colImagePath: '',
            AppConstants.colInvoiceNumber: 'CONFLICTING-INVOICE',
            AppConstants.colInvoiceDate: '2026-07-17T00:00:00.000',
            AppConstants.colTotalAmount: 1.0,
            AppConstants.colSellerName: 'Existing seller',
            AppConstants.colCreatedAt: '2026-07-17T09:00:00.000',
            AppConstants.colUpdatedAt: '2026-07-17T09:00:00.000',
          });
      await database.insert(AppConstants.invoiceOrderRelationsTable, {
        AppConstants.colInvoiceId: conflictingInvoiceId,
        AppConstants.colOrderId: orderId,
      });

      final generation = LedgerCoordinator.generation;
      await _addPrivateReceipt(database);
      final result = await service.restoreBackup(
        backupPath,
        RestoreMode.incremental,
      );

      expect(result.success, isTrue, reason: result.errorMessage);
      expect(LedgerCoordinator.generation, generation);
      expect(await _count(database, 'assistant_journal'), 1);
      expect(result.warningMessage, contains('1 条订单关系'));
      expect(result.warningMessage, contains('已保留现状'));
      final relations = await database.query(
        AppConstants.invoiceOrderRelationsTable,
      );
      expect(relations, hasLength(1));
      expect(relations.single[AppConstants.colInvoiceId], conflictingInvoiceId);
    });
  });

  testWidgets('backup progress blocks barrier taps and system back', (
    tester,
  ) async {
    final tempDirectory = Directory.systemTemp.createTempSync(
      'receipt_tamer_backup_dialog_test_',
    );
    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          return tempDirectory.path;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, null);
      if (tempDirectory.existsSync()) {
        tempDirectory.deleteSync(recursive: true);
      }
    });
    PackageInfo.setMockInitialValues(
      appName: 'ReceiptTamer',
      packageName: 'com.acautomaton.receipt.tamer',
      version: '0.5.2',
      buildNumber: '1',
      buildSignature: '',
      installerStore: null,
    );
    final hangingService = _HangingBackupService();

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    showBackupDialog(context, backupService: hangingService),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建备份'));
    await tester.pump();
    expect(find.text('正在创建备份...'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('正在创建备份...'), findsOneWidget);

    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    expect(find.text('正在创建备份...'), findsOneWidget);

    hangingService.completeWithFailure();
    await tester.pumpAndSettle();
    expect(find.text('备份失败'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
  });
}

class _LiveDatabaseHarness {
  _LiveDatabaseHarness(this.path);

  final String path;
  Database? _database;

  Future<Database> open() async {
    final current = _database;
    if (current != null && current.isOpen) return current;
    _database = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        singleInstance: false,
        onConfigure: (database) => database.execute('PRAGMA foreign_keys = ON'),
      ),
    );
    return _database!;
  }

  Future<void> close() async {
    final current = _database;
    _database = null;
    if (current != null && current.isOpen) await current.close();
  }
}

class _HangingBackupService extends BackupService {
  final Completer<BackupResult> _completer = Completer<BackupResult>();

  @override
  Future<BackupResult> createBackup(
    String outputPath, {
    void Function(double progress)? onProgress,
  }) {
    return _completer.future;
  }

  void completeWithFailure() {
    _completer.complete(
      BackupResult(success: false, errorMessage: 'expected test failure'),
    );
  }
}

Future<void> _createProductionSchema(
  Database database, {
  int databaseVersion = AppConstants.databaseVersion,
  bool createUniqueOrderIndex = true,
}) async {
  await database.execute('''
    CREATE TABLE ${AppConstants.ordersTable} (
      ${AppConstants.colId} INTEGER PRIMARY KEY AUTOINCREMENT,
      ${AppConstants.colImagePath} TEXT NOT NULL,
      ${AppConstants.colShopName} TEXT,
      ${AppConstants.colAmount} REAL,
      ${AppConstants.colOrderDate} TEXT,
      ${AppConstants.colMealTime} TEXT,
      ${AppConstants.colOrderNumber} TEXT,
      ${AppConstants.colCreatedAt} TEXT NOT NULL,
      ${AppConstants.colUpdatedAt} TEXT NOT NULL
    )
  ''');
  await database.execute('''
    CREATE TABLE ${AppConstants.invoicesTable} (
      ${AppConstants.colId} INTEGER PRIMARY KEY AUTOINCREMENT,
      ${AppConstants.colImagePath} TEXT NOT NULL,
      ${AppConstants.colInvoiceNumber} TEXT,
      ${AppConstants.colInvoiceDate} TEXT,
      ${AppConstants.colTotalAmount} REAL,
      ${AppConstants.colSellerName} TEXT DEFAULT '',
      ${AppConstants.colCreatedAt} TEXT NOT NULL,
      ${AppConstants.colUpdatedAt} TEXT NOT NULL
    )
  ''');
  await database.execute('''
    CREATE TABLE ${AppConstants.invoiceOrderRelationsTable} (
      ${AppConstants.colInvoiceId} INTEGER NOT NULL,
      ${AppConstants.colOrderId} INTEGER NOT NULL,
      PRIMARY KEY (${AppConstants.colInvoiceId}, ${AppConstants.colOrderId}),
      FOREIGN KEY (${AppConstants.colInvoiceId})
        REFERENCES ${AppConstants.invoicesTable}(${AppConstants.colId})
        ON DELETE CASCADE,
      FOREIGN KEY (${AppConstants.colOrderId})
        REFERENCES ${AppConstants.ordersTable}(${AppConstants.colId})
        ON DELETE CASCADE
    )
  ''');
  if (createUniqueOrderIndex) {
    await database.execute('''
      CREATE UNIQUE INDEX idx_invoice_order_relations_order_id
      ON ${AppConstants.invoiceOrderRelationsTable}(${AppConstants.colOrderId})
    ''');
  }
  await database.execute('PRAGMA user_version = $databaseVersion');
}

Future<void> _seedBaseline(
  Database database, {
  required Directory imagesDirectory,
  required Directory pdfsDirectory,
}) async {
  final imagePath = p.join(imagesDirectory.path, 'receipt.png');
  final pdfPath = p.join(pdfsDirectory.path, 'invoice.pdf');
  await File(imagePath).writeAsBytes([1, 2, 3, 4]);
  await File(pdfPath).writeAsBytes([5, 6, 7]);
  final orderId = await database.insert(AppConstants.ordersTable, {
    AppConstants.colImagePath: imagePath,
    AppConstants.colShopName: 'Backup shop',
    AppConstants.colAmount: 12.5,
    AppConstants.colOrderDate: '2026-07-01',
    AppConstants.colMealTime: 'lunch',
    AppConstants.colOrderNumber: 'ORDER-1',
    AppConstants.colCreatedAt: '2026-07-01T10:00:00.000',
    AppConstants.colUpdatedAt: '2026-07-01T10:00:00.000',
  });
  final invoiceId = await database.insert(AppConstants.invoicesTable, {
    AppConstants.colImagePath: pdfPath,
    AppConstants.colInvoiceNumber: 'INVOICE-1',
    AppConstants.colInvoiceDate: '2026-07-01T00:00:00.000',
    AppConstants.colTotalAmount: 12.5,
    AppConstants.colSellerName: 'Backup shop',
    AppConstants.colCreatedAt: '2026-07-01T11:00:00.000',
    AppConstants.colUpdatedAt: '2026-07-01T11:00:00.000',
  });
  await database.insert(AppConstants.invoiceOrderRelationsTable, {
    AppConstants.colInvoiceId: invoiceId,
    AppConstants.colOrderId: orderId,
  });
}

Future<int> _count(Database database, String table) async {
  final rows = await database.rawQuery('SELECT COUNT(*) AS count FROM $table');
  return (rows.single['count'] as num).toInt();
}

Future<int> _fileCount(Directory directory) async {
  return (await directory.list().where((entity) => entity is File).toList())
      .length;
}

Future<void> _writeArchiveVariant(
  String sourcePath,
  String destinationPath, {
  bool Function(String name)? keepEntry,
  List<int>? replacementDatabase,
  String Function(String name)? entryNameTransform,
  Map<String, List<int>> entryReplacements = const {},
  Map<String, dynamic> Function(Map<String, dynamic> manifest)?
  manifestTransform,
}) async {
  final sourceArchive = ZipDecoder().decodeBytes(
    await File(sourcePath).readAsBytes(),
  );
  final destinationArchive = Archive();
  for (final entry in sourceArchive) {
    if (!entry.isFile) continue;
    final name = entry.name.replaceAll('\\', '/');
    if (keepEntry != null && !keepEntry(name)) continue;
    var bytes = entryReplacements[name] ?? List<int>.from(entry.content);
    if (name == 'database/${AppConstants.databaseName}' &&
        replacementDatabase != null) {
      bytes = replacementDatabase;
    }
    if (name == 'manifest.json' && manifestTransform != null) {
      final manifest = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(bytes)) as Map,
      );
      bytes = utf8.encode(jsonEncode(manifestTransform(manifest)));
    }
    final destinationName = entryNameTransform?.call(name) ?? name;
    destinationArchive.addFile(
      ArchiveFile(destinationName, bytes.length, bytes),
    );
  }
  await File(
    destinationPath,
  ).writeAsBytes(ZipEncoder().encode(destinationArchive));
}

Future<void> _writeStandaloneBackup(
  String destinationPath, {
  required List<int> databaseBytes,
  required BackupMetadata metadata,
  Map<String, List<int>> images = const {},
  Map<String, List<int>> pdfs = const {},
}) async {
  final archive = Archive()
    ..addFile(
      ArchiveFile.string('manifest.json', jsonEncode(metadata.toJson())),
    )
    ..addFile(
      ArchiveFile(
        'database/${AppConstants.databaseName}',
        databaseBytes.length,
        databaseBytes,
      ),
    );
  for (final entry in images.entries) {
    archive.addFile(
      ArchiveFile('images/${entry.key}', entry.value.length, entry.value),
    );
  }
  for (final entry in pdfs.entries) {
    archive.addFile(
      ArchiveFile('pdfs/${entry.key}', entry.value.length, entry.value),
    );
  }
  await File(destinationPath).writeAsBytes(ZipEncoder().encode(archive));
}

Future<void> _addPrivateReceipt(Database db) async {
  await db.insert('assistant_preferences', {
    'topic': 'SECRET_TOPIC',
    'value': 'SECRET_PREFERENCE',
    'source': 1,
    'changed': 2,
  });
  await db.update('assistant_runtime', {'snapshot': 'SECRET_AGENT_STATE'});
  await db.insert('assistant_episodes', {
    'session': 'private',
    'episode': 'past',
    'part': 0,
    'payload': utf8.encode('SECRET_EPISODE'),
  });
  await db.insert('assistant_save', {'id': 1});
  await db.insert('assistant_pending_links', {
    'batch': 'SECRET_PENDING',
    'invoice_id': 1,
  });
  await db.insert('assistant_order_basis', {
    'order_id': 1,
    'manual': 0,
    'billable': 2350,
  });
  final seq = await db.insert('assistant_journal', {
    'op': 'private',
    'batch': 'b',
    'branch': 'x',
    'turn': 1,
    'kind': 'test',
    'payload': 'SECRET_PREVIOUS_VALUE',
    'stamp': 'before',
    'at_ms': 1,
  });
  await db.insert('assistant_replay_pending', {
    'seq': seq,
    'batch': 'SECRET_REPLAY_PENDING',
    'invoice_id': 1,
  });
  await db.insert('assistant_replay_basis', {
    'seq': seq,
    'delivery': 180,
    'billable': 3330,
  });
}
