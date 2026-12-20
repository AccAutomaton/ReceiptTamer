import 'dart:typed_data';

import 'package:flutter/services.dart' show CachingAssetBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_theme.dart';
import 'package:receipt_tamer/presentation/screens/settings/info_screen.dart';
import 'package:receipt_tamer/presentation/screens/settings/settings_screen.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _IntermittentBundle extends CachingAssetBundle {
  int calls = 0;
  @override
  Future<ByteData> load(String key) async =>
      throw StateError('not a binary fixture');
  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    if (++calls == 1) throw StateError('cannot read');
    final text = '内容。\r\n\r\n' * 40;
    return '# 隐私政策\r\n\r\n## 首节\r\n$text## 末节\r\n完整正文';
  }
}

void main() {
  testWidgets('短横屏模型入口可直接点按，设置滚动区域避让系统手势条', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 320);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    tester.view.viewPadding = tester.view.padding;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    PackageInfo.setMockInitialValues(
      appName: 'ReceiptTamer',
      packageName: 'app',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const HyperTheme(child: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['模型管理', '模型供应商']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    expect(
      tester.getBottomLeft(find.byType(ListView)).dy,
      lessThanOrEqualTo(296),
    );
    await tester.scrollUntilVisible(find.text('在 GitHub 上查看'), 140);
    await tester.pumpAndSettle();
    expect(find.text('在 GitHub 上查看').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('开源信息可按组件和许可内容查找、展开和清除搜索', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const HyperTheme(
          child: InfoScreen(
            title: '开源信息',
            markdownAssetPath: 'assets/docs/open_source.md',
            licenses: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    Future<void> search(String query) async {
      await tester.tap(find.byTooltip('搜索开源信息'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).last, query);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }

    await search('DART agent-Core');
    await tester.tap(find.bySemanticsLabel('dart_agent_core'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2025 Memex Lab'), findsOneWidget);
    expect(find.textContaining('THE SOFTWARE IS PROVIDED'), findsOneWidget);
    await search('Lukas Renggli');
    expect(find.text('xml'), findsOneWidget);
    await tester.tap(find.byTooltip('展开全部'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Copyright (c) 2006-2025'), findsOneWidget);
    await search('not-a-package-reference-44');
    expect(find.text('没有匹配的组件'), findsOneWidget);
    await tester.tap(find.text('显示全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收起全部'));
    await tester.pumpAndSettle();
    expect(find.textContaining('AndroidX ExifInterface'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('政策加载失败可重试，目录跳转到末节且不再次载入', (tester) async {
    final bundle = _IntermittentBundle();
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultAssetBundle(
          bundle: bundle,
          child: const HyperTheme(
            child: InfoScreen(title: '隐私政策', markdownAssetPath: 'policy'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('隐私政策'), findsOneWidget);
    expect(find.text('末节').hitTestable(), findsNothing);
    await tester.tap(find.byTooltip('目录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('末节').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('末节').hitTestable(), findsOneWidget);
    expect(bundle.calls, 2);
    expect(tester.takeException(), isNull);
  });
}
