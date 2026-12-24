import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:council/src/speech/supertonic_engine.dart';
import 'package:council/src/speech/supertonic_model.dart';
import 'package:council/src/speech/supertonic_synthesizer.dart';
import 'package:council/src/speech/wav_player.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('catalogue', () {
    test('every file is pinned with a real hash', () {
      expect(SupertonicModel.revision, hasLength(40));
      for (final file in SupertonicModel.files) {
        expect(file.sha256, matches(RegExp(r'^[0-9a-f]{64}$')),
            reason: file.path);
        expect(file.sha256, isNot('0' * 64),
            reason: '${file.path} has no hash yet');
        expect(file.bytes, greaterThan(0));
      }
      expect(SupertonicModel.files.map((f) => f.path).toSet(),
          hasLength(SupertonicModel.files.length));
    });

    test('every voice has its style file, and the licence comes too', () {
      final paths = SupertonicModel.files.map((f) => f.path).toSet();
      expect(SupertonicModel.voices, hasLength(10));
      for (final (file, _) in SupertonicModel.voices) {
        expect(paths, contains('voice_styles/$file.json'));
      }
      expect(paths, contains(SupertonicModel.licensePath));
    });

    test('the download size is shown in decimal megabytes', () {
      expect(SupertonicModel.size(397000000), '397 MB');
      expect(SupertonicModel.size(2300000000), '2.3 GB');
    });
  });

  group('text', () {
    test('is tagged and closed as Supertone does', () {
      expect(
        SupertonicSynthesizer.preprocess(
            'In the beginning God created the heaven and the earth'),
        '<en>In the beginning God created the heaven and the earth.</en>',
      );
      expect(SupertonicSynthesizer.preprocess('“Who is he?”  he asked'),
          '<en>"Who is he?" he asked.</en>');
      expect(SupertonicSynthesizer.preprocess('faith — and works , together.'),
          '<en>faith - and works, together.</en>');
      expect(SupertonicSynthesizer.preprocess("The Lord's day;"),
          "<en>The Lord's day;</en>");
    });

    test('accented letters are decomposed', () {
      expect(SupertonicSynthesizer.preprocess('naïve').runes, contains(0x0308));
    });

    test('unknown characters get id zero', () {
      expect(
          SupertonicSynthesizer.textIds('\u0000\u0001\u0002\u0003', [-1, 5, 7]),
          [0, 5, 7, 0]);
    });
  });

  test('speed uses the model up to one and a half', () {
    expect(SupertonicEngine.modelSpeed(1), SupertonicSynthesizer.naturalSpeed);
    expect(SupertonicEngine.tempo(1), 1);
    expect(SupertonicEngine.tempo(0.75), 1);
    expect(SupertonicEngine.modelSpeed(2),
        SupertonicSynthesizer.naturalSpeed * 1.5);
    expect(SupertonicEngine.tempo(2), closeTo(4 / 3, 1e-9));
  });

  test('noise is standard normal', () {
    final noise = SupertonicSynthesizer.gaussian(20001, math.Random(7));
    expect(noise, hasLength(20001));
    final mean = noise.reduce((a, b) => a + b) / noise.length;
    final variance =
        noise.fold(0.0, (s, v) => s + (v - mean) * (v - mean)) / noise.length;
    expect(mean.abs(), lessThan(0.05));
    expect((variance - 1).abs(), lessThan(0.05));
  });

  test('a WAV carries its samples and a breath of silence', () {
    final wav = wavBytes(Float32List.fromList([0, 1, -1, 0.5]), 100,
        trailingSilence: 0.1);
    final data = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(data.getUint32(24, Endian.little), 100);
    expect(data.getUint32(40, Endian.little), (4 + 10) * 2);
    expect(data.getInt16(46, Endian.little), 32767);
    expect(data.getInt16(48, Endian.little), -32767);
    expect(wav.length, 44 + 14 * 2);
  });

  group('store', () {
    late Directory root;
    final bodies = {
      'a.json': List<int>.generate(3000, (i) => i % 251),
      'onnx/b.onnx': List<int>.generate(5000, (i) => (i * 7) % 253),
    };
    final files = [
      for (final entry in bodies.entries)
        SupertonicFile(entry.key, entry.value.length,
            sha256.convert(entry.value).toString()),
    ];

    setUp(() => root = Directory.systemTemp.createTempSync('supertonic'));
    tearDown(() => root.deleteSync(recursive: true));

    MockClient server({List<String>? ranges, bool cut = false}) =>
        MockClient.streaming((request, _) async {
          final path = request.url.path
              .split('/resolve/')
              .last
              .split('/')
              .skip(1)
              .join('/');
          final body = bodies[path]!;
          final range = request.headers['Range'];
          ranges?.add('$path ${range ?? '-'}');
          if (range != null) {
            final from = int.parse(range.substring(6, range.length - 1));
            return http.StreamedResponse(Stream.value(body.sublist(from)), 206);
          }
          final sent = cut ? body.sublist(0, body.length ~/ 2) : body;
          return http.StreamedResponse(Stream.value(sent), 200);
        });

    test('installs only once every file has its hash', () async {
      final store = SupertonicStore(root: root, client: server(), files: files);
      expect(store.isDownloaded(), isFalse);
      await store.download();
      expect(store.isDownloaded(), isTrue);
      expect(File('${store.directory.path}/onnx/b.onnx').readAsBytesSync(),
          bodies['onnx/b.onnx']);
      expect(Directory('${root.path}/.downloads').existsSync(), isFalse);
      await store.delete();
      expect(store.isDownloaded(), isFalse);
      expect(store.bytesOnDisk(), 0);
    });

    test('an interrupted file resumes with a range request', () async {
      await expectLater(
        SupertonicStore(root: root, client: server(cut: true), files: files)
            .download(),
        throwsA(isA<SupertonicDownloadException>()),
      );
      final ranges = <String>[];
      final store = SupertonicStore(
          root: root, client: server(ranges: ranges), files: files);
      expect(store.bytesOnDisk(), 1500);
      await store.download();
      expect(store.isDownloaded(), isTrue);
      expect(ranges, ['a.json bytes=1500-', 'onnx/b.onnx -']);
    });

    test('a finished file of another edition is fetched again', () async {
      final staged = File('${root.path}/.downloads/supertonic-3/a.json');
      staged.parent.createSync(recursive: true);
      staged.writeAsBytesSync(List.filled(3000, 7));
      final store = SupertonicStore(root: root, client: server(), files: files);
      await store.download();
      expect(File('${store.directory.path}/a.json').readAsBytesSync(),
          bodies['a.json']);
    });

    test('a damaged file is thrown away', () async {
      final bad = [
        SupertonicFile('a.json', 3000, '1' * 64),
      ];
      final store = SupertonicStore(root: root, client: server(), files: bad);
      await expectLater(
          store.download(), throwsA(isA<SupertonicDownloadException>()));
      expect(store.isDownloaded(), isFalse);
      expect(
          File('${root.path}/.downloads/supertonic-3/a.json.part').existsSync(),
          isFalse);
    });
  });
}
