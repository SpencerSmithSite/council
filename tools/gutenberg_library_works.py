"""What `ingest_gutenberg_library.py` takes from Project Gutenberg, and why.

One entry per work: what it is, the year the public-domain claim rests on, and
any setting its layout needs. Settings, all optional:

  gap         blank lines that open a division (default 4)
  head        a pattern that opens a division wherever it stands
  start/stop  the first division kept, and the first one not kept
  drop/only   divisions left out, or the only ones taken, by heading
  pages       page marks to remove: "pg" for [Pg 12], "brace" for {12}
  strip       typographic marks besides _italics_ to remove
  define/mark/heading_only   how the book sets its footnotes
  first_line  name a hymn that has only a number by its first line
  head_gap    blank lines needed before a `head` match (default 1)
  keep        divisions kept that would otherwise read as front matter
  rename, replace   (pattern, text) pairs, for a title or for the raw text
  retitle     the same, for the finished titles of units
  merge       divisions joined to the one before, by heading
  parents     False: never put the part's name before the chapter's; "next":
              only where a chapter follows it at once
  references  add to a sermon's title the passage its contents page gives it
  capitals    words set in capitals inside a title brought down to ordinary case
  tables      printed tables to rows; drawn charts and family trees left out
  items, subhead, smallest, always, whole
              how a long division is cut: at numbered items, at a sub-heading
              pattern, no piece under this many characters, even when short,
              or by length alone
  parent, flat, untitled, sliver, no_adverts
              small corrections to how headings nest and to what counts as
              front matter, a stub or a bookseller's list
  basis, printed, not_renewed
              the ground for the rights claim, and words the file must contain
  prepare, piece, skip, tail
              used by the readers below
  reader      a function in gutenberg_library_readers.py, for a book that is
              not chapters at all: dictionaries, a gazetteer, a harmony
"""

import re

GROUPS = ["gutenberg_library", "expositors_bible", "maclaren_expositions",
          "wesley_works", "whitefield_works"]

LEFT_OUT = {
    34981: "Orthodox Daily Prayers: a 1982 printing, and the file gives no reason it is free",
    10553: "Tyndale's New Testament: Gutenberg marks this edition copyrighted",
    70790: "Spiritual Exercises: Coppens's 1916 adaptation, not Ignatius's text",
    19690: "Newman's Apologia: 22088 is the fuller edition of the same work",
    39819: "Expositor's Bible index: page numbers into printed volumes",
    59743: "Wesley's Works 1: Sermons on Several Occasions, already in Council",
    63452: "Wesley's Works 2: the same",
    63909: "Wesley's Works 3: the same",
    68742: "Wesley's Works 5: extracts from William Law",
    71946: "Wesley's Works 6: extracts from William Law",
    73261: "Wesley's Works 7: extracts from William Law, and Thomas a Kempis",
    73353: "Wesley's Works 8: Kempis, Norris, Francke and Scougal, abridged",
    73617: "Wesley's Works 11: lives of Haliburton, de Renty and Walsh by others",
    73657: "Wesley's Works 12: lives of Walsh and Brainerd by others",
    77034: "Whitefield's Works 5: Sermons 1-31, all in Council's Selected Sermons of George Whitefield",
    73797: "Wesley's Works 13: Brainerd's letters, and journals by others",
}

WORKS = []


def add(group, number, title, author, when, tradition, kind, published, **more):
    WORKS.append({"group": group, "id": number, "title": title, "author": author,
                  "date": when, "tradition": tradition, "kind": kind,
                  "published": published, **more})


def lib(*args, **more):
    add("gutenberg_library", *args, **more)


RENEWALS = ("no renewal found in the US Copyright Office renewal records for {} as "
            "transcribed on Project Gutenberg, checked 2026-12-21, so its first term "
            "ran out ({})")

# --- Official teaching -------------------------------------------------------

lib(66484, "The Doctrines and Discipline of the Colored Methodist Episcopal Church",
    "Colored Methodist Episcopal Church", "1918", "Methodist", "Discipline", 1918,
    basis="revised edition published 1918", printed=["REVISED EDITION 1918"],
    strip="=+", smallest=250, always=True,
    notes="The church's name since 1954 is the Christian Methodist Episcopal Church.")

lib(61614, "The Apostolic Tradition of Hippolytus", "Hippolytus", "c. 215",
    "Early Church", "Church Order", 1934, translator="Burton Scott Easton",
    printed=["Copyright 1934, Cambridge University Press"],
    not_renewed="translation published 1934; " + RENEWALS.format("1961 and 1962", "1962"),
    notes="Translated with an introduction and notes, which are kept.")

lib(76498, "Evangelical Lutheran Hymn-Book (Abridged Edition)",
    "Evangelical Lutheran Synod of Missouri, Ohio, and Other States", "1927",
    "Lutheran", "Hymnal", 1927, basis="copyright 1927", printed=["Copyrighted 1927"],
    gap=4, head=r"^\d{1,3}$", first_line=True, smallest=700, start=r"^the order of morning",
    notes="The words only, in the abridged edition, with the synod's orders of service.")

for number, name, year, printed in (
        (27848, "Hymns of the Greek Church", 1900, []),
        (28479, "Hymns from the East", 1907, []),
        (29480, "Hymns from the Morningland", 1911, ["1911"]),
        (31157, "Hymns from the Greek Office Books", 1904, ["MCMIV"])):
    lib(number, name, "John Brownlie", str(year), "Eastern Orthodox", "Hymnal", year,
        translator="John Brownlie", printed=printed, first_line=True, flat=True,
        drop=r"press notices|index|hymnological works|crown 8vo",
        # Its index of first lines, at the back, and the list of his other books.
        # In two of the others that index stands in front, before the hymns.
        stop=r"^index of first lines" if number == 31157 else None,
        notes="English hymns by a Church of Scotland minister, translated or "
              "suggested from the service books of the Greek Church.")

