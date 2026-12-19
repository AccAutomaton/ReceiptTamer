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

  testWidgets('未配置识别时保留手工、本地和云端的操作选择', (tester) async {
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

    expect(find.text('手动填写').hitTestable(), findsOneWidget);
    expect(find.text('本机识别').hitTestable(), findsOneWidget);
    expect(find.text('云端识别').hitTestable(), findsOneWidget);
    expect(find.textContaining('授权后上传，可能收费'), findsOneWidget);
    await tester.tap(find.text('手动填写'));
    await tester.pumpAndSettle();
    expect(find.text('选择录入方式'), findsNothing);
  });

  testWidgets('小屏大字下云端录入与授权费用各占完整行，仍可选择', (tester) async {
    tester.view.physicalSize = const Size(320, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AiAnalysisChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.85)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                result = await showAiAnalysisChoiceDialog(context);
              },
              child: const Text('选择方式'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('选择方式'));
    await tester.pumpAndSettle();
    final cloud = find.text('云端识别');
    final cost = find.text('授权后上传，可能收费');
    expect(
      tester.getTopLeft(cost).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(cloud).dy),
    );
    expect(tester.getSize(cloud).height, lessThan(60));
    await tester.tap(cloud);
    await tester.pumpAndSettle();
    expect(result, AiAnalysisChoice.cloud);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自定义模型上传前明确显示所选服务地址与模型', (tester) async {
    const config = LlmBackendConfig(
      connectionId: 'other-service',
      backendType: LlmBackendType.openAiCompatible,
      cloud: OpenAiCompatibleConfig(
        endpoint: 'https://models.example.com/openai/v1',
        modelName: 'custom-vision',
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
    expect(find.textContaining(config.cloud.endpoint), findsOneWidget);
    expect(find.textContaining(config.cloud.modelName), findsOneWidget);
    expect(find.textContaining('deepseek.com'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      await AiUseDisclosureService().hasRecognitionConsent(
        'other-service',
        image: true,
      ),
      isFalse,
    );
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

    expect(find.text('确认云端上传'), findsOneWidget);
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
    expect(find.text('确认云端上传'), findsNothing);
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
