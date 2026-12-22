# Council TODO

The corpus ledger: what is in the app, what is missing, what should be added
next, and what was taken out and must not come back.

Everything here is checked by a tool rather than remembered. Run all three
before and after any corpus change:

```bash
python3 tools/audit_corpus.py          # generated filler vs primary text
python3 tools/audit_completeness.py    # contents pages filed as the work
python3 tools/prune_unprovenanced.py   # sources with no recorded origin
```

*Last verified: 2026-08-30 · 734 sources, 108,623 units, 495.2 M characters ·
468,229 chunks and 468,229 vectors · 7 branches and 31 traditions, **21 of them
holding text, across all seven branches** · 54 fragments, 308.7 MB published ·
all three audits clean except the three noted at the bottom.*

*Two version numbers, and they are not the same one. `CORPUS_VERSION` is
**16** — the stamp on the bundled database, which the app compares against its
own to decide whether to unpack a fresh copy; it moves only when the bundled
file changes, which means only with a release. The corpus **build** numbers
that appear in prose below (v15, v16, v17) count rebuilds of the content and
have never been the same sequence. `idSpace` is **2**, which is what actually
decides whether published packs install into an app already in the field — see
*Id space 2* below for why it moved when no id did.*

---

## Before the official release

2026.12.9 is published as a **pre-release**, as 2026.10.29+8 and 2026.8.2+7 were before it. What stands between that and a
release called official is distribution trust, not features — an installer the
operating system does not warn about. The detail for each is further down; this
is the index, so the gate is in one place.

- [x] **Android signing** — done 2026-08-06. The only one of these that could
      not have been fixed afterwards. See *App work*.
- [x] **The next release must carry the new bundled corpus** — done with
      2026.10.29+8. `CORPUS_VERSION`
      moved to 16 on 2026-08-30 because the bundled database gained a
      `branches` table, and the Read shelf's query joins it. A build shipping
      the new Dart against the old `assets/theology.db.gz` does not degrade —
      it throws, because a join against a table that does not exist is an
      error. `assets/theology.db.gz` and `assets/pack_catalogue.json` are both
      rebuilt and committed; the check is that `DatabaseService.corpusVersion`
      and `build_packs.CORPUS_VERSION` both read 16.
- [x] **Notarise the macOS DMG** — done with 2026.12.9 (2026-12-10). See
      *Release signing*.
- [x] ~~**Sign the Windows installer**~~ — decided against, 2026-12-10: no
      code-signing certificate will be bought. The download page's note
      explains SmartScreen's warning instead. See *Release signing*.
- [x] **Say on the download page that the Android pre-release cannot be updated
      over** — done with 2026.10.29+8. Lands *with* the release cut, not before — the page must never
      describe a build that is not published yet. See *App work*.

**Where this stands, 2026-12-21:** every item above is settled. Release
2026.12.21 (15) is the current one on every platform; iPhone and iPad build 15
is in TestFlight, waiting for Apple's beta review for outside testers.
Submitting to the App Store is the step left, tracked in `apple/PLAN.md`
Phase 9 and under *App work* below. GitHub keeps marking app releases as
pre-releases whatever happens here, because the repository's "latest" release
must stay the content packs.

**2026-12-21:** 2026.12.21 (15) is out for Mac, Android, Windows and Linux,
with `corpus-v20` as the latest release, and build 15 for iPhone and iPad is
uploaded to App Store Connect. The Mac app stays off TestFlight: it isn't
sandboxed, and ships as the notarised DMG.

**Verified by hand, 2026-08-06:** a physical Android phone, a Mac, an iPhone
and an iPad all run the app with the AI features working. The gaps that remain
— the Windows and Linux update hand-off, a desktop model download — are
accepted rather than closed, and are listed under *App work* so they stay
visible rather than forgotten.

---

## Id space 2 — 2026-10-29, and the check that missed it

Found while cutting 2026.10.29. The 2026-08-30 rebuild gave `traditions` four
columns for the branch taxonomy (`branch_id`, `parent_id`, `full_name`,
`sort_order`) and moved no id, so `check_id_space` reported "unchanged —
publish whenever you like". Publishing would have broken every pack install on
2026.8.2: `PackService._merge` copies reference rows with
`INSERT OR IGNORE INTO traditions SELECT * FROM pack.traditions`, which is
positional, and SQLite refuses 9 values for a 5-column table. Confirmed by
diffing a fragment downloaded from release `corpus-v17` against `dist/packs`.

The id ledger now records the column list of every packed table, and a table
both builds carry with different columns is a fourth fault, `reshaped`, beside
`moved`, `rewritten` and `occupied`. A table *new* to the packs is not — an app
that predates it never names it in its merge. The ledger was seeded from the
published `corpus-v17` fragment rather than from the local database, so the
first build to check it measured itself against what readers actually hold;
it bumped the space to 2 unprompted, and `DatabaseService.idSpace` followed.

The bump costs readers nothing extra. `corpusVersion` moved 15 → 16 in the same
release, which already replaces the installed database and the packs merged
into it. A 2026.8.2 app now sees space 2 and says to update, instead of failing
partway into a merge.

The end-of-build message was also wrong in the other direction: it re-read the
ledger *after* writing it, so it compared the build with itself and always said
"publish whenever you like". It now compares against the space read before.

## Removed because nothing read it — 2026-08-30

- **`assets/metadata.json`** was listed in `pubspec.yaml`, so it was bundled
  into every build on every platform, and nothing in `lib/` ever opened it.
  Checked before deleting rather than after: every `rootBundle` call in the app
  accounts for a different asset — `theology.db.gz`, `pack_catalogue.json`, the
  tokenizer vocab and the ONNX model — so there was no path by which it could
  be read. Its contents were stale by two hundred sources (437, dated
  2026-07-21) and would have been believed by the first person to wire it up.
  `pack_catalogue.json` is the file that actually carries corpus statistics,
  and it is regenerated by `build_packs.py` on every build.

## Shouldn't have — removed, and why

Do not re-add any of these. Each was in the app and each was worse than the gap
it filled, because a citation makes unverified text look checked.

| removed | what it actually was |
|---|---|
| The Philokalia Selections | half its units are *Pilgrim's Progress* — Slough of Despond, Vanity Fair, the Celestial City |
| A Plain Account of the People Called Methodists (Wesley) | opens with the Didache's Two Ways and the martyrdom of Polycarp |
| The Life of Moses (Gregory of Nyssa) | three units are *Nostra Aetate* — Vatican II, 1965, **in copyright** |
| The Interior Castle (Teresa of Ávila) | alternates with Richard Foster's *Celebration of Discipline*, 1978, **in copyright** |
| The Spiritual Exercises (Ignatius) | seven paragraphs of unsourced précis under Ignatius' byline |
| The Orthodox Confession of Faith (Peter Mogila) | six paragraphs of précis; the first is just the Nicene Creed |
| Second Helvetic Confession | nine paragraphs standing in for thirty chapters |
| The Seven Ecumenical Councils | seven paragraphs of summary — **superseded**, not merely deleted: the acts themselves (creeds, canons, synodal letters, 503 K characters) were already in the corpus |
| Catechism of the Catholic Church, Lumen Gentium | © Libreria Editrice Vaticana, recorded here as public domain |
| 9 stub confessions and catechisms | superseded by sourced editions (`prune_unprovenanced.py`) |

Four of those eight were not abridgement at all but **two unrelated works
interleaved**, odd units from one and even from the other under one title — the
Philokalia, the Wesley, the Gregory of Nyssa and the Teresa. The other four are
unsourced précis standing in for the document they name. Both defects read as
genuine text, which is why "the wording looks right" was never a sufficient
test, and why `source_url` is now required rather than preferred: **every
source in the corpus records where it came from.**

Also do not re-add, on rights grounds: post-1929 texts generally, the Vatican
II documents, the 1992 Catechism, NA28/BHS, and every modern Bible translation
(ESV, NIV, NASB, NKJV, CSB, NLT, NET, AMP, LSB). See `SOURCES.md` for the full
copyright constraint.

---

## Removed on doctrinal rather than textual grounds — done in v16 (2026-08-01)

Every removal above was for a defect in the *text*: interleaved works, unsourced
précis, or copyright. This was the first cut on what a work **is**.

**Decided and executed.** All 45 below were removed and `f-apocrypha` dropped
from `packs.json`; 1 Enoch was added in their place. `tools/prune_apocrypha.py`
holds the selection rules and refuses to run if the corpus has drifted from
them, and `tools/data/withdrawn.json` is what stops a rebuild quietly restoring
them. The audit that follows is kept because it is the reasoning, and because
two of its findings are the kind that get re-assumed otherwise.

**There are no Gnostic texts in the corpus.** Gospel of Mary, Judas, Philip,
Truth, Pistis Sophia and the rest of the Nag Hammadi library are all absent, and
structurally so: every patristic text here comes from the 1880s Ante-Nicene and
Nicene Fathers volumes via newadvent, and Nag Hammadi was not found until 1945.
Its translations are all modern and in copyright, so that library could not have
been ingested even deliberately.

**The corpus's "Gospel of Thomas" is not the Gnostic one.** `[909]` is the
*Infancy Gospel of Thomas* — ANF Vol. 8, newadvent 0846, miracle stories about
the boy Jesus, opening "I Thomas, an Israelite, write you this account… the
miracles of our Lord Jesus Christ in His infancy." The Gnostic sayings gospel is
a different work and is not here.

**What is here: 40 works bylined `Apocrypha`,** 1.43 M characters, all in
fragment `f-apocrypha`. None is in the bundled core — but the fragment is listed
in the **Church Fathers** and **Ante-Nicene Writers** collections in
`tools/data/packs.json`, so a reader installing either gets all 40 without ever
choosing apocrypha. That, rather than their presence in the database, is the
part worth deciding about.

| group | works | note |
|---|---|---|
| Infancy and nativity gospels | Infancy Thomas, Protoevangelium of James, Pseudo-Matthew, Arabic Infancy, Nativity of Mary, History of Joseph the Carpenter | the Protoevangelium is where Joachim and Anne, and the perpetual-virginity tradition, come from |
| Pilate cycle | Gospel of Nicodemus (192 K, the largest), Report/Letter/Giving Up/Death of Pilate, Avenging of the Saviour, Narrative of Joseph of Arimathea | Nicodemus is the source of the Harrowing of Hell |
| Apocryphal Acts | Andrew, John, Thomas, Philip, Peter & Paul, Paul & Thecla, Barnabas, Bartholomew, Matthew, Thaddaeus, Xanthippe, Andrew & Matthias, Peter & Andrew, Consummation of Thomas | Acts of John and Acts of Thomas carry the most doctrinally alien material |
| Apocalypses | Peter, Paul, John (late), Moses, Esdras, Sedrach, the Virgin | Apocalypse of Peter appears in the Muratorian canon list |
| OT pseudepigrapha | Testaments of the Twelve Patriarchs (140 K), Testament of Abraham, Narrative of Zosimus | Second Temple Jewish, not Christian forgery |
| Other | Gospel of Peter, Assumption of Mary, Doctrine of Addai | |

**Outside that bucket, four more that fit the same question:**

- `[958]` **The False Decretals** (c. 850) — the Pseudo-Isidorian forgeries, a
  deliberate fabrication of papal letters, and the clearest forgery in the corpus.
- `[647]` **Recognitions** and `[648]` **Clementine Homilies** — Pseudo-Clementine,
  carrying Ebionite material, and currently bylined **Clement of Rome** as though
  genuine. Even if kept, the byline is a misattribution the catalogue asserts.
- `[633]` **Bardesanes**, *Book of the Laws of Various Countries* — a heterodox
  author, though this particular text is his least objectionable and was written
  down by a disciple.
- `[944]` **The Legend of Barlaam and Josaphat** — a Christianised retelling of
  the life of the Buddha. Not heresy; not history either.

**Do not confuse these with the following, which should stay.** The Apostolic
Fathers are sub-apostolic and orthodox, not apocryphal: the *Didache*, the
*Epistle of Barnabas*, the *Shepherd* of Hermas, 1 Clement, Ignatius, Polycarp,
*Epistle to Diognetus*. Nor the refutations — Tertullian's *Against Marcion*,
Hippolytus' *Refutation of All Heresies* — which exist precisely to argue
against this material and are useless without knowing what they answer. Nor the
deuterocanon, which is canon for Catholics and the Orthodox and is already here
inside the Douay-Rheims, Brenton's Septuagint and the WEB.

**1 Enoch was added in the same pass; Jubilees was not.** Both are canon in the
Ethiopian Orthodox Tewahedo and Eritrean Orthodox Tewahedo churches, so on the
corpus's own principle — hold what a tradition actually receives as scripture —
their absence was a gap rather than a policy. 1 Enoch is now in from R. H.
Charles' 1917 translation via Gutenberg's proofread transcription, and is the
corpus's first Oriental Orthodox content. Jubilees has no such transcription and
is listed under *Wanted, with no clean text anywhere* above.

---

## Have — verified primary text

- **Scripture** — KJV, ASV, World English Bible, Douay-Rheims (Challoner),
  Brenton's Septuagint.
- **Early Church** — the New Advent patristic corpus, ~389 works in the Schaff
  Ante-Nicene / Nicene and Post-Nicene translations, with translator and
  edition recorded per work.
- **Ecumenical councils** — the acts themselves: creeds, canons and synodal
  letters for all seven ecumenical councils and eleven local synods.
- **Catholic** — the Summa Theologiae, complete; Trent's canons and decrees;
  à Kempis, *The Imitation of Christ*. Then, from 2026-08-30, the magisterium
  the tradition had none of: the **First Vatican Council's** dogmatic
  constitutions *Dei Filius* and *Pastor Aeternus*, including the definition of
  papal infallibility, and all thirty of **Leo XIII's** encyclicals and letters
  — *Rerum Novarum*, *Æterni Patris*, *Providentissimus Deus*, *Satis
  Cognitum*, *Immortale Dei*. `ingest_wikisource.py`. Vatican II and the
  Catechism are © Libreria Editrice Vaticana and are the gap no archive closes.
- **Reformed** — Westminster Confession, Shorter and Larger Catechisms, Belgic,
  Heidelberg, Canons of Dordt, Scots Confession. Then, from 2026-07-26:
  Calvin's *Institutes* and 45 volumes of his commentaries; Matthew Henry's
  unabridged *Commentary on the Whole Bible*; Jonathan Edwards; Thomas Manton;
  Charles Hodge's *Systematic Theology*; Albert Barnes' *Notes*; Knox, Watson,
  Flavel, Charnock, Andrew Murray. Then, from 2026-07-27: **John Owen, all 31
  works** from Goold's edition — *The Death of Death*, *Pneumatologia*,
  *Communion with God*, *Of the Mortification of Sin*, *Of Temptation*,
  *Vindiciæ Evangelicæ*, the sermons.
- **Lutheran** — Augsburg Confession and the other confessions of the Book of
  Concord, plus Luther's *Commentary on Galatians*, *Table Talk*, the Ninety-Five
  Theses and the treatises.
- **Baptist** — First London (1644) and Second London (1689) confessions;
  Spurgeon's sermons, 63 volumes, and *The Treasury of David* on all 150
  psalms; Bunyan; John Gill.
- **Methodist** — Wesley, *Sermons on Several Occasions*, all 141; Whitefield's
  sermons.
- **Anglican** — the Thirty-Nine Articles, J. C. Ryle, William Law, John Newton,
  Lightfoot on the Apostolic Fathers. Still *not* the 1662 Book of Common
  Prayer, which `SOURCES.md` once marked "(ingested)". See *Don't have*.
- **Eastern Orthodox** — Philaret of Moscow's *Longer Catechism* (608 of its 611
  questions), the Confession of Dositheus, and the *Book of Needs*.
- **Oriental Orthodox** — 1 Enoch, canon in the Ethiopian and Eritrean Tewahedo
  churches (Charles, SPCK 1917). Added 2026-08-01, corpus v16.
- **Quaker** — **being withdrawn** (2026-12-15; see *Withdraw the Quaker and
  Adventist collections*). Barclay's *Apology* in its fifteen propositions, both volumes of
  Fox's *Journal*, Penn's *No Cross, No Crown*, Woolman's *Journal*, and Sewel's
  *History*. Added 2026-08-02, corpus v17.
- **Anabaptist** — the **Dordrecht Confession of 1632**, article by article,
  and the **complete works of Menno Simons** — *The True Christian Faith*, the
  *Reply to Gellius Faber*, the *Conversion*, the epistles — added 2026-08-30
  from Wikisource, with van Braght's *Martyrs Mirror* and its 526 accounts. The
  tradition had been a martyrology with no confession and no systematics; it now
  has both. Schleitheim is the one gap left.
- **Church of the East** — Badger's *The Nestorians and their Rituals*, vol. II
  (1852), added 2026-08-30 from Wikisource. **Read the caveat before quoting
  it**: Badger was an East India Company chaplain and the volume is an
  Anglican's examination of the church's doctrine, its chapters mapped onto the
  Thirty-Nine Articles. What makes it worth having is that he builds each
  chapter out of long translated quotations from that church's own service
  books — the Khudhra, Gezza, Warda, Khâmees and Sinhadòs — and from Abdisho
  bar Berika, whose creed appears in full. A documentary anthology inside a
  frame, and the frame is recorded on the source. Wikisource's transcription is
  partial (chapters I–XXVIII, XLII, Appendix B); volume I is a travel narrative
  and was deliberately left out. **Appendix B is Abdisho's *Marganitha***, the
  church's own doctrinal manual, in Badger's translation (found 2026-12-14; it
  still needs its name, see *Found by the library research*).
- **Adventist** — **being withdrawn** (2026-12-15; see *Withdraw the Quaker
  and Adventist collections*). Ellen G. White: four of the five Conflict of the Ages volumes
  (*The Story of Prophets and Kings*, *The Desire of Ages*, *The Acts of the
  Apostles*, *The Great Controversy*) and *Steps to Christ*. 968 units, 5.0 M
  characters. Added 2026-08-30, `ingest_adventist_holiness.py`. **Patriarchs
  and Prophets**, volume one, has no CCEL page and is the one gap.
- **Holiness** — the movement's antecedents, which is all a public-domain corpus
  can hold: Wesley's *A Plain Account of Christian Perfection*, Finney's
  *Lectures on Revivals of Religion*, *Systematic Theology*, *Lectures to
  Professing Christians*, *Sermons on Gospel Themes*, *Power From On High* and
  *The Backslider in Heart*; Hannah Whitall Smith's *The Christian's Secret of a
  Happy Life*, *The God of All Comfort* and *Old Testament Types*; Upham on
  Fénelon. 1,251 units, 6.3 M characters. Added 2026-08-30. The denominational
  standards — Nazarene, Wesleyan, Free Methodist, Salvation Army — are all
  twentieth-century and in copyright, and the pack description says so.

Each of these is text, not summary, and each has `source_url`, translator and
edition on the source row.

### What was offered and refused

72 of the 261 CCEL works attempted were not ingested, and the reasons are worth
keeping because they are the reasons that will recur:

