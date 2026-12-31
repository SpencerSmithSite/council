# Council

Bible & Christian Theology Research. Council is an offline-first app: browse a curated library of primary sources, search with full-text search, and ask theological questions with AI-powered answers grounded in the texts — all running locally on your device.

It is a native SwiftUI app on iPhone, iPad and Mac (`apple/`), built on Liquid
Glass, and a Flutter app on Android, Windows and Linux. The Flutter project no
longer builds for iOS or macOS. Both apps share one corpus, one set of packs
and the golden tests in `shared/golden/`, which hold their search, prompts and
packs to the same answers.

## Download

**[spencersmith.site/council/download.html](https://www.spencersmith.site/council/download.html)**
picks the right build for your device. The current release is
**[2026.12.29](https://github.com/SpencerSmithSite/council/releases/tag/v2026.12.29)**:

| Platform | Get it | Needs |
|---|---|---|
| iPhone & iPad | [TestFlight beta](https://testflight.apple.com/join/JZ1k29YE) | iOS 26 |
| Mac | [Council-macos.dmg](https://github.com/SpencerSmithSite/council/releases/download/v2026.12.29/Council-macos.dmg) (notarised) | macOS 26 |
| Android | [Council-android.apk](https://github.com/SpencerSmithSite/council/releases/download/v2026.12.29/Council-android.apk) | Android 7 |
| Windows | [Council-windows-setup.exe](https://github.com/SpencerSmithSite/council/releases/download/v2026.12.29/Council-windows-setup.exe) | Windows 10, x64 |
| Linux | [AppImage](https://github.com/SpencerSmithSite/council/releases/download/v2026.12.29/Council-linux-x86_64.AppImage) or [.deb](https://github.com/SpencerSmithSite/council/releases/download/v2026.12.29/Council-linux-amd64.deb) | x64, glibc 2.34 |

App releases are marked pre-release on purpose: the repository's "latest"
release is the library's content packs, which the app downloads from.

## What it does

Council ships with the King James Version — 1,189 chapters — and everything else is downloaded on request, starting with the creeds, councils, catechisms and confessions. That keeps the install small while the full library runs to **914 works and 628 million characters**.

Bundled: the King James Version, complete.

First download — **Creeds & Confessions**, 39.2 MB:

- Ecumenical creeds and councils — the acts themselves, not summaries: the
  creeds, canons and synodal letters of all seven ecumenical councils and
  eleven local synods, plus Trent's canons and decrees
- Confessions and catechisms (Augsburg, Westminster, Heidelberg, Dort, the
  Thirty-Nine Articles, both London Baptist confessions)
- Lutheran, Reformed, Catholic, Anglican, Baptist, Methodist and Eastern
  Orthodox standards

Downloadable from the **Browse** tab, or from Settings → Library → Manage
content:

| Collection | Works | Download |
|---|---|---|
| Creeds & Confessions | 135 | 39.2 MB |
| Brenton's Septuagint | 1 | 2.4 MB |
| Berean Standard Bible | 1 | 2.4 MB |
| Webster's Revision | 1 | 2.5 MB |
| Young's Literal Translation | 1 | 2.5 MB |
| American Standard Version | 1 | 2.5 MB |
| Darby Translation | 1 | 2.5 MB |
| Geneva Bible (1599) | 1 | 2.5 MB |
| Douay-Rheims (Challoner) | 1 | 2.8 MB |
| World English Bible | 1 | 3.0 MB |
| Restorationist | 2 | 0.1 MB |
| Oriental Orthodox | 1 | 0.1 MB |
| Pentecostal | 2 | 0.2 MB |
| Church of the East | 1 | 0.3 MB |
| Old Catholic | 2 | 0.7 MB |
| Moravian & Hussite | 3 | 0.8 MB |
| Holiness | 11 | 3.8 MB |
| Anabaptist | 10 | 4.3 MB |
| Brethren | 17 | 5.6 MB |
| Lutheran | 37 | 9.7 MB |
| Anglican | 27 | 10.2 MB |
| Eastern Orthodox | 78 | 12.0 MB |
| Methodist & Wesleyan | 31 | 12.3 MB |
| Catholic | 146 | 32.0 MB |
| Baptist | 89 | 101.8 MB |
| Reformed & Presbyterian | 167 | 119.4 MB |
| Ante-Nicene Writers | 46 | 5.3 MB |
| Medieval Theology | 5 | 7.9 MB |
| Nicene & Post-Nicene Writers | 131 | 26.1 MB |
| Church Fathers | 360 | 50.5 MB |
| Leo XIII | 30 | 0.8 MB |
| John Bunyan | 4 | 0.9 MB |
| Athanasius | 20 | 1.4 MB |
| Gregory of Nyssa | 15 | 1.4 MB |
| Origen | 8 | 1.9 MB |
| Tertullian | 33 | 2.2 MB |
| Martin Luther | 25 | 4.7 MB |
| Richard Baxter | 6 | 5.1 MB |
| Thomas Aquinas | 5 | 7.9 MB |
| John Chrysostom | 36 | 8.5 MB |
| Jonathan Edwards | 7 | 10.1 MB |
| Augustine of Hippo | 48 | 12.8 MB |
| John Owen | 31 | 13.8 MB |
| Matthew Henry | 6 | 24.0 MB |
| John Calvin | 52 | 31.1 MB |
| Charles Spurgeon | 74 | 93.1 MB |
| Maclaren's Expositions of Holy Scripture | 15 | 12.4 MB |
| The Expositor's Bible | 49 | 22.1 MB |
| Bible Reference | 2 | 0.5 MB |

Forty-nine collections over sixty shared fragments, 394 MB in
all. The same collections as standalone files would be 720 MB — no work is
downloaded twice, however many collections it belongs to, which is why the
big authors have a fragment each rather than sitting inside their tradition's.

The full library spans:

- Ten English Bibles: the King James, Geneva (1599), Douay-Rheims, Webster's
  Revision, Brenton's Septuagint, Young's Literal, Darby, the American Standard,
  the World English and the Berean Standard
- Early Church Fathers (Athanasius, Augustine, Chrysostom, Origen, and more)
- Medieval scholastics (Aquinas)
- Reformation (Calvin's *Institutes* and commentaries, Luther, Knox)
- Puritan and Reformed (John Owen's complete works, Edwards, Baxter, Manton,
  Watson, Flavel, Charnock, Matthew Henry's commentary, Hodge's *Systematic
  Theology*)
- Baptist (Spurgeon's sermons and *The Treasury of David* on all 150 psalms,
  Bunyan, Gill, both London confessions)
- Eastern Orthodox (Philaret's *Longer Catechism*, the Confession of
  Dositheus, the *Book of Needs*)
- Catholic (Aquinas, Trent, Vatican I including papal infallibility, all
  thirty of Leo XIII's encyclicals, Thomas à Kempis)
- Anglican and Methodist (Ryle, Newton, William Law, Wesley's sermons and
  New Testament Notes, Whitefield)
- Holiness (Wesley on Christian perfection, Finney, Hannah Whitall Smith)
- Anabaptist (the Dordrecht Confession, the complete works of Menno Simons,
  van Braght's *Martyrs Mirror*)
- Oriental Orthodox (1 Enoch, scripture in the Ethiopian and Eritrean Tewahedo
  churches)
- Church of the East (Badger's *Nestorians and their Rituals*, vol. II — an
  Anglican's study, but built from that church's own service books and from
  Abdisho's creed)
- Restorationist (Thomas Campbell's *Declaration and Address*, the *Last Will
  and Testament of the Springfield Presbytery*)
- Moravian and Hussite (Hus's *De Ecclesia*, Comenius's *Labyrinth of the
  World*)
- Old Catholic (the Declaration of Utrecht)
- Pentecostal (the Pentecostal Holiness Church's Basis of Union of 1917, the
  Church of God's *Book of Doctrines* of 1922)
- Brethren (Mackintosh's *Notes on the Pentateuch*, Müller's *Narrative*,
  Groves's *Christian Devotedness*)
- Ecumenical creeds and councils (Nicene, Chalcedon, the Seven Councils)
- Confessions and catechisms (Westminster, Heidelberg, Augsburg, Dort, and more)

**Who counts as a tradition here** is settled by two tests. The first is
applied to doctrinal content rather than to creedal form: a body is covered if
it holds the Trinity, the full deity and humanity of Christ, and the
incarnation, atoning death and bodily resurrection. That is deliberately not a
creedalism test — the Brethren and the Restorationists decline to recite creeds
and teach what the creeds state, so they are in. The second is that a body is a
church by its marks: it keeps baptism and the Lord's Supper and has pastors
with authority in the church. The Quakers are out on the second test, and the
Adventists are out because the movement rests on Ellen G. White as a prophet.
The rules, the groups they exclude and the reason for each are in
[`tools/data/traditions.json`](tools/data/traditions.json) and `SOURCES.md`;
the library is organised branch → tradition, at 7 branches and 29 traditions.
Nineteen of those traditions hold text today, and **every one of the seven
branches does**. The ten still empty are mostly bodies whose defining documents are
twentieth-century and in copyright. The rest are defined and empty, and the shelf shows
a tradition only once it has something in it — an empty family is a piece of
work that has not been done, not a section a reader has to walk past.

It stops where the public domain does. Modern theology is not here — no Barth,
Lewis, Packer or Sproul — and neither is post-Vatican II Catholicism: the
Catechism and the Vatican II constitutions are in copyright and there is no way
around that.

Pentecostalism is a different case, and this file used to get it wrong. It is
here — the Pentecostal Holiness Church's Basis of Union of 1917 and the Church
of God's *Book of Doctrines* of 1922 — but thinly, and not because anything is
closed. The Assemblies of God *Statement of Fundamental Truths* (1916) and the
Foursquare *Declaration of Faith* (1923) are long out of copyright and simply
have not been digitised by anyone. The second-largest Christian movement in the
world is under-represented here for want of a scanner, not a licence.

The traditions that are here are not all here to the same depth. Oriental
Orthodox is one work, Anabaptist is a martyrology with no systematics, and
Eastern Orthodox is three documents. Holiness is a subtler case of the same
thing: its own denominations — Nazarene, Wesleyan, Free Methodist — wrote their standards in the twentieth century, so the pack
holds the teaching they came out of and not the bodies themselves. Each pack
says so in its own description rather than implying coverage it does not have. Nothing is generated to fill
those gaps; `tools/prune_bylined_sources.py` exists because some of it once
was, and was removed. See `SOURCES.md`.

The **Ask** tab uses RAG (retrieval-augmented generation): your question is matched against the library by full-text search *and* semantic search over on-device embeddings, the results are fused, and the passages are passed to whichever model you have configured — or shown on their own, if you would rather not use AI at all. The model is told to answer only from those passages and cite only them; an answer that cites a source it wasn't given says so in amber under it. Council quotes what an author said, and never answers in a dead author's voice.

Around the library:

- **Home** greets you with a verse and a catechism question each day
  (Westminster Shorter, Heidelberg, Luther's Small, Spurgeon's or Philaret's),
  answer one tap away, and keeps your place under Continue reading.
- **Reading plans** on Home: the Bible in a year, M'Cheyne's calendar (Old
  and New Testament each day), the New Testament in 90 days, the Psalms in a
  month, or any work at your own pace. Tick off any day
  from the list of every day, and choose whether a plan waits for you or goes
  by the date.
- **Search or Ask within one author or work** with the "Whole Library"
  control, or from a work's menu on the shelf. Search puts a line typed as
  written first, and marks each result Exact or Close.
- **About this verse**: select a verse in the King James, World English,
  American Standard, Berean Standard, Webster's, Young's, Darby, Geneva or
  Douay-Rheims Bible or the Septuagint to see the verses related to it, the
  commentaries on it, and the creeds, confessions, catechisms, Fathers and
  sermons that cite it, from the collections you have downloaded.
- **Is this quote real?** Put a quotation in quote marks in Search and
  Council says whether the library has it word for word, nearly, in part or
  not at all, and who actually wrote it.
- **Export** your notes, highlights and bookmarks to one Markdown file, from
  Notes or Settings.
- **Highlights, notes and bookmarks** stay on the words you marked, even when
  the library's text is corrected later.
- **Read Aloud**, offline, with the system's voices, on-device voices, or
  cloud voices on your own key.
- **Themes**: Quiet is the house theme, white by day and blue-grey by night,
  with an accent picker, beside a short list of calmer themes and High
  Contrast.

## Running the app

On Android, Windows and Linux, all you need is
[Flutter](https://flutter.dev/docs/get-started/install) (3.x+):

```bash
flutter run -d linux    # or android, windows
```

On iPhone, iPad and Mac, open the native app in Xcode. `apple/README.md` has
the details. The Flutter project no longer builds for iOS or macOS.

Nothing else is required to read. The King James Version is bundled, search is
local, and the app works offline with no AI configured at all.

Answers need a backend, chosen during onboarding or later from Settings → AI.
A reader who has chosen nothing starts on whichever of the first two the device
can offer:

- **This device's built-in AI** — Apple Intelligence, on an iPhone or Mac that
  has it. Nothing to install, no account, no key.
- **A downloaded local model** — one download, then it runs on-device. You pick
  the size; a 32-bit phone is not offered one, because it cannot run it.
- **[Ollama](https://ollama.com/)** — a model on this machine or one reached
  over your network. Host and model are both configurable.
- **Your own API key** — Claude, ChatGPT, Gemini or Grok, billed to your own
  account, or **Custom**: any OpenAI-compatible server (Maple AI and others),
  by address, key and model. The only option that sends a question off the
  device, unless the server is on your own machine or network.

The downloadable models come from a published list (`models/catalogue.json`),
so newer models reach the apps without a release and a downloaded model is
upgraded in the background.

## Tech stack

| Layer | iPhone, iPad, Mac (`apple/`) | Android, Windows, Linux (Flutter) |
|---|---|---|
| UI | SwiftUI, Liquid Glass, iOS/macOS 26+ | Flutter (Dart), Material 3 |
| Database | SQLite via GRDB.swift | SQLite via `sqflite` |
| Full-text search | SQLite FTS5 | SQLite FTS5 |
| Embeddings | ONNX Runtime (vendored Swift package), all-MiniLM-L6-v2 | ONNX Runtime, the same model file |
| Local model | Apple Foundation Models, or Qwen via MLX (`mlx-swift-lm`) | Qwen via LiteRT (`flutter_gemma`) |
| Other backends | Ollama, cloud API key, Custom | Ollama, cloud API key, Custom |
| Settings and keys | UserDefaults, Keychain | `shared_preferences`, `flutter_secure_storage` |

RAG retrieval is the same in both: FTS5 fused with semantic search over
on-device embeddings.

## Screens

Four areas, each a thing the reader does:

- **Home** — the day's verse and catechism question, and Continue reading
- **Library** — the installed shelf and the reader itself, with full-text
  search. The shelf is arranged branch by branch (the undivided church, then
  each split in the order it happened, then the Reformation families), with
  each tradition collapsible inside its branch. Collections, where packs are
  added and removed, opens from here (its own sidebar item on iPad and Mac)
- **Ask** — put a question to the corpus and get an answer with citations
- **Notes** — notes and highlights, and Export, with bookmarks and chat
  history beside them on iPhone, iPad and Mac (the Flutter app opens those
  two from its sidebar)

Settings is behind the gear beside Home's greeting and at the foot of the
sidebar where there is one.

## The website

Council's site is at **<https://spencersmith.site/council>**, and its source
lives in [`SpencerSmithSite/spencersmith.site`](https://github.com/SpencerSmithSite/spencersmith.site)
under `public/council/` — plain static HTML alongside the rest of that site.

The one piece that lives *here* is the catalogue generator, because it needs the
corpus and imports `build_packs`, so the Sources page can never disagree with
what the app actually ships:

```bash
gunzip -k assets/theology.db.gz          # if the DB isn't unpacked
python3 tools/export_catalogue.py --out /path/to/spencersmith.site/public/council/assets/data/sources.json
```

Re-run it after any corpus rebuild and commit the JSON in the site repository.
Each card is built from the provenance already recorded against the source plus
**an excerpt of that work's own opening text** — never a written summary, for the
reason set out in `SOURCES.md`.

## Licence

Council is free and open source software, released under the
[GNU General Public License v3.0](LICENSE) (GPL-3.0-or-later). Anyone may use,
study, change and share the code, but anything built from it and distributed
must be released under the same licence, with its source. It cannot be taken
closed source.

The licence covers Council's own code. Everything else keeps its own terms:
third-party libraries and the on-device embedding model under their own
licences, the fonts under the SIL Open Font License (the licence files sit
beside them in `assets/fonts/`), and the texts in the library, which are public
domain as set out in [`SOURCES.md`](SOURCES.md).
