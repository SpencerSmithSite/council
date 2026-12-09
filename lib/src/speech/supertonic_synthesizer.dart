import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:onnxruntime/onnxruntime.dart';
import 'package:path/path.dart' as p;
import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// Supertonic 3's pipeline, after Supertone's reference (py/helper.py in the
/// Supertonic repository, MIT). The native app has the same port
/// (apple/CouncilCore/Sources/CouncilCore/Speech/SupertonicSynthesizer.swift).
class SupertonicSynthesizer {
  SupertonicSynthesizer._(
    this.sampleRate,
    this._baseChunkSize,
    this._chunkCompressFactor,
    this._latentDim,
    this._indexer,
    this._durationPredictor,
    this._textEncoder,
    this._vectorEstimator,
    this._vocoder,
    this._directory,
  );

  /// Denoising steps: Supertone's default.
  static const steps = 8;

  /// The pace Supertone's examples use as natural.
  static const naturalSpeed = 1.05;

  final int sampleRate;
  final int _baseChunkSize;
  final int _chunkCompressFactor;
  final int _latentDim;
  final List<int> _indexer;
  final OrtSession _durationPredictor;
  final OrtSession _textEncoder;
  final OrtSession _vectorEstimator;
  final OrtSession _vocoder;
  final String _directory;
  final _styles = <String, (OrtValueTensor, OrtValueTensor)>{};

  static bool _runtimeReady = false;

  /// Loads the model from [directory], `SupertonicStore.directory`.
  static SupertonicSynthesizer load(String directory) {
    if (!_runtimeReady) {
      OrtEnv.instance.init();
      _runtimeReady = true;
    }
    final onnx = p.join(directory, 'onnx');
    final config =
        jsonDecode(File(p.join(onnx, 'tts.json')).readAsStringSync()) as Map;
    final ae = config['ae'] as Map;
    final ttl = config['ttl'] as Map;
    final indexer = (jsonDecode(
                File(p.join(onnx, 'unicode_indexer.json')).readAsStringSync())
            as List)
        .map((e) => (e as num).toInt())
        .toList();
    OrtSession session(String name) =>
        OrtSession.fromFile(File(p.join(onnx, name)), OrtSessionOptions());
    return SupertonicSynthesizer._(
      (ae['sample_rate'] as num).toInt(),
      (ae['base_chunk_size'] as num).toInt(),
      (ttl['chunk_compress_factor'] as num).toInt(),
      (ttl['latent_dim'] as num).toInt(),
      indexer,
      session('duration_predictor.onnx'),
      session('text_encoder.onnx'),
      session('vector_estimator.onnx'),
      session('vocoder.onnx'),
      directory,
    );
  }

