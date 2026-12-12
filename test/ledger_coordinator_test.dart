import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/models/invoice.dart';
import 'package:receipt_tamer/data/models/order.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/data/services/cleanup_service.dart';
import 'package:receipt_tamer/data/services/image_service.dart';
import 'package:receipt_tamer/data/services/ledger_coordinator.dart';

import 'support/ledger_performance_fixture.dart';

void main() {
  test(
    'nested work drains before the next owner, including on failure',
    () async {
      final events = <String>[];
      final finish = Completer<void>();
      final started = Completer<void>();
      final task = LedgerCoordinator.run(() async {
        await LedgerCoordinator.run(() async {
          events.add('prepare');
          unawaited(
            LedgerCoordinator.run(() async {
              started.complete();
              await finish.future;
              events.add('release');
            }),
          );
          throw StateError('cancelled');
        });
      });
      final failure = expectLater(task, throwsStateError);
      final backup = LedgerCoordinator.run(() async => events.add('backup'));
      await started.future;
      await Future<void>.delayed(Duration.zero);
      expect(events, ['prepare']);
      finish.complete();
      await failure;
      await backup;
      expect(events, ['prepare', 'release', 'backup']);
    },
  );

  test(
    'a callback registered in an expired zone queues behind a new owner',
    () async {
      final release = Completer<void>();
      final resume = Completer<void>();
      final events = <String>[];
      late Future<void> lateCallback;
      await LedgerCoordinator.run(() async {
        lateCallback = resume.future.then(
          (_) => LedgerCoordinator.run(() async => events.add('late')),
        );
      });
      final restore = LedgerCoordinator.run(() async {
        events.add('start');
        await release.future;
        events.add('done');
      });
      resume.complete();
      await Future<void>.delayed(Duration.zero);
      expect(events, ['start']);
      release.complete();
      await Future.wait([restore, lateCallback]);
      expect(events, ['start', 'done', 'late']);
    },
  );

  test(
    'stale confirmation is rejected after a queued commit but not a no-op',
    () async {
      final revision = LedgerCoordinator.revision;
      final generation = LedgerCoordinator.generation;
      await LedgerCoordinator.write(() async => 0);
      expect(LedgerCoordinator.revision, revision);
      final update = LedgerCoordinator.write(() async => 1);
      var ran = false;
      await expectLater(
        LedgerCoordinator.run(() async => ran = true, revision: revision),
        throwsA(isA<LedgerChanged>()),
      );
      await update;
      expect(ran, isFalse);
      expect(LedgerCoordinator.generation, generation);
      expect(LedgerCoordinator.revision, revision + 1);
    },
  );

  test(
    'restore invalidates immediately, observer reads wait for reopen',
    () async {
      final before = LedgerCoordinator.generation;
      var observed = -1;
      var read = false;
      late Future<void> refresh;
      void onRestore() {
        observed = LedgerCoordinator.restored.value;
        refresh = LedgerCoordinator.run(() async {
          read = true;
        });
      }

      LedgerCoordinator.restored.addListener(onRestore);
      addTearDown(() => LedgerCoordinator.restored.removeListener(onRestore));
      await LedgerCoordinator.run(() async {
        LedgerCoordinator.didRestore();
        expect(observed, before + 1);
        await Future<void>.delayed(Duration.zero);
        expect(read, isFalse);
      });
      await refresh;
      expect(read, isTrue);
    },
  );

  group('shared repositories', () {
    late LedgerPerformanceFixture fixture;
    late OrderRepository orders;
    late InvoiceRepository invoices;
    late int orderId;

    setUp(() async {
      fixture = await LedgerPerformanceFixture.open();
      addTearDown(fixture.close);
      orders = OrderRepository(database: fixture.database);
      invoices = InvoiceRepository(database: fixture.database);
      orderId = await orders.create(
        const Order(imagePath: 'private.jpg', amount: 40),
      );
    });

    test(
      'manual transfers invalidate both invoices without touching retained orders',
      () async {
        final db = fixture.database;
        await db.execute('PRAGMA recursive_triggers = OFF');
        await AssistantSchema.install(db);
        final retained = await orders.create(const Order(amount: 25));
        final source = await invoices.create(
          const Invoice(),
          orderIds: [orderId],
        );
        final target = await invoices.create(
          const Invoice(),
          orderIds: [retained],
        );
        Future<int> version(String ref) async =>
            (await db.query(
                  'assistant_versions',
                  where: 'ref=?',
                  whereArgs: [ref],
                )).single['manual']
                as int;
        final beforeSource = await version('i$source');
        final beforeTarget = await version('i$target');
        final beforeOrder = await version('o$orderId');
        final beforeRetained = await version('o$retained');

        await invoices.updateOrderRelations(target, [
          retained,
          orderId,
          orderId,
        ]);
        expect(await orders.getInvoiceIdsForOrder(orderId), [target]);
        expect(await version('i$source'), greaterThan(beforeSource));
        expect(await version('i$target'), greaterThan(beforeTarget));
        expect(await version('o$orderId'), greaterThan(beforeOrder));
        expect(await version('o$retained'), beforeRetained);
      },
    );

    test('export sees one ledger while an invoice edit waits', () async {
      final invoiceId = await invoices.create(const Invoice(totalAmount: 36));
      final started = Completer<void>();
      final finish = Completer<void>();
      final export = LedgerCoordinator.run(() async {
        expect(await invoices.getOrderIdsForInvoice(invoiceId), isEmpty);
        started.complete();
        await finish.future;
        expect(await orders.getInvoiceIdsForOrder(orderId), isEmpty);
      });
      await started.future;
      final transfer = invoices.updateOrderRelations(invoiceId, [orderId]);
      finish.complete();
      await Future.wait([export, transfer]);
      expect(await orders.getInvoiceIdsForOrder(orderId), [invoiceId]);
    });

    test(
      'same-ID writes already waiting at restore cannot reach the new ledger',
      () async {
        final release = Completer<void>();
        final restore = LedgerCoordinator.run(() async {
          await release.future;
          LedgerCoordinator.didRestore();
        });
        final deletion = expectLater(
          orders.delete(orderId),
          throwsA(isA<LedgerChanged>()),
        );
        final clean = expectLater(
          CleanupService(
            database: fixture.database,
          ).deleteOrders(orderIds: {orderId}),
          throwsA(isA<LedgerChanged>()),
        );
        release.complete();
        await Future.wait([restore, deletion, clean]);
        expect(await orders.getById(orderId), isNotNull);
      },
    );

    test(
      'cleanup keeps ownership until post-commit attachment removal finishes',
      () async {
        final images = _BlockingImageService();
        final cleanup = CleanupService(
          database: fixture.database,
          imageService: images,
        );
        final deletion = cleanup.deleteOrders(orderIds: {orderId});
        await images.started.future;
        var reopened = false;
        final restore = LedgerCoordinator.run(() async => reopened = true);
        await Future<void>.delayed(Duration.zero);
        expect(reopened, isFalse);
        images.finish.complete();
        expect((await deletion).filesDeleted, 1);
        await restore;
        expect(await orders.getById(orderId), isNull);
      },
    );
  });
}

class _BlockingImageService extends ImageService {
  final started = Completer<void>();
  final finish = Completer<void>();

  @override
  Future<int> getImageSize(String imagePath) async => 1;

  @override
  Future<bool> deleteImage(String imagePath) async {
    started.complete();
    await finish.future;
    return true;
  }
}
