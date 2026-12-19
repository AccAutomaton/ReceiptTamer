import 'package:flutter_miuix/miuix.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';

import '../../widgets/common/app_notice.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import 'assistant_aura.dart';

class AssistantWelcome extends StatelessWidget {
  const AssistantWelcome({
    super.key,
    required this.bottomClearance,
    required this.onPick,
    required this.onPrompt,
  });

  final double bottomClearance;
  final VoidCallback onPick;
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = AppPalette.isDark(context);
    final labelSize = MediaQuery.textScalerOf(context).scale(14);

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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      minimumSize: const Size(48, 52),
      radius: 26,
      textStyle: theme.textTheme.bodyMedium,
      icon: HyperIcon(icon, color: color, size: 21),
      child: Text(label),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final space = (constraints.maxHeight - bottomClearance).clamp(
          0.0,
          double.infinity,
        );
        final tight = space < 420;
        final avatar = (space * .31).clamp(100.0, 196.0);
        final vertical = constraints.maxWidth < (labelSize * 7 + 56) * 2 + 10;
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
        return SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.only(bottom: bottomClearance),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: space),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(height: tight ? 4 : 12),
                AssistantAura(height: avatar),
                const SizedBox(height: 12),
                Text(
                  '今天想做什么？',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    fontSize: 27,
                    letterSpacing: .1,
                  ),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: tight ? 20 : 36),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(32),
                          boxShadow: [
                            BoxShadow(
                              color: colors.primary.withValues(
                                alpha: dark ? .08 : .16,
                              ),
                              blurRadius: 20,
                              offset: const Offset(0, 7),
                              spreadRadius: -4,
                            ),
                          ],
                        ),
                        child: HyperAction(
                          onPressed: onPick,
                          radius: 32,
                          minimumSize: const Size(48, 61),
                          icon: const HyperIcon(
                            Icons.note_add_outlined,
                            size: 25,
                          ),
                          textStyle: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 18,
                          ),
                          child: const Text('添加订单或发票'),
                        ),
                      ),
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
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    HyperIcon(
                      Icons.lock_outline_rounded,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '单据留本机，文字确认后发送',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
            ),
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
    required this.onBefore,
    required this.onAfter,
    required this.onReceipt,
  });

  final AssistantTurn turn;
  final VoidCallback onBefore;
  final VoidCallback? onAfter;
  final VoidCallback onReceipt;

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
            children: [
              const AssistantSymbol(size: 20),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  turn.batch != null
                      ? '本机保存 · 第 ${turn.sequence} 轮'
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
            ],
          ),
          const SizedBox(height: 8),
          // Render model output inertly. Remote images, links and HTML must
          // never trigger another request or navigate on the user's behalf.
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
            HyperAction(
              tone: HyperTone.text,
              onPressed: onReceipt,
              icon: const HyperIcon(Icons.history_rounded, size: 18),
              child: Text(
                turn.status == null ? '查看本批与撤销' : '${turn.status} · 查看本批',
              ),
            ),
          for (final link in turn.links)
            HyperAction(
              tone: HyperTone.text,
              icon: const HyperIcon(Icons.open_in_new_rounded, size: 18),
              child: Text(link.label),
              onPressed: () async {
                String? path;
                try {
                  path = await link.route();
                } catch (_) {
                  path = null;
                }
                if (!context.mounted) return;
                if (path == null) {
                  AppNotice.warning(context, '这条记录已发生变化，请重新查询。');
                  return;
                }
                await context.push(path);
              },
            ),
        ],
      ),
    );
  }
}
