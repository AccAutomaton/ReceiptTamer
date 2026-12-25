import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/models/backup_metadata.dart';
import 'package:receipt_tamer/data/services/backup_service.dart';
import 'package:receipt_tamer/presentation/widgets/settings/backup_restore_review.dart';

void main() {
  const metadata = BackupMetadata(
    appVersion: '1.0.0',
    databaseVersion: 2,
    backupTime: '2026-12-20T04:33:10',
    orderCount: 39,
    invoiceCount: 16,
    imageCount: 47,
    pdfCount: 8,
  );
  for (final mode in RestoreMode.values) {
    final overwrite = mode == RestoreMode.overwrite;
    testWidgets('还原前核对文件和记录，返回可以改选方式，只有最后确认才写入 $mode', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = overwrite
          ? const Size(320, 640)
          : const Size(640, 320);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final applied = <RestoreMode>[];
      int cancelled = 0;
      int opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: 1.85,
            maxScaleFactor: 1.85,
            child: child!,
          ),
          home: BackupRestoreReview(
            fileName: 'Backup_2026-12-20.zip',
            metadata: metadata,
            versionWarning: true,
            appVersion: '1.1.0',
            databaseVersion: 3,
            onRestore: applied.add,
            onOpen: () => opened++,
            onCancel: () => cancelled++,
          ),
        ),
      );
      Future<void> choose(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.pumpAndSettle();
        await tester.tap(find.text(text));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      expect(find.text('备份版本不同'), findsOneWidget);
      expect(find.text('覆盖还原'), findsNothing);
      await choose('继续还原');
      for (final title in [
        '39 笔订单',
        '16 张发票',
        '47 张图片',
        '8 份 PDF',
        'Backup_2026-12-20.zip',
      ]) {
        expect(find.text(title), findsOneWidget);
      }
      await choose(overwrite ? '增量还原' : '覆盖还原');
      expect(find.textContaining('撤销记录'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(cancelled, 0);
      expect(find.text('选择还原方式'), findsOneWidget);
      await choose('用其他应用打开');
      expect(opened, 1);
      expect(applied, isEmpty);
      final action = overwrite ? '覆盖还原' : '增量还原';
      await choose(action);
      expect(applied, isEmpty);
      expect(find.text(overwrite ? '替换当前账本？' : '合并到当前账本？'), findsOneWidget);
      expect(
        find.textContaining(overwrite ? '无法从备份找回' : '保留聊天记录'),
        findsOneWidget,
      );
      await choose(action);
      expect(applied, [mode]);
    });
  }
}
