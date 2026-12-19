import 'dart:ui' as ui;

import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

void main() {
  test(
    'surface tokens separate opaque content from legible floating fills',
    () {
      expect(AppGlassTokens.contentFill.a, 1);
      for (final fill in [
        AppGlassTokens.lightFill,
        AppGlassTokens.darkFill,
        AppGlassTokens.lightModalFill,
        AppGlassTokens.darkModalFill,
      ]) {
        expect(fill.a, inInclusiveRange(0.8, 0.95));
      }
      expect(AppGlassTokens.blurSigma, lessThanOrEqualTo(12));
    },
  );

  testWidgets('高对比模式提供不透明悬浮层并关闭背景模糊', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(highContrast: true),
          child: GlassSurface(
            preset: GlassSurfacePreset.navigation,
            child: Text('导航'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    final surface = tester.widget<MiuixSurface>(find.byType(MiuixSurface));
    expect(surface.color, AppEntityTokens.lightFill);
    expect(surface.color!.a, 1);
    expect(
      AppGlassTokens.lightFill.a,
      lessThan(AppGlassTokens.lightModalFill.a),
    );
  });

  testWidgets('panel surface renders without blur and keeps rounded clipping', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: GlassSurface(
              borderRadius: BorderRadius.all(Radius.circular(24)),
              child: Text('玻璃内容'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('玻璃内容'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    final clip = tester.widget<ClipPath>(
      find.descendant(
        of: find.byType(GlassSurface),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ClipPath &&
              widget.clipper is ShapeBorderClipper &&
              (widget.clipper! as ShapeBorderClipper).shape is MiuixGlassShape,
        ),
      ),
    );
    final path = clip.clipper! as ShapeBorderClipper;
    expect(
      (path.shape as MiuixGlassShape).resolve(TextDirection.ltr),
      BorderRadius.circular(24),
    );
  });

  testWidgets('panel surface uses an opaque flat entity default', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GlassSurface(child: SizedBox(width: 20, height: 20)),
        ),
      ),
    );

    final surface = tester.widget<MiuixSurface>(find.byType(MiuixSurface));
    expect(surface.color, AppEntityTokens.lightFill);
    expect(surface.color!.a, 1);
    expect(surface.cornerRadius, AppRadii.glassLarge);
    expect(surface.border, isNull);
    expect(surface.shadowElevation, 0);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('panel pre-composites legacy translucent content fills', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GlassSurface(
            fillColor: AppGlassTokens.lightFill,
            child: Text('月份栏'),
          ),
        ),
      ),
    );

    final opaqueFill = tester
        .widget<MiuixSurface>(find.byType(MiuixSurface))
        .color!;
    expect(opaqueFill.a, 1);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('floating and modal roles keep one bounded blur layer', (
    tester,
  ) async {
    Future<void> pumpPreset(GlassSurfacePreset preset) {
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GlassSurface(
              preset: preset,
              blurSigma: 30,
              child: const Text('浮层'),
            ),
          ),
        ),
      );
    }

    void expectClampedSurface(Color fillColor) {
      final backdropFilterFinder = find.byType(BackdropFilter);
      expect(backdropFilterFinder, findsOneWidget);
      final backdropFilter = tester.widget<BackdropFilter>(
        backdropFilterFinder,
      );
      expect(
        backdropFilter.filter,
        ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      );
      final glass = tester.widget<MiuixGlassPanel>(
        find.byType(MiuixGlassPanel),
      );
      expect(glass.fill, fillColor);
      expect(glass.fill!.a, inInclusiveRange(.8, .95));
      expect(glass.shadow, isNull);
      expect(glass.stroke, isNotNull);
    }

    await pumpPreset(GlassSurfacePreset.floating);
    expectClampedSurface(AppGlassTokens.lightFill);

    await pumpPreset(GlassSurfacePreset.sheet);
    expectClampedSurface(AppGlassTokens.lightModalFill);
  });
}
