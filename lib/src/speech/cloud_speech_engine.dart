import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/inference/cloud_consent.dart';
import 'speech_voice.dart';
import 'wav_player.dart';

/// A provider of cloud voices. Gemini and Grok use the keys saved for
/// answers in Settings › AI; ElevenLabs has its own. The native app has the
/// same (`CloudSpeechEngine` in CouncilCore).
///
/// OpenAI's speech endpoint isn't offered: OpenAI has deprecated its
/// text-to-speech models and the endpoint shuts down on 6 January 2027.
enum CloudVoiceProvider {
  gemini('Gemini', 'api_key_gemini', null),
  xai('Grok', 'api_key_xai', (0.7, 1.5)),
  elevenlabs('ElevenLabs', 'api_key_elevenlabs', (0.7, 1.2));

  const CloudVoiceProvider(this.label, this.account, this.speedRange);

  final String label;

  /// The secure-storage key its API key is under (Gemini's and Grok's are
  /// the answers backend's own).
  final String account;

  /// The provider's own pace control, where it has one.
  final (double, double)? speedRange;

  /// What the reader is asked before the first line is sent to it.
  CloudConsentRequest get consent => VoiceConsentRequest(
        service: label,
        company: switch (this) {
          gemini => 'Google',
          xai => 'xAI',
          elevenlabs => 'ElevenLabs',
        },
        key: 'voice:$name',
      );

  /// The provider whose voice [id] names, or null for a voice of the device's.
  static CloudVoiceProvider? ofVoice(String id) {
    final parts = id.split(':');
    return parts.length > 2 && parts.first == 'cloud' ? byName(parts[1]) : null;
  }

  static CloudVoiceProvider? byName(String name) =>
      values.where((v) => v.name == name).firstOrNull;
}

/// One request for one line, and what came back. Pure, for tests.
class CloudSpeechRequest {
  static const geminiModel = 'gemini-3.8-flash-tts';
  static const elevenLabsModel = 'eleven_multilingual_v2';
  static const sampleRate = 24000;

  /// Gemini's prebuilt voices with Google's one-word descriptions.
  static const geminiVoices = <(String, String, String)>[
    ('Achernar', 'Soft', 'female'),
    ('Achird', 'Friendly', 'male'),
    ('Algenib', 'Gravelly', 'male'),
    ('Algieba', 'Smooth', 'male'),
    ('Alnilam', 'Firm', 'male'),
    ('Aoede', 'Breezy', 'female'),
    ('Autonoe', 'Bright', 'female'),
    ('Callirrhoe', 'Easy-going', 'female'),
    ('Charon', 'Informative', 'male'),
    ('Despina', 'Smooth', 'female'),
    ('Enceladus', 'Breathy', 'male'),
    ('Erinome', 'Clear', 'female'),
    ('Fenrir', 'Excitable', 'male'),
    ('Gacrux', 'Mature', 'female'),
    ('Iapetus', 'Clear', 'male'),
    ('Kore', 'Firm', 'female'),
    ('Laomedeia', 'Upbeat', 'female'),
    ('Leda', 'Youthful', 'female'),
    ('Orus', 'Firm', 'male'),
    ('Puck', 'Upbeat', 'male'),
    ('Pulcherrima', 'Forward', 'female'),
    ('Rasalgethi', 'Informative', 'male'),
    ('Sadachbia', 'Lively', 'male'),
    ('Sadaltager', 'Knowledgeable', 'male'),
    ('Schedar', 'Even', 'male'),
    ('Sulafat', 'Warm', 'female'),
    ('Umbriel', 'Easy-going', 'male'),
    ('Vindemiatrix', 'Gentle', 'female'),
    ('Zephyr', 'Bright', 'female'),
    ('Zubenelgenubi', 'Casual', 'male'),
  ];

  /// Grok's voices, for when its list can't be fetched.
  static const xaiVoices = [
    'Eve', 'Ara', 'Rex', 'Sal', 'Leo', 'Atlas', 'Luna', 'Orion', 'Celeste', //
    'Helix',
  ];

  /// The provider's own speed for [rate], if it has a control.
  static double? providerSpeed(double rate, CloudVoiceProvider provider) {
    final range = provider.speedRange;
    if (range == null) return null;
    return rate.clamp(range.$1, range.$2);
  }

  /// What playback adds on top of [providerSpeed].
  static double tempo(double rate, CloudVoiceProvider provider) =>
      rate / (providerSpeed(rate, provider) ?? 1);

