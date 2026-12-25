import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'hyper_preference.dart';
import 'hyper_press.dart';

/// Keep the whole 48dp target accessible around the compact circular glyph.
class HyperCheck extends StatelessWidget {
  const HyperCheck({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return _ToggleTarget(
      checked: value,
      onTap: change == null ? null : () => change(!value),
      child: HyperCheckMark(value: value, onChanged: change),
    );
  }
}

/// The glyph is shared by standalone targets and rows that handle their own taps.
class HyperCheckMark extends StatelessWidget {
  const HyperCheckMark({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final bool value;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final active = onChanged != null;
    final colors = MiuixTheme.of(context).colors;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: active && !value
            ? Border.all(
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: .46),
                width: 1.15,
              )
            : null,
      ),
      child: MiuixCheckbox(
        value: value,
        enabled: active,
        onChanged: onChanged,
        colors: MiuixCheckboxColors(
          checkedForegroundColor: colors.onPrimary,
          uncheckedForegroundColor: colors.secondary,
          disabledCheckedForegroundColor: colors.disabledOnPrimary,
          disabledUncheckedForegroundColor: colors.disabledOnPrimary,
          checkedBackgroundColor: colors.primary,
          uncheckedBackgroundColor: Colors.transparent,
          disabledCheckedBackgroundColor: colors.disabledPrimary,
          disabledUncheckedBackgroundColor: colors.disabledSecondary,
        ),
      ),
    );
  }
}

class HyperSwitch extends StatelessWidget {
  const HyperSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return _ToggleTarget(
      toggled: value,
      onTap: change == null ? null : () => change(!value),
      child: MiuixSwitch(
        value: value,
        enabled: change != null,
        onChanged: change,
      ),
    );
  }
}

class _ToggleTarget extends StatelessWidget {
  const _ToggleTarget({
    required this.child,
    required this.onTap,
    this.checked,
    this.toggled,
  });
  final Widget child;
  final VoidCallback? onTap;
  final bool? checked;
  final bool? toggled;

  @override
  Widget build(BuildContext context) => Semantics(
    enabled: onTap != null,
    onTap: onTap,
    checked: checked,
    toggled: toggled,
    excludeSemantics: true,
    child: HyperPress(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      ),
    ),
  );
}

class HyperToggleRow extends StatelessWidget {
  const HyperToggleRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.leading,
    this.contentPadding,
  }) : check = false;
  const HyperToggleRow.check({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.contentPadding,
  }) : check = true,
       leading = null;
  final Widget title;
  final Widget? leading;
  final bool value;
  final bool check;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    final enabled = change != null;
    return MergeSemantics(
      child: Semantics(
        toggled: check ? null : value,
        checked: check ? value : null,
        enabled: enabled,
        child: HyperPreference(
          title: Opacity(opacity: enabled ? 1 : .55, child: title),
          contentPadding: contentPadding,
          onTap: change == null ? null : () => change(!value),
          leading: check
              ? ExcludeSemantics(
                  child: HyperCheckMark(
                    value: value,
                    onChanged: change == null
                        ? null
                        : (v) => change(v ?? false),
                  ),
                )
              : leading,
          trailing: check
              ? null
              : ExcludeSemantics(
                  child: MiuixSwitch(
                    value: value,
                    enabled: enabled,
                    onChanged: change,
                  ),
                ),
        ),
      ),
    );
  }
}
