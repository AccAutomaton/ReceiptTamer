import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:receipt_tamer/data/models/app_version.dart';
import 'package:receipt_tamer/data/services/update_preferences.dart';
import 'package:receipt_tamer/data/services/update_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/utils/project_links.dart';
import 'package:receipt_tamer/presentation/widgets/common/release_notes.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';

enum _UpdateChoice { install, ignore, later }

class UpdateDialog {
  static Future<void> show(
    BuildContext context,
    AppVersion latestVersion, {
    UpdateService? updateService,
    void Function(String? apkPath)? onApkDownloaded,
    VoidCallback? onIgnore,
    VoidCallback? onLater,
  }) async {
    final fileSize = latestVersion.formattedFileSize;
    final notes = latestVersion.changelog?.trim() ?? '';
    final hasDownload = latestVersion.downloadUrl?.isNotEmpty == true;
    final choice = await showDialog<_UpdateChoice>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => GlassAlertDialog(
        title: Text('发现新版本 ${latestVersion.version}'),
        scrollable: true,
        content: fileSize == null && notes.isEmpty
            ? null
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (fileSize != null)
                    Text(
                      '安装包 $fileSize',
                      textAlign: TextAlign.center,
                      style: Theme.of(dialogContext).textTheme.bodyMedium
                          ?.copyWith(
                            color: Theme.of(
                              dialogContext,
                            ).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  if (fileSize != null && notes.isNotEmpty)
                    const SizedBox(height: 14),
                  if (notes.isNotEmpty) ReleaseNotes(notes),
                ],
              ),
        actions: [
          HyperAction(
            onPressed: () =>
                Navigator.pop(dialogContext, _UpdateChoice.install),
            child: Text(hasDownload ? '立即更新' : '查看发布页'),
          ),
          HyperAction(
            tone: HyperTone.secondary,
            onPressed: () => Navigator.pop(dialogContext, _UpdateChoice.later),
            child: const Text('稍后提醒'),
          ),
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(dialogContext, _UpdateChoice.ignore),
            child: const Text('忽略此版本'),
          ),
        ],
      ),
    );
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case _UpdateChoice.ignore:
        if (onIgnore != null) {
          onIgnore();
        } else {
          try {
            await UpdatePreferences.setIgnoredVersion(latestVersion.version);
          } catch (_) {
            if (context.mounted) AppNotice.error(context, '未能保存忽略设置');
          }
        }
      case _UpdateChoice.later:
        onLater?.call();
      case _UpdateChoice.install:
        if (!hasDownload) {
          await openProjectPage(context, releases: true);
          return;
        }
        try {
          await UpdatePreferences.clearIgnoredVersion();
        } catch (_) {
          // A preferences failure shouldn't block a manual install.
        }
        if (!context.mounted) return;
        await startDownloadAndInstall(
          context,
          latestVersion,
          updateService: updateService,
          onApkDownloaded: onApkDownloaded,
        );
    }
  }

  static Future<void> startDownloadAndInstall(
    BuildContext context,
    AppVersion version, {
    UpdateService? updateService,
    void Function(String? apkPath)? onApkDownloaded,
  }) async {
    if (version.downloadUrl?.isNotEmpty != true) {
      AppNotice.warning(
        context,
        '没有可用的安装包',
        actionLabel: '查看发布页',
        onAction: () => openProjectPage(context, releases: true),
      );
      return;
    }
    final service = updateService ?? UpdateService();
    try {
      final isWifi = await service.isWifiConnection();
      if (!context.mounted) return;
      if (!isWifi) {
        final proceed = await _confirm(
          context,
          title: '未连接 Wi-Fi',
          message:
              '下载${version.formattedFileSize == null ? "安装包" : " ${version.formattedFileSize}"} 可能会使用移动数据。',
          action: '继续下载',
        );
        if (!proceed || !context.mounted) return;
      }
      while (context.mounted) {
        final existing = await service.getExistingDownloadSize(
          version.downloadUrl!,
        );
        if (!context.mounted) return;
        final result = await showDialog<DownloadResult>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _DownloadDialog(
            service: service,
            version: version,
            existing: existing,
          ),
        );
        if (result == null || !context.mounted) return;
        final path = result.filePath;
        if (!result.success || path == null) {
          final retry = await _confirm(
            context,
            title: '下载失败',
            message: _downloadError(result.errorMessage),
            action: '重试',
          );
          if (!retry) return;
          continue;
        }

        final permission = await Permission.requestInstallPackages.request();
        if (!context.mounted) return;
        if (!permission.isGranted) {
          final open = await _confirm(
            context,
            title: '需要安装权限',
            message: '安装包已保留。请允许此应用安装更新后重试。',
            action: '去设置',
          );
          if (open &&
              context.mounted &&
              !await openAppSettings() &&
              context.mounted) {
            AppNotice.error(context, '无法打开应用设置');
          }
          return;
        }
        onApkDownloaded?.call(path);
        final installed = await service.installApk(
          path,
          targetVersion: version.version,
        );
        if (!installed) {
          onApkDownloaded?.call(null);
          if (context.mounted) AppNotice.error(context, '无法启动安装，请重试');
        }
        return;
      }
    } catch (_) {
      if (context.mounted) AppNotice.error(context, '更新失败，请重试');
    } finally {
      if (updateService == null) service.dispose();
    }
  }

  static String _downloadError(String? error) {
    final message = switch (error) {
      '安装包下载不完整' || '续传位置不一致' || '下载尚未结束' || '没有可用的下载源' => error!,
      String s when RegExp(r'^服务器返回 HTTP \d{3}$').hasMatch(s) => s,
      String s when s.contains('FileSystemException') => '无法写入安装包，请检查存储空间',
      _ => '无法获取完整安装包',
    };
    return '$message。重试时将保留可续传的部分。';
  }

  static Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String message,
    required String action,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => GlassAlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            HyperAction(
              tone: HyperTone.secondary,
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            HyperAction(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;
}

class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({
    required this.service,
    required this.version,
    required this.existing,
  });
  final UpdateService service;
  final AppVersion version;
  final int existing;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  DownloadProgress? _progress;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closed) unawaited(_download());
    });
  }

  Future<void> _download() async {
    DownloadResult result;
    try {
      result = await widget.service.downloadApkWithResume(
        widget.version.downloadUrl!,
        expectedTotalBytes: widget.version.fileSize,
        onProgress: (progress) {
          if (mounted && !_closed) setState(() => _progress = progress);
        },
      );
    } catch (_) {
      result = const DownloadResult(success: false);
    }
    if (_closed || !mounted) return;
    _closed = true;
    final route = ModalRoute.of(context)!;
    if (route.isCurrent) {
      Navigator.pop(context, result);
    } else if (route.isActive) {
      // A newer route may be on top, e.g. a file shared into the app.
      Navigator.of(context).removeRoute(route);
    }
  }

  void _cancel() {
    if (_closed) return;
    _closed = true;
    widget.service.cancelDownload();
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final progress = _progress;
    return PopScope<DownloadResult>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancel();
      },
      child: GlassAlertDialog(
        title: Text(widget.existing > 0 ? '继续下载' : '正在下载'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            HyperProgress.line(value: progress?.progress),
            const SizedBox(height: 12),
            if (progress == null)
              Text('正在连接下载源（镜像优先）', style: muted)
            else ...[
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    '${(progress.progress * 100).toStringAsFixed(1)}%',
                    style: theme.textTheme.titleLarge,
                  ),
                  Text('${progress.formattedSpeed}/s', style: muted),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${progress.formattedDownloaded} / ${progress.formattedTotal}',
                style: muted,
              ),
            ],
          ],
        ),
        actions: [
          HyperAction(
            tone: HyperTone.secondary,
            onPressed: () {
              _cancel();
              Navigator.pop(context);
            },
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }
}
