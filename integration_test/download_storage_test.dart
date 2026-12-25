import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:receipt_tamer/data/services/file_service.dart';

// On a disposable device, enable DOWNLOAD_STORAGE_TEST and grant the legacy
// storage prompt on API 24–28. Leaves two small synthetic exports in Downloads.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('重复导出时，实际名称、URI 和回读内容一一对应', (tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    final service = FileService();
    final dir = await (await getTemporaryDirectory()).createTemp('exports_');
    addTearDown(() => dir.delete(recursive: true));
    const subDir = 'materials/20261226';
    final name = '同名导出_${DateTime.now().microsecondsSinceEpoch}.pdf';
    final exports = await Future.wait([
      for (final n in [1, 2])
        File('${dir.path}/$n.pdf')
            .writeAsString('%PDF-1.4\n% test $n\n%%EOF')
            .then(
              (f) => service.copyToDownloadDirectoryReference(
                f.path,
                customFileName: name,
                subDir: subDir,
              ),
            ),
    ]);
    expect(exports, everyElement(isNotNull));
    expect(exports.map((e) => e!.name).toSet(), hasLength(2));
    expect(exports.map((e) => e!.uri).toSet(), hasLength(2));
    final rows = await service.listFilesInDirectory(subDir: subDir);
    for (final (i, ref) in exports.indexed) {
      final saved = ref!;
      expect(saved.path, endsWith('/${saved.name}'));
      expect(
        rows.singleWhere((r) => r['uri'] == saved.uri)['name'],
        saved.name,
      );
      final staged = File(
        (await service.stageSavedDocument((subDir: subDir, file: saved)))!,
      );
      addTearDown(staged.delete);
      expect(await staged.readAsString(), contains('test ${i + 1}'));
    }
  }, skip: !const bool.fromEnvironment('DOWNLOAD_STORAGE_TEST'));
}
