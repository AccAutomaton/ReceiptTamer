import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';

import '../../../data/services/ai_use_disclosure_service.dart';
import '../../../data/services/deepseek_adapter.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/feature_icon.dart';
import '../../widgets/common/glass_alert_dialog.dart';
import 'model_provider_editor.dart';
import 'model_provider_usage.dart';

/// Connecting an account does not change how the two entry forms work.
class ModelProviderCard extends StatefulWidget {
  const ModelProviderCard({
    super.key,
    required this.adapter,
    required this.enabled,
    required this.recognition,
    required this.sendImages,
    required this.onRecognitionChanged,
    required this.onImagesChanged,
    required this.onConnectionChanged,
    required this.onBusy,
  });

  final DeepSeekAdapter adapter;
  final bool enabled;
  final bool recognition;
  final bool sendImages;
  final ValueChanged<bool> onRecognitionChanged;
  final ValueChanged<bool> onImagesChanged;
  final Future<void> Function() onConnectionChanged;
  final ValueChanged<bool> onBusy;

  @override
  State<ModelProviderCard> createState() => _ModelProviderCardState();
}

enum _Area { header, editor, keys, legacy }

class _ModelProviderCardState extends State<ModelProviderCard>
    with AutomaticKeepAliveClientMixin {
  DeepSeekAccount? _account;
  final _feedbackKey = GlobalKey();
  _Area _area = _Area.header;
  String? _error;
  int _revision = 0;
  bool _busy = false;
  bool _month = false;
  bool _editing = false;
  bool get _enabled => widget.enabled && !_busy;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.adapter.addListener(_readLocal);
    _readLocal();
  }

  @override
  void dispose() {
    widget.adapter.removeListener(_readLocal);
    super.dispose();
  }

  Future<void> _readLocal() async {
    if (_busy) return;
    final revision = ++_revision;
    try {
      final snapshot = await widget.adapter.account();
      if (mounted && revision == _revision) {
        setState(() {
          _account = snapshot;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted && revision == _revision) {
        _showError(_Area.header, '无法读取本机连接，请重试。手工录入仍可使用。');
      }
    }
  }

  void _showError(_Area area, String message) {
    setState(() {
      _area = area;
      _error = message;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _feedbackKey.currentContext;
      if (target != null && _error != null) {
        Scrollable.ensureVisible(target, alignment: .45);
      }
    });
  }

  Widget? _feedback(_Area area) {
    if (_area != area) return null;
    if (_busy || (_account == null && _error == null)) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: HyperProgress.line(semanticsLabel: '正在检查连接'),
      );
    }
    if (_error == null) return null;
    final theme = Theme.of(context);
    return Semantics(
      key: _feedbackKey,
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          _error!,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
      ),
    );
  }

  Future<void> _run(
    Future<DeepSeekAccount> Function() action, {
    _Area area = _Area.header,
    bool changesConnection = false,
  }) async {
    if (!_enabled) return;
    _revision++;
    setState(() {
      _area = area;
      _busy = true;
      _error = null;
    });
    widget.onBusy(true);
    try {
      final updated = await action();
      if (!mounted) return;
      setState(() {
        _account = updated;
        if (changesConnection) _editing = false;
      });
      if (changesConnection) await widget.onConnectionChanged();
    } on DeepSeekException catch (e) {
      if (mounted) _showError(area, e.message);
    } catch (_) {
      if (mounted) _showError(area, '未能完成操作，请稍后重试。');
    } finally {
      if (mounted) {
        widget.onBusy(false);
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _openPlatform() async {
    try {
      final opened = await launchUrl(
        Uri.parse(DeepSeekAdapter.keyUrl),
        mode: LaunchMode.inAppBrowserView,
      );
      if (opened) return;
    } catch (_) {
      // The system browser may not provide Custom Tabs.
    }
    try {
      if (await launchUrl(
        Uri.parse(DeepSeekAdapter.keyUrl),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // Never include a URL or the clipboard in error logs.
    }
    if (mounted) {
      AppNotice.error(context, '无法打开浏览器，请前往 platform.deepseek.com 管理密钥。');
    }
  }

  Future<void> _connect(
    ModelProviderConfig provider, {
    _Area area = _Area.editor,
    bool paste = false,
    bool reuse = false,
  }) async {
    if (!_enabled) return;
    if (reuse) {
      await _run(
        () => widget.adapter.configure(provider),
        area: area,
        changesConnection: true,
      );
      return;
    }
    String? value;
    if (paste) {
      try {
        value = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
      } catch (_) {
        value = null;
      }
      if (!mounted) return;
      if (value == null ||
          !RegExp(r'^sk-[A-Za-z0-9_-]{12,}$').hasMatch(value)) {
        _showError(area, '剪贴板里没有有效的 DeepSeek API Key。请复制后重试，或手动输入。');
        return;
      }
    } else {
      value = await showDialog<String>(
        context: context,
        builder: (_) => _KeyDialog(provider),
      );
    }
    if (!mounted || value == null) return;
    final key = value;
    await _run(
      () => widget.adapter.configure(provider, key: key),
      area: area,
      changesConnection: true,
    );
  }

  Future<void> _revoke(String id) async {
    try {
      await AiUseDisclosureService().revokeRecognitionConsent(id);
      if (mounted) AppNotice.success(context, '下次云端识别会重新询问文字或图片授权。');
    } catch (_) {
      if (mounted) AppNotice.error(context, '未能撤销识别授权，请重试。');
    }
  }

  Future<void> _confirmRemoval({required bool legacy}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => GlassAlertDialog(
        scrollable: true,
        title: Text(legacy ? '删除旧连接？' : '断开当前连接？'),
        content: Text(
          legacy
              ? '将从本机移除所有已停用的旧配置和密钥。'
              : '将清除本机连接密钥并停用云端识别。需要撤销密钥时，请到对应供应商的平台删除。',
        ),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          HyperAction(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(legacy ? '删除' : '断开'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(
      legacy ? widget.adapter.removeLegacy : widget.adapter.disconnect,
      area: legacy ? _Area.legacy : _Area.keys,
      changesConnection: !legacy,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final account = _account;
    final connected = account?.connected == true;
    final editing = _editing || !connected;
    final showEditor = account != null && editing;
    final provider = account?.provider ?? const ModelProviderConfig();
    final largeType = MediaQuery.textScalerOf(context).scale(16) > 22;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _group([
          Row(
            children: [
              const FeatureIcon(
                Icons.cloud_outlined,
                color: FeatureIcon.blue,
                size: 38,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    editing
                        ? (connected ? '更改连接' : '云端模型')
                        : provider.isDeepSeek
                        ? provider.label
                        : 'OpenAI 兼容',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
              if (!editing)
                HyperIconAction(
                  tooltip: provider.isDeepSeek ? '刷新账户余额' : '重新验证连接',
                  onPressed: _enabled
                      ? () => _run(
                          widget.adapter.refresh,
                          changesConnection: true,
                        )
                      : null,
                  icon: const HyperIcon(Icons.refresh_rounded),
                ),
            ],
          ),
          if (!editing) ...[
            const SizedBox(height: 6),
            if (largeType || provider.modelLabel.length > 22) ...[
              Text('已连接', style: theme.textTheme.bodySmall),
              if (provider.isDeepSeek &&
                  provider.model == DeepSeekAdapter.modelId)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    provider.modelLabel,
                    style: theme.textTheme.bodyLarge,
                  ),
                )
              else
                Text(provider.modelLabel, style: theme.textTheme.bodyLarge),
            ] else
              Text(
                '已连接 · ${provider.modelLabel}',
                style: theme.textTheme.bodyLarge,
              ),
            if (!provider.isDeepSeek) ...[
              const SizedBox(height: 4),
              Text(provider.endpoint, style: theme.textTheme.bodySmall),
            ],
          ],
          const SizedBox(height: 14),
          ?_feedback(_Area.header),
          if (account == null && _error != null)
            HyperAction(
              tone: HyperTone.text,
              onPressed: _readLocal,
              child: const Text('重试'),
            ),
          if (showEditor)
            ModelProviderEditor(
              key: ValueKey(account.connectionId),
              account: account,
              enabled: _enabled,
              onConnect: _connect,
              feedback: _feedback(_Area.editor),
              onEdited: () {
                if (_area == _Area.editor && _error != null) {
                  setState(() => _error = null);
                }
              },
              onOpenPlatform: _openPlatform,
              onCancel: () => setState(() {
                _error = null;
                _editing = false;
              }),
            ),
          if (account != null && !editing) ...[
            HyperAction(
              tone: HyperTone.secondary,
              onPressed: _enabled
                  ? () => setState(() {
                      _editing = true;
                      _error = null;
                    })
                  : null,
              icon: largeType
                  ? null
                  : const HyperIcon(Icons.tune_rounded, size: 18),
              semanticLabel: '切换模型或供应商',
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('切换模型或供应商'),
              ),
            ),
          ],
        ], padBottom: !showEditor),
        if (account != null && !editing) ...[
          if (provider.isDeepSeek) ...[
            const SizedBox(height: 12),
            ProviderBalance(account: account),
          ],
          const SizedBox(height: 12),
          ProviderUsage(
            usage: _month ? account.month : account.today,
            month: _month,
            onMonthChanged: (value) => setState(() => _month = value),
          ),
          const SizedBox(height: 12),
          _group([
            HyperToggleRow(
              contentPadding: EdgeInsets.zero,
              value: widget.recognition,
              onChanged: _enabled ? widget.onRecognitionChanged : null,
              title: const Text('用于订单和发票识别'),
            ),
            if (widget.recognition && account.supportsImages)
              HyperToggleRow(
                contentPadding: EdgeInsets.zero,
                value: widget.sendImages,
                onChanged: _enabled ? widget.onImagesChanged : null,
                title: const Text('直接发送图片'),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HyperIcon(
                    Icons.lock_outline_rounded,
                    size: 17,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        widget.recognition ? '云端识别已替代本地模型。' : '开启后云端识别将替代本地模型。',
                        if (account.supportsImages && widget.sendImages)
                          '授权后会发送原图，PDF 只发送文字。'
                        else if (account.supportsImages)
                          '只发送本机提取的文字。图片需另行授权，PDF 只发送文字。'
                        else
                          '只发送本机提取的文字。',
                      ].join(),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: HyperAction(
                tone: HyperTone.text,
                onPressed: _enabled
                    ? () => _revoke(account.connectionId!)
                    : null,
                child: const Text('撤销表单上传授权'),
              ),
            ),
            const HyperDivider(),
            ?_feedback(_Area.keys),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: _enabled
                      ? () => _connect(provider, area: _Area.keys)
                      : null,
                  child: const Text('更换密钥'),
                ),
                if (provider.isDeepSeek)
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: _enabled ? _openPlatform : null,
                    child: const Text('官网管理'),
                  ),
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: _enabled
                      ? () => _confirmRemoval(legacy: false)
                      : null,
                  foregroundColor: colors.error,
                  child: const Text('断开连接'),
                ),
              ],
            ),
          ]),
        ],
        if (account != null && account.hasLegacy) ...[
          const SizedBox(height: 12),
          _group([
            Text('旧连接已停用', style: theme.textTheme.titleMedium),
            Text(
              account.canReuseLegacy
                  ? '可以用原有的 DeepSeek 官方密钥重新验证。验证时只查询余额和模型列表。'
                  : '旧配置保存在本机，可随时删除。',
              style: theme.textTheme.bodySmall,
            ),
            ?_feedback(_Area.legacy),
            Wrap(
              children: [
                if (account.canReuseLegacy && !connected)
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: _enabled
                        ? () => _run(
                            widget.adapter.connectLegacy,
                            area: _Area.legacy,
                            changesConnection: true,
                          )
                        : null,
                    child: const Text('验证旧密钥并连接'),
                  ),
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: _enabled
                      ? () => _confirmRemoval(legacy: true)
                      : null,
                  foregroundColor: colors.error,
                  child: const Text('删除旧连接'),
                ),
              ],
            ),
          ]),
        ],
      ],
    );
  }

  Widget _group(List<Widget> children, {bool padBottom = true}) => AppCard(
    semanticContainer: false,
    margin: EdgeInsets.zero,
    padding: EdgeInsets.fromLTRB(18, 18, 18, padBottom ? 18 : 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

class _KeyDialog extends StatefulWidget {
  const _KeyDialog(this.provider);
  final ModelProviderConfig provider;

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final height =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    final compact = height < media.textScaler.scale(16) * 6 + 62;
    final largeText = media.textScaler.scale(14) > 21;
    return GlassAlertDialog(
      scrollable: true,
      titlePadding: largeText ? const EdgeInsets.fromLTRB(16, 14, 16, 0) : null,
      actionsPadding: largeText
          ? const EdgeInsets.fromLTRB(16, 6, 16, 12)
          : null,
      insetPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 2)
          : null,
      contentPadding: compact
          ? const EdgeInsets.fromLTRB(12, 4, 12, 8)
          : largeText
          ? const EdgeInsets.fromLTRB(16, 10, 16, 8)
          : null,
      title: compact ? null : const Text('输入 API Key'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppTextField(
            controller: _controller,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.visiblePassword,
            hint: 'API Key',
            textInputAction: TextInputAction.done,
            contentPadding: compact
                ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
                : null,
            suffixIcon: media.viewInsets.bottom == 0
                ? null
                : HyperIconAction(
                    tooltip: '收起键盘',
                    icon: const HyperIcon(Icons.keyboard_hide_rounded),
                    onPressed: () => FocusScope.of(context).unfocus(),
                  ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 14),
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: '将向 '),
                TextSpan(
                  text: widget.provider.endpoint,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const TextSpan(text: ' 验证密钥和模型 '),
                TextSpan(
                  text: widget.provider.model,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                TextSpan(text: widget.provider.isDeepSeek ? '，并查询账户余额。' : '。'),
                const TextSpan(text: '验证成功后，密钥在本机加密保存。'),
              ],
            ),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontSize: largeText ? 13 : 14,
              height: 1.34,
            ),
          ),
        ],
      ),
      actions: [
        HyperAction(
          tone: HyperTone.text,
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        HyperAction(
          onPressed: _controller.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('验证并连接'),
        ),
      ],
    );
  }
}
