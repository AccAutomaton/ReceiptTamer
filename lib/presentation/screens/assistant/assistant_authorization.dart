import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_session.dart';
import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/data/services/deepseek_adapter.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_choices.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_preference.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_bottom_sheet.dart';

enum TextScope { current, recent, ledger }

/// The scope applies only to this request. Selecting a wider scope never
/// sends the draft, and the preview uses the exact same turns as the request.
class AssistantAuthorization extends StatefulWidget {
  const AssistantAuthorization({
    super.key,
    required this.provider,
    required this.text,
    required this.recent,
  });
  final ModelProviderConfig provider;
  final String text;
  final List<AssistantTurn> recent;

  @override
  State<AssistantAuthorization> createState() => _AssistantAuthorizationState();
}

class _AssistantAuthorizationState extends State<AssistantAuthorization> {
  TextScope _scope = TextScope.current;
  final _disclosure = GlobalKey();

  void _select(TextScope scope) {
    setState(() => _scope = scope);
    // 大字或长消息会让新增的披露内容落在固定操作区后面。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final details = _disclosure.currentContext;
      if (details == null) return;
      Scrollable.ensureVisible(
        details,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        duration: MediaQuery.disableAnimationsOf(details)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _preview() => showGlassContentBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) {
      final type = Theme.of(sheet).textTheme;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: Text('发送文字', style: type.titleLarge)),
              HyperIconAction(
                tooltip: '关闭预览',
                onPressed: () => Navigator.pop(sheet),
                icon: const HyperIcon(Icons.close_rounded),
              ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_scope == TextScope.recent)
                    for (final turn in widget.recent)
                      AppCard(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SelectableText(
                              turn.question,
                              style: type.titleSmall,
                            ),
                            const SizedBox(height: 8),
                            SelectableText(turn.answer, style: type.bodyLarge),
                          ],
                        ),
                      ),
                  const SizedBox(height: 8),
                  Text('本条消息', style: type.titleMedium),
                  const SizedBox(height: 8),
                  SelectableText(widget.text, style: type.bodyLarge),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final theme = Theme.of(context);
    final type = theme.textTheme;
    final count = widget.recent.length;
    final (action, disclosure) = switch (_scope) {
      TextScope.current => ('仅发送本条', '不含历史对话和附件。请求可能计费。'),
      TextScope.recent => (
        '带 $count 轮发送',
        '附带最近 $count 轮普通对话，不含查账结果和附件。请求可能计费。',
      ),
      TextScope.ledger => (
        '查账并发送',
        '仅本轮只读，最多请求 4 次，可能计费。另发日期、金额、数量和匿名引用，不含附件。',
      ),
    };
    Widget group(List<Widget> children) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );

    final recipient = group([
      Text('发给 ${provider.label}？', style: type.titleLarge),
      const SizedBox(height: 8),
      Text(
        '模型 ${provider.model}\n${provider.endpoint}/chat/completions',
        style: type.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ]);
    final scopes = HyperSegments<TextScope>(
      options: {
        TextScope.current: '本条',
        if (count > 0) TextScope.recent: '对话',
        TextScope.ledger: '查账',
      },
      selected: _scope,
      onChanged: _select,
    );
    final preview = AppCard(
      margin: EdgeInsets.zero,
      padding: EdgeInsets.zero,
      backgroundColor: AppEntityTokens.subtleFillFor(context),
      child: HyperPreference(
        key: const ValueKey('assistant_text_preview'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        title: Text(
          widget.text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: type.bodyLarge,
        ),
        trailing: const HyperIcon(Icons.chevron_right_rounded),
        onTap: _preview,
      ),
    );
    final details = Semantics(
      key: _disclosure,
      liveRegion: true,
      child: Text(disclosure, style: type.bodyMedium),
    );
    final actions = Padding(
      padding: const EdgeInsets.only(top: 16),
      child: HyperDialogActions(
        child: Row(
          children: [
            Expanded(
              child: HyperAction(
                tone: HyperTone.secondary,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: HyperAction(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                onPressed: () => Navigator.pop(context, _scope),
                child: Text(action),
              ),
            ),
          ],
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        const gap = SizedBox(height: 12);
        if (box.maxWidth >= 530 && box.maxHeight < 340) {
          Widget pane(List<Widget> children) => Expanded(
            child: SingleChildScrollView(
              primary: false,
              child: group(children),
            ),
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              pane([recipient, gap, preview]),
              const SizedBox(width: 20),
              pane([scopes, gap, details, actions]),
            ],
          );
        }
        final content = group([
          recipient,
          const SizedBox(height: 16),
          scopes,
          gap,
          preview,
          gap,
          details,
        ]);
        if (box.maxHeight <
            MediaQuery.textScalerOf(context).scale(16) * 6 + 70) {
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [content, actions],
            ),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: SingleChildScrollView(child: content)),
            actions,
          ],
        );
      },
    );
  }
}