| refused | count | why |
|---|---:|---|
| ~~a modern print basis, with no rights statement~~ | ~~32~~ → 1 | Banner of Truth reprints, 1965-68. 31 of these were the whole of John Owen, **now recovered** — see below |
| too few units, or a stub | 12 | an export that is front matter or a table of contents |
| no rights statement and no author dates | 8 | nothing to reason from in either direction |
| ~~served as page scans, not text~~ | ~~7~~ → 1 | Spurgeon's *Treasury of David* — ~50 KB of "Image of page 73" per volume. **Now ingested from a transcription instead** |
| fetch failed | 6 | 404 at CCEL |
| a translation of unknown date | 5 | CCEL credits no translator and states no rights; includes Luther's *Bondage of the Will* |
| no Title in the export header | 2 | not a CCEL text export |

**Both of the big refusals have since been resolved, and neither by relaxing a
gate.** Owen's rights question was settled by evidence rather than by a date:
`ingest_owen.py` scores CCEL's transcription against archive.org's scans of
Goold's 1850-55 edition, and all 31 works matched at 87-98%, against 33% for
Calvin's *Institutes* measured the same way. The *Treasury of David* was never a
rights problem at all — only a text problem — and `ingest_treasury.py` takes it
from Ted Hildebrandt's 2007 digitisation, corroborated psalm by psalm against
the Victorian printings at a median of 97%.

What is left in the table is genuinely unresolved, and mostly small.

---

## Wanted, with no clean text anywhere — searched, not merely absent

These are not "not yet attempted". Each was looked for and the search failed, so
what follows is a record of **where it was looked** — the point is that the next
attempt should start somewhere new rather than repeat this. Every one of them is
out of copyright; the obstacle is transcription quality, not rights.

The bar they fail is the corpus's oldest one: a proofread transcription, not a
scan. `ingest_gutenberg.py` states the reason — archive.org's OCR of this
material runs about one error per hundred characters, and in an app whose whole
purpose is quoting a source accurately that is a regression, not a shortcut. It
is also the defect that got eight works deleted in *Shouldn't have* above.

| wanted | why it matters | searched | date |
|---|---|---|---|
| **Schleitheim Confession** (1527) | The founding Anabaptist confession — believers' baptism, the ban, non-resistance, the sword | Gutenberg: 0 results. Wikisource: 0, under *Schleitheim*, *Brotherly Union* and *seven articles* alike — the only hits are two chapters of a Hübmaier biography | 2026-08-30 |
| **Alexander Campbell**, *The Christian System* | The systematic statement of the Restoration Movement. Both its founding documents are now ingested; its theology is still absent | Gutenberg: 0. CCEL: 0 — `campbell` there is J. M. Campbell, the Scot. Wikisource: **there is a page titled exactly `The Christian System`, and it is an essay by Arthur Schopenhauer.** It passed every automatic gate and was caught by reading it. Re-checked 2026-08-30; this row was right the first time | 2026-08-30 |
| **Richard Hooker**, *Of the Laws of Ecclesiastical Polity* | Anglicanism's systematics. The tradition currently holds devotional and expository writing and no ecclesiology | CCEL: `/ccel/hooker/polity` 404s and there is no `hooker` author index. Wikisource: 0 — biographical entries only | 2026-08-30 |
| **Ignatius of Loyola**, *Spiritual Exercises* (Mullan, 1909) | Removed from the corpus as a précis and not replaced | Gutenberg: one hit, and it is the wrong text — a retreat adaptation "for the use of Jesuits only", not Mullan. Wikisource: 0 | 2026-08-30 |

**Three rows left this table on 2026-08-30.** English Wikisource holds
proofread transcriptions of *Menno Simons*, the *Dordrecht Confession* and the
*Book of Jubilees*; all three are recorded below under *Found by survey*.

The lesson is not "try Wikisource" — Wikisource is where the Westminster
Confession came from, and `SOURCES.md` §6 records four of its editions being
weighed against each other. It had been searched *for the works this corpus
already knew it wanted a book-length edition of*, and each of these three
searches had been run against Gutenberg and CCEL alone. Both of those are
**book** archives, and a confession is not a book: a 29,000-character document
has no Gutenberg edition because nobody publishes it by itself. Sort the search
by the shape of the document, not by the archive that worked last time.

What is left above is genuinely absent rather than unlooked-for. A scan is only
unusable *uncorrected* — `ingest_owen.py` and `ingest_treasury.py` both exist
because a text was rescued by corroborating it against a second witness, and
that move is still available for all four.

---

## Found by survey — English Wikisource and CCEL, 2026-08-30

Each was fetched and measured, not merely listed as existing. Sizes are of the
rendered English text.

