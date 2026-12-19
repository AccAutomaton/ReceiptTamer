import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_press.dart';

import '../../widgets/common/app_notice.dart';
import '../../widgets/common/feature_icon.dart';
import '../../widgets/common/glass_navigation_bar.dart';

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
    final actions = [
      (
        color: FeatureIcon.blue,
        icon: Icons.note_add_outlined,
        title: '添加订单或发票',
        onTap: onPick,
      ),
      (
        color: FeatureIcon.orange,
        icon: Icons.edit_note_rounded,
        title: '写一段催票消息',
        onTap: () => onPrompt('帮我给外卖商家写一段简短、礼貌的催票消息。'),
      ),
      (
        color: FeatureIcon.jade,
        icon: Icons.manage_search_rounded,
        title: '本月未关联订单',
        onTap: () => onPrompt('本月未关联的有哪些'),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.only(bottom: bottomClearance),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - bottomClearance).clamp(
              0,
              double.infinity,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(height: 16),
              ExcludeSemantics(
                child: SizedBox(
                  width: 170,
                  height: 110,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        radius: 0.52,
                        colors: [
                          colors.primary.withValues(alpha: 0.14),
                          const Color(0xFF8192FF).withValues(alpha: 0.07),
                          colors.primary.withValues(alpha: 0),
                        ],
                      ),
                    ),
                    child: const Center(child: AssistantSymbol(size: 64)),
                  ),
                ),
              ),
              Text(
                '今天想做什么？',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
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
                          indent: 64,
                          endIndent: 16,
                          color: AppEntityTokens.borderFor(context),
                        ),
                      HyperPress(
                        onTap: action.onTap,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              FeatureIcon(action.icon, color: action.color),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Text(
                                  action.title,
                                  style: theme.textTheme.bodyLarge,
                                ),
                              ),
                              const SizedBox(width: 8),
                              HyperIcon(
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
              const SizedBox(height: 22),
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
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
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
                    bottomRight: Radius.circular(10),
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
