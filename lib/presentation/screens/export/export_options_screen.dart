import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/invoice_export_service.dart';
import 'package:receipt_tamer/data/services/invoice_proration_util.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/meal_details_export_service.dart';
import 'package:receipt_tamer/data/services/meal_proof_export_service.dart';
import 'package:receipt_tamer/data/services/reimbursement_snapshot.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_tooltip.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/providers/reimbursement_provider.dart';
import 'package:receipt_tamer/presentation/screens/export/export_completion_screen.dart';
import 'package:receipt_tamer/presentation/screens/export/export_remark_field.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';

/// Export options screen - choose what to export
class ExportOptionsScreen extends ConsumerStatefulWidget {
  final List<int> invoiceIds;
  final List<int> orderIds;

  const ExportOptionsScreen({
    this.invoiceIds = const [],
    this.orderIds = const [],
    super.key,
  });

  @override
  ConsumerState<ExportOptionsScreen> createState() =>
      _ExportOptionsScreenState();
}

class _ExportOptionsScreenState extends ConsumerState<ExportOptionsScreen> {
  // Export type selection
  bool _exportMealProof = true;
  bool _exportInvoice = true;
  bool _exportMealDetails = true;

  // Invoice export options
  bool _showInvoiceTimeLabel = false; // Show time labels on invoices
  String? _invoiceRemarkContent; // Remark content

  // Meal proof export options
  String? _mealProofRemarkContent; // Remark content

  // Meal details export options
  bool _skipEmptyDays = true; // Skip days without meal records

  int _revision = LedgerCoordinator.revision;
  bool _isExporting = false;
  bool _stale = false;

  bool get _fromRange => widget.invoiceIds.isEmpty && widget.orderIds.isEmpty;

  // Older links may carry just one side. Only the actual relations can
  // supply the other side, never the last selection in the reimbursement tab.
  late Future<Set<int>>? _relatedIds = _resolveRelatedIds();

  Future<Set<int>>? _resolveRelatedIds() {
    if (_fromRange ||
        widget.invoiceIds.isNotEmpty && widget.orderIds.isNotEmpty) {
      return null;
    }
    final fromOrders = widget.invoiceIds.isEmpty;
    final ids = fromOrders ? widget.orderIds : widget.invoiceIds;
    return LedgerCoordinator.run(() async {
      if (!mounted) throw const LedgerChanged();
      final links = fromOrders
          ? await ref.read(orderRepositoryProvider).getInvoiceIdsForOrders(ids)
          : await ref
                .read(invoiceRepositoryProvider)
                .getOrderIdsForInvoices(ids);
      return links.values.expand((group) => group).toSet();
    }, revision: _revision);
  }

