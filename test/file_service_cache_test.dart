import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/data/services/model_asset_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  const storageChannel = MethodChannel('com.acautomaton.receipt.tamer/storage');
  late Directory rootDir;
  late Directory docsDir;
  late Directory filesDir;
  late Directory tempDir;

  setUp(() async {
    rootDir = await Directory.systemTemp.createTemp(
      'receipt_tamer_file_service_test_',
    );
    docsDir = Directory(p.join(rootDir.path, 'docs'))..createSync();
    filesDir = Directory(p.join(rootDir.path, 'files'))..createSync();
    tempDir = Directory(p.join(rootDir.path, 'cache'))..createSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          return switch (call.method) {
            'getApplicationDocumentsDirectory' => docsDir.path,
            'getTemporaryDirectory' => tempDir.path,
            _ => null,
          };
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, (call) async {
          return switch (call.method) {
            'getFilesDirPath' => filesDir.path,
            _ => null,
          };
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, null);
    if (await rootDir.exists()) {
      await rootDir.delete(recursive: true);
    }
  });

  for (final pdf in [false, true]) {
    test('编辑${pdf ? 'PDF' : '图片'}只复用本记录已入库的附件，临时或替换文件保留独立副本', () async {
      final service = FileService();
      final directory = pdf
          ? await service.getPdfsDirectory()
          : await service.getImagesDirectory();
      final source = File(
        p.join(tempDir.path, pdf ? 'receipt.pdf' : 'receipt.png'),
      )..writeAsBytesSync([1, 2, 3]);
      Future<String> save(File file, String? previous) => service
          .saveReceiptAttachment(file, isPdf: pdf, previousPath: previous);
      final original = await save(source, source.path);
      expect(p.dirname(original), directory.path);
      expect(await save(File(original), original), original);
      expect(await directory.list().length, 1);
      final another = await save(File(original), null);
      expect(another, isNot(original));
      source.writeAsBytesSync([4, 5, 6]);
      final replacement = await save(source, original);
      expect(await File(replacement).readAsBytes(), [4, 5, 6]);
      expect(await File(original).readAsBytes(), [1, 2, 3]);
      expect(await directory.list().length, 3);
      source.writeAsBytesSync([]);
      await expectLater(
        save(source, original),
        throwsA(isA<ReceiptFileUnavailable>()),
      );
      await File(original).delete();
      await expectLater(
        save(File(original), original),
        throwsA(isA<ReceiptFileUnavailable>()),
      );
    });
  }

  test(
    'archive staging is scoped to an owned copy with the matching extension',
    () async {
      const doc = (
        subDir: 'materials/20261220',
        file: DownloadedFileReference(
          path: '/Download/a.pdf',
          name: 'a.pdf',
          uri: 'content://media/external/downloads/34',
        ),
      );
      final staged = p.join(tempDir.path, 'receipt_document_123.pdf');
      var result = staged;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(storageChannel, (call) async {
            expect(call.method, 'stageSavedDocument');
            expect(call.arguments, {
              'subDir': doc.subDir,
              'fileName': 'a.pdf',
              'fileUri': doc.file.uri,
            });
            return result;
          });
      final files = FileService();
      expect(await files.stageSavedDocument(doc), staged);
      result = p.join(docsDir.path, 'receipt_document_123.pdf');
      expect(await files.stageSavedDocument(doc), isNull);
      result = p.join(tempDir.path, 'receipt_document_123.zip');
      expect(await files.stageSavedDocument(doc), isNull);
      result = p.join(tempDir.path, 'other.pdf');
      expect(await files.stageSavedDocument(doc), isNull);
    },
  );

  test('助手原件、待办和分享单独统计，清空缓存保留这些文件', () async {
    final history = Directory(p.join(docsDir.path, 'assistant_history'))
      ..createSync();
    final tasks = Directory(p.join(filesDir.path, 'assistant_tasks'))
      ..createSync();
    final staged = File(p.join(rootDir.path, 'shared.pdf'))
      ..writeAsBytesSync([2, 3, 4]);
    final share = ShareHandlerService().sharedMediaNotifier;
    addTearDown(() => share.value = null);
    share.value = [
      SharedMediaItem(path: staged.path, type: SharedMediaType.file),
    ];
    File(p.join(history.path, 'proof.jpg')).writeAsBytesSync([1, 2]);
    File(p.join(tasks.path, 'run.json')).writeAsBytesSync([1, 2, 3, 4]);
    File(p.join(tempDir.path, 'temporary')).writeAsBytesSync([1, 2]);
    File(p.join(docsDir.path, 'temp_restore.db')).writeAsBytesSync([1]);
    final service = FileService();
    final initial = await service.getStorageUsage();
    expect(initial['assistant'], 6);
    expect(initial['inbox'], 3);
    expect(initial['cache'], 3);
    expect(await service.clearCache(), (deleted: 2, failed: 0));
    expect(await service.getStorageUsage(), {...initial, 'cache': 0});
  });

  test(
    'model download cache is counted as cache storage and cleaned as temp files',
    () async {
      final downloadDir = Directory(
        p.join(tempDir.path, '${ModelAssetService.modelDirName}.download'),
      )..createSync(recursive: true);
      await File(
        p.join(downloadDir.path, 'llm.mnn.weight.part'),
      ).writeAsBytes([1, 2, 3]);
      await File(
        p.join(downloadDir.path, 'llm.mnn.weight.part.json'),
      ).writeAsString('{"etag":"weight"}');

      final service = FileService();

      final beforeUsage = await service.getStorageUsage();
      expect(beforeUsage['cache'], 20);

      final deletedCount = await service.cleanTempFiles();
      final afterUsage = await service.getStorageUsage();

      expect(deletedCount, 2);
      expect(afterUsage['cache'], 0);
      expect(await downloadDir.exists(), isFalse);
    },
  );

  test(
    'legacy APK-extracted model directory is counted as model storage',
    () async {
      final modelDir = Directory(
        p.join(filesDir.path, ModelAssetService.modelDirName),
      )..createSync(recursive: true);
      await File(p.join(modelDir.path, 'llm_config.json')).writeAsString('{}');
      await File(p.join(modelDir.path, 'llm.mnn')).writeAsBytes([1, 2]);
      await File(
        p.join(modelDir.path, 'llm.mnn.weight'),
      ).writeAsBytes([3, 4, 5]);
      await File(p.join(modelDir.path, 'tokenizer.txt')).writeAsString('token');

      final usage = await FileService().getStorageUsage();

      expect(usage['model'], 12);
    },
  );
}
