# Handoff: the Bible page's paragraphs, 2026-12-24

Branch `claude/bible-page-307-cqejs7`, issue 307. Both apps now set a chapter of
the Bible as a page of a book. **The file that says where the King James's
paragraphs and lines of poetry begin is a sample: Ruth 1, Psalms 23 and 24 and
Luke 2.** The rest has to be built on Captain's Mac before this merges, because
ebible.org can't be reached from the cloud sandbox and the other Bibles are only
in the full library.

A chapter with no breaks is safe but plain: it opens as designed and then runs
on as one paragraph.

## On the Mac

From a checkout of the branch, not the main working copy, with the Bibles'
cached downloads (`.cache/bibles/*_usfm.zip`) and `assets/theology.db` in
place. Copy or link them in from wherever the last corpus was built. Nothing
here writes to either.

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
   machine readings of it. They should come out the same. If they don't, look at
   which is right before going on.

Then open the app and read a few chapters against a scan of the 1873 print:
Genesis 1, Job 3, Psalm 119, Isaiah 40, Matthew 5, Revelation 4.

An edition that starts every verse on a line of its own has no paragraphs to
give. The report says `none` and it gets no file, on purpose.

Commit `assets/layout/` to this branch. The Xcode project takes the folder as a
whole, so new files in it need no `xcodegen`.

## What was tested, and what wasn't

- Android, Windows and Linux: every test passes, and pages were drawn and looked
  at on Linux at phone and window sizes, light and dark, and at large text.
- iPhone, iPad and Mac: compiled and tested in CI only. The tests lay the pages
  out with TextKit on a Mac, and their drawings of Ruth 1, Psalm 23 and Luke 2
  were looked at (set `COUNCIL_PAGE_SNAPSHOTS` to a folder to draw them again).
  Nobody has seen it in the app or on a device. Look at Ruth 1, Psalm 23, Psalm 117 and Psalm 119 on an iPhone, at the
  usual text size and at the largest, and with VoiceOver on.
- The tool's reading of USFM is tested on small examples, not on the real 1873
  file, which it has never seen.
