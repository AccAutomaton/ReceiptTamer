import 'dart:io';

import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/invoice_export_service.dart';
import 'package:receipt_tamer/data/services/meal_details_export_service.dart';
import 'package:receipt_tamer/data/services/meal_proof_export_service.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/providers/reimbursement_provider.dart';
import 'package:receipt_tamer/presentation/screens/export/export_completion_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/feature_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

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
  bool _addInvoiceRemark = false; // Whether to add remark
  String? _invoiceRemarkContent; // Remark content

  // Meal proof export options
  bool _addMealProofRemark = false; // Whether to add remark
  String? _mealProofRemarkContent; // Remark content

  // Meal details export options
  bool _skipEmptyDays = true; // Skip days without meal records

  final _revision = LedgerCoordinator.revision;
  bool _isExporting = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final reimbursement = ref.watch(reimbursementProvider);
    final effectiveInvoiceIds = widget.invoiceIds.isNotEmpty
        ? widget.invoiceIds
        : reimbursement.invoiceIds.toList(growable: false);
    final effectiveOrderIds = widget.orderIds.isNotEmpty
        ? widget.orderIds
        : reimbursement.closureOrderIds.toList(growable: false);

    return PopScope(
      canPop: !_isExporting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isExporting) {
          AppNotice.info(context, '正在生成报销材料，完成后即可返回');
        }
      },
      child: GlassPageScaffold(
        appBar: AppBar(title: const Text('导出选项'), elevation: 0),
        body: AbsorbPointer(
          absorbing: _isExporting,
          child: FloatingOverlayLayout(
            bodyBuilder: (context, contentPadding) => ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                contentPadding.bottom + 16,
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
                      Text('报销材料', style: theme.textTheme.titleMedium),
                      Text(
                        '${effectiveInvoiceIds.length} 张发票 · ${effectiveOrderIds.length} 笔订单',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontFeatures: AppTypography.tabularFigures,
                        ),
                      ),
                    ],
                  ),
                ),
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
                      _option(
                        label: '添加用餐证明备注',
                        value: _addMealProofRemark,
                        onTap: _showMealProofRemarkDialog,
                        isRemark: true,
                        remark: _mealProofRemarkContent,
                      ),
                    if (_exportInvoice) ...[
                      _option(
                        label: '在发票上标注订单时间',
                        value: _showInvoiceTimeLabel,
                        onTap: () => setState(
                          () => _showInvoiceTimeLabel = !_showInvoiceTimeLabel,
                        ),
                      ),
                      _option(
                        label: '添加发票备注',
                        value: _addInvoiceRemark,
                        onTap: _showInvoiceRemarkDialog,
                        isRemark: true,
                        remark: _invoiceRemarkContent,
                      ),
                    ],
                    if (_exportMealDetails)
                      _option(
                        label: '明细表跳过无用餐记录的日期',
                        value: _skipEmptyDays,
                        onTap: () =>
                            setState(() => _skipEmptyDays = !_skipEmptyDays),
                      ),
                  ]),
                ],
              ],
            ),
            bottom: AppButton(
              text: _isExporting ? '正在生成报销材料' : '开始导出',
              onPressed: _canExport() ? _handleExport : null,
              isLoading: _isExporting,
              isFullWidth: true,
              type: AppButtonType.primary,
            ),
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
            if (index > 0) const Divider(indent: 16, endIndent: 16, height: 1),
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
      child: Tooltip(
        message: contents,
        child: InkWell(
          onTap: toggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
            child: Row(
              children: [
                FeatureIcon(icon, color: color),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: theme.textTheme.bodyLarge)),
                const SizedBox(width: 6),
                Text(
                  formatLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Checkbox(
                  value: value,
                  onChanged: (next) => onToggle(next ?? false),
                  shape: const CircleBorder(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _option({
    required String label,
    required bool value,
    required VoidCallback onTap,
    bool isRemark = false,
    String? remark,
  }) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      checked: value,
      label: label,
      onTap: onTap,
      value: isRemark && value ? remark : null,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(label, style: theme.textTheme.bodyLarge),
                      if (isRemark && value && remark != null)
                        Text(
                          remark,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (isRemark)
                  Icon(
                    Icons.edit_note_rounded,
                    color: value
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  )
                else
                  Switch(value: value, onChanged: (_) => onTap()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Show dialog for inputting invoice remark
  Future<void> _showInvoiceRemarkDialog() async {
    final controller = TextEditingController(text: _invoiceRemarkContent ?? '');

    final result = await showDialog<String>(
      context: context,
      builder: (context) => GlassAlertDialog(
        title: const Text('发票备注'),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: '请输入备注内容',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          maxLength: 50,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context), // 取消不返回值
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );

    if (mounted) {
      setState(() {
        if (result != null && result.trim().isNotEmpty) {
          // 用户点击确定并输入了内容
          _addInvoiceRemark = true;
          _invoiceRemarkContent = result.trim();
        } else {
          // 用户点击取消或输入了空内容
          _addInvoiceRemark = false;
          _invoiceRemarkContent = null;
        }
      });
    }
  }

  /// Show dialog for inputting meal proof remark
  Future<void> _showMealProofRemarkDialog() async {
    final controller = TextEditingController(
      text: _mealProofRemarkContent ?? '',
    );

    final result = await showDialog<String>(
      context: context,
      builder: (context) => GlassAlertDialog(
        title: const Text('用餐证明备注'),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: '请输入备注内容',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          maxLength: 50,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context), // 取消不返回值
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );

    if (mounted) {
      setState(() {
        if (result != null && result.trim().isNotEmpty) {
          // 用户点击确定并输入了内容
          _addMealProofRemark = true;
          _mealProofRemarkContent = result.trim();
        } else {
          // 用户点击取消或输入了空内容
          _addMealProofRemark = false;
          _mealProofRemarkContent = null;
        }
      });
    }
  }

  Future<void> _handleExport() async {
    if (_isExporting) return;
    final reimbursement = ref.read(reimbursementProvider);
    final snapshot = _ExportRequestSnapshot(
      invoiceIds: List<int>.unmodifiable(
        widget.invoiceIds.isNotEmpty
            ? widget.invoiceIds
            : reimbursement.invoiceIds,
      ),
      orderIds: List<int>.unmodifiable(
        widget.orderIds.isNotEmpty
            ? widget.orderIds
            : reimbursement.closureOrderIds,
      ),
      exportMealProof: _exportMealProof,
      exportInvoice: _exportInvoice,
      exportMealDetails: _exportMealDetails,
      showInvoiceTimeLabel: _showInvoiceTimeLabel,
      invoiceRemark: _addInvoiceRemark ? _invoiceRemarkContent : null,
      mealProofRemark: _addMealProofRemark ? _mealProofRemarkContent : null,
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
      final tempRoot = await getTemporaryDirectory();
      sessionDirectory = await Directory(
        '${tempRoot.path}${Platform.pathSeparator}'
        'receipt_tamer_export_${now.microsecondsSinceEpoch}',
      ).create(recursive: true);
      final directory = sessionDirectory;
      final results = await LedgerCoordinator.run(() async {
        final invoices = await _getSelectedInvoices(snapshot.invoiceIds);
        if (invoices.length != snapshot.invoiceIds.length) {
          throw const LedgerChanged();
        }
        final results = <ExportMaterialResult>[];
        for (final type in ExportMaterialType.values) {
          if (!snapshot.isSelected(type)) {
            results.add(
              ExportMaterialResult(
                type: type,
                status: ExportMaterialStatus.notSelected,
                message: '本次没有选择生成',
              ),
            );
            continue;
          }
          results.add(
            await _exportMaterial(
              type: type,
              snapshot: snapshot,
              invoices: invoices,
              fileService: fileService,
              sessionDirectory: directory,
              subDir: subDir,
              timestamp: timestamp,
            ),
          );
        }

        return results;
      }, revision: _revision);

      if (!mounted) {
        await sessionDirectory.delete(recursive: true);
        return;
      }
      setState(() => _isExporting = false);
      logService.i(
        LogConfig.moduleUi,
        '报销材料导出完成: '
        '${results.where((item) => item.isSuccess).length}/3 项成功',
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ExportCompletionScreen(
            results: results,
            subDir: subDir,
            sessionDirectory: sessionDirectory!,
            fileService: fileService,
          ),
        ),
      );
    } catch (e, stackTrace) {
      if (sessionDirectory != null && await sessionDirectory.exists()) {
        await sessionDirectory.delete(recursive: true);
      }
      if (mounted) {
        logService.e(LogConfig.moduleUi, '导出失败', e, stackTrace);
        AppNotice.error(
          context,
          e is LedgerChanged ? e.toString() : '导出失败，请重试',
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
    required List<Invoice> invoices,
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
    ExportMaterialResult failure(String message) => ExportMaterialResult(
      type: type,
      status: ExportMaterialStatus.failure,
      message: message,
      retry: () => LedgerCoordinator.run(() async {
        if (_revision != LedgerCoordinator.revision) {
          return ExportMaterialResult(
            type: type,
            status: ExportMaterialStatus.failure,
            message: '账本已变化，请返回重新生成整组材料',
          );
        }
        return _exportMaterial(
          type: type,
          snapshot: snapshot,
          invoices: invoices,
          fileService: fileService,
          sessionDirectory: sessionDirectory,
          subDir: subDir,
          timestamp: timestamp,
        );
      }),
    );
    Future<List<int>> getOrderIdsForInvoice(int invoiceId) =>
        ref.read(invoiceProvider.notifier).getOrderIdsForInvoice(invoiceId);
    Future<Order?> getOrderById(int orderId) =>
        ref.read(orderProvider.notifier).getOrderById(orderId);

    try {
      if (invoices.isEmpty) {
        return failure('没有可导出的发票');
      }
      switch (type) {
        case ExportMaterialType.mealProof:
          final items = await MealProofExportService.prepareMealProofItems(
            invoices: invoices,
            getOrderIdsForInvoice: getOrderIdsForInvoice,
            getOrderById: getOrderById,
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
            invoices: invoices,
            getOrderIdsForInvoice: getOrderIdsForInvoice,
            getOrderById: getOrderById,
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
            invoices: invoices,
            getOrderIdsForInvoice: getOrderIdsForInvoice,
            getOrderById: getOrderById,
            fillMissingDates: !snapshot.skipEmptyDays,
          );
          if (items.isEmpty) return failure('没有可导出的订单');
          await MealDetailsExportService.generateExcel(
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
        message: '已保存为 ${saved.name}',
      );
    } catch (error, stackTrace) {
      logService.e(
        LogConfig.moduleFile,
        '${type.name} 导出失败',
        error,
        stackTrace,
      );
      final message = switch (error) {
        MealProofAttachmentUnavailableException() => '$error',
        InvoiceAttachmentUnavailableException() => '$error',
        _ => '导出失败，请重试',
      };
      return failure(message);
    }
  }

  /// Get selected invoices from invoice IDs
  Future<List<Invoice>> _getSelectedInvoices(List<int> invoiceIds) async {
    final invoices = <Invoice>[];
    for (final id in invoiceIds) {
      final invoice = await ref
          .read(invoiceProvider.notifier)
          .getInvoiceById(id);
      if (invoice != null) {
        invoices.add(invoice);
      }
    }
    return invoices;
  }

  String _formatTimestamp(DateTime dt) {
    return '${dt.year}${dt.month.toString().padLeft(2, '0')}${dt.day.toString().padLeft(2, '0')}_${dt.hour.toString().padLeft(2, '0')}${dt.minute.toString().padLeft(2, '0')}';
  }
}

class _ExportRequestSnapshot {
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
