import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/log_config.dart';
import '../../core/services/log_service.dart';
import '../../data/models/order.dart';
import '../../data/models/invoice.dart';
import '../../data/services/cleanup_service.dart';
import '../../data/repositories/order_repository.dart';
import '../../data/repositories/invoice_repository.dart';
import 'invoice_provider.dart' as invoice_providers;
import '../../data/services/ledger_coordinator.dart';
import 'ledger_data_revision_provider.dart';
import 'order_provider.dart' as order_providers;

/// Cleanup mode selection
enum CleanupMode { orders, invoices }

/// State for cleanup operations
class CleanupState {
  final CleanupMode mode;
  final DateTime? startDate;
  final DateTime? endDate;
  final Set<int> selectedIds; // User directly selected IDs
  final Set<int> cascadeIds; // Auto-selected via cascade
  final bool deleteRelatedItems; // Delete invoices when orders, or vice versa
  final bool isLoading;
  final bool isDeleting;
  final String? errorMessage;
  final String? refreshWarningMessage;
  final List<Order> availableOrders;
  final List<Invoice> availableInvoices;
  final Map<int, int> orderInvoiceCount; // orderId -> invoice count
  final Map<int, int> invoiceOrderCount; // invoiceId -> order count
  final Map<int, Order> cascadeOrders; // Includes hidden cascade orders
  final Map<int, Invoice> cascadeInvoices; // Includes hidden cascade invoices

  const CleanupState({
    this.mode = CleanupMode.orders,
    this.startDate,
    this.endDate,
    Set<int>? selectedIds,
    Set<int>? cascadeIds,
    this.deleteRelatedItems = false,
    this.isLoading = false,
    this.isDeleting = false,
    this.errorMessage,
    this.refreshWarningMessage,
    this.availableOrders = const [],
    this.availableInvoices = const [],
    Map<int, int>? orderInvoiceCount,
    Map<int, int>? invoiceOrderCount,
    Map<int, Order>? cascadeOrders,
    Map<int, Invoice>? cascadeInvoices,
  }) : selectedIds = selectedIds ?? const {},
       cascadeIds = cascadeIds ?? const {},
       orderInvoiceCount = orderInvoiceCount ?? const {},
       invoiceOrderCount = invoiceOrderCount ?? const {},
       cascadeOrders = cascadeOrders ?? const {},
       cascadeInvoices = cascadeInvoices ?? const {};

  CleanupState copyWith({
    CleanupMode? mode,
    DateTime? startDate,
    DateTime? endDate,
    Set<int>? selectedIds,
    Set<int>? cascadeIds,
    bool? deleteRelatedItems,
    bool? isLoading,
    bool? isDeleting,
    String? errorMessage,
    String? refreshWarningMessage,
    List<Order>? availableOrders,
    List<Invoice>? availableInvoices,
    Map<int, int>? orderInvoiceCount,
    Map<int, int>? invoiceOrderCount,
    Map<int, Order>? cascadeOrders,
    Map<int, Invoice>? cascadeInvoices,
    bool clearDateRange = false,
    bool clearError = false,
    bool clearRefreshWarning = false,
  }) {
    return CleanupState(
      mode: mode ?? this.mode,
      startDate: clearDateRange ? null : (startDate ?? this.startDate),
      endDate: clearDateRange ? null : (endDate ?? this.endDate),
      selectedIds: selectedIds ?? this.selectedIds,
      cascadeIds: cascadeIds ?? this.cascadeIds,
      deleteRelatedItems: deleteRelatedItems ?? this.deleteRelatedItems,
      isLoading: isLoading ?? this.isLoading,
      isDeleting: isDeleting ?? this.isDeleting,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      refreshWarningMessage: clearRefreshWarning
          ? null
          : (refreshWarningMessage ?? this.refreshWarningMessage),
      availableOrders: availableOrders ?? this.availableOrders,
      availableInvoices: availableInvoices ?? this.availableInvoices,
      orderInvoiceCount: orderInvoiceCount ?? this.orderInvoiceCount,
      invoiceOrderCount: invoiceOrderCount ?? this.invoiceOrderCount,
      cascadeOrders: cascadeOrders ?? this.cascadeOrders,
      cascadeInvoices: cascadeInvoices ?? this.cascadeInvoices,
    );
  }