| found | where | size | what it closes |
|---|---|---|---|
| ~~**Dordrecht Confession of Faith** (1632)~~ **ingested 2026-08-30** | Wikisource | 29,459 ch | The Mennonite confession. 19 units, article by article |
| ~~**Menno Simons**, 9 works~~ **ingested 2026-08-30**, 8 of the 9 | Wikisource, *The Complete Works of Menno Simons/* | 1,042,206 ch | Anabaptist systematics, which the tradition had none of. *The Education of Children* renders as twelve characters and was left out |
| **Declaration and Address of the Christian Association of Washington** (Thomas Campbell, 1809) | Wikisource | 160,942 ch | The founding document of the Restoration Movement. The tradition row now exists; the document is still not ingested — it is tagged *not backed by a scanned copy* and carries no headings at all |
| ~~**The Decrees of the Vatican Council**~~ **ingested 2026-08-30** | Wikisource | 41,000 ch | Vatican I in English. *Petri Privilegium* was **not** taken: Manning's pastorals are a book about the council, not its acts |
| **The Apocrypha and Pseudepigrapha of the Old Testament** (R. H. Charles, 1913), Vol. II | Wikisource | — | The route to the **Book of Jubilees** — Tewahedo canon, and the pairing 1 Enoch has been missing |
| **Wesley's Notes on the Whole Bible** — New Testament half **built 2026-12-17** | CCEL `wesley/notes`, `Rights: Public Domain` | 1.75 M ch (NT) | The other half of Methodism's doctrinal standard. The Methodist pack's description claimed it while the corpus did not hold it; the description was corrected 2026-08-30 and names it again now. The Old Testament notes (1765) are a different book and are not taken |
| **Schaff**, *Creeds of Christendom* I, II, III | CCEL `schaff/creeds1-3`, PD, CCEL-*Proofed* | 4.47 MB (vol. III) | Vol. III ingested in part — see below. Vols I and II unexamined; II is the Greek and Latin creeds and is the likely route to more Orthodox and Catholic confessional material |
| **Teresa of Ávila** — *Interior Castle*, *Life*, *Way of Perfection* | CCEL `teresa/castle2`, `/life`, `/way` | — | *Interior Castle* was removed as misattributed. Two of the three were not previously recorded as available at all |
| **Ellen White**, *The Great Controversy* | Gutenberg 25833, confirmed live | — | Adventist, a tradition with no row in the database |

### The tradition taxonomy — settled 2026-08-30

`traditions` was a flat list of fifteen rows grown one ingest at a time, so
"Early Church" and "Baptist" sat at the same level as though they were the same
kind of thing. It is now **branch → family**, with denominations to hang off
families later. The taxonomy lives in `tools/data/traditions.json` and is
applied by `tools/build_traditions.py` (dry run by default); the inclusion rule
and the excluded groups are recorded in the same file, next to each other.

- **Who is in:** Nicene in substance — the Trinity, the full deity and humanity
  of Christ, the incarnation, atoning death and bodily resurrection. Content,
  not creedal form, so the Brethren, Restorationists and Adventists are in.
  **Narrowed 2026-12-15:** a body must also be a church by its marks, and the
  Quakers and the Adventists are out. See *Captain's rules* in `SOURCES.md`
  and *Withdraw the Quaker and Adventist collections* below.
- **Granularity:** families, of which there are 31. Not denominations: the
  World Christian Database counts some 45,000, so that tier is a separate
  project rather than a longer list.
- **Excluded, each against a named clause:** LDS, Jehovah's Witnesses, Oneness
  Pentecostals, Christadelphians, Christian Science, Unitarian bodies.

Three things this settled that were open questions above:

1. **Congregational needs no row.** The taxonomy puts Reformed, Presbyterian
   and Congregational in one family, on the ground that the polity difference
   between them is not a confessional one — the Savoy Declaration *is* the
   Westminster Confession with Congregational revisions. The Savoy Platform
   loaded under Reformed on 2026-08-30 is therefore correctly filed, not
   filed there for want of anywhere better.
2. **Waldensian needs no row either**, for a different and less comfortable
   reason: it is grouped with Moravian and Hussite at family granularity. Two
   of those three predate the Reformation and joined it rather than issuing
   from it, so filing them under Protestant records where they ended up and not
   where they began. Worth splitting at the denomination tier.
3. **`name` is load-bearing and was not touched.** Eleven ingesters and every
   `*_units.json` address traditions by name, and the app renders that string
   on citations and shelf headings. The taxonomy's longer labels went into a
   new `full_name` column instead. `build_traditions.py` asserts both the slug
   set and the name set against the database and refuses to run if either would
   lose a row, because a source pointing at a tradition the app cannot name
   does not raise anywhere — the citation just renders blank.

`branches` was added to `REFERENCE_TABLES` in `build_packs.py`. Reference
tables are copied whole into every fragment, and a pack carrying families
without the branches they name would install a shelf that cannot group what it
just downloaded.

**The Read shelf now groups branch → tradition**, ordered by the taxonomy
rather than the alphabet — sorting by name put Adventist above Anglican and the
Reformation above Chalcedon. Branches are labels rather than disclosures: the
collapsed set is persisted as a list of *names*, and a branch can share its
name with the only family inside it, so making branches collapsible would mean
collapsing "Eastern Orthodox" silently acted on both. Families stay the unit
that opens and closes, so no stored arrangement needed migrating, and a branch
heading is suppressed where it would only repeat the family below it.
`test/read_shelf_branches_test.dart` pins the ordering with a fixture whose
taxonomy order and alphabetical order deliberately disagree — a fixture where
they agree cannot tell a correct implementation from a sorted-by-name one.

### What Schaff's volume III turned out to be

`ingest_ccel.py` refuses Schaff, and the reason it gives — that CCEL's export
linearizes parallel Latin/English columns into unreadable prose — is correct.
It is also **not true of the whole volume**, which is what the refusal assumed.
`ingest_schaff.py` answers it with a measurement rather than by relaxing it: a
foreign-function-word gate that scores every candidate document and refuses
anything above 0.02. Clean English scores exactly 0.000; the nearest refusal
sits at 0.021 and the parallel-column documents run to 8.6. The populations do
not overlap, and `ingest_schaff.py survey` shows the gate rejecting the four
documents the original refusal was written about.

Taken: the **Second Helvetic Confession** (30 chapters, 185 K characters — an
English version Schaff added in his third edition, and the answer to a row that
sat under *Don't have* as copyright-blocked in every English edition found), the
**Savoy Declaration's Platform of Discipline** (Congregationalism's
constitutional document, previously absent), and the **Articles of Religion of
the Reformed Episcopal Church**.

Refused, and worth a second pass with a column-aware extractor rather than a
whole-document gate: the **Piedmont (Waldensian) confession** and the
**Moravian Easter Litany**. Both have a genuine English column; the export
interleaves it with the French and German. Recovering the English half is a
different tool, not a lower standard.

---

## Don't have — named gaps with a known route in

Ordered by how badly the absence distorts an answer.

- [ ] **A Philokalia, at all.** Closing the Eastern Orthodox zero did not
      close this one, and the entry that used to stand here was wrong about
      why. It named "Kadloubovsky's extracts" as the public-domain route:
      Kadloubovsky and Palmer's *Writings from the Philokalia on Prayer of the
      Heart* is Faber, **1951**, and in copyright, exactly like the complete
      Palmer/Sherrard/Ware translation it was offered as an alternative to.
      **There is no public-domain English Philokalia.** The nearest available
      substitutes are its constituent authors where they predate the
      collection — Maximus the Confessor and Diadochus are reachable through
      the patristic corpus already here.
- [x] **John Owen, all 31 works** — done. `tools/ingest_owen.py`.
- [x] **Book of Common Prayer (1662)** — and this entry has been wrong twice.
      It first claimed the book was ingested when the database had no such
      source. It then named **Gutenberg 29622** as the route in, and 29622 is
      not the 1662 English Prayer Book at all: its author is the *Episcopal
      Church in Scotland*, its full Gutenberg title is "The Book of Common
      Prayer: and The Scottish Liturgy", the only date in it is **1912**, and
      the string "1662" does not appear anywhere in the file. Checked
      2026-07-27.

      **Gutenberg does not have the 1662 book** — searching its catalogue for
      "book of common prayer" returns three results and none is the English
      text. So this is research rather than an afternoon's ingest:

      - `justus.anglican.org`, the usual free HTML source, could not be
        reached — it negotiates a TLS version this toolchain refuses
        (`UNSUPPORTED_PROTOCOL`), from both `curl` and the fetch tool.
      - archive.org has the 1662 lineage in quantity, but as scans of
        early-modern printings — long-s, black letter, and OCR to match. A
        scan is a fine *witness* and a poor *source*, which is the standing
        rule here.

      Before this build, Anglican held Ryle, Law, Newton and Lightfoot, and
      still no liturgy.

      **Route found, 2026-12-18:** EEBO-TCP A28758, a hand-keyed 1693
      printing of the 1662 book, CC0. `tools/ingest_eebo.py` takes it with
      the tables of lessons, calendar and feasts left out, and the Psalter
      cut by its days. **Merged 2026-12-19 (PR #187)** with eight other
      formularies, after spelling-search PR #189 merged. The full pipeline on
      a preserved production copy appends 759 units at **188464–189222**,
      keeping every existing source, unit and chunk row unchanged and
      retaining ID space 4. Both apps pass real-fragment fresh installs and
      upgrades and retain all paragraph and gap marks in reader segmentation.
      **Shipped 2026-12-21** in `corpus-v20`, with app 2026.12.21 (15), all
      nine works. See `docs/handoff-2026-12-18-eebo.md`.
- [ ] **Scottish Book of Common Prayer (1912)** — the thing Gutenberg 29622
      actually is, already cached at `.cache/gutenberg/bcp29622.txt`. Public
      domain on date (1912, well before the 1929 cutoff) and a genuine Anglican
      liturgical text, so it is worth having on its own terms — labelled as the
      Scottish book, never as the 1662. Not a substitute for the entry above.

      The work is in the gates, not the fetch: a prayer book is mostly
      lectionary and psalter tables — "PROPER LESSONS", `|MATTINS |EVENSONG` —
      which are exactly the apparatus-that-reads-as-text problem that cost this
      corpus 30 M characters in Phase 35. The liturgy has to be separated from
      the timetable before any of it ships.
- [ ] **Luther's *Bondage of the Will*** — refused: CCEL credits no translator
      and states no rights, and a translation of unknown date cannot be
      assumed public domain. Henry Cole's 1823 translation is public domain;
      the route in is an edition that says so.
- [x] ~~A local model for 32-bit Android~~ — **declined, 2026-08-11.** A path
      exists: MediaPipe's `tasks-genai` ships a real 18.3 MB `armeabi-v7a`
      engine and `flutter_gemma_mediapipe` reaches it. It would cost a second
      engine, a second model format and a second catalogue, permanently, for a
      shrinking device class, to deliver generation nobody expects to be usable
      at that speed. PLAN.md holds the reasoning. A device that cannot run one
      does not get one; the app now says so before the download rather than
      after it.

- [ ] **Pentecostal** — a tradition with a row in the database and nothing in
      it. Its defining documents are 20th-century and in copyright; the honest
      route is the pre-1929 antecedents (the *Apostolic Faith* periodicals,
      Azusa Street — searched on Wikisource 2026-08-30, 0 results) or saying
      plainly that the tradition is not covered. **Oriental Orthodox** is no
      longer one of these — 1 Enoch landed in v16 — but one work is a presence,
      not coverage.

      **Assyrian was listed here as having a row and did not have one.**
      Checked against `traditions` 2026-08-30: the table held fifteen rows and
      `assyrian` was not among them — nor were `restorationist`, `adventist`,
      `holiness`, `moravian` or `brethren`. Resolved the same day by
      `tools/build_traditions.py`; see *The tradition taxonomy* below.

- [ ] **`universal` is an empty tradition row** with no source in it and no
      ingester targeting it. It now sits in the *shared* branch alongside
      `ecumenical`, whose description it overlaps almost exactly. Either it
      means something `ecumenical` does not and should be documented, or it is
      left over from the generated corpus and should be merged into it.

      **A use for it, proposed 2026-12-14** by the library research (see
      `SOURCES.md`, *Library research*): the creeds every included tradition
      holds in common, as texts of their own rather than buried in council
      acts. The Apostles', Nicene and Athanasian creeds and the Definition of
      Chalcedon, all in Schaff's *Creeds of Christendom* vol. II. Still to
      decide: whether that is different enough from `ecumenical` to keep both.
- [x] **Anabaptist, Mennonite, Quaker** — done for two of the three, 2026-08-02,
      corpus v17. Quaker is now Barclay's *Apology*, both volumes of Fox's
      *Journal*, Penn's *No Cross, No Crown*, Woolman's *Journal* and Sewel's
      *History*; Anabaptist was van Braght's *Martyrs Mirror* and only that.
      **That last clause stopped being true on 2026-08-30**: the Dordrecht
      Confession and the complete works of Menno Simons were found on
      Wikisource and ingested, and only Schleitheim is still without a
      proofread transcription anywhere. The claim that none of the three could
      be found had been made after searching Gutenberg and CCEL alone.
- [x] **Adventist** — done 2026-08-30, and from CCEL rather than the Gutenberg
      route recorded here: CCEL carries five Ellen G. White works where
      Gutenberg has two. See *Have*.
- [x] **Restorationist** — opened 2026-08-30 with both founding documents:
      Thomas Campbell's *Declaration and Address* (1809) and the *Last Will and
      Testament of the Springfield Presbytery* (1804), from Wikisource. The
      systematic statement, *The Christian System*, is still missing — see the
      table above for the Schopenhauer page that nearly went in as it.

      The original survey note, kept because its conclusion held up:
      **CCEL has no Alexander or Thomas Campbell at all** — its `campbell`
      author page is J. M. Campbell, the Scot who wrote *The Nature of the
      Atonement*, and `acampbell` and `stone` have no author page. Wikisource
      has the *Declaration and Address of the Christian Association of
      Washington* at 160,942 characters, and it is a clean transcription, but
      two things about it need deciding before an ingest rather than after:
      it is tagged **not backed by a scanned copy**, so nobody has proofread it
      against a page image, and it carries **no headings at all** — one
      undivided blob where the Declaration, the Address, the thirteen
      Propositions and the Appendix all run together. Segmenting it is a design
      problem, not a fetch. The *Last Will and Testament of the Springfield
      Presbytery* is not on Wikisource under either of its names.
- [x] **Second Helvetic Confession** — done 2026-08-30, `ingest_schaff.py`.
      Removed as a précis in an earlier pass and recorded here and in
      `SOURCES.md` as copyright-blocked in every English edition found. That
      was wrong about one edition: Schaff added an English version as an
      appendix to the third edition of vol. III, and it is public domain. 30
      chapters, 185 K characters.
- [ ] **Teresa of Ávila, *Interior Castle*** — removed as misattributed. The
      Benedictines of Stanbrook / Zimmerman translation (1921) is public
      domain and on CCEL.
- [ ] **Ignatius of Loyola, *Spiritual Exercises*** — removed as précis.
      Elder Mullan's 1909 translation is public domain.
- [ ] **Gregory of Nyssa, *Life of Moses*** — removed as misattributed, and
      **blocked**: the Ferguson–Malherbe translation is 1978 and there is no
      public-domain English edition.
- [ ] **More Bible versions** — YLT, Darby, Webster, Geneva (1560), Vulgate.
      One ebible.org USFM importer already exists and serves all of them.

Fuller acquisition notes, per archive and per document, are in `SOURCES.md`
and in `~/Documents/council research/research/acquisition-roadmap.md`.

---

## Should have — next, in order

1. [ ] **Re-verify after every ingest.** Run the three audits above; move rows
       out of *Don't have* only when the tool agrees.
2. [x] **John Owen from the Goold edition** — done, and the *Treasury of David*
       with it. Both were rights-or-text refusals with a route in, and the route
       worked. `ingest_owen.py`, `ingest_treasury.py`.
3. [x] Anabaptist and Quaker — done 2026-08-02, corpus v17, and finished on
       2026-08-30. Barclay, Fox, Penn, Woolman and Sewel are in with the
       *Martyrs Mirror*, and the Dordrecht Confession and complete Menno Simons
       joined them from Wikisource. "As far as it can be" was written when
       Gutenberg and CCEL were the only archives searched; Schleitheim alone
       remains unfound.
4. [ ] The Scottish Prayer Book (1912) — cached, public domain, and the nearest
       thing to a liturgy found in that earlier search. The 1662 English book
       is now merged (PR #187, 2026-12-19). The Scottish book still needs gates that
       separate the services from the lectionary tables.
5. [ ] More Eastern Orthodox. Three sources is a tradition that exists, not one
       that is covered.
6. [ ] The remaining public-domain Bible versions.
6a. [x] **Wesley's Notes on the New Testament** — CCEL, public domain, and the
       cheapest correction available: it is the only item on this list that a
       shipped pack description had already promised. **Built 2026-12-17**
       (`ingest_wesley_notes.py`, 349 units, corroborated against three
       printings; see `SOURCES.md`). **Full corpus and pack build verified
       2026-12-18:** 349 new units and 1,650 new vectors, existing rows
       unchanged, id space 4 unchanged. The release candidate is
       `wesley-notes/dist/corpus-v20` (one updated Methodist fragment and the
       other 51 from the prepared v20). **Shipped 2026-12-21** in
       `corpus-v20`, with app 2026.12.21 (15). See
       `docs/handoff-2026-12-17-wesley-notes.md` for checks and release steps.
6b. [x] **A Wikisource ingester** — done 2026-08-30, `ingest_wikisource.py`,
       and it brought Vatican I, thirty Leonine encyclicals, the Dordrecht
       Confession and the complete Menno Simons with it. Two things it learned
       that the next archive tool should not have to relearn: a multi-page work
       states its licence **once, on the root page**, so asking the chapter
       returns "no licence" for 44 pages in 46; and a size floor meant to catch
       throttled responses will refuse short real documents — it threw out six
       of the Vatican decrees' fourteen chapters before it was lowered.
       Throttling is caught precisely by `json.loads` failing on an HTML body.
6c. [x] **Decide the missing tradition rows** — done 2026-08-30 with the
       taxonomy, and spent the same day: Adventist and Holiness are ingested.
6d. [ ] **Brethren, Moravian and Hussite — surveyed, and thin.** CCEL author
       pages were probed one by one on 2026-08-30 rather than guessed at.
       `darby` exists with exactly one work, the *Synopsis of the Books of the
       Bible*, which is a whole family on one commentary; `mackintosh` and
       `kelly` resolve to different people entirely (Hugh Mackintosh; Paul
       Gerhardt); `mueller`, `muller`, `groves` and `chapman` have no author
       page. `huss` and `comenius` have author pages with **no works on them**,
       and `hus` and `zinzendorf` have none — so CCEL is not the route to
       anything Moravian or Hussite, and the Easter Litany already refused by
       `ingest_schaff.py` for being German stands as the only thing tried.
       These two need a different archive, not another CCEL pass.
7. [ ] The 1662 Prayer Book, Interior Castle, Spiritual Exercises — **not**
       "already identified" as this list used to claim. The Prayer Book entry
       was wrong about its own source (see *Don't have*); Second Helvetic is
       recorded in `SOURCES.md` as copyright-blocked in every English edition
       found. That was the earlier research status. **Update 2026-12-18:**
       the 1662 book is merged (PR #187, 2026-12-19); Interior Castle
       and Spiritual Exercises remain research, not queued ingests.

**None of items 3-7 needs an app release.** `build_packs.py` copies the
reference tables — traditions included — into every fragment with `OR IGNORE`,
so even a new tradition reaches readers as a pack. Only a change to the
*bundled* database, which is the King James Version and nothing else, requires
a build. That is what Phase 33 bought and it is worth spending.

---

## Run `tag_units.py` after every ingest — it was skipped twice

Found 2026-08-30, fixed the same day. Running it after the Adventist and
Holiness ingest tagged **57,578 units that had nothing to do with that ingest**:
the Reformation and Baptist expansions went in untagged, so Calvin, Owen,
Spurgeon, Matthew Henry, Edwards and Gill were invisible to tag search — one of
the three engines fused in `searchForRAG`. 88,831 of 106,312 units now carry a
tag; the remaining 17,481 match no keyword, which is an outcome rather than an
omission. (The counts moved twice more the same day, with the Wikisource
ingests; the ratio did not.)

It also falsified the pack coverage notice, which measures what a reader holds
against what exists: "what exists" was being counted over the patristic corpus
alone. The library claimed 5,042 units on grace against a real 28,505.
`_missingShare` moved 0.5 → 0.8 as a result; see `pack_catalogue.dart`, where
the reasoning is recorded next to the constant.

**The step is still separate and can still be skipped.** The publishing
checklist below lists it, and that is the only thing standing between here and a
third occurrence.

## Queued by the copyright audit — 2026-08-30

Fourteen works whose rights are settled and whose identifiers are recorded, in
`SOURCES.md` under *The copyright audit*. They are queued rather than available:
archive.org holds scans and raw OCR, and this corpus refuses uncorrected OCR, so
each needs either a proofread transcription or the two-witness route
`ingest_owen.py` uses. Ordered by how much of a hole each fills.

- [x] **Church of the East** — opened 2026-08-30, and not from the scans this
      entry named. English Wikisource has **Badger's *The Nestorians and their
      Rituals*, volume II** fully transcribed, so it went in as proofread text
      rather than through the two-witness route. 110 units, 400.9 K characters.
      See *Have* for what it is and is not.

      Still wanted for this branch, and both genuinely blocked on text rather
      than rights:
      - ~~**Abdisho bar Berika, *The Marganitha* (Book of the Pearl)**~~ —
        **already in, untitled** (found 2026-12-14). Badger's Appendix B,
        ingested with the volume as "Appendix B — Part 1" to "Part 5", is
        his translation of it: its five parts are the Marganitha's five
        (Of God, Creation, the Christian Dispensation, the Sacraments, the
        World to Come). Wikisource's `Marganitha` page is a stub, which is
        why nobody looked inside Badger. See *Found by the library research*
        below for giving it its name.
      - **Nestorius, *The Bazaar of Heracleides*** (Driver & Hodgson, 1925,
        `nestoriusbazaaro0000nest`) — scans and raw OCR only. This one needs
        the two-witness route, and there is no clean transcription to
        corroborate against, so it would be OCR checked only by other OCR.
- [x] **Pentecostal — opened 2026-08-30**, and the audit's premise held while
      its targets did not. `tools/ingest_archive.py`. Two documents went in:
      the **Discipline of the Pentecostal Holiness Church (1917)**, whose
      Section I is the Basis of Union, and the **Church of God's Book of
      Doctrines (1922)**. Both from Duke's *Religion in North Carolina*
      digitisation, which holds 33 pre-1931 items from Pentecostal bodies.

      **What is still missing, and why it is not a rights problem.** The
      Assemblies of God *Statement of Fundamental Truths* (1916), the Foursquare
      *Declaration of Faith* (1923), the Azusa Street *Apostolic Faith*
      periodical, Parham and Seymour are **absent from archive.org entirely** —
      searching for the AG Statement returns only lending-only commentaries on
      it from 1948 and 1971. They are public domain and nobody has digitised
      them. The two largest Pentecostal bodies remain unrepresented for that
      reason and no other.

      **McPherson is refused on a measurement, not a hunch.** Three independent
      scans of *This Is That* (1923) are open, so two were aligned word by word:
      **373 disagreements per 10,000 words of body prose** ("soul" as "seul",
      "she" as "sihe", "was" as "wa"), and 326 for her *Divine Healing Sermons*.
      That is the order of the raw OCR this project already refuses and eighty
      times worse than the Wikisource material. An 840-page book scans badly;
      a 38-page pamphlet does not. Do not re-open this on the grounds that the
      book is public domain and available — both are true, and neither is the
      objection.
- [ ] **Restorationist.** Alexander Campbell, *The Christian System* (1839,
      `christiansystem010camp`) — recorded above as "not found" after Gutenberg
      and Wikisource; it is on archive.org. *The Christian Baptist* 1823–30
      (`the-christian-baptist-1823-1830`) with it.
**Three of these landed the same day.** Vatican I, the Dordrecht Confession and
the complete works of Menno Simons were all reachable through Wikisource rather
than through a scan, so they went in as text rather than waiting for the
two-witness route — see *Have*. What remains below is the archive.org material,
which still needs a proofread transcription or corroboration against a printing.

- [ ] **Moravian / Waldensian / Hussite.** Hus, *De Ecclesia* (D. S. Schaff,
      1915, `deecclesiachurch00husj`), and Morland's *History of the Evangelical
      Churches of the Valleys of Piemont* (1658, `historyofevangel00morl`),
      which carries the Waldensian confession **in English** — `ingest_schaff.py`
      refused the Piedmont confession for being French.
- [ ] **Eastern Orthodox, which is three documents and no liturgy.** Brightman,
      *Liturgies Eastern and Western* (1896, `liturgieseastern0001febr_p2z8`),
      and Mogila's *Orthodox Confession* (Shann, 1898,
      `the-orthodox-confession-of-the-catholic-and-apostolic-eastern-church`) —
      which would properly restore a source this corpus **deleted** as
      unprovenanced paraphrase.
- [ ] **Holiness, by its own standards rather than its antecedents.** Free
      Methodist *Doctrines and Discipline* (1915 `doctrinesanddisc00unknuoft`,
      1923 `doctrinesdiscipl00free`); the Nazarene *Manual* (1908) still to
      locate. ~~Booth, *In Darkest England*~~: the Salvation Army is out of
      scope since 2026-12-15 (*Captain's rules* in `SOURCES.md`).
- [x] ~~**Adventist.**~~ **Not wanted since 2026-12-15**: the Adventists are
      out of scope. Ellen White, *Patriarchs and Prophets* (1890,
      `patriarchsprophe0000mrse`) — the one Conflict of the Ages volume CCEL
      lacks.
- [ ] **Oriental Orthodox, which is one work.** *Kebra Nagast* (Budge, 1922,
      `kebranagast`).
- [ ] **Catholic before 1931.** The encyclicals through *Casti Connubii*
      (1930) are still absent. The Baltimore Catechism (1885), Nos. 1, 2 and
      3 (Kinkead), was ingested 2026-12-14 (`tools/ingest_catechisms.py`) and
      loaded 2026-12-15.
- [x] **Brethren — opened 2026-08-30**, `tools/ingest_brethren.py`, and it was
      a search problem rather than a rights or transcription one. **Project
      Gutenberg has seventeen Brethren works as proofread transcriptions** and
      three earlier surveys missed them: they asked CCEL and archive.org, and
      when they asked Gutenberg they asked for *Darby* — the one Brethren
      author Gutenberg does not have. Searching for the most important name in
      a movement is a reasonable first move and a bad only move.

      In: Mackintosh's complete *Notes on the Pentateuch* (6 vols) and six
      volumes of his *Miscellaneous Writings*, Müller's *Narrative* in all four
      parts, Groves's *Christian Devotedness* (1825). 2,059 units, 8.95 M
      characters.

      Two absences remain, and they are different in kind:
      - **J. N. Darby**, the movement's central figure — Gutenberg has none of
        him and archive.org's *Collected Writings* are **lending-only**. A
        digitisation gap, not a rights one.
      - **The Church of the Brethren** (the Dunkers) — a wholly separate
        Anabaptist-Pietist body that shares the name and is filed in the same
        family by the taxonomy. Alexander Mack's *Rights and Ordinances* is not
        digitised anywhere found. The pack description says which of the two
        bodies it holds.

**The 1662 Prayer Book now has a clean transcription** in the
EEBO-TCP build merged in PR #187 (2026-12-19); publication and Captain's
Flutter read remain. The earlier research recorded it as lacking a public-domain
transcription. Its rights were
clear — the UK's perpetual Crown copyright is a UK restriction on a text printed
in 1662 and does not reach a corpus published in the US — so it was
transcription-blocked, not rights-blocked. `justus.anglican.org` hosts a
complete transcription and could not be fetched during the audit; the host
presented a certificate this environment would not verify.

**Two turn on a renewal check nobody has run.** US works published 1929–1963
lost copyright unless renewed and most were not: the English *Rudder / Pedalion*
(Cummings, 1957) and Wenger's Schleitheim translation (*Mennonite Quarterly
Review*, 1945), which would close the Anabaptist gap recorded above as having no
clean text anywhere. The Stanford Copyright Renewal Database answers both and is
behind a bot challenge, so this is a manual lookup. **Claim neither until it is
done.**

## Found by the library research — 2026-12-14

An outside research pass went through every tradition for official teaching
and pivotal figures with public-domain English. The candidate works are in
`SOURCES.md` under *Library research — 2026-12-14*; nothing was ingested.
These are the things it found wrong or missing in the app as it stands.

- [x] **Withdraw the Quaker and Adventist collections.** Done 2026-12-21:
      `corpus-v20` became the latest release together with app 2026.12.21
      (15), which removes both collections from devices. Decided by Captain
      on 2026-12-15 (*Captain's rules*, rule 1, in `SOURCES.md`): the Quakers
      reject baptism, the Lord's Supper and pastoral authority, and the
      Adventists rest on Ellen G. White as a prophet. Eleven works: Barclay's
      *Apology*, Fox's *Journal* (two volumes), Penn's *No Cross, No Crown*,
      Woolman's *Journal* and Sewel's *History*; and White's *The Desire of
      Ages*, *The Great Controversy*, *The Acts of the Apostles*, *The Story
      of Prophets and Kings* and *Steps to Christ*. Captain chose to take
      them off readers' devices too.

      In the repository: `packs.json` lists `f-quaker` and `f-adventist`
      under `withdrawn` and offers neither collection; `build_packs.py`
      refuses to build while the corpus holds either tradition and writes
      the list into the manifest; both apps remove a withdrawn fragment, and
      any collection left empty, whenever they fetch the catalogue, which is
      at every launch (`PackService.removeWithdrawn`); `traditions.json`
      moves both families to `excluded`; the bundled `pack_catalogue.json`
      no longer suggests them. Left, on the Mac, where the corpus lives:

      ```bash
      python3 tools/withdraw_sources.py --write     # backs up, then deletes
      python3 tools/build_traditions.py --write
      python3 tools/build_packs.py --write          # expect id space unchanged
      python3 tools/export_catalogue.py --out <site>/public/council/assets/data/sources.json
      ```

      **Done on the Mac 2026-12-15** (11 sources, 1,114 units; 723 works,
      29 traditions; 52 fragments in 41 collections; id space unchanged at
      3; README counts and the ledger updated; site source list in
      spencersmith.site PR 68). Built from a copy without the unpublished
      catechism fixes of PR 179, which would have bumped the id space.

      **Publishing, still to do, with the next app release.** The corpus was
      rebuilt later the same day with PR 179's catechism corrections and PR
      180's nine works (732 works, 109,755 units, 482.7 M characters; 52
      fragments in 41 collections, 301.5 MB), which raises the id space to 4.
      So the packs go out *with* the app release that raises `idSpace` and
      carries `removeWithdrawn`, not before it and not as a manifest alone.

      **Mind what readers are asked to download again.** Every rebuilt
      fragment has a new checksum, because each carries a copy of the
      `traditions` table and the compressed bytes did not reproduce on this
      Mac even for unchanged text. But text changed in only eight:
      `f-lutheran`, `f-reformed`, `f-orthodox`, `f-spurgeon` (corrections) and
      `f-catholic`, `f-anglican`, `f-baptist`, `f-methodist` (new works),
      101 MB, 93 of it Spurgeon. **Captain's decision, 2026-12-15:** publish
      those eight and reuse the other 44 exactly as `corpus-v19` has them.

      **Prepared on the Mac, unpublished:** `dist/corpus-v20` in the
      `withdraw` worktree holds all 52 files and the manifest (id space 4,
      `withdrawn` set, 301.5 MB). Upload the whole folder, since the apps
      look for every file beside the manifest. All 44 match the corpus row
      for row, and a rehearsal through both apps' `PackService` had a reader holding
      everything from v19 download the eight files only, lose the two
      withdrawn collections and end with exactly the corpus's text, tags and
      vectors; a new reader ends the same way. Don't upload `dist/packs`,
      which has the 52 rebuilt files.

      The 44 reused files still list Quaker and Adventist among their
      traditions, with no works. The manifest's `withdrawnTraditions` has the
      apps delete both names.

      **Updated 2026-12-18:** the candidate incorporating Wesley's New
      Testament Notes is now `wesley-notes/dist/corpus-v20`: 733 works,
      110,104 units, 484.5 M characters, 302.7 MB. It replaces only the
      Methodist file from the prepared folder above and reuses the other 51;
      the eight changed fragments and 44 reused from v19 remain the same.
      Both apps' pack installers passed fresh-install and upgrade checks.
      Still unpublished; use this candidate for the pending space-4 app
      release. See `docs/handoff-2026-12-17-wesley-notes.md`.
      **EEBO candidate prepared 2026-12-18 (PR #187, merged 2026-12-19):**
      `wesley-notes/dist/eebo-v3/stage/dist/packs/` now holds the 742-work
      candidate: 52 freshly built files, 304.5 MB, ID space 4 unchanged.
      Version-3 vector refreshes and the new Church Order reference row mean
      the older eight-new/44-reused plan does not describe these files.
      Text, vectors, tags and reference tables were compared against the
      preceding candidate; no archive is reused here. Both apps pass fresh
      installation and upgrade of every fragment. This supersedes the
      earlier candidate for review, not Captain's authority to publish;
      nothing has been uploaded. See `docs/handoff-2026-12-18-eebo.md`.
      **Updated 2026-12-19 (PR #187, merged that day):** the version-4
      build is staged at `wesley-notes/dist/eebo-v4/candidate/dist/packs/`.
      It includes Captain's gap markers and all nine works under the same
      unit ids, and it supersedes the v3 candidate above. This is the
      candidate for the next release; don't import the nine works again,
      since the ledger already holds their ids. Use the December 19 handoff
      section for this candidate.

      **Published 2026-12-21** as `corpus-v20` (742 works, 52 files, id
      space 4, manifest SHA-256 `7a6fa11b…`), with 30 new files and 22 reused
      from `corpus-v19`. Updating from 2026.12.13 was tested on an Android
      emulator and on iPhone and iPad simulators: both collections go, and
      notes written in them are kept. The website's source list was
      regenerated from the same library (spencersmith.site PR 71). The
      candidates described above are history.
- [ ] **Give the Marganitha its name.** Abdisho's *Marganitha*, the Church
      of the East's own doctrinal manual, is in the library as Appendix B of
      Badger's vol. II, and nothing on the shelf, in Search or in a citation
      says so. Retitle its units (Part 1 to 5 as *The Marganitha*, Part I
      *Of God* and so on), or split it into a source of its own credited to
      Abdisho, translated by Badger. Retitling keeps readers' highlights and
      notes where they are; a new source moves ids, so see *Id space 2* above
      before choosing that.
- [ ] **Badger's chapters XXIX–XLI are not in.** The ingest of 2026-08-30
      took chapters I–XXVIII, XLII and Appendix B because those were all
      English Wikisource had transcribed (`badger-2` in
      `ingest_wikisource.py`). Check whether the missing chapters have been
      transcribed since, and add them if they have.
- [ ] **Darby may not be untranscribed after all.** This file, `SOURCES.md`
      and the Brethren pack's description say none of his work is
      transcribed and the scans are lending-only. Bible Truth Publishers and
      STEM Publishing both host his *Collected Writings* as text. Check
      their terms of use before treating either as a source; until then the
      Brethren description should say he isn't in the library rather than
      that nothing of his is transcribed.
- [ ] **Two explanations of Luther's Small Catechism.** Joseph Stump's
      and Sverdrup's (Project Gutenberg 9912 and 36081), left out on
      2026-12-14 as textbooks by figures not pivotal to Lutheranism.
      Wanted since 2026-12-20, when Captain made study aids part of the
      scope rule ("Study aids most definitely belong in council as a
      rule!", then "Let's add them back"). Lutheran tradition, kind
      Catechism. **Ingested 2026-12-20 (PR 196), not loaded:**
      `tools/ingest_catechism_explanations.py` writes 78 units for Stump
      (1910, written in English) and 432 for Sverdrup (Norwegian 1897, H. A.
      Urseth's translation 1900), all clear of rule 4; the reasoning is in
      `SOURCES.md`. Left to do, after the 2026.12.20 release: load
      `tools/data/catechism_explanations_units.json` in the next corpus
      build, following *Publishing a corpus change*, and check Stump's few
      transcription slips against a scan.
- [ ] **Give `universal` its creeds**, as proposed under *Don't have* above.
- [ ] **Two traditions are not in the taxonomy at all.** The **Catholic
      Apostolic Church** (its 1847 *Liturgy* is public domain) and the
      **Mar Thoma Syrian Church** (no public-domain English found). Decide
      whether each gets a family row in `tools/data/traditions.json`, and
      under which branch.
- [ ] **Nine of the 31 families hold nothing**: Messianic Jewish,
      Evangelical, Nondenominational, Continuing Anglican, Eastern Catholic,
      Ancient Church of the East, Polish National Catholic, Independent
      Catholic and Charismatic. The research found public-domain candidates
      for Messianic Jewish, Evangelical and Eastern Catholic (see
      `SOURCES.md`). Polish National Catholic and Independent Catholic have no
      public-domain sources at all, so they stay empty and the shelf keeps
      hiding them.

## Known, small, deliberately not fixed yet

- ~~**Seven author names carried CCEL's bookkeeping.**~~ Found and fixed
  2026-09-27. `read_creators` built an author out of CCEL's `Creator(s)` field
  and three faults in it stored names that are not anyone's: *Table Talk* by
  "Martin WILLIAM HAZLITT, Esq. Luther", *A Body of Divinity* by "Thomas d. 1686
  Watson", *The Imitation of Christ* by "à Kempis, 1380-1471 Thomas", Calvin on
  prayer by "John Henry Beveridge Calvin", *God's Way of Peace* by "Horatius,
  D.D. Bonar".

  Worth remembering for where it landed rather than for the parsing. An author
  is not display metadata here: `sources.author` goes into the citation tile
  under every answer *and* into `Citation.promptLabel`, so the model was told in
  its own prompt that Table Talk is by a man who does not exist, and could
  repeat it in an answer. A corpus whose claim is that you can check it against
  a named source has to get the name right.

  Three faults, each with a test in `test_ingesters.py`: bare life dates were
  not stripped, because only bracketed ones were; the surname-first swap kept
  everything after the *first* comma as the forename; and the person-splitter
  only starts a new person at "Surname,", so a translator written forename-first
  was absorbed into the author. A name now ends at CCEL's first bookkeeping
  bracket — not at the first `(`, because "Philaret (Drozdov) of Moscow" has one
  of its own.

  `tools/fix_author_names.py` repairs rows already written, and guesses nothing.
  It works from evidence already in the database: CCEL work URLs carry an author
  slug, so every source by one author is grouped, and five slugs held more than
  one spelling with the odd one out beaten 3-to-1 or worse. That pass also
  caught a typo no pattern would have — 67 sources say "Charles Haddon Spurgeon"
  and one said "Hadden". For a lone source with no sibling to compare against,
  the surname is taken from the slug and the rest is the forename; that is what
  places Thomas à Kempis, whom CCEL writes forename-first.

  Two things the dry run earned. `"G.".isupper()` is true, so an early draft
  read a middle initial as a shouted translator credit and offered to rewrite
  "Ellen G. White" and "Charles G. Finney" across fourteen sources; a shouted
  run now needs two letters and no period. And `build_packs.py` rebuilt
  `assets/theology.db.gz` byte-differently with identical logical content, which
  would have forced a `corpusVersion` bump and a re-copy of the bundled database
  for every reader, for nothing — reverted after diffing the dumps.

  **Republished with 2026.10.29+8** as release `corpus-v18`, on id space 2 —
  see *Id space 2* above for why that release needed the app to go out first.


- ~~**The id ledger silently drops sources that share a `source_url`.**~~
  Found and fixed 2026-08-30. Kept here because the shape of the bug is worth
  remembering: `current_ledger` grouped correctly — `GROUP BY s.id`, one row per
  source — and then wrote each row into `sources[url]`. Where several sources
  came from one document the last row overwrote the rest, so 653 sources went in
  and 645 came out, and 8 sat outside the check that guards against id
  reassignment: four parts of the Summa, two of Brannan's *Historic Creeds and
  Confessions*, two of Schaff's *Creeds of Christendom* vol. III. Nothing raised,
  because a dict that collapses keys does not raise.

  The repair was four parts, and only the first is the bug:

  1. Key by `sources.id`. It is the identity the packs and the reader's
     bookmarks already carry, so a *source* id being reused is now a fault the
     check can see, and a source no longer needs a url to be watched at all.
  2. `LEDGER_FORMAT = 2`, and `read_ledger` exits on anything else. This is the
     part that made the fix landable: a baseline the code cannot read makes every
     key look new, every settled source read as `occupied`, and the id space bump
     — telling every reader to update the app for a build that changed nothing.
     The right answer to "I do not recognise this" is to stop, never to cry wolf.
  3. `tools/migrate_id_ledger.py`, which rekeys once and refuses unless the new
     ledger reproduces the old one exactly. It did: 645/645, every range, count
     and hash, plus the 8 the url key could not hold.
  4. A conservation check in `current_ledger` — entries out must equal sources
     with units in. One line, and it would have caught this the day it appeared.
     Nothing had ever compared those two numbers, which is why it survived months.

  The six unmonitored sources on settled ids were verified directly against what
  readers actually hold — `f-aquinas.db.gz` and `f-reformed.db.gz` from release
  `corpus-v17` — and all six matched the live corpus range for range and hash for
  hash. The blindness never cost anything; it was only ever a loaded gun.

- **Duplicate unit titles inside a few multi-part works.** For a page with no
  section headings the ingester falls back to grouping paragraphs and takes the
  unit number from the first paragraph's own leading digit, so a part with two
  paragraphs starting "9." yields two units titled "Book I — 9". Ambrose's
  *De fide* has five such pairs. Cosmetic, and the fix would renumber titles
  across many works — which means replacing their units, which means detaching
  every highlight and note anchored to them. Not worth it until the
  re-anchoring below exists.
- **Three sources still flagged by `audit_corpus.py`** with no confidently-primary
  unit: Gregory of Nyssa's *On the Soul and the Resurrection* (a dialogue, so
  heavy anaphora), *Apostolic Constitutions* VIII.47 (a numbered list of
  canons), and Owen's *Eshcol* (a book of numbered rules — every unit opens
  "Rule iv.", which reads as templated). All three are genuine text; they are
  left flagged rather than tuned away, because loosening the signal to clear
  them is how the tool went blind before.

## Publishing a corpus change

**The whole sequence, in order.** It is written out because the steps are
separate tools and a separate step gets skipped: `tag_units.py` was missed after
two ingests running, which left 57,578 units out of tag search and made the pack
coverage notice measure against a corpus two thirds smaller than the real one.

```bash
python3 tools/ingest_<whatever>.py fetch && python3 tools/ingest_<whatever>.py parse
python3 tools/load_ccel.py --units tools/data/<whatever>_units.json --write
python3 tools/tag_units.py --write            # ← the one that gets skipped
python3 tools/build_chunks.py --write
.venv/bin/python tools/build_embeddings.py --incremental --write   # ← --incremental
python3 tools/audit_corpus.py && python3 tools/audit_completeness.py
python3 tools/prune_unprovenanced.py
python3 tools/build_packs.py --write
```

Two of those lines carry a warning rather than a preference. **`--incremental`
on the embeddings**, without which the table is truncated and all 458,717
vectors are recomputed — 136 minutes, and it has happened. **`.venv/bin/python`
for that one command**, because `onnxruntime` is not in the system interpreter
and the failure is a `ModuleNotFoundError` after the chunk build has already
run.

After the rebuild, `tools/build_packs.py --write` ends by saying which of two
cases you are in:

- **"install into any app already on id space N"** — the build only appended.
  Upload `dist/packs` to a new GitHub release and readers get it on their next
  visit to Settings → Library. No app release needed.
- **"this build reassigned ids"** — raise `DatabaseService.idSpace` to match,
  and publish the packs *with* the app build, not before it. The tool prints
  which sources moved. Readers' highlights, notes and bookmarks on those
  sources are keyed on the old ids and are not carried over yet; see *Keep
  notes, highlights and bookmarks when a work is replaced* under *App work*.

The bundled core (`assets/theology.db.gz`) is inside the binary, so a change to
it always needs a release regardless — bump `DatabaseService.corpusVersion`.

**A correction to text already in the corpus** goes through
`tools/correct_in_place.py` instead of the loader, after re-parsing:

```bash
python3 tools/correct_in_place.py --units tools/data/<whatever>_units.json        # report
python3 tools/correct_in_place.py --units tools/data/<whatever>_units.json --write
```

It updates units where they stand, so readers' annotations stay attached, and
then the same chunk, embedding and pack steps follow. It is a rewrite of
settled ids, so expect the id space to bump.

**A correction to a catechism's wording** — a typo the e-text carries that the
printed edition does not — goes in `tools/data/catechism_errata.json`, with
the text it replaces and why, and is applied by `tools/apply_errata.py`:

```bash
python3 tools/apply_errata.py --db assets/theology.db                 # report
python3 tools/apply_errata.py --db assets/theology.db --write
python3 tools/build_daily_catechism.py                                # Home's question
```

It corrects units in place as `correct_in_place.py` does, and the same chunk,
embedding and pack steps follow. Changed text under kept ids is what `build_packs`
calls `rewritten`, so the build raises the id space: the packs go out with an
app release that raises `idSpace` to match, as corpus v19 did with 2026.12.13,
not as a pack-only update. Unit ids do not move, so highlights and notes stay
on their units, and re-anchoring by quote finds them in the corrected text
(`shared/golden/anchors` has a case for every unit the errata touch). `--units tools/data/<whatever>_units.json`
corrects the ingested file too; the four that hold catechisms already carry
the corrections, but a fresh `fetch && parse` brings the typos back, so run
it after any re-ingest of them. Spurgeon's *Puritan Catechism* has no units
file here and is corrected in the corpus only.

## Performance — one fix deferred, deliberately

- [ ] **Store chunk vectors as contiguous blocks rather than 434,764 rows.**
      `VectorIndex.load` is paged, which stopped it blocking every other query,
      but it did not make it cheap. SQLite reads the 165 MB in **0.28 s**; the
      rest is sqflite marshalling one `Map` and one `Uint8List` per row. The
      fix is to write a few contiguous blocks at build time and read those.
      The index is never searched by order — only each vector paired with its
      chunk — so blocks can arrive in any order, and per-fragment blocks would
      merge without renumbering. Touches `build_packs.py`, `pack_service.dart`
      and `vector_index.dart`, which is why it is not in this change.

## Release signing — both desktop installers warn on first run

Both were gated on a purchase rather than on work. Settled 2026-12-10: the Mac
DMG is notarised, and the Windows installer stays unsigned by choice. The
download page's `note` for Windows still explains the warning the reader will
see; the Mac's came off.

- [x] **Notarise the macOS DMG.** Done with 2026.12.9 (2026-12-10):
      `apple/scripts/release-mac.sh` builds the native app's DMG, notarises it
      with the `council-notary` keychain profile and staples it, and the
      download page now says it opens with a double-click. What it was:

      It is already signed with the Developer ID
      Application certificate (team `Y2Q5JVG8X5`) and built with the hardened
      runtime, so `codesign --verify --deep --strict` passes — but `spctl`
      still returns `rejected: Unnotarized Developer ID`, and Gatekeeper
      refuses a plain double-click. Needs an app-specific password or an App
      Store Connect API key:

      ```bash
      xcrun notarytool submit Council-macos.dmg \
        --apple-id <apple-id> --team-id Y2Q5JVG8X5 --password <app-specific-password> \
        --wait
      xcrun stapler staple Council-macos.dmg
      ```

      Then re-upload with `gh release upload … --clobber`. Staple the DMG, not
      just the .app inside it, or a fresh download is unnotarised again.

- [x] ~~**Sign the Windows installer.**~~ **Decided against 2026-12-10:**
      Captain won't buy a code-signing certificate, so the installer stays
      unsigned and the download page's note explains the warning. Kept for
      the record. What it was: `Council-windows-setup.exe` has no
      Authenticode signature, so SmartScreen shows "Windows protected your PC"
      on first run and the reader has to choose *More info → Run anyway*.
      Needs a code-signing certificate — an OV certificate still accrues
      SmartScreen reputation slowly, an EV one carries it immediately, which is
      the difference worth paying for if this is bought at all. Once there is a
      certificate, sign inside CI: add a `signtool` step to the Windows job in
      `.github/workflows/release-desktop.yml`, after ISCC and before the
      release upload, with the certificate held in repository secrets rather
      than in the repo.

## App work

- [ ] **Submit Council to the App Store.** As the next version of the
      existing App Store app, with the subtitle entered again. Left, from
      `apple/PLAN.md` Phase 9 (2026-12-13): in App Store Connect a privacy
      policy URL on a page of its own, the App Privacy answers, the age
      rating questions, iPhone 6.9" and iPad 13" screenshots, and review
      notes saying Apple Intelligence answers with no key; on a real iPhone
      or iPad, the Flutter install's data carrying across and a VoiceOver
      pass. Captain's step in App Store Connect.

- [ ] **Widgets on iPhone, iPad and Mac.** Built in draft PR #201 (Home
      Screen, Lock Screen, Control Center and desktop widgets; evening
      starts at 5 PM, Captain 2026-12-21). Before it ships: register the
      widget's bundle id and App Group in Captain's Apple developer account;
      test on a real iPhone, in StandBy, on the Lock Screen and on the Mac
      desktop; run the release script with the extension inside; find why
      Read Aloud once started from the wrong saved place. The PR now
      conflicts with `main`. Android, Windows and Linux parity is listed in
      the PR.

- [ ] **Load the Project Gutenberg library.** 165 works (about 120 M
      characters) parsed in draft PR #202, with a new *Commentaries*
      collection holding the Expositor's Bible and Maclaren as two separate
      packs (Captain, 2026-12-21). Not loaded: it needs the full corpus
      pipeline on the Mac (`docs/handoff-2026-12-21-gutenberg-library.md`
      on that branch), new packs and a release. Load Stump's and Sverdrup's
      catechism explanations (PR #196) in the same build.

- [ ] **A dropped connection mid-download shows a raw error on Android.**
      Found 2026-12-21 testing rc3 (also in rc2): if the connection drops
      while a collection downloads on Android, Collections shows the raw
      error with a very long web address. Pressing Download again finishes
      it. Fix after the 2026.12.21 release: say plainly that the download
      stopped and offer to try again, with no address. Check the other
      platforms for the same message.

- [x] **Download several collections at once.** Done 2026-12-20, both
      apps. Captain asked (2026-12-20) to start a second collection while the
      first is still downloading. Downloads now run side by side; a fragment
      two collections share is fetched once (`PackService` keeps the fetches
      in flight by fragment id), and merges take turns (a queue in Dart, GRDB's
      single writer in Swift). Removal still waits for every download and holds
      new ones while it runs, because it decides what no other collection needs
      from the collections recorded as installed. Update all stays one at a
      time so a failure stops the rest.

- [x] ~~Consider splitting the Android APK per ABI~~ — decided against,
      2026-08-02. Reach matters more than size: a universal APK installs on
      every device the app supports, and any split either breaks the "Android 7
      or later" promise for 32-bit devices or asks someone on a phone to know
      their CPU architecture. Play Store apps get this for free from app
      bundles; a direct download has no store to choose for it.

- [x] **Dropped the Qualcomm Hexagon skeletons** — done 2026-08-11. A
      `packaging { jniLibs { excludes } }` rule on `**/libQnnHtpV*Skel.so`.
      **The release APK went from 195.3 MB to 160.5 MB**, and arm64 from 25
      native libraries to 21.

      The four are one per Snapdragon generation (V73/V75/V79/V81) at ~10.5 MB
      each. They accelerate the downloaded model on a Qualcomm NPU; every Pixel
      and Exynos device carried all four and used none, and LiteRT falls back to
      GPU and CPU without them — which is what every non-Snapdragon device was
      already doing. They were also four of the five libraries in the app that
      are not 16 KB aligned, so this is the same change twice over.

      **The rest of the QNN set stays**: the stubs and `libQnnSystem` are 8 MB
      rather than 42, they are aligned, and on a device whose vendor ships its
      own skeletons under `/vendor` they are the half that still works.

      **Verified on the emulator, 2026-08-11** — a Pixel_10 AVD, Android 17,
      arm64, `PAGE_SIZE 16384`, which is the configuration that raises the
      compatibility dialog. The signed release APK installed, launched, and
      downloaded Qwen 3 0.6B, which loaded and answered "Compare views on
      baptism" citing six sources. No crash, no `dlopen failed`, nothing fatal
      in logcat across the whole run.

      What LiteRT says when the accelerator is not there is the useful part:

      ```
      W litert : [npu_registry.cc:34] NPU accelerator could not be
                 loaded and registered: kLiteRtStatusErrorInvalidArgument
      ```

      A warning, and it carried on to generate. That is the fallback behaving
      as the entry above assumed rather than as it hoped.

      - [ ] **Still to confirm on a Snapdragon phone.** The emulator has no
            Hexagon DSP, so it never took the NPU path either way — it proves
            the fallback works, not that a device where `libQnnHtpV75Stub.so`
            finds a vendor-supplied skeleton under `/vendor` degrades as
            gracefully. The registry code is the same and it warns rather than
            throws, so this is now a small risk rather than an unknown one, but
            it is not closed.

- [x] **Bump the version in `pubspec.yaml`, never in Xcode** — enforced
      2026-08-02. `Info.plist` reads
      `$(FLUTTER_BUILD_NAME)`/`$(FLUTTER_BUILD_NUMBER)`, which `flutter build`
      writes from the pubspec; Android reads the same source. Xcode's General
      tab edits `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION`, which nothing
      references — so an archive uploaded after editing there ships the old
      numbers while the tab shows the new ones. Those two settings now resolve
      to the Flutter variables, so the tab can no longer disagree with what is
      built.

- [x] ~~A withdrawn fragment is never uninstalled~~ — **intended, decided
      2026-08-06.** `install` walks the fragments a collection *declares* in the
      current manifest, so one dropped from every collection is never visited
      again. When `f-apocrypha` was withdrawn in corpus v16 that removed the
      forty works from every new install and every fresh download, and left them
      in place for every reader who already had the Church Fathers or
      Ante-Nicene Writers collection.

      That asymmetry stays. Presence not implying currency is a correctness
      rule — a reader holding a passage the corpus has since fixed should get
      the fix. Absence implying removal is a different thing entirely: it is
      reaching onto someone's device and taking text off it because the
      catalogue changed its mind. An editorial decision here should govern what
      the app *ships*, not what a reader already has. Text stays until they
      remove the collection themselves.

- [x] ~~The downloadable model path is unverified end to end~~ — done
      2026-08-02, and it took three fixes: no engine was registered, the Gemma
      weights turned out to be gated behind a HuggingFace token, and the 135M
      fallback ignored the retrieved passages entirely. Now Qwen 2.5 0.5B on
      Android, verified download → install → load → cited answer. See PLAN.md.

- [x] ~~Free disk space is never checked~~ — done 2026-08-02. `DeviceStorage`
      reads it per platform and the download is refused before any bytes move.
      Verified on the emulator by filling `/data` to 421 MB free.

- [x] **Every 64-bit library is 16 KB aligned** — done 2026-12-11. Measured
      2026-08-11 with `tools/check_alignment.sh`, which reads the ELF headers
      rather than trusting Android's compatibility dialog (it named twenty
      libraries, nineteen as "Unknown error"). Five were at 4 KB: the four
      Hexagon skeletons, since excluded (above), and `libonnxruntime.so`.

      The last one came from the `onnxruntime` plugin (pub 1.4.1, 2024-03-27,
      unmaintained), which bundles a 4 KB-linked ONNX Runtime 1.15.1. A prebuilt
      library cannot be realigned, and there is no newer plugin, so
      `android/build.gradle.kts` now points the plugin's `jniLibs` at Microsoft's
      own build from Maven Central: `onnxruntime-android` 1.24.2, the version the
      Apple app runs, linked for 16 KB pages (1.20.0 was the first). The plugin
      reaches the library only through the C API by FFI, which serves older API
      versions, so its Dart code is unchanged. Cost: the newer runtime is larger,
      about 20 MB more across arm64 and armv7.

      `ALLOWED` in the checker is now empty, so `android-libraries.yml` fails on
      any 4 KB library at all. The plugin itself is still unmaintained; PLAN.md's
      exit (`flutter_gemma`, gated on re-embedding) still stands, it is just no
      longer forced by alignment.

- [ ] **Check the memory thresholds against real phones.** They are calibrated
      against what the OS reports rather than what the device is sold as, which
      was measured on exactly one machine — a 4 GB Android emulator reporting
      3,967 MB. The 0.6B admits a nominal 3 GB phone and the 1.7B a nominal
      6 GB one; both numbers are judgement, not measurement, and the cost of
      being too strict is silently hiding the feature from someone who could
      use it.

- [ ] **Download and run a model on a desktop, by hand.** The desktop half of
      the catalogue is covered by host-run tests, but nobody has fetched the
      2.1 GB 1.7B on Windows or Linux and asked it a question. (The Flutter
      macOS build this item began with is gone.) Windows carries a known
      upstream regression: discrete GPUs crash in the WebGPU/Dawn stack, so it
      may need `PreferredBackend.cpu` there.

- [x] ~~**Check Apple Intelligence still works on iOS after the shared-file
      change.**~~ The bridge is now one file compiled into both runners, and only
      the macOS half has been exercised since. The conditional imports and the
      `messenger` method-versus-property split are compile-time, so a green iOS
      build is most of the evidence — but the iOS registration path was edited
      and has not been run.
      **Dropped 2026-12-11:** the Flutter project no longer builds for iOS or
      macOS; iPhone, iPad and Mac are the native apps in `apple/`.

- [x] ~~**Try the downloaded model on iOS.**~~ Only Android has been run end to
      end. The engine, the weights and the Dart are shared, but the download
      path is not: iOS has its own background-download behaviour and its own
      memory ceiling, and even the 0.6B wants ~700 MB beside the ~170 MB vector
      index. Apple Intelligence covers the newest iPhones, so this path is for
      exactly the older ones with least headroom.
      **Dropped 2026-12-11:** the Flutter project no longer builds for iOS or
      macOS; iPhone, iPad and Mac are the native apps in `apple/`.

- [ ] **Re-check Qwen 3.5 / 3.6 in LiteRT format.** Both exist upstream and
      neither has a LiteRT or MediaPipe conversion, which is the only reason
      the app is on Qwen 3. 3.5 starts at 4B and 3.6 at 27B, so a conversion
      would help desktop before it helped phones — the 0.6B rung has no
      successor announced.
      **Half done 2026-12-11:** the Apple apps run Qwen 3.5 4B through MLX
      (PR #138, from the published model list). Flutter still waits: newer
      `litert-community` files need LiteRT-LM 0.18+, and the app is on 0.14,
      so the engine bump (`flutter_edge_ai_litertlm`) comes first.

- [x] ~~**`LiteRtTopKMetalSampler` is not bundled on macOS.**~~ The Podfile phase
      the package requires copies three accelerator dylibs; upstream ships only
      two, so that one logs a warning and is skipped. Nothing has visibly
      failed, but it means a sampling path is falling back. Worth checking
      whether it matters once a model has actually been run on a Mac.
      **Dropped 2026-12-11:** the Flutter project no longer builds for iOS or
      macOS; iPhone, iPad and Mac are the native apps in `apple/`.

- [x] **Audit the rest of the chat screen at a narrow width** — done
      2026-08-06, and it found two more, both only at the largest font size on
      the narrowest phone (320 px, 1.5×, an iPhone SE):

      - The **"Thinking…" row overflowed by 52 px**, and what went off the edge
        was the **Stop** button — the one control that has to stay reachable
        while a long generation runs. A free-sized `Text` followed by a
        `Spacer` gave the label everything and the button nothing; the label is
        now `Expanded` and ellipsizes.
      - The **coverage notice pushed the composer off the bottom** by 140 px.
        The notice is taller than the display on its own at that size, and a
        `Column` that cannot give way answers that by evicting whatever is
        last — leaving the reader told their library is thin with no way to ask
        anything else. It is now `Flexible` and scrolls inside itself.

      `test/narrow_width_test.dart` holds the screen at 320 px at both 1.0×
      and 1.5× with a pinned passage, three citations carrying corpus-length
      source titles, and the notice actually on screen. An overflow throws
      during paint, so the tests need assert nothing about layout — they only
      have to get hostile content in front of the renderer.

- [x] **Read and Library at a narrow width too** — done 2026-08-06, and both
      are clean at 320 px and 1.5×, so the two faults above were the whole of
      it. Covered in the same file, against the real catalogue rather than a
      fixture: the collection names under test are the ones that ship, each
      row carrying a megabyte count, because the labels that break are the ones
      interpolating a name and a size.

      Two things the tests had to do before they meant anything, both of which
      would have made them pass for the wrong reason. Shelf sections start
      collapsed, so pumping Read renders headings and no works at all — the
      test expands one and checks a source title is on screen. And a list lays
      out only what it paints, so a name that breaks the layout twenty rows
      down never gets the chance to; both lists are now scrolled the whole way
      through.

- [ ] **Verify the update hand-off on Windows and Linux.** Both are written and
      neither has been run: Windows starts the Inno installer detached and then
      calls `exit(0)`, and Linux marks the AppImage executable and opens its
      folder. The download and checksum halves are covered by the host-run
      suite, but the hand-off is the part with no test — and on Windows the
      failure mode is the app quitting without an installer appearing.

- [x] ~~**Open TestFlight from a real iPhone.**~~ The simulator has no TestFlight,
      so the store branch has been exercised only as far as the check: the
      manifest parses, the iOS entry is found, and the button says "Open
      TestFlight". Whether `launchUrl` reaches the app rather than Safari is
      untested on hardware.
      **Dropped 2026-12-11:** the Flutter project no longer builds for iOS or
      macOS; iPhone, iPad and Mac are the native apps in `apple/`.

- [x] **The Android APK is signed with a real release key** — done 2026-08-06.
      `build.gradle.kts` reads `android/key.properties` (git-ignored; see
      `key.properties.example`) and a release build with no key **fails** rather
      than falling back to the debug key, which is how the debug-signed
      pre-release got out in the first place.

      **The certificate every future release must match:**

      ```
      SHA-256  84615e60dd6dd5fd601b23accdca38c23c43ae7a8f85fc2e3d0e1c02f702e927
      SHA-1    7b1fea4481b49a061b44524cd863f5e927ee9614
      DN       CN=SpencerSmith, OU=SpencerSmithSite, O=SpencerSmithSite, L=US, ST=OH, C=US
      RSA 4096, alias `council`
      ```

      Check a build against it before publishing, rather than against memory:

      ```bash
      ~/Library/Android/sdk/build-tools/36.0.0/apksigner verify --print-certs \
        build/app/outputs/flutter-apk/app-release.apk
      ```

      Signed v2-only, which is correct here: v2 is verified by every Android
      from 7.0 and `minSdk` is 24, so no device that can install Council needs
      the v1 signature. (v3 is off, so key *rotation* is not available later.
      That mitigates a compromised key, not a lost one — the backup is still the
      only thing standing between a lost keystore and stranding every install.)

- [x] **Say on the download page that this release cannot update over the
      pre-release** — done with 2026.10.29+8. The published 2026.8.2 APK is debug-signed, so Android will
      refuse to install the properly-signed build over it — the reader sees a
      failed install, and through the in-app updater it looks like the update
      is broken rather than like a one-time key change. They have to uninstall
      and reinstall once. This needs a line in the release notes and on
      `download.html`, and it is only true of the Android pre-release: no other
      platform is affected.

- [x] **Remember `updates.json` when cutting a release.** The version, URL,
      byte count and sha256 all live there as well as on the download page, and
      the app reads only the former. `npm run check:council` in the site repo
      fails if the two disagree; nothing runs it automatically yet.
      **Done 2026-12-11** (PR #148): `RELEASING.md` step 3 lists
      `updates.json`, `download.js` and the check, in order. The check still
      runs by hand.

- [x] Text-to-speech for a source, offline. **Done 2026-12-09** in both
      apps as Read Aloud: system voices, the on-device Supertonic voices, and
      cloud voices on the reader's own key.
- [x] Re-anchor annotations on corpus drift. **Done 2026-12-12** in both
      apps (`annotation_anchors.dart`, `AnnotationAnchors.swift`, golden
      `shared/golden/anchors/`): when a passage's highlights are read for
      painting, each is found again by its stored quote (letters only), moved
      to whole segments there and written back, notes too. One whose quote is
      gone isn't painted. Needed for corpus v19, which corrects 27,109 units in
      place. Still open: a work *replaced* under new ids
      (`refresh_newadvent.py`) detaches its annotations entirely, since they
      are looked for only in their own unit.
- [x] Keep Ask answers to their own sources. **Done 2026-12-12** (PR
      #150), both apps: the system prompt no longer invites outside
      knowledge ("drawing from historical sources including Church Fathers,
      councils…"); it says to answer only from the numbered passages and to
      say what they don't cover. `CitationCheck` (Dart and Swift, golden
      `shared/golden/prompts/`) puts an amber note under an answer that
      cites a number past its source count.
- [x] Voice samples play with the iPhone's silent switch on, as Read Aloud
      already did. **Done 2026-12-12** (PR #154).
- [ ] Collections of saved passages beyond bookmarks; more reading themes.

- [ ] **Council as an MCP server: quote a work, then show the page it is on.**
      Added to the roadmap 2026-12-09; nothing is built. Someone working in
      Claude, or another assistant that speaks MCP, asks for a quotation from a
      work in the library and gets back the exact passage, with its citation,
      from Council's own text, and can then open the printed page that passage
      comes from. The assistant stops paraphrasing from memory and starts
      quoting from a source it can show you. That is the reason Council exists,
      and the reason this belongs on the list.

      **Council has no page scans today, and that is deliberate.** The corpus
      is transcribed text. Ingest removes running heads and page numbers on
      purpose (`ingest_treasury.py`, `ingest_trent.py`, `ingest_archive.py`),
      and nothing in `sources` or `content_units` records which page or which
      scan a passage sits on. What we do have is part of the route. Several
      works were already **corroborated against archive.org scans** before they
      were admitted: all 31 of Owen's against Goold's 1850-55 volumes, the
      *Treasury of David* psalm by psalm, and the `ingest_archive.py` works
      with a second witness. That comparison lines up our text with a specific
      scanned printing, so it is the obvious place to keep the page as well.

      In three steps, each worth having without the next:

      1. **Quote and cite.** Tools to search the library and return passages
         verbatim, with work, author, edition and `source_url`. They answer
         "not in the library" rather than an approximation, the same way the
         coverage notice does in the app. No scans needed.
      2. **Show the page.** For works that have a scan witness, record its
         identifier and page per unit while corroborating, and have the tool
         return a link to that page on the archive that holds it, with the
         quoted words marked on the page where the archive's own text layer
         can find them. Link to the page, never rehost it. Works with no scan
         say so. A transcription is never passed off as a facsimile.
      3. **Interactive.** Pages and passages shown inside the conversation
         (the reader's view beside the scan, the next and previous pages,
         saving to Notes), once the hosts render MCP interfaces well enough
         for it. Claude first, then the other assistants that adopt MCP.

      **Decide before building:** where the server runs. A local one could
      read the library already installed in the desktop app, offline and
      private, but only reaches desktop assistants. A hosted one reaches web
      and mobile assistants too, but means running a public service over the
      corpus, which Council has never done (packs are static files). The scan
      links also depend on each archive's terms for deep links, so check those
      per archive rather than assuming them.

      The same tools should answer Siri on Apple devices: see *Ask Council
      through Siri and Apple Intelligence* (added 2026-12-13, at the end).

- [x] ~~Test on macOS~~ — done 2026-07-26. The app builds and runs there, and
      `integration_test/retrieval_test.dart` passes all 24 tests on it against
      the full library with every pack installed.
- [x] ~~**Mac: right-clicking a list card rings the whole row.**~~ Done
      2026-12-11 (PR #143): the table's context-menu ring is turned off at
      launch (`QuietListMenuHighlight`); the card's hover shade marks the row.
      Since the
      cards were drawn in the row's content (PR #124), macOS draws its orange
      context-menu focus ring around the full List row, from the sidebar to
      the window's edge, not around the card. The menu itself works; this is
      cosmetic. Seen on Notes; every `quietListRow()` list will do the same.
- [x] **Android and Windows: the loading screen shows only a glow, not the
      app icon.** Seen 2026-12-10 on the onboarding/loading screen, on
      Android and again on Windows: the soft slate glow
      pulses, but the Quiet app icon that should sit in it is missing. The
      likely cause, not yet confirmed: `BrandLoader` draws
      `assets/icon/tile.png`, and `pubspec.yaml` declares only
      `assets/icon/icon.png`, so the image can't load and the halo is all
      that is left. The same widget is the cold-start splash
      (`BrandSplash`), so check Linux too.
      **Done 2026-12-11**: that was the cause. `pubspec.yaml` now declares
      `tile.png`, which fixes the splash and onboarding on every Flutter
      platform at once. The Apple app's onboarding never used it.
- [x] **Android and Windows: Home shows a person icon where Settings
      should be.** Seen 2026-12-10: the button at the top right of Home opens
      Settings (its tooltip says so) but draws a person, not a gear. The
      likely cause: `home_screen.dart` gives it `AppIcons.account` rather than
      `AppIcons.settings`, so every Flutter platform shows it, Linux included.
      Check whether the person was meant for something else before swapping
      it.
      **Done 2026-12-11**: a gear now, on every Flutter platform. The person
      was never anything but Settings (Council has no accounts), so
      `AppIcons.account` is gone.
- [x] **Windows and Linux: Settings at the bottom of the sidebar.** Asked
      2026-12-10: like the Mac's sidebar, end the Flutter app's navigation
      drawer (`_NavigationDrawer` in `main.dart`) with a Settings row pinned
      to the bottom, so Settings is always one place away. Today it is only a
      floating gear on each screen and the button beside Home's greeting
      (which draws a person; see the item above, and do both together). Once
      the drawer has it, decide whether the floating gears stay. Android
      shares the drawer, so it gets the row too unless that looks wrong on a
      phone.
      **Done 2026-12-11**: the drawer ends with Settings pinned to its foot on
      Android, Windows and Linux, with the rows above it scrolling on a short
      window. The floating gears stay for now.
- [x] **Calmer, dismissible "leaves this device" warnings.** Asked for
      2026-12-10. The lines that say a question is sent off the device are
      drawn in the error red, which reads as something broken. They should
      still stand out, but in a caution colour rather than red, and the reader
      should be able to dismiss them once acknowledged so they stop taking
      space. Where they are: in the Apple app, the line under each off-device
      choice in Settings > AI Backend (Ollama and *Your own API key*,
      `privacyLine` in `AIBackendView.swift`, `palette.error`); in the
      Flutter app, the cloud-key card in `ai_backend_screen.dart`
      (`errorContainer`, kept red on purpose by an earlier decision this
      reverses). The line under Ask's composer on Apple is already grey and
      can stay as it is. Real failures (a download or key that didn't work)
      keep the red. Once dismissed, a choice should still say where the
      question goes somewhere quieter, and dismissing should be remembered per
      destination, so a new server or provider shows the warning again.
      On the *Your own API key* row the line names only the provider
      currently chosen ("sent to Grok (api.x.ai)") while the row's title
      lists all four, which reads as if only Grok sends data. Say "sent to
      the provider" there instead (`.offDevice(to:)` in
      `AIBackendView.swift`); the provider's own settings page can still
      name it. Ollama's line keeps naming the server, since that is the
      reader's own.
      Also drop the footer under the AI Backend choices, "The app is
      offline-first: every option says whether your question leaves this
      device." It repeats what every row already says. Only the Apple app has
      it (`AIBackendView.swift`); Flutter has no such footer.
      **Done 2026-12-11**: amber caution (`CouncilPalette.caution`,
      `cautionColor` in Flutter) in place of red, with a dismiss button. The
      Apple backend list is now rows rather than an inline `Picker`, so the
      button can be pressed; a dismissed line stays in grey ("Sent to the
      provider"). Dismissals are kept per destination under
      `privacy_notices_dismissed`, which Reset All Settings clears. The
      cloud privacy card (both apps) is amber and dismissible too. The
      footer is gone.
      A server on the reader's own network (Ollama or Custom at a private
      address or a .local name) now reads "Stays on your own network" in
      grey rather than warning; one on this machine, "Nothing leaves your
      device".
- [x] **Mac: Library's toolbar buttons float in the middle.** **Done
      2026-12-12** (PR #157): Collapse All and the star now sit together just
      left of the search field. Library puts its own flexible space first in
      its toolbar (`quietNavigationTitle(_:trailingSpace: false)`), because
      the space from a separate `.toolbar` modifier came after its buttons.
      Seen
      2026-12-10: Collapse/Expand All and the star filter sit mid-toolbar,
      apart from each other and from the search field. All three should sit
      together at the right, the buttons just left of the search field. The
      likely cause: `ReadView.swift`'s `toolbarContent` places the star as
      `.primaryAction` and Collapse All as `.secondaryAction`, and macOS lays
      those out in different regions from `.searchable`'s trailing field.
      Mind the note there: the shelf uses a plain toolbar, not
      `.toolbar(id:)`, because the customisable one crashed beside the search
      field on macOS 27.
- [x] **Mac: drop the note under Transparency in Theme settings.** Asked
      for 2026-12-10. Remove the footnote "The desktop shows through the
      window, blurred by macOS. The sidebar and toolbar stay Liquid Glass.
      Reduce Transparency in System Settings makes the window solid." from
      `ThemePickerView.swift`. The settings above it speak for themselves.
      Flutter's Theme screen has its own notes under Transparency on Windows
      and Linux (`theme_screen.dart`), one per mode. They were not part of
      this ask; the Windows one does explain that Strong is Mica, which
      bears on the Windows blur item above.
      **Done 2026-12-11**, with Flutter's notes on Windows and Linux too, as
      the clean-up was asked for on every platform.
- [x] **Mac: the Font Size setting doesn't change the app's text.** Seen
      2026-12-10: moving Settings > Font Size leaves text across the app the
      same size. The likely cause: on Apple the slider sets `ReaderStyle`'s
      `fontSize`, and only the reader's passage text and section titles read
      it (`ReaderTypography.bodyFont`/`titleFont`), so every other screen
      stays at the system size. The Mac has no Dynamic Type to fall back on,
      so nothing else moves. The Flutter app scales all text with the same
      setting (`textScaler` in `main.dart`), which is what a reader expects
      from a row in Settings. Either scale the whole app on Apple, or move
      the control to the reader's own Aa controls and say "Reading size".
      Also confirm the reader itself follows the slider on the Mac, since the
      report was "not at all".
      **Done 2026-12-11**: the whole app scales on Apple now. On the Mac the
      font tokens multiply by the size (`Font.councilScale`), the system
      text styles go through `Font.councilStyle`, and text with no font of
      its own gets a scaled body face. On iPhone and iPad the size moves
      Dynamic Type one step per tenth from the system's own setting
      (`councilTextScale`, applied again inside every sheet and popover, as
      iOS presentations start again from the system's size), and the reader
      sizes itself from the system's step so it isn't scaled twice. Use `.councilStyle(.caption)` rather
      than `.caption` in new Apple code.
- [x] **Apple: show Semantic Search in Settings only when it isn't
      working.** Asked 2026-12-10. The row (`SettingsView.swift`,
      `semanticStatus`) is a status, not a switch, and nobody needs to turn
      it off. It reads Loading… for a moment after launch, On once the
      embedding model loads, and Unavailable only if the model is missing from
      the bundle or fails to load (`AppModel.loadSemanticSearch`), in which
      case search quietly falls back to keywords. So hide the row while it
      is On or Loading, and show it only as Unavailable, with a line saying
      search is matching words only. The Flutter app has no such row.
      **Done 2026-12-11.**
- [x] **Apple: drop the little explanatory footers in Settings.** Asked
      2026-12-10. The rule, in line with Quiet's no explanatory subtitles:
      a section has no footer unless it warns of something or tells the
      reader what to type. Remove:
      - Citations: "Citations name the source behind each answer..."
        (`SettingsView.swift`)
      - Updates: "Council checks for a new version at launch..."
        (`UpdateSettingsSection.swift`, `footer`)
      - About: "Council, for Christian theology research." (`SettingsView`)
      - Read Aloud: "Press Listen in the reader to hear any work read
        aloud..." (`SettingsView`)
      - The AI Backend and Transparency footers, already listed above.
      Others found on the same screens, to judge by the same rule: "Ten
      lifelike voices that read on this device..." under Natural Voices,
      "Supertonic 3, by Supertone..." in the voice picker, the Personal Voice
      hint, "Stored in your device keychain..." under an API key
      (`CloudSettingsSections.swift`), and the per-provider voice footer.
      Keep the ones that are warnings or instructions: download and key
      failures, "Searching by meaning couldn't start...", Ollama's host help
      (`OllamaSettingsSections.swift`), and "Gemini and Grok voices appear
      here once you add a key". Check the Flutter Settings screens for the
      same kind of text once this is done.
      **Done 2026-12-11** in both apps. Also removed: Natural Voices'
      description and Supertonic credit, the Personal Voice hint, the
      keychain note, "Models installed on this host", and the local model's
      auto-update explanation (its "Upgraded from" line stays). Kept, as
      warnings or instructions: the system voices' download tip, the
      per-provider billing line, and the ones listed above.
- [x] ~~**Mac: show transparency and blur changes live behind Settings.**~~
      Done 2026-12-11 (PR #143): while the Settings window is open, the
      window material is drawn as active
      (`materialActiveAppearance(.active)`, `ThemeStore.previewsWindowBackdrop`).
      Asked 2026-12-10. Moving the Transparency or Blur controls should change
      the main window behind the Settings window as it happens, so the reader
      can judge the look while choosing it. Both windows already share one
      `ThemeStore` (`CouncilApp.swift`), so the value does reach the main
      window. The likely reason it doesn't show: while Settings is the key
      window, the main window is inactive, and macOS draws an inactive
      window's materials flatter and less translucent (window materials follow
      the window's active state by default). Leads: keep the main window's
      backdrop drawn as active, or show a live preview of the effect inside
      the Theme page itself. Check also that the main window redraws at once
      rather than on its next focus.
- [x] **Link the Library count in About to the website's Sources page.**
      Asked 2026-12-10, for every platform. The "55 sources · 5,518
      passages" value in Settings > About (Apple: `aboutSection` in
      `SettingsView.swift`; Flutter: `settings_screen.dart`) opens
      https://www.spencersmith.site/council/sources.html, the page the site's
      own nav calls Sources (`public/council/sources.html` in the
      spencersmith.site repo). It should look like a link (accent colour, an
      arrow), not plain grey text. The app counts what is installed and the
      page lists the whole catalogue, so the numbers will differ, which is
      fine as long as nothing implies they match.
      **Done 2026-12-11** in both apps, in the accent with an arrow.
- [x] **Mac: links use the system's colours, not Council's accent.** Seen
      2026-12-10 on a work's details (`ContentDetailView.swift`, the source
      address): the link icon takes the macOS accent colour from System
      Settings (orange on that Mac) and the address the system's link blue,
      while everything else follows the accent chosen in Council's Theme.
      `councilTheme` sets `.tint(palette.customTint)` app-wide, but on macOS
      a `Link` draws in the system link colour and its icon in the system
      accent regardless of that tint. Fix by styling links explicitly in
      `palette.accent`, ideally with one shared link style. The other links
      that need it: "Get a ... Key" (`CloudSettingsSections.swift`) and "View
      online" in the Natural Voices licence (`SettingsView.swift`). To find
      any others, test on a Mac whose System Settings accent is not blue,
      with a non-blue Council accent, and look for controls still drawn in
      the system colour (sidebar selection, toggles, sliders, pickers).
      **Done 2026-12-11** for the links: one shared style, `.councilLink()`
      (`QuietViews.swift`), on all three and on About's new link.
- [x] ~~**Mac: put Ask's New Conversation button on the right.**~~ Done
      2026-12-11 (PR #143): an automatic item after a flexible space on the
      Mac (`ChatView.actionPlacement`); Library's buttons can follow the same
      rule. Asked
      2026-12-10. It sits at the left of the toolbar, beside the sidebar
      button; it belongs at the right, where the Library's buttons are going
      (see *Library's toolbar buttons float in the middle* above). It is a
      `.primaryAction` item in `ChatView.swift`, so the same placement fix
      should cover both. Settle one rule for every screen's toolbar buttons
      while doing it.
- [x] **Replace the accent bar down a quoted passage's left edge.** Asked
      2026-12-10: Captain doesn't like the coloured rule and wants a
      different touch of flair in its place. The same bar is on two cards in
      both apps: the passage at the top of a note (Apple:
      `NoteEditorView.swift`; Flutter: `note_editor_screen.dart`) and the
      passage pinned above an Ask conversation (Apple: `ChatView.swift`;
      Flutter: `_PassageBanner` in `chat_screen.dart`). Change all four
      together. Ideas that fit Quiet, one accent and lots of space, to choose
      from when it is built:
      1. A large opening quotation mark in Instrument Serif, in the accent,
         set into the card's top-left corner.
      2. The accent's soft glow (the halo already behind the brand mark)
         faintly behind the card, so it lifts from the page.
      3. The passage set in the serif reading face instead of the UI face,
         with the reference in small caps in the accent below it.
      Pick one, not several: Captain has turned down busy styles.
      **Done 2026-12-11** with idea 1, Captain's pick from mock-ups of all
      three: Apple `quietQuotationMark()` (`QuietViews.swift`), Flutter
      `QuietQuoted` (`quiet_widgets.dart`). The mark's ink is set about one
      and a half lines of the passage tall, its top level with the first
      line's. Idea 3's reference was drawn in plain caps, not small caps,
      which a friend's app uses.
- [x] **Windows: asking a local model a question crashes the app.**
      **Fixed 2026-12-11** (PR #139). The GPU path was the cause: LiteRT-LM
      0.14's WebGPU-on-Dawn backend takes the process down on Windows instead
      of throwing, so the CPU fallback never ran (upstream LiteRT-LM #2957).
      Windows now runs models on the CPU; on other platforms a GPU crash is
      remembered (`LocalModelAccelerator`) and that device uses the CPU from
      then on. Windows memory is now read (`GlobalMemoryStatusEx`), so the
      picker no longer offers every model to every PC, and `local-model.yml`
      asks the real 0.6B and 4B a question on GitHub's Windows runner. Still
      open from the notes below: the tiers weigh RAM only, not the GPU or CPU.
      Seen
      2026-12-10: the 8B downloaded fine, then the first question closed the
      app. The 4B (2.7 GB), the size the app recommends for this laptop, did
      the same, so it is not the 8B or its size. The machine: Intel Core i7-8550U (8th generation, 4 cores,
      1.8 GHz), 16 GB RAM, Intel UHD Graphics 620 (integrated, 128 MB
      dedicated), 64-bit Windows. Its 16 GB passes the 8B's 14 GB minimum,
      so the picker offered it. Two models crashing the same way points at
      the runtime on Windows, not a model file, so local models probably
      don't answer on Windows at all; the GPU backend on integrated Intel
      graphics is the likeliest cause. Still worth trying 1.7B and 0.6B, and
      a machine with a separate graphics card. Likely causes, none checked:
      - **The runtime is too old for the file.** Flutter runs LiteRT-LM 0.14
        (`flutter_gemma_litertlm` 1.3.1). The 8B is pinned to commit
        `0c83ba17`, chosen as a pre-0.18 export, but it was never run on
        0.14 on Windows; a format or GPU-path mismatch would crash in native
        code, not throw.
      - **Memory.** The entry asks for about 6 GB while answering and 14 GB
        of device RAM (`minDeviceRamMb`), with a 4,096-token context. If the
        Windows check doesn't hold the 8B back on a smaller machine, or the
        GPU path allocates on a graphics card with too little memory, the
        process dies rather than failing cleanly.
      - **GPU driver.** LiteRT-LM's GPU path on Windows (DirectX/WebGPU) is
        the least tested; forcing CPU for one run would show whether it is
        the cause.
      **Fallback:** if the GPU backend fails to load or answer, retry on the
      CPU before giving up, and remember the choice for that model.
      **Picker:** the minimum is RAM alone. Don't offer or recommend the 8B
      (and probably the 4B) on a machine with only integrated graphics and a
      low-power laptop CPU like this one; even on CPU it would answer too
      slowly to use. Weigh the GPU and CPU in the tiers, not just RAM.
      A crash log would settle it: Windows Event Viewer > Windows Logs >
      Application, the "Application Error" entry for `council.exe` at that
      time (it names the faulting module, such as a LiteRT DLL), or run the
      app from a terminal and copy what it prints. Whatever the cause, a
      model that can't load should say so and fall back, never take the app
      down: load it in a way a native crash can't kill the app if the
      runtime allows, or test-load it once after download before offering it.
- [x] **A custom OpenAI-compatible provider.** Asked 2026-12-10, with Maple
      AI as the example. Neither app can use one today: the API-key options
      are four providers with fixed addresses (`cloud_backend.dart`,
      `CloudBackend.swift`), and Ollama takes a custom host but speaks
      Ollama's own API (`/api/generate`, `/api/tags`), not OpenAI's. Add a
      fifth choice under *Your own API key*: a name, a base URL, a key
      (optional, for servers on the reader's own network such as LM Studio
      or llama.cpp) and a model, picked from the server's `/v1/models` when
      it answers or typed otherwise. The OpenAI and Grok options already
      send the `/v1/chat/completions` format, so the request and streaming
      code can be shared, with only the address and model changing. Its
      privacy line names the host the question goes to, as Ollama's does.
      Test against an OpenAI-style server that is not OpenAI before calling
      it done, as their streaming and error replies differ in small ways.
      **Done 2026-12-11** (both apps): *Custom* is the fifth provider. It
      takes an address (`…/v1`, with or without `/chat/completions`; http
      only for this machine or the local network), an optional key and a
      model, typed or chosen from `…/models` after *Test connection*. No
      separate name field: messages and the privacy line use the address's
      host, which is what the reader recognises. Its address and model are
      stored apart from the named providers' (`cloud_custom_url`,
      `cloud_custom_model`), so switching away and back loses nothing; its
      answers go through the reasoning filter, as Ollama's do; and it gets a
      24,000-character context budget rather than 60,000, since it may be a
      small model with a short context.
      The off-device warning for it follows the others (amber, dismissible),
      and an address on this machine or the reader's own network gets no
      warning at all: "Nothing leaves your device" or "Stays on your own
      network" (`BackendChoice.Privacy.server`; Flutter hides its card).
- [x] **New tagline: "Bible & Christian Theology Research".** Asked
      2026-12-10, replacing "Theology research" and its variants everywhere
      the app describes itself. Where it appears now:
      - Linux: `linux/packaging/site.spencersmith.council.desktop`
        (`GenericName=Theology Research`, which launchers show beside the
        name, and the `Comment`) and the package `Description` in
        `linux/packaging/build_packages.sh`.
      - Flutter Settings' About footer: "Christian Theology Research"
        (`settings_screen.dart`).
      - Apple Settings' About footer: "Council, for Christian theology
        research." (`SettingsView.swift`), unless the footer goes altogether
        under *Drop the little explanatory footers* above; decide together.
      - `pubspec.yaml` `description` and the opening line of `README.md`.
      - App Store subtitle: `apple/PLAN.md` already plans "Bible & Christian
        Theology" (30-character limit; the full tagline is 35), so keep that
        there or shorten to fit.
      - The website (spencersmith.site repo): the Council home page's
        `<title>` "Council — offline theology research", its headline and
        `og:`/`twitter:` titles "Christian theology research, on your
        device" (`public/council/index.html`, and the image alt text on
        `docs`, `download` and `sources`), the share card
        (`docs/council-share-card.html`) and the project blurb in
        `lib/projects.ts`.
      Windows has no tagline in its installer or file description today, so
      add one there if a place for it exists.
      **Done 2026-12-11**: Linux desktop entry and package, Flutter About,
      `pubspec.yaml`, `README.md`, the Windows installer (setup file
      description, Installed apps comment, Start menu tooltip; the exe's own
      FileDescription stays "Council", as Task Manager shows it as the
      app's name), and the website. The Apple About footer went with the
      other footers. The App Store subtitle stays "Bible & Christian
      Theology" for its 30-character limit.
      **Superseded in App Store Connect 2026-12-11:** Captain set the store
      name to "Council - Bible Study" and the subtitle to "Christian &
      Theology Research". That is the store listing only; the apps, site and
      installers keep the tagline above.
- [x] **Onboarding: choosing "local model" should start the download.**
      Today picking *Download a local model* on the AI step only records the
      choice, and nothing downloads until the reader goes to Settings and
      starts it by hand. Choosing it should start the download right then, in
      the background, so the model is ready or on its way when onboarding
      ends, with its progress shown in Settings as usual. Picking the option
      is the ask, so this keeps the screen's "nothing downloaded without being
      asked for" promise. This is the Flutter app (Android, Windows, Linux);
      the Apple app's onboarding already offers a Download that carries on
      afterwards, so check it behaves the same way.
      **Done 2026-12-10** (Flutter): choosing it starts the download in the
      background, through the app-wide `LocalModelDownloads`, so Settings shows
      its progress.
      **Finished 2026-12-11.** That only covered tapping the option, and on
      Android, Windows and Linux "Download a local model" is already selected
      when the step opens, so a reader who left it selected and pressed Get
      started still got nothing. Get started now starts it too (Skip doesn't),
      and the step shows the sizes for this device and the download's progress
      right under the choice, as the Apple app does. The size is still the
      reader's to change while it downloads: picking another stops the first
      and downloads the new one. The model is whichever the picker recommends
      for this device's memory (Windows reads it since 2026-12-11). The local
      option no longer shows an "Add your API key" button.
- [x] **Android: the local model download fails with HTTP 404.** Seen
      2026-12-10 in onboarding: *Download 500 MB* for Qwen 3 0.6B ends in
      "DownloadException: Model not found (HTTP 404) ... Use /resolve/main/
      format, not /blob/main/". On iPhone the same step works (Qwen 3 1.7B
      downloaded). The URLs in `local_model_backend.dart` already use
      `/resolve/main/`, so that hint is the download package's stock message,
      not the cause. The same 0.6B file downloaded fine on the emulator on
      2026-08-11 (see the Hexagon entry above), so the likeliest cause is that
      the file was renamed, moved or gated in its `litert-community`
      repository since. Check every tier's URL against what the repository
      holds now, not just 0.6B, and show a plain-English error instead of the
      exception text. The sizes differ by platform (500 MB here, 347 MB on
      iPhone) because the two apps download different builds of the model, so
      that part is expected.
      **Fixed 2026-12-10.** `litert-community` deleted
      `qwen3_0_6b_mixed_int4.litertlm` from `main` on 2026-11-06, and on
      2026-10-31 swapped `Qwen3_1.7B.litertlm` for an export the app's
      LiteRT-LM 0.14 can't run. Every Flutter download is now pinned to a
      commit (the files the app was tested with) and a failed download says
      what happened in plain words.
- [ ] **Read translations side by side, and open study tools beside them.**
      Asked for 2026-12-10. Open two or more Bible translations together and
      keep them on the same verse as the reader scrolls: in columns side by
      side on a wide screen, one above the other on a phone. The library
      already offers the KJV built in plus the WEB, ASV, Douay-Rheims and
      Brenton's Septuagint as packs, so the texts are there; what is missing is
      the view. Study resources open the same way: a concordance or a Bible
      dictionary in the second pane, following the verse or word in the first.
      None are in the library yet; the public-domain candidates (Strong's
      *Concordance*, Brown–Driver–Briggs, Abbott-Smith, McClintock and
      Strong's *Cyclopaedia*) are listed in SOURCES.md. This is a different
      thing from *Compare side by side* under the features list below, which
      sets authors' and traditions' passages next to each other; the two can
      share the same column layout. It also pairs with the verse sheet's
      lexicon (*Tap a verse to see where the library cites it*).
- [x] ~~**Windows: the Light and Strong blur settings don't work.**~~ Done
      2026-12-11 (PR #143), checked on Windows 11 25H2 (build 26200): Light's
      Aero blur asked for the whole-window tint flag, with which Windows 11
      drops the blur and paints flat grey, so it now sets no tint; Strong's
      Mica was drawing but read as an opaque window, so Strong is Mica Alt,
      which takes more of the wallpaper's colour. Seen
      2026-12-10 on the Theme screen's blur setting: None and Medium behave,
      Light and Strong don't. On Windows the blur slider snaps to four
      system materials (`WindowsBackdrop` in `window_translucency.dart`), so
      this is two of the four failing in `windows/runner/window_backdrop.cpp`,
      which was written without a Windows machine and first tried now. Leads,
      not yet checked: Medium (Acrylic) and Strong (Mica) take the same
      system-backdrop path, so Strong failing points at Mica itself. Mica only
      tints with a heavily blurred wallpaper and never shows the windows
      behind, so it may be drawing but look like nothing through the page.
      Light (Aero) is the only
      setting that uses the older accent-policy blur, which recent Windows 11
      builds may ignore. Note the Windows version and build when testing, and
      if a material can't be made to show, map the stop to one that can rather
      than offering a setting that does nothing.

- [x] **Keep notes, highlights and bookmarks when a work is replaced.**
      Asked for 2026-12-13. PR #155 recovered a highlight or note by its
      quote when a passage changed under the same unit id. It could not
      recover them when a whole work was reloaded under new ids, as
      `tools/refresh_newadvent.py` does for a work whose new parse differs.
      Highlights and notes live in the user database and bookmarks in the
      app's settings, all keyed on `content_units.id`, so everything a reader
      saved on the old copy is left pointing at ids that no longer exist.
      Nothing deletes those entries, but no screen shows them again.

      It can also be worse than a loss. `replace_units` takes its next id
      from `max(id)` *after* deleting the old units, so a work that sat at the
      top of the id range gets its old ids back for different text. A
      highlight's quote no longer matches and it hides, but a note is shown
      by unit, so it would appear beside the wrong passage.
      `check_id_space` reports this as `rewritten` and bumps the id space,
      which makes readers update the app, but the update does nothing for
      their annotations.

      The plan, in both apps:
      1. Whenever a build reassigns ids, have `build_packs.py` write an
         old-to-new unit id map for the affected sources (matched by
         `source_url` and then by unit text, as the refresh tool already
         compares them), and ship it inside the app with the release that
         raises `idSpace`.
      2. On first launch after that update, move each highlight, note and
         bookmark to its new unit id, then let the PR #155 quote search
         settle the offsets inside the new unit. Anything that can't be
         placed stays in the database and is listed in Notes under the work's
         name, rather than shown on the wrong passage or dropped.
      3. Give new units fresh ids above every id ever published (the id
         ledger knows the high-water mark) instead of `max(id)` of what is
         left, so an id never comes back for different text.
      4. A golden fixture shared by Dart and Swift, as for the anchors.

      **Implemented 2026-12-19 (PR #193).** The pack builder prepares the app-bundled
      map against the previous published corpus. Both apps migrate entries
      before the new library opens, then anchor quotes when the passage is
      read. Entries without a safe placement remain available under their
      work in Notes → Unplaced. The shared golden covers skipped releases,
      unmatched quotes, and repeated startup. Renumbering still ships
      with an app release. See the ID-space steps in `RELEASING.md`.

### Features seen elsewhere that Council lacks — added 2026-12-09

Found by looking at other projects in the same space: an open library of
historic Christian books that AI assistants can search, a Reformed reading
app for iPhone, and (later the same day) an AI study and sermon tool built
around three Reformation-era voices. They were used to see what is missing, not as a model. Every
item below is described the way Council would do it, and none of it copies
their wording, design or code. Sources they hold that Council does not are in
SOURCES.md, under *Found by comparison*.

- [ ] **"Is this quote real?"** *In Search since 2026-12-12 and in Ask
      since 2026-12-13 (both apps): a quoted line gets a verdict with the
      source's words, its author, and a note when it was pinned on someone
      else; Ask also answers from the passage that holds it. Still to do: the
      MCP tool.* Paste a quotation and Council says whether it
      is in the library word for word, nearly (a letter or a word different),
      only in part (words left out), or not at all, and names who actually
      wrote it when that is someone other than the person it is usually pinned
      on. Misattributed quotations are everywhere in this field, and a library
      that holds the text is the thing that can settle them. In the app first
      (from Search and from Ask), then as an MCP tool beside the one above.
      *Ask's half is PR #174, a draft as of 2026-12-14.*

- [x] **Say how close each match is.** *Done: Search results are labelled
      Exact or Close since 2026-12-12, and Ask's citations since 2026-12-13
      (both apps, `AskQuoteCheck`).*
      Search results and Ask's citations mark
      a passage as an exact, near or loose match for what was asked, so a
      passage that is merely on the topic is never read as the source of a
      phrase. The coverage notice already says when the library is thin; this
      says how much weight each citation can bear. *Ask's citations are PR
      #174, a draft as of 2026-12-14.*

- [x] **Search that understands old spelling.** *vertue*, *heauen*, *euery*,
      *sinne*. Needed before any early-modern English text goes in (see EEBO in
      SOURCES.md): a reader types modern spelling and finds the old, and the
      text itself is never modernised.
      **Implemented 2026-12-18 (PR #189), both apps:** a shared table of 324 whole-word
      equivalents feeds a disposable spelling index, queries, semantic
      embeddings and search tags. Source text, unit ids and annotation offsets
      stay original; spelling-equivalent quotes are Close. Full corpus checks
      and timings are in `docs/handoff-2026-12-18-old-spelling-search.md`.
      **Merged 2026-12-18 (PR #189), spelling table version 3.** PR 187's
      search hold is cleared; the nine formularies are ready in
      `tools/data/eebo_units.json` (the 1662 Prayer Book, the Homilies, the
      Canons of 1604, Jewel's *Apology*, the Savoy Declaration, the
      Westminster Directory, the Cambridge Platform, Calvin's Genevan
      Catechism, the Standard Confession).
      **Build checked 2026-12-18 (PR #187):** version 3 refreshes
      **1,232 existing vectors in 25 downloadable fragments plus the core**,
      not the version-2 rehearsal's 1,307/27. Full pipeline, audits, all 41
      descriptions and 52 actual fragments checked. New works have 2,804
      complete vectors. Existing bundled core and corpusVersion 16 are kept;
      its generated replacement is staged only. No packs are published.
      **Version 4, merged 2026-12-19 (PR #187):** 54 more old *-ie* forms
      (*magnifie*, *crucifie*, *citie* and others), 378 in all, so *magnify*
      finds the Prayer Book's Benedicite. Against the pre-EEBO corpus,
      1,310 existing vectors change across 25 fragments and the core; ID
      space stays 4.

- [ ] **"My church" scope that follows the family tree.** Tradition scoping
      already exists (`tradition_id IN` in `DatabaseService`). Add the
      lineage: choosing the Church of the Nazarene, say, also takes in the
      Methodist and Holiness bodies it came out of, labelled as forebears
      rather than as the church itself. The lineage belongs in
      `tools/data/traditions.json` next to the taxonomy.

- [ ] **Tap a verse to see where the library cites it.** A sheet on any Bible
      verse: the commentaries on it that are installed, the confessions,
      catechisms and sermons that cite it, and the word's lexicon entry:
      tap an English word to see the Greek or Hebrew under it, its range of
      meaning, and where else the same word stands. Needs a
      scripture-reference index built over the corpus at build time (no such
      index exists yet) and a Strong's-tagged text for the lexicon. The
      commentaries listed in SOURCES.md feed this directly.

- [ ] **Proof texts that open.** Westminster, the 1689, Heidelberg and the
      rest carry Scripture proofs. Make each one a link that opens the verse
      in the reader, and show the proofs in full where the edition prints
      them.

- [ ] **Author pages.** One page per author with dates, tradition, a short
      description written for Council, every work in the library, and a search
      box limited to that author. Library already groups by family; this is
      the other way in.

- [x] **Search one author or one work.** A typed shortcut or a filter chip in
      Search ("Owen: mortification") so a reader can stay inside one voice.
      `EntityRecogniser` already spots titles in questions, so most of the
      parsing is there.
      **Done 2026-12-11** as the control, not the typed shortcut: "Whole
      Library" above Search (and Ask) opens a list of authors and works, and
      a shelf row's menu (long press on Android) searches within that work or
      its author. `LibraryScope` in both apps. The "Owen: …" shortcut is
      still open if wanted.

- [x] **A catechism question on Home.** Beside the daily verse, one question
      a day from a catechism the reader picks (Westminster Shorter,
      Heidelberg, Luther's Small, the Baltimore), with the
      answer one tap away. **Done 2026-12-11** (both apps; Westminster
      Shorter, Heidelberg, Luther's Small, Spurgeon's Puritan and Philaret;
      `tools/build_daily_catechism.py`). The Baltimore No. 2 and the 1662
      Anglican Catechism joined them 2026-12-15.

- [x] **Reading plans.** Through the Bible, through a confession or catechism,
      or through a long work a little a day, with the place kept on Home under
      Continue reading. **Done 2026-12-12** (both apps): the Bible in a year,
      the New Testament in 90 days, the Psalms in a month, or any work at a
      chosen pace; self-paced (a day moves on when marked read, at Home or at
      the end of its last section in the reader). Stored under
      `reading_plans` in both apps. Not yet: plans that weave Old and New
      Testament together each day.
      **Daily reminder done 2026-12-14** (PR 172): a notification at a time
      the reader picks naming the day's portion, which opens it; Settings ▸
      Home or a plan's menu. iPhone, iPad, Mac and Android; Windows and Linux
      still to come. Stopping a plan now asks first.

- [x] **Export notes, highlights and bookmarks.** One readable Markdown file
      of everything the reader has written, marked and kept, until there is
      sync, and after it as a copy of their own. **Done 2026-12-12**: Export
      on the Notes screen and in Settings in every app; the share sheet on
      iPhone, iPad and Android, a Save dialog on the Mac, Windows and Linux.
      Both apps write the same file (`shared/golden/export/`). Import back
      in is not done.

- [ ] **Notes, highlights and bookmarks on every device.** iCloud on Apple, so
      nothing needs an account. Flutter platforms need their own answer.

Added later on 2026-12-09, from the AI study and sermon tool. Council
already holds the primary texts of all three of the voices it is built on
(Luther, Calvin and Wesley; see SOURCES.md), so the gap is in what the app
does with them, not in the library:

- [x] **Ask one author.** Choose an author in Ask (Luther, Calvin, Wesley,
      Owen, Augustine, anyone with works installed) and the answer is built
      only from that author's own words, quoted and cited, with "this author
      does not address it in the library" when that is the truth. The same
      filter as *Search one author or one work* above, carried into Ask.
      Council never writes *as* the author or says what he "would have"
      said: it shows what he did say.
      **Done 2026-12-11**: the same control sits above Ask's composer.
      Retrieval kept to a chosen author or work never falls back to the
      whole library, and when it finds nothing Ask says so ("I couldn't find
      anything in John Calvin for that").

- [ ] **Compare side by side.** Pick two to four authors or traditions and
      a question or a verse, and get one column each, every column made of
      that voice's own cited passages, then a short note on where they agree
      and where they part, each claim tied to a citation in the columns. Ask
      already reserves room for several traditions (`HybridRanker`'s quotas)
      so that comparison is possible; this gives the comparison a shape a
      reader can see at a glance. On a verse, the columns are each author's
      commentary or sermon on that verse, which is where Calvin's
      commentaries, Wesley's *Notes* and Luther's commentaries and postils
      meet (the missing halves are in SOURCES.md).

- [ ] **Start from a verse or a passage.** Type a reference such as
      "Romans 3:28" into Ask or Search and Council opens the verse with what
      the library says about it (the verse sheet above) and lets the reader
      ask about it, the way pinning a passage from the reader already does.
      Pasting a passage of Scripture or of any work finds it and pins it the
      same way.
      **Partly done 2026-12-13** (PR #175): a reference typed into Search
      opens the chapter at the verse, Ask offers to pin it, and a question
      naming a chapter puts it first among the passages. Still to do: the
      verse sheet, pasting a passage, other installed translations.

- [ ] **Bring your own notes.** Paste or import a document of the reader's
      own (class notes, a draft lesson, a sermon) and ask the library about
      it: which passages support it, which qualify it, and which disagree.
      It stays on the device, is never added to the corpus, and is never
      mixed into citations as though it were a source.

- [ ] **Gather into an outline, then export it.** A study board for a
      lesson, talk or sermon: drag passages, notes and Ask answers into an
      ordered outline, keep every citation attached, and export it as
      Markdown, PDF or a Word file to teach from. The app can suggest an
      order for what the reader has gathered, but the writing is the
      reader's: Council does not draft sermons. Today a single note can be
      shared (`ShareLink` on Apple) and nothing exports a set.

- [ ] **Read further, under each answer.** After an Ask answer, list the
      works and chapters its citations came from, with a line on what each
      covers, so the reader can go to the whole argument and not only the
      excerpt. Opens in the reader at the cited place.

Seen and left out, on purpose: answers written in a historical figure's
voice ("in the cadence of Luther"), since a quotation-first library should
not put new words in a dead author's mouth; AI-drafted sermon manuscripts;
group study that needs accounts; and early-access pricing.

Seen and left out, on purpose, from the first two: a private document service sold to churches
and denominations (a different business from a reading app); profiles,
friends and shared counts on the daily verse (needs accounts and moderation,
and Council is private and offline by design); a paid tier. Audiobooks are
covered by Read Aloud (offline text-to-speech, above).

### Found while filming the promo — 2026-12-10

Seen in the native app (main `33c3a0c`) on the iPhone 18 Pro Max Simulator,
iOS 27.2, and the Mac, while capturing footage. Left for later.

Text:

- [x] **Heidelberg Catechism, Question 1 is missing words.** Fixed in
      `ingest_ccel.py`, 2026-12-11. Footnote bodies were dropped by the
      *line*, and a wrapped line of an answer can open with a marker too
      ("[6] but belong unto my faithful Saviour…"), so 56 of the 129 answers
      had lines cut out of the middle. They are now dropped by the paragraph,
      and all 129 answers match the CCEL export word for word. The Lord's Day
      and Part headings no longer trail onto the answer before them ("…for
      such deliverance. The First Part--Of The Misery Of Man Lord's Day 2"),
      nor Dordt's head-of-doctrine titles onto its articles.
- [x] **Spurgeon's *Morning and Evening* carries website leftovers.** Fixed
      in `ingest_reformation.py`: the bracketed "set your browser start page"
      note is dropped (`is_site_note`), and the "[33]Go To Evening Reading"
      link ends a heading instead of being part of it (`NAV_LINK`), so all 731
      readings are titled "Morning, January 1" and so on. No other CCEL work
      changes.
- [x] **Stray spaces before punctuation** in *Confessions* and *On the
      Incarnation* ("in You .", "God ;"). One pass across the corpus found
      375,000, nearly all from one cause: the HTML ingesters replaced every
      tag with a space, and New Advent links almost every noun, so a space
      landed before each comma or stop after a link. `tools/html_text.py` now
      deletes inline tags (keeping a space only where a tag is all that parts
      two words) and closes up the old printers' spaced punctuation. New
      Advent 287,635 → 13, the Summa 80,657 → 0, Philaret 491 → 20. Unit
      boundaries do not move (see `units_from_paragraphs`). Two finds on the
      way: eleven New Advent passages had lost up to a paragraph each to a
      stray "<baptized" in the page, and Philaret's question 288 had been run
      into the answer to 287; both are back.
      **Ships as corpus v19 with release 2026.12.13.** `tools/correct_in_place.py` writes
      the corrected text over the stored units, keeping their ids, so
      highlights, notes and bookmarks stay on their passages, and both apps
      re-find a highlight inside a corrected passage by its quote (PR #155). Tried on a copy of the corpus: 385 sources,
      27,843 units, 86,923 chunks to re-embed. Because settled ids change
      their text, `build_packs.py` bumps the id space to 3, so the packs must
      ship *with* an app release that raises `DatabaseService.idSpace` and
      `CorpusConstants.idSpace` to 3 — not before it.
- [ ] **Wikisource has the same stray spaces, about 3,000** (Menno Simons, *The
      Nestorians and their Rituals*, *De Ecclesia*). Left out of the pass
      above because Wikisource units are cut by length (`split_oversized`), so
      shorter text moves unit boundaries in six works; it needs the same
      legacy-length grouping New Advent got before it can be corrected in
      place.

Search and Ask:

- [x] **Search missed a famous line.** "He was made man that we might be made
      God" did not put *On the Incarnation* on the first screen of results,
      though the line is in §54.
      **Done 2026-12-12** (PR #151): search tries the exact phrase, then the
      words near each other, then any of them, in both apps. Checked on the
      full library on the Mac: Athanasius comes first for this line, as do
      the Shorter Catechism, Heidelberg, Irenaeus, Tertullian and Aquinas
      for theirs.
      Not the stray spaces: the line was intact apart from "God ;", and the
      full-text index ignores punctuation. A ranking question.
- [x] **Ask missed *Confessions* for a close paraphrase.** "What does Augustine
      mean when he says our heart is restless?" did not retrieve it; "Why does
      Augustine say our hearts are restless until they rest in God?" does.
      **Done 2026-12-12** (PR #160), both apps: inside an author's works Ask
      no longer searches for the author's own name, and a fourth ranking
      lifts passages where two of the question's words sit close together.
      *Confessions* I.1 now comes first for five phrasings of the question.
      One golden query got worse: "Romans 8 and the Holy Spirit" no longer
      includes Romans 8, because "Holy Spirit" outweighs the title match.
      That waits on a Bible reference parser (see *Start from a verse*).

Layout on iPhone:

- [x] The "Augustine" suggestion on the empty Search screen hyphenates as
      "Augus-tine".
- [x] The highlight colour dots are hard to see in dark mode.
- [x] After scrolling back from Romans 9 into Romans 8, the reader's title
      still says Romans 9 until you scroll further.
- [x] Long section titles run to six lines under notes and highlights from
      *On the Incarnation*; clamp them to two.
- [x] **Collections had no button on iPhone** (reported 2026-12-20). The
      compact tab bar has room for five tabs and a sixth makes a More tab,
      so Collections was reached only from the foot of the shelf. Done
      2026-12-20 (PR 199): a Collections button at the top left of the
      Library's toolbar in compact width, and ⌘3 or narrowing an iPad opens
      Collections inside the Library.
- [x] **Update and Remove were cramped on collection cards** (reported
      2026-12-21, after 2026.12.21 shipped). Beside the works count on a
      6.1-inch iPhone, "Remove" hyphenated as "Re-move" and
      "Update · 29.7 MB" took three lines. Done 2026-12-21 (PR 204): the
      count and the buttons share a line only when both fit at full width;
      otherwise the buttons move to their own line under the count, at the
      trailing edge, and stack one above the other if even that is too
      narrow. Labels keep to one line. Flutter already moved the buttons
      under the count; its Update and Remove pair now also stacks instead of
      overflowing at large text sizes. The simulator check found the titles
      still cut short ("Upd…", "Rem…"): a `Form` row's label style sets the
      symbol in a wide column that the fit test doesn't count. The action
      buttons now lay out their own symbol and title (`ActionLabelStyle`).

### Rich note editor — added 2026-12-13

Today a note is one plain text field under its passage (Apple:
`NoteEditorView.swift`; Flutter: `note_editor_screen.dart`; stored as the
plain `body` string). Captain wants it full enough for long note-taking
sessions and for planning a sermon or lesson. Both apps; on Apple the
toolbar, menus and AI panel use Liquid Glass.

- [ ] **Formatting, from a toolbar and a right-click menu.** The same
      commands in both places: a formatting bar at the top of the note
      editor (the app's top bar on desktop, above the keyboard on phones) and
      the right-click / long-press menu on selected text.
      - Text: bold, italic, underline, strikethrough, highlight (in the
        reader's highlight colours), inline code, link.
      - Styles: Title, Heading, Subheading, Body.
      - Lists: bulleted (round, square, dash), numbered (1. a. i.),
        checklists, with indent and outdent.
      - Blocks: quote, divider; left, centre and right alignment.
      - Undo and redo, Markdown shortcuts while typing (`**`, `#`, `- `,
        `[ ]`) and the usual keyboard shortcuts (⌘B / Ctrl+B and so on).
      - A "/" menu while typing for headings, lists, a checklist, a passage
        or a template.
      Open question: keep `body` as Markdown (the export is Markdown already,
      and it stays readable anywhere) with small extensions for underline,
      highlight and alignment, or move to a structured format. Markdown is
      the likely answer; settle it before building.
