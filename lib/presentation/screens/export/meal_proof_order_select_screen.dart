import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/screens/export/export_attachment_issues.dart';
import 'package:receipt_tamer/presentation/screens/export/quick_export_review.dart';
import 'package:receipt_tamer/presentation/screens/export/quick_export_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';

import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/meal_proof_export_service.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/invoice_proration_util.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_selection_row.dart';
import 'package:receipt_tamer/presentation/widgets/common/date_range_picker.dart';
import 'package:receipt_tamer/presentation/screens/export/saved_files_screen.dart';
import 'package:receipt_tamer/presentation/utils/persistent_selection.dart';

/// Invoice relation filter enum for local use
enum InvoiceRelationFilter {
  all, // 全部
  withoutInvoice, // 未关联发票
  withInvoice, // 已关联发票
}

/// Meal proof order select screen - for quick export of meal proof PDF
/// User directly selects orders instead of invoices
class MealProofOrderSelectScreen extends ConsumerStatefulWidget {
  const MealProofOrderSelectScreen({super.key, this.initialRange});
  final LedgerDateRange? initialRange;

  @override
  ConsumerState<MealProofOrderSelectScreen> createState() =>
      _MealProofOrderSelectScreenState();
}

class _MealProofOrderSelectScreenState
    extends ConsumerState<MealProofOrderSelectScreen> {
  int _generation = LedgerCoordinator.generation;
  int _loadedRevision = LedgerCoordinator.revision;
  final PersistentSelection<Order> _selection = PersistentSelection<Order>(
    (order) => order.id,
  );
  List<Order> _orders = [];
  int _totalOrderCount = 0; // 全部筛选下的订单数量（用于已选计数分母）
  bool _isLoading = true;
  bool _isExporting = false;
  bool _loadFailed = false;
  int _loadRequestId = 0;

  // Filter state
  InvoiceRelationFilter _relationFilter = InvoiceRelationFilter.all;
  DateTime? _startDate;
  DateTime? _endDate;
  String _searchKeyword = '';
  final _searchController = TextEditingController();

  // Remark state
  String? _remarkContent;

  @override
  void initState() {
    super.initState();
    LedgerCoordinator.changed.addListener(_ledgerChanged);
    _startDate = widget.initialRange?.startDate;
    _endDate = widget.initialRange?.endDate;
    _loadOrders();
  }

  @override
  void dispose() {
    LedgerCoordinator.changed.removeListener(_ledgerChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _ledgerChanged() {
    if (_generation != LedgerCoordinator.generation) {
      _generation = LedgerCoordinator.generation;
      _selection.clear();
      _remarkContent = null;
    }
    _loadOrders();
  }

  Future<void> _loadOrders() async {
    final revision = LedgerCoordinator.revision;
    final requestId = ++_loadRequestId;
    setState(() {
      _isLoading = true;
      _loadFailed = false;
    });

    try {
      final repository = ref.read(orderRepositoryProvider);
      final fresh = revision != _loadedRevision && _selection.isNotEmpty
          ? await _selection.resolve(repository.getByIds)
          : null;
      if (!mounted || requestId != _loadRequestId) return;
      final orders = await repository.searchWithInvoiceRelation(
        keyword: _searchKeyword.isNotEmpty ? _searchKeyword : null,
        startDate: _startDate,
        endDate: _endDate,
        hasInvoice: _relationFilter == InvoiceRelationFilter.withInvoice
            ? true
            : _relationFilter == InvoiceRelationFilter.withoutInvoice
            ? false
            : null,
      );

      final totalCount =
          _relationFilter == InvoiceRelationFilter.all && _searchKeyword.isEmpty
          ? orders.length
          : (await repository.searchWithInvoiceRelation(
              startDate: _startDate,
              endDate: _endDate,
            )).length;

      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _orders = orders;
          _loadedRevision = revision;
          if (fresh != null) _selection.refreshSnapshot(fresh);
          _selection.refreshVisible(orders);
          _totalOrderCount = totalCount;
          _isLoading = false;
        });
      }
    } catch (e, stackTrace) {
      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
        });
        logService.e(LogConfig.moduleUi, '加载订单失败', e, stackTrace);
      }
    }
  }

  void _toggleSelection(Order order) {
    final orderId = order.id;
    if (orderId == null) return;
    setState(() {
      _selection.toggle(order);
    });
  }

  void _selectAll() {
    setState(() {
      _selection.selectVisible(_orders);
    });
  }

  void _clearSelection() {
    setState(() {
      _selection.clear();
    });
  }

  void _invertSelection() {
    setState(() {
      _selection.invertVisible(_orders);
    });
  }

  void _showDateRangePicker() async {
    final result = await LedgerRangePicker.dates(
      context,
      initialStartDate: _startDate,
      initialEndDate: _endDate,
    );

    if (result != null && mounted) {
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

  Future<void> _openDetail(int? id) async {
    if (id == null || id <= 0) return;
    await context.push('/orders/$id');
  }

  Future<void> _confirmAndExport() async {
    if (_isExporting || _isLoading || _loadFailed) return;
    if (_selection.isEmpty) {
      AppNotice.warning(
        context,
        '请先选择订单',
        duration: const Duration(seconds: 4),
      );
      return;
    }

    setState(() => _isExporting = true);
    try {
      final result = await LedgerCoordinator.run(
        _savePdf,
        generation: _generation,
        revision: _loadedRevision,
      );
      if (result == null) return;
      final (:savedPath, :dateDir) = result;
      if (mounted) {
        setState(() => _isExporting = false);

        // Navigate to saved files screen to show exported file
        if (savedPath != null) {
          final navigator = Navigator.of(context);
          final navigationContext = navigator.overlay!.context;
          navigator.pop();
          if (!navigationContext.mounted) return;
          await showSavedFilesScreen(
            navigationContext,
            initialSubDir: 'materials/$dateDir',
          );
        } else {
          AppNotice.error(
            context,
            '保存文件失败',
            duration: const Duration(seconds: 4),
          );
        }
      }
    } catch (e, stackTrace) {
      logService.e(LogConfig.moduleFile, '用餐证明PDF导出失败', e, stackTrace);
      if (!mounted) return;
      setState(() => _isExporting = false);
      final missing = ExportAttachmentIssues.from(e);
      if (missing != null && missing.items.isNotEmpty) {
        final revision = LedgerCoordinator.revision;
        final id = await chooseExportAttachment(
          context,
          missing.items,
          title: missing.title,
        );
        if (!mounted || id == null) return;
        if (_generation != LedgerCoordinator.generation ||
            revision != LedgerCoordinator.revision) {
          AppNotice.warning(context, '账本已更新，请重新核对');
          return;
        }
        await _openDetail(id);
        return;
      }
      AppNotice.error(context, switch (e) {
        InvalidProrationException() => e.toString(),
        StateError() => '订单或发票关联已变化，请返回后重新选择',
        LedgerChanged() => '账本已更新，请返回后重新选择',
        _ => '用餐证明导出失败，请重试',
      }, duration: const Duration(seconds: 4));
    }
  }

  Future<({String? savedPath, String dateDir})?> _savePdf() async {
    if (!mounted) return null;
    String? tempPath;

    try {
      // Resolve by ID so a filter cannot silently remove an already selected
      // order from the generated document.
      final selectedOrders = await _selection.resolve(
        ref.read(orderRepositoryProvider).getByIds,
      );
      if (selectedOrders.length != _selection.length) {
        throw const LedgerChanged();
      }

      // Prepare meal proof items
      final orders = ref.read(orderRepositoryProvider);
      final invoices = ref.read(invoiceRepositoryProvider);
      final items =
          await MealProofExportService.prepareMealProofItemsFromOrders(
            orders: selectedOrders,
            getInvoiceIdsForOrder: orders.getInvoiceIdsForOrder,
            getInvoiceById: invoices.getById,
            getOrderIdsForInvoice: invoices.getOrderIdsForInvoice,
            getOrderById: orders.getById,
          );

      if (!mounted) return null;

      if (items.isEmpty) {
        AppNotice.warning(
          context,
          '没有可导出的用餐证明',
          duration: const Duration(seconds: 4),
        );
        setState(() => _isExporting = false);
        return null;
      }

      // Generate PDF to temp directory
      final now = DateTime.now();
      final tempDir = await getTemporaryDirectory();
      final timestamp = DateFormatter.formatStorageWithTime(now);
      final workingPath = '${tempDir.path}/用餐证明_$timestamp.pdf';
      tempPath = workingPath;

      await MealProofExportService.generatePdf(
        items: items,
        outputPath: workingPath,
        getImagePath: (path) => path,
        remark: _remarkContent,
      );

      // Copy to download directory
      final dateDir =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final fileService = FileService();
      final savedPath = await fileService.copyToDownloadDirectory(
        workingPath,
        subDir: 'materials/$dateDir',
      );

      logService.i(LogConfig.moduleFile, '用餐证明PDF已保存: $savedPath');

      return (savedPath: savedPath, dateDir: dateDir);
    } finally {
      final workingPath = tempPath;
      if (workingPath != null) {
        try {
          final tempFile = File(workingPath);
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered =
        _searchKeyword.isNotEmpty ||
        _startDate != null ||
        _relationFilter != InvoiceRelationFilter.all;
    final hidden = _selection.isEmpty
        ? 0
        : _selection.length -
              _orders.where((e) => _selection.containsId(e.id)).length;
    return QuickExportView(
      material: '用餐证明',
      filters: QuickExportFilters<InvoiceRelationFilter>(
        searchController: _searchController,
        hint: '店铺或订单号',
        onSearch: _onSearchChanged,
        choices: const {
          InvoiceRelationFilter.all: '全部',
          InvoiceRelationFilter.withInvoice: '有发票',
          InvoiceRelationFilter.withoutInvoice: '无发票',
        },
        filter: _relationFilter,
        onFilter: (next) {
          setState(() => _relationFilter = next);
          _loadOrders();
        },
        start: _startDate,
        end: _endDate,
        pickDates: _showDateRangePicker,
        clearDates: _clearDateFilter,
      ),
      failed: _loadFailed,
      recordName: '订单',
      filtered: filtered,
      onRetry: _loadOrders,
      onReset: () {
        _searchController.clear();
        _searchKeyword = '';
        _startDate = _endDate = null;
        _relationFilter = InvoiceRelationFilter.all;
        _loadOrders();
      },
      onAdd: () async {
        await context.push('/orders/new');
      },
      loading: _isLoading,
      exporting: _isExporting,
      selection: (
        total: _totalOrderCount,
        count: _selection.length,
        unit: '笔',
        hidden: hidden,
        amount: _selection.sum((e) => e.amount),
      ),
      onSelectAll: _selectAll,
      onInvert: _invertSelection,
      onClear: _clearSelection,
      onReview: _reviewSelection,
      remark: _remarkContent,
      onRemark: (next) => setState(() => _remarkContent = next),
      onExport: _confirmAndExport,
      itemCount: _orders.length,
      itemBuilder: (context, index) => _row(_orders[index]),
    );
  }

  Future<void> _reviewSelection() async {
    final id = await reviewQuickExport(
      context,
      name: '订单',
      unit: '笔',
      selection: _selection,
      visible: _orders.map((item) => item.id).toSet(),
      amount: (item) => item.amount,
      toggle: _toggleSelection,
      row: (item, hidden, select, details) =>
          _row(item, hidden: hidden, select: select, details: details),
    );
    if (mounted && id != null) await _openDetail(id);
  }

  Widget _row(
    Order item, {
    bool hidden = false,
    VoidCallback? select,
    VoidCallback? details,
  }) {
    final id = item.id;
    final rawDate = item.orderDate;
    final parsed = DateTime.tryParse(rawDate ?? '');
    final date = parsed == null
        ? rawDate ?? '-'
        : DateFormatter.formatDisplay(parsed);
    final meal = DateFormatter.mealTimeToDisplayName(
      DateFormatter.mealTimeFromString(item.mealTime),
    );
    return ReceiptSelectionRow(
      compact: QuickExportView.splitLayout(context),
      name: item.shopName.isEmpty ? '未命名店铺' : item.shopName,
      number: item.orderNumber,
      date: '$date  $meal',
      amount: item.amount,
      relation: hidden ? '筛选外' : null,
      selected: _selection.containsId(id),
      onSelect: id == null ? null : select ?? () => _toggleSelection(item),
      detailsLabel: '查看订单详情',
      onDetails: details ?? () => _openDetail(id),
    );
  }
}
