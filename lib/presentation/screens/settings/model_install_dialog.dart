import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/services/log_config.dart';
import '../../../core/services/log_service.dart';
import '../../../data/services/file_service.dart';
import '../../../data/services/model_asset_service.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_progress.dart';
import '../../widgets/common/glass_alert_dialog.dart';
import '../../widgets/common/glass_bottom_sheet.dart' show GlassActionTile;
import '../../widgets/common/feature_icon.dart';

enum ModelSource {
  zip,
  mirror,
  huggingFace;

  Uri? get repository => switch (this) {
    zip => null,
    mirror => ModelAssetService.hfMirrorRepositoryUrl,
    huggingFace => ModelAssetService.huggingFaceRepositoryUrl,
  };
}

Future<ModelSource?> chooseModelSource(
  BuildContext context, {
  required bool enable,
}) => showDialog<ModelSource>(
  context: context,
  builder: (context) => GlassAlertDialog(
    title: Text(enable ? '安装并启用本地模型' : '安装本地模型'),
    contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GlassActionTile(
          icon: Icons.folder_zip_outlined,
          title: '从 ZIP 安装',
          color: FeatureIcon.orange,
          onTap: () => Navigator.pop(context, ModelSource.zip),
        ),
        for (final source in [ModelSource.mirror, ModelSource.huggingFace])
          GlassActionTile(
            icon: source == ModelSource.mirror
                ? Icons.download
                : Icons.cloud_download_outlined,
            color: source == ModelSource.mirror
                ? FeatureIcon.blue
                : FeatureIcon.indigo,
            title: '在线下载',
            value: source.repository!.host,
            keepValueTogether: true,
            onTap: () => Navigator.pop(context, source),
          ),
      ],
    ),
    actions: [
      HyperAction(
        tone: HyperTone.text,
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  ),
);

enum ModelInstallOutcome { installed, cancelled, dismissed }

/// This route owns its transfer, including retry. A late response can never
/// pop another page or update a disposed dialog.
class ModelInstallDialog extends StatefulWidget {
  const ModelInstallDialog({
    super.key,
    required this.service,
    required this.source,
  });
  final ModelAssetService service;
  final ModelSource source;

  @override
  State<ModelInstallDialog> createState() => _ModelInstallDialogState();
}

