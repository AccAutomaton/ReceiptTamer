import 'dart:ui' show ImageByteFormat, SemanticsAction;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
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

  testWidgets('滚动时导航透出真实背景颜色，高对比模式隔离背景', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final boundary = GlobalKey();
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    Future<void> pumpFeed({required bool highContrast}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: MediaQueryData(size: size, highContrast: highContrast),
            child: RepaintBoundary(
              key: boundary,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ListView(
                    controller: scroll,
                    itemExtent: size.height,
                    children: const [
                      ColoredBox(color: Color(0xFFEC4030)),
                      ColoredBox(color: Color(0xFF3060EC)),
                    ],
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: GlassNavigationBar(
                      selectedIndex: 0,
                      onDestinationSelected: (_) {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // Sample inside the lens, halfway between two icons, with no text on top.
    Future<int> redMinusBlue() async {
      final layer = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundary),
      );
      final tab = tester.getRect(
        find.byKey(const ValueKey('glass_nav_invoices')),
      );
      final point = layer.globalToLocal(tab.centerLeft);
      final delta = await tester.runAsync(() async {
        final image = await layer.toImage();
        try {
          final pixels = await image.toByteData(
            format: ImageByteFormat.rawRgba,
          );
          final at = 4 * (point.dy.floor() * image.width + point.dx.floor());
          return pixels!.getUint8(at) - pixels.getUint8(at + 2);
        } finally {
          image.dispose();
        }
      });
      return delta!;
    }

    await pumpFeed(highContrast: false);
    expect(await redMinusBlue(), greaterThan(40));
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(await redMinusBlue(), lessThan(-40));

    await pumpFeed(highContrast: true);
    final first = await redMinusBlue();
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(await redMinusBlue(), first);
  });

  testWidgets('底栏五个入口顺序固定，助手居中，点击可达所有标签', (tester) async {
    final selections = <int>[];
    await pumpDock(tester, onSelect: selections.add);

    expect(find.text('新增'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w is HyperIcon && w.icon == Icons.add_rounded,
      ),
      findsNothing,
    );
    final nav = tester.widget<MiuixGlassNavigationBar>(
      find.byType(MiuixGlassNavigationBar),
    );
    final island = tester.widget<GlassSurface>(
      find.byKey(const ValueKey('glass_nav_island')),
    );
    expect(island.blurSigma, lessThanOrEqualTo(12));
    expect(island.preset, GlassSurfacePreset.navigation);
    expect(island.boxShadow, isNull);
    expect(nav.selectedIndex, 0);
    expect(nav.items.map((item) => item.label), ['首页', '订单', '助手', '发票', '报销']);
    expect(nav.alpha, inExclusiveRange(0, 1));
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.byType(AssistantSymbol), findsOneWidget);
    for (final label in ['首页', '订单', '助手', '发票', '报销']) {
      await tester.tap(find.text(label));
    }
    expect(selections, [0, 1, 2, 3, 4]);
    await tester.pumpAndSettle();
  });

  testWidgets('按住底栏滑动，松开时只切换到最终项目，取消不切换', (tester) async {
    final selected = <int>[];
    await pumpDock(tester, onSelect: selected.add);
    for (final cancel in [true, false]) {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('首页')),
      );
      await gesture.moveTo(tester.getCenter(find.text('助手')));
      await gesture.moveTo(tester.getCenter(find.text('发票')));
      expect(selected, isEmpty);
      if (cancel) {
        await gesture.cancel();
      } else {
        await gesture.up();
      }
      await tester.pumpAndSettle();
    }
    expect(selected, [3]);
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
      (const Size(412, 915), 412 * 0.066, 14.0, 0.0),
      (const Size(360, 800), 360 * 0.066, 12.0, 0.0),
      (const Size(320, 720), 320 * 0.066, 34.0, 34.0),
      (const Size(800, 900), 170.0, 34.0, 34.0),
    ]) {
      await pumpDock(tester, size: size, bottomInset: safe, textScale: 2);
      final dock = tester.getRect(
        find.byKey(const ValueKey('glass_nav_island')),
      );
      expect(dock.left, closeTo(margin, 0.01));
      expect(size.width - dock.right, closeTo(margin, 0.01));
      expect(size.height - dock.bottom, bottom);
      expect(
        dock.height,
        size.width <= 360
            ? GlassNavigationBar.compactIslandHeight
            : GlassNavigationBar.islandHeight,
      );
      expect(
        GlassNavigationBar.scrollClearance(
          tester.element(find.byType(GlassNavigationBar)),
        ),
        dock.height + bottom + GlassNavigationBar.gap,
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
