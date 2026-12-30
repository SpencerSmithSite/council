# Handoff: Theodotus's *Excerpts* are Clement's, 2026-12-28

New Advent 0802, *Excerpts* by "Theodotus", is Clement of Alexandria's *Eclogae
propheticae*. The evidence is in `SOURCES.md` (*A wrong credit in the Ante-Nicene
Fathers*). It becomes **Excerpts (Eclogues)** by **Clement of
Alexandria**. Prepared in a cloud session without the full corpus. Nothing is
published, and Captain decides when it is.

## It has to go out with the next app release

The Clement pack takes works by author, so this one moves there from the pack with
the rest of the Fathers (`f-fathers-rest` to `f-clement-alexandria`). A reader who
has the old Fathers pack and is given the new Clement pack would be handed the same
rows twice, and the install fails (tried on a copy: `UNIQUE constraint failed:
sources.id`). Raising the id space prevents that, and it comes with an app release.

- **The text corrections already raise it, from 4 to 5**
  (`docs/handoff-2026-12-22-text-corrections.md`), and are not published yet. In
  the same build, this costs readers nothing more.
- **Published on its own later, it would raise it again**, and every reader would
  download their collections once more for one name.

The ledger didn't record which pack a work was in, so the build could not have
noticed. The entry for this work (source 876) now says `f-fathers-rest`, which is
where the published packs have it.

## On the Mac

**Already done for the next release:** `~/Programming/council/corpus-v24-draft-2`
was built on 2026-12-28 from this branch at `54403543`, with the right title and
Malachi's correction in it. A review built it twice more from the steps below, and
all 60 packs and the manifest came out byte for byte the same. The steps are for a
new build only.

After the text corrections, in a checkout with this branch merged, start from a
**copy** of the newest corrected corpus
(`~/Programming/council/corpus-v24/assets/theology.db`, or a later one) as
`assets/theology.db`. Leave the original alone.

**The draft library of 2026-12-28 has an earlier title.**
`~/Programming/council/corpus-v24-draft` was built from this branch at `f3023477`,
when the title was *Excerpts (Prophetic Eclogues)*. `correct_credits.py` refuses a
title it doesn't know. To go on from a copy of that corpus, with Malachi's
correction already in it, put the old credit back first. It has to print 1:

```bash
sqlite3 assets/theology.db "UPDATE sources SET title = 'Excerpts', author = 'Theodotus'
  WHERE id = 876 AND title = 'Excerpts (Prophetic Eclogues)'; SELECT changes();"
```

Then, whichever copy it is:

```bash
python3 tools/correct_credits.py            # has to name source 876, and only it
python3 tools/correct_credits.py --write
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
```

Two columns of one row change. The text doesn't, so there is nothing to tag,
chunk or embed again, and the verse sheet's index reads the author from the
corpus. Then the packs, measured against the ones readers have.

**Commit the bundled library first if Malachi's correction is in this corpus**
(`docs/handoff-2026-12-25-king-james-malachi.md`, step by step, up to its new
`assets/theology.db.gz`). The pack build writes that file too, and the last line
below puts back the committed one. Uncommitted, the correction would be undone
there without a word. So the first line stops if the file has changes:

```bash
# LIVE is the corpus the live packs were built from, as in the text corrections:
# this one until another release is published.
LIVE=~/Programming/council/more-bibles/assets/theology.db
git diff --quiet HEAD -- assets/theology.db.gz || { echo "commit theology.db.gz first"; false; } &&
python3 tools/build_packs.py --unpublished &&
python3 tools/build_packs.py --write --unpublished --previous-db "$LIVE" &&
git checkout -- assets/theology.db.gz       # back to the committed one
```

- The report has to say `regrouped  Excerpts (Eclogues)  (source 876)
  f-fathers-rest -> f-clement-alexandria`, and id space 5.
- Against the packs already built in `corpus-v24`, only `f-clement-alexandria` and
  `f-fathers-rest` should differ. If another does, find out why before using it.
- `assets/pack_catalogue.json` is written by this build. It is not edited by hand
  here, so until then the app lists the work as the published packs do.
- `tools/data/id_ledger.json`, `assets/unit_id_migrations.json` and the catalogue
  go in with the release, as the text corrections' handoff says.

**When they are published, 12 packs change, not the 10** that the text corrections'
handoff first listed: `f-clement-alexandria` and `f-fathers-rest` come on top.
Upload both, or neither. With only the new Clement pack, its install fails beside
the old Fathers one. With only the new Fathers pack, the work is in no pack at all.

After publishing, the website's catalogue: `tools/export_catalogue.py`.

## Draft 382, author pages

382 adds `tools/data/author_descriptions.json`, which isn't on this branch. Once
both are in, take `"Theodotus"` out of it:
its note explains the wrong credit, and nobody would be listed under that name.
Until the catalogue is built again the app still lists Theodotus, so take it out in
the same step. Clement's own note can stay as it is.

## Checked

- On a copy of the bundled library, with Clement's works, this one and one other
  loaded: `sources` is the only table that changes. Unit ids, text, unit titles,
  tags and chunks are the same, row for row.
- **Highlights, notes, bookmarks and reading positions** are kept by unit or
  source id in both apps, and those don't change. The work's slug doesn't either,
  and neither app looks a work up by it.
- Both new packs merge into an empty library, and the old Fathers pack with the new
  Clement one fails, as above.
- Every collection that has the old pack has Clement's too, so no reader loses the
  work. *Ante-Nicene Writers* gains it.
- The next `ingest_newadvent.py parse` keeps the correction, and stops if New Advent
  changes what it prints.

## What a reader will notice

- Notes, highlights and bookmarks made before still show the title they were saved
  with, *Excerpts*, beside their words in the list and in an export. New ones show
  *Excerpts (Eclogues)*. Both open the same passages.
- The passages are still called "Excerpts — 1" to "Excerpts — 13".
- Searching the Library for *Excerpts* or *Eclogues* finds it. Searching for
  *Theodotus* no longer does: the apps have no way to keep a second author name.
  Nor does *prophetic*, on purpose (`SOURCES.md` says why).
- **Ask is the same.** "What do the Excerpts of Theodotus say?" found this work
  before and no longer does, in either app, and "the Prophetic Eclogues" doesn't
  name it. "What does Clement say in the Eclogues?" does.
- If this work's passages ever get new ids, notes saved under the old title would
  go to Unplaced, as after any renaming (`UnitIdMigrations`).

- **Requests for "excerpts"** (Codex's review, 2026-12-28): the word no longer makes
  Ask take a question for this work, in either app. "Can you give excerpts from
  Clement of Rome about baptism?" did, through "excerpts" and "Clement". This is app
  code: no pack depends on it, and none has to be built again for it.

## Not checked

- Anything on the full corpus, and the packs in either app.
