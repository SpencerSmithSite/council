import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// One file of the model, pinned by size and SHA-256.
class SupertonicFile {
  const SupertonicFile(this.path, this.bytes, this.sha256);

  /// Relative to the model directory and to the repository root.
  final String path;
  final int bytes;
  final String sha256;
}

/// Supertonic 3, by Supertone: a 99M-parameter text-to-speech model that
/// reads raw text (no phonemiser, so nothing GPL comes with it), with ten
/// voices. The native app pins the same files
/// (apple/CouncilCore/Sources/CouncilCore/Speech/SupertonicModel.swift).
///
/// Fetched from Hugging Face at a pinned commit; every file is checked
/// against its size and SHA-256 before the model counts as downloaded. The
/// weights are under the OpenRAIL-M licence, which is downloaded with them
/// and shown in Settings.
class SupertonicModel {
  static const id = 'supertonic-3';
  static const repository = 'supertone-oss-archive/supertonic-3';
  static const revision = 'aafc6e32416a594460b32413efc49d7fe4ce6d46';
  static const licensePath = 'LICENSE';
  static final licenseUrl =
      Uri.parse('https://huggingface.co/$repository/blob/$revision/LICENSE');

  /// The ten voice styles. The names are Council's: Supertone numbers them
  /// F1–F5 and M1–M5.
  static const voices = <(String, String)>[
    ('F1', 'Ada'),
    ('F2', 'Beatrice'),
    ('F3', 'Clara'),
    ('F4', 'Dorothy'),
    ('F5', 'Eleanor'),
    ('M1', 'Alfred'),
    ('M2', 'Bernard'),
    ('M3', 'Cedric'),
    ('M4', 'Desmond'),
    ('M5', 'Edmund'),
  ];

  /// The four ONNX files are LFS objects, whose ids are their SHA-256; the
  /// JSON files and the licence were hashed from the same commit.
  static const files = <SupertonicFile>[
    SupertonicFile('LICENSE', 15007,
        '0d944a9110fed9a9602d60e0423a272903e7bd21ab060490774efc77c2275e9f'),
    SupertonicFile('onnx/tts.json', 8253,
        '42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09'),
    SupertonicFile('onnx/unicode_indexer.json', 277676,
        '9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f'),
    SupertonicFile('onnx/duration_predictor.onnx', 3700147,
        'c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db'),
    SupertonicFile('onnx/text_encoder.onnx', 36416150,
        'c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff'),
    SupertonicFile('onnx/vector_estimator.onnx', 256534781,
        '883ac868ea0275ef0e991524dc64f16b3c0376efd7c320af6b53f5b780d7c61c'),
    SupertonicFile('onnx/vocoder.onnx', 101424195,
        '085de76dd8e8d5836d6ca66826601f615939218f90e519f70ee8a36ed2a4c4ba'),
    SupertonicFile('voice_styles/F1.json', 292046,
        'bbdec6ee00231c2c742ad05483df5334cab3b52fda3ba38e6a07059c4563dbc2'),
    SupertonicFile('voice_styles/F2.json', 292423,
        '7c722c6a72707b1a77f035d67f0d1351ba187738e06f7683e8c72b1df3477fc6'),
    SupertonicFile('voice_styles/F3.json', 290794,
        '12f6ef2573baa2defa1128069cb59f203e3ab67c92af77b42df8a0e3a2f7c6ab'),
    SupertonicFile('voice_styles/F4.json', 291808,
        'c2fa764c1225a76dfc3e2c73e8aa4f70d9ee48793860eb34c295fff01c2e032b'),
    SupertonicFile('voice_styles/F5.json', 291479,
        '45966e73316415626cf41a7d1c6f3b4c70dbc1ba2bee5c1978ef0ce33244fc8d'),
    SupertonicFile('voice_styles/M1.json', 291748,
        'e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b'),
    SupertonicFile('voice_styles/M2.json', 292055,
        'b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50'),
    SupertonicFile('voice_styles/M3.json', 290198,
        'ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b'),
    SupertonicFile('voice_styles/M4.json', 291522,
        'ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303'),
    SupertonicFile('voice_styles/M5.json', 291469,
        'dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2'),
  ];

