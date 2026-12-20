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
      setState(() => _error = '请输入 1 至 ${widget.available} 的整数');
      return;
    }
    Navigator.pop(context, count);
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 440;
    final range = '张数（1–${widget.available}）';
    return GlassAlertDialog(
      title: const Text('选择金额最高的发票'),
      content: AppTextField(
        autofocus: true,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        label: compact ? null : range,
        hint: compact ? range : null,
        errorText: _error,
        onChanged: (text) {
          _draft = text;
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _select(),
      ),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        HyperAction(onPressed: _select, child: const Text('确定')),
      ],
    );
  }
}