- [ ] **Images and files in a note.** Insert from Photos, Files, the
      clipboard or drag and drop; images show inline, other files as a card
      that opens them. Kept on the device beside the database, carried by the
      export and, later, by sync (*Notes … on every device* above).
- [ ] **Passages inside a note.** Typing a reference such as "John 3:16"
      turns it into a link that opens the passage (the same reference parser
      as *Start from a verse* above). Insert a quoted passage straight from
      Search or the reader, with its citation, styled like the passage at
      the top of a note and never editable as the corpus's words.
- [ ] **AI panel beside the note.** A collapsible panel on the right of the
      editor (a sheet on iPhone) that chats with the reader's chosen model,
      the same backend as Ask, with the note open beside it. Select text in
      the note and attach it to the chat as context. Ready-made actions:
      find cross-references, check whether a quote is real (the checker from
      Search), summarise or outline the note, and find passages that support
      or qualify a paragraph (as in *Bring your own notes* above). Answers
      cite the library like Ask does and go into the note only when the
      reader inserts them.
      Open question: the stance above is that Council does not draft
      sermons. This panel helps the reader with their own writing; how far
      it may write (suggest wording, rewrite a paragraph, draft from an
      outline) is Captain's call before it is built.
- [ ] **Templates.** Start a note from Sermon outline, Exegesis, Lesson
      plan or Study notes, each a set of headings to fill in. Ties into
      *Gather into an outline* above.