class _ModelInstallDialogState extends State<ModelInstallDialog> {
  final _files = FileService();
  ModelDownloadCancellation _cancel = ModelDownloadCancellation();
  ModelDownloadProgress? _progress;
  String? _error;
  bool _installing = false;
  int _retained = 0;
  bool get _zip => widget.source == ModelSource.zip;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _start();
    });
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  void _finish(ModelInstallOutcome result) {
    if (!mounted) return;
    final route = ModalRoute.of<ModelInstallOutcome>(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.pop(context, result);
    } else {
      Navigator.of(context).removeRoute(route, result);
    }
  }

  void _requestCancel() {
    if (_installing || _cancel.cancelled || _zip) return;
    setState(_cancel.cancel);
  }

  void _markInstalling() {
    if (mounted) setState(() => _installing = true);
  }

  Future<void> _start() async {
    setState(() {
      _cancel = ModelDownloadCancellation();
      _progress = null;
      _installing = false;
      _error = null;
      _retained = 0;
    });
    try {
      if (_zip) {
        await widget.service.importZip(onInstalling: _markInstalling);
      } else {
        final bytes = await widget.service.getExistingDownloadSize();
        if (!mounted) return;
        if (_cancel.cancelled) throw const ModelDownloadCancelledException();
        setState(() => _retained = bytes);
        await widget.service.downloadDefaultModel(
          repositoryUrl: widget.source.repository,
          cancellation: _cancel,
          onInstalling: _markInstalling,
          onProgress: (progress) {
            if (mounted && !_cancel.cancelled && !_installing) {
              setState(() => _progress = progress);
            }
          },
        );
      }
      _finish(ModelInstallOutcome.installed);
    } on ModelImportCancelledException {
      _finish(ModelInstallOutcome.dismissed);
    } on ModelDownloadCancelledException {
      _finish(ModelInstallOutcome.cancelled);
    } catch (error, trace) {
      logService.e(LogConfig.moduleLlm, '安装本地模型失败', error, trace);
      if (!mounted) return;
      if (_cancel.cancelled) {
        _finish(ModelInstallOutcome.cancelled);
        return;
      }
      setState(() {
        _error = switch (error) {
          FileSystemException(osError: OSError(errorCode: 28 || 112)) =>
            '存储空间不足，请腾出空间后重试。',
          FileSystemException() => '无法读写模型文件，请检查文件和可用空间。',
          TimeoutException() => '连接超时，请重试或更换下载源。',
          SocketException() => '无法连接下载源，请检查网络或更换来源。',
          HttpException() => '下载源暂时不可用，请重试或更换来源。',
          ModelPackageException(:final message) => message,
          _ when _zip => '请选择包含完整 Qwen3.5-0.8B MNN 模型的 ZIP 文件。',
          FormatException() => '下载的文件不完整或版本已变化，请重试。',
          _ => _installing ? '未能安装模型，请检查可用空间后重试。' : '下载失败，请重试或更换来源。',
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final progress = _progress;
    final cancel = _cancel.cancelled;
    final progressValue =
        progress != null && progress.totalBytes > 0 && !cancel && !_installing
        ? progress.progress
        : null;
    final title = switch ((_zip, error != null, _installing, cancel)) {
      (true, true, _, _) => '导入失败',
      (_, true, true, _) => '安装失败',
      (_, true, _, _) => '下载失败',
      (_, _, true, _) => '正在安装模型',
      (true, _, _, _) => '选择模型压缩包',
      (_, _, _, true) => '正在取消',
      _ => progress?.wasResumed == true ? '继续下载模型' : '正在下载模型',
    };
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final transferring = error == null && !_installing && !_zip;
    final compact =
        transferring && size.width > size.height && size.height < 470;
    final stop = HyperAction(
      tone: HyperTone.text,
      onPressed: cancel ? null : _requestCancel,
      child: const Text('取消'),
    );
    return PopScope<ModelInstallOutcome>(
      canPop: error != null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _requestCancel();
      },
      child: GlassAlertDialog(
        title: compact ? null : Text(title),
        contentPadding: compact
            ? const EdgeInsets.fromLTRB(20, 6, 20, 14)
            : null,
        content: error != null
            ? Semantics(liveRegion: true, child: Text(error))
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (compact)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        stop,
                      ],
                    ),
                  if (!_zip && !_installing) ...[
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 10,
                      children: [
                        Text(
                          widget.source.repository!.host,
                          style: theme.textTheme.bodyMedium,
                        ),
                        if (progress != null)
                          Text('${progress.fileIndex} / ${progress.fileCount}'),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (progress != null)
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        children: [
                          Text(
                            progress.fileName,
                            style: theme.textTheme.titleMedium,
                          ),
                          if (progress.speedBytesPerSecond > 0)
                            Text(
                              '${_files.formatFileSize(progress.speedBytesPerSecond)}/s',
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    if (_retained > 0 && progress == null)
                      Text('已保留 ${_files.formatFileSize(_retained)}'),
                    const SizedBox(height: 12),
                  ],
                  HyperProgress.line(
                    value: progressValue,
                    semanticsLabel: title,
                  ),
                  if (progress != null && !_installing && !cancel) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 12,
                      runSpacing: 6,
                      children: [
                        Text(
                          [
                            _files.formatFileSize(progress.downloadedBytes),
                            if (progress.totalBytes > 0)
                              _files.formatFileSize(progress.totalBytes),
                          ].join(' / '),
                        ),
                        if (progress.skipped)
                          const Text('已校验')
                        else if (progressValue != null)
                          Text('${(progressValue * 100).toStringAsFixed(1)}%'),
                      ],
                    ),
                  ],
                ],
              ),
        actions: error != null
            ? [
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => _finish(ModelInstallOutcome.dismissed),
                  child: const Text('取消'),
                ),
                HyperAction(
                  onPressed: _start,
                  child: Text(_zip ? '重新选择' : '重试'),
                ),
              ]
            : !transferring || compact
            ? null
            : [stop],
      ),
    );
  }
}