  static int get downloadBytes =>
      files.fold(0, (sum, file) => sum + file.bytes);

  /// "397 MB": decimal units, as file managers show sizes.
  static String size(int bytes) {
    final mb = bytes / 1000000;
    if (mb < 1000) return '${mb.round()} MB';
    return '${(bytes / 1000000000).toStringAsFixed(1)} GB';
  }

  static Uri url(SupertonicFile file) => Uri.parse(
      'https://huggingface.co/$repository/resolve/$revision/${file.path}');
}

/// Where a download has got to.
class SupertonicProgress {
  const SupertonicProgress(this.completedBytes, this.totalBytes);
  final int completedBytes;
  final int totalBytes;
  double get fraction =>
      totalBytes > 0 ? (completedBytes / totalBytes).clamp(0, 1) : 0;
  int get percent => (fraction * 100).floor();
}

/// The model on disk, and how it gets there.
///
/// Layout, under `root`:
///
///     supertonic-3/             complete and verified
///       council-model.json      written last: id and revision
///     .downloads/supertonic-3/  in progress (or interrupted)
///       onnx/vocoder.onnx.part  resumed from its length
///
/// The model only appears at `supertonic-3/` by renaming the staging
/// directory once every file has matched its size and SHA-256, so a broken
/// download never looks installed. The same layout as the native app's
/// `LocalModelStore`.
class SupertonicStore {
  SupertonicStore({
    required this.root,
    http.Client? client,
    this.files = SupertonicModel.files,
  }) : _client = client ?? http.Client();

  final Directory root;
  final http.Client _client;

  /// What makes up the model: `SupertonicModel.files` except in tests.
  final List<SupertonicFile> files;

  static const markerName = 'council-model.json';

  /// How long the server may say nothing before the download is called
  /// interrupted. What has arrived is kept, so trying again carries on.
  static const stall = Duration(minutes: 1);
  static const _interrupted = SupertonicDownloadException(
      'the download was interrupted. Try again to continue where it stopped');

  static Future<SupertonicStore> standard() async {
    final support = await getApplicationSupportDirectory();
    return SupertonicStore(
        root: Directory(p.join(support.path, 'SpeechModels')));
  }

  Directory get directory => Directory(p.join(root.path, SupertonicModel.id));
  Directory get _staging =>
      Directory(p.join(root.path, '.downloads', SupertonicModel.id));

  /// Whether the model is downloaded and of the pinned revision. A few
  /// stats; hashes are checked when the download finishes.
  bool isDownloaded() {
    final marker = File(p.join(directory.path, markerName));
    if (!marker.existsSync()) return false;
    try {
      final json = jsonDecode(marker.readAsStringSync()) as Map;
      if (json['id'] != SupertonicModel.id ||
          json['revision'] != SupertonicModel.revision) {
        return false;
      }
    } catch (_) {
      return false;
    }
    return files.every((file) {
      final f = File(p.join(directory.path, file.path));
      return f.existsSync() && f.lengthSync() == file.bytes;
    });
  }

  /// Bytes on disk, complete or partial: what deleting frees.
  int bytesOnDisk() => _size(directory) + _size(_staging);