lib(50040, "The Rule of St. Benedict", "Benedict of Nursia", "c. 530", "Catholic",
    "Rule", 1948, translator="Leonard J. Doyle",
    not_renewed="translation published 1948; " + RENEWALS.format("1975 and 1976", "1976"),
    notes="The dates over each portion are the days on which it is read aloud.")

# --- Pivotal figures ---------------------------------------------------------

lib(38116, "Letters from Rome on the Council", "Johann Joseph Ignaz von Döllinger",
    "1869-1870", "Old Catholic", "Letters", 1870,
    basis="authorised English translation published 1870", printed=["1870"],
    mark="paren", heading_only=("number",), drop=r"^advertisement",
    notes="Published in the Allgemeine Zeitung over the name Quirinus during the "
          "First Vatican Council, from letters sent to Döllinger from Rome.")

lib(77359, "Letters of John Huss Written During His Exile and Imprisonment", "Jan Hus",
    "1846", "Moravian", "Letters", 1846, translator="Campbell Mackenzie",
    basis="this English translation published 1846", printed=["MDCCCXLVI"], strip="=+",
    drop=r"^works published|^letters$",
    notes="With Martin Luther's preface, and Émile de Bonnechose's introduction "
          "and notes.")

LUTHER = "Martin Luther"
lib(48193, "Commentary on Genesis, Vol. I: Luther on the Creation", LUTHER, "1535-1545",
    "Lutheran", "Commentary", 1904, translator="John Nicholas Lenker",
    basis="this translation published 1904", printed=["COPYRIGHT, 1904"],
    notes="Chapters 1 to 4. Based on Henry Cole's translation, revised.")
lib(27978, "Commentary on Genesis, Vol. II: Luther on Sin and the Flood", LUTHER,
    "1535-1545", "Lutheran", "Commentary", 1910, translator="John Nicholas Lenker",
    basis="this translation published 1910", printed=["Copyright, 1910"],
    notes="Chapters 4 to 9.")
lib(1549, "Commentary on the Epistle to the Galatians", LUTHER, "1535",
    "Lutheran", "Commentary", 1939, translator="Theodore Graebner",
    not_renewed="this abridged translation published about 1937 to 1939; "
                + RENEWALS.format("the years its renewal fell due", "1965 to 1967"),
    gap=4, head=r"^VERSES?\.? \d+",
    notes="Abridged by the translator, Theodore Graebner, whose preface says so.")
lib(28464, "Epistle Sermons, Vol. II: Epiphany, Easter and Pentecost", LUTHER, "1909",
    "Lutheran", "Sermon", 1909, translator="John Nicholas Lenker",
    basis="this translation published 1909", printed=["Copyright, 1909"],
    notes="From Luther's Church Postil.")
lib(30619, "Epistle Sermons, Vol. III: Trinity Sunday to Advent", LUTHER, "1909",
    "Lutheran", "Sermon", 1909, translator="John Nicholas Lenker",
    basis="this translation published 1909", printed=["Copyright, 1909"],
    notes="From Luther's Church Postil.")
lib(29678, "The Epistles of St. Peter and St. Jude Preached and Explained", LUTHER,
    "1523-1524", "Lutheran", "Commentary", 1859, translator="E. H. Gillett",
    basis="this translation published 1859", printed=["in the year 1859"])
lib(75892, "A Manual of the Book of Psalms", LUTHER, "1837", "Lutheran", "Commentary",
    1837, translator="Henry Cole", basis="this translation published 1837",
    printed=["MDCCCXXXVII"], drop=r"^the printer$|^now first|^published",
    notes="Luther's summaries of the Psalms.")

PHILADELPHIA = dict(basis="this translation copyright 1915", printed=["Copyright, 1915"],
                    translator="Philadelphia Edition (A. J. Holman Company)")
OWN_WORK = "From the Works of Martin Luther, Philadelphia Edition, vol. {}. The editors' " \
           "introduction and notes are kept; their marginal summaries are not."

# A volunteer's asides on the printing, set inside the author's sentences.
TRANSCRIBER = [(r"\s*\[tr\.\s+note:[^\]]*\]", "")]
CALVIN = dict(translator="David Constable", basis="this translation published 1858",
              printed=["in the year 1858"], drop=r"^calvin.s letters\W*$",
              rename=[(r"^(?=[IVXLC]+\. — )", "Letter ")])
lib(45423, "Letters of John Calvin, Vol. I", "John Calvin", "1528-1545", "Reformed",
    "Letters", 1858, notes="Compiled and annotated by Jules Bonnet.",
    replace=[(r"^ *_STEREOTYPED BY_[^\n]*\n[^\n]*$", "")], **CALVIN)
lib(45463, "Letters of John Calvin, Vol. II", "John Calvin", "1545-1553", "Reformed",
    "Letters", 1858, notes="Compiled and annotated by Jules Bonnet.", **CALVIN)
lib(40886, "The Works of John Knox, Vol. 2 (of 6)", "John Knox", "1559-1567", "Reformed",
    "History", 1895, basis="David Laing's edition, published 1846 to 1864, reprinted 1895",
    printed=["MDCCCXCV"], drop=r"^index", parents=False,
    rename=[(r"^The Preface$", "The Confessioun of Faith")],
    retitle=[(r"^The Confessioun of Faith: (?=The (?:Act|Meanyng|Prayer|Last|Quene)|Pleis)",
              "The Third Booke of the Progresse of Trew Religioun: "),
             (r"^The Preface — To the Buke of Discipline: ", "The Buke of Discipline: ")],
    notes="Books III to V of the History of the Reformation, in Knox's own spelling, "
          "with the Scots Confession and the First Book of Discipline inside Book III. "
          "Book V is by a continuator. Laing's notes are kept.")

lib(654, "Grace Abounding to the Chief of Sinners", "John Bunyan", "1666", "Baptist",
    "Autobiography", 1905, basis="written 1666; this edition 1905", printed=["1905"],
    define=("bracket", "word"), mark="brace", heading_only=("brace",),
    replace=[(r"^\{7\}  The marginal summaries have not been included in this Project\nGutenberg eText\.—DP\.\n", ""),
             (r"summaries\{7\}|\{7\}(?=[\s.,])", "")],
    notes="With A Relation of My Imprisonment, and the early continuation of his life.")

