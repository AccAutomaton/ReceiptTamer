import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/llm_backend.dart';
import 'deepseek_adapter.dart';

/// A verified connection supplies the recognition backend and image capability.
/// Preferences only remember the local choice to restore after disconnection.
class LlmConfigService {
  LlmConfigService({DeepSeekAdapter? adapter})
    : adapter = adapter ?? DeepSeekAdapter.instance;
  final DeepSeekAdapter adapter;

  Future<LlmBackendConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    DeepSeekAccount account;
    try {
      account = await adapter.account();
    } on DeepSeekException {
      // A device storage problem must not block manual input or local MNN.
      account = const DeepSeekAccount();
    }
    if (account.connected) {
      return LlmBackendConfig(
        backendType: LlmBackendType.openAiCompatible,
        connectionId: account.connectionId,
        cloud: OpenAiCompatibleConfig(
          endpoint: account.provider.endpoint,
          modelName: account.provider.model,
          isMultimodal: account.supportsImages,
        ),
      );
    }
    try {
      final data = LlmBackendConfig.readPreferences(
        prefs.getString(LlmBackendConfig.preferenceKey),
      );
      final choice = LlmBackendTypeCodec.fromName(
        data['backendType'] as String?,
      );
      return LlmBackendConfig(
        backendType: choice == LlmBackendType.localMnn
            ? LlmBackendType.localMnn
            : LlmBackendType.unset,
      );
    } catch (_) {
      return const LlmBackendConfig();
    }
  }

  Future<void> save(LlmBackendConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    final previous = LlmBackendConfig.readPreferences(
      prefs.getString(LlmBackendConfig.preferenceKey),
    );
    // Never overwrite a legacy credential until migration has been verified.
    if (previous.containsKey('cloud') || previous.containsKey('cloudConfigs')) {
      await adapter.account();
    }
    if (config.backendType == LlmBackendType.openAiCompatible &&
        config.connectionId != null) {
      if ((await adapter.account()).connectionId != config.connectionId) {
        throw const DeepSeekException('连接已变更，请重新确认');
      }
      // A cloud snapshot must never replace the saved offline choice.
      return;
    }
    final local = config.backendType == LlmBackendType.localMnn;
    final ok = await prefs.setString(
      LlmBackendConfig.preferenceKey,
      jsonEncode({
        'schema': 2,
        'backendType':
            (local ? LlmBackendType.localMnn : LlmBackendType.unset).name,
      }),
    );
    if (!ok) {
      await prefs.reload();
      throw const DeepSeekException('无法保存识别设置');
    }
  }
}
