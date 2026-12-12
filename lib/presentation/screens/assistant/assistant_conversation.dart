import 'package:go_router/go_router.dart';
import '../../widgets/common/app_notice.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';

class AssistantWelcome extends StatelessWidget {
  const AssistantWelcome({
    super.key,
    required this.onPick,
    required this.onPrompt,
  });

  final VoidCallback onPick;
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final actions = [
      (icon: Icons.note_add_outlined, title: '添加订单或发票', onTap: onPick),
      (
        icon: Icons.edit_note_rounded,
        title: '写一段催票消息',
        onTap: () => onPrompt('帮我给外卖商家写一段简短、礼貌的催票消息。'),
      ),
      (
        icon: Icons.manage_search_rounded,
        title: '本月未关联订单',
        onTap: () => onPrompt('本月未关联的有哪些'),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(height: 16),
              ExcludeSemantics(
                child: SizedBox.square(
                  dimension: 100,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            colors: [
                              colors.primary.withValues(alpha: 0.18),
                              colors.primary.withValues(alpha: 0),
                            ],
                          ),
                        ),
                        child: const SizedBox.expand(),
                      ),
                      Transform.rotate(
                        angle: -0.13,
                        child: Icon(
                          Icons.receipt_long_rounded,
                          size: 60,
                          color: colors.primary,
                        ),
                      ),
                      Positioned(
                        right: 9,
                        top: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: theme.scaffoldBackgroundColor,
                            shape: BoxShape.circle,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.auto_awesome_rounded,
                              color: colors.primary,
                              size: 25,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Text(
                '今天想做什么？',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                '单据留在本机，文字确认后发送。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 28),
              Material(
                color: AppEntityTokens.fillFor(context),
                borderRadius: BorderRadius.circular(AppRadii.card),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final action in actions) ...[
                      if (action != actions.first)
                        Divider(
                          height: 1,
                          indent: 60,
                          color: AppEntityTokens.borderFor(context),
                        ),
                      InkWell(
                        onTap: action.onTap,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 18,
                          ),
                          child: Row(
                            children: [
                              Icon(action.icon, color: colors.primary),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Text(
                                  action.title,
                                  style: theme.textTheme.bodyLarge,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                action == actions.first
                                    ? Icons.chevron_right_rounded
                                    : Icons.north_west_rounded,
                                color: colors.onSurfaceVariant,
                                size: 19,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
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
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppPalette.actionContainerFor(context),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(22),
                    topRight: Radius.circular(22),
                    bottomLeft: Radius.circular(22),
                    bottomRight: Radius.circular(6),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: SelectableText(
                    turn.question,
                    contextMenuBuilder: _menu('回到发送前', onBefore),
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Icon(
                Icons.auto_awesome_rounded,
                size: 17,
                color: theme.colorScheme.primary,
              ),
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
                    color: theme.colorScheme.primary,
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
            TextButton.icon(
              onPressed: onReceipt,
              icon: const Icon(Icons.history_rounded, size: 18),
              label: Text(
                turn.status == null ? '查看本批与撤销' : '${turn.status} · 查看本批',
              ),
            ),
          for (final link in turn.links)
            TextButton.icon(
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(link.label),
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
