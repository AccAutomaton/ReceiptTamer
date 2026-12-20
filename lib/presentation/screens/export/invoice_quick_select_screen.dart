import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/screens/export/export_attachment_issues.dart';
import 'package:receipt_tamer/presentation/screens/export/invoice_page_dialog.dart';
import 'package:receipt_tamer/presentation/screens/export/quick_export_review.dart';
import 'package:receipt_tamer/presentation/screens/export/quick_export_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';

import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/services/invoice_export_service.dart';
import 'package:receipt_tamer/data/services/invoice_page_plan.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/receipt_selection_row.dart';
import 'package:receipt_tamer/presentation/widgets/common/date_range_picker.dart';
import 'package:receipt_tamer/presentation/screens/export/saved_files_screen.dart';
import 'package:receipt_tamer/presentation/utils/persistent_selection.dart';

/// Order relation filter enum for invoice export
/// 用于发票导出的订单关联筛选
enum OrderRelationFilter {
  all, // 全部
  withOrder, // 已关联订单
  withoutOrder, // 未关联订单
}

/// Invoice quick select screen - for quick export of invoice PDF
/// User directly selects invoices instead of orders
class InvoiceQuickSelectScreen extends ConsumerStatefulWidget {
  const InvoiceQuickSelectScreen({super.key});

  @override
  ConsumerState<InvoiceQuickSelectScreen> createState() =>
      _InvoiceQuickSelectScreenState();
}

