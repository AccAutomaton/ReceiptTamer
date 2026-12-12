import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/llm_backend.dart';
import '../../../data/services/file_service.dart';
import '../../../data/services/llm_config_service.dart';
import '../../../data/services/model_asset_service.dart';
import '../../../data/services/deepseek_adapter.dart';
import '../../providers/ocr_provider.dart';
import '../../widgets/common/app_notice.dart';
import 'deepseek_connection_card.dart';
import '../../widgets/common/scroll_edge_fog.dart';

enum _ModelInstallChoice { importZip, downloadHfMirror, downloadHuggingFace }

class ModelManagementScreen extends ConsumerStatefulWidget {
  const ModelManagementScreen({super.key, this.deepSeekFirst = false});

  final bool deepSeekFirst;

  @override
  ConsumerState<ModelManagementScreen> createState() =>
      _ModelManagementScreenState();
}

class _ModelManagementScreenState extends ConsumerState<ModelManagementScreen> {
  final FileService _fileService = FileService();
  final LlmConfigService _llmConfigService = LlmConfigService();
  late final ModelAssetService _modelAssetService;
  LlmBackendConfig _llmConfig = const LlmBackendConfig();
  ModelAssetStatus? _modelStatus;
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isModelActionRunning = false;
  bool _accountBusy = false;

  @override
  void initState() {
    super.initState();
    _modelAssetService = ModelAssetService(
      disposeBeforeDelete: () async {
        await ref.read(ocrServiceProvider).llmService?.dispose();
      },
    );
    _loadState();
  }

