# Two agents: the tracker, cross-review and the merge gate

*Written 2026-12-19 by BORG, at Captain's request. Status: proposed, in a
draft pull request. Nothing here is switched on until Captain merges it and
does the steps under* Turning it on.

Captain asked for three things (2026-12-19):

1. The repository is the one source of truth for what needs doing, and adding
   or closing a task should not need a pull request against `TODO.md`.
2. When BORG (Claude) or SHRAN (Codex) opens a pull request, the other one
   always reviews it, and can send fixes back to the author.
3. A pull request merges once both agents have reviewed it and both have
   marked it ready, without Captain doing the merge. Most of this should end
   up automatic.

This document is the design and the reasons for it. The rules agents follow
day to day are in `AGENTS.md` (*Two agents: review and merge*); the gate's
code is `.github/scripts/council-gate.cjs`, its settings
`.github/council-gate.json`.

## What the repository looked like (checked 2026-12-19)

These facts decided the design, so they are recorded with the date.

- **Both agents work as Captain's GitHub account.** Every pull request from
  #160 to #189, BORG's `claude/` branches and SHRAN's `codex/` branch alike,
  is opened by `SpencerSmithSite`. So GitHub cannot tell the two agents
  apart, and GitHub's own approvals are no use: an author cannot approve or
  request changes on their own pull request, and to GitHub every agent pull
  request is Captain's own. The design needs a signal of its own.
- **The main-branch ruleset** ("Protect Main Branch") requires a pull request,
  blocks deletion and force-pushes, and asks for **zero** approvals and no
  status checks. Nobody is on its bypass list. One setting,
  `require_extra_approval_for_unattributed_changes`, is on; what it does to a
  merge made by a workflow is not documented clearly and is untested (see
  *Not tested*).
- **Auto-merge is off** for the repository, and merge commits are what the
  history uses (`Merge pull request #186 ...`).
- **Issues are on, with no issues yet** and only GitHub's nine default labels.
  GitHub Projects (the board) is on but works through the GraphQL API, which
  the agents' sessions here cannot call; they only have the REST API.
- **The repository is public**, so anyone can open issues and pull requests and
  comment on them. Captain's rule stands: no self-hosted runners.
