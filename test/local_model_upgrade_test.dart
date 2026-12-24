import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:council/src/services/inference/local_model_backend.dart';
import 'package:council/src/services/inference/local_model_upgrade.dart';

LocalModelChoice model(String id, {List<String> replaces = const []}) =>
    LocalModelChoice(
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
      replaces: replaces,
    );

void main() {
  group('the successor of a model', () {
    test('is nothing when nothing replaces it', () {
      expect(LocalModelUpgrade.successor('a', [model('a'), model('b')]),
          isNull);
    });

    test('is the model that names it in replaces', () {
      final next = LocalModelUpgrade.successor('a', [
        model('b', replaces: ['a']),
        model('c'),
      ]);
      expect(next?.id, 'b');
    });

    test('skips generations a reader missed', () {
      // Away for two updates: straight to the newest, not the one between.
      final next = LocalModelUpgrade.successor('a', [
        model('b', replaces: ['a']),
        model('c', replaces: ['b']),
      ]);
      expect(next?.id, 'c');
    });

    test('survives a list that replaces in a circle', () {
      final next = LocalModelUpgrade.successor('a', [
        model('b', replaces: ['a']),
        model('a', replaces: ['b']),
      ]);
      expect(next?.id, 'b');
    });

    test('passes through a model no longer published, and never stops at one',
        () {
      final retired = [
        model('b', replaces: ['a'])
      ];
      expect(
          LocalModelUpgrade.successor('a', [
            model('c', replaces: ['b'])
          ], retired: retired)?.id,
          'c');
      expect(
          LocalModelUpgrade.successor('a', [model('z')], retired: retired),
          isNull);
    });
  });
}
