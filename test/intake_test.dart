import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_duplicates.dart';
import 'package:receipt_tamer/application/assistant/intake_parser.dart';
import 'package:receipt_tamer/application/assistant/intake_reader.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/duplicate_detection_service.dart';
import 'package:receipt_tamer/data/services/llm_config_service.dart';

IntakeDraft _parse(String text) =>
    const IntakeParser().parse(path: 'receipt.png', text: text, hash: 'source');

Future<File> _fixture() async {
  final dir = await Directory.systemTemp.createTemp('intake-');
  addTearDown(() => dir.delete(recursive: true));
  return File('${dir.path}/image.png').writeAsBytes(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aFskAAAAASUVORK5CYII=',
    ),
  );
}

class _Adapter extends DeepSeekAdapter {
  final requests = <LlmRequest>[];
  static const provider = ModelProviderConfig(
    isDeepSeek: false,
    endpoint: 'https://example.org/v1',
    model: 'receipt-reader',
    images: true,
  );

  @override
  Future<DeepSeekAccount> account() async =>
      const DeepSeekAccount(connectionId: 'current', provider: provider);

  @override
  Future<String> recognizeOnce({
    required String connectionId,
    required LlmRequest request,
    required bool consented,
    Future<void>? cancelSignal,
  }) async {
    expect(consented, isTrue);
    expect(connectionId, 'current');
    requests.add(request);
    return '{"shopName":"模型建议","amount":"22","orderTime":"2026-12-12","orderNumber":"0001"}';
  }
}

class _Config extends LlmConfigService {
  _Config(DeepSeekAdapter adapter) : super(adapter: adapter);

  @override
  Future<LlmBackendConfig> load() async => LlmBackendConfig(
    backendType: LlmBackendType.openAiCompatible,
    cloud: OpenAiCompatibleConfig(
      endpoint: _Adapter.provider.endpoint,
      modelName: _Adapter.provider.model,
      isMultimodal: true,
    ),
    connectionId: 'current',
  );
}