  @override
  void didUpdateWidget(covariant ExportOptionsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(widget.orderIds, oldWidget.orderIds) ||
        !listEquals(widget.invoiceIds, oldWidget.invoiceIds)) {
      _revision = LedgerCoordinator.revision;
      _stale = false;
      _relatedIds = _resolveRelatedIds();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_fromRange) {
      final range = ref.watch(reimbursementProvider);
      return _options(
        range.invoiceIds,
        range.closureOrderIds,
        review: range.hasRange && !range.canContinue,
      );
    }
    if (_relatedIds == null) {
      return _options(widget.invoiceIds.toSet(), widget.orderIds.toSet());
    }
    return FutureBuilder<Set<int>>(
      future: _relatedIds,
      builder: (context, result) {
        final loaded = result.connectionState == ConnectionState.done;
        final related = loaded ? result.data ?? const <int>{} : const <int>{};
        return _options(
          widget.invoiceIds.isEmpty ? related : widget.invoiceIds.toSet(),
          widget.orderIds.isEmpty ? related : widget.orderIds.toSet(),
          resolving: !loaded,
          failed: result.hasError,
        );
      },
    );
  }

  Widget _options(
    Set<int> effectiveInvoiceIds,
    Set<int> effectiveOrderIds, {
    bool review = false,
    bool resolving = false,
    bool failed = false,
  }) {
    final missing = effectiveInvoiceIds.isEmpty || effectiveOrderIds.isEmpty;
    final counts = resolving || failed
        ? const ['—']
        : [
            '${effectiveInvoiceIds.length} 张发票',
            '${effectiveOrderIds.length} 笔订单',
          ];
    final action = ValueListenableBuilder(
      valueListenable: LedgerCoordinator.changed,
      builder: (context, _, child) {
        if (_isExporting || resolving) {
          return AppButton(
            text: resolving ? '正在核对关联' : '正在生成报销材料',
            isLoading: true,
            isFullWidth: true,
            onPressed: null,
          );
        }
        Widget button(String label, VoidCallback? action) =>
            AppButton(text: label, isFullWidth: true, onPressed: action);
        if (_stale || _revision != LedgerCoordinator.revision) {
          return button(
            '重新选择报销单据',
            () => context.canPop() ? context.pop() : context.go('/export'),
          );
        }
        if (failed) {
          return button(
            '核对失败，重试',
            () => setState(() => _relatedIds = _resolveRelatedIds()),
          );
        }
        if (review) {
          return button('核对关联', () => context.push('/export/check'));
        }
        if (missing) {
          return button('选择报销单据', () => context.go('/export'));
        }
        return button(
          '开始导出',
          _canExport()
              ? () => _handleExport(effectiveInvoiceIds, effectiveOrderIds)
              : null,
        );
      },
    );
    final rows = <Widget>[
      _optionGroup([
        _materialChoice(
          title: '用餐证明',
          contents: '订单截图汇总文档',
          icon: Icons.restaurant_rounded,
          color: FeatureIcon.jade,
          value: _exportMealProof,
          formatLabel: 'PDF',
          onToggle: (v) => setState(() => _exportMealProof = v),
        ),
        _materialChoice(
          title: '发票',
          contents: '发票信息汇总文档',
          icon: Icons.article_rounded,
          color: FeatureIcon.orange,
          value: _exportInvoice,
          formatLabel: 'PDF',
          onToggle: (v) => setState(() => _exportInvoice = v),
        ),
        _materialChoice(
          title: '用餐明细',
          contents: '订单和发票明细表格',
          icon: Icons.table_chart_rounded,
          color: FeatureIcon.blue,
          value: _exportMealDetails,
          formatLabel: 'XLSX',
          onToggle: (v) => setState(() => _exportMealDetails = v),
        ),
      ]),
      if (_canExport()) ...[
        const SizedBox(height: 18),
        _optionGroup([
          if (_exportMealProof)
            ExportRemarkField(
              title: '用餐证明备注',
              value: _mealProofRemarkContent,
              onChanged: (next) =>
                  setState(() => _mealProofRemarkContent = next),
            ),
          if (_exportInvoice) ...[
            _option(
              label: const ['发票标注', '订单时间'],
              semanticLabel: '在发票上标注订单时间',
              value: _showInvoiceTimeLabel,
              onTap: () => setState(
                () => _showInvoiceTimeLabel = !_showInvoiceTimeLabel,
              ),
            ),
            ExportRemarkField(
              title: '发票备注',
              value: _invoiceRemarkContent,
              onChanged: (next) => setState(() => _invoiceRemarkContent = next),
            ),
          ],
          if (_exportMealDetails)
            _option(
              label: const ['明细表跳过', '空白日期'],
              semanticLabel: '明细表跳过无用餐记录的日期',
              value: _skipEmptyDays,
              onTap: () => setState(() => _skipEmptyDays = !_skipEmptyDays),
            ),
        ]),
      ],
    ];
    return PopScope(
      canPop: !_isExporting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isExporting) {
          AppNotice.info(context, '正在生成报销材料，完成后即可返回');
        }
      },
      child: GlassPageScaffold(
        appBar: HyperBar(title: const Text('导出选项')),
        body: AbsorbPointer(
          absorbing: _isExporting,
          child: _ExportOptionsLayout(
            counts: counts,
            rows: rows,
            action: action,
          ),
        ),
      ),
    );
  }

  bool _canExport() => _exportMealProof || _exportInvoice || _exportMealDetails;

  Widget _optionGroup(List<Widget> rows) {
    return AppCard(
      semanticContainer: false,
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          for (var index = 0; index < rows.length; index++) ...[
            if (index > 0)
              const HyperDivider(indent: 16, endIndent: 16, height: 1),
            rows[index],
          ],
        ],
      ),
    );
  }

  Widget _materialChoice({
    required String title,
    required String contents,
    required IconData icon,
    required Color color,
    required bool value,
    required String formatLabel,
    required ValueChanged<bool> onToggle,
  }) {
    final theme = Theme.of(context);
    void toggle() => onToggle(!value);
    return Semantics(
      checked: value,
      label: '$title $formatLabel',
      hint: contents,
      onTap: toggle,
      excludeSemantics: true,
      child: HyperTooltip(
        message: contents,
        child: HyperPress(
          onTap: toggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
            child: Row(
              children: [
                FeatureIcon(icon, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: Text(title, style: theme.textTheme.bodyLarge),
                  ),
                ),
                const SizedBox(width: 6),
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.4,
                  child: Text(
                    formatLabel,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                HyperCheck(
                  value: value,
                  onChanged: (next) => onToggle(next ?? false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _option({
    required List<String> label,
    required String semanticLabel,
    required bool value,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      checked: value,
      label: semanticLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: HyperPress(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    children: [
                      for (final part in label)
                        Text(part, style: theme.textTheme.bodyLarge),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                HyperSwitch(value: value, onChanged: (_) => onTap()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleExport(Set<int> invoiceIds, Set<int> orderIds) async {
    if (_isExporting ||
        invoiceIds.isEmpty ||
        orderIds.isEmpty ||
        !_canExport()) {
      return;
    }
    final snapshot = _ExportRequestSnapshot(
      revision: _revision,
      invoiceIds: List<int>.unmodifiable(invoiceIds),
      orderIds: List<int>.unmodifiable(orderIds),
      exportMealProof: _exportMealProof,
      exportInvoice: _exportInvoice,
      exportMealDetails: _exportMealDetails,
      showInvoiceTimeLabel: _showInvoiceTimeLabel,
      invoiceRemark: _invoiceRemarkContent,
      mealProofRemark: _mealProofRemarkContent,
      skipEmptyDays: _skipEmptyDays,
    );
    setState(() {
      _isExporting = true;
    });

    logService.i(LogConfig.moduleUi, '开始导出报销材料');

    final fileService = FileService();
    Directory? sessionDirectory;

    try {
      final now = DateTime.now();
      final timestamp = _formatTimestamp(now);
      final dateDir =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final subDir = 'materials/$dateDir';
      final results = await LedgerCoordinator.run(() async {
        final records = await ReimbursementSnapshot.load(
          invoiceRepository: ref.read(invoiceRepositoryProvider),
          orderRepository: ref.read(orderRepositoryProvider),
          invoiceIds: snapshot.invoiceIds,
          orderIds: snapshot.orderIds,
        );
        final tempRoot = await getTemporaryDirectory();
        final directory = await Directory(
          '${tempRoot.path}${Platform.pathSeparator}receipt_tamer_export_${now.microsecondsSinceEpoch}',
        ).create(recursive: true);
        sessionDirectory = directory;
        final results = <ExportMaterialResult>[];
        for (final type in ExportMaterialType.values) {
          if (!snapshot.isSelected(type)) {
            results.add(
              ExportMaterialResult(
                type: type,
                status: ExportMaterialStatus.notSelected,
              ),
            );
            continue;
          }
          results.add(
            await _exportMaterial(
              type: type,
              snapshot: snapshot,
              records: records,
              fileService: fileService,
              sessionDirectory: directory,
              subDir: subDir,
              timestamp: timestamp,
            ),
          );
        }

        return results;
      }, revision: snapshot.revision);

      if (!mounted) {
        await sessionDirectory!.delete(recursive: true);
        return;
      }
      setState(() => _isExporting = false);
      logService.i(
        LogConfig.moduleUi,
        '报销材料导出完成: '
        '${results.where((item) => item.isSuccess).length}/${results.where((item) => item.status != ExportMaterialStatus.notSelected).length} 项成功',
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ExportCompletionScreen(
            results: results,
            revision: snapshot.revision,
            subDir: subDir,
            sessionDirectory: sessionDirectory!,
            fileService: fileService,
          ),
        ),
      );
      // 录入、删除或恢复会使当前选项对应的单据范围失效。
      if (mounted &&
          snapshot.revision != LedgerCoordinator.revision &&
          ModalRoute.of(context)?.isCurrent == true) {
        await Navigator.maybePop(context);
      }
    } catch (e, stackTrace) {
      final directory = sessionDirectory;
      if (directory != null && await directory.exists()) {
        await directory.delete(recursive: true);
      }
      if (!mounted) return;
      if (e is LedgerChanged) {
        _stale = true;
        AppNotice.warning(context, '单据或关联已变化，请重新选择');
      } else {
        logService.e(LogConfig.moduleUi, '导出失败', e, stackTrace);
        AppNotice.error(
          context,
          '导出失败，请重试',
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isExporting = false;
        });
      }
    }
  }

  Future<ExportMaterialResult> _exportMaterial({
    required ExportMaterialType type,
    required _ExportRequestSnapshot snapshot,
    required ReimbursementSnapshot records,
    required FileService fileService,
    required Directory sessionDirectory,
    required String subDir,
    required String timestamp,
  }) async {
    final fileName = switch (type) {
      ExportMaterialType.mealProof => '用餐证明_$timestamp.pdf',
      ExportMaterialType.invoice => '发票_$timestamp.pdf',
      ExportMaterialType.mealDetails => '用餐明细_$timestamp.xlsx',
    };
    final tempPath =
        '${sessionDirectory.path}${Platform.pathSeparator}$fileName';
    ExportMaterialResult failure(
      String message, {
      List<ExportAttachmentIssue> issues = const [],
    }) => ExportMaterialResult(
      issues: issues,
      type: type,
      status: ExportMaterialStatus.failure,
      message: message,
      retry: () => LedgerCoordinator.run(() async {
        if (snapshot.revision != LedgerCoordinator.revision) {
          return ExportMaterialResult(
            type: type,
            status: ExportMaterialStatus.failure,
            message: '账本已变化，请返回重新生成整组材料',
          );
        }
        return _exportMaterial(
          type: type,
          snapshot: snapshot,
          records: records,
          fileService: fileService,
          sessionDirectory: sessionDirectory,
          subDir: subDir,
          timestamp: timestamp,
        );
      }),
    );
    try {
      MealDetailsSheet? details;
      switch (type) {
        case ExportMaterialType.mealProof:
          final items = await MealProofExportService.prepareMealProofItems(
            invoices: records.invoices,
            getOrderIdsForInvoice: records.orderIdsForInvoice,
            getOrderById: records.order,
          );
          if (items.isEmpty) return failure('没有可导出的订单');
          await MealProofExportService.generatePdf(
            items: items,
            outputPath: tempPath,
            getImagePath: (value) => value,
            remark: snapshot.mealProofRemark,
          );
        case ExportMaterialType.invoice:
          final items = await InvoiceExportService.prepareInvoiceExportItems(
            invoices: records.invoices,
            getOrderIdsForInvoice: records.orderIdsForInvoice,
            getOrderById: records.order,
            remark: snapshot.invoiceRemark,
          );
          if (items.isEmpty) return failure('没有可导出的发票');
          await InvoiceExportService.generateInvoicePdf(
            items: items,
            outputPath: tempPath,
            getFilePath: (value) => value,
            showTimeLabel: snapshot.showInvoiceTimeLabel,
            showRemark: snapshot.invoiceRemark != null,
          );
        case ExportMaterialType.mealDetails:
          final items = await MealDetailsExportService.prepareDailyMealDetails(
            invoices: records.invoices,
            getOrderIdsForInvoice: records.orderIdsForInvoice,
            getOrderById: records.order,
            fillMissingDates: !snapshot.skipEmptyDays,
          );
          if (items.isEmpty) return failure('没有可导出的订单');
          details = await MealDetailsExportService.generateExcel(
            items: items,
            outputPath: tempPath,
            skipEmptyDays: snapshot.skipEmptyDays,
          );
      }
      final tempFile = File(tempPath);
      if (!await tempFile.exists() || await tempFile.length() == 0) {
        return failure('生成的文件为空，请重试');
      }
      final saved = await fileService.copyToDownloadDirectoryReference(
        tempPath,
        customFileName: fileName,
        subDir: subDir,
      );
      if (saved == null) return failure('保存到下载目录失败');
      return ExportMaterialResult(
        type: type,
        status: ExportMaterialStatus.success,
        file: saved,
        previewPath: tempPath,
        details: details,
        message: saved.name,
      );
    } catch (error, stackTrace) {
      logService.e(
        LogConfig.moduleFile,
        '${type.name} 导出失败',
        error,
        stackTrace,
      );
      if (error is InvalidProrationException) return failure(error.toString());
      if (error is MealProofAttachmentUnavailableException) {
        return failure(
          '${error.orders.length} 笔订单截图缺失或损坏，请在详情中补充',
          issues: [
            for (final order in error.orders)
              if (order.id case final id?)
                (
                  id: id,
                  name: order.shopName.trim().isEmpty
                      ? '未命名店铺'
                      : order.shopName,
                  detail: [
                    order.orderDate ?? '',
                    order.orderNumber,
                  ].where((value) => value.isNotEmpty).join(' · '),
                ),
          ],
        );
      }
      if (error is InvoiceAttachmentUnavailableException) {
        return failure(
          '${error.invoices.length} 张发票附件缺失或损坏，请在详情中补充',
          issues: [
            for (final invoice in error.invoices)
              if (invoice.id case final id?)
                (
                  id: id,
                  name: invoice.sellerName.trim().isEmpty
                      ? '未知商家'
                      : invoice.sellerName,
                  detail: [
                    invoice.invoiceDate ?? '',
                    invoice.invoiceNumber,
                  ].where((value) => value.isNotEmpty).join(' · '),
                ),
          ],
        );
      }
      return failure('导出失败，请重试');
    }
  }

  /// Get selected invoices from invoice IDs
  String _formatTimestamp(DateTime dt) {
    return '${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')}_${dt.hour.toString().padLeft(2, '0')}${dt.minute.toString().padLeft(2, '0')}';
  }
}

class _ExportOptionsLayout extends StatelessWidget {
  const _ExportOptionsLayout({
    required this.counts,
    required this.rows,
    required this.action,
  });

  final List<String> counts;
  final List<Widget> rows;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Text('报销材料', style: theme.textTheme.titleMedium);
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: AppTypography.tabularFigures,
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final bottom = MediaQuery.paddingOf(context).bottom;
        if (bounds.maxWidth >= 480 && bounds.maxHeight < 410) {
          final summary = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              const SizedBox(height: 6),
              for (final count in counts)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(count, style: style),
                ),
            ],
          );
          final insets = EdgeInsets.fromLTRB(14, 10, 12, bottom + 12);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: (bounds.maxWidth * .38).clamp(184.0, 290.0),
                child: SingleChildScrollView(
                  primary: false,
                  padding: insets,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (bounds.maxHeight - insets.vertical).clamp(
                        0.0,
                        double.infinity,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 4, 0, 12),
                          child: summary,
                        ),
                        MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.4,
                          child: action,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(2, 8, 12, bottom + 12),
                  children: rows,
                ),
              ),
            ],
          );
        }
        final inline = bounds.maxHeight < 245;
        return FloatingOverlayLayout(
          bottom: inline ? null : action,
          bodyBuilder: (context, padding) => ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              16 + (inline ? bottom : padding.bottom),
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 16),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    heading,
                    Text(counts.join(' · '), style: style),
                  ],
                ),
              ),
              ...rows,
              if (inline) ...[const SizedBox(height: 14), action],
            ],
          ),
        );
      },
    );
  }
}

class _ExportRequestSnapshot {
  final int revision;
  final List<int> invoiceIds;
  final List<int> orderIds;
  final bool exportMealProof;
  final bool exportInvoice;
  final bool exportMealDetails;
  final bool showInvoiceTimeLabel;
  final String? invoiceRemark;
  final String? mealProofRemark;
  final bool skipEmptyDays;

  const _ExportRequestSnapshot({
    required this.revision,
    required this.invoiceIds,
    required this.orderIds,
    required this.exportMealProof,
    required this.exportInvoice,
    required this.exportMealDetails,
    required this.showInvoiceTimeLabel,
    required this.invoiceRemark,
    required this.mealProofRemark,
    required this.skipEmptyDays,
  });

  bool isSelected(ExportMaterialType type) => switch (type) {
    ExportMaterialType.mealProof => exportMealProof,
    ExportMaterialType.invoice => exportInvoice,
    ExportMaterialType.mealDetails => exportMealDetails,
  };
}
