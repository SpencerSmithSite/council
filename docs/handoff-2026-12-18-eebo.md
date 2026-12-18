# Handoff: official texts from the andcross open library, 2026-12-18

Written for the next Claude Code session so the work isn't done twice. Done
in a claude.ai thread while Claude Code usage was out, on branch
`claude/project-thread-rcovxg`. Captain's ask: from the andcross open library
(`andcross-studio/open-library`), add everything Council can add.

## What came out of the open library

The library catalogues about 12,150 items. Council's scope (councils, and the
official teaching of the whole church or of a creedal tradition, or a pivotal
figure of one) and its text standard (keyed, not OCR; public domain or
openly licensed) leave one group: **the official formularies keyed by the
Text Creation Partnership (EEBO-TCP)**. Nine are ready here. The rest of the
library is general Christian reading, uncorrected archive.org OCR, or
Wikisource text under CC BY-SA.

Per `SOURCES.md` ("take every work from the archive that holds it"), each
text was fetched from the TCP's own GitHub repository for it, not from the
open library's copy.

## Done

`tools/ingest_eebo.py` (`fetch`, `parse`) writes `tools/data/eebo_units.json`.
Nine new works, appended, replacing nothing published:

| Work | TCP | Tradition, kind | Units | Characters |
|---|---|---|---|---|
| The Book of Common Prayer (1662), 1693 printing | A28758 | Anglican, Liturgy | 255 | 938 K |
| The Books of Homilies (1547-1571), 1687 printing | A32977 | Anglican, Sermon | 199 | 1,213 K |
| The Canons of 1604, 1678 printing | A32989 | Anglican, Church Order | 143 | 149 K |
| Jewel, An Apology of the Church of England (Anne Bacon, 1564) | A04459 | Anglican, Treatise | 32 | 239 K |
| The Savoy Declaration of Faith (1659) | A52591 | Reformed, Confession | 38 | 112 K |
| The Directory for the Public Worship of God (1644) | A36061 | Reformed, Liturgy | 19 | 76 K |
| The Cambridge Platform, 1671 printing | N00105 | Reformed, Church Order | 21 | 93 K |
| Calvin, The Genevan Catechism (English, 1556) | A17610 | Reformed, Catechism | 49 | 146 K |
| The Standard Confession (1660) | A77414 | Baptist, Confession | 3 | 22 K |

- **Rights.** Each file's `<availability>` carries the CC0 1.0 waiver, and
  `parse` refuses a file without it. Public domain by date as well. The
  rights and collection fields credit the TCP and give the TCP id and the
  Wing, STC or Evans number of the printing keyed.
- **Text.** Glyphs only are modernised (long s, `ʋ`, `Ʋ`); spelling, *u/v*
  and *i/j* stay as printed. Line-end hyphens are joined. The keyers'
  unreadable places stay as `[…]`; each work's count is asserted, so a TCP
  re-keying fails loudly. Pages the printer set twice and marginal notes
  (scripture references, running summaries) are left out.
- **Left out on purpose.** Title pages, contents, errata, colophons; the
  Prayer Book's tables of lessons, calendar and tables of feasts (the
  apparatus-that-reads-as-text problem `TODO.md` names); Jewel's list of sees
  and colleges; the Savoy Platform of Discipline (in from Schaff, and this
  printing lacks its last pages).
- **Units.** By the book's own divisions, under 9,000 characters each; a
  longer division is cut at its subdivisions or split at paragraphs into
  "(part n)". Canons one per canon; the Psalter one per morning or evening
  ("Psalms 1-5 (Morning Prayer)"; Psalm 119's days by their Latin section
  heads); Calvin's catechism one per Sunday from its marginal marks, with
  the printer's misnumbering (36 set as 26) read in order. The Admonition
  printed before each book of Homilies is titled for the second book the
  second time, so no two units share a title.
- **Checked.** Every word of each kept text is present in its units, and no
  word was added. `tools/test_ingesters.py` has `test_eebo_formularies`
  (counts, credit, glyphs, gap counts, Calvin's Sundays, refusal without the
  waiver, nothing replaced). All tests pass.
- **Append only.** See the pipeline rehearsal below.

## Held: old-spelling search comes first

`SOURCES.md` and `TODO.md` say early-modern English goes in only once search
understands old spelling (*vertue*, *heauen*). So these are ready but not
loaded.

## The full pipeline, so they work like everything else

The nine works go through exactly the path every other work takes: an
ingester writes the shared units format (`title`, `date`, `tradition`,
`kind`, `url`, `rights`, `collection`, `author`, `editor`, `notes`, and
`units` of `number`, `title`, `content`), `load_ccel.py` inserts them, and
the corpus build makes their tags, chunks, embeddings and packs. Nothing in
that path is per-work: once the units are in `content_units`, the tools
pick them up.

**Embeddings are made only at corpus build time**, from the full database
on the Mac (the ONNX model, `assets/model/model_quantized.onnx`, isn't in
the repository). So the new works become searchable by meaning only when
Claude Code runs the sequence below. When old-spelling search is done, run
`TODO.md`'s *Publishing a corpus change* sequence, in order:

