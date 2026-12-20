import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;

import 'package:receipt_tamer/core/services/log_config.dart';
import 'package:receipt_tamer/core/services/log_service.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/services/file_service.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/meal_details_export_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_tooltip.dart';
import 'package:receipt_tamer/presentation/screens/export/meal_details_preview_screen.dart';
import 'package:receipt_tamer/presentation/screens/export/saved_files_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_button.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';

enum ExportMaterialType { mealProof, invoice, mealDetails }

enum ExportMaterialStatus { success, failure, notSelected }

typedef ExportMaterialRetry = Future<ExportMaterialResult> Function();

typedef ExportAttachmentIssue = ({int id, String name, String detail});

class ExportMaterialResult {
  final ExportMaterialType type;
  final ExportMaterialStatus status;
  final DownloadedFileReference? file;
  final String? previewPath;
  final MealDetailsSheet? details;
  final String? message;
  final ExportMaterialRetry? retry;
  final List<ExportAttachmentIssue> issues;

  const ExportMaterialResult({
    required this.type,
    required this.status,
    this.file,
    this.previewPath,
    this.details,
    this.message,
    this.retry,
    this.issues = const [],
  });

  String get title => switch (type) {
    ExportMaterialType.mealProof => '用餐证明',
    ExportMaterialType.invoice => '发票',
    ExportMaterialType.mealDetails => '用餐明细',
  };

  String get format => switch (type) {
    ExportMaterialType.mealProof || ExportMaterialType.invoice => 'PDF',
    ExportMaterialType.mealDetails => 'XLSX',
  };

  bool get isSuccess =>
      status == ExportMaterialStatus.success &&
      file != null &&
      previewPath != null;
}

typedef ExportZipBuilder =
    Future<DownloadedFileReference?> Function(
      List<ExportMaterialResult> results,
    );

class ExportCompletionScreen extends StatefulWidget {
  final List<ExportMaterialResult> results;
  final String subDir;
  final Directory sessionDirectory;
  final FileService? fileService;
  final ExportZipBuilder? zipBuilder;
  final int? revision;

  const ExportCompletionScreen({
    required this.results,
    required this.subDir,
    required this.sessionDirectory,
    this.fileService,
    this.zipBuilder,
    this.revision,
    super.key,
  });

  @override
  State<ExportCompletionScreen> createState() => _ExportCompletionScreenState();
}

class _ExportCompletionScreenState extends State<ExportCompletionScreen> {
  late final FileService _fileService;
  late List<ExportMaterialResult> _results;
  ExportMaterialType? _retrying;
  bool get _writing => _isCreatingZip || _retrying != null;
  bool get _busy => _writing || _isSharingAll;
  bool _isSharingAll = false;
  bool _isCreatingZip = false;

  bool get _outdated =>
      widget.revision != null && widget.revision != LedgerCoordinator.revision;

  void _refreshActions() {
    if (mounted && _outdated) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    LedgerCoordinator.changed.addListener(_refreshActions);
    _fileService = widget.fileService ?? FileService();
    _results = List<ExportMaterialResult>.of(widget.results);
  }

  @override
  void dispose() {
    LedgerCoordinator.changed.removeListener(_refreshActions);
    unawaited(_deleteSessionDirectory());
    super.dispose();
  }

  Future<void> _deleteSessionDirectory() async {
    try {
      if (await widget.sessionDirectory.exists()) {
        await widget.sessionDirectory.delete(recursive: true);
      }
    } catch (error, stackTrace) {
      logService.w(LogConfig.moduleFile, '清理导出会话临时目录失败: $error\n$stackTrace');
    }
  }

  List<ExportMaterialResult> get _successfulResults =>
      _results.where((result) => result.isSuccess).toList(growable: false);

  Future<void> _retry(ExportMaterialResult result) async {
    final retry = result.retry;
    if (retry == null || _busy || _outdated) return;
    setState(() => _retrying = result.type);
    try {
      final updated = await retry();
      if (!mounted) return;
      setState(() {
        final index = _results.indexWhere((item) => item.type == result.type);
        if (index != -1) _results[index] = updated;
      });
      if (updated.isSuccess) {
        AppNotice.success(context, '${updated.title}已重新生成');
      } else {
        AppNotice.error(context, updated.message ?? '${updated.title}重试失败');
      }
    } catch (error, trace) {
      logService.e(LogConfig.moduleFile, '重新生成报销材料失败', error, trace);
      if (mounted) AppNotice.error(context, '重试失败，请稍后再试');
    } finally {
      if (mounted) setState(() => _retrying = null);
    }
  }

  Future<void> _inspect(ExportMaterialResult result) async {
    if (_busy || _outdated || result.issues.isEmpty) return;
    final orders = result.type == ExportMaterialType.mealProof;
    final issues = result.issues;
    final id = issues.length == 1
        ? issues.single.id
        : await showGlassContentBottomSheet<int>(
            context: context,
            useRootNavigator: true,
            isScrollControlled: true,
            builder: (sheet) => ListView.builder(
              shrinkWrap: true,
              itemCount: issues.length,
              itemBuilder: (context, index) {
                final issue = issues[index];
                return HyperPreference(
                  title: Text(issue.name),
                  detail: Text(issue.detail),
                  trailing: const HyperIcon(Icons.chevron_right),
                  onTap: () => Navigator.pop(sheet, issue.id),
                );
              },
            ),
          );
    if (id == null || !mounted || _outdated || _busy) return;
    await context.push(orders ? '/orders/$id' : '/invoices/$id');
  }

