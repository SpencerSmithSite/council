#!/usr/bin/env python3
"""Self-tests for tools/todo_to_issues.py. Stdlib only: python3 tools/test_todo_to_issues.py"""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import todo_to_issues as t  # noqa: E402

SAMPLE = """# Council TODO

- [ ] **Not in a section.** Should still parse.

## Don't have — named gaps

- [x] **Done already.** Not moved.
- [ ] **A Philokalia, at all.** Closing the gap did
  not work, because:

  - the text is late;
  - nested detail stays with its parent.

- [ ] ~~**Adventist.**~~ **Not wanted since 2026-12-15**: withdrawn.

```bash
- [ ] **Inside code.** Not an item.
```

## App work

### Features seen elsewhere

- [ ] **"Is this quote real?"** *In Search since 2026-12-12 and in Ask*
- [ ] **Author pages.** One page per author.
    - [ ] **A nested open item.** Moved on its own? No: it is part of its parent.
"""


class TodoToIssues(unittest.TestCase):
    def setUp(self):
        self.items = t.parse(SAMPLE)

    def test_finds_open_items_only(self):
        self.assertEqual([i.title for i in self.items],
                         ["Not in a section", "A Philokalia, at all", "Adventist", '"Is this quote real?"', "Author pages"])

    def test_keeps_continuation_and_nested_lines(self):
        phil = self.items[1]
        self.assertIn("  - nested detail stays with its parent.", phil.text)
        self.assertEqual(phil.line, 8)
        self.assertEqual(self.items[4].text[-1].strip()[:12], "- [ ] **A ne")

    def test_sections_and_areas(self):
        self.assertEqual(self.items[1].section, "Don't have — named gaps")
        self.assertEqual(self.items[1].area, "area:corpus")
        self.assertEqual(self.items[4].subsection, "Features seen elsewhere")
        self.assertEqual(self.items[4].area, "area:apps")

    def test_flags(self):
        self.assertIn("struck through", self.items[2].flags)
        self.assertIn("says it shipped", self.items[3].flags)
        self.assertEqual(self.items[4].flags, [])

    def test_body_quotes_word_for_word_and_carries_a_key(self):
        body = t.issue_body(self.items[1], "0" * 40)
        self.assertIn("> - [ ] **A Philokalia, at all.** Closing the gap did", body)
        self.assertIn("blob/" + "0" * 40 + "/TODO.md#L8", body)
        self.assertIn(f"todo-md-key:{self.items[1].key}", body)

    def test_create_needs_yes(self):
        self.assertEqual(t.main(["--todo", __file__, "--create"]), 2)

    def test_real_todo_parses(self):
        items = t.parse((t.ROOT / "TODO.md").read_text(encoding="utf-8"))
        self.assertGreater(len(items), 0)


if __name__ == "__main__":
    unittest.main()
