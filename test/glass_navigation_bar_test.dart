import 'dart:ui' show SemanticsAction;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

void main() {
  Future<void> pumpDock(
    WidgetTester tester, {
    Size size = const Size(412, 915),
    double bottomInset = 0,
    double textScale = 1,
    int selectedIndex = 0,
    ValueChanged<int>? onSelect,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
            padding: EdgeInsets.only(bottom: bottomInset),
            viewPadding: EdgeInsets.only(bottom: bottomInset),
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: GlassNavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: onSelect ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('底栏五个入口顺序固定，助手居中，点击可达所有标签', (tester) async {
    final selections = <int>[];
    await pumpDock(tester, onSelect: selections.add);

    expect(find.text('新增'), findsNothing);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
    final island = tester.widget<GlassSurface>(
      find.byKey(const ValueKey('glass_nav_island')),
    );
    expect(island.blurSigma, lessThanOrEqualTo(12));
    expect(island.preset, GlassSurfacePreset.navigation);
    expect(island.boxShadow, isNull);

    final selection = find.byKey(const ValueKey('navigation-selection'));
    expect(selection, findsOneWidget);
    expect(
      tester.getCenter(selection).dx,
      tester.getCenter(find.text('首页')).dx,
    );
    expect(find.byType(AssistantSymbol), findsOneWidget);
    for (final label in ['首页', '订单', '助手', '发票', '报销']) {
      await tester.tap(find.text(label));
    }
    expect(selections, [0, 1, 2, 3, 4]);
    await tester.pumpAndSettle();
  });

  testWidgets('TalkBack 可以操作所有标签，并获知助手位置和选中状态', (tester) async {
    int? selected;
    await pumpDock(
      tester,
      selectedIndex: 2,
      onSelect: (value) => selected = value,
    );
    for (final label in ['首页', '订单', '助手', '发票', '报销']) {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      final data = node.getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(node.rect.shortestSide, greaterThanOrEqualTo(48));
      expect(
        node,
        matchesSemantics(
          label: label,
          hint: label == '助手' ? '打开单据助手对话' : '',
          isButton: true,
          hasSelectedState: true,
          isSelected: label == '助手',
          hasTapAction: true,
        ),
      );
      if (label == '助手') {
        tester.semantics.tap(find.semantics.byLabel(label));
      }
    }
    expect(selected, 2);
  });

  testWidgets('常规和小屏五个等宽触控区均至少 48dp，兼容手势区和大字', (tester) async {
    for (final (size, margin, bottom, safe) in [
      (const Size(412, 915), 14.0, 12.0, 0.0),
      (const Size(360, 800), 12.0, 10.0, 0.0),
      (const Size(320, 720), 12.0, 34.0, 34.0),
    ]) {
      await pumpDock(tester, size: size, bottomInset: safe, textScale: 2);
      final dock = tester.getRect(
        find.byKey(const ValueKey('glass_nav_island')),
      );
      expect(dock.left, margin);
      expect(size.width - dock.right, margin);
      expect(size.height - dock.bottom, bottom);
      expect(
        dock.height,
        size.width <= 360
            ? GlassNavigationBar.compactIslandHeight
            : GlassNavigationBar.islandHeight,
      );
      expect(
        GlassNavigationBar.contentFadeInset(
          tester.element(find.byType(GlassNavigationBar)),
        ),
        dock.height + bottom + GlassNavigationBar.contentFadeGap,
      );
      final tabs = [
        for (final tab in MainDestination.values)
          tester.getRect(find.byKey(ValueKey('glass_nav_${tab.name}'))),
      ];
      for (final rect in tabs) {
        expect(rect.width, closeTo(tabs.first.width, 0.01));
        expect(rect.shortestSide, greaterThanOrEqualTo(48));
      }
      expect(tabs[2].center.dx, closeTo(size.width / 2, 0.01));
      expect(tester.takeException(), isNull);
    }
  });
}
