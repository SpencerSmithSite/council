#!/usr/bin/env python3
"""Write test/geneva_v23.json: the Geneva Bible's lines as corpus v23 published
them, where `tools/data/enggnv_units.json` now reads otherwise.

`test/geneva_marks_test.dart` makes readers' marks on that text and looks for
them in the corrected one. Run this after any new correction. The published
text is in the repository's history: the units file at PUBLISHED is the one
corpus v23 was built from.

    python3 tools/geneva_v23.py
"""
import json
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
UNITS = "tools/data/enggnv_units.json"
PUBLISHED = "89250926cdb92232042be8c5979dc86318a062a0"


def chapters(text):
    return [(u["title"], u["content"].split("\n")) for u in json.loads(text)[0]["units"]]


def main():
    published = chapters(subprocess.check_output(
        ["git", "show", f"{PUBLISHED}:{UNITS}"], cwd=ROOT, text=True))
    now = chapters((ROOT / UNITS).read_text())
    assert [t for t, _ in published] == [t for t, _ in now], "the chapters differ"
    lines = {}
    for (title, old), (_, new) in zip(published, now):
        assert [x.split(". ")[0] for x in old] == [x.split(". ")[0] for x in new], title
        changed = {x.split(". ")[0]: x for x, y in zip(old, new) if x != y}
        if changed:
            lines[title] = changed
    out = ROOT / "test" / "geneva_v23.json"
    out.write_text(json.dumps(lines, ensure_ascii=False, indent=1) + "\n")
    print(f"{sum(map(len, lines.values())):,} lines in {len(lines)} chapters")


if __name__ == "__main__":
    main()