void main() {
  const order =
      '商家名称：竹里餐厅\n订单编号 00 1234\n下单时间：2026-12-12\n12:35:17\n实付金额 ￥39.80';
  test('本地规则只提取明确的实付、配送实付与可开票金额，保留来源和单号前导零', () {
    final draft = _parse('$order\n配送费 ¥8.00\n配送费实付 3.80\n可开票金额 35.00');
    expect(draft.isInvoice, isFalse);
    expect(draft.name, '竹里餐厅');
    expect(draft.number, '001234');
    expect(draft.amountCents, 3980);
    expect(draft.date, DateTime(2026, 12, 12, 12, 35, 17));
    expect(draft.mealType, MealTime.lunch);
    expect(draft.deliveryCents, 380);
    expect(draft.billableCents, 3500);
    expect(draft.sources['实付金额'], contains('39.80'));
    expect(draft.canSave, isFalse);
    expect(draft.copyWith(checked: true).canSave, isTrue);
    final noFee = _parse('$order\n配送费 ¥8.00');
    expect(noFee.deliveryCents, isNull);
    expect(noFee.billableCents, isNull);
    expect(_parse('配送费实付 ¥3.80').amountCents, isNull);
  });

  test('销售方与购买方区分，含税价取小写实数，缺失的订单信息不补造', () {
    final invoice = _parse(
      '发票号码：000321\n购买方名称：个人\n销售方信息\n名称：竹里餐饮有限公司\n开票日期：2026年12月12日\n价税合计（大写）壹仟贰佰叁拾肆元伍角陆分\n（小写）￥1,234.56',
    );
    expect(invoice.isInvoice, isTrue);
    expect(invoice.name, '竹里餐饮有限公司');
    expect(invoice.number, '000321');
    expect(invoice.amountCents, 123456);
    expect(invoice.date, DateTime(2026, 12, 12));
    expect(invoice.mealType, isNull);
    expect(invoice.copyWith(checked: true).canSave, isTrue);
    final unknown = _parse('订单日期 2026-02-29\n原价 45.00\n实付 0.001');
    expect(unknown.amountCents, isNull);
    expect(unknown.date, isNull);
    expect(unknown.copyWith(checked: true).canSave, isFalse);
    expect(_parse('订单日期 2026-12-12').mealType, isNull);
    expect(_parse('下单时间 2026-12-12 00:00').mealType, MealTime.breakfast);
  });

  test('多单长图与多页 PDF 不可当作单份保存', () {
    final multi = _parse('$order\n订单编号：7431');
    expect(multi.number, isEmpty);
    expect(multi.multiple, isTrue);
    expect(
      multi.copyWith(checked: true, requiresReview: false).canSave,
      isFalse,
    );
    final pdf = const IntakeParser().parse(
      text: '开票日期 2026-10-10\n价税合计：10.10',
      hash: 'source',
      path: 'invoice.pdf',
      pdf: true,
      multiPage: true,
    );
    expect(pdf.multiple, isTrue);
    expect(pdf.copyWith(checked: true, requiresReview: false).canSave, isFalse);
  });

  test('多页 PDF 只有各页同票且单据关键字段无冲突时才能作为一张发票', () {
    IntakeDraft parse(String tail) => const IntakeParser().parse(
      text: '发票号码：12345678\n价税合计：20.00\f$tail',
      path: 'receipt.pdf',
      hash: 'source',
      pdf: true,
      multiPage: true,
    );
    expect(parse('发票号码：12345678\n明细').multiple, isFalse);
    expect(parse('发票号码：12345679').multiple, isTrue);
    expect(parse('发票号码：12345678\n价税合计：30.00').multiple, isTrue);
    expect(parse('发票号码：12345678\f').multiple, isTrue);
    expect(parse('无号码').multiple, isTrue);
  });

  test('相同内容保留首份，金额冲突、同图异类、同号或疑似重复双向标记', () {
    final item = _parse(order);
    final copy = item.copyWith(path: 'copy.png');
    expect(IntakeDuplicates.withinBatch([item, copy], 0), isEmpty);
    expect(IntakeDuplicates.withinBatch([item, copy], 1).single.batchIndex, 0);
    for (final (other, rule) in [
      (copy.copyWith(amountCents: 5200), DuplicateRule.identicalAttachment),
      (copy.copyWith(isInvoice: true), DuplicateRule.identicalAttachment),
      (
        copy.copyWith(hash: 'other', amountCents: 5200),
        DuplicateRule.sameReference,
      ),
      (copy.copyWith(hash: 'other', number: ''), DuplicateRule.suspectedFields),
    ]) {
      for (final index in [0, 1]) {
        final match = IntakeDuplicates.withinBatch([item, other], index).single;
        expect(match.rule, rule);
        expect(match.batchIndex, 1 - index);
      }
    }
  });

  test('查重包含跨类型账本记录，恢复保留费用和查重，原件变化使结果失效', () async {
    final file = await _fixture();
    final item = _parse(
      '$order\n实付配送费 0\n可开票金额 35',
    ).copyWith(hash: await intakeDigest(file.path), path: file.path);
    Future<IntakeDraft> check() async => (await IntakeDuplicates().check(
      [item],
      orders: const [
        Order(id: 1, orderNumber: '001234', amount: 39),
        Order(id: 2, shopName: '竹里餐厅', orderDate: '2026-12-12', amount: 39.80),
      ],
      invoices: [Invoice(id: 1, imagePath: file.path, totalAmount: 39.8)],
    )).single;
    final checked = await check();
    expect(checked.checked, isTrue);
    expect(checked.canSave, isFalse);
    expect(
      checked.duplicates.map((e) => (e.ledgerId, e.isInvoice, e.rule)),
      unorderedEquals([
        (1, false, DuplicateRule.sameReference),
        (2, false, DuplicateRule.suspectedFields),
        (1, true, DuplicateRule.identicalAttachment),
      ]),
    );
    final restored = IntakeDraft.fromJson(
      jsonDecode(jsonEncode(checked.toJson())) as Map<String, dynamic>,
    );
    expect(restored.toJson(), checked.toJson());
    await file.writeAsString('changed');
    final stale = await check();
    expect(stale.checked, isFalse);
    expect(stale.hash, isEmpty);
    expect(stale.error, isNotNull);
  });

  test('模型补全按本次授权区分文字和原图，拒绝更换连接或变更文件，建议不能覆盖手工值', () async {
    final file = await _fixture();
    final adapter = _Adapter();
    final reader = IntakeReader(config: _Config(adapter));
    final provider = await reader.cloudProvider(await reader.config());
    final item = _parse(
      '商家名称：手工商家\n实付金额 39.50',
    ).copyWith(path: file.path, hash: await intakeDigest(file.path));
    Future<IntakeDraft> ask(
      IntakeDraft draft, {
      bool consent = true,
      String id = 'current',
      IntakeModel model = IntakeModel.cloudText,
    }) => reader.suggest(
      draft,
      consented: consent,
      connectionId: id,
      model: model,
    );
    await expectLater(ask(item, consent: false), throwsStateError);
    await expectLater(ask(item, id: 'old'), throwsStateError);
    await expectLater(
      reader.suggest(
        item,
        model: IntakeModel.cloudText,
        consented: true,
        connectionId: 'current',
        approvedProvider: const ModelProviderConfig(
          isDeepSeek: false,
          endpoint: 'https://previous.example.org/v1',
          model: 'receipt-reader',
        ),
      ),
      throwsA(isA<DeepSeekException>()),
    );
    await expectLater(
      ask(item.copyWith(path: 'invoice.pdf'), model: IntakeModel.cloudImage),
      throwsFormatException,
    );
    expect(adapter.requests, isEmpty);
    final proposed = await ask(item);
    expect(proposed.source, '${provider.modelLabel} 文字');
    final text = adapter.requests.single;
    expect(text.imageBytes, isNull);
    expect(text.prompt, contains('手工商家'));
    expect(text.prompt, isNot(contains(file.path)));
    expect(proposed.name, '手工商家');
    expect(proposed.amountCents, 3950);
    expect(proposed.number, '0001');
    expect(proposed.mealType, isNull);
    expect(proposed.requiresReview, isTrue);
    await ask(item, model: IntakeModel.cloudImage);
    final image = adapter.requests.last;
    expect(image.imageBytes, await file.readAsBytes());
    expect(image.mimeType, 'image/png');
    expect(image.prompt, isNot(contains('手工商家')));
    await file.writeAsString('changed');
    await expectLater(
      ask(item, model: IntakeModel.cloudImage),
      throwsStateError,
    );
    await expectLater(
      ask(
        item.copyWith(hash: await intakeDigest(file.path)),
        model: IntakeModel.cloudImage,
      ),
      throwsFormatException,
    );
    expect(adapter.requests, hasLength(2));
  });
}
