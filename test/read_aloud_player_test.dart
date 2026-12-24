import 'dart:async';

import 'package:council/src/speech/read_aloud_player.dart';
import 'package:council/src/speech/speech_voice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Says each line by waiting until the test lets it finish.
class FakeEngine extends SpeechEngine {
  final said = <String>[];
  Completer<void>? _current;
  int stops = 0;

  static const voice = SpeechVoice(
    id: 'fake:one',
    name: 'One',
    detail: 'Test',
    kind: SpeechVoiceKind.system,
    language: 'en-US',
  );

  @override
  Future<List<SpeechVoice>> voices() async => [voice];

  @override
  bool owns(SpeechVoice voice) => voice.id.startsWith('fake:');

  @override
  Future<void> speak(String text, SpeechVoice voice, double rate) {
    said.add(text);
    return (_current = Completer<void>()).future;
  }

  @override
  Future<void> stop() async {
    stops++;
    final current = _current;
    _current = null;
    if (current != null && !current.isCompleted) current.complete();
  }

  /// Ends the line being said, as the voice would.
  Future<void> finish() async {
    final current = _current;
    _current = null;
    current?.complete();
    await pumpEventQueue();
  }
}

/// A voice that sends what it says to someone else.
class FakeCloud extends FakeEngine {
  static const gemini = SpeechVoice(
    id: 'cloud:gemini:Kore',
    name: 'Kore',
    detail: 'Firm',
    kind: SpeechVoiceKind.cloud,
    language: 'en-US',
  );
  final prepared = <String>[];

  @override
  Future<List<SpeechVoice>> voices() async => [gemini];

  @override
  bool owns(SpeechVoice voice) => voice.id.startsWith('cloud:');

  @override
  void prepare(String text, SpeechVoice voice, double rate) =>
      prepared.add(text);
}

const _sections = <ReadAloudSection>[
  (id: 1, title: 'Psalms 1'),
  (id: 2, title: 'Psalms 2'),
];

const _texts = {
  1: '1. Blessed is the man.\n2. But his delight is in the law.',
  2: '1. Why do the heathen rage?',
};

Future<({String? title, String content})?> _fetch(int id) async => (
      title: _sections.firstWhere((s) => s.id == id).title,
      content: _texts[id]!
    );

