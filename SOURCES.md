# Source roadmap

What Council holds, what it is missing, and where the missing material can
actually be obtained.

The goal is the teachings, writings and conciliar statements of every branch of
Christianity. This document is the map from that goal to specific documents and
specific archives, so that adding a tradition is a matter of executing a plan
rather than starting a search.

## Who is in, and at what granularity

Both questions are settled, and the answers live in
[`tools/data/traditions.json`](tools/data/traditions.json) rather than here, so
that the app and this document cannot disagree about them.

**Who is in: Nicene in substance.** A body is covered if it affirms the
Trinity, the full deity and full humanity of Christ, and the incarnation,
atoning death and bodily resurrection. The test is doctrinal *content*, not
creedal form — which is the part that does the work. Non-creedal groups pass:
the Brethren and the Restorationists decline to recite creeds as a matter of
conviction, and teach what the creeds state. Refusing a creed is not denying
its doctrine, and a test that could not tell those apart would exclude several
traditions this app exists to represent.

**Passing this test is necessary, not sufficient.** Since 2026-12-15 a body
must also be a church by its marks, and the Quakers and the Adventists are
out; see *Captain's rules* below.

What it excludes is not a matter of taste either. The Latter-day Saints,
Jehovah's Witnesses, Oneness Pentecostals, Christadelphians, Christian Science
and the Unitarian bodies each fail on the same clause, and each is recorded in
the taxonomy file next to which one. Note the seam inside Pentecostalism:
Trinitarian Pentecostal bodies are in and Oneness Pentecostalism is out, so
"Pentecostal" is not a single verdict.

Two usable proxies when a body is unclear: whether the historic churches
recognise its baptism (Catholic and Orthodox recognition is a strong signal —
Baptist and Methodist baptisms are recognised, LDS and Jehovah's Witness ones
are not), and the World Council of Churches basis, whose membership test is
explicitly Trinitarian.

**At what granularity: families, about thirty of them.** The structure is
**branch → family → denomination**, and this corpus is being built at the
family level. That is a decision forced by arithmetic rather than preference:
the World Christian Database counts roughly 45,000 denominations, so "all of
them" is not a target, it is a category error. Families are completable — there
are 31 — and denominations are the next tier of work, not this one.

Sources are filed at the family level. Branches are the split-by-split backbone
(431, 451, 1054, 1517), plus a *shared* branch holding scripture, the Fathers
and the councils, which belong to every branch rather than to one.

**Captain's rules for adding works — 2026-12-14.** Set for the library
research below, and the test for anything added from now on:

1. **A tradition counts if it upholds both the Nicene and the Apostles'
   Creed, and is a church by its marks.** The Eastern Orthodox, the Oriental
   Orthodox and the Assyrian Church of the East all count. *Upholds* means
   teaches what the two creeds state, so a body that declines to recite
   creeds but teaches their content is still in: the Brethren and the
   Restorationists. The marks are the ordinances of baptism and the Lord's
   Supper, and the authority of pastors in the church. Settled with Captain
   on 2026-12-15, and two families are out on it:
   - **The Quakers** reject both ordinances and pastoral authority, so they
     are not counted as part of the church.
   - **The Adventists** are out because the movement rests on Ellen G.
     White, whom it receives as a prophet. Captain's judgement is that she
     was a false prophet and the movement heretical on that ground.
   - **The Salvation Army** is out on the same ground as the Quakers: it
     keeps neither baptism nor the Lord's Supper. Nothing of it was in the
     library; its candidate works are struck below.

   Their works are being withdrawn from the library; see *Withdraw the
   Quaker and Adventist collections* in `TODO.md`.
2. **Scope is a tradition's official teaching and its pivotal figures**, not
   general reading: confessions, catechisms, liturgies, councils and
   disciplines, and the few writers a tradition is defined by. This guides
   what is added; it does not remove anything already in.

   **Study aids are in as a rule** — Captain, 2026-12-20: "Study aids most
   definitely belong in council as a rule!" Settled while deciding on the
   Geneva Bible's notes, which are a study aid rather than a church's
   official teaching. A study aid is a work that helps a reader study
   Scripture or the library's own texts: commentaries, study-Bible notes,
   cross-reference sets, concordances, lexicons, Bible dictionaries and
   encyclopedias, and explanations of a creed, confession or catechism.
   A commentary or explanation comes from within a tradition that rule 1
   counts; a reference tool such as a lexicon or concordance is judged on
   its text. Public domain, provenance and primary text (rules 4 and 5)
   apply to them as to everything else. *The wording of what counts is
   this file's reading of Captain's one line, written 2026-12-20; correct
   it here if it is wider or narrower than meant.*
3. **Every included tradition's full canon of scripture.** A book that is
   scripture to any included tradition goes in, even where other traditions
   call it apocryphal.

**A note on each author — Captain, 2026-12-27.** Issue 245 asked for a
description of every author. Captain first approved ten for names that don't
tell a reader who wrote the work, then asked for all of them: "brief
descriptions for all authors. They don't have to be super in depth, but it
should explain simply who the person was and what was
significant/unique/special about them (if applicable)". Groups such as the
Councils and the Liturgies have one too. The texts, and where each was checked,
are in `tools/data/author_descriptions.json`. They are the one exception to
rule 5 in `AGENTS.md` (primary text only), and are shown on the author's page
as Council's, never in the library, Search or Ask.

## Read this first: two constraints that shape everything

**Copyright is a real constraint and this document had been overstating it.**
Audited 2026-08-30, and the audit is recorded here because the error was
systematic rather than incidental: the table below used to date each *movement*
and infer the status of its *documents*. Those are different facts. A body
founded in 1901 can have written its statement of faith in 1916, and 1916 is
public domain.

The rule in the United States is publication plus 95 years, so as of 2026
everything published through **1930** is free. Three corrections follow from
applying it to documents instead of movements:

| | Founded | Defining documents |
|---|---|---|
| Reformed, Lutheran, Anglican | 16th–17th c. | public domain |
| Methodist, Baptist, Quaker | 17th–18th c. | public domain |
| Adventist, Restoration | 19th c. | public domain |
| Holiness (Nazarene, Free Methodist) | 19th–20th c. | **founding documents public domain**, current ones not |
| Pentecostal (Assemblies of God, Foursquare) | 20th c. | **founding documents public domain**, current ones not |
| Post-Vatican II Catholic | 20th c. | **in copyright**, and no route around it |

* **Holiness is not a 20th-century copyright problem.** The Salvation Army's
  eleven doctrines date from 1878 and Booth's *In Darkest England* from 1890;
  the Free Methodist *Doctrines and Discipline* runs from 1860 and its 1915 and
  1923 printings are on archive.org; the Church of the Nazarene's first
  *Manual* is 1908. What is in copyright is each body's *current* edition, and a
  current edition is not a founding document.
* **Pentecostalism is not structurally excluded either.** The Assemblies of God
  *Statement of Fundamental Truths* was adopted in 1916 and the Foursquare
  *Declaration of Faith* in 1923 — both public domain, both the actual
  confessional documents of the two largest Trinitarian Pentecostal bodies. The
  Azusa Street periodical *The Apostolic Faith* ran 1906–1908 and Aimee Semple
  McPherson's *This Is That* is 1923, on archive.org. The line this file used to
  take — that the movement can only ever appear through antecedents — was
  wrong, and it is the one claim here that mattered most, because Pentecostalism
  is the second-largest Christian movement in the world.
* **Post-Vatican II Catholicism is genuinely closed.** The Catechism of the
  Catholic Church and the Vatican II constitutions are © Libreria Editrice
  Vaticana, and no archive changes that. Two of the 23 unsourced entries were
  removed for exactly this reason. What *is* open and entirely absent is the
  pre-1931 magisterium: Vatican I, the Baltimore Catechism (1885), and every
  encyclical through *Casti Connubii* (1930).

**"In copyright" and "no clean transcription" are different problems and had
been getting the same label.** A rights problem has no solution; a transcription
problem has three — find a better archive, corroborate a scan against a second
witness the way `ingest_owen.py` does, or wait for someone to key it. Several
works filed here as copyright-blocked were only ever transcription-blocked, and
one — the Second Helvetic Confession — turned out to be neither. Anything now
recorded as closed says which of the two it is.

**The date is derived, not written down.** `PD_CUTOFF` in
`ingest_reformation.py` used to be the literal `1929`, which was right when it
was written and silently wrong from the following January; by the time of this
audit it was refusing two years of publishing for no reason. It is now
`date.today().year - 95`.

**A whole category is still unexamined: US works published 1929–1963 required
renewal, and most were never renewed.** That covers, among other things, the
English *Rudder* (1957) and the standard English Schleitheim. Renewal is
checkable per title in the Stanford Copyright Renewal Database, which is behind
a bot challenge and cannot be queried from a script here — so it is a manual
lookup, and nothing should be claimed public domain on this basis until someone
does it.

Where a tradition's own materials genuinely cannot be shipped, the honest
options are its **pre-copyright antecedents**, **linking out** rather than
bundling, or **saying the tradition is not covered**. Faking coverage with
summaries is what this project already spent several phases undoing.

**Verification status is recorded, not assumed.** Every archive below is marked
with whether it was actually checked. A list of plausible URLs written from
memory is precisely the kind of unverifiable content this corpus exists to be
free of.

## Where the corpus stands

As of 2026-07-27 (corpus v15):

| tradition | sources | volume | previous build |
|---|---:|---:|---:|
| reformed | 145 | 174.152 M | 176.268 M |
| baptist | 82 | 152.050 M | 142.706 M |
| early-church | 402 | 80.781 M | 80.781 M |
| scripture | 5 | 22.382 M | 22.382 M |
| catholic | 7 | 15.024 M | 15.050 M |
| anglican | 12 | 5.833 M | 5.988 M |
| methodist | 3 | 5.505 M | 5.465 M |
| lutheran | 10 | 2.860 M | 2.894 M |
| ecumenical | 18 | 0.912 M | 0.912 M |
| eastern-orthodox | 3 | 0.575 M | 0.575 M |
| oriental-orthodox | 0 | 0 | 0 |
| pentecostal | 0 | 0 | 0 |

687 sources, 104,115 units, **460.1 M characters**. See Phase 35 in `PLAN.md`.

**Reformed shrank while gaining Owen's 31 works, and that is the good news in
this build.** The previous one shipped 30 M characters of CCEL's own reference
apparatus as if it were text: every export ends with a colophon and a numbered
list resolving each hyperlink to a `file:///ccel/...` path, and a page of that
is long enough to clear any floor expressed in characters. 3,438 units of it
were in the corpus. A second defect in the same family — front-matter skipping
that treated a *closing* index as a reason to discard everything before it —
was silently truncating short works to their tail matter, costing twelve works
outright and reducing five of Charnock's discourses to about an eighth of
themselves. Both are fixed; the net is that Reformed lost more junk than Owen
added.

**The shape of the corpus changed, not just its size.** It was a patristic
library with a confessional appendix — 402 of 446 sources were early-church,
Reformed had seven and Baptist two. A question about assurance or the atonement
could be answered out of Augustine and Chrysostom without one voice from the
tradition that spent four centuries arguing about them. Early-church is now 13%
of the volume rather than 65%, and nothing was removed to make that true.

**Eastern Orthodox is no longer zero.** It was, for exactly one build, after
both its entries were removed as misattributed — one of them filed *Pilgrim's
Progress* as the Philokalia. It now holds Philaret's *Longer Catechism*, the
Confession of Dositheus and the *Book of Needs*. Still the smallest covered
tradition, and still short of a Philokalia, because there is no public-domain
English translation of one.

**Two traditions remain honestly empty**, and are meant to stay that way until
their material can actually be shipped: Oriental Orthodox and Pentecostal. The
second is the structural one — Pentecostalism's defining documents are
20th-century and in copyright, so a corpus built from what is freely
redistributable will under-represent the second-largest Christian movement in
the world. That is a limitation of the app, not a gap to be quietly filled.

Size is not the measure that matters. Ecumenical is 0.2% of the corpus and
holds the acts of all seven ecumenical councils. What changed for Reformed and
Baptist is not that they grew large but that they went from confessional
documents alone to the commentary, preaching and controversy those documents
came out of.

### The second axis: having a work is not holding its text

A tradition can be *covered* and still be wrong, because "we have the City of
God" and "we have 8,259 characters describing the City of God" look identical
in every table above. Coverage is one axis; **completeness** is the other, and
it is invisible to a source count.

Three defects produce it, and they are told apart differently:

| defect | what it looks like | what finds it |
|---|---|---|
| generated filler | plausible prose asserting nothing | `audit_corpus.py` — recursive relative clauses |
| a contents page filed as the work | real prose, right author, right URL, wrong length | `audit_completeness.py` — markers vs sentences, and part counts |
| two works interleaved under one title | genuine text, wrong byline | `source_url` is missing; read the unit titles in order |

Run all three before and after any corpus change. `TODO.md` is the running
ledger of what each has found; work still to do is in GitHub issues.

### A wrong credit in the Ante-Nicene Fathers: Theodotus, 2026-12-28

