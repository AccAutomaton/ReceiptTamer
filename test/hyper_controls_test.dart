import 'dart:ui' show SemanticsAction;

import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_tooltip.dart';

void main() {
  testWidgets('整行只提供一个命名的操作，末尾移除按钮与预览可分别触发', (tester) async {
    final events = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              HyperPreference(
                title: const Text('发票原件'),
                tooltip: '预览或手动录入',
                selected: true,
                onTap: () => events.add('预览'),
                trailingAction: HyperIconAction(
                  tooltip: '移除发票',
                  icon: const HyperIcon(Icons.close),
                  onPressed: () => events.add('移除'),
                ),
              ),
              HyperDisclosure(
                title: const Text('导出详情'),
                onExpansionChanged: (v) => events.add('展开 $v'),
                children: const [Text('明细表')],
              ),
              HyperPress(
                onTap: () => events.add('更多'),
                child: const Text('查看更多'),
              ),
            ],
          ),
        ),
      ),
    );
    // Match only nodes exported to the platform, ignoring merged descendants.
    final targets = find.semantics
        .byPredicate(
          (s) =>
              !s.isMergedIntoParent &&
              s.getSemanticsData().hasAction(SemanticsAction.tap),
        )
        .evaluate();
    SemanticsFinder action(String label) => find.semantics.byPredicate(
      (s) => !s.isMergedIntoParent && s.getSemanticsData().label == label,
    );
    expect(
      targets.map((s) => s.getSemanticsData().label),
      unorderedEquals(['发票原件', '移除发票', '导出详情', '查看更多']),
    );
    final primary = action('发票原件');
    expect(
      primary.evaluate().single,
      isSemantics(isSelected: true, hasTapAction: true),
    );
    expect(primary.evaluate().single.getSemanticsData().tooltip, '预览或手动录入');
    final disclosure = action('导出详情');
    expect(
      disclosure.evaluate().single,
      isSemantics(isExpanded: false, hasExpandedState: true),
    );
    for (final target in [
      primary,
      action('移除发票'),
      disclosure,
      action('查看更多'),
    ]) {
      tester.semantics.tap(target);
      await tester.pumpAndSettle();
    }
    expect(disclosure.evaluate().single, isSemantics(isExpanded: true));
    expect(find.text('明细表'), findsOneWidget);
    await tester.tap(find.byTooltip('移除发票'));
    await tester.tap(find.text('发票原件'));
    await tester.pumpAndSettle();
    expect(events, ['预览', '移除', '展开 true', '更多', '移除', '预览']);
  });

  testWidgets('读屏把工具键与相邻标题分开，文字按钮只有一个操作目标', (tester) async {
    var presses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Row(
                children: [
                  const Expanded(child: Text('本机记录')),
                  HyperIconAction(
                    tooltip: '查看规则',
                    icon: const HyperIcon(Icons.info_outline),
                    onPressed: () => presses++,
                  ),
                ],
              ),
              HyperAction(
                onPressed: () => presses++,
                child: const Text('确认保存'),
              ),
            ],
          ),
        ),
      ),
    );
    for (final label in ['查看规则', '确认保存']) {
      final finder = find.semantics.byLabel(label);
      expect(finder, findsOneWidget);
      expect(
        finder.evaluate().single.getSemanticsData().flagsCollection.isButton,
        isTrue,
      );
      tester.semantics.tap(finder);
      await tester.pumpAndSettle();
    }
    expect(presses, 2);
  });

  testWidgets('读屏和触摸提示共用文案，长按不触发主操作，帮助可点按', (tester) async {
    int pressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HyperIconAction(
                  tooltip: '编辑订单',
                  onPressed: () => pressed++,
                  icon: const HyperIcon(Icons.edit),
                ),
                const HyperTooltip(
                  message: '修改仅保留在草稿中',
                  triggerMode: TooltipTriggerMode.tap,
                  child: SizedBox.square(
                    dimension: 48,
                    child: Center(child: Text('说明')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final edit = find.byTooltip('编辑订单');
    await tester.longPress(edit);
    await tester.pumpAndSettle();
    expect(find.byType(MiuixPlainTooltip), findsOneWidget);
    expect(find.text('编辑订单'), findsOneWidget);
    expect(pressed, 0);
    await tester.tap(find.text('说明'));
    await tester.pumpAndSettle();
    expect(find.text('修改仅保留在草稿中'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(MiuixPlainTooltip), findsNothing);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(pressed, 1);
  });

  testWidgets('窄屏和大字的分段选项均可阅读和切换', (tester) async {
    for (final scale in [1.0, 2.0]) {
      var selection = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: scale == 1 ? 350 : 280,
                child: StatefulBuilder(
                  builder: (context, setState) {
                    return HyperSegments<int>(
                      options: const {1: '一起回退', 2: '仅对话', 3: '仅账本'},
                      selected: selection,
                      onChanged: (value) => setState(() => selection = value),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(MiuixGlassSegmentedTabRow),
        scale == 1 ? findsOneWidget : findsNothing,
      );
      final choice = find.text('仅账本');
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(selection, 3);
      expect(find.text('一起回退'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('开关可点文字、点滑块或拖动，每次只执行一次', (tester) async {
    final changes = <bool>[];
    var enabled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return HyperToggleRow(
                title: const Text('标注订单时间'),
                value: enabled,
                onChanged: (value) => setState(() {
                  changes.add(value);
                  enabled = value;
                }),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('标注订单时间'));
    await tester.pumpAndSettle();
    final track = find.byType(MiuixSwitch);
    await tester.tap(track);
    await tester.pumpAndSettle();
    await tester.drag(track, const Offset(44, 0));
    await tester.pumpAndSettle();
    expect(changes, [true, false, true]);
    expect(
      tester.getSemantics(find.byType(HyperToggleRow)),
      isSemantics(
        label: '标注订单时间',
        hasToggledState: true,
        isToggled: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('禁用时长按和点击都不触发，长按专用入口不触发点击', (tester) async {
    final taps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              HyperIconAction(
                onPressed: null,
                tooltip: '删除',
                onLongPress: () => taps.add('删除'),
                icon: const HyperIcon(Icons.delete),
              ),
              HyperCheck(value: false, onChanged: (v) => taps.add('勾选')),
              HyperPress(
                onLongPress: () => taps.add('详情'),
                child: const Text('文件'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.longPress(find.byTooltip('删除'));
    await tester.tap(find.text('文件'));
    await tester.longPress(find.text('文件'));
    final target = find.byType(HyperCheck);
    expect(tester.getSize(target), const Size.square(48));
    await tester.tapAt(tester.getTopLeft(target) + const Offset(6, 24));
    await tester.pumpAndSettle();
    expect(taps, ['详情', '勾选']);
  });
}
