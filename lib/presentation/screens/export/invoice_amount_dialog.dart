import 'package:material_ui/material_ui.dart';

import '../../hyper/hyper_action.dart';
import '../../widgets/common/app_text_field.dart';
import '../../widgets/common/glass_alert_dialog.dart';

class InvoiceAmountDialog extends StatefulWidget {
  const InvoiceAmountDialog({super.key, required this.available});
  final int available;

  @override
  State<InvoiceAmountDialog> createState() => _InvoiceAmountDialogState();
}

class _InvoiceAmountDialogState extends State<InvoiceAmountDialog> {
  String _draft = '';
  String? _error;

  void _select() {
    final count = int.tryParse(_draft.trim(), radix: 10);
    if (count == null || count < 1 || count > widget.available) {
      FocusScope.of(context).unfocus();
      setState(() => _error = '请输入 1 至 ${widget.available} 的整数');
      return;
    }
    Navigator.pop(context, count);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final freeHeight = media.size.height - media.viewInsets.vertical;
    final compact = freeHeight < 440;
    final inline = freeHeight < 180 && media.size.width >= 400;
    final range = '1–${widget.available}';
    final cancel = HyperAction(
      tone: HyperTone.text,
      onPressed: () => Navigator.pop(context),
      child: const Text('取消'),
    );
    final confirm = HyperAction(onPressed: _select, child: const Text('确定'));
    return GlassAlertDialog(
      title: inline
          ? null
          : const FittedBox(fit: BoxFit.scaleDown, child: Text('选择金额最高的发票')),
      contentPadding: inline
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
          : null,
      content: Row(
        children: [
          if (inline) ...[
            Expanded(
              child: SizedBox(
                height: 48,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('金额最高的'),
                      Text(
                        '$range 张',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: _error == null
                              ? Theme.of(context).colorScheme.onSurfaceVariant
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            key: const ValueKey('invoice-count-input'),
            child: AppTextField(
              autofocus: true,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              label: compact ? null : '张数（$range）',
              hint: compact && !inline ? '$range 张' : null,
              contentPadding: compact
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 4)
                  : null,
              errorText: inline ? null : _error,
              onChanged: (text) {
                _draft = text;
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _select(),
            ),
          ),
          if (inline) ...[const SizedBox(width: 8), cancel, confirm],
        ],
      ),
      actions: inline ? null : [cancel, confirm],
    );
  }
}
