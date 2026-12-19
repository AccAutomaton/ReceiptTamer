import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../../hyper/hyper_action.dart';
import '../../hyper/hyper_bar.dart';
import '../../hyper/hyper_icon.dart';
import '../../hyper/hyper_preference.dart';
import '../../hyper/hyper_progress.dart';
import '../../utils/copy_text.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glass_bottom_sheet.dart';
import '../../widgets/common/glass_page_scaffold.dart';
import '../../widgets/common/glass_search_dialog.dart';
import '../../widgets/common/scroll_edge_fog.dart';

class InfoScreen extends StatefulWidget {
  const InfoScreen({
    super.key,
    required this.title,
    required this.markdownAssetPath,
    this.licenses = false,
  });

  final String title;
  final String markdownAssetPath;
  final bool licenses;

  @override
  State<InfoScreen> createState() => _InfoScreenState();
}

class _Section {
  _Section(this.title, this.body);
  final String title;
  final String body;
  final anchor = GlobalKey();

  static final _separator = RegExp(r'[\s_-]+');
  static String normalize(String value) =>
      value.toLowerCase().replaceAll(_separator, '');
  late final String _text = normalize('$title $body');
  bool matches(String query) => _text.contains(query);

  // Reflow line-wrapped license files without modifying their copyable source.
  late final String licenseText = body
      .replaceAll(RegExp(r'(?<!\n)\n(?!\n| *\* |Copyright)'), ' ')
      .replaceAll(RegExp(r'^\s*\* ', multiLine: true), '\n• ')
      .replaceAll(RegExp(r'[ \t]+'), ' ');
}

class _Document {
  _Document(String source) {
    final parts = source
        .replaceAll('\r\n', '\n')
        .replaceFirst(RegExp(r'^# [^\n]*\n+'), '')
        .split(RegExp(r'^## ', multiLine: true));
    introduction = parts.first.trim();
    for (final part in parts.skip(1)) {
      final lines = part.trim().split('\n');
      final title = lines.removeAt(0).trim();
      if (title.isEmpty) continue;
      if (lines.isNotEmpty && lines.last.trim() == '---') lines.removeLast();
      sections.add(_Section(title, lines.join('\n').trim()));
    }
  }

  late final String introduction;
  final List<_Section> sections = [];
}

