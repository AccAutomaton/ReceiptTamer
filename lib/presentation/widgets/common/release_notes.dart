import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../../utils/project_links.dart';
import '../../hyper/hyper_action.dart';

/// Shared by the update prompt and the release archive.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes(this.changelog, {super.key});

  final String changelog;

  static final _img = RegExp(
    r'<img\b[^>]*?\bsrc="([^"]+)"[^>]*>',
    caseSensitive: false,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme;
    final body = text.bodyMedium?.copyWith(
      color: colors.onSurface,
      height: 1.5,
    );
    return MarkdownBody(
      data: changelog.replaceAllMapped(_img, (match) => '![图片](${match[1]})'),
      extensionSet: md.ExtensionSet.gitHubFlavored,
      selectable: true,
      onTapLink: (_, href, _) => openWebPage(context, Uri.tryParse(href ?? '')),
      sizedImageBuilder: (image) {
        final url = image.uri;
        final alt = image.alt?.trim();
        final label = alt == null || alt.isEmpty ? '图片' : alt;
        if (!url.isScheme('https') || url.host.isEmpty) return Text(label);
        return Image.network(
          url.toString(),
          fit: BoxFit.contain,
          semanticLabel: label,
          errorBuilder: (_, _, _) => HyperAction(
            tone: HyperTone.text,
            onPressed: () => openWebPage(context, url),
            child: Text('查看$label'),
          ),
        );
      },
      styleSheet: MarkdownStyleSheet(
        p: body,
        listBullet: body,
        h1: text.titleMedium,
        h2: text.titleSmall,
        h3: text.titleSmall,
        listIndent: 22,
        a: TextStyle(color: colors.primary),
        code: text.bodySmall?.copyWith(
          backgroundColor: colors.surfaceContainerHighest,
        ),
        codeblockDecoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(
            top: BorderSide(width: .6, color: colors.outlineVariant),
          ),
        ),
      ),
    );
  }
}
