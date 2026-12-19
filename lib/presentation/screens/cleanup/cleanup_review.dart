import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/providers/cleanup_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/relation_candidate.dart';

/// Selection and review use identical identifying fields, even for linked
/// records outside the date filter.
class CleanupReceipt extends StatelessWidget {
  const CleanupReceipt({
    super.key,
    this.order,
    this.invoice,
    required this.leading,
    this.onTap,
    this.status,
    this.selectionColor,
    this.selected = false,
  }) : assert((order == null) != (invoice == null));

  final Order? order;
  final Invoice? invoice;
  final Widget leading;
  final VoidCallback? onTap;
  final Widget? status;
  final Color? selectionColor;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final rawDate = order?.orderDate ?? invoice?.invoiceDate;
    final date = rawDate == null ? null : DateTime.tryParse(rawDate);
    final formatted = date != null
        ? DateFormatter.formatDisplay(date)
        : rawDate?.isNotEmpty == true
        ? rawDate!
        : '未填日期';
    final meal = DateFormatter.mealTimeToDisplayName(
      DateFormatter.mealTimeFromString(order?.mealTime),
    );
    final name = order?.shopName ?? invoice?.sellerName ?? '';
    return RelationCandidate(
      showChevron: false,
      selected: selected,
      selectionColor: selectionColor,
      title: name.trim().isNotEmpty
          ? name
          : order != null
          ? '未命名店铺'
          : '未填写销售方',
      date: order != null ? '$formatted $meal'.trim() : formatted,
      number: order?.orderNumber ?? invoice!.invoiceNumber,
      amount: order?.amount ?? invoice!.totalAmount,
      leading: leading,
      onTap: onTap,
      status: status,
    );
  }
}

Future<void> showCleanupReview(
  BuildContext context,
  CleanupState state,
  RelatedRecords related,
) async {
  final orders = state.mode == CleanupMode.orders;
  final visible = state.visibleIds;
  final primary = orders ? '条订单' : '张发票';
  final secondary = orders ? '张发票' : '条订单';
  final relatedCount = related.orders.length + related.invoices.length;
  final direct = state.visibleSelectedIds.toList();
  final automatic = state.cascadeIds.intersection(visible).toList();
  final outside = state.cascadeIds.difference(visible).toList();
  final orderById = {
    for (final item in state.availableOrders) item.id: item,
    ...state.cascadeOrders,
  };
  final invoiceById = {
    for (final item in state.availableInvoices) item.id: item,
    ...state.cascadeInvoices,
  };

  await showGlassContentBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (context) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      Widget heading(String label, {bool warning = false}) =>
          SliverToBoxAdapter(
            child: Semantics(
              header: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 12, 6, 8),
                child: Text(
                  label,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: warning ? colors.error : colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          );
      List<Widget> group(String label, List<int> ids, {bool hidden = false}) =>
          [
            if (ids.isNotEmpty) ...[
              heading('$label · ${ids.length} $primary', warning: hidden),
              SliverList.builder(
                itemCount: ids.length,
                itemBuilder: (_, index) => CleanupReceipt(
                  order: orderById[ids[index]],
                  invoice: invoiceById[ids[index]],
                  leading: HyperIcon(
                    orders ? Icons.receipt_long_rounded : Icons.article_rounded,
                    color: hidden ? colors.error : colors.primary,
                  ),
                ),
              ),
            ],
          ];
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const SizedBox(width: 6),
              Expanded(child: Text('核对明细', style: theme.textTheme.titleLarge)),
              HyperIconAction(
                icon: const HyperIcon(Icons.close_rounded),
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          Flexible(
            child: CustomScrollView(
              shrinkWrap: true,
              slivers: [
                ...group('直接选择', direct),
                ...group('关联带入', automatic),
                ...group('筛选范围外', outside, hidden: true),
                if (relatedCount > 0) ...[
                  heading(
                    '${state.deleteRelatedItems ? '同时删除' : '仅解除关联'} · $relatedCount $secondary',
                    warning: state.deleteRelatedItems,
                  ),
                  SliverList.builder(
                    itemCount: relatedCount,
                    itemBuilder: (_, index) => CleanupReceipt(
                      invoice: orders ? related.invoices[index] : null,
                      order: orders ? null : related.orders[index],
                      leading: HyperIcon(
                        orders
                            ? Icons.article_rounded
                            : Icons.receipt_long_rounded,
                        color: state.deleteRelatedItems
                            ? colors.error
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    },
  );
}
