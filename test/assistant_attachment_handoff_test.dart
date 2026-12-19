import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receipt_tamer/application/assistant/assistant_attachment.dart';
import 'package:receipt_tamer/data/repositories/invoice_repository.dart';
import 'package:receipt_tamer/data/repositories/order_repository.dart';
import 'package:receipt_tamer/data/services/share_handler_service.dart';
import 'package:receipt_tamer/presentation/providers/invoice_provider.dart';
import 'package:receipt_tamer/presentation/providers/order_provider.dart';
import 'package:receipt_tamer/presentation/screens/invoices/invoice_edit_screen.dart';
import 'package:receipt_tamer/presentation/screens/orders/order_edit_screen.dart';
import 'package:receipt_tamer/router/app_router.dart';

class _Orders extends OrderRepository {
  @override
  Future<List<Map<String, dynamic>>> getShopNamesWithCount() async => const [];
}

class _Invoices extends InvoiceRepository {
  @override
  Future<List<Map<String, dynamic>>> getSellerNamesWithCount() async =>
      const [];
}

void main() {
  testWidgets('助手转入手工表单时不把附件路径写进 URL，也不占用系统分享待办', (tester) async {
    const shared = SharedMediaItem(
      path: '/inbox/原样 %20 & #1.png',
      type: SharedMediaType.image,
    );
    final queue = ShareHandlerService()..enqueueSharedMedia([shared]);
    addTearDown(queue.clearPendingSharedMedia);

    final container = ProviderContainer.test(
      overrides: [
        orderRepositoryProvider.overrideWithValue(_Orders()),
        invoiceRepositoryProvider.overrideWithValue(_Invoices()),
      ],
    );
    const order = AssistantAttachment('/cache/午餐 %23 & 33.png');
    const invoice = AssistantAttachment('/cache/票 #1.pdf');
    final router = container.read(routerProvider)
      ..go('/orders/new', extra: order);
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    final orderForm = tester.widget<OrderEditScreen>(
      find.byType(OrderEditScreen),
    );
    expect(orderForm.initialImagePath, order.path);
    expect(orderForm.fromAssistant, isTrue);
    expect(router.state.uri.queryParameters, isEmpty);

    router.go('/invoices/new', extra: invoice);
    await tester.pumpAndSettle();
    final invoiceForm = tester.widget<InvoiceEditScreen>(
      find.byType(InvoiceEditScreen),
    );
    expect(invoiceForm.initialFilePath, invoice.path);
    expect(invoiceForm.fromAssistant, isTrue);
    expect(router.state.uri.queryParameters, isEmpty);
    expect(queue.pendingSharedMedia, [shared]);

    router.go(
      Uri(
        path: '/orders/new',
        queryParameters: {'sharedPath': shared.path, 'remainingCount': '2'},
      ).toString(),
    );
    await tester.pumpAndSettle();
    final sharedForm = tester.widget<OrderEditScreen>(
      find.byType(OrderEditScreen),
    );
    expect(sharedForm.initialImagePath, shared.path);
    expect(sharedForm.fromAssistant, isFalse);
    expect(sharedForm.remainingSharedCount, 2);
    router.go('/invoices/new', extra: shared);
    await tester.pumpAndSettle();
    final sharedInvoice = tester.widget<InvoiceEditScreen>(
      find.byType(InvoiceEditScreen),
    );
    expect(sharedInvoice.initialFilePath, shared.path);
    expect(sharedInvoice.fromAssistant, isFalse);
    expect(router.state.uri.queryParameters, isEmpty);
  });
}