  Future<void> _open(ExportMaterialResult result) async {
    final file = result.file;
    if (file != null && await _fileService.openDownloadedFile(file)) return;
    if (!mounted) return;
    AppNotice.error(
      context,
      '未能在其他应用中打开${result.title}',
      actionLabel: '预览',
      onAction: () {
        if (mounted) unawaited(_preview(result));
      },
    );
  }

  Future<void> _preview(ExportMaterialResult result) async {
    if (_busy || ModalRoute.of(context)?.isCurrent != true) return;
    final localPath = result.previewPath;
    final details = result.details;
    final Widget page;
    if (result.type == ExportMaterialType.mealDetails && details != null) {
      page = MealDetailsPreviewScreen(
        sheet: details,
        onShare: () => _share(result),
      );
    } else if (localPath != null &&
        result.type != ExportMaterialType.mealDetails &&
        File(localPath).existsSync()) {
      page = FullScreenPdfPreview(
        filePath: localPath,
        onShare: () => _share(result),
      );
    } else {
      AppNotice.error(context, '预览已失效，请打开已保存的文件');
      return;
    }
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _share(ExportMaterialResult result) async {
    final file = result.file;
    if (file == null) return;
    final shared = await _fileService.shareFile(
      file.uri,
      file.name,
      _fileService.getMimeType(file.name),
    );
    if (!shared && mounted) AppNotice.error(context, '分享${result.title}失败');
  }

  Future<void> _shareAll() async {
    final successfulResults = _successfulResults;
    if (_busy || successfulResults.isEmpty) return;
    setState(() => _isSharingAll = true);
    try {
      final shared = await _fileService.shareFiles(
        successfulResults.map((result) => result.file!).toList(growable: false),
      );
      if (!shared && mounted) AppNotice.error(context, '分享全部失败');
    } finally {
      if (mounted) setState(() => _isSharingAll = false);
    }
  }

  Future<void> _shareZip() async {
    final successfulResults = _successfulResults;
    if (_busy || successfulResults.isEmpty) return;
    setState(() => _isCreatingZip = true);
    try {
      final zipFile = await (widget.zipBuilder ?? _buildZip)(successfulResults);
      if (!mounted) return;
      if (zipFile == null) {
        AppNotice.error(context, 'ZIP 打包失败');
        return;
      }
      final shared = await _fileService.shareFile(
        zipFile.uri,
        zipFile.name,
        'application/zip',
      );
      if (!shared && mounted) AppNotice.error(context, 'ZIP 分享失败');
    } catch (error, stackTrace) {
      logService.e(LogConfig.moduleFile, 'ZIP 打包失败', error, stackTrace);
      if (mounted) AppNotice.error(context, 'ZIP 打包失败');
    } finally {
      if (mounted) setState(() => _isCreatingZip = false);
    }
  }

  Future<DownloadedFileReference?> _buildZip(
    List<ExportMaterialResult> results,
  ) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final zipName = '报销材料_$timestamp.zip';
    final zipPath = path.join(widget.sessionDirectory.path, zipName);
    final encoder = ZipFileEncoder();
    encoder.create(zipPath);
    try {
      for (final result in results) {
        final source = File(result.previewPath!);
        if (!await source.exists() || await source.length() == 0) {
          throw FileSystemException('待打包文件不可用', source.path);
        }
        await encoder.addFile(source);
      }
    } finally {
      await encoder.close();
    }
    final zip = File(zipPath);
    if (!await zip.exists() || await zip.length() == 0) return null;
    return _fileService.copyToDownloadDirectoryReference(
      zip.path,
      customFileName: zipName,
      subDir: widget.subDir,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final successCount = _successfulResults.length;
    final failureCount = _results
        .where((result) => result.status == ExportMaterialStatus.failure)
        .length;
    final hasFailures = failureCount > 0;
    final canShare = successCount > 0 && !_busy;
    final status = [
      if (successCount > 0) '已保存 $successCount 项',
      if (hasFailures) '$failureCount 项失败',
      if (successCount == 0 && !hasFailures) '未选择材料',
    ].join(' · ');

    return PopScope(
      key: const ValueKey('export-completion-pop-scope'),
      canPop: !_writing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _writing) {
          AppNotice.info(
            context,
            _isCreatingZip ? '正在打包 ZIP，完成后即可返回' : '正在重新生成，完成后即可返回',
          );
        }
      },
      child: GlassPageScaffold(
        appBar: HyperBar(
          title: Text(hasFailures || successCount == 0 ? '导出结果' : '导出完成'),
          actions: [
            if (successCount > 0)
              HyperIconAction(
                tooltip: '查看下载目录',
                icon: const HyperIcon(Icons.folder_open_outlined),
                onPressed: _busy
                    ? null
                    : () => showSavedFilesScreen(
                        context,
                        initialSubDir: widget.subDir,
                      ),
              ),
          ],
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            MediaQuery.paddingOf(context).bottom + 20,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 6, 18),
              child: Row(
                children: [
                  HyperIcon(
                    hasFailures
                        ? Icons.error_outline
                        : successCount > 0
                        ? Icons.task_alt
                        : Icons.info_outline,
                    color: hasFailures
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                    size: 24,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(status, style: theme.textTheme.titleMedium),
                  ),
                ],
              ),
            ),
            if (_outdated)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppButton(
                  text: '账本已更新，重新选择',
                  type: AppButtonType.outlined,
                  isFullWidth: true,
                  onPressed: _busy ? null : () => Navigator.maybePop(context),
                ),
              ),
            ..._results.map(
              (result) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _MaterialResultCard(
                  result: result,
                  retrying: _retrying == result.type,
                  busy: _busy,
                  outdated: _outdated,
                  onInspect: () => _inspect(result),
                  onRetry: () => _retry(result),
                  onOpen: () => _open(result),
                  onPreview: () => _preview(result),
                  onShare: () => _share(result),
                ),
              ),
            ),
            const SizedBox(height: 8),
            AppButton(
              text: '分享全部成功项',
              icon: const HyperIcon(Icons.share_outlined, size: 19),
              isFullWidth: true,
              isLoading: _isSharingAll,
              onPressed: canShare ? _shareAll : null,
            ),
            const SizedBox(height: 10),
            HyperTooltip(
              message: '只打包本次成功项，保留单独保存的文件',
              child: AppButton(
                text: '打包 ZIP 后分享',
                icon: const HyperIcon(Icons.folder_zip_outlined, size: 19),
                type: AppButtonType.outlined,
                isFullWidth: true,
                isLoading: _isCreatingZip,
                onPressed: canShare ? _shareZip : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MaterialResultCard extends StatelessWidget {
  final ExportMaterialResult result;
  final bool retrying;
  final bool busy;
  final VoidCallback onRetry;
  final VoidCallback onInspect;
  final bool outdated;
  final VoidCallback onOpen;
  final VoidCallback onPreview;
  final VoidCallback onShare;

  const _MaterialResultCard({
    required this.result,
    required this.retrying,
    required this.busy,
    required this.onRetry,
    required this.onInspect,
    required this.outdated,
    required this.onOpen,
    required this.onPreview,
    required this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isSuccess = result.isSuccess;
    final isFailure = result.status == ExportMaterialStatus.failure;
    final (icon, color, label) = switch (result.status) {
      ExportMaterialStatus.success => (
        Icons.check_circle_outline,
        colors.primary,
        '已导出',
      ),
      ExportMaterialStatus.failure => (
        Icons.error_outline,
        colors.error,
        '导出失败',
      ),
      ExportMaterialStatus.notSelected => (
        Icons.insert_drive_file_outlined,
        colors.onSurfaceVariant,
        '未选择',
      ),
    };

    return AppCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.all(14),
      backgroundColor: isFailure
          ? colors.errorContainer.withValues(alpha: 0.24)
          : AppPalette.cardFillFor(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 5,
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HyperIcon(icon, color: color, size: 22),
                      const SizedBox(width: 10),
                      Text(result.title, style: theme.textTheme.titleMedium),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: FittedBox(
                  alignment: Alignment.centerRight,
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        result.format,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        label,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (result.message case final message?
              when isSuccess || isFailure) ...[
            const SizedBox(height: 8),
            if (isSuccess && result.file?.name == message)
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              Text(
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: isFailure ? colors.error : colors.onSurfaceVariant,
                ),
              ),
          ],
          if (isSuccess) ...[
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final showIcons =
                    constraints.maxWidth / 3 >=
                    44 + MediaQuery.textScalerOf(context).scale(14) * 2.2;
                return Row(
                  children: [
                    for (final (text, symbol, action) in [
                      ('打开', Icons.open_in_new, onOpen),
                      ('预览', Icons.visibility_outlined, onPreview),
                      ('分享', Icons.share_outlined, onShare),
                    ])
                      Expanded(
                        child: HyperAction(
                          tone: HyperTone.text,
                          onPressed: busy ? null : action,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          icon: showIcons ? HyperIcon(symbol, size: 17) : null,
                          child: Text(text),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          if (isFailure && !outdated && result.retry != null) ...[
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                if (result.issues.isNotEmpty)
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: busy ? null : onInspect,
                    child: Text(
                      result.type == ExportMaterialType.mealProof
                          ? '查看订单'
                          : '查看发票',
                    ),
                  ),
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: busy ? null : onRetry,
                  icon: retrying
                      ? const SizedBox.square(
                          dimension: 16,
                          child: HyperProgress(strokeWidth: 2),
                        )
                      : const HyperIcon(Icons.refresh, size: 18),
                  child: Text(retrying ? '正在重试' : '重试'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
