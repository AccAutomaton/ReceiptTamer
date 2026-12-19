import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_calendar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_input.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

/// App Text Field - Unified text field widget with consistent styling
class AppTextField extends StatefulWidget {
  final TextStyle? textStyle;
  final String? label;
  final String? hint;
  final String? initialValue;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final bool readOnly;
  final bool obscureText;
  final int? maxLines;
  final int? minLines;
  final int? maxLength;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextInputAction? textInputAction;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final String? errorText;
  final String? helperText;
  final String? counterText;
  final bool enabled;
  final bool required;
  final bool autocorrect;
  final bool enableSuggestions;
  final bool manualPasteContextMenu;
  final bool autofocus;
  final bool enableIMEPersonalizedLearning;
  final FocusNode? focusNode;
  final TextCapitalization textCapitalization;
  final EdgeInsetsGeometry? contentPadding;
  final double? borderRadius;
  final VoidCallback? onEditingComplete;
  final ValueChanged<String>? onSubmitted;

  const AppTextField({
    super.key,
    this.label,
    this.textStyle,
    this.hint,
    this.initialValue,
    this.controller,
    this.onChanged,
    this.onTap,
    this.readOnly = false,
    this.obscureText = false,
    this.maxLines = 1,
    this.minLines,
    this.maxLength,
    this.keyboardType,
    this.inputFormatters,
    this.textInputAction,
    this.prefixIcon,
    this.suffixIcon,
    this.errorText,
    this.helperText,
    this.counterText,
    this.enabled = true,
    this.required = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.manualPasteContextMenu = false,
    this.autofocus = false,
    this.enableIMEPersonalizedLearning = true,
    this.focusNode,
    this.textCapitalization = TextCapitalization.sentences,
    this.contentPadding,
    this.borderRadius,
    this.onEditingComplete,
    this.onSubmitted,
  });

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  TextEditingController? _internalController;

