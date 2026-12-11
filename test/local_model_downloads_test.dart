import 'dart:async';

import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:council/src/services/inference/local_model_backend.dart';
import 'package:council/src/services/inference/local_model_downloads.dart';

LocalModelChoice model(String id) => LocalModelChoice(
      id: id,
      name: id,
      fileName: '$id.litertlm',
      repository: 'litert-community/$id',
      revision: 'a' * 40,
      sha256: 'b' * 64,
      approximateSize: '1 MB',
      downloadMb: 1,
      ramMb: 1,
      minDeviceRamMb: 1,
      minPhoneRamMb: 1,
      maxTokens: 1,
      contextBudgetChars: 1,
      note: '',
      modelType: ModelType.qwen3,
      fileType: ModelFileType.litertlm,
    );

/// A download that reports what it is told to and ends when cancelled, the
/// way `CancelToken` ends a real one.
class FakeDownload {
  final controller = StreamController<int>();
  FakeDownload(CancelToken token) {
    token.whenCancelled.then((_) {
      controller.addError(DownloadCancelledException('cancelled', StackTrace.current));
      controller.close();
    });
  }
}

void main() {
  final downloads = LocalModelDownloads.instance;
  late Map<String, FakeDownload> started;

  setUp(() {
    downloads.resetForTesting();
    started = {};
    downloads.installer = (choice, token) {
      final fake = FakeDownload(token);
      started[choice.id] = fake;
      return fake.controller.stream;
    };
  });

  tearDown(downloads.resetForTesting);

  test('reports progress and ends installed', () async {
    final done = downloads.start(model('a'));
    started['a']!.controller.add(40);
    await pumpEventQueue();
    expect(downloads.progressOf('a'), 40);
    expect(downloads.isRunning('a'), isTrue);

    started['a']!.controller.add(100);
    await started['a']!.controller.close();
    expect(await done, isTrue);
    expect(downloads.isRunning('a'), isFalse);
    expect(downloads.errorOf('a'), isNull);
  });

  test('a second start joins the running download', () async {
    final first = downloads.start(model('a'));
    final second = downloads.start(model('a'));
    expect(started.length, 1);
    await started['a']!.controller.close();
    expect(await first, isTrue);
    expect(await second, isTrue);
  });

  test('cancelling ends it without an error for the reader', () async {
    // Onboarding: the reader picked another size while this one ran.
    final done = downloads.start(model('a'));
    downloads.cancel('a');
    expect(await done, isFalse);
    expect(downloads.isRunning('a'), isFalse);
    expect(downloads.errorOf('a'), isNull);
    expect(downloads.runningIds, isEmpty);
  });

  test('cancelling one leaves the other running', () async {
    final a = downloads.start(model('a'));
    downloads.start(model('b'));
    downloads.cancel('a');
    expect(await a, isFalse);
    expect(downloads.runningIds, ['b']);
  });

  test('starting again after a cancel downloads afresh', () async {
    final first = downloads.start(model('a'));
    final firstFake = started['a']!;
    downloads.cancel('a');
    final again = downloads.start(model('a'));
    expect(await first, isFalse);
    await pumpEventQueue();
    expect(identical(started['a'], firstFake), isFalse);
    await started['a']!.controller.close();
    expect(await again, isTrue);
  });

  test('a failed download keeps its reason', () async {
    final done = downloads.start(model('a'));
    started['a']!.controller.addError(Exception('Could not download a.'));
    await started['a']!.controller.close();
    expect(await done, isFalse);
    expect(downloads.errorOf('a'), contains('Could not download a.'));
  });

  test('a download stopped by something else says so', () async {
    final done = downloads.start(model('a'));
    started['a']!
        .controller
        .addError(DownloadCancelledException('system', StackTrace.current));
    await started['a']!.controller.close();
    expect(await done, isFalse);
    expect(downloads.errorOf('a'), contains('stopped before it finished'));
  });

  test('startIf shows the download starting while its checks run', () async {
    final checks = Completer<bool>();
    final pending = downloads.startIf(model('a'), () => checks.future);
    await pumpEventQueue();
    expect(downloads.progressOf('a'), 0);
    expect(started, isEmpty);
    checks.complete(true);
    final done = await pending;
    expect(done, isNotNull);
    expect(downloads.isRunning('a'), isTrue);
    await started['a']!.controller.close();
    expect(await done!, isTrue);
  });

  test('startIf starts nothing, and clears the start, when told no', () async {
    expect(await downloads.startIf(model('a'), () async => false), isNull);
    expect(downloads.progressOf('a'), isNull);
    expect(started, isEmpty);
  });
}
