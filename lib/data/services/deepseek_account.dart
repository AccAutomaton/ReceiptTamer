part of 'deepseek_adapter.dart';

enum ModelProviderField { endpoint, model }

class ModelProviderInputError extends DeepSeekException {
  const ModelProviderInputError(this.field, super.message);
  final ModelProviderField field;
}

/// An HTTPS API root and the selected model. Secrets are never part of this
/// value, the caller's form preferences, or a label shown in a disclosure.
class ModelProviderConfig {
  const ModelProviderConfig({
    this.isDeepSeek = true,
    this.endpoint = 'https://api.deepseek.com',
    this.model = DeepSeekAdapter.modelId,
    this.displayName,
    this.images = false,
  });

  final bool isDeepSeek, images;
  final String endpoint, model;
  final String? displayName;

  String get label =>
      isDeepSeek ? 'DeepSeek' : Uri.tryParse(endpoint)?.host ?? '';
  String get modelLabel => displayName ?? model;
  bool get _priced => isDeepSeek && model == DeepSeekAdapter.modelId;
  bool _sameEndpoint(ModelProviderConfig other) =>
      other.isDeepSeek == isDeepSeek && other.endpoint == endpoint;

  static final _base = RegExp(
    r'^https://(?:[a-z0-9.-]+|\[[0-9a-f:]+\])(?::[0-9]{1,5})?(?:/[a-z0-9_~.-]+)*/?$',
    caseSensitive: false,
  );
  static final _modelId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_./:@+-]{0,255}$');

  ModelProviderConfig validated() {
    const invalidAddress = ModelProviderInputError(
      ModelProviderField.endpoint,
      '请填写 HTTPS 接口根地址，不含账号、查询参数或请求方法',
    );
    final raw = endpoint.trim();
    // Reject ambiguous forms before Uri has a chance to normalize them
    // (empty user info, dot segments, escaped separators, backslashes).
    if (raw.length > 2048 ||
        !_base.hasMatch(raw) ||
        raw.split('/').any((s) => s == '.' || s == '..')) {
      throw invalidAddress;
    }
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.host.split('.').contains('') ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      throw invalidAddress;
    }
    final normalized = uri.toString().replaceFirst(RegExp(r'/$'), '');
    if (isDeepSeek && normalized != 'https://${DeepSeekAdapter.host}') {
      throw const ModelProviderInputError(
        ModelProviderField.endpoint,
        'DeepSeek 官方连接只能使用官方接口地址',
      );
    }
    if (normalized.endsWith('/models') ||
        normalized.endsWith('/chat/completions')) {
      throw invalidAddress;
    }
    final selected = model.trim();
    if (!_modelId.hasMatch(selected)) {
      throw const ModelProviderInputError(
        ModelProviderField.model,
        '请填写有效的模型 ID',
      );
    }
    return ModelProviderConfig(
      isDeepSeek: isDeepSeek,
      endpoint: normalized,
      model: selected,
      displayName: displayName,
      images: !isDeepSeek && images,
    );
  }

  Map<String, Object> _encode() => {
    'isDeepSeek': isDeepSeek,
    'endpoint': endpoint,
    'model': model,
    'images': images,
  };
}

class DeepSeekBalance {
  final String currency;
  final String total;
  final String granted;
  final String toppedUp;
  const DeepSeekBalance({
    required this.currency,
    required this.total,
    required this.granted,
    required this.toppedUp,
  });

  static List<DeepSeekBalance> _parse(Object? data) {
    if (data is! List || data.isEmpty) throw DeepSeekAdapter._invalid;
    return List.unmodifiable(
      data.map((info) {
        if (info is! Map || !const {'CNY', 'USD'}.contains(info['currency'])) {
          throw DeepSeekAdapter._invalid;
        }
        String amount(String field) {
          final value = info[field];
          if (value is! String ||
              !RegExp(r'^-?\d{1,20}(\.\d{1,20})?$').hasMatch(value)) {
            throw DeepSeekAdapter._invalid;
          }
          return value;
        }

        return DeepSeekBalance(
          currency: info['currency'] as String,
          total: amount('total_balance'),
          granted: amount('granted_balance'),
          toppedUp: amount('topped_up_balance'),
        );
      }),
    );
  }

  Map<String, String> _encode() => {
    'currency': currency,
    'total_balance': total,
    'granted_balance': granted,
    'topped_up_balance': toppedUp,
  };
}

