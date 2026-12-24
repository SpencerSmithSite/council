#!/usr/bin/env python3
"""Write corrected text over the units already in the corpus, keeping their ids.

The other loaders cannot deliver a correction to text that is already in the
corpus without costing readers something. `build_corpus.py` and
`load_ccel.py` only append. `refresh_newadvent.py` replaces a changed work
wholesale, so its units come back under new ids — and the app's highlights,
notes, bookmarks and reading history all live in a separate user database keyed
on exactly those ids. Replacing a work detaches every annotation on it, and it
also refuses outright any re-parse that comes back shorter, which a correction
that removes stray spaces always does.

This one matches each re-parsed work to the source already holding it, pairs
the units up, and updates them where they stand:

* **Same number of units** — the common case, and the only shape a spacing
  fix produces. Each unit's title and text are updated in place, once every
  pair is seen to be the same passage: a re-parse that gained one unit and
  lost another has the same count too, and pairing it by position would move
  every id after the change, and the notes on it, to the passage next door.
  Where a passage looks as much like another unit's new text as its own, the
  pairs are not certain and the source is left alone.
* **Units only removed** — *Morning and Evening* losing the web page's
  "set your browser start page" note. The rest are matched on their text and
  updated; the removed rows are deleted. Nobody can have annotated a unit that
  is gone in a way worth keeping.
* **Anything else** (a unit inserted, or units regrouped) cannot be done in
  place, because a source's units must stay one contiguous run of ids. Such a
  source is reported and left alone unless `--replace` is given, in which case
  it is rebuilt under fresh ids exactly as `refresh_newadvent.py` would.

Every changed unit loses its chunks' embeddings and its tags, which are rebuilt
by the steps that follow (see *Publishing a corpus change* in TODO.md). Chunk
ids are derived from unit ids, so without dropping the vectors here the
incremental embedding pass would keep the old ones for the new text.

The report separates *spacing* changes — identical once whitespace is ignored —
from changes to the words themselves, and lists every source with the latter,
so a correction that does more than it says is visible before it is written.
Every unit that would go is named. `--changes FILE` writes out everything that
would be written, as it was and as it would be, for reading in full: each unit's
title, text and number, each work's terms and notes, and the checksum of every
units file it came from. `--approved FILE` then writes that and nothing else. It
refuses when anything in it would be different now.

A work whose units file states other terms than the corpus records for it is
listed too. `--rights` writes the new statement over the old one. One that is
not corrected keeps its terms with its text.

Dry run by default.

    python3 tools/correct_in_place.py --units tools/data/newadvent_units.json
    python3 tools/correct_in_place.py --units tools/data/newadvent_units.json \\
        --units tools/data/ccel_units.json --write
"""

import argparse
import difflib
import hashlib
import json
import re
import shutil
import sqlite3
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_corpus import tags_for  # noqa: E402
from refresh_newadvent import replace_units  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "assets" / "theology.db"

# Not `theology.db.bak`, which earlier tools write and a person may be keeping.
# Matches `assets/*.db.presafe` in .gitignore: at a gigabyte it must never be
# committed.
BACKUP_NAME = "theology.pre-correct.db.presafe"

WHITESPACE = re.compile(r"\s+")

# The terms among a source's notes, which are joined with " | ".
RIGHTS_NOTE = re.compile(r"(?:^| \| )Rights: (.*?)(?= \| |$)", re.S)


def squeeze(text):
    return WHITESPACE.sub("", text or "")


def find_source(conn, work, by_url):
    """The source a parsed work belongs to, or None.

    Several sources can share a url — the five parts of the Summa, the three
    documents carved from Brannan's *Historic Creeds* — so a shared url is
    settled by title.
    """
    candidates = by_url.get(work.get("url"), [])
    if len(candidates) == 1:
        return candidates[0][0]
    titled = [sid for sid, title in candidates if title == work.get("title")]
    return titled[0] if len(titled) == 1 else None


def stored_units(conn, source_id):
    return conn.execute(
        "SELECT id, unit_number, title, content FROM content_units "
        "WHERE source_id = ? ORDER BY sequence", (source_id,)).fetchall()


def same_passage(old, new):
    """Whether `new` is `old` corrected, rather than some other passage.

    A correction can cut a great deal (a last answer that had run on into the
    page's footer) or add it, so what counts is how much of the shorter text
    is in the longer. Spacing is ignored, as everywhere here, and runs of five
    letters are short enough to survive the odd misread letter while two
    different passages share few of them. A short answer has too few to count,
    so it has to be nearly the same, or the other with something at one end.
    """
    old, new = squeeze(old).lower(), squeeze(new).lower()
    if old == new:
        return True
    short, long = sorted((old, new), key=len)
    if len(short) < 40:
        if len(short) >= 8 and (long.startswith(short) or long.endswith(short)):
            return True
        return difflib.SequenceMatcher(None, old, new, autojunk=False).ratio() >= 0.75
    runs = {short[i:i + 5] for i in range(len(short) - 4)}
    kept = sum(run in long for run in runs)
    return kept / len(runs) >= 0.6