New Advent 0802, *Excerpts* by "Theodotus", is **Clement of Alexandria's
*Eclogae propheticae***, his *Prophetic Eclogues*. Captain asked for the credit to
be checked and corrected on 2026-12-27.

**It is the same text.** The opening of each of the library's 13 passages was
read beside the Greek in Otto Stählin's edition of Clement (*Clemens
Alexandrinus*, vol. 3, 1909, pp. 137–155; archive.org
`clemensalexandri17clemuoft`). All 13 are there, in the same order and under the
same chapter numbers, I to LXIII. Both break off at the same word of chapter 63
("nor forbearing…", ἀνεξίκακος), where Stählin notes that the Florence manuscript
ends. He adds two short sayings (64 and 65) from other manuscripts, which this
translation doesn't have.

**Whose it is.** It is handed down and catalogued among Clement's works: by
Stählin, by the Perseus catalogue (tlg0555.tlg005), and in the studies read here.
The text itself says "our Pantænus used to say", and Pantaenus taught Clement.

**Who put these notes together is debated,** and the credit doesn't settle it.
Plátová, Černušková and Hušek set out the views in *Studia theologica* 23/2 (2021),
pp. 49–61. Pierre Nautin argued in 1976 that a later copyist excerpted them from
lost works of Clement; Le Boulluec and Osborn accepted that with reservations.
Others, and the authors themselves, take them for Clement's own working notes. On
either view the notes also hand on what older teachers said, so not every opinion in
them is Clement's.

**Against Clement** stands the notice of 1886 that the Ante-Nicene Fathers prints
before it. It doubted him, thought of a Montanist, and could not say which of
three or four men named Theodotus was meant. A survey of the Alexandrian teachers
in *Verbum et Ecclesia* (article 1766) lists the work as Clement's, but in passing
calls the "Extracts from the Prophets" probably by Theodotus. It gives no reason.

**Where the name came from** is an inference. The Ante-Nicene Fathers heads this
text "Excerpts of Theodotus; or, Selections from the Prophetic Scriptures". The
*Excerpts of Theodotus* properly so called are another work, passages from the
Valentinian Theodotus with Clement's comments, which stands just before this one in
the Florence manuscript. That other work is not in the library.

The title, *Excerpts (Eclogues)*, keeps the word by which readers know it and find
it, and adds the name modern writers use, without "Prophetic" (Captain,
2026-12-28). Ask can take two telling words of a title and its author as naming a
work, if one is rare among titles, and *prophetic* is in no other title. "Did the church at Alexandria accept
prophetic books?" would have been answered out of these 13 passages alone.
*Selections from the Prophetic Scriptures* has the same fault. The price is that a
Library search for "prophetic" doesn't list it. The correction is in
`tools/data/newadvent_credits.json`.

## Archives

Checked on 2026-07-22 by request:

| archive | status | holds |
|---|---|---|
| newadvent.org/fathers | **200** | Ante-Nicene and Nicene fathers (already ingested) |
| ccel.org | **200** | Confessions, catechisms, Reformation and Puritan works |
| gutenberg.org | **200** | Wide, uneven; strongest on English-language classics |
| archive.org | **200** | Scanned conciliar and denominational material; OCR quality varies |
| documentacatholicaomnia.eu | **200** | Latin patristic and magisterial texts |
| vatican.va/archive | **200** | Councils and encyclicals — **mostly not redistributable** |
| orthodoxebooks.org | **200** | Orthodox texts; licence must be checked per item |
| newadvent.org/summa | **200** | Aquinas in English — **checked for real text, not an index** |

Checked and **not usable**:

| archive | status | note |
|---|---|---|
| quod.lib.umich.edu (EEBO) | 403 | Institutional access required. **Out of date as a verdict on EEBO-TCP's texts**, which are now open; see *Candidate sources* below |
| gameo.org (Mennonite encyclopedia) | 403 | Blocks automated access; approach for permission |
| anglican.net | no response | Dead or blocking |
| wesley.nnu.edu | live again 2026-12-17 | Same e-text as CCEL's Notes, with cross-reference chapter numbers cut and "All Rights Reserved". **CCEL stays the source** — see the Methodist section |

**Rights are verified per work, not per archive.** CCEL declares
`Rights: Public Domain` in each text export's header, and checking it per file
is what caught its Westminster Confession edition, which declares nothing —
and which turned out to have a second, worse problem besides: its paragraph
numbering is taken from *The Constitution of the Presbyterian Church (U.S.A.)*,
a modern denominational publication, and it prints the PCUS and UPCUSA
recensions in parallel with the variants inline.

**Most CCEL exports have no `Rights:` line at all**, which the Reformation
ingest of 2026-07-26 discovered at scale: the field is present for Calvin and
Matthew Henry and absent for Spurgeon, Owen, Edwards and Bunyan. Refusing
everything unstated would have dropped most of the Puritans; accepting
everything unstated is how in-copyright text acquires a public-domain label.
The rule `ingest_reformation.py` settled on, and records against every source
it creates:

1. **CCEL states public domain** — taken at face value.
2. **Otherwise, publication date** — the work is in the author's own English,
   so no translator's copyright can attach, *and* the author died before 1929.

Under (2) only, a declared modern print basis refuses the work: Owen died in
1683, but his *Mortification of Sin* is set from a Banner of Truth printing of
1967, and a modern edition can carry modern editorial matter. Under (1) it does
not, because an explicit clearance outranks an inference drawn from a date the
archive can see as well as we can.

3. **Or corroboration against the printing it claims to descend from** — added
   2026-07-27, and the only way past rule (2). A modern print basis makes a work
   *unproven*, not proven modern, and the difference is measurable: Banner of
   Truth's Owen is a facsimile of William H. Goold's edition of 1850-55, which
   is on archive.org as page scans. `ingest_owen.py` scores each transcription's
   word pairs against those scans and admits it only on a match. All 31 works
   scored 87-98% against the volume that holds them, where Calvin's *Institutes*
   measured the same way scores 33% and Owen's *own other works* score in the
   forties — so the test separates "this is that printing" from "this is the
   same author", which is the confusion that would otherwise let something
   through. The rights line on each source records the score.

   The same route settled the *Treasury of David*, which was a text problem
   rather than a rights one: CCEL serves it only as page images, so it comes
   instead from Ted Hildebrandt's 2007 digitisation for Gordon College, with
   every one of the 150 psalms scored against the Victorian printings (median
   97%, lowest 91%). The negative control there is Calvin *on the Psalms* —
   same genre, same verses, same book — at 33%.

   This is the same two-witness standard `ingest_orthodox.py` already used, and
   the rule it generalises to is: a clean transcription may stand in for a
   printing whenever it can be shown to *be* that printing, and not otherwise.

The consequence worth stating plainly: **translated works whose export states
no rights are refused**, because a translation made in 1950 is in copyright
however old its original. Luther's *Bondage of the Will* is the notable
casualty — CCEL credits no translator and states nothing.

**Wikisource states its terms per page, and the terms differ per page.** The
1689 Baptist confession's page declares `{{no source}}` and had to be
corroborated against a second edition; the 1690 Westminster page carries
`{{PD-UKGov}}` and needed no such thing. Reading the banner is the check.

## Verified specific texts

Confirmed present on Project Gutenberg with an ID:

| work | tradition | Gutenberg |
|---|---|---|
| The Pilgrim's Progress — Bunyan | Baptist | 131 |
| The Imitation of Christ — à Kempis | Catholic | 1653 |
| Institutes of the Christian Religion — Calvin | Reformed | 45001 |
| Selected Sermons — Jonathan Edwards | Reformed | 34632 |
| The Journal — John Woolman | Quaker | 37311 |
| No Cross, No Crown — William Penn | Quaker | 44895 |
| The Great Controversy — Ellen White | Adventist | 25833 |
| The Book of Common Prayer (1662) | Anglican | **Not on Gutenberg, and 29622 is not it.** This row has been wrong twice: first "(ingested)" when the database had no such source, then "confirmed present on Gutenberg" when 29622 is the *Scottish* Prayer Book of 1912 — author "Episcopal Church in Scotland", and the string "1662" appears nowhere in the file. Checked 2026-07-27. See `TODO.md` for the routes tried |
| The Book of Common Prayer — Scottish, 1912 | Anglican | 29622, cached. Public domain on date and genuinely Anglican, worth ingesting *as the Scottish book*. Mostly lectionary and psalter tables, which need separating from the liturgy first |

## The plan, in priority order

Priority weighs three things: how central the tradition is to the app's
purpose, whether its texts can actually be shipped, and how large the gap is.

### 1. Baptist — done, and now the second-largest tradition in the corpus

**Closed.** The heading here used to read "a defined tradition with nothing in
it", which was true when it was written and has been false since July: Baptist
is 82 sources and 98 MB, behind only Reformed. Kept because the sequence below
is the record of how it was closed, and the edition comparison in it is the
part worth re-reading.

The database had a `baptist` row and zero sources, while Baptists are among the
largest Protestant families in the world.

- [x] **Second London Baptist Confession (1689)** — done, 2026-07-22. 32
  chapters, 160 paragraphs, 0.083 M chars. `tools/ingest_baptist.py`.

  Four editions were examined and three rejected, which is the part worth
  keeping:

  | edition | verdict |
  |---|---|
  | Internet Archive `confeo00phil`, 1765 Philadelphia printing | **OCR destroyed.** Long-s read as `f`: `Chrift` ×48, `Christ` ×0 |
  | `founders.org` | **Wrong text.** The confession *in Modern English* — a paraphrase Founders Press sells |
  | `ccel.org` | has no edition of it |
  | Wikisource | clean original wording, all 32 chapters — but its own first line is `{{no source}}` |

  Wikisource's text is right and its provenance is not stated, so **every
  paragraph is verified against a second, independent edition that does state
  its terms**: Chapel Library's 2016 typesetting, whose notice reads *"©
  Copyright 2016 Chapel Library: compilation, annotations. Original texts are
  in the public domain."* Their compilation is theirs; the 1689 text is not.
  Two independent transcriptions agreeing is a stronger claim than one
  asserting an edition.

  The verification earned its keep twice. It caught the last chapter running
  past its own end and swallowing the closing list of signatories into the
  paragraph on the last judgment — well-formed prose that no structural check
  would question. And it forced the metric to be right: the first attempt
  matched word *order*, which failed a paragraph whose every word was present
  because Chapel prints a running header across the middle of it. The gate is
  vocabulary, because vocabulary is what the two real risks move — destroyed
  OCR and modernisation both collapse it.

- [x] **First London Baptist Confession (1644)** — done, 2026-07-26. 53
  articles, 0.032 M chars. `tools/ingest_first_london.py`.

  Shipping the 1689 without the 1644 reads as though Baptists began in 1689.
  They did not: 1644 is the founding document of the Particular Baptists,
  written while they were being prosecuted for it, and it says two things the
  1689 does not put as sharply — baptism *by dipping* stated outright in
  article XL, and the church's independence of the magistrate in article
  XLVIII, which is the reason the confession exists.

  Text from **reformedreader.org**, the 1644 first edition in its original
  article order, bracketing the later impressions' additions. Corroborated
  against **Underhill's *Confessions of Faith*, Hanserd Knollys Society,
  1854**, on archive.org.

  **What that corroboration is worth, stated rather than implied.** Underhill
  prints the *1646 second impression*, "corrected and enlarged", so it is not a
  second transcription of the same words and no word-identity check against it
  would mean anything — article I was rewritten wholesale between the two. What
  it does settle is every way a confession found on the open web actually goes
  wrong: it fixes the article count and order, proves this is the whole
  document rather than an abridgement, and its 17th-century vocabulary proves
  the text has not been quietly modernised into a paraphrase. Measured across
  the 53 articles the vocabulary overlap is 93% median, 71% lowest; the gate is
  set to what that supports and no higher.

  Two numbering defects are **asserted rather than tolerated**: the 1644
  printing sets the 36th article as XXVI and the last as LII when the preceding
  article is already LII. Both are in Underhill; reformedreader marks the
  second `[sic]`. A page that has been silently re-edited now fails the
  ingester instead of shipping.

  Wikisource has no 1644 page, `the1689.com` and `baptiststudiesonline.com` did
  not respond, and `spurgeon.org/creeds/bc1644.htm` — which reformedreader's
  own footnote anchors still point at — is 404.