  static http.Request request(String text, CloudVoiceProvider provider,
      String voice, double rate, String key) {
    final speed = providerSpeed(rate, provider);
    final http.Request request;
    final Map<String, Object?> body;
    switch (provider) {
      case CloudVoiceProvider.gemini:
        request = http.Request(
            'POST',
            Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/'
                '$geminiModel:generateContent'));
        request.headers['x-goog-api-key'] = key;
        body = {
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': text}
              ],
            }
          ],
          'generationConfig': {
            'responseModalities': ['AUDIO'],
            'speechConfig': {
              'voiceConfig': {
                'prebuiltVoiceConfig': {'voiceName': voice}
              },
              'languageCode': 'en-US',
            },
          },
        };
      case CloudVoiceProvider.xai:
        request = http.Request('POST', Uri.parse('https://api.x.ai/v1/tts'));
        request.headers['Authorization'] = 'Bearer $key';
        body = {
          'text': text,
          'language': 'en',
          'voice_id': voice,
          'speed': speed ?? 1,
          'output_format': {'codec': 'wav', 'sample_rate': sampleRate},
        };
      case CloudVoiceProvider.elevenlabs:
        request = http.Request(
            'POST',
            Uri.parse('https://api.elevenlabs.io/v1/text-to-speech/'
                '${Uri.encodeComponent(voice)}?output_format=pcm_$sampleRate'));
        request.headers['xi-api-key'] = key;
        body = {
          'text': text,
          'model_id': elevenLabsModel,
          'voice_settings': {'speed': speed ?? 1},
        };
    }
    request.headers['Content-Type'] = 'application/json';
    request.body = jsonEncode(body);
    return request;
  }

  /// The samples in a successful response.
  static (Float32List, int) decode(
      Uint8List data, CloudVoiceProvider provider) {
    switch (provider) {
      case CloudVoiceProvider.gemini:
        Map? inline;
        try {
          final json = jsonDecode(utf8.decode(data)) as Map;
          final parts = ((json['candidates'] as List).first as Map)['content']
              ['parts'] as List;
          inline = parts
              .whereType<Map>()
              .map((part) => part['inlineData'])
              .whereType<Map>()
              .firstOrNull;
        } catch (_) {}
        final encoded = inline?['data'];
        if (encoded is! String) throw CloudSpeechException.noAudio(provider);
        final Uint8List audio;
        try {
          audio = base64Decode(encoded);
        } on FormatException {
          throw CloudSpeechException.noAudio(provider);
        }
        final wav = readWav(audio);
        if (wav != null) return _playable(wav, provider);
        // Raw L16; its rate is in the MIME type.
        final mime = inline?['mimeType']?.toString() ?? '';
        final rate = RegExp(r'rate=([0-9]+)').firstMatch(mime)?.group(1);
        return _playable((
          pcm16Samples(audio),
          rate == null ? sampleRate : int.tryParse(rate) ?? 0,
        ), provider);
      case CloudVoiceProvider.xai:
        // A WAV is what was asked for. Anything else read as sound is noise.
        final wav = readWav(data);
        if (wav == null) throw CloudSpeechException.noAudio(provider);
        return _playable(wav, provider);
      case CloudVoiceProvider.elevenlabs:
        return (pcm16Samples(data), sampleRate);
    }
  }

  /// [audio], if its sample rate is one speech comes in. A rate far outside
  /// that is a damaged answer, and the silence added after each line is
  /// measured by it.
  static (Float32List, int) _playable(
      (Float32List, int) audio, CloudVoiceProvider provider) {
    if (audio.$2 < 8000 || audio.$2 > 96000) {
      throw CloudSpeechException.noAudio(provider);
    }
    return audio;
  }

  /// A reader-facing reason for a refusal.
  static CloudSpeechException failure(
      int status, Uint8List body, CloudVoiceProvider provider) {
    String? message;
    try {
      final json = jsonDecode(utf8.decode(body));
      if (json is Map) {
        final error = json['error'] ?? json['detail'];
        message =
            error is Map ? error['message']?.toString() : error?.toString();
      }
    } catch (_) {}
    return CloudSpeechException.refused(provider, status, message);
  }
}

class CloudSpeechException implements Exception {
  CloudSpeechException.noKey(CloudVoiceProvider provider)
      : message = '${provider.label} voices need an API key. Add one in '
            'Settings.';

