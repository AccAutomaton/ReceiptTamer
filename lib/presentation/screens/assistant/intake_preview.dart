import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/application/assistant/intake.dart';
import 'package:receipt_tamer/application/assistant/intake_reader.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/utils/date_formatter.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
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
    this.reader,
  });

  final List<AssistantAttachment> files;
  final List<IntakeDraft> initialDrafts;
  final ValueChanged<List<IntakeDraft>> onChanged;
  final ValueChanged<AssistantAttachment> onManual;
  final IntakeReader? reader;

  @override
  State<IntakePreview> createState() => _IntakePreviewState();
}

class _IntakePreviewState extends State<IntakePreview>
    with AutomaticKeepAliveClientMixin {
  late final _reader = widget.reader ?? IntakeReader();
  late final _drafts = {for (final d in widget.initialDrafts) d.path: d};
  List<String> _paths = const [];
  Completer<void>? _active;
  String? _progress;
  String? _problem;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(IntakePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(_paths, widget.files.map((file) => file.path).toList())) {
      _schedule();
    }
  }

  void _schedule() {
    _cancel();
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
    final result = await showGlassContentBottomSheet<IntakeDraft>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      avoidKeyboard: true,
      builder: (_) => IntakeEditor(draft: draft),
    );
    if (!mounted || result == null || !identical(_drafts[draft.path], draft)) {
      return;
    }
    _drafts[draft.path] = result;
    await _run();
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _progress ?? '核对单据 · ${widget.files.length} 份',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            if (busy)
              HyperAction(
                tone: HyperTone.text,
                onPressed: () {
                  setState(() {
                    _cancel();
                    _problem = '已停止。已发出的请求仍可能产生费用。';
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
        for (final (index, file) in widget.files.indexed)
          if (_drafts[file.path] case final draft?)
            _PreviewCard(
              key: ValueKey(file.path),
              index: index,
              draft: draft,
              busy: busy,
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
    required this.onManual,
    required this.onEdit,
    required this.onRetry,
    required this.onSuggest,
  });
  final int index;
  final IntakeDraft draft;
  final bool busy;
  final VoidCallback onManual;
  final VoidCallback onEdit;
  final VoidCallback onRetry;
  final VoidCallback onSuggest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amount = draft.amountCents;
    final title = draft.name.isNotEmpty
        ? draft.name
        : AssistantAttachment(draft.path).name;
    final warnings = [
      if (draft.error != null) draft.error!,
      if (draft.missing.isNotEmpty && draft.canCorrect)
        '待补充${draft.missing.join('、')}',
      ...draft.warnings,
    ];
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
        color: AppEntityTokens.fillFor(context),
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${index + 1} · ${draft.isInvoice ? '发票' : '订单'} · ${draft.source}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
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
                Text(DateFormatter.mealTimeToDisplayName(draft.mealType)),
            ],
          ),
          if (draft.number.isNotEmpty) Text('单号 ${draft.number}'),
          for (final warning in warnings)
            Text(
              warning,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          for (final duplicate in draft.duplicates) _Match(match: duplicate),
          Wrap(
            spacing: 4,
            children: [
              if (draft.canCorrect)
                HyperAction(
                  tone: HyperTone.text,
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
              HyperAction(
                tone: HyperTone.text,
                onPressed: onManual,
                child: const Text('原件与手工录入'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Match extends StatelessWidget {
  const _Match({required this.match});
  final IntakeDuplicate match;

  @override
  Widget build(BuildContext context) {
    final id = match.ledgerId;
    final index = match.batchIndex;
    final text =
        '${match.reason} · ${index != null
            ? '本批第 ${index + 1} 份'
            : match.isInvoice
            ? '已有发票'
            : '已有订单'}';
    if (id == null) {
      return Text(
        text,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: HyperAction(
        tone: HyperTone.text,
        onPressed: () =>
            context.push('/${match.isInvoice ? 'invoices' : 'orders'}/$id'),
        child: Text('$text #$id'),
      ),
    );
  }
}