- [ ] **Writing comforts.** Word count and reading time (for a sermon's
      length), a distraction-free focus mode, and export of one note to PDF
      or Word as well as Markdown.

### Studies, the car, Siri and a home server — added 2026-12-13

Five ideas from Captain on 2026-12-13. Nothing here is built. On Apple
devices each one uses Liquid Glass where it has any interface of its own.

- [ ] **Bible studies and devotionals you read like any other work.**
      Open-licensed and public-domain studies and daily devotionals, in the
      library as works, so the reader can highlight, take notes, bookmark,
      search, Ask and cite them exactly as they do now. Two things the reader
      does not do today are worth adding with them:
      - **Today's entry.** A dated devotional (Spurgeon's *Morning and
        Evening* is already in the library, *Faith's Checkbook* too) opens at
        today's page, and Home can offer it beside the daily verse and the
        catechism question.
      - **Questions to answer.** Studies that come with questions (see the
        open-licensed sets in SOURCES.md) show each question with room for
        the reader's answer, stored as a note on that passage so it is
        exported and, later, synced like every other note.
      Candidates, what is already in, and the licence of each are in
      SOURCES.md under *Devotionals and Bible studies*. **Decide before
      building:** whether a pack may carry a CC BY-SA licence (the same
      question as the Open Greek and Latin texts), since the best modern
      open studies use it.

