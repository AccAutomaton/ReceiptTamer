import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/application/assistant/intake_request.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/ledger_reader.dart';
import 'package:receipt_tamer/application/assistant/task_hub.dart';
import 'package:receipt_tamer/application/assistant/task_store.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_canvas.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/floating_overlay_layout.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_navigation_bar.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';
import 'package:receipt_tamer/presentation/widgets/common/merchant_name.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';

import 'assistant_attachments.dart';
import 'assistant_authorization.dart';
import 'assistant_conversation.dart';
import 'pair_review_card.dart';
import 'review_desk.dart';
import 'rewind_screen.dart';
import 'task_panel.dart';

/// The shell retains this branch. Drafts and chat do not enter preferences,
/// the business database, the file archive or backups.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({
    super.key,
    this.adapter,
    this.journal,
    this.tasks,
    this.pickFiles = pickAssistantAttachments,
  });

  final DeepSeekAdapter? adapter;
  final AssistantJournal? journal;
  final TaskHub? tasks;
  final Future<List<AssistantAttachment>> Function() pickFiles;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  late final _journal = widget.journal ?? AssistantJournal();
  late final _tasks = widget.tasks ?? TaskHub.instance;
  late final _session = AssistantSession(
    widget.adapter ?? DeepSeekAdapter.instance,
    tasks: _tasks,
  );
  late final _updates = Listenable.merge([_session, _tasks]);
  final _draft = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  final _answerStart = GlobalKey();
  final _taskAnchor = GlobalKey();
  final _welcomeTasks = GlobalKey();
  final _composerKey = GlobalKey();
  final _viewport = GlobalKey();
  int _scrollEpoch = 0;
  bool _revealAnswer = false;
  final _files = <AssistantAttachment>[];
  bool _allowAutoSave = false;

  bool _automatic(String text) =>
      _allowAutoSave && _tasks.autoSave && permitsAutoSave(text);

  bool _picking = false;
  bool _asking = false;
  String? _selectedId;
  int _noticeRevision = 0;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    LedgerCoordinator.restored.addListener(_clearDraft);
    _tasks.addListener(_noticeOpened);
    _noticeOpened();
  }

  void _clearDraft() {
    _inputFocus.unfocus();
    _draft.clear();
    _selectedId = null;
    setState(_files.clear);
  }

  void _noticeOpened() {
    if (_scheduled || _tasks.openedId == null) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final id = _tasks.openedId;
      if (id == null) return;
      _tasks.consumeOpen();
      _inputFocus.unfocus();
      final found =
          _tasks.pending.any((e) => e.id == id) ||
          _tasks.links.any((e) => e.id == id);
      setState(() {
        _selectedId = found ? id : null;
        _noticeRevision++;
      });
      _toLatest();
      if (found) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _selectedId != id || !_scroll.hasClients) return;
          final target = _taskAnchor.currentContext?.findRenderObject();
          if (target != null && target.attached) {
            unawaited(_scroll.position.ensureVisible(target, alignment: .5));
          }
        });
      }
      if (!found && _session.pending == null) {
        AppNotice.info(context, '任务状态已更新，请查看最新记录。');
      }
    });
  }

  void _notifications() {
    _inputFocus.unfocus();
    unawaited(showTaskNotifications(context, _tasks));
  }

  Future<void> _rewind({
    int? keep,
    String? batch,
    bool conversation = false,
  }) async {
    if (_asking || _picking || _session.pending != null) {
      AppNotice.info(context, '请先停止或完成当前操作。');
      return;
    }
    if (_tasks.autoSave &&
        _tasks.pending.any(
          (t) => _tasks.isRunning(t.id) && t.branch == _session.branch,
        )) {
      AppNotice.info(context, '本轮附件仍在处理，请先停止或等待完成后再回退。');
      return;
    }
    if (keep == _session.turns.length) {
      AppNotice.info(context, '这已经是最后一条回复。');
      return;
    }
    _inputFocus.unfocus();
    _asking = true;
    try {
      final result = await Navigator.of(context, rootNavigator: true)
          .push<String>(
            MaterialPageRoute(
              builder: (_) => RewindScreen(
                session: _session,
                journal: _journal,
                onNotifications: _notifications,
                initialKeep: keep,
                batch: batch,
                conversation: conversation,
                hasDraft: _draft.text.isNotEmpty || _files.isNotEmpty,
                retainedFiles: () =>
                    _tasks.pending.expand((t) => t.recordedFiles()),
                onRestore: (text, files) {
                  if (!mounted) return;
                  setState(() {
                    _draft.value = TextEditingValue(
                      text: text,
                      selection: TextSelection.collapsed(offset: text.length),
                    );
                    _allowAutoSave = false;
                    _files
                      ..clear()
                      ..addAll(files);
                  });
                },
              ),
            ),
          );
      if (mounted) unawaited(_tasks.refreshLinks());
      if (mounted && result != null) {
        _toLatest(
          revealAnswer:
              _files.isEmpty && _session.turns.lastOrNull?.batch != null,
        );
        AppNotice.info(context, result);
      }
    } finally {
      _asking = false;
    }
  }

  @override
  void dispose() {
    _tasks.removeListener(_noticeOpened);
    LedgerCoordinator.restored.removeListener(_clearDraft);
    _session.dispose();
    _scroll.dispose();
    _draft.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _toLatest({bool revealAnswer = false}) {
    final epoch = ++_scrollEpoch;
    _revealAnswer = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || epoch != _scrollEpoch || !_scroll.hasClients) return;
      _scroll.jumpTo(0);
      _revealAnswer = revealAnswer;
      if (revealAnswer && MediaQuery.viewInsetsOf(context).bottom == 0) {
        _revealAfterLayout();
      }
    });
  }

  // The reversed list needs one layout to measure the composer after the
  // keyboard closes and a second to apply its bottom padding to the feed.
  Future<void> _revealAfterLayout() async {
    _revealAnswer = false;
    final epoch = _scrollEpoch;
    final frames = WidgetsBinding.instance;
    frames.scheduleFrame();
    await frames.endOfFrame;
    await frames.endOfFrame;
    if (!mounted ||
        epoch != _scrollEpoch ||
        !_scroll.hasClients ||
        _scroll.position.isScrollingNotifier.value ||
        _scroll.offset != 0 ||
        MediaQuery.viewInsetsOf(context).bottom > 0) {
      return;
    }
    final marker = _answerStart.currentContext?.findRenderObject();
    final view = _viewport.currentContext?.findRenderObject();
    if (marker is! RenderBox || view is! RenderBox) return;
    final top = marker.localToGlobal(Offset.zero, ancestor: view).dy;
    final inset = view.size.height < 300 ? 12.0 : 28.0;
    if (top < inset) {
      _scroll.jumpTo(
        (inset - top).clamp(0.0, _scroll.position.maxScrollExtent),
      );
    }
  }

  Future<void> _settings() async {
    _inputFocus.unfocus();
    await context.push('/settings/model-management?section=provider');
    if (mounted) await _session.refresh();
  }

  Future<void> _pick() async {
    if (_picking) return;
    _inputFocus.unfocus();
    _picking = true;
    final generation = LedgerCoordinator.generation;
    try {
      final selected = await widget.pickFiles();
      if (!mounted ||
          selected.isEmpty ||
          generation != LedgerCoordinator.generation) {
        return;
      }
      final paths = _files.map((file) => file.path).toSet();
      setState(() {
        if (_files.isEmpty) _allowAutoSave = _tasks.autoSave;
        _files.addAll(
          selected.where((file) => file.supported && paths.add(file.path)),
        );
      });
      if (selected.any((file) => !file.supported)) {
        AppNotice.warning(context, '部分文件不可用，请选择 JPG、PNG、WebP 或 PDF。');
      }
      _toLatest();
    } catch (_) {
      if (mounted) AppNotice.warning(context, '无法选择文件，请稍后重试。');
    } finally {
      _picking = false;
    }
  }

  Future<void> _open(AssistantAttachment file) async {
    _inputFocus.unfocus();
    final consumed = await openAssistantAttachment(context, file);
    if (consumed && mounted) setState(() => _files.remove(file));
  }

  Future<void> _reset() async {
    if (_draft.text.isEmpty && _files.isEmpty && _session.turns.isEmpty) {
      _session.clear();
      _inputFocus.requestFocus();
      return;
    }
    _inputFocus.unfocus();
    final confirmed = await showGlassContentBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheet) => _DecisionSheet(
        title: '开启新对话？',
        description: '将清空当前对话、未发送的文字和附件列表。原始文件和已保存的记录会保留。',
        primary: '清空并新建',
        onPrimary: () => Navigator.pop(sheet, true),
      ),
    );
    if (confirmed == true && mounted) {
      _draft.clear();
      _files.clear();
      _session.clear();
    }
  }

  Future<void> _review(
    String text,
    List<AssistantAttachment> files, {
    AssistantTask? resume,
    LinkBatch? links,
  }) async {
    if (_asking || _session.pending != null || _picking) {
      AppNotice.info(context, '请先完成或停止当前操作。');
      return;
    }
    if (resume != null &&
        !_tasks.pending.any(
          (e) => e.id == resume.id && e.generation == resume.generation,
        )) {
      AppNotice.info(context, '批次状态已更新，请重新选择。');
      return;
    }
    _inputFocus.unfocus();
    _asking = true;
    final generation = LedgerCoordinator.generation;
    final branch = _session.branch;
    final turn =
        resume != null && resume.branch == branch && _tasks.isRunning(resume.id)
        ? resume.turn
        : _session.reserveTurn();
    var committed = false;
    var originals = files;
    final automatic = resume == null && links == null && _automatic(text);
    try {
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          builder: (_) => ReviewDesk(
            journal: _journal,
            hub: _tasks,
            allowAutoSave: automatic,
            files: files,
            request: text,
            resume: resume,
            links: links,
            onPrepared: (prepared) => originals = prepared,
            onSaved: (receipt) {
              if (!mounted ||
                  committed ||
                  generation != LedgerCoordinator.generation) {
                return;
              }
              final remaining = files.length - receipt.consumed.length;
              committed = _session.committed(
                branch: branch,
                turn: turn,
                batch: receipt.batch,
                request: text,
                files: originals,
                confirmation: [
                  '已自动保存 ${receipt.consumed.length} 份单据。',
                  if (receipt.links > 0) '按店铺授权关联了 ${receipt.links} 笔订单。',
                  if (receipt.review) '还有待核对的发票关联。',
                  if (remaining > 0) '另有 $remaining 份留在待办。',
                ].join(),
              );
              if (!committed) {
                AppNotice.info(context, '单据已保存，可在操作历史查看。');
              } else if (!_asking &&
                  _files.isEmpty &&
                  _scroll.hasClients &&
                  _scroll.offset <= 0) {
                _toLatest(revealAnswer: true);
              }
            },
            branch: branch,
            turn: turn,
            onConsumed: (path) {
              if (resume != null ||
                  !mounted ||
                  generation != LedgerCoordinator.generation) {
                return;
              }
              setState(() => _files.removeWhere((e) => e.path == path));
              if (_files.isEmpty && _draft.text.trim() == text) _draft.clear();
            },
            onCommitted: (plan) {
              if (!mounted ||
                  committed ||
                  generation != LedgerCoordinator.generation) {
                return;
              }
              committed = _session.committed(
                branch: branch,
                turn: turn,
                batch: plan.batch,
                confirmation: PairSaveCounts(plan).message,
                request: text,
                files: originals,
              );
            },
          ),
        ),
      );
      if (!mounted || generation != LedgerCoordinator.generation) return;
      if (committed) _selectedId = null;
      _toLatest(revealAnswer: committed);
      unawaited(_tasks.refresh());
    } finally {
      _asking = false;
    }
  }

  Future<void> _follow(LedgerStep step) async {
    if (_asking || _picking || _session.pending != null) {
      AppNotice.info(context, '请先停止或完成当前操作。');
      return;
    }
    _inputFocus.unfocus();
    _asking = true;
    try {
      final answered = await _session.follow(step);
      if (mounted) {
        _toLatest(revealAnswer: answered && _session.problem == null);
      }
    } finally {
      _asking = false;
    }
  }

  bool _openingLink = false;

  Future<void> _openLink(LedgerLink link) async {
    if (_openingLink) return;
    _openingLink = true;
    _inputFocus.unfocus();
    try {
      final generation = LedgerCoordinator.generation;
      String? path;
      try {
        path = await link.route();
      } catch (_) {
        path = null;
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      if (path == null || generation != LedgerCoordinator.generation) {
        AppNotice.warning(context, '这条记录已发生变化，请重新查询。');
        return;
      }
      await context.push(path);
    } finally {
      _openingLink = false;
    }
  }

  Future<void> _offerProvider() async {
    _asking = true;
    final branch = _session.branch;
    try {
      final open = await showGlassContentBottomSheet<bool>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        builder: (sheet) => _DecisionSheet(
          title: '这条消息需要云端模型',
          description: '尚未发送，草稿已保留。设置后仍需你确认发送，也可以继续在本机查账。',
          primary: '设置模型供应商',
          onPrimary: () => Navigator.pop(sheet, true),
        ),
      );
      if (open == true && mounted && branch == _session.branch) {
        await _settings();
      }
    } finally {
      _asking = false;
    }
  }

  Future<void> _send() async {
    if (_asking || _picking || _session.pending != null) return;
    _inputFocus.unfocus();
    final text = _draft.text.trim();
    final generation = LedgerCoordinator.generation;
    if (text == '/rewind') {
      _draft.clear();
      await _rewind(conversation: true);
      return;
    }
    final files = List<AssistantAttachment>.unmodifiable(_files);
    if (files.isNotEmpty && IntakeRequest(text).processesFiles) {
      await _review(text, files);
      return;
    }
    if (text.isEmpty) return;
    _asking = true;
    final previous = _session.turns.length;
    final answered = await _session.answerLocally(text, files: files);
    _asking = false;
    if (!mounted ||
        text != _draft.text.trim() ||
        generation != LedgerCoordinator.generation) {
      return;
    }
    if (answered) {
      final added = _session.turns.length > previous;
      if (added) _draft.clear();
      _toLatest(revealAnswer: added);
      return;
    }
    final connection = _session.connectionId;
    final provider = _session.provider;
    if (connection == null || provider == null) {
      await _offerProvider();
      return;
    }
    _asking = true;
    final recent = _session.recentContext;
    final choice = await showGlassContentBottomSheet<TextScope>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheet) => AssistantAuthorization(
        provider: provider,
        text: text,
        recent: recent,
      ),
    );
    _asking = false;
    if (choice == null ||
        !mounted ||
        text != _draft.text.trim() ||
        generation != LedgerCoordinator.generation) {
      return;
    }
    _toLatest();
    final received = await _session.send(
      approvedConnection: connection,
      approvedProvider: provider,
      text: text,
      includeContext: choice == TextScope.recent,
      approvedHistory: recent,
      withTools: choice == TextScope.ledger,
      files: files,
    );
    if (!mounted) return;
    if (received && text == _draft.text.trim()) _draft.clear();
    _toLatest(revealAnswer: received);
  }

  String _billTotal(Iterable<LinkBatch> batches) {
    final cents = batches
        .expand((b) => b.invoices.values)
        .fold<int>(0, (s, i) => s + (i.totalAmount * 100).round());
    return '¥${(cents / 100).toStringAsFixed(2)}';
  }

  String _billNames(LinkBatch batch) => batch.invoices.values
      .map(
        (i) => [
          '#${i.id}',
          if (i.sellerName.trim().isNotEmpty) i.sellerName.trim(),
        ].join(' '),
      )
      .join('、');

  Widget _reminders(List<LinkBatch> batches) {
    final compact =
        MediaQuery.sizeOf(context).width - 128 <
        MediaQuery.textScalerOf(context).scale(17) * 13;
    final focus = batches.where((b) => b.id == _selectedId).firstOrNull;
    Widget item(LinkBatch batch) => HyperPreference(
      key: batch.id == _selectedId ? _taskAnchor : ValueKey(batch.id),
      selected: _selectedId == batch.id,
      leading: compact ? null : const HyperIcon(Icons.link_rounded),
      title: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('核对关联'),
                Wrap(
                  spacing: 12,
                  children: [
                    Text('${batch.invoices.length} 张发票'),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(_billTotal([batch])),
                    ),
                  ],
                ),
              ],
            )
          : Text(
              '核对关联 · ${batch.invoices.length} 张发票 · ${_billTotal([batch])}',
            ),
      detail: MerchantName(
        _billNames(batch),
        maxLines: batches.length == 1 ? 2 : null,
      ),
      trailing: const HyperIcon(Icons.chevron_right_rounded),
      onTap: () => _review('核对已保存发票的关联', const [], links: batch),
    );
    final n = batches.fold<int>(0, (n, b) => n + b.invoices.length);
    return AppCard(
      margin: const EdgeInsets.only(top: 12),
      padding: EdgeInsets.zero,
      child: batches.length == 1
          ? item(batches.single)
          : HyperDisclosure(
              // A second tap on the same notification must reopen a collapsed list.
              key: ValueKey(focus == null ? null : _noticeRevision),
              initiallyExpanded: focus != null,
              title: Text('待关联发票 · $n 张'),
              detail: Text('${batches.length} 批 · ${_billTotal(batches)}'),
              childrenPadding: EdgeInsets.zero,
              children: [for (final b in batches) item(b)],
            ),
    );
  }

  void _showWelcomeTasks() {
    final target = _welcomeTasks.currentContext;
    if (target == null) return;
    _inputFocus.unfocus();
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  Widget _taskCards({Key? key}) => Column(
    key: key,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_tasks.links.isNotEmpty) _reminders(_tasks.links),
      if (_tasks.pending.isNotEmpty)
        TaskPanel(
          key:
              !_tasks.links.any((batch) => batch.id == _selectedId) &&
                  _tasks.pending.any((task) => task.id == _selectedId)
              ? _taskAnchor
              : null,
          hub: _tasks,
          selectedId: _selectedId,
          onSelected: (id) => setState(() => _selectedId = id),
          onResume: (task) =>
              _review(task.reviewRequest, task.files, resume: task),
          onNotifications: _files.isEmpty ? _notifications : null,
        ),
    ],
  );

  Widget _conversation(double bottomClearance, {bool wide = false}) {
    final turns = _session.turns;
    final pending = _session.pending != null;
    final problem = _session.problem;
    final hasTasks = _tasks.pending.isNotEmpty || _tasks.links.isNotEmpty;
    if (turns.isEmpty && !pending && problem == null && _files.isEmpty) {
      return AssistantWelcome(
        tasks: hasTasks ? _taskCards(key: _welcomeTasks) : null,
        onShowTasks: _showWelcomeTasks,
        controller: hasTasks ? _scroll : null,
        bottomClearance: bottomClearance,
        onPick: _pick,
        onPrompt: (prompt) {
          final previous = _draft.text.trimRight();
          final text = previous.endsWith(prompt)
              ? previous
              : [if (previous.isNotEmpty) previous, prompt].join('\n');
          _draft.value = TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          );
          _inputFocus.requestFocus();
        },
      );
    }
    Widget exchange(int i) {
      final turn = turns[i];
      return AssistantExchange(
        turn: turn,
        ordinal: i + 1,
        onBefore: () => _rewind(keep: i),
        answerKey: i + 1 == turns.length ? _answerStart : null,
        wide: wide,
        onAfter: i + 1 == turns.length ? null : () => _rewind(keep: i + 1),
        onReceipt: () => _rewind(batch: turn.batch),
        onFollow: _follow,
        onOpen: _openLink,
      );
    }

    return ListView.builder(
      key: _viewport,
      controller: _scroll,
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(top: 30, bottom: bottomClearance),
      itemCount: turns.isEmpty ? 1 : turns.length,
      itemBuilder: (context, index) {
        if (index > 0) return exchange(turns.length - 1 - index);
        // Keep the newest answer measurable even when tasks and attachments
        // alone exceed the viewport and its lazy-list cache.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (turns.isNotEmpty) exchange(turns.length - 1),
            if (hasTasks) _taskCards(),
            if (_files.isNotEmpty)
              AssistantAttachments(
                items: _files,
                onOpen: _open,
                onNotifications: _notifications,
                notificationsEnabled: _tasks.enabled,
                onRemove: (file) => setState(() => _files.remove(file)),
              ),
            if (!pending && _files.isNotEmpty && _tasks.autoSave)
              ValueListenableBuilder(
                valueListenable: _draft,
                builder: (context, value, _) {
                  if (!permitsAutoSave(value.text)) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: HyperSegments<bool>(
                      options: const {false: '本次先核对', true: '自动保存'},
                      selected: _allowAutoSave,
                      onChanged: (automatic) =>
                          setState(() => _allowAutoSave = automatic),
                    ),
                  );
                },
              ),
            if (pending || problem != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          problem ?? '正在等待 ${_session.modelLabel} 回复…',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: problem == null
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.error,
                              ),
                        ),
                      ),
                    ),
                    if (pending && _tasks.pending.isEmpty && _files.isEmpty)
                      HyperIconAction(
                        tooltip: '进度通知设置',
                        onPressed: _notifications,
                        icon: HyperIcon(
                          _tasks.enabled
                              ? Icons.notifications_active_outlined
                              : Icons.notifications_outlined,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _header({bool compact = false}) {
    final scheme = Theme.of(context).colorScheme;
    final connected = _session.connectionId != null;
    final free = _session.pending == null;
    const caption = '模型供应商';
    final surface = AppEntityTokens.fillFor(context).withValues(alpha: .80);
    return HyperBarTools(
      ink: scheme.onSurface,
      fill: surface,
      child: Row(
        children: [
          HyperIconAction(
            tooltip: '操作历史',
            onPressed: free ? () => _rewind() : null,
            icon: const HyperIcon(Icons.history_rounded),
          ),
          SizedBox(width: compact ? 6 : 10),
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
                    horizontal: compact ? 9 : 18,
                    vertical: 10,
                  ),
                  radius: 24,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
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
                        const Text(caption),
                        const SizedBox(width: 7),
                        const HyperIcon(Icons.expand_more_rounded, size: 16),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(width: compact ? 6 : 10),
          HyperIconAction(
            tooltip: '新对话',
            onPressed: free ? _reset : null,
            icon: const HyperIcon(Icons.edit_square),
          ),
        ],
      ),
    );
  }

  String? _fileAction(String text) {
    final request = IntakeRequest(text);
    if (_files.isEmpty || !request.processesFiles) return null;
    if (request.duplicatesOnly) return '仅检查重复';
    if (request.previewOnly) return '只识别不保存';
    if (_automatic(text)) return '识别并自动保存清晰单据';
    return '识别并预览附件';
  }

  Widget _composer(bool compact) {
    final busy = _session.pending != null;
    final colors = Theme.of(context).colorScheme;
    final lineStyle = Theme.of(
      context,
    ).textTheme.bodyLarge!.copyWith(height: 1.25);
    final shortHint =
        compact ||
        MediaQuery.textScalerOf(context).scale(17) * 10 >
            MediaQuery.sizeOf(context).width - 164;
    final lineHeight =
        (MediaQuery.textScalerOf(context).scale(lineStyle.fontSize!) * 1.25)
            .ceilToDouble()
            .clamp(20.0, 44.0);
    return ListenableBuilder(
      key: _composerKey,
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
        child: Row(
          crossAxisAlignment: compact
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.end,
          children: [
            HyperIconAction(
              tooltip: '添加图片或 PDF',
              onPressed: _pick,
              tone: HyperToolTone.tonal,
              icon: const HyperIcon(Icons.add_rounded, size: 24),
            ),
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
                  maxLines: compact ? null : 4,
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
                  onChanged: (_) => _session.dismissProblem(),
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                  autocorrect: false,
                  decoration: InputDecoration(
                    hintText: switch ((_files.isEmpty, shortHint)) {
                      (true, true) => '输入问题',
                      (true, false) => '输入你的问题',
                      (false, _) when _automatic('') =>
                        shortHint ? '自动保存' : '自动保存或输入问题',
                      (false, true) => '识别或提问',
                      (false, false) => '可直接识别或输入问题',
                    },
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
                final (label, icon) = switch (busy ? null : _fileAction(text)) {
                  _ when busy => ('停止等待', Icons.stop_rounded),
                  final String action => (
                    action,
                    _automatic(text)
                        ? Icons.check_rounded
                        : Icons.document_scanner_outlined,
                  ),
                  null => ('发送文字', Icons.send_rounded),
                };
                return HyperIconAction(
                  tone: HyperToolTone.filled,
                  tooltip: label,
                  onPressed: busy ? _session.stop : (enabled ? _send : null),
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ime = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (!ime && _revealAnswer) _revealAfterLayout();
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
                      listenable: _updates,
                      builder: (_, _) {
                        final height = constraints.maxHeight - inset;
                        final hasFeed =
                            _session.turns.isNotEmpty ||
                            _files.isNotEmpty ||
                            _tasks.pending.isNotEmpty ||
                            _tasks.links.isNotEmpty;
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
                                        width: constraints.maxWidth * .44,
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
                                          wide: true,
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
