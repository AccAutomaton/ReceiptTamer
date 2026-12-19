import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:receipt_tamer/presentation/widgets/common/receipt_preview.dart';

void main() {
  testWidgets('原件保留单击查看、手势缩放和页面纵向滚动', (tester) async {
    final page = ScrollController();
    addTearDown(page.dispose);
    int opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: page,
            child: Column(
              children: [
                ReceiptPreview(
                  imagePath: 'assets/icon.png',
                  onOpen: () => opened++,
                ),
                const SizedBox(height: 1200),
              ],
            ),
          ),
        ),
      ),
    );
    final preview = find.byType(ReceiptPreview);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(opened, 1);
    await tester.drag(preview, const Offset(0, -110));
    await tester.pumpAndSettle();
    expect(page.offset, greaterThan(25));
    page.jumpTo(0);
    await tester.pumpAndSettle();
    final center = tester.getCenter(preview);
    final first = await tester.startGesture(center - const Offset(30, 0));
    final second = await tester.startGesture(center + const Offset(30, 0));
    await first.moveBy(const Offset(-20, 0));
    await second.moveBy(const Offset(20, 0));
    await tester.pump();
    await first.moveBy(const Offset(-50, 0));
    await second.moveBy(const Offset(50, 0));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(
      viewer.transformationController!.value.getMaxScaleOnAxis(),
      greaterThan(1.2),
    );
    final initialY = viewer.transformationController!.value.entry(1, 3);
    await tester.drag(preview, const Offset(0, -50));
    await tester.pumpAndSettle();
    expect(page.offset, 0);
    expect(
      viewer.transformationController!.value.entry(1, 3),
      lessThan(initialY),
    );
    expect(opened, 1);
  });
}
