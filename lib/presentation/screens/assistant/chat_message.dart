import 'dart:convert';
import 'package:material_ui/material_ui.dart';

import '../../../application/assistant/harness_tools.dart';
import '../../../application/assistant/journal.dart';
import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_icon.dart';
import '../../utils/copy_text.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/glass_navigation_bar.dart';
import '../../widgets/common/merchant_name.dart';
import 'assistant_attachments.dart';
import 'assistant_markdown.dart';
import 'chat_query.dart';
import 'chat_tool_cards.dart';

class ChatDivider extends StatelessWidget {
  const ChatDivider(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Expanded(child: Divider()),
          Flexible(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          const Expanded(child: Divider()),
        ],
      ),
    );
  }
}

class ChatMessage extends StatelessWidget {
  const ChatMessage({
    super.key,
    required this.entry,
    this.bottomClearance = 0,
    this.onRollback,
    this.invoiceSeller,
    this.onAllResults,
    required this.onFile,
    this.onRetry,
  });
  final ChatEntry entry;
  final Future<String?> Function(int)? invoiceSeller;
  final double bottomClearance;
  final VoidCallback? onRollback, onRetry;
  final ValueChanged<ChatData> onFile;
  final Future<ChatData> Function(ChatEntry)? onAllResults;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final time = TimeOfDay.fromDateTime(entry.time).format(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    if (entry.boundary) return ChatDivider(entry.body);
    if (entry.isTool) {
      if (entry.hasLedgerChange) {
        return LedgerChangeMessage(
          entry: entry,
          onRollback: onRollback,
          invoiceSeller: invoiceSeller,
        );
      }
      if (entry.data case {
        'tool': 'show_widget',
        'result': {'displayed': true},
      }) {
        final args = entry.data['args'];
        if (args case {'widget': String encoded}) {
          try {
            final node = jsonDecode(encoded);
            if (validChatWidget(node)) {
              return AppCard(
                margin: EdgeInsets.zero,
                semanticContainer: false,
                child: _WidgetNode(node),
              );
            }
          } on FormatException {
            // An older rendering payload must not take down this chat page.
          }
        }
        return Text('这条展示结果暂时无法打开', style: small);
      }
      return ChatQuery(
        key: ValueKey(entry.id),
        entries: [entry],
        bottomClearance: bottomClearance,
        onFile: onFile,
        onAllResults: onAllResults,
      );
    }
    if (entry.kind == 'error') {
      return Row(
        children: [
          Expanded(child: Text(entry.body, style: small)),
          if (onRetry != null)
            HyperAction(
              tone: HyperTone.text,
              onPressed: onRetry,
              child: const Text('继续'),
            ),
        ],
      );
    }
    if (entry.kind == 'user') {
      final files = (entry.data['files'] as List? ?? const []).cast<ChatData>();
      final failed = files.where((f) => f['unreadable'] == true).length;
      return Align(
        alignment: Alignment.centerRight,
        child: FractionallySizedBox(
          widthFactor: .86,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (files.isNotEmpty)
                AppCard(
                  margin: const EdgeInsets.only(top: 5),
                  onTap: () {
                    if (files.length == 1) {
                      onFile(files.single);
                      return;
                    }
                    showAttachmentList(context, [
                      for (final file in files)
                        (
                          name: file['name'] as String,
                          pdf: file['pdf'] == true,
                          path: null,
                          issue: file['unreadable'] == true
                              ? file['error'] as String? ?? '原件无法读取'
                              : null,
                          open: () => onFile(file),
                          remove: null,
                        ),
                    ]);
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      HyperIcon(
                        files.length > 1
                            ? Icons.attach_file_rounded
                            : files.single['pdf'] == true
                            ? Icons.picture_as_pdf_outlined
                            : Icons.photo_outlined,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 10,
                          children: [
                            Text(
                              files.length > 1
                                  ? '附件 · ${files.length} 份'
                                  : files.single['name'],
                            ),
                            if (failed > 0)
                              Text(
                                '$failed 份无法读取',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (files.length > 1)
                        const HyperIcon(Icons.chevron_right_rounded, size: 18),
                    ],
                  ),
                ),
              if (entry.body.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: SelectableText(
                    entry.body,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: colors.onPrimary,
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                entry.data['rewound'] == true ? '有操作已回滚 · $time' : time,
                style: small,
              ),
            ],
          ),
        ),
      );
    }
    return ChatReply(
      model: entry.data['model'] ?? '助手',
      body: entry.body,
      time: time,
    );
  }
}

/// A reply has one layout from its first visible chunk to its saved version.
/// Only a completed reply has a timestamp and a copy action.
class ChatReply extends StatelessWidget {
  const ChatReply({
    super.key,
    required this.model,
    required this.body,
    this.time,
  });
  final String model, body;
  final String? time;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const AssistantSymbol(size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                time == null ? model : '$model · $time',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
            if (time == null)
              const SizedBox.square(dimension: 48)
            else
              HyperIconAction(
                tooltip: '复制回复',
                icon: const HyperIcon(Icons.copy_outlined, size: 17),
                foregroundColor: colors.onSurfaceVariant,
                onPressed: () => copyText(context, body, '回复'),
              ),
          ],
        ),
        AssistantMarkdown(body),
      ],
    );
  }
}

// Only the declarative component tree is rendered. Detail links are built
// separately from actual ledger results, never from model-provided routes.
class _WidgetNode extends StatelessWidget {
  const _WidgetNode(this.node, {this.align});
  final ChatData node;
  final TextAlign? align;
  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final children = node['children'] is List
        ? (node['children'] as List).cast<ChatData>()
        : const <ChatData>[];
    return switch (node['type']) {
      'Title' => MerchantName(node['value'], style: type.titleLarge),
      'Caption' => Text(node['value'], style: type.bodySmall, textAlign: align),
      'Text' => Text(node['value'], style: type.bodyLarge, textAlign: align),
      'Divider' => const Divider(),
      'Row' || 'ListViewItem' => LayoutBuilder(
        builder: (context, box) {
          final em = MediaQuery.textScalerOf(context).scale(16);
          final stack = box.maxWidth / children.length < em * 3.5;
          final pair =
              children.length == 2 &&
              const {'Text', 'Caption'}.contains(children.last['type']);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: stack
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final child in children) _WidgetNode(child),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      for (final child in pair ? children.take(1) : children)
                        Expanded(child: _WidgetNode(child)),
                      if (pair)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: box.maxWidth * .52,
                          ),
                          child: _WidgetNode(
                            children.last,
                            align: TextAlign.end,
                          ),
                        ),
                    ],
                  ),
          );
        },
      ),
      'ListView' when children.length > 2 => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _WidgetNode(children.first),
          const Divider(),
          _WidgetNode(children[1]),
          HyperAction(
            tone: HyperTone.text,
            onPressed: () => showChatCards(
              context,
              title: '全部结果 · ${children.length} 条',
              count: children.length,
              itemBuilder: (i, _) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: _WidgetNode(children[i]),
              ),
            ),
            child: const Text('查看全部'),
          ),
        ],
      ),
      _ => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0 && node['type'] == 'ListView') const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: _WidgetNode(child),
            ),
          ],
        ],
      ),
    };
  }
}