- [x] **Spurgeon** — done. The sermons (63 volumes) came from CCEL on
  2026-07-26; *The Treasury of David* on 2026-07-27, and separately, because
  CCEL has that one only as page images. Its six "text" exports are runs of
  `Image of page 73` around four thousand words of front matter — enough to
  clear every floor while containing none of the commentary, which is why
  `ingest_reformation.py` grew a gate counting placeholders per thousand
  characters.

  The text comes instead from Ted Hildebrandt's 2007 digitisation for Gordon
  College Biblical eLearning, which is a real text layer rather than OCR, drawn
  with permission from Phil Johnson's Spurgeon Archive transcription. All 150
  psalms, cut by Spurgeon's own divisions: the exposition, the collected
  explanatory notes and quaint sayings, and the hints to the village preacher.

  **Two other sources were rejected.** sacred-texts.com has the whole work in
  clean per-psalm HTML and its robots.txt sets `Content-Signal: ai-train=no,
  use=reference` — an express reservation against this use — behind a challenge
  that would have to be circumvented to read at all. An anonymous HTML
  transcription on archive.org is complete in structure but missing psalms 4,
  10, 11, 17-20, 22-24 and the whole of 119: 139 of 150, absent the two psalms
  most likely to be looked up.

  Corroborated psalm by psalm against archive.org's scans of the 1868-85
  printings, median 97% and lowest 91%, with Calvin *on the Psalms* as the
  negative control at 33% — the same genre expounding the same verses of the
  same book, which is the hardest case available and the one that shows the
  measure is reading the text rather than the subject.
- **New Hampshire Confession (1833)** (added 2026-12-14, `tools/ingest_schaff_more.py`, waiting on the next corpus build); **Philadelphia Confession (1742)**.
- **Bunyan** — *Pilgrim's Progress* (131) and *Grace Abounding*.
- **John Gill**, *Body of Divinity*; **Andrew Fuller**.

### 2. Methodist and Wesleyan — placeholders replaced, both standards built

**Closed once loaded.** The two placeholder entries are gone, replaced by
Wesley's *Sermons on Several Occasions*, Whitefield and Adam Clarke. Wesley's
*Notes on the New Testament*, the other half of the doctrinal standard, was
built on 2026-12-17 (below) and joins the corpus at the next build; the pack
description names it from then on.

- [x] **Wesley's sermons** — done, 2026-07-22. Not the 44 Standard Sermons but
  all **141** of *Sermons on Several Occasions* (1771), 3.59 M chars, from
  CCEL, which declares `Rights: Public Domain` in the export's own header. The
  edition states its own standing on its title page: *"to which reference is
  made in the trust-deeds of the Methodist Chapels, as constituting, with Mr.
  Wesley's notes on the New Testament, the standard doctrines of the Methodist
  connexion."* The 44 are the subset the trust-deeds bind and are its opening
  run — Sermon 1 is *Salvation by Faith*, Standard Sermon 1 — so taking the
  whole collection costs nothing and avoids this project deciding which of a
  man's sermons count.

  Needed no corroborating second edition, unlike the Baptist confession: the
  defect there was Wikisource stating neither rights nor base edition, and
  CCEL states both. `tools/ingest_wesley.py`.

  This replaced a legacy stub — "Wesleys Standard Sermons", 6 units, no author,
  no URL — and doing so exposed that the loader only displaced stale entries
  matching the **new** source's exact title. A real edition rarely shares a
  title with the paraphrase filed in its place, so the two would have coexisted
  and the corpus would have gained a second Wesley. Ingesters now name what
  they supersede.

