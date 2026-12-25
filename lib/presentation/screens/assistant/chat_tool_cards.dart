import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../application/assistant/journal.dart';
import '../../../core/utils/date_formatter.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_icon.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/glass_bottom_sheet.dart';
import '../../widgets/common/merchant_name.dart';
import '../../widgets/ledger_mark.dart';

String chatAmount(num cents) => '¥${(cents / 100).toStringAsFixed(2)}';

/// For an older or newer tool with no renderer here, prefer its user-facing
/// Chinese receipt. Don't guess a record type or stringify arbitrary data.
String chatActionSummary(ChatEntry entry) {
  final title = entry.body.trim();
  final result = entry.data['result'];
  final failed = result is Map && result['error'] != null;
  final readable =
      title.length <= 120 &&
      RegExp(r'[\u3400-\u9fff]').hasMatch(title) &&
      !RegExp(
        r'[{}\[\]\n\r]|[a-z]+_[a-z]+|Exception|StackTrace',
      ).hasMatch(title);
  if (entry.hasLedgerChange) return readable ? title : '已更新账本';
  if (failed) return readable ? '$title · 未完成' : '操作未完成';
  if (readable) return title;
  if (result case {'count': int count} when count >= 0) {
    return count == 0 ? '没有匹配的结果' : '找到 $count 条结果';
  }
  return '操作已结束';
}

String chatDate(String date) {
  final day = DateTime.tryParse(date);
  return day == null ? date : '${day.year}年${day.month}月${day.day}日';
}

String chatMeal(String name) {
  final meal = DateFormatter.mealTimeFromString(name);
  return meal == null ? '未记录餐次' : DateFormatter.mealTimeToDisplayName(meal);
}

/// Close the sheet before opening a record in the app's own navigator.
Future<void> showChatCards(
  BuildContext context, {
  required String title,
  required int count,
  required Widget Function(int, ValueChanged<String>) itemBuilder,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final route = await showGlassContentBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheet).height * .72,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const SizedBox(width: 8),
              Expanded(
                child: Text(title, style: Theme.of(sheet).textTheme.titleLarge),
              ),
              HyperIconAction(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(sheet),
                icon: const HyperIcon(Icons.close_rounded),
              ),
            ],
          ),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: count,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, i) =>
                  itemBuilder(i, (route) => Navigator.pop(sheet, route)),
            ),
          ),
        ],
      ),
    ),
  );
  if (route != null && context.mounted) context.push(route);
}

class ChatToolCard extends StatelessWidget {
  const ChatToolCard({
    super.key,
    required this.icon,
    required this.label,
    this.amount,
    this.name,
    this.metadata = const [],
    this.details = const [],
    this.onTap,
  });

  final Widget icon;
  final String label;
  final String? amount, name;
  final List<String> metadata, details;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return AppCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  icon,
                  const SizedBox(width: 6),
                  Flexible(child: Text(label, style: muted)),
                ],
              ),
              if (amount != null)
                Text(amount!, style: theme.textTheme.titleMedium),
            ],
          ),
          if (name != null && name!.isNotEmpty)
            MerchantName(
              name!,
              style: theme.textTheme.bodyLarge?.copyWith(
                height: 1.35,
                letterSpacing: 0,
                fontWeight: FontWeight.w500,
              ),
              maxLines: 2,
            ),
          if (metadata.isNotEmpty)
            Wrap(
              spacing: 12,
              runSpacing: 3,
              children: [for (final item in metadata) Text(item, style: muted)],
            ),
          for (final detail in details) Text(detail, style: muted),
        ],
      ),
    );
  }
}

/// Uses the values captured by the tool. A tap opens the current ledger record.
class ChatReceiptCard extends StatelessWidget {
  const ChatReceiptCard({
    super.key,
    required this.record,
    required this.invoice,
    this.action = '',
    this.open,
  });

  final ChatData record;
  final bool invoice;
  final String action;
  final ValueChanged<String>? open;