class DeepSeekAccount {
  const DeepSeekAccount({
    this.connectionId,
    this.provider = const ModelProviderConfig(),
    this.modelIds = const [],
    this.modelNames = const {},
    this.balances = const [],
    this.available = true,
    this.supportsImages = true,
    this.contextTokens,
    this.refreshedAt,
    this.hasLegacy = false,
    this.canReuseLegacy = false,
    this.today = const DeepSeekUsage(),
    this.month = const DeepSeekUsage(),
  });
  final String? connectionId;
  final ModelProviderConfig provider;
  final List<String> modelIds;
  final Map<String, String> modelNames;
  final List<DeepSeekBalance> balances;
  final bool available;
  final bool supportsImages;
  final int? contextTokens;
  final DateTime? refreshedAt;
  final bool hasLegacy;
  final bool canReuseLegacy;
  final DeepSeekUsage today;
  final DeepSeekUsage month;
  bool get connected => connectionId != null;
}

/// No SharedPreferences fallback. A failed vault write leaves the prior
/// credentials in place and cannot opt the user in to cloud recognition.
class DeepSeekVault {
  const DeepSeekVault();
  static const _channel = MethodChannel(
    'com.acautomaton.receipt.tamer/deepseek',
  );

  Future<String?> read() async {
    if (!Platform.isAndroid) return null;
    return _channel.invokeMethod<String>('read');
  }

  Future<void> write(String json) => _channel.invokeMethod<void>('write', json);
}

class _AccountStore {
  _AccountStore(this._vault, this.prefs, this._data, this._previous);

  final DeepSeekVault _vault;
  final SharedPreferences prefs;
  final Map<String, dynamic> _data;
  String? _previous;

  static Future<_AccountStore> load(
    DeepSeekVault vault,
    SharedPreferences prefs,
  ) async {
    final value = await vault.read();
    final data = value == null
        ? <String, dynamic>{}
        : jsonDecode(value) as Map<String, dynamic>;
    final store = _AccountStore(vault, prefs, data, value);
    await store._migrate();
    return store;
  }

  String? get id => _data['id'] as String?;
  String? get key => _data['key'] as String?;
  ModelProviderConfig get provider {
    // Credentials created before provider selection were official Flash only.
    if (!_data.containsKey('provider')) return const ModelProviderConfig();
    final value = _data['provider'] as Map;
    return ModelProviderConfig(
      isDeepSeek: value['isDeepSeek'] as bool,
      endpoint: value['endpoint'] as String,
      model: value['model'] as String,
      displayName: (_data['modelNames'] as Map?)?[value['model']] as String?,
      images: value['images'] as bool,
    ).validated();
  }

  bool get available => _data['available'] != false;
  bool get supportsImages => _data['supportsImages'] == true;
  Map<String, dynamic>? get _legacy => _data['legacy'] as Map<String, dynamic>?;

  // Explicitly selected provider and known origin are both required. Never
  // infer credentials from a URL or silently use a dormant provider's key.
  String? get reusableKey {
    final active = _legacy?['cloud'];
    if (active is! Map || active['provider'] != 'deepSeek') return null;
    final endpoint = active['endpoint'];
    if (endpoint is! String ||
        !RegExp(
          r'^https://api\.deepseek\.com(?:/v1)?/?$',
          caseSensitive: false,
        ).hasMatch(endpoint.trim())) {
      return null;
    }
    final key = active['apiKey'];
    return key is String && key.trim().isNotEmpty ? key.trim() : null;
  }

  Future<void> _save() async {
    final raw = jsonEncode(_data);
    await _vault.write(raw);
    try {
      if (await _vault.read() != raw) throw DeepSeekAdapter._storage;
      _previous = raw;
    } catch (_) {
      // Even when the platform write succeeded, a failing verification must
      // not displace a previously usable connection.
      await _vault.write(_previous ?? '{}');
      throw DeepSeekAdapter._storage;
    }
  }