- [x] **Bible in a year: check off any day, or follow the calendar.**
      **Done 2026-12-14** (both apps, PR #173): "Every day" lists a plan's
      days with check boxes, ticked in any order (plans store the set of days
      read, `read`, beside the old `done` count); "Go by the date" is an
      option in the plan's menu and the list, with "3 days behind" on Home;
      M'Cheyne's calendar is a Bible plan, four readings a day
      (assets/reading_mcheyne.json, built and checked verse by verse by
      tools/build_mcheyne.py). Going by the date starts from the first unread
      day, not 1 January. As planned:
      - **A list of every day** in the plan, each with its passages and a
        check box, so a day can be ticked or unticked out of order. Today only
        the next day can be marked and only the last one unmarked, because a
        plan stores a count (`done`) rather than which days are read; that
        becomes a set of day numbers, read from the old count when an
        existing plan loads (both apps, same JSON).
      - **By the calendar, as a choice.** Day 1 is 1 January (or the start
        date), so today's reading is the date's reading even after a missed
        day, with "3 days behind" and the missed days one tap away. The
        self-paced plan stays the default.
      - **Old and New Testament each day,** already noted as not done: the
        M'Cheyne calendar (1842, public domain) is the classic one and a good
        first preset for it.

- [ ] **CarPlay: listen in the car.** A CarPlay app that lists the reader's
      readings (today's reading plan portion, Continue reading with where
      they left off, and recently read works) and plays them with the Read
      Aloud voices through the car's speakers, carrying on from the saved
      place. Read Aloud already reports to Now Playing and answers the lock
      screen controls (`ReadAloudPlayer.swift`), which is what CarPlay's
      player uses.
      - **Needs Apple's permission first.** CarPlay apps need a CarPlay
        entitlement that Apple grants on request, per category; this is the
        audio category (`com.apple.developer.carplay-audio`). Request it
        early, since approval is not instant and nothing can be tested on a
        real car before it.
      - Built from CarPlay's own templates (a list of readings, then the Now
        Playing screen), as every CarPlay app must be; no text is shown to
        read while driving. Works with the on-device and system voices with
        no signal; cloud voices only when there is one.
      - Finishing a reading plan's portion by listening offers to mark the
        day read.
      Apple only (CarPlay). Android Auto is the same idea for the Flutter
      app if it is wanted later.

