import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_input.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';

/// Shared by quick PDFs and reimbursement bundles. A dismissed editor returns
/// null. Only an explicit clear or an accepted empty value removes a remark.
class ExportRemarkField extends StatelessWidget {
  const ExportRemarkField({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.compact = false,
  });

  final String title;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool compact;

  Future<void> _edit(BuildContext context) async {
    // 旋转或软键盘可能使同一页的备注入口在顶栏和正文间移动。
    // 结果属于发起编辑的页面，不依赖某一个入口是否仍挂载。
    final page = ModalRoute.of(context);
    var draft = value ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) => GlassAlertDialog(
        scrollable: true,
        title: Text(title),
        content: HyperInputFrame(
          child: TextFormField(
            initialValue: draft,
            onChanged: (text) => draft = text,
            decoration: bareInput(hint: '请输入备注内容'),
            maxLength: 50,
            autofocus: true,
          ),
        ),
        actions: [
          if (value != null)
            HyperAction(
              tone: HyperTone.text,
              onPressed: () => Navigator.pop(dialog, ''),
              foregroundColor: Theme.of(dialog).colorScheme.error,
              child: const Text('清除'),
            ),
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          HyperAction(
            onPressed: () => Navigator.pop(dialog, draft.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (result != null && (page?.isActive ?? context.mounted)) {
      onChanged(result.isEmpty ? null : result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = value == null ? '添加$title' : title;
    void edit() => _edit(context);
    return Semantics(
      button: true,
      checked: value != null,
      label: label,
      value: value,
      onTap: edit,
      excludeSemantics: true,
      child: HyperPress(
        onTap: edit,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 48 : 58),
          child: Padding(
            padding: compact
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
            child: Row(
              mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
              children: [
                if (compact) ...[
                  HyperIcon(
                    Icons.edit_note_rounded,
                    color: theme.colorScheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  fit: compact ? FlexFit.loose : FlexFit.tight,
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          compact ? (value == null ? '添加备注' : '编辑备注') : label,
                          style: compact
                              ? theme.textTheme.bodyMedium
                              : theme.textTheme.bodyLarge,
                        ),
                      ),
                      if (value != null && !compact)
                        Text(
                          value!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                    ],
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 12),
                  HyperIcon(
                    Icons.edit_note_rounded,
                    color: value == null
                        ? theme.colorScheme.onSurfaceVariant
                        : theme.colorScheme.primary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
