import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'speech_voice.dart';
import 'supertonic_model.dart';
import 'supertonic_synthesizer.dart';

/// The on-device voices: Supertonic 3's ten, once the model is downloaded.
/// The native app's `SupertonicEngine` is the same design.
///
/// Each line is made in a background isolate while the line before it plays
/// (the player calls [prepare] for the next line before [speak] for this
/// one), so reading flows without gaps. The model is loaded on first use and
/// let go two minutes after the last line, since it holds ~400 MB.
///
/// Speed: the model's own pace control up to 1.5×, which keeps the voice
/// natural; beyond that the player speeds the audio up.
class SupertonicEngine extends SpeechEngine with ChangeNotifier {
  SupertonicEngine({Future<SupertonicStore> Function()? store})
      : _storeFactory = store ?? SupertonicStore.standard {
    refresh();
  }

  static const _prefix = 'supertonic:';
  static const _cacheLimit = 3;

  final Future<SupertonicStore> Function() _storeFactory;
  SupertonicStore? _store;

  /// Whether the model is downloaded and complete.
  bool isInstalled = false;

  /// The running download, if any.
  SupertonicProgress? progress;

  /// Why the last download failed, for the reader.
  String? failure;

  /// Bytes on disk, complete or partial: what deleting frees.
  int bytesOnDisk = 0;

  /// Called when the voices on offer change, so the player lists them again.
  VoidCallback? onVoicesChanged;

  bool _cancelDownload = false;
  SupertonicWorker? _worker;
  final _lines = <_Line>[];
  Timer? _release;
  AudioPlayer? _audio;
  Completer<void>? _playing;
  StreamSubscription<void>? _completion;
  int _file = 0;

  /// Bumped by [stop], so a `speak` still waiting for its audio knows it was
  /// stopped and returns without playing.
  int _speakToken = 0;

  bool get isDownloading => progress != null;

  Future<SupertonicStore> _ensureStore() async =>
      _store ??= await _storeFactory();

  /// Reads what is on disk again.
  Future<void> refresh() async {
    try {
      final store = await _ensureStore();
      isInstalled = store.isDownloaded();
      bytesOnDisk = store.bytesOnDisk();
      notifyListeners();
    } catch (_) {
      // No support directory (a test): no voices.
    }
  }

  // ---------------------------------------------------------- SpeechEngine

  @override
  Future<List<SpeechVoice>> voices() async {
    await refresh();
    if (!isInstalled) return const [];
    return [
      for (final (file, name) in SupertonicModel.voices)
        SpeechVoice(
          id: '$_prefix$file',
          name: name,
          detail: 'Natural · on this device',
          kind: SpeechVoiceKind.onDevice,
          language: 'en-US',
        ),
    ];
  }

  @override
  bool owns(SpeechVoice voice) => voice.id.startsWith(_prefix);

  @override
  void prepare(String text, SpeechVoice voice, double rate) {
    _line(text, voice, rate);
  }

  @override
  Future<void> speak(String text, SpeechVoice voice, double rate) async {
    _release?.cancel();
    final token = _speakToken;
    try {
      final line = _line(text, voice, rate);
      final made = await line.samples;
      if (made == null || token != _speakToken) return;
      await _play(made.$1, made.$2, tempo(rate), token);
    } finally {
      _scheduleRelease();
    }
  }

  @override
  Future<void> stop() async {
    _speakToken++;
    final playing = _playing;
    _playing = null;
    if (playing != null && !playing.isCompleted) playing.complete();
    // Lines being made are kept: the next run usually asks for the same
    // line again, and finds it ready.
    await _audio?.stop();
  }

  // ------------------------------------------------------------ downloading

  /// Starts the download, or resumes one that was interrupted.
  Future<void> download() async {
    if (progress != null) return;
    final store = await _ensureStore();
    _cancelDownload = false;
    failure = null;
    progress = SupertonicProgress(0, SupertonicModel.downloadBytes);
    notifyListeners();
    try {
      await store.download(
        onProgress: (update) {
          progress = update;
          notifyListeners();
        },
        isCancelled: () => _cancelDownload,
      );
    } on SupertonicCancelled {
      // Kept for resuming.
    } on SocketException {
      failure = 'Could not download the natural voices: the connection was '
          'lost. Try again to continue where it stopped.';
    } catch (e) {
      failure = e.toString();
    }
    progress = null;
    await refresh();
    onVoicesChanged?.call();
  }

