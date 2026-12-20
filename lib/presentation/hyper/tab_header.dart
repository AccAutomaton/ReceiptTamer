import 'dart:ui' as ui;

import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';

/// One toolbar row for the four large-title tabs. The text moves within the
/// available space, while the trailing buttons keep their full touch targets.
class TabHeader extends StatelessWidget {
  const TabHeader({
    super.key,
    required this.title,
    required this.actions,
    required this.scroll,
    required this.compact,
    required this.controls,
    required this.band,
    required this.isContentScrolled,
    required this.large,
    required this.small,
  });

  static const expandedHeight = 80.0;
  static const foldedHeight = 56.0;
  static const edge = MiuixTopAppBarDefaults.actionIconPadding;
  static const titleGap = 8.0;
  static const bandOverhang = 14.0;

  static bool useInlineLayout(BuildContext context, Widget? controls) =>
      controls != null ||
      MediaQuery.orientationOf(context) == Orientation.landscape;

  // Keep the last home action clear of the navigation bar in landscape.
  static double compactHeight(BuildContext context) =>
      MediaQuery.sizeOf(context).height < 400
      ? MiuixTopAppBarDefaults.smallTopAppBarCenterHeight
      : foldedHeight;

  final String title;
  final List<Widget> actions;
  final MiuixTopAppBarState scroll;
  final bool compact;
  final Widget? controls;
  final Gradient band;
  final bool isContentScrolled;
  final double large;
  final double small;

  @override
  Widget build(BuildContext context) {
    final mi = MiuixTheme.of(context);
    final progress = compact ? 1.0 : scroll.collapsedFraction;
    final inline = compact && useInlineLayout(context, controls);
    final folded = progress >= .5;
    final duration = AppMotion.adaptive(context, AppMotion.standard);

    Widget heading(double size) => Semantics(
      header: true,
      child: MediaQuery.withNoTextScaling(
        child: MiuixText(
          title,
          style: mi.textStyles.title1.copyWith(fontSize: size, height: 1.25),
          color: mi.colors.onSurface,
          maxLines: 1,
          softWrap: false,
        ),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          bottom: -bandOverhang,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: isContentScrolled ? 1 : 0,
              duration: duration,
              child: DecoratedBox(decoration: BoxDecoration(gradient: band)),
            ),
          ),
        ),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: edge),
            child: SizedBox(
              height: compact
                  ? compactHeight(context)
                  : ui.lerpDouble(expandedHeight, foldedHeight, progress),
              child: LayoutBuilder(
                builder: (context, bounds) => Row(
                  children: [
                    if (inline) ...[
                      heading(small.clamp(17.0, 18.0)),
                      if (controls case final filter?) ...[
                        const SizedBox(width: titleGap),
                        Expanded(
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.25,
                            child: filter,
                          ),
                        ),
                      ] else
                        const Spacer(),
                    ] else
                      Expanded(
                        child: TweenAnimationBuilder<double>(
                          duration: duration,
                          curve: AppMotion.curve,
                          tween: Tween(end: folded ? 1 : 0),
                          builder: (context, t, _) => CustomSingleChildLayout(
                            delegate: _TitlePosition(bounds.maxWidth, t),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: heading(ui.lerpDouble(large, small, t)!),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(width: titleGap),
                    ...actions,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The row already reserved the actual button widths. Centre the folded title
/// on the screen, moving it left only when it would run into the buttons.
class _TitlePosition extends SingleChildLayoutDelegate {
  const _TitlePosition(this.width, this.progress);

  final double width;
  final double progress;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final center = (width - childSize.width) / 2;
    final end = center.clamp(0.0, size.width - childSize.width);
    return Offset(end * progress, (size.height - childSize.height) / 2);
  }

  @override
  bool shouldRelayout(_TitlePosition oldDelegate) =>
      oldDelegate.width != width || oldDelegate.progress != progress;
}
