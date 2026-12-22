import 'dart:io';

import 'package:council/src/services/packs/pack_catalogue.dart';
import 'package:flutter_test/flutter_test.dart';

/// Noticing that a question needs content the user has not installed.
///
/// Run against the *real* generated catalogue rather than a fixture. The
/// judgements here — is "Origen" mentioned, does this pack cover the Eucharist
/// heavily — depend entirely on the actual names and tag distributions in the
/// corpus, so a hand-written fixture would test the thresholds against data
/// chosen to satisfy them.
void main() {
  final catalogue = PackCatalogue.parse(
    File('assets/pack_catalogue.json').readAsStringSync(),
  );

  const nothingInstalled = <String>{};

  /// Every fragment, for the "nothing is missing" cases.
  final everything = catalogue.fragments.keys.toSet();

  /// The fragments a named collection needs — the test speaks in collections
  /// because that is what a reader installs, while the code counts fragments.
  Set<String> fragmentsOf(Iterable<String> collections) => {
        for (final id in collections) ...catalogue.packs[id]!.fragments,
      };

  List<PackSuggestion> suggest(
    String question, {
    List<String> tags = const [],
    Set<String> installed = nothingInstalled,
  }) =>
      catalogue.suggest(
        question: question,
        queryTags: tags,
        installedFragments: installed,
      );

  test('the catalogue describes the published packs', () {
    expect(catalogue.packs.keys,
        containsAll(['creeds-and-confessions', 'church-fathers',
                     'author-augustine', 'tradition-lutheran']));
    expect(catalogue.packs['church-fathers']!.authors.length, greaterThan(50));
  });

  test('every author any collection holds, each once', () {
    final authors = catalogue.authors;
    expect(authors, containsAll(['Martin Luther', 'Augustine of Hippo']));
    expect(authors.toSet().length, authors.length);
    expect(authors.length,
        greaterThanOrEqualTo(catalogue.packs['church-fathers']!.authors.length));
  });

  group('naming an author', () {
    test('a question about Augustine points at the Augustine pack', () {
      final suggestions = suggest('What did Augustine say about grace?');

      expect(suggestions, isNotEmpty);
      // The narrowest match, not the largest: "Church Fathers" would also
      // answer it, at ten times the download.
      expect(suggestions.first.packId, 'author-augustine');
      expect(suggestions.first.reason, SuggestionReason.namesAuthor);
      expect(suggestions.first.explanation, contains('Augustine'));
      expect(suggestions, hasLength(1),
          reason: 'overlapping collections must not each produce a notice');
    });

    test('a surname alone is enough', () {
      final suggestions = suggest('Chrysostom on almsgiving');
      expect(suggestions.first.packId, 'author-chrysostom');
    });

    test('a collective author needs its full name', () {
      final named = suggest('What do the General Baptists teach?');
      expect(named.first.reason, SuggestionReason.namesAuthor);
      expect(named.first.detail, 'General Baptists');
      final generic = suggest('Give a general account of baptism');
      expect(generic.where((s) => s.reason == SuggestionReason.namesAuthor),
          isEmpty);
    });

    test('an author already on the device is never suggested again', () {
      // The regression this locks in: installing "Augustine of Hippo" leaves
      // the *Catholic* collection incomplete, and that collection also lists
      // Augustine among its authors. Asking about him afterwards therefore
      // kept offering to install him — observed in the running app, right
      // after the download that was supposed to fix it.
      final suggestions = suggest(
        'What did Augustine say about grace?',
        installed: fragmentsOf(const ['author-augustine']),
      );

      expect(
        suggestions.where((s) => s.reason == SuggestionReason.namesAuthor),
        isEmpty,
        reason: 'his writings are installed; only a collection is incomplete',
      );
    });

    test('nothing is suggested once the pack is installed', () {
      final suggestions = suggest(
        'What did Augustine say about grace?',
        installed: everything,
      );
      expect(suggestions, isEmpty);
    });
  });

  group('not crying wolf', () {
    test('"original sin" does not match Origen', () {
      // Substring matching would fire here, and a notice that is wrong once is
      // a notice that gets ignored forever.
      final suggestions = suggest('the doctrine of original sin');
      expect(
        suggestions.where((s) => s.reason == SuggestionReason.namesAuthor),
        isEmpty,
      );
    });

    test('a common first name does not name an author', () {
      // "John" appears in John Chrysostom, John Cassian, John of Damascus —
      // and in any question about the fourth gospel.
      final suggestions = suggest('What does the gospel of John teach?');
      expect(
        suggestions.where((s) => s.reason == SuggestionReason.namesAuthor),
        isEmpty,
      );
    });

    test('a question with no subject and no name suggests nothing', () {
      expect(suggest('hello'), isEmpty);
    });

    test('an installed library is never nagged', () {
      expect(
        suggest('the Eucharist', tags: ['eucharist'], installed: everything),
        isEmpty,
      );
    });
  });

  group('restraint', () => _restraint(catalogue, everything, fragmentsOf));

  group('covering a subject', () {
    test('a subject a pack covers heavily is surfaced', () {
      final suggestions = suggest(
        'What happens in the Lord\'s Supper?',
        tags: ['eucharist', 'sacraments'],
      );

      expect(suggestions, isNotEmpty);
      expect(suggestions.every((s) => s.reason == SuggestionReason.coversSubject),
          isTrue);
      expect(suggestions.first.explanation, contains('not installed'));
    });

    test('a named author outranks generic subject coverage', () {
      final suggestions = suggest(
        'What did Augustine teach about baptism?',
        tags: ['baptism'],
      );

      expect(suggestions.first.reason, SuggestionReason.namesAuthor);
      expect(suggestions.first.packId, 'author-augustine');
    });
  });

  /// The Baptist tradition had a database row and no text in it, so a question
  /// about believer's baptism was answered — fluently, with citations — out of
  /// traditions that reject the position. Nothing in the app could report that,
  /// because the coverage notice can only offer a pack that exists.
  ///
  /// This asserts the pack exists and is reachable, which is the part a passing
  /// build would otherwise say nothing about: a source in no fragment is
  /// downloadable by nobody.
  group('the Baptist tradition is reachable', () {
    test('a Baptist pack is published and carries the confession', () {
      final pack = catalogue.packs['tradition-baptist'];
      expect(pack, isNotNull,
          reason: 'a tradition with sources but no collection cannot be '
              'installed by anyone');
      expect(pack!.fragments, isNotEmpty);
      expect(
        pack.titles.any((t) => t.contains('Second London Baptist')),
        isTrue,
        reason: 'the pack should name what is actually in it: ${pack.titles}',
      );
    });

    test('the confession is in the essential creeds pack too', () {
      // Collections overlap on purpose. Someone taking the smallest set that
      // can compare two traditions should not thereby get every tradition
      // except this one.
      expect(
        catalogue.packs['creeds-and-confessions']!.titles
            .any((t) => t.contains('Second London Baptist')),
        isTrue,
      );
    });

    test('asking about it with nothing installed offers the pack', () {
      final ids = suggest('What does the Second London Baptist Confession '
              'teach about baptism?')
          .map((s) => s.packId);
      expect(ids, contains(anyOf('tradition-baptist', 'creeds-and-confessions')),
          reason: 'the question names a work that is not installed');
    });

    test('once it is installed, it is not offered again', () {
      final installed = fragmentsOf(['tradition-baptist']);
      final ids = suggest(
        'What does the Second London Baptist Confession teach about baptism?',
        installed: installed,
      ).map((s) => s.packId);
      expect(ids, isNot(contains('tradition-baptist')));
    });
  });

  test('the Westminster Confession is the document, not a paraphrase of it', () {
    // It was in the corpus as "Westminster Confession of Faith": thirteen
    // units, 4,157 characters, no author, no URL, no stated rights, for a
    // document that runs to some 35,000 words. The real edition is titled
    // differently, so the two can be told apart by name — which is the only
    // handle a test at this layer has, and enough to catch the paraphrase
    // coming back.
    final reformed = catalogue.packs['tradition-reformed']!;
    expect(reformed.titles, contains('The Westminster Confession of Faith'));
    expect(reformed.titles, isNot(contains('Westminster Confession of Faith')),
        reason: 'the unprovenanced stub is back');
  });

  /// Absence is not scarcity, and counting passages cannot tell them apart.
  ///
  /// The confession holds 8 passages tagged `baptism`; the fathers hold 1,063.
  /// Ranking by volume therefore answers every question about believer's
  /// baptism by offering the fathers — arithmetically correct, and the wrong
  /// answer, because the reason to install the Baptist pack is not that it is
  /// large but that without it the tradition has no voice at all.
  group('a tradition with nothing installed', () {
    test('is offered when the question names it', () {
      final suggestions = suggest(
        'What do Baptists believe about baptism?',
        tags: ['baptism'],
      );

      expect(suggestions.first.reason, SuggestionReason.traditionAbsent);
      expect(suggestions.first.detail, 'Baptist');
      expect(suggestions.first.explanation, contains('none of it is'));
      // The narrowest pack that fixes it, not the largest that contains it.
      expect(suggestions.first.packId, 'tradition-baptist');
    });

    test('outranks a pack that merely holds more on the subject', () {
      // Without this, the fathers win on volume and the tradition actually
      // asked about is never mentioned.
      final ids =
          suggest('What do Baptists teach about baptism?', tags: ['baptism'])
              .map((s) => s.packId)
              .toList();

      // Asserted present first. `indexOf` returns -1 for a missing entry,
      // which is less than everything, so an ordering check alone passes
      // most convincingly when the thing being ordered is absent.
      expect(ids, contains('tradition-baptist'));
      for (final bigger in ['church-fathers', 'nicene-fathers']) {
        if (!ids.contains(bigger)) continue;
        expect(ids.indexOf('tradition-baptist'), lessThan(ids.indexOf(bigger)));
      }
    });

    test('common aliases count as naming it', () {
      for (final phrasing in [
        'what do Presbyterians say about the sacraments',
        'the Lutheran view of justification',
        'an Episcopalian understanding of orders',
      ]) {
        expect(
          suggest(phrasing).where(
              (s) => s.reason == SuggestionReason.traditionAbsent),
          isNotEmpty,
          reason: 'nothing matched in: $phrasing',
        );
      }
    });

    test('is silent once any of that tradition is installed', () {
      final suggestions = suggest(
        'What do Baptists believe about baptism?',
        tags: ['baptism'],
        installed: fragmentsOf(['tradition-baptist']),
      );
      expect(
        suggestions.where((s) => s.reason == SuggestionReason.traditionAbsent),
        isEmpty,
      );
    });

    test('Wesley is reachable by name, not only by tradition', () {
      // His sermons replaced a legacy stub that carried no author at all. An
      // authorless work cannot be found by "what did Wesley say about..." and
      // its citations cannot say who wrote it, so the author being populated
      // is the part worth pinning.
      final suggestions = suggest('What did Wesley teach about assurance?');
      expect(suggestions.first.reason, SuggestionReason.namesAuthor);
      expect(suggestions.first.detail, 'John Wesley');
      expect(suggestions.first.packId, 'tradition-methodist');
    });

    test('two named authors each get the pack with most of their works', () {
      // Picked per author before sorting, so naming a second author can't
      // reorder the first one's packs and leave the wrong one in front.
      final suggestions = suggest('Did Wesley and Augustine agree on grace?')
          .where((s) => s.reason == SuggestionReason.namesAuthor);
      expect({for (final s in suggestions) s.detail: s.packId}, {
        'John Wesley': 'tradition-methodist',
        'Augustine of Hippo': 'author-augustine',
      });
    });

    test('"orthodox" as an adjective is not read as a tradition', () {
      // "orthodox Christology" is not a question about the Eastern church, and
      // a notice that misreads the question teaches people to ignore notices.
      expect(
        suggest('is this an orthodox view of the incarnation?').where(
            (s) => s.reason == SuggestionReason.traditionAbsent),
        isEmpty,
      );
    });
  });

  group('what a pack holds, before it is downloaded', () {
    test('every pack lists its works, with authors', () {
      for (final id in catalogue.packs.keys) {
        final works = catalogue.worksIn(id);
        expect(works, isNotEmpty, reason: id);
        // The same works the catalogue's title list names, no more, no fewer.
        expect(works.map((w) => w.title).toSet(),
            catalogue.packs[id]!.titles.toSet(),
            reason: id);
      }
    });

    test('works are grouped under their authors, largest first', () {
      final groups = catalogue.worksByAuthor('tradition-brethren');
      expect(groups.map((g) => g.author), [
        'Charles Henry Mackintosh',
        'George Müller',
        'Anthony Norris Groves',
      ]);
      expect(groups.first.works, hasLength(12));
    });

    test('documents with no author come first', () {
      final groups = catalogue.worksByAuthor('tradition-reformed');
      expect(groups.first.author, isNull);
      expect(groups.first.works.map((w) => w.title),
          contains('The Westminster Confession of Faith'));
    });

    test('volumes sort by number, not as text', () {
      final titles = catalogue
          .worksIn('author-spurgeon')
          .map((w) => w.title)
          .where((t) => t.startsWith("Spurgeon's Sermons"))
          .toList();
      expect(titles.first, contains('Volume 01'));
      expect(titles.last, contains('Volume 63'));
    });

    test('search finds a pack by a work inside it', () {
      expect(catalogue.worksMatching('tradition-baptist', "pilgrim's progress"),
          isNotEmpty);
      expect(catalogue.worksMatching('tradition-anabaptist', 'martyrs mirror'),
          isNotEmpty);
      expect(catalogue.worksMatching('tradition-catholic', "pilgrim's"),
          isEmpty);
    });

    test('search finds a pack by an author inside it, ignoring accents', () {
      expect(catalogue.worksMatching('tradition-brethren', 'muller'),
          hasLength(4));
      expect(catalogue.worksMatching('tradition-holiness', 'wesley'),
          isNotEmpty);
    });

    test('an empty search matches no works', () {
      expect(catalogue.worksMatching('tradition-baptist', '  '), isEmpty);
    });

    test('an unknown pack has no works', () {
      expect(catalogue.worksIn('not-a-pack'), isEmpty);
    });
  });
}

