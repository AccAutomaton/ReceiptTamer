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
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_deletion.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_file_picker.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_page.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_preview.dart';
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
  bool _deleting = false;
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

  Future<void> _handleEdit({bool replaceAttachment = false}) async {
    if (_deleting) return;
    final revision = LedgerCoordinator.revision;
    final replacement = replaceAttachment
        ? await pickReceiptFile(context, invoice: false)
        : null;
    if (!mounted || (replaceAttachment && replacement == null)) return;
    if (_generation != LedgerCoordinator.generation ||
        revision != LedgerCoordinator.revision) {
      AppNotice.warning(context, '账本已更新，请重新核对');
      if (_generation == LedgerCoordinator.generation) await _loadOrder();
      return;
    }
    final result = await context.push(
      '/orders/${widget.orderId}/edit',
      extra: replacement,
    );
    if (mounted && result == true) {
      ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
      _loadOrder();
    }
  }

  Future<void> _handleDelete() async {
    final selected = _order;
    if (_deleting || selected == null) return;
    setState(() => _deleting = true);
    try {
      final id = widget.orderId;
      final repo = ref.read(orderRepositoryProvider);
      final success = await confirmAndDeleteReceipt(
        context,
        receipt: selected,
        generation: _generation,
        relatedIds: () => repo.getInvoiceIdsForOrder(id),
        reload: () => repo.getById(id),
        remove: () => ref.read(orderProvider.notifier).deleteOrder(id),
      );
      if (!mounted || success == null) return;
      if (!success) {
        AppNotice.error(context, AppConstants.errorDeletingData);
        return;
      }
      logService.i(LogConfig.moduleUi, '订单已删除: id=$id');
      AppNotice.success(context, AppConstants.successDeleted);
      if (ModalRoute.isCurrentOf(context) != false) context.pop();
    } on LedgerChanged catch (error) {
      if (!mounted) return;
      AppNotice.warning(context, error.toString());
      ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
      await _loadOrder();
    } catch (_) {
      if (mounted) AppNotice.error(context, AppConstants.errorDeletingData);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  List<Widget> _linkActions(ValueChanged<bool> choose) => [
    GlassActionTile(
      icon: Icons.add,
      color: FeatureIcon.orange,
      title: '新增并关联发票',
      onTap: () => choose(true),
    ),
    GlassActionTile(
      icon: Icons.receipt_long,
      title: '关联已有发票',
      onTap: () => choose(false),
    ),
  ];

  Future<void> _changeInvoice() async {
    final create = await showGlassContentBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: _linkActions((value) => Navigator.pop(sheet, value)),
        ),
      ),
    );
    if (mounted && create != null) await _linkInvoice(create);
  }

  Future<void> _linkInvoice(bool create) async {
    if (_deleting) return;
    final revision = LedgerCoordinator.revision;
    final linked = create
        ? await context.push<bool>('/invoices/new?orderId=${widget.orderId}') ==
              true
        : (await context.push<InvoiceSelectorResult>(
                '/invoices/select?orderId=${widget.orderId}',
              ))?.selectedInvoiceId !=
              null;
    if (!mounted || (!linked && revision == LedgerCoordinator.revision)) return;
    ref.invalidate(invoicesByOrderIdProvider(widget.orderId));
    await _loadOrder();
    if (mounted && linked && !create) AppNotice.success(context, '发票关联成功');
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
            onPressed: _deleting ? null : _handleEdit,
            tooltip: '编辑',
          ),
          HyperIconAction(
            icon: const HyperIcon(Icons.delete),
            onPressed: _deleting ? null : _handleDelete,
            tooltip: '删除',
          ),
        ],
      ),
      children: [
        ReceiptAmountHeader(
          mark: LedgerMark.forMeal(order.mealTime),
          label: '实付款',
          amount: DateFormatter.formatAmount(order.amount),
          preview: OrderImagePreview(
            imagePath: order.imagePath,
            placeholder: ReceiptRepairAction(
              invoice: false,
              onTap: _deleting
                  ? null
                  : () => _handleEdit(replaceAttachment: true),
            ),
          ),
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
            ReceiptFact.recorded(order.createdAt),
          ],
        ),
        _invoices(invoices),
      ],
    );
  }

  String _invoiceDate(String value) {
    final date = DateTime.tryParse(value);
    return date == null ? value : DateFormatter.formatDisplay(date);
  }

  Widget _invoices(AsyncValue<List<Invoice>> state) {
    return state.when(
      data: (invoices) => ReceiptGroup(
        title: invoices.isEmpty ? '未关联发票' : '关联发票',
        dividerInset: invoices.isEmpty ? 58 : 68,
        action: invoices.isEmpty
            ? null
            : HyperAction(
                tone: HyperTone.text,
                onPressed: _deleting ? null : _changeInvoice,
                icon: const HyperIcon(Icons.swap_horiz, size: 18),
                child: const Text('更换发票'),
              ),
        children: [
          if (invoices.isEmpty) ..._linkActions(_linkInvoice),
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
              '关联发票读取失败，点按重试',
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