  /// Get total selected count (including cascade)
  int get totalSelectedCount => allSelectedIds.length;

  /// Check if an ID is selected (directly or cascade)
  bool isSelected(int id) =>
      selectedIds.contains(id) || cascadeIds.contains(id);

  /// Check if an ID is cascade selected
  bool isCascadeSelected(int id) => cascadeIds.contains(id);

  /// Get all selected IDs (including cascade)
  Set<int> get allSelectedIds => {...selectedIds, ...cascadeIds};

  Set<int> get visibleIds {
    if (mode == CleanupMode.orders) {
      return availableOrders.map((item) => item.id).whereType<int>().toSet();
    }
    return availableInvoices.map((item) => item.id).whereType<int>().toSet();
  }

  /// IDs explicitly selected from the currently visible filter result.
  Set<int> get visibleSelectedIds => selectedIds.intersection(visibleIds);

  int get hiddenCascadeCount => cascadeIds.difference(visibleIds).length;

  /// Full amount of every item that will be deleted, including hidden cascades.
  double get selectedTotalAmount {
    if (mode == CleanupMode.orders) {
      final items = <int, Order>{
        for (final item in availableOrders)
          if (item.id != null) item.id!: item,
        ...cascadeOrders,
      };
      return allSelectedIds.fold<double>(
        0,
        (sum, id) => sum + (items[id]?.amount ?? 0),
      );
    }

    final items = <int, Invoice>{
      for (final item in availableInvoices)
        if (item.id != null) item.id!: item,
      ...cascadeInvoices,
    };
    return allSelectedIds.fold<double>(
      0,
      (sum, id) => sum + (items[id]?.totalAmount ?? 0),
    );
  }
}

typedef RelatedRecords = ({List<Order> orders, List<Invoice> invoices});

/// Cleanup state notifier
class CleanupNotifier extends Notifier<CleanupState> {
  int _loadRequest = 0;
  int _previewRevision = LedgerCoordinator.revision;
  int _cascadeRequest = 0;

  @override
  CleanupState build() {
    return const CleanupState();
  }

  CleanupService get _cleanupService => ref.read(cleanupServiceProvider);
  OrderRepository get _orderRepository => ref.read(orderRepositoryProvider);
  InvoiceRepository get _invoiceRepository =>
      ref.read(invoiceRepositoryProvider);

  /// Set cleanup mode
  void setMode(CleanupMode mode) {
    if (state.isDeleting) return;
    _loadRequest++;
    _cascadeRequest++;
    state = CleanupState(mode: mode);
  }

  Future<void> setDateRange(DateTime? startDate, DateTime? endDate) async {
    if (state.isDeleting) return;
    state = state.copyWith(
      startDate: startDate,
      endDate: endDate,
      clearDateRange: startDate == null || endDate == null,
    );
    await _loadAvailableItems();
  }

  Future<void> clearDateRange() => setDateRange(null, null);

  Future<void> loadAvailableItems() async {
    if (!state.isDeleting) await _loadAvailableItems();
  }