/// Whether the notice earns its place, rather than firing on everything
/// forever. This is the difference between a useful signal and one users learn
/// to dismiss without reading.
void _restraint(
  PackCatalogue catalogue,
  Set<String> everything,
  Set<String> Function(Iterable<String>) fragmentsOf,
) {
  const everyTag = [
    'baptism', 'eucharist', 'grace', 'justification', 'trinity',
    'salvation', 'sin', 'church', 'scripture', 'prayer',
  ];

  test('with only the core, a subject question does warn', () {
    // It should: the core holds 7 of the 83 passages tagged eucharist. An
    // answer built from those alone is drawn from under a tenth of what exists.
    final suggestions = catalogue.suggest(
      question: 'what happens in communion',
      queryTags: const ['eucharist'],
      installedFragments: const {},
    );
    expect(suggestions, hasLength(1),
        reason: 'one notice per question, not one per missing pack');
  });

  test('installing the main collection quiets most of it', () {
    // The incentive gradient that makes this honest rather than nagging:
    // installing the largest pack removes the warning for most subjects,
    // because it genuinely closes most of the gap.
    //
    // The largest pack is 'tradition-reformed', and this test used to name
    // 'church-fathers' instead. That was true when it was written and stopped
    // being true without anything in this file changing: Church Fathers is the
    // largest by *works* — 357 of them — and Reformed & Presbyterian is more
    // than twice its size in text, 108 MB against 49 MB. It only looked
    // dominant while the Reformation ingest was untagged and therefore
    // uncounted. A fixture that names a pack by reputation rather than by
    // measurement drifts out of date silently.
    var warned = 0;
    for (final tag in everyTag) {
      final suggestions = catalogue.suggest(
        question: 'a question with no names in it',
        queryTags: [tag],
        installedFragments: fragmentsOf(const ['tradition-reformed']),
      );
      if (suggestions.isNotEmpty) warned++;
    }
    // Three of the ten since the Gutenberg library (2026-12-22): with Reformed
    // alone, 80% of baptism, 92% of eucharist and 81% of Trinity passages are
    // elsewhere. Those notices are true, and Reformed is still the
    // single pack that quiets the most (Baptist ties; every other leaves five
    // or more). The limit was two before.
    expect(warned, lessThan(4),
        reason: 'after the big pack, only genuinely thin subjects should warn');
  });

  test('the patristic pack alone still warns on the Reformation subjects', () {
    // The other half of the same property, and the one that stops the
    // threshold above from being set by whatever made the suite pass: a reader
    // holding only the Fathers really is missing most of what the corpus has
    // on justification, and should be told so. A notice that never fires is as
    // useless as one that always does.
    var warned = 0;
    for (final tag in everyTag) {
      final suggestions = catalogue.suggest(
        question: 'a question with no names in it',
        queryTags: [tag],
        installedFragments: fragmentsOf(const ['church-fathers']),
      );
      if (suggestions.isNotEmpty) warned++;
    }
    expect(warned, greaterThan(2),
        reason: 'the patristic corpus is genuinely thin on several of these');
  });

  test('a fully installed library never warns about any subject', () {
    for (final tag in everyTag) {
      expect(
        catalogue.suggest(
          question: 'anything at all',
          queryTags: [tag],
          installedFragments: everything,
        ),
        isEmpty,
        reason: 'nothing is missing, so nothing should be claimed missing',
      );
    }
  });

}
