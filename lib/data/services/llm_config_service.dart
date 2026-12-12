import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/llm_backend.dart';
import 'deepseek_adapter.dart';

/// Preferences store only the form's local selection and the opaque ID of the
/// connected account the user opted in to. Changing credentials invalidates it.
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
    try {
      final data = LlmBackendConfig.readPreferences(
        prefs.getString(LlmBackendConfig.preferenceKey),
      );
      final choice = LlmBackendTypeCodec.fromName(
        data['backendType'] as String?,
      );
      final matches =
          account.connected && account.connectionId == data['connectionId'];
      return LlmBackendConfig(
        backendType: choice == LlmBackendType.openAiCompatible && !matches
            ? LlmBackendType.unset
            : choice,
        connectionId: account.connectionId,
        cloud: account.connected
            ? OpenAiCompatibleConfig(
                endpoint: 'https://${DeepSeekAdapter.host}',
                modelName: DeepSeekAdapter.modelId,
                isMultimodal:
                    matches && account.supportsImages && data['image'] == true,
              )
            : const OpenAiCompatibleConfig(),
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
    var method = config.backendType;
    if (method == LlmBackendType.openAiCompatible) {
      if (config.connectionId == null) {
        method = LlmBackendType.unset;
      } else if ((await adapter.account()).connectionId !=
          config.connectionId) {
        throw const DeepSeekException('连接已变更，请重新确认');
      }
    }
    final ok = await prefs.setString(
      LlmBackendConfig.preferenceKey,
      jsonEncode({
        'schema': 2,
        'backendType': method.name,
        'connectionId': config.connectionId,
        'image': config.cloud.isMultimodal && config.connectionId != null,
      }),
    );
    if (!ok) {
      await prefs.reload();
      throw const DeepSeekException('无法保存识别设置');
    }
  }
}