class _InvoiceQuickSelectScreenState
    extends ConsumerState<InvoiceQuickSelectScreen> {
  int _generation = LedgerCoordinator.generation;
  int _loadedRevision = LedgerCoordinator.revision;
  final PersistentSelection<Invoice> _selection = PersistentSelection<Invoice>(
    (invoice) => invoice.id,
  );
  List<Invoice> _invoices = [];
  int _totalInvoiceCount = 0; // 全部筛选下的发票数量（用于已选计数分母）
  Map<int, int> _invoiceOrderCounts = {}; // invoiceId -> order count
  bool _isLoading = true;
  bool _isExporting = false;
  bool _loadFailed = false;
  int _loadRequestId = 0;

  // Filter state
  OrderRelationFilter _orderRelationFilter = OrderRelationFilter.all;
  DateTime? _startDate;
  DateTime? _endDate;
  String _searchKeyword = '';
  final _searchController = TextEditingController();

  // Export options
  bool _showTimeLabel = false; // Show time label on invoices (默认不标注)
  String? _remarkContent;

  @override
  void initState() {
    super.initState();
    LedgerCoordinator.changed.addListener(_ledgerChanged);
    // 独立发票导出默认查看全部发票；日期在这里仅是可选筛选。
    _loadInvoices();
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
    _loadInvoices();
  }

  Future<void> _loadInvoices() async {
    final revision = LedgerCoordinator.revision;
    final requestId = ++_loadRequestId;
    setState(() {
      _isLoading = true;
      _loadFailed = false;
    });

    try {
      final repository = ref.read(invoiceRepositoryProvider);
      final fresh = revision != _loadedRevision && _selection.isNotEmpty
          ? await _selection.resolve(repository.getByIds)
          : null;
      if (!mounted || requestId != _loadRequestId) return;
      final relationFilter =
          _orderRelationFilter == OrderRelationFilter.withOrder
          ? true
          : _orderRelationFilter == OrderRelationFilter.withoutOrder
          ? false
          : null;
      final invoices = await repository.search(
        startDate: _startDate,
        endDate: _endDate,
        hasLinkedOrder: relationFilter,
      );

      // Apply keyword filter if any
      var filteredInvoices = invoices;
      if (_searchKeyword.isNotEmpty) {
        filteredInvoices = invoices.where((invoice) {
          final sellerName = invoice.sellerName.toLowerCase();
          final invoiceNumber = invoice.invoiceNumber.toLowerCase();
          final keyword = _searchKeyword.toLowerCase();
          return sellerName.contains(keyword) ||
              invoiceNumber.contains(keyword);
        }).toList();
      }

      final totalCount = relationFilter == null
          ? invoices.length
          : (await repository.search(
              startDate: _startDate,
              endDate: _endDate,
            )).length;

      final invoiceIds = filteredInvoices
          .map((invoice) => invoice.id)
          .whereType<int>()
          .toList();
      final invoiceOrderCounts = await repository.getOrderCountsForInvoices(
        invoiceIds,
      );

      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _invoices = filteredInvoices;
          _loadedRevision = revision;
          if (fresh != null) _selection.refreshSnapshot(fresh);
          _selection.refreshVisible(filteredInvoices);
          _invoiceOrderCounts = invoiceOrderCounts;
          _totalInvoiceCount = totalCount;
          _isLoading = false;
        });
      }
    } catch (e, stackTrace) {
      if (mounted && requestId == _loadRequestId) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
        });
        logService.e(LogConfig.moduleUi, '加载发票失败', e, stackTrace);
      }
    }
  }

  void _toggleSelection(Invoice invoice) {
    final invoiceId = invoice.id;
    if (invoiceId == null) return;
    setState(() {
      _selection.toggle(invoice);
    });
  }

  void _selectAll() {
    setState(() {
      _selection.selectVisible(_invoices);
    });
  }

  void _clearSelection() {
    setState(() {
      _selection.clear();
    });
  }

  void _invertSelection() {
    setState(() {
      _selection.invertVisible(_invoices);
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
      _loadInvoices();
    }
  }

  void _clearDateFilter() {
    setState(() {
      _startDate = null;
      _endDate = null;
    });
    _loadInvoices();
  }

  void _onSearchChanged(String value) {
    _searchKeyword = value;
    _loadInvoices();
  }

  Future<void> _openDetail(int? id) async {
    if (id == null || id <= 0) return;
    await context.push('/invoices/$id');
  }

  Future<void> _confirmAndExport() async {
    if (_isExporting || _isLoading || _loadFailed) return;
    if (_selection.isEmpty) {
      AppNotice.warning(
        context,
        '请先选择发票',
        duration: const Duration(seconds: 4),
      );
      return;
    }

    setState(() => _isExporting = true);
    try {
      final revision = _loadedRevision;
      final generation = _generation;
      final items = await LedgerCoordinator.run(
        _prepareInvoices,
        generation: generation,
        revision: revision,
      );
      if (!mounted) return;
      if (items.isEmpty) {
        setState(() => _isExporting = false);
        AppNotice.warning(context, '没有可导出的发票');
        return;
      }
      final pages = await chooseInvoicePages(
        context,
        items.map((item) => item.invoice),
        revision: revision,
      );
      if (!mounted) return;
      if (pages == null) {
        setState(() => _isExporting = false);
        return;
      }
      final result = await LedgerCoordinator.run(
        () => _savePdf(items, pages),
        generation: generation,
        revision: revision,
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
      logService.e(LogConfig.moduleFile, '发票PDF导出失败', e, stackTrace);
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
        LedgerChanged() => '账本已更新，请返回后重新选择',
        _ => '发票导出失败，请重试',
      }, duration: const Duration(seconds: 4));
    }
  }

  Future<List<InvoiceExportItem>> _prepareInvoices() async {
    if (!mounted) return const [];
    // Resolve by ID instead of intersecting with the currently visible
    // filter. Hidden selections remain part of the export.
    final selectedInvoices = await _selection.resolve(
      ref.read(invoiceRepositoryProvider).getByIds,
    );
    if (selectedInvoices.length != _selection.length) {
      throw const LedgerChanged();
    }

    // Prepare invoice export items
    final items = await InvoiceExportService.prepareInvoiceExportItems(
      invoices: selectedInvoices,
      getOrderIdsForInvoice: ref
          .read(invoiceRepositoryProvider)
          .getOrderIdsForInvoice,
      getOrderById: ref.read(orderRepositoryProvider).getById,
      remark: _remarkContent,
    );

    final validation = await InvoiceExportService.validateAttachments(
      items: items,
      getFilePath: (path) => path,
    );
    if (validation.hasUnavailableItems) {
      throw InvoiceAttachmentUnavailableException(
        validation.unavailableItems.map((item) => item.invoice).toList(),
      );
    }

    return items;
  }

  Future<({String? savedPath, String dateDir})?> _savePdf(
    List<InvoiceExportItem> items,
    InvoicePagePlan pages,
  ) async {
    if (!mounted) return null;
    String? tempPath;
    try {
      // Generate PDF to temp directory
      final now = DateTime.now();
      final tempDir = await getTemporaryDirectory();
      final timestamp = DateFormatter.formatStorageWithTime(now);
      final workingPath = '${tempDir.path}/发票_$timestamp.pdf';
      tempPath = workingPath;

      await InvoiceExportService.generateInvoicePdf(
        items: items,
        pagePlan: pages,
        outputPath: workingPath,
        getFilePath: (path) => path,
        showTimeLabel: _showTimeLabel,
        showRemark: _remarkContent != null,
      );

      // Copy to download directory
      final dateDir =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final fileService = FileService();
      final savedPath = await fileService.copyToDownloadDirectory(
        workingPath,
        subDir: 'materials/$dateDir',
      );

      logService.i(LogConfig.moduleFile, '发票PDF已保存: $savedPath');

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
        _orderRelationFilter != OrderRelationFilter.all;
    final hidden = _selection.isEmpty
        ? 0
        : _selection.length -
              _invoices.where((e) => _selection.containsId(e.id)).length;
    return QuickExportView(
      material: '发票',
      filters: QuickExportFilters<OrderRelationFilter>(
        searchController: _searchController,
        hint: '销售方或发票号',
        onSearch: _onSearchChanged,
        choices: QuickExportView.splitLayout(context)
            ? const {
                OrderRelationFilter.all: '全部',
                OrderRelationFilter.withOrder: '已关联',
                OrderRelationFilter.withoutOrder: '未关联',
              }
            : const {
                OrderRelationFilter.all: '全部',
                OrderRelationFilter.withOrder: '已关联订单',
                OrderRelationFilter.withoutOrder: '未关联订单',
              },
        filter: _orderRelationFilter,
        onFilter: (next) {
          setState(() => _orderRelationFilter = next);
          _loadInvoices();
        },
        start: _startDate,
        end: _endDate,
        pickDates: _showDateRangePicker,
        clearDates: _clearDateFilter,
      ),
      failed: _loadFailed,
      recordName: '发票',
      filtered: filtered,
      onRetry: _loadInvoices,
      onReset: () {
        _searchController.clear();
        _searchKeyword = '';
        _startDate = _endDate = null;
        _orderRelationFilter = OrderRelationFilter.all;
        _loadInvoices();
      },
      onAdd: () async {
        await context.push('/invoices/new');
      },
      loading: _isLoading,
      exporting: _isExporting,
      selection: (
        total: _totalInvoiceCount,
        count: _selection.length,
        unit: '张',
        hidden: hidden,
        amount: _selection.sum((e) => e.totalAmount),
      ),
      onSelectAll: _selectAll,
      onInvert: _invertSelection,
      onClear: _clearSelection,
      onReview: _reviewSelection,
      remark: _remarkContent,
      onRemark: (next) => setState(() => _remarkContent = next),
      showTime: _showTimeLabel,
      onToggleTime: () => setState(() => _showTimeLabel = !_showTimeLabel),
      onExport: _confirmAndExport,
      itemCount: _invoices.length,
      itemBuilder: (context, index) => _row(_invoices[index]),
    );
  }

  Future<void> _reviewSelection() async {
    final id = await reviewQuickExport(
      context,
      name: '发票',
      unit: '张',
      selection: _selection,
      visible: _invoices.map((item) => item.id).toSet(),
      amount: (item) => item.totalAmount,
      toggle: _toggleSelection,
      row: (item, hidden, select, details) =>
          _row(item, hidden: hidden, select: select, details: details),
    );
    if (mounted && id != null) await _openDetail(id);
  }

  Widget _row(
    Invoice item, {
    bool hidden = false,
    VoidCallback? select,
    VoidCallback? details,
  }) {
    final id = item.id;
    final rawDate = item.invoiceDate;
    final parsed = DateTime.tryParse(rawDate ?? '');
    final date = parsed == null
        ? rawDate ?? '-'
        : DateFormatter.formatDisplay(parsed);
    final count = _invoiceOrderCounts[id] ?? 0;
    return ReceiptSelectionRow(
      compact: QuickExportView.splitLayout(context),
      name: item.sellerName.isEmpty ? '未命名店铺' : item.sellerName,
      number: item.invoiceNumber,
      date: date,
      amount: item.totalAmount,
      relation: hidden
          ? '筛选外'
          : count > 0
          ? '已关联 $count 笔订单'
          : '未关联订单',
      selected: _selection.containsId(id),
      onSelect: id == null ? null : select ?? () => _toggleSelection(item),
      detailsLabel: '查看发票详情',
      onDetails: details ?? () => _openDetail(id),
    );
  }
}
