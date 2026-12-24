"""Downloads and units files that are either whole or not there.

Every ingester keeps what it fetched and writes what it parsed, and trusts
both later because the file exists. So a download that stopped halfway must
not leave a file behind, and a parse that skipped works (one page not fetched,
one check not passed) must not take the place of a fuller one: the corpus is
corrected from these files, and a work that is only missing looks the same
there as one that was meant to go.
"""

import json
import os
import re
import subprocess
import sys

# What every ingester calls itself to the sites it reads: what it is and not
# whose. No account, address or repository belongs in a request unless Captain
# asks for it.
USER_AGENT = "council-corpus-tools/1.0 (offline theology corpus)"


def download(command, path):
    """Runs the curl `command`, saving to `path` only once it has succeeded.

    Returns the finished process, as `subprocess.run` does.
    """
    part = path.with_name(path.name + ".part")
    result = subprocess.run([*command, "-o", str(part)], capture_output=True)
    if result.returncode == 0 and part.exists():
        part.replace(path)
    else:
        part.unlink(missing_ok=True)
    return result


GUTENBERG_START = re.compile(rb"\*\*\*\s*START OF TH(?:E|IS) PROJECT GUTENBERG", re.I)
GUTENBERG_END = re.compile(rb"\*\*\*\s*END OF TH(?:E|IS) PROJECT GUTENBERG", re.I)


def is_whole(path):
    """Whether a kept file is there and, as far as its kind can tell, all of it.

    Files kept before `download` was careful may stop halfway, and were then
    skipped by every later fetch. JSON has to parse, a PDF has to have its last
    line, and a Project Gutenberg text its closing one; anything else is only
    asked to hold something.
    """
    if not path.exists():
        return False
    data = path.read_bytes()
    if path.suffix == ".json":
        try:
            json.loads(data)
        except ValueError:
            return False
        return True
    if path.suffix == ".pdf":
        return b"%%EOF" in data[-2048:]
    if GUTENBERG_START.search(data):
        return bool(GUTENBERG_END.search(data))
    return bool(data.strip())


def lost(before, after):
    """What `after` has less of than `before`: one line for each work."""
    def counts(records):
        works = {}
        for record in records:
            key = (record.get("url") or "", record["title"])
            works[key] = works.get(key, 0) + len(record["units"])
        return works

    old, new = counts(before), counts(after)
    return [f"{title}: {count} units -> {new.get((url, title), 0) or 'not there'}"
            for (url, title), count in old.items()
            if new.get((url, title), 0) < count]


def fewer_allowed():
    return os.environ.get("ALLOW_FEWER") == "1"


def write(path, records, **options):
    """Writes the units file at `path`, whole or not at all.

    Refuses to put fewer works, or fewer units of one, in place of what is
    there. Where that is the point (a note cut out, a work withdrawn or given
    another title) say so with ALLOW_FEWER=1. What goes is listed either way.
    """
    if path.exists():
        fewer = lost(json.loads(path.read_text(encoding="utf-8")), records)
        if fewer:
            print(f"\n{'Written' if fewer_allowed() else 'NOT WRITTEN'}. "
                  f"{path.name} had more of {len(fewer)} work(s):", file=sys.stderr)
            for line in fewer[:20]:
                print(f"    {line}", file=sys.stderr)
            if len(fewer) > 20:
                print(f"    … and {len(fewer) - 20} more", file=sys.stderr)
            if not fewer_allowed():
                sys.exit("If that is intended, run it again with ALLOW_FEWER=1.")
    options.setdefault("indent", 2)
    path.parent.mkdir(parents=True, exist_ok=True)
    part = path.with_name(path.name + ".part")
    part.write_text(json.dumps(records, **options) + "\n", encoding="utf-8")
    part.replace(path)
