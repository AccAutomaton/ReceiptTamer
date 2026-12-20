import 'package:flutter_miuix/miuix.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/application/assistant/ledger_reader.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';

import '../../utils/copy_text.dart';
import '../../widgets/common/glass_bottom_sheet.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import 'assistant_aura.dart';
import 'assistant_markdown.dart';
import 'ledger_result_card.dart';

class AssistantWelcome extends StatelessWidget {
  const AssistantWelcome({
    super.key,
    required this.bottomClearance,
    required this.onPick,
    required this.onPrompt,
    required this.onShowTasks,
    this.tasks,
    this.controller,
  });

  final double bottomClearance;
  final VoidCallback onPick;
  final ValueChanged<String> onPrompt;
  final Widget? tasks;
  final VoidCallback onShowTasks;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = AppPalette.isDark(context);
    final labelSize = MediaQuery.textScalerOf(context).scale(14);

    return LayoutBuilder(
      builder: (context, constraints) {
        final space = (constraints.maxHeight - bottomClearance).clamp(
          0.0,
          double.infinity,
        );
        final tight = space < 420 || tasks != null;
        final avatar = tasks != null
            ? (space * .16).clamp(60.0, 112.0)
            : (space * .31).clamp(100.0, 196.0);
        final vertical = constraints.maxWidth < (labelSize * 7 + 56) * 2 + 10;

        final landscape = constraints.maxWidth >= 500 && space < 300;
        final compactTasks =
            tasks != null && (space < 540 || vertical || labelSize > 17);
        final jump = HyperAction(
          tone: HyperTone.secondary,
          onPressed: onShowTasks,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          minimumSize: const Size(48, 46),
          radius: 26,
          icon: const HyperIcon(Icons.keyboard_arrow_down_rounded, size: 18),
          child: const Text('查看任务'),
        );
        Widget fit(Widget child) =>
            landscape ? FittedBox(fit: BoxFit.scaleDown, child: child) : child;
        Widget suggestion(
          String label,
          IconData icon,
          Color color,
          String prompt,
        ) => HyperAction(
          onPressed: () => onPrompt(prompt),
          tone: HyperTone.secondary,
          backgroundColor: dark
              ? const Color(0xDB24242D)
              : Colors.white.withValues(alpha: .88),
          foregroundColor: colors.onSurface,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          minimumSize: const Size(48, 52),
          radius: 26,
          textStyle: theme.textTheme.bodyMedium,
          icon: HyperIcon(icon, color: color, size: 21),
          child: fit(Text(label)),
        );
        final write = suggestion(
          '写一段催票消息',
          Icons.edit_note_rounded,
          dark ? const Color(0xFFC5ADFF) : const Color(0xFF8251EB),
          '帮我给外卖商家写一段简短、礼貌的催票消息。',
        );
        final query = suggestion(
          '本月未关联订单',
          Icons.search_rounded,
          dark ? const Color(0xFF46DDC6) : const Color(0xFF008E7A),
          '本月未关联的有哪些',
        );

        final greeting = Text(
          '今天想做什么？',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w500,
            fontSize: landscape ? 20 : 27,
            letterSpacing: .1,
          ),
          textAlign: TextAlign.center,
        );
        final add = HyperAction(
          onPressed: onPick,
          radius: 32,
          minimumSize: Size(48, landscape ? 52 : 61),
          icon: const HyperIcon(Icons.note_add_outlined, size: 25),
          textStyle: theme.textTheme.titleMedium?.copyWith(
            fontSize: landscape ? 16 : 18,
          ),
          child: fit(const Text('添加订单或发票')),
        );
        final privacyStyle = theme.textTheme.bodySmall?.copyWith(
          color: colors.onSurfaceVariant,
        );
        final splitPrivacy =
            !landscape &&
            constraints.maxWidth - 22 <
                MediaQuery.textScalerOf(
                      context,
                    ).scale(privacyStyle?.fontSize ?? 12) *
                    13;
        final privacy = Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            HyperIcon(
              Icons.lock_outline_rounded,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: fit(
                Text(
                  splitPrivacy ? '单据留本机\n文字确认后发送' : '单据留本机，文字确认后发送',
                  textAlign: TextAlign.center,
                  style: privacyStyle,
                ),
              ),
            ),
          ],
        );
        final content = SingleChildScrollView(
          controller: controller,
          clipBehavior: tasks == null ? Clip.hardEdge : Clip.none,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: tasks == null
              ? EdgeInsets.only(bottom: bottomClearance)
              : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: space),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (landscape) ...[
                  Row(
                    children: [
                      AssistantAura(height: (space - 64).clamp(25.0, 50.0)),
                      Expanded(
                        child: compactTasks
                            ? ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: (space - 64).clamp(26, 48),
                                ),
                                child: fit(jump),
                              )
                            : fit(greeting),
                      ),
                      const SizedBox(width: 12),
                      Expanded(flex: 2, child: privacy),
                    ],
                  ),
                  SizedBox(height: space < 110 ? 4 : 8),
                  Row(
                    children: [
                      Expanded(flex: 11, child: add),
                      const SizedBox(width: 8),
                      Expanded(flex: 10, child: write),
                      const SizedBox(width: 8),
                      Expanded(flex: 10, child: query),
                    ],
                  ),
                ] else ...[
                  SizedBox(height: tight ? 4 : 12),
                  if (compactTasks)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const AssistantAura(height: 52),
                        const SizedBox(width: 14),
                        Flexible(child: jump),
                      ],
                    )
                  else ...[
                    AssistantAura(height: avatar),
                    const SizedBox(height: 12),
                    greeting,
                  ],
                  SizedBox(
                    height: compactTasks
                        ? 12
                        : tight
                        ? 20
                        : 36,
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        add,
                        const SizedBox(height: 12),
                        if (vertical) ...[
                          write,
                          const SizedBox(height: 10),
                          query,
                        ] else
                          Row(
                            children: [
                              Expanded(child: write),
                              const SizedBox(width: 10),
                              Expanded(child: query),
                            ],
                          ),
                      ],
                    ),
                  ),
                  SizedBox(height: tight ? 14 : 26),

                  privacy,
                  const SizedBox(height: 14),
                ],
                ?tasks,
              ],
            ),
          ),
        );
        if (tasks == null) return content;
        // Focused actions must scroll above the floating input. Keep the
        // content painting through the glass until the outer edge.
        return ClipRect(
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomClearance),
            child: content,
          ),
        );
      },
    );
  }
}

