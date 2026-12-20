import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_reader.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/duplicate_detection_service.dart';
import 'package:receipt_tamer/presentation/screens/assistant/intake_preview.dart';

const file = AssistantAttachment('/cache/receipt.png');
final order = IntakeDraft(
  path: file.path,
  hash: 'source',
  amountCents: 1800,
  date: DateTime(2026, 12, 12, 12, 30),
  mealType: MealTime.lunch,
  isInvoice: false,
  name: '竹里餐厅',
);

class _Reader extends IntakeReader {
  Future<IntakeDraft> Function() respond = () async => order;
  var checks = 0;
  static const provider = ModelProviderConfig(
    isDeepSeek: false,
    endpoint: 'https://example.org/v1',
    model: 'receipt-model',
  );

  @override
  Future<LlmBackendConfig> config() async => LlmBackendConfig(
    backendType: LlmBackendType.openAiCompatible,
    connectionId: 'test',
    cloud: OpenAiCompatibleConfig(
      endpoint: provider.endpoint,
      modelName: provider.model,
    ),
  );

  @override
  Future<ModelProviderConfig> cloudProvider(LlmBackendConfig config) async =>
      provider;

  @override
  Future<IntakeDraft> read(AssistantAttachment file) => respond();

  @override
  Future<List<IntakeDraft>> check(
    List<IntakeDraft> drafts, {
    bool Function()? stopped,
  }) async {
    checks++;
    return [for (final draft in drafts) draft.copyWith(checked: true)];
  }
}

void main() {
  late _Reader reader;
  late List<IntakeDraft> changes;
  late List<AssistantAttachment> manual;
  setUp(() {
    reader = _Reader();
    changes = [];
    manual = [];
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              IntakePreview(
                files: const [file],
                onChanged: (drafts) => changes = drafts,
                onManual: manual.add,
                reader: reader,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('按查重结果筛选保留原始编号，已核对的批次不重复读取', (tester) async {
    const files = [
      file,
      AssistantAttachment('/cache/two.png'),
      AssistantAttachment('/cache/three.pdf'),
    ];
    final initial = [
      order.copyWith(checked: true),
      order.copyWith(
        path: files[1].path,
        checked: true,
        name: '重复项',
        duplicates: const [
          IntakeDuplicate(
            rule: DuplicateRule.identicalAttachment,
            reason: '附件内容相同',
            isInvoice: false,
            batchIndex: 0,
          ),
        ],
      ),
      IntakeDraft(
        path: files[2].path,
        isInvoice: true,
        hash: 'hash',
        originalReadable: false,
        error: '已加密',
        checked: true,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: IntakePreview(
              files: files,
              initialDrafts: initial,
              duplicatesOnly: true,
              onChanged: (value) => changes = value,
              onManual: manual.add,
              reader: reader,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重复线索 1').first);
    await tester.pumpAndSettle();
    expect(find.text('竹里餐厅'), findsNothing);
    expect(find.text('重复项'), findsOneWidget);
    expect(find.textContaining('2 · 订单'), findsOneWidget);
    expect(find.textContaining('本批第 1 份'), findsOneWidget);
    await tester.tap(find.text('不可读 1').first);
    await tester.pumpAndSettle();
    expect(find.text('已加密'), findsOneWidget);
    expect(find.text('重复项'), findsNothing);
    await tester.tap(find.text('three.pdf'));
    expect(manual, [files[2]]);
    expect(changes, isEmpty);
    expect(reader.checks, 0);
  });

  testWidgets('核对金额只更新草稿并重新查重，手工入口传递原件', (tester) async {
    await open(tester);
    expect(changes.single.canSave, isTrue);
    expect(reader.checks, 1);
    await tester.tap(find.text('核对字段'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), '26.30');
    final update = find.text('更新草稿并查重');
    final keyboard = FakeViewPadding(bottom: 240);
    tester.view.viewInsets = keyboard;
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(update.hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(update).dy,
      lessThan(
        (tester.view.physicalSize.height - 240) / tester.view.devicePixelRatio,
      ),
    );
    await tester.tap(update);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(reader.checks, 2);
    expect(changes.single.amountCents, 2630);
    expect(changes.single.date, order.date);
    expect(changes.single.canSave, isTrue);
    expect(manual, isEmpty);
    await tester.tap(find.byTooltip('原件与手工录入'));
    expect(manual, [file]);
  });

  testWidgets('打不开的原件保留手工入口和故障提示，重试不丢手填数据', (tester) async {
    reader.respond = () async =>
        order.copyWith(originalReadable: false, error: '原件打不开');
    await open(tester);
    expect(find.text('原件打不开'), findsOneWidget);
    expect(find.text('核对字段'), findsNothing);
    expect(find.text('模型补全'), findsNothing);
    expect(find.byTooltip('原件与手工录入'), findsOneWidget);
    reader.respond = () async => order.copyWith(
      originalReadable: false,
      amountCents: null,
      error: '重试失败',
    );
    await tester.tap(find.text('重试识别'));
    await tester.pumpAndSettle();
    expect(changes.single.amountCents, 1800);
    expect(changes.single.canSave, isFalse);
    expect(find.text('重试失败'), findsOneWidget);
  });

  testWidgets('单据补全授权展示当前供应商和模型，纯文字配置不提供原图入口', (tester) async {
    reader.respond = () async => order.copyWith(evidence: '实付 18.00');
    await open(tester);
    await tester.tap(find.text('模型补全'));
    await tester.pumpAndSettle();
    expect(find.text('允许 example.org 补全这份单据？'), findsOneWidget);
    expect(
      find.textContaining('https://example.org/v1/chat/completions'),
      findsOneWidget,
    );
    expect(find.textContaining('模型 receipt-model'), findsOneWidget);
    expect(find.text('仅发送这张原图'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(reader.checks, 1);
    expect(changes.single.evidence, '实付 18.00');
  });

  testWidgets('停止后重新识别的草稿不会被旧请求的迟到结果覆盖', (tester) async {
    final pending = Completer<IntakeDraft>();
    reader.respond = () => pending.future;
    await open(tester);
    await tester.tap(find.text('停止'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
    reader.respond = () async => order;
    await tester.tap(find.text('继续本机核对'));
    await tester.pumpAndSettle();
    expect(changes.single.canSave, isTrue);
    pending.complete(order.copyWith(amountCents: 5555));
    await tester.pumpAndSettle();
    expect(changes.single.amountCents, 1800);
    expect(reader.checks, 1);
  });
}
