import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_system_ui.dart';
import 'hyper_action.dart';
import 'hyper_icon.dart';
import 'hyper_theme.dart';

class HyperBack extends StatelessWidget {
  const HyperBack({super.key, this.onPressed});
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => HyperIconAction(
    tooltip: '返回',
    icon: const HyperIcon(Icons.arrow_back),
    onPressed: onPressed ?? () => Navigator.maybePop(context),
  );
}

/// Compact route header. Screens with scrolling large titles use HyperFlow.
class HyperBar extends StatelessWidget implements PreferredSizeWidget {
  const HyperBar({
    super.key,
    this.title,
    this.leading,
    this.actions = const [],
    this.backgroundColor,
    this.compact = false,
    this.foregroundColor,
    this.systemOverlayStyle,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;
  final Color? backgroundColor;
  final bool compact;
  final Color? foregroundColor;
  final SystemUiOverlayStyle? systemOverlayStyle;

  double get _gap => compact ? 2 : 7;
  @override
  Size get preferredSize => Size.fromHeight(
    MiuixTopAppBarDefaults.smallTopAppBarCenterHeight + 2 * _gap,
  );

  @override
  Widget build(BuildContext context) {
    if (MiuixTheme.maybeOf(context) == null) {
      return HyperTheme(child: Builder(builder: _buildBar));
    }
    return _buildBar(context);
  }

  Widget _buildBar(BuildContext context) {
    final theme = Theme.of(context);
    final mi = MiuixTheme.of(context);
    final back =
        leading ??
        (ModalRoute.of(context)?.impliesAppBarDismissal == true
            ? const HyperBack()
            : null);
    final ink = foregroundColor ?? theme.colorScheme.onSurface;
    final media = MediaQuery.of(context);
    final edge = media.size.width < 370 ? 12.0 : 16.0;
    final items = <Widget>[
      for (var i = 0; i < actions.length; i++) ...[
        if (i > 0) const SizedBox(width: 6),
        actions[i],
      ],
    ];
    final widget = title;
    final label = widget is Text ? widget.data : null;
    final padding = edge + (back != null || items.isNotEmpty ? 56 : 0);
    final style = mi.textStyles.title3.copyWith(
      color: ink,
      fontSize: 19,
      height: 1.26,
      fontWeight: FontWeight.w500,
    );
    final inline =
        label != null &&
        actions.length <= 1 &&
        actions.every((a) => a is HyperIconAction) &&
        media.textScaler.scale(19).clamp(17, 26) * label.length <
            media.size.width - media.padding.horizontal - 2 * padding;
    final Widget bar;
    if (inline) {
      bar = MiuixTheme(
        data: mi.copyWith(textStyles: mi.textStyles.copy(title3: style)),
        child: MiuixSmallTopAppBar(
          title: label,
          color: Colors.transparent,
          titleColor: ink,
          navigationIcon: back,
          navigationIconPadding: edge,
          titlePadding: padding,
          actionIconPadding: edge,
          actions: items,
          defaultWindowInsetsPadding: false,
        ),
      );
    } else {
      // Keep file paths, long labels, and compound actions out of each other's
      // hit areas. The title can use spare space on either side.
      bar = SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: edge),
          child: SizedBox(
            height: MiuixTopAppBarDefaults.smallTopAppBarCenterHeight,
            child: NavigationToolbar(
              leading: back == null
                  ? null
                  : Center(widthFactor: 1, child: back),
              trailing: items.isEmpty
                  ? null
                  : Row(mainAxisSize: MainAxisSize.min, children: items),
              middleSpacing: 8,
              middle: widget == null
                  ? null
                  : DefaultTextStyle.merge(
                      style: style,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      child: Semantics(
                        header: true,
                        child: FittedBox(fit: BoxFit.scaleDown, child: widget),
                      ),
                    ),
            ),
          ),
        ),
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value:
          systemOverlayStyle ?? AppSystemUi.overlayStyleFor(theme.brightness),
      child: ColoredBox(
        color: backgroundColor ?? Colors.transparent,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: _gap),
          child: HyperBarTools(
            fill: foregroundColor == Colors.white
                ? const Color(0xA6202022)
                : AppEntityTokens.fillFor(context),
            ink: ink,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.34,
              child: bar,
            ),
          ),
        ),
      ),
    );
  }
}