- [x] **Explanatory Notes upon the New Testament** (1755) — built
  2026-12-17, `tools/ingest_wesley_notes.py` →
  `tools/data/wesley_notes_units.json`, 349 units, 1.75 M chars: the preface,
  each book's introduction and outline, and all 260 chapters, a chapter over
  9,000 characters split into even parts. From CCEL's `wesley/notes`
  (`Rights: Public Domain` in the export's header), which holds the whole
  Bible; only the New Testament half is taken, cut at the Old Testament's
  title page. The transcription gives the notes without Wesley's revised
  translation of the text, and the source row says so.

  Loaded into the full corpus and built into the Methodist fragment on
  2026-12-18: 349 units, 1,650 chunks and vectors, with every existing corpus
  row unchanged and id space still 4. The release files are prepared, not
  published; see `docs/handoff-2026-12-17-wesley-notes.md`.

  Corroborated chapter by chapter against archive.org's OCR of three printings
  (Eaton & Mains, New York; Cordeux, London, 1813; Lane & Tippett, New York,
  1846) by word-triple containment: lowest section 0.73, median 0.89. The
  controls are Wesley's own Old Testament notes and his Sermons, highest 0.41.
  Word *pairs* did not separate them against witnesses this large (the Old
  Testament control scored 0.61 on pairs). Five places where CCEL lost words
  are restored (Matthew's outline, Matthew 12:30, Acts' outline, 1 John 4:21,
  Revelation 2:2), each checked against the printed editions by the ingester.
  Other slips stay ("Gnornon" for Bengel's *Gnomon*; "truth!Have"), and the
  chronological tables in Revelation 13 and at the end of Revelation 22 are
  flattened into running text, as CCEL has them.

  wesley.nnu.edu is back (2026-12-17) and was compared in full: it is the
  same e-text (Sulu Kelley and Bill Brown's), with the chapter numbers cut out
  of Wesley's cross-references and its pages marked "All Rights Reserved".
  The printed editions sided with CCEL 811 times to 224 over three books, so
  CCEL stays the source; the Wesley Center copy only showed where CCEL had
  dropped words.

  **The replacement for the dead Wesley Center archive is CCEL**, whose Wesley
  shelf was enumerated on 2026-07-22 rather than guessed at:

  | path | work | status |
  |---|---|---|
  | `/ccel/wesley/sermons` | Sermons on Several Occasions | **ingested** |
  | `/ccel/wesley/notes` | Explanatory Notes upon the New Testament | **built**, New Testament half |
  | `/ccel/wesley/journal` | The Journal | |
  | `/ccel/wesley/perfection` | A Plain Account of Christian Perfection | |
  | `/ccel/wesley/hymn` | Hymns | |
  | `/ccel/wesley/works` | Collected works | overlaps the above; check before use |

  Note that `perfection` is *A Plain Account of Christian Perfection*, a
  different work from the unprovenanced stub already in the corpus, which is
  *A Plain Account of the People Called Methodists*. Ingesting one will not
  replace the other, and assuming it would is how a corpus ends up with a
  paraphrase sitting quietly beside a real edition.
- **Wesley's Journal**; **Charles Wesley's hymns**, which carry as much
  Methodist doctrine as the prose.
- **John Fletcher**, *Checks to Antinomianism*.
- 67 Gutenberg hits for "wesley" need filtering — most are not John Wesley.

### 3. Eastern Orthodox — from 0.004 M characters to 0.575 M, and still the
thinnest major tradition

**Partly closed and still the weakest thing in the corpus.** Three documents —
Philaret's *Longer Catechism*, the Confession of Dositheus and the *Book of
Needs* — against 147 Reformed sources. The copyright audit of 2026-08-30 located
Brightman's *Liturgies Eastern and Western* (1896) and Mogila's *Orthodox
Confession* (Shann, 1898) as the next two, and both are queued in `TODO.md`.

- **The Philokalia** — the current entry is an unsourced abridgement.
  Translation rights need care: the standard English translation is modern and
  in copyright.
- **John of Damascus**, *An Exact Exposition of the Orthodox Faith* — already on
  New Advent, so this is an ingestion task, not a hunt.
- **The Longer Catechism of Philaret** (1830); **the Confession of Dositheus**
  (1672).
- Palamas and the hesychast corpus — mostly modern translations, mostly
  restricted.

### 4. Anabaptist, Mennonite, Quaker — mostly done, 2026-08-02

- [x] **Quaker** — done. Barclay's *Apology*, both volumes of Fox's *Journal*,
  Penn's *No Cross, No Crown*, Woolman's *Journal*, Sewel's *History*.
  **Out of scope since 2026-12-15** (*Captain's rules*, rule 1), and being
  withdrawn.
- [x] **Martyrs Mirror** — done. van Braght, and currently the whole of the
  Anabaptist tradition.
- [x] **Menno Simons** — **found and ingested 2026-08-30**, eight of the nine. English
  Wikisource carries nine works under *The Complete Works of Menno Simons/*,
  1.04 M characters of rendered text, including *The True Christian Faith* and
  the *Reply to Gellius Faber*. Not the whole Funk edition, but it is the
  tradition's systematics, which it has never had.
- [x] **Dordrecht Confession (1632)** — **found and ingested 2026-08-30.**
  Wikisource, *Dordrecht Confession of Faith*, 29,459 characters, complete.
- **Schleitheim Confession (1527)** ([#280](https://github.com/SpencerSmithSite/council/issues/280)) — still not found on 2026-08-30. Gutenberg and
  Wikisource both return nothing under *Schleitheim*, *Brotherly Union* or
  *seven articles*. See `TODO.md`.

### 5. Anglican beyond the Articles

The missing English formularies were the main gap after the Thirty-Nine
Articles were properly sourced. The EEBO-TCP build below now addresses them.

- **Book of Common Prayer 1662** — the liturgy is built from EEBO-TCP in
  draft PR #187, pending publication. See EEBO-TCP under *Candidate sources*.
- **Hooker**, *Of the Laws of Ecclesiastical Polity*.
- **The Homilies** (1547, 1571) — referenced by Article 35 and previously
  absent. Built from EEBO-TCP in draft PR #187, pending publication. See
  EEBO-TCP under *Candidate sources*.
- **Newman**, *Apologia* and the Tracts.

### 6. Reformed — finish what is started

- [x] **Westminster Confession of Faith** — done, 2026-07-22. 33 chapters,
  172 paragraphs, 0.065 M chars, replacing a 13-unit 4,157-character paraphrase
  that had been sitting under the name of the most important Reformed document
  in the corpus. `tools/ingest_westminster.py`.

  Four editions examined, three rejected:

  | edition | verdict |
  |---|---|
  | CCEL `anonymous/westminster3` | PCUS and UPCUSA recensions interleaved with variants inline; declares no rights; numbering taken from a modern PCUSA publication |
  | Wikisource, *Humble Advice* (1647) | Scan-backed and proofread — the best provenance available — but **9 of 33 chapters exist**. Its `{{incomplete}}` banner was checked, not believed |
  | Wikisource, Carruthers 1946 | container page, no subpages, nothing there |
  | Wikisource, **Ratification Act 1690** | complete, tagged `{{PD-UKGov}}`, still the subordinate standard of the Church of Scotland |

  **The cost is orthography.** The 1690 text is the parliamentary record, so it
  is seventeenth-century spelling and almost unpunctuated — seven commas in
  seventy-five thousand characters, "Gods eternall Decree", "Christs sake". That
  is a real cost to reading it and it is accepted rather than hidden, because
  the alternative on offer was a paraphrase wearing the document's name. An
  authentic text with awkward spelling beats a fluent text that is not the
  document. Worth revisiting if a complete, punctuated, clearly-licensed edition
  appears — the 1647 Wikisource transcription would be ideal if it is ever
  finished.

  **A punctuated edition was looked for afterwards and not found.** CCEL has
  no other Westminster file (`westminster`, `4`, `5` all 404); Gutenberg has
  none; and archive.org's most promising hit, `westminsterconf00unknuoft`,
  is titled *The Westminster Confession of Faith*, has clean punctuated OCR
  with no long-s damage — and does not contain the confession. It is
  Macpherson's 1881 *commentary*, "with Introduction and Notes", scanned from
  a 1958 impression. The phrase "Of the Holy Scripture" appears in it zero
  times. Checking that before parsing is the only reason it was caught; it is
  the third time in this corpus a title has promised a text and delivered
  something else.

  Verified by asserting the **paragraph count of every chapter** against the
  original, not merely the chapter count. The transcription numbers some
  paragraphs in bold and some as bare digits, and numbers the opening paragraph
  of some chapters and not others; matching one form silently absorbed 1.5 and
  1.8 into their neighbours. Chapter 31 having five paragraphs rather than four
  is what distinguishes the original from the American revision of 1788.

  **The punctuated text was found on 2026-12-28, with its proofs.** Schaff's
  *Creeds of Christendom*, volume III, reprints the second edition of 1647,
  "with the Quotations and Texts of Scripture annexed", spelling and stops
  modernised. CCEL's XML of it is marked Public Domain and keeps the English and
  the Latin in separate cells, which its plain text does not.
  `tools/ingest_westminster_1647.py`: 172 sections, 1,582 citations, every one
  to a verse that exists. It is a work of its own, *The Westminster Confession
  with Proofs*, beside the 1690 text and not in its place, so that notes on that
  one stay where they are (Captain, 2026-12-28). The American revision and its
  proofs, which Schaff prints in brackets, are left out. Thirteen of his citations
  are misprints; twelve are corrected from the Edinburgh edition of 1855 and one
  ("1 James") on its face. All are listed in the ingester. The proofs of one clause
  of 9.2 hang on the Latin alone in CCEL's file, and are taken from there. Four that
  look odd are in both books and stay as printed: Job 34:10 at 5.3, Psalm 77:1-10, 12
  at 5.5, Genesis 17:7, 9 at 28.4 and 1 Corinthians 10:6 at 29.4. Where the two
  editions differ and both make sense, Schaff's is kept. The Church of Scotland's
  prints a verse more at 1.6, 1.9, 8.4, 21.6, 22.6 and 27.1, and another at 30.1 and
  32.3. It leaves out one that Schaff's ranges take in at 6.2, 7.6, 16.7, 20.2, 20.4,
  21.8, 23.3 and 29.3.
- [x] **The Westminster catechisms' Scripture proofs** — found 2026-12-28. CCEL's
  texts of the two catechisms leave the proofs out, and no typed copy of them
  with clear terms was found. They are read from the Church of Scotland's
  printed editions, scanned at archive.org: Edinburgh 1855
  (`confessionoffait0000scot` and `confessionoffait00chur_0`), with 1827 and
  1860 beside it. The books quote each verse in full, so a reference the scan
  has blurred can be told from its words. `tools/data/westminster_proofs.json`
  holds the lists: 398 citations in the Shorter, 2,340 in the Larger.
  `tools/ingest_westminster_proofs.py check` holds them, and the Confession's, to the
  scans again, by the question numbers printed beside the proofs: each verse has to
  stand under its own question, and none printed there may be missing. (The first
  check, of 2026-12-28, looked only at the order, and let a proof pass under the
  question beside its own. This one found Genesis 3:17 under Shorter 15, which is
  Genesis 2:17 under 16.) 23 passages of 5,775 are settled by eye, with what the page
  says written beside each. Where the
  editions differ, 1855 is followed. Shorter 8 and Larger 100 and 188 have none
  in print.
- [x] **The Heidelberg Catechism's proofs** — 2026-12-28. CCEL's text always had
  them, as footnotes, and `ingest_ccel.py` dropped them. 1,107 citations under
  124 of the 129 answers. Each was read beside its verse on 2026-12-29. Four were
  misprints, two of them verses that don't exist; they are corrected from the Dutch
  church book of 1898 (`deberijmdepsalme00gere`), which prints the same proofs. Eight
  more, in the Psalms and at 2 Corinthians 13, kept the numbers of the Bibles of the
  Continent, one verse on from the King James Version's, which the rest of the list
  goes by. They are given the King James numbers. All are listed in the ingester.
- [x] **Scots Confession (1560)** — done, 2026-07-23. 25 chapters, 0.041 M
  chars, replacing a 6-unit 1,882-character stub. `tools/ingest_scots.py`.
  Text from Wikisource (declared `{{PD-old}}` — public domain by age, which for
  a 1560 document is beyond question), with each chapter verified against
  creeds.net's independent transcription. The preface is deliberately omitted:
  it is a non-doctrinal salutation that neither creeds.net nor Schaff carries in
  this rendering, so it could not be corroborated, and the corpus does not ship
  what it cannot check.
- [x] **Second Helvetic (1566)** — **done 2026-08-30**, `tools/ingest_schaff.py`.
  30 chapters, 185 K characters, public domain.

  This entry was wrong, and the sentence that made it wrong was *"Schaff's
  Creeds of Christendom has the confession only in the Latin original."* It has
  the Latin in the body of vol. III and an **English version as an appendix**,
  which Schaff added in the third edition for the stated reason that the
  volumes had begun to be sold separately — so a reader of vol. III alone could
  no longer be referred to the summary in vol. I. The rest of the entry stands:
  the 1966 Cochrane translation on `ccel.org/creeds/helvetic.htm` is © West-
  minster Press and is still not usable.

  The generalisation worth keeping is about editions rather than about this
  document. "Schaff has it in Latin" was true of the edition someone looked at
  and false of the one CCEL serves, and nothing in the note recorded which had
  been checked. A rights or language verdict needs the edition attached to it.
- [x] **Calvin's *Institutes*** — done, 2026-07-26, with 45 volumes of his
  commentaries. `tools/ingest_reformation.py`.
- [x] **Owen** — done, 2026-07-27. All 31 works, from Goold's edition of
  1850-55. `tools/ingest_owen.py`.
- **Turretin**, **Bavinck** (Dutch, translations vary in status).

### 7. Restoration and Adventist — half done, 2026-08-30

Unusual among the newer movements in that their founding documents predate
copyright. Both were recorded here as blocked on a schema decision rather than
on a text; the taxonomy settled the rows, and one of the two was ingested the
same day.

- **Adventist — out of scope since 2026-12-15** (*Captain's rules*, rule 1),
  and being withdrawn. Kept as the record of how it came in.
- **Adventist — done.** Ellen G. White, five works, from CCEL rather than the
  Gutenberg route this section used to name. That is the correction worth
  keeping: Gutenberg has two of her books, CCEL has five, and the entry here
  pointed at the smaller archive because it was the one that had been searched.
  `tools/ingest_adventist_holiness.py`.
- **Alexander Campbell**, *The Christian System* — not on Gutenberg or CCEL
  (the `campbell` author page there is J. M. Campbell, a Scot), and **not on
  Wikisource either, despite a page with exactly that title**.

  That page is an essay by **Arthur Schopenhauer**, translated by Thomas Bailey
  Saunders, from *Studies in Pessimism*. It was very nearly ingested as Campbell
  on 2026-08-30: it fetched cleanly, declared a valid public-domain licence,
  cleared both size floors and the transcription-quality gate, and parsed into
  three tidy units of nineteenth-century prose about religion and reason. It was
  caught by a human reading one sentence of it.

  **A title match is not identification.** `ingest_wikisource.py` now reads the
  author out of Wikisource's own header template and refuses any work the
  archive does not corroborate. Three archives, none of them holding the
  Restoration movement's systematic statement — this entry was right the first
  time, and the attempt to overturn it on the strength of a title was not.
- **Thomas Campbell**, *Declaration and Address of the Christian Association of
  Washington* (1809) — **ingested 2026-08-30**, 22 units, 160,942 characters,
  with both caveats recorded on the source rather than resolved: Wikisource tags
  the transcription **not backed by a scanned copy**, so nobody has proofread it
  against a page image, and the page carries **no headings at all** — the
  Declaration, the Address, the thirteen Propositions and the Appendix run
  together, so its unit boundaries are inferred from the prose rather than read
  off the document. Ingested with the *Last Will and Testament of the
  Springfield Presbytery* (1804), which opens the Restorationist family.

### 8. Pentecostal and Holiness — one of them answered

**Holiness — done 2026-08-30, as antecedents.** This section's own framing
turned out to be the right one and is now what shipped: the family is
represented by the teaching its denominations came out of, because the
denominations themselves are twentieth-century and in copyright. Wesley's *A
Plain Account of Christian Perfection* carries the doctrine, Finney six works
and Hannah Whitall Smith three carry it into the nineteenth century, and Thomas
Upham — Phoebe Palmer's colleague — carries the Fénelon and Guyon strand that
came with it. Palmer herself has a CCEL author page with no works on it, and
**William Booth has no CCEL page at all**, so the Salvation Army is still
unrepresented — and since 2026-12-15 stays so: it is out of scope (*Captain's
rules*). The pack description states the gap rather than implying
coverage.

**Pentecostal opened 2026-08-30**, and working it settled what the audit could
only assert. The rights were never the problem; the transcription always was.

- **Ingested**: the *Discipline of the Pentecostal Holiness Church* (1917),
  whose Section I is the Basis of Union, and the Church of God's *Book of
  Doctrines* (1922). Both from Duke University's *Religion in North Carolina*
  digitisation, which holds 33 pre-1931 items from Pentecostal bodies.
  `tools/ingest_archive.py`.
- **Absent from archive.org entirely** — not in copyright, not digitised: the
  **AG Statement of Fundamental Truths** (1916), the **Foursquare Declaration
  of Faith** (1923), the Azusa Street ***Apostolic Faith*** periodical,
  **Parham**, **Seymour**. Searching the AG Statement returns only lending-only
  commentaries on it from 1948 and 1971. The two largest Pentecostal bodies are
  unrepresented for want of a scanner, not a licence.
- **Refused on measurement**: **Aimee Semple McPherson**, *This Is That* (1923).
  Three independent scans are open, so two were aligned word by word — **373
  disagreements per 10,000 words of body prose**, and 326 for her *Divine
  Healing Sermons*. "soul" as "seul", "she" as "sihe", "was" as "wa". That is
  the order of the raw OCR this corpus already refuses. An 840-page book scans
  badly; a 38-page pamphlet does not.
- Later denominational statements — Assemblies of God, Church of the Nazarene,
  Foursquare — remain **in copyright** in their current form.

### 9. Catholic beyond the medievals

- **Aquinas**, *Summa Theologica* — the English translation is public domain and
  New Advent hosts it at `/summa/`, a section the ingester has never touched.
  This is the largest single win available in the Catholic tradition. Checked:
  `/summa/1001.htm` returns the article itself — objections, *sed contra* and
  replies — and not a chapter list. That check matters here specifically,
  because two sources already in the corpus turned out to hold New Advent index
  pages rather than text.
- **Council of Trent** — already ingested, but for Session 22 (the sacrifice of
  the Mass), whose heading the scan misprints. Found on 2026-12-22 in the same
  scan, the 1888 reprint of Waterworth's 1848 translation, and parsed as a work of its own, so that no later
  passage of Trent changes its id. It was loaded with the text corrections on
  2026-12-24 (ids 221346 to 221351), which readers get with the next app release.
  **Its text was read against the printed pages on 2026-12-24** (issue 331):
  the scan's own text had lost most of page 223 (Session 24, the second decree on
  reformation, chapter XVI) and a few single words ("He died for *all*"), split
  nearly 700 words at a line's end, misread the italics, and left page headings and
  footnotes in the middle of sentences. `tools/data/trent_corrections.json` lists
  each correction with its printed page. They come from the page images of our own
  scan, `thecanonsanddecr00unknuoft`, with a second scan of the same printing,
  `cu31924029369760`, as a check. The 1848 printing (`TheCanonsAndDecrees`) and a
  transcription elsewhere only pointed to places to read; they are an older
  setting of the type and differ in wording. What the book itself misprints stays:
  "fraudently" (page 88), "of preparation or Justification" (32), "until the
  bishop—of if he be absent" (248). The one exception is a footnote on page 103:
  the book prints "Matth. iii. 18.", a verse that doesn't exist, and the library
  has "Matth. iii. 8.", the verse on fruits worthy of penance. Its joined ae and oe are written as two
  letters, as the published text already did, and its 402 footnotes stand after
  their passage, each with the words it belongs to. **Vatican I** — **ingested
  2026-08-30** from English Wikisource, `ingest_wikisource.py`: the dogmatic
  constitutions *Dei Filius* and *Pastor Aeternus* as their prologues and
  chapters, the definition of papal infallibility among them. *Petri
  Privilegium* — Manning's three pastoral letters on the council — is on the
  same archive and was not taken: it is a book about the council rather than
  the council's acts.
- **Leo XIII, thirty encyclicals and letters** — ingested the same day, from
  the Benziger collection of 1903. The Catholic tradition had held Aquinas,
  Trent and à Kempis and no papal magisterium whatever. The Latin incipits and
  the dates were parsed out of each document's own dateline rather than typed.
- **Vatican II and the Catechism** — © Libreria Editrice Vaticana, **not
  shippable**. This is the gap that cannot be closed by finding a better
  archive.

### 10. Oriental Orthodox, Assyrian, and the rest

**The Church of the East branch is open as of 2026-08-30**, and not by the route
this section expected. It had been queued against archive.org scans, needing the
two-witness method; English Wikisource turned out to hold **Badger's *The
Nestorians and their Rituals*, volume II** fully transcribed and `PD-old`, so it
went in as proofread text. What it is — an Anglican chaplain's examination of
the church's doctrine, arranged against the Thirty-Nine Articles and built out
of long quotations from that church's own service books — is recorded on the
source and in the pack description rather than left for a reader to discover.

Two things this branch still wants, both blocked on text and not on rights:

- ~~**Abdisho bar Berika, *The Marganitha*** (Book of the Pearl)~~ — **in
  the app already, untitled** (found 2026-12-14). Badger's Appendix B is his
  translation of it, and came in with the volume. Wikisource's own
  `Marganitha` page is a stub, which is why it was recorded as missing.
  Naming it is [#221](https://github.com/SpencerSmithSite/council/issues/221).
- **Nestorius, *The Bazaar of Heracleides*** (Driver & Hodgson, 1925) — scans
  and raw OCR only, with no clean transcription to corroborate against, so the
  two-witness method has only one witness.

Also worth recording, because it is invisible from the tradition counts: **the
East Syriac liturgy is already in the app**, as *The Liturgy of the Blessed
Apostles* in the Ante-Nicene Fathers, filed under Early Church. It was not
re-filed to this branch, and the reason is structural rather than editorial —
see the phase note in `PLAN.md`: moving a source between traditions moves it
between fragments, and fragments are only disjoint within a single build, so a
reader holding the old fragment would collide on install.

`oriental-orthodox` is still one work. Coptic, Ethiopian, Syriac and Armenian
material in English translation is thin, scattered, and often modern. The
located exception is the **Kebra Nagast** (Budge, 1922) — see the copyright
audit above.

## Immediate next steps

1. **Aquinas from `newadvent.org/summa/`** — largest single gain, an archive
   already trusted and already parsed by existing tooling, and verified to
   serve article text rather than indexes.
2. ~~**Second London Baptist Confession (1689)**~~ — done 2026-07-22.
3. **Wesley's Standard Sermons** — fills a placeholder tradition with its actual
   doctrinal standard.
4. **Re-ingest `Adversus haereses` and *The Harmony of the Gospels***, which
   currently hold chapter indexes rather than chapter text.
5. ~~**A clean Westminster Confession**~~ — done 2026-07-22.
6. ~~**Scots Confession (1560)**~~ — done 2026-07-23. Second Helvetic deferred
   (1966 English translation is in copyright; see the Reformed section).

Once two or three of these land, the pack split should be revisited: the
boundaries live in `tools/data/packs.json` and re-splitting is an edit and a
rebuild, not a code change.

---

## Candidate sources — 2026-12-09

Works and archives Council does not have yet. The gaps were found by author
and title, so treat them as candidates, not a verified list; each still goes
through the usual checks (`audit_corpus.py`, provenance, rights per work).

**Take every work from the archive that holds it, never from another
project's files.** A compiled copy can carry its compiler's own terms even
when the work is public domain. The originals below are public domain or
openly licensed at their source, and that source is where Council's copy has
to come from, with its own provenance line.

**Uncorrected OCR from archive.org scans is refused,** as everywhere in this
corpus. The groups that matter are these.

### 1. EEBO-TCP: the largest opening, and this file had it marked closed

The Text Creation Partnership (TCP) holds early English printed books
(1473–1700). These are **keyed by hand, not OCR**, so they meet this corpus's text standard. The 403 recorded under
*Archives* was the University of Michigan's reading interface, not the texts:
Phase 1 (about 25,000 texts) was released under a Creative Commons public
domain dedication in January 2015, and Phase 2 became freely available in
2020. Check the licence statement on each file as it is ingested, and
download from the TCP's public releases rather than the Michigan interface.

What Council lacks from it is most of the Puritans and the English
Reformers: Perkins, Sibbes, Thomas Goodwin, Jeremiah Burroughs, Rutherford,
Thomas Brooks, John Preston, William Bridge, John Cotton, Thomas
Hooker, Thomas Shepard, Increase and Cotton Mather, Lancelot Andrewes, John
Jewel, Tyndale, Joseph Hall, Christopher Love, Swinnock, Edward Reynolds,
James Ussher. **One prerequisite:** the spelling is not modernised (*vertue*,
*heauen*), so search has to understand old spelling before these go in. That
landed in PR #189 on 2026-12-18, using spelling table version 3.

**Nine official texts are built and checked in draft PR #187** (2026-12-18,
`tools/ingest_eebo.py`, units in `tools/data/eebo_units.json`). Each was taken
from the TCP's own GitHub repository for the text, and each file's `<availability>` carries the CC0 1.0 waiver, which the
ingester refuses to run without. Only glyphs are modernised (long s, the old
*v*-shaped *u*); spelling stays as printed. The unreadable places the keyers
marked use one `·` per missing letter when the count is known. Other gaps
keep `[…]`, and passages marked as foreign read `〈in non-Latin alphabet〉`.
The ingester asserts the gap count for each work.

The search hold is cleared by PR #189. A full build on the preserved
733-work production snapshot appends units 188464–189222, preserves every
existing source/unit/chunk row and retains ID space 4. The 742-work release
files are staged locally; nothing is published. See
`docs/handoff-2026-12-18-eebo.md` for the app checks and remaining visual review.

| Work | TCP | Printing keyed | Tradition, kind | Units |
|---|---|---|---|---|
| The Book of Common Prayer (1662) | A28758 | London, 1693 (Wing B3687) | Anglican, Liturgy | 255 |
| The Books of Homilies (1547-1571) | A32977 | London, 1687 (Wing C4091I) | Anglican, Sermon | 199 |
| The Canons of 1604 | A32989 | London, 1678 (Wing C4101) | Anglican, Church Order | 143 |
| Jewel, *An Apology of the Church of England* (1562), trans. Anne Bacon | A04459 | London, 1564 (STC 14591) | Anglican, Treatise | 32 |
| The Savoy Declaration of Faith (1658) | A52591 | London, 1659 (Wing N1487) | Reformed, Confession | 38 |
| The Directory for the Public Worship of God (1644) | A36061 | London, 1644 (Wing D1545) | Reformed, Liturgy | 19 |
| The Cambridge Platform (1648) | N00105 | Cambridge, Mass., 1671 (Evans 159) | Reformed, Church Order | 21 |
| Calvin, *The Genevan Catechism* (1545) | A17610 | Geneva, 1556 (STC 4380) | Reformed, Catechism | 49 |
| The Standard Confession (1660) | A77414 | London, 1660 (Wing B4559) | Baptist, Confession | 3 |

Left out on purpose: the Prayer Book's tables of lessons, calendar and tables
of feasts (apparatus, as the 1662 entry in `TODO.md` warns); the Savoy
Platform, already in from Schaff, whose last pages this printing lacks; the
1649 Cambridge Platform (A55001), which has far more unreadable places than
the 1671 printing. Every word of each kept text was checked present in its
units.

### 2. Denominational records before 1931

About 570 official documents: disciplines, manuals, constitutions and
assembly minutes. All are public domain by date; most are archive.org scans,
so they come in by the two-witness route or not at all. Several are already on
this file's own wanted list, and this shows where they are:

- **Pentecostal and Holiness:** Assemblies of God General Council minutes
  1914, 1916 (the *Statement of Fundamental Truths*) and 1917; Church of the
  Nazarene *Manual* 1923 and 1928; ~~Salvation Army *Doctrines* 1911 and
  *Handbook of Doctrine* 1923~~ (out of scope since 2026-12-15); Christian and Missionary Alliance
  constitution 1904.
- **Catholic before 1931:** the Baltimore Catechism, Vatican I's decrees,
  Pius IX's *Syllabus* (1864), Leo XIII's encyclicals (1903 collection),
  Waterworth's Trent (1848), the Roman Catechism (Donovan 1829; McHugh and
  Callan 1923), the 1917 Code (Latin), Denzinger (1911, Latin).
- **Lutheran:** the Book of Concord (Henkel 1851; Jacobs 1911), Walther's
  *Law and Gospel* (Dau translation, 1929), synod proceedings from the General
  Council, Missouri, Ohio and Augustana synods.
- **Others:** Methodist Episcopal disciplines, Presbyterian (PCUSA, PCUS)
  assembly minutes, Reformed Church in America, Lambeth Conference
  resolutions, Southern and Northern Baptist conventions, Moravian, Free
  Methodist, Congregational councils, and Orthodox material including
  Nikolaj Velimirović's pre-1931 work.

### 3. Commentaries, which the verse sheet in `TODO.md` would use

~~Keil and Delitzsch (T&T Clark, 1860s–90s)~~ (parsed 2026-12-25, below),
Ellicott's *Commentary for English Readers*, the *Pulpit Commentary* (Spence and Exell), Lange (Schaff's
American edition), the *International Critical Commentary* volumes published
by 1930, the *Expositor's Bible*, Alexander Maclaren's *Expositions*, and
Bengel's *Gnomon*. All public domain by date. Several have keyed texts on CCEL
or Wikisource, which should be found before any scan is considered.

#### Clarke, and Keil and Delitzsch: parsed 2026-12-25 (issue 309)

| units file in `tools/data/` | works | units | characters |
|---|---|---|---|
| `clarke_units.json` | 6 | 4,744 | 19.7 M |
| `keil_delitzsch_units.json` | 15 | 10,991 | 26.9 M |

Both files are too large for git and are rebuilt with `fetch` then `parse`
(`tools/ingest_clarke.py`, `tools/ingest_keil_delitzsch.py`). Neither is loaded
yet: `docs/handoff-2026-12-25-commentaries.md`.

- **Adam Clarke**, *Commentary and Critical Notes on the Bible* (1810 to 1826).
  Methodist, by one of Wesley's own preachers. Text: English Wikisource,
  <https://en.wikisource.org/wiki/Commentary_and_critical_notes_on_the_Bible>,
  tagged PD-old. **Joshua is wanting:** Wikisource's page for it holds the notes
  on Judges a second time, and has since it was made. On Luke 1:35 Clarke
  denies that Christ's *Sonship* is eternal while holding that Christ is
  eternally God; the work's note says so.
- **Carl Friedrich Keil and Franz Delitzsch**, *Biblical Commentary on the Old
  Testament*, in T. & T. Clark's English (1864 to 1877). Lutheran. Text: English
  Wikisource,
  <https://en.wikisource.org/wiki/Biblical_commentary_the_Old_Testament>,
  tagged PD-old. Each work names the one of the two who wrote it and its
  translator, from its own title page.
- **How far the text is to be trusted.** Both are typed texts and not scans'
  readings, with their Hebrew and Greek in place, but Wikisource doesn't name the
  e-text they came from and marks Keil and Delitzsch "not proofread". So every
  section of forty words or more was compared with archive.org's scans of the
  printed volumes, three words at a time. The middle section of each work
  agrees on 80 to 92 per cent, and the rest is mostly the scans' own misreadings
  and the way references are printed; a page of the wrong book agrees on about
  18. A section under 30 per cent (25 for Clarke, whose chapter summaries are in
  small type) stops the build. The Hebrew and Greek can't be checked that way.
- **What the tools undo**, all of it done by software before the text reached
  Wikisource: references rewritten from the Hebrew's numbering that lost their
  verse, some 400 runs of letters typed again backwards after a Hebrew word,
  Hebrew and Greek in the general introductions left in the codes of an old
  font, "See Clarke's note on" for the printed "See the note on", and "(note)"
  after 2,574 of Clarke's references, where print has nothing.

#### John Gill's *Exposition*: refused for now, 2026-12-25

The commentary is public domain (1746 to 1763) and Particular Baptist, so it
belongs here. No text of it was found that is good enough:

- Wikisource has none, and CCEL only his *Song of Solomon*, which is in the
  library.
- The complete digital texts on archive.org can be read only as a machine's
  reading of a PDF, with the Hebrew and Greek garbled.
- They aren't Gill's own text either. They are a modernised edition: "shew"
  is there 22 times in all, and over a thousand times in one volume of the 1811
  printing. The person who modernised it isn't named and no terms are given.
- The scans of the old printings are below the bar uncorrected, and those
  before 1800 use the long s.
- Some hosts are closed to a cloud session, www.gutenberg.org and
  www.reformedreader.org among them. A keyed text of a named old printing,
  from there or anywhere, would settle it.

**Keyed cross references**, for the verse sheet's *Related verses*:
[OpenBible.info](https://www.openbible.info/labs/cross-references/)'s, kept as
downloaded from <https://a.openbible.info/data/cross-references.zip> in
`tools/data/cross-references.zip` (dated 2026-12-21). The file's own first line
gives the licence, CC BY, so the sheet credits it wherever they are shown. It is
data about the Bible, not a work in the library: the words shown are always
those of the Bible being read.

### 4. Writers from the 1800s and early 1900s

B. B. Warfield, Abraham Kuyper (the 1898 Stone Lectures and other English
translations by 1930), J. H. Newman, G. K. Chesterton (*Orthodoxy*, 1908;
*The Everlasting Man*, 1925), George MacDonald's *Unspoken Sermons*, D. L.
Moody, R. A. Torrey, F. B. Meyer, G. Campbell Morgan, A. B. Simpson, E. M.
Bounds, Frances Ridley Havergal, Alfred Edersheim, Thomas Chalmers, Charles
Simeon, Philip Doddridge, Isaac Watts, Alphonsus Liguori, and Teresa of Ávila
(whose CCEL copy was removed as misattributed; see TODO.md).

Rights need care for two of them. **Herman Bavinck:** the Dutch *Gereformeerde
Dogmatiek* (1895–1901) and *The Philosophy of Revelation* (1909, English) are
public domain, but the English *Reformed Dogmatics* (2003–08) is in copyright.
**A. W. Pink:** he wrote until 1952, so check each title's first publication
date rather than his name.

Single works to add: Charnock's *Existence
and Attributes of God*, Gill's *The Cause of God and Truth*, Benjamin Keach's
*Baptist Catechism* (1693) and *Tropologia*, Beddome's exposition of the
Baptist Catechism (1752), Calvin's Genevan Catechism (1542; the 1556 English
of the 1545 Latin is built from EEBO-TCP in draft PR #187, pending publication), and Aquinas's
*Summa contra Gentiles* (English Dominican translation, 1923–29, public domain
by date). Every one is old enough to be public domain; find a clean
transcription for each.

### 5. Fathers beyond the Ante-Nicene and Nicene sets

Bede, Boethius, Cyril of Alexandria, Ennodius, Sedulius, and Cramer's Greek
catenae, plus Greek and Latin originals from the Open Greek and Latin
Project. **Those originals are CC BY-SA**, which obliges anything built from
them to carry the same licence; decide whether packs can do that before any
go in.

### 6. Black churches in the American South, 1780–1925

About 190 works from UNC's *Documenting the American South*: Richard Allen,
Daniel Payne and Henry McNeal Turner of the AME Church, Black Baptist
association minutes, and the narratives of preachers. **Keyed and encoded
texts, not OCR**, and UNC offers the bulk data "for use without restriction"
(it asks for credit). The works themselves are public domain by date. The
historic Black denominations have no tradition row and no text in the corpus
today, so this would open one.

### 7. Pietism and reference works

Johann Arndt's *True Christianity*, Spener's *Pia Desideria*, Zinzendorf, and
Bogatzky. Reference: Strong's *Concordance* (1890), Brown–Driver–Briggs
(1906), Abbott-Smith's Greek lexicon (1922), McClintock and Strong's
*Cyclopaedia*, and the *Catholic Encyclopedia* (1907–14), which would also feed
author pages and the lexicon on the verse sheet.

**Left out:** Jewish texts (Mishnah translations, Philo, Josephus,
Abarbanel), Plato, Nietzsche, Hindu philosophy, and most fiction and poetry. They are outside the scope at the top of this file.

### 8. Commentaries and sermons for comparing Luther, Calvin and Wesley

What Council would need to set the three side by side on one verse (see
*Compare side by side* in `TODO.md`). Calvin is covered: the *Institutes* and 45 volumes of commentary are in.

- **Wesley's *Explanatory Notes*** on the New Testament (1755), already
  marked "next" under the Methodist section above, and on the **Old
  Testament** (1765), which no list here had. Both public domain; CCEL's
  `/ccel/wesley/notes` is the first place to check for the Old Testament
  half too.
- **Luther in the Lenker edition** (Minneapolis, 1903–10), public domain by
  date and keyed by Project Gutenberg's volunteers: *Commentary on Genesis*
  volumes 1 and 2, and *Epistle Sermons* volumes 2 and 3. Lenker's *Church
  Postil* and the other volumes of the series are the same edition and the
  same rights; look for keyed copies before any scan.
- **Luther's *Bondage of the Will*** in Henry Cole's 1823 translation,
  already on `TODO.md`'s refused list for want of a dated edition.

## Devotionals and Bible studies — 2026-12-13

For *Bible studies and devotionals you read like any other work* in
`TODO.md`. Checked quickly on the day, so every entry below still goes
through the usual checks (provenance, a dated edition, `audit_corpus.py`)
before it goes in. **Free to read is not free to ship:** many ministries
publish studies and devotionals at no charge under terms of their own, which
is not an open licence and would need written permission. Only public-domain
and openly licensed texts are listed.

**Already in the library:** Spurgeon's *Morning and Evening* and *Faith's
Checkbook* (both dated, one reading a day), Andrew Murray's *The True Vine*
(a month of meditations) and *With Christ in the School of Prayer* (31
lessons), *The Imitation of Christ*, and Law's *Serious Call*.

### Public domain, located as keyed text

| work | date | where | note |
|---|---|---|---|
| **J. H. Jowett**, *My Daily Meditation for the Circling Year* | 1914 | Project Gutenberg #23241 | One page for each day of the year. A proofread Gutenberg transcription, the same route as the Brethren works |
| ***Daily Light on the Daily Path*** (Samuel Bagster and family) | 1875 | CCEL `/ccel/anonymous/daily_light` | Morning and evening readings made entirely of Scripture, in the King James wording. CCEL gives no edition, so find a dated printing to corroborate against |

### Public domain by date, not yet located as text

- **L. B. Cowman**, *Streams in the Desert* (Los Angeles, 1925). Out of
  copyright by date since 2021. Only the 1925 text: the revised editions
  from 1997 on are in copyright, and the daily pages on devotional websites
  are those sites' copies. No transcription found in this check.
- **Andrew Murray**, *Abide in Christ* (1882) and *Waiting on God* (1896,
  31 days), beside the two of his already in.
- **F. B. Meyer**, *Our Daily Homily* (1898–99), short readings through the
  whole Bible; **Mary Tileston**, *Daily Strength for Daily Needs* (1884);
  and **Bogatzky's** *Golden Treasury*, already listed under *Pietism* above.
- Bible studies with an outline to follow: **R. A. Torrey**, *What the
  Bible Teaches* (1898), and **James M. Gray**, *Synthetic Bible Studies*
  (1906).

### Openly licensed, modern

Both are **CC BY-SA 4.0**: credit is required, and a pack that carries them
has to be shared under the same licence. Decide that once, together with the
Open Greek and Latin texts under *Fathers* above, before either goes in.

- **Tyndale Open Study Notes** (2022): Tyndale House Publishers released
  their study notes under CC BY-SA 4.0. They were written against the New
  Living Translation, which is *not* open, so check how much NLT wording the
  notes quote, and whether the companion materials (book introductions,
  theme notes) carry the same licence, before relying on them. An adapted
  copy is kept by the Open Bible Data project at freely-given.org.
- **unfoldingWord Open Bible Stories**: 50 short stories from Creation to
  Christ's return, with study notes and questions for each story (the
  `en_obs-sn` and `en_obs-tq` sets on door43.org). A ready-made beginner's
  study course with questions. The artwork is CC BY-SA 3.0, and the
  unfoldingWord name and logo are trademarks that may not be used, so the
  text goes in without either. Their per-chapter translation notes and
  questions on the whole Bible are open too; check each set's own licence
  file.

### Closed for now

- **Oswald Chambers**, *My Utmost for His Highest*. First published in
  Britain (c. 1924–27); the American edition of 1935 had its copyright
  renewed in 1963, which keeps it in copyright in the United States through
  2030. Whether the earlier British printing is free here is a real
  question, but it must not be claimed until someone settles it, and the
  updated-language editions are in copyright regardless.

---

## Library research — 2026-12-14

An outside research pass, made under *Captain's rules* at the top of this
file, went through every tradition for official teaching and pivotal figures
with public-domain English. **It is a planning list, not a verified one**:
nothing below was ingested or fetched here, and each work still needs its
text found and checked and its public-domain status confirmed against a dated
edition before it goes in, by the usual rules in this file. Captain chooses
what goes in. Fixes it found in the app as it stands are in `TODO.md`, under
*Found by the library research*.

Works this file or `TODO.md` already lists are left out below and only
pointed to: the Book of Jubilees (*Found by survey* in `TODO.md`), Teresa of
Ávila's *Interior Castle*, *Life* and *Way of Perfection* (CCEL; `TODO.md`),
Alexander Campbell's *Christian System* (*The copyright audit*), the New
Hampshire Confession (*Baptist* above), Morland's English Waldensian
confession and the Moravian Easter Litany (both refused by
`ingest_schaff.py` for interleaved columns, not for rights), Jewel and the
other English Reformers (*EEBO-TCP* above), the AME Church in *Documenting
the American South* (*Black churches* above), and Liguori (*Writers from the
1800s*).

### Traditions with nothing in them

Nine of the 31 families hold no works: Messianic Jewish, Evangelical,
Nondenominational, Continuing Anglican, Eastern Catholic, Ancient Church of
the East, Polish National Catholic, Independent Catholic and Charismatic.
The last two have no public-domain sources at all. Two bodies that pass the
rules are not in the taxonomy: the **Catholic Apostolic Church** (its
*Liturgy* of 1847 is public domain) and the **Mar Thoma Syrian Church**
(nothing public-domain in English found). The `universal` row is empty too;
the research suggests it hold the Apostles', Nicene and Athanasian creeds and
the Definition of Chalcedon, from Schaff's *Creeds of Christendom* vol. II.

### Scripture

The Protestant, Catholic, Eastern Orthodox and Coptic canons are complete in
the app. What other included traditions hold as scripture and the app lacks:

| work | translation | for | note |
|---|---|---|---|
| **Peshitta New Testament** | James Murdock, 1851 | Church of the East, Syriac Orthodox | archive.org `newtestamentorbo00murd` |
| **4 Baruch** (Paralipomena of Jeremiah) | J. Rendel Harris, 1889 | Ethiopian Tewahedo | |
| **Sinodos** | G. Horner, *The Statutes of the Apostles*, 1904 | Ethiopian Tewahedo | |
| **Testament of Our Lord** | Cooper and Maclean, 1902 | Ethiopian Tewahedo | |
| **Ethiopic Didascalia** | T. P. Platt, 1834 | Ethiopian Tewahedo | |
| **3 Corinthians** | M. R. James, *The Apocryphal New Testament*, 1924 | Armenian Apostolic | |

**Berean Standard Bible** (2023), a modern translation: ingested 2026-12-22
from the publisher's own USFM, <https://bereanbible.com/bsb_usfm.zip>
(`tools/ingest_usfm.py bsb`). The publisher's terms,
<https://berean.bible/terms.htm>, say: "The Berean Bible and Majority Bible texts
are officially dedicated to the public domain as of April 30, 2023." The
publisher's section headings, parallel references and footnotes are left out:
they are the edition's apparatus, not Scripture. Sixteen verses that the
translation itself puts in its footnotes (Matthew 17:21 to Romans 16:24) are
absent, as in the printed book.

**Where the King James's paragraphs come from** (2026-12-24, issue 307). The
bundled text is Project Gutenberg's, which marks no paragraphs and no lines of
poetry. Both are taken from *The Cambridge Paragraph Bible of the Authorized
English Version*, edited by F. H. A. Scrivener (Cambridge, 1873), whose purpose
was to set that text in paragraphs and its poetry in lines. It is public domain
(published 1873). Its file is ebible.org's `engkjvcpb`; read the licence page
that `tools/build_bible_layout.py fetch` prints before using it. Only where its
breaks fall is used: no word, spelling or italic of it is in the library. Every
other Bible's breaks come from its own file, listed below or in
`tools/ingest_usfm.py`.

**Four more English Bibles**, ingested 2026-12-22 from ebible.org's USFM, whose
licence page in each file says "Public Domain" (`tools/ingest_usfm.py <id>`):

| Bible | id | first published | the file |
|---|---|---|---|
| Young's Literal Translation | `engylt` | 1862, revised 1887 and 1898 | doesn't say which edition; dated 1898 here as the last (inferred) |
| Darby Translation | `engDBY` | New Testament 1867, whole Bible 1890 | leaves out Matthew 23:14, Acts 8:37 and Acts 15:34 |
| Webster's Revision | `engwebster` | 1833 | every verse of the King James |
| Geneva Bible | `enggnv` | 1560 | ebible.org dates it 1599. Its New Testament is Laurence Tomson's revision, first printed in 1576: John 1:1 reads "that Word was with God", as a 1599 copy does. The text alone, without notes or Apocrypha, in its original spelling |

The words are the files' own, in their order. What is taken out is marks of the
printed page: footnotes, the Hebrew letters over the parts of Psalm 119, Darby's
asterisks there, and the brackets that stand for Young's italics. A missing
space is mended in the Geneva's Psalm 75 ("toAsaph"). The notes that the Geneva
prints under fourteen letters ("Written from Rome vnto the Ephesians...") are
taken out too: they aren't Scripture, the print sets them apart from the text,
and the file ran them into the last verse.

**Slips corrected against the printed books** (2026-12-22). 93 suspicious words in
the first three were looked up in scans on archive.org. In 16 the print differs,
and the text now follows it (`MISPRINTS` in `tools/ingest_usfm.py`): "Koran" is
Korah in Darby's Numbers 16:27, for example, and Young's Romans 8:39 has "God",
not "god". In the other 77 the print has the same word as the file, however odd,
so it stays: Young's "Zebab" (Judges 8:12), Darby's "Saraiah" (Ezra 2:2),
Webster's "Pharoah" (Deuteronomy 6:21).

**The Geneva's lost letters** (2026-12-23). Old printers saved room by dropping
an n or m and putting a stroke over the vowel before it. ebible.org's file has
lost the letter wherever its copy had the stroke: "whe" for "when", "lad" for
"land", "the" for "them". That made nonsense, or another word, in some 770
verses. 828 corrections were made for it, and every one was read in a printed copy:

- They were found by looking for words that the rest of the Geneva never or
  seldom has there and that an n or m makes right, with the King James verse
  beside them, so a few in unusual words may be left.
- Most print the full word; 17 print the stroke itself. In 31 the copy read has
  the full word in another spelling ("number" for "nomber"), because it is
  another setting of the book: there the file's own spelling is kept.
- Five were taken back because the prints have the file's own word: "eate" in
  Genesis 27:33, "golde rings" in Exodus 39:16, "trode vpon" in Isaiah 59:5,
  "bidde" in Matthew 22:3 and "a golde ring" in James 2:2.
- The few that aren't a lost n or m ("form the and of saul" in Psalm 18) are
  typing slips in the same verses.

**The Geneva's typing slips** (2026-12-23). A second search, over the whole text,
looked for words found only once or twice that are a letter or two from a common
one, words that don't fit beside five other English Bibles, names, and doubled
words and commas, and a third for slips that make another real word ("fell" for
"sell"). 523 places were read in the same two copies. 204 were slips and
are corrected: "Noah, She, Ham" for "Shem", "fingers" for "singers", "thy wise
Elisabet" for "wife", "vuto", "smelll". The other 319 stay, because a print has
the file's word or it may be only a spelling of the time ("seperate", "Rabbath"
beside "Rabbah", "went in in my sight" in Ezekiel 10:2). So don't "correct" those
again without a print that shows more: `tools/data/enggnv_kept.tsv` lists them,
with what each print has and the leaf of the scan. A slip that makes another
fitting word may still be there.

Both sets are listed place by place in `tools/data/enggnv_corrections.json`: 1,032
corrections in 963 verses.

| Bible | scan (archive.org id) |
|---|---|
| Young | `holybibleconsist00youn`: Revised Edition, G. A. Young & Co., Edinburgh, 1898. The file agrees with it in 43 odd spellings, which supports the date given above |
| Darby | `the-holy-bible-darby-translation`: G. Morrish, London, with a notice dated November 1889. New Testament also in `compiled-the-gospels-acts-epistles-and-book-of-revelation-commonly-called-the-new-testament` (Morrish, 1884) |
| Webster | `TheHolyBible_201607`: Durrie & Peck, New Haven, 1833. Its text stops at Revelation 4, so "Isachar" (Revelation 7:7) rests on `cu31924029309725`, the New Testament of 1839 (S. Babcock, New Haven) |
| Geneva | `biblethatisholys00bz`: the Deputies of Christopher Barker, London, 1599, with Tomson's New Testament. Fifteen places on leaves it has lost, and doubtful ones, were read in `biblethatisholys00toms` (the same printers, 1595). Neither is the setting the file was typed from |

**Which verse is which** (2026-12-25, issue 323). Under a few numbers these
Bibles have other words than the King James, whose numbers *About this verse*
looks up. `shared/verse-numbers.json` lists them, and the rows come from the
Bibles' own words: no published table of verse numbers was used, so there is no
other source or licence to credit. `tools/verse_numbers.py` compares every verse
with the King James, and each row was then read against both texts. It covers the
King James, Webster, American Standard, Berean Standard, World English, Young,
Darby and the Geneva, and since 2026-12-27 the Douay-Rheims and Brenton's
Septuagint. A Bible added to the library needs its own entry there before the
sheet is offered in it.

Those two number most of the Psalms the Greek way, count a psalm's title as a
verse, and translate other texts, so their rows were made another way: every
verse was compared with the King James and with the other Bibles that number as
it does, and only where that didn't settle it was the place read. Some of their
verses are in no King James verse, such as the song of the three young men in
Daniel 3, and the sheet says so. It isn't offered in the books and chapters that
the King James hasn't got (Tobit, Psalm 151, Esther 11 to 16), nor in Brenton's
Daniel and Esther, which are named "Daniel (Greek)" and "Esther (Greek)" and
haven't been matched.

**Clementine Vulgate:** ebible.org's `latVUC` is a complete text (73 books), but
it would be the library's first work that isn't in English. Search by meaning and
Ask read only English, so it waits until original-language texts are settled
(issue 308). **Geneva 1560** needs another witness; see issue 265 for the notes.

**No public-domain English found** for the Peshitta Old Testament, Meqabyan
(1–3), the Ethiopic Josippon or the Ethiopic Clement.

### Councils: the biggest find

**H. J. Schroeder, *Disciplinary Decrees of the General Councils*** (1937)
gives English for the eleven general councils after the seventh that the app
lacks, Constantinople IV (869–70) through Lateran V (1512–17). Wikisource
has it, tagged public domain in the US for want of a renewal; confirm that by
hand, as with every 1929–63 work (see the end of this file).
Two cautions: it is the *disciplinary* decrees, so some doctrinal decrees may
be partial; and Wikisource refused the research's reads, so confirm that the
transcription is complete before planning around it. Companions:

- **Thatcher and McNeal, *A Source Book for Mediaeval History*** (1905,
  Gutenberg 42707): *Unam Sanctam* and the decrees of Constance.
- **Hefele, *A History of the Councils of the Church*** (English 1871–96):
  Western local councils such as Orange II (529) and Toledo III (589).

### By tradition

**Eastern Orthodox**

- Isabel Hapgood, *Service Book of the Holy Orthodox-Catholic Apostolic
  Church*, revised edition of 1922 (Emory's Pitts Theology Library scan,
  marked No Copyright – United States).
- The Patriarchal Encyclicals of 1848 and 1895: needs a dated printed
  English translation.
- Dionysius the Areopagite, trans. John Parker (1897), on CCEL.
- Macarius, *Fifty Spiritual Homilies*, trans. A. J. Mason (1921).
- Basil, *Ascetic Works*, trans. W. K. L. Clarke (1925).

**Oriental Orthodox**

- Armenian: the rites in Issaverdens's translations (1867, 1876); Malachia
  Ormanian, *The Church of Armenia* (1912); Nerses Shnorhali's prayers (the
  1882 polyglot edition: check that it has English).
- Ethiopian: the Confession of Claudius; Budge, *The Book of the Saints of
  the Ethiopian Church* (1928; volumes 2–4 still to find); Mercer, *The
  Ethiopic Liturgy* (1915).
- Coptic: Horner's rite for consecrating a church (1902); *History of the
  Patriarchs of the Coptic Church of Alexandria*, trans. Evetts (1904–15).
- Syriac: Philoxenus, trans. Budge (1894); Severus of Antioch's letters,
  trans. E. W. Brooks; Bar Hebraeus, *Book of the Dove* (1919) and his Gospel
  commentary (1925).

**Church of the East**

- A. J. Maclean, *East Syrian Daily Offices* (1894).
- Isaac of Nineveh, *Mystic Treatises*, trans. Wensinck (1923).
- Narsai, *Liturgical Homilies*, trans. Connolly (1909).
- Timothy I, *Apology* (Mingana, 1928).
- Solomon of Basra, *The Book of the Bee*, trans. Budge (1886): borderline
  under rule 2.

**Eastern Catholic**

- The articles of the Union of Brest (1595): needs a dated translation.
- The Acts of the Synod of Diamper (1599), in Michael Geddes's English of
  1694 (scan marked CC0). Take the Acts only.

**Catholic**

- Liturgy: the Roman Breviary (Marquess of Bute, 1879); the Roman
  Martyrology (1916); the Roman Missal (Cabrol, 1921).
- Doctors of the Church with public-domain English: Anselm (Deane, 1903);
  Catherine of Siena, *Dialogue* (Thorold); John of the Cross in David
  Lewis's translation (1864, revised 1908), not the Peers translation CCEL
  serves; Thérèse of Lisieux, *Story of a Soul* (Taylor, 1912); Francis de
  Sales, *Treatise on the Love of God* (1884) and *The Catholic Controversy*
  (1886); Alphonsus Liguori in Grimm's Centenary Edition; Bernard of
  Clairvaux (Patmore, 1881); Gregory the Great's *Moralia* (Library of the
  Fathers, 1844) and *Dialogues* (1911), beside the *Pastoral Rule* and
  letters already in; Peter Damian (check the date of the translation);
  Teresa of Ávila in David Lewis's translation (1904).
- The Rule of St Benedict: Doyle (Gutenberg 50040; check its renewal) or
  Hunter Blair (1886).

**Old Catholic**

- The Bonn theses of 1874, in Schaff vol. II, beside the Declaration of
  Utrecht already in.

**Lutheran**

- Heinrich Schmid, *Doctrinal Theology of the Evangelical Lutheran Church*
  (CCEL, public domain).
- The *Common Service Book* (1917–18; HathiTrust 100879698).
- Sverdrup's explanation of the Small Catechism (Gutenberg 36081) and
  Stump's *Explanation of Luther's Small Catechism* (Gutenberg 9912):
  ingested 2026-12-20, loaded 2026-12-21; see *Explanations of Luther's Small
  Catechism* below.

**Reformed**

- In Schaff vol. III and not in the app: Zwingli's Sixty-seven Articles, the
  Ten Theses of Berne, the First Helvetic Confession, the Gallican
  Confession, the Second Scotch Confession, the Lambeth Articles, the Irish
  Articles, the Arminian Articles (Remonstrance), the Savoy Declaration's
  doctrine (its Platform of Discipline is in; the Declaration is built from
  EEBO-TCP in draft PR #187, pending publication), the Congregational
  declarations of 1833, 1865 and 1871, the Waldensian, Cumberland
  Presbyterian, Auburn Declaration and Geneva Free Church statements. Several
  may share the parallel-column problem `ingest_schaff.py` already gates.
- Ursinus, *Commentary on the Heidelberg Catechism* (1888 printing,
  archive.org `commentaryofzach00ursiuoft`).
- Beza's Confession (scan marked CC0; old spelling).
- The Cambridge Platform (1648). *(Keyed by EEBO-TCP; `tools/ingest_eebo.py` has it built in draft PR #187, pending publication. See EEBO-TCP under* Candidate sources*.)*
- The 1855 Edinburgh volume of the Westminster standards (archive.org
  `confessionoffait00chur_0`; the catechisms' proofs are taken from it), for what
  the app lacks of them: the Directory
  for Public Worship (built from EEBO-TCP in draft PR #187, pending publication), the Form of Church Government, the Directory for
  Family Worship, the Sum of Saving Knowledge, the National Covenant and the
  Solemn League and Covenant.
- The First Book of Discipline (1560).

**Anglican**

- The Prayer Books: US 1928, Canadian 1918, Irish 1926 and the English
  proposed book of 1928, all on `justus.anglican.org` (check that each is
  complete; that host refused this toolchain's TLS in the 2026-08-30 audit).
- Jewel, *An Apology of the Church of England* *(Keyed by EEBO-TCP; `tools/ingest_eebo.py` has it built in draft PR #187, pending publication. See EEBO-TCP under* Candidate sources*.)*; Cranmer in the Parker
  Society volumes.
- No modern public-domain text found for the Canons of 1604; the 1678
  printing keyed by EEBO-TCP is built in draft PR #187, pending publication.

**Baptist**

- The Orthodox Creed (1679; not in EEBO-TCP); the Standard Confession (1660;
  built from EEBO-TCP in draft PR #187, pending publication); the Free Will
  Baptist *Treatise*; the Abstract of Principles (1858); the Baptist Faith
  and Message of 1925 (check its status).

**Evangelical**

- The Evangelical Alliance basis of 1846; the Niagara Creed (1878); *The
  Fundamentals* (1910–15).

**Methodist and Holiness**

- The Methodist Articles of Religion (only the Anglican and Reformed
  Episcopal Articles are in); the AME *Doctrines and Discipline* of 1817
  (Documenting the American South). No scan found of Coke and Asbury's
  annotated *Discipline* of 1798.
- The Wesleyan Methodist *Disciplines*, 1843–1927.

**Moravian**

- Comenius, *Ratio Disciplinae* (1866 translation); the Results of the
  General Synod of 1857 (HathiTrust 103029696). No scan found of
  Spangenberg's *Idea Fidei Fratrum*.

**Others**

- Messianic Jewish: David Baron.
- Anabaptist: Dirk Philips, *Enchiridion* (1910 translation; check).
- Catholic Apostolic Church: the *Liturgy* of 1847.
- Pentecostal: no free scan found of Seymour's *Doctrines and Discipline*
  (1915), beside the Azusa Street gaps already recorded.

### No public-domain English found

Schleitheim (already recorded), the Union of Uzhhorod, Walter Scott,
Canisius's catechism, John Climacus, Nicholas Cabasilas, Gregory Palamas,
Martin Chemnitz, Gregory of Narek, the Haymanota Abew and the Uppsala
resolution of 1593.

---

## The Project Gutenberg library — 2026-12-21

Captain asked for all forty entries on the Project Gutenberg shortlist. They
are parsed, 165 works and 25,668 units, and were **loaded into the full
corpus on 2026-12-21; the packs were published as `corpus-v21` on 2026-12-22**. `tools/ingest_gutenberg_library.py` fetches and parses them;
`tools/gutenberg_library_works.py` lists every work with its Gutenberg number,
its date and the ground for its public-domain claim; the size of each is in
`tools/data/gutenberg_library_counts.json`.

| units file in `tools/data/` | works | units |
|---|---|---|
| `gutenberg_library_units.json` (official teaching, pivotal figures, study aids) | 77 | 14,553 |
| `expositors_bible_units.json` | 49 | 5,745 |
| `maclaren_expositions_units.json` | 15 | 3,418 |
| `wesley_works_units.json` | 19 | 276 |
| `whitefield_works_units.json` | 5 | 1,676 |

The first two are too large for git and are rebuilt with `fetch` then `parse`.

- **Left out, with reasons in `LEFT_OUT`:** ten volumes of Wesley's *Works*
  that are his *Sermons on Several Occasions* or his abridgements of other
  writers, and the fifth volume of Whitefield's. 57 of Whitefield's 59 sermons
  are already here in the CCEL selection.
- **Also here in another form:** Knox's *Works*, volume 2, is the rest of his
  *History of the Reformation* in his own spelling, and the corpus has a
  modernised *History*; Ambrose's *Letters* (1881) covers the few letters the
  Nicene Fathers series gives, in another translation.
- **Not carried over:** marginal notes, drawn charts and family trees. The
  Gutenberg text of Bunyan's *Grace Abounding* (ebook 654) never had his
  marginal summaries: its volunteers say so in a note, which the parser drops
  with the other transcribers' notes.

## The copyright audit — 2026-08-30

Every work this file or `TODO.md` had written off was re-checked against the
question *is the text actually in copyright*, rather than *did the archive I
tried have it*. Located means found and its identifier recorded, not believed to
exist.

**Rights are settled for everything in this section. What separates the two
tables is text quality, which is a different problem with different remedies.**
archive.org holds scans and their raw OCR, and this corpus refuses uncorrected
OCR — about one error per hundred characters, which in an app whose purpose is
quoting a source accurately is a regression. So a scan is a route in only
through the two-witness method `ingest_owen.py` and `ingest_treasury.py`
already use: a clean transcription may stand in for a printing whenever it can
be shown to *be* that printing.

### Public domain, located, and worth having

| work | date | where | closes |
|---|---|---|---|
| **Alexander Campbell**, *The Christian System* | 1839 | archive.org `christiansystem010camp` | The Restoration movement's systematic statement. Recorded here as "not found" after Gutenberg and Wikisource were searched; it was on a third archive the whole time |
| **The Christian Baptist**, 7 vols | 1823–30 | archive.org `the-christian-baptist-1823-1830` | Campbell's periodical — the movement arguing itself into existence |
| ~~**Ellen G. White**, *Patriarchs and Prophets*~~ | 1890 | archive.org `patriarchsprophe0000mrse` | **Not wanted** since 2026-12-15: the Adventists are out of scope (*Captain's rules*) |
| **Jan Hus**, *De Ecclesia* (trans. D. S. Schaff) | 1915 | archive.org `deecclesiachurch00husj` | The Hussite family, which has nothing. An English translation by the same Schaff whose *Creeds* this corpus already ingests |
| **Samuel Morland**, *History of the Evangelical Churches of the Valleys of Piemont* | 1658 | archive.org `historyofevangel00morl` | The Waldensian confession **in English**, from 1658. `ingest_schaff.py` refused the Piedmont confession for being French; this is the same document in a language the corpus can use |
| **Nestorius**, *The Bazaar of Heracleides* (trans. Driver & Hodgson) | 1925 | archive.org `nestoriusbazaaro0000nest` | The Church of the East — an entire *branch* with no sources. Nestorius in his own defence |
| **G. P. Badger**, *The Nestorians and their Rituals* | 1852 | archive.org `nestorianstheirr0001badg` | The same branch's liturgy and creed, in English |
| **F. E. Brightman**, *Liturgies Eastern and Western* | 1896 | archive.org `liturgieseastern0001febr_p2z8` | Eastern Orthodox is three documents and no liturgy. This is the standard critical edition of the Eastern rites |
| **Peter Mogila**, *The Orthodox Confession* (trans. Shann) | 1898 | archive.org `the-orthodox-confession-of-the-catholic-and-apostolic-eastern-church` | A Mogila source was **removed** from this corpus as unprovenanced paraphrase. This is the real edition, and would restore it properly |
| **Kebra Nagast** (trans. Budge) | 1922 | archive.org `kebranagast` | Oriental Orthodox holds one work. This is the Ethiopian national epic and a Tewahedo text |
| **Free Methodist Church**, *Doctrines and Discipline* | 1915, 1923 | archive.org `doctrinesanddisc00unknuoft`, `doctrinesdiscipl00free` | A Holiness body's own standard, not an antecedent |
| ~~**William Booth**, *In Darkest England and the Way Out*~~ | 1890 | archive.org `cihm_29082` | **Not wanted** since 2026-12-15: the Salvation Army keeps neither baptism nor the Lord's Supper and is out of scope (*Captain's rules*) |
| **Aimee Semple McPherson**, *This Is That* | 1923 | archive.org `thisisthatperson0000mcph` | Foursquare's founder. Pentecostal, and public domain |
| **The Book of Common Prayer**, 1662 text | 1662 | archive.org, 215 printings incl. `bookofcommonpray00chur_14` (1669) | Anglican liturgy. See the note below — the rights question here is not what it looks like |

### Public domain by date, not yet located as text

Each is out of copyright on the arithmetic. None has been found as a
transcription, and none should be listed as available until it has.

- **Assemblies of God**, *Statement of Fundamental Truths* (1916) — the
  confessional document of the largest Pentecostal body. archive.org has only
  later commentaries on it; the 1916 text needs finding.
- **Foursquare**, *Declaration of Faith* (McPherson, 1923).
- **The Apostolic Faith** (Azusa Street, 1906–1908) — periodical issues.
- **Charles Parham**, *A Voice Crying in the Wilderness* (1902).
- **Church of the Nazarene**, *Manual* (1908 and after) — archive.org's
  `Church of the Nazarene` creator search is swamped by sermon audio.
- ~~**C. H. Mackintosh**, *Notes on the Pentateuch*~~ — **ingested 2026-08-30**,
  all six volumes, with six volumes of his *Miscellaneous Writings*, Müller's
  *Narrative* in four parts and Groves's *Christian Devotedness*. All from
  **Project Gutenberg**, as proofread transcriptions. Three earlier surveys
  missed them because they queried CCEL and archive.org, and asked Gutenberg for
  *Darby* — the one Brethren author it does not have. `ingest_brethren.py`.
- **J. N. Darby**, *Collected Writings* — still absent, and the movement's
  central figure. Gutenberg has none of him; archive.org's copies are
  **lending-only**, so the scan exists and the text cannot be downloaded. A
  digitisation gap rather than a rights one.
  **Possibly not even that** (2026-12-14): Bible Truth Publishers and STEM
  Publishing both host the *Collected Writings* as text. Their terms of use
  are not checked yet.
- **The Church of the Brethren** (the Dunkers) — a separate Anabaptist-Pietist
  body that the taxonomy files under the same family name. Alexander Mack's
  *Rights and Ordinances* is not digitised anywhere found, so "Brethren" in this
  library means Plymouth, and the pack description says so.
- **Papal encyclicals through 1930** — *Rerum Novarum* (1891), *Aeterni Patris*
  (1879), *Pascendi* (1907), *Quas Primas* (1925), *Casti Connubii* (1930) —
  and the **Baltimore Catechism** (1885).

### The 1662 Prayer Book is a special case, and the entry here was wrong about it

**Update 2026-12-18:** a clean EEBO-TCP transcription is now built and checked
in draft PR #187, pending publication. The following records the earlier
rights/transcription distinction and failed routes.

`README.md` and `TODO.md` say there is no public-domain transcription. The
rights position is more specific than that. In the **United Kingdom** the 1662
text is under perpetual Crown copyright, exercised through letters patent held
by the Queen's Printer and the two university presses. That restriction is
**UK-only and does not reach a US-published corpus**, and the text was printed
in 1662 in any case.

So the Prayer Book is not a rights problem. It is a transcription problem: the
Society of Archbishop Justus hosts a complete transcription at
`justus.anglican.org`, which could not be fetched during this audit — the host
presented a certificate this environment would not verify — and archive.org has
215 printings as scans. Recorded as *transcription-blocked, rights clear*,
which is a different queue.

### Catechisms added 2026-12-14

`tools/ingest_catechisms.py` writes `tools/data/catechisms_units.json`:

- **The Catechism of the Church of England** (1662), from Schaff's *Creeds of
  Christendom* III (1877) via CCEL. English only in Schaff, so his parallel
  columns are not a problem here. American spelling; footnote markers
  removed; one scanning error ("Dost them not") corrected in `CORRECTIONS`.
- **Baltimore Catechism Nos. 1 and 2** (1885), Project Gutenberg 14551 and
  14552, read from archive.org's Gutenberg collection. Lessons only. The
  transcription is of a 1977 printing that updated one answer (the fast
  before Communion) and says so in a bracketed note, which is kept.
- **Baltimore Catechism No. 3** (Kinkead's edition, imprimatur 1921),
  Project Gutenberg 14553, the same way. 1,400 questions, one unit each; the
  No. 2 cross-references in braces and the transcriber's notes left out; one
  lost "A." restored at Q. 630. The reprint's Q. 905 and 906 give the 1964
  one-hour fast, as the record's notes say.

Not added, and why: Stump's and Sverdrup's explanations of Luther's Small
Catechism (Gutenberg 9912 and 36081) are textbooks by figures who are not
pivotal to Lutheranism, so they fall outside the library's scope rule (official
texts or pivotal figures). *Since 2026-12-20 study aids are in as a rule (rule
2 above), and an explanation of a catechism is one, so these two can be
reconsidered.* **Wanted since 2026-12-20:** Captain, "Let's add them
back". Ingested the same day; see the next section. Boyce's and Broadus's Baptist catechisms are on
`www.reformedreader.org`, which is blocked from the environment that did this.
The rest of the list, with sources, is in `docs/handoff-2026-12-14.md` and the
Council catechisms doc.

### Explanations of Luther's Small Catechism, ingested 2026-12-20

`tools/ingest_catechism_explanations.py` writes
`tools/data/catechism_explanations_units.json`. Loaded into the full corpus on
2026-12-21; the packs were published as `corpus-v21` on 2026-12-22.

- **Joseph Stump, *An Explanation of Luther's Small Catechism*** (title page
  1910), Project Gutenberg 9912. 78 units: his preface, Luther's preface, the
  Small Catechism by commandment, article and petition, then the 37 chapters.
  Rights: written in English, so there is no translation; the preface is dated
  Reformation Day 1907 and the title page 1910. The book prints no date of
  first publication.
- **H. U. Sverdrup, *Luther's Small Catechism Explained in Questions and
  Answers***, translated by H. A. Urseth, Project Gutenberg 36081. 432 units:
  the translator's preface, the Small Catechism, then 388 numbered questions,
  one unit each. Rights: the Norwegian abridged edition is of 1897, the
  translation copyright 1900, and this third edition 1906. The abridgement is
  the publishers' own, from a larger work by Sverdrup based on Pontoppidan;
  the preface says they also altered some answers to questions 244 to 252. The
  book prints only "H. U. Sverdrup"; Gutenberg's catalogue gives Harald Ulrik.

Every date is before the US line of publication plus 95 years, and the
ingester refuses to run if the book stops printing the dates it relies on.
Title pages, headings and transcriber's notes are the only text left out. The
pilcrows Stump's transcription types as "PP" are restored. That transcription
still has a few slips ("the Tea Commandments", "take as from this world"),
left as they are: correcting them needs a scan to check against.

### Confessions added 2026-12-14

`tools/ingest_schaff_more.py` writes `tools/data/schaff_more_units.json`, from
the same CCEL export of Schaff's *Creeds of Christendom* III as
`ingest_schaff.py` and through the same foreign-word gate (all five score
0.000 Latin, French and German). Its own units file, so loading it never
touches the three Schaff documents already published.

- **The Irish Articles of Religion** (1615), Anglican, 104 articles under
  Schaff's headings, a preface and the synod's decree. The canon list in
  Article 2 is set in two columns in Schaff and reads row by row here.
- **The Methodist Articles of Religion** (1784), Wesley's 25.
- **The New Hampshire Baptist Confession** (1833), 18 articles; proof-text
  markers removed.
- **The Declaration of the Congregational Union of England and Wales** (1833),
  7 preliminary notes, 20 principles of religion, 13 of church order.
- **The Oberlin Declaration** (1871) of the National Congregational Council.

Scan errors fixed in its `CORRECTIONS` (each must match once): "o£ the Church
of Home", three "l'" read for V, and a closing brace. Refused by the gate, so
not here: Lambeth Articles, Second Scotch Confession, Five Arminian Articles,
the Waldensian and Free Church of Geneva confessions. Left out on the
library's scope rule: the Auburn Declaration (Schaff: never an authoritative
confession) and the Quaker confession of 1675.

### Genuinely closed, and confirmed so

- **The Catechism of the Catholic Church** (1992) and the **Vatican II**
  constitutions — © Libreria Editrice Vaticana.
- **The Philokalia in English** — Kadloubovsky & Palmer (Faber, 1951) and
  Palmer/Sherrard/Ware (Faber, 1979–). Both British publications, both restored
  in the US by the URAA. There is no pre-1931 English Philokalia. Its
  constituent authors are reachable individually through the patristic corpus.
- **Modern theology** — Barth, Lewis, Packer, Sproul.
- **Gregory of Nyssa**, *Life of Moses* — Ferguson & Malherbe, 1978.
- **The Second Helvetic Confession**, 1966 translation — in copyright, and
  irrelevant now: Schaff's own English appendix of 1877 was ingested instead.

### Unresolved: the 1929–1963 renewal question

US works published in this window lost copyright unless renewed, and the large
majority were not. Two candidates turn on it — the English *Rudder / Pedalion*
(Cummings, 1957), which is the Orthodox canonical collection, and the standard
English **Schleitheim Confession** (Wenger's translation, *Mennonite Quarterly
Review*, 1945). Both would close a real gap. Neither may be claimed until the
renewal records are checked by hand, which the Stanford database supports and a
script here cannot reach.