  Future<void> _loadAvailableItems() async {
    final request = ++_loadRequest;
    final revision = LedgerCoordinator.revision;
    _cascadeRequest++;
    final mode = state.mode;
    final start = state.startDate;
    final end = state.endDate;
    // A failed refresh must never leave an earlier scope selectable.
    state = CleanupState(
      mode: mode,
      startDate: start,
      endDate: end,
      deleteRelatedItems: state.deleteRelatedItems,
      isDeleting: state.isDeleting,
      isLoading: true,
    );
    try {
      final loaded = await LedgerCoordinator.run(() async {
        if (mode == CleanupMode.orders) {
          final repo = _orderRepository;
          final orders = start != null && end != null
              ? await repo.getByDateRange(start, end)
              : await repo.getAll();
          final counts = await repo.getInvoiceCountsForOrders(
            orders.map((item) => item.id).whereType<int>().toList(),
          );
          return state.copyWith(
            availableOrders: orders,
            orderInvoiceCount: counts,
            isLoading: false,
          );
        }
        final repo = _invoiceRepository;
        final invoices = start != null && end != null
            ? await repo.getByDateRange(start, end)
            : await repo.getAll();
        final counts = await repo.getOrderCountsForInvoices(
          invoices.map((item) => item.id).whereType<int>().toList(),
        );
        return state.copyWith(
          availableInvoices: invoices,
          invoiceOrderCount: counts,
          isLoading: false,
        );
      }, revision: revision);
      if (request != _loadRequest) return;
      if (revision != LedgerCoordinator.revision) throw const LedgerChanged();
      _previewRevision = revision;
      state = loaded;
    } catch (e, trace) {
      if (request != _loadRequest) return;
      logService.e(LogConfig.moduleUi, '读取清理列表失败', e, trace);
      state = state.copyWith(
        isLoading: false,
        errorMessage: e is LedgerChanged ? e.toString() : '无法读取清理列表，请重试',
      );
    }
  }

  Future<void> toggleDeleteRelatedItems() async {
    await _select(state.visibleSelectedIds, related: !state.deleteRelatedItems);
  }

  Future<String?> toggleSelection(int id) async {
    if (!state.visibleIds.contains(id)) return null;
    final selected = state.visibleSelectedIds;
    if (!state.isSelected(id)) return _select({...selected, id});
    return _select(selected, removeGroupOf: id);
  }

  Future<String?> selectAll() => _select(state.visibleIds);
  Future<String?> invertSelection() =>
      _select(state.visibleIds.difference(state.allSelectedIds));

  Future<Set<int>> _cascade(CleanupMode mode, Set<int> roots) async {
    if (roots.isEmpty) return {};
    return mode == CleanupMode.orders
        ? _cleanupService.calculateCascadeOrders(
            selectedOrderIds: roots,
            deleteInvoices: true,
          )
        : _cleanupService.calculateCascadeInvoices(
            selectedInvoiceIds: roots,
            deleteOrders: true,
          );
  }

  // Publish roots, the one-hop cascade and its amounts together. A deselected
  // group may overlap another root, so recalculate from the remaining roots.
  Future<String?> _select(
    Set<int> roots, {
    bool? related,
    int? removeGroupOf,
  }) async {
    final before = state;
    if (before.isLoading || before.isDeleting || before.errorMessage != null) {
      return null;
    }
    final cascade = related ?? before.deleteRelatedItems;
    final request = ++_cascadeRequest;
    try {
      final next = await LedgerCoordinator.run(() async {
        if (removeGroupOf != null) {
          roots.remove(removeGroupOf);
          if (cascade && roots.isNotEmpty) {
            roots.removeAll(await _cascade(before.mode, {removeGroupOf}));
          }
        }
        final extra = cascade
            ? (await _cascade(before.mode, roots)).difference(roots)
            : <int>{};
        final orders = <int, Order>{};
        final invoices = <int, Invoice>{};
        if (extra.isNotEmpty) {
          final missing = extra.difference(before.visibleIds).toList();
          if (before.mode == CleanupMode.orders) {
            for (final item in before.availableOrders) {
              if (extra.contains(item.id)) orders[item.id!] = item;
            }
            if (missing.isNotEmpty) {
              for (final item in await _orderRepository.getByIds(missing)) {
                orders[item.id!] = item;
              }
            }
          } else {
            for (final item in before.availableInvoices) {
              if (extra.contains(item.id)) invoices[item.id!] = item;
            }
            if (missing.isNotEmpty) {
              for (final item in await _invoiceRepository.getByIds(missing)) {
                invoices[item.id!] = item;
              }
            }
          }
          if (orders.length + invoices.length != extra.length) {
            throw const LedgerChanged();
          }
        }
        return before.copyWith(
          deleteRelatedItems: cascade,
          selectedIds: roots,
          cascadeIds: extra,
          cascadeOrders: orders,
          cascadeInvoices: invoices,
        );
      }, revision: _previewRevision);
      if (request != _cascadeRequest || !identical(state, before)) return null;
      state = next;
      if (removeGroupOf != null) {
        final removed = before.totalSelectedCount - next.totalSelectedCount - 1;
        return removed > 0 ? '已一并取消勾选 $removed 条关联记录' : null;
      }
      if (next.cascadeIds.isEmpty) return null;
      final hidden = next.hiddenCascadeCount;
      final hiddenMessage = hidden > 0 ? '，其中 $hidden 条在当前筛选范围外' : '';
      return '有 ${next.cascadeIds.length} 条数据被一并勾选$hiddenMessage';
    } catch (e, trace) {
      if (request != _cascadeRequest || !identical(state, before)) return null;
      logService.e(LogConfig.moduleUi, '核对清理范围失败', e, trace);
      state = state.copyWith(
        errorMessage: e is LedgerChanged ? e.toString() : '无法核对关联记录，请重新加载',
      );
      return null;
    }
  }

