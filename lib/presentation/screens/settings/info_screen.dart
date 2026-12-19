import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';
import 'package:receipt_tamer/presentation/widgets/common/scroll_edge_fog.dart';

/// Generic info screen for displaying Markdown policy or license content.
class InfoScreen extends StatelessWidget {
  final String title;
  final String markdownAssetPath;

  const InfoScreen({
    super.key,
    required this.title,
    required this.markdownAssetPath,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return GlassPageScaffold(
      appBar: HyperBar(title: Text(title)),
      body: ScrollEdgeFog(
        showBottom: false,
        child: FutureBuilder<String>(
          future: DefaultAssetBundle.of(context).loadString(markdownAssetPath),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Text(
                  '内容加载失败',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              );
            }

            if (!snapshot.hasData) {
              return const Center(child: HyperProgress());
            }

            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MarkdownBody(
                data: snapshot.data!,
                selectable: true,
                extensionSet: md.ExtensionSet.gitHubFlavored,
                styleSheet: MarkdownStyleSheet(
                  p: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                  h1: theme.textTheme.headlineSmall?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.bold,
                  ),
                  h2: theme.textTheme.titleMedium?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.bold,
                  ),
                  h3: theme.textTheme.titleSmall?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.bold,
                  ),
                  listBullet: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                  code: theme.textTheme.bodySmall?.copyWith(
                    backgroundColor: colorScheme.surfaceContainerHighest,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
