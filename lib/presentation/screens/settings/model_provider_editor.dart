import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';

import '../../../data/services/deepseek_adapter.dart';
import '../../widgets/common/app_text_field.dart';

/// Editing is local. Changing a dropdown never transmits a credential.
class ModelProviderEditor extends StatefulWidget {
  const ModelProviderEditor({
    super.key,
    required this.account,
    required this.enabled,
    required this.onConnect,
    required this.onOpenPlatform,
    required this.onCancel,
  });
  final DeepSeekAccount account;
  final bool enabled;
  final void Function(ModelProviderConfig config, {bool paste, bool reuse})
  onConnect;
  final VoidCallback onOpenPlatform, onCancel;

  @override
  State<ModelProviderEditor> createState() => _ModelProviderEditorState();
}

class _ModelProviderEditorState extends State<ModelProviderEditor> {
  ModelProviderConfig get _original => widget.account.provider;
  late bool _official = _original.isDeepSeek;
  late bool _images = !_original.isDeepSeek && _original.images;
  late final _url = TextEditingController(
    text: _original.isDeepSeek ? '' : _original.endpoint,
  );
  final _manual = TextEditingController();
  late String _model = _original.model;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _manual.dispose();
    super.dispose();
  }

  bool get _sameService =>
      widget.account.connected &&
      _original.isDeepSeek == _official &&
      (_official ||
          _url.text.trim().replaceFirst(RegExp(r'/+$'), '') ==
              _original.endpoint);

  void _submit({bool paste = false, bool reuse = false}) {
    FocusScope.of(context).unfocus();
    try {
      final next = ModelProviderConfig(
        isDeepSeek: _official,
        endpoint: _official
            ? const ModelProviderConfig().endpoint
            : _url.text.trim(),
        model: _model.isEmpty ? _manual.text.trim() : _model,
        images: !_official && _images,
      ).validated();
      setState(() => _error = null);
      widget.onConnect(next, paste: paste, reuse: reuse);
    } on DeepSeekException catch (error) {
      setState(() => _error = error.message);
    }
  }

  void _changeProvider(bool? value) {
    if (value == null || value == _official) return;
    setState(() {
      _official = value;
      _error = null;
      _manual.clear();
      _images = !_official && _sameService && _original.images;
      _model = _sameService
          ? _original.model
          : _official
          ? DeepSeekAdapter.modelId
          : '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final same = _sameService;
    final choices = <String>{
      if (_official) DeepSeekAdapter.modelId,
      if (same) ...widget.account.modelIds,
      if (same) _original.model,
      '',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSelectField<bool>(
          label: '供应商',
          value: _official,
          options: const [true, false],
          displayValue: (official) => official ? 'DeepSeek' : '自定义（OpenAI 兼容）',
          enabled: enabled,
          isExpanded: true,
          onChanged: _changeProvider,
        ),
        if (!_official) ...[
          const SizedBox(height: 14),
          AppTextField(
            label: 'API 基础地址',
            hint: 'https://api.example.com/v1',
            keyboardType: TextInputType.url,
            textCapitalization: TextCapitalization.none,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            enableSuggestions: false,
            controller: _url,
            enabled: enabled,
            onChanged: (_) => setState(() {
              if (!_sameService) {
                _model = '';
                _images = false;
              }
              _error = null;
            }),
          ),
        ],
        if (choices.length > 1) ...[
          const SizedBox(height: 14),
          AppSelectField<String>(
            key: ValueKey((_official, same)),
            label: '模型',
            value: _model,
            options: choices.toList(),
            enabled: enabled,
            isExpanded: true,
            displayValue: (id) => id.isEmpty
                ? '手动输入模型 ID'
                : _official && id == DeepSeekAdapter.modelId
                ? const ModelProviderConfig().modelLabel
                : id,
            onChanged: (id) => setState(() {
              if (id != null && id != _model) {
                _model = id;
                _images =
                    !_official &&
                    same &&
                    id == _original.model &&
                    _original.images;
              }
              _error = null;
            }),
          ),
        ],
        if (_model.isEmpty) ...[
          const SizedBox(height: 14),
          AppTextField(
            label: '模型 ID',
            hint: '填写服务商提供的模型 ID',
            controller: _manual,
            textCapitalization: TextCapitalization.none,
            autocorrect: false,
            enableSuggestions: false,
            enabled: enabled,
          ),
        ],
        if (!_official) ...[
          const SizedBox(height: 6),
          HyperToggleRow(
            contentPadding: EdgeInsets.zero,
            title: const Text('模型支持图片输入'),
            value: _images,
            onChanged: enabled
                ? (value) => setState(() => _images = value)
                : null,
          ),
        ],
        if (_error != null)
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 16),
        if (same) ...[
          HyperAction(
            onPressed: enabled ? () => _submit(reuse: true) : null,
            child: const Text('验证并切换模型'),
          ),
          HyperAction(
            tone: HyperTone.text,
            onPressed: enabled ? () => _submit() : null,
            child: const Text('使用新密钥连接'),
          ),
        ] else if (_official) ...[
          HyperAction(
            tone: HyperTone.secondary,
            onPressed: enabled ? widget.onOpenPlatform : null,
            icon: const HyperIcon(Icons.open_in_new_rounded, size: 18),
            child: const Text('前往官网获取密钥'),
          ),
          const SizedBox(height: 8),
          HyperAction(
            onPressed: enabled ? () => _submit(paste: true) : null,
            icon: const HyperIcon(Icons.content_paste_rounded, size: 18),
            child: const Text('粘贴并连接'),
          ),
          HyperAction(
            tone: HyperTone.text,
            onPressed: enabled ? () => _submit() : null,
            child: const Text('手动输入密钥'),
          ),
        ] else ...[
          HyperAction(
            onPressed: enabled ? () => _submit() : null,
            child: const Text('输入密钥并连接'),
          ),
        ],
        if (widget.account.connected)
          HyperAction(
            tone: HyperTone.text,
            onPressed: enabled ? widget.onCancel : null,
            child: const Text('取消修改'),
          ),
      ],
    );
  }
}
