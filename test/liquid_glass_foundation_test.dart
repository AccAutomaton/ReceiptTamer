import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/liquid_glass_background.dart';

void main() {
  testWidgets('AppCard uses an opaque flat surface without a default outline', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AppCard(child: Text('内容卡片'))),
      ),
    );

    final decorations = find
        .descendant(
          of: find.byType(AppCard),
          matching: find.byType(DecoratedBox),
        )
        .evaluate()
        .map((element) => element.widget)
        .whereType<DecoratedBox>()
        .map((widget) => widget.decoration)
        .whereType<ShapeDecoration>();
    final decoration = decorations.firstWhere(
      (decoration) => decoration.color == AppGlassTokens.contentFill,
    );

    expect(decoration.color, AppGlassTokens.contentFill);
    expect(decoration.color!.a, 1);
    expect(decoration.gradient, isNull);
    final shape = decoration.shape as MiuixSquircleBorder;
    expect(shape.cornerRadius, AppRadii.card);
    expect(shape.side, BorderSide.none);
    expect(decoration.shadows, isNull);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('interactive AppCard keeps flat geometry while pressed', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppCard(onTap: () => tapped = true, child: const Text('可点击卡片')),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('可点击卡片')),
    );
    await tester.pump();
    expect(find.byType(AnimatedScale), findsNothing);
    expect(find.byType(AnimatedSlide), findsNothing);
    await gesture.up();
    await tester.pump();
    expect(tapped, isTrue);
  });

  testWidgets('AppIconButton uses flat transparent chrome', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppIconButton(icon: Icons.search, onPressed: () {}),
        ),
      ),
    );

    final iconButton = tester.widget<MiuixIconButton>(
      find.byType(MiuixIconButton),
    );
    final surface = iconButton.child as DecoratedBox;
    final shape = surface.decoration as ShapeDecoration;
    expect(shape.color, Colors.transparent);
    expect((shape.shape as MiuixSquircleBorder).side, BorderSide.none);
    expect((shape.shape as MiuixSquircleBorder).cornerRadius, AppRadii.button);
    expect(iconButton.minHeight, 48);
    expect(iconButton.minWidth, 48);
    expect(tester.getSize(find.byWidget(surface)), const Size.square(44));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('AppButton stays opaque with zero elevation in every state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: AppButton(text: '保存', onPressed: () {}),
          ),
        ),
      ),
    );

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(AnimatedScale), findsNothing);
    expect(find.byType(AnimatedSlide), findsNothing);

    final button = tester.widget<MiuixButton>(find.byType(MiuixButton));
    expect(button.colors!.color.a, 1);
    expect(button.colors!.disabledColor.a, 1);
    final press = await tester.startGesture(tester.getCenter(find.text('保存')));
    await tester.pump(const Duration(milliseconds: 100));
    final faces = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(MiuixButton),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((w) => w.decoration)
        .whereType<ShapeDecoration>();
    expect(faces.first.color!.a, 1);
    expect(faces.first.shadows, isNull);
    await press.up();
  });

  testWidgets('LiquidGlassBackground paints a quiet continuous backdrop', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: LiquidGlassBackground(child: Text('晨雾背景'))),
      ),
    );

    expect(find.text('晨雾背景'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(LiquidGlassBackground),
        matching: find.byType(DecoratedBox),
      ),
      findsWidgets,
    );
  });
}
