import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:receipt_tamer/presentation/screens/settings/model_management_screen.dart';

void main() {
  testWidgets('模型管理直接显示本地模型和安装操作', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: ModelManagementScreen())),
    );
    await tester.pump();

    expect(find.text('选择适合你的录入方式'), findsNothing);
    expect(find.text('本地模型'), findsOneWidget);
    expect(find.text('安装'), findsOneWidget);
  });
}
