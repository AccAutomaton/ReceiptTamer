import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/data/services/receipt_media.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory root;
  late Database db;
  late OrderRepository orders;
  late InvoiceRepository invoices;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  File make(String path) =>
      File(p.join(root.path, path))..createSync(recursive: true);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('receipt_media_');
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createBusinessSchema(db);
    await AssistantSchema.install(db);
    orders = OrderRepository(database: db);
    invoices = InvoiceRepository(database: db);
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(paths, null);
    await db.close();
    await root.delete(recursive: true);
  });

  test('换图及删除只回收最后一次引用，聊天和外部文件不受影响', () async {
    final old = make('receipt_images/old.png');
    final next = make('receipt_images/next.png');
    final pdf = make('receipt_pdfs/new.pdf');
    final order = await orders.create(Order(imagePath: old.path));
    final invoice = await invoices.create(Invoice(imagePath: old.path));
    await orders.update(Order(id: order, imagePath: next.path));
    expect(old.existsSync(), isTrue);
    await invoices.update(Invoice(id: invoice, imagePath: pdf.path));
    expect(old.existsSync(), isFalse);
    await invoices.delete(invoice);
    await orders.delete(order);
    expect(next.existsSync(), isFalse);
    expect(pdf.existsSync(), isFalse);
    for (final file in [
      make('assistant_history/chat/original.png'),
      make('other/input.png'),
    ]) {
      await orders.delete(await orders.create(Order(imagePath: file.path)));
      expect(file.existsSync(), isTrue);
    }
  });

  test('写入回滚保留原件，仍被助手回滚快照引用时暂缓回收', () async {
    final old = make('receipt_images/retained.png');
    final id = await orders.create(Order(imagePath: old.path));
    await expectLater(
      ReceiptMedia.change(db, 'orders', id, (tx) async {
        await tx.delete('orders');
        throw StateError('cancel');
      }),
      throwsStateError,
    );
    expect((await orders.getById(id))!.imagePath, old.path);
    expect(old.existsSync(), isTrue);
    await db.insert('assistant_journal', {
      'op': 'op',
      'batch': 'b',
      'branch': 'c',
      'turn': 1,
      'kind': 'order',
      'payload': jsonEncode({
        'row': {'image_path': old.path},
      }),
      'stamp': '{}',
      'at_ms': 1,
    });
    await orders.delete(id);
    expect(old.existsSync(), isTrue);
    await AssistantJournal(database: db, directory: root).reconcile();
    expect(old.existsSync(), isFalse);
  });
}
