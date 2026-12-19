import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/data/models/app_version.dart';
import 'package:receipt_tamer/data/services/release_history_cache.dart';
import 'package:receipt_tamer/data/services/update_service.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_flow.dart';
import 'package:receipt_tamer/presentation/screens/settings/release_history_screen.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppVersion _build(String tag) => AppVersion(
  version: tag,
  tagName: tag,
  changelog: '## 变化\n\n- 记录\n- 发票',
  publishedAt: DateTime(2026, 12, 19),
);

FetchReleasesResult _page(List<String> tags, {int? next}) =>
    FetchReleasesResult(
      success: true,
      releases: tags.map(_build).toList(),
      nextPage: next,
    );

Future<void> _show(
  WidgetTester tester,
  Future<FetchReleasesResult> Function(int) fetch,
) async {
  await tester.pumpWidget(
    MaterialApp(home: ReleaseHistoryScreen(fetchPage: fetch)),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(AppNotice.dismiss);

  testWidgets('无缓存时可从限流重试到空列表、手动刷新后显示版本', (tester) async {
    final queue = [
      const FetchReleasesResult(success: false, rateLimited: true),
      _page([]),
      _page(['v1.2.3']),
    ];
    await _show(tester, (page) async => queue.removeAt(0));
    expect(find.text('GitHub 请求受限'), findsOneWidget);
    expect(find.text('查看 GitHub 发布页').hitTestable(), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('暂无发布记录'), findsOneWidget);
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.text('v1.2.3'), findsOneWidget);
  });

  testWidgets('刷新失败保留既有缓存，重试不暴露底层异常', (tester) async {
    await ReleaseHistoryCache.saveCache([_build('v2')]);
    var requests = 0;
    await _show(tester, (page) async {
      if (++requests == 1) throw StateError('opaque exception');
      return _page(['v3']);
    });
    expect(find.text('v2'), findsOneWidget);
    expect(find.textContaining('opaque'), findsNothing);
    expect(find.textContaining('显示上次记录'), findsOneWidget);
    AppNotice.dismiss();
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('，重试'));
    await tester.pumpAndSettle();
    expect(find.text('v3'), findsOneWidget);
    expect(find.text('v2'), findsNothing);
  });

  testWidgets('下一页失败只在用户重试后继续，页边界标签去重且保留顺序', (tester) async {
    final calls = <int>[];
    await _show(tester, (page) async {
      calls.add(page);
      if (calls.length == 1) return _page(['v2'], next: 3);
      if (calls.length == 2) return const FetchReleasesResult(success: false);
      return _page(['v2', 'v1']);
    });
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -230));
    await tester.pumpAndSettle();
    expect(calls, [1, 3]);
    await tester.tap(find.textContaining('，重试'));
    await tester.pumpAndSettle();
    expect(calls, [1, 3, 3]);
    expect(find.text('v2'), findsOneWidget);
    expect(find.text('v1'), findsOneWidget);
    expect((await ReleaseHistoryCache.getCache())!.map((v) => v.tagName), [
      'v2',
      'v1',
    ]);
  });

  testWidgets('下拉刷新使上一次的分页响应失效，旧结果不写回列表与缓存', (tester) async {
    final latePage = Completer<FetchReleasesResult>();
    var calls = 0;
    await _show(tester, (page) async {
      if (page != 1) return latePage.future;
      return ++calls == 1 ? _page(['v2'], next: 2) : _page(['v3']);
    });
    await tester.tap(find.text('加载更多'));
    await tester.pump();
    await tester.widget<HyperRefresh>(find.byType(HyperRefresh)).onRefresh();
    await tester.pumpAndSettle();
    latePage.complete(_page(['v1']));
    await tester.pumpAndSettle();
    expect(find.text('v3'), findsOneWidget);
    expect(find.text('v1'), findsNothing);
    expect((await ReleaseHistoryCache.getCache())!.single.tagName, 'v3');
  });
}
