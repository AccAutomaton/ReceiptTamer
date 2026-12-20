import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/core/theme/app_design_tokens.dart';
import 'package:receipt_tamer/core/theme/app_theme.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_action.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_bar.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_icon.dart';
import 'package:receipt_tamer/presentation/widgets/common/app_notice.dart';
import 'package:receipt_tamer/presentation/widgets/common/glass_surface.dart';

void main() {
  tearDown(AppNotice.dismiss);

  testWidgets('提示和操作放得下时同排，按住查看不会过期', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: Text('页面')),
      ),
    );
    AppNotice.warning(
      tester.element(find.text('页面')),
      '网络连接失败',
      actionLabel: '查看发布页',
      onAction: () {},
    );
    await tester.pumpAndSettle();
    final message = find.text('网络连接失败');
    final action = find.text('查看发布页');
    expect(
      tester.getCenter(action).dy,
      closeTo(tester.getCenter(message).dy, 2),
    );
    expect(
      tester.getRect(action).left,
      greaterThan(tester.getRect(message).right),
    );
    final press = await tester.startGesture(tester.getCenter(message));
    await tester.pump(AppNotice.actionableDuration);
    await tester.pumpAndSettle();
    expect(action.hitTestable(), findsOneWidget);
    await press.up();
    await tester.pump(AppNotice.actionableDuration);
    await tester.pumpAndSettle();
    expect(message, findsNothing);
  });

  testWidgets('小屏大字长通知能滚动到动作，并只触发一次', (tester) async {
    tester.view.physicalSize = const Size(320, 470);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const Scaffold(body: Text('页面')),
      ),
    );
    int count = 0;
    const message = '未导出订单原件、发票和用餐证明。可保留当前选择后重试。';
    AppNotice.warning(
      tester.element(find.text('页面')),
      message,
      actionLabel: '重新导出',
      onAction: () => count++,
    );
    await tester.pumpAndSettle();
    final action = find.text('重新导出');
    await tester.ensureVisible(action);
    await tester.pumpAndSettle();
    expect(action.hitTestable(), findsOneWidget);
    await tester.tap(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.text(message), findsNothing);
  });

  testWidgets('窄屏长通知在顶栏下方，返回和保存仍可见且可点击', (tester) async {
    tester.view.physicalSize = const Size(390, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var presses = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          appBar: HyperBar(
            title: const Text('编辑发票'),
            leading: HyperBack(onPressed: () => presses++),
            actions: [
              HyperIconAction(
                tooltip: '保存',
                onPressed: () => presses++,
                icon: const HyperIcon(Icons.check),
              ),
            ],
          ),
          body: const Text('内容'),
        ),
      ),
    );
    AppNotice.error(tester.element(find.text('内容')), '无法读取 PDF，请检查文件或重新选择');
    await tester.pumpAndSettle();
    final notice = find.byKey(const ValueKey('app-notice'));
    expect(
      tester.getTopLeft(notice).dy,
      greaterThan(tester.getBottomLeft(find.byType(HyperBar)).dy),
    );
    await tester.tap(find.byTooltip('返回'));
    await tester.tap(find.byTooltip('保存'));
    expect(presses, 2);
  });

  testWidgets('通知使用局部玻璃面板并固定显示在顶部', (tester) async {
    late BuildContext noticeContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              noticeContext = context;
              return const Center(child: Text('页面内容'));
            },
          ),
        ),
      ),
    );

    AppNotice.show(
      noticeContext,
      '另有 2 笔同票订单一并选中',
      tone: AppNoticeTone.linkage,
    );
    await tester.pump();
    await tester.pump(AppMotion.standard);

    final notice = find.byKey(const ValueKey('app-notice'));
    expect(notice, findsOneWidget);
    expect(find.text('另有 2 笔同票订单一并选中'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is HyperIcon && w.icon == Icons.link_rounded,
      ),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.getTopLeft(notice).dy, 6);

    final panel = tester.widget<GlassSurface>(notice);
    expect(panel.preset, GlassSurfacePreset.floating);
    expect(panel.fillColor!.a, greaterThanOrEqualTo(.85));
    expect(
      find.descendant(of: notice, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
  });

  testWidgets('成功错误和联动通知共享玻璃面板且新消息替换旧消息', (tester) async {
    late BuildContext noticeContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) {
            noticeContext = context;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    AppNotice.success(noticeContext, '保存成功');
    await tester.pump();
    await tester.pump(AppMotion.standard);
    final successMaterial = tester.widget<GlassSurface>(
      find.byKey(const ValueKey('app-notice')),
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is HyperIcon && w.icon == Icons.check_circle_outline_rounded,
      ),
      findsOneWidget,
    );

    AppNotice.error(noticeContext, '保存失败');
    await tester.pump();
    await tester.pump(AppMotion.standard);

    expect(find.text('保存成功'), findsNothing);
    expect(find.text('保存失败'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is HyperIcon && w.icon == Icons.error_outline_rounded,
      ),
      findsOneWidget,
    );
    final errorMaterial = tester.widget<GlassSurface>(
      find.byKey(const ValueKey('app-notice')),
    );
    expect(errorMaterial.fillColor, successMaterial.fillColor);
    expect(errorMaterial.borderRadius, successMaterial.borderRadius);
  });

  testWidgets('带操作的顶部通知可点击并在执行后收起', (tester) async {
    late BuildContext noticeContext;
    var actionCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) {
            noticeContext = context;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    AppNotice.success(
      noticeContext,
      '日志已导出',
      actionLabel: '查看',
      onAction: () => actionCount += 1,
    );
    await tester.pump();
    await tester.pump(AppMotion.standard);

    final action = find.text('查看');
    expect(action, findsOneWidget);
    expect(
      tester.getSize(find.byType(HyperAction)).height,
      greaterThanOrEqualTo(48),
    );

    await tester.tap(action);
    await tester.tap(action);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(actionCount, 1);
    expect(find.byKey(const ValueKey('app-notice')), findsNothing);
  });

  testWidgets('宿主 Overlay 销毁时通知会安全释放', (tester) async {
    late BuildContext noticeContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            noticeContext = context;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    AppNotice.info(noticeContext, '即将销毁');
    await tester.pump();
    await tester.pumpWidget(const SizedBox.expand());
    await tester.pump();

    AppNotice.dismiss();
    expect(tester.takeException(), isNull);
  });

  testWidgets('来源路由已退出时可直接向存活的 Overlay 显示通知', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );

    final overlay = navigatorKey.currentState!.overlay!;
    expect(Overlay.maybeOf(overlay.context, rootOverlay: true), isNull);
    AppNotice.showOnOverlay(overlay, '部分文件导出失败', tone: AppNoticeTone.error);
    await tester.pump();

    expect(find.text('部分文件导出失败'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is HyperIcon && w.icon == Icons.error_outline_rounded,
      ),
      findsOneWidget,
    );
  });

  testWidgets('普通通知会按统一时长自动收起', (tester) async {
    expect(AppNotice.defaultDuration, const Duration(seconds: 4));
    expect(AppNotice.linkageDuration, const Duration(milliseconds: 1800));

    late BuildContext noticeContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) {
            noticeContext = context;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    AppNotice.info(noticeContext, '再次返回回到桌面');
    await tester.pump();
    await tester.pump(AppMotion.standard);
    expect(find.byKey(const ValueKey('app-notice')), findsOneWidget);

    await tester.pump(AppNotice.defaultDuration);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-notice')), findsNothing);
  });

  testWidgets('快速替换后旧计时器不会移除新通知', (tester) async {
    late BuildContext noticeContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) {
            noticeContext = context;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    AppNotice.info(
      noticeContext,
      '旧通知',
      duration: const Duration(milliseconds: 300),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    AppNotice.warning(
      noticeContext,
      '新通知',
      duration: const Duration(seconds: 2),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('旧通知'), findsNothing);
    expect(find.text('新通知'), findsOneWidget);
  });

  testWidgets('打开下一页会清除上页反馈并保留可执行的操作', (tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        navigatorObservers: [AppNoticeObserver()],
        home: const Scaffold(body: Text('详情')),
      ),
    );
    final host = tester.element(find.text('详情'));
    void pushPage() {
      key.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('编辑')),
        ),
      );
    }

    AppNotice.success(host, '已复制发票号码');
    await tester.pumpAndSettle();
    expect(find.text('已复制发票号码'), findsOneWidget);
    pushPage();
    await tester.pumpAndSettle();
    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('已复制发票号码'), findsNothing);
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('已复制发票号码'), findsNothing);

    var invoked = 0;
    AppNotice.warning(
      host,
      '导出失败',
      actionLabel: '重试',
      onAction: () => invoked++,
    );
    await tester.pumpAndSettle();
    pushPage();
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(invoked, 1);
  });

  testWidgets('操作所依赖的页面退栈后关闭通知，保留接替的新消息', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('首页')),
      ),
    );
    for (final replace in [false, true]) {
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('设置')),
        ),
      );
      await tester.pumpAndSettle();
      AppNotice.warning(
        tester.element(find.text('设置')),
        '网络连接失败',
        actionLabel: '查看发布页',
        onAction: () => fail('已退栈的回调不能执行'),
      );
      await tester.pumpAndSettle();
      expect(find.text('查看发布页').hitTestable(), findsOneWidget);
      navigator.currentState!.pop();
      if (replace) {
        AppNotice.showOnOverlay(navigator.currentState!.overlay!, '新消息');
      }
      await tester.pumpAndSettle();
      expect(find.text('查看发布页'), findsNothing);
      if (replace) expect(find.text('新消息'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('通知在来源页面退出后仍完成反馈', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    late BuildContext routeContext;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        navigatorObservers: [AppNoticeObserver()],
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: Text('首页')),
      ),
    );

    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (context) {
          routeContext = context;
          return const Scaffold(body: Text('编辑页'));
        },
      ),
    );
    await tester.pumpAndSettle();

    AppNotice.success(routeContext, '保存成功');
    await tester.pump();
    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();

    expect(find.text('首页'), findsOneWidget);
    expect(find.text('保存成功'), findsOneWidget);
  });

  testWidgets('分支导航隐藏后通知仍显示在根 Overlay', (tester) async {
    late BuildContext branchContext;
    late StateSetter updateHost;
    var branchHidden = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            updateHost = setState;
            return Offstage(
              offstage: branchHidden,
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (context) {
                    branchContext = context;
                    return const Scaffold(body: Text('分支页面'));
                  },
                ),
              ),
            );
          },
        ),
      ),
    );

    updateHost(() => branchHidden = true);
    await tester.pump();
    AppNotice.info(branchContext, '跨分支反馈');
    await tester.pump();

    expect(find.text('分支页面'), findsNothing);
    expect(find.text('跨分支反馈'), findsOneWidget);
  });

  testWidgets('暗色大字和减少动态效果下仍可读且不溢出', (tester) async {
    late BuildContext noticeContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: const TextScaler.linear(2),
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) {
            noticeContext = context;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    );

    AppNotice.error(noticeContext, '这是一条用于验证暗色大字布局的错误提示');
    await tester.pump();

    final notice = find.byKey(const ValueKey('app-notice'));
    expect(notice, findsOneWidget);
    expect(tester.getSize(notice).width, lessThanOrEqualTo(360));
    expect(tester.takeException(), isNull);

    final liveRegions = tester
        .widgetList<Semantics>(find.byType(Semantics))
        .where((widget) => widget.properties.liveRegion == true);
    expect(liveRegions, isNotEmpty);
  });
}