  /// Mono samples at [sampleRate] for [text] in [style] (a voice style
  /// file's name, as `F1`) at [speed]. [isCancelled] is checked between
  /// denoising steps.
  Float32List synthesize(String text, String style, double speed,
      {bool Function()? isCancelled}) {
    final (styleTtl, styleDp) = _style(style);
    final ids = textIds(preprocess(text), _indexer);
    final n = ids.length;
    final released = <OrtValue>[];
    T keep<T extends OrtValue>(T value) {
      released.add(value);
      return value;
    }

    final runOptions = OrtRunOptions();
    try {
      final textIdsValue = keep(OrtValueTensor.createTensorWithDataList(
          Int64List.fromList(ids), [1, n]));
      final textMask = keep(OrtValueTensor.createTensorWithDataList(
          Float32List(n)..fillRange(0, n, 1), [1, 1, n]));

      final durationOut = _durationPredictor.run(runOptions, {
        'text_ids': textIdsValue,
        'style_dp': styleDp,
        'text_mask': textMask,
      });
      final seconds = _flatten(durationOut.first!.value).first;
      for (final v in durationOut) {
        v?.release();
      }
      if (!seconds.isFinite || seconds <= 0) {
        throw StateError('The natural voice gave no duration.');
      }
      final duration = seconds / speed;

      final textEmbOut = _textEncoder.run(runOptions, {
        'text_ids': textIdsValue,
        'style_ttl': styleTtl,
        'text_mask': textMask,
      });
      final textEmb = keep(textEmbOut.first!);

      final wavLength = (duration * sampleRate).floor();
      final chunk = _baseChunkSize * _chunkCompressFactor;
      final latentLength = math.max(1, (wavLength + chunk - 1) ~/ chunk);
      final channels = _latentDim * _chunkCompressFactor;
      var latent = gaussian(channels * latentLength);
      final latentShape = [1, channels, latentLength];
      final latentMask = keep(OrtValueTensor.createTensorWithDataList(
          Float32List(latentLength)..fillRange(0, latentLength, 1),
          [1, 1, latentLength]));
      final totalStep = keep(OrtValueTensor.createTensorWithDataList(
          Float32List.fromList([steps.toDouble()]), [1]));

      for (var step = 0; step < steps; step++) {
        if (isCancelled?.call() ?? false) throw const _Cancelled();
        final noisy =
            OrtValueTensor.createTensorWithDataList(latent, latentShape);
        final current = OrtValueTensor.createTensorWithDataList(
            Float32List.fromList([step.toDouble()]), [1]);
        final out = _vectorEstimator.run(runOptions, {
          'noisy_latent': noisy,
          'text_emb': textEmb,
          'style_ttl': styleTtl,
          'text_mask': textMask,
          'latent_mask': latentMask,
          'current_step': current,
          'total_step': totalStep,
        });
        noisy.release();
        current.release();
        latent = _flatten(out.first!.value);
        for (final v in out) {
          v?.release();
        }
      }
      if (isCancelled?.call() ?? false) throw const _Cancelled();

      final latentValue =
          keep(OrtValueTensor.createTensorWithDataList(latent, latentShape));
      final wavOut = _vocoder.run(runOptions, {'latent': latentValue});
      final wav = _flatten(wavOut.first!.value);
      for (final v in wavOut) {
        v?.release();
      }
      // The vocoder pads to whole chunks; keep what the line lasts.
      return wav.length > wavLength
          ? Float32List.sublistView(wav, 0, math.max(0, wavLength))
          : wav;
    } finally {
      for (final v in released) {
        v.release();
      }
      runOptions.release();
    }
  }

  (OrtValueTensor, OrtValueTensor) _style(String name) {
    final cached = _styles[name];
    if (cached != null) return cached;
    final json = jsonDecode(
        File(p.join(_directory, 'voice_styles', '$name.json'))
            .readAsStringSync()) as Map;
    OrtValueTensor tensor(String key) {
      final entry = json[key] as Map;
      final dims =
          (entry['dims'] as List).map((e) => (e as num).toInt()).toList();
      final values = _flatten(entry['data']);
      return OrtValueTensor.createTensorWithDataList(values, dims);
    }

    return _styles[name] = (tensor('style_ttl'), tensor('style_dp'));
  }

  void release() {
    for (final (ttl, dp) in _styles.values) {
      ttl.release();
      dp.release();
    }
    _styles.clear();
    _durationPredictor.release();
    _textEncoder.release();
    _vectorEstimator.release();
    _vocoder.release();
  }

  static Float32List _flatten(Object? value) {
    final out = <double>[];
    void walk(Object? v) {
      if (v is num) {
        out.add(v.toDouble());
      } else if (v is Iterable) {
        for (final e in v) {
          walk(e);
        }
      }
    }

    walk(value);
    return Float32List.fromList(out);
  }

  // ------------------------------------------------------------------ text

  static const _replacements = <String, String>{
    '–': '-',
    '‑': '-',
    '—': '-',
    '_': ' ',
    '“': '"',
    '”': '"',
    '‘': "'",
    '’': "'",
    '´': "'",
    '`': "'",
    '[': ' ',
    ']': ' ',
    '|': ' ',
    '/': ' ',
    '#': ' ',
    '→': ' ',
    '←': ' ',
  };