  Future<void> _migrate() async {
    final config = LlmBackendConfig.readPreferences(
      prefs.getString(LlmBackendConfig.preferenceKey),
    );
    final hasCloud =
        config.containsKey('cloud') || config.containsKey('cloudConfigs');
    if (config.isEmpty || (!hasCloud && config['schema'] == 2)) return;
    if (hasCloud) {
      // Retry-safe if the process died after vault commit and before replacing
      // the old preferences entry. Neither original copy is dropped on failure.
      _data['legacy'] = config;
      await _save();
    }
    final sanitized = {
      'schema': 2,
      'backendType': config['backendType'] == LlmBackendType.localMnn.name
          ? LlmBackendType.localMnn.name
          : LlmBackendType.unset.name,
    };
    try {
      final ok = await prefs.setString(
        LlmBackendConfig.preferenceKey,
        jsonEncode(sanitized),
      );
      if (!ok) throw DeepSeekAdapter._storage;
    } catch (_) {
      await prefs.reload();
      throw DeepSeekAdapter._storage;
    }
  }

  Future<void> activate(
    String nextKey,
    ModelProviderConfig nextProvider,
    List<String> modelIds,
    Map<String, String> modelNames,
    List<DeepSeekBalance> balances,
    bool available,
    bool supportsImages,
    int? contextTokens,
    DateTime now,
  ) async {
    final previous = provider;
    if (id == null ||
        nextKey != key ||
        !previous._sameEndpoint(nextProvider) ||
        previous.model != nextProvider.model ||
        previous.images != nextProvider.images) {
      _data['id'] = const Uuid().v4();
    }
    _data.addAll({
      'key': nextKey,
      'provider': nextProvider._encode(),
      'modelIds': modelIds,
      'modelNames': modelNames,
      'balances': [for (final b in balances) b._encode()],
      'available': available,
      'supportsImages': supportsImages,
      'contextTokens': contextTokens,
      'refreshedAt': now.millisecondsSinceEpoch,
    });
    // The active secret has a single owner after reuse. Keep unrelated stale
    // configurations encrypted and inactive until their explicit deletion.
    final legacy = _legacy;
    if (legacy != null && nextProvider.isDeepSeek) {
      bool matches(Map config) =>
          config['provider'] == 'deepSeek' &&
          config['apiKey'] is String &&
          (config['apiKey'] as String).trim() == nextKey;
      if (legacy['cloud'] case Map cloud when matches(cloud)) {
        legacy.remove('cloud');
      }
      if (legacy['cloudConfigs'] case Map configs) {
        configs.removeWhere((_, cfg) => cfg is Map && matches(cfg));
      }
      if (!_hasOldConnection(legacy)) _data.remove('legacy');
    }
    await _save();
  }

  static bool _hasOldConnection(Map<String, dynamic>? legacy) {
    if (legacy == null) return false;
    bool used(Object? entry) =>
        entry is Map &&
        ((entry['apiKey'] ?? '') != '' ||
            (entry['modelName'] ?? '') != '' ||
            (entry['provider'] == 'custom' &&
                (entry['endpoint'] ?? '') != '') ||
            (entry['extraParamsJson'] != null &&
                entry['extraParamsJson'] != '' &&
                entry['extraParamsJson'] !=
                    '{"thinking":{"type":"disabled"}}'));
    final configs = legacy['cloudConfigs'];
    return used(legacy['cloud']) ||
        (configs is Map && configs.values.any(used));
  }

  Future<void> clear({required bool legacy}) async {
    if (legacy) {
      _data.remove('legacy');
    } else {
      _data.removeWhere((k, _) => k != 'legacy');
    }
    await _save();
  }

  DeepSeekAccount view(DateTime now) {
    final usage = id == null ? null : _UsageLog(prefs, id!);
    final selected = provider;
    return DeepSeekAccount(
      connectionId: id,
      provider: selected,
      modelIds: List<String>.unmodifiable(
        _data['modelIds'] as List? ?? const [],
      ),
      modelNames: Map<String, String>.unmodifiable(
        _data['modelNames'] as Map? ?? const {},
      ),
      available: available,
      supportsImages: supportsImages,
      contextTokens: _data['contextTokens'] as int?,
      balances: id == null || !selected.isDeepSeek
          ? const []
          : DeepSeekBalance._parse(_data['balances']),
      refreshedAt: id == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(_data['refreshedAt'] as int),
      hasLegacy: _hasOldConnection(_legacy),
      canReuseLegacy: reusableKey != null,
      today:
          usage?.summary(now, today: true, priced: selected._priced) ??
          const DeepSeekUsage(),
      month:
          usage?.summary(now, today: false, priced: selected._priced) ??
          const DeepSeekUsage(),
    );
  }
}
