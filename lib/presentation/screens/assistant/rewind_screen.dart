import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/rewind.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_divider.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/empty_state.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';

import 'assistant_refresh.dart';
import 'assistant_rules.dart';
import 'learning_screen.dart';

enum _Mode { both, ledger, chat }

class RewindScreen extends StatefulWidget {
  const RewindScreen({
    super.key,
    required this.session,
    required this.journal,
    required this.onRestore,
    required this.hasDraft,
    this.onNotifications,
    this.retainedFiles,
    this.initialKeep,
    this.conversation = false,
    this.batch,
  });

  final AssistantSession session;
  final AssistantJournal journal;
  final void Function(String, List<AssistantAttachment>) onRestore;
  final bool hasDraft;
  final VoidCallback? onNotifications;
  final Iterable<AssistantAttachment> Function()? retainedFiles;
  final int? initialKeep;
  final bool conversation;
  final String? batch;

  @override
  State<RewindScreen> createState() => _RewindScreenState();
}

class _RewindScreenState extends State<RewindScreen> {
  final _generation = LedgerCoordinator.generation;
  List<JournalEntry>? _history;
  final _expanded = <String, bool>{};
  int? _loadedRevision;
  late bool _chat = widget.conversation || widget.initialKeep != null;
  bool _loading = false;
  bool _saving = false;
  bool _redo = false;
  String? _error;
  RewindPoint? _point;
  List<JournalEntry>? _selection;
  _Mode _mode = _Mode.both;

  bool get _preview => _point != null || _selection != null;
  bool get _direct => widget.initialKeep != null;
  bool get _nested => _preview && !_direct;
  bool get _expired =>
      _generation != LedgerCoordinator.generation ||
      (_direct && _point == null) ||
      (_point != null && !_point!.validFor(widget.session));

  @override
  void initState() {
    super.initState();
    final keep = widget.initialKeep;
    if (keep != null && keep >= 0 && keep < widget.session.turns.length) {
      _point = RewindPoint(widget.session, keep);
    }
    if (!_chat || _point?.batches.isNotEmpty == true) _load();
  }

