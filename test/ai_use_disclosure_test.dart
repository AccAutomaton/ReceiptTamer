import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/services/ai_use_disclosure_service.dart';
import 'package:receipt_tamer/presentation/utils/ai_use_disclosure.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('analysis chooser explains speed privacy and cost in place', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => showAiAnalysisChoiceDialog(context),
              child: const Text('选择方式'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('选择方式'));
    await tester.pumpAndSettle();

    expect(find.text('纯手工'), findsOneWidget);
    expect(find.text('本地模型'), findsOneWidget);
    expect(find.text('云端模型'), findsOneWidget);
    expect(find.textContaining('数据不离开设备'), findsOneWidget);
    expect(find.textContaining('首次下载和加载较慢'), findsOneWidget);
    expect(find.textContaining('可能产生服务商费用'), findsOneWidget);
  });

  testWidgets('单独确认传图，旧域名、另一连接和文字识别不共享授权', (tester) async {
    SharedPreferences.setMockInitialValues({
      'cloud_upload_consent_v1_api.deepseek.com': true,
    });
    final service = AiUseDisclosureService();
    const config = LlmBackendConfig(
      connectionId: 'a',
      backendType: LlmBackendType.openAiCompatible,
      cloud: OpenAiCompatibleConfig(
        endpoint: 'https://api.deepseek.com',
        modelName: 'deepseek-flash',
        isMultimodal: true,
      ),
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: _CloudConsentProbe(config: config)),
      ),
    );

    await tester.tap(find.text('开始上传'));
    await tester.pumpAndSettle();

    expect(find.text('首次云端上传确认'), findsOneWidget);
    expect(find.textContaining('api.deepseek.com'), findsOneWidget);
    expect(find.textContaining('订单图片'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('结果:false'), findsOneWidget);
    expect(await service.hasRecognitionConsent('a', image: true), isFalse);
    await tester.tap(find.text('开始上传'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认并上传'));
    await tester.pumpAndSettle();
    expect(find.text('结果:true'), findsOneWidget);

    await tester.tap(find.text('开始上传'));
    await tester.pumpAndSettle();
    expect(find.text('首次云端上传确认'), findsNothing);
    expect(await service.hasRecognitionConsent('a', image: true), isTrue);
    expect(await service.hasRecognitionConsent('a', image: false), isFalse);
    expect(await service.hasRecognitionConsent('b', image: true), isFalse);
    await service.revokeRecognitionConsent('a');
    expect(await service.hasRecognitionConsent('a', image: true), isFalse);
    expect(find.text('结果:true'), findsOneWidget);
  });
}

class _CloudConsentProbe extends StatefulWidget {
  const _CloudConsentProbe({required this.config});

  final LlmBackendConfig config;

  @override
  State<_CloudConsentProbe> createState() => _CloudConsentProbeState();
}

class _CloudConsentProbeState extends State<_CloudConsentProbe> {
  bool? _result;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        FilledButton(
          onPressed: () async {
            final result = await confirmCloudUploadIfNeeded(
              context,
              config: widget.config,
              content: CloudUploadContent.orderImage,
            );
            if (mounted) setState(() => _result = result);
          },
          child: const Text('开始上传'),
        ),
        Text('结果:${_result ?? '-'}'),
      ],
    );
  }
}