  TextEditingController get _effectiveController =>
      widget.controller ?? _internalController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _internalController = TextEditingController(
        text: widget.initialValue ?? '',
      );
    }
  }

  @override
  void didUpdateWidget(AppTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == null &&
        oldWidget.controller == null &&
        widget.initialValue != oldWidget.initialValue) {
      _internalController!.text = widget.initialValue ?? '';
    }
    if (widget.controller != null && oldWidget.controller == null) {
      _internalController?.dispose();
      _internalController = null;
    } else if (widget.controller == null && oldWidget.controller != null) {
      _internalController = TextEditingController(
        text: widget.initialValue ?? '',
      );
    }
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _buildFieldContent(context);
  }

  Widget _buildFieldContent(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final suffixIcon = _buildSuffixIcon(colorScheme);

    final effectivePadding =
        widget.contentPadding ??
        const EdgeInsets.symmetric(horizontal: 16, vertical: 14);
    final effectiveBorderRadius = widget.borderRadius ?? AppRadii.control;
    final fieldFill = AppEntityTokens.subtleFillFor(context);
    final effectiveFieldBackground = fieldFill.a < 1
        ? Color.alphaBlend(fieldFill, colorScheme.surface)
        : fieldFill;
    final hintColor = _readableHintColor(
      colorScheme.onSurfaceVariant,
      effectiveFieldBackground,
      colorScheme.onSurface,
    );
    final contextMenuBuilder = widget.manualPasteContextMenu
        ? _buildManualPasteContextMenu
        : _buildDefaultContextMenu;
    final search = widget.textInputAction == TextInputAction.search;
    final radius = search ? 27.0 : effectiveBorderRadius;
    final standard =
        widget.inputFormatters == null &&
        !widget.readOnly &&
        !widget.obscureText &&
        widget.enableSuggestions &&
        widget.autocorrect &&
        widget.enableIMEPersonalizedLearning &&
        widget.maxLength == null &&
        widget.onTap == null &&
        !widget.manualPasteContextMenu &&
        widget.counterText == null &&
        widget.onEditingComplete == null;
    final style = (widget.textStyle ?? theme.textTheme.bodyLarge!).copyWith(
      color: colorScheme.onSurface,
    );
    final field = standard
        ? MiuixInputHost(
            editable: true,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _effectiveController,
              builder: (context, value, _) {
                final pad = effectivePadding.resolve(
                  Directionality.of(context),
                );
                final inset = !search && widget.suffixIcon == null
                    ? pad
                    : pad.copyWith(top: 3, bottom: 3);
                return MiuixTextField(
                  controller: _effectiveController,
                  focusNode: widget.focusNode,
                  label: value.text.isEmpty ? widget.hint ?? '' : '',
                  useLabelAsPlaceholder: true,
                  singleLine: widget.maxLines == 1,
                  maxLines: widget.maxLines,
                  minLines: widget.minLines,
                  enabled: widget.enabled,
                  autofocus: widget.autofocus,
                  textStyle: style,
                  insideMargin: inset,
                  cornerRadius: radius,
                  leadingIcon: widget.prefixIcon == null
                      ? null
                      : Padding(
                          padding: const EdgeInsets.only(left: 15, right: 10),
                          child: IconTheme.merge(
                            data: IconThemeData(size: 21, color: hintColor),
                            child: widget.prefixIcon!,
                          ),
                        ),
                  trailingIcon:
                      suffixIcon ??
                      (search ? const SizedBox(height: 48, width: 14) : null),
                  colors: MiuixTextFieldColors(
                    backgroundColor: effectiveFieldBackground,
                    labelColor: hintColor,
                    borderColor: widget.errorText != null
                        ? colorScheme.error
                        : colorScheme.primary,
                  ),
                  keyboardType: widget.keyboardType,
                  textInputAction: widget.textInputAction,
                  textCapitalization: widget.textCapitalization,
                  onChanged: widget.onChanged,
                  onSubmitted: widget.onSubmitted,
                );
              },
            ),
          )
        : HyperInputFrame(
            radius: radius,
            enabled: widget.enabled,
            error: widget.errorText != null,
            child: TextField(
              controller: _effectiveController,
              autofocus: widget.autofocus,
              enableIMEPersonalizedLearning:
                  widget.enableIMEPersonalizedLearning,
              onChanged: widget.onChanged,
              onTap: widget.onTap,
              readOnly: widget.readOnly,
              obscureText: widget.obscureText,
              maxLines: widget.maxLines,
              minLines: widget.minLines,
              maxLength: widget.maxLength,
              keyboardType: widget.keyboardType,
              inputFormatters: widget.inputFormatters,
              textInputAction: widget.textInputAction,
              enabled: widget.enabled,
              autocorrect: widget.autocorrect,
              enableSuggestions: widget.enableSuggestions,
              contextMenuBuilder: contextMenuBuilder,
              focusNode: widget.focusNode,
              textCapitalization: widget.textCapitalization,
              onEditingComplete: widget.onEditingComplete,
              onSubmitted: widget.onSubmitted,
              style: style,
              decoration: bareInput(
                hint: widget.hint,
                hintStyle: style.copyWith(color: hintColor),
                counterText: widget.counterText,
                leading: widget.prefixIcon,
                trailing: suffixIcon,
                padding: effectivePadding,
              ),
            ),
          );
    // A read-only, empty text field may drop out of the Android semantics
    // tree. Expose the picker as one action, including its current value.
    final picker =
        widget.readOnly && !widget.obscureText && widget.suffixIcon == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label != null) ...[
          ExcludeSemantics(
            excluding: picker,
            child: Semantics(
              container: true,
              child: _buildLabel(theme, colorScheme),
            ),
          ),
          const SizedBox(height: 7),
        ],
        if (picker)
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _effectiveController,
            child: field,
            builder: (context, value, child) => Semantics(
              container: true,
              excludeSemantics: true,
              enabled: widget.enabled && widget.onTap != null,
              button: true,
              label: [
                if (widget.label != null)
                  widget.label!
                else if (widget.hint != null)
                  widget.hint!,
                if (widget.required) '必填',
              ].join('，'),
              value: value.text.isEmpty && widget.label != null
                  ? widget.hint
                  : value.text,
              onTap: widget.enabled ? widget.onTap : null,
              child: child,
            ),
          )
        else
          field,
        if (widget.errorText != null || widget.helperText != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Semantics(
              liveRegion: widget.errorText != null,
              child: Text(
                widget.errorText ?? widget.helperText!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: widget.errorText != null
                      ? colorScheme.error
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget? _buildSuffixIcon(ColorScheme colorScheme) {
    final suffixIcon = widget.suffixIcon;
    if (suffixIcon == null) return null;

    return IconTheme.merge(
      data: IconThemeData(color: colorScheme.onSurfaceVariant),
      child: HyperFieldTools(child: suffixIcon),
    );
  }

  Widget _buildDefaultContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    if (SystemContextMenu.isSupportedByField(editableTextState)) {
      return SystemContextMenu.editableText(
        editableTextState: editableTextState,
      );
    }
    return AdaptiveTextSelectionToolbar.editableText(
      editableTextState: editableTextState,
    );
  }

  Widget _buildManualPasteContextMenu(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    final buttonItems = editableTextState.contextMenuButtonItems
        .where((item) => item.type != ContextMenuButtonType.paste)
        .toList();

    buttonItems.insert(
      0,
      ContextMenuButtonItem(
        label: '粘贴',
        type: ContextMenuButtonType.paste,
        onPressed: () {
          editableTextState.hideToolbar();
          unawaited(editableTextState.pasteText(SelectionChangedCause.toolbar));
        },
      ),
    );

    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: buttonItems,
    );
  }

  Widget _buildLabel(ThemeData theme, ColorScheme colorScheme) {
    final labelStyle = theme.textTheme.bodyMedium?.copyWith(
      color: colorScheme.onSurfaceVariant,
      fontWeight: FontWeight.w500,
    );

    if (!widget.required) {
      return Text(widget.label!, style: labelStyle);
    }

    return RichText(
      textScaler: MediaQuery.textScalerOf(context),
      text: TextSpan(
        children: [
          TextSpan(text: widget.label!, style: labelStyle),
          TextSpan(
            text: ' *',
            style: labelStyle?.copyWith(color: colorScheme.error),
          ),
        ],
      ),
    );
  }
}