BAXTER = dict(basis="written 1673; this text is the 1846 edition", tradition="Reformed")
for number, part, extra in (
        (41633, "Part 1: Christian Ethics", {"drop": r"^=?soli deo|^a christian directory|^the practical works", "parents": "next"}),
        (43800, "Part 2: Christian Economics", {}),
        (44655, "Part 3: Christian Ecclesiastics", {}),
        (43967, "Part 4: Christian Politics", {"drop": r"^end of vol"})):
    lib(number, f"A Christian Directory, {part}", "Richard Baxter", "1673", "Reformed",
        "Treatise", 1846, basis="written 1673; this text is the edition of 1846", **extra)

lib(34736, "True Christianity", "Johann Arndt", "1605-1610", "Lutheran", "Treatise", 1868,
    translator="Anton Wilhelm Böhm", basis="this edition of the 1712 translation published 1868",
    printed=["1868"], heading_only=("number",), mark="paren", head=r"^Chapter [IVXL]+\.$",
    notes="Böhm's translation as revised by Charles F. Schaeffer, whose introduction is kept.")

lib(35110, "An Essay on the Development of Christian Doctrine", "John Henry Newman", "1845",
    "Catholic", "Treatise", 1890, basis="written 1845, this edition's preface dated 1878",
    printed=["February 2, 1878"], strip="=+",
    define=("bracket",), heading_only=(), notes="The text of the 1878 edition.")
lib(22088, "Apologia Pro Vita Sua", "John Henry Newman", "1864", "Catholic", "Autobiography",
    1890, basis="written 1864, this edition 1890", printed=["1890"],
    keep=r"^i make these extracts")
lib(34022, "An Essay in Aid of a Grammar of Assent", "John Henry Newman", "1870", "Catholic",
    "Treatise", 1874, basis="written 1870, this edition 1874", printed=["1874"],
    heading_only=("number",), mark="paren")
for number, roman, last in ((24256, "VII", "VII"), (24284, "VIII", "VIII")):
    lib(number, f"Parochial and Plain Sermons, Vol. {roman}", "John Henry Newman", "1868",
        "Catholic", "Sermon", 1891, basis="first published 1868, this printing 1891",
        printed=["1891"], start=r"^sermon i\b",
        notes="Preached while Newman was vicar of St Mary's, Oxford, before he became "
              "a Catholic, and republished by him afterwards.")

lib(8120, "The Life of St. Teresa of Jesus", "Teresa of Ávila", "1565", "Catholic",
    "Autobiography", 1904, translator="David Lewis",
    basis="this translation published 1870, this edition 1904", printed=["1904"],
    gap=3, head=r"^Relation 1\.$", prepare="notes_after_chapters",
    drop=r"^annals|^the life of ?(?:st|$)",
    notes="With the Relations, and the notes of Lewis and of Benedict Zimmerman.")
lib(16772, "The Story of a Soul", "Thérèse of Lisieux", "1898", "Catholic", "Autobiography",
    1922, translator="Thomas N. Taylor", basis="this translation published 1912, this edition 1922",
    printed=["1912"], gap=4, head_gap=2,
    head=r"^(?:CHAPTER [IVX]+\b.*|DEDICATION|PREFACE|PROLOGUE.*|[IVX]+|[A-Z\"][A-Z' :,.\"!?-]{5,})$",
    parent=r"^(?:Letters? |Letters$)", drop=r"^note to this|^soeur therese of|^nihil|^end of the auto|^dedication.{0,3} preface",
    rename=[(r"^The Autobiography of Soeur Therese.*$", "Autobiography")],
    notes="With the Counsels and Reminiscences, letters, prayers and selected poems.")
lib(7403, "Letters of Catherine Benincasa", "Catherine of Siena", "1370-1380", "Catholic",
    "Letters", 1905, translator="Vida Dutton Scudder", basis="this translation published 1905",
    drop=r"^table of persons", head=r"^TO [A-Z][A-Z .,'-]{6,}", head_gap=2,
    notes="A selection, with the translator's introductions.")
lib(72411, "The Glories of Mary", "Alphonsus Liguori", "1750", "Catholic", "Treatise", 1852,
    basis="this translation published 1852", printed=["in the year 1852"])
lib(38326, "The Ecclesiastical History of the English People", "Bede", "731", "Early Church",
    "History", 1907, translator="A. M. Sellar", basis="this translation published 1907",
    printed=["1907"], heading_only=("number",), mark="paren", head=r"^Chap\. [IVXL]+\. ",
    notes="A revision of J. A. Giles's translation, with the translator's life of Bede and notes.")
lib(25761, "The Life of St. Malachy of Armagh", "Bernard of Clairvaux", "c. 1149", "Catholic",
    "History", 1920, translator="H. J. Lawlor", basis="this translation published 1920",
    printed=["1920"], drop=r"^principal auth|^names of irish",
    tables=True, head=r"^SERMON I+\.?$", rename=[(r"^Here begins the life of Malachy the Bishop — ", "")],
    notes="With Bernard's letters and sermons on Malachy, and the translator's introduction and notes.")
lib(58783, "The Letters of S. Ambrose, Bishop of Milan", "Ambrose", "379-397", "Early Church",
    "Letters", 1881, translator="H. Walford", basis="this translation published 1881",
    printed=["1881"], heading_only=("dash",), drop=r"^epistola |^printed|^to the memory|^the$|^index",
    notes="The Library of the Fathers edition of all ninety-one letters, except V and VI, which it "
          "prints in Latin only. The Letters already in Council are the Nicene and Post-Nicene "
          "Fathers' selection.")

# --- Study aids --------------------------------------------------------------

