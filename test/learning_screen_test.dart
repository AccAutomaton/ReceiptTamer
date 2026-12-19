import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/learning.dart';
import 'package:receipt_tamer/application/assistant/pairing.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/screens/assistant/learning_screen.dart';

class _Seller extends Fake implements SellerLearning {
  @override
  String get seller => '竹里餐饮有限公司';
  @override
  String? get shop => '竹里餐厅';
  @override
  bool enabled = false;
  @override
  bool eligible = true;
  @override
  int samples = 10;
  @override
  int correct = 10;
  @override
  int get previews => 12;
  @override
  int get needsReview => 2;
  @override
  int get trusted => verified ? 1 : 0;
  @override
  String get reason => eligible ? '已通过验证' : '样本不足，请先核对';
  bool verified = false;
  bool mixed = false;
  @override
  List<PairHistory> get history => [
    PairHistory(PairItem(3, seller, 5500, DateTime(2026, 12, 11)), [
      PairItem(1, shop!, 2680, DateTime(2026, 12, 9), delivery: 200),
      PairItem(
        2,
        mixed ? '别家门店' : shop!,
        3320,
        DateTime(2026, 12, 10),
        delivery: 300,
      ),
    ], trusted: verified),
  ];
}

class _Learning extends AssistantLearning {
  _Learning() : super(clock: () => DateTime(2026, 12, 12));
  final store = _Seller();
  bool save = false;
  final changes = <String>[];
  @override
  Future<LearningState> load() async => LearningState(save, [store]);
  @override
  Future<void> setAutoSave(bool value) async {
    save = value;
    changes.add('save-$value');
  }

  @override
  Future<void> enable(SellerLearning seller, bool value) async {
    expect(seller, same(store));
    store.enabled = value;
    changes.add('enable-$value');
  }

  @override
  Future<void> verify(PairHistory history, bool value) async {
    expect(history.invoice.key, 3);
    store.verified = value;
    changes.add('verify-$value');
  }

  @override
  Future<void> clear() async {
    store.enabled = false;
    store.verified = false;
    changes.add('clear');
  }
}

void main() {
  late _Learning learning;
  setUp(() => learning = _Learning());

  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: LearningScreen(learning: learning),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    // AppCard handles taps on a transparent full-card surface above its text.
    final finder = label == learning.store.seller
        ? find.byKey(ValueKey(label))
        : find.text(label);
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        220,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('确认后才开启自动保存，停用和清空学习不混用授权', (tester) async {
    await open(tester);
    await tap(tester, '以后发附件就保存');
    expect(find.textContaining('旧待办不会自动提交'), findsOneWidget);
    await tap(tester, '取消');
    expect(learning.changes, isEmpty);
    await tap(tester, '以后发附件就保存');
    await tap(tester, '允许自动保存');
    expect(learning.changes, ['save-true']);
    expect(learning.store.enabled, isFalse);
    await tap(tester, '清空学习记录');
    expect(learning.changes, ['save-true']);
    await tap(tester, '取消');
    await tap(tester, '清空学习记录');
    await tap(tester, '确认清空');
    expect(learning.save, isTrue);
    await tap(tester, '以后发附件就保存');
    expect(learning.changes, ['save-true', 'clear', 'save-false']);
  });

  testWidgets('逐家授权与暂停，展示整组合开差额，可独立核实或撤销核实', (tester) async {
    await open(tester);
    await tap(tester, learning.store.seller);
    expect(find.textContaining('人工选择 10 次'), findsOneWidget);
    expect(find.textContaining('实付 ¥60.00，差额 ¥5.00'), findsOneWidget);
    await tap(tester, '按历史自动关联');
    expect(find.textContaining('仍需你确认后写入'), findsOneWidget);
    expect(learning.changes, isEmpty);
    await tap(tester, '授权这家店');
    expect(learning.save, isFalse);
    await tap(tester, '按历史自动关联');
    expect(learning.changes, ['enable-true', 'enable-false']);
    await tap(tester, '核实这张发票');
    await tap(tester, '确认核实');
    await tap(tester, '撤销核实');
    await tap(tester, '确认撤销核实');
    expect(learning.changes, [
      'enable-true',
      'enable-false',
      'verify-true',
      'verify-false',
    ]);
  });

  testWidgets('核对样本不足或跨店合开，禁止按店授权和核实跨店发票', (tester) async {
    learning.store
      ..eligible = false
      ..mixed = true;
    await open(tester);
    await tap(tester, learning.store.seller);
    expect(find.text('样本不足，请先核对'), findsOneWidget);
    expect(
      tester.widget<HyperToggleRow>(find.byType(HyperToggleRow)).onChanged,
      isNull,
    );
    expect(find.textContaining('涉及多家店'), findsOneWidget);
    expect(find.text('核实这张发票'), findsNothing);
    expect(learning.changes, isEmpty);
  });

  testWidgets('账本还原令旧授权确认失效', (tester) async {
    await open(tester);
    await tap(tester, '以后发附件就保存');
    LedgerCoordinator.didRestore();
    await tester.pumpAndSettle();
    await tap(tester, '允许自动保存');
    expect(learning.changes, isEmpty);
    expect(find.textContaining('账本已还原'), findsOneWidget);
    await tap(tester, '重新载入');
    expect(find.text('以后发附件就保存'), findsOneWidget);
  });

  testWidgets('紧凑屏大字可查看按店授权说明和核实历史', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await open(tester, scale: 2);
    await tap(tester, learning.store.seller);
    await tap(tester, '核实这张发票');
    await tap(tester, '取消');
    expect(learning.changes, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
