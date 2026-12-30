# Handoff: the Bible page's paragraphs, 2026-12-24

Branch `claude/bible-page-307-cqejs7`, issue 307. Both apps now set a chapter of
the Bible as a page of a book.

**Built on Captain's Mac on 27 December, for every Bible whose own file marks
paragraphs or poetry:** the King James (from the 1873 Cambridge Paragraph Bible),
World English, American Standard, Berean, Darby, Douay-Rheims and Brenton's
Septuagint. Young's, Webster's and the Geneva mark nothing inside a chapter, so
they have no file, and each chapter runs on as one paragraph.

**Built again on 29 December**, after the review of pull request 343 found that
a break was placed without being counted where our text has a word of its own
between the two lines. Such a break is now left out and counted. Six went, in
five verses of the King James and the World English; the other five files came
out the same. The counts of breaks not placed are now 17 for the King James
(15 of them the notes that close Acts and the epistles, which our text hasn't
got), 4 for the World English, 55 for Brenton and none for the rest.

**To run again when a Bible's text is corrected.** Malachi 4 loses a heading of
the e-text's (pull request 346) when the bundled library is next built, and the
King James's file has to be built from that text in the same change:

```bash
python3 tools/build_bible_layout.py build --write
python3 tools/build_bible_layout.py check
git diff --stat assets/layout/
```

A rebuild that changes nothing shows only that the files are the ones the tool
makes. That the breaks are right rests on the report, on `check`, and on the
chapters read against the printed page, below.

What follows is how the files were first built, for the next Bible or the next
correction to one.

## On the Mac

From a checkout of the branch, not the main working copy, with the Bibles'
cached downloads (`.cache/bibles/*_usfm.zip`) and `assets/theology.db` in
place. Copy or link them in from wherever the last corpus was built. `build` and
`check` only read them. `fetch` adds the 1873 Bible to the cache.

```bash
python3 tools/build_bible_layout.py fetch
```

It downloads the 1873 Cambridge Paragraph Bible and prints its licence page.
**Stop if that page doesn't say public domain.** Then:

```bash
python3 tools/build_bible_layout.py build            # a report, writes nothing
python3 tools/build_bible_layout.py build --write
python3 tools/build_bible_layout.py check            # must say ok for every file
python3 tools/test_ingesters.py
flutter test test/bible_layout_golden_test.dart test/bible_page_test.dart
```

Look at three things in the report:

1. **The King James should say 1189 of 1189 chapters**, or close to it. Any it
   has no source for are listed.
2. **"breaks not placed"** counts line breaks whose words couldn't be matched to
   ours and were left out. A few hundred over the whole Bible would be ordinary
   (inferred: the two differ in spelling and in a small number of words). More
   than one in twenty of the breaks means the matching has gone wrong: say so
   on the pull request rather than shipping it.
3. **`git diff assets/layout/the-holy-bible-king-james-version.json`**: the four
   sample chapters were read by hand from the printed page, in two separate
   machine readings of it. Psalm 23 and Luke 2 came out the same. Ruth 1 opens
   without an indent and Psalm 24 has a space above verse 7, as the source has
   them. If anything else differs, look at which is right before going on.

Then open the app and read a few chapters against a scan of the 1873 print:
Genesis 1, Job 3, Psalm 119, Isaiah 40, Matthew 5, Revelation 4.

An edition that starts every verse on a line of its own has no paragraphs to
give. The report says `none` and it gets no file, on purpose.

Commit `assets/layout/` to this branch. The Xcode project takes the folder as a
whole, so new files in it need no `xcodegen`.

## What was tested, and what wasn't

- Android, Windows and Linux: every test passes, and pages were drawn and looked
  at on Linux at phone and window sizes, light and dark, and at large text.
- iPhone, iPad and Mac: the tests lay the pages out with TextKit in CI, and
  their drawings of Ruth 1, Psalm 23 and Luke 2 were looked at (set
  `COUNCIL_PAGE_SNAPSHOTS` to a folder to draw them again). Seven chapters were
  read in the iPhone simulator at the usual text size. Nobody has seen it on a
  device. Look at Ruth 1, Psalm 23, Psalm 117 and Psalm 119 on an iPhone, at the
  usual text size and at the largest, and with VoiceOver on.
- The seven files: Codex built 70 chapters again from the sources on 28 December
  and all came out the same. That was before the change to the tool described
  above, after which all seven were built again whole.
