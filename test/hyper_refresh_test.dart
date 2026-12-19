import 'package:flutter_miuix/miuix.dart' show MiuixScrollBehaviorListener;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';

void main() {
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
