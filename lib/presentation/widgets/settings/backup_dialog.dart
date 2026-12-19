import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';

import '../../../data/models/backup_metadata.dart';
import '../../../data/services/backup_service.dart';
import '../../../data/services/file_service.dart';
import '../../../data/services/ledger_coordinator.dart';
import '../../providers/ledger_refresh.dart';
import '../../screens/export/saved_files_screen.dart';
import '../common/app_button.dart';
import '../common/app_notice.dart';
import '../common/glass_bottom_sheet.dart';
import '../common/feature_icon.dart';
import 'backup_restore_review.dart';

typedef _Archive = ({
  String name,
  String file,
  String? cache,
  BackupMetadata metadata,
  bool versionWarning,
});

/// Backup dialog for creating and restoring backups
class BackupDialog extends ConsumerStatefulWidget {
  const BackupDialog({super.key, this.backupService, this.source});

  final SavedDocument? source;

  final BackupService? backupService;

  @override
  ConsumerState<BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends ConsumerState<BackupDialog> {
  late final BackupService _backupService;
  bool _isLoading = false;
  double? _progress;
  _Archive? _selected;
  ({String title, String reason, bool reselect})? _failure;
  String _statusMessage = '';
  String _currentAppVersion = '';

  @override
  void initState() {
    super.initState();
    _backupService = widget.backupService ?? BackupService();
    _loadAppVersion();
    if (widget.source case final source?) unawaited(_restoreBackup(source));
  }

  Future<void> _loadAppVersion() async {
    final packageInfo = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() {
        _currentAppVersion = packageInfo.version;
      });
    }
  }

  Future<void> _createBackup() async {
    if (_isLoading) return;
    final fileService = FileService();
    String? tempPath;

    try {
      setState(() {
        _isLoading = true;
        _progress = 0.0;
        _statusMessage = '正在创建备份...';
      });

      final now = DateTime.now();
      final dateDir =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final subDir = 'backup/$dateDir';

      // Create backup in temp directory first
      final tempDir = await getTemporaryDirectory();
      final fileName =
          'ReceiptTamer_Backup_${now.toString().substring(0, 10)}.zip';
      tempPath = '${tempDir.path}/$fileName';

      final result = await _backupService.createBackup(
        tempPath,
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _progress = progress;
            });
          }
        },
      );

      if (!mounted) return;

      if (!result.success) {
        setState(() => _isLoading = false);
        _showErrorDialog('备份失败', result.errorMessage ?? '未知错误');
        return;
      }

      // Copy to Download/ReceiptTamer/backup/YYYYMMDD
      setState(() {
        _statusMessage = '正在保存文件...';
        _progress = null;
      });

      final savedPath = await fileService.copyToDownloadDirectory(
        tempPath,
        customFileName: fileName,
        subDir: subDir,
      );

      if (mounted) {
        setState(() => _isLoading = false);

        if (savedPath != null) {
          // Navigate to saved files screen to show backup files
          await fileService.deleteTempFile(tempPath);
          tempPath = null;
          if (!mounted) return;
          Navigator.pop(context, subDir);
        } else {
          _showErrorDialog('备份失败', '保存到下载目录失败');
        }
      }
    } catch (_) {
      _showErrorDialog('备份失败', '无法创建备份，请检查可用空间后重试。');
    } finally {
      if (tempPath != null) await fileService.deleteTempFile(tempPath);
    }
  }

  @override
  void dispose() {
    _discardSelection();
    super.dispose();
  }

  void _discardSelection() {
    final cache = _selected?.cache;
    _selected = null;
    if (cache != null) unawaited(FileService().deleteTempFile(cache));
  }

  Future<void> _openExternally() async {
    final opened = await FileService().openDownloadedFile(widget.source!.file);
    if (mounted && !opened) AppNotice.error(context, '没有可打开 ZIP 的应用');
  }

  Future<void> _restoreBackup([SavedDocument? source]) async {
    if (_isLoading) return;
    String? pickedCache;
    setState(() {
      _isLoading = true;
      _progress = null;
      _statusMessage = source == null ? '正在选择备份文件' : '正在读取本机备份';
    });
    try {
      final String fileName;
      final String zipPath;
      if (source != null) {
        final staged = await FileService().stageSavedDocument(source);
        if (staged == null) {
          _showErrorDialog('无法读取备份', '文件已移动或不可用，请刷新目录后重试。');
          return;
        }
        pickedCache = staged;
        zipPath = staged;
        fileName = source.file.name;
      } else {
        final result = await FilePicker.platform.pickFiles(
          dialogTitle: '选择备份文件',
          type: FileType.custom,
          allowedExtensions: ['zip'],
        );
        if (result == null || result.files.isEmpty) return;
        final picked = result.files.first;
        final pickedPath = picked.path;
        if (pickedPath == null || pickedPath.isEmpty) {
          _showErrorDialog('无法读取备份', '请重新选择本机可读取的 ZIP 文件。', reselect: true);
          return;
        }
        fileName = picked.name;
        zipPath = pickedPath;
        // Never delete the user's original or other pending attachments.
        if (Platform.isAndroid) {
          final pickerDir = path.join(
            (await getTemporaryDirectory()).path,
            'file_picker',
          );
          if (path.isWithin(pickerDir, zipPath)) pickedCache = zipPath;
        }
      }
      if (!mounted) return;
      setState(() => _statusMessage = '正在验证备份文件');
      final validation = await _backupService.validateBackup(zipPath);
      if (!mounted) return;
      final metadata = validation.metadata;
      if (!validation.isValid || metadata == null) {
        _showErrorDialog(
          '备份文件无效',
          validation.errorMessage ?? '请选择本应用创建的备份。',
          reselect: true,
        );
        return;
      }
      if (!validation.canRestore) {
        _showErrorDialog('无法还原', '备份的数据库版本高于当前版本，请更新应用后再试。');
        return;
      }
      _selected = (
        name: fileName,
        file: zipPath,
        cache: pickedCache,
        metadata: metadata,
        versionWarning: validation.needsVersionWarning,
      );
      pickedCache = null;
    } catch (_) {
      _showErrorDialog('无法读取备份', '请检查文件是否可用后重新选择。', reselect: true);
    } finally {
      if (pickedCache != null) await FileService().deleteTempFile(pickedCache);
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _restoreValidated(RestoreMode restoreMode) async {
    final selected = _selected;
    if (_isLoading || selected == null) return;
    setState(() {
      _selected = null;
      _isLoading = true;
      _progress = 0;
      _statusMessage = '正在还原数据';
    });
    try {
      final generation = LedgerCoordinator.generation;
      final restoreResult = await _backupService.restoreBackup(
        selected.file,
        restoreMode,
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _progress = progress;
            });
          }
        },
      );

      if (!mounted) return;
      final changed = LedgerCoordinator.generation != generation;
      final refreshed =
          !restoreResult.success && !changed ||
          await refreshLedgerProviders(ref.container, keepInvoiceFilter: false);
      if (!mounted) return;
      if (!restoreResult.success) {
        _showErrorDialog(
          changed ? '请核对还原结果' : '还原失败',
          restoreResult.errorMessage ?? '请检查文件和可用空间后重试。',
        );
        return;
      }
      final warnings = [
        if (restoreResult.warningMessage case final String message
            when message.isNotEmpty)
          message,
        if (!refreshed) '数据已还原，请下拉刷新列表。',
      ];
      if (warnings.isEmpty) {
        _showSuccessNotice('数据还原成功');
      } else {
        _showWarningNotice(warnings.join('\n'));
      }
      Navigator.pop(context);
    } catch (_) {
      _showErrorDialog('请核对还原结果', '无法确认还原状态，请先检查账本和可用空间。');
    } finally {
      final cache = selected.cache;
      if (cache != null) await FileService().deleteTempFile(cache);
    }
  }

  void _showSuccessNotice(String message) {
    AppNotice.success(context, message, duration: const Duration(seconds: 4));
  }

  void _showWarningNotice(String message) {
    AppNotice.warning(context, message, duration: const Duration(seconds: 5));
  }

  void _showErrorDialog(String title, String message, {bool reselect = false}) {
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _failure = (title: title, reason: message, reselect: reselect);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _failure;
    if (error != null) {
      void close() {
        if (widget.source != null) {
          Navigator.pop(context);
        } else {
          setState(() => _failure = null);
        }
      }

      final reselect = widget.source == null && error.reselect;
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) close();
        },
        child: GlassAlertDialog(
          title: Text(error.title),
          content: Text(error.reason),
          actions: [
            HyperAction(
              onPressed: close,
              tone: reselect || widget.source != null
                  ? HyperTone.text
                  : HyperTone.primary,
              child: Text(reselect || widget.source != null ? '返回' : '确定'),
            ),
            if (widget.source != null)
              HyperAction(
                onPressed: _openExternally,
                child: const Text('其他应用打开'),
              )
            else if (reselect)
              HyperAction(
                onPressed: () {
                  close();
                  _restoreBackup();
                },
                child: const Text('重新选择'),
              ),
          ],
        ),
      );
    }
    final selection = _selected;
    if (selection != null) {
      return BackupRestoreReview(
        fileName: selection.name,
        metadata: selection.metadata,
        versionWarning: selection.versionWarning,
        appVersion: _currentAppVersion,
        databaseVersion: _backupService.databaseVersion,
        onCancel: widget.source != null
            ? () => Navigator.pop(context)
            : () => setState(_discardSelection),
        onOpen: widget.source != null ? _openExternally : null,
        onRestore: _restoreValidated,
      );
    }
    final progress = _progress;
    return PopScope(
      canPop: !_isLoading,
      child: GlassAlertDialog(
        title: const Text('备份与还原'),
        content: _isLoading
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (progress == null) ...[
                    const HyperProgress(),
                    const SizedBox(height: 16),
                  ],
                  Text(_statusMessage, textAlign: TextAlign.center),
                  if (progress != null) ...[
                    const SizedBox(height: 12),
                    HyperProgress.line(value: progress),
                    const SizedBox(height: 8),
                    Text('${(progress * 100).round()}%'),
                  ],
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppButton(
                    text: '创建备份',
                    icon: const HyperIcon(Icons.backup),
                    onPressed: _createBackup,
                    isFullWidth: true,
                  ),
                  const SizedBox(height: 16),
                  Text('还原备份', style: theme.textTheme.titleSmall),
                  GlassActionTile(
                    icon: Icons.folder,
                    color: FeatureIcon.orange,
                    title: '本机备份',
                    onTap: () => Navigator.pop(context, 'backup'),
                  ),
                  GlassActionTile(
                    icon: Icons.restore,
                    title: '选择 ZIP 文件',
                    onTap: _restoreBackup,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '当前版本 $_currentAppVersion · 订单、发票、关联、图片和 PDF\n助手对话与撤销记录仅留在本机。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
        actions: _isLoading
            ? null
            : [
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => Navigator.pop(context),
                  child: const Text('关闭'),
                ),
              ],
      ),
    );
  }
}

/// Show backup dialog
Future<void> showBackupDialog(
  BuildContext context, {
  BackupService? backupService,
  SavedDocument? source,
}) async {
  final directory = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (context) =>
        BackupDialog(backupService: backupService, source: source),
  );
  if (directory != null && context.mounted) {
    await showSavedFilesScreen(context, initialSubDir: directory);
  }
}
