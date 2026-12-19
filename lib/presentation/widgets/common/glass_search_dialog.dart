import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';

Future<String?> showGlassSearchDialog({
  required BuildContext context,
  required String title,
  required String hint,
  String initialValue = '',
}) {
  final isDark = AppPalette.isDark(context);

  return showDialog<String>(
    context: context,
    barrierColor: Theme.of(
      context,
    ).colorScheme.scrim.withValues(alpha: isDark ? 0.48 : 0.32),
    builder: (dialogContext) =>
        GlassSearchDialog(title: title, hint: hint, initialValue: initialValue),
  );
}

class GlassSearchDialog extends StatefulWidget {
  const GlassSearchDialog({
    super.key,
    required this.title,
    required this.hint,
    this.initialValue = '',
  });

  final String title;
  final String hint;
  final String initialValue;

  @override
  State<GlassSearchDialog> createState() => _GlassSearchDialogState();
}

class _GlassSearchDialogState extends State<GlassSearchDialog> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final room =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    final compact = media.viewInsets.bottom > 0 && room < 220;
    void cancel() => Navigator.of(context).pop();
    return GlassAlertDialog(
      title: compact ? null : Text(widget.title),
      scrollable: true,
      insetPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 2)
          : null,
      contentPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
          : null,
      content: Row(
        children: [
          if (compact)
            HyperIconAction(
              tooltip: '取消',
              icon: const HyperIcon(Icons.close),
              onPressed: cancel,
            ),
          Expanded(
            key: const ValueKey('query'),
            child: Semantics(
              label: compact ? widget.title : null,
              child: AppTextField(
                controller: _controller,
                focusNode: _focusNode,
                hint: widget.hint,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _submit(),
                onChanged: (_) => setState(() {}),
                suffixIcon: _controller.text.isEmpty
                    ? null
                    : HyperIconAction(
                        tooltip: '清空搜索',
                        icon: const HyperIcon(Icons.cancel),
                        onPressed: () {
                          setState(_controller.clear);
                          _focusNode.requestFocus();
                        },
                      ),
              ),
            ),
          ),
          if (compact) ...[
            const SizedBox(width: 6),
            HyperIconAction(
              tooltip: '搜索',
              icon: const HyperIcon(Icons.search),
              tone: HyperToolTone.filled,
              onPressed: _submit,
            ),
          ],
        ],
      ),
      actions: compact
          ? null
          : [
              AppButton(
                text: '取消',
                type: AppButtonType.text,
                onPressed: cancel,
                isDense: true,
              ),
              AppButton(text: '搜索', onPressed: _submit, isDense: true),
            ],
    );
  }
}
