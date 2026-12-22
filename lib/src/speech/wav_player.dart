import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Plays a line of audio an engine made itself (Supertonic's, or a cloud
/// provider's) from a WAV file, which every audioplayers backend can open.
/// The native app's `PCMPlayer` does the same through AVAudioEngine.
class WavPlayer {
  /// Apart from other players' files: two engines each have a player, and one
  /// writing over the file the other is playing would change voices mid-line.
  static int _players = 0;
  final int _id = _players++;

  AudioPlayer? _audio;
  Completer<void>? _playing;
  StreamSubscription<void>? _completion;
  int _file = 0;

  /// Bumped by [stop], so a line still being written knows not to start.
  int _token = 0;

  bool get isPlaying => _playing != null;

  /// A breath after each line, as a reader takes, in seconds.
  static const pause = 0.12;

  /// Plays [wav] at [rate] (pitch kept) and completes once it has been
  /// heard or [stop] has cut it short.
  Future<void> play(Uint8List wav, double rate) async {
    final token = _token;
    final dir = await getTemporaryDirectory();
    // Two files in turn: the one playing is never the one being written.
    final file = File(p.join(dir.path, 'council-voice-$_id-${_file++ % 2}.wav'));
    await file.writeAsBytes(wav, flush: true);
    if (token != _token) return;

    final audio = _audio ??= AudioPlayer()..setReleaseMode(ReleaseMode.stop);
    final done = Completer<void>();
    _playing = done;
    try {
      await _completion?.cancel();
      _completion = audio.onPlayerComplete.listen((_) {
        if (!done.isCompleted) done.complete();
      });
      await audio.setPlaybackRate(rate);
      if (done.isCompleted || token != _token) return;
      await audio.play(DeviceFileSource(file.path));
      if (token != _token) await audio.stop();
      await done.future;
    } finally {
      // However it ended. A line the device refused to play isn't playing.
      if (identical(_playing, done)) _playing = null;
    }
  }

  Future<void> stop() async {
    _token++;
    final playing = _playing;
    _playing = null;
    if (playing != null && !playing.isCompleted) playing.complete();
    await _audio?.stop();
  }

  void dispose() {
    _completion?.cancel();
    _audio?.dispose();
    _audio = null;
  }
}

/// 16-bit mono WAV of [samples], with [trailingSilence] seconds after.
Uint8List wavBytes(Float32List samples, int sampleRate,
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

/// 16-bit little-endian PCM (the first of [channels]) as samples.
Float32List pcm16Samples(Uint8List data, {int channels = 1}) {
  final view = ByteData.sublistView(data);
  final stride = 2 * (channels < 1 ? 1 : channels);
  final count = data.length ~/ stride;
  final out = Float32List(count);
  for (var i = 0; i < count; i++) {
    out[i] = view.getInt16(i * stride, Endian.little) / 32768;
  }
  return out;
}

/// Samples and sample rate from a WAV of 16-bit PCM, or null if [data]
/// isn't one.
(Float32List, int)? readWav(Uint8List data) {
  if (data.length < 12 ||
      String.fromCharCodes(data.sublist(0, 4)) != 'RIFF' ||
      String.fromCharCodes(data.sublist(8, 12)) != 'WAVE') {
    return null;
  }
  final view = ByteData.sublistView(data);
  var offset = 12;
  var rate = 0, channels = 1, bits = 16;
  while (offset + 8 <= data.length) {
    final id = String.fromCharCodes(data.sublist(offset, offset + 4));
    var size = view.getUint32(offset + 4, Endian.little);
    final body = offset + 8;
    if (id == 'fmt ' && body + 16 <= data.length) {
      channels = view.getUint16(body + 2, Endian.little);
      rate = view.getUint32(body + 4, Endian.little);
      bits = view.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      // Streamed WAVs may give a placeholder size: read to the end.
      if (size == 0 || size == 0xFFFFFFFF || body + size > data.length) {
        size = data.length - body;
      }
      if (bits != 16 || rate <= 0) return null;
      return (
        pcm16Samples(Uint8List.sublistView(data, body, body + size),
            channels: channels),
        rate,
      );
    }
    offset = body + size + (size & 1);
  }
  return null;
}
