import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_reader.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_tooltip.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/document_glyph.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

import 'intake_editor.dart';

class IntakePreview extends StatefulWidget {
  const IntakePreview({
    super.key,
    required this.files,
    required this.onChanged,
    required this.onManual,
    this.initialDrafts = const [],
    this.duplicatesOnly = false,
    this.onlyInvoices = false,
    this.refresh = 0,
    this.reader,
  });

  final List<AssistantAttachment> files;

  /// Results already checked by TaskHub for this visit.
  final List<IntakeDraft> initialDrafts;
  final bool duplicatesOnly, onlyInvoices;
  final int refresh;
  final ValueChanged<List<IntakeDraft>> onChanged;
  final ValueChanged<AssistantAttachment> onManual;
  final IntakeReader? reader;

  @override
  State<IntakePreview> createState() => _IntakePreviewState();
}

enum _DuplicateFilter { all, matched, unreadable }

class _IntakePreviewState extends State<IntakePreview>
    with AutomaticKeepAliveClientMixin {
  late final _reader = widget.reader ?? IntakeReader();
  late final _drafts = {for (final d in widget.initialDrafts) d.path: d};
  List<String> _paths = const [];
  Completer<void>? _active;
  String? _progress;
  String? _problem;
  _DuplicateFilter _filter = _DuplicateFilter.all;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (widget.files.every((file) => _drafts.containsKey(file.path))) {
      _paths = [for (final file in widget.files) file.path];
    } else {
      _schedule();
    }
  }

  @override
  void didUpdateWidget(IntakePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refresh != oldWidget.refresh ||
        !listEquals(_paths, widget.files.map((file) => file.path).toList())) {
      _schedule();
    }
  }

  void _schedule() {
    _cancel();
    _filter = _DuplicateFilter.all;
    final paths = _paths = [for (final file in widget.files) file.path];
    _drafts.removeWhere((key, _) => !paths.contains(key));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_paths, paths)) unawaited(_run());
    });
  }

  void _cancel() {
    _active?.complete();
    _active = null;
    _progress = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  Future<void> _run({
    String? retry,
    Future<IntakeDraft> Function(Future<void> stopped)? suggest,
  }) async {
    if (_active != null) return;
    final operation = _active = Completer<void>();
    final files = [...widget.files];
    setState(() {
      _problem = null;
      _progress = '正在准备单据';
    });
    widget.onChanged(const []);
    try {
      if (suggest != null) {
        setState(() => _progress = '正在补全字段');
        final proposal = await suggest(operation.future);
        if (operation.isCompleted) return;
        _drafts[proposal.path] = proposal;
      }
      final rows = <IntakeDraft>[];
      for (final (i, file) in files.indexed) {
        if (operation.isCompleted) return;
        if (!_drafts.containsKey(file.path) || retry == file.path) {
          setState(() => _progress = '本机识别 ${i + 1}/${files.length}');
          final draft = await _reader.read(file);
          if (operation.isCompleted) return;
          final old = _drafts[file.path];
          _drafts[file.path] =
              old != null &&
                  old.originalReadable == false &&
                  old.hash == draft.hash &&
                  draft.originalReadable == false
              ? old.copyWith(error: draft.error)
              : draft;
        }
        rows.add(_drafts[file.path]!);
      }
      setState(() => _progress = '正在核对批内和账本重复项');
      final checked = await _reader.check(
        rows,
        stopped: () => operation.isCompleted,
      );
      if (operation.isCompleted) return;
      for (final item in checked) {
        _drafts[item.path] = item;
      }
      widget.onChanged(List.unmodifiable(checked));
    } catch (error) {
      if (operation.isCompleted) return;
      _problem = error is DeepSeekException
          ? error.message
          : suggest != null
          ? '无法完成补全，原草稿已保留。'
          : '查重未完成，请重试。';
    } finally {
      if (!operation.isCompleted) {
        setState(() {
          _progress = null;
          _active = null;
        });
      }
    }
  }

  Future<void> _edit(IntakeDraft draft) async {
    final result = await Navigator.of(context, rootNavigator: true)
        .push<IntakeDraft>(
          MaterialPageRoute(builder: (_) => IntakeEditor(draft: draft)),
        );
    if (!mounted || result == null || !identical(_drafts[draft.path], draft)) {
      return;
    }
    _drafts[draft.path] = result;
    await _run();
  }

  Future<void> _openMatch(IntakeDuplicate match) async {
    final revision = LedgerCoordinator.revision;
    final kind = match.isInvoice ? 'invoices' : 'orders';
    await context.push('/$kind/${match.ledgerId}');
    if (mounted && revision != LedgerCoordinator.revision) await _run();
  }

  Future<void> _suggest(IntakeDraft draft) async {
    final LlmBackendConfig config;
    final ModelProviderConfig? provider;
    try {
      config = await _reader.config();
      provider =
          config.isConfigured &&
              config.backendType == LlmBackendType.openAiCompatible
          ? await _reader.cloudProvider(config)
          : null;
    } catch (_) {
      if (mounted) AppNotice.warning(context, '暂时无法读取模型配置');
      return;
    }
    if (!mounted || !identical(_drafts[draft.path], draft)) return;
    final local = config.backendType == LlmBackendType.localMnn;
    final allowImage = !local && !draft.isPdf && config.cloud.isMultimodal;
    if (!config.isConfigured || draft.evidence.isEmpty && !allowImage) {
      AppNotice.info(
        context,
        config.isConfigured ? '没有可提取的文字，请核对原件或手工填写。' : '请先在模型管理中选择识别方式。',
      );
      return;
    }
    final scope = await showGlassContentBottomSheet<IntakeModel>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                local ? '使用本机模型？' : '允许 ${provider!.label} 补全这份单据？',
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Text(AssistantAttachment(draft.path).name),
              const SizedBox(height: 8),
              Text(
                local
                    ? '仅使用这份单据的文字，内容留在本机。'
                    : '模型 ${provider!.model}\n${provider.endpoint}/chat/completions\n\n'
                          '仅限本次识别，可能产生费用。不会发送账本、对话或其他附件。',
              ),
              if (!local && draft.evidence.isNotEmpty)
                const Text('提取的文字可能含有姓名、地址、单号和金额。'),
              if (!local && allowImage)
                const Text('整张原图可能包含姓名、地址和电话，只有选择原图时才会发送。'),
              const SizedBox(height: 16),
              if (draft.evidence.isNotEmpty)
                HyperAction(
                  onPressed: () => Navigator.pop(
                    sheet,
                    local ? IntakeModel.local : IntakeModel.cloudText,
                  ),
                  child: Text(local ? '在本机提取' : '仅发送提取的文字'),
                ),
              if (allowImage)
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: () => Navigator.pop(sheet, IntakeModel.cloudImage),
                  child: const Text('仅发送这张原图'),
                ),
              HyperAction(
                tone: HyperTone.text,
                onPressed: () => Navigator.pop(sheet),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || scope == null || !identical(_drafts[draft.path], draft)) {
      return;
    }
    await _run(
      suggest: (stop) => _reader.suggest(
        draft,
        model: scope,
        consented: true,
        connectionId: config.connectionId,
        approvedProvider: provider,
        cancelSignal: stop,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.files.isEmpty) return const SizedBox.shrink();
    final busy = _progress != null;
    final showFilters = widget.duplicatesOnly && !busy && _problem == null;
    final active = showFilters ? _filter : _DuplicateFilter.all;
    final matched = _drafts.values.where((d) => d.hasDuplicate).length;
    bool unreadable(IntakeDraft d) =>
        d.hash.isEmpty || d.originalReadable == false;
    final problems = _drafts.values.where(unreadable).length;
    final visible = [
      for (final (index, file) in widget.files.indexed)
        if (_drafts[file.path] case final draft?)
          if (switch (active) {
            _DuplicateFilter.all => true,
            _DuplicateFilter.matched => draft.hasDuplicate,
            _DuplicateFilter.unreadable => unreadable(draft),
          })
            (index, file, draft),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showFilters)
          HyperSegments<_DuplicateFilter>(
            options: {
              _DuplicateFilter.all: '全部 ${widget.files.length}',
              _DuplicateFilter.matched: '重复线索 $matched',
              if (problems > 0 || active == _DuplicateFilter.unreadable)
                _DuplicateFilter.unreadable: '不可读 $problems',
            },
            selected: active,
            onChanged: (next) => setState(() => _filter = next),
          ),
        if (showFilters && visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 36),
            child: Text(
              active == _DuplicateFilter.matched ? '按现有信息未找到重复线索' : '所有原件均可读取',
              style: Theme.of(context).textTheme.bodyLarge,
              textAlign: TextAlign.center,
            ),
          ),
        if (busy)
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _progress!,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              HyperAction(
                tone: HyperTone.text,
                onPressed: () {
                  setState(() {
                    final model = _progress == '正在补全字段';
                    _cancel();
                    _problem = model ? '已停止。已发出的请求仍可能产生费用。' : '已停止本机核对';
                  });
                },
                child: const Text('停止'),
              ),
            ],
          ),
        if (_problem case final problem?)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                problem,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              HyperAction(
                tone: HyperTone.text,
                onPressed: () => _run(),
                child: const Text('继续本机核对'),
              ),
            ],
          ),
        for (final (index, file, draft) in visible)
          _PreviewCard(
            key: ValueKey(file.path),
            index: index,
            draft: draft,
            deferred: widget.onlyInvoices && !draft.isInvoice,
            busy: busy,
            onMatch: _openMatch,
            onManual: () => widget.onManual(file),
            onEdit: () => _edit(draft),
            onRetry: () => _run(retry: file.path),
            onSuggest: () => _suggest(draft),
          ),
      ],
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    super.key,
    required this.index,
    required this.draft,
    required this.busy,
    required this.deferred,
    required this.onManual,
    required this.onEdit,
    required this.onMatch,
    required this.onRetry,
    required this.onSuggest,
  });
  final int index;
  final IntakeDraft draft;
  final bool busy, deferred;
  final VoidCallback onManual;
  final VoidCallback onEdit;
  final ValueChanged<IntakeDuplicate> onMatch;
  final VoidCallback onRetry;
  final VoidCallback onSuggest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amount = draft.amountCents;
    final title = draft.name.isNotEmpty
        ? draft.name
        : AssistantAttachment(draft.path).name;
    final colors = theme.colorScheme;
    final secondary = theme.textTheme.bodyMedium?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final type = draft.isInvoice ? '发票' : '订单';
    final meta = [
      '${index + 1}',
      type,
      draft.source,
      if (deferred) '本次不保存',
    ].join(' · ');
    final info = [
      if (draft.missing.isNotEmpty && draft.canCorrect)
        '待补充${draft.missing.join('、')}',
      ...draft.warnings,
    ];
    return AppCard(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HyperTooltip(
            message: '原件与手工录入',
            child: HyperPreference(
              leading: DocumentGlyph(
                color: draft.isPdf
                    ? const Color(0xFFFF6240)
                    : const Color(0xFF2380EF),
                format: draft.isPdf ? 'PDF' : 'IMG',
              ),
              title: Text(title, style: theme.textTheme.titleMedium),
              detail: Text(meta),
              trailing: const HyperIcon(Icons.chevron_right_rounded, size: 18),
              onTap: busy ? null : onManual,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (amount != null ||
                    draft.date != null ||
                    draft.mealType != null)
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (amount != null)
                        Text(
                          DateFormatter.formatAmount(amount / 100),
                          style: theme.textTheme.titleLarge,
                        ),
                      if (draft.date != null)
                        Text(DateFormatter.formatStorage(draft.date!)),
                      if (draft.mealType != null)
                        Text(
                          DateFormatter.mealTimeToDisplayName(draft.mealType),
                        ),
                    ],
                  ),
                if (draft.number.isNotEmpty)
                  Text('单号 ${draft.number}', style: secondary),
                if (draft.error case final problem?)
                  Text(
                    problem,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.error,
                    ),
                  ),
                if (info.isNotEmpty) Text(info.join(' · '), style: secondary),
                for (final duplicate in draft.duplicates)
                  _Match(
                    match: duplicate,
                    onTap: busy ? null : () => onMatch(duplicate),
                  ),
                if (draft.canCorrect || draft.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 9),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (draft.canCorrect)
                          HyperAction(
                            tone: HyperTone.secondary,
                            onPressed: busy ? null : onEdit,
                            child: const Text('核对字段'),
                          ),
                        if (draft.canCorrect)
                          HyperAction(
                            tone: HyperTone.text,
                            onPressed: busy ? null : onSuggest,
                            child: const Text('模型补全'),
                          ),
                        if (draft.error != null)
                          HyperAction(
                            tone: HyperTone.text,
                            onPressed: busy ? null : onRetry,
                            child: const Text('重试识别'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Match extends StatelessWidget {
  const _Match({required this.match, required this.onTap});
  final IntakeDuplicate match;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final id = match.ledgerId;
    final index = match.batchIndex;
    final target = index != null
        ? '本批第 ${index + 1} 份'
        : '已有${match.isInvoice ? '发票' : '订单'} #$id';
    return HyperPreference(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(
        '${match.reason} · $target',
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
      trailing: id == null
          ? null
          : const HyperIcon(Icons.chevron_right_rounded),
      onTap: id == null ? null : onTap,
    );
  }
}
