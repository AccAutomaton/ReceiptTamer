import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../../../application/assistant/harness_session.dart';
import '../../../core/utils/date_formatter.dart';
import '../../hyper/hyper_calendar.dart';
import 'chat_message.dart';
import 'chat_progress.dart';
import 'chat_query.dart';
import 'assistant_refresh.dart';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_canvas.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_alert_dialog.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';

import 'assistant_attachments.dart';

class _SharedAttachment extends AssistantAttachment {
  _SharedAttachment(this.item)
    : super(item.path, expectedHash: item.contentHash);

  final SharedMediaItem item;
}

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({
    super.key,
    this.adapter,
    this.journal,
    this.tasks,
    this.pickFiles,
    this.history,
    this.clock = DateTime.now,
  });

  final DeepSeekAdapter? adapter;
  final AssistantJournal? journal;
  final ChatHistory? history;
  final DateTime Function() clock;
  final TaskHub? tasks;
  final Future<List<AssistantAttachment>> Function()? pickFiles;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  late final _journal = widget.journal ?? AssistantJournal();
  late final _session = HarnessSession(
    widget.adapter ?? DeepSeekAdapter.instance,
    _journal,
    tasks: widget.tasks ?? TaskHub.instance,
    history: widget.history,
  );
  final _draft = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ChatScrollController();
  final _files = <AssistantAttachment>[];
  final _inbox = ShareHandlerService();
  DateTime? get _day => _session.visible.day;
  bool _picking = false;
  bool _followingReply = false;
  int _last = 0;
  late final AppLifecycleListener _lifecycle;
  Timer? _greetingTimer;
  bool _welcomeBack = false;
  bool get _free => !_session.busy && !_session.loading && !_picking;
  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _updateGreeting);
    _session.addListener(_changed);
    _session.preview.addListener(_holdReadingPosition);
    LedgerCoordinator.restored.addListener(_reset);
    _inbox.assistantShares.addListener(_receiveShares);
    _inbox.sharedMediaNotifier.addListener(_pruneShares);
    _receiveShares();
  }

  void _reset() {
    _followingReply = false;
    if (mounted) {
      setState(() {
        _files.clear();
        _draft.clear();
      });
    }
  }

  // The greeting is only a decoration of the live chat, never a stored turn.
  void _updateGreeting() {
    _greetingTimer?.cancel();
    final last = _session.lastConversationAt;
    final elapsed = last == null ? null : widget.clock().difference(last);
    const delay = Duration(hours: 1);
    final visible = elapsed != null && elapsed > delay;
    if (visible != _welcomeBack) setState(() => _welcomeBack = visible);
    if (elapsed != null && !visible) {
      _greetingTimer = Timer(
        delay - elapsed + const Duration(milliseconds: 1),
        _updateGreeting,
      );
    }
  }

  void _holdReadingPosition() {
    if (!_followingReply && _day == null && _session.busy) {
      _scroll.preserveReadingPosition();
    }
  }

  void _changed() {
    if (!mounted) return;
    _holdReadingPosition();
    _updateGreeting();
    final latest = _session.entries.lastOrNull;
    if (latest != null && _last != latest.id) {
      _last = latest.id;
      if (latest.hasLedgerChange && _session.busy) {
        unawaited(refreshLedger(context));
      }
      if (_session.busy && _followingReply) {
        _bottom(following: true);
      }
    }
  }

  void _bottom({bool following = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (following && (!_followingReply || _day != null)) return;
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  @override
  void dispose() {
    _inbox.assistantShares.removeListener(_receiveShares);
    _inbox.sharedMediaNotifier.removeListener(_pruneShares);
    LedgerCoordinator.restored.removeListener(_reset);
    _lifecycle.dispose();
    _greetingTimer?.cancel();
    _session.removeListener(_changed);
    _session.preview.removeListener(_holdReadingPosition);
    _session.dispose();
    _draft.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _receiveShares() {
    final items = _inbox.assistantShares.take();
    if (items.isEmpty) return;
    _addAttachments(items.map(_SharedAttachment.new).toList());
  }

  // A pending file can also be saved manually or discarded from the inbox.
  void _pruneShares() {
    final pending = _inbox.pendingSharedMedia?.toSet() ?? const {};
    bool removed(AssistantAttachment f) =>
        f is _SharedAttachment && !pending.contains(f.item);
    if (_files.any(removed)) setState(() => _files.removeWhere(removed));
  }

  Future<void> _completeShares(List<AssistantAttachment> files) async {
    final items = files
        .whereType<_SharedAttachment>()
        .map((f) => f.item)
        .toList();
    if (items.isEmpty) return;
    final removed = await _inbox.removeItems(items);
    if (!removed && mounted) {
      AppNotice.warning(context, '部分分享待办未能移除，请勿重复录入');
    }
  }

  void _addAttachments(List<AssistantAttachment> chosen) {
    if (chosen.isEmpty) return;
    final paths = _files.map((f) => f.path).toSet();
    final hashes = _files
        .map((f) => f.expectedHash)
        .whereType<String>()
        .toSet();
    final added = <AssistantAttachment>[];
    var duplicates = 0;
    for (final file in chosen) {
      if (!file.supported) continue;
      final hash = file.expectedHash;
      if (!paths.add(file.path) || hash != null && !hashes.add(hash)) {
        duplicates++;
        continue;
      }
      added.add(file);
    }
    if (added.isNotEmpty) {
      _session.showLatest();
      setState(() => _files.addAll(added));
      _bottom();
    }
    if (chosen.any((f) => !f.supported)) {
      AppNotice.warning(context, '请选择图片或 PDF');
    } else if (duplicates > 0) {
      AppNotice.info(context, '已跳过 $duplicates 份重复附件');
    }
  }

  Future<void> _pick() async {
    if (!_free) return;
    _inputFocus.unfocus();
    final generation = LedgerCoordinator.generation;
    setState(() => _picking = true);
    try {
      final chosen =
          await (widget.pickFiles?.call() ?? pickAssistantAttachments(context));
      if (!mounted || generation != LedgerCoordinator.generation) return;
      _addAttachments(chosen);
    } catch (_) {
      if (mounted) AppNotice.warning(context, '无法打开选择器，请重试');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _open(AssistantAttachment f) async {
    if (await openAssistantAttachment(context, f)) {
      if (mounted) setState(() => _files.remove(f));
      await _completeShares([f]);
    }
  }

  Future<void> _preview(ChatData info) async {
    try {
      final dir = await ChatHistory(_journal).attachmentFolder();
      final file = File(p.join(dir.path, '${info['file_id']}${info['ext']}'));
      if (!await file.exists()) throw const FileSystemException();
      if (mounted) {
        await previewAssistantAttachment(
          context,
          AssistantAttachment(file.path),
        );
      }
    } catch (_) {
      if (mounted) AppNotice.warning(context, '原件不可用');
    }
  }

  Future<void> _send({String? continuation}) async {
    if (!_free) return;
    if (!_session.connected) {
      await _settings();
      return;
    }
    _inputFocus.unfocus();
    final files = continuation == null ? [..._files] : <AssistantAttachment>[];
    final text = continuation ?? _draft.text;
    _followingReply = true;
    _session.showLatest();
    _bottom(following: true);
    setState(() {
      if (continuation == null) {
        _draft.clear();
        _files.clear();
      }
    });
    final generation = LedgerCoordinator.generation;
    final sent = await _session.send(
      text,
      files,
      onAttachmentsStored: (stored) => unawaited(_completeShares(stored)),
    );
    if (!mounted || generation != LedgerCoordinator.generation) return;
    if (sent) _bottom(following: true);
    // A rejected credential must not linger in the composer and become a
    // normal message after a provider change.
    if (!sent && continuation == null && !_session.blockedInput) {
      _draft.text = text;
      _addAttachments(files);
      _pruneShares();
    }
  }

  Future<void> _clear() async {
    if (!_free || !_session.canClearContext) return;
    _inputFocus.unfocus();
    final generation = LedgerCoordinator.generation;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => GlassAlertDialog(
        title: const Text('确认清除上下文？'),
        content: const Text('助手不再引用之前的对话。\n聊天记录和账本都会保留。'),
        actions: [
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          HyperAction(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        generation != LedgerCoordinator.generation) {
      return;
    }
    try {
      await _session.clearContext();
      if (!mounted || generation != LedgerCoordinator.generation) return;
      _session.showLatest();
      _bottom();
    } catch (_) {
      if (mounted) AppNotice.warning(context, '未能清除上下文');
    }
  }

  Future<void> _calendar() async {
    if (_session.entries.isEmpty) return;
    _inputFocus.unfocus();
    final generation = LedgerCoordinator.generation;
    try {
      final days = SplayTreeSet<DateTime>.of(await _session.days());
      if (!mounted ||
          generation != LedgerCoordinator.generation ||
          days.isEmpty) {
        return;
      }
      final date = await showHyperDatePicker(
        context: context,
        title: '聊天记录',
        firstDate: days.first,
        lastDate: days.last,
        initialDate: days.contains(_day) ? _day : days.last,
        selectableDayPredicate: days.contains,
        unavailableDayMessage: '当天没有聊天记录',
      );
      if (date == null ||
          !mounted ||
          generation != LedgerCoordinator.generation) {
        return;
      }
      await _session.showDay(date);
      if (mounted && generation == LedgerCoordinator.generation) _bottom();
    } catch (_) {
      if (mounted && generation == LedgerCoordinator.generation) {
        AppNotice.warning(context, '暂时无法读取聊天记录');
      }
    }
  }

  Future<void> _rollback(ChatEntry point) async {
    if (!_free || !point.hasRollbackPoint) return;
    _inputFocus.unfocus();
    final generation = LedgerCoordinator.generation;
    final ChatRewindPreview preview;
    try {
      preview = await _session.previewRewind(point);
    } catch (_) {
      if (mounted) AppNotice.warning(context, '暂时无法读取回滚范围');
      return;
    }
    if (!mounted || generation != LedgerCoordinator.generation || !_free) {
      return;
    }
    final confirm = await showGlassContentBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheet) => _DecisionSheet(
        title: '回滚到此处？',
        description: [
          '移除从此处起的 ${preview.count} 条聊天记录，同时撤销 ${preview.writes.length} 次账本操作。',
          ...preview.writes,
        ].join('\n'),
        primary: '确认回滚',
        onPrimary: () => Navigator.pop(sheet, true),
      ),
    );
    if (!mounted ||
        confirm != true ||
        generation != LedgerCoordinator.generation) {
      return;
    }
    try {
      await _session.rewind(point, preview.lastId);
      if (!mounted) return;
      await refreshLedger(context);
      if (mounted) {
        _bottom();
        AppNotice.info(context, '已回滚到调用前');
      }
    } catch (e) {
      if (mounted) {
        AppNotice.warning(
          context,
          e is JournalConflict ? e.message : '账本或对话已变化，未回滚',
        );
      }
    }
  }

  Future<void> _settings() async {
    _inputFocus.unfocus();
    await context.push('/settings/model-management?section=provider');
    if (mounted) await _session.refresh();
  }

  Widget _olderMessages(ChatWindow page) {
    if (page.failed) {
      return Center(
        child: HyperAction(
          tone: HyperTone.text,
          onPressed: () => _session.loadOlder(page),
          child: const Text('重新加载更早的消息'),
        ),
      );
    }
    // The builder reaches this row only when it nears the oldest message.
    // Prepending in a reversed list preserves the visible scroll position.
    if (!page.fetching) {
      final cursor = page.entries.first.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && page.entries.firstOrNull?.id == cursor && !page.failed) {
          unawaited(_session.loadOlder(page));
        }
      });
    }
    return const Center(
      child: SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    );
  }

  // Resizing the composer can also move the reversed list. Only interaction
  // with the timeline should interrupt following the current reply.
  Widget _conversation(double padding) => Listener(
    onPointerDown: (_) => _followingReply = false,
    onPointerSignal: (_) => _followingReply = false,
    onPointerPanZoomStart: (_) => _followingReply = false,
    child: _messages(padding),
  );

  Widget _messages(double padding) {
    final page = _session.visible;
    final rows = groupChatQueries(page.entries);
    // Keep expanded rows attached to their messages when a new reply arrives
    // at the front of the reversed list.
    late final indices = {
      for (final (index, row) in rows.indexed)
        ValueKey(row.first.id): rows.length - index,
    };
    final latest = _day == null;
    final colors = Theme.of(context).colorScheme;
    final small = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);
    return Column(
      children: [
        if (!latest)
          Row(
            children: [
              Expanded(child: Text(DateFormatter.formatDisplay(_day))),
              HyperAction(
                tone: HyperTone.text,
                onPressed: () {
                  _session.showLatest();
                  _bottom();
                },
                child: const Text('回到最新'),
              ),
            ],
          ),
        Expanded(
          child: ListView.builder(
            key: ValueKey(_day),
            controller: _scroll,
            reverse: true,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.only(top: 30, bottom: padding + 8),
            itemCount: rows.length + 1 + (page.hasOlder ? 1 : 0),
            findChildIndexCallback: (key) => indices[key],
            itemBuilder: (context, i) {
              if (i > rows.length) return _olderMessages(page);
              if (i == 0) {
                _scroll.trackTimeline(context);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!latest && rows.isEmpty)
                      const Center(child: Text('当天没有消息')),
                    if (latest && _welcomeBack && !_session.busy)
                      const ChatDivider('欢迎回来，有什么可以帮你的？'),
                    if (latest && _session.stage != null)
                      ValueListenableBuilder<String>(
                        valueListenable: _session.preview,
                        builder: (context, text, child) => text.isEmpty
                            ? child!
                            : ChatReply(
                                body: text,
                                model:
                                    _session.account?.provider.modelLabel ??
                                    '助手',
                              ),
                        child: ChatProgress(
                          stage: _session.stage!,
                          steps: _session.steps,
                        ),
                      ),
                    if (latest && _session.issue != null)
                      Text(_session.issue!, style: small),
                  ],
                );
              }
              final index = rows.length - i;
              final row = rows[index];
              final entry = row.first;
              final day =
                  index == 0 ||
                  !DateUtils.isSameDay(rows[index - 1].last.time, entry.time);
              // Earlier versions allowed repeated clears. Keep the stored
              // timeline intact, including the first marker on each date.
              if (!day &&
                  entry.kind == 'clear' &&
                  rows[index - 1].last.kind == 'clear') {
                return const SizedBox.shrink();
              }
              return Column(
                key: ValueKey(entry.id),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (day && latest)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: Text(
                          DateFormatter.formatDisplay(entry.time),
                          style: small,
                        ),
                      ),
                    ),
                  if (row.length > 1)
                    ChatQuery(
                      entries: row,
                      bottomClearance: padding + 8,
                      onFile: _preview,
                      onAllResults: _session.allResults,
                    )
                  else
                    ChatMessage(
                      entry: entry,
                      invoiceSeller: _session.invoiceSeller,
                      bottomClearance: padding + 8,
                      onFile: _preview,
                      onAllResults: _session.allResults,
                      onRollback: _free ? () => _rollback(entry) : null,
                      onRetry: latest && index == rows.length - 1 && _free
                          ? () => _send(continuation: '请继续上次未完成的任务，已完成的步骤不要重复。')
                          : null,
                    ),
                  const SizedBox(height: 10),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _header({bool compact = false}) {
    final scheme = Theme.of(context).colorScheme;
    final connected = _session.connected;
    final caption = connected ? _session.account!.provider.modelLabel : '模型供应商';
    final narrow = compact || MediaQuery.sizeOf(context).width <= 375;
    final gap = narrow ? 4.0 : 8.0;
    final surface = AppEntityTokens.fillFor(context).withValues(alpha: .80);
    return HyperBarTools(
      ink: scheme.onSurface,
      fill: surface,
      child: Row(
        children: [
          HyperIconAction(
            tooltip: '按日期查找',
            onPressed: _session.entries.isEmpty ? null : _calendar,
            icon: const HyperIcon(Icons.calendar_today_outlined),
          ),
          SizedBox(width: gap),
          Expanded(
            child: Center(
              heightFactor: 1,
              child: Semantics(
                label: caption,
                value: connected ? '已连接' : '未连接',
                button: true,
                enabled: true,
                onTap: _settings,
                excludeSemantics: true,
                child: HyperAction(
                  tone: HyperTone.secondary,
                  onPressed: _settings,
                  backgroundColor: surface,
                  foregroundColor: scheme.onSurface,
                  padding: EdgeInsets.symmetric(
                    horizontal: narrow ? 6 : 12,
                    vertical: 10,
                  ),
                  radius: 24,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (connected) ...[
                        DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: scheme.primary,
                          ),
                          child: const SizedBox.square(dimension: 7),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 7),
                      const HyperIcon(Icons.expand_more_rounded, size: 16),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: gap),
          HyperIconAction(
            tooltip: '清除上下文',
            onPressed: _free && _session.canClearContext ? _clear : null,
            icon: const HyperIcon(Icons.format_clear),
          ),
        ],
      ),
    );
  }

  Widget _composer(bool compact) {
    final busy = _session.busy;
    final colors = Theme.of(context).colorScheme;
    final lineStyle = Theme.of(
      context,
    ).textTheme.bodyLarge!.copyWith(height: 1.25);
    final attachments = _files.isEmpty
        ? null
        : AssistantAttachments(
            items: _files,
            compact: compact,
            onOpen: _open,
            onRemove: (file) => setState(() => _files.remove(file)),
            onClear: () => setState(_files.clear),
          );
    final shortHint =
        compact ||
        MediaQuery.textScalerOf(context).scale(17) * 10 >
            MediaQuery.sizeOf(context).width - 164;
    final lineHeight =
        (MediaQuery.textScalerOf(context).scale(lineStyle.fontSize!) * 1.25)
            .ceilToDouble()
            .clamp(20.0, 44.0);
    return ListenableBuilder(
      listenable: _inputFocus,
      builder: (context, child) => AnimatedContainer(
        duration: AppMotion.adaptive(context, AppMotion.standard),
        curve: AppMotion.curve,
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(32),
          border: Border.all(
            color: _inputFocus.hasFocus
                ? colors.primary.withValues(alpha: 0.52)
                : colors.onSurface.withValues(alpha: 0.04),
          ),
        ),
        child: child,
      ),
      child: GlassSurface(
        preset: GlassSurfacePreset.floating,
        blurSigma: 12,
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: .09),
            blurRadius: 24,
            offset: const Offset(0, 4),
            spreadRadius: -2,
          ),
        ],
        fillColor: AppEntityTokens.fillFor(context).withValues(alpha: .84),
        borderRadius: BorderRadius.circular(32),
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (attachments != null && !compact) attachments,
            Row(
              crossAxisAlignment: compact
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.end,
              children: [
                HyperIconAction(
                  tooltip: '添加图片或 PDF',
                  onPressed: _free ? _pick : null,
                  tone: HyperToolTone.tonal,
                  icon: const HyperIcon(Icons.add_rounded, size: 24),
                ),
                if (attachments != null && compact) attachments,
                Expanded(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: compact ? lineHeight : double.infinity,
                    ),
                    child: TextField(
                      key: const ValueKey('assistant_input'),
                      controller: _draft,
                      focusNode: _inputFocus,
                      minLines: 1,
                      // maxLines: 1 installs a formatter that strips pasted line breaks.
                      maxLines: compact
                          ? null
                          : attachments == null
                          ? 4
                          : 3,
                      style: compact ? lineStyle : null,
                      strutStyle: compact
                          ? StrutStyle.fromTextStyle(
                              lineStyle,
                              forceStrutHeight: true,
                            )
                          : null,
                      textAlignVertical: TextAlignVertical.center,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      readOnly: busy,
                      decoration: InputDecoration(
                        hintText: shortHint
                            ? '发消息'
                            : _files.isEmpty
                            ? '发消息'
                            : '直接发送或补充要求',
                        isDense: true,
                        hintMaxLines: 1,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: compact ? 8 : 10,
                          vertical: compact ? 0 : 12,
                        ),
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                      ),
                    ),
                  ),
                ),
                ValueListenableBuilder(
                  valueListenable: _draft,
                  builder: (_, value, _) {
                    final text = value.text.trim();
                    final enabled = text.isNotEmpty || _files.isNotEmpty;
                    final (label, icon) = busy
                        ? ('停止', Icons.stop_rounded)
                        : ('发送', Icons.arrow_upward_rounded);
                    return HyperIconAction(
                      tone: HyperToolTone.filled,
                      tooltip: label,
                      onPressed: busy
                          ? _session.stop
                          : (enabled && _free ? () => _send() : null),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      disabledBackgroundColor: AppEntityTokens.subtleFillFor(
                        context,
                      ),
                      icon: HyperIcon(icon),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ime = MediaQuery.viewInsetsOf(context).bottom > 0;
    const composerSpacing = 4.0;
    final gap = ime ? 0.0 : GlassNavigationBar.gap + composerSpacing;
    final inset = ime
        ? 8.0
        : GlassNavigationBar.overlayMargin(context) + composerSpacing;
    final gutter = MediaQuery.sizeOf(context).width <= 360 ? 12.0 : 16.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        const IgnorePointer(
          child: HyperCanvas(
            grouped: true,
            tint: Color(0xFF91AEFF),
            light: Color(0xFF73E5F4),
            height: 690,
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
                  child: LayoutBuilder(
                    builder: (context, constraints) => ListenableBuilder(
                      listenable: _session,
                      builder: (_, _) {
                        final height = constraints.maxHeight - inset;
                        final hasFeed = _session.entries.isNotEmpty;
                        final inline =
                            constraints.maxWidth >= 500 &&
                            MediaQuery.sizeOf(context).height < 480;
                        final tools = height > 178 || !ime;
                        return Column(
                          children: [
                            if (inline)
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: constraints.maxHeight,
                                ),
                                child: Row(
                                  children: [
                                    if (tools) ...[
                                      SizedBox(
                                        width: constraints.maxWidth * .46,
                                        child: _header(compact: true),
                                      ),
                                      const SizedBox(width: 12),
                                    ],
                                    Expanded(child: _composer(true)),
                                  ],
                                ),
                              )
                            else if (tools)
                              _header(),
                            Expanded(
                              child: inline
                                  ? Offstage(
                                      offstage: ime && height < 120,
                                      child: ScrollEdgeFog(
                                        showBottom: false,
                                        showTop: hasFeed,
                                        fadeTopToTransparent: true,
                                        topHeight: 12,
                                        child: _conversation(
                                          ime
                                              ? 8
                                              : GlassNavigationBar.scrollClearance(
                                                  context,
                                                ),
                                        ),
                                      ),
                                    )
                                  : FloatingOverlayLayout(
                                      fadeTop: hasFeed && height > 220,
                                      wrapBottomInSurface: false,
                                      bottomSpacing: 12,
                                      navigationGap: gap,
                                      bottomMargin: EdgeInsets.only(
                                        bottom: inset,
                                      ),
                                      bottom: _composer(height < 280),
                                      bodyBuilder: (_, padding) =>
                                          _conversation(padding.bottom),
                                    ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DecisionSheet extends StatelessWidget {
  const _DecisionSheet({
    required this.title,
    required this.description,
    required this.primary,
    required this.onPrimary,
  });

  final String title;
  final String description;
  final String primary;
  final VoidCallback onPrimary;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: text.titleLarge),
            const SizedBox(height: 12),
            Text(description, style: text.bodyLarge),
            const SizedBox(height: 24),
            HyperAction(onPressed: onPrimary, child: Text(primary)),
            HyperAction(
              tone: HyperTone.text,
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
  }
}
