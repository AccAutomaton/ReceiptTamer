import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:receipt_tamer/presentation/hyper/hyper_toggle.dart';
import 'package:go_router/go_router.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/screens/share/share_target_screen.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final service = ShareHandlerService();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() async {
    await service.clearPendingSharedMedia();
    if (service.preferAssistant.value) await service.setPreferAssistant(false);
  });

  const photo = SharedMediaItem(path: 'first.png', type: SharedMediaType.image);
  const next = SharedMediaItem(path: 'second.png', type: SharedMediaType.image);
  const pdf = SharedMediaItem(path: 'invoice.pdf', type: SharedMediaType.file);

  Future<GoRouter> openQueue(WidgetTester tester) async {
    service.enqueueSharedMedia([photo, next, pdf]);
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('恢复不触发导航，清理失败保留对应待办', (tester) async {
    const channel = MethodChannel('com.acautomaton.receipt.tamer/inbox');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var allow = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') {
        return {
          'paths': ['a.PDF', 'b.png'],
          'incomingPaths': <String>[],
          'failed': 0,
        };
      }
      if (!allow) throw PlatformException(code: 'INBOX_WRITE');
      return call.arguments;
    });
    try {
      await service.initialize(onIncoming: (_, _) => fail('恢复不应弹出导入页'));
      expect(service.pendingSharedMedia!.first.isPdf, isTrue);
      expect(await service.completePendingSharedMedia('a.PDF'), isFalse);
      expect(service.pendingSharedMedia, hasLength(2));
      allow = true;
      expect(await service.completePendingSharedMedia('a.PDF'), isTrue);
      expect(service.pendingSharedMedia!.single.path, 'b.png');
    } finally {
      allow = true;
      await service.clearPendingSharedMedia();
      service.detach();
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  testWidgets('只把勾选的图片和 PDF 交给助手草稿，待办等发送后再清理', (tester) async {
    final router = await openQueue(tester);
    await tester.tap(find.byType(HyperCheck).at(1));
    await tester.tap(find.text('以后都通过助手录入'));
    await tester.pumpAndSettle();
    expect(service.preferAssistant.value, isFalse);
    await tester.tap(find.text('通过助手录入'));
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, '/assistant');
    expect(service.assistantShares.take(), orderedEquals([photo, pdf]));
    expect(service.assistantShares.take(), isEmpty);
    expect(service.pendingSharedMedia, orderedEquals([photo, next, pdf]));
    expect(service.preferAssistant.value, isTrue);
    expect(
      (await SharedPreferences.getInstance()).getBool('share_to_assistant'),
      isTrue,
    );
  });

  testWidgets('勾选后暂缓导入不改变默认方式，也不向助手追加附件', (tester) async {
    await openQueue(tester);
    await tester.tap(find.text('以后都通过助手录入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('稍后处理'));
    await tester.pumpAndSettle();
    expect(service.preferAssistant.value, isFalse);
    expect(service.assistantShares.take(), isEmpty);
    expect(service.pendingSharedMedia, hasLength(3));
  });

  testWidgets('取消后续放弃回到待办，下一次处理从未保存的文件继续', (tester) async {
    final router = await openQueue(tester);
    await tester.tap(find.text('添加为订单 (2 张图片)'));
    await tester.pumpAndSettle();
    expect(find.text('first.png'), findsOneWidget);
    router.pop(true);
    await tester.pumpAndSettle();
    expect(find.text('继续添加订单？'), findsOneWidget);
    await tester.tap(find.text('放弃本批'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续保留'));
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, '/share');
    expect(service.pendingSharedMedia, orderedEquals([next, pdf]));
    await tester.tap(find.text('添加为订单 (1 张图片)'));
    await tester.pumpAndSettle();
    expect(find.text('second.png'), findsOneWidget);
    router.pop(false);
    await tester.pumpAndSettle();
    expect(service.pendingSharedMedia, orderedEquals([next, pdf]));
  });

  testWidgets('连续保存后系统返回不重开已完成表单', (tester) async {
    final router = await openQueue(tester);
    await tester.tap(find.text('添加为发票 (3 个)'));
    await tester.pumpAndSettle();
    router.pop(true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续添加'));
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, '/invoices/new');
    expect(find.text('second.png'), findsOneWidget);
    router.pop(true);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.state.matchedLocation, '/share');
    expect(service.pendingSharedMedia, orderedEquals([pdf]));
  });

  testWidgets('放弃所选不会移除未勾选或确认过程中到达的文件', (tester) async {
    await openQueue(tester);
    await tester.tap(find.text('取消全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(HyperCheck).at(1));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 / 3'), findsOneWidget);
    await tester.tap(find.text('放弃所选'));
    await tester.pumpAndSettle();
    const incoming = SharedMediaItem(
      path: 'third.png',
      type: SharedMediaType.image,
    );
    service.enqueueSharedMedia([incoming]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃所选').last);
    await tester.pumpAndSettle();
    expect(service.pendingSharedMedia, orderedEquals([photo, pdf, incoming]));
    expect(find.text('已选 0 / 3'), findsOneWidget);
  });

  testWidgets('later preserves pending share items and exposes a resume path', (
    tester,
  ) async {
    final items = [
      const SharedMediaItem(
        path: 'missing-order-image.jpg',
        type: SharedMediaType.image,
      ),
    ];
    service.sharedMediaNotifier.value = items;
    final router = _router();
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('稍后处理'));
    await tester.pumpAndSettle();

    expect(find.text('首页'), findsOneWidget);
    expect(service.pendingSharedMedia, same(items));
  });

  testWidgets('abandon all requires confirmation before clearing the queue', (
    tester,
  ) async {
    final items = [
      const SharedMediaItem(
        path: 'missing-invoice.pdf',
        type: SharedMediaType.file,
      ),
    ];
    service.sharedMediaNotifier.value = items;
    final router = _router();
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃全部'));
    await tester.pumpAndSettle();

    expect(find.text('放弃全部待处理文件？'), findsOneWidget);
    expect(service.pendingSharedMedia, same(items));

    await tester.tap(find.text('放弃全部').last);
    await tester.pumpAndSettle();

    expect(find.text('首页'), findsOneWidget);
    expect(service.pendingSharedMedia, isNull);
  });

  testWidgets('opening an editor keeps the current shared file pending', (
    tester,
  ) async {
    final items = [
      const SharedMediaItem(
        path: 'order-image.jpg',
        type: SharedMediaType.image,
      ),
      const SharedMediaItem(path: 'invoice.pdf', type: SharedMediaType.file),
    ];
    service.sharedMediaNotifier.value = items;
    final router = _router();
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加为订单 (1 张图片)'));
    await tester.pumpAndSettle();

    expect(service.pendingSharedMedia, orderedEquals(items));
  });

  testWidgets(
    'large type can reach the original without consuming shared items',
    (tester) async {
      tester.view.physicalSize = const Size(320, 486);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const name = '从系统分享的订单截图，保留完整的文件名以便核对订单编号00042.jpg';
      const items = [
        SharedMediaItem(path: '/share/$name', type: SharedMediaType.image),
        SharedMediaItem(path: 'invoice.pdf', type: SharedMediaType.file),
      ];
      service.sharedMediaNotifier.value = items;
      final router = _router();
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(name), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('添加发票 · 2 个'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.scrollUntilVisible(
        find.text(name),
        -180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.byType(FullScreenImagePreview), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(service.pendingSharedMedia, same(items));
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'new shares merge with a deferred queue and completed items leave it',
    () async {
      const first = SharedMediaItem(
        path: 'first.jpg',
        type: SharedMediaType.image,
      );
      const second = SharedMediaItem(
        path: 'second.pdf',
        type: SharedMediaType.file,
      );
      service.sharedMediaNotifier.value = [first];

      service.enqueueSharedMedia([first, second]);
      expect(service.pendingSharedMedia, orderedEquals([first, second]));

      await service.completePendingSharedMedia(first.path);
      expect(service.pendingSharedMedia, orderedEquals([second]));
    },
  );
}

GoRouter _router() {
  return GoRouter(
    initialLocation: '/share',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('首页'))),
      ),
      GoRoute(
        path: '/assistant',
        builder: (_, _) => const Scaffold(body: Text('助手')),
      ),
      GoRoute(
        path: '/share',
        builder: (context, state) => ValueListenableBuilder(
          valueListenable: ShareHandlerService().sharedMediaNotifier,
          builder: (_, items, _) =>
              ShareTargetScreen(sharedItems: items ?? const []),
        ),
      ),
      GoRoute(
        path: '/orders/new',
        builder: (context, state) =>
            Scaffold(body: Text((state.extra! as SharedMediaItem).path)),
      ),
      GoRoute(
        path: '/invoices/new',
        builder: (context, state) =>
            Scaffold(body: Text((state.extra! as SharedMediaItem).path)),
      ),
    ],
  );
}