for number, vol, printed in ((59133, "I", ["1814"]), (62149, "II", ["1814"]),
                             (64185, "III", ["1815"]), (65484, "IV", ["1815"])):
    lib(number, f"A Body of Divinity, Vol. {vol}", "Thomas Ridgley", "1731-1733", "Reformed",
        "Catechism Exposition", 1815, basis="written 1731 to 1733, this edition 1814 to 1815",
        rename=[(r"^Quest\.? [^—]* — (?=Quest)", ""), (r"^Quest\.? [^—]* — QUEST", "Quest"), (r"^QUEST", "Quest")],
        parents="next", define=("word",), drop=r"^now in press|^_?district of|^index",
        stop=r"^dr\. scott.s\b",     # vol. III's back page sells another book
        notes="Lectures on the Westminster Larger Catechism, with the American editor James P. "
              "Wilson's notes.")

for number, vol in ((44035, "1"), (44555, "2"), (45283, "3")):
    lib(number, f"Systematic Theology, Vol. {vol}", "Augustus Hopkins Strong", "1907", "Baptist",
        "Systematic Theology", 1907 if vol != "3" else 1909, basis="this edition published 1907 to 1909",
        drop=r"^index|^christo deo|^indexes|^.the eye sees only", smallest=2500, parent=r"^Part [IVX]+\.",
        subhead=r"^(?:(?:Section )?[IVX]+\.|\d+\.) .{3,110}[.?]$")
lib(26909, "Historical Introductions to the Symbolical Books of the Evangelical Lutheran Church",
    "F. Bente", "1921", "Lutheran", "Introduction", 1921,
    basis="published in the Concordia Triglotta, 1921",
    head=r"^(?:[IVX]+\. .{3,120}|\d+\. .{3,140}\.)$", parent=r"^[IVX]+\. ", replace=TRANSCRIBER)
lib(14554, "An Explanation of the Baltimore Catechism of Christian Doctrine", "Thomas L. Kinkead",
    "1891", "Catholic", "Catechism Exposition", 1921, basis="approved 1891, this printing 1921",
    printed=["September 5, 1891"], gap=3, items=r"^\*?(\d+) Q\. (.+?)(?= A\. |$)", drop=r"^nihil|^general index",
    notes="Known as Baltimore Catechism No. 4. Written for teachers: the catechism's own questions "
          "and answers, each followed by an explanation.")
lib(53465, "Lessons in the Small Catechism of Dr. Martin Luther", "George Mezger", "1923",
    "Lutheran", "Catechism Exposition", 1923, printed=["1923."], head=r"^LESSON \d+\.$",
    start=r"^lesson 1\.", replace=TRANSCRIBER)
lib(13652, "Exposition of the Apostles' Creed", "James Dodds", "1896", "Reformed",
    "Creed Exposition", 1896, printed=["February_ 1896"], drop=r"^some books|^though i am",
    start=r"^editorial note",
    # The list stands between the appendix and the author's own footnotes.
    replace=[(r"^TRANSCRIBER'S CHANGES:--\s+(?:^Footnote \d+ amended from [^\n]*\n\s*)+", "")])

lib(53884, "A Biblical and Theological Dictionary", "Richard Watson", "1831", "Methodist",
    "Dictionary", 1832, basis="published 1831, this edition 1832", printed=["in the year 1832"],
    reader="dictionary", first="AARON", last_page=r"^AN ALPHABETICAL",
    tail=("Table of Proper Names", r"^AARON, ", r"^JEWISH WEIGHTS", r"^\W*(?i:transcriber)"),
    headword=r"^([A-ZÆŒÉ][A-ZÆŒÉË’' -]{1,60}?)(?=[,.;:]| \(|, or |\[| [a-zא-ת])",
    notes="Its science and geography are of 1831.")
lib(74523, "A Church Dictionary", "Walter Farquhar Hook", "1854", "Anglican", "Dictionary", 1854,
    printed=["1854"], reader="dictionary", first="ABACUS", last_page=r"^THE END|^JOHN CHILDS|^A LIST",
    headword=r"^([A-ZÆŒÉ][A-ZÆŒÉË’', -]{1,60}?)(?=[,.;:]| \(|\[| [a-z])",
    tables=True, notes="The seventh edition.")
lib(30888, "The American Church Dictionary and Cyclopedia", "William James Miller", "1901",
    "Anglican", "Dictionary", 1901, printed=["COPYRIGHT, 1901"], pages="brace",
    reader="dictionary", first="Ablutions", last_page=r"^INDEX",
    headword=r"^([A-Z][^\n]{0,70}?)\.--",
    tables=True, notes="For the American Episcopal Church. Its chart of the descent of the liturgies is not "
    "included.")
lib(73117, "Names and Places in the Old and New Testament and Apocrypha", "George Armstrong",
    "1889", "Universal", "Reference", 1889, printed=["1889."], reader="gazetteer",
    notes="Compiled for the Palestine Exploration Fund. The table's columns are run on, one entry to a "
          "paragraph. A single ? marks a doubtful identification, ?? a very doubtful one, and a star "
          "one made by the Survey of Western Palestine.")
lib(41140, "Bible Atlas: A Manual of Biblical Geography and History", "Jesse Lyman Hurlbut",
    "1910", "Universal", "Reference", 1910, basis="copyright 1884, this edition 1910",
    printed=["COPYRIGHT, 1910"], start=r"^the old testament world", drop=r"^index|^chart|^b\.c\.",
    strip="=+", define=(), tables=True, parents="next", keep=r"^introduction\.?$|^preface to the revised", notes="The text only: the maps, plans and pictures it "
    "describes are not included, and neither is the chart of Bible history.")
lib(36264, "A Harmony of the Gospels for Students of the Life of Christ", "A. T. Robertson",
    "1922", "Baptist", "Harmony", 1922, printed=["COPYRIGHT, 1922"], reader="harmony",
    notes="The Revised Version in the order of Christ's life. The printed columns are set one Gospel "
          "after another under each section.")

HENGSTENBERG = dict(translator="Theodore Meyer", pages="pg", head_gap=2,
                    gap=3, stop=r"^works published|^\.{5,}|^prospectus", head=r"^THE PROPHET [A-Z]+\.?$|^THE PROPHECY OF [A-Z]+\.?$", drop=r"^list of contents|^translated from the german|^second edition, greatly improved|^by e\. w\. hengstenberg")
