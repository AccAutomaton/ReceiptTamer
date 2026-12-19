import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/relation_picker.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/order_selector_card.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/relation_transfer_dialog.dart';

/// Invoice relation filter enum
enum InvoiceRelationFilter {
  all, // 全部
  withoutInvoice, // 未关联发票
  withInvoice, // 已关联发票
  selected,
}

/// 只在当前发票草稿和账本版本内复用用户已明确确认的转移。
class OrderTransferDraft {
  const OrderTransferDraft({
    required this.revision,
    required this.approvedIds,
    required this.targetLabel,
    this.reviewOnReturn = false,
  });

  const OrderTransferDraft.review(int revision)
    : this(
        revision: revision,
        approvedIds: const {},
        targetLabel: '',
        reviewOnReturn: true,
      );

  final int revision;
  final Set<int> approvedIds;
  final String targetLabel;
  final bool reviewOnReturn;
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
  final OrderTransferDraft? draft;

  const OrderSelectorScreen({
    super.key,
    this.selectedOrderIds = const [],
    this.excludeInvoiceId,
    this.draft,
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
  bool _loadFailed = false;
  int _revision = LedgerCoordinator.revision;
  int _requestId = 0;

  // Filter state
  InvoiceRelationFilter _relationFilter = InvoiceRelationFilter.withoutInvoice;
  DateTime? _startDate;
  DateTime? _endDate;
  String _searchKeyword = '';
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedOrderIds = widget.selectedOrderIds.toSet().toList();
    final draft = widget.draft;
    if (draft?.reviewOnReturn == true && _selectedOrderIds.isNotEmpty) {
      _relationFilter = InvoiceRelationFilter.selected;
    }
    if (draft != null && draft.revision == _revision) {
      _approvedTransferOrderIds.addAll(
        draft.approvedIds.intersection(_selectedOrderIds.toSet()),
      );
    }
    _loadOrders();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders() async {
    if (!mounted) return;
    final request = ++_requestId;
    final revision = LedgerCoordinator.revision;
    setState(() {
      _loadFailed = false;
      _isLoading = true;
    });

    try {
      final orderRepository = ref.read(orderRepositoryProvider);
      final selectedOnly = _relationFilter == InvoiceRelationFilter.selected;
      final needsSearch = !selectedOnly || _hasQuery;
      final orders = needsSearch
          ? await orderRepository.searchWithInvoiceRelation(
              keyword: _searchKeyword.isNotEmpty ? _searchKeyword : null,
              startDate: _startDate,
              endDate: _endDate,
              hasInvoice: switch (_relationFilter) {
                InvoiceRelationFilter.all ||
                InvoiceRelationFilter.selected => null,
                InvoiceRelationFilter.withoutInvoice => false,
                InvoiceRelationFilter.withInvoice => true,
              },
              excludeInvoiceId: widget.excludeInvoiceId,
            )
          : const <Order>[];
      if (!mounted || request != _requestId) return;
      final selectedOrders = _selectedOrderIds.isEmpty
          ? const <Order>[]
          : await orderRepository.getByIds(_selectedOrderIds);
      if (!mounted || request != _requestId) return;
      final visibleOrders = !selectedOnly
          ? orders
          : needsSearch
          ? orders
                .where((order) => _selectedOrderIds.contains(order.id))
                .toList()
          : selectedOrders;
      final allKnownOrders = <int, Order>{
        for (final order in visibleOrders)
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
      if (!mounted || request != _requestId) return;
      final invoiceRepository = ref.read(invoiceRepositoryProvider);
      final invoices = await Future.wait(
        invoiceIds.map(invoiceRepository.getById),
      );
      final invoicesById = <int, Invoice>{
        for (final invoice in invoices)
          if (invoice?.id != null) invoice!.id!: invoice,
      };

      if (mounted && request == _requestId) {
        setState(() {
          if (revision != _revision) _approvedTransferOrderIds.clear();
          _revision = revision;
          _orders = visibleOrders;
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
          _approvedTransferOrderIds.retainAll(_selectedOrderIds);
          _isLoading = false;
        });
      }
    } catch (e, stackTrace) {
      if (mounted && request == _requestId) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
          _orders = [];
        });
        logService.e(LogConfig.moduleUi, '加载订单失败', e, stackTrace);
      }
    }
  }