/// App Amount Field - specialized text field for monetary amounts
class AppAmountField extends StatefulWidget {
  final String? label;
  final String? hint;
  final double? initialValue;
  final TextEditingController? controller;
  final ValueChanged<double>? onChanged;
  final String? errorText;
  final String? helperText;
  final bool emphasized;
  final bool enabled;
  final bool required;
  final FocusNode? focusNode;

  const AppAmountField({
    super.key,
    this.label,
    this.hint,
    this.initialValue,
    this.controller,
    this.onChanged,
    this.errorText,
    this.helperText,
    this.emphasized = false,
    this.enabled = true,
    this.required = false,
    this.focusNode,
  });

  @override
  State<AppAmountField> createState() => _AppAmountFieldState();
}

class _AppAmountFieldState extends State<AppAmountField> {
  TextEditingController? _internalController;

  TextEditingController get _effectiveController =>
      widget.controller ?? _internalController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _internalController = TextEditingController(
        text: widget.initialValue?.toStringAsFixed(2) ?? '',
      );
    }
  }

  @override
  void didUpdateWidget(AppAmountField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == null &&
        oldWidget.controller == null &&
        widget.initialValue != oldWidget.initialValue) {
      _internalController!.text = widget.initialValue?.toStringAsFixed(2) ?? '';
    }
    if (widget.controller != null && oldWidget.controller == null) {
      _internalController?.dispose();
      _internalController = null;
    } else if (widget.controller == null && oldWidget.controller != null) {
      _internalController = TextEditingController(
        text: widget.initialValue?.toStringAsFixed(2) ?? '',
      );
    }
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }

  // Only normalize a complete amount. Never turn a partial paste into a
  // different, valid price (for example, "1,234.50" into "1").
  static final _currency = RegExp(
    r'^[¥￥]?\s*((?:\d{1,3}(?:[,，]\d{3})+|\d+)(?:\.\d*)?|\.\d+)\s*元?$',
  );
  static final _plain = RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)$');

  static TextEditingValue _normalizeAmount(
    TextEditingValue previous,
    TextEditingValue next,
  ) {
    if (!next.composing.isCollapsed || _plain.hasMatch(next.text)) return next;
    final digits = _currency.firstMatch(next.text.trim())?.group(1);
    if (digits == null) return next;
    final text = digits.replaceAll(',', '').replaceAll('，', '');
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  String? _validateAmount(String? _) {
    if (!widget.enabled) return null;
    final text = _effectiveController.text.trim();
    if (text.isEmpty) return widget.required ? '请输入金额' : null;
    if (!_plain.hasMatch(text)) return '请输入有效金额';
    final parts = text.split('.');
    if (parts.length == 2 && parts.last.length > 2) return '金额最多保留两位小数';
    final amount = double.tryParse(text);
    if (amount == null || !amount.isFinite) return '请输入有效金额';
    if (amount <= 0) return '金额须大于 0';
    final units = parts.first.replaceFirst(RegExp(r'^0+'), '');
    final fraction = parts.length == 2 ? parts.last : '';
    if (amount.toStringAsFixed(2) !=
        "${units.isEmpty ? '0' : units}.${fraction.padRight(2, '0')}") {
      return '金额过大，无法精确保存';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return FormField<String>(
      validator: _validateAmount,
      builder: (field) => AppTextField(
        label: widget.label,
        hint: widget.hint ?? '0.00',
        textStyle: widget.emphasized
            ? AppTypography.amount(context, fontSize: 30)
            : null,
        contentPadding: widget.emphasized
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
            : null,
        controller: _effectiveController,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 16, right: 8),
          child: Align(
            widthFactor: 1.0,
            child: Text(
              '¥',
              style: TextStyle(fontSize: widget.emphasized ? 24 : 18),
            ),
          ),
        ),
        errorText:
            widget.errorText ?? (field.hasError ? _validateAmount(null) : null),
        helperText: widget.helperText,
        enabled: widget.enabled,
        required: widget.required,
        focusNode: widget.focusNode,
        inputFormatters: [TextInputFormatter.withFunction(_normalizeAmount)],
        onChanged: (value) {
          if (field.hasError) field.validate();
          final amount = double.tryParse(value);
          if (amount != null &&
              amount.isFinite &&
              _validateAmount(value) == null) {
            widget.onChanged?.call(amount);
          }
        },
      ),
    );
  }
}

