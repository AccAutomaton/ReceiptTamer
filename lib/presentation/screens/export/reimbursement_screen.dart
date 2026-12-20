import 'dart:async';

import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_canvas.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';

import '../../../core/services/log_config.dart';
import '../../../core/services/log_service.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../data/models/invoice.dart';
import '../../../data/models/order.dart';
import '../../providers/export_provider.dart';
import '../../providers/invoice_export_provider.dart';
import '../../providers/ledger_data_revision_provider.dart';
import '../../providers/reimbursement_provider.dart';
import '../../widgets/common/app_button.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/date_range_picker.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/floating_overlay_layout.dart';
import '../../widgets/common/glass_bottom_sheet.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import '../../widgets/common/glass_surface.dart';
import '../../widgets/common/ledger_month_sheet.dart';
import 'invoice_amount_dialog.dart';
import 'saved_files_screen.dart';

enum _ReimbursementExportBasis { orders, invoices }

String _dateRangeFilterLabel(DateTime startDate, DateTime endDate) {
  final start = '${startDate.year}/${startDate.month}/${startDate.day}';
  if (DateUtils.isSameDay(startDate, endDate)) return start;
  final end = startDate.year == endDate.year
      ? '${endDate.month}/${endDate.day}'
      : '${endDate.year}/${endDate.month}/${endDate.day}';
  return '$start—$end';
}

extension on _ReimbursementExportBasis {
  String get label => switch (this) {
    _ReimbursementExportBasis.orders => '按订单导出',
    _ReimbursementExportBasis.invoices => '按发票导出',
  };

  String get selectionRule => switch (this) {
    _ReimbursementExportBasis.orders => '同票订单一并选中',
    _ReimbursementExportBasis.invoices => '关联订单自动带入',
  };

  IconData get icon => switch (this) {
    _ReimbursementExportBasis.orders => Icons.receipt_long_outlined,
    _ReimbursementExportBasis.invoices => Icons.description_outlined,
  };
}

/// Standalone links keep their own date range and selection, even if the
/// reimbursement tab is already in the navigation stack.
class ReimbursementPicker extends StatelessWidget {
  const ReimbursementPicker.orders({super.key})
    : _basis = _ReimbursementExportBasis.orders;
  const ReimbursementPicker.invoices({super.key})
    : _basis = _ReimbursementExportBasis.invoices;

  final _ReimbursementExportBasis _basis;

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      exportProvider.overrideWith(ExportNotifier.new),
      invoiceExportProvider.overrideWith(InvoiceExportNotifier.new),
    ],
    child: ReimbursementScreen._fixed(_basis),
  );
}

/// 报销材料选择页。
///
/// 报销范围只由用户在本页勾选的记录决定；日期仅是可选列表筛选条件，
/// 不会建立或保存固定分期。
class ReimbursementScreen extends ConsumerStatefulWidget {
  const ReimbursementScreen({super.key}) : _fixedBasis = null;
  const ReimbursementScreen._fixed(this._fixedBasis);
  final _ReimbursementExportBasis? _fixedBasis;

  @override
  ConsumerState<ReimbursementScreen> createState() =>
      _ReimbursementScreenState();
}

