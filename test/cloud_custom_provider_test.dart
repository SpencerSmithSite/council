import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:council/src/services/inference/cloud_backend.dart';
import 'package:council/src/services/inference/inference_backend.dart';
import 'package:council/src/services/inference/inference_provider.dart';
import 'package:council/src/services/inference/platform_llm_backend.dart';

/// The custom provider: any service that speaks OpenAI's chat completions API
/// (Maple AI, OpenRouter, LM Studio), at an address the reader enters.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CloudBackend custom(
    http.Client Function() client, {
    String base = 'https://enclave.example.ai/v1',
    String key = 'mk-1',
    String model = 'llama-3.3-70b',
  }) =>
      CloudBackend(
        provider: CloudProvider.custom,
        model: model,
        apiKey: key,
        baseUrl: base,
        client: client,
      );

  http.Client Function() replying(String body,
          {int status = 200, List<http.BaseRequest>? seen}) =>
      () => MockClient.streaming((request, bodyStream) async {
            seen?.add(request);
            return http.StreamedResponse(
                Stream.value(utf8.encode(body)), status);
          });

  group('addresses', () {
    const same = {
      'https://api.example.com/v1': 'https://api.example.com/v1',
      '  https://api.example.com/v1/ ': 'https://api.example.com/v1',
      'https://api.example.com/v1/chat/completions':
          'https://api.example.com/v1',
      'https://api.example.com/v1/chat/completions/':
          'https://api.example.com/v1',
      'http://localhost:8080/v1': 'http://localhost:8080/v1',
      'https://openrouter.ai/api/v1': 'https://openrouter.ai/api/v1',
    };
    for (final MapEntry(key: typed, value: root) in same.entries) {
      test('"$typed" is understood', () {
        expect(CloudProvider.customEndpoint(typed).toString(),
            '$root/chat/completions');
        expect(CloudProvider.customModelsUrl(typed).toString(), '$root/models');
      });
    }

    for (final typed in [
      '',
      'api.example.com/v1',
      'ftp://example.com',
      'https://',
      'not a url',
    ]) {
      test('"$typed" is refused', () {
        expect(CloudProvider.customEndpoint(typed), isNull);
      });
    }
  });

  test('the request is OpenAI-shaped, at the reader\'s address', () async {
    final seen = <http.BaseRequest>[];
    await custom(replying('', seen: seen))
        .generate(prompt: 'P', system: 'S')
        .drain<void>();
    final request = seen.single as http.Request;
    expect(request.url.toString(),
        'https://enclave.example.ai/v1/chat/completions');
    expect(request.headers['Authorization'], 'Bearer mk-1');
    expect(jsonDecode(request.body), {
      'model': 'llama-3.3-70b',
      'messages': [
        {'role': 'system', 'content': 'S'},
        {'role': 'user', 'content': 'P'},
      ],
      'stream': true,
    });
  });

  test('the key is optional', () async {
    final seen = <http.BaseRequest>[];
    final backend =
        custom(replying('', seen: seen), base: 'http://localhost:1234/v1', key: ' ');
    final status = await backend.checkStatus();
    expect(status.available, isTrue);
    expect(status.detail, 'Using localhost');
    await backend.generate(prompt: 'P').drain<void>();
    expect(seen.single.headers.containsKey('Authorization'), isFalse);
  });

  test('reasoning is removed from the answer', () async {
    const sse = 'data: {"choices":[{"delta":{"content":"<think>Hmm."}}]}\n'
        'data: {"choices":[{"delta":{"content":"</think>Grace"}}]}\n'
        'data: {"choices":[{"delta":{"content":" alone."}}]}\n'
        'data: [DONE]\n';
    final pieces = await custom(replying(sse)).generate(prompt: 'q').toList();
    expect(pieces.join().trim(), 'Grace alone.');
  });

  test('names, status and privacy wording', () async {
    final ready = custom(replying(''));
    expect(ready.name, 'enclave.example.ai');
    expect(ready.displayName, 'enclave.example.ai');
    expect(ready.isPrivate, isFalse);
    expect(ready.contextBudgetChars, 24000);
    expect((await ready.checkStatus()).detail,
        'Using your enclave.example.ai key');
    expect(
        ready.description,
        contains('sent to enclave.example.ai, where that provider\'s own '
            'privacy policy'));

    final noAddress = custom(replying(''), base: '');
    expect(noAddress.name, 'Your provider');
    final status = await noAddress.checkStatus();
    expect(status.available, isFalse);
    expect(status.detail,
        'No address for your OpenAI-compatible provider. Add one in Settings.');
    await expectLater(noAddress.generate(prompt: 'q'),
        emitsError(isA<InferenceException>()));

    final noModel = await custom(replying(''), model: '').checkStatus();
    expect(noModel.available, isFalse);
    expect(noModel.detail,
        'No model chosen for enclave.example.ai. Choose one in Settings.');
  });

  test('errors name the host', () async {
    final backend = custom(replying(
        '{"error":{"message":"Invalid API key"}}',
        status: 401));
    await expectLater(
        backend.generate(prompt: 'q'),
        emitsError(isA<InferenceException>().having((e) => e.message,
            'message', 'enclave.example.ai: Invalid API key')));
  });

  test('models are listed, sorted', () async {
    final seen = <http.BaseRequest>[];
    final backend = custom(replying(
        '{"object":"list","data":[{"id":"qwen3-32b"},{"id":"deepseek-r1"},'
        '{"object":"model"}]}',
        seen: seen));
    expect(await backend.listModels(), ['deepseek-r1', 'qwen3-32b']);
    expect(seen.single.method, 'GET');
    expect(seen.single.url.toString(), 'https://enclave.example.ai/v1/models');
    expect(seen.single.headers['Authorization'], 'Bearer mk-1');
  });

  test('model list failures are worded', () async {
    Future<String> failure(CloudBackend backend) async {
      try {
        await backend.listModels();
        return 'no failure';
      } on InferenceException catch (e) {
        return e.message;
      }
    }

    expect(await failure(custom(replying('', status: 401))),
        'enclave.example.ai rejected the API key. Check it in Settings.');
    expect(await failure(custom(replying('', status: 404))),
        startsWith('Nothing was found at that address.'));
    expect(await failure(custom(replying('<html></html>'))),
        startsWith('enclave.example.ai answered, but not with'));
    expect(
        await failure(custom(() => MockClient(
            (_) async => throw http.ClientException('refused')))),
        'Could not reach enclave.example.ai. Check the address and your '
        'connection.');
    expect(
        await custom(replying('', status: 500)).availableModels(), isEmpty);
  });

  group('settings', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PlatformLlmBackend.debugSetAvailability(const PlatformLlmAvailability(
          PlatformLlmState.notEligible, 'No.'));
    });
    tearDown(() => PlatformLlmBackend.debugSetAvailability(null));

    test('a key read before the address moved is not used after it', () async {
      final keys = {'api_key_custom': 'old-key'};
      Completer<void>? hold;
      final inference = InferenceProvider(
        readKey: (name) async {
          final key = keys[name];
          await hold?.future;
          return key;
        },
        writeKey: (name, value) async =>
            value == null ? keys.remove(name) : keys[name] = value,
      );
      await inference.load();
      await inference.setBackend('cloud');
      await inference.setCustomService(
          'https://old.example.com/v1', 'old-key');

      // The switch reads the old key, then waits; the address moves meanwhile.
      final held = hold = Completer<void>();
      final switching = inference.setCloudProvider(CloudProvider.custom);
      await pumpEventQueue();
      hold = null;
      final moving = inference.setCustomBaseUrl('https://new.example.com/v1');
      await pumpEventQueue();
      held.complete();
      await Future.wait([switching, moving]);

      final backend = inference.backend as CloudBackend;
      expect(backend.baseUrl, 'https://new.example.com/v1');
      expect(backend.apiKey, '');
    });

    test('a key is stored for the provider it was typed for', () async {
      final keys = <String, String>{};
      final inference = InferenceProvider(
        readKey: (name) async => keys[name],
        writeKey: (name, value) async =>
            value == null ? keys.remove(name) : keys[name] = value,
      );
      await inference.load();
      await inference.setCloudProvider(CloudProvider.gemini);
      // A key for a custom service needs one to be for.
      await expectLater(
          inference.setCloudKey('mine', provider: CloudProvider.custom),
          throwsStateError);
      await inference.setCustomBaseUrl('https://one.example.com/v1');
      await inference.setCloudKey('mine', provider: CloudProvider.custom);
      expect(keys, {'api_key_custom': 'https://one.example.com:443\nmine'});
      expect(inference.hasCloudKey, isFalse);
    });

    test('a custom service keeps its address and model across a switch',
        () async {
      final inference = InferenceProvider();
      await inference.load();
      await inference.setBackend('cloud');
      await inference.setCloudProvider(CloudProvider.custom);
      expect(inference.cloudModel, '');
      await inference.setCustomBaseUrl('  http://localhost:8080/v1 ');
      await inference.setCloudModel(' llama-3.3-70b ');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('cloud_custom_url'), 'http://localhost:8080/v1');
      expect(prefs.getString('cloud_custom_model'), 'llama-3.3-70b');

      await inference.setCloudProvider(CloudProvider.gemini);
      expect(inference.cloudModel, 'gemini-2.0-flash');
      await inference.setCloudProvider(CloudProvider.custom);
      expect(inference.cloudModel, 'llama-3.3-70b');

      final backend = inference.backend as CloudBackend;
      expect(backend.provider, CloudProvider.custom);
      expect(backend.baseUrl, 'http://localhost:8080/v1');
      expect(backend.model, 'llama-3.3-70b');

      // And after a relaunch.
      final again = InferenceProvider();
      await again.load();
      final restored = again.backend as CloudBackend;
      expect(restored.provider, CloudProvider.custom);
      expect(restored.baseUrl, 'http://localhost:8080/v1');
      expect(restored.model, 'llama-3.3-70b');
    });
  });
}
