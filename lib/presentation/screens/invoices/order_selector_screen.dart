import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/date_range_picker.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/order_selector_card.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/relation_transfer_dialog.dart';

/// Invoice relation filter enum
enum InvoiceRelationFilter {
  all, // 全部
  withoutInvoice, // 未关联发票
  withInvoice, // 已关联发票
}

/// Result returned from order selector
class OrderSelectorResult {
  final List<int> selectedOrderIds;
  final Set<int> approvedTransferOrderIds;

  OrderSelectorResult({
    required this.selectedOrderIds,
    this.approvedTransferOrderIds = const {},
  });
}

/// Order selector screen for selecting orders to link with an invoice
class OrderSelectorScreen extends ConsumerStatefulWidget {
  /// Currently selected order IDs
  final List<int> selectedOrderIds;

  /// Invoice ID being edited (to exclude its existing relations from "has invoice" filter)
  final int? excludeInvoiceId;

  const OrderSelectorScreen({
    super.key,
    this.selectedOrderIds = const [],
    this.excludeInvoiceId,
  });

  @override
  ConsumerState<OrderSelectorScreen> createState() =>
      _OrderSelectorScreenState();
}

class _OrderSelectorScreenState extends ConsumerState<OrderSelectorScreen> {
  late List<int> _selectedOrderIds;
  final Set<int> _approvedTransferOrderIds = {};
  Map<int, Order> _selectedOrdersById = {};
  Map<int, Set<int>> _invoiceIdsByOrder = {};
  Map<int, Invoice> _invoicesById = {};
  Invoice? _targetInvoice;
  List<Order> _orders = [];
  bool _isLoading = true;

  // Filter state
  InvoiceRelationFilter _relationFilter = InvoiceRelationFilter.withoutInvoice;
  DateTime? _startDate;
  DateTime? _endDate;
  String _searchKeyword = '';
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedOrderIds = List.from(widget.selectedOrderIds);
    _loadOrders();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders() async {
    if (!mounted) return;
    setState(() => _isLoading = true);

    try {
      final orderRepository = ref.read(orderRepositoryProvider);
      final orders = await ref
          .read(orderProvider.notifier)
          .searchOrdersWithInvoiceRelation(
            keyword: _searchKeyword.isNotEmpty ? _searchKeyword : null,
            startDate: _startDate,
            endDate: _endDate,
            hasInvoice: switch (_relationFilter) {
              InvoiceRelationFilter.all => null,
              InvoiceRelationFilter.withoutInvoice => false,
              InvoiceRelationFilter.withInvoice => true,
            },
            excludeInvoiceId: widget.excludeInvoiceId,
          );
      final selectedOrders = _selectedOrderIds.isEmpty
          ? const <Order>[]
          : await orderRepository.getByIds(_selectedOrderIds);
      final allKnownOrders = <int, Order>{
        for (final order in orders)
          if (order.id case final int id) id: order,
        for (final order in selectedOrders)
          if (order.id case final int id) id: order,
      };
      final invoiceIdsByOrder = await orderRepository.getInvoiceIdsForOrders(
        allKnownOrders.keys.toList(growable: false),
      );
      final invoiceIds = invoiceIdsByOrder.values.expand((ids) => ids).toSet();
      if (widget.excludeInvoiceId != null) {
        invoiceIds.add(widget.excludeInvoiceId!);
      }
      final invoiceRepository = ref.read(invoiceRepositoryProvider);
      final invoices = await Future.wait(
        invoiceIds.map(invoiceRepository.getById),
      );
      final invoicesById = <int, Invoice>{
        for (final invoice in invoices)
          if (invoice?.id != null) invoice!.id!: invoice,
      };

      if (mounted) {
        setState(() {
          _orders = orders;
          _selectedOrdersById = {
            for (final order in selectedOrders)
              if (order.id != null) order.id!: order,
          };
          _selectedOrderIds.removeWhere(
            (orderId) => !_selectedOrdersById.containsKey(orderId),
          );
          _invoiceIdsByOrder = invoiceIdsByOrder;
          _invoicesById = invoicesById;
          _targetInvoice = widget.excludeInvoiceId == null
              ? null
              : invoicesById[widget.excludeInvoiceId!];
          _selectedOrderIds.removeWhere(
            (orderId) =>
                _hasForeignInvoice(orderId) &&
                !_approvedTransferOrderIds.contains(orderId),
          );
          _isLoading = false;
        });
      }
    } catch (e, stackTrace) {
      if (mounted) {
        setState(() => _isLoading = false);
        logService.e(LogConfig.moduleUi, '加载订单失败', e, stackTrace);
        AppNotice.error(context, '加载订单失败，请重试');
      }
    }
  }

