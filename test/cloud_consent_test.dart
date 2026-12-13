import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:council/src/services/inference/cloud_backend.dart';
import 'package:council/src/services/inference/cloud_consent.dart';
import 'package:council/src/services/inference/inference_backend.dart';

/// Who is asked about before a question leaves for someone else's AI, and how
/// the answer is kept. The screen half is in chat_streaming_test.dart.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  CloudBackend cloud(CloudProvider provider, {String baseUrl = ''}) =>
      CloudBackend(
        provider: provider,
        model: 'm',
        apiKey: 'k',
        baseUrl: baseUrl,
      );

  test('each built-in provider is named with the company behind it', () {
    final expected = {
      CloudProvider.anthropic: ('Claude', 'Anthropic'),
      CloudProvider.openai: ('ChatGPT', 'OpenAI'),
      CloudProvider.gemini: ('Gemini', 'Google'),
      CloudProvider.xai: ('Grok', 'xAI'),
    };
    for (final MapEntry(key: provider, value: (service, company))
        in expected.entries) {
      final request = cloudConsentRequestFor(cloud(provider))!;
      expect(request.service, service);
      expect(request.company, company);
      expect(request.key, 'cloud:${provider.id}');
      expect(request.title, 'Send your questions to $service?');
      expect(request.message, contains('sent to $company, the maker of'));
    }
  });

  test('backends on the device or the reader\'s own network are not asked '
      'about', () {
    expect(cloudConsentRequestFor(RetrievalOnlyBackend()), isNull);
    for (final address in [
      'http://localhost:1234/v1',
      '127.0.0.1:8080',
      'http://192.168.1.20:1234',
      'https://studio.local/v1',
      'http://10.0.0.5',
    ]) {
      expect(
          cloudConsentRequestFor(
              cloud(CloudProvider.custom, baseUrl: address)),
          isNull,
          reason: address);
    }
  });

  test('a custom service elsewhere is asked about by its host', () {
    final request = cloudConsentRequestFor(cloud(CloudProvider.custom,
        baseUrl: 'https://enclave.trymaple.ai/v1'))!;
    expect(request.service, 'enclave.trymaple.ai');
    expect(request.isCustom, isTrue);
    expect(request.key, 'server:enclave.trymaple.ai');
    expect(request.message, contains('the service you set up'));
  });

  test('an answer is kept per service', () async {
    final claude = cloudConsentRequestFor(cloud(CloudProvider.anthropic))!;
    final chatGPT = cloudConsentRequestFor(cloud(CloudProvider.openai))!;
    expect(await isCloudConsentGiven(claude), isFalse);

    await giveCloudConsent(claude);
    await giveCloudConsent(claude);
    expect(await isCloudConsentGiven(claude), isTrue);
    expect(await isCloudConsentGiven(chatGPT), isFalse,
        reason: 'saying yes to one provider says nothing about another');

    await giveCloudConsent(chatGPT);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(cloudConsentKey), 'cloud:anthropic\ncloud:openai');
  });
}
