import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/screens/share/share_target_screen.dart';
import 'package:receipt_tamer/presentation/widgets/invoice/invoice_image_preview.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

void main() {
  final service = ShareHandlerService();

  tearDown(() {
    service.clearPendingSharedMedia();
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
    final router = _router(items);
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
    final router = _router(items);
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
    final router = _router(items);
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加为订单 (1 个图片)'));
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
      final router = _router(items);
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
      expect(find.text('添加为发票 (2 个)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(name),
        180,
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
    () {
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

      service.completePendingSharedMedia(first.path);
      expect(service.pendingSharedMedia, orderedEquals([second]));
    },
  );
}

GoRouter _router(List<SharedMediaItem> items) {
  return GoRouter(
    initialLocation: '/share',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) =>
            const Scaffold(body: Center(child: Text('首页'))),
      ),
      GoRoute(
        path: '/share',
        builder: (context, state) => ShareTargetScreen(sharedItems: items),
      ),
      GoRoute(
        path: '/orders/new',
        builder: (context, state) => const SizedBox.shrink(),
      ),
      GoRoute(
        path: '/invoices/new',
        builder: (context, state) => const SizedBox.shrink(),
      ),
    ],
  );
}
