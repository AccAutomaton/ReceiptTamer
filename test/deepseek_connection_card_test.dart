import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/screens/settings/deepseek_connection_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/deepseek_fakes.dart';

void main() {
  testWidgets('连接和刷新不启用识别，替换失败保留原连接，断开须确认', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fixture = DeepSeekFixture();
    addTearDown(fixture.adapter.dispose);
    final choices = <bool>[];
    var changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ListView(
            children: [
              DeepSeekConnectionCard(
                adapter: fixture.adapter,
                enabled: true,
                recognition: false,
                sendImages: false,
                onBusy: (_) {},
                onRecognitionChanged: choices.add,
                onImagesChanged: choices.add,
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
    expect(choices, isEmpty);
    expect(find.text('22.12 CNY'), findsOneWidget);
    expect(find.text('尚无请求'), findsOneWidget);
    final id = (await fixture.adapter.account()).connectionId;
    expect(id, isNotNull);
    await tap('本月');
    expect(fixture.requests, hasLength(2));
    fixture.available = false;
    await enter('更换密钥', 'sk-synthetic-replacement-test');
    expect(find.textContaining('余额不足'), findsOneWidget);
    expect((await fixture.adapter.account()).connectionId, id);
    expect(choices, isEmpty);
    await tap('断开连接');
    await tap('取消');
    expect((await fixture.adapter.account()).connected, isTrue);
    await tap('断开连接');
    await tap('断开');
    expect((await fixture.adapter.account()).connected, isFalse);
    expect(find.text('粘贴并连接'), findsOneWidget);
  });
}
