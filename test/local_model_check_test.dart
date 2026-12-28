import 'dart:async';
import 'dart:io';

import 'package:council/src/services/inference/inference_backend.dart';
import 'package:council/src/services/inference/local_model_backend.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// A downloaded model is used only once its own file has been found and is
/// the one that was published.
void main() {
  late Directory temp;
  setUp(() async => temp = await Directory.systemTemp.createTemp('model'));
  tearDown(() => temp.delete(recursive: true));

  const model = LocalModelChoice(
    id: 'm',
    name: 'Model M',
    fileName: 'm.litertlm',
    repository: 'litert-community/m',
    revision: 'r',
    // Of the three bytes "abc".
    sha256: 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    approximateSize: '1 MB',
    downloadMb: 1,
    ramMb: 1,
    minDeviceRamMb: 1,
    maxTokens: 1,
    contextBudgetChars: 1,
    note: '',
    modelType: ModelType.qwen3,
    fileType: ModelFileType.litertlm,
  );

  Future<String> write(String name, String text) async {
    final file = File(p.join(temp.path, name));
    await file.writeAsString(text);
    return file.path;
  }

  test('the published file passes', () async {
    expect(await model.problemWith({'k': await write('m.litertlm', 'abc')}),
        isNull);
  });

  test('anything else is refused, and says why', () async {
    expect(await model.problemWith({'k': await write('m.litertlm', 'abd')}),
        contains('arrived damaged'));
    const unknown = 'could not be checked';
    expect(await model.problemWith(null), contains(unknown));
    expect(await model.problemWith({}), contains(unknown));
    // Another model's file, one whose name only ends the same way included.
    expect(await model.problemWith({'k': await write('other.litertlm', 'abc')}),
        contains(unknown));
    expect(await model.problemWith({'k': await write('xm.litertlm', 'abc')}),
        contains(unknown));
    expect(
        await model.problemWith({'k': p.join(temp.path, 'gone', 'm.litertlm')}),
        contains(unknown));
  });

  group('a model on the device', () {
    const other = LocalModelChoice(
      id: 'o',
      name: 'Model O',
      fileName: 'o.litertlm',
      repository: 'litert-community/o',
      revision: 'r',
      sha256:
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      approximateSize: '1 MB',
      downloadMb: 1,
      ramMb: 1,
      minDeviceRamMb: 1,
      maxTokens: 1,
      contextBudgetChars: 1,
      note: '',
      modelType: ModelType.qwen3,
      fileType: ModelFileType.litertlm,
    );
    late _Files files;

    /// Another file published under the same name.
    LocalModelChoice revision(String sha256) => LocalModelChoice(
          id: 'm',
          name: 'Model M',
          fileName: model.fileName,
          repository: model.repository,
          revision: 'next',
          sha256: sha256,
          approximateSize: '1 MB',
          downloadMb: 1,
          ramMb: 1,
          minDeviceRamMb: 1,
          maxTokens: 1,
          contextBudgetChars: 1,
          note: '',
          modelType: ModelType.qwen3,
          fileType: ModelFileType.litertlm,
        );

    /// As Council being closed and opened: what was written down stays.
    void relaunch() => LocalModelChoice.forgetChecks();

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      relaunch();
      LocalModelChoice.files = files = _Files(temp);
    });
    tearDown(() => LocalModelChoice.files = const LocalModelFiles());

    test('from before checks were made is checked once, then known', () async {
      await write('m.litertlm', 'abc');
      expect(await model.isInstalled(), isTrue);
      expect(files.readings, 1);
      relaunch();
      expect(await model.isInstalled(), isTrue);
      expect(files.readings, 1);
    });

    /// What a cancelled download does that the system finishes anyway: another
    /// file in the place of the one that passed, and nobody told.
    Future<void> finishLate(String text) async {
      final file = File(await write('m.litertlm', text));
      await file.setLastModified(DateTime.now().add(const Duration(hours: 1)));
    }

    for (final again in [false, true]) {
      test(
          'that is replaced behind Council is checked again, '
          '${again ? 'in the next launch' : 'in this one'}', () async {
        files.published = 'abc';
        await model.install().drain<void>();
        await model.makeActive();
        files.readings = 0;
        await finishLate('abd');
        if (again) {
          SharedPreferences.resetStatic();
          relaunch();
        }
        expect(await model.isInstalled(), isFalse);
        expect(await model.isInstalled(), isFalse);
        expect(files.readings, 1);
        await expectLater(
            model.makeActive(), throwsA(isA<InferenceException>()));

        // Downloading puts the published one back.
        expect(await model.install().toList(), [100]);
        expect(await model.isInstalled(), isTrue);
      });
    }

    test('that gives way to one of its size and time is checked again',
        () async {
      final path = await write('m.litertlm', 'abc');
      final written = DateTime(2026, 12, 25, 9);
      await File(path).setLastModified(written);
      expect(await model.isInstalled(), isTrue);
      relaunch();
      expect(await model.isInstalled(), isTrue);
      expect(files.readings, 1);

      // Windows gives times in whole seconds.
      await Future<void>.delayed(
          Duration(milliseconds: Platform.isWindows ? 1100 : 20));
      final next = File(await write('next', 'abd'));
      await next.setLastModified(written);
      await next.rename(path);
      relaunch();
      expect(await model.isInstalled(), isFalse);
      expect(files.readings, 2);
    });

    test('that is replaced by the published file passes again', () async {
      await write('m.litertlm', 'abc');
      expect(await model.isInstalled(), isTrue);
      await finishLate('abc');
      expect(await model.isInstalled(), isTrue);
      expect(files.readings, 2);
      relaunch();
      expect(await model.isInstalled(), isTrue);
      expect(files.readings, 2);
      expect(
          (await SharedPreferences.getInstance())
              .getStringList(LocalModelChoice.checkedKey),
          hasLength(1));
    });

    test('that is replaced while it is read has not passed', () async {
      await write('m.litertlm', 'abc');
      files.afterReading = () => finishLate('abd');
      expect(await model.isInstalled(), isFalse);
      relaunch();
      expect(await model.isInstalled(), isFalse);
    });

    test('that was never the published file is not taken for it', () async {
      await write('m.litertlm', 'an older file');
      expect(await model.isInstalled(), isFalse);
      expect(await model.isInstalled(), isFalse);
      expect(files.readings, 1, reason: 'gigabytes, not read at every look');
      await expectLater(
          model.makeActive(), throwsA(isA<InferenceException>()));
      expect(files.active, isNull);

      // Downloading replaces it, though one of its name is here.
      files.published = 'abc';
      expect(await model.install().toList(), [100]);
      expect(await model.isInstalled(), isTrue);
    });

    test('that cannot be read is not taken for good, and is tried again',
        () async {
      await write('m.litertlm', 'abc');
      files.unreadable = true;
      expect(await model.isInstalled(), isFalse);
      files.unreadable = false;
      expect(await model.isInstalled(), isTrue);
    });

    test('is checked at the next launch if Council was closed first', () async {
      // Downloaded, and nothing written down about it.
      files.published = 'abd';
      await files.download(model, (_) {}, null);
      expect(await model.isInstalled(), isFalse);
      await write('m.litertlm', 'abc');
      relaunch();
      expect(await model.isInstalled(), isTrue);
    });

    test('that arrives damaged is removed', () async {
      files.published = 'abd';
      await expectLater(
          model.install(),
          emitsInOrder([
            emitsError(isA<InferenceException>()
                .having((e) => e.message, 'message', contains('damaged'))),
            emitsDone
          ]));
      expect(await model.isOnDevice(), isFalse);
      relaunch();
      expect(await model.isInstalled(), isFalse);
    });

    test('keeps its place while its record cannot be cleared', () async {
      final store = _RefusingStore();
      SharedPreferencesStorePlatform.instance = store;
      SharedPreferences.resetStatic();
      await write('m.litertlm', 'abc');
      expect(await model.isInstalled(), isTrue);

      // Another file in its place would be trusted on the old one's record.
      store.refuses = true;
      await expectLater(model.uninstall(), throwsStateError);
      expect(await model.isOnDevice(), isTrue);

      // The same if the file has gone by itself: nothing is fetched.
      await File(p.join(temp.path, 'm.litertlm')).delete();
      files.published = 'abd';
      await expectLater(model.install(), emitsThrough(emitsError(anything)));
      expect(await model.isOnDevice(), isFalse);

      // Cleared at last, and Council closed before the new file is checked.
      store.refuses = false;
      await write('m.litertlm', 'abc');
      await model.uninstall();
      await files.download(model, (_) {}, null);
      SharedPreferences.resetStatic();
      relaunch();
      files.readings = 0;
      expect(await model.isInstalled(), isFalse);
      expect(files.readings, 1);
    });

    test('is known only as the revision whose file it is', () async {
      final next = revision(
          'a52d159f262b2c6ddb724a61840befc36eb30c88877a4030b65cbe86298449c9');
      files.published = 'abc';
      await model.install().drain<void>();
      expect(await model.isInstalled(), isTrue);
      files.published = 'abd';
      await next.install().drain<void>();
      expect(await next.isInstalled(), isTrue);

      // The catalogue goes back to the one before, in this launch or another.
      for (final again in [false, true]) {
        if (again) {
          SharedPreferences.resetStatic();
          relaunch();
        }
        expect(await model.isInstalled(), isFalse, reason: 'again: $again');
        expect(await next.isInstalled(), isTrue, reason: 'again: $again');
      }
      expect(
          (await SharedPreferences.getInstance())
              .getStringList(LocalModelChoice.checkedKey),
          hasLength(1));

      files.published = 'abc';
      await model.install().drain<void>();
      expect(await model.isInstalled(), isTrue);
      expect(await next.isInstalled(), isFalse);
    });

    test('is not vouched for by a check of the one before it', () async {
      final next = revision(
          'a52d159f262b2c6ddb724a61840befc36eb30c88877a4030b65cbe86298449c9');
      await write('m.litertlm', 'abc');
      // Its check is still under way as the file is replaced.
      files.holding = Completer<void>();
      final checking = model.isInstalled();
      await pumpEventQueue();
      final held = files.holding!;
      files.holding = null;
      await next.uninstall();
      files.published = 'abd';
      // What it had begun to read is still the file that has gone.
      await Directory(p.join(temp.path, 'read')).create();
      files.pathWhenHeld = await write('read/m.litertlm', 'abc');
      await next.install().drain<void>();
      held.complete();
      expect(await checking, isFalse);
      SharedPreferences.resetStatic();
      relaunch();
      expect(await model.isInstalled(), isFalse);
      expect(await next.isInstalled(), isTrue);
    });

    test('keeps every record of its name while one cannot be cleared',
        () async {
      final store = _RefusingStore();
      SharedPreferencesStorePlatform.instance = store;
      SharedPreferences.resetStatic();
      final next = revision(
          'a52d159f262b2c6ddb724a61840befc36eb30c88877a4030b65cbe86298449c9');
      await write('m.litertlm', 'abc');
      expect(await model.isInstalled(), isTrue);
      store.refuses = true;
      files.published = 'abd';
      await expectLater(next.install(), emitsThrough(emitsError(anything)));
      expect(await File(p.join(temp.path, 'm.litertlm')).readAsString(), 'abc');
      expect(await model.isInstalled(), isTrue);
    });

    test('is the one that answers, or none does', () async {
      await write('m.litertlm', 'abc');
      await write('o.litertlm', 'abc');
      await other.makeActive();
      expect(files.active, 'o.litertlm');
      await model.makeActive();
      expect(files.active, 'm.litertlm');

      // Gone since, or the choice doesn't take: not answered by the other.
      files.stuck = true;
      await expectLater(
          other.makeActive(), throwsA(isA<InferenceException>()));
      files.stuck = false;
      await other.uninstall();
      await expectLater(
          other.makeActive(), throwsA(isA<InferenceException>()));
    });
  });
}