lib(30410, "Christology of the Old Testament, Vol. I", "Ernst Wilhelm Hengstenberg", "1854-1857",
    "Lutheran", "Commentary", 1868, basis="this translation 1854, this printing 1868",
    printed=["MDCCCLXVIII"], replace=[(r"^\[Blank page\]$", "")], **HENGSTENBERG)
lib(30608, "Christology of the Old Testament, Vol. II", "Ernst Wilhelm Hengstenberg", "1854-1857",
    "Lutheran", "Commentary", 1861, basis="this translation 1856, this printing 1861",
    printed=["MDCCCLXI"], **HENGSTENBERG)
lib(50857, "St. Paul's Epistles to the Colossians and to Philemon", "Joseph Barber Lightfoot",
    "1875", "Anglican", "Commentary", 1875, printed=["1875"], pages="brace",
    define=("word",), strip="=", drop=r"^index", head=r"^[IVX]+\. \d+(?:[, –-]+\d+)*\]$",
    rename=[(r"\]$", ""), (r"^(?:Προς Κολασσαεις|We Speak Wisdom.*)$", "To the Colossians"),
            (r"^Where the Spirit of the Lord.*$", "To Philemon"), (r"^([IVX]+\. \d)", r"Colossians \1")],
    notes="The introductions, dissertations and commentary, with the Greek text.")
lib(22237, "Messages from the Epistle to the Hebrews", "Handley C. G. Moule", "1909", "Anglican",
    "Commentary", 1909, printed=["1909"])
lib(25221, "Philippian Studies", "Handley C. G. Moule", "1900", "Anglican", "Commentary", 1900,
    printed=["1900"], strip="=+", parents="next", sliver=500)
for number, name, year in ((32016, "St. Paul's Epistle to the Ephesians: A Practical Exposition", 1902),
                           (32673, "St. Paul's Epistle to the Romans: A Practical Exposition, Vol. I", 1902),
                           (32674, "St. Paul's Epistle to the Romans: A Practical Exposition, Vol. II", 1901)):
    lib(number, name, "Charles Gore", {32016: "1898", 32673: "1899", 32674: "1900"}[number], "Anglican",
        "Commentary", year, basis=f"this printing {year}", printed=[str(year)], pages="brace",
        define=("bracket", "word"), drop=r"^oxford|^london\W*$|^other works|^by the same|^first edition")
lib(26881, "The Gospel of Luke: An Exposition", "Charles R. Erdman", "1921", "Reformed",
    "Commentary", 1921, basis="first published 1921 (Princeton Theological Seminary Library's "
    "catalogue; the file is from a 1936 printing)", printed=["1936"], define=(),
    drop=r"^the bible text")
lib(72645, "An Analytical Exposition of Both the Epistles of the Apostle Peter", "William Ames",
    "1641", "Reformed", "Commentary", 1641, printed=["1641"], head=r"^CHAP(?:TER)?\.? [IVX]+\.$",
    replace=[(r"\|(?=\w)|(?<=[\w.,;:])\|", "")], merge=r"^(?!chap|the epistle|\d peter)",
    notes="In the spelling of 1641.")

# --- Luther's Works, Philadelphia Edition ------------------------------------
# Only what Council lacks in any translation. Left out as already in: the
# Ninety-five Theses, Good Works, Christian Liberty, the Address to the
# Nobility and the Babylonian Captivity.

for number, vol, name, when, start, stop, kind in (
        (31604, "I", "Prefaces to His Works, 1539 and 1545", "1539-1545",
         r"^selections from luther.s prefaces", r"^the disputation of doctor martin luther", "Preface"),
        (31604, "I", "A Treatise on the Holy Sacrament of Baptism", "1519",
         r"^a treatise on the holy sacrament of baptism", r"^a discussion of confession", "Treatise"),
        (31604, "I", "A Discussion of Confession", "1520", r"^a discussion of confession \(",
         r"^the fourteen of consolation", "Treatise"),
        (31604, "I", "The Fourteen of Consolation", "1520", r"^the fourteen of consolation",
         r"^a treatise on good works", "Treatise"),
        (31604, "I", "A Treatise on the New Testament, That Is, the Holy Mass", "1520",
         r"^a treatise on the new testament", r"^the papacy at rome", "Treatise"),
        (31604, "I", "The Papacy at Rome", "1520", r"^the papacy at rome", r"^scripture references", "Treatise"),
        (34904, "II", "A Treatise Concerning the Blessed Sacrament and Concerning the Brotherhoods", "1519",
         r"^(?:works of martin luther )?.*treatise concerning the blessed", r"^a treatise concerning the ban", "Treatise"),
        (34904, "II", "A Treatise Concerning the Ban", "1520", r"^a treatise concerning the ban",
         r"^an open letter to the christian nob", "Treatise"),
        (34904, "II", "A Brief Explanation of the Ten Commandments, the Creed, and the Lord's Prayer", "1520",
         r"^a brief explanation \(", r"^the eight wittenberg", "Catechism"),
        (34904, "II", "The Eight Wittenberg Sermons", "1522", r"^the eight wittenberg",
         r"^that doctrines of men", "Sermon"),
        (34904, "II", "That Doctrines of Men Are to Be Rejected", "1522", r"^that doctrines of men",
         r"^scripture references", "Treatise")):
    lib(number, name, LUTHER, when, "Lutheran", kind, 1915, reader="philadelphia",
        piece=(start, stop), notes=OWN_WORK.format(vol), **PHILADELPHIA)
lib(31604, "Letters on the Ninety-five Theses", LUTHER, "1517-1518", "Lutheran", "Letters", 1915,
    reader="philadelphia", piece=(r"^letter to the archbishop albrecht", r"^a treatise on the holy sacrament of baptism"),
    skip=(r"^disputation of doctor martin luther", r"^letter to john staupitz"),
    notes="The letters to Albrecht of Mainz, John Staupitz and Pope Leo X that went with the "
          "Theses. " + OWN_WORK.format("I"), **PHILADELPHIA)

