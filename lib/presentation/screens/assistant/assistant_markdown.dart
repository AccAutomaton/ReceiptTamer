import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

/// Model output is untrusted. Render text locally. Never resolve its images,
/// navigate a link or treat a formatted task item as a ledger operation.
class AssistantMarkdown extends StatelessWidget {
  const AssistantMarkdown(this.source, {super.key, this.onAfter});
  final String source;
  final VoidCallback? onAfter;

  static final _markup = RegExp(
    r'^(?: {0,3})(?:#{1,6}\s|>|\|.*\||[-*+]\s|\d+[.)]\s|`{3}|~{3}|-{3,}$)|'
    r'\*\*|__|~~|`[^\n`]+`|\]\(|\|[ :]*-{3,}',
    multiLine: true,
  );
  static bool applies(String text) => _markup.hasMatch(text);

  // Two-column totals should fill the card. Keep wider tables readable at
  // large text sizes by letting Markdown scroll them horizontally.
  static final _wideTable = RegExp(
    r'-+:?[ \t]*\|[ \t]*:?-+:?[ \t]*\|[ \t]*:?-+',
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final colors = theme.colorScheme;
    final body = text.bodyLarge?.copyWith(
      color: colors.onSurface,
      height: 1.55,
    );
    final muted = colors.onSurfaceVariant;
    final inset = BoxDecoration(
      color: colors.surfaceContainerHighest.withValues(alpha: .62),
      borderRadius: BorderRadius.circular(12),
    );
    return SelectionArea(
      contextMenuBuilder: (context, state) =>
          AdaptiveTextSelectionToolbar.buttonItems(
            anchors: state.contextMenuAnchors,
            buttonItems: [
              if (onAfter != null)
                ContextMenuButtonItem(
                  label: '保留到这里',
                  onPressed: () {
                    state.hideToolbar();
                    state.clearSelection();
                    onAfter!();
                  },
                ),
              ...state.contextMenuButtonItems,
            ],
          ),
      child: MarkdownBody(
        data: source,
        extensionSet: md.ExtensionSet.gitHubFlavored,
        fitContent: false,
        softLineBreak: true,
        sizedImageBuilder: (image) {
          final alt = image.alt?.trim();
          return Text(
            alt == null || alt.isEmpty ? '图片' : alt,
            style: body?.copyWith(color: muted),
          );
        },
        styleSheet: MarkdownStyleSheet(
          p: body,
          listBullet: body,
          listIndent: 22,
          blockSpacing: 10,
          h1: text.titleLarge,
          h2: text.titleMedium,
          h3: text.titleMedium,
          h4: text.titleSmall,
          h5: text.titleSmall,
          h6: text.titleSmall,
          a: body?.copyWith(decoration: TextDecoration.none),
          strong: body?.copyWith(fontWeight: FontWeight.w600),
          code: text.bodyMedium?.copyWith(
            backgroundColor: colors.surfaceContainerHighest,
          ),
          codeblockDecoration: inset,
          blockquote: body?.copyWith(color: muted),
          blockquoteDecoration: inset,
          blockquotePadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          tableHead: text.titleSmall,
          tableBody: body,
          tableHeadAlign: TextAlign.start,
          tableColumnWidth: _wideTable.hasMatch(source)
              ? const IntrinsicColumnWidth()
              : const FlexColumnWidth(),
          tableBorder: TableBorder(
            horizontalInside: BorderSide(
              color: colors.outlineVariant,
              width: .6,
            ),
          ),
          tableCellsPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          tablePadding: const EdgeInsets.only(bottom: 4),
          horizontalRuleDecoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: colors.outlineVariant, width: .6),
            ),
          ),
        ),
      ),
    );
  }
}
