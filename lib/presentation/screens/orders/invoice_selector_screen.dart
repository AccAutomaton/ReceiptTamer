import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/relation_picker.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/relation_transfer_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/order/invoice_selector_card.dart';

enum OrderRelationFilter {
  all, // 全部
  withoutOrder, // 未关联订单
  withOrder, // 已关联订单
}

/// Result returned from invoice selector
class InvoiceSelectorResult {
  final int? selectedInvoiceId;

  InvoiceSelectorResult({this.selectedInvoiceId});
}

/// Invoice data with order count
class InvoiceWithCount {
  final Invoice invoice;
  final int orderCount;

  InvoiceWithCount({required this.invoice, required this.orderCount});
}

/// Invoice selector screen for selecting an invoice to link with an order
class InvoiceSelectorScreen extends ConsumerStatefulWidget {
  /// Order ID that will be linked to the selected invoice
  final int orderId;

  const InvoiceSelectorScreen({super.key, required this.orderId});

  @override
  ConsumerState<InvoiceSelectorScreen> createState() =>
      _InvoiceSelectorScreenState();
}

class _InvoiceSelectorScreenState extends ConsumerState<InvoiceSelectorScreen> {
  List<InvoiceWithCount> _invoicesWithCount = [];
  bool _isLoading = true;
  int _requestId = 0;
  bool _isUpdating = false;

  // Filter state
  OrderRelationFilter _relationFilter = OrderRelationFilter.withoutOrder;
  DateTime? _startDate;
  DateTime? _endDate;
  String _searchKeyword = '';
  final _generation = LedgerCoordinator.generation;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadInvoices();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadInvoices() async {
    final request = ++_requestId;
    setState(() => _isLoading = true);

    try {
      final invoices = await ref
          .read(invoiceRepositoryProvider)
          .search(
            keyword: _searchKeyword.isNotEmpty ? _searchKeyword : null,
            startDate: _startDate,
            endDate: _endDate,
            hasLinkedOrder: _relationFilter == OrderRelationFilter.withOrder
                ? true
                : _relationFilter == OrderRelationFilter.withoutOrder
                ? false
                : null,
          );

      if (!mounted || request != _requestId) return;
      final counts = await ref
          .read(invoiceRepositoryProvider)
          .getOrderCountsForInvoices([
            for (final invoice in invoices) ?invoice.id,
          ]);
      final invoicesWithCount = [
        for (final invoice in invoices)
          if (invoice.id case final int id)
            InvoiceWithCount(invoice: invoice, orderCount: counts[id] ?? 0),
      ];

      if (mounted && request == _requestId) {
        setState(() {
          _invoicesWithCount = invoicesWithCount;
          _isLoading = false;
        });
      }
    } catch (e, stackTrace) {
      if (mounted && request == _requestId) {
        setState(() => _isLoading = false);
        logService.e(LogConfig.moduleUi, '加载发票失败', e, stackTrace);
        AppNotice.error(context, '加载发票失败: $e');
      }
    }
  }

  Future<void> _selectInvoice(Invoice invoice) async {
    final revision = LedgerCoordinator.revision;
    final targetInvoiceId = invoice.id;
    if (_isUpdating || targetInvoiceId == null) return;
    setState(() => _isUpdating = true);
    try {
      final orderRepository = ref.read(orderRepositoryProvider);
      final currentInvoiceIds = await orderRepository.getInvoiceIdsForOrder(
        widget.orderId,
      );
      final sourceInvoiceIds = currentInvoiceIds
          .where((invoiceId) => invoiceId != targetInvoiceId)
          .toList(growable: false);
      if (sourceInvoiceIds.isNotEmpty) {
        final order = await orderRepository.getById(widget.orderId);
        if (order == null) {
          if (mounted) {
            AppNotice.error(context, '订单已不存在，请返回后刷新');
          }
          return;
        }
        final invoiceRepository = ref.read(invoiceRepositoryProvider);
        final sourceInvoices = (await Future.wait(
          sourceInvoiceIds.map(invoiceRepository.getById),
        )).whereType<Invoice>().toList(growable: false);
        if (!mounted) return;

        final confirmed = await showInvoiceRelationTransferDialog(
          context: context,
          items: [
            InvoiceRelationTransferItem(
              order: order,
              sourceInvoices: sourceInvoices,
            ),
          ],
          targetLabel: invoiceRelationLabel(invoice),
        );
        if (!confirmed || !mounted) return;
      }

      await LedgerCoordinator.run(
        () async {
          if (!mounted) return;
          final notifier = ref.read(invoiceProvider.notifier);
          final ids = await notifier.getOrderIdsForInvoice(targetInvoiceId);
          if (!ids.contains(widget.orderId)) {
            await notifier.updateOrderRelations(targetInvoiceId, [
              ...ids,
              widget.orderId,
            ]);
          }
        },
        generation: _generation,
        revision: revision,
      );

      if (mounted) {
        Navigator.of(
          context,
        ).pop(InvoiceSelectorResult(selectedInvoiceId: targetInvoiceId));
      }
    } on LedgerChanged catch (error) {
      if (mounted) AppNotice.warning(context, error.toString());
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleUi, '更新订单发票关联失败', e, stackTrace);
      if (mounted) {
        AppNotice.error(context, '更新关联失败，请重试');
      }
    } finally {
      if (mounted) {
        setState(() => _isUpdating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassPageScaffold(
      tint: const Color(0xFFFFBE95),
      light: const Color(0xFFFFDEA8),
      appBar: const HyperBar(title: Text('选择发票')),
      body: RelationPicker<OrderRelationFilter>(
        controller: _searchController,
        searchHint: '搜索销售方或发票号',
        onSearch: (value) {
          _searchKeyword = value;
          _loadInvoices();
        },
        options: const {
          OrderRelationFilter.all: '全部',
          OrderRelationFilter.withoutOrder: '未关联',
          OrderRelationFilter.withOrder: '已关联',
        },
        selected: _relationFilter,
        onChanged: (value) {
          _relationFilter = value;
          _loadInvoices();
        },
        start: _startDate,
        end: _endDate,
        onDates: (start, end) {
          _startDate = start;
          _endDate = end;
          _loadInvoices();
        },
        loading: _isLoading,
        empty: EmptyState(
          icon: Icons.description_outlined,
          title:
              _searchKeyword.isNotEmpty ||
                  _startDate != null ||
                  _endDate != null ||
                  _relationFilter != OrderRelationFilter.all
              ? '没有找到符合条件的发票'
              : '暂无发票',
        ),

        itemCount: _invoicesWithCount.length,
        itemBuilder: (context, index) {
          final item = _invoicesWithCount[index];
          return InvoiceSelectorCard(
            invoice: item.invoice,
            orderCount: item.orderCount,
            onTap: _isUpdating ? null : () => _selectInvoice(item.invoice),
          );
        },
      ),
    );
  }
}