void main() {
  late FakeEngine engine;
  late ReadAloudPlayer player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    engine = FakeEngine();
    player = ReadAloudPlayer(engines: [engine]);
    await player.loadVoices();
  });

  void play({int start = 0, int? segment}) => player.play(
        sourceId: 9,
        title: 'Psalms',
        sections: _sections,
        start: start,
        segment: segment,
        fetch: _fetch,
      );

  group('a cloud voice', () {
    late FakeCloud cloud;
    setUp(() async {
      cloud = FakeCloud();
      engine = cloud;
      player = ReadAloudPlayer(engines: [cloud]);
      await player.loadVoices();
      player.select(FakeCloud.gemini);
    });

    test('is sent nothing until the reader allows its service, once', () async {
      play();
      await pumpEventQueue();
      expect(cloud.said, isEmpty);
      expect(cloud.prepared, isEmpty);
      expect(player.status, ReadAloudStatus.paused);
      final request = player.consentNeeded!;
      expect(request.title, 'Send what you listen to to Gemini?');
      expect(request.message, contains('sent to Google, the maker of Gemini'));

      await player.answerConsent(request, true);
      await pumpEventQueue();
      expect(cloud.said, ['Psalms 1']);
      expect(player.consentNeeded, isNull);

      player.stop();
      play();
      await pumpEventQueue();
      expect(cloud.said, ['Psalms 1', 'Psalms 1']);
    });

    test('stays quiet after a no, and asks again next time', () async {
      play();
      await pumpEventQueue();
      await player.answerConsent(player.consentNeeded!, false);
      await pumpEventQueue();
      expect(cloud.said, isEmpty);
      expect(player.consentNeeded, isNull);

      player.resume();
      await pumpEventQueue();
      expect(player.consentNeeded, isNotNull);
    });

    test('asks before a sample too', () async {
      await player.preview(FakeCloud.gemini);
      expect(cloud.said, isEmpty);
      await player.answerConsent(player.consentNeeded!, true);
      await pumpEventQueue();
      expect(cloud.said, [ReadAloudSettings.sample]);
    });

    test('stopping while the question is up starts nothing afterwards',
        () async {
      play();
      await pumpEventQueue();
      final request = player.consentNeeded!;
      player.stop();
      await player.answerConsent(request, true);
      await pumpEventQueue();
      expect(cloud.said, isEmpty);

      // Nor does a yes to a question no longer being asked allow anything.
      play();
      await pumpEventQueue();
      expect(cloud.said, isEmpty);
      expect(player.consentNeeded, request);
    });

    test('a second yes to the same question starts nothing', () async {
      play();
      await pumpEventQueue();
      final request = player.consentNeeded!;
      await Future.wait([
        player.answerConsent(request, true),
        player.answerConsent(request, true),
      ]);
      await pumpEventQueue();
      expect(cloud.said, ['Psalms 1']);
    });
  });

  test('reads the heading, each verse, then on into the next section',
      () async {
    play();
    await pumpEventQueue();
    expect(engine.said, ['Psalms 1']);
    expect(player.status, ReadAloudStatus.playing);
    expect(player.position?.start, isNull);

    await engine.finish();
    expect(engine.said.last, 'Blessed is the man.');
    expect(player.position?.unitId, 1);
    expect(_texts[1]!.substring(player.position!.start!, player.position!.end!),
        'Blessed is the man.');

    await engine.finish();
    await engine.finish();
    expect(engine.said.last, 'Psalms 2');
    expect(player.sectionTitle, 'Psalms 2');

    await engine.finish();
    await engine.finish();
    expect(engine.said.last, 'Why do the heathen rage?');
    expect(player.status, ReadAloudStatus.idle);
    expect(player.isActive, isFalse);
  });

  test('starts at a chosen verse', () async {
    play(segment: 1);
    await pumpEventQueue();
    expect(engine.said, ['But his delight is in the law.']);
  });

  test('pause stops the voice and resume says the line again', () async {
    play();
    await pumpEventQueue();
    await engine.finish();
    expect(engine.said.last, 'Blessed is the man.');

    player.pause();
    await pumpEventQueue();
    expect(player.status, ReadAloudStatus.paused);
    expect(engine.stops, greaterThan(0));
    // The stopped line ending doesn't move the reading on.
    expect(engine.said.last, 'Blessed is the man.');

    player.resume();
    await pumpEventQueue();
    expect(engine.said.last, 'Blessed is the man.');
    expect(player.status, ReadAloudStatus.playing);
  });

  test('skips forward and back a verse at a time', () async {
    play();
    await pumpEventQueue();
    player.skipForward();
    await pumpEventQueue();
    expect(engine.said.last, 'Blessed is the man.');
    player.skipForward();
    await pumpEventQueue();
    expect(engine.said.last, 'But his delight is in the law.');
    player.skipBack();
    await pumpEventQueue();
    expect(engine.said.last, 'Blessed is the man.');
    player.skipForward();
    await pumpEventQueue();
    player.skipForward();
    await pumpEventQueue();
    expect(engine.said.last, 'Psalms 2');
  });

  test('text that arrives after the reader has moved on is dropped', () async {
    final slow = Completer<void>();
    player.play(
      sourceId: 9,
      title: 'Psalms',
      sections: _sections,
      start: 0,
      fetch: (id) async {
        if (id == 1) await slow.future;
        return _fetch(id);
      },
    );
    await pumpEventQueue();
    player.nextSection();
    await pumpEventQueue();
    expect(engine.said, ['Psalms 2']);

    slow.complete();
    await pumpEventQueue();
    await engine.finish();
    expect(engine.said.last, 'Why do the heathen rage?');
    expect(player.position?.unitId, 2);
  });

  test('before the text arrives, skipping waits and pausing keeps the verse',
      () async {
    final slow = Completer<void>();
    player.play(
      sourceId: 9,
      title: 'Psalms',
      sections: _sections,
      start: 0,
      segment: 1,
      fetch: (id) async {
        await slow.future;
        return _fetch(id);
      },
    );
    await pumpEventQueue();
    player.skipForward();
    player.pause();
    slow.complete();
    await pumpEventQueue();
    expect(engine.said, isEmpty);
    expect(player.status, ReadAloudStatus.paused);

    player.resume();
    await pumpEventQueue();
    expect(engine.said, ['But his delight is in the law.']);
  });

  test('changing speed while reading says the line again at the new speed',
      () async {
    play();
    await pumpEventQueue();
    final before = engine.said.length;
    player.rate = 1.5;
    await pumpEventQueue();
    expect(engine.said.length, before + 1);
    expect(engine.said.last, 'Psalms 1');
    expect((await SharedPreferences.getInstance()).getDouble('read_aloud_rate'),
        1.5);
  });

  test('stop ends the session', () async {
    play();
    await pumpEventQueue();
    player.stop();
    await pumpEventQueue();
    expect(player.isActive, isFalse);
    expect(player.position, isNull);
    expect(player.status, ReadAloudStatus.idle);
  });

  test('labels speeds', () {
    expect(ReadAloudSettings.label(1), '1×');
    expect(ReadAloudSettings.label(1.25), '1.25×');
    expect(ReadAloudSettings.label(1.5), '1.5×');
    expect(ReadAloudSettings.label(0.75), '0.75×');
  });
}