  static int _size(Directory dir) {
    if (!dir.existsSync()) return 0;
    var total = 0;
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is File) total += entity.lengthSync();
    }
    return total;
  }

  Future<void> delete() async {
    for (final dir in [directory, _staging]) {
      if (dir.existsSync()) await dir.delete(recursive: true);
    }
  }

  /// Downloads the model, resuming what an earlier attempt left. Completes
  /// once it is installed; [isCancelled] is polled between chunks and makes
  /// the download stop, keeping what has arrived.
  Future<void> download({
    void Function(SupertonicProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (isDownloaded()) return;
    final total = files.fold(0, (sum, file) => sum + file.bytes);
    await _staging.create(recursive: true);
    var completed = 0;
    for (final file in files) {
      final destination = File(p.join(_staging.path, file.path));
      // From an earlier attempt, so checked again: it may have been fetched
      // for another edition of the voices, and size alone wouldn't show it.
      if (await _isWhole(destination, file)) {
        completed += file.bytes;
        continue;
      }
      // Before the right one is fetched, not after: both may not fit.
      if (destination.existsSync()) await destination.delete();
      final base = completed;
      await _fetch(file, destination,
          onBytes: (n) => onProgress?.call(SupertonicProgress(base + n, total)),
          isCancelled: isCancelled);
      completed += file.bytes;
      onProgress?.call(SupertonicProgress(completed, total));
    }
    await File(p.join(_staging.path, markerName)).writeAsString(jsonEncode({
      'id': SupertonicModel.id,
      'repository': SupertonicModel.repository,
      'revision': SupertonicModel.revision,
    }));
    if (directory.existsSync()) await directory.delete(recursive: true);
    await _staging.rename(directory.path);
    final downloads = Directory(p.join(root.path, '.downloads'));
    if (downloads.existsSync() && downloads.listSync().isEmpty) {
      await downloads.delete();
    }
  }

  static Future<bool> _isWhole(File at, SupertonicFile file) async {
    if (!at.existsSync() || at.lengthSync() != file.bytes) return false;
    final digest = await sha256.bind(at.openRead()).first;
    return digest.toString() == file.sha256;
  }

  Future<void> _fetch(
    SupertonicFile file,
    File destination, {
    required void Function(int) onBytes,
    bool Function()? isCancelled,
  }) async {
    final part = File('${destination.path}.part');
    await part.parent.create(recursive: true);
    var offset = part.existsSync() ? part.lengthSync() : 0;
    if (offset > file.bytes) {
      await part.delete();
      offset = 0;
    }

    if (offset < file.bytes) {
      // Giving up on an answer ends the request too, rather than leaving it
      // waiting beside the next try.
      final giveUp = Completer<void>();
      final request = http.AbortableRequest('GET', SupertonicModel.url(file),
          abortTrigger: giveUp.future);
      if (offset > 0) request.headers['Range'] = 'bytes=$offset-';
      final response = await _client.send(request).timeout(stall,
          onTimeout: () {
        giveUp.complete();
        throw _interrupted;
      });
      final IOSink sink;
      if (response.statusCode == 206 && offset > 0) {
        sink = part.openWrite(mode: FileMode.append);
      } else if (response.statusCode == 200) {
        // A server that ignores Range sends the whole file.
        offset = 0;
        sink = part.openWrite();
      } else {
        throw SupertonicDownloadException(
            'the server answered ${response.statusCode} for ${file.path}');
      }
      var lastReported = offset;
      try {
        await for (final chunk in response.stream.timeout(stall,
            onTimeout: (sink) => sink
              ..addError(_interrupted)
              ..close())) {
          if (isCancelled?.call() ?? false) throw const SupertonicCancelled();
          sink.add(chunk);
          offset += chunk.length;
          if (offset > file.bytes) {
            throw SupertonicDownloadException('${file.path} arrived damaged');
          }
          if (offset - lastReported >= 1 << 20) {
            lastReported = offset;
            onBytes(offset);
          }
        }
      } finally {
        await sink.close();
      }
    }
    if (offset != file.bytes) {
      throw _interrupted;
    }
    final digest = await sha256.bind(part.openRead()).first;
    if (digest.toString() != file.sha256) {
      await part.delete();
      throw SupertonicDownloadException('${file.path} arrived damaged');
    }
    if (destination.existsSync()) await destination.delete();
    await part.rename(destination.path);
  }
}

class SupertonicDownloadException implements Exception {
  const SupertonicDownloadException(this.reason);
  final String reason;
  @override
  String toString() => 'Could not download the natural voices: $reason.';
}

class SupertonicCancelled implements Exception {
  const SupertonicCancelled();
}
