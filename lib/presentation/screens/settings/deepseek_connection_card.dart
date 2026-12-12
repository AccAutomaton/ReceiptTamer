import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_design_tokens.dart';
import '../../../data/services/ai_use_disclosure_service.dart';
import '../../../data/services/deepseek_adapter.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/glass_alert_dialog.dart';

/// Connecting an account does not change how the two entry forms work.
class DeepSeekConnectionCard extends StatefulWidget {
  const DeepSeekConnectionCard({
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
  State<DeepSeekConnectionCard> createState() => _DeepSeekConnectionCardState();
}

class _DeepSeekConnectionCardState extends State<DeepSeekConnectionCard>
    with AutomaticKeepAliveClientMixin {
  DeepSeekAccount? _account;
  String? _error;
  int _revision = 0;
  bool _busy = false;
  bool _month = false;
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
        setState(() => _error = '无法读取本机连接，请重试。手工录入仍可使用。');
      }
    }
  }

  Future<void> _run(
    Future<DeepSeekAccount> Function() action, {
    bool changesConnection = false,
  }) async {
    if (!_enabled) return;
    _revision++;
    setState(() {
      _busy = true;
      _error = null;
    });
    widget.onBusy(true);
    try {
      final updated = await action();
      if (!mounted) return;
      setState(() => _account = updated);
      if (changesConnection) await widget.onConnectionChanged();
    } on DeepSeekException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '未能完成操作，请稍后重试。');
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

  Future<void> _connect({bool paste = false}) async {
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
        setState(() => _error = '剪贴板里没有有效的 DeepSeek API Key。请复制后重试，或手动输入。');
        return;
      }
    } else {
      value = await showDialog<String>(
        context: context,
        builder: (_) => const _KeyDialog(),
      );
    }
    if (!mounted || value == null) return;
    final key = value;
    await _run(() => widget.adapter.connect(key), changesConnection: true);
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
        title: Text(legacy ? '删除旧连接？' : '断开 DeepSeek？'),
        content: Text(
          legacy
              ? '将从本机移除所有已停用的旧配置和密钥。'
              : '将清除本机连接密钥并停用云端识别。需要撤销密钥时，请到 DeepSeek 官网删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(legacy ? '删除' : '断开'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(
      legacy ? widget.adapter.removeLegacy : widget.adapter.disconnect,
      changesConnection: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final account = _account;
    final connected = account?.connected == true;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.primary,
                  child: const Icon(Icons.cloud_outlined),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('DeepSeek', style: theme.textTheme.titleLarge),
                      Text(
                        connected ? '已连接 · V4.1 Flash' : 'V4.1 Flash',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (connected)
                  IconButton(
                    tooltip: '刷新账户余额',
                    onPressed: _enabled
                        ? () => _run(
                            widget.adapter.refresh,
                            changesConnection: true,
                          )
                        : null,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            if (_busy || (account == null && _error == null))
              const LinearProgressIndicator(semanticsLabel: '正在检查连接'),
            if (_error != null) ...[
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.error,
                  ),
                ),
              ),
              if (account == null)
                TextButton(onPressed: _readLocal, child: const Text('重试')),
              const SizedBox(height: 8),
            ],
            if (account != null && !connected) ...[
              const Text('在 DeepSeek 开放平台登录并创建 API Key。返回这里连接，验证时只查询余额和模型列表。'),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _enabled ? _openPlatform : null,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('前往官网获取密钥'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _enabled ? () => _connect(paste: true) : null,
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: const Text('粘贴并连接'),
              ),
              TextButton(
                onPressed: _enabled ? _connect : null,
                child: const Text('手动输入密钥'),
              ),
              Text(
                '密钥加密保存在本机。连接后可使用助手，表单识别需单独启用。',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (account != null && connected) ...[
              _balances(theme, account),
              if (!account.available)
                Text('余额不足，请充值后刷新余额。', style: TextStyle(color: colors.error)),
              const SizedBox(height: 16),
              _usage(theme, _month ? account.month : account.today),
              const SizedBox(height: 14),
              const Divider(),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: widget.recognition,
                onChanged: _enabled ? widget.onRecognitionChanged : null,
                title: const Text('用于订单和发票识别'),
                subtitle: const Text('启用后替代本地模型。默认只发送本机提取的文字。'),
              ),
              if (widget.recognition && account.supportsImages)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  value: widget.sendImages,
                  onChanged: _enabled ? widget.onImagesChanged : null,
                  title: const Text('直接发送图片'),
                  subtitle: const Text('首次传图会单独确认。PDF 始终只发送提取的文字。'),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _enabled
                      ? () => _revoke(account.connectionId!)
                      : null,
                  child: const Text('撤销表单上传授权'),
                ),
              ),
              const Divider(),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _enabled ? _connect : null,
                    child: const Text('更换密钥'),
                  ),
                  TextButton(
                    onPressed: _enabled ? _openPlatform : null,
                    child: const Text('官网管理'),
                  ),
                  TextButton(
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
              const Divider(),
              const SizedBox(height: 12),
              Text('旧连接已停用', style: theme.textTheme.titleMedium),
              Text(
                account.canReuseLegacy
                    ? '可以用原有的 DeepSeek 官方密钥重新验证。验证时只查询余额和模型列表。'
                    : '旧配置不会发送给 DeepSeek。可从本机删除这些配置。',
                style: theme.textTheme.bodySmall,
              ),
              Wrap(
                children: [
                  if (account.canReuseLegacy && !connected)
                    TextButton(
                      onPressed: _enabled
                          ? () => _run(
                              widget.adapter.connectLegacy,
                              changesConnection: true,
                            )
                          : null,
                      child: const Text('验证旧密钥并连接'),
                    ),
                  TextButton(
                    onPressed: _enabled
                        ? () => _confirmRemoval(legacy: true)
                        : null,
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
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('今日')),
                ButtonSegment(value: true, label: Text('本月')),
              ],
              selected: {_month},
              onSelectionChanged: (selection) =>
                  setState(() => _month = selection.single),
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
        Text(
          '仅统计当前连接在这台设备上的请求。费用以 DeepSeek 官方账单为准。',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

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
  Widget build(BuildContext context) => GlassAlertDialog(
    scrollable: true,
    title: const Text('连接 DeepSeek'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('仅向 api.deepseek.com 验证密钥，验证成功后再保存到本机。'),
        const SizedBox(height: 16),
        TextField(
          controller: _controller,
          autofocus: true,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          enableIMEPersonalizedLearning: false,
          keyboardType: TextInputType.visiblePassword,
          decoration: const InputDecoration(labelText: 'API Key'),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _controller.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('验证并连接'),
      ),
    ],
  );
}
