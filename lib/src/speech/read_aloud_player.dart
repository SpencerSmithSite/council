import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../reader/passage_segments.dart';
import 'speech_script.dart';
import '../services/inference/cloud_consent.dart';
import 'cloud_speech_engine.dart';
import 'speech_voice.dart';
import 'supertonic_engine.dart';
import 'system_speech_engine.dart';

enum ReadAloudStatus { idle, loading, playing, paused, failed }

/// Where the reading has got to, for the reader to mark and follow.
@immutable
class ReadAloudPosition {
  final int sourceId;
  final int unitId;

  /// The words being said, as UTF-16 offsets into the unit's content; null
  /// while the section's heading is read.
  final int? start;
  final int? end;
  final int? segment;

  const ReadAloudPosition({
    required this.sourceId,
    required this.unitId,
    this.start,
    this.end,
    this.segment,
  });
}

/// A section of the work being read: its id and title.
typedef ReadAloudSection = ({int id, String? title});

/// Fetches a section's text: `title` and `content`, or null if it has gone.
typedef ReadAloudFetch = Future<({String? title, String content})?> Function(
    int unitId);

/// The app's one read-aloud session: what is being read, where it has got to,
/// and the controls. One for the whole app, so listening carries on when the
/// reader leaves the page. The native app's `ReadAloudPlayer` is the same
/// design.
///
/// It reads a section's [speechScript] line by line, then fetches the next
/// section and carries on to the end of the work. Pausing stops the line
/// being said; resuming says that line again from its start.
class ReadAloudPlayer extends ChangeNotifier {
  ReadAloudPlayer({List<SpeechEngine>? engines})
      : _engines = engines ??
            [SupertonicEngine(), CloudSpeechEngine(), SystemSpeechEngine()] {
    ReadAloudSettings.rate().then((rate) {
      _rate = rate;
      notifyListeners();
    });
    onDevice
      ?..onVoicesChanged = loadVoices
      ..onRemoving = _letGoOfOnDeviceVoice;
  }

  final List<SpeechEngine> _engines;

  /// The natural voices' engine, for Settings to download and delete them.
  SupertonicEngine? get onDevice =>
      _engines.whereType<SupertonicEngine>().firstOrNull;

  /// The cloud voices' engine, for Settings to manage their keys.
  CloudSpeechEngine? get cloud =>
      _engines.whereType<CloudSpeechEngine>().firstOrNull;

  ReadAloudStatus status = ReadAloudStatus.idle;
  String? error;
  int? sourceId;
  String workTitle = '';
  String sectionTitle = '';
  ReadAloudPosition? position;
  List<SpeechVoice> voices = const [];
  SpeechVoice? voice;

  /// The voice a reader is trying in Settings, while it speaks.
  String? previewing;

  /// The service the reader has to be asked about before what was started can
  /// go on: a cloud voice is sent the text it says, and nothing is sent until
  /// they have allowed it once. [answerConsent] settles it.
  CloudConsentRequest? get consentNeeded => _waiting?.request;
  ({CloudConsentRequest request, void Function() start})? _waiting;

  double _rate = ReadAloudSettings.defaultRate;
  double get rate => _rate;
  set rate(double value) {
    if (value == _rate) return;
    _rate = value;
    ReadAloudSettings.setRate(value);
    notifyListeners();
    // The line being said keeps its old speed otherwise.
    if (status == ReadAloudStatus.playing) _restart();
  }

  bool get isActive => sourceId != null;
  bool get isPlaying =>
      status == ReadAloudStatus.playing || status == ReadAloudStatus.loading;

  ReadAloudFetch? _fetch;
  List<ReadAloudSection> _sections = const [];
  int _sectionIndex = 0;

  /// The segment asked for in a section that hasn't loaded yet. Kept here, so
  /// pausing before the text arrives doesn't lose the verse.
  int? _startSegment;
  bool _loaded = false;
  List<SpeechUtterance> _script = const [];
  int _line = 0;

  /// Bumped whenever a run is replaced, so a run that was stopped can't write
  /// over the state of the one that followed it.
  int _generation = 0;

  // ---------------------------------------------------------------- voices

  /// Lists every engine's voices and settles on the saved one, else the best
  /// English voice for the reader's region.
  Future<void> loadVoices() async {
    final all = <SpeechVoice>[];
    for (final engine in _engines) {
      all.addAll(await engine.voices());
    }
    voices = all;
    final saved = await ReadAloudSettings.voiceId();
    voice = all.where((v) => v.id == saved).firstOrNull ?? defaultVoice(all);
    notifyListeners();
  }

  void select(SpeechVoice chosen) {
    voice = chosen;
    ReadAloudSettings.setVoiceId(chosen.id);
    notifyListeners();
    if (status == ReadAloudStatus.playing) _restart();
  }