class _InfoScreenState extends State<InfoScreen> {
  AssetBundle? _bundle;
  late Future<_Document> _load;
  final _scroll = ScrollController();
  String _query = '';
  bool _full = false;
  final _opened = <String, bool>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bundle = DefaultAssetBundle.of(context);
    if (bundle != _bundle) {
      _bundle = bundle;
      _read();
    }
  }

  @override
  void didUpdateWidget(InfoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.markdownAssetPath != widget.markdownAssetPath) {
      _read();
    }
  }

  void _read() {
    _load = _bundle!
        .loadString(widget.markdownAssetPath, cache: false)
        .then(_Document.new);
    _query = '';
    _full = false;
    _opened.clear();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _contents(List<_Section> sections) async {
    final selected = await showGlassContentBottomSheet<_Section>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          for (final section in sections)
            HyperPreference(
              title: Text(section.title),
              onTap: () => Navigator.pop(sheet, section),
            ),
        ],
      ),
    );
    final target = selected?.anchor.currentContext;
    if (!mounted || target == null || !target.mounted) return;
    await Scrollable.ensureVisible(
      target,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  void _filter(String value) {
    setState(() => _query = value.trim());
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _search() async {
    final value = await showGlassSearchDialog(
      context: context,
      title: '搜索开源信息',
      hint: '组件或许可',
      initialValue: _query,
    );
    if (mounted && value != null) _filter(value);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_Document>(
    future: _load,
    builder: (context, snapshot) {
      final document = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      return GlassPageScaffold(
        appBar: HyperBar(
          title: Text(widget.title),
          actions: [
            if (document != null && widget.licenses) ...[
              HyperIconAction(
                tooltip: '搜索开源信息',
                icon: const HyperIcon(Icons.search),
                onPressed: _search,
              ),
              HyperIconAction(
                tooltip: _full ? '收起全部' : '展开全部',
                icon: HyperIcon(
                  _full ? Icons.list : Icons.description_outlined,
                ),
                onPressed: () {
                  setState(() {
                    _full = !_full;
                    _opened.clear();
                  });
                  if (_scroll.hasClients) _scroll.jumpTo(0);
                },
              ),
            ] else if (document != null && document.sections.isNotEmpty)
              HyperIconAction(
                tooltip: '目录',
                icon: const HyperIcon(Icons.list),
                onPressed: () => _contents(document.sections),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: snapshot.hasError
                  ? Center(
                      child: SingleChildScrollView(
                        child: EmptyState(
                          icon: Icons.error_outline,
                          title: '内容加载失败',
                          actionLabel: '重试',
                          onAction: () => setState(_read),
                        ),
                      ),
                    )
                  : document == null
                  ? const Center(child: HyperProgress())
                  : ScrollEdgeFog(
                      showBottom: false,
                      fadeTopToTransparent: true,
                      topHeight: 12,
                      child: widget.licenses
                          ? _licenses(document)
                          : _policy(document),
                    ),
            ),
          ),
        ),
      );
    },
  );

  EdgeInsets get _padding => EdgeInsets.fromLTRB(
    16,
    12,
    16,
    MediaQuery.viewPaddingOf(context).bottom + 20,
  );

  Widget _policy(_Document document) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme.bodyMedium!.copyWith(
      color: colors.onSurface,
      height: 1.6,
    );
    Widget prose(String source) => MarkdownBody(
      data: source,
      selectable: true,
      onTapLink: (label, href, _) {
        if (href?.startsWith('mailto:') == true) {
          copyText(context, label, '邮箱地址');
        }
      },
      extensionSet: md.ExtensionSet.gitHubFlavored,
      styleSheet: MarkdownStyleSheet(
        p: text,
        listBullet: text,
        listIndent: 26,
        blockSpacing: 10,
        strong: text.copyWith(fontWeight: FontWeight.w600),
        code: text.copyWith(backgroundColor: colors.surfaceContainerHighest),
      ),
    );
    // Eight local sections are kept mounted so the directory can jump straight
    // to a variable-height paragraph at any text size.
    return SingleChildScrollView(
      controller: _scroll,
      padding: _padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (document.introduction.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
              child: prose(document.introduction),
            ),
          for (final part in document.sections)
            AppCard(
              key: part.anchor,
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(part.title, style: theme.textTheme.titleMedium),
                  ),
                  const SizedBox(height: 10),
                  prose(part.body),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _licenses(_Document document) {
    final lower = _Section.normalize(_query);
    final matches = document.sections.where((s) => s.matches(lower)).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final groups = <String, List<_Section>>{};
    for (final part in matches) {
      final letter = part.title.characters.first.toUpperCase();
      (groups[letter] ??= []).add(part);
    }
    final letters = groups.keys.toList();
    return ListView.builder(
      controller: _scroll,
      padding: _padding,
      itemCount: letters.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_query.isNotEmpty)
                HyperPreference(
                  title: Text('$_query · ${matches.length} 项'),
                  trailing: HyperIconAction(
                    tooltip: '清空搜索',
                    icon: const HyperIcon(Icons.close),
                    onPressed: () => _filter(''),
                  ),
                  onTap: _search,
                ),
              if (matches.isEmpty)
                EmptyState(
                  icon: Icons.search_off,
                  title: '没有匹配的组件',
                  actionLabel: '显示全部',
                  onAction: () => _filter(''),
                ),
              if (_full && _query.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: SelectableText(document.introduction),
                ),
            ],
          );
        }
        final letter = letters[index - 1];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MiuixSmallTitle(
              letter,
              insideMargin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            ),
            AppCard(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Column(
                children: [
                  for (final part in groups[letter]!)
                    HyperDisclosure(
                      key: ValueKey((part.title, _full)),
                      title: Text(
                        part.title.replaceAll('_', '_\u200B'),
                        semanticsLabel: part.title,
                      ),
                      initiallyExpanded: _opened[part.title] ?? _full,
                      onExpansionChanged: (expanded) =>
                          _opened[part.title] = expanded,
                      childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      children: [
                        SelectableText(
                          part.licenseText,
                          style: Theme.of(
                            context,
                          ).textTheme.bodyMedium?.copyWith(height: 1.5),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: HyperAction(
                            tone: HyperTone.text,
                            icon: const HyperIcon(
                              Icons.copy_outlined,
                              size: 18,
                            ),
                            onPressed: () =>
                                copyText(context, part.body, '许可原文'),
                            child: const Text('复制原文'),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
