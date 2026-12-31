import 'dart:async';

import 'package:council/src/speech/speech_voice.dart';
import 'package:council/src/speech/system_speech_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a superseded line cannot speak after choosing its voice', () async {
    const channel = MethodChannel('flutter_tts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final oldVoiceStarted = Completer<void>();
    final oldVoiceReady = Completer<void>();
    final said = <String>[];
    var voiceCalls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setVoice' && voiceCalls++ == 0) {
        oldVoiceStarted.complete();
        await oldVoiceReady.future;
      }
      if (call.method == 'speak') said.add(call.arguments as String);
      return 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    const voice = SpeechVoice(
      id: 'system:Sample|en-US',
      name: 'Sample',
      detail: '',
      kind: SpeechVoiceKind.system,
      language: 'en-US',
    );
    final engine = SystemSpeechEngine();
    final older = engine.speak('Old line', voice, 1);
    await oldVoiceStarted.future;
    await engine.speak('New line', voice, 1);
    oldVoiceReady.complete();
    await older;
    expect(said, ['New line']);
  });
}
