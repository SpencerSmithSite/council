import 'dart:async';
import 'dart:convert';

import 'package:council/src/screens/ai_backend_screen.dart';
import 'package:council/src/services/inference/cloud_backend.dart';
import 'package:council/src/services/inference/inference_provider.dart';
import 'package:council/src/services/inference/platform_llm_backend.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// A key goes to the service it was entered for and to no other, saved or
/// still being typed.
void main() {
  setUp(() {
    PlatformLlmBackend.debugSetAvailability(const PlatformLlmAvailability(
        PlatformLlmState.notEligible, 'No.'));
  });
  tearDown(() => PlatformLlmBackend.debugSetAvailability(null));

  const home = 'https://one.example.com/v1';

  /// Every request made, as the server and the key it was sent.
  late List<(String, String?)> sent;
  late Map<String, String> keys;
  Future<void> Function()? beforeAnswer;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<InferenceProvider> run(
    WidgetTester tester,
    Future<void> Function(InferenceProvider inference) body, {
    CloudProvider provider = CloudProvider.openai,
    String address = home,
  }) async {
    sent = [];
    beforeAnswer = null;
    SharedPreferences.setMockInitialValues({
      'inference_backend': 'cloud',
      'cloud_provider': provider.id,
      'cloud_custom_url': address,
      'cloud_custom_model': 'chosen',
    });
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final inference = InferenceProvider(
      readKey: (name) async => keys[name],
      writeKey: (name, value) async =>
          value == null ? keys.remove(name) : keys[name] = value,
    );
    await http.runWithClient(
      () async {
        await tester.runAsync(inference.load);
        await tester.pumpWidget(ChangeNotifierProvider<InferenceProvider>.value(
          value: inference,
          child: const MaterialApp(home: AiBackendScreen()),
        ));
        await settle(tester);
        await body(inference);
        await settle(tester);
      },
      () => MockClient((request) async {
        sent.add((request.url.host, request.headers['authorization']));
        await beforeAnswer?.call();
        return http.Response(
            jsonEncode({
              'data': [
                {'id': 'chosen'},
                {'id': 'other'},
              ]
            }),
            200);
      }),
    );
    return inference;
  }

  setUp(() => keys = {});

  Finder keyField() => find.byWidgetPredicate((w) =>
      w is TextField && (w.decoration?.labelText ?? '')
          .toLowerCase()
          .contains('key'));
  Finder field(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label);
  const testButton = 'Refresh models';

  testWidgets('a key being typed for one provider is not sent to the next',
      (tester) async {
    await run(tester, (inference) async {
      await tester.enterText(keyField(), 'openai-secret');
      await tester.tap(find.text('Custom'));
      await settle(tester);

      expect(sent, isNotEmpty, reason: 'the custom service is asked');
      expect(sent.map((s) => s.$2), everyElement(isNull));
      expect(tester.widget<TextField>(keyField()).controller!.text, isEmpty);
    });
  });

  testWidgets('a key typed for one address is not sent to another',
      (tester) async {
    await run(tester, provider: CloudProvider.custom, (inference) async {
      await tester.enterText(keyField(), 'one-secret');
      await tester.enterText(field('Address'), 'https://two.example.com/v1');
      sent.clear();
      await tester.tap(find.text(testButton));
      await settle(tester);
      expect(sent, isEmpty);
      expect(find.textContaining('was for the address before'), findsOneWidget);

      // Typed again, for the address now on screen, it is used.
      await tester.enterText(keyField(), 'two-secret');
      await tester.tap(find.text(testButton));
      await settle(tester);
      expect(sent, contains(('two.example.com', 'Bearer two-secret')));
    });
  });

  testWidgets('opening the screen sends only the saved key, to its address',
      (tester) async {
    keys = {'api_key_custom': 'saved'};
    await run(tester, provider: CloudProvider.custom, (inference) async {
      expect(sent.toSet(), {('one.example.com', 'Bearer saved')});
    });
  });

  testWidgets('a test that ends after moving on changes nothing',
      (tester) async {
    await run(tester, provider: CloudProvider.custom, (inference) async {
      final hold = Completer<void>();
      beforeAnswer = () => hold.future;
      await tester.tap(find.text(testButton));
      await tester.pump();
      await tester.tap(find.text('ChatGPT'));
      await tester.pump();
      hold.complete();
      await settle(tester);
      expect(inference.cloudProvider, CloudProvider.openai);
      expect(inference.cloudModel, CloudProvider.openai.defaultModel);
      expect(inference.customModel, 'chosen');
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  testWidgets('a custom key is not saved without an address', (tester) async {
    await run(tester, provider: CloudProvider.custom, address: '',
        (inference) async {
      await tester.enterText(keyField(), 'for-nowhere');
      await tester.tap(find.text('Save key'));
      await settle(tester);
      expect(keys, isEmpty);
      expect(find.textContaining('Enter an address starting'), findsOneWidget);
    });
  });

  testWidgets('a key and the address it is for are saved together',
      (tester) async {
    keys = {'api_key_custom': 'one'};
    final inference =
        await run(tester, provider: CloudProvider.custom, (inference) async {
      await tester.enterText(field('Address'), 'https://two.example.com/v1');
      await tester.enterText(keyField(), 'two');
      await tester.tap(find.text('Save key'));
      await settle(tester);
    });
    expect(keys, {'api_key_custom': 'https://two.example.com:443\ntwo'});
    final backend = inference.backend as CloudBackend;
    expect((backend.baseUrl, backend.apiKey),
        ('https://two.example.com/v1', 'two'));
    expect(sent.where((s) => s.$1.startsWith('two')).map((s) => s.$2),
        everyElement('Bearer two'));
  });

  test('a saved key with no address does not go to the first one entered',
      () async {
    SharedPreferences.setMockInitialValues(
        {'inference_backend': 'cloud', 'cloud_provider': 'custom'});
    keys = {'api_key_custom': 'unknown'};
    final inference = InferenceProvider(
      readKey: (name) async => keys[name],
      writeKey: (name, value) async =>
          value == null ? keys.remove(name) : keys[name] = value,
    );
    await inference.load();
    expect(await inference.setCustomBaseUrl(home), isTrue);
    expect(keys, isEmpty);
    expect((inference.backend as CloudBackend).apiKey, '');
  });

  /// The provider as it is after closing and opening the app, reading what is
  /// really stored.
  Future<CloudBackend> reopened() async {
    SharedPreferences.resetStatic();
    final inference = InferenceProvider(
      readKey: (name) async => keys[name],
      writeKey: (name, value) async =>
          value == null ? keys.remove(name) : keys[name] = value,
    );
    await inference.load();
    return inference.backend as CloudBackend;
  }

  for (final throws in [false, true]) {
    test(
        'an address that is not saved does not leave its key for the old one, '
        '${throws ? 'the store throwing' : 'the store refusing'}', () async {
      final store = _FailingStore({
        'flutter.inference_backend': 'cloud',
        'flutter.cloud_provider': 'custom',
        'flutter.cloud_custom_url': home,
      }, throws: throws);
      SharedPreferencesStorePlatform.instance = store;
      SharedPreferences.resetStatic();
      addTearDown(SharedPreferences.resetStatic);
      keys = {};
      final inference = InferenceProvider(
        readKey: (name) async => keys[name],
        writeKey: (name, value) async =>
            value == null ? keys.remove(name) : keys[name] = value,
      );
      await inference.load();
      await inference.setCustomService(home, 'one');
      expect((await reopened()).apiKey, 'one');

      store.failing = 'flutter.cloud_custom_url';
      const next = 'https://two.example.com/v1';
      await expectLater(
          inference.setCustomService(next, 'two'), throwsStateError);
      await expectLater(inference.setCustomBaseUrl(next), throwsStateError);
      for (final backend in [
        inference.backend as CloudBackend,
        await reopened(),
      ]) {
        expect(backend.baseUrl, home);
        expect(backend.apiKey, isNot('two'));
      }

      // And once the store works again.
      store.failing = null;
      await inference.setCustomService(next, 'two');
      final after = await reopened();
      expect((after.baseUrl, after.apiKey), (next, 'two'));
    });
  }

  test('a key is not used at an address it was not entered for', () async {
    // As an address restored from an earlier backup leaves it.
    keys = {'api_key_custom': 'https://two.example.com:443\ntwo'};
    for (final (address, key) in [
      ('https://two.example.com/other', 'two'),
      (home, ''),
      ('http://two.example.com/v1', ''),
      ('https://two.example.com:8443/v1', ''),
      ('', ''),
    ]) {
      SharedPreferences.setMockInitialValues({
        'inference_backend': 'cloud',
        'cloud_provider': 'custom',
        'cloud_custom_url': address,
      });
      expect((await reopened()).apiKey, key, reason: address);
    }
  });

  test('a key saved alone is kept to the address it was used with', () async {
    SharedPreferences.setMockInitialValues({
      'inference_backend': 'cloud',
      'cloud_provider': 'custom',
      'cloud_custom_url': home,
    });
    keys = {'api_key_custom': 'one'};
    expect((await reopened()).apiKey, 'one');
    expect(keys, {'api_key_custom': 'https://one.example.com:443\none'});
  });

  test('a service needing no key works where keys cannot be stored', () async {
    SharedPreferences.setMockInitialValues(
        {'inference_backend': 'cloud', 'cloud_provider': 'custom'});
    var broken = true;
    keys = {'api_key_custom': 'unknown'};
    InferenceProvider open() => InferenceProvider(
          readKey: (name) async =>
              broken ? throw StateError('locked') : keys[name],
          writeKey: (name, value) async => broken
              ? throw StateError('locked')
              : value == null
                  ? keys.remove(name)
                  : keys[name] = value,
        );
    final inference = open();
    await inference.load();
    expect(await inference.setCustomBaseUrl(home), isFalse);
    expect(inference.customBaseUrl, home);

    // The store answers again, holding a key nobody entered for this address.
    broken = false;
    final again = open();
    await again.load();
    expect((again.backend as CloudBackend).apiKey, '');
    await again.setCustomService(home, 'mine');
    final last = open();
    await last.load();
    expect((last.backend as CloudBackend).apiKey, 'mine');
  });
}

/// A store that won't keep the value named [failing].
class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore(super.data, {required this.throws}) : super.withData();

  final bool throws;
  String? failing;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key != failing) return super.setValue(valueType, key, value);
    if (throws) throw Exception('disk full');
    return false;
  }
}
