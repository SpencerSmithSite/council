import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:council/src/speech/cloud_speech_engine.dart';
import 'package:council/src/speech/speech_voice.dart';
import 'package:council/src/speech/wav_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _body(http.Request r) =>
    jsonDecode(r.body) as Map<String, dynamic>;

void main() {
  group('requests', () {
    test('Gemini asks for audio in the chosen voice', () {
      final r = CloudSpeechRequest.request(
          'In the beginning.', CloudVoiceProvider.gemini, 'Kore', 1.5, 'g');
      expect(r.url.toString(),
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash-tts:generateContent');
      expect(r.headers['x-goog-api-key'], 'g');
      final config = _body(r)['generationConfig'] as Map;
      expect(config['responseModalities'], ['AUDIO']);
      expect(
          config['speechConfig']['voiceConfig']['prebuiltVoiceConfig']
              ['voiceName'],
          'Kore');
      expect(CloudSpeechRequest.tempo(1.5, CloudVoiceProvider.gemini), 1.5);
    });

    test('Grok asks for WAV with its own speed', () {
      final r = CloudSpeechRequest.request(
          'Amen.', CloudVoiceProvider.xai, 'eve', 2, 'x');
      expect(r.url.toString(), 'https://api.x.ai/v1/tts');
      expect(r.headers['Authorization'], 'Bearer x');
      final body = _body(r);
      expect(body['voice_id'], 'eve');
      expect(body['speed'], 1.5);
      expect(body['output_format']['codec'], 'wav');
      expect(CloudSpeechRequest.tempo(2, CloudVoiceProvider.xai),
          closeTo(4 / 3, 1e-9));
    });

    test('ElevenLabs asks for raw PCM', () {
      final r = CloudSpeechRequest.request(
          'Selah.', CloudVoiceProvider.elevenlabs, 'abc123', 0.75, 'e');
      expect(r.url.toString(),
          'https://api.elevenlabs.io/v1/text-to-speech/abc123?output_format=pcm_24000');
      expect(r.headers['xi-api-key'], 'e');
      expect(_body(r)['model_id'], 'eleven_multilingual_v2');
      expect(_body(r)['voice_settings']['speed'], 0.75);
    });
  });

  group('audio', () {
    test('a WAV round-trips', () {
      final wav = wavBytes(Float32List.fromList([0, 0.5, -0.5, 1]), 24000);
      final (samples, rate) = readWav(wav)!;
      expect(rate, 24000);
      expect(samples, hasLength(4));
      expect(samples[1], closeTo(0.5, 0.001));
      expect(readWav(Uint8List.fromList(utf8.encode('not audio'))), isNull);
    });

    test('Gemini audio is read from WAV or raw PCM', () {
      Uint8List wrap(List<int> audio, String mime) =>
          Uint8List.fromList(utf8.encode(jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {
                      'inlineData': {
                        'mimeType': mime,
                        'data': base64Encode(audio),
                      }
                    }
                  ]
                }
              }
            ]
          })));
      final fromWav = CloudSpeechRequest.decode(
          wrap(wavBytes(Float32List.fromList([0.25, -0.25]), 24000),
              'audio/wav'),
          CloudVoiceProvider.gemini);
      expect(fromWav.$1, hasLength(2));
      final fromPcm = CloudSpeechRequest.decode(
          wrap([0x00, 0x40, 0x00, 0xC0], 'audio/L16;codec=pcm;rate=16000'),
          CloudVoiceProvider.gemini);
      expect(fromPcm.$2, 16000);
      expect(fromPcm.$1, [0.5, -0.5]);
      expect(
          () => CloudSpeechRequest.decode(
              Uint8List.fromList(utf8.encode('{}')), CloudVoiceProvider.gemini),
          throwsA(isA<CloudSpeechException>()));
    });

    test('an answer that is not sound is refused, not played', () {
      final page = Uint8List.fromList(utf8.encode('<html>Sign in</html>'));
      expect(() => CloudSpeechRequest.decode(page, CloudVoiceProvider.xai),
          throwsA(isA<CloudSpeechException>()));
      for (final rate in [1, 4000000000]) {
        expect(
            () => CloudSpeechRequest.decode(
                wavBytes(Float32List(4), rate), CloudVoiceProvider.xai),
            throwsA(isA<CloudSpeechException>()),
            reason: 'at $rate samples a second');
      }
    });

    test('refusals say what to do', () {
      final e = CloudSpeechRequest.failure(
          401,
          Uint8List.fromList(
              utf8.encode('{"error":{"message":"API key not valid"}}')),
          CloudVoiceProvider.gemini);
      expect(
          e.message, "Gemini didn't accept the API key. Check it in Settings.");
      final quota = CloudSpeechRequest.failure(
          429,
          Uint8List.fromList(utf8.encode('{"detail":{"message":"quota"}}')),
          CloudVoiceProvider.elevenlabs);
      expect(quota.message, contains('out of credit'));
      expect(quota.message, contains('quota'));
    });
  });

  test('voice ids name their provider', () {
    expect(CloudSpeechEngine.parse('cloud:elevenlabs:21m00'),
        (CloudVoiceProvider.elevenlabs, '21m00'));
    expect(CloudSpeechEngine.parse('cloud:openai:alloy'), isNull);
    expect(CloudSpeechEngine.parse('system:x'), isNull);
  });

  group('engine', () {
    late Directory cache;
    setUp(() => cache = Directory.systemTemp.createTempSync('cloud-cache'));
    tearDown(() => cache.deleteSync(recursive: true));

    test('offers voices only for providers with a key', () async {
      final keys = <String, String>{};
      final engine = CloudSpeechEngine(
        readKey: (a) async => keys[a],
        writeKey: (a, v) async => v == null ? keys.remove(a) : keys[a] = v,
        client: MockClient((_) async => http.Response('{}', 500)),
        cacheDirectory: () async => cache,
      );
      expect(await engine.voices(), isEmpty);
      keys['api_key_gemini'] = 'g';
      engine.keysChanged();
      final voices = await engine.voices();
      expect(voices, hasLength(30));
      expect(voices.every((v) => v.kind == SpeechVoiceKind.cloud), isTrue);
      expect(voices.firstWhere((v) => v.name == 'Kore').detail,
          'Gemini · Firm, female');
      await engine.setElevenLabsKey('  e-key ');
      expect(keys['api_key_elevenlabs'], 'e-key');
      expect(engine.hasKey(CloudVoiceProvider.elevenlabs), isTrue);
      await engine.setElevenLabsKey('');
      expect(keys.containsKey('api_key_elevenlabs'), isFalse);
    });

    test('ElevenLabs voices come from the account', () async {
      final engine = CloudSpeechEngine(
        readKey: (a) async => a == 'api_key_elevenlabs' ? 'e' : null,
        writeKey: (_, __) async {},
        client: MockClient((r) async {
          expect(r.url.path, '/v2/voices');
          expect(r.headers['xi-api-key'], 'e');
          return http.Response(
              jsonEncode({
                'voices': [
                  {
                    'voice_id': 'v2',
                    'name': 'Rachel - calm',
                    'labels': {'accent': 'american', 'gender': 'female'},
                  },
                  {'voice_id': 'v1', 'name': 'Adam', 'labels': {}},
                ]
              }),
              200);
        }),
        cacheDirectory: () async => cache,
      );
      final voices = await engine.voices();
      expect(voices.map((v) => v.name), ['Adam', 'Rachel']);
      expect(voices.last.id, 'cloud:elevenlabs:v2');
      expect(voices.last.detail, 'ElevenLabs · american, female');
    });

    test('a voice list that could not be fetched is asked for again', () async {
      var online = false;
      final engine = CloudSpeechEngine(
        readKey: (a) async => a == 'api_key_elevenlabs' ? 'e' : null,
        writeKey: (_, __) async {},
        client: MockClient((_) async => online
            ? http.Response(
                jsonEncode({
                  'voices': [
                    {'voice_id': 'v1', 'name': 'Adam', 'labels': {}},
                  ]
                }),
                200)
            : http.Response('', 503)),
        cacheDirectory: () async => cache,
      );
      expect(await engine.voices(), isEmpty);
      online = true;
      expect(await engine.voices(), hasLength(1));
    });

    test('a saved line that was cut short is fetched again', () async {
      const voice = SpeechVoice(
        id: 'cloud:xai:eve',
        name: 'Eve',
        detail: '',
        kind: SpeechVoiceKind.cloud,
        language: 'en-US',
      );
      final whole = wavBytes(Float32List(400), 24000);
      final saved =
          File('${cache.path}/${CloudSpeechEngine.cacheName('cloud:xai:eve|1.0|Amen.')}');
      saved.writeAsBytesSync(whole.sublist(0, 200));
      var fetched = 0;
      final engine = CloudSpeechEngine(
        readKey: (a) async => a == 'api_key_xai' ? 'x' : null,
        writeKey: (_, __) async {},
        client: MockClient((_) async {
          fetched++;
          return http.Response.bytes(whole, 200);
        }),
        cacheDirectory: () async => cache,
      );
      engine.prepare('Amen.', voice, 1);
      for (var i = 0; i < 100 && saved.lengthSync() != whole.length; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(fetched, 1);
      expect(saved.readAsBytesSync(), whole);
      expect(cache.listSync(), hasLength(1), reason: 'no part file left');
    });

    test('a line given up on ends its request', () async {
      const voice = SpeechVoice(
        id: 'cloud:xai:eve',
        name: 'Eve',
        detail: '',
        kind: SpeechVoiceKind.cloud,
        language: 'en-US',
      );
      final ended = Completer<void>();
      final engine = CloudSpeechEngine(
        readKey: (a) async => a == 'api_key_xai' ? 'x' : null,
        writeKey: (_, __) async {},
        // Never answers, and notes when it is told to stop.
        client: MockClient.streaming((request, _) {
          (request as http.Abortable).abortTrigger!.then(ended.complete);
          return Completer<http.StreamedResponse>().future;
        }),
        cacheDirectory: () async => cache,
        lineTimeout: const Duration(milliseconds: 50),
      );
      engine.prepare('Amen.', voice, 1);
      await ended.future.timeout(const Duration(seconds: 5));
    });

    test('the cache keeps the newest lines', () async {
      for (final (i, name) in ['old', 'middle', 'new'].indexed) {
        final f = File('${cache.path}/$name')
          ..writeAsBytesSync(List.filled(100, 0));
        f.setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch(i * 1000000));
      }
      await CloudSpeechEngine.trimCache(cache, limit: 250);
      final left = cache.listSync().map((e) => e.uri.pathSegments.last).toList()
        ..sort();
      expect(left, ['middle', 'new']);
    });
  });
}