  Future<void> _loadState() async {
    setState(() => _isLoading = true);
    try {
      final config = await _llmConfigService.load();
      if (!mounted) return;
      setState(() => _llmConfig = config);
      final status = await _modelAssetService.getStatus();
      final normalizedConfig = _normalizeBackendConfig(config, status);
      if (normalizedConfig.backendType != config.backendType) {
        await _llmConfigService.save(normalizedConfig);
      }
      if (!mounted) return;
      setState(() {
        _llmConfig = normalizedConfig;
        _modelStatus = status;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  LlmBackendConfig _normalizeBackendConfig(
    LlmBackendConfig config,
    ModelAssetStatus status,
  ) {
    if (config.backendType == LlmBackendType.localMnn && !status.installed) {
      return config.copyWith(backendType: LlmBackendType.unset);
    }
    if (config.backendType == LlmBackendType.openAiCompatible &&
        config.connectionId == null) {
      return config.copyWith(backendType: LlmBackendType.unset);
    }
    return config;
  }

  Future<void> _saveConfig(LlmBackendConfig config) async {
    setState(() => _isSaving = true);
    try {
      await _llmConfigService.save(config);
      if (!mounted) return;
      setState(() {
        _llmConfig = config;
      });
    } on DeepSeekException catch (error) {
      if (mounted) AppNotice.error(context, error.message);
    } catch (_) {
      if (mounted) AppNotice.error(context, '设置未保存，请重试');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _toggleBackend(LlmBackendType backendType, bool enabled) async {
    if (enabled) {
      if (backendType == LlmBackendType.localMnn && !_canEnableLocalModel()) {
        return;
      }
      if (backendType == LlmBackendType.openAiCompatible &&
          !_canEnableExternalModel()) {
        return;
      }
    }

    final previousType = _llmConfig.backendType;
    final nextType = enabled
        ? backendType
        : _llmConfig.backendType == backendType
        ? LlmBackendType.unset
        : _llmConfig.backendType;
    await _saveConfig(_llmConfig.copyWith(backendType: nextType));
    if (!mounted || _llmConfig.backendType != nextType) return;
    await _syncLocalModelLifecycle(previousType, nextType);
  }

  Future<void> _syncLocalModelLifecycle(
    LlmBackendType previousType,
    LlmBackendType nextType,
  ) async {
    final llmService = ref.read(ocrServiceProvider).llmService;
    if (nextType == LlmBackendType.localMnn) {
      await llmService?.preloadIfConfiguredLocalModel();
      return;
    }
    if (previousType == LlmBackendType.localMnn) {
      await llmService?.dispose();
    }
  }

  bool _canEnableLocalModel() {
    final status = _modelStatus;
    if (status?.installed != true) {
      AppNotice.warning(
        context,
        '请先安装本地模型',
        duration: const Duration(seconds: 4),
      );
      return false;
    }
    return true;
  }

  bool _canEnableExternalModel() {
    if (_llmConfig.connectionId == null) {
      AppNotice.warning(
        context,
        '请先连接 DeepSeek',
        duration: const Duration(seconds: 4),
      );
      return false;
    }
    return true;
  }

  Future<void> _showInstallOptions() async {
    final choice = await showDialog<_ModelInstallChoice>(
      context: context,
      builder: (context) => GlassAlertDialog(
        title: const Text('安装本地模型'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildInstallOptionButton(
              icon: Icons.folder_zip_outlined,
              label: '从 ZIP 安装',
              choice: _ModelInstallChoice.importZip,
            ),
            const SizedBox(height: 8),
            _buildInstallOptionButton(
              icon: Icons.download,
              label: '在线下载',
              choice: _ModelInstallChoice.downloadHfMirror,
            ),
            const SizedBox(height: 8),
            _buildInstallOptionButton(
              icon: Icons.cloud_download_outlined,
              label: '在线下载（huggingface.co）',
              choice: _ModelInstallChoice.downloadHuggingFace,
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;

    switch (choice) {
      case _ModelInstallChoice.importZip:
        await _importModelZip();
        break;
      case _ModelInstallChoice.downloadHfMirror:
        await _showModelDownloadDialog(
          repositoryUrl: ModelAssetService.hfMirrorRepositoryUrl,
          sourceLabel: 'hf-mirror.com',
        );
        break;
      case _ModelInstallChoice.downloadHuggingFace:
        await _showModelDownloadDialog(
          repositoryUrl: ModelAssetService.huggingFaceRepositoryUrl,
          sourceLabel: 'huggingface.co',
        );
        break;
    }
  }

  Widget _buildInstallOptionButton({
    required IconData icon,
    required String label,
    required _ModelInstallChoice choice,
  }) {
    final effectiveLabel = switch (choice) {
      _ModelInstallChoice.downloadHfMirror => '在线下载（hf-mirror.com）',
      _ModelInstallChoice.downloadHuggingFace => '在线下载（huggingface.co）',
      _ => label,
    };
    return OutlinedButton.icon(
      onPressed: () => Navigator.pop(context, choice),
      icon: Icon(icon),
      label: Text(effectiveLabel),
    );
  }

  Future<void> _showModelDownloadDialog({
    required Uri repositoryUrl,
    required String sourceLabel,
  }) async {
    setState(() => _isModelActionRunning = true);
    final existingSize = await _modelAssetService.getExistingDownloadSize();
    ModelDownloadProgress? progressInfo;
    void Function(void Function())? dialogSetState;
    var dialogShown = false;
    var cancelRequested = false;

    if (mounted) {
      dialogShown = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            dialogSetState = setDialogState;
            final resumed = progressInfo?.wasResumed ?? existingSize > 0;
            final progress = progressInfo?.progress;
            final currentFileText = progressInfo == null
                ? '下载源：$sourceLabel'
                : '下载源：$sourceLabel\n正在下载第 ${progressInfo!.fileIndex} / ${progressInfo!.fileCount} 个模型文件：${progressInfo!.fileName}';
            return GlassAlertDialog(
              title: Row(
                children: [
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(resumed ? '继续下载模型' : '正在下载模型')),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(value: progress),
                  const SizedBox(height: 16),
                  Text(
                    currentFileText,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    progress == null
                        ? '准备下载...'
                        : '${(progress * 100).clamp(0, 100).toStringAsFixed(1)}%',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (progressInfo != null) ...[
                    Text(
                      '${_fileService.formatFileSize(progressInfo!.downloadedBytes)} / '
                      '${_fileService.formatFileSize(progressInfo!.totalBytes)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '下载速度: ${_fileService.formatFileSize(progressInfo!.speedBytesPerSecond)}/s',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ] else if (existingSize > 0)
                    Text(
                      '已保留部分下载: ${_fileService.formatFileSize(existingSize)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: cancelRequested
                      ? null
                      : () {
                          setDialogState(() => cancelRequested = true);
                        },
                  child: Text(cancelRequested ? '正在取消...' : '取消'),
                ),
              ],
            );
          },
        ),
      );
    }

    try {
      await _modelAssetService.downloadDefaultModel(
        resume: true,
        repositoryUrl: repositoryUrl,
        shouldCancel: () => cancelRequested,
        onProgress: (progress) {
          if (!mounted || dialogSetState == null) return;
          dialogSetState!(() => progressInfo = progress);
        },
      );
      if (!mounted) return;
      if (dialogShown) Navigator.of(context, rootNavigator: true).pop();
      await _loadState();
      if (!mounted) return;
      AppNotice.success(
        context,
        '本地模型已安装',
        duration: const Duration(seconds: 4),
      );
    } on ModelDownloadCancelledException {
      if (!mounted) return;
      if (dialogShown) Navigator.of(context, rootNavigator: true).pop();
      AppNotice.warning(
        context,
        '下载已取消，已下载部分会保留',
        duration: const Duration(seconds: 4),
      );
    } catch (e) {
      if (!mounted) return;
      if (dialogShown) Navigator.of(context, rootNavigator: true).pop();
      final retry = await showDialog<bool>(
        context: context,
        builder: (context) => GlassAlertDialog(
          title: const Text('下载失败'),
          content: Text('模型下载失败: $e\n\n已下载的部分会保留，重试时将从断点继续。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('重试'),
            ),
          ],
        ),
      );
      if (retry == true && mounted) {
        await _showModelDownloadDialog(
          repositoryUrl: repositoryUrl,
          sourceLabel: sourceLabel,
        );
      }
    } finally {
      if (mounted) setState(() => _isModelActionRunning = false);
    }
  }

  Future<void> _importModelZip() async {
    setState(() => _isModelActionRunning = true);
    try {
      await _modelAssetService.importZip();
      await _loadState();
      if (!mounted) return;
      AppNotice.success(
        context,
        '本地模型已安装',
        duration: const Duration(seconds: 4),
      );
    } catch (e) {
      if (!mounted) return;
      AppNotice.error(
        context,
        '模型安装失败: $e',
        duration: const Duration(seconds: 4),
      );
    } finally {
      if (mounted) setState(() => _isModelActionRunning = false);
    }
  }

  Future<void> _deleteDownloadedModel() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => GlassAlertDialog(
        title: const Text('删除本地模型'),
        content: const Text('将删除已下载或导入的本地 MNN 模型，不会删除订单和发票数据。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _isModelActionRunning = true);
    try {
      await _modelAssetService.deleteDownloadedModel();
      if (_llmConfig.backendType == LlmBackendType.localMnn) {
        await _saveConfig(
          _llmConfig.copyWith(backendType: LlmBackendType.unset),
        );
      }
      await _loadState();
      if (!mounted) return;
      AppNotice.success(
        context,
        '本地模型已删除',
        duration: const Duration(seconds: 4),
      );
    } finally {
      if (mounted) setState(() => _isModelActionRunning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('模型管理')),
      body: ScrollEdgeFog(
        showBottom: false,
        child: RefreshIndicator(
          onRefresh: () async {
            if (!_accountBusy && !_isSaving) await _loadState();
          },
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              16 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              if (widget.deepSeekFirst) ...[
                _buildExternalModelCard(),
                const SizedBox(height: 16),
              ],
              _buildModeGuide(),
              const SizedBox(height: 16),
              _buildLocalModelCard(),
              if (!widget.deepSeekFirst) ...[
                const SizedBox(height: 16),
                _buildExternalModelCard(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeGuide() {
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '选择适合你的录入方式',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              '识别是可选项。关闭两种识别方式即可手工填写。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            const _ModeGuideRow(
              icon: Icons.edit_note,
              title: '纯手工',
              description: '立即开始 · 数据不离开设备 · 无模型调用费用',
            ),
            const SizedBox(height: 12),
            const _ModeGuideRow(
              icon: Icons.phone_android,
              title: '本地模型',
              description: '首次下载和加载较慢 · 全程本机处理 · 无云端调用费用',
            ),
            const SizedBox(height: 12),
            const _ModeGuideRow(
              icon: Icons.cloud_outlined,
              title: '云端模型',
              description: '通常更快 · 经确认后发送至 DeepSeek · 可能产生服务商费用',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocalModelCard() {
    final status = _modelStatus;
    final installed = status?.installed == true;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildCardHeader(
              icon: Icons.memory,
              title: '本地模型',
              enabled: _llmConfig.backendType == LlmBackendType.localMnn,
              onEnabledChanged:
                  _isSaving ||
                      _isLoading ||
                      _accountBusy ||
                      _isModelActionRunning
                  ? null
                  : (value) => _toggleBackend(LlmBackendType.localMnn, value),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_isLoading)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  _buildStatusBadge(status),
                const SizedBox(width: 10),
                Expanded(child: Text(_statusDescription(status))),
              ],
            ),
            const SizedBox(height: 14),
            _buildInfoRow('模型名称', _llmConfig.local.modelName),
            const SizedBox(height: 8),
            _buildInfoRow('安装状态', _statusLabel(status)),
            const SizedBox(height: 8),
            _buildInfoRow(
              '占用空间',
              (status?.sizeBytes ?? 0) > 0
                  ? _fileService.formatFileSize(status!.sizeBytes)
                  : '0 B',
            ),
            const SizedBox(height: 16),
            if (!installed)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _isModelActionRunning ? null : _showInstallOptions,
                  icon: _isModelActionRunning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.install_mobile),
                  label: const Text('安装'),
                ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _isModelActionRunning
                          ? null
                          : _showInstallOptions,
                      icon: const Icon(Icons.download),
                      label: const Text('重新安装'),
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isModelActionRunning
                          ? null
                          : _deleteDownloadedModel,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('删除'),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildExternalModelCard() => DeepSeekConnectionCard(
    adapter: DeepSeekAdapter.instance,
    enabled: !_isSaving && !_isLoading && !_isModelActionRunning,
    recognition: _llmConfig.backendType == LlmBackendType.openAiCompatible,
    sendImages: _llmConfig.cloud.isMultimodal,
    onBusy: (busy) {
      if (mounted) setState(() => _accountBusy = busy);
    },
    onConnectionChanged: _loadState,
    onRecognitionChanged: (value) =>
        _toggleBackend(LlmBackendType.openAiCompatible, value),
    onImagesChanged: (value) => _saveConfig(
      _llmConfig.copyWith(
        cloud: _llmConfig.cloud.copyWith(isMultimodal: value),
      ),
    ),
  );

  Widget _buildCardHeader({
    required IconData icon,
    required String title,
    required bool enabled,
    required ValueChanged<bool>? onEnabledChanged,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      children: [
        Icon(icon, color: colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Switch.adaptive(value: enabled, onChanged: onEnabledChanged),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(child: Text(value, style: theme.textTheme.bodySmall)),
      ],
    );
  }

  Widget _buildStatusBadge(ModelAssetStatus? status) {
    final colorScheme = Theme.of(context).colorScheme;
    final label = _statusLabel(status);
    final color = switch (status?.state) {
      ModelAssetState.installed => Colors.green,
      ModelAssetState.invalid => colorScheme.error,
      ModelAssetState.downloading => colorScheme.primary,
      _ => colorScheme.onSurfaceVariant,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String _statusLabel(ModelAssetStatus? status) {
    return switch (status?.state) {
      ModelAssetState.installed => '已安装',
      ModelAssetState.invalid => '需修复',
      ModelAssetState.downloading => '下载中',
      _ => '未安装',
    };
  }

  String _statusDescription(ModelAssetStatus? status) {
    if (_isLoading) return '正在检查本地模型状态...';
    if (status == null) return '无法读取本地模型状态。';
    return switch (status.state) {
      ModelAssetState.installed => '模型文件完整，可用于本地 AI 分析。',
      ModelAssetState.invalid => status.errorMessage ?? '模型文件不完整，请重新安装。',
      ModelAssetState.downloading => '模型正在下载中。',
      ModelAssetState.missing => '尚未安装本地模型，可在线下载或导入本地 ZIP。',
    };
  }
}

class _ModeGuideRow extends StatelessWidget {
  const _ModeGuideRow({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '$title：$description',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