- [ ] **Self-hosted sync: a Council server you run yourself.** A Docker
      container that runs the same sync server as the planned Council Sync
      service, packaged as an Umbrel OS app (an Umbrel app is a
      `docker-compose.yml` plus an `umbrel-app.yml`, offered through a
      community app store or Umbrel's own), so anyone can sync their notes,
      highlights, bookmarks, reading plans and Ask history between their
      devices for free on their own hardware. The apps get a "Sync with my
      own server" choice that takes the server's address.
      - **Keep the sync protocol portable.** Council Sync is planned as a
        Cloudflare Worker with a D1 (SQLite) database, so write the sync
        logic once against plain HTTP and SQL, with the Cloudflare parts in
        a thin layer, and the same code then runs on Node or Bun with
        ordinary SQLite inside the container. One protocol, two homes.
      - Sign-in on a home server is a simple account or token of its own,
        not Sign in with Apple or Google, and reaching it away from home is
        the owner's choice (Umbrel offers Tailscale for that).
      - Same data changes as hosted sync, needed first in both apps: every
        row gets an id, an updated time and a deleted flag, and bookmarks move
        from preferences into the user database.
      - Self-hosting never needs a subscription. It is what the hosted
        Council Sync is for people who would rather not run a server.

- [ ] **Ask Council through Siri and Apple Intelligence.** "Hey Siri, ask
      Council what is the Trinity": Siri passes the question to Council,
      Council answers from its library as Ask does (quoting and citing, and
      saying when the library does not cover it), and Siri reads the answer
      back, with the cited passages shown to open in the app.
      - Built on **App Intents**: an Ask intent with an App Shortcut phrase
        for Siri, Spotlight and the Shortcuts app; passages and works as
        indexed app entities so Apple Intelligence can find them by meaning;
        and an "is this quote real?" intent beside it. Siri's newer ability
        to act in and read from third-party apps through App Intents is
        rolling out in iOS 27.3, so check what it supports when building.
      - The answer comes from whichever backend the reader has chosen
        (on-device model, Council AI, or their own key), so it works
        offline with a downloaded model.
      - **The same tools as the MCP server** (*Council as an MCP server*,
        above): one set of actions (ask, quote and cite, check a quote, open
        a passage) behind both, so the question works the same from Siri and
        from any AI app that speaks MCP. Build the shared layer once.

### Seen in another Bible reading app — added 2026-12-20

From a screenshot of another Bible reading app that Captain shared on
2026-12-20. It was used to see what Council lacks, not as a model: none of
its wording, design or layout is copied. Most of what it showed Council
already has (five highlight colours, the passage action bar, Read Aloud,
font size, going to a reference from Search) or already plans (*Read
translations side by side*, and the verse sheet with its lexicon under
*Tap a verse to see where the library cites it*). These six were missing.
Captain chose all six on 2026-12-20, the streak in its gentle form.

Red letters, cross references and the planned Strong's lexicon all need to
know where each verse starts and ends inside the KJV's chapter units
(`ingest_kjv.py` keeps verse numbers inline), so build that verse map once,
for all three. None of the three changes unit text, so readers' notes and
highlights are untouched.

- [ ] **Words of Jesus in red.** An option in the reader's text settings,
      off by default, that sets the words of Christ in the theme's accent
      (or a red chosen to suit each theme) in the KJV and any other
      translation that marks them. The markup is stored beside the text as
      spans (unit id, start and end in UTF-16, the same offsets annotations
      use), never as markup inside the unit, so search, Ask and anchors see
      the same text as now. Source: the CrossWire KJV module (public domain)
      marks the words of Christ; check its text against Council's KJV
      verse by verse before trusting its offsets, and record it in
      SOURCES.md. Both apps, one golden of spans.

- [ ] **Cross references between verses.** Under a verse (in the verse
      sheet, and in the reader's margin on a wide screen), the verses that
      relate to it, strongest first, each opening in the reader with the
      back step below. Candidate data: OpenBible.info's cross references
      (CC BY; each pair carries a vote count, which gives the order, and
      the attribution goes in About and SOURCES.md) or the Treasury of
      Scripture Knowledge (public domain, no ranking). Shipped as a small
      table in the bundled core or a pack, read by both apps the same way.
      This is Bible to Bible; *Tap a verse to see where the library cites
      it* is library to Bible, and the sheet shows both.

- [ ] **Geneva Bible notes.** The 1560 Geneva Bible's margin notes as a
      commentary on each verse, opening from the verse sheet like the other
      commentaries. **In scope: Captain, 2026-12-20,** "Study aids most
      definitely belong in council as a rule!" (now part of rule 2 in
      SOURCES.md). Still open: the 1560 notes, the fuller 1599 set (Tomson's
      New Testament notes after Beza, Junius on Revelation), or both. Take
      it from an original-spelling witness; EEBO-TCP is the likely route (inferred,
      not checked), and the old-spelling search already handles its
      spelling. Modern "1599 Geneva Bible" editions are in copyright and
      must not be the source. Pairs with the Geneva text itself under
      *More Bible versions* in the ledger.

- [ ] **A verse thread.** While studying, add verses to a running chain
      (John 1:1, then Genesis 1:1, then Proverbs 8:22...) from the passage
      action bar or a cross reference; the chain sits numbered at the top
      of the verse sheet or a side panel, can be reordered or cleared, and
      saves as a note whose passages open in the reader. A small first step
      toward *Gather into an outline, then export it*, using the same note
      passages as *Passages inside a note*.

- [ ] **Back and forward in the reader.** Every jump between passages
      (a cross reference, a thread step, a Search result, a note's passage)
      can be stepped back through and forward again: toolbar buttons and
      ⌘[ / ⌘] on the Mac, the back gesture on iPhone and iPad, the system
      back on Android. Kept for the session only. Matters once cross
      references make jumping common.

- [ ] **A gentle reading streak.** A quiet count of days read in a row (a
      day counts when any reading plan day is marked read or a chapter is
      read to its end), shown small on Home beside the reading plan. Gentle
      means: no reminders or notifications about it, no warning before it
      breaks, no badges, nothing red, and a missed day simply starts the
      count again without comment. Can be hidden in Settings ▸ Home. Stored
      on the device with the reading plans, carried by the export and,
      later, by sync. Both apps.

### Reading heatmap, quote highlight and new notes — added 2026-12-20

Three ideas from Captain on 2026-12-20. Nothing here is built. Both apps
unless an item says otherwise; on Apple devices each one uses Liquid Glass
where it has any interface of its own.

- [ ] **A daily reading heatmap, and a widget for it.** A grid of small
      squares, one per day for the past year, like a contribution calendar:
      empty on a day nothing was read in Council, and shaded in the theme's
      accent, darker the more was read that day. Tap or hover a square for
      the day and what was read ("Romans 5–8 and two questions of the
      Westminster Shorter Catechism, 25 minutes"). It lives on Home, under
      the reading plan, and can be hidden in Settings ▸ Home.
      - **What gets counted.** Today the apps keep only the place in each
        work (`ReadingPositionStore`, `setReadingPosition`) and the recently
        read list, nothing per day. Add one small daily record, kept on the
        device with the reading plans: the date, minutes with a reader open
        and in front (stopping after a few idle minutes, so a reader left
        open overnight is not a long day), the sections or chapters read to
        their end, and the reading plan days marked read. Listening with
        Read Aloud counts as reading. Open question: whether the shade
        follows minutes (the closest to "how much") or sections finished
        (simpler to explain); minutes is the likely answer.
      - **The same record as the streak.** *A gentle reading streak* (above,
        draft PR #196) counts days read in a row. Both read the one daily
        record, and a day that counts for the streak is exactly a day whose
        square is shaded, so the two never disagree. The heatmap is gentle
        in the same way: no reminders about it, no badges, nothing red, and
        an empty square is just empty.
      - **The widget.** On iPhone, iPad and Mac, a WidgetKit widget (small:
        the last few weeks; medium and large: more of the year) that opens
        Council at Home when tapped. It reads the daily record from an App
        Group the app shares with it and refreshes when a reading session
        ends. It must look right in iOS 26's clear and tinted widget styles
        as well as the full-colour one (`widgetRenderingMode`), with the
        accent squares as the accented part. On Android, a home screen
        widget for the Flutter app (Jetpack Glance, or the `home_widget`
        package, with the data written by the app). Windows and Linux have
        no home screen widget, so there it is the Home section only.
      - Private to the device: the record is never sent anywhere, goes into
        the Markdown export as a simple list of dates and minutes, and is
        carried between devices only by sync, later (*Notes … on every
        device* above).

- [ ] **Open the checked quote's source with the quote highlighted.** When
      "Is this quote real?" (above) finds a quotation and the reader opens
      its source from the verdict, in Search or in Ask, the reader scrolls
      to the passage and marks the matched words, not only the section, so
      it is clear at a glance which words were the ones asked about. Both
      apps' checkers already return where the match lies, as UTF-16 offsets
      into the passage (`QuoteMatch.start` / `.end` in `quote_check.dart`
      and `QuoteCheck.swift`); the reader already opens at a unit and marks
      verses (`initialUnitId`, `initialVerses`, `initialFind`), so this
      passes the span through as one more opening option. The mark is
      temporary, a soft accent wash like the verse mark, gone once the
      reader scrolls on or taps; it is never saved as a highlight, so
      nothing changes in the reader's own highlights. For a near or partial
      match it marks the passage's words, not the words the reader typed.
      A shared golden of quote, unit and span keeps the two apps on the same
      words.

- [ ] **Start a note from Notes, and link passages while writing it.**
      Today a note is always made from a passage (the passage action bar in
      the reader). Add a New note button in Notes (the toolbar on Apple, a
      button by the title in Flutter, ⌘N / Ctrl+N on desktop) that opens an
      empty note straight away, ready to type.
      - A note made this way belongs to no passage. Both apps' `notes`
        tables already allow that (`content_unit_id` can be empty), so no
        schema change is needed, but the Notes list, the note editor and the
        Markdown export (`NotesExport.swift`, `notes_export.dart`) all assume
        a passage today and need a place for notes without one: in Notes,
        a group of the reader's own notes above the groups by work.
      - **Link a passage while editing.** A Link passage button in the note
        editor (and in its right-click / long-press menu on selected text)
        opens a small picker over the note: search the library or type a
        reference such as "Romans 8:28", choose the passage, and a link to
        it goes into the note at the cursor or onto the selected words.
        Tapping the link opens the passage in the reader. Links are stored
        by unit id with the quoted text, like annotations, so they survive
        corpus fixes (`AnnotationAnchors`). This is the in-editor half of
        *Passages inside a note* under *Rich note editor* above, which
        covers typed references and inserting quoted passages from Search
        or the reader; build them as one feature with one link format.
