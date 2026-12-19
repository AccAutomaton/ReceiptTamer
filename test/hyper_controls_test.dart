import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';

void main() {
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