  static const _closers = '.!?;:,\'")]}…。」』】〉》›»';

  /// Supertone's `_preprocess_text` for English: decomposed, symbols the
  /// model doesn't know turned into ones it does, closed with a full stop,
  /// and tagged with the language.
  static String preprocess(String text, {String language = 'en'}) {
    var t = unorm.nfkd(text);
    t = String.fromCharCodes(t.runes.where((r) => !_isEmoji(r)));
    _replacements.forEach((from, to) => t = t.replaceAll(from, to));
    for (final symbol in const ['♥', '☆', '♡', '©', r'\']) {
      t = t.replaceAll(symbol, '');
    }
    t = t
        .replaceAll('@', ' at ')
        .replaceAll('e.g.,', 'for example, ')
        .replaceAll('i.e.,', 'that is, ');
    for (final mark in const [',', '.', '!', '?', ';', ':', "'"]) {
      t = t.replaceAll(' $mark', mark);
    }
    while (t.contains('""')) {
      t = t.replaceAll('""', '"');
    }
    while (t.contains("''")) {
      t = t.replaceAll("''", "'");
    }
    t = t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
    if (t.isEmpty) {
      t = '.';
    } else if (!_closers.runes.contains(t.runes.last)) {
      t += '.';
    }
    return '<$language>$t</$language>';
  }

  static bool _isEmoji(int r) =>
      (r >= 0x1F600 && r <= 0x1F64F) ||
      (r >= 0x1F300 && r <= 0x1F5FF) ||
      (r >= 0x1F680 && r <= 0x1F6FF) ||
      (r >= 0x1F700 && r <= 0x1F7FF) ||
      (r >= 0x1F780 && r <= 0x1F7FF) ||
      (r >= 0x1F800 && r <= 0x1F8FF) ||
      (r >= 0x1F900 && r <= 0x1F9FF) ||
      (r >= 0x1FA00 && r <= 0x1FA6F) ||
      (r >= 0x1FA70 && r <= 0x1FAFF) ||
      (r >= 0x2600 && r <= 0x26FF) ||
      (r >= 0x2700 && r <= 0x27BF) ||
      (r >= 0x1F1E6 && r <= 0x1F1FF);

  /// The model's id for each character; 0 for one it has no id for.
  static List<int> textIds(String text, List<int> indexer) => [
        for (final r in text.runes)
          r < indexer.length ? math.max(0, indexer[r]) : 0,
      ];

  /// Standard normal noise (Box–Muller).
  static Float32List gaussian(int count, [math.Random? random]) {
    final rng = random ?? math.Random();
    final out = Float32List(count);
    for (var i = 0; i < count; i += 2) {
      final u1 = math.max(1e-12, rng.nextDouble());
      final u2 = rng.nextDouble();
      final r = math.sqrt(-2 * math.log(u1));
      out[i] = r * math.cos(2 * math.pi * u2);
      if (i + 1 < count) out[i + 1] = r * math.sin(2 * math.pi * u2);
    }
    return out;
  }

  /// 16-bit mono WAV, for players that take a file.
  static Uint8List wav(Float32List samples, int sampleRate,
      {double trailingSilence = 0}) {
    final silence = (trailingSilence * sampleRate).round();
    final frames = samples.length + silence;
    final bytes = ByteData(44 + frames * 2);
    void ascii(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        bytes.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    bytes.setUint32(4, 36 + frames * 2, Endian.little);
    ascii(8, 'WAVEfmt ');
    bytes.setUint32(16, 16, Endian.little);
    bytes.setUint16(20, 1, Endian.little);
    bytes.setUint16(22, 1, Endian.little);
    bytes.setUint32(24, sampleRate, Endian.little);
    bytes.setUint32(28, sampleRate * 2, Endian.little);
    bytes.setUint16(32, 2, Endian.little);
    bytes.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    bytes.setUint32(40, frames * 2, Endian.little);
    for (var i = 0; i < samples.length; i++) {
      bytes.setInt16(44 + i * 2, (samples[i].clamp(-1.0, 1.0) * 32767).round(),
          Endian.little);
    }
    return bytes.buffer.asUint8List();
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// The synthesiser in its own isolate, so making a line never stalls the
/// interface. One request at a time, in order; a request dropped while it
/// waits is skipped.
class SupertonicWorker {
  SupertonicWorker(this.directory);

  final String directory;
  Isolate? _isolate;
  SendPort? _send;
  ReceivePort? _receive;
  Future<void>? _starting;
  int _next = 0;
  final _pending = <int, Completer<(Float32List, int)>>{};

  /// Samples and their sample rate for [text], or null if [cancel] was
  /// called for it first.
  Future<(Float32List, int)?> synthesize(
      String text, String style, double speed, int id) async {
    await _start();
    final completer = Completer<(Float32List, int)>();
    _pending[id] = completer;
    _send!.send(['speak', id, text, style, speed]);
    try {
      return await completer.future;
    } on _Cancelled {
      return null;
    }
  }

  int nextId() => ++_next;

  /// Drops request [id]: it is skipped if it hasn't started.
  void cancel(int id) {
    _send?.send(['cancel', id]);
  }

  Future<void> _start() {
    return _starting ??= () async {
      final receive = ReceivePort();
      _receive = receive;
      final ready = Completer<SendPort>();
      receive.listen((message) {
        if (message is SendPort) {
          ready.complete(message);
          return;
        }
        final list = message as List;
        final completer = _pending.remove(list[1] as int);
        if (completer == null) return;
        switch (list[0]) {
          case 'done':
            final data = (list[2] as TransferableTypedData)
                .materialize()
                .asFloat32List();
            completer.complete((data, list[3] as int));
          case 'cancelled':
            completer.completeError(const _Cancelled());
          default:
            completer.completeError(StateError(list[2] as String));
        }
      });
      _isolate = await Isolate.spawn(_main, [receive.sendPort, directory],
          debugName: 'supertonic');
      _send = await ready.future;
    }();
  }

  /// Ends the isolate, letting the model go from memory.
  void unload() {
    _isolate?.kill(priority: Isolate.immediate);
    _receive?.close();
    for (final completer in _pending.values) {
      completer.completeError(const _Cancelled());
    }
    _pending.clear();
    _isolate = null;
    _send = null;
    _receive = null;
    _starting = null;
  }

  static Future<void> _main(List<Object> args) async {
    final reply = args[0] as SendPort;
    final directory = args[1] as String;
    final inbox = ReceivePort();
    reply.send(inbox.sendPort);
    SupertonicSynthesizer? synthesizer;
    final cancelled = <int>{};
    final queue = <List>[];
    var busy = false;

    Future<void> drain() async {
      if (busy) return;
      busy = true;
      while (queue.isNotEmpty) {
        final job = queue.removeAt(0);
        final id = job[1] as int;
        if (cancelled.remove(id)) {
          reply.send(['cancelled', id]);
          continue;
        }
        try {
          synthesizer ??= SupertonicSynthesizer.load(directory);
          final samples = synthesizer!.synthesize(
            job[2] as String,
            job[3] as String,
            job[4] as double,
            isCancelled: () => cancelled.contains(id),
          );
          reply.send([
            'done',
            id,
            TransferableTypedData.fromList([samples]),
            synthesizer!.sampleRate,
          ]);
        } on _Cancelled {
          cancelled.remove(id);
          reply.send(['cancelled', id]);
        } catch (e) {
          reply.send(['failed', id, e.toString()]);
        }
        // Lets cancel messages that arrived meanwhile be read.
        await Future<void>.delayed(Duration.zero);
      }
      busy = false;
    }

    await for (final message in inbox) {
      final list = message as List;
      if (list[0] == 'cancel') {
        cancelled.add(list[1] as int);
      } else {
        queue.add(list);
        unawaited(drain());
      }
    }
  }
}