/// A folder in place of flutter_gemma.
class _Files extends LocalModelFiles {
  _Files(this.folder);

  final Directory folder;

  /// What a download brings.
  String published = '';
  bool unreadable = false;
  bool stuck = false;

  /// How often a file was read through, which takes seconds for a real one.
  int readings = 0;

  Future<void> Function()? afterReading;

  /// Holds up whoever asks for the paths, and what they are then told.
  Completer<void>? holding;
  String? pathWhenHeld;

  File _file(LocalModelChoice choice) =>
      File(p.join(folder.path, choice.fileName));

  @override
  String? active;

  @override
  Future<bool> isOnDevice(LocalModelChoice choice) => _file(choice).exists();

  @override
  Future<Map<String, String>?> paths(LocalModelChoice choice) async {
    final held = holding;
    if (held != null) {
      await held.future;
      return {'k': pathWhenHeld!};
    }
    return unreadable ? null : {'k': _file(choice).path};
  }

  @override
  Future<String> checksum(String path) async {
    readings++;
    final sum = await super.checksum(path);
    await afterReading?.call();
    afterReading = null;
    return sum;
  }

  @override
  Future<void> download(LocalModelChoice choice, void Function(int) onProgress,
      CancelToken? cancelToken) async {
    if (!await isOnDevice(choice)) {
      await _file(choice).writeAsString(published);
    }
    active = choice.fileName;
  }

  @override
  Future<void> activate(LocalModelChoice choice) async {
    if (!stuck) active = choice.fileName;
  }

  @override
  Future<void> remove(LocalModelChoice choice) => _file(choice).delete();
}

/// Preferences that can stop taking what they are given.
class _RefusingStore extends InMemorySharedPreferencesStore {
  _RefusingStore() : super.empty();

  bool refuses = false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      !refuses && await super.setValue(valueType, key, value);
}
