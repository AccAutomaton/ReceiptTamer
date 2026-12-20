import 'dart:async';
import 'package:receipt_tamer/data/services/model_asset_service.dart';
import 'package:receipt_tamer/presentation/screens/settings/model_install_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:receipt_tamer/presentation/screens/settings/model_management_screen.dart';

void main() {
  testWidgets('模型管理同时提供本地安装和云端供应商配置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: ModelManagementScreen())),
    );
    await tester.pump();

    expect(find.text('选择适合你的录入方式'), findsNothing);
    expect(find.text('本地模型'), findsOneWidget);
    expect(find.text('安装'), findsOneWidget);
    expect(find.text('云端模型'), findsOneWidget);
  });
  testWidgets('助手入口直接打开模型供应商配置，手动表单仍可从设置进入本地模型', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: ModelManagementScreen(providerOnly: true)),
      ),
    );
    await tester.pump();
    expect(find.text('模型供应商'), findsOneWidget);
    expect(find.text('云端模型'), findsOneWidget);
    expect(find.text('本地模型'), findsNothing);
    expect(find.text('选择适合你的录入方式'), findsNothing);
  });

  testWidgets(
    'download back waits for cancellation and ignores late progress',
    (tester) async {
      final service = _Installer();
      addTearDown(service.dispose);
      tester.view.physicalSize = const Size(640, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final result = await _open(tester, service);
      service.report();
      await tester.pump();
      expect(find.text('llm.mnn.weight'), findsOneWidget);
      expect(find.text('3 / 4'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(service.cancel!.cancelled, isTrue);
      expect(find.text('正在取消'), findsOneWidget);
      service.pending.completeError(const ModelDownloadCancelledException());
      await tester.pumpAndSettle();
      expect(result.value, ModelInstallOutcome.cancelled);
      expect(find.text('模型设置页'), findsOneWidget);
      service.report();
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a failed download retries on the same dialog and protects installation',
    (tester) async {
      final service = _Installer();
      addTearDown(service.dispose);
      final result = await _open(tester, service);
      service.pending.completeError(TimeoutException('details hidden'));
      await tester.pumpAndSettle();
      expect(find.textContaining('details hidden'), findsNothing);
      expect(find.text('下载失败'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(service.requests, 2);
      service.install!();
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(service.cancel!.cancelled, isFalse);
      expect(find.text('正在安装模型'), findsOneWidget);
      service.pending.complete(
        const ModelInstallResult(installed: true, modelPath: '', sizeBytes: 1),
      );
      await tester.pumpAndSettle();
      expect(result.value, ModelInstallOutcome.installed);
      expect(find.text('模型设置页'), findsOneWidget);
    },
  );

  testWidgets('closing the installer does not dismiss a newer route', (
    tester,
  ) async {
    final service = _Installer();
    addTearDown(service.dispose);
    final result = await _open(tester, service);
    showDialog<void>(
      context: tester.element(find.byType(ModelInstallDialog)),
      builder: (_) => const Dialog(child: Text('新对话框')),
    );
    await tester.pump(const Duration(milliseconds: 360));
    service.pending.complete(
      const ModelInstallResult(installed: true, modelPath: '', sizeBytes: 1),
    );
    await tester.pumpAndSettle();
    expect(result.value, ModelInstallOutcome.installed);
    expect(find.text('新对话框'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('模型设置页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<ValueNotifier<ModelInstallOutcome?>> _open(
  WidgetTester tester,
  _Installer service,
) async {
  final result = ValueNotifier<ModelInstallOutcome?>(null);
  addTearDown(result.dispose);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: const TextScaler.linear(1.85)),
        child: child!,
      ),
      home: const Scaffold(body: Text('模型设置页')),
    ),
  );
  showDialog<ModelInstallOutcome>(
    context: tester.element(find.text('模型设置页')),
    barrierDismissible: false,
    builder: (_) =>
        ModelInstallDialog(service: service, source: ModelSource.mirror),
  ).then((outcome) => result.value = outcome);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return result;
}

class _Installer extends ModelAssetService {
  int requests = 0;
  void Function(ModelDownloadProgress)? progress;
  void Function()? install;
  ModelDownloadCancellation? cancel;
  late Completer<ModelInstallResult> pending;
  @override
  Future<int> getExistingDownloadSize() async => 200;
  @override
  Future<ModelInstallResult> downloadDefaultModel({
    bool resume = true,
    Uri? repositoryUrl,
    void Function(ModelDownloadProgress)? onProgress,
    bool Function()? shouldCancel,
    ModelDownloadCancellation? cancellation,
    void Function()? onInstalling,
  }) {
    requests++;
    progress = onProgress;
    install = onInstalling;
    cancel = cancellation;
    pending = Completer<ModelInstallResult>();
    return pending.future;
  }

  void report() => progress!(
    const ModelDownloadProgress(
      downloadedBytes: 110,
      totalBytes: 220,
      progress: .5,
      speedBytesPerSecond: 20,
      wasResumed: true,
      fileIndex: 3,
      fileCount: 4,
      fileName: 'llm.mnn.weight',
      sourceHost: 'example.invalid',
    ),
  );
}
