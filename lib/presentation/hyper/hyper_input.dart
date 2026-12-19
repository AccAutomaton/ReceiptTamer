// Miuix 1.4 uses the SDK TextField internally. Keep its Material ancestor
// and localization type scoped here, independent of the material_ui router.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk;
import 'package:flutter_localizations/flutter_localizations.dart' as sdk_i18n;
import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';

/// The built-in SDK and the separate material_ui package have distinct
/// localization types. Miuix popups need the former even inside an overlay.
class MiuixInputHost extends StatelessWidget {
  const MiuixInputHost({super.key, required this.child, this.editable = false});
  final Widget child;
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Localizations.override(
      context: context,
      delegates: const [
        // Miuix looks up SDK localization types, not material_ui delegate types.
        // ignore: deprecated_member_use
        sdk_i18n.GlobalMaterialLocalizations.delegate,
        // ignore: deprecated_member_use
        sdk_i18n.GlobalCupertinoLocalizations.delegate,
      ],
      child: !editable
          ? child
          : sdk.Theme(
              data: sdk.ThemeData(
                brightness: scheme.brightness,
                colorSchemeSeed: scheme.primary,
                fontFamily: AppTypography.bodyFamily,
                textSelectionTheme: sdk.TextSelectionThemeData(
                  cursorColor: scheme.primary,
                  selectionHandleColor: scheme.primary,
                  selectionColor: scheme.primary.withValues(alpha: .24),
                ),
              ),
              child: sdk.Material(
                type: sdk.MaterialType.transparency,
                child: child,
              ),
            ),
    );
  }
}

/// Fields with explicit IME privacy settings, amount formatters or validators
/// use the same surface around an undecorated editing control.
class HyperInputFrame extends StatefulWidget {
  const HyperInputFrame({
    super.key,
    required this.child,
    this.error = false,
    this.radius = AppRadii.control,
    this.enabled = true,
  });
  final Widget child;
  final bool error;
  final bool enabled;
  final double radius;

  @override
  State<HyperInputFrame> createState() => _HyperInputFrameState();
}

class _HyperInputFrameState extends State<HyperInputFrame> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (value) {
        if (mounted && value != _focused) setState(() => _focused = value);
      },
      child: MiuixSurface(
        color: AppEntityTokens.subtleFillFor(context),
        cornerRadius: widget.radius,
        border: widget.error
            ? Border.all(color: scheme.error, width: 1.5)
            : _focused && widget.enabled
            ? Border.all(color: scheme.primary, width: 1.5)
            : null,
        child: widget.child,
      ),
    );
  }
}

InputDecoration bareInput({
  String? hint,
  TextStyle? hintStyle,
  Widget? leading,
  Widget? trailing,
  String? counterText,
  EdgeInsetsGeometry? padding,
}) => InputDecoration(
  hintText: hint,
  hintStyle: hintStyle,
  counterText: counterText,
  isDense: true,
  filled: false,
  prefixIcon: leading,
  suffixIcon: trailing,
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  errorBorder: InputBorder.none,
  focusedErrorBorder: InputBorder.none,
  contentPadding:
      padding ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
);