  CloudSpeechException.noAudio(CloudVoiceProvider provider)
      : message = '${provider.label} sent no audio. Try again, or choose '
            'another voice.';

  CloudSpeechException.noAnswer(CloudVoiceProvider provider)
      : message = "${provider.label} didn't answer in time. Check your "
            'connection and try again.';

  CloudSpeechException.refused(
      CloudVoiceProvider provider, int status, String? detail)
      : message = switch (status) {
          401 || 403 => "${provider.label} didn't accept the API key. Check "
              'it in Settings.',
          402 || 429 => '${provider.label} refused for now: the account is out '
              'of credit or over its limit.${detail == null ? '' : ' ($detail)'}',
          _ => "${provider.label} couldn't read this ($status)."
              '${detail == null ? '' : ' $detail'}',
        };

  final String message;

  @override
  String toString() => message;
}

/// The cloud voices: each provider the reader has a key for.
///
/// The line after the one playing is fetched while it plays. Every line
/// heard is kept in a cache on disk (up to [cacheLimitBytes]), so a passage
/// heard twice is paid for once.
class CloudSpeechEngine extends SpeechEngine with ChangeNotifier {
  CloudSpeechEngine({
    Future<String?> Function(String account)? readKey,
    Future<void> Function(String account, String? value)? writeKey,
    http.Client? client,
    Future<Directory?> Function()? cacheDirectory,
    @visibleForTesting this.lineTimeout = const Duration(seconds: 90),
  })  : _readKey = readKey ?? _secureRead,
        _writeKey = writeKey ?? _secureWrite,
        _client = client ?? http.Client(),
        _cacheDirectory = cacheDirectory ?? _defaultCache;

  static const _prefix = 'cloud:';
  static const cacheLimitBytes = 300000000;

  /// How long a provider may take over a line before it is given up, and how
  /// long over its list of voices, which reading waits for.
  final Duration lineTimeout;
  static const listTimeout = Duration(seconds: 15);