# --- The Expositor's Bible ---------------------------------------------------
# Edited by W. Robertson Nicoll, 1887 to 1896. A volume's date is the year its
# title page gives where that falls inside the series; a reprint or an undated
# printing takes the series' own span.

CONGREGATIONAL = "Reformed"              # Council files Congregationalists there

SERIES = r"^the expositor.s bible"              # the list of volumes, with prices

for number, book, author, tradition, when, more in (
        (39395, "The Book of Genesis", "Marcus Dods", "Reformed", None, {}),
        (33420, "The Book of Exodus", "G. A. Chadwick", "Anglican", 1890, {"drop": r"^analysis of contents"}),
        (42334, "The Book of Leviticus", "S. H. Kellogg", "Reformed", None, {"start": r"^chapter i\b", "stop": r"^by the rev|^catholicism"}),
        (42639, "The Book of Numbers", "Robert A. Watson", "Reformed", None, {}),
        (49045, "The Book of Deuteronomy", "Andrew Harper", "Reformed", 1895,
         {"replace": [(r"(?s)^THE EXPOSITOR.S BIBLE\.\s+_Crown 8vo, cloth, price \$1\.50.*", "")]}),
        (42319, "The Book of Joshua", "W. G. Blaikie", "Reformed", None, {}),
        (39727, "Judges and Ruth", "Robert A. Watson", "Reformed", None, {}),
        (39394, "The First Book of Samuel", "W. G. Blaikie", "Reformed", 1888, {}),
        (44619, "The Second Book of Samuel", "W. G. Blaikie", "Reformed", None, {}),
        (42891, "The First Book of Kings", "F. W. Farrar", "Anglican", None, {"tables": True}),
        (42027, "The Second Book of Kings", "F. W. Farrar", "Anglican", None,
         {"tables": True, "sliver": 450}),
        (40235, "The Books of Chronicles", "W. H. Bennett", CONGREGATIONAL, None,
         {"mark": "paren", "heading_only": ("number",)}),
        (39956, "Ezra, Nehemiah, and Esther", "Walter F. Adeney", CONGREGATIONAL, None, {}),
        (40470, "The Book of Job", "Robert A. Watson", "Reformed", None, {"drop": r"^index|^the book of job"}),
        (42445, "The Psalms, Vol. 1", "Alexander Maclaren", "Baptist", 1892, {}),
        (42488, "The Psalms, Vol. 2", "Alexander Maclaren", "Baptist", None, {}),
        (44027, "The Psalms, Vol. 3", "Alexander Maclaren", "Baptist", None, {}),
        (42189, "The Book of Proverbs", "R. F. Horton", CONGREGATIONAL, 1890, {}),
        (39913, "The Book of Ecclesiastes", "Samuel Cox", "Baptist", 1890, {}),
        (39941, "The Song of Solomon and the Lamentations of Jeremiah", "Walter F. Adeney",
         CONGREGATIONAL, 1895, {}),
        (39767, "The Book of Isaiah, Vol. 1", "George Adam Smith", "Reformed", None,
         {"drop": r"^index|^short index"}),
        (43672, "The Book of Isaiah, Vol. 2", "George Adam Smith", "Reformed", None,
         {"replace": [(r"(?s)^ *INDEX TO CHAPS\. XL.*", "")]}),
        (42601, "The Prophecies of Jeremiah", "C. J. Ball", "Anglican", 1890, {}),
        (41893, "The Book of Jeremiah, Chapters XXI to LII", "W. H. Bennett", CONGREGATIONAL, None, {}),
        (46975, "The Book of Ezekiel", "John Skinner", "Reformed", 1895,
         {"mark": "paren", "heading_only": ("number",)}),
        (44103, "The Book of Daniel", "F. W. Farrar", "Anglican", None, {"tables": True}),
        (43847, "The Book of the Twelve Prophets, Vol. 1", "George Adam Smith", "Reformed", None, {"sliver": 420}),
        (50747, "The Book of the Twelve Prophets, Vol. 2", "George Adam Smith", "Reformed", None,
         {"sliver": 420, "drop": SERIES}),
        (40811, "The Gospel of St. Matthew", "John Monro Gibson", "Reformed", 1890, {}),
        (37120, "The Gospel According to St. Mark", "G. A. Chadwick", "Anglican", None,
         {"mark": "paren", "heading_only": ("number",)}),
        (39856, "The Gospel According to St. Luke", "Henry Burton", "Methodist", None, {}),
        (33151, "The Gospel of St. John, Vol. 1", "Marcus Dods", "Reformed", 1891, {}),
        (33288, "The Gospel of St. John, Vol. 2", "Marcus Dods", "Reformed", 1892, {}),
        (42258, "The Acts of the Apostles, Vol. 1", "G. T. Stokes", "Anglican", None, {"drop": SERIES}),
        (42303, "The Acts of the Apostles, Vol. 2", "G. T. Stokes", "Anglican", None, {"drop": SERIES}),
        (48858, "The Epistle of St. Paul to the Romans", "Handley C. G. Moule", "Anglican", 1894, {}),
        (42354, "The First Epistle to the Corinthians", "Marcus Dods", "Reformed", None, {}),
        (41850, "The Second Epistle to the Corinthians", "James Denney", "Reformed", None, {}),
        (42645, "The Epistle to the Galatians", "G. G. Findlay", "Methodist", None, {}),
        (39196, "The Epistle to the Ephesians", "G. G. Findlay", "Methodist", None, {"sliver": 420}),
        (39788, "The Epistle to the Philippians", "Robert Rainy", "Reformed", None, {"sliver": 1700}),
        (37345, "The Epistles of St. Paul to the Colossians and Philemon", "Alexander Maclaren",
         "Baptist", None, {}),
        (42753, "The Epistles to the Thessalonians", "James Denney", "Reformed", None, {}),
        (39628, "The Pastoral Epistles", "Alfred Plummer", "Anglican", 1888, {}),
        (32968, "The Epistle to the Hebrews", "Thomas Charles Edwards", "Reformed", None, {}),
        (47337, "The General Epistles of St. James and St. Jude", "Alfred Plummer", "Anglican", None,
         {"tables": True}),
        (42273, "The Epistles of St. Peter", "J. Rawson Lumby", "Anglican", None,
         {"replace": [(r"(?s)^ *_SEVENTH SERIES--1893-4\._.*", "")], "drop": SERIES}),
        (40775, "The Epistles of St. John", "William Alexander", "Anglican", None,
         {"tables": True, "drop": SERIES + r"|^london hodder", "stop": r"^27, paternoster row",
          "replace": [(r"_FOURTH EDITION_\s+London\s+HODDER AND STOUGHTON\s+27, PATERNOSTER ROW\s+MDCCCXCVI", "")],
          "rename": [(r"^\"?Johannis Epistol.*", "Part I")]}),
        (42251, "The Book of Revelation", "William Milligan", "Reformed", None, {})):
    add("expositors_bible", number, f"The Expositor's Bible: {book}", author,
        str(when) if when else "1887-1896", tradition, "Commentary", when or 1896,
        basis=f"title page dated {when}" if when else
        "a volume of The Expositor's Bible, first published 1887 to 1896", **more)

