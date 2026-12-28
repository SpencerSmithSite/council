# Handoff: Theodotus's *Excerpts* are Clement's, 2026-12-28

New Advent 0802, *Excerpts* by "Theodotus", is Clement of Alexandria's *Eclogae
propheticae*. The evidence is in `SOURCES.md` (*A wrong credit in the Ante-Nicene
Fathers*). It becomes **Excerpts (Prophetic Eclogues)** by **Clement of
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

After the text corrections, in a checkout with this branch merged, start from a
**copy** of the newest corrected corpus
(`~/Programming/council/corpus-v24/assets/theology.db`, or a later one) as
`assets/theology.db`. Leave the original alone.

```bash
python3 tools/correct_credits.py            # has to name source 876, and only it
python3 tools/correct_credits.py --write
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
```

Two columns of one row change. The text doesn't, so there is nothing to tag,
chunk or embed again, and the verse sheet's index reads the author from the
corpus. Then the packs, measured against the ones readers have:

```bash
# LIVE is the corpus the live packs were built from, as in the text corrections.
python3 tools/build_packs.py --unpublished
python3 tools/build_packs.py --write --unpublished --previous-db "$LIVE"
git checkout -- assets/theology.db.gz       # the core doesn't change
```

- The report has to say `regrouped  Excerpts (Prophetic Eclogues)  (source 876)
  f-fathers-rest -> f-clement-alexandria`, and id space 5.
- Against the packs already built in `corpus-v24`, only `f-clement-alexandria` and
  `f-fathers-rest` should differ. If another does, find out why before using it.
- `assets/pack_catalogue.json` is written by this build. It is not edited by hand
  here, so until then the app lists the work as the published packs do.
- `tools/data/id_ledger.json`, `assets/unit_id_migrations.json` and the catalogue
  go in with the release, as the text corrections' handoff says.

After publishing, the website's catalogue: `tools/export_catalogue.py`.

## Draft 382, author pages

Once both are in, take `"Theodotus"` out of `tools/data/author_descriptions.json`:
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
  *Excerpts (Prophetic Eclogues)*. Both open the same passages.
- The passages are still called "Excerpts — 1" to "Excerpts — 13".
- Searching the Library for *Excerpts* finds it. Searching for *Theodotus* no
  longer does: the apps have no way to keep a second author name.
- If this work's passages ever get new ids, notes saved under the old title would
  go to Unplaced, as after any renaming (`UnitIdMigrations`).

## Not checked

- Anything on the full corpus, and the packs in either app.