  /// The same linked records are either removed or kept and unlinked.
  Future<RelatedRecords> reviewRelated() {
    final before = state;
    final selected = before.allSelectedIds.toList();
    return LedgerCoordinator.run(() async {
      if (before.mode == CleanupMode.orders) {
        final links = await _orderRepository.getInvoiceIdsForOrders(selected);
        final ids = links.values.expand((items) => items).toSet();
        final invoices = await _invoiceRepository.getByIds(ids.toList());
        if (invoices.length != ids.length) throw const LedgerChanged();
        return (orders: const <Order>[], invoices: invoices);
      }
      final links = await _invoiceRepository.getOrderIdsForInvoices(selected);
      final ids = links.values.expand((items) => items).toSet();
      final orders = await _orderRepository.getByIds(ids.toList());
      if (orders.length != ids.length) throw const LedgerChanged();
      return (orders: orders, invoices: const <Invoice>[]);
    }, revision: _previewRevision);
  }

  Future<CleanupResult?> executeCleanup() async {
    if (state.isLoading ||
        state.isDeleting ||
        state.errorMessage != null ||
        state.visibleSelectedIds.isEmpty) {
      return null;
    }

    // CleanupService calculates the disclosed one-hop cascade itself. Passing
    // the already-expanded IDs back as roots would calculate a second cascade
    // and could delete records that were never shown in the confirmation UI.
    final selectedIds = Set<int>.of(state.visibleSelectedIds);

    state = state.copyWith(
      isDeleting: true,
      clearError: true,
      clearRefreshWarning: true,
    );

    late final CleanupResult result;
    try {
      final removeOrders = state.mode == CleanupMode.orders;
      final related = state.deleteRelatedItems;
      result = await LedgerCoordinator.run(
        () => removeOrders
            ? _cleanupService.deleteOrders(
                orderIds: selectedIds,
                deleteInvoices: related,
              )
            : _cleanupService.deleteInvoices(
                invoiceIds: selectedIds,
                deleteOrders: related,
              ),
        revision: _previewRevision,
      );
    } catch (e, trace) {
      logService.e(LogConfig.moduleUi, '删除所选单据失败', e, trace);
      state = state.copyWith(
        isDeleting: false,
        errorMessage: e is LedgerChanged ? e.toString() : '删除失败，未更改记录',
      );
      return null;
    }

    // The destructive transaction already succeeded. From this point onward,
    // refresh failures must not turn the real deletion result into a failure.
    if (result.ordersDeleted > 0 || result.invoicesDeleted > 0) {
      ref.read(ledgerDataRevisionProvider.notifier).markChanged();
    }
    state = state.copyWith(
      selectedIds: {},
      cascadeIds: {},
      cascadeOrders: {},
      cascadeInvoices: {},
      clearError: true,
    );
    final refreshWarning = await _refreshAfterSuccessfulCleanup();
    state = state.copyWith(
      isDeleting: false,
      refreshWarningMessage: refreshWarning,
      clearRefreshWarning: refreshWarning == null,
      clearError: true,
    );
    return result;
  }