class AssistantExchange extends StatelessWidget {
  const AssistantExchange({
    super.key,
    required this.turn,
    this.ordinal,
    required this.onBefore,
    required this.onAfter,
    required this.onReceipt,
    required this.onFollow,
    required this.onOpen,
    this.answerKey,
    this.wide = false,
  });

  final AssistantTurn turn;
  final int? ordinal;
  final Key? answerKey;
  final bool wide;
  final VoidCallback onBefore;
  final VoidCallback? onAfter;
  final VoidCallback onReceipt;
  final ValueChanged<LedgerStep> onFollow;
  final ValueChanged<LedgerLink> onOpen;

  bool get _model => !turn.local && turn.batch == null && turn.listing == null;
  Future<void> _original(BuildContext context, {LedgerAnswer? report}) async {
    final source = report?.text ?? turn.answer;
    final title = switch (turn.batch) {
      _ when report != null => '查询原文',
      null when _model => '回复原文',
      null => '查询原文',
      _ => '原始回执',
    };
    FocusManager.instance.primaryFocus?.unfocus();
    final rewind = await showGlassContentBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(sheet).textTheme.titleLarge,
                    ),
                  ),
                  HyperIconAction(
                    tooltip: '复制全部',
                    icon: const HyperIcon(Icons.copy_rounded),
                    onPressed: () => copyText(sheet, source, title),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SelectableText(
                source,
                style: Theme.of(sheet).textTheme.bodyLarge,
              ),
              const SizedBox(height: 16),
              if (onAfter != null)
                HyperAction(
                  tone: HyperTone.secondary,
                  onPressed: () => Navigator.pop(sheet, true),
                  child: const Text('保留到这里'),
                ),
              HyperAction(
                tone: HyperTone.text,
                onPressed: () => Navigator.pop(sheet),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      ),
    );
    if (rewind == true && context.mounted) onAfter?.call();
  }

  // Keep Android's native text selection, including copy and select-all.
  EditableTextContextMenuBuilder? _menu(String label, VoidCallback? action) =>
      action == null
      ? null
      : (_, state) => AdaptiveTextSelectionToolbar.buttonItems(
          anchors: state.contextMenuAnchors,
          buttonItems: [
            ContextMenuButtonItem(
              label: label,
              onPressed: () {
                state.hideToolbar();
                state.widget.focusNode.unfocus();
                action();
              },
            ),
            ...state.contextMenuButtonItems,
          ],
        );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rich = _model && AssistantMarkdown.applies(turn.answer);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Padding(
              padding: const EdgeInsets.only(left: 36),
              child: MiuixCard(
                cornerRadius: 23,
                insideMargin: const EdgeInsets.symmetric(
                  horizontal: 17,
                  vertical: 13,
                ),
                colors: MiuixCardColors(
                  color: AppPalette.actionContainerFor(context),
                  contentColor: theme.colorScheme.onSurface,
                ),
                child: SelectableText(
                  turn.question,
                  contextMenuBuilder: _menu('回到发送前', onBefore),
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            key: wide && turn.listing != null ? null : answerKey,
            children: [
              const AssistantSymbol(size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  turn.batch != null
                      ? ordinal == null
                            ? '本机保存'
                            : '本机保存 · 第 $ordinal 轮'
                      : turn.local
                      ? '本机查询'
                      : turn.usesLedger
                      ? '${turn.modelLabel ?? '模型回复'} · 只读查询'
                      : turn.modelLabel ?? '模型回复',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (rich)
                HyperIconAction(
                  tooltip: '查看回复原文',
                  icon: const HyperIcon(Icons.article_rounded, size: 18),
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                  onPressed: () => _original(context),
                ),
              if (_model)
                HyperIconAction(
                  tooltip: rich ? '复制回复原文' : '复制回复',
                  icon: const HyperIcon(Icons.copy_outlined, size: 18),
                  foregroundColor: theme.colorScheme.onSurfaceVariant,
                  onPressed: () =>
                      copyText(context, turn.answer, rich ? '回复原文' : '回复'),
                ),
            ],
          ),
          if (!_model) const SizedBox(height: 8),
          if (turn.listing case final listing?)
            LedgerResultCard(
              key: wide ? answerKey : null,
              wide: wide,
              listing: listing,
              onOpen: onOpen,
              onFollow: onFollow,
              onOriginal: () => _original(context),
            )
          else if (rich)
            AssistantMarkdown(turn.answer, onAfter: onAfter)
          else
            SelectableText(
              turn.visibleAnswer,
              style: theme.textTheme.bodyLarge,
              contextMenuBuilder:
                  _menu('保留到这里', onAfter) ??
                  (context, state) => AdaptiveTextSelectionToolbar.editableText(
                    editableTextState: state,
                  ),
            ),
          if (turn.batch != null)
            Wrap(
              children: [
                HyperAction(
                  tone: HyperTone.text,
                  onPressed: onReceipt,
                  icon: const HyperIcon(Icons.history_rounded, size: 18),
                  child: Text(switch (turn.status) {
                    '已撤销' => '查看本批与重做',
                    '部分已撤销' => '查看本批',
                    _ => '查看本批与撤销',
                  }),
                ),
                if (turn.visibleAnswer != turn.answer)
                  HyperAction(
                    tone: HyperTone.text,
                    onPressed: () => _original(context),
                    child: const Text('原始回执'),
                  ),
              ],
            ),
          for (final (index, report) in turn.reports.indexed) ...[
            const SizedBox(height: 12),
            if (report.listing case final listing?)
              LedgerResultCard(
                wide: wide,
                listing: listing,
                onOpen: onOpen,
                onFollow: onFollow,
                onOriginal: () => _original(context, report: report),
              )
            else
              HyperAction(
                tone: HyperTone.text,
                onPressed: () => _original(context, report: report),
                icon: const HyperIcon(Icons.article_rounded, size: 18),
                child: Text(
                  turn.reports.length == 1 ? '查询原文' : '查询原文 · ${index + 1}',
                ),
              ),
          ],
          if (turn.listing == null && turn.reports.isEmpty)
            for (final link in turn.links)
              HyperAction(
                tone: HyperTone.text,
                icon: const HyperIcon(Icons.open_in_new_rounded, size: 18),
                child: Text(link.label),
                onPressed: () => onOpen(link),
              ),
        ],
      ),
    );
  }
}
