import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';

import 'speech_voice.dart';

/// The operating system's own voices, through flutter_tts: Android's
/// installed text-to-speech voices and Windows' voices.
///
/// Linux has no system voices flutter_tts can reach, so there this offers
/// none and read-aloud uses the on-device and cloud voices.
class SystemSpeechEngine extends SpeechEngine {
  static const _prefix = 'system:';

  FlutterTts? _tts;

  /// Bumped by [stop], so a line still choosing its voice and speed knows it
  /// was stopped before it was ever said.
  int _token = 0;

  static bool get isSupported =>
      Platform.isAndroid ||
      Platform.isWindows ||
      Platform.isIOS ||
      Platform.isMacOS;

  Future<FlutterTts> _engine() async {
    final existing = _tts;
    if (existing != null) return existing;
    final tts = FlutterTts();
    // `speak` completes when the line has been said, which is what lets the
    // player read one line after another.
    await tts.awaitSpeakCompletion(true);
    return _tts = tts;
  }

  @override
  Future<List<SpeechVoice>> voices() async {
    if (!isSupported) return const [];
    try {
      final raw = await (await _engine()).getVoices as List<dynamic>?;
      final voices = <SpeechVoice>[];
      for (final entry in raw ?? const []) {
        if (entry is! Map) continue;
        final name = entry['name']?.toString();
        final locale = (entry['locale']?.toString() ?? '').replaceAll('_', '-');
        if (name == null || !locale.toLowerCase().startsWith('en')) continue;
        // Android lists voices that need a network connection; they are the
        // provider's cloud voices, which stop working offline.
        final network = entry['network_required']?.toString() == '1';
        voices.add(SpeechVoice(
          id: '$_prefix$name|$locale',
          name: _displayName(name),
          detail: [
            if (network) 'Needs internet',
            locale,
          ].join(' · '),
          kind: SpeechVoiceKind.system,
          language: locale,
        ));
      }
      voices.sort((a, b) => a.name.compareTo(b.name));
      return voices;
    } catch (_) {
      return const [];
    }
  }

  /// Android names voices `en-us-x-iol-local`; Windows names them
  /// `Microsoft Zira Desktop`. The latter reads fine; the former is shown
  /// as it is, since it is all there is to tell them apart.
  static String _displayName(String name) =>
      name.replaceFirst(RegExp(r'^Microsoft\s+'), '').replaceFirst(
            RegExp(r'\s+(Desktop|Mobile)$'),
            '',
          );

  @override
  bool owns(SpeechVoice voice) => voice.id.startsWith(_prefix);

  @override
  Future<void> speak(String text, SpeechVoice voice, double rate) async {
    final token = _token;
    final tts = await _engine();
    if (token != _token) return;
    final parts = voice.id.substring(_prefix.length).split('|');
    await tts.setVoice({
      'name': parts.first,
      'locale': parts.length > 1 ? parts[1] : voice.language,
    });
    // flutter_tts makes 0.5 every platform's natural pace.
    await tts.setSpeechRate((0.5 * rate).clamp(0.1, 1.0));
    if (token != _token) return;
    await tts.speak(text);
  }

  @override
  Future<void> stop() async {
    _token++;
    await _tts?.stop();
  }
}
