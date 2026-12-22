import 'dart:convert';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../application/assistant/harness_tools.dart';
import '../../../application/assistant/journal.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_icon.dart';
import '../../utils/copy_text.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import '../../widgets/common/merchant_name.dart';
import 'assistant_attachments.dart';
import 'assistant_markdown.dart';

class ChatDivider extends StatelessWidget {
  const ChatDivider(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Expanded(child: Divider()),
          Flexible(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }
}

class ChatMessage extends StatelessWidget {
  const ChatMessage({
    super.key,
    required this.entry,
    this.onRollback,
    required this.onFile,
    this.onRetry,
  });
  final ChatEntry entry;
  final VoidCallback? onRollback, onRetry;
  final ValueChanged<ChatData> onFile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final time = TimeOfDay.fromDateTime(entry.time).format(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    if (entry.boundary) return ChatDivider(entry.body);
    if (entry.isTool) return _ToolMessage(entry: entry, onRollback: onRollback);
    if (entry.kind == 'error') {
      return Row(
        children: [
          Expanded(child: Text(entry.body, style: small)),
          if (onRetry != null)
            HyperAction(
              tone: HyperTone.text,
              onPressed: onRetry,
              child: const Text('继续'),
            ),
        ],
      );
    }
    if (entry.kind == 'user') {
      final files = (entry.data['files'] as List? ?? const []).cast<ChatData>();
      return Align(
        alignment: Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: .86,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (files.isNotEmpty)
                AppCard(
                  margin: const EdgeInsets.only(top: 5),
                  onTap: () {
                    if (files.length == 1) {
                      onFile(files.single);
                      return;
                    }
                    showAttachmentList(context, [
                      for (final file in files)
                        (
                          name: file['name'] as String,
                          pdf: file['pdf'] == true,
                          path: null,
                          open: () => onFile(file),
                          remove: null,
                        ),
                    ]);
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HyperIcon(
                        files.length > 1
                            ? Icons.attach_file_rounded
                            : files.single['pdf'] == true
                            ? Icons.picture_as_pdf_outlined
                            : Icons.photo_outlined,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          files.length > 1
                              ? '附件 · ${files.length} 份'
                              : files.single['name'],
                        ),
                      ),
                      if (files.length > 1)
                        const HyperIcon(Icons.chevron_right_rounded, size: 18),
                    ],
                  ),
                ),
              if (entry.body.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: SelectableText(
                    entry.body,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: colors.onPrimary,
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Text(time, style: small),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const AssistantSymbol(size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${entry.data['model'] ?? '助手'} · $time',
                style: small,
              ),
            ),
            HyperIconAction(
              tooltip: '复制回复',
              icon: const HyperIcon(Icons.copy_outlined, size: 17),
              foregroundColor: colors.onSurfaceVariant,
              onPressed: () => copyText(context, entry.body, '回复'),
            ),
          ],
        ),
        AssistantMarkdown(entry.body),
      ],
    );
  }
}

class _ToolMessage extends StatelessWidget {
  const _ToolMessage({required this.entry, this.onRollback});
  final ChatEntry entry;
  final VoidCallback? onRollback;

  @override
  Widget build(BuildContext context) {
    final result = entry.data['result'] as ChatData? ?? const {};
    if (entry.hasLedgerChange) {
      return _LedgerChangeCard(
        title: entry.body,
        result: result,
        onRollback: onRollback,
      );
    }

    final tool = entry.data['tool'];
    if (tool == 'show_widget' && result['displayed'] == true) {
      final encoded = entry.data['args']?['widget'];
      if (encoded is String) {
        final node = jsonDecode(encoded);
        if (validChatWidget(node)) {
          return AppCard(
            margin: EdgeInsets.zero,
            semanticContainer: false,
            child: _WidgetNode(node),
          );
        }
      }
    }

    final theme = Theme.of(context);
    final failed = result.containsKey('error');
    final color = failed
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    final shops = result['shops'];
    final label = tool == 'seller_history' && shops is List
        ? '查询历史关联 · ${shops.length} 家店'
        : entry.body;
    return Row(
      children: [
        HyperIcon(
          failed
              ? Icons.error_outline_rounded
              : tool == 'read_attachment'
              ? Icons.description_outlined
              : Icons.search_rounded,
          size: 16,
          color: color,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _LedgerChangeCard extends StatelessWidget {
  const _LedgerChangeCard({
    required this.title,
    required this.result,
    required this.onRollback,
  });

  final String title;
  final ChatData result;
  final VoidCallback? onRollback;

  static const _field = {
    'amount': '实付',
    'total_amount': '价税合计',
    'invoice_date': '开票日期',
    'order_date': '订单日期',
    'shop_name': '商家',
    'seller_name': '销售方',
    'meal_time': '餐次',
    'order_number': '订单号',
    'invoice_number': '发票号码',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final changes = result['changes'] as Map?;
    final links = result['order_ids'] as List?;
    void open(String kind, int id) {
      context.push('/${kind == 'invoice' ? 'invoices' : 'orders'}/$id');
    }

    return AppCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(15, 10, 12, 5),
      semanticContainer: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                HyperIcon(
                  Icons.check_circle_outline_rounded,
                  size: 21,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: MerchantName(title, style: theme.textTheme.titleSmall),
                ),
              ],
            ),
          ),
          if (links != null)
            Wrap(
              children: [
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => open('invoice', result['invoice_id']),
                  child: Text('发票 #${result['invoice_id']}'),
                ),
                for (final id in links)
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: () => open('order', id),
                    child: Text('订单 #$id'),
                  ),
              ],
            ),
          if (changes != null)
            for (final v in changes.entries)
              Text(
                '${_field[v.key] ?? v.key}　${v.value[0] ?? '空'} → ${v.value[1]}',
              ),
          Wrap(
            alignment: result['id'] == null
                ? WrapAlignment.end
                : WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (result['id'] != null)
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => open(result['kind'], result['id']),
                  child: const Text('查看单据'),
                ),
              HyperAction(
                tone: HyperTone.text,
                onPressed: onRollback,
                icon: const HyperIcon(Icons.undo_rounded, size: 16),
                child: const Text('回滚到此处'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// Only the declarative component tree is rendered. Detail links are built
// separately from actual ledger results, never from model-provided routes.
class _WidgetNode extends StatelessWidget {
  const _WidgetNode(this.node);
  final ChatData node;
  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final children = node['children'] is List
        ? (node['children'] as List).cast<ChatData>()
        : const <ChatData>[];
    return switch (node['type']) {
      'Title' => MerchantName(node['value'], style: type.titleLarge),
      'Caption' => Text(node['value'], style: type.bodySmall),
      'Text' => Text(node['value'], style: type.bodyLarge),
      'Divider' => const Divider(),
      'Row' || 'ListViewItem' => LayoutBuilder(
        builder: (context, box) {
          final em = MediaQuery.textScalerOf(context).scale(16);
          final stack = box.maxWidth / children.length < em * 3.5;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: stack
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final child in children) _WidgetNode(child),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final child in children)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: _WidgetNode(child),
                          ),
                        ),
                    ],
                  ),
          );
        },
      ),
      _ => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0 && node['type'] == 'ListView') const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: _WidgetNode(child),
            ),
          ],
        ],
      ),
    };
  }
}
