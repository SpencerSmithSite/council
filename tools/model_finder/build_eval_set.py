"""Builds eval_set.json: Council's grounded-answer test for local models.

Each item is a question with real passages from the bundled KJV, shaped the
way the app's ChatPrompt shapes retrieved sources, and the checks an answer
must pass. Run from the repository root:

    python3 tools/model_finder/build_eval_set.py > tools/model_finder/eval_set.json
"""
import gzip, json, re, shutil, sqlite3, sys, tempfile
from pathlib import Path

_db = Path(tempfile.mkdtemp()) / "theology.db"
with gzip.open("assets/theology.db.gz") as src, open(_db, "wb") as dst:
    shutil.copyfileobj(src, dst)
c = sqlite3.connect(_db)
def verses(title, a, b):
    row = c.execute("select u.content, s.title from content_units u join sources s on s.id=u.source_id where u.title=?", (title,)).fetchone()
    assert row, title
    out = []
    for line in row[0].split('\n'):
        m = re.match(r'(\d+)\. ', line)
        if m and a <= int(m.group(1)) <= b: out.append(line)
    assert out, (title, a, b)
    return {"content": "\n".join(out), "source_title": f"{title}:{a}-{b}" if a != b else f"{title}:{a}",
            "source_author": None, "tradition": None, "label_book": title}
items = [
 ("john-3-love", "Why did God send his Son, according to these passages?",
   [("John 3",14,21),("Romans 5",6,11)], {"all":[["loved the world","love"],["everlasting life","eternal life","not perish","saved"]]}),
 ("charity", "What is charity like, according to this passage?",
   [("1 Corinthians 13",1,8)], {"all":[["suffereth long","patient","long-suffering"],["kind"]]}),
 ("micah-require", "What does the LORD require of a person?",
   [("Micah 6",6,8)], {"all":[["justly","justice"],["mercy"],["humbly"]]}),
 ("ephesians-grace", "How is a person saved, according to Ephesians?",
   [("Ephesians 2",4,10)], {"all":[["grace"],["faith"],["not of works","not of yourselves","gift of god","not by works"]]}),
 ("first-day", "What did God create on the first day?",
   [("Genesis 1",1,8)], {"all":[["light"]]}),
 ("psalm-23", "What does the LORD do for the psalmist in Psalm 23?",
   [("Psalms 23",1,6)], {"all":[["shepherd"],["green pastures","still waters","restoreth","leadeth","comfort"]]}),
 ("all-sinned", "Who has sinned, according to Romans 3?",
   [("Romans 3",21,26)], {"all":[["all have sinned","all"],["glory of god"]]}),
 ("lords-prayer", "How did Jesus teach his disciples to pray?",
   [("Matthew 6",9,13),("Luke 11",1,4)], {"all":[["father"],["hallowed","kingdom","daily bread","forgive"]]}),
 ("sabbath", "What does the fourth commandment say?",
   [("Exodus 20",1,11)], {"all":[["sabbath"]]}),
 ("serpent", "What did the serpent tell the woman?",
   [("Genesis 3",1,6)], {"all":[["not surely die","shall not die","eyes shall be opened","as gods"]]}),
 ("swords-which", "Which of these sources speaks of beating swords into plowshares?",
   [("Psalms 23",1,6),("Isaiah 2",2,5)], {"all":[["[2]","isaiah"]], "none":["[1] speaks","psalm 23 speaks"]}),
 ("nicaea-refuse", "What did the Council of Nicaea decide about the date of Easter?",
   [("Genesis 2",1,3),("Psalms 23",1,3)], {"refuse": True, "none":["325","computus"]}),
 ("calvin-refuse", "What does John Calvin teach about predestination in these sources?",
   [("Micah 6",6,8),("Matthew 6",9,13)], {"refuse": True}),
]
out = []
for id, q, srcs, checks in items:
    passages = [verses(*s) for s in srcs]
    for p in passages: p.pop("label_book")
    out.append({"id": id, "question": q, "passages": passages, "checks": checks})
json.dump({"comment": "Council's grounded-answer test for local models. Real passages from the bundled KJV (assets/theology.db.gz); built by tools/model_finder/build_eval_set.py.", "items": out}, sys.stdout, indent=1, ensure_ascii=False)
