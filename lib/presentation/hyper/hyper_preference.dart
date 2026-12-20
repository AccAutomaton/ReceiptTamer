import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'hyper_icon.dart';
import 'hyper_tooltip.dart';

/// A preference or document row. [detail] holds record data, never a hint.
class HyperPreference extends StatelessWidget {
  const HyperPreference({
    super.key,
    required this.title,
    this.detail,
    this.leading,
    this.trailing,
    this.trailingAction,
    this.tooltip,
    this.onTap,
    this.selected = false,
    this.dense = false,
    this.contentPadding,
  }) : assert(trailing == null || trailingAction == null);

  final Widget title;
  final Widget? detail;
  final Widget? leading;

  /// Visual value or indicator belonging to the primary action.
  final Widget? trailing;

  /// A separate button with its own tap, focus and accessibility label.
  final Widget? trailingAction;
  final String? tooltip;
  final VoidCallback? onTap;
  final bool selected;
  final bool dense;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inset = contentPadding ?? const EdgeInsets.symmetric(horizontal: 16);
    final muted = scheme.onSurfaceVariant;
    final color = selected ? scheme.primary : scheme.onSurface;
    final action = trailingAction;
    final margin = inset
        .add(EdgeInsets.symmetric(vertical: dense ? 6 : 9))
        .resolve(Directionality.of(context));
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final primary = MiuixBasicComponent(
      insideMargin: action == null
          ? margin
          : rtl
          ? margin.copyWith(left: 8)
          : margin.copyWith(right: 8),
      onClick: onTap,
      role: onTap == null ? null : MiuixBasicComponentRole.button,
      startAction: leading == null
          ? null
          : Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: IconTheme.merge(
                data: IconThemeData(color: color, size: 24),
                child: leading!,
              ),
            ),
      endActions: trailing == null
          ? null
          : [
              IconTheme.merge(
                data: IconThemeData(color: muted, size: 19),
                child: DefaultTextStyle.merge(
                  style: theme.textTheme.bodyMedium!.copyWith(color: muted),
                  child: trailing!,
                ),
              ),
            ],
      content: [
        DefaultTextStyle.merge(
          style: theme.textTheme.bodyLarge!.copyWith(
            fontSize: dense ? 15 : 17,
            color: color,
            height: 1.32,
          ),
          child: title,
        ),
        if (detail != null) ...[
          const SizedBox(height: 3),
          DefaultTextStyle.merge(
            style: theme.textTheme.bodyMedium!.copyWith(
              color: muted,
              height: 1.36,
            ),
            child: detail!,
          ),
        ],
      ],
    );
    // The Miuix row and its inner pressable both expose a tap target.
    // Merge only the primary region so the trailing button stays independent.
    Widget row = MergeSemantics(
      child: Semantics(
        selected: selected ? true : null,
        child: tooltip == null
            ? primary
            : HyperTooltip(message: tooltip!, child: primary),
      ),
    );
    if (action != null) {
      row = Row(
        children: [
          Expanded(child: row),
          Padding(
            padding: EdgeInsetsDirectional.only(
              end: rtl ? margin.left : margin.right,
              top: margin.top,
              bottom: margin.bottom,
            ),
            child: action,
          ),
        ],
      );
    }
    if (!selected) return row;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: const MiuixSquircleBorder(cornerRadius: 18),
        color: scheme.primary.withValues(alpha: .09),
      ),
      child: row,
    );
  }
}

class HyperDisclosure extends StatefulWidget {
  const HyperDisclosure({
    super.key,
    required this.title,
    this.detail,
    this.tilePadding,
    this.childrenPadding,
    this.initiallyExpanded = false,
    this.onExpansionChanged,
    this.hideDetailOnExpand = false,
    required this.children,
  });
  final Widget title;
  final Widget? detail;
  final EdgeInsetsGeometry? tilePadding;
  final EdgeInsetsGeometry? childrenPadding;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;
  final bool hideDetailOnExpand;
  final List<Widget> children;
  @override
  State<HyperDisclosure> createState() => _HyperDisclosureState();
}

class _HyperDisclosureState extends State<HyperDisclosure> {
  late bool _open = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 240);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Semantics(
            expanded: _open,
            child: HyperPreference(
              title: widget.title,
              detail: _open && widget.hideDetailOnExpand ? null : widget.detail,
              contentPadding: widget.tilePadding,
              trailing: AnimatedRotation(
                duration: duration,
                turns: _open ? .5 : 0,
                curve: Curves.easeOutCubic,
                child: const HyperIcon(Icons.expand_more_rounded),
              ),
              onTap: () {
                setState(() => _open = !_open);
                widget.onExpansionChanged?.call(_open);
              },
            ),
          ),
        ),
        AnimatedSize(
          duration: duration,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _open
              ? Padding(
                  padding: widget.childrenPadding ?? EdgeInsets.zero,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: widget.children,
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
