import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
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
    required this.onEdited,
    this.feedback,
  });
  final DeepSeekAccount account;
  final bool enabled;
  final void Function(ModelProviderConfig config, {bool paste, bool reuse})
  onConnect;
  final VoidCallback onOpenPlatform, onCancel, onEdited;
  final Widget? feedback;

  @override
  State<ModelProviderEditor> createState() => _ModelProviderEditorState();
}

class _ModelProviderEditorState extends State<ModelProviderEditor> {
  ModelProviderConfig get _original => widget.account.provider;
  late bool _official = _original.isDeepSeek;
  late final _url = TextEditingController(
    text: _original.isDeepSeek ? '' : _original.endpoint,
  );
  // Keep changes to the saved connection apart from new services. A draft
  // contains the model choice only, never a key or upload consent.
  final _drafts = <(bool, bool), _ModelDraft>{};
  _ModelDraft get _draft => _drafts.putIfAbsent(
    (_official, _sameService),
    () => _sameService
        ? _ModelDraft(_original.model, images: _original.images)
        : _ModelDraft(_official ? DeepSeekAdapter.modelId : ''),
  );
  final _addressField = GlobalKey();
  final _manualField = GlobalKey();
  final _choiceField = GlobalKey();
  ModelProviderInputError? _error;

  @override
  void dispose() {
    _url.dispose();
    for (final draft in _drafts.values) {
      draft.manual.dispose();
    }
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
    final draft = _draft;
    try {
      final next = ModelProviderConfig(
        isDeepSeek: _official,
        endpoint: _official
            ? const ModelProviderConfig().endpoint
            : _url.text.trim(),
        model: draft.model.isEmpty ? draft.manual.text.trim() : draft.model,
        images: !_official && draft.images,
      ).validated();
      setState(() => _error = null);
      widget.onConnect(next, paste: paste, reuse: reuse);
    } on ModelProviderInputError catch (error) {
      setState(() => _error = error);
      final key = error.field == ModelProviderField.endpoint
          ? _addressField
          : draft.model.isEmpty
          ? _manualField
          : _choiceField;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = key.currentContext;
        if (target != null && identical(_error, error)) {
          Scrollable.ensureVisible(target, alignment: .4);
        }
      });
    }
  }

  void _edit({VoidCallback? change, ModelProviderField? field}) {
    setState(() {
      change?.call();
      if (field == null || field == _error?.field) _error = null;
    });
    widget.onEdited();
  }

  void _changeProvider(bool? value) {
    if (value == null || value == _official) return;
    FocusScope.of(context).unfocus();
    _edit(change: () => _official = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled;
    final same = _sameService;
    final draft = _draft;
    final modelError = _error?.field == ModelProviderField.model
        ? _error!.message
        : null;
    final choices = <String>{
      if (_official && !same) DeepSeekAdapter.modelId,
      if (same) ...widget.account.modelIds,
      if (same) _original.model,
      '',
    };
    final labels = {
      for (final id in choices)
        id: id.isEmpty
            ? '手动输入模型 ID'
            : same
            ? widget.account.modelNames[id] ?? id
            : id,
    };
    // Providers can return the same display name for multiple model IDs.
    final seen = <String>{};
    final repeated = labels.values.where((name) => !seen.add(name)).toSet();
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
            key: _addressField,
            label: 'API 基础地址',
            errorText: _error?.field == ModelProviderField.endpoint
                ? _error!.message
                : null,
            hint: 'https://api.example.com/v1',
            minLines: 1,
            maxLines: 3,
            inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
            keyboardType: TextInputType.url,
            textCapitalization: TextCapitalization.none,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            enableSuggestions: false,
            controller: _url,
            enabled: enabled,
            onChanged: (_) => _edit(),
          ),
        ],
        if (choices.length > 1) ...[
          const SizedBox(height: 14),
          AppSelectField<String>(
            key: _choiceField,
            errorText: draft.model.isEmpty ? null : modelError,
            label: '模型',
            value: draft.model,
            options: choices.toList(),
            enabled: enabled,
            isExpanded: true,
            displayValue: (id) {
              final name = labels[id]!;
              return id.isNotEmpty && repeated.contains(name) && name != id
                  ? '$name ($id)'
                  : name;
            },
            onChanged: (id) {
              if (id == null || id == draft.model) return;
              _edit(
                change: () {
                  draft.model = id;
                  draft.images =
                      !_official &&
                      same &&
                      id == _original.model &&
                      _original.images;
                },
                field: ModelProviderField.model,
              );
            },
          ),
        ],
        if (draft.model.isEmpty) ...[
          const SizedBox(height: 14),
          AppTextField(
            key: _manualField,
            label: '模型 ID',
            errorText: modelError,
            hint: '填写服务商提供的模型 ID',
            minLines: 1,
            maxLines: 3,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
            controller: draft.manual,
            onChanged: (_) {
              if (_error?.field == ModelProviderField.model ||
                  widget.feedback != null) {
                _edit(field: ModelProviderField.model);
              }
            },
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
            value: draft.images,
            onChanged: enabled
                ? (value) {
                    setState(() => draft.images = value);
                    widget.onEdited();
                  }
                : null,
          ),
        ],
        widget.feedback ?? const SizedBox(height: AppSpacing.lg),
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
            semanticLabel: '前往官网获取密钥',
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: const Text('官网获取密钥'),
          ),
          const SizedBox(height: AppSpacing.lg),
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
        // The 48dp text action supplies the space above and below its label.
        SizedBox(height: _official || widget.account.connected ? 2 : 18),
      ],
    );
  }
}

class _ModelDraft {
  _ModelDraft(this.model, {this.images = false});
  String model;
  bool images;
  final manual = TextEditingController();
}