# --- Alexander Maclaren's Expositions of Holy Scripture ----------------------

OF = {"replace": [(r"\bOP\b", "OF")]}         # the scanner's reading of capitals

for number, books, gap, more in (
        (7069, "Genesis, Exodus, Leviticus and Numbers", 3,
         {"replace": [(r"^THE BOOK OF LEVITICUS\s+THE BURNT[^\n]*\(Lev(?s:.*?)(?=^THE BOOK OF EXODUS$)", "")]}),
        (8068, "Deuteronomy to 2 Kings 7", 3, OF),
        (7883, "2 Kings 8 to Ecclesiastes", 3, {}),
        (7925, "The Psalms", 3, {}),
        (8069, "Isaiah and Jeremiah", 3, OF),
        (15836, "Ezekiel to Malachi, and Matthew 1 to 8", 2, {"start": r"^chambers of imagery"}),
        (7351, "St. Matthew, Chapters 9 to 28", 3, {}),
        (8071, "St. Mark", 3, {}),
        (8200, "St. Luke", 3, OF),
        (8070, "St. John, Chapters 1 to 14", 3, {}),
        (8381, "St. John, Chapters 15 to 21", 3, {}),
        (8397, "The Acts of the Apostles", 3, {}),
        (13601, "Romans to 2 Corinthians 5", 3, {}),
        (21190, "2 Corinthians 7 to 1 Timothy", 3, {}),
        (24674, "Ephesians, the Epistles of Peter, and John", 3, {})):
    add("maclaren_expositions", number, f"Expositions of Holy Scripture: {books}",
        "Alexander Maclaren", "1904-1910", "Baptist", "Commentary", 1910, gap=gap, references=True,
        parents=False, drop=r"^expositions of holy scripture|^volume i+\b", define=("word",),
        basis="first published 1904 to 1910",
        notes="The passage in each title is the one the volume's contents page gives.", **more)

# --- John Wesley -------------------------------------------------------------
# From the Works Wesley saw through the press himself (Bristol: William Pine,
# 1771-1774). What he wrote is taken, a record to a work; what he abridged
# from others is not. A date is the one the volume prints for the piece, or
# else the volume's own.

RETITLE = [(r"^A — ", "A "), (r"^Hymns — (?=A Word|Advice)", ""),
           (r"^(A Farther Appeal to Men of Reason and Religion) — Let the righteous[^()]*?(?= \(\d|$)", r"\1 — Part I")]
STARRED = ("From the 1771-1774 edition Wesley corrected himself. An asterisk marks a passage "
           "he thought most worthy of attention.")

for number, name, when, kind, start, stop, said, more in (
        ((73833, 77550), "An Earnest Appeal and A Farther Appeal to Men of Reason and Religion", "1744-1745",
         "Treatise", r"^an earnest appeal|^a farther appeal", r"^a plain account", None, {}),
        (77550, "A Plain Account of the People Called Methodists", "1748", "Letters",
         r"^a plain account", r"^the nature, design", None, {}),
        (77550, "The Nature, Design, and General Rules of the United Societies", "1743", "Discipline",
         r"^the nature, design", r"^minutes of some", None, {}),
        (77550, "Minutes of Some Late Conversations", "1744-1747", "Conference Minutes",
         r"^minutes of some", r"^minutes of several", "The doctrinal minutes of the first conferences.", {}),
        (77550, "Minutes of Several Conversations", None, "Conference Minutes",
         r"^minutes of several", r"^the character of", "The disciplinary, or Large, Minutes.", {}),
        (77550, "The Character of a Methodist", None, "Treatise", r"^the character of", r"^a short history", None, {}),
        (77550, "A Short History of Methodism", None, "History", r"^a short history", r"^errata", None, {}),
        (79413, "Advice to the People Called Methodists", "1745", "Treatise",
         r"^advice to the people", r"^the principles", None, {}),
        (79413, "The Principles of a Methodist", "1740", "Treatise",
         r"^the principles of a methodist\b(?!.*farther)", r"^an answer", None, {}),
        (79413, "An Answer to Mr. Church's Remarks", "1745", "Letters", r"^an answer",
         r"^the principles", None, {}),
        (79413, "The Principles of a Methodist Farther Explained", "1746", "Letters",
         r"^the principles.*farther", r"^a letter", None, {}),
        (79413, "A Letter to the Bishop of London", "1747", "Letters", r"^a letter to the right",
         r"^a letter to a clergyman", None, {}),
        (79413, "A Letter to a Clergyman", "1748", "Letters", r"^a letter to a clergyman",
         r"^a letter to the author", None, {}),
        (79413, "Letters to the Author of The Enthusiasm of Methodists and Papists Compared", "1750-1751",
         "Letters", r"^a letter to the author", r"^errata", None, {}),
        (68320, "Advice to the People Called Methodists, with Regard to Dress", None, "Treatise",
         r"^advice$", r"^the duties", None, {}),
        (73419, "A Word to a Sabbath-Breaker, and Other Short Tracts", None, "Treatise",
         r"^a word to a sabbath", None, "The ten short tracts of the ninth volume.", {}),
        (73519, "Serious Thoughts Occasioned by the Earthquake at Lisbon", None, "Treatise",
         r"^serious thoughts", r"^a collection of forms", None, {}),
        (73519, "Forms of Prayer for Every Day in the Week, and Prayers for Families", "1733", "Prayers",
         r"^a collection of forms", r"^an address", "The first collection was first printed in 1733.", {}),
        (73519, "An Address to the Clergy", "1756", "Treatise", r"^an address", r"^a short account", None, {})):
    ids = number if isinstance(number, tuple) else (number,)
    add("wesley_works", ids if len(ids) > 1 else ids[0], name, "John Wesley",
        when or ("1771" if number == 68320 else "1772"), "Methodist", kind, 1772,
        basis="the 1771-1774 edition of Wesley's Works", printed=["MDCCLXXI"],
        replace=[(r"\||^ *_?The End of the [A-Z]+ VOLUME.*$", "")] if number not in (68320, 79413) else [],
        merge=r"^let us go one step|^sir\b", capitals=True, retitle=RETITLE, start=start, define=("super",), **({"stop": stop} if stop else {}),
        notes=f"{said} {STARRED}" if said else STARRED, **more)