  Future<void> _load() async {
    if (_loading || _saving) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final revision = LedgerCoordinator.revision;
      final history = await widget.journal.history();
      if (mounted) {
        _history = history;
        _loadedRevision = revision;
      }
    } catch (_) {
      _error = '无法读取操作历史，请稍后重试。';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _back() {
    if (_saving) return;
    if (!_nested) {
      Navigator.of(context).pop();
      return;
    }
    final refresh =
        _error != null || _loadedRevision != LedgerCoordinator.revision;
    setState(() {
      _point = null;
      _selection = null;
      _error = null;
      _mode = _Mode.both;
      _redo = false;
    });
    if (!_chat && refresh) _load();
  }

  void _chooseTurn(int keep) {
    setState(() {
      _error = null;
      _point = RewindPoint(widget.session, keep);
    });
    if (_point!.batches.isNotEmpty) _load();
  }

  void _chooseOperations(List<JournalEntry> items, bool redo) {
    setState(() {
      _error = null;
      _selection = items;
      _mode = _Mode.ledger;
      _redo = redo;
    });
  }

  Future<void> _confirm(List<JournalEntry> entries) async {
    if (_saving ||
        _loading ||
        _error != null && _mode != _Mode.chat ||
        _expired) {
      return;
    }
    final point = _point;
    if (point != null && !point.validFor(widget.session)) return;
    final branch = widget.session.branch;
    final restore = point != null && _mode != _Mode.ledger;
    setState(() => _saving = true);

    if (entries.isNotEmpty) {
      try {
        await widget.journal.change(entries, redo: _redo);
      } catch (error) {
        if (!mounted) return;
        setState(() {
          _error = error is JournalConflict
              ? error.message
              : '未能完成操作，请返回历史重新核对。';
          _saving = false;
        });
        return;
      }
    }

    // A refresh failure after commit must not invite a second submission.
    if (!mounted) return;
    final notes = <String>[];
    var history = _history ?? const <JournalEntry>[];
    if (entries.isNotEmpty) {
      notes.add(
        _redo ? '已重做 ${entries.length} 项。' : '已撤销 ${entries.length} 项。',
      );
      try {
        history = await widget.journal.history();
      } catch (_) {
        history = const [];
        notes.add('请重新打开历史核对状态。');
      }
      if (!mounted) return;
      try {
        await refreshLedger(context);
      } catch (_) {
        notes.add('请重新打开账本查看。');
      }
    }
    if (!mounted) return;
    final files = restore
        ? await point.recover(
            history,
            pending: widget.retainedFiles?.call() ?? const [],
          )
        : const <AssistantAttachment>[];
    if (!mounted) return;
    final changed =
        (point == null || point.validFor(widget.session)) &&
        widget.session.rewind(
          branch: branch,
          keep: restore ? point.keep : null,
          statuses: receiptStatuses(history),
        );
    if (restore && changed) {
      widget.onRestore(point.text, files);
      notes.add('已回到发送前，草稿未发送。');
      final missed = point.target.files.length - files.length;
      if (missed > 0) notes.add('$missed 份附件不可用或重复。');
    } else if (!changed) {
      notes.add('对话已切换，未更改当前对话。');
    }
    Navigator.of(context).pop(notes.join());
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving && !_nested,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _nested) _back();
      },
      child: GlassPageScaffold(
        tint: const Color(0xFF9EB6FF),
        light: const Color(0xFFA2E6EC),
        appBar: HyperBar(
          leading: HyperBack(onPressed: _back),
          title: Text(_preview ? (_redo ? '预览重做' : '预览回退') : '操作历史'),
          actions: [
            if (!_preview)
              HyperIconAction(
                tooltip: '自动保存与关联',
                icon: const HyperIcon(Icons.tune_rounded),
                onPressed: () => openLearning(context),
              ),
            if (!_preview && widget.onNotifications != null)
              HyperIconAction(
                tooltip: '进度通知设置',
                icon: const HyperIcon(Icons.notifications_outlined),
                onPressed: widget.onNotifications,
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListenableBuilder(
                listenable: widget.session,
                builder: (_, _) => _expired && !_saving
                    ? const Center(child: Text('账本或对话已切换，请返回后重新选择。'))
                    : ListView(
                        key: _preview
                            ? const ValueKey('rewind-preview')
                            : PageStorageKey(('history', _chat)),
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                        children: [
                          if (!_preview && widget.batch == null)
                            HyperSegments<bool>(
                              options: const {false: '账本操作', true: '对话回退'},
                              selected: _chat,
                              onChanged: _loading
                                  ? null
                                  : (chat) {
                                      setState(() {
                                        _chat = chat;
                                        _error = null;
                                      });
                                      if (!chat) _load();
                                    },
                            ),
                          if (_loading)
                            const HyperProgress.line()
                          else if (_preview)
                            ..._confirmation()
                          else if (_chat)
                            ..._conversation()
                          else if (_error != null) ...[
                            Text(_error!),
                            HyperAction(
                              tone: HyperTone.text,
                              onPressed: _load,
                              child: const Text('重试'),
                            ),
                          ] else
                            ..._operations(),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _historyHeading(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 0, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        const AssistantRules(
          title: '回退与重做规则',
          paragraphs: [
            '本机账本操作保留 30 天。撤销和重做只影响选中的操作，不会重新发出请求。',
            '对话回退仅显示当前对话。回到发送前可修改草稿再发送。',
            '确认前可核对账本和对话的变动范围。手工变更、原件和已导出的文件不受影响。',
          ],
        ),
      ],
    ),
  );

  Iterable<Widget> _conversation() sync* {
    final turns = widget.session.turns;
    yield _historyHeading('当前对话 · ${turns.length} 轮');
    if (turns.isEmpty) {
      yield const EmptyState(
        icon: Icons.chat_bubble_outline,
        title: '还没有可回退的消息',
      );
    }
    for (final (i, turn) in turns.indexed.toList().reversed) {
      yield AppCard(
        margin: const EdgeInsets.only(top: 8),
        padding: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '第 ${i + 1} 轮',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              Text(
                turn.question,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              if (turn.visibleAnswer.length > 84)
                HyperDisclosure(
                  hideDetailOnExpand: true,
                  title: const Text('助手回复'),
                  tilePadding: EdgeInsets.zero,
                  detail: Text(
                    turn.visibleAnswer,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  children: [SelectableText(turn.visibleAnswer)],
                )
              else
                Text(
                  turn.visibleAnswer,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              Wrap(
                children: [
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: () => _chooseTurn(i),
                    child: const Text('回到发送前'),
                  ),
                  if (i + 1 < turns.length)
                    HyperAction(
                      tone: HyperTone.text,
                      onPressed: () => _chooseTurn(i + 1),
                      child: const Text('保留到这里'),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    }
  }

  String _origin(JournalEntry entry) {
    final index = widget.session.turns.indexWhere(
      (t) => t.batch == entry.batch,
    );
    return index < 0 ? '原请求 #${entry.turn}' : '第 ${index + 1} 轮';
  }

  Widget _entryLabel(
    JournalEntry entry, {
    TextStyle? style,
    bool flagOriginal = true,
  }) {
    final protected = flagOriginal && entry.manuallyChanged;
    final label = protected ? '原回执 · ${entry.label}' : entry.label;
    if (entry.kind != 'link') return Text(label, style: style);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Wrap(
        spacing: 5,
        children: [
          if (protected) Text('原回执', style: style),
          for (final part in entry.linkLabels) Text(part, style: style),
        ],
      ),
    );
  }

  String _batchTitle(List<JournalEntry> group) {
    int count(String kind) => group.where((e) => e.kind == kind).length;
    final orders = count('order'),
        bills = count('invoice'),
        links = count('link');
    return [
      if (orders > 0) '订单 $orders 笔',
      if (bills > 0) '发票 $bills 张',
      if (links > 0) '关联 $links 条',
    ].join(' · ');
  }

  Iterable<Widget> _operations() sync* {
    yield _historyHeading(widget.batch == null ? '本机助手记录 · 30 天' : '本批操作');
    final groups = journalBatches(_history ?? const []);
    if (widget.batch != null) {
      groups.removeWhere((key, _) => key != widget.batch);
    }
    if (groups.isEmpty) {
      yield EmptyState(
        icon: Icons.history,
        title: widget.batch == null ? '暂无可回退的操作' : '这批记录已不可用',
      );
    }
    for (final group in groups.values) {
      final first = group.first;
      final active = group.where((e) => e.active).toList();
      final inactive = group.where((e) => !e.active).toList();
      final day = DateFormatter.formatStorage(first.time);
      final clock = TimeOfDay.fromDateTime(first.time).format(context);
      yield AppCard(
        margin: const EdgeInsets.only(top: 8),
        padding: EdgeInsets.zero,
        child: HyperDisclosure(
          key: ValueKey(first.batch),
          initiallyExpanded: _expanded[first.batch] ?? groups.length == 1,
          onExpansionChanged: (open) => _expanded[first.batch] = open,
          title: group.length == 1
              ? _entryLabel(first)
              : Text(_batchTitle(group)),
          detail: Wrap(
            spacing: 12,
            children: [
              Text(day),
              Text(clock),
              if (active.isNotEmpty) Text('生效 ${active.length} 项'),
              if (inactive.isNotEmpty) Text('已撤销 ${inactive.length} 项'),
              if (group.any((e) => e.manuallyChanged)) const Text('含手动变更'),
            ],
          ),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          children: [
            if (group.length == 1)
              _operation(first, single: true)
            else ...[
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _origin(first),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  if (active.isNotEmpty)
                    HyperAction(
                      tone: HyperTone.text,
                      icon: const HyperIcon(Icons.undo_rounded),
                      child: Text(
                        active.any((e) => e.manuallyChanged)
                            ? '本批撤销限制'
                            : '撤销本批',
                      ),
                      onPressed: () => _chooseOperations(active, false),
                    ),
                  if (inactive.isNotEmpty)
                    HyperAction(
                      tone: HyperTone.text,
                      icon: const HyperIcon(Icons.redo_rounded),
                      child: Text(
                        inactive.any((e) => e.manuallyChanged)
                            ? '本批重做限制'
                            : '重做本批',
                      ),
                      onPressed: () => _chooseOperations(inactive, true),
                    ),
                ],
              ),
              for (final entry in group) ...[
                const HyperDivider(),
                _operation(entry),
              ],
            ],
          ],
        ),
      );
    }
  }

  Widget _operation(JournalEntry entry, {bool single = false}) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(
      color: entry.active ? null : theme.colorScheme.onSurfaceVariant,
    );
    final label = single
        ? Text(_origin(entry), style: style)
        : _entryLabel(entry, style: style);
    final action = HyperAction(
      tone: HyperTone.text,
      onPressed: () => _chooseOperations([entry], !entry.active),
      child: Text(
        entry.manuallyChanged
            ? '查看限制'
            : entry.active
            ? '撤销这一步'
            : '重做这一步',
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: LayoutBuilder(
        builder: (context, size) {
          if (size.maxWidth < MediaQuery.textScalerOf(context).scale(16) * 16) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                label,
                Align(alignment: AlignmentDirectional.centerEnd, child: action),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: label),
              const SizedBox(width: 6),
              action,
            ],
          );
        },
      ),
    );
  }

  Widget _previewGroup({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    if (children.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return AppCard(
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              HyperIcon(icon, color: theme.colorScheme.primary, size: 21),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            ],
          ),
          for (final child in children)
            Padding(padding: const EdgeInsets.only(top: 8), child: child),
        ],
      ),
    );
  }

  Future<void> _openBatch(String batch) async {
    if (_saving || ModalRoute.of(context)?.isCurrent != true) return;
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => RewindScreen(
          session: widget.session,
          journal: widget.journal,
          batch: batch,
          onRestore: widget.onRestore,
          hasDraft: widget.hasDraft,
          onNotifications: widget.onNotifications,
          retainedFiles: widget.retainedFiles,
        ),
      ),
    );
    // A confirmed change invalidates the original preview. Propagate the
    // result to the assistant instead of applying the blocked action.
    if (mounted && result != null) Navigator.of(context).pop(result);
  }

  Iterable<Widget> _dependencies(List<JournalEntry> records) sync* {
    for (final group in journalBatches(records).values) {
      final first = group.first;
      final day = DateFormatter.formatStorage(first.time);
      final clock = TimeOfDay.fromDateTime(first.time).format(context);
      yield Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          for (final value in [day, clock, _origin(first)])
            Text(value, style: Theme.of(context).textTheme.bodySmall),
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => _openBatch(first.batch),
            child: const Text('查看本批'),
          ),
        ],
      );
      for (final entry in group) {
        yield _entryLabel(entry);
      }
    }
  }

  Iterable<Widget> _confirmation() sync* {
    final history = _history ?? const <JournalEntry>[];
    final point = _point;
    final items = point?.active(history) ?? _selection!;
    final missing =
        point != null &&
        point.batches
            .difference(history.map((e) => e.batch).toSet())
            .isNotEmpty;
    final available = point == null || point.validFor(widget.session);
    final restore = point != null && _mode != _Mode.ledger;
    final requested = _mode == _Mode.chat ? <JournalEntry>[] : items;
    final scope = RewindSelection(requested, history, redo: _redo);
    final entries = scope.entries;
    final enabled =
        available &&
        !scope.blocked &&
        (_error == null || _mode == _Mode.chat) &&
        (!missing || _mode == _Mode.chat) &&
        (restore || entries.isNotEmpty) &&
        !_saving;

    if (point != null) {
      yield _heading(
        _mode == _Mode.ledger
            ? '从第 ${point.keep + 1} 轮起撤销账本操作'
            : '回到第 ${point.keep + 1} 轮发送前',
      );
      yield AppCard(
        margin: const EdgeInsets.only(bottom: 16),
        child: Text(point.target.question),
      );
      if (items.isNotEmpty || missing) {
        yield HyperSegments<_Mode>(
          options: const {
            _Mode.both: '一起回退',
            _Mode.chat: '仅对话',
            _Mode.ledger: '仅账本',
          },
          selected: _mode,
          onChanged: _saving ? null : (mode) => setState(() => _mode = mode),
        );
      }
    }

    if (!enabled && !_saving) {
      final reason = TextStyle(color: Theme.of(context).colorScheme.error);
      yield _previewGroup(
        title: _redo ? '无法重做' : '无法回退',
        icon: Icons.lock_outline,
        children: [
          if (_error != null)
            Text(_error!, style: reason)
          else if (!available)
            Text('对话已切换，请返回重新选择。', style: reason)
          else if (missing)
            Text('部分操作历史已不可用。', style: reason),
          if (scope.protected.isNotEmpty) ...[
            Text('手工修改受保护。以下是原回执。', style: reason),
            for (final entry in scope.protected)
              _entryLabel(entry, flagOriginal: false),
          ],
          if (scope.occupied.isNotEmpty) ...[
            Text('请先撤销以下关联，再重做原组合', style: reason),
            ..._dependencies(scope.occupied),
          ],
          if (scope.external.isNotEmpty) ...[
            Text(_redo ? '请先重做其他批次的单据' : '请先撤销其他批次的关联', style: reason),
            ..._dependencies(scope.external),
          ],
          if (point != null) const Text('可切换到“仅对话”保留全部账目。'),
        ],
      );
      final unchanged = entries.where((e) => !e.manuallyChanged);
      if (unchanged.isNotEmpty) {
        yield _previewGroup(
          title: _redo ? '仍处于撤销状态' : '一并保留的操作',
          icon: Icons.history,
          children: [
            for (final entry in unchanged)
              _entryLabel(entry, flagOriginal: false),
          ],
        );
      }
      yield const SizedBox(height: 20);
      yield HyperAction(onPressed: _back, child: const Text('返回'));
      return;
    }

    yield _previewGroup(
      title: '会改变',
      icon: Icons.history,
      children: [
        if (restore) ...[
          Text(
            point.target.files.isEmpty
                ? '移除最后 ${point.count} 轮对话，恢复这轮文字。'
                : '移除最后 ${point.count} 轮对话，恢复这轮文字与 ${point.target.files.length} 份附件中仍可用的原件。',
          ),
          if (widget.hasDraft) const Text('现有输入和附件列表会被替换。'),
        ],
        if (entries.isNotEmpty) ...[
          Text(
            '${_redo ? '重做' : '撤销'} ${entries.length} 项 · 单据和受管文件 ${entries.where((e) => e.kind != 'link').length} 份 · 关联 ${entries.where((e) => e.kind == 'link').length} 条',
          ),
          for (final entry in requested)
            _entryLabel(entry, flagOriginal: false),
          if (scope.together.isNotEmpty) ...[
            Text(
              _redo ? '同时恢复同批单据' : '同时解除同批关联',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            for (final entry in scope.together)
              _entryLabel(entry, flagOriginal: false),
          ],
        ],
      ],
    );
    yield _previewGroup(
      title: '会保留',
      icon: Icons.lock_outline,
      children: [
        if (!restore) const Text('当前对话和未发送的草稿会保留。'),
        if (entries.isEmpty)
          Text(
            items.isEmpty
                ? '账本保持原样。'
                : '已保存的 ${items.length} 项操作及其关联证据不变。再次提交会先查重。',
          ),
        const Text('手工操作、其他会话的写入、相册原件及已导出文件都不受影响。'),
      ],
    );
    yield _previewGroup(
      title: '注意事项',
      icon: Icons.info_outline,
      children: [
        if (entries.isNotEmpty) ...[
          const Text('若记录有后续修改、其他关联或缺失文件，整次操作会中止。导出材料如有变化请重新生成。'),
          if (entries.any((e) => e.kind == 'link'))
            const Text('关联变化可能影响同票其他订单的分摊。'),
        ],
        if (restore) const Text('对话只在本机内存中保留。已发出的内容和模型费用无法撤回。'),
      ],
    );
    yield const SizedBox(height: 20);
    if (_saving) {
      yield const HyperProgress.line();
    } else {
      yield HyperAction(
        onPressed: enabled ? () => _confirm(entries) : null,
        child: Text(
          scope.together.isNotEmpty
              ? '${_redo ? "一并重做" : "一并撤销"} ${entries.length} 项'
              : _redo
              ? '确认重做'
              : restore
              ? '确认回退'
              : '确认撤销',
        ),
      );
    }
    yield HyperAction(
      tone: HyperTone.text,
      onPressed: _saving ? null : _back,
      child: const Text('取消'),
    );
  }
}
