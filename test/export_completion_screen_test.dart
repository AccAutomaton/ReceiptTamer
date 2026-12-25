import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:receipt_tamer/presentation/screens/export/export_attachment_issues.dart';
import 'package:receipt_tamer/data/services/meal_proof_export_service.dart';
import 'package:receipt_tamer/data/models/daily_meal_details.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/meal_details_export_service.dart';
import 'package:receipt_tamer/presentation/screens/export/meal_details_preview_screen.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';
import 'package:receipt_tamer/presentation/screens/export/export_completion_screen.dart';

import 'goldens/fixtures/ledger_visual_fixtures.dart';

void main() {
  testWidgets('明细日期异常时保留 PDF 成果并可直接查看问题订单', (tester) async {
    _configureTestViewport(tester);
    final issue = ExportAttachmentIssues.from(
      InvalidMealDetailsOrders([
        (
          order: LedgerVisualFixtures.orders.first.copyWith(
            id: 628,
            orderDate: null,
          ),
          fields: ['日期'],
        ),
      ]),
    )!;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => ExportCompletionScreen(
            results: [
              _success(ExportMaterialType.mealProof),
              ExportMaterialResult(
                type: ExportMaterialType.mealDetails,
                status: ExportMaterialStatus.failure,
                message: issue.title,
                issues: issue.items,
                retry: () async => _success(ExportMaterialType.mealDetails),
              ),
            ],
            subDir: 'materials/20261002',
            sessionDirectory: Directory(
              '${Directory.systemTemp.path}/receipt_invalid_meal_test',
            ),
          ),
        ),
        GoRoute(path: '/orders/628', builder: (_, _) => const Text('订单 628')),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('1 笔订单的日期需核对'), findsOneWidget);
    expect(find.text('打开'), findsOneWidget);
    await tester.tap(find.text('查看订单'));
    await tester.pumpAndSettle();
    expect(find.text('订单 628'), findsOneWidget);
  });

  testWidgets('shows three outcomes and replaces a failed retry result', (
    tester,
  ) async {
    _configureTestViewport(tester);

    final sessionDirectory = Directory(
      '${Directory.systemTemp.path}/receipt_export_completion_widget_test',
    );
    final results = <ExportMaterialResult>[
      _success(ExportMaterialType.mealProof),
      ExportMaterialResult(
        type: ExportMaterialType.invoice,
        status: ExportMaterialStatus.failure,
        message: '发票附件不可用',
        retry: () async => _success(ExportMaterialType.invoice),
      ),
      const ExportMaterialResult(
        type: ExportMaterialType.mealDetails,
        status: ExportMaterialStatus.notSelected,
        message: '本次没有选择生成',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: ExportCompletionScreen(
          results: results,
          subDir: 'materials/20260723',
          sessionDirectory: sessionDirectory,
        ),
      ),
    );

    expect(find.text('用餐证明'), findsOneWidget);
    expect(find.text('发票'), findsOneWidget);
    expect(find.text('用餐明细'), findsOneWidget);
    expect(find.text('已导出'), findsOneWidget);
    expect(find.text('导出失败'), findsOneWidget);
    expect(find.text('未选择'), findsOneWidget);
    expect(find.text('发票附件不可用'), findsOneWidget);
    expect(find.text('已保存 1 项 · 1 项失败'), findsOneWidget);
    expect(find.text('分享全部成功项'), findsOneWidget);
    expect(find.text('打包 ZIP 后分享'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('导出失败'), findsNothing);
    expect(find.text('已导出'), findsNWidgets(2));
    expect(find.text('发票附件不可用'), findsNothing);
  });

  testWidgets('全失败不提示已保存，重试期间保护会话，失效快照不显示空操作', (tester) async {
    _configureTestViewport(tester);
    tester.view.physicalSize = const Size(640, 1136);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final retry = Completer<ExportMaterialResult>();
    await tester.pumpWidget(
      MaterialApp(
        home: ExportCompletionScreen(
          results: [
            ExportMaterialResult(
              type: ExportMaterialType.mealProof,
              status: ExportMaterialStatus.failure,
              message: '缺少截图',
              retry: () => retry.future,
            ),
          ],
          subDir: 'materials/20260723',
          sessionDirectory: Directory(
            '${Directory.systemTemp.path}/receipt_export_retry_widget_test',
          ),
        ),
      ),
    );
    expect(find.text('导出结果'), findsOneWidget);
    expect(find.text('1 项失败'), findsOneWidget);
    expect(find.textContaining('已保存'), findsNothing);
    final pop = find.byKey(const ValueKey('export-completion-pop-scope'));
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(tester.widget<PopScope>(pop).canPop, isFalse);
    retry.complete(
      const ExportMaterialResult(
        type: ExportMaterialType.mealProof,
        status: ExportMaterialStatus.failure,
        message: '账本已变化，请返回重新生成整组材料',
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<PopScope>(pop).canPop, isTrue);
    expect(find.text('重试'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同一店铺订单缺图时可按单号跳到指定一笔', (tester) async {
    _configureTestViewport(tester);
    final first = LedgerVisualFixtures.orders.first;
    final second = first.copyWith(
      id: 628,
      orderNumber: 'QA00628',
      amount: 24.60,
    );
    final missing = ExportAttachmentIssues.from(
      MealProofAttachmentUnavailableException([first, second]),
    )!;
    int? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected = await chooseExportAttachment(
                  context,
                  missing.items,
                  title: missing.title,
                );
              },
              child: const Text('查看订单'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('查看订单'));
    await tester.pumpAndSettle();
    expect(find.text('2 笔订单截图缺失或损坏'), findsOneWidget);
    expect(find.textContaining('¥24.60'), findsOneWidget);
    await tester.tap(find.textContaining('QA00628'));
    await tester.pumpAndSettle();
    expect(selected, second.id);
    expect(tester.takeException(), isNull);
  });

  testWidgets('多个缺失附件可按单据定位，账本修改后不能再用旧 ID 跳转或重试', (tester) async {
    _configureTestViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: ExportCompletionScreen(
          revision: LedgerCoordinator.revision,
          subDir: 'materials/20261002',
          sessionDirectory: Directory(
            '${Directory.systemTemp.path}/receipt_issue_test',
          ),
          results: [
            ExportMaterialResult(
              type: ExportMaterialType.invoice,
              status: ExportMaterialStatus.failure,
              issues: const [
                (id: 81, name: '甲餐厅', detail: '2026-10-01 · A'),
                (id: 82, name: '乙餐厅', detail: '2026-10-02 · B'),
              ],
              retry: () async => _success(ExportMaterialType.invoice),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('查看发票'));
    await tester.pumpAndSettle();
    expect(find.text('甲餐厅'), findsOneWidget);
    expect(find.text('2026-10-02 · B'), findsOneWidget);
    LedgerCoordinator.didChange();
    await tester.pump();
    await tester.tap(find.text('乙餐厅'));
    await tester.pumpAndSettle();
    expect(find.text('查看发票'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(find.text('账本已更新，重新选择'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无外部表格软件时仍能核对原始实付与发票金额并分享原文件', (tester) async {
    _configureTestViewport(tester);
    tester.view.physicalSize = const Size(640, 1200);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final service = _RecordingFileService();
    final result = _success(ExportMaterialType.mealDetails);
    await tester.pumpWidget(
      MaterialApp(
        home: ExportCompletionScreen(
          results: [
            ExportMaterialResult(
              type: result.type,
              status: result.status,
              file: result.file,
              previewPath: result.previewPath,
              details: MealDetailsSheet(const [
                DailyMealDetails(
                  date: '2026-10-01',
                  lunchPaid: 32.4,
                  lunchInvoice: 29.5,
                ),
                DailyMealDetails(date: '2026-10-02'),
              ], skipEmptyDays: true),
            ),
          ],
          subDir: 'materials/20261002',
          sessionDirectory: Directory(
            '${Directory.systemTemp.path}/receipt_meals_preview_test',
          ),
          fileService: service,
        ),
      ),
    );
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.byType(MealDetailsPreviewScreen), findsOneWidget);
    expect(find.text('32.40'), findsWidgets);
    expect(find.text('29.50'), findsWidgets);
    expect(find.text('2026年10月01日'), findsOneWidget);
    expect(find.text('2026年10月02日'), findsNothing);
    await tester.tap(find.byTooltip('分享表格'));
    await tester.pump();
    expect(service.sharedNames, ['mealDetails.xlsx']);
    expect(service.openPreviewPaths, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('open preview share-all and on-demand ZIP use distinct actions', (
    tester,
  ) async {
    _configureTestViewport(tester);

    final artifacts = await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp(
        'receipt_export_completion_actions_',
      );
      final file = File('${directory.path}/meal-proof.pdf');
      await file.writeAsBytes([1, 2, 3]);
      return (directory, file);
    });
    final sessionDirectory = artifacts!.$1;
    final preview = artifacts.$2;
    final service = _RecordingFileService();
    final zipCompleter = Completer<DownloadedFileReference?>();
    var zipBuildCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: ExportCompletionScreen(
          results: [
            _success(ExportMaterialType.mealProof, previewPath: preview.path),
            const ExportMaterialResult(
              type: ExportMaterialType.invoice,
              status: ExportMaterialStatus.notSelected,
            ),
            const ExportMaterialResult(
              type: ExportMaterialType.mealDetails,
              status: ExportMaterialStatus.notSelected,
            ),
          ],
          subDir: 'materials/20260723',
          sessionDirectory: sessionDirectory,
          fileService: service,
          zipBuilder: (_) {
            zipBuildCount++;
            return zipCompleter.future;
          },
        ),
      ),
    );

    expect(zipBuildCount, 0);

    await tester.tap(find.text('打开'));
    await tester.pump();
    expect(service.openDownloadedCount, 1);
    expect(service.openPreviewPaths, isEmpty);

    await tester.tap(find.text('预览'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(service.openDownloadedCount, 1);
    expect(service.openPreviewPaths, isEmpty);
    expect(
      tester
          .widget<FullScreenPdfPreview>(find.byType(FullScreenPdfPreview))
          .filePath,
      preview.path,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.text('分享'));
    await tester.pump();
    expect(service.sharedNames, ['mealProof.pdf']);

    await tester.ensureVisible(find.text('分享全部成功项'));
    await tester.tap(find.text('分享全部成功项'));
    await tester.pump();
    expect(service.shareAllCount, 1);

    await tester.ensureVisible(find.text('打包 ZIP 后分享'));
    await tester.tap(find.text('打包 ZIP 后分享'));
    await tester.pump();
    expect(zipBuildCount, 1);
    final popScopeFinder = find.byKey(
      const ValueKey('export-completion-pop-scope'),
    );
    expect((tester.widget(popScopeFinder) as dynamic).canPop, isFalse);

    zipCompleter.complete(
      const DownloadedFileReference(
        path: '/downloads/materials.zip',
        uri: 'content://downloads/materials.zip',
        name: 'materials.zip',
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(service.sharedNames, ['mealProof.pdf', 'materials.zip']);
    expect((tester.widget(popScopeFinder) as dynamic).canPop, isTrue);
  });
}

void _configureTestViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

ExportMaterialResult _success(ExportMaterialType type, {String? previewPath}) {
  final extension = type == ExportMaterialType.mealDetails ? 'xlsx' : 'pdf';
  final name = '${type.name}.$extension';
  return ExportMaterialResult(
    type: type,
    status: ExportMaterialStatus.success,
    file: DownloadedFileReference(
      path: '/downloads/$name',
      uri: 'content://downloads/$name',
      name: name,
    ),
    previewPath: previewPath ?? '/cache/$name',
    message: '已保存为 $name',
  );
}

class _RecordingFileService extends FileService {
  int openDownloadedCount = 0;
  int shareAllCount = 0;
  final List<String> openPreviewPaths = [];
  final List<String> sharedNames = [];

  @override
  Future<bool> openDownloadedFile(DownloadedFileReference file) async {
    openDownloadedCount++;
    return true;
  }

  @override
  Future<bool> openFile(String filePath) async {
    openPreviewPaths.add(filePath);
    return true;
  }

  @override
  Future<bool> shareFile(
    String fileUri,
    String fileName,
    String mimeType,
  ) async {
    sharedNames.add(fileName);
    return true;
  }

  @override
  Future<bool> shareFiles(List<DownloadedFileReference> files) async {
    shareAllCount++;
    return true;
  }
}
