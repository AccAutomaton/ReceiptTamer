import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_text_field.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../data/services/ai_use_disclosure_service.dart';
import '../../../data/services/deepseek_adapter.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/feature_icon.dart';
import '../../widgets/common/glass_alert_dialog.dart';
import 'model_provider_editor.dart';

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
    final provider = account?.provider ?? const ModelProviderConfig();
    return AppCard(
      margin: EdgeInsets.zero,
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const FeatureIcon(
                  Icons.cloud_outlined,
                  color: FeatureIcon.blue,
                  size: 38,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        editing
                            ? (connected ? '更改连接' : '云端模型')
                            : provider.label,
                        style: theme.textTheme.titleLarge,
                      ),
                      if (!editing)
                        Text(
                          '已连接 · ${provider.modelLabel}',
                          style: theme.textTheme.bodySmall,
                        ),
                      if (!editing && !provider.isDeepSeek)
                        Text(
                          provider.endpoint,
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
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
            const SizedBox(height: 14),
            ?_feedback(_Area.header),
            if (account == null && _error != null)
              HyperAction(
                tone: HyperTone.text,
                onPressed: _readLocal,
                child: const Text('重试'),
              ),
            if (account != null && editing)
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
                icon: const HyperIcon(Icons.tune_rounded, size: 18),
                child: const Text('切换模型或供应商'),
              ),
              if (provider.isDeepSeek) ...[
                const SizedBox(height: 12),
                _balances(theme, account),
              ],
              if (!account.available)
                Text('余额不足，请充值后刷新余额。', style: TextStyle(color: colors.error)),
              const SizedBox(height: 16),
              _usage(theme, _month ? account.month : account.today),
              const SizedBox(height: 14),
              const HyperDivider(),
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 4),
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
                          '云端识别将替代本地模型，默认只发送本机提取的文字。',
                          if (account.supportsImages) '图片需另行授权，PDF 只发送文字。',
                        ].join(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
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
                    child: Text('断开连接', style: TextStyle(color: colors.error)),
                  ),
                ],
              ),
            ],
            if (account != null && account.hasLegacy) ...[
              const SizedBox(height: 12),
              const HyperDivider(),
              const SizedBox(height: 12),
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
            ],
          ],
        ),
      ),
    );
  }

  Widget _balances(ThemeData theme, DeepSeekAccount account) {
    final refreshed = account.refreshedAt;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('账户余额', style: theme.textTheme.labelLarge),
            for (final balance in account.balances) ...[
              Text(
                '${balance.total} ${balance.currency}',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontFeatures: AppTypography.tabularFigures,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 14,
                children: [
                  Text('充值 ${balance.toppedUp}'),
                  Text('赠送 ${balance.granted}'),
                ],
              ),
            ],
            if (account.balances.isEmpty) const Text('暂未获取余额'),
            if (refreshed != null) ...[
              const SizedBox(height: 6),
              Text(
                '更新于 ${DateFormat('MM-dd HH:mm').format(refreshed.toLocal())}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _usage(ThemeData theme, DeepSeekUsage usage) {
    final cost = usage.estimatedCny;
    final count = NumberFormat.decimalPattern();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('本机用量', style: theme.textTheme.titleMedium),
            HyperSegments<bool>(
              compact: true,
              options: const {false: '今日', true: '本月'},
              selected: _month,
              onChanged: (value) => setState(() => _month = value),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          usage.requests == 0
              ? '尚无请求'
              : cost == null
              ? '费用待确认'
              : '预估 ¥${cost.toStringAsFixed(6)}',
          style: theme.textTheme.titleLarge?.copyWith(
            fontFeatures: AppTypography.tabularFigures,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '对话 ${usage.chatRequests} 次 · 识别 ${usage.recognitionRequests} 次 · 摘要 ${usage.summaryRequests} 次',
        ),
        Text(
          '输入 ${count.format(usage.input)} · 输出 ${count.format(usage.output)} tokens',
        ),
        Text(
          '缓存命中 ${count.format(usage.cacheHit)} · 未命中 ${count.format(usage.cacheMiss)}',
          style: theme.textTheme.bodySmall,
        ),
        if (usage.unconfirmed > 0)
          Text(
            '另有 ${usage.unconfirmed} 次用量未确认',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        const SizedBox(height: 6),
        Text('仅统计当前连接在这台设备上的请求。费用以供应商账单为准。', style: theme.textTheme.bodySmall),
      ],
    );
  }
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
    return GlassAlertDialog(
      scrollable: true,
      insetPadding: compact
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 2)
          : null,
      contentPadding: compact ? const EdgeInsets.fromLTRB(12, 4, 12, 8) : null,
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
          Text(
            '将向 ${widget.provider.endpoint} 验证密钥和模型 ${widget.provider.model}。'
            '${widget.provider.isDeepSeek ? "同时查询账户余额。" : ""}验证成功后加密保存在本机。',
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
