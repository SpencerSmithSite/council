import 'dart:convert';

import 'package:council/src/services/packs/pack_manifest.dart';
import 'package:flutter_test/flutter_test.dart';

/// Parsing the published manifest, and the arithmetic the library screen shows.
///
/// Pure, so it lives in the unit suite; the rest of the machinery touches the
/// filesystem, the network and a native database and lives in
/// `integration_test/pack_test.dart`.
void main() {
  const body = '''
  {
    "corpusVersion": 5,
    "idSpace": 2,
    "fragments": [
      {"id": "f-augustine", "file": "f-augustine.db.gz", "bytes": 4194304,
       "sha256": "aa", "sources": 44, "units": 2496, "chunks": 7179},
      {"id": "f-chrysostom", "file": "f-chrysostom.db.gz", "bytes": 6291456,
       "sha256": "bb", "sources": 36, "units": 2932, "chunks": 9704}
    ],
    "collections": [
      {"id": "author-augustine", "kind": "author", "name": "Augustine of Hippo",
       "description": "The complete Augustine.", "fragments": ["f-augustine"]},
      {"id": "nicene", "kind": "era", "name": "Nicene Writers",
       "description": "", "fragments": ["f-augustine", "f-chrysostom"]}
    ]
  }
  ''';

  test('reads fragments, collections and the id space', () {
    final manifest = PackManifest.parse(body);

    expect(manifest.corpusVersion, 5);
    expect(manifest.idSpace, 2);
    expect(manifest.fragments, hasLength(2));
    expect(manifest.collections, hasLength(2));
    expect(manifest.collections.first.kind, CollectionKind.author);
    expect(manifest.fragment('f-augustine')!.units, 2496);
  });

  test('reads the commentary kind, and an unknown kind as other', () {
    // Mirrors CollectionKind(raw:) in PackManifest.swift.
    final manifest = PackManifest.parse(jsonEncode({
      'corpusVersion': 1,
      'idSpace': 1,
      'fragments': [],
      'collections': [
        {'id': 'c', 'kind': 'commentary', 'name': 'C', 'fragments': []},
        {'id': 'n', 'kind': 'someday', 'name': 'N', 'fragments': []},
      ],
    }));
    expect(manifest.collections.map((c) => c.kind),
        [CollectionKind.commentary, CollectionKind.other]);
  });

  group('updates to installed text', () {
    // Mirrors PackManifestTests.swift. A corrected corpus reaches a reader who
    // already has the text only if the library can see it.
    final manifest = PackManifest.parse(body);
    final nicene = manifest.collections.firstWhere((c) => c.id == 'nicene');
    final augustine =
        manifest.collections.firstWhere((c) => c.id == 'author-augustine');

    test('stale fragments are installed ones offered in a new version', () {
      expect(manifest.staleFragments({}), isEmpty);
      expect(manifest.staleFragments({'f-augustine': 'aa'}), isEmpty);
      expect(manifest.staleFragments({'f-augustine': 'old'}), {'f-augustine'});
      // Installed before checksums were recorded: can't be shown current.
      expect(manifest.staleFragments({'f-chrysostom': null}), {'f-chrysostom'});
      // No longer in the catalogue: nothing to update it to.
      expect(manifest.staleFragments({'f-gone': 'zz'}), isEmpty);
    });

    test('an update costs only the stale fragments', () {
      const held = {'f-augustine': 'old', 'f-chrysostom': 'bb'};
      expect(manifest.fragmentsToFetch(nicene, held), {'f-augustine'});
      expect(manifest.bytesOf(manifest.fragmentsToFetch(nicene, held)), 4194304);
      expect(
          manifest.bytesOf(manifest.fragmentsToFetch(augustine, held)), 4194304);
      expect(
          manifest.fragmentsToFetch(
              nicene, {'f-augustine': 'aa', 'f-chrysostom': 'bb'}),
          isEmpty);
    });

    test('text added to a collection since is part of the update', () {
      // The reader took the collection when it was Augustine alone.
      expect(manifest.fragmentsToFetch(nicene, {'f-augustine': 'aa'}),
          {'f-chrysostom'});
      // Installed before checksums were recorded, and no longer known current.
      expect(
          manifest.fragmentsToFetch(
              nicene, {'f-augustine': 'aa', 'f-chrysostom': null}),
          {'f-chrysostom'});
    });
  });

  group('what a collection costs', () {
    final manifest = PackManifest.parse(body);
    final nicene = manifest.collections.firstWhere((c) => c.id == 'nicene');

    test('everything, when nothing is installed', () {
      expect(manifest.bytesToInstall(nicene, {}), 4194304 + 6291456);
      expect(formatBytes(manifest.bytesToInstall(nicene, {})), '10.0 MB');
    });

    test('only the missing fragment, when one is already held', () {
      // The whole reason fragments exist: a reader who already has Augustine
      // must not be quoted — or charged — for him a second time.
      expect(manifest.bytesToInstall(nicene, {'f-augustine': 'aa'}), 6291456);
    });

    test('an old copy too, since installing replaces it', () {
      expect(manifest.bytesToInstall(nicene, {'f-augustine': 'old'}),
          4194304 + 6291456);
    });

    test('nothing at all, when the collection is already covered', () {
      expect(
        manifest.bytesToInstall(
            nicene, {'f-augustine': 'aa', 'f-chrysostom': 'bb'}),
        0,
      );
    });

    test('an unknown fragment contributes nothing rather than throwing', () {
      // An older app reading a newer manifest should degrade, not crash.
      final stale = PackManifest(
        corpusVersion: 5,
        idSpace: 2,
        fragments: manifest.fragments,
        collections: [
          const Collection(id: 'x', name: 'X', description: '',
              kind: CollectionKind.other, fragments: ['f-augustine', 'f-new'])
        ],
      );
      expect(stale.bytesToInstall(stale.collections.single, {}), 4194304);
    });
  });

  test('reads the withdrawn fragments, and none from an older catalogue', () {
    expect(PackManifest.parse(body).withdrawn, isEmpty);
    final withdrawn = jsonDecode(body) as Map<String, dynamic>
      ..['withdrawn'] = ['f-quaker', 'f-adventist'];
    expect(PackManifest.parse(jsonEncode(withdrawn)).withdrawn,
        {'f-quaker', 'f-adventist'});
  });

  test('reads the withdrawn traditions, and none from an older catalogue',
      () {
    expect(PackManifest.parse(body).withdrawnTraditions, isEmpty);
    final withdrawn = jsonDecode(body) as Map<String, dynamic>
      ..['withdrawnTraditions'] = ['adventist', 'quaker'];
    expect(PackManifest.parse(jsonEncode(withdrawn)).withdrawnTraditions,
        {'adventist', 'quaker'});
  });

  test('a catalogue with no id space is read as the first one', () {
    // Every catalogue published before packs were decoupled from app releases
    // omits the field, and they all belong to the id space that was numbered 1
    // at the build where the ledger began. Defaulting to 0, or throwing, would
    // make the app refuse content it can install perfectly well.
    final manifest = PackManifest.parse('''
      {
        "corpusVersion": 12,
        "fragments": [
          {"id": "f-anglican", "file": "f-anglican.db.gz", "bytes": 40960,
           "sha256": "cc", "sources": 1, "units": 39, "chunks": 57}
        ],
        "collections": []
      }
    ''');
    expect(manifest.idSpace, 1);
  });

  test('a malformed manifest throws rather than yielding an empty catalogue',
      () {
    // Returning nothing would render as "no content is published yet", which
    // is indistinguishable from a healthy empty library.
    expect(() => PackManifest.parse('not json'), throwsA(isA<Object>()));
    expect(() => PackManifest.parse('{"fragments": []}'),
        throwsA(isA<Object>()));
  });
}