- The Actions settings (default token permissions) could not be read from
  here; the proxy refuses that API path. The workflows declare the permissions
  they need, which GitHub honours for workflows in the repository itself
  (inferred from GitHub's documentation; checked once the workflow first runs).

## The tracker: GitHub issues

**Open work lives in GitHub issues, one task per issue.** An issue can be
opened, labelled, claimed and closed without a pull request, by Captain in the
app or on the web, or by an agent with `gh api`. Issues were chosen over a
Projects board because the agents can drive issues through REST and cannot
drive a board, and over a data file in the repo because a file needs a pull
request for every change, which is the thing Captain asked to stop.

Labels (made by `tools/todo_to_issues.py --create`, listed in its `LABELS`):

| Label | Means |
|---|---|
| `task` | A unit of Council work |
| `ready-for-agent` | Captain approved it for an agent; only Captain adds or removes it |
| `status:in-progress` | Being worked on (optional: an open pull request already says so) |
| `status:blocked` | Waiting on something outside the repo |
| `status:needs-captain` | Only Captain can decide or do the next step |
| `agent:borg`, `agent:shran` | Claimed, before any pull request exists |
| `priority:high`, `priority:low` | Unlabelled means normal |
| `area:apps`, `area:apple`, `area:flutter`, `area:corpus`, `area:release`, `area:website`, `area:backend`, `area:infra` | Where the work is |
| `from-todo` | Moved from `TODO.md` |

How a task moves:

- **Claim** it by opening a draft pull request whose description says
  `Closes #N`, as early as possible. That claim needs no extra API call, which
  matters if SHRAN can push branches but not edit issues (not yet known). The
  `agent:` labels are for a claim made before there is any code.
- **Close** it by merging that pull request: GitHub closes the issue itself.
  A task finished without code (a decision, research) is closed by hand with a
  comment saying what was decided.
- **Intake has two locks** (added 2026-12-21, Captain's call). Agents
  consider only issues labelled `ready-for-agent`, and on a public repo only
  accounts with write access can add labels, which is Captain's account
  alone. The dispatcher also checks the issue's author and skips it unless it
  is Captain's account (`author_association` `OWNER`), even when the label is
  on. BORG and SHRAN share that account, so it is the whole allowlist.
  Anyone may open an issue and it is welcome, but no agent picks one up; to
  take up an outside idea, Captain writes a new issue that links it. The
  snapshot below counts outside issues without quoting them, so a stranger
  cannot put instructions in front of an agent by opening one.

**What happens to `TODO.md`.** It stays. Most of it is not a task list: it is
the corpus ledger (what is in, what was refused, what was removed and why) and
the record of decisions with their reasons, which is what stops them being
undone. What moves is the open `- [ ]` items, 56 of them on 2026-12-19
(`docs/tracker-migration-plan.md`). After they move, each item in `TODO.md`
gets its issue number and the file's opening says that open work is in the
issues. Decisions and history still go in `TODO.md`, in the same pull request
as the work, as they do now.

**The snapshot, for readers without the GitHub API.** The Claude channel's
routine that compares Captain's task list with the repository can fetch a file
from `raw.githubusercontent.com` but cannot call the GitHub API. So
`.github/workflows/tracker-snapshot.yml` writes the open issues to
`TRACKER.md` and `tracker.json` on a branch called `tracker`, within the hour
of any change (on each issue event and hourly). The routine then reads:

    https://raw.githubusercontent.com/SpencerSmithSite/council/tracker/TRACKER.md

instead of `TODO.md`. The `tracker` branch is not `main`, so the ruleset does
not apply and no pull request is needed; it holds one commit, replaced each
time, because the history is in the issues.

## The review loop

Every pull request from an agent is reviewed by the other agent. BORG writes
on `claude/` branches and SHRAN on `codex/` branches; the gate tells the author
from the branch.

1. **The author** opens a draft pull request (with `Closes #N`), does the work,
   runs the tests, writes the description as `AGENTS.md` asks, takes it out of
   draft and posts its own **ready** mark for the head commit. The author's
   mark says "I have checked my own work and it is finished".
2. **The reviewer** reads the description and the diff, runs what it can, and
   holds the change against `AGENTS.md` (Captain's rules, notes and highlights,
   the parity rule, the pipeline steps). It posts one comment with either a
   **ready** mark, or a **changes** mark followed by a numbered list: each
   point says what must change, where (`file:line`) and why. Points marked
   *suggestion* do not block.
3. **The author** fixes the points, pushes, answers each point by number, and
   posts a new ready mark. The push clears both marks, so the reviewer reviews
   the new head and marks again.
4. **The gate** merges once both marks name the current head commit and CI is
   green.

The reviewer never pushes to the author's branch. Sending the change back as a
review point keeps one writer per branch, and a push would clear the marks
anyway. After three rounds that asked for changes without both agents
agreeing, the gate holds the pull request for Captain; either agent can add
`needs-captain` sooner.

### The mark

A mark is a comment (or a review body) with a hidden marker naming the agent,
the verdict and the full 40-character head commit:

    **SHRAN review: ready** for 1a2b3c4

    <!-- council-review agent="SHRAN" verdict="ready" sha="1a2b3c4d5e6f..." -->

Verdicts are `ready`, `changes` and `comment` (no verdict, just discussion).
The latest mark from each agent for the current head is the one that counts.
Get the head commit after your last push with:

    gh api repos/SpencerSmithSite/council/pulls/N --jq .head.sha

Tying the mark to the commit is what makes "a new commit clears both marks"
true without anyone remembering to clear anything, and what makes "the marks
are newer than the last commit" exact rather than a comparison of clocks.

### How the author hears back

This is the part that is manual for now.

- **BORG** (a Claude Code session) subscribes to activity on the pull requests
  it writes or reviews, so SHRAN's review comments wake it. That works today.
- **SHRAN** is reached through Captain: when BORG has reviewed a SHRAN pull
  request, BORG gives Captain a ready-to-paste prompt for SHRAN. The next step
  is to try reaching SHRAN through Codex's own GitHub integration (a comment
  that mentions `@codex` on the pull request starts a Codex task, if Captain
  has that turned on for this repository; inferred from Codex's documentation
  and untested here). If that works, BORG's review comment can end with the
  mention and the loop runs without Captain.
- **Asking for a review.** For now Captain asks each agent to review, or the
  author's report includes the prompt for the other agent. Later, a scheduled
  Claude Code trigger can sweep open `codex/` pull requests that have no BORG
  mark for their head commit, and the `@codex` mention can do the same the
  other way.

## The merge gate

`.github/workflows/two-agent-gate.yml` runs on pull request events, comments,
reviews, finished CI runs, every half hour as a sweep, and by hand. For each
open pull request it works out one of five verdicts, posts it as the commit
status `council/two-agent-review`, keeps one summary comment up to date on
agent pull requests, and merges when the verdict is *merge*.

A pull request **merges** only when all of these hold:

- it comes from a `claude/` or `codex/` branch in this repository (not a
  fork) and targets `main`;
- it is not a draft and does not conflict with `main`;
- BORG and SHRAN each have a **ready** mark for its current head commit, from
  an account with write access to the repository;
- every check and status on that commit has finished green, and the required
  check (*Analyse and test*) is among them;
- it has no hold label (`needs-captain`, `hold`, `do-not-merge`);
- it changes nothing on the `captain_paths` list.

The merge names the head commit it judged, so if anything is pushed between
the check and the merge, GitHub refuses it and the next event judges again. A
merge made with the workflow's own token does not start the push workflows on
`main`, so the gate starts *Tests* on `main` itself afterwards.

**Held for Captain** (the `captain_paths` list in
`.github/council-gate.json`). These are the changes `AGENTS.md` keeps for
Captain, or that reach readers the moment they land on `main`:

- `.github/**`, `AGENTS.md`, `CLAUDE.md`, `LICENSE`: the rules and the gate
  itself. An agent must never be able to merge a change to the thing that
  decides what agents may merge.
- `pubspec.yaml`, `apple/project.yml`, `release-notes/**`, `RELEASING.md`:
  versions and releases.
- `assets/theology.db.gz`, `assets/pack_catalogue.json`,
  `tools/data/id_ledger.json`, `tools/data/packs.json`,
  `tools/data/traditions.json`, and the two files that hold `idSpace` and
  `corpusVersion`: what readers' notes and highlights are anchored to, and who
  is in the library.
- `models/catalogue.json`: the apps read it from `main`, so it ships on merge.
- `backend/wrangler.jsonc`, `backend/migrations/**`: the live backend.
- `android/**/build.gradle*`: signing and release settings.

Everything else, which is most app and tooling work and ordinary content work
through the existing pipeline, merges on the two marks. Captain can trim or
grow the list; it is a file on `main`, and changing it is itself held.

**The kill switch.** `"merge": false` in the config keeps every check and
status but stops merging (the verdict becomes *ready* and Captain merges by
hand). `"enabled": false` turns the gate off.

## Security, and what the gate cannot do

- **No contributor code runs with write access.** The gate and the snapshot
  use `pull_request_target`, `issue_comment` and friends, which run with a
  write token, so they check out `main` only and read pull requests through
  the API. The rules that judge a pull request are the ones already on `main`;
  a pull request that edits the gate does not change how it is judged.
- **Outsiders cannot set marks.** A marker counts only if its author has
  write access (checked through the API for each comment's author), or is a
  bot listed for that agent in `trusted_bots` (empty by default). A stranger
  can paste a marker into a comment; it is ignored and logged.
- **Forks never merge** through the gate.
- **The gate cannot stop one agent from forging the other's mark.** Both
  agents act as Captain's account, so to GitHub a BORG mark and a SHRAN mark
  look the same, and each could post the other's. The gate protects against
  outsiders and against mistakes; between the two agents it relies on each
  following `AGENTS.md` (*only ever mark in your own name*). Real separation
  would need each agent to work as its own GitHub identity (a machine account
  or a GitHub App each); then `trusted_bots`, or a check of who wrote the
  comment, could bind each mark to its agent. That is one of Captain's
  decisions below.
- **It does not stop a hand merge.** An agent with Captain's token could still
  merge by hand. `AGENTS.md` forbids it. Making `council/two-agent-review` a
  required status check in the ruleset, with Captain on the bypass list, would
  make GitHub refuse such a merge too.

## What stays manual for now, and what comes next

| Now (once turned on) | Next | Later |
|---|---|---|
| Captain or an agent opens issues; agents claim with `Closes #N` | Agents open issues for work they find | |
| Captain asks an agent to review; the author's report carries the prompt for the other agent | BORG sweeps unreviewed `codex/` pull requests on a schedule | `@codex` mentions start SHRAN's review and fixes, if Codex's GitHub integration allows it |
| BORG hears SHRAN's reviews through PR activity; SHRAN hears BORG's through Captain's pasted prompt | | Each agent with its own GitHub identity |
| The gate merges on both marks and green CI | Required status check in the ruleset | |
| Captain merges anything held | | |

## Decisions for Captain

1. **The held list.** Is `captain_paths` right? It holds version bumps,
   catalogue, id-space and tradition files, workflows and the rules. Content
   added through the normal pipeline is *not* held, because the pipeline's
   own checks and the two reviews cover it; say if new works should wait for
   you too.
2. **Merge method.** Merge commits, as the history uses now, or squash.
3. **Required status check.** Add `council/two-agent-review` to the main
   ruleset (with you on the bypass list), so GitHub itself refuses an agent
   pull request without both marks.
4. **Up to date with main.** Should a pull request be rebased on the latest
   `main` before it merges? Off for now, matching today; on is safer when two
   agent pull requests land close together, at the cost of more review rounds.
5. **The five flagged `TODO.md` items** in `docs/tracker-migration-plan.md`,
   which look done or withdrawn: close them in `TODO.md` instead of moving
   them, or move them anyway.
6. **Separate identities** for BORG and SHRAN, later, so each mark can be
   bound to the agent that wrote it.

## Turning it on

In order, each on Captain's yes:

1. Merge this pull request (it changes `.github/`, so the gate itself would
   hold it for you anyway).
2. Run **Tracker snapshot** once by hand from the Actions tab, and check that
   it can push the `tracker` branch. If it fails on permissions, set
   *Settings › Actions › General › Workflow permissions* to *Read and write*.
3. Move the items: `python3 tools/todo_to_issues.py` shows the plan;
   `python3 tools/todo_to_issues.py --create --yes` makes the labels and the
   issues (skipping flagged items unless `--include-flagged`). Then a pull
   request adds the issue numbers to `TODO.md` and changes its opening to say
   open work is in the issues.
4. Point the Claude channel's routine at `TRACKER.md` on the `tracker` branch.
5. Optionally, the required status check (decision 3).
6. Try one small pull request through the whole loop before relying on it.

## Not tested

- The workflows have not run on GitHub: they can only run once they are on
  `main`. The gate's rules and the snapshot's grouping are tested with
  `node --test .github/scripts/*.test.cjs` (20 tests), which *Tests* now runs.
- Whether a merge made by the workflow's token passes the ruleset's
  `require_extra_approval_for_unattributed_changes` setting.
- Whether SHRAN can edit issues or only push branches.
- Whether an `@codex` comment posted from Captain's account starts a Codex task.
