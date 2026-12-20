import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/hyper/preference_page.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';

import '../../../core/services/log_config.dart';
import '../../../core/services/log_service.dart';
import '../../../data/models/llm_backend.dart';
import '../../../data/services/deepseek_adapter.dart';
import '../../../data/services/file_service.dart';
import '../../../data/services/llm_config_service.dart';
import '../../../data/services/model_asset_service.dart';
import '../../providers/ocr_provider.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/feature_icon.dart';
import 'model_install_dialog.dart';
import 'model_provider_card.dart';

final modelAssetServiceProvider = Provider.autoDispose<ModelAssetService>((
  ref,
) {
  final service = ModelAssetService(
    disposeBeforeDelete: () async {
      await ref.read(ocrServiceProvider).llmService?.dispose();
    },
  );
  ref.onDispose(service.dispose);
  return service;
});

class ModelManagementScreen extends ConsumerStatefulWidget {
  const ModelManagementScreen({super.key, this.providerOnly = false});

  final bool providerOnly;

  @override
  ConsumerState<ModelManagementScreen> createState() =>
      _ModelManagementScreenState();
}

class _ModelManagementScreenState extends ConsumerState<ModelManagementScreen> {
  final FileService _fileService = FileService();
  final LlmConfigService _llmConfigService = LlmConfigService();
  ModelAssetService get _modelAssetService =>
      ref.read(modelAssetServiceProvider);
  int _loadRevision = 0;
  int _cachedBytes = 0;
  bool get _busy =>
      _isSaving || _isLoading || _isModelActionRunning || _accountBusy;
  LlmBackendConfig _llmConfig = const LlmBackendConfig();
  ModelAssetStatus? _modelStatus;
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isModelActionRunning = false;
  bool _accountBusy = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final request = ++_loadRevision;
    setState(() => _isLoading = true);
    try {
      final config = await _llmConfigService.load();
      if (!mounted || request != _loadRevision) return;
      _llmConfig = config;
      if (widget.providerOnly) return;
      final service = _modelAssetService;
      final status = await service.getStatus();
      if (!mounted || request != _loadRevision) return;
      final normalizedConfig = _normalizeBackendConfig(config, status);
      if (normalizedConfig.backendType != config.backendType) {
        await _llmConfigService.save(normalizedConfig);
      }
      if (!mounted || request != _loadRevision) return;
      _llmConfig = normalizedConfig;
      _modelStatus = status;
      try {
        final cached = await service.getExistingDownloadSize();
        if (mounted && request == _loadRevision) _cachedBytes = cached;
      } catch (_) {
        if (mounted && request == _loadRevision) _cachedBytes = 0;
      }
    } catch (error, trace) {
      logService.e(LogConfig.moduleLlm, '读取模型状态失败', error, trace);
      if (mounted && request == _loadRevision) {
        _modelStatus = null;
        _cachedBytes = 0;
      }
    } finally {
      if (mounted && request == _loadRevision) {
        setState(() => _isLoading = false);
      }
    }
  }

  LlmBackendConfig _normalizeBackendConfig(
    LlmBackendConfig config,
    ModelAssetStatus status,
  ) {
    if (config.backendType == LlmBackendType.localMnn && !status.installed) {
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

  Future<void> _toggleLocalModel(bool enabled) async {
    if (_llmConfig.connectionId != null) return;
    if (enabled && _modelStatus?.installed != true) {
      await _showInstallOptions(enable: true);
      return;
    }
    final previous = _llmConfig.backendType;
    final next = enabled ? LlmBackendType.localMnn : LlmBackendType.unset;
    await _saveConfig(_llmConfig.copyWith(backendType: next));
    if (!mounted || _llmConfig.backendType != next) return;
    await _syncLocalModelLifecycle(previous, next);
  }

  Future<void> _connectionChanged() async {
    final previous = _llmConfig.backendType;
    await _loadState();
    if (!mounted || previous == _llmConfig.backendType) return;
    await _syncLocalModelLifecycle(previous, _llmConfig.backendType);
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

  Future<void> _showInstallOptions({bool enable = false}) async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _isModelActionRunning = true);
    try {
      final choice = await chooseModelSource(context, enable: enable);
      if (!mounted || choice == null) return;
      final service = _modelAssetService;
      final result = await showDialog<ModelInstallOutcome>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ModelInstallDialog(service: service, source: choice),
      );
      if (!mounted) return;
      await _loadState();
      if (!mounted) return;
      if (result == ModelInstallOutcome.cancelled) {
        AppNotice.info(
          context,
          _cachedBytes > 0
              ? '下载已取消，已保留 ${_fileService.formatFileSize(_cachedBytes)}'
              : '下载已取消',
        );
      } else if (result == ModelInstallOutcome.installed) {
        if (_modelStatus?.installed != true) {
          AppNotice.warning(context, '请重新检查本地模型状态');
          return;
        }
        if (enable || _llmConfig.backendType == LlmBackendType.localMnn) {
          await _toggleLocalModel(true);
          if (!mounted || _llmConfig.backendType != LlmBackendType.localMnn) {
            return;
          }
        }
        AppNotice.success(context, enable ? '已安装并启用本地模型' : '本地模型已安装');
      }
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
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          HyperAction(
            backgroundColor: Theme.of(context).colorScheme.error,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    setState(() => _isModelActionRunning = true);
    try {
      final deleted = await _modelAssetService.deleteDownloadedModel();
      if (!mounted) return;
      // Remove the offline choice even while a cloud connection is active.
      await _llmConfigService.save(const LlmBackendConfig());
      if (!mounted) return;
      await _loadState();
      if (!mounted) return;
      AppNotice.success(
        context,
        deleted ? '本地模型已删除' : '本地模型已不存在',
        duration: const Duration(seconds: 4),
      );
    } catch (error, trace) {
      logService.e(LogConfig.moduleLlm, '删除本地模型失败', error, trace);
      if (!mounted) return;
      await _loadState();
      if (mounted) AppNotice.error(context, '未能删除本地模型，请重试');
    } finally {
      if (mounted) setState(() => _isModelActionRunning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.providerOnly) ref.watch(modelAssetServiceProvider);
    return PreferencePage(
      title: widget.providerOnly ? '模型供应商' : '模型管理',
      tint: const Color(0xFFABAEFF),
      onRefresh: () async {
        if (!_busy) await _loadState();
      },
      children: [
        if (!widget.providerOnly) ...[
          _buildLocalModelCard(),
          const SizedBox(height: 16),
        ],
        _buildExternalModelCard(),
      ],
    );
  }

  Widget _buildLocalModelCard() {
    final status = _modelStatus;
    final installed = status?.installed == true;
    final invalid = status?.state == ModelAssetState.invalid;
    final theme = Theme.of(context);

    return AppCard(
      margin: EdgeInsets.zero,
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const FeatureIcon(
                  Icons.memory,
                  color: FeatureIcon.indigo,
                  size: 38,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('本地模型', style: theme.textTheme.titleLarge),
                ),
                if (_llmConfig.connectionId == null)
                  HyperSwitch(
                    value: _llmConfig.backendType == LlmBackendType.localMnn,
                    onChanged: _busy || status == null
                        ? null
                        : _toggleLocalModel,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _buildInfoRow('模型名称', _llmConfig.local.modelName),
            if (_isLoading)
              const HyperProgress.line(semanticsLabel: '正在检查本地模型状态')
            else
              _buildInfoRow(
                '安装状态',
                switch (status?.state) {
                  ModelAssetState.installed => '已安装 · 文件完整',
                  ModelAssetState.downloading => '下载中',
                  ModelAssetState.missing => '未安装',
                  ModelAssetState.invalid => status?.errorMessage ?? '模型文件不完整',
                  null => '无法读取',
                },
                color: switch (status?.state) {
                  ModelAssetState.installed => theme.colorScheme.primary,
                  ModelAssetState.invalid ||
                  null => Theme.of(context).colorScheme.error,
                  _ => null,
                },
              ),
            if (status != null)
              _buildInfoRow(
                '模型占用',
                _fileService.formatFileSize(status.sizeBytes),
              ),
            if (_cachedBytes > 0)
              _buildInfoRow('下载缓存', _fileService.formatFileSize(_cachedBytes)),
            if (!_isLoading && status == null)
              HyperAction(
                tone: HyperTone.text,
                onPressed: _busy ? null : _loadState,
                child: const Text('重新检查'),
              ),
            const SizedBox(height: 12),
            _installActions(installed: installed, invalid: invalid),
          ],
        ),
      ),
    );
  }

  Widget _installActions({required bool installed, required bool invalid}) {
    final install = HyperAction(
      tone: HyperTone.secondary,
      onPressed: _busy ? null : _showInstallOptions,
      icon: const HyperIcon(Icons.install_mobile),
      child: Text(installed || invalid ? '重新安装' : '安装'),
    );
    if (!installed && !invalid) {
      return SizedBox(width: double.infinity, child: install);
    }
    final remove = HyperAction(
      tone: HyperTone.secondary,
      foregroundColor: Theme.of(context).colorScheme.error,
      onPressed: _busy ? null : _deleteDownloadedModel,
      icon: const HyperIcon(Icons.delete_outline),
      child: const Text('删除'),
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth <
            MediaQuery.textScalerOf(context).scale(16) * 10 + 130) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [install, const SizedBox(height: 8), remove],
          );
        }
        return Row(
          children: [
            Expanded(child: install),
            const SizedBox(width: 12),
            Expanded(child: remove),
          ],
        );
      },
    );
  }

  Widget _buildExternalModelCard() => ModelProviderCard(
    adapter: DeepSeekAdapter.instance,
    enabled: !_isSaving && !_isLoading && !_isModelActionRunning,
    onBusy: (busy) {
      if (mounted) setState(() => _accountBusy = busy);
    },
    onConnectionChanged: _connectionChanged,
  );

  Widget _buildInfoRow(String label, String value, {Color? color}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}
