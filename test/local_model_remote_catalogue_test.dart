import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:council/src/services/inference/local_model_backend.dart';
import 'package:council/src/services/inference/local_model_catalogue.dart';
import 'package:council/src/services/inference/local_model_upgrade.dart';
import 'package:council/src/services/updates/app_version.dart';

class _SupportDirectory extends PathProviderPlatform {
  _SupportDirectory(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

/// The published model list (`models/catalogue.json`, served from the site as
/// `council/models.json`) and how the app reads it.
void main() {
  const today = AppVersion([2026, 12, 10]);

  Map<String, dynamic> shipped() =>
      json.decode(File('models/catalogue.json').readAsStringSync())
          as Map<String, dynamic>;

  /// A copy of the shipped list with [edit] applied to its first model.
  Map<String, dynamic> withFirst(void Function(Map<String, dynamic>) edit) {
    final c = shipped();
    edit((c['models'] as List).first as Map<String, dynamic>);
    return c;
  }

  Map<String, dynamic> litert(Map<String, dynamic> model) =>
      (model['builds'] as Map)['litertlm'] as Map<String, dynamic>;

  tearDown(() => LocalModelCatalogue.debugSet(active: null));

  test('an invalid cache timestamp does not prevent refreshing', () async {
    final directory = await Directory.systemTemp.createTemp('model-catalogue-');
    final originalProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SupportDirectory(directory.path);
    addTearDown(() async {
      PathProviderPlatform.instance = originalProvider;
      await directory.delete(recursive: true);
    });
    PackageInfo.setMockInitialValues(
      appName: 'Council', packageName: 'council', version: '2026.12.10',
      buildNumber: '1', buildSignature: '',
    );

    final cache = File('${directory.path}/local_models.json');
    await cache.writeAsString('{"checked":7}');
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response(json.encode(shipped()), 200);
    });
    addTearDown(client.close);

    await LocalModelCatalogue.refresh(client: client);
    expect(requests, 1);
    final refreshed = json.decode(await cache.readAsString()) as Map;
    expect(refreshed['checked'], isA<String>());
    expect(refreshed['catalogue'], isA<Map>());
  });

  test('the published list keeps faith with the built-in one', () {
    // The site serves models/catalogue.json from main. Every built-in model
    // must either be in it exactly as the app has it, or be named in some
    // published model's `replaces`, so no reader's choice is dropped silently.
    final parsed = LocalModelCatalogue.parse(shipped(), appVersion: today)!;
    final byId = {for (final m in parsed) m.id: m};
    final replaced = {for (final m in parsed) ...m.replaces};
    for (final b in LocalModelChoice.builtIn) {
      final a = byId[b.id];
      if (a == null) {
        expect(replaced, contains(b.id), reason: '${b.id} dropped unreplaced');
        continue;
      }
      expect(a.name, b.name);
      expect(a.fileName, b.fileName);
      expect(a.url, b.url);
      expect(a.sha256, b.sha256);
      expect(a.downloadMb, b.downloadMb, reason: a.id);
      expect(a.ramMb, b.ramMb);
      expect(a.minDeviceRamMb, b.minDeviceRamMb);
      expect(a.minPhoneRamMb, b.minPhoneRamMb);
      expect(a.maxTokens, b.maxTokens);
      expect(a.contextBudgetChars, b.contextBudgetChars);
      expect(a.note, b.note);
      expect(a.modelType, b.modelType);
      expect(a.fileType, b.fileType);
    }
  });

  group('a published list', () {
    test('written for a later app is ignored whole', () {
      final c = shipped()..['schema'] = LocalModelCatalogue.supportedSchema + 1;
      expect(LocalModelCatalogue.parse(c, appVersion: today), isNull);
    });

    test('with nothing a phone can run is refused', () {
      final c = shipped();
      // Models built only for the Apple app have no say here.
      for (final m in (c['models'] as List).cast<Map<String, dynamic>>()) {
        if ((m['builds'] as Map).containsKey('litertlm')) {
          litert(m)['minPhoneRAMMB'] = null;
        }
      }
      expect(LocalModelCatalogue.parse(c, appVersion: today), isNull);
    });

    test('loses only the entry that is wrong', () {
      for (final broken in <void Function(Map<String, dynamic>)>[
        (m) => litert(m)['revision'] = 'main',
        (m) => ((litert(m)['files'] as List).first as Map)['sha256'] = 'abc',
        (m) => ((litert(m)['files'] as List).first as Map)['path'] =
            '../../escape.litertlm',
        (m) => (litert(m)['files'] as List).add({
              'path': 'second.litertlm',
              'bytes': 1,
              'sha256': 'a' * 64,
            }),
        (m) => litert(m)['repository'] = 'https://evil.example/x',
        (m) => litert(m)['modelType'] = 'no-such-family',
        (m) => (m['builds'] as Map).remove('litertlm'),
        (m) => m['maxTokens'] = 0,
      ]) {
        final parsed = LocalModelCatalogue.parse(
          withFirst(broken),
          appVersion: today,
        );
        expect(parsed, isNotNull);
        expect(parsed!.map((m) => m.id), isNot(contains('qwen3-0.6b')));
        expect(
          parsed.length,
          LocalModelCatalogue.parse(shipped(), appVersion: today)!.length - 1,
        );
      }
    });

    test('holds back a model this build is too old to run', () {
      final c = withFirst((m) => litert(m)['minAppVersion'] = '2027.1.1');
      expect(
        LocalModelCatalogue.parse(c, appVersion: today)!.map((m) => m.id),
        isNot(contains('qwen3-0.6b')),
      );
      expect(
        LocalModelCatalogue.parse(c, appVersion: const AppVersion([2027, 1, 1]))!
            .map((m) => m.id),
        contains('qwen3-0.6b'),
      );
    });

    test('is offered smallest first, whatever order it was written in', () {
      final c = shipped();
      c['models'] = (c['models'] as List).reversed.toList();
      final ram = LocalModelCatalogue.parse(c, appVersion: today)!
          .map((m) => m.ramMb)
          .toList();
      expect(ram, [...ram]..sort());
    });

    test('sizes a new model from its file', () {
      final parsed = LocalModelCatalogue.parse(shipped(), appVersion: today)!;
      expect(parsed.first.approximateSize, '498 MB');
      expect(LocalModelCatalogue.approximateSize(2056729520), '2.1 GB');
    });
  });

