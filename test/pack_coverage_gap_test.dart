import 'package:council/src/services/packs/pack_catalogue.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('coverage favours the collection that adds more missing text', () {
    PackContents pack(int count, [List<String> fragments = const []]) =>
        PackContents(
          name: '',
          authors: [],
          titles: [],
          tags: {'baptism': count},
          fragments: fragments,
        );
    final catalogue = PackCatalogue(
      {'partial': pack(55, ['installed', 'small']), 'other': pack(45, ['large'])},
      {},
      fragments: {'installed': pack(15), 'small': pack(40), 'large': pack(45)},
    );
    final suggestions = catalogue.suggest(
      question: 'What is baptism?',
      queryTags: ['baptism'],
      installedFragments: {'installed'},
    );
    expect(suggestions.map((suggestion) => suggestion.packId), ['other']);
  });
}
