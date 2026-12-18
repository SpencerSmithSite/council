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
  the printer's misnumbering (36 set as 26) read in order.
- **Checked.** Every word of each kept text is present in its units, and no
  word was added. `tools/test_ingesters.py` has `test_eebo_formularies`
  (counts, credit, glyphs, gap counts, Calvin's Sundays, refusal without the
  waiver, nothing replaced). All tests pass.
- **Append only.** On a copy of the sample database: 9 sources and 759 units
  at ids 188115-188873, above the published mark 188114; every existing
  source and unit byte-for-byte unchanged; `build_packs.check_id_space`
  reports id space 4 unchanged, "this build only appends". `load_ccel.py`
  creates one new source type, **Church Order**, for the Canons and the
  Cambridge Platform.

## Held: old-spelling search comes first

`SOURCES.md` and `TODO.md` say early-modern English goes in only once search
understands old spelling (*vertue*, *heauen*). So these are ready but not
loaded. When *Search that understands old spelling* is done:

    python3 tools/ingest_eebo.py fetch
    python3 tools/ingest_eebo.py parse
    python3 tools/load_ccel.py --units tools/data/eebo_units.json --write

then the usual corpus build (`build_chunks.py --write`,
`build_embeddings.py --write`, `build_packs.py`, id ledger, pack catalogue).
If PR 186 (Wesley's Notes) loads first, the ids simply start higher.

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

- The full-database load, chunks, embeddings and `build_packs.py` on the real
  corpus. By `tools/data/packs.json`, the Genevan Catechism falls into
  `f-calvin` (author John Calvin) and the rest into their traditions'
  fragments; `f-anglican` grows by about 2.5 M characters.
- Either app reading the new units, and how the reader shows `[…]` and
  long Prayer Book rubrics (the ¶ marks are kept).
- `CHANGELOG.md`: the entry is in the PR description, left out of the PR so
  it doesn't conflict with other open branches.
- `tools/test_ingesters.py` also changes in PR 186; the two `main()` lists
  conflict trivially (keep both tests).