  /// Says the sample line in [chosen], pausing any reading first. Calling it
  /// again for the same voice stops the sample.
  Future<void> preview(SpeechVoice chosen) async {
    if (isPlaying) pause();
    final stopping = previewing == chosen.id;
    await _cancelRun();
    previewing = null;
    notifyListeners();
    final engine = _engineFor(chosen);
    if (stopping || engine == null) return;
    final asked = _generation;
    if (!await _allowed(chosen, () => preview(chosen)) ||
        asked != _generation) {
      return;
    }
    previewing = chosen.id;
    notifyListeners();
    final generation = _generation;
    try {
      await engine.speak(ReadAloudSettings.sample, chosen, _rate);
    } catch (_) {}
    if (generation == _generation) {
      previewing = null;
      notifyListeners();
    }
  }

  Future<void> stopPreview() async {
    if (previewing == null) return;
    await _cancelRun();
    previewing = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------- reading

  /// Starts reading [title] at section [start] of [sections], from segment
  /// [segment] of it (a tapped verse) or from its heading.
  void play({
    required int sourceId,
    required String title,
    required List<ReadAloudSection> sections,
    required int start,
    int? segment,
    required ReadAloudFetch fetch,
  }) {
    if (start < 0 || start >= sections.length) return;
    _cancelRun();
    previewing = null;
    _fetch = fetch;
    this.sourceId = sourceId;
    _sections = sections;
    workTitle = title;
    _sectionIndex = start;
    _loaded = false;
    _script = const [];
    _line = 0;
    sectionTitle = sections[start].title ?? '';
    _startSegment = segment;
    _run();
  }

  void pause() {
    if (!isPlaying) return;
    _cancelRun();
    status = ReadAloudStatus.paused;
    notifyListeners();
  }

  void resume() {
    if (!isActive) return;
    if (status != ReadAloudStatus.paused && status != ReadAloudStatus.failed) {
      return;
    }
    _run();
  }

  /// The natural voices are being deleted: pause rather than go on asking a
  /// model that has gone for the next line. Resuming uses whichever voice is
  /// chosen by then.
  void _letGoOfOnDeviceVoice() {
    if (voice?.kind == SpeechVoiceKind.onDevice) pause();
  }

  void togglePlayback() => isPlaying ? pause() : resume();

  /// Ends the session: nothing is being read and the bar goes away.
  void stop() {
    _cancelRun();
    status = ReadAloudStatus.idle;
    sourceId = null;
    position = null;
    _loaded = false;
    _script = const [];
    _sections = const [];
    notifyListeners();
  }

  /// On to the next verse or paragraph, or the next section after the last.
  void skipForward() {
    // With no lines yet there is no verse to skip, and going by the count of
    // them would skip the whole section.
    if (!isActive || !_loaded) return;
    final current = _line < _script.length ? _script[_line].segment : null;
    var next = _line + 1;
    while (current != null &&
        next < _script.length &&
        _script[next].segment == current) {
      next++;
    }
    if (next < _script.length) {
      _line = next;
      _restartOrMark();
    } else {
      nextSection();
    }
  }

  /// Back to the start of this verse or paragraph, or to the one before when
  /// already at its start.
  void skipBack() {
    if (!isActive || _line >= _script.length) return;
    final current = _script[_line].segment;
    var start = _line;
    while (start > 0 && _script[start - 1].segment == current) {
      start--;
    }
    if (start == _line && _line > 0) {
      final previous = _script[_line - 1].segment;
      start = _line - 1;
      while (start > 0 && _script[start - 1].segment == previous) {
        start--;
      }
    }
    _line = start;
    _restartOrMark();
  }

  void nextSection() {
    if (!isActive || _sectionIndex + 1 >= _sections.length) return;
    _moveToSection(_sectionIndex + 1);
  }

  void previousSection() {
    if (!isActive) return;
    // Within a section, back to its start first, as a track does.
    _moveToSection(_line > 2
        ? _sectionIndex
        : (_sectionIndex - 1).clamp(0, _sections.length - 1));
  }

  // ---------------------------------------------------------------- the run

  void _moveToSection(int index) {
    final wasPlaying = isPlaying;
    _cancelRun();
    _sectionIndex = index;
    _startSegment = null;
    _loaded = false;
    _script = const [];
    _line = 0;
    sectionTitle = _sections[index].title ?? '';
    if (wasPlaying) {
      _run();
    } else {
      status = ReadAloudStatus.paused;
      position = ReadAloudPosition(
          sourceId: sourceId ?? 0, unitId: _sections[index].id);
      notifyListeners();
    }
  }

  void _restart() {
    _cancelRun();
    _run();
  }

  void _restartOrMark() {
    if (isPlaying) {
      _restart();
    } else {
      _markLine();
      notifyListeners();
    }
  }

  /// Stops the run. Every engine is told at once, before anything that
  /// follows can start a new line, so a stop never lands on the next line.
  Future<void> _cancelRun() {
    _generation++;
    _waiting = null;
    return Future.wait([for (final engine in _engines) engine.stop()]);
  }

  Future<void> _run() async {
    _generation++;
    final generation = _generation;
    previewing = null;
    status = ReadAloudStatus.loading;
    error = null;
    notifyListeners();

    if (voices.isEmpty) await loadVoices();
    if (generation != _generation) return;
    final chosen = voice;
    final engine = chosen == null ? null : _engineFor(chosen);
    if (chosen == null || engine == null) {
      _fail(Platform.isLinux
          ? 'No voice is available yet. Choose an on-device or cloud voice in Settings.'
          : 'No voice is available. Choose one in Settings › Read aloud.');
      return;
    }

    final allowed = await _allowed(chosen, resume);
    if (generation != _generation) return;
    if (!allowed) {
      status = ReadAloudStatus.paused;
      notifyListeners();
      return;
    }

    try {
      while (generation == _generation) {
        if (!_loaded) {
          if (!await _loadSection(generation)) return;
        }
        if (_line >= _script.length) {
          if (_sectionIndex + 1 >= _sections.length) {
            _finish();
            return;
          }
          _sectionIndex++;
          _loaded = false;
          _script = const [];
          _line = 0;
          continue;
        }
        final utterance = _script[_line];
        status = ReadAloudStatus.playing;
        _markLine();
        notifyListeners();
        if (_line + 1 < _script.length) {
          engine.prepare(_script[_line + 1].text, chosen, _rate);
        }
        await engine.speak(utterance.text, chosen, _rate);
        if (generation != _generation) return;
        _line++;
      }
    } catch (e) {
      if (generation == _generation) _fail(e.toString());
    }
  }

  /// Whether [chosen] may be sent text: any voice of the device's, and a cloud
  /// voice whose service the reader has allowed. When they have yet to be
  /// asked, [start] is what their yes will do.
  Future<bool> _allowed(SpeechVoice chosen, void Function() start) async {
    final request = CloudVoiceProvider.ofVoice(chosen.id)?.consent;
    if (request == null) return true;
    final generation = _generation;
    if (await isCloudConsentGiven(request)) return true;
    if (generation != _generation) return false;
    _waiting = (request: request, start: start);
    notifyListeners();
    return false;
  }

  /// The reader's answer about [request]. A yes is kept, and what was waiting
  /// for it starts; a no leaves it paused, to be asked again next time.
  ///
  /// Only an answer to what is being asked now counts, and only once. One that
  /// comes after the reader has stopped, or gone on to another voice, allows
  /// nothing: they are asked again when it next matters.
  Future<void> answerConsent(CloudConsentRequest request, bool allowed) async {
    final waiting = _waiting;
    if (waiting == null || waiting.request != request) return;
    _waiting = null;
    final generation = _generation;
    if (allowed) {
      await giveCloudConsent(request);
      if (generation == _generation) waiting.start();
    }
    notifyListeners();
  }

  /// Fetches the section to read. False when run [generation] was stopped or
  /// replaced while it waited: the text is then for a section the reader has
  /// left, and is dropped.
  Future<bool> _loadSection(int generation) async {
    final section = _sections[_sectionIndex];
    sectionTitle = section.title ?? '';
    final unit = await _fetch?.call(section.id);
    if (generation != _generation) return false;
    _loaded = true;
    _line = 0;
    final from = _startSegment;
    _startSegment = null;
    if (unit == null) {
      // A section that has gone (a pack change): read on past it.
      _script = const [];
      return true;
    }
    final content = unit.content;
    _script = speechScript(
      title: unit.title ?? section.title,
      content: content,
      passage: segmentPassage(content),
    );
    if (from != null) {
      final at = _script.indexWhere((u) => (u.segment ?? -1) >= from);
      _line = at < 0 ? 0 : at;
    }
    return true;
  }

  void _finish() {
    status = ReadAloudStatus.idle;
    sourceId = null;
    position = null;
    notifyListeners();
  }

  void _fail(String message) {
    status = ReadAloudStatus.failed;
    error = message;
    notifyListeners();
  }

  void _markLine() {
    final id = sourceId;
    if (id == null || _line >= _script.length) return;
    final u = _script[_line];
    position = ReadAloudPosition(
      sourceId: id,
      unitId: _sections[_sectionIndex].id,
      start: u.isHeading ? null : u.start,
      end: u.isHeading ? null : u.end,
      segment: u.segment,
    );
  }

  SpeechEngine? _engineFor(SpeechVoice v) =>
      _engines.where((e) => e.owns(v)).firstOrNull;

  /// The saved voice is gone (or there never was one): the best English voice
  /// for the reader's region, else the first there is.
  static SpeechVoice? defaultVoice(List<SpeechVoice> voices) {
    final region = PlatformDispatcher.instance.locale.countryCode ?? 'US';
    return voices
            .where((v) =>
                v.kind == SpeechVoiceKind.system && v.language == 'en-$region')
            .firstOrNull ??
        // Never a cloud voice: those cost the reader money, so only ever by
        // choice.
        voices.where((v) => v.kind != SpeechVoiceKind.cloud).firstOrNull;
  }

  @override
  void dispose() {
    _cancelRun();
    super.dispose();
  }
}
