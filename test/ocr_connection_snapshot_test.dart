import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/data/models/llm_backend.dart';
import 'package:receipt_tamer/data/models/ocr_result.dart';
import 'package:receipt_tamer/data/models/ocr_text_block.dart';
import 'package:receipt_tamer/data/services/ai_use_disclosure_service.dart';
import 'package:receipt_tamer/data/services/llm_config_service.dart';
import 'package:receipt_tamer/data/services/llm_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/deepseek_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DeepSeekFixture fixture;
  late LlmConfigService settings;
  late LlmService service;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    fixture = DeepSeekFixture();
    settings = LlmConfigService(adapter: fixture.adapter);
    service = LlmService(configService: settings);
  });

  Future<LlmBackendConfig> authorize(String key) async {
    final account = await fixture.adapter.connect(key);
    final config = await settings.load();
    await settings.save(
      config.copyWith(
        backendType: LlmBackendType.openAiCompatible,
        cloud: config.cloud.copyWith(isMultimodal: true),
      ),
    );
    final grants = AiUseDisclosureService();
    for (final image in [false, true]) {
      await grants.rememberRecognitionConsent(
        account.connectionId!,
        image: image,
      );
    }
    return settings.load();
  }

  Future<OcrResult> parseText(LlmBackendConfig approved) =>
      service.extractStructuredData(
        const OcrRawResult(
          success: true,
          textBlocks: [
            OcrTextBlock(text: '实付 31.50', boundingBox: [], confidence: 1),
          ],
        ),
        OcrType.order,
        approvedConfig: approved,
      );

  Future<OcrResult> parseImage(LlmBackendConfig approved) =>
      service.extractStructuredDataFromImage(
        imageBytes: Uint8List.fromList([1, 2, 3]),
        mimeType: 'image/jpeg',
        type: OcrType.invoice,
        approvedConfig: approved,
      );

  test(
    'a new connection with both grants cannot receive a pending form upload',
    () async {
      final first = await authorize('sk-first-test');
      final second = await authorize('sk-next-test');
      expect(first.connectionId, isNot(second.connectionId));
      final before = fixture.requests.length;
      expect((await parseText(first)).success, isFalse);
      expect((await parseImage(first)).success, isFalse);
      expect(fixture.requests, hasLength(before));
      expect((await parseText(second)).success, isTrue);
      expect(fixture.requests.last.body, contains('实付 31.50'));
    },
  );

  test(
    'local OCR and text-only consent cannot silently switch to cloud images',
    () async {
      const local = LlmBackendConfig(backendType: LlmBackendType.localMnn);
      await settings.save(local);
      final approved = await settings.load();
      final cloud = await authorize('sk-cloud-test');
      expect(cloud.cloud.isMultimodal, isTrue);
      final before = fixture.requests.length;
      expect((await parseText(approved)).success, isFalse);
      final textOnly = cloud.copyWith(
        cloud: cloud.cloud.copyWith(isMultimodal: false),
      );
      expect((await parseImage(textOnly)).success, isFalse);
      expect((await parseText(textOnly)).success, isFalse);
      expect(fixture.requests, hasLength(before));
    },
  );
}
