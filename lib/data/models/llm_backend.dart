import 'dart:convert';
import 'dart:typed_data';

/// Keep the stored enum value for compatibility with the existing form routes.
/// Only verified provider connections can activate the cloud option.
enum LlmBackendType { unset, localMnn, openAiCompatible }

extension LlmBackendTypeCodec on LlmBackendType {
  static LlmBackendType fromName(String? value) {
    return LlmBackendType.values.firstWhere(
      (type) => type.name == value,
      orElse: () => LlmBackendType.unset,
    );
  }
}

/// Public projection for the disclosure UI. Credentials stay in the adapter.
class OpenAiCompatibleConfig {
  final String endpoint;
  final String modelName;
  final bool isMultimodal;

  const OpenAiCompatibleConfig({
    this.endpoint = '',
    this.modelName = '',
    this.isMultimodal = false,
  });

  bool get isConfigured => endpoint.isNotEmpty && modelName.isNotEmpty;

  OpenAiCompatibleConfig copyWith({bool? isMultimodal}) =>
      OpenAiCompatibleConfig(
        endpoint: endpoint,
        modelName: modelName,
        isMultimodal: isMultimodal ?? this.isMultimodal,
      );
}

class LocalMnnConfig {
  final String modelName;
  const LocalMnnConfig({this.modelName = 'Qwen3.5-0.8B-MNN-Text-Only'});
}

class LlmBackendConfig {
  static const preferenceKey = 'llm.backend.config.v1';
  static Map<String, dynamic> readPreferences(String? raw) {
    if (raw == null || raw.trim().isEmpty) return {};
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  final LlmBackendType backendType;
  final LocalMnnConfig local;
  final OpenAiCompatibleConfig cloud;
  final String? connectionId;

  const LlmBackendConfig({
    this.backendType = LlmBackendType.unset,
    this.local = const LocalMnnConfig(),
    this.cloud = const OpenAiCompatibleConfig(),
    this.connectionId,
  });

  bool get isConfigured => switch (backendType) {
    LlmBackendType.unset => false,
    LlmBackendType.localMnn => true,
    LlmBackendType.openAiCompatible =>
      connectionId != null && cloud.isConfigured,
  };

  LlmBackendConfig copyWith({
    LlmBackendType? backendType,
    LocalMnnConfig? local,
    OpenAiCompatibleConfig? cloud,
    String? connectionId,
  }) => LlmBackendConfig(
    backendType: backendType ?? this.backendType,
    local: local ?? this.local,
    cloud: cloud ?? this.cloud,
    connectionId: connectionId ?? this.connectionId,
  );
}

class LlmCompletion {
  final String text;
  const LlmCompletion({required this.text});
}

class LlmRequest {
  const LlmRequest(this.prompt, {this.imageBytes, this.mimeType});
  final String prompt;
  final Uint8List? imageBytes;
  final String? mimeType;
}
