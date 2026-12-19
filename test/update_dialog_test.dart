import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/models/app_version.dart';
import 'package:receipt_tamer/data/services/update_service.dart';
import 'package:receipt_tamer/presentation/widgets/common/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _version = AppVersion(
  version: '2.0.12-beta.13',
  tagName: 'v2.0.12-beta.13',
  changelog: '## 更新\n\n- 第一项\n- 第二项\n- 第三项\n\n---\n\n更多内容',
  downloadUrl: 'https://example.invalid/app.apk',
  fileSize: 1024 * 1024,
);

class _ControlledDownload extends UpdateService {
  final requests = <Completer<DownloadResult>>[];
  void Function(DownloadProgress)? report;
  int cancelled = 0;

  @override
  Future<bool> isWifiConnection() async => true;
  @override
  Future<int> getExistingDownloadSize(String url) async => 128;
  @override
  void cancelDownload() {
    cancelled++;
  }

  @override
  Future<DownloadResult> downloadApkWithResume(
    String url, {
    void Function(DownloadProgress)? onProgress,
    bool forceRestart = false,
    int? expectedTotalBytes,
  }) {
    report = onProgress;
    final pending = Completer<DownloadResult>();
    requests.add(pending);
    return pending.future;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in [const Size(320, 568), const Size(640, 320)]) {
    testWidgets('深色大字号下长版本说明可滚动，三个操作都可达 $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.textScaleFactorTestValue = 1.85;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var ignored = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => UpdateDialog.show(
                    context,
                    _version,
                    onIgnore: () => ignored = true,
                  ),
                  child: const Text('检查更新'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final label in ['立即更新', '稍后提醒', '忽略此版本']) {
        final button = find.text(label);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text('忽略此版本'));
      await tester.pumpAndSettle();
      expect(ignored, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  for (final systemBack in [false, true]) {
    testWidgets('取消下载后晚到的进度与结果不会关闭新打开的界面，系统返回 $systemBack', (tester) async {
      final service = _ControlledDownload();
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => UpdateDialog.startDownloadAndInstall(
                      context,
                      _version,
                      updateService: service,
                    ),
                    child: const Text('开始'),
                  ),
                  TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const Dialog(child: Text('新操作')),
                    ),
                    child: const Text('打开'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('开始'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(service.requests, hasLength(1));
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text('取消'));
      }
      await tester.pumpAndSettle();
      expect(service.cancelled, 1);
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      service.report!(
        const DownloadProgress(
          downloadedBytes: 8,
          totalBytes: 16,
          progress: .5,
          speed: 16,
        ),
      );
      service.requests.single.complete(
        const DownloadResult(success: true, filePath: 'unused.apk'),
      );
      await tester.pumpAndSettle();
      expect(find.text('新操作'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
