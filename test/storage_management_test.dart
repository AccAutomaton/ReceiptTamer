import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_theme.dart';
import 'package:receipt_tamer/presentation/screens/settings/storage_management_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';

class _Storage extends FileService {
  var error = false;
  var cleanups = 0;
  @override
  Future<Map<String, int>> getStorageUsage() async {
    if (error) throw StateError('cannot measure files');
    return {
      'images': 134217728,
      'pdfs': 82822,
      'data': 1048576,
      'model': 2033039382,
      'inbox': 8321,
      'assistant': 32424234123,
      'cache': cleanups == 0 ? 4096 : 0,
    };
  }

  @override
  Future<({int deleted, int failed})> clearCache() async {
    cleanups++;
    return (deleted: 2, failed: 0);
  }
}

Future<void> _open(WidgetTester tester, _Storage storage) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: HyperTheme(child: StorageManagementScreen(files: storage)),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  tearDown(AppNotice.dismiss);
  for (final size in [const Size(320, 568), const Size(685, 320)]) {
    testWidgets('存储占用大字号显示每项大小，清理须再次确认 $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final storage = _Storage();
      await _open(tester, storage);
      for (final label in ['助手', '待导入', '4.0 KB', '清理缓存']) {
        final item = find.text(label);
        await Scrollable.ensureVisible(tester.element(item), alignment: .55);
        await tester.pumpAndSettle();
        expect(item.hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text('清理缓存'));
      await tester.pumpAndSettle();
      expect(find.textContaining('将移除 4.0 KB'), findsOneWidget);
      expect(storage.cleanups, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(storage.cleanups, 0);
      await tester.tap(find.text('清理缓存'));
      await tester.pumpAndSettle();
      final confirm = find.text('清理缓存').last;
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(storage.cleanups, 1);
      expect(find.text('暂无缓存'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('读取失败显示重试，不以零占用代替', (tester) async {
    final storage = _Storage()..error = true;
    await _open(tester, storage);
    expect(find.text('暂无缓存'), findsNothing);
    expect(find.text('无法读取存储占用'), findsOneWidget);
    storage.error = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('清理缓存'), findsOneWidget);
  });
}
