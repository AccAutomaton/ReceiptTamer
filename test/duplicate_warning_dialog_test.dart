import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/duplicate_detection_service.dart';
import 'package:receipt_tamer/presentation/widgets/common/duplicate_warning_dialog.dart';

DuplicateRecordSnapshot record(DuplicateRecordType type, int? id) =>
    DuplicateRecordSnapshot(
      type: type,
      id: id,
      merchant: '江畔面馆科创园店第一分店',
      referenceNumber: '202612192026121900000001',
      date: '2026-12-19',
      amount: 29.85,
      attachmentPath: 'photo.png',
    );

void main() {
  final order = record(DuplicateRecordType.order, 7);
  final invoice = record(DuplicateRecordType.invoice, 7);
  final report = DuplicateCheckReport(
    candidate: record(DuplicateRecordType.order, null),
    identicalAttachments: [
      DuplicateMatch(rule: DuplicateRule.identicalAttachment, record: order),
      DuplicateMatch(rule: DuplicateRule.identicalAttachment, record: invoice),
    ],
    sameReferences: [
      DuplicateMatch(
        rule: DuplicateRule.sameReference,
        record: record(DuplicateRecordType.order, 7),
      ),
    ],
    suspectedFields: [
      DuplicateMatch(rule: DuplicateRule.suspectedFields, record: order),
    ],
  );
  Future<BuildContext> mount(WidgetTester tester, {double scale = 1}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: scale,
          maxScaleFactor: scale,
          child: child!,
        ),
        home: const Scaffold(),
      ),
    );
    return tester.element(find.byType(Scaffold));
  }

  testWidgets('同一条订单合并所有命中原因，独立保留同 ID 发票，查看旧单不提交', (tester) async {
    tester.view.physicalSize = const Size(320, 610);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final context = await mount(tester, scale: 2);
    final opened = <DuplicateRecordSnapshot>[];
    final decision = showDuplicateWarningDialog(
      context,
      report: report,
      onOpenRecord: opened.add,
    );
    await tester.pumpAndSettle();
    expect(find.text('已有订单 #7'), findsOneWidget);
    expect(find.text('已有发票 #7'), findsOneWidget);
    expect(find.text('订单号相同'), findsOneWidget);
    expect(find.text('店铺、日期、金额相同'), findsOneWidget);
    expect(find.text('附件完全相同'), findsNWidgets(2));
    final target = find.text('已有发票 #7');
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(await decision, isFalse);
    expect(opened, [invoice]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('只有明确选择仍然保存才通过重复核对', (tester) async {
    final context = await mount(tester);
    for (final action in ['返回核对', '仍然保存']) {
      final decision = showDuplicateWarningDialog(
        context,
        report: report,
        onOpenRecord: (_) => fail('不应打开原件'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(await decision, action == '仍然保存');
    }
  });
}
