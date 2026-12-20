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

class _ToolMessage extends StatefulWidget {
  const _ToolMessage({required this.entry, this.onRollback});
  final ChatEntry entry;
  final VoidCallback? onRollback;
  @override
  State<_ToolMessage> createState() => _ToolMessageState();
}

class _ToolMessageState extends State<_ToolMessage> {
  bool expanded = false;
  String money(num cents) => '¥${(cents / 100).toStringAsFixed(2)}';
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final e = widget.entry;
    final result = e.data['result'] as ChatData? ?? const {};
    final args = e.data['args'] as ChatData? ?? const {};
    final rows = (result['records'] as List? ?? const []).cast<ChatData>();
    final shops = (result['shops'] as List? ?? const []).cast<ChatData>();
    final failed = result.containsKey('error');
    final icon = failed
        ? Icons.error_outline_rounded
        : e.hasLedgerChange
        ? Icons.check_circle_outline_rounded
        : Icons.manage_search_rounded;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final custom = result['displayed'] == true
        ? jsonDecode(args['widget'])
        : null;
    final changes = result['changes'] as Map?;
    final links = result['order_ids'] as List?;
    final hasMore = rows.length > 3 || shops.length > 3;
    void toggle() => setState(() => expanded = !expanded);
    return AppCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(15, 10, 12, 5),
      semanticContainer: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  HyperIcon(
                    icon,
                    size: 21,
                    color: failed ? colors.error : colors.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: MerchantName(
                      e.body,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  HyperIcon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (validChatWidget(custom)) _WidgetNode(custom),
          if (result['total_cents'] case final num total)
            Text('合计 ${money(total)}', style: theme.textTheme.titleMedium),
          for (final row in rows.take(expanded ? rows.length : 3))
            _line(
              row['name'] ?? '',
              money(row['amount_cents'] ?? 0),
              '${row['date'] ?? ''} · #${row['id']}',
              () => _open(result['kind'], row['id']),
            ),
          for (final shop in shops.take(expanded ? shops.length : 3))
            _line(
              shop['shop_name'] ?? '未知店铺',
              '${shop['invoice_count']} 张',
              '${shop['order_count']} 笔 · ${money(shop['paid_cents'] ?? 0)}',
              null,
            ),
          if (links != null)
            Wrap(
              children: [
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => _open('invoice', result['invoice_id']),
                  child: Text('发票 #${result['invoice_id']}'),
                ),
                for (final id in links)
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: () => _open('order', id),
                    child: Text('订单 #$id'),
                  ),
              ],
            ),
          if (changes != null)
            for (final v in changes.entries)
              Text(
                '${_field[v.key] ?? v.key}　${v.value[0] ?? '空'} → ${v.value[1]}',
              ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SelectableText(
                '${e.data['tool']}\n${const JsonEncoder.withIndent('  ').convert({'参数': args, '结果': result})}',
                style: small,
              ),
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (result['id'] != null)
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => _open(result['kind'], result['id']),
                  child: const Text('查看单据'),
                )
              else
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: toggle,
                  child: Text(
                    expanded
                        ? '收起'
                        : hasMore
                        ? '展开全部'
                        : '详情',
                    style: small,
                  ),
                ),
              if (e.hasLedgerChange)
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: widget.onRollback,
                  icon: const HyperIcon(Icons.undo_rounded, size: 16),
                  child: const Text('回滚到此处'),
                ),
            ],
          ),
        ],
      ),
    );
  }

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
  void _open(String kind, int id) {
    context.push('/${kind == 'invoice' ? 'invoices' : 'orders'}/$id');
  }

  Widget _line(String name, String value, String detail, VoidCallback? tap) =>
      InkWell(
        onTap: tap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MerchantName(name),
                    Text(detail, style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Text(
                  value,
                  textAlign: TextAlign.right,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (tap != null)
                const HyperIcon(Icons.chevron_right_rounded, size: 17),
            ],
          ),
        ),
      );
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