```bash
python3 tools/ingest_eebo.py fetch && python3 tools/ingest_eebo.py parse
python3 tools/load_ccel.py --units tools/data/eebo_units.json --write   # also rebuilds the FTS index
python3 tools/tag_units.py --write            # topic tags; the step that gets skipped
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write   # --incremental, and .venv
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py          # touches only sources without a URL; these have one
python3 tools/build_packs.py --write          # expect "id space 4 (unchanged ...)"
```

then upload `dist/packs` to the release, and refresh the site's source list
(`tools/export_catalogue.py --out <site>/public/council/assets/data/sources.json`)
and the README counts, as on 2026-12-15.

Before publishing, check **each pack's description against the works actually
included in that pack**. Correct any description that lists a work the pack
does not contain; the manifest, catalogue and app descriptions must agree
with the built pack's contents.

**Rehearsed here on a copy of the sample database** (everything but the
embeddings and the pack write):

- `load_ccel.py`: 9 sources, 759 units at ids 188115-188873, above the
  published mark 188114; every existing source and unit byte-for-byte
  unchanged. Full-text search finds the new text at once (the loader
  rebuilds `content_fts`). One new source type, **Church Order**, for the
  Canons and the Cambridge Platform.
- `tag_units.py`: 568 of the 629 Anglican units and 108 of the 127 Reformed
  ones tagged, all 3 Baptist. The keyword tagger reads modern spelling, so
  old spellings (*baptisme*, *faithe*) can miss a tag; worth a look when
  old-spelling search lands, since it could feed the tagger too.
- `build_chunks.py`: 2,804 chunks for the new units, the same
  `unit_id * 1000 + sequence` ids as the rest, so `--incremental` embeds
  only these.
- `audit_corpus.py`: 0 sources with no primary text; 21 of the 759 units
  marked "unknown" for repeated phrases (Prayer Book collects, canons,
  catechism answers), the same false positive the Wesley handoff records,
  and genuine text. `audit_completeness.py`: nothing flagged.
- `build_packs.py` dry run: no new work in the bundled core (so no app
  release is needed for them); the Genevan Catechism goes to `f-calvin`,
  the rest to `f-anglican` (+2.5 M characters), `f-reformed` and
  `f-baptist`; "id space 4 (unchanged, this build only appends)".

**PR 186 (Wesley's Notes)** has the same units format and loads the same
way, so it needs nothing more in code. Its handoff lists the build as
`build_chunks`, `build_embeddings`, `build_packs`, and leaves out
`tag_units.py --write`, the `--incremental` flag with `.venv/bin/python` on
the embeddings, the two audits and the source-list refresh. Run the full
sequence above for it too; one run covers both PRs if they load together.

## Already in Council

The Thirty-Nine Articles, the Church Catechism, the Savoy Platform and the
Westminster Confession and catechisms are in from modern-spelling editions;
the TCP copies are no better for reading and are not taken. The Prayer
Book's own Catechism is in the 1662 book as printed; it is a separate text
from the Schaff copy, so nothing is replaced. Wesley's Notes on the New
Testament are draft PR 186 from CCEL.

## Not taken, and why

- **Hooker, *Laws of Ecclesiastical Polity*.** Being handled on its own task;
  the research file (section 12) prefers the Keble 1888 edition, modern
  spelling, with TCP A44334 as a second witness.
- **Odes of Solomon.** Not in any included tradition's canon.
- **Peshitta New Testament.** Syriac; adds no books to the canons Council
  carries.
- **Wikisource texts (CC BY-SA).** Captain's rule is to flag CC BY-SA, not to
  add it silently; none of these was in scope and of better text than what
  Council has.
- **archive.org OCR.** Below the text standard; usable only as a second
  witness.
- **The 1649 Cambridge Platform (A55001/N00008).** Far more unreadable places
  than the 1671 printing taken.
- **The Orthodox Creed (1679).** Not in EEBO-TCP.

## Could not be opened from here

The open library's GitHub release archives and andcross.studio returned 403.
The repository itself (catalogue and text files) was read from a public
clone.

## Follow-ups worth a look

- CCEL works the open library also lists, in modern spelling and so not
  held by search: Luther's *Bondage of the Will* (the open library names
  Cole, 1823; `TODO.md` asks for an edition that says so, so check the CCEL
  text against a Cole printing first), Ignatius's *Spiritual Exercises* (Mullan, 1914; research file
  section 8), Teresa's *Interior Castle* (Stanbrook, 1921).
- More formularies on `SOURCES.md`'s wanted list that the same ingester
  could take, one manifest entry each, if the TCP has a clean copy (not
  checked): the Westminster Form of Church Government, the Directory for
  Family Worship, the First Book of Discipline (1560), Beza's Confession.

## Not tested

- The embeddings and the pack write, which need the full database and the
  model on the Mac.
- Either app reading the new units, and how the reader shows `[…]` and
  long Prayer Book rubrics (the ¶ marks are kept).
- `CHANGELOG.md`: the entry is in the PR description, left out of the PR so
  it doesn't conflict with other open branches.
- `tools/test_ingesters.py` also changes in PR 186; the two `main()` lists
  conflict trivially (keep both tests).