  void _toggleSelection(Order order) {
    final orderId = order.id;
    if (orderId == null) return;
    setState(() {
      if (_selectedOrderIds.contains(orderId)) {
        _selectedOrderIds.remove(orderId);
        _approvedTransferOrderIds.remove(orderId);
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
    final label = widget.draft?.targetLabel;
    if (label != null && label.isNotEmpty) return label;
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
    if (LedgerCoordinator.revision != _revision) {
      AppNotice.warning(context, '账本已变更，请重新确认转移');
      await _loadOrders();
      return;
    }
    setState(() {
      _approvedTransferOrderIds.add(orderId);
      if (!_selectedOrderIds.contains(orderId)) {
        _selectedOrderIds.add(orderId);
      }
      _selectedOrdersById[orderId] = order;
    });
  }

  bool get _hasQuery =>
      _searchKeyword.isNotEmpty || _startDate != null || _endDate != null;
  bool get _canConfirm =>
      !_isLoading &&
      !_loadFailed &&
      (widget.draft?.reviewOnReturn != true ||
          !setEquals(
            _selectedOrderIds.toSet(),
            widget.selectedOrderIds.toSet(),
          ));

  void _resetFilters() {
    _searchController.clear();
    _searchKeyword = '';
    _startDate = null;
    _endDate = null;
    _relationFilter = InvoiceRelationFilter.all;
    _loadOrders();
  }

  void _confirmSelection() {
    if (!_canConfirm) return;
    if (_revision != LedgerCoordinator.revision) {
      AppNotice.warning(context, '账本已变更，请核对后重新确认');
      _loadOrders();
      return;
    }
    Navigator.of(context).pop(
      OrderSelectorResult(
        selectedOrderIds: List.unmodifiable(_selectedOrderIds),
        approvedTransferOrderIds: Set.unmodifiable(
          _approvedTransferOrderIds.intersection(_selectedOrderIds.toSet()),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pin = RelationPicker.canPin(context);
    final selectedOnly = _relationFilter == InvoiceRelationFilter.selected;
    final visible = selectedOnly
        ? _orders
              .where((order) => _selectedOrdersById.containsKey(order.id))
              .toList()
        : _orders;
    final filterable =
        _hasQuery || _relationFilter != InvoiceRelationFilter.all;
    return GlassPageScaffold(
      appBar: HyperBar(
        title: const Text('选择关联订单'),
        actions: [
          if (!pin)
            HyperIconAction(
              tooltip: _confirmLabel,
              tone: HyperToolTone.filled,
              onPressed: _canConfirm ? _confirmSelection : null,
              icon: const HyperIcon(Icons.check),
            ),
        ],
      ),
      body: RelationPicker<InvoiceRelationFilter>(
        pinned: pin,
        controller: _searchController,
        searchHint: '店铺或订单号',
        onSearch: (value) {
          _searchKeyword = value.trim();
          _loadOrders();
        },
        options: const {
          InvoiceRelationFilter.all: '全部',
          InvoiceRelationFilter.withoutInvoice: '未关联',
          InvoiceRelationFilter.withInvoice: '已关联',
          InvoiceRelationFilter.selected: '已选',
        },
        selected: _relationFilter,
        onChanged: (value) {
          _relationFilter = value;
          _loadOrders();
        },
        start: _startDate,
        end: _endDate,
        onDates: (start, end) {
          _startDate = start;
          _endDate = end;
          _loadOrders();
        },
        loading: _isLoading,
        empty: EmptyState(
          icon: _loadFailed ? Icons.error_outline : Icons.receipt_long,
          title: _loadFailed
              ? '订单加载失败'
              : selectedOnly && !_hasQuery
              ? '还没有选中订单'
              : filterable
              ? '没有符合条件的订单'
              : '暂无订单',
          actionLabel: _loadFailed
              ? '重试'
              : filterable
              ? '查看全部订单'
              : null,
          onAction: _loadFailed
              ? _loadOrders
              : filterable
              ? _resetFilters
              : null,
        ),
        selection: _loadFailed ? null : _buildBottomBar(context, pin),
        itemCount: visible.length,
        itemBuilder: (context, index) {
          final order = visible[index];
          final orderId = order.id;
          final isSelected =
              orderId != null && _selectedOrderIds.contains(orderId);
          final foreign = orderId != null && _hasForeignInvoice(orderId);
          final transferRequired =
              foreign && !_approvedTransferOrderIds.contains(orderId);
          final sourceInvoiceLabel = orderId == null
              ? ''
              : _sourceInvoicesFor(orderId).map(invoiceRelationLabel).join('、');

          return OrderSelectorCard(
            order: order,
            isSelected: isSelected,
            transferApproved: foreign && !transferRequired,
            onTap: () => _showOrderDetail(order),
            onCheckChanged: orderId != null && (!transferRequired || isSelected)
                ? (_) => _toggleSelection(order)
                : null,
            linkedInvoiceLabel: foreign && sourceInvoiceLabel.isNotEmpty
                ? sourceInvoiceLabel
                : null,
            onTransfer: transferRequired ? () => _requestTransfer(order) : null,
          );
        },
      ),
    );
  }

  bool get _unlinking =>
      _selectedOrderIds.isEmpty &&
      widget.selectedOrderIds.isNotEmpty &&
      widget.excludeInvoiceId != null;

  String get _confirmLabel => widget.draft?.reviewOnReturn == true
      ? '核对变更'
      : _unlinking
      ? '解除关联'
      : '确认';

  Widget _buildBottomBar(BuildContext context, bool pin) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // Calculate total amount of selected orders
    final totalAmount = _selectedOrderIds.fold<double>(
      0.0,
      (sum, orderId) => sum + (_selectedOrdersById[orderId]?.amount ?? 0.0),
    );

    final summary = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _selectedOrderIds.isNotEmpty
              ? '已选 ${_selectedOrderIds.length} 笔'
              : _unlinking
              ? '已清空关联订单'
              : '未选择订单',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          '合计 ${DateFormatter.formatAmount(totalAmount)}',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
    if (!pin) return summary;
    final confirm = HyperAction(
      onPressed: _canConfirm ? _confirmSelection : null,
      child: Text(_confirmLabel),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth <
            MediaQuery.textScalerOf(context).scale(16) * 14 + 32) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [summary, const SizedBox(height: 10), confirm],
          );
        }
        return Row(
          children: [
            Expanded(child: summary),
            const SizedBox(width: 10),
            confirm,
          ],
        );
      },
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