  /// Retry only the post-delete UI refresh. It never repeats deletion.
  Future<void> retryRefreshAfterCleanup() async {
    if (state.isLoading || state.isDeleting) return;
    state = state.copyWith(clearError: true, clearRefreshWarning: true);
    final refreshWarning = await _refreshAfterSuccessfulCleanup();
    state = state.copyWith(
      refreshWarningMessage: refreshWarning,
      clearRefreshWarning: refreshWarning == null,
      clearError: true,
    );
  }

  Future<String?> _refreshAfterSuccessfulCleanup() async {
    final issues = <String>[];

    // _loadAvailableItems reports its own error in state so ordinary loading
    // screens still work. Convert that error to a non-destructive warning here.
    await _loadAvailableItems();
    final cleanupListError = state.errorMessage;
    if (cleanupListError != null) {
      issues.add('清理列表刷新失败：$cleanupListError');
      state = state.copyWith(clearError: true);
    }

    try {
      await _refreshMainDataProviders();
    } catch (e, trace) {
      logService.e(LogConfig.moduleUi, '清理后刷新主列表失败', e, trace);
      issues.add('主列表刷新失败');
    }

    // Counts should always be invalidated even when one list refresh failed.
    ref.invalidate(orderCountProvider);
    ref.invalidate(invoiceCountProvider);

    if (issues.isEmpty) return null;
    return '清理已完成，但数据刷新失败。请重试刷新。\n${issues.join('\n')}';
  }

  Future<void> _refreshMainDataProviders() async {
    final currentInvoiceFilter = ref
        .read(invoice_providers.invoiceProvider)
        .filterOrderId;

    await Future.wait([
      ref
          .read(order_providers.orderProvider.notifier)
          .loadOrders(refresh: true),
      ref
          .read(invoice_providers.invoiceProvider.notifier)
          .loadInvoices(refresh: true, filterOrderId: currentInvoiceFilter),
    ]);

    ref.invalidate(order_providers.orderCountProvider);
    ref.invalidate(order_providers.todayOrderCountProvider);
    ref.invalidate(order_providers.totalOrderAmountProvider);
    ref.invalidate(order_providers.orderByIdProvider);

    ref.invalidate(invoice_providers.invoiceCountProvider);
    ref.invalidate(invoice_providers.todayInvoiceCountProvider);
    ref.invalidate(invoice_providers.totalInvoiceAmountProvider);
    ref.invalidate(invoice_providers.invoiceByIdProvider);
    ref.invalidate(invoice_providers.invoicesByOrderIdProvider);
    ref.invalidate(invoice_providers.invoiceCountByOrderIdProvider);
  }

  /// Clear error
  void clearError() {
    state = state.copyWith(clearError: true);
  }

  /// Get item relation count
  int getRelationCount(int id) {
    if (state.mode == CleanupMode.orders) {
      return state.orderInvoiceCount[id] ?? 0;
    } else {
      return state.invoiceOrderCount[id] ?? 0;
    }
  }

  Future<int> getRelatedInvoiceCount() async =>
      state.deleteRelatedItems ? (await reviewRelated()).invoices.length : 0;

  Future<int> getRelatedOrderCount() async =>
      state.deleteRelatedItems ? (await reviewRelated()).orders.length : 0;
}

/// Provider for CleanupService
final cleanupServiceProvider = Provider<CleanupService>((ref) {
  return CleanupService();
});

/// Provider for OrderRepository
final orderRepositoryProvider = Provider<OrderRepository>((ref) {
  return OrderRepository();
});

/// Provider for InvoiceRepository
final invoiceRepositoryProvider = Provider<InvoiceRepository>((ref) {
  return InvoiceRepository();
});

/// Provider for order count
final orderCountProvider = FutureProvider<int>((ref) async {
  final repository = ref.watch(orderRepositoryProvider);
  return await repository.getCount();
});

/// Provider for invoice count
final invoiceCountProvider = FutureProvider<int>((ref) async {
  final repository = ref.watch(invoiceRepositoryProvider);
  return await repository.getCount();
});

/// Provider for CleanupNotifier
final cleanupProvider = NotifierProvider<CleanupNotifier, CleanupState>(() {
  return CleanupNotifier();
});
