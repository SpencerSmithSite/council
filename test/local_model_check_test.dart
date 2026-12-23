import 'dart:io';

import 'package:council/src/services/inference/local_model_backend.dart';
import 'package:flutter_gemma/flutter_gemma.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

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
}
