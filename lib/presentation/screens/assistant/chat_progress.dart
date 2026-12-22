import 'package:dart_agent_core/dart_agent_core.dart' show PlanStep, StepStatus;
import 'package:material_ui/material_ui.dart';

import '../../../application/assistant/harness_tools.dart';
import '../../../core/theme/app_design_tokens.dart';
import '../../hyper/hyper_icon.dart';
import '../../hyper/hyper_press.dart';

/// One transient progress row. Plans describe intent, never committed writes.
class ChatProgress extends StatefulWidget {
  const ChatProgress({super.key, required this.stage, required this.steps});
  final String stage;
  final List<PlanStep> steps;

  @override
  State<ChatProgress> createState() => _ChatProgressState();
}

class _ChatProgressState extends State<ChatProgress> {
  bool _open = false;

  String _label(PlanStep step) {
    final text = step.description.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.contains(RegExp(r'[{}<>]|(?:https?|file)://'))) return '核对单据';
    return text.replaceAllMapped(
      RegExp(r'\b[a-z]+(?:_[a-z]+)+\b'),
      (match) =>
          HarnessTools.titles[match[0]] ??
          NativeActions.titles[match[0]] ??
          '处理单据',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final steps = widget.steps;
    final live = steps.where((s) => s.status != StepStatus.cancelled);
    final total = live.length;
    final done = live.where((s) => s.status == StepStatus.completed).length;
    final current = live
        .where((s) => s.status == StepStatus.inProgress)
        .firstOrNull;
    final label = current != null && widget.stage == '思考中'
        ? _label(current)
        : widget.stage;
    final expandable = steps.length > 1 && total > 0;
    final duration = AppMotion.adaptive(context, AppMotion.emphasized);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: expandable ? _open : null,
            child: HyperPress(
              onTap: expandable ? () => setState(() => _open = !_open) : null,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Flexible(
                      child: Text(
                        label,
                        style: small,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (expandable) ...[
                      const SizedBox(width: 8),
                      Text('$done/$total', style: small),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: AnimatedRotation(
                          turns: _open ? -.25 : 0,
                          duration: duration,
                          child: HyperIcon(
                            Icons.chevron_left,
                            size: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            alignment: Alignment.topCenter,
            duration: duration,
            curve: Curves.easeInOut,
            child: !expandable || !_open
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(left: 22, bottom: 6),
                    child: Column(
                      spacing: 8,
                      children: [
                        for (final step in steps)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: HyperIcon(
                                  switch (step.status) {
                                    StepStatus.completed => Icons.check_rounded,
                                    StepStatus.cancelled =>
                                      Icons.remove_rounded,
                                    StepStatus.inProgress =>
                                      Icons.radio_button_checked,
                                    StepStatus.pending =>
                                      Icons.radio_button_unchecked,
                                  },
                                  size: 14,
                                  color: step.status == StepStatus.inProgress
                                      ? colors.primary
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _label(step),
                                  style: small?.copyWith(
                                    color: step.status == StepStatus.inProgress
                                        ? colors.onSurface
                                        : null,
                                    decoration:
                                        step.status == StepStatus.cancelled
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
