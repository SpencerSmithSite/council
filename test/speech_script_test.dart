import 'package:council/src/reader/passage_segments.dart';
import 'package:council/src/speech/speech_script.dart';
import 'package:flutter_test/flutter_test.dart';

List<SpeechUtterance> script(String content, {String? title}) => speechScript(
    title: title, content: content, passage: segmentPassage(content));

void main() {
  group('speechScript', () {
    test('reads the heading, then each verse without its number', () {
      const content =
          '1. In the beginning God created the heaven and the earth.\n'
          '2. And the earth was without form, and void.';
      final out = script(content, title: 'Genesis 1');
      expect(out.map((u) => u.text), [
        'Genesis 1',
        'In the beginning God created the heaven and the earth.',
        'And the earth was without form, and void.',
      ]);
      expect(out.first.isHeading, isTrue);
      expect(out[1].segment, 0);
      expect(out[2].segment, 1);
      // The range is the verse's words, not its number.
      expect(content.substring(out[1].start, out[1].end),
          'In the beginning God created the heaven and the earth.');
      expect(content.substring(out[2].start, out[2].end),
          'And the earth was without form, and void.');
    });

    test('reads prose a sentence at a time, with each range in the text', () {
      const content = 'Christian: Yes, dear sir, I am the man. '
          'Did not St. Paul say so? He did.\n\nEvangelist: What was he?';
      final out = script(content);
      expect(out.map((u) => u.text), [
        'Christian: Yes, dear sir, I am the man.',
        'Did not St. Paul say so?',
        'He did.',
        'Evangelist: What was he?',
      ]);
      for (final u in out) {
        expect(content.substring(u.start, u.end), u.text);
      }
      expect(out.map((u) => u.segment), [0, 0, 0, 1]);
    });

    test('does not break a sentence after a cited book', () {
      const content = 'See Matt. 5:3 and compare Rom. 8:1. Then read on.';
      final out = script(content);
      expect(out, hasLength(2));
      expect(out.first.text,
          'See Matthew 5 verse 3 and compare Romans 8 verse 1.');
    });

    test('splits a sentence longer than the limit at a clause', () {
      final long = '${List.filled(30, 'and the waters prevailed').join(', ')}.';
      final out = script(long);
      expect(out.length, greaterThan(1));
      for (final u in out) {
        expect(u.end - u.start, lessThanOrEqualTo(maxUtteranceLength));
        expect(long.substring(u.start, u.end).trim(),
            long.substring(u.start, u.end));
      }
      expect(out.first.start, 0);
      expect(out.last.end, long.length);
    });

    test("leaves out a paragraph's own number", () {
      const content = '1. During this space of nine years, then, we went on '
          'seduced and seducing. And so on.\n\nLVII. Again, on the Prayer.';
      final out = script(content);
      expect(out.map((u) => u.text), [
        'During this space of nine years, then, we went on seduced and seducing.',
        'And so on.',
        'Again, on the Prayer.',
      ]);
    });

    test('skips a passage that is only markers', () {
      expect(script('[4]'), isEmpty);
    });
  });

  group('speakable', () {
    test('reads capitals as words but leaves numerals', () {
      expect(speakable('The LORD is my shepherd'), 'The Lord is my shepherd');
      expect(speakable('THE FIRST STAGE'), 'The First Stage');
      expect(speakable('Book IV, chapter XII'), 'Book IV, chapter XII');
      expect(speakable('in 70 AD'), 'in 70 AD');
      expect(speakable('I said'), 'I said');
    });

    test('drops footnote markers and opens editorial brackets', () {
      expect(speakable('having some inkling [4] of him'),
          'having some inkling of him');
      expect(speakable('Titus 3. [sic]; done'), 'Titus 3.; done');
      expect(speakable('the Flamen [ heathen priest ], who'),
          'the Flamen heathen priest, who');
      expect(speakable('a coranto?* as the whole'), 'a coranto? as the whole');
    });

    test('reads citations aloud', () {
      expect(speakable('1 Cor. 2:9'), 'First Corinthians 2 verse 9');
      expect(speakable('Psa. 119:105-112'), 'Psalm 119 verses 105 to 112');
      expect(speakable('Rev. 3:4'), 'Revelation 3 verse 4');
      expect(speakable('Rev. Baxter said'), 'Rev. Baxter said');
      expect(speakable('2 John 1'), 'Second John 1');
    });

    test('reads short forms in full', () {
      expect(speakable('viz. the law'), 'namely the law');
      expect(speakable('i.e. Christ'), 'that is Christ');
      expect(speakable('see chap. 4, ver. 2'), 'see chapter 4, verse 2');
      expect(speakable('bread &c.'), 'bread et cetera.');
      expect(speakable('faith & works'), 'faith and works');
    });
  });
}