# --- George Whitefield -------------------------------------------------------
# From the Works his executors published (London: Dilly, 1771-1772), a record to
# a volume. Of the 59 sermons in volumes 5 and 6 Council already has 57, so only
# the last two are taken, and volume 5 not at all.

END = (r"^ *(?:The )?END (?i:_?of the_?) (?:LETTERS|[A-Z]+ VOLUME)\.?$", "")
TRACTS = [
    (r"^Answer to the Bishop of London’s Last Pastoral Letter — ", ""),
    (r"\. A\. (?:Letter|Preface), &c|\. A\. Recommendatory Preface to the Works of Mr\. John Bunyan", ""),
    (r"(New-England)\. Being", r"\1"), (r" — (?:Wherein|Being)\b", ""),
    (r"^An Expostulatory.*?: A Short Address, &c",
     "A Short Address to Persons of All Denominations, Occasioned by the Alarm of an Intended Invasion"),
    (r"^A Preface.*?: Observations, &c",
     "Observations on Some Fatal Mistakes in a Book Entitled The Doctrine of Grace"),
    (r"(Questions)(?= \(|$)", r"\1: Luke, Chapter XXIII"), (r"(Questions): Chapter XXIV", r"\1: Luke, Chapter XXIV"),
    (r"(Questions): Chapter", r"\1: John, Chapter"), (r"^Chapter", "Law Gospelized: Chapter")]


def two_sides(match):
    """An account printed with receipts and payments side by side, a side at a time."""
    if re.search(r"Transcriber[’']s Notes", match[0]):
        return "\n"                         # the volunteers' boxed note, not Whitefield's
    rows = [line.replace("}", " ").split("│") for line in match[0].split("\n")]
    odd = [row for row in rows if len(row) != 2 and re.search(r"\w", "".join(row))]
    if odd:                                 # only rules may lack the middle bar
        raise SystemExit(f"two_sides: rows with text that aren't two columns: {odd[:3]}")
    sides = []
    for side in zip(*(row for row in rows if len(row) == 2)):
        side = [text.rstrip() for text in side if re.search(r"\w", text)]
        edge = min(len(text) - len(text.lstrip()) for text in side)
        sides.append("\n".join(text if text.startswith(" " * (edge + 2)) else f"\n{text}" for text in side))
    return "\n\n".join(sides) + "\n"


for number, volume, name, year, kind, more in (
        (68976, 1, "Letters, 1734-1742", "1771", "Letters", {"head": r"^LETTER [IVXLCDM]+\."}),
        (71140, 2, "Letters, 1742-1753", "1771", "Letters", {"head": r"^LETTER [IVXLCDM]+\."}),
        (73012, 3, "Letters, 1753-1770, and Accounts of the Orphan-House in Georgia", "1771", "Letters",
         {"head": r"^LETTER [IVXLCDM]+\.", "tables": True, "stop": r"^new books"}),
        (73267, 4, "Tracts and Prayers", "1771", "Treatise", {"stop": r"^index"}),
        (77041, 6, "Two Sermons First Printed from His Manuscripts", "1772", "Sermon",
         {"start": r"^sermon lviii\b",
          "notes": "Sermons 1 to 57 of the Works are in Selected Sermons of George Whitefield."})):
    add("whitefield_works", number, f"The Works of George Whitefield, Volume {volume}: {name}",
        "George Whitefield", year, "Methodist", kind, 1772,
        basis="the 1771-1772 edition of Whitefield's Works", printed=["MDCCLXXI"],
        replace={68976: [END], 71140: [END, (r"\n\n( *_June 17th, seven in the morning)", r"\n\1")],
                 73012: [END, (r"^Sidenote: ", ""), (r"^.*│.*$(?:\n(?=.*[│─]).*$)*", two_sides)],
                 73267: [END, (r"\|", ""),
                         (r"(ANSWER\n +TO)\n\s+The (FIRST|SECOND) PART of", r"\1 THE \2 PART\n\n  of")],
                 77041: [(r"^FINIS\.$", "")]}[number],
        strip="=|", retitle=RETITLE + [(r"^Letter (Di|Mi|Mix)\b", lambda m: f"Letter {m[1].upper()}")] + {
            73267: TRACTS, 77041: [(r"^Sermon LVIII", "Sermon LVIII — Peter’s Denial of his Lord. Matthew XXVI. 75")],
        }.get(number, []),
        capitals=True, define=("super",), **more)