  void _toggleSelection(Order order) {
    final orderId = order.id;
    if (orderId == null) return;
    setState(() {
      if (_selectedOrderIds.contains(orderId)) {
        _selectedOrderIds.remove(orderId);
        _selectedOrdersById.remove(orderId);
      } else {
        _selectedOrderIds.add(orderId);
        _selectedOrdersById[orderId] = order;
      }
    });
  }

  bool _hasForeignInvoice(int orderId) {
    return (_invoiceIdsByOrder[orderId] ?? const <int>{}).any(
      (invoiceId) => invoiceId != widget.excludeInvoiceId,
    );
  }

  List<Invoice> _sourceInvoicesFor(int orderId) {
    return (_invoiceIdsByOrder[orderId] ?? const <int>{})
        .where((invoiceId) => invoiceId != widget.excludeInvoiceId)
        .map((invoiceId) => _invoicesById[invoiceId])
        .whereType<Invoice>()
        .toList(growable: false);
  }

  String get _targetInvoiceLabel {
    final target = _targetInvoice;
    return target == null ? '本次新发票' : invoiceRelationLabel(target);
  }

  Future<void> _requestTransfer(Order order) async {
    final orderId = order.id;
    if (orderId == null || !_hasForeignInvoice(orderId)) return;

    final confirmed = await showInvoiceRelationTransferDialog(
      context: context,
      items: [
        InvoiceRelationTransferItem(
          order: order,
          sourceInvoices: _sourceInvoicesFor(orderId),
        ),
      ],
      targetLabel: _targetInvoiceLabel,
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _approvedTransferOrderIds.add(orderId);
      if (!_selectedOrderIds.contains(orderId)) {
        _selectedOrderIds.add(orderId);
      }
      _selectedOrdersById[orderId] = order;
    });
  }

  void _showDateRangePicker() async {
    final result = await SyncfusionDateRangePicker.show(
      context,
      initialStartDate: _startDate,
      initialEndDate: _endDate,
    );

    if (result != null) {
      setState(() {
        _startDate = result.startDate;
        _endDate = result.endDate;
      });
      _loadOrders();
    }
  }

  void _clearDateFilter() {
    setState(() {
      _startDate = null;
      _endDate = null;
    });
    _loadOrders();
  }

  void _onSearchChanged(String value) {
    _searchKeyword = value;
    _loadOrders();
  }

  void _confirmSelection() {
    Navigator.of(context).pop(
      OrderSelectorResult(
        selectedOrderIds: _selectedOrderIds,
        approvedTransferOrderIds: Set.unmodifiable(
          _approvedTransferOrderIds.intersection(_selectedOrderIds.toSet()),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('选择关联订单'),
        elevation: 0,
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: _confirmSelection,
            child: Text(
              _selectedOrderIds.isNotEmpty
                  ? '确认(${_selectedOrderIds.length})'
                  : '确认',
              style: TextStyle(color: colorScheme.primary),
            ),
          ),
        ],
      ),
      body: FloatingOverlayLayout(
        top: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildFilterSection(context),
            if (_startDate != null || _endDate != null)
              _buildDateFilterChip(context),
          ],
        ),
        bodyBuilder: (context, contentPadding) =>
            _buildOrderList(context, contentPadding),
        bottom: _buildBottomBar(context),
      ),
    );
  }

  Widget _buildFilterSection(BuildContext context) {
    return Column(
      children: [
        // Search field
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: '搜索店铺名称或订单号',
            prefixIcon: const HyperIcon(Icons.search),
            suffixIcon: _searchKeyword.isNotEmpty
                ? HyperIconAction(
                    icon: const HyperIcon(Icons.clear),
                    onPressed: () {
                      _searchController.clear();
                      _searchKeyword = '';
                      _loadOrders();
                    },
                  )
                : null,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 8,
            ),
            isDense: true,
          ),
          onChanged: _onSearchChanged,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _loadOrders(),
        ),

        const SizedBox(height: 12),

        // Filter chips row
        Row(
          children: [
            // Invoice relation filter
            Expanded(
              child: SegmentedButton<InvoiceRelationFilter>(
                segments: const [
                  ButtonSegment(
                    value: InvoiceRelationFilter.all,
                    label: Text('全部'),
                  ),
                  ButtonSegment(
                    value: InvoiceRelationFilter.withoutInvoice,
                    label: Text('未关联'),
                  ),
                  ButtonSegment(
                    value: InvoiceRelationFilter.withInvoice,
                    label: Text('已关联'),
                  ),
                ],
                selected: {_relationFilter},
                onSelectionChanged: (Set<InvoiceRelationFilter> selection) {
                  setState(() => _relationFilter = selection.first);
                  _loadOrders();
                },
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStateProperty.all(
                    const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ),

            const SizedBox(width: 8),

            // Date filter button
            HyperIconAction(
              tone: HyperToolTone.tonal,
              onPressed: _showDateRangePicker,
              icon: const HyperIcon(Icons.date_range),
              tooltip: '日期筛选',
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDateFilterChip(BuildContext context) {
    final startStr = _startDate != null
        ? DateFormatter.formatDisplay(_startDate!)
        : '';
    final endStr = _endDate != null
        ? DateFormatter.formatDisplay(_endDate!)
        : '';
    final dateRangeStr = startStr == endStr ? startStr : '$startStr - $endStr';

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Chip(
          label: Text(dateRangeStr),
          deleteIcon: const HyperIcon(Icons.close, size: 16),
          onDeleted: _clearDateFilter,
        ),
      ),
    );
  }

  Widget _buildOrderList(BuildContext context, EdgeInsets contentPadding) {
    if (_isLoading) {
      return Padding(
        padding: contentPadding,
        child: const Center(child: HyperProgress()),
      );
    }

    if (_orders.isEmpty) {
      return Padding(
        padding: contentPadding,
        child: EmptyState(
          icon: Icons.receipt_long,
          title:
              _searchKeyword.isNotEmpty ||
                  _startDate != null ||
                  _relationFilter != InvoiceRelationFilter.all
              ? '没有找到符合条件的订单'
              : '暂无订单',
        ),
      );
    }

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
        0,
        contentPadding.top + 8,
        0,
        contentPadding.bottom + 8,
      ),
      itemCount: _orders.length,
      itemBuilder: (context, index) {
        final order = _orders[index];
        final orderId = order.id;
        final isSelected =
            orderId != null && _selectedOrderIds.contains(orderId);
        final transferRequired =
            orderId != null &&
            _hasForeignInvoice(orderId) &&
            !_approvedTransferOrderIds.contains(orderId);
        final sourceInvoiceLabel = orderId == null
            ? ''
            : _sourceInvoicesFor(orderId).map(invoiceRelationLabel).join('、');

        return OrderSelectorCard(
          order: order,
          isSelected: isSelected,
          onTap: () => _showOrderDetail(order),
          onCheckChanged: orderId != null && !transferRequired
              ? (_) => _toggleSelection(order)
              : null,
          linkedInvoiceLabel: transferRequired && sourceInvoiceLabel.isNotEmpty
              ? sourceInvoiceLabel
              : null,
          onTransfer: transferRequired ? () => _requestTransfer(order) : null,
        );
      },
    );
  }

  Widget _buildBottomBar(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // Calculate total amount of selected orders
    final totalAmount = _selectedOrderIds.fold<double>(
      0.0,
      (sum, orderId) => sum + (_selectedOrdersById[orderId]?.amount ?? 0.0),
    );

    final hasSelection = _selectedOrderIds.isNotEmpty;

    return Row(
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hasSelection ? '已选择 ${_selectedOrderIds.length} 个订单' : '未选择订单',
                style: theme.textTheme.titleMedium,
              ),
              Text(
                hasSelection
                    ? '合计: ${DateFormatter.formatAmount(totalAmount)}'
                    : '将取消所有订单关联',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: hasSelection
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        HyperAction(onPressed: _confirmSelection, child: const Text('确认')),
      ],
    );
  }

  Future<void> _showOrderDetail(Order order) async {
    // Navigate to order detail screen
    if (order.id != null && order.id! > 0) {
      await context.push('/orders/${order.id}');
      if (mounted) {
        await _loadOrders();
      }
    }
  }
}