  static const _fields = {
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

  String _value(String key, Object? value) => switch ((key, value)) {
    ('amount' || 'total_amount', num n) => '¥${n.toStringAsFixed(2)}',
    ('meal_time', String s) => chatMeal(s),
    ('invoice_date' || 'order_date', String s) => chatDate(s),
    (_, String s) when s.isNotEmpty => s,
    _ => '未填写',
  };

  @override
  Widget build(BuildContext context) {
    final id = record['id'];
    final type = invoice ? '发票' : '订单';
    final links = record['related_ids'] as List?;
    final changes = record['changes'] as Map? ?? const {};
    final breakdown = [
      if (record['delivery_cents'] case num fee when fee > 0)
        '配送费 ${chatAmount(fee)}',
      if (record['billable_cents'] case num amount
          when amount != record['amount_cents'])
        '可开票 ${chatAmount(amount)}',
    ];
    final when = [
      if (record['date'] case String date) chatDate(date),
      if (record['meal'] case String meal) chatMeal(meal),
    ];
    final meta = [
      if (when.isNotEmpty) when.join(' · '),
      if (record['original'] case String original)
        original == 'pdf' ? 'PDF 原件' : '图片原件',
      if (links != null)
        links.isEmpty
            ? '未关联'
            : invoice
            ? '已关联 ${links.length} 笔订单'
            : '已关联发票',
    ];
    return ChatToolCard(
      icon: LedgerGlyph(
        invoice ? LedgerMark.invoice : LedgerMark.forMeal(record['meal']),
        diameter: 24,
      ),
      label: '$action$type${id == null ? '' : ' #$id'}',
      amount: record['amount_cents'] == null
          ? null
          : chatAmount(record['amount_cents']),
      name: record['name'],
      metadata: meta,
      details: [
        if (record['reason'] case String reason)
          [if (record['source'] case String file) file, reason].join(' · '),
        if (breakdown.isNotEmpty) breakdown.join(' · '),
        if (record['number'] case String number when number.isNotEmpty)
          '${invoice ? '发票号码' : '订单号'} $number',
        for (final key in _fields.keys)
          if (changes[key] case [final before, final after])
            '${_fields[key]}　${_value(key, before)} → ${_value(key, after)}',
      ],
      onTap: id is! int
          ? null
          : () {
              final path = '/${invoice ? 'invoices' : 'orders'}/$id';
              if (open != null) {
                open!(path);
              } else {
                context.push(path);
              }
            },
    );
  }
}

class LedgerChangeMessage extends StatelessWidget {
  const LedgerChangeMessage({
    super.key,
    required this.entry,
    this.onRollback,
    this.invoiceSeller,
  });
  final ChatEntry entry;
  final Future<String?> Function(int)? invoiceSeller;
  final VoidCallback? onRollback;

  Widget _relation(BuildContext context, ChatData result, List ids) {
    final invoice = result['invoice_id'];
    final amounts = result['order_cents'] as List? ?? const [];
    final times = result['order_times'] as Map? ?? const {};
    final names = (result['names'] as List? ?? const [])
        .whereType<String>()
        .toList();
    final action = entry.data['tool'] == 'unlink_orders' ? '已解除关联' : '已关联';
    return ChatToolCard(
      icon: HyperIcon(
        Icons.link_rounded,
        size: 20,
        color: Theme.of(context).colorScheme.primary,
      ),
      label: '$action ${ids.length} 笔订单',
      name: names.toSet().join('、'),
      metadata: [
        '发票 #$invoice',
        if (result['invoice_cents'] case num cents) '票面 ${chatAmount(cents)}',
        if (result['paid_cents'] case num paid) '实付 ${chatAmount(paid)}',
      ],
      onTap: () async {
        var seller = (result['seller_name'] as String?)?.trim();
        if ((seller == null || seller.isEmpty) && invoice is int) {
          try {
            seller = (await invoiceSeller?.call(invoice))?.trim();
          } catch (_) {
            // The ledger may have been replaced since the card was drawn.
          }
        }
        if (!context.mounted) return;
        await showChatCards(
          context,
          title: '$action · ${ids.length} 笔订单',
          count: ids.length + 1,
          itemBuilder: (i, open) => ChatReceiptCard(
            invoice: i == 0,
            open: open,
            record: i == 0
                ? {
                    'id': invoice,
                    'amount_cents': result['invoice_cents'],
                    'name': seller == null || seller.isEmpty ? '开票方未知' : seller,
                  }
                : {
                    if (times['${ids[i - 1]}'] case ChatData stamp) ...stamp,
                    'id': ids[i - 1],
                    if (i <= names.length) 'name': names[i - 1],
                    if (i <= amounts.length)
                      'amount_cents': amounts[i - 1]
                    else if (ids.length == 1)
                      'amount_cents': result['paid_cents'],
                  },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = entry.data['result'];
    final result = data is ChatData ? data : const <String, dynamic>{};
    final tool = entry.data['tool'];
    final linked =
        (tool == 'link_orders' || tool == 'unlink_orders') &&
        result['order_ids'] is List &&
        result['invoice_id'] is int;
    final receipt =
        (tool == 'add_order' ||
            tool == 'add_invoice' ||
            tool == 'edit_record') &&
        result['id'] is int;
    return Row(
      children: [
        Expanded(
          child: linked
              ? _relation(context, result, result['order_ids'])
              : !receipt
              ? ChatToolCard(
                  icon: const HyperIcon(Icons.task_alt_rounded, size: 18),
                  label: chatActionSummary(entry),
                )
              : ChatReceiptCard(
                  record: {
                    ...result,
                    if (entry.data['tool'] == 'add_order')
                      for (final key in [
                        'meal',
                        'delivery_cents',
                        'billable_cents',
                      ])
                        key: entry.data['args']?[key],
                  },
                  invoice: tool == 'add_invoice' || result['kind'] == 'invoice',
                  action: entry.data['tool'] == 'edit_record' ? '已修改' : '已添加',
                ),
        ),
        if (entry.hasRollbackPoint)
          HyperIconAction(
            tooltip: '回滚到此处',
            foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
            icon: const HyperIcon(Icons.undo_rounded, size: 20),
            onPressed: onRollback,
          ),
      ],
    );
  }
}