  /// Far more than a line of speech comes to, even as JSON.
  static const responseLimitBytes = 64 * 1024 * 1024;

  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static Future<String?> _secureRead(String account) async {
    try {
      return await _secure.read(key: account);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _secureWrite(String account, String? value) =>
      value == null
          ? _secure.delete(key: account)
          : _secure.write(key: account, value: value);

  static Future<Directory?> _defaultCache() async {
    try {
      return Directory(
          p.join((await getApplicationCacheDirectory()).path, 'ReadAloud'));
    } catch (_) {
      return null;
    }
  }

  final Future<String?> Function(String) _readKey;
  final Future<void> Function(String, String?) _writeKey;
  final http.Client _client;
  final Future<Directory?> Function() _cacheDirectory;

  final _player = WavPlayer();
  final _lines = <(String, Future<(Float32List, int)>)>[];
  final _listed = <CloudVoiceProvider, List<SpeechVoice>>{};
  final _keys = <CloudVoiceProvider, String>{};
  int _speakToken = 0;

  /// Whether a key is saved for [provider], as last read.
  bool hasKey(CloudVoiceProvider provider) =>
      (_keys[provider] ?? '').isNotEmpty;

  Future<String> _key(CloudVoiceProvider provider) async =>
      _keys[provider] = (await _readKey(provider.account))?.trim() ?? '';

  /// Saves the ElevenLabs key (trimmed; empty removes it).
  Future<void> setElevenLabsKey(String key) async {
    final trimmed = key.trim();
    await _writeKey(CloudVoiceProvider.elevenlabs.account,
        trimmed.isEmpty ? null : trimmed);
    _listed.remove(CloudVoiceProvider.elevenlabs);
    await _key(CloudVoiceProvider.elevenlabs);
    notifyListeners();
  }

  /// Call when a shared key may have changed in Settings › AI.
  void keysChanged() => _listed.clear();

  // ---------------------------------------------------------- SpeechEngine

  @override
  Future<List<SpeechVoice>> voices() async {
    final all = <SpeechVoice>[];
    for (final provider in CloudVoiceProvider.values) {
      if ((await _key(provider)).isEmpty) continue;
      final listed = _listed[provider];
      if (listed != null) {
        all.addAll(listed);
        continue;
      }
      final (voices, complete) = await _list(provider);
      // A list that couldn't be fetched is asked for again next time.
      if (complete) _listed[provider] = voices;
      all.addAll(voices);
    }
    notifyListeners();
    return all;
  }

  @override
  bool owns(SpeechVoice voice) => voice.id.startsWith(_prefix);

  @override
  void prepare(String text, SpeechVoice voice, double rate) {
    _line(text, voice, rate);
  }

  @override
  Future<void> speak(String text, SpeechVoice voice, double rate) async {
    final token = _speakToken;
    final parsed = parse(voice.id);
    final line = _line(text, voice, rate);
    if (parsed == null || line == null) {
      throw CloudSpeechException.noAudio(CloudVoiceProvider.gemini);
    }
    final (samples, sampleRate) = await line;
    if (token != _speakToken) return;
    await _player.play(
      wavBytes(samples, sampleRate, trailingSilence: WavPlayer.pause),
      CloudSpeechRequest.tempo(rate, parsed.$1),
    );
  }

  @override
  Future<void> stop() async {
    _speakToken++;
    await _player.stop();
  }

  /// [provider]'s voices, and whether that is its own answer rather than what
  /// can be offered without one.
  Future<(List<SpeechVoice>, bool)> _list(CloudVoiceProvider provider) async {
    SpeechVoice voice(String id, String name, String detail) => SpeechVoice(
          id: '$_prefix${provider.name}:$id',
          name: name,
          detail: '${provider.label} · $detail',
          kind: SpeechVoiceKind.cloud,
          language: 'en-US',
        );
    switch (provider) {
      case CloudVoiceProvider.gemini:
        return ([
          for (final (name, style, gender) in CloudSpeechRequest.geminiVoices)
            voice(name, name, '$style, $gender'),
        ], true);
      case CloudVoiceProvider.xai:
        try {
          final response = await _client.get(
              Uri.parse('https://api.x.ai/v1/tts/voices'),
              headers: {
                'Authorization': 'Bearer ${_keys[provider]}'
              }).timeout(listTimeout);
          if (response.statusCode == 200) {
            final voices = (jsonDecode(response.body) as Map)['voices'] as List;
            final english = [
              for (final entry in voices.whereType<Map>())
                if (entry['voice_id'] is String &&
                    entry['name'] is String &&
                    (entry['language'] == null ||
                        entry['language'].toString().startsWith('en')))
                  voice(entry['voice_id'] as String, entry['name'] as String,
                      'English'),
            ];
            if (english.isNotEmpty) return (english, true);
          }
        } catch (_) {}
        return ([
          for (final name in CloudSpeechRequest.xaiVoices)
            voice(name.toLowerCase(), name, 'English'),
        ], false);
      case CloudVoiceProvider.elevenlabs:
        try {
          final response = await _client.get(
              Uri.parse('https://api.elevenlabs.io/v2/voices?page_size=100'),
              headers: {
                'xi-api-key': _keys[provider] ?? ''
              }).timeout(listTimeout);
          if (response.statusCode != 200) return (const <SpeechVoice>[], false);
          final voices = (jsonDecode(response.body) as Map)['voices'] as List;
          return ([
            for (final entry in voices.whereType<Map>())
              if (entry['voice_id'] is String && entry['name'] is String)
                voice(
                  entry['voice_id'] as String,
                  (entry['name'] as String).split(' - ').first,
                  _elevenLabsDetail(entry['labels']),
                ),
          ]..sort((a, b) => a.name.compareTo(b.name)), true);
        } catch (_) {
          return (const <SpeechVoice>[], false);
        }
    }
  }

  static String _elevenLabsDetail(Object? labels) {
    if (labels is! Map) return 'Voice';
    final parts = [
      labels['accent'],
      labels['gender'],
      labels['description'] ?? labels['descriptive'],
    ].whereType<String>().where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? 'Voice' : parts.join(', ');
  }

  // ------------------------------------------------------------------ lines

  static (CloudVoiceProvider, String)? parse(String id) {
    if (!id.startsWith(_prefix)) return null;
    final rest = id.substring(_prefix.length);
    final colon = rest.indexOf(':');
    if (colon < 0) return null;
    final provider = CloudVoiceProvider.byName(rest.substring(0, colon));
    return provider == null ? null : (provider, rest.substring(colon + 1));
  }

  static String cacheName(String key) =>
      '${sha256.convert(utf8.encode(key))}.wav';

  Future<(Float32List, int)>? _line(
      String text, SpeechVoice voice, double rate) {
    final parsed = parse(voice.id);
    if (parsed == null) return null;
    final (provider, name) = parsed;
    final speed = CloudSpeechRequest.providerSpeed(rate, provider);
    final key = '${voice.id}|${speed ?? '-'}|$text';
    for (final (k, future) in _lines) {
      if (k == key) return future;
    }
    final future = _fetch(key, text, provider, name, rate);
    // A line that failed is asked for afresh next time.
    future.then<void>((_) {}, onError: (Object _) {
      _lines.removeWhere((line) => identical(line.$2, future));
    });
    _lines.add((key, future));
    if (_lines.length > 3) _lines.removeAt(0);
    return future;
  }

  Future<(Float32List, int)> _fetch(String key, String text,
      CloudVoiceProvider provider, String name, double rate) async {
    final dir = await _cacheDirectory();
    final cache = dir == null ? null : File(p.join(dir.path, cacheName(key)));
    if (cache != null && cache.existsSync()) {
      final saved = await cache.readAsBytes();
      final wav = readWav(saved);
      // Every line is saved as [wavBytes] made it, so one of another length
      // was cut short. It is fetched again rather than ending mid-word for
      // good.
      if (wav != null && saved.length == 44 + wav.$1.length * 2 &&
          _declaresItsLength(saved)) {
        return wav;
      }
    }
    final apiKey = await _key(provider);
    if (apiKey.isEmpty) throw CloudSpeechException.noKey(provider);
    final request =
        CloudSpeechRequest.request(text, provider, name, rate, apiKey);
    // Giving up on a line ends its request too, rather than leaving it to go
    // on arriving beside the next try.
    final giveUp = Completer<void>();
    final (status, body, type) = await _answer(request, provider, giveUp.future)
        .timeout(lineTimeout, onTimeout: () {
      giveUp.complete();
      throw CloudSpeechException.noAnswer(provider);
    });
    if (status != 200) {
      throw CloudSpeechRequest.failure(status, body, provider);
    }
    if (provider == CloudVoiceProvider.elevenlabs &&
        (type.startsWith('text/') || type.contains('json'))) {
      // Its sound has no header to know it by, so words would play as noise.
      throw CloudSpeechException.noAudio(provider);
    }
    final decoded = CloudSpeechRequest.decode(body, provider);
    if (decoded.$1.isEmpty) throw CloudSpeechException.noAudio(provider);
    if (cache != null) {
      try {
        await cache.parent.create(recursive: true);
        // Written beside and renamed, so a line is there whole or not at all.
        final part = File('${cache.path}.part');
        await part.writeAsBytes(wavBytes(decoded.$1, decoded.$2), flush: true);
        await part.rename(cache.path);
        await trimCache(cache.parent);
      } catch (_) {}
    }
    return decoded;
  }

  /// Whether the length in a saved line's header is the length it has.
  static bool _declaresItsLength(Uint8List wav) =>
      ByteData.sublistView(wav).getUint32(40, Endian.little) == wav.length - 44;

  /// The status, body and content type [request] is answered with. Read in
  /// pieces, so an answer that never ends is stopped rather than held in
  /// memory.
  Future<(int, Uint8List, String)> _answer(http.Request request,
      CloudVoiceProvider provider, Future<void> giveUp) async {
    final response = await _client.send(http.AbortableRequest(
        request.method, request.url,
        abortTrigger: giveUp)
      ..headers.addAll(request.headers)
      ..bodyBytes = request.bodyBytes);
    final chunks = <List<int>>[];
    var length = 0;
    await for (final chunk in response.stream) {
      chunks.add(chunk);
      length += chunk.length;
      if (length > responseLimitBytes) {
        throw CloudSpeechException.noAudio(provider);
      }
    }
    final body = Uint8List(length);
    var at = 0;
    for (final chunk in chunks) {
      body.setRange(at, at + chunk.length, chunk);
      at += chunk.length;
    }
    return (
      response.statusCode,
      body,
      (response.headers['content-type'] ?? '').toLowerCase(),
    );
  }

  /// Deletes the least recently written lines once the cache passes [limit].
  static Future<void> trimCache(Directory dir,
      {int limit = cacheLimitBytes}) async {
    final files = dir.listSync().whereType<File>().map((f) {
      final stat = f.statSync();
      return (f, stat.size, stat.modified);
    }).toList();
    var total = files.fold<int>(0, (sum, f) => sum + f.$2);
    if (total <= limit) return;
    files.sort((a, b) => a.$3.compareTo(b.$3));
    for (final (file, size, _) in files) {
      if (total <= limit) break;
      try {
        await file.delete();
        total -= size;
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }
}
