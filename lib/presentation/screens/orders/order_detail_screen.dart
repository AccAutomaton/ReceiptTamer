import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/constants/app_constants.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/orders/invoice_selector_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_page.dart';
import 'package:receipt_tamer/presentation/widgets/ledger_mark.dart';
import 'package:receipt_tamer/presentation/widgets/order/order_image_preview.dart';

/// Order detail screen
class OrderDetailScreen extends ConsumerStatefulWidget {
  final int orderId;

  const OrderDetailScreen({super.key, required this.orderId});

  @override
  ConsumerState<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends ConsumerState<OrderDetailScreen> {
  Order? _order;
  final _generation = LedgerCoordinator.generation;
  bool _isLoading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadOrder();
  }

  Future<void> _loadOrder() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }
    try {
      final order = await ref
          .read(orderRepositoryProvider)
          .getById(widget.orderId);
      if (mounted) {
        setState(() {
          _order = order;
          _isLoading = false;
          _loadError = order == null ? '订单不存在或已被删除' : null;
        });
      }
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleUi, '加载订单失败', e, stackTrace);
      if (mounted) {
        setState(() {
          _order = null;
          _isLoading = false;
          _loadError = '加载订单失败，请重试';
        });
      }
    }
  }

  Future<void> _handleEdit() async {
    final result = await context.push('/orders/${widget.orderId}/edit');
    if (mounted && result == true) {
      ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
      _loadOrder();
    }
  }

  Future<void> _handleDelete() async {
    final revision = LedgerCoordinator.revision;
    final selected = _order;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => GlassAlertDialog(
        title: const Text(AppConstants.confirmDelete),
        content: const Text(AppConstants.confirmDeleteOrder),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(context, false),
            child: const Text(AppConstants.btnCancel),
          ),
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              AppConstants.btnDelete,
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final bool success;
      try {
        success = await LedgerCoordinator.run(
          () async {
            if (!mounted) return false;
            final current = await ref
                .read(orderRepositoryProvider)
                .getById(widget.orderId);
            if (current == null || current != selected) {
              throw const LedgerChanged();
            }
            if (!mounted) return false;
            return ref.read(orderProvider.notifier).deleteOrder(widget.orderId);
          },
          generation: _generation,
          revision: revision,
        );
      } on LedgerChanged catch (error) {
        if (mounted) AppNotice.warning(context, error.toString());
        return;
      } catch (_) {
        if (mounted) AppNotice.error(context, AppConstants.errorDeletingData);
        return;
      }
      if (mounted) {
        if (success) {
          logService.i(LogConfig.moduleUi, '订单已删除: id=${widget.orderId}');
          AppNotice.success(context, AppConstants.successDeleted);
          context.pop();
        } else {
          AppNotice.error(context, AppConstants.errorDeletingData);
        }
      }
    }
  }

  void _handleAddInvoice() {
    showGlassContentBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HyperPreference(
              leading: const HyperIcon(Icons.add),
              title: const Text('新增并关联发票'),
              onTap: () async {
                Navigator.pop(sheetContext);
                final result = await context.push<bool>(
                  '/invoices/new?orderId=${widget.orderId}',
                );
                if (!mounted) return;
                if (result == true) {
                  _loadOrder();
                  // Invalidate the provider to refresh invoices list
                  ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
                }
              },
            ),
            HyperPreference(
              leading: const HyperIcon(Icons.list_alt),
              title: const Text('关联已有发票'),
              onTap: () async {
                Navigator.pop(sheetContext);
                final result = await context.push<InvoiceSelectorResult>(
                  '/invoices/select?orderId=${widget.orderId}',
                );
                if (!mounted) return;
                if (result?.selectedInvoiceId != null) {
                  _loadOrder();
                  // Invalidate the provider to refresh invoices list
                  ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
                  AppNotice.success(context, '发票关联成功');
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return GlassPageScaffold(
        appBar: HyperBar(title: const Text(AppConstants.titleOrderDetail)),
        body: const Center(child: HyperProgress()),
      );
    }

    if (_order == null) {
      return GlassPageScaffold(
        appBar: HyperBar(title: const Text(AppConstants.titleOrderDetail)),
        body: EmptyState(
          icon: Icons.receipt_long_outlined,
          title: _loadError ?? '订单不存在或已被删除',
          actionLabel: '重新加载',
          actionHint: '也可返回订单列表下拉刷新',
          actionIcon: Icons.refresh,
          onAction: _loadOrder,
        ),
      );
    }

    final order = _order!;
    final invoices = ref.watch(invoicesByOrderIdProvider(order.id!));

    final orderDate = order.orderDate != null && order.orderDate!.isNotEmpty
        ? DateTime.tryParse(order.orderDate!)
        : null;
    final mealTime = DateFormatter.mealTimeFromString(order.mealTime);

    return ReceiptPage(
      invoice: false,
      bar: HyperBar(
        title: const Text(AppConstants.titleOrderDetail),

        actions: [
          HyperIconAction(
            icon: const HyperIcon(Icons.edit),
            onPressed: _handleEdit,
            tooltip: '编辑',
          ),
          HyperIconAction(
            icon: const HyperIcon(Icons.delete),
            onPressed: _handleDelete,
            tooltip: '删除',
          ),
        ],
      ),
      children: [
        ReceiptAmountHeader(
          mark: LedgerMark.forMeal(order.mealTime),
          label: '实付款',
          amount: DateFormatter.formatAmount(order.amount),
          preview: OrderImagePreview(imagePath: order.imagePath),
        ),
        ReceiptGroup(
          title: '订单信息',
          children: [
            ReceiptFact('店铺名称', order.shopName),
            ReceiptFact('订单号', order.orderNumber, copyable: true),
            ReceiptFact(
              '日期',
              orderDate == null
                  ? order.orderDate ?? '-'
                  : DateFormatter.formatDisplay(orderDate),
            ),
            ReceiptFact('时段', DateFormatter.mealTimeToDisplayName(mealTime)),
            ReceiptFact('录入时间', _recordTime(order.createdAt)),
          ],
        ),
        _invoices(invoices),
      ],
    );
  }

  String _recordTime(String value) {
    final time = DateTime.tryParse(value);
    return time == null ? value : DateFormatter.formatDisplayWithTime(time);
  }

  String _invoiceDate(String value) {
    final date = DateTime.tryParse(value);
    return date == null ? value : DateFormatter.formatDisplay(date);
  }

  Widget _invoices(AsyncValue<List<Invoice>> state) {
    return state.when(
      data: (invoices) => ReceiptGroup(
        title: '关联发票',
        dividerInset: 68,
        action: HyperAction(
          tone: HyperTone.text,
          onPressed: _handleAddInvoice,
          icon: HyperIcon(
            invoices.isEmpty ? Icons.add : Icons.swap_horiz,
            size: 18,
          ),
          child: Text(invoices.isEmpty ? '添加' : '关联其他发票'),
        ),
        children: [
          if (invoices.isEmpty)
            HyperPreference(
              leading: const LedgerGlyph(LedgerMark.invoice),
              title: const Text('暂无关联发票'),
              trailing: const HyperIcon(Icons.chevron_right),
              onTap: _handleAddInvoice,
            ),
          for (final invoice in invoices)
            RelatedReceipt(
              mark: LedgerMark.invoice,
              title: invoice.sellerName.isEmpty ? '未填写销售方' : invoice.sellerName,
              amount: DateFormatter.formatAmount(invoice.totalAmount),
              metadata: [
                if ((invoice.invoiceDate ?? '').isNotEmpty)
                  _invoiceDate(invoice.invoiceDate!),
                invoice.invoiceNumber.isEmpty
                    ? '未填写发票号'
                    : invoice.invoiceNumber,
              ].join('\n'),
              onTap: () async {
                await context.push('/invoices/${invoice.id}');
                if (!mounted) return;
                ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
                await _loadOrder();
              },
            ),
        ],
      ),
      loading: () => const ReceiptGroup(
        title: '关联发票',
        children: [
          Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: HyperProgress()),
          ),
        ],
      ),
      error: (error, stack) => ReceiptGroup(
        title: '关联发票',
        children: [
          HyperPreference(
            title: Text(
              '加载失败: $error',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            trailing: const HyperIcon(Icons.refresh),
            onTap: () =>
                ref.invalidate(invoicesByOrderIdProvider(widget.orderId)),
          ),
        ],
      ),
    );
  }
}