class _ReimbursementScreenState extends ConsumerState<ReimbursementScreen> {
  bool get _standalone => widget._fixedBasis != null;
  late _ReimbursementExportBasis _basis =
      widget._fixedBasis ?? _ReimbursementExportBasis.orders;
  final Set<_ReimbursementExportBasis> _loadedBases = {};
  final Map<_ReimbursementExportBasis, Future<void>> _basisOperationTails = {};
  final Set<_ReimbursementExportBasis> _queuedAutomaticReloads = {};
  AppNoticeHandle? _cascadeNoticeHandle;
  bool _isDisposed = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual<int>(ledgerDataRevisionProvider, (previous, next) {
      if (previous != null && previous != next) {
        _handleSourceDataChanged();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_ensureBasisLoaded(_basis));
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _queuedAutomaticReloads.clear();
    _cascadeNoticeHandle?.dismiss();
    super.dispose();
  }

  Future<void> _ensureBasisLoaded(_ReimbursementExportBasis basis) async {
    if (_isDisposed || _loadedBases.contains(basis)) return;
    _loadedBases.add(basis);
    await _enqueueBasisOperation(basis, () => _loadBasis(basis));
  }

  Future<void> _loadBasis(
    _ReimbursementExportBasis basis, {
    bool clearSelection = false,
  }) async {
    if (_isDisposed) return;

    switch (basis) {
      case _ReimbursementExportBasis.orders:
        await ref
            .read(exportProvider.notifier)
            .loadAvailableOrders(clearSelection: clearSelection);
      case _ReimbursementExportBasis.invoices:
        await ref
            .read(invoiceExportProvider.notifier)
            .loadAvailableInvoices(clearSelection: clearSelection);
    }
  }

  void _handleSourceDataChanged() {
    if (_isDisposed) return;

    for (final basis in _loadedBases.toList(growable: false)) {
      _queueAutomaticReload(basis);
    }
  }

  void _queueAutomaticReload(_ReimbursementExportBasis basis) {
    if (_isDisposed || !_queuedAutomaticReloads.add(basis)) return;

    final reload = _enqueueBasisOperation(basis, () async {
      _queuedAutomaticReloads.remove(basis);
      if (_isDisposed || !_loadedBases.contains(basis)) return;
      await _loadBasis(basis, clearSelection: true);
    });
    unawaited(reload.catchError((Object _, StackTrace _) {}));
  }

  Future<void> _enqueueBasisOperation(
    _ReimbursementExportBasis basis,
    Future<void> Function() operation,
  ) {
    if (_isDisposed) return Future<void>.value();

    final previous = _basisOperationTails[basis] ?? Future<void>.value();
    Future<void> runOperation() async {
      if (!_isDisposed) await operation();
    }

    final current = previous.then<void>(
      (_) => runOperation(),
      onError: (Object _, StackTrace _) => runOperation(),
    );
    _basisOperationTails[basis] = current;

    void clearTail() {
      if (identical(_basisOperationTails[basis], current)) {
        _basisOperationTails.remove(basis);
      }
    }

    unawaited(
      current.then<void>(
        (_) => clearTail(),
        onError: (Object _, StackTrace _) => clearTail(),
      ),
    );
    return current;
  }

  void _changeBasis(_ReimbursementExportBasis basis) {
    if (_standalone || _basis == basis) return;
    setState(() => _basis = basis);
    unawaited(_ensureBasisLoaded(basis));
  }

  Future<void> _refresh() async {
    final basis = _basis;
    await _enqueueBasisOperation(basis, () => _loadBasis(basis));
  }

  Future<void> _chooseDateRange() async {
    final (startDate, endDate) = switch (_basis) {
      _ReimbursementExportBasis.orders => (
        ref.read(exportProvider).startDate,
        ref.read(exportProvider).endDate,
      ),
      _ReimbursementExportBasis.invoices => (
        ref.read(invoiceExportProvider).startDate,
        ref.read(invoiceExportProvider).endDate,
      ),
    };
    final result = await LedgerRangePicker.dates(
      context,
      initialStartDate: startDate,
      initialEndDate: endDate,
    );
    if (result == null || !mounted) return;

    final basis = _basis;
    await _enqueueBasisOperation(basis, () async {
      switch (basis) {
        case _ReimbursementExportBasis.orders:
          await ref
              .read(exportProvider.notifier)
              .setDateRange(result.startDate, result.endDate);
        case _ReimbursementExportBasis.invoices:
          await ref
              .read(invoiceExportProvider.notifier)
              .setDateRange(result.startDate, result.endDate);
      }
    });
  }

  Future<void> _checkAssociations() async {
    final orders = ref.read(exportProvider);
    final range = orders.hasDateRange
        ? LedgerDateRange(
            startDate: orders.startDate!,
            endDate: orders.endDate!,
          )
        : await LedgerRangePicker.dates(context);
    if (!mounted || range == null) return;
    final check = ref.read(reimbursementProvider.notifier);
    unawaited(check.initializeRange(range.startDate, range.endDate));
    await context.push('/export/check');
    if (mounted) check.reset();
  }

  Future<void> _clearDateRange() async {
    final basis = _basis;
    await _enqueueBasisOperation(basis, () async {
      switch (basis) {
        case _ReimbursementExportBasis.orders:
          await ref.read(exportProvider.notifier).clearDateRange();
        case _ReimbursementExportBasis.invoices:
          await ref.read(invoiceExportProvider.notifier).clearDateRange();
      }
    });
  }

  Future<void> _toggleOrder(int orderId) =>
      _runOrderSelection((notifier) => notifier.toggleSelection(orderId));

  Future<void> _selectAllOrders() =>
      _runOrderSelection((notifier) => notifier.selectAll());

  Future<void> _invertOrders() =>
      _runOrderSelection((notifier) => notifier.invertSelection());

  Future<void> _runOrderSelection(
    Future<String?> Function(ExportNotifier notifier) operation,
  ) async {
    String? message;
    try {
      await _enqueueBasisOperation(_ReimbursementExportBasis.orders, () async {
        message = await operation(ref.read(exportProvider.notifier));
      });
      if (_basis == _ReimbursementExportBasis.orders) {
        _showCascadeMessage(message);
      }
    } catch (error, stack) {
      if (!mounted) return;
      logService.e(LogConfig.moduleUi, '核对同票订单失败', error, stack);
      if (_basis == _ReimbursementExportBasis.orders) {
        AppNotice.error(context, '同票订单核对失败，请重试');
      }
    }
  }

  Future<void> _toggleInvoice(int invoiceId) {
    return _enqueueBasisOperation(_ReimbursementExportBasis.invoices, () async {
      ref.read(invoiceExportProvider.notifier).toggleSelection(invoiceId);
    });
  }

  Future<void> _clearSelection() async {
    final basis = _basis;
    await _enqueueBasisOperation(basis, () async {
      switch (basis) {
        case _ReimbursementExportBasis.orders:
          await ref.read(exportProvider.notifier).clearSelection();
        case _ReimbursementExportBasis.invoices:
          ref.read(invoiceExportProvider.notifier).clearSelection();
      }
    });
    _showCascadeMessage(null);
  }

  void _showCascadeMessage(String? message) {
    if (!mounted) return;
    if (message == null) {
      _cascadeNoticeHandle?.dismiss();
      _cascadeNoticeHandle = null;
      return;
    }
    _cascadeNoticeHandle?.dismiss();
    _cascadeNoticeHandle = AppNotice.show(
      context,
      message,
      tone: AppNoticeTone.linkage,
      duration: AppNotice.linkageDuration,
      noticeKey: const ValueKey('reimbursement-cascade-notice'),
    );
  }

  void _continueToOptions() {
    final (invoiceIds, orderIds) = switch (_basis) {
      _ReimbursementExportBasis.orders => (
        ref.read(exportProvider).selectedInvoiceIds.toList()..sort(),
        ref.read(exportProvider).allSelectedIds.toList()..sort(),
      ),
      _ReimbursementExportBasis.invoices => (
        ref.read(invoiceExportProvider).selectedInvoiceIds.toList()..sort(),
        ref.read(invoiceExportProvider).selectedOrderIds.toList()..sort(),
      ),
    };
    if (invoiceIds.isEmpty || orderIds.isEmpty) return;

    context.pushNamed(
      'export_options',
      queryParameters: {
        'invoiceIds': invoiceIds.join(','),
        'orderIds': orderIds.join(','),
      },
    );
  }

  Future<void> _selectHighest() async {
    final before = ref.read(invoiceExportProvider);
    final revision = ref.read(ledgerDataRevisionProvider);
    if (before.isLoading || before.selectableCount == 0) return;
    final count = await showDialog<int>(
      context: context,
      builder: (_) => InvoiceAmountDialog(available: before.selectableCount),
    );
    if (!mounted || count == null) return;
    await _enqueueBasisOperation(_ReimbursementExportBasis.invoices, () async {
      if (revision != ref.read(ledgerDataRevisionProvider) ||
          !identical(before, ref.read(invoiceExportProvider))) {
        AppNotice.warning(context, '发票列表已变化，请重新筛选');
        return;
      }
      ref.read(invoiceExportProvider.notifier).selectHighestAmounts(count);
    });
  }

  Future<void> _showRules() async {
    final result = await showGlassContentBottomSheet<_ReimbursementExportBasis>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheet) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          key: const ValueKey('reimbursement-basis-picker'),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                '导出选择规则',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            for (final option in _ReimbursementExportBasis.values)
              if (!_standalone || option == _basis)
                HyperPreference(
                  key: ValueKey('reimbursement-basis-${option.name}'),
                  selected: !_standalone && option == _basis,
                  leading: HyperIcon(option.icon),
                  title: Text(option.label),
                  detail: Text(option.selectionRule),
                  trailing: !_standalone && option == _basis
                      ? const HyperIcon(Icons.check_rounded)
                      : null,
                  onTap: _standalone
                      ? null
                      : () => Navigator.pop(sheet, option),
                ),
          ],
        ),
      ),
    );
    if (mounted && result != null) _changeBasis(result);
  }

  @override
  Widget build(BuildContext context) {
    final orderState = ref.watch(exportProvider);
    final invoiceState = ref.watch(invoiceExportProvider);
    final size = MediaQuery.sizeOf(context);
    final clearance = _standalone
        ? MediaQuery.viewPaddingOf(context).bottom + 12
        : GlassNavigationBar.scrollClearance(context);
    final short =
        size.height <
        620 + (MediaQuery.textScalerOf(context).scale(14) - 14) * 8;
    final split = short && size.width >= 480;
    final outside = _basis == _ReimbursementExportBasis.orders
        ? orderState.hiddenSelectedCount
        : invoiceState.hiddenSelectedCount;
    final inToolbar = split && size.height < 480;
    final basisSelector = HyperSegments<_ReimbursementExportBasis>(
      key: const ValueKey('reimbursement-export-basis'),
      options: {
        for (final option in _ReimbursementExportBasis.values)
          option: option.label,
      },
      selected: _basis,
      onChanged: _changeBasis,
    );
    return HyperFlow(
      title: _standalone
          ? (_basis == _ReimbursementExportBasis.orders ? '选择订单' : '选择发票')
          : '报销',
      leading: _standalone
          ? HyperTool(
              symbol: MiuixIcons.os4.back,
              persistent: true,
              tooltip: '返回',
              onPressed: () =>
                  context.canPop() ? context.pop() : context.go('/export'),
            )
          : inToolbar
          ? SizedBox(
              width: (size.width * .4).clamp(192.0, 320.0),
              child: basisSelector,
            )
          : null,
      pinContent: true,
      background: const HyperCanvas(
        tint: Color(0xFF8DE4C6),
        light: Color(0xFF97DFFF),
        height: 390,
        grouped: true,
      ),
      actions: [
        if (split && !_standalone && _basis == _ReimbursementExportBasis.orders)
          HyperTool(
            symbol: MiuixIcons.os4.tasks,
            tooltip: '检查关联',
            persistent: true,
            onPressed: orderState.isLoading ? null : _checkAssociations,
          ),
        if (split && _basis == _ReimbursementExportBasis.invoices) ...[
          HyperTool(
            symbol: MiuixIcons.os4.filter,
            tooltip: '快速筛选',
            persistent: true,
            onPressed:
                invoiceState.isLoading || invoiceState.selectableCount == 0
                ? null
                : _selectHighest,
          ),
        ],
        HyperTool(
          symbol: MiuixIcons.os4.info,
          tooltip: '导出选择规则',
          persistent: true,
          onPressed: _showRules,
        ),
        HyperTool(
          symbol: MiuixIcons.os4.folder,
          tooltip: '导出记录',
          persistent: true,
          onPressed: () =>
              showSavedFilesScreen(context, initialSubDir: 'materials'),
        ),
      ],
      content: (context, top) {
        final visibleHeight = size.height - top - clearance;
        final inline = !split && visibleHeight < 235;
        final controls = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!_standalone && !inToolbar) ...[
              if (short && !split)
                MediaQuery.withClampedTextScaling(
                  // 两个 5 字标签，保留卡片内边距和左右触控间隔。
                  maxScaleFactor: ((size.width - 84) / (2 * 5 * 14)).clamp(
                    1.0,
                    2.0,
                  ),
                  child: basisSelector,
                )
              else
                basisSelector,
              const SizedBox(height: 4),
            ],
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: split && visibleHeight < 195
                  ? 1.24
                  : double.infinity,
              child: _SelectionControls(
                hiddenSelectedCount: short ? 0 : outside,
                basis: _basis,
                orderState: orderState,
                invoiceState: invoiceState,
                onSelectAllOrders: _selectAllOrders,
                onInvertOrders: _invertOrders,
                onSelectAllInvoices: () =>
                    ref.read(invoiceExportProvider.notifier).selectAll(),
                onInvertInvoices: () =>
                    ref.read(invoiceExportProvider.notifier).invertSelection(),
                onChooseDate: _chooseDateRange,
                onClearDate: _clearDateRange,
                onClearSelection: _clearSelection,
                onExtraAction: split
                    ? null
                    : _basis == _ReimbursementExportBasis.invoices
                    ? _selectHighest
                    : _standalone
                    ? null
                    : _checkAssociations,
              ),
            ),
          ],
        );
        final bar = MediaQuery.withClampedTextScaling(
          maxScaleFactor: split && visibleHeight < 195 ? 1.2 : double.infinity,
          child: _SelectionBar(
            hiddenSelectedCount: short ? outside : 0,
            basis: _basis,
            orderState: orderState,
            invoiceState: invoiceState,
            compact: split && size.width < 760,
            onContinue: _continueToOptions,
          ),
        );
        Widget ledger(double clearance, {Widget? header}) => LedgerViewportClip(
          child: AnimatedSwitcher(
            duration: AppMotion.adaptive(context, AppMotion.standard),
            child: _basis == _ReimbursementExportBasis.orders
                ? _OrderSelectionLedger(
                    key: const ValueKey('reimbursement-order-ledger'),
                    bottomClearance: clearance,
                    header: header,
                    state: orderState,
                    onRefresh: _refresh,
                    onClearDate: _clearDateRange,
                    onToggle: _toggleOrder,
                  )
                : _InvoiceSelectionLedger(
                    key: const ValueKey('reimbursement-invoice-ledger'),
                    bottomClearance: clearance,
                    header: header,
                    state: invoiceState,
                    onRefresh: _refresh,
                    onClearDate: _clearDateRange,
                    onToggle: _toggleInvoice,
                  ),
          ),
        );
        final header = Padding(
          padding: EdgeInsets.fromLTRB(split ? 8 : 16, 2, split ? 6 : 16, 8),
          child: controls,
        );
        // 矮屏将筛选和合计移到侧栏，窄屏则让筛选随账页滚走。
        return Padding(
          padding: EdgeInsets.only(top: top),
          child: split
              ? Row(
                  children: [
                    SizedBox(
                      width: (size.width * .45).clamp(222.0, 420.0),
                      child: Padding(
                        padding: EdgeInsets.only(left: 8, bottom: clearance),
                        child: visibleHeight < 135
                            ? SingleChildScrollView(
                                primary: false,
                                child: Column(children: [header, bar]),
                              )
                            : Column(
                                children: [
                                  Expanded(
                                    child: SingleChildScrollView(
                                      primary: false,
                                      child: header,
                                    ),
                                  ),
                                  bar,
                                ],
                              ),
                      ),
                    ),
                    Expanded(child: ledger(clearance)),
                  ],
                )
              : FloatingOverlayLayout(
                  wrapTopInSurface: false,
                  wrapBottomInSurface: false,
                  fadeTop: false,
                  topMargin: EdgeInsets.zero,
                  topSpacing: 0,
                  navigationGap: _standalone ? 0 : GlassNavigationBar.gap,
                  bottomMargin: EdgeInsets.fromLTRB(
                    14,
                    0,
                    14,
                    _standalone
                        ? 12
                        : GlassNavigationBar.overlayMargin(context),
                  ),
                  top: short ? null : header,
                  bottom: inline ? null : bar,
                  bodyBuilder: (context, padding) => Padding(
                    padding: EdgeInsets.only(top: padding.top),
                    child: ledger(
                      inline ? clearance : padding.bottom,
                      header: inline
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                header,
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    0,
                                    14,
                                    8,
                                  ),
                                  child: bar,
                                ),
                              ],
                            )
                          : short
                          ? header
                          : null,
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _SelectionControls extends StatelessWidget {
  const _SelectionControls({
    required this.basis,
    required this.orderState,
    required this.invoiceState,
    required this.hiddenSelectedCount,
    required this.onSelectAllOrders,
    required this.onInvertOrders,
    required this.onSelectAllInvoices,
    required this.onInvertInvoices,
    required this.onChooseDate,
    required this.onClearDate,
    required this.onClearSelection,
    required this.onExtraAction,
  });

  final _ReimbursementExportBasis basis;
  final ExportState orderState;
  final InvoiceExportState invoiceState;
  final int hiddenSelectedCount;
  final VoidCallback onSelectAllOrders;
  final VoidCallback onInvertOrders;
  final VoidCallback onSelectAllInvoices;
  final VoidCallback onInvertInvoices;
  final VoidCallback onChooseDate;
  final VoidCallback onClearDate;
  final VoidCallback onClearSelection;
  final VoidCallback? onExtraAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOrderBasis = basis == _ReimbursementExportBasis.orders;
    final totalCount = isOrderBasis
        ? orderState.availableOrders.length
        : invoiceState.availableInvoices.length;
    final selectableCount = isOrderBasis
        ? orderState.selectableCount
        : invoiceState.selectableCount;
    final selectedCount = isOrderBasis
        ? orderState.totalSelectedCount
        : invoiceState.selectedInvoiceIds.length;
    final hasDate = isOrderBasis
        ? orderState.hasDateRange
        : invoiceState.hasDateRange;
    final startDate = isOrderBasis
        ? orderState.startDate
        : invoiceState.startDate;
    final endDate = isOrderBasis ? orderState.endDate : invoiceState.endDate;
    final isLoading = isOrderBasis
        ? orderState.isLoading
        : invoiceState.isLoading;
    final failed = isOrderBasis
        ? orderState.errorMessage != null
        : invoiceState.errorMessage != null;
    final allSelected =
        selectableCount > 0 &&
        (isOrderBasis
            ? orderState.availableOrders.every((order) {
                final id = order.id;
                return id == null ||
                    !orderState.isSelectable(id) ||
                    orderState.isSelected(id);
              })
            : invoiceState.availableInvoices.every((invoice) {
                final id = invoice.id;
                return id == null ||
                    !invoiceState.isSelectable(id) ||
                    invoiceState.isSelected(id);
              }));

    final countLabel = isOrderBasis
        ? '$totalCount 笔订单 · $selectableCount 笔可选'
        : '$totalCount 张发票 · $selectableCount 张可选';
    final unit = isOrderBasis ? '笔' : '张';
    final summary = hiddenSelectedCount == 0
        ? '已选 $selectedCount $unit'
        : '已选 $selectedCount $unit，其中 $hiddenSelectedCount $unit不在当前筛选范围内';
    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      fontFeatures: AppTypography.tabularFigures,
      color: theme.colorScheme.onSurfaceVariant,
    );
    return IgnorePointer(
      ignoring: isLoading,
      child: Opacity(
        opacity: isLoading ? .62 : 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final scale = MediaQuery.textScalerOf(context).scale(13);
                final hasExtra = onExtraAction != null;
                final compact =
                    constraints.maxWidth <
                    4 * (50 + 2.1 * scale) + (hasExtra ? 50 + 4.1 * scale : 0);
                final groupActions = hasExtra && constraints.maxWidth >= 280;
                // Four short actions, one longer action and the chip insets.
                final actionCount = hasDate ? 4 : 5;
                final showIcons =
                    !compact ||
                    (groupActions &&
                        constraints.maxWidth >=
                            actionCount * 39 + (2 * actionCount + 2) * scale);
                final actions = <Widget>[
                  LedgerFilterChip(
                    label: '全选',
                    compact: compact,
                    fitLabel: groupActions,
                    icon: !showIcons ? null : Icons.done_all_rounded,
                    selected: allSelected,
                    onPressed: selectableCount == 0
                        ? null
                        : isOrderBasis
                        ? onSelectAllOrders
                        : onSelectAllInvoices,
                  ),
                  LedgerFilterChip(
                    label: '反选',
                    compact: compact,
                    fitLabel: groupActions,
                    icon: !showIcons ? null : Icons.swap_horiz_rounded,
                    onPressed: selectableCount == 0
                        ? null
                        : isOrderBasis
                        ? onInvertOrders
                        : onInvertInvoices,
                  ),
                  LedgerFilterChip(
                    key: const ValueKey('clear-reimbursement-selection'),
                    label: '清空',
                    semanticLabel: '清空选择',
                    compact: compact,
                    fitLabel: groupActions,
                    icon: !showIcons ? null : Icons.clear_rounded,
                    onPressed: selectedCount == 0 ? null : onClearSelection,
                  ),
                  if (hasExtra)
                    LedgerFilterChip(
                      label: isOrderBasis ? '检查关联' : '快速筛选',
                      compact: compact,
                      fitLabel: groupActions,
                      icon: !showIcons
                          ? null
                          : isOrderBasis
                          ? Icons.fact_check_outlined
                          : Icons.filter_list,
                      onPressed: !isOrderBasis && selectableCount == 0
                          ? null
                          : onExtraAction,
                    ),
                ];
                final date = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: LedgerFilterChip(
                        label: hasDate
                            ? _dateRangeFilterLabel(startDate!, endDate!)
                            : '日期',
                        compact: compact,
                        fitLabel: groupActions || hasDate,
                        icon: !showIcons ? null : Icons.calendar_month,
                        selected: hasDate,
                        onPressed: onChooseDate,
                      ),
                    ),
                    if (hasDate)
                      HyperIconAction(
                        key: const ValueKey('clear-reimbursement-date-filter'),
                        tooltip: '清除日期筛选',
                        icon: const HyperIcon(Icons.close_rounded, size: 18),
                        onPressed: onClearDate,
                      ),
                  ],
                );
                if (groupActions) {
                  final row = Row(
                    children: [
                      for (final action in actions.take(3))
                        Expanded(flex: 10, child: action),
                      Expanded(flex: showIcons ? 14 : 17, child: actions.last),
                      if (!hasDate) Expanded(flex: 10, child: date),
                    ],
                  );
                  if (!hasDate) return row;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [row, date],
                  );
                }
                return Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [...actions, date],
                );
              },
            ),
            if (!failed)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 9),
                child: Builder(
                  builder: (context) {
                    final total = Text(countLabel, style: labelStyle);
                    final selected = Text(
                      summary,
                      key: const ValueKey('reimbursement-selection-summary'),
                      style: labelStyle?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    );
                    if (hiddenSelectedCount == 0 &&
                        MediaQuery.sizeOf(context).height < 620) {
                      return Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: total,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: selected,
                            ),
                          ),
                        ],
                      );
                    }
                    return Wrap(
                      spacing: 10,
                      runSpacing: 3,
                      alignment: WrapAlignment.spaceBetween,
                      children: [total, selected],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.basis,
    required this.orderState,
    required this.invoiceState,
    required this.hiddenSelectedCount,
    required this.onContinue,
    required this.compact,
  });

  final _ReimbursementExportBasis basis;
  final ExportState orderState;
  final InvoiceExportState invoiceState;
  final int hiddenSelectedCount;
  final VoidCallback onContinue;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isOrderBasis = basis == _ReimbursementExportBasis.orders;
    final selectedPrimaryCount = isOrderBasis
        ? orderState.totalSelectedCount
        : invoiceState.selectedInvoiceIds.length;
    final selectedRelatedCount = isOrderBasis
        ? orderState.selectedInvoiceIds.length
        : invoiceState.selectedOrderIds.length;
    final total = isOrderBasis
        ? orderState.selectedTotal
        : invoiceState.selectedTotal;
    final isLoading = isOrderBasis
        ? orderState.isLoading
        : invoiceState.isLoading;
    final failed = isOrderBasis
        ? orderState.errorMessage != null
        : invoiceState.errorMessage != null;

    return GlassSurface(
      preset: GlassSurfacePreset.floating,
      blurSigma: 10,
      borderRadius: BorderRadius.circular(32),
      padding: compact
          ? const EdgeInsets.fromLTRB(13, 6, 6, 6)
          : const EdgeInsets.fromLTRB(18, 10, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    isOrderBasis
                        ? '$selectedPrimaryCount 笔订单 · $selectedRelatedCount 张发票'
                        : '$selectedPrimaryCount 张发票 · $selectedRelatedCount 笔订单',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppPalette.textSecondaryFor(context),
                      fontFeatures: AppTypography.tabularFigures,
                    ),
                  ),
                ),
                if (hiddenSelectedCount > 0)
                  FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '含日期范围外 $hiddenSelectedCount ${isOrderBasis ? '笔' : '张'}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                const SizedBox(height: 3),
                FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '合计 ${DateFormatter.formatAmount(total)}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFeatures: AppTypography.tabularFigures,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 6),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: compact ? 1.4 : double.infinity,
            child: AppButton(
              key: const ValueKey('reimbursement-export-next'),
              text: '下一步',
              width: compact
                  ? 96
                  : (MediaQuery.textScalerOf(context).scale(16) * 3 + 36).clamp(
                      105.0,
                      138.0,
                    ),
              isDense: true,
              onPressed:
                  !isLoading &&
                      !failed &&
                      selectedPrimaryCount > 0 &&
                      selectedRelatedCount > 0
                  ? onContinue
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderSelectionLedger extends StatelessWidget {
  const _OrderSelectionLedger({
    super.key,
    required this.header,
    required this.bottomClearance,
    required this.state,
    required this.onRefresh,
    required this.onClearDate,
    required this.onToggle,
  });

  final ExportState state;
  final Widget? header;
  final double bottomClearance;
  final Future<void> Function() onRefresh;
  final VoidCallback onClearDate;
  final ValueChanged<int> onToggle;

  @override
  Widget build(BuildContext context) {
    if (state.isLoading && state.availableOrders.isEmpty) {
      return _ScrollableStatus(
        header: header,
        bottomClearance: bottomClearance,
        onRefresh: onRefresh,
        child: const HyperProgress(),
      );
    }
    if (state.errorMessage != null) {
      return _ScrollableStatus(
        header: header,
        bottomClearance: bottomClearance,
        onRefresh: onRefresh,
        child: EmptyState(
          isCompact: header != null || MediaQuery.sizeOf(context).height < 620,
          icon: Icons.error_outline_rounded,
          title: '订单加载失败',
          actionLabel: '重试',
          actionIcon: Icons.refresh_rounded,
          onAction: onRefresh,
        ),
      );
    }
    if (state.availableOrders.isEmpty) {
      return _ScrollableStatus(
        header: header,
        bottomClearance: bottomClearance,
        onRefresh: onRefresh,
        child: EmptyState(
          isCompact: header != null || MediaQuery.sizeOf(context).height < 620,
          icon: Icons.receipt_long_outlined,
          title: state.hasDateRange ? '所选日期内无订单' : '暂无订单',
          actionTone: state.hasDateRange
              ? HyperTone.secondary
              : HyperTone.primary,
          actionLabel: state.hasDateRange ? '查看全部日期' : '添加订单',
          actionIcon: state.hasDateRange ? Icons.date_range_rounded : Icons.add,
          actionHint: state.hasDateRange ? null : '订单关联发票后即可导出',
          onAction: state.hasDateRange
              ? onClearDate
              : () => context.push('/orders/new'),
        ),
      );
    }

    final groups = _groupByMonth<Order>(
      state.availableOrders,
      (order) => DateFormatter.resolveLedgerDate(
        businessDate: order.orderDate,
        createdAt: order.createdAt,
      ),
    );

    return HyperRefresh(
      onRefresh: onRefresh,
      child: CustomScrollView(
        key: const PageStorageKey('reimbursement-order-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (header != null) SliverToBoxAdapter(child: header),
          for (final group in groups)
            LedgerMonthSheetSliver(
              bottomClearance: bottomClearance,
              key: ValueKey('reimbursement-order-month-${group.key}'),
              monthLabel: group.monthLabel,
              summary: '按订单日期',
              totalLabel: '本月',
              totalAmount: '${group.items.length} 笔',
              entryCount: group.items.length,
              entryBuilder: (context, index) =>
                  _buildOrderRow(context, group.items[index]),
            ),
          SliverPadding(padding: EdgeInsets.only(bottom: bottomClearance)),
        ],
      ),
    );
  }

  Widget _buildOrderRow(BuildContext context, Order order) {
    final id = order.id;
    if (id == null) return const SizedBox.shrink();
    final date = DateFormatter.resolveLedgerDate(
      businessDate: order.orderDate,
      createdAt: order.createdAt,
    );
    final mealTime = DateFormatter.mealTimeToDisplayName(
      DateFormatter.mealTimeFromString(order.mealTime),
    );
    final selectable = state.isSelectable(id);
    final enabled = selectable && !state.isLoading;
    final selected = state.isSelected(id);
    final cascade = state.isCascadeSelected(id);
    final orderNumber = order.orderNumber.trim();

    return Opacity(
      opacity: state.isLoading ? .72 : 1,
      child: LedgerEntryRow(
        trailing: HyperIconAction(
          tooltip: '查看订单详情',
          icon: HyperIcon(
            Icons.chevron_right_rounded,
            color: Theme.of(context).colorScheme.outline,
          ),
          onPressed: state.isLoading ? null : () => context.push('/orders/$id'),
        ),
        key: ValueKey('reimbursement-order-$id'),
        leading: _SelectionIndicator(
          selected: selected,
          cascade: cascade,
          enabled: enabled,
        ),
        day: date?.day.toString().padLeft(2, '0') ?? '--',
        dateCaption: mealTime == '-' ? '—' : mealTime,
        title: order.shopName.trim().isEmpty ? '未命名店铺' : order.shopName.trim(),
        subtitle: orderNumber.isEmpty ? '无订单号' : '#$orderNumber',
        amount: DateFormatter.formatAmount(order.amount),
        relationLabel: cascade
            ? '同票带入'
            : selectable
            ? '已关联发票'
            : '未关联发票',
        relationTone: cascade
            ? LedgerRelationTone.action
            : selectable
            ? LedgerRelationTone.linked
            : LedgerRelationTone.neutral,
        selected: selected,
        onTap: enabled ? () => onToggle(id) : null,
      ),
    );
  }
}

class _InvoiceSelectionLedger extends StatelessWidget {
  const _InvoiceSelectionLedger({
    super.key,
    required this.header,
    required this.bottomClearance,
    required this.state,
    required this.onRefresh,
    required this.onClearDate,
    required this.onToggle,
  });

  final InvoiceExportState state;
  final Widget? header;
  final double bottomClearance;
  final Future<void> Function() onRefresh;
  final VoidCallback onClearDate;
  final ValueChanged<int> onToggle;

  @override
  Widget build(BuildContext context) {
    if (state.isLoading && state.availableInvoices.isEmpty) {
      return _ScrollableStatus(
        header: header,
        bottomClearance: bottomClearance,
        onRefresh: onRefresh,
        child: const HyperProgress(),
      );
    }
    if (state.errorMessage != null) {
      return _ScrollableStatus(
        header: header,
        bottomClearance: bottomClearance,
        onRefresh: onRefresh,
        child: EmptyState(
          isCompact: header != null || MediaQuery.sizeOf(context).height < 620,
          icon: Icons.error_outline_rounded,
          title: '发票加载失败',
          actionLabel: '重试',
          actionIcon: Icons.refresh_rounded,
          onAction: onRefresh,
        ),
      );
    }
    if (state.availableInvoices.isEmpty) {
      return _ScrollableStatus(
        header: header,
        bottomClearance: bottomClearance,
        onRefresh: onRefresh,
        child: EmptyState(
          isCompact: header != null || MediaQuery.sizeOf(context).height < 620,
          icon: Icons.description_outlined,
          title: state.hasDateRange ? '所选日期内无发票' : '暂无发票',
          actionTone: state.hasDateRange
              ? HyperTone.secondary
              : HyperTone.primary,
          actionLabel: state.hasDateRange ? '查看全部日期' : '添加发票',
          actionIcon: state.hasDateRange ? Icons.date_range_rounded : Icons.add,
          actionHint: state.hasDateRange ? null : '发票关联订单后即可导出',
          onAction: state.hasDateRange
              ? onClearDate
              : () => context.push('/invoices/new'),
        ),
      );
    }

    final groups = _groupByMonth<Invoice>(
      state.availableInvoices,
      (invoice) => DateFormatter.resolveLedgerDate(
        businessDate: invoice.invoiceDate,
        createdAt: invoice.createdAt,
      ),
    );

    return HyperRefresh(
      onRefresh: onRefresh,
      child: CustomScrollView(
        key: const PageStorageKey('reimbursement-invoice-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (header != null) SliverToBoxAdapter(child: header),
          for (final group in groups)
            LedgerMonthSheetSliver(
              bottomClearance: bottomClearance,
              key: ValueKey('reimbursement-invoice-month-${group.key}'),
              monthLabel: group.monthLabel,
              summary: '按开票日期',
              totalLabel: '本月',
              totalAmount: '${group.items.length} 张',
              entryCount: group.items.length,
              entryBuilder: (context, index) =>
                  _buildInvoiceRow(context, group.items[index]),
            ),
          SliverPadding(padding: EdgeInsets.only(bottom: bottomClearance)),
        ],
      ),
    );
  }

  Widget _buildInvoiceRow(BuildContext context, Invoice invoice) {
    final id = invoice.id;
    if (id == null) return const SizedBox.shrink();
    final date = DateFormatter.resolveLedgerDate(
      businessDate: invoice.invoiceDate,
      createdAt: invoice.createdAt,
    );
    final orderCount = state.orderCountFor(id);
    final selectable = state.isSelectable(id);
    final enabled = selectable && !state.isLoading;
    final selected = state.isSelected(id);
    final invoiceNumber = invoice.invoiceNumber.trim();

    return Opacity(
      opacity: state.isLoading ? .72 : 1,
      child: LedgerEntryRow(
        trailing: HyperIconAction(
          tooltip: '查看发票详情',
          icon: HyperIcon(
            Icons.chevron_right_rounded,
            color: Theme.of(context).colorScheme.outline,
          ),
          onPressed: state.isLoading
              ? null
              : () => context.push('/invoices/$id'),
        ),
        key: ValueKey('reimbursement-invoice-$id'),
        leading: _SelectionIndicator(selected: selected, enabled: enabled),
        day: date?.day.toString().padLeft(2, '0') ?? '--',
        dateCaption: '日',
        title: invoice.sellerName.trim().isEmpty
            ? '未知商家'
            : invoice.sellerName.trim(),
        subtitle: invoiceNumber.isEmpty ? '无发票号' : invoiceNumber,
        amount: DateFormatter.formatAmount(invoice.totalAmount),
        relationLabel: selectable ? '关联 $orderCount 笔订单' : '未关联订单',
        relationTone: selectable
            ? LedgerRelationTone.linked
            : LedgerRelationTone.neutral,
        selected: selected,
        onTap: enabled ? () => onToggle(id) : null,
      ),
    );
  }
}

class _SelectionIndicator extends StatelessWidget {
  const _SelectionIndicator({
    required this.selected,
    required this.enabled,
    this.cascade = false,
  });

  final bool selected;
  final bool enabled;
  final bool cascade;

  @override
  Widget build(BuildContext context) {
    if (cascade && selected) {
      return const DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppPalette.warningMuted,
        ),
        child: SizedBox.square(
          dimension: 24,
          child: Center(
            child: HyperIcon(Icons.link_rounded, size: 17, color: Colors.white),
          ),
        ),
      );
    }
    // The row owns the tap, long press and accessibility actions.
    return ExcludeSemantics(
      child: IgnorePointer(
        child: HyperCheckMark(
          value: selected,
          onChanged: enabled ? (_) {} : null,
        ),
      ),
    );
  }
}

