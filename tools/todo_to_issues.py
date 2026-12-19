#!/usr/bin/env python3
"""Move TODO.md's open items into GitHub issues, once Captain says yes.

TODO.md stays: it is the corpus ledger and the record of what was decided and
why. What moves is the open work, the `- [ ]` items, so that tasks can be
added, claimed and closed without a pull request. See
docs/two-agent-workflow.md, "Moving TODO.md over".

    python3 tools/todo_to_issues.py                 # the plan, as Markdown (default; changes nothing)
    python3 tools/todo_to_issues.py --json          # the plan as JSON
    python3 tools/todo_to_issues.py --create --yes  # make the labels and issues with `gh api`

Each issue quotes its TODO.md item word for word and links to the line at the
commit it was taken from, so nothing is paraphrased and the detail stays in
TODO.md. Items that look already done or no longer wanted are listed in the
plan for Captain to decide on and are skipped by --create unless --include-flagged
is given. Re-running --create skips items that already have an issue (each
issue carries a hidden key made from the item's title).

Stdlib only.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path

REPO = "SpencerSmithSite/council"
ROOT = Path(__file__).resolve().parent.parent
MAX_QUOTE_LINES = 40

# The labels the tracker uses. Made by --create if they are missing.
LABELS = {
    "task": ("0e8a16", "Work on Council, tracked here instead of TODO.md"),
    "from-todo": ("c5def5", "Moved from TODO.md"),
    "accepted": ("0e8a16", "Captain accepted this outside issue as a task"),
    "status:ready": ("1d76db", "Ready for an agent to pick up"),
    "status:in-progress": ("fbca04", "Being worked on"),
    "status:blocked": ("b60205", "Waiting on something outside the repo"),
    "status:needs-captain": ("d93f0b", "Only Captain can decide or do the next step"),
    "needs-captain": ("d93f0b", "Pull request held for Captain; the agents will not merge it"),
    "hold": ("d93f0b", "Pull request on hold; the agents will not merge it"),
    "agent:borg": ("5319e7", "Claimed by BORG (Claude)"),
    "agent:shran": ("5319e7", "Claimed by SHRAN (Codex)"),
    "priority:high": ("b60205", "Do first"),
    "priority:low": ("c2e0c6", "When there is time"),
    "area:apps": ("bfd4f2", "Both apps (parity rule)"),
    "area:apple": ("bfd4f2", "SwiftUI app: iPhone, iPad, Mac"),
    "area:flutter": ("bfd4f2", "Flutter app: Android, Windows, Linux"),
    "area:corpus": ("d4c5f9", "The library: sources, packs, ingesters"),
    "area:release": ("fef2c0", "Releasing and signing"),
    "area:website": ("fef2c0", "spencersmith.site/council"),
    "area:backend": ("fef2c0", "Cloudflare Worker for subscriptions"),
    "area:infra": ("fef2c0", "CI, tooling and agent workflow"),
}

# Words in an item that suggest it is already done or no longer wanted, so it
# should be decided by Captain rather than moved blindly.
FLAG_PATTERNS = [
    (re.compile(r"^\s*-\s*\[ \]\s*~~"), "struck through"),
    (re.compile(r"not wanted", re.I), "says not wanted"),
    (re.compile(r"\*In (Search|Ask|the app) since", re.I), "says it shipped"),
    (re.compile(r"\b(done|merged|shipped) (on |in )?(20\d\d-\d\d-\d\d|PR \d+)", re.I), "says done"),
    (re.compile(r"\bdecided by Captain\b", re.I), "names a Captain decision"),
]


@dataclass
class Item:
    line: int
    section: str
    subsection: str
    title: str
    text: list[str]
    area: str
    flags: list[str] = field(default_factory=list)

    @property
    def key(self) -> str:
        return hashlib.sha1(self.title.encode("utf-8")).hexdigest()[:12]


def _indent(s: str) -> int:
    return len(s) - len(s.lstrip(" "))


def _title(first: str) -> str:
    rest = re.sub(r"^\s*-\s*\[ \]\s*", "", first)
    bold = re.findall(r"\*\*(.+?)\*\*", rest)
    title = bold[0] if bold else rest
    title = re.sub(r"[*_`~]", "", title).strip().rstrip(".").strip()
    if len(title) > 120:
        title = title[:117].rstrip() + "..."
    return title or "Untitled TODO item"


def _area(section: str, subsection: str) -> str:
    s = section.lower()
    if s.startswith("app work") or s.startswith("performance"):
        return "area:apps"
    if s.startswith("release signing") or s.startswith("before the official release"):
        return "area:release"
    return "area:corpus"


def parse(text: str) -> list[Item]:
    lines = text.splitlines()
    items: list[Item] = []
    section = subsection = ""
    in_code = False
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.lstrip().startswith("```"):
            in_code = not in_code
        if not in_code and line.startswith("## "):
            section, subsection = line[3:].strip(), ""
        elif not in_code and line.startswith("### "):
            subsection = line[4:].strip()
        elif not in_code and re.match(r"^\s*-\s*\[ \]", line):
            base = _indent(line)
            block = [line]
            j = i + 1
            while j < len(lines):
                nxt = lines[j]
                if nxt.strip() == "":
                    k = j + 1
                    while k < len(lines) and lines[k].strip() == "":
                        k += 1
                    if k < len(lines) and _indent(lines[k]) > base and not lines[k].lstrip().startswith("#"):
                        block.extend(lines[j:k])
                        j = k
                        continue
                    break
                if _indent(nxt) <= base:
                    break
                block.append(nxt)
                j += 1
            item = Item(i + 1, section, subsection, _title(line), block, _area(section, subsection))
            joined = "\n".join(block)
            item.flags = [why for rx, why in FLAG_PATTERNS if rx.search(joined)]
            items.append(item)
            i = j
            continue
        i += 1
    return items


def issue_body(item: Item, sha: str) -> str:
    where = f"{item.section}" + (f" › {item.subsection}" if item.subsection else "")
    quoted = item.text[:MAX_QUOTE_LINES]
    body = [
        f"Moved from `TODO.md`, *{where}*, line {item.line}:",
        f"https://github.com/{REPO}/blob/{sha}/TODO.md#L{item.line}",
        "",
        "The item as it stood, word for word:",
        "",
    ]
    body += ["> " + ln if ln.strip() else ">" for ln in quoted]
    if len(item.text) > MAX_QUOTE_LINES:
        body += [">", f"> ... (continues in TODO.md, {len(item.text) - MAX_QUOTE_LINES} more lines)"]
    body += ["", f"<!-- todo-md-key:{item.key} -->"]
    return "\n".join(body)


def plan_markdown(items: list[Item]) -> str:
    out = [
        "# Moving TODO.md's open items to issues: the plan",
        "",
        f"{len(items)} open items. {sum(1 for i in items if i.flags)} are flagged as possibly done or not wanted;",
        "those are skipped unless Captain says to move them. Made by `tools/todo_to_issues.py`; nothing is created by this list.",
        "",
        "| Line | Area | Title | Section | Flag |",
        "|---|---|---|---|---|",
    ]
    for i in items:
        sec = i.section + (f" › {i.subsection}" if i.subsection else "")
        out.append(f"| {i.line} | {i.area[5:]} | {i.title.replace('|', '/')} | {sec.replace('|', '/')} | {', '.join(i.flags)} |")
    return "\n".join(out) + "\n"


def gh(*args: str, input_json: dict | None = None) -> str:
    cmd = ["gh", "api", *args]
    if input_json is not None:
        cmd += ["--input", "-"]
    res = subprocess.run(cmd, input=json.dumps(input_json) if input_json is not None else None, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"gh api {' '.join(args)} failed: {res.stderr.strip()}")
    return res.stdout


def existing_keys() -> set[str]:
    keys: set[str] = set()
    page = 1
    while True:
        data = json.loads(gh("-X", "GET", f"repos/{REPO}/issues", "-f", "state=all", "-f", "labels=from-todo", "-f", "per_page=100", "-f", f"page={page}"))
        for issue in data:
            keys.update(re.findall(r"todo-md-key:([0-9a-f]{12})", issue.get("body") or ""))
        if len(data) < 100:
            return keys
        page += 1


def create(items: list[Item], include_flagged: bool) -> None:
    sha = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()
    have = {l["name"] for l in json.loads(gh("-X", "GET", f"repos/{REPO}/labels", "-f", "per_page=100"))}
    for name, (color, desc) in LABELS.items():
        if name not in have:
            gh(f"repos/{REPO}/labels", input_json={"name": name, "color": color, "description": desc})
            print(f"label {name}")
    done = existing_keys()
    for item in items:
        if item.flags and not include_flagged:
            print(f"skip (flagged: {', '.join(item.flags)}) L{item.line} {item.title}")
            continue
        if item.key in done:
            print(f"skip (already an issue) L{item.line} {item.title}")
            continue
        out = json.loads(gh(f"repos/{REPO}/issues", input_json={
            "title": item.title,
            "body": issue_body(item, sha),
            "labels": ["task", "from-todo", item.area],
        }))
        print(f"#{out['number']} L{item.line} {item.title}")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--todo", default=str(ROOT / "TODO.md"))
    ap.add_argument("--json", action="store_true", help="print the plan as JSON")
    ap.add_argument("--create", action="store_true", help="create labels and issues (needs --yes)")
    ap.add_argument("--yes", action="store_true", help="confirm --create")
    ap.add_argument("--include-flagged", action="store_true", help="also move items flagged as possibly done")
    args = ap.parse_args(argv)
    items = parse(Path(args.todo).read_text(encoding="utf-8"))
    if args.create:
        if not args.yes:
            print("--create makes issues on GitHub; add --yes once Captain has agreed.", file=sys.stderr)
            return 2
        create(items, args.include_flagged)
    elif args.json:
        print(json.dumps([asdict(i) | {"key": i.key} for i in items], indent=2, ensure_ascii=False))
    else:
        print(plan_markdown(items), end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
