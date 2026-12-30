# Proof text fixtures

`proof-texts.json` holds both apps to the same proof texts: which words of a
confession or a catechism are a citation, what each opens, and the verses the
reader is shown (issue 244).

| | Finds the citations | Looks up the words | Checked by |
|---|---|---|---|
| Flutter | `lib/src/services/proof_texts.dart` | `lib/src/services/proof_passages.dart` | `test/proof_texts_golden_test.dart` |
| Apple | `CouncilCore/Reading/ProofTexts.swift` | `CouncilCore/Reading/ProofPassage.swift` | `ProofTextsGoldenTests` |

A citation is kept as UTF-16 offsets into the passage's text, which is not
changed. Highlights and notes are offsets into the same text, so a different
count here would show the reader the wrong words in the accent.

Never edit an output by hand.

```sh
flutter test test/proof_texts_golden_test.dart                                   # verify
flutter test test/proof_texts_golden_test.dart --dart-define=UPDATE_GOLDENS=true # rewrite the outputs
```

To add a case, write its inputs into the file (`about`, `style` and `text`; or
`installed`, `style` and `text` for a look-up) and run the second command, then
read the diff.

| Field | Meaning |
|---|---|
| `styles` | A work's source type and slug, and how it cites Scripture: null where its citations don't open. `commas`: "John 14, 23" is a chapter and a verse. `greekPsalms`: psalms by the Greek and Latin numbers. `latin`: 1 and 2 Kings are 1 and 2 Samuel, and the Douay-Rheims is asked first for a book the King James Version hasn't got. `fourKings`: 1 and 2 Kings are 1 and 2 Samuel, and nothing else differs. |
| `psalms` | A psalm and verse by the Greek numbers, and the King James Version's. |
| `texts` | A passage and every citation in it. `at` is its place, `label` the reference as the work numbers it, `references` what it opens in the King James Version's numbers, and `kingJames` those written out where they differ from `label`. From the corpus unless `about` says what the case is for. `work` is a slug, whose `misprints` then count. |
| `bibles`, `chapters` | A small library. |
| `passages` | A citation, the Bibles on the device, and what is shown: the Bible, the chapter's unit and its verses, a list to each run. `bible` null: none there has the book. A chapter with no runs hasn't got the verse. |
| `lines` | Lines of a chapter, and the verses read from them. A line with no whole number of its own ("4a.", as the Septuagint has) goes on with the verse before, and is shown wherever that verse is. |
| `misprints` | Citations that print a wrong number, by the work's slug. Written from `proof_text_misprints.dart`; `ProofTextMisprints.swift` has to say the same. |

## The rules

A wrong verse is worse than none, so what can't be read for certain stays
plain text.

- A book is a capitalised name or abbreviation. Those that are also words
  ("Is", "Am", "Job", "Mark") need a verse after them.
- A chapter is arabic or roman; a verse is arabic. Between them stands a colon,
  a full stop, "ver.", a space or comma after a roman chapter, or a comma in a
  work of the `commas` style. A chapter alone counts too ("Psalm li."), though
  not in roman capitals, which are how popes are numbered ("Leo XIII"), unless
  it is a psalm or follows "chap.".
- A chapter the book hasn't got makes no citation. A verse the chapter hasn't
  got does, unless it is listed as a misprint: the words are looked up later,
  and the reader is told.
- More places in the same book follow a semicolon, a comma or "and": "John
  14:16; 15:26", "Heb. ix. 24 and x. 12". Each is a citation of its own; verses
  of one chapter ("John 16:13, 16-18") are one citation.
- "chap. ii. 7" is of the book last cited in the paragraph, no more than 300
  units back. "ver. 5" is of the chapter last cited, no more than 600 back, and
  only where the paragraph has cited one chapter and named no other book or
  chapter: after "in chap. xiv. he describes", "the next chapter" or "x. ver.
  5, xi. xii.", it could be of either.
- After "this epistle" (or "very epistle", "book", "gospel"), "chap. iii. 13"
  is of the book the work is on, which isn't named, and makes no citation. After
  "this very epistle" and "this same letter" neither does "ver. 5".
- A numbered book may be a saint's ("1 S. John 1.8", "2 St. Peter"). A roman
  number with a full stop counts after a bracket, "in" or "see" ("(I. Cor. ii.,
  9.)", "in I. John iii. 4"). After anything else it may be the word: "greater
  than I. John xiv. 28" is the Gospel, and where the first epistle has the
  chapter too, neither is linked.
- "Philip II. 3 ships", "James I. 5 February" and "James I. 5 May 1603" are
  kings.
- **A number the work prints wrong makes no citation.** Where the words quoted
  are another verse's ("lead us not into temptation. (Matthew 6:12)"), or the
  chapter hasn't got the verse, the citation is listed in
  `proof_text_misprints.dart` and stays plain text. The printed words are never
  changed. To add one, write it in both apps' lists as the work prints it, with
  enough of the words before it to tell it from one that is right, and rewrite
  the outputs.
- A whole psalm by the Greek numbers opens the words it has there: the Greek 9
  is the King James's 9 and 10, and the Greek 115 is its 116:10-19. A range that
  begins with a second half ("Psalms 115-117") opens from the start of that
  chapter.
- A number that a scan has split ("1 6") makes no citation.
