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
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_page.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';
import 'package:receipt_tamer/presentation/widgets/ledger_mark.dart';

/// Invoice detail screen
class InvoiceDetailScreen extends ConsumerStatefulWidget {
  final int invoiceId;

  const InvoiceDetailScreen({super.key, required this.invoiceId});

  @override
  ConsumerState<InvoiceDetailScreen> createState() =>
      _InvoiceDetailScreenState();
}

class _InvoiceDetailScreenState extends ConsumerState<InvoiceDetailScreen> {
  Invoice? _invoice;
  final _generation = LedgerCoordinator.generation;
  List<Order> _relatedOrders = [];
  bool _isLoading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _loadInvoice();
  }

  Future<void> _loadInvoice() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }
    try {
      final invoiceRepository = ref.read(invoiceRepositoryProvider);
      final orderRepository = ref.read(orderRepositoryProvider);
      final invoice = await invoiceRepository.getById(widget.invoiceId);
      if (invoice == null) {
        if (mounted) {
          setState(() {
            _invoice = null;
            _relatedOrders = [];
            _isLoading = false;
            _loadError = '发票不存在或已被删除';
          });
        }
        return;
      }

      final orderIds = await invoiceRepository.getOrderIdsForInvoice(
        widget.invoiceId,
      );
      final orders = orderIds.isEmpty
          ? const <Order>[]
          : await orderRepository.getByIds(orderIds);

      if (mounted) {
        setState(() {
          _invoice = invoice;
          _relatedOrders = orders;
          _isLoading = false;
          _loadError = null;
        });
      }
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleUi, '加载发票失败', e, stackTrace);
      if (mounted) {
        setState(() {
          _invoice = null;
          _relatedOrders = [];
          _isLoading = false;
          _loadError = '加载发票失败，请重试';
        });
      }
    }
  }

  Future<void> _handleEdit() async {
    final result = await context.push('/invoices/${widget.invoiceId}/edit');
    if (mounted && result == true) {
      _loadInvoice();
    }
  }

  Future<void> _handleDelete() async {
    final revision = LedgerCoordinator.revision;
    final selected = _invoice;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => GlassAlertDialog(
        title: const Text(AppConstants.confirmDelete),
        content: const Text(AppConstants.confirmDeleteInvoice),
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
                .read(invoiceRepositoryProvider)
                .getById(widget.invoiceId);
            if (current == null || current != selected) {
              throw const LedgerChanged();
            }
            if (!mounted) return false;
            return ref
                .read(invoiceProvider.notifier)
                .deleteInvoice(widget.invoiceId);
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
          logService.i(LogConfig.moduleUi, '发票已删除: id=${widget.invoiceId}');
          AppNotice.success(context, AppConstants.successDeleted);
          context.pop();
        } else {
          AppNotice.error(context, AppConstants.errorDeletingData);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return GlassPageScaffold(
        appBar: HyperBar(title: const Text(AppConstants.titleInvoiceDetail)),
        body: const Center(child: HyperProgress()),
      );
    }

    if (_invoice == null) {
      return GlassPageScaffold(
        appBar: HyperBar(title: const Text(AppConstants.titleInvoiceDetail)),
        body: EmptyState(
          icon: Icons.description_outlined,
          title: _loadError ?? '发票不存在或已被删除',
          actionLabel: '重新加载',
          actionHint: '也可返回发票列表下拉刷新',
          actionIcon: Icons.refresh,
          onAction: _loadInvoice,
        ),
      );
    }

    final invoice = _invoice!;

    final invoiceDate =
        invoice.invoiceDate != null && invoice.invoiceDate!.isNotEmpty
        ? DateTime.tryParse(invoice.invoiceDate!)
        : null;

    return ReceiptPage(
      invoice: true,
      bar: HyperBar(
        title: const Text(AppConstants.titleInvoiceDetail),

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
          mark: LedgerMark.invoice,
          label: AppConstants.labelTotalAmount,
          amount: DateFormatter.formatAmount(invoice.totalAmount),
          preview: InvoiceImagePreview(imagePath: invoice.imagePath),
        ),
        ReceiptGroup(
          title: '发票信息',
          children: [
            ReceiptFact(AppConstants.labelSellerName, invoice.sellerName),
            ReceiptFact(
              AppConstants.labelInvoiceNumber,
              invoice.invoiceNumber,
              copyable: true,
            ),
            ReceiptFact(
              AppConstants.labelInvoiceDate,
              invoiceDate == null
                  ? invoice.invoiceDate ?? '-'
                  : DateFormatter.formatDisplay(invoiceDate),
            ),
          ],
        ),
        ReceiptGroup(
          title: '关联订单',
          dividerInset: 68,
          action: _relatedOrders.isEmpty
              ? null
              : Text(
                  '${_relatedOrders.length} 笔',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
          children: [
            if (_relatedOrders.isEmpty)
              HyperPreference(
                leading: const LedgerGlyph(LedgerMark.order),
                title: const Text('未关联订单'),
                trailing: const HyperIcon(Icons.chevron_right),
                onTap: _handleEdit,
              ),
            for (final order in _relatedOrders)
              RelatedReceipt(
                mark: LedgerMark.forMeal(order.mealTime),
                title: order.shopName.isEmpty ? '未命名店铺' : order.shopName,
                metadata: _metadata(order),
                amount: DateFormatter.formatAmount(order.amount),
                onTap: () async {
                  if (order.id == null || order.id! <= 0) return;
                  await context.push('/orders/${order.id}');
                  if (mounted) await _loadInvoice();
                },
              ),
          ],
        ),
      ],
    );
  }

  String _metadata(Order order) {
    final date = DateTime.tryParse(order.orderDate ?? '');
    final meal = DateFormatter.mealTimeFromString(order.mealTime);
    return [
      if (date != null)
        DateFormatter.formatDisplay(date)
      else if ((order.orderDate ?? '').isNotEmpty)
        order.orderDate!,
      if (meal != null) DateFormatter.mealTimeToDisplayName(meal),
      if (order.orderNumber.isNotEmpty) '#${order.orderNumber}',
    ].join('  ');
  }
}