class _ScrollableStatus extends StatelessWidget {
  const _ScrollableStatus({
    required this.header,
    required this.bottomClearance,
    required this.onRefresh,
    required this.child,
  });

  final Widget? header;
  final double bottomClearance;
  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return HyperRefresh(
      onRefresh: onRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (header != null) SliverToBoxAdapter(child: header),
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottomClearance),
              child: Center(child: child),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExportMonthGroup<T> {
  const _ExportMonthGroup({
    required this.key,
    required this.month,
    required this.items,
  });

  final String key;
  final DateTime? month;
  final List<T> items;

  String get monthLabel =>
      month == null ? '日期未知' : '${month!.year} 年 ${month!.month} 月';
}

List<_ExportMonthGroup<T>> _groupByMonth<T>(
  List<T> records,
  DateTime? Function(T record) dateOf,
) {
  final grouped = <String, List<T>>{};
  final monthByKey = <String, DateTime?>{};

  for (final record in records) {
    final date = dateOf(record);
    final key = date == null ? 'unknown' : '${date.year}-${date.month}';
    grouped.putIfAbsent(key, () => <T>[]).add(record);
    monthByKey[key] = date == null ? null : DateTime(date.year, date.month);
  }

  final groups = <_ExportMonthGroup<T>>[
    for (final entry in grouped.entries)
      _ExportMonthGroup<T>(
        key: entry.key,
        month: monthByKey[entry.key],
        items: entry.value.toList()
          ..sort((left, right) {
            final leftDate = dateOf(left);
            final rightDate = dateOf(right);
            if (leftDate == null && rightDate == null) return 0;
            if (leftDate == null) return 1;
            if (rightDate == null) return -1;
            return rightDate.compareTo(leftDate);
          }),
      ),
  ];

  groups.sort((left, right) {
    if (left.month == null && right.month == null) return 0;
    if (left.month == null) return 1;
    if (right.month == null) return -1;
    return right.month!.compareTo(left.month!);
  });
  return groups;
}
