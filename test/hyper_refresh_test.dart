import 'dart:ui' show ImageByteFormat;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_miuix/miuix.dart'
    show MiuixScrollBehaviorListener, MiuixIcons;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/hyper/tab_header.dart';

void main() {
  testWidgets('滚动内容穿过顶栏下缘时逐渐清晰，不出现横向切线', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    const boundary = ValueKey('header-contrast');
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: boundary,
          child: HyperFlow(
            title: '首页',
            mainTab: true,
            content: (_, top) => ListView(
              controller: scroll,
              padding: EdgeInsets.only(top: top),
              children: const [
                SizedBox(
                  height: 1400,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 80,
                        child: ColoredBox(color: Colors.black),
                      ),
                      Expanded(child: ColoredBox(color: Colors.white)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    scroll.jumpTo(300);
    await tester.pumpAndSettle();

    // Contrast across a black/white seam reveals exactly where the backdrop
    // stops blurring. Keep samples clear of the centred title.
    final layer = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(boundary),
    );
    final edge = tester.getBottomLeft(find.byType(TabHeader)).dy;
    for (final ratio in [1.0, 2.625]) {
      final contrast = await tester.runAsync(() async {
        final image = await layer.toImage(pixelRatio: ratio);
        try {
          final pixels = (await image.toByteData(
            format: ImageByteFormat.rawRgba,
          ))!;
          int red(int x, int y) => pixels.getUint8(4 * (image.width * y + x));
          final x = (80 * ratio).round();
          return [
            for (
              int y = ((edge - 24) * ratio).floor();
              y <= (edge + 24) * ratio;
              y++
            )
              red(x + 1, y) - red(x - 2, y),
          ];
        } finally {
          image.dispose();
        }
      });
      expect(contrast!.first, lessThan(40));
      expect(contrast.last, greaterThan(245));
      final steps = [
        for (var i = 1; i < contrast.length; i++)
          (contrast[i] - contrast[i - 1]).abs(),
      ];
      expect(
        steps,
        everyElement(lessThan(24 / ratio + 3)),
        reason: 'pixel ratio $ratio',
      );
    }
  });

  testWidgets('主页面在窄屏大字下保持同排，短屏切换与筛选栏是否固定无关', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    for (final pinned in [false, true]) {
      for (final (size, centered) in const [
        (Size(320, 710), false),
        (Size(320, 552), true),
        (Size(480, 320), false),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            home: HyperFlow(
              title: '四字标题',
              mainTab: true,
              pinContent: pinned,
              actions: [
                HyperTool(
                  symbol: MiuixIcons.os4.search,
                  tooltip: '搜索',
                  onPressed: () {},
                ),
                HyperTool(
                  symbol: MiuixIcons.os4.filter,
                  tooltip: '筛选',
                  onPressed: () {},
                ),
              ],
              content: (_, top) => const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final title = tester.getRect(find.text('四字标题'));
        final search = tester.getRect(find.byTooltip('搜索'));
        final filter = tester.getRect(find.byTooltip('筛选'));
        if (centered) {
          expect(title.center.dx, size.width / 2);
        } else {
          expect(title.left, 16);
        }
        expect(title.center.dy, closeTo(search.center.dy, .01));
        expect(search.left - title.right, greaterThanOrEqualTo(8));
        expect(filter.right, size.width - 16);
        expect(filter.size, const Size.square(48));
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('紧凑四字标题与两枚工具键在大字下保持间距和独立点击区域', (tester) async {
    tester.view.physicalSize = const Size(320, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 540),
            textScaler: TextScaler.linear(2),
          ),
          child: HyperFlow(
            title: '选择发票',
            pinContent: true,
            actions: [
              HyperTool(
                symbol: MiuixIcons.os4.info,
                tooltip: '规则',
                onPressed: () => taps++,
              ),
              HyperTool(
                symbol: MiuixIcons.os4.folder,
                tooltip: '导出记录',
                onPressed: () => taps += 2,
              ),
            ],
            content: (_, top) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('选择发票'));
    final first = tester.getRect(find.byTooltip('规则'));
    expect(first.left - title.right, greaterThanOrEqualTo(5));
    expect(first.width, greaterThanOrEqualTo(48));
    expect(first.height, greaterThanOrEqualTo(48));
    await tester.tapAt(first.center);
    expect(taps, 1);
    await tester.tap(find.byTooltip('导出记录'));
    expect(taps, 3);
  });

  testWidgets('页面内容缩短使列表回到顶部时，标题随列表展开', (tester) async {
    final scroll = ScrollController();
    final rows = ValueNotifier(24);
    addTearDown(scroll.dispose);
    addTearDown(rows.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HyperFlow(
            title: '模型供应商',
            content: (_, top) => ValueListenableBuilder<int>(
              valueListenable: rows,
              builder: (_, n, _) => ListView(
                controller: scroll,
                padding: EdgeInsets.only(top: top),
                children: [
                  for (var i = 0; i < n; i++)
                    SizedBox(height: 70, child: Text('设置 $i')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = tester
        .widget<MiuixScrollBehaviorListener>(
          find.byType(MiuixScrollBehaviorListener),
        )
        .behavior
        .state;
    expect(title.collapsedFraction, 0);
    scroll.jumpTo(420);
    await tester.pumpAndSettle();
    expect(title.collapsedFraction, 1);
    rows.value = 20;
    await tester.pumpAndSettle();
    expect(title.collapsedFraction, 1);
    rows.value = 1;
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(title.collapsedFraction, 0);
    expect(title.contentOffset, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('惯性滚到顶部不会卡在松开刷新，主动下拉后仍正常刷新一次', (tester) async {
    final scroll = ScrollController(initialScrollOffset: 200);
    addTearDown(scroll.dispose);
    var count = 0;
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HyperRefresh(
            onRefresh: () async {
              count++;
            },
            child: ListView.builder(
              controller: scroll,
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              itemCount: 40,
              itemExtent: 72,
              itemBuilder: (_, index) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
                child: Text('第 $index 笔'),
              ),
            ),
          ),
        ),
      ),
    );
    final list = find.byType(ListView);
    final top = tester.getTopLeft(list).dy;
    await tester.fling(list, const Offset(0, 90), 2300);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(tester.getTopLeft(list).dy, top);
    expect(count, 0);
    await tester.drag(list, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(list).dy, top);
    expect(count, 1);

    await tester.drag(list, const Offset(0, 280));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(list);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(list).dy, top);
    expect(count, 2);
    expect(taps, 1);

    await tester.drag(list, const Offset(0, 200));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(list).dy, top);
    expect(count, 3);
  });
}
