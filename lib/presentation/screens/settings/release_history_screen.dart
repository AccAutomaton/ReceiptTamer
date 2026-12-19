import 'dart:async';

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_progress.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_card.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_page_scaffold.dart';

import '../../../data/models/app_version.dart';
import '../../../data/services/release_history_cache.dart';
import '../../../data/services/update_service.dart';
import '../../widgets/common/app_notice.dart';
import '../../widgets/common/empty_state.dart';
import '../../utils/project_links.dart';
import '../../widgets/common/release_notes.dart';
import '../../widgets/common/scroll_edge_fog.dart';

class ReleaseHistoryScreen extends StatefulWidget {
  const ReleaseHistoryScreen({super.key, this.fetchPage});
  final Future<FetchReleasesResult> Function(int page)? fetchPage;

  @override
  State<ReleaseHistoryScreen> createState() => _ReleaseHistoryScreenState();
}

class _ReleaseHistoryScreenState extends State<ReleaseHistoryScreen> {
  final _service = UpdateService();
  final _scrollController = ScrollController();
  List<AppVersion> _releases = const [];
  int _generation = 0;
  int _confirmed = 0;
  int? _nextPage;
  int? _pendingPage;
  String? _error;
  int? _retryPage;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load(readCache: true);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _service.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_nextPage != null &&
        _pendingPage == null &&
        _error == null &&
        _scrollController.position.extentAfter < 180) {
      _load(page: _nextPage!);
    }
  }

  Future<void> _load({int page = 1, bool readCache = false}) async {
    if (_pendingPage == 1 || (page > 1 && _pendingPage != null)) return;
    final generation = ++_generation;
    setState(() {
      _pendingPage = page;
      _retryPage = null;
      _error = null;
    });
    if (readCache) {
      final cached = await ReleaseHistoryCache.getCache();
      if (!mounted || generation != _generation) return;
      if (cached != null && cached.isNotEmpty) {
        setState(() => _releases = cached);
      }
    }

    FetchReleasesResult result;
    try {
      result =
          await (widget.fetchPage?.call(page) ??
              _service.fetchAllReleases(page: page));
    } catch (_) {
      result = const FetchReleasesResult(success: false);
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _pendingPage = null;
      if (!result.success) {
        _retryPage = page;
        _error = updateFailureMessage(
          result.rateLimited ? 'RATE_LIMITED' : result.errorMessage,
          history: true,
        );
        return;
      }
      _nextPage = result.nextPage;
      // Revalidate cached pages in order. Keep the older tail only while the
      // page boundary still matches, and replace it when the next page arrives.
      final unique = <String, AppVersion>{
        if (page > 1)
          for (final item in _releases.take(_confirmed)) item.tagName: item,
        for (final item in result.releases) item.tagName: item,
      };
      _confirmed = unique.length;
      if (_nextPage != null && unique.isNotEmpty) {
        final last = unique.keys.last;
        final boundary = _releases.indexWhere((r) => r.tagName == last);
        if (boundary >= 0) {
          for (final item in _releases.skip(boundary + 1)) {
            unique.putIfAbsent(item.tagName, () => item);
          }
        }
      }
      _releases = unique.values.toList();
    });

    if (result.success) {
      unawaited(ReleaseHistoryCache.saveCache(_releases));
    } else if (page == 1 && _releases.isNotEmpty) {
      if (ModalRoute.of(context)?.isCurrent ?? true) {
        AppNotice.warning(
          context,
          '$_error，显示上次记录',
          actionLabel: '查看发布页',
          onAction: () => openProjectPage(context, releases: true),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPageScaffold(
      appBar: HyperBar(
        title: const Text('更新历史'),
        actions: [
          if (_releases.isNotEmpty)
            HyperIconAction(
              icon: const FaIcon(FontAwesomeIcons.github, size: 21),
              tooltip: '在 GitHub 查看发布记录',
              onPressed: () => openProjectPage(context, releases: true),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ScrollEdgeFog(
              fadeTopToTransparent: true,
              topHeight: 12,
              showBottom: false,
              child: _body(theme, MediaQuery.viewPaddingOf(context).bottom),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(ThemeData theme, double bottom) {
    if (_releases.isEmpty) {
      if (_pendingPage != null) return const Center(child: HyperProgress());
      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.only(top: 12, bottom: bottom + 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyState(
                icon: _error == null
                    ? Icons.history_outlined
                    : Icons.error_outline,
                title: _error ?? '暂无发布记录',
                actionLabel: _error == null ? '刷新' : '重试',
                onAction: _load,
              ),
              HyperAction(
                tone: HyperTone.text,
                onPressed: () => openProjectPage(context, releases: true),
                child: const Text('查看 GitHub 发布页'),
              ),
            ],
          ),
        ),
      );
    }
    return HyperRefresh(
      onRefresh: _load,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottom),
        itemCount:
            _releases.length + (_nextPage != null || _error != null ? 1 : 0),
        itemBuilder: (context, i) {
          if (i < _releases.length) {
            return _buildReleaseCard(_releases[i], theme, theme.colorScheme);
          }
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Center(
              child: _pendingPage != null
                  ? const HyperProgress()
                  : HyperAction(
                      tone: HyperTone.text,
                      onPressed: () =>
                          _load(page: _retryPage ?? _nextPage ?? 1),
                      child: Text(_error == null ? '加载更多' : '$_error，重试'),
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildReleaseCard(
    AppVersion release,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return AppCard(
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header row
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 6,
              children: [
                Text(
                  release.tagName,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  release.isPreRelease ? '预发布版' : '正式版',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: release.isPreRelease
                        ? colorScheme.tertiary
                        : colorScheme.primary,
                  ),
                ),
                if (release.publishedAt != null)
                  Text(
                    DateFormat(
                      'yyyy-MM-dd',
                    ).format(release.publishedAt!.toLocal()),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            // Changelog
            if (release.changelog != null && release.changelog!.isNotEmpty)
              ReleaseNotes(release.changelog!),
            if (release.changelog == null || release.changelog!.isEmpty)
              Text(
                '无更新说明',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