def likeness(old, new):
    """How alike two sets of five-letter runs are, 0 to 1. Unlike the measure in
    `same_passage` it counts what either has and the other lacks, so a short
    passage that repeats the end of a long one is not taken for it."""
    return 2 * len(old & new) / (len(old) + len(new)) if old and new else 0.0


def certain(pairs):
    """Whether every changed unit is more like its own new text than any other's.

    Two passages of one work can be alike enough that each passes for the other
    corrected (a fragment, and a longer one that ends in the same words). If a
    parse then gives them in another order, pairing by position puts each id,
    and the notes on it, on the other passage. An unchanged unit has its text
    already, so only the changed ones can have been exchanged.
    """
    changed = [(squeeze(row[3]).lower(), squeeze(unit["content"]).lower(),
                squeeze(row[2]), squeeze(unit["title"]))
               for row, unit in pairs if squeeze(row[3]) != squeeze(unit["content"])]

    def runs(text):
        return {text[i:i + 5] for i in range(max(1, len(text) - 4))}

    before = [runs(old) for old, _, _, _ in changed]
    after = [runs(new) for _, new, _, _ in changed]
    for i, (old, _, title, new_title) in enumerate(changed):
        own = likeness(before[i], after[i])
        for j, (_, other, _, other_title) in enumerate(changed):
            if i == j:
                continue
            if old == other or likeness(before[i], after[j]) >= own:
                return False
            if title and title != new_title and title == other_title:
                return False
    return True


def pair_units(old, new):
    """[(old row, new unit)] plus the old rows to delete, or None if impossible."""
    paired = line_up(old, new)
    return paired if paired and certain(paired[0]) else None


def line_up(old, new):
    if len(old) == len(new):
        if all(same_passage(row[3], unit["content"]) for row, unit in zip(old, new)):
            return list(zip(old, new)), []
        return None

    matcher = difflib.SequenceMatcher(
        None, [squeeze(row[3]) for row in old], [squeeze(u["content"]) for u in new],
        autojunk=False)
    pairs, removed = [], []
    for op, i1, i2, j1, j2 in matcher.get_opcodes():
        if op == "equal":
            pairs.extend(zip(old[i1:i2], new[j1:j2]))
        elif op == "delete":
            removed.extend(old[i1:i2])
        elif op == "replace" and i2 - i1 >= j2 - j1 and all(
                same_passage(row[3], unit["content"])
                for row, unit in zip(old[i1:i2], new[j1:j2])) and not any(
                # Not gone but joined to the one before, which would put its
                # notes on nothing.
                squeeze(row[3]) in squeeze(unit["content"])
                or len(squeeze(row[3])) >= 40 and same_passage(row[3], unit["content"])
                for row in old[i1 + j2 - j1:i2] for unit in new[j1:j2]):
            # A unit that lost its end, and the ones after it gone with it.
            pairs.extend(zip(old[i1:i2], new[j1:j2]))
            removed.extend(old[i1 + j2 - j1:i2])
        else:
            return None
    return pairs, removed


def rights_change(conn, source_id, work):
    """(license, notes) with the terms the units file states, or None if the
    corpus already records them. `load_ccel.py` writes them in both places, and
    either being right already doesn't excuse the other."""
    # The year of the US cut-off is the year the file was made in, less 95, so a
    # file made again this year says another one of the same terms.
    def same(*terms):
        return len({re.sub(r"\b\d{4} cutoff\b", "cutoff", term or "") for term in terms}) == 1

    rights = work.get("rights")
    held, notes = conn.execute(
        "SELECT license, notes FROM sources WHERE id = ?", (source_id,)).fetchone()
    stated = RIGHTS_NOTE.search(notes or "")
    if not rights or not stated or same(held, stated.group(1), rights):
        return None
    return rights, notes[:stated.start(1)] + rights + notes[stated.end(1):]