  test('a replaced model is offered only where its successor is not', () {
    // The successor has an Apple build only: Flutter keeps offering the old
    // model, and would hide it once the successor had a LiteRT build.
    final c = shipped();
    final next = json.decode(json.encode((c['models'] as List).first))
        as Map<String, dynamic>;
    next['id'] = 'next-small';
    next['replaces'] = ['qwen3-0.6b'];
    (next['builds'] as Map).remove('litertlm');
    (c['models'] as List).add(next);
    final ids = LocalModelCatalogue.parse(c, appVersion: today)!.map((m) => m.id);
    expect(ids, contains('qwen3-0.6b'));
    expect(ids, isNot(contains('next-small')));

    (next['builds'] as Map)['litertlm'] =
        litert((shipped()['models'] as List).first as Map<String, dynamic>);
    final both = LocalModelCatalogue.parse(c, appVersion: today)!.map((m) => m.id);
    expect(both, contains('next-small'));
    expect(both, isNot(contains('qwen3-0.6b')));
  });

  group('once published', () {
    test('the list replaces the built-in one', () {
      final c = withFirst((m) {
        m['id'] = 'qwen3-0.6b-next';
        m['name'] = 'Next small model';
        m['replaces'] = ['qwen3-0.6b'];
      });
      LocalModelCatalogue.debugSet(
        active: LocalModelCatalogue.parse(c, appVersion: today),
      );
      expect(LocalModelChoice.catalogue.first.id, 'qwen3-0.6b-next');
      expect(LocalModelChoice.catalogue.first.replaces, ['qwen3-0.6b']);
      expect(
        LocalModelChoice.catalogue.map((m) => m.id),
        isNot(contains('qwen3-0.6b')),
      );
      // Still resolvable, so a reader who downloaded it keeps it.
      expect(LocalModelChoice.byId('qwen3-0.6b').id, 'qwen3-0.6b');
    });

    test('a dropped model stays known while it may be on disk', () {
      final previous = shipped();
      final next = withFirst((m) => m['id'] = 'renamed');
      final retired = LocalModelCatalogue.retiredAfter(
        {'catalogue': previous},
        next,
        appVersion: today,
      );
      expect(retired.map((m) => m['id']), ['qwen3-0.6b']);

      // And it stays retired through a further update.
      final again = LocalModelCatalogue.retiredAfter(
        {'catalogue': next, 'retired': retired},
        next,
        appVersion: today,
      );
      expect(again.map((m) => m['id']), ['qwen3-0.6b']);
    });

    test('a model rewritten for a later app stays known too', () {
      // Still listed under the same id, but this build can no longer read the
      // entry, so without its old one the weights on disk would be orphaned.
      final next = withFirst((m) => litert(m)['minAppVersion'] = '2027.1.1');
      final retired = LocalModelCatalogue.retiredAfter(
        {'catalogue': shipped()},
        next,
        appVersion: today,
      );
      expect(retired.map((m) => m['id']), ['qwen3-0.6b']);
    });

    test('a replaced model stays known, and links to the newest', () {
      Map<String, dynamic> built(String id, List<String> replaces) => {
            ...json.decode(json.encode((shipped()['models'] as List).first))
                as Map<String, dynamic>,
            'id': id,
            'replaces': replaces,
          };
      final c = shipped();
      (c['models'] as List)
        ..add(built('second', ['qwen3-0.6b']))
        ..add(built('third', ['second']));
      final active = LocalModelCatalogue.parse(c, appVersion: today)!;
      final superseded =
          LocalModelCatalogue.supersededIn(c, appVersion: today);
      expect(active.map((m) => m.id), isNot(contains('second')));
      expect(superseded.map((m) => m.id), ['qwen3-0.6b', 'second']);

      LocalModelCatalogue.debugSet(active: active, superseded: superseded);
      expect(LocalModelChoice.byId('second').id, 'second');
      // Two generations behind goes straight to the newest.
      expect(
          LocalModelUpgrade.successor(
              'qwen3-0.6b', [...active, ...superseded])?.id,
          'third');
    });
  });
}
