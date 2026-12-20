import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/router/app_router.dart';

void main() {
  testWidgets('无效单据链接不会打开残缺的关联、编辑或导出，也不显示原始地址', (tester) async {
    final container = ProviderContainer.test();
    final router = container.read(routerProvider)..go('/orders/not-a-number');
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    for (final (path, message) in const [
      ('/orders/not-a-number', '订单链接无效'),
      ('/orders/0/edit', '订单链接无效'),
      ('/invoices/-1', '发票链接无效'),
      ('/invoices/x/edit', '发票链接无效'),
      ('/invoices/select', '订单链接无效'),
      ('/orders/select?selectedIds=8,x', '订单链接无效'),
      ('/orders/select?excludeInvoiceId=-1', '发票链接无效'),
      ('/invoices/new?orderIds=1,invalid,2', '订单链接无效'),
      ('/export/options?invoiceIds=4,0&orderIds=1', '报销选择无效'),
      ('/export/options?orderIds=&invoiceIds=1', '报销选择无效'),
      ('/unknown?source=private-file', '页面未找到'),
    ]) {
      router.go(path);
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget, reason: path);
      expect(find.text('返回首页'), findsOneWidget);
      expect(find.textContaining('private-file'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });
}