/// App Date Field - specialized text field for date selection
class AppDateField extends StatefulWidget {
  final String? label;
  final String? hint;
  final DateTime? initialValue;
  final TextEditingController? controller;
  final ValueChanged<DateTime>? onChanged;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final String? errorText;
  final String? helperText;
  final bool enabled;
  final bool required;
  final FocusNode? focusNode;

  const AppDateField({
    super.key,
    this.label,
    this.hint,
    this.initialValue,
    this.controller,
    this.onChanged,
    this.firstDate,
    this.lastDate,
    this.errorText,
    this.helperText,
    this.enabled = true,
    this.required = false,
    this.focusNode,
  });

  @override
  State<AppDateField> createState() => _AppDateFieldState();
}

class _AppDateFieldState extends State<AppDateField> {
  TextEditingController? _internalController;
  DateTime? _selectedDate;

  TextEditingController get _effectiveController =>
      widget.controller ?? _internalController!;

  @override
  void initState() {
    super.initState();
    _selectedDate = widget.initialValue;
    if (widget.controller == null) {
      _internalController = TextEditingController(
        text: widget.initialValue != null
            ? DateFormatter.formatDisplayWithWeekday(widget.initialValue!)
            : '',
      );
    }
  }

  @override
  void didUpdateWidget(AppDateField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == null &&
        widget.initialValue != oldWidget.initialValue) {
      _selectedDate = widget.initialValue;
      _internalController!.text = widget.initialValue != null
          ? DateFormatter.formatDisplayWithWeekday(widget.initialValue!)
          : '';
    }
    if (widget.controller != null && oldWidget.controller == null) {
      _internalController?.dispose();
      _internalController = null;
    } else if (widget.controller == null && oldWidget.controller != null) {
      _selectedDate = widget.initialValue;
      _internalController = TextEditingController(
        text: widget.initialValue != null
            ? DateFormatter.formatDisplayWithWeekday(widget.initialValue!)
            : '',
      );
    }
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showHyperDatePicker(
      context: context,
      initialDate: _selectedDate ?? now,
      firstDate: widget.firstDate ?? DateTime(now.year - 10),
      lastDate: widget.lastDate ?? DateTime(now.year + 10),
    );
    if (picked != null && mounted) {
      _selectedDate = picked;
      _effectiveController.text = DateFormatter.formatDisplayWithWeekday(
        picked,
      );
      widget.onChanged?.call(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormField<DateTime>(
      validator: (_) =>
          widget.required && widget.enabled && _effectiveController.text.isEmpty
          ? '请选择${widget.label ?? '日期'}'
          : null,
      builder: (field) => AppTextField(
        label: widget.label,
        hint: widget.hint ?? '选择日期',
        controller: _effectiveController,
        readOnly: true,
        onTap: widget.enabled ? _pickDate : null,
        prefixIcon: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: HyperIcon(
            Icons.calendar_today_outlined,
            size: 21,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        errorText:
            widget.errorText ??
            (_effectiveController.text.isEmpty ? field.errorText : null),
        helperText: widget.helperText,
        enabled: widget.enabled,
        required: widget.required,
        focusNode: widget.focusNode,
      ),
    );
  }
}

/// App Select Field - specialized text field for selecting from options
class AppSelectField<T> extends StatelessWidget {
  final String? label;
  final String? hint;
  final T? value;
  final List<T> options;
  final String Function(T) displayValue;
  final ValueChanged<T?>? onChanged;
  final String? errorText;
  final String? helperText;
  final bool enabled;
  final bool isExpanded;
  final bool required;
  final FocusNode? focusNode;
  final Widget Function(T)? leadingBuilder;

  const AppSelectField({
    super.key,
    this.label,
    this.hint,
    this.value,
    required this.options,
    required this.displayValue,
    this.onChanged,
    this.errorText,
    this.helperText,
    this.enabled = true,
    this.isExpanded = false,
    this.required = false,
    this.focusNode,
    this.leadingBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final index = options.indexWhere((item) => item == value);
    final labels = options.map(displayValue).toList(growable: false);
    final canChoose = enabled && onChanged != null && options.isNotEmpty;
    final selection = index < 0 ? hint ?? '请选择' : labels[index];
    final caption = label == null
        ? ''
        : required
        ? '$label *'
        : label!;
    final start = index >= 0 ? leadingBuilder?.call(options[index]) : null;
    final radius = AppRadii.control;
    final scaler = MediaQuery.textScalerOf(context);
    // The floating menu paints outside its anchor on Android. A semantics
    // activation goes to the modal list so every option can receive focus.
    void openList() => _pick(context, index, labels);
    final field = Semantics(
      container: true,
      excludeSemantics: true,
      button: true,
      enabled: canChoose,
      label: label == null
          ? selection
          : required
          ? '$label，必填'
          : label,
      value: label == null ? null : selection,
      onTap: canChoose ? openList : null,
      child: MiuixSurface(
        cornerRadius: radius,
        color: AppEntityTokens.subtleFillFor(context),
        border: errorText == null ? null : Border.all(color: scheme.error),
        child: ClipPath(
          clipper: ShapeBorderClipper(
            shape: MiuixSquircleBorder(cornerRadius: radius),
          ),
          child: LayoutBuilder(
            builder: (context, bounds) {
              // Miuix reserves 60% of a preference row for trailing widgets.
              // Put the active value in the main text slot. A popup is single-line,
              // so use the scrolling sheet whenever a complete label cannot fit.
              final room =
                  math.min(288.0, MediaQuery.sizeOf(context).width - 24) - 66;
              final measure = TextPainter(
                textDirection: Directionality.of(context),
                textScaler: scaler,
                maxLines: 1,
              );
              final wide =
                  labels.length > 8 ||
                  labels.any((label) {
                    measure.text = TextSpan(
                      text: label,
                      style: theme.textTheme.bodyLarge,
                    );
                    measure.layout();
                    return measure.width > room;
                  });
              measure.dispose();
              if (!wide && !MediaQuery.accessibleNavigationOf(context)) {
                return MiuixInputHost(
                  child: MiuixGlassDropdownPreference(
                    title: selection,
                    titleColor: MiuixBasicComponentColors(
                      color: index < 0
                          ? scheme.onSurfaceVariant
                          : scheme.onSurface,
                      disabledColor: scheme.onSurfaceVariant,
                    ),
                    showValue: false,
                    items: labels,
                    selectedIndex: index,
                    enabled: canChoose,
                    startAction: start,
                    insideMargin: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    onExpandedChange: (open) {
                      if (open) FocusManager.instance.primaryFocus?.unfocus();
                    },
                    onSelectedIndexChange: (i) => onChanged?.call(options[i]),
                  ),
                );
              }
              return HyperPreference(
                leading: start,
                title: Text(selection),
                trailing: const HyperIcon(Icons.expand_more_rounded),
                onTap: canChoose ? openList : null,
              );
            },
          ),
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (caption.isNotEmpty)
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 7, left: 2),
              child: Text(
                caption,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        if (focusNode == null)
          field
        else
          Focus(focusNode: focusNode, child: field),
        if (errorText != null || helperText != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: Text(
              errorText ?? helperText!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: errorText != null
                    ? scheme.error
                    : scheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _pick(
    BuildContext context,
    int selected,
    List<String> labels,
  ) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final result = await showGlassContentBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (label != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  label!,
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
              ),
            for (var i = 0; i < options.length; i++)
              Semantics(
                container: true,
                excludeSemantics: true,
                button: true,
                label: labels[i],
                selected: selected == i,
                onTap: () => Navigator.pop(sheet, i),
                child: HyperPreference(
                  title: Text(labels[i]),
                  leading: leadingBuilder?.call(options[i]),
                  trailing: i == selected
                      ? const HyperIcon(Icons.check_rounded)
                      : null,
                  selected: selected == i,
                  onTap: () => Navigator.pop(sheet, i),
                ),
              ),
          ],
        ),
      ),
    );
    if (context.mounted && result != null) onChanged?.call(options[result]);
  }
}

Color _readableHintColor(Color requested, Color background, Color fallback) {
  return _textContrast(requested, background) >= 4.5 ? requested : fallback;
}

double _textContrast(Color foreground, Color background) {
  final foregroundLuminance = foreground.computeLuminance();
  final backgroundLuminance = background.computeLuminance();
  final lighter = foregroundLuminance > backgroundLuminance
      ? foregroundLuminance
      : backgroundLuminance;
  final darker = foregroundLuminance > backgroundLuminance
      ? backgroundLuminance
      : foregroundLuminance;
  return (lighter + 0.05) / (darker + 0.05);
}