def drop_derived(conn, unit_ids):
    """Embeddings and tags describe the old text; chunks are rebuilt whole later."""
    for start in range(0, len(unit_ids), 500):
        batch = unit_ids[start:start + 500]
        marks = ",".join("?" * len(batch))
        conn.execute(
            f"""DELETE FROM chunk_embeddings WHERE chunk_id IN (
                  SELECT id FROM content_chunks WHERE content_unit_id IN ({marks}))""",
            batch)
        conn.execute(
            f"DELETE FROM content_chunks WHERE content_unit_id IN ({marks})", batch)
        conn.execute(
            f"DELETE FROM content_tags WHERE content_unit_id IN ({marks})", batch)


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--db", type=Path, default=DB_PATH)
    parser.add_argument("--units", type=Path, action="append", required=True,
                        help="a units file from an ingester; repeatable")
    parser.add_argument("--replace", action="store_true",
                        help="rebuild under fresh ids any source that cannot be "
                             "corrected in place (detaches its annotations)")
    parser.add_argument("--remove", action="store_true",
                        help="delete the units a re-parse no longer has; without "
                             "it, nothing is written while there are any")
    parser.add_argument("--rights", action="store_true",
                        help="write the terms the units files state over the ones "
                             "recorded, where they differ")
    parser.add_argument("--terms-of", action="append", metavar="WORK",
                        help="a work whose terms are known to differ; repeatable. Stops "
                             "if any other's do, or if one of these no longer does")
    parser.add_argument("--changes", type=Path, metavar="FILE",
                        help="write everything that would change here, as JSON")
    parser.add_argument("--approved", type=Path, metavar="FILE",
                        help="with --write: refuse unless what would be written is "
                             "exactly what --changes wrote to this file")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    if args.approved and args.changes:
        # Writing the report again would approve whatever is there now.
        parser.error("--approved is for what an earlier --changes wrote; run them apart")
    if args.approved and args.replace:
        parser.error("--approved doesn't cover what --replace rebuilds")

    conn = sqlite3.connect(args.db)
    by_url = {}
    for sid, url, title in conn.execute("SELECT id, source_url, title FROM sources"):
        if url:
            by_url.setdefault(url, []).append((sid, title))

    updates, deletions, rebuilds = [], [], []
    terms, changes, new_terms, inputs = [], [], [], []
    renumbered = 0
    unmatched, spacing_units, text_units = [], 0, 0
    worded = {}          # source title -> units whose words changed
    sources_touched = 0
    shrunk = set()       # sources that lose units, to be resequenced

    for path in args.units:
        # Read once: what is checked and what is written are the same bytes.
        held = path.read_bytes()
        inputs.append({"file": path.name, "sha256": hashlib.sha256(held).hexdigest()})
        for work in json.loads(held.decode("utf-8")):
            source_id = find_source(conn, work, by_url)
            if source_id is None:
                unmatched.append(f"{work.get('title')}  ({path.name})")
                continue
            old = stored_units(conn, source_id)
            paired = pair_units(old, work["units"])
            # The terms are the new text's, so they go in only if it does.
            rights = rights_change(conn, source_id, work)
            if rights and (paired is not None or args.replace):
                terms.append((source_id, work["title"], rights))
                was = conn.execute("SELECT license, notes FROM sources WHERE id = ?",
                                   (source_id,)).fetchone()
                new_terms.append({"work": work["title"], "source": source_id,
                                  "license": was[0], "notes": was[1],
                                  "newLicense": rights[0], "newNotes": rights[1]})
            if paired is None:
                rebuilds.append((source_id, work, len(old)))
                continue
            pairs, removed = paired
            touched = False
            for (uid, number, title, content), unit in pairs:
                if (title, content, number) == (unit["title"], unit["content"],
                                                unit.get("number")):
                    continue
                updates.append((uid, unit))
                changes.append({"work": work["title"], "id": uid, "change": "corrected",
                                "number": number, "title": title, "content": content,
                                "newNumber": unit.get("number"), "newTitle": unit["title"],
                                "newContent": unit["content"]})
                touched = True
                renumbered += number != unit.get("number")
                if squeeze(title) == squeeze(unit["title"]) and \
                        squeeze(content) == squeeze(unit["content"]):
                    spacing_units += 1
                else:
                    text_units += 1
                    worded.setdefault(work["title"], []).append(unit["title"])
            if removed:
                deletions.extend(row[0] for row in removed)
                shrunk.add(source_id)
                changes.extend({"work": work["title"], "id": row[0], "change": "removed",
                                "number": row[1], "title": row[2], "content": row[3]}
                               for row in removed)
                touched = True
            sources_touched += touched

    print(f"{sources_touched} sources to correct in place: {len(updates)} units "
          f"updated ({spacing_units} spacing only, {text_units} with changed "
          f"words), {len(deletions)} removed")
    if renumbered:
        print(f"{renumbered} of them get another number in their work")
    if worded:
        print("\nWords changed, not only spacing — check these are intended:")
        for title, units in sorted(worded.items()):
            shown = "; ".join(str(u)[:50] for u in units[:3])
            more = f" … +{len(units) - 3}" if len(units) > 3 else ""
            print(f"    {title[:46]:48} {len(units):>4}  {shown}{more}")
    if deletions:
        print(f"\nRemoved, with any note or highlight on them left without its text "
              f"— check that none is the work's own:")
        for change in changes:
            if change["change"] == "removed":
                opening = " ".join((change["content"] or "").split())[:60]
                print(f"    {change['id']:>7}  {change['work'][:30]}: {change['title']}  "
                      f"“{opening}”")
    if terms:
        print(f"\n{len(terms)} works whose units file states other terms than are "
              f"recorded{'' if args.rights else ' (pass --rights to write them)'}:")
        for source_id, title, (rights, _) in terms:
            print(f"    {title[:46]:48} {rights}")
    plan = {"inputs": inputs, "terms": new_terms,
            "notCorrected": [work["title"] for _, work, _ in rebuilds], "changes": changes}
    if args.changes:
        args.changes.write_text(json.dumps(plan, indent=1, ensure_ascii=False) + "\n",
                                encoding="utf-8")
        print(f"\nEverything that would change, as it was and as it would be -> {args.changes}")
    if rebuilds:
        verb = "rebuilt under fresh ids" if args.replace else \
            "NOT corrected (pass --replace to rebuild them under fresh ids)"
        print(f"\n{len(rebuilds)} sources changed shape, or no longer line up "
              f"passage by passage, and will be {verb}:")
        for _, work, count in rebuilds:
            print(f"    {work['title'][:52]:54} {count:>5} -> {len(work['units']):>5} units")
    if unmatched:
        print(f"\n{len(unmatched)} parsed works match no source (left alone):")
        for title in unmatched[:20]:
            print(f"    {title}")

    if args.terms_of is not None:
        differ = {title for _, title, _ in terms}
        if wrong := differ ^ set(args.terms_of):
            sys.exit("The corpus is as it was: the works with other terms aren't the ones named: "
                     + "; ".join(f"{title} ({'not named' if title in differ else 'no change'})"
                                 for title in sorted(wrong)))

    if deletions and not args.remove:
        print(f"\n{len(deletions)} units would be deleted. A re-parse that skipped "
              f"part of a source looks the same as one that meant to drop it, so "
              f"check the list above and pass --remove if they should go.")
        if args.write:
            sys.exit("Nothing was written.")

    if args.approved:
        approved = json.loads(args.approved.read_text(encoding="utf-8"))
        other = [part for part in plan if approved.get(part) != plan[part]]
        if other:
            sys.exit(f"Nothing was written: not what {args.approved} says ({', '.join(other)}). "
                     f"Report it again, and read it.")

    if not args.write:
        print("\ndry run — pass --write to apply")
        conn.close()
        return

    backup = args.db.with_name(BACKUP_NAME)
    shutil.copy2(args.db, backup)
    print(f"\nbackup -> {backup}")

    tag_ids = {slug: tid for tid, slug in conn.execute("SELECT id, slug FROM tags")}
    drop_derived(conn, [uid for uid, _ in updates] + deletions)
    for uid, unit in updates:
        conn.execute(
            "UPDATE content_units SET title = ?, content = ?, unit_number = ? "
            "WHERE id = ?", (unit["title"], unit["content"], unit.get("number"), uid))
        for tag_id in tags_for(f"{unit['title']} {unit['content'][:4000]}", tag_ids):
            conn.execute("INSERT OR IGNORE INTO content_tags (content_unit_id, tag_id) "
                         "VALUES (?, ?)", (uid, tag_id))
    for start in range(0, len(deletions), 500):
        batch = deletions[start:start + 500]
        conn.execute(f"DELETE FROM content_units WHERE id IN "
                     f"({','.join('?' * len(batch))})", batch)
    # A source that lost units keeps its sequence numbers dense.
    for source_id in shrunk:
        ids = [r[0] for r in conn.execute(
            "SELECT id FROM content_units WHERE source_id = ? ORDER BY sequence",
            (source_id,))]
        conn.executemany("UPDATE content_units SET sequence = ? WHERE id = ?",
                         [(n, uid) for n, uid in enumerate(ids, 1)])
    if args.rights:
        conn.executemany("UPDATE sources SET license = ?, notes = ? WHERE id = ?",
                         [(*rights, source_id) for source_id, _, rights in terms])
    if args.replace:
        for source_id, work, _ in rebuilds:
            replace_units(conn, source_id, work["units"], tag_ids)

    conn.commit()
    conn.execute("INSERT INTO content_fts(content_fts) VALUES('rebuild')")
    conn.commit()
    conn.execute("VACUUM")
    conn.close()
    print("done. Now: build_chunks.py --write, then "
          "build_embeddings.py --incremental --write, then build_packs.py")


if __name__ == "__main__":
    main()