  /// Stops the download, keeping what has arrived.
  void cancelDownload() => _cancelDownload = true;

  /// Deletes the model, stopping its download and letting it go from memory
  /// first.
  Future<void> delete() async {
    _cancelDownload = true;
    await stop();
    _lines.clear();
    _worker?.unload();
    _worker = null;
    await (await _ensureStore()).delete();
    await refresh();
    onVoicesChanged?.call();
  }

  /// The model's licence text, once downloaded.
  Future<String?> licenseText() async {
    final store = await _ensureStore();
    final file =
        File(p.join(store.directory.path, SupertonicModel.licensePath));
    return file.existsSync() ? file.readAsString() : null;
  }

  // ------------------------------------------------------------------ lines

  _Line _line(String text, SpeechVoice voice, double rate) {
    final style = voice.id.substring(_prefix.length);
    final speed = modelSpeed(rate);
    final key = '$style|$speed|$text';
    for (final line in _lines) {
      if (line.key == key) return line;
    }
    final line = _Line(key);
    line.samples = _make(line, text, style, speed);
    _lines.add(line);
    while (_lines.length > _cacheLimit) {
      final old = _lines.removeAt(0);
      final id = old.requestId;
      if (id != null && !old.done) _worker?.cancel(id);
    }
    return line;
  }

  Future<(Float32List, int)?> _make(
      _Line line, String text, String style, double speed) async {
    try {
      final store = await _ensureStore();
      final worker = _worker ??= SupertonicWorker(store.directory.path);
      final id = worker.nextId();
      line.requestId = id;
      return await worker.synthesize(text, style, speed, id);
    } finally {
      line.done = true;
    }
  }

  /// The model's pace for a reading speed: its own control as far as 1.5×.
  static double modelSpeed(double rate) =>
      SupertonicSynthesizer.naturalSpeed * (rate < 1.5 ? rate : 1.5);

  /// What playback adds on top of [modelSpeed].
  static double tempo(double rate) => rate / (rate < 1.5 ? rate : 1.5);

  /// Two minutes after the last line, let the model go.
  void _scheduleRelease() {
    _release?.cancel();
    _release = Timer(const Duration(minutes: 2), () {
      if (_playing != null) return;
      _lines.clear();
      _worker?.unload();
      _worker = null;
    });
  }

  // --------------------------------------------------------------- playback

  /// Plays through a WAV file, which every audioplayers backend can open.
  Future<void> _play(
      Float32List samples, int sampleRate, double rate, int token) async {
    if (samples.isEmpty) return;
    final dir = await getTemporaryDirectory();
    // Two files in turn: the one playing is never the one being written.
    final file = File(p.join(dir.path, 'council-voice-${_file++ % 2}.wav'));
    await file.writeAsBytes(
        SupertonicSynthesizer.wav(samples, sampleRate, trailingSilence: 0.12),
        flush: true);
    if (token != _speakToken) return;

    final audio = _audio ??= AudioPlayer()..setReleaseMode(ReleaseMode.stop);
    final done = Completer<void>();
    _playing = done;
    await _completion?.cancel();
    _completion = audio.onPlayerComplete.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    await audio.setPlaybackRate(rate);
    if (done.isCompleted || token != _speakToken) return;
    await audio.play(DeviceFileSource(file.path));
    if (token != _speakToken) await audio.stop();
    await done.future;
    if (identical(_playing, done)) _playing = null;
  }

  @override
  void dispose() {
    _release?.cancel();
    _completion?.cancel();
    _audio?.dispose();
    _worker?.unload();
    super.dispose();
  }
}

class _Line {
  _Line(this.key);
  final String key;
  late Future<(Float32List, int)?> samples;
  int? requestId;
  bool done = false;
}
