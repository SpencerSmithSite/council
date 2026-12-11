import 'dart:io';

import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_gemma_litertlm/flutter_gemma_litertlm.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:council/src/services/device_memory.dart';
import 'package:council/src/services/inference/local_model_backend.dart';

/// A downloaded model answers a question, through the app's own backend, on
/// the machine this runs on.
///
/// Written for Windows, where asking any model a question crashed the app:
/// the engine tried the graphics chip first, and LiteRT-LM 0.14's graphics
/// path takes the process down on Windows. A crash cannot be caught or
/// asserted on, so the only real proof of the fix is a model answering on
/// Windows, which is what `.github/workflows/local-model.yml` runs this for.
///
/// Opt-in, because it downloads the weights (500 MB for the default model):
///
///     flutter test integration_test/local_model_answer_test.dart -d windows \
///       --dart-define=RUN_LOCAL_MODEL=true \
///       --dart-define=LOCAL_MODEL_ID=qwen3-4b-2507
const _run = bool.fromEnvironment('RUN_LOCAL_MODEL');
const _modelId =
    String.fromEnvironment('LOCAL_MODEL_ID', defaultValue: 'qwen3-0.6b');

const _sources = '''
Relevant sources:

[1] Matthew 3:16 — And Jesus, when he was baptized, went up straightway out of
the water: and, lo, the heavens were opened unto him.

[2] Westminster Confession XXVIII.1 — Baptism is a sacrament of the New
Testament, ordained by Jesus Christ.
''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final model = LocalModelChoice.byId(_modelId);

  setUpAll(() async {
    if (!_run) return;
    await FlutterGemma.initialize(inferenceEngines: const [LiteRtLmEngine()]);
    if (!await model.isInstalled()) {
      // ignore: avoid_print
      print('Downloading ${model.name} (${model.approximateSize})…');
      var last = -1;
      await for (final percent in model.install()) {
        if (percent ~/ 10 != last) {
          last = percent ~/ 10;
          // ignore: avoid_print
          print('  $percent%');
        }
      }
    }
  });

  testWidgets('reads how much memory this machine has', (_) async {
    final mb = await DeviceMemory.totalMb();
    // ignore: avoid_print
    print('Total memory: ${mb ?? 'unknown'} MB');
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      expect(mb, isNotNull);
      expect(mb, greaterThan(1000));
    }
  });

  testWidgets('answers a question', (_) async {
    if (!_run) {
      markTestSkipped(
        'Needs real weights — pass --dart-define=RUN_LOCAL_MODEL=true.',
      );
      return;
    }

    final started = DateTime.now();
    DateTime? firstChunk;
    final buffer = StringBuffer();
    await for (final chunk in LocalModelBackend(choice: model).generate(
      prompt: '$_sources\nUser question: What happened when Jesus was '
          'baptized?\n\nAnswer in two sentences using the sources. Cite them '
          'as [1] and [2].',
      system: 'You are a theological research assistant.',
    )) {
      firstChunk ??= DateTime.now();
      buffer.write(chunk);
    }
    final ended = DateTime.now();
    final answer = buffer.toString();

    // ignore: avoid_print
    print('Model: ${model.name}\n'
        'Ran on: ${LocalModelBackend.loadedOn?.name ?? 'unreported'}\n'
        'First text after: ${firstChunk!.difference(started).inSeconds} s\n'
        'Whole answer after: ${ended.difference(started).inSeconds} s\n'
        '--- answer ---\n$answer\n--- end ---');

    expect(answer.trim(), isNotEmpty);
    if (Platform.isWindows) {
      expect(LocalModelBackend.loadedOn, PreferredBackend.cpu);
    }
  }, timeout: const Timeout(Duration(minutes: 30)));
}
