import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/data/services/ai_use_disclosure_service.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/presentation/screens/settings/model_provider_usage.dart';
import 'package:receipt_tamer/data/services/llm_config_service.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/screens/settings/model_provider_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'goldens/harness/ledger_golden_harness.dart' show loadLedgerGoldenFonts;
import 'support/deepseek_fakes.dart';

void main() {
  testWidgets('连接后直接提供密钥操作，撤销授权不影响连接，断开须确认', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fixture = DeepSeekFixture();
    addTearDown(fixture.adapter.dispose);
    var changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              ModelProviderCard(
                adapter: fixture.adapter,
                enabled: true,
                onBusy: (_) {},
                onConnectionChanged: () async {
                  changes++;
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(fixture.requests, isEmpty);
    expect(find.text('粘贴并连接'), findsOneWidget);
    expect(find.text('端点'), findsNothing);

    Future<void> tap(String text) async {
      final control = find.text(text);
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    Future<void> enter(String button, String secret) async {
      await tap(button);
      final field = find.byType(TextField);
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await tester.enterText(field, secret);
      await tester.pump();
      await tap('验证并连接');
      expect(find.textContaining(secret), findsNothing);
    }

    await enter('手动输入密钥', 'sk-synthetic-connection-test');
    expect(changes, 1);
    expect(find.text('22.12 CNY'), findsOneWidget);
    expect(find.text('尚无请求'), findsOneWidget);
    final id = (await fixture.adapter.account()).connectionId;
    expect(id, isNotNull);
    expect(find.text('用于订单和发票识别'), findsNothing);
    expect(find.text('直接发送图片'), findsNothing);
    expect(find.text('撤销表单上传授权'), findsNothing);
    expect(find.text('仅撤销上传授权'), findsNothing);
    await tap('本月');
    expect(fixture.requests, hasLength(2));
    fixture.available = false;
    await enter('更换密钥', 'sk-synthetic-replacement-test');
    final error = find.textContaining('余额不足');
    expect(error, findsOneWidget);
    expect(tester.getCenter(error).dy, inInclusiveRange(0, 600));
    expect(
      tester.getTopLeft(error).dy,
      lessThan(tester.getTopLeft(find.text('更换密钥')).dy),
    );
    expect((await fixture.adapter.account()).connectionId, id);
    final grants = AiUseDisclosureService();
    await grants.rememberRecognitionConsent(id!, image: true);
    await grants.rememberRecognitionConsent(id, image: false);
    await tap('断开连接');
    await tap('仅撤销上传授权');
    expect((await fixture.adapter.account()).connectionId, id);
    expect(await grants.hasRecognitionConsent(id, image: true), isFalse);
    expect(await grants.hasRecognitionConsent(id, image: false), isFalse);
    await tap('断开连接');
    await tap('取消');
    expect((await fixture.adapter.account()).connected, isTrue);
    await tap('断开连接');
    await tap('断开');
    expect((await fixture.adapter.account()).connected, isFalse);
    expect(find.text('粘贴并连接'), findsOneWidget);
  });

  testWidgets('可从默认模型切换到兼容供应商，验证地址后用该连接提供的模型列表切换', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fx = DeepSeekFixture();
    addTearDown(fx.adapter.dispose);
    fx.intercept = (request) async {
      expect(request.url.toString(), 'https://api.example.com/v1/models');
      return jsonResponse({
        'data': [
          {'id': 'alpha', 'name': 'Alpha Mini'},
          {'id': 'beta', 'name': 'Beta Pro'},
          {'id': 'beta-2', 'name': 'Beta Pro'},
        ],
      });
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              ModelProviderCard(
                adapter: fx.adapter,
                enabled: true,
                onBusy: (_) {},
                onConnectionChanged: () async {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(find.text(DeepSeekAdapter.modelId), findsOneWidget);
    expect(find.text('官网获取密钥'), findsOneWidget);
    expect(find.bySemanticsLabel('前往官网获取密钥'), findsOneWidget);

    Rect action(String label) =>
        tester.getRect(find.widgetWithText(HyperAction, label));
    Rect card() => tester.getRect(find.byType(ModelProviderCard));
    final model = tester.getRect(find.byType(AppSelectField<String>));
    final website = action('官网获取密钥');
    final paste = action('粘贴并连接');
    final manual = action('手动输入密钥');
    expect(paste.top - website.bottom, website.top - model.bottom);
    expect(manual.height, greaterThanOrEqualTo(48));
    expect(manual.center.dy, closeTo((paste.bottom + card().bottom) / 2, 1.5));

    await tap(find.byType(AppSelectField<bool>));
    await tap(find.text('自定义（OpenAI 兼容）').last);
    expect(find.text('官网获取密钥'), findsNothing);
    expect(find.bySemanticsLabel('前往官网获取密钥'), findsNothing);
    final connect = action('输入密钥并连接');
    expect(card().bottom - connect.bottom, connect.left - card().left);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      isEmpty,
    );
    await tap(find.text('输入密钥并连接'));
    expect(find.textContaining('请填写 HTTPS 接口根地址'), findsOneWidget);
    expect(fx.requests, isEmpty);
    await tester.enterText(
      find.byType(TextField).at(0),
      'https://api.example.com/v1',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('请填写 HTTPS 接口根地址'), findsNothing);
    await tap(find.text('输入密钥并连接'));
    expect(find.text('请填写有效的模型 ID'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), 'alpha');
    await tester.pumpAndSettle();
    expect(find.text('请填写有效的模型 ID'), findsNothing);
    await tap(find.byType(AppSelectField<bool>));
    await tap(find.text('DeepSeek').last);
    expect(find.text(DeepSeekAdapter.modelId), findsOneWidget);
    expect(find.text('官网获取密钥'), findsOneWidget);
    expect(find.bySemanticsLabel('前往官网获取密钥'), findsOneWidget);
    await tap(find.byType(AppSelectField<bool>));
    await tap(find.text('自定义（OpenAI 兼容）').last);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
      'alpha',
    );
    expect(fx.requests, isEmpty);
    await tap(find.text('输入密钥并连接'));
    expect(
      find.textContaining('将向 https://api.example.com/v1 验证密钥和模型 alpha'),
      findsOneWidget,
    );
    expect(fx.requests, isEmpty);
    final secret = find.byWidgetPredicate(
      (w) => w is TextField && w.obscureText,
    );
    await tester.enterText(secret, 'synthetic-custom-model-key');
    await tester.pump();
    await tap(find.text('验证并连接'));
    expect(find.text('已连接 · Alpha Mini'), findsOneWidget);
    expect(find.text('账户余额'), findsNothing);
    final config = LlmConfigService(adapter: fx.adapter);
    final initial = await config.load();
    expect(initial.cloud.endpoint, 'https://api.example.com/v1');
    expect(initial.cloud.modelName, 'alpha');
    await tap(find.text('切换模型或供应商'));
    await tap(find.byType(AppSelectField<String>));
    expect(find.text('Beta Pro (beta-2)'), findsWidgets);
    await tap(find.text('Beta Pro (beta)').last);
    final address = find.byType(TextField).first;
    await tester.enterText(address, 'https://different.example.com/v1');
    await tester.pumpAndSettle();
    expect(find.text('验证并切换模型'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
      isEmpty,
    );
    await tester.enterText(address, 'https://api.example.com/v1/');
    await tester.pumpAndSettle();
    expect(find.text('Beta Pro (beta)'), findsOneWidget);
    expect(fx.requests, hasLength(1));
    await tap(find.text('验证并切换模型'));
    expect(find.text('已连接 · Beta Pro'), findsOneWidget);
    final next = await config.load();
    expect(next.cloud.modelName, 'beta');
    expect(next.connectionId, isNot(initial.connectionId));
    expect(fx.requests, hasLength(2));
  });

  testWidgets('横屏大字和键盘同时出现仍可编辑隐藏的密钥，关闭时不发请求', (tester) async {
    // 默认测试字体把网址和模型 ID 中的拉丁字符也排成全角。
    await tester.runAsync(loadLedgerGoldenFonts);
    SharedPreferences.setMockInitialValues({});
    final fx = DeepSeekFixture();
    addTearDown(fx.adapter.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.85)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            children: [
              ModelProviderCard(
                adapter: fx.adapter,
                enabled: true,
                onBusy: (_) {},
                onConnectionChanged: () async {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final open = find.text('手动输入密钥');
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();
    final key = find.byType(TextField);
    await tester.enterText(key, 'synthetic-key');
    tester.view.viewInsets = const FakeViewPadding(bottom: 209);
    await tester.pumpAndSettle();
    expect(key.hitTestable(), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(key);
    expect(field.controller!.text, 'synthetic-key');
    expect(field.obscureText, isTrue);
    tester.view.physicalSize = const Size(320, 650);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    await tester.pumpAndSettle();
    final disclosure = find.textContaining('验证成功后，密钥在本机加密保存');
    expect(disclosure, findsOneWidget);
    expect(
      tester.getBottomLeft(disclosure).dy,
      lessThan(tester.getTopLeft(find.text('取消')).dy),
    );
    expect(find.text('验证并连接').hitTestable(), findsOneWidget);
    expect(tester.widget<TextField>(key).controller!.text, 'synthetic-key');
    await tester.ensureVisible(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(fx.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('不把服务商未报告的缓存用量误作零，保留已报告的部分', (tester) async {
    Future<void> show(DeepSeekUsage usage) => tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ProviderUsage(
              usage: usage,
              month: false,
              onMonthChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await show(
      const DeepSeekUsage(requests: 1, chatRequests: 1, input: 700, output: 17),
    );
    expect(find.text('未报告'), findsNWidgets(2));
    expect(find.text('缓存状态未知'), findsOneWidget);
    expect(find.text('700'), findsNWidgets(2));
    await show(
      const DeepSeekUsage(
        requests: 2,
        chatRequests: 2,
        input: 700,
        output: 17,
        cacheHit: 230,
        cacheMiss: 420,
      ),
    );
    expect(find.text('未报告'), findsNothing);
    expect(find.text('缓存状态未知'), findsOneWidget);
    expect(find.text('50'), findsOneWidget);
    expect(find.text('230'), findsOneWidget);
    await show(
      const DeepSeekUsage(
        requests: 2,
        chatRequests: 2,
        input: 700,
        output: 17,
        cacheHit: 0,
        cacheMiss: 700,
      ),
    );
    expect(find.text('缓存状态未知'), findsNothing);
    expect(find.text('0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
