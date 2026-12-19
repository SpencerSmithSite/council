'use strict';

// The two-agent merge gate. See docs/two-agent-workflow.md for the design and
// the reasons behind it.
//
// A pull request from BORG (Claude, branches under claude/) or SHRAN (Codex,
// branches under codex/) is merged by this workflow only when:
//
//   - both agents have posted a "ready" mark naming the pull request's current
//     head commit, so any new commit clears both marks;
//   - every mark came from an account with write access to the repository
//     (or a bot listed for that agent in .github/council-gate.json), so an
//     outside contributor's comment counts for nothing;
//   - CI on that head commit is green and the required checks are present;
//   - nothing on the pull request is held for Captain (a hold label, or a
//     file on the captain_paths list);
//   - it is not a draft, it targets main, and it comes from a branch in this
//     repository rather than a fork.
//
// The pure functions are exported for .github/scripts/council-gate.test.cjs.
// run() is the part that talks to GitHub, called from actions/github-script.
// It never checks out or runs code from the pull request.

const MARK_RE = /<!--\s*council-review\b([^>]*?)-->/g;
const ATTR_RE = /([a-z_]+)\s*=\s*"([^"]*)"/gi;
const VERDICTS = new Set(['ready', 'changes', 'comment']);
const WRITE_PERMISSIONS = new Set(['admin', 'maintain', 'write']);
const SUMMARY_MARKER = '<!-- council-gate-summary -->';

// Every council-review marker in a comment body, normalised. Unknown agents,
// verdicts or malformed commit ids are dropped rather than guessed at.
function parseMarkers(body, agentNames) {
  const out = [];
  if (!body) return out;
  for (const m of body.matchAll(MARK_RE)) {
    const attrs = {};
    for (const a of m[1].matchAll(ATTR_RE)) attrs[a[1].toLowerCase()] = a[2].trim();
    const agent = (attrs.agent || '').toUpperCase();
    const verdict = (attrs.verdict || '').toLowerCase();
    const sha = (attrs.sha || '').toLowerCase();
    if (!agentNames.includes(agent)) continue;
    if (!VERDICTS.has(verdict)) continue;
    if (!/^[0-9a-f]{40}$/.test(sha)) continue;
    out.push({ agent, verdict, sha });
  }
  return out;
}

// Which agent wrote the pull request, from its branch name. null when the
// branch belongs to neither agent (Captain's own work, or anyone else's).
function authorAgent(branch, config) {
  for (const [name, agent] of Object.entries(config.agents)) {
    if ((agent.branch_prefixes || []).some((p) => branch.startsWith(p))) return name;
  }
  return null;
}

// May this comment's author set marks for this agent?
function trustedFor(item, agent, config) {
  if (item.isBot) return (config.agents[agent].trusted_bots || []).includes(item.login);
  return item.canWrite === true;
}

// items: [{ id, login, isBot, canWrite, body, at }] from issue comments and
// review bodies. Returns the latest trusted mark per agent for headSha, every
// trusted mark (for counting review rounds), and how many markers were
// ignored because their author could not set them.
function collectMarks(items, headSha, config) {
  const agentNames = Object.keys(config.agents);
  const all = [];
  let ignored = 0;
  const sorted = [...items].sort((a, b) => (a.at < b.at ? -1 : a.at > b.at ? 1 : a.id - b.id));
  for (const item of sorted) {
    for (const mark of parseMarkers(item.body, agentNames)) {
      if (!trustedFor(item, mark.agent, config)) {
        ignored += 1;
        continue;
      }
      all.push({ ...mark, at: item.at, id: item.id });
    }
  }
  const current = {};
  for (const mark of all) if (mark.sha === headSha) current[mark.agent] = mark;
  return { current, all, ignored };
}

function globToRegExp(glob) {
  let re = '';
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    if (c === '*') {
      if (glob[i + 1] === '*') {
        if (glob[i + 2] === '/') {
          re += '(?:.*/)?';
          i += 2;
        } else {
          re += '.*';
          i += 1;
        }
      } else {
        re += '[^/]*';
      }
    } else if (c === '?') {
      re += '[^/]';
    } else {
      re += c.replace(/[.+^${}()|[\]\\]/g, '\\$&');
    }
  }
  return new RegExp(`^${re}$`);
}

function captainFiles(paths, config) {
  const res = (config.captain_paths || []).map(globToRegExp);
  return paths.filter((p) => res.some((r) => r.test(p)));
}

// checks: [{ name, status, conclusion }] check runs on the head commit.
// statuses: [{ context, state }] commit statuses on the head commit.
function ciState(checks, statuses, config) {
  const pending = [];
  const failing = [];
  const ok = new Set();
  for (const c of checks) {
    if (c.status !== 'completed') pending.push(c.name);
    else if (['success', 'neutral', 'skipped'].includes(c.conclusion)) ok.add(c.name);
    else failing.push(`${c.name} (${c.conclusion})`);
  }
  for (const s of statuses) {
    if (s.context === config.status_context) continue;
    if (s.state === 'pending') pending.push(s.context);
    else if (s.state === 'success') ok.add(s.context);
    else failing.push(`${s.context} (${s.state})`);
  }
  const missing = (config.required_checks || []).filter((n) => !ok.has(n) && !pending.includes(n));
  const requiredPending = (config.required_checks || []).filter((n) => pending.includes(n));
  return { pending, failing, missing, requiredPending, green: !pending.length && !failing.length && !missing.length };
}

// The verdict for one pull request. conclusion is one of:
//   not-eligible  the gate does not apply (not an agent's PR, a fork, closed)
//   held          only Captain can move it (hold label, Captain's files)
//   waiting       something is still to happen (marks, CI, draft, conflicts)
//   ready         everything passes but merging is switched off in the config
//   merge         merge it now
function evaluate({ pr, files, items, checks, statuses, config }) {
  const reasons = [];
  const headSha = pr.head.sha.toLowerCase();
  const author = authorAgent(pr.head.ref, config);
  const result = (conclusion, extra = {}) => ({ conclusion, reasons, author, headSha, ...extra });

  if (!config.enabled) return (reasons.push('The gate is switched off in .github/council-gate.json.'), result('not-eligible'));
  if (pr.state !== 'open') return (reasons.push('The pull request is not open.'), result('not-eligible'));
  if (!pr.head.repo || pr.head.repo.full_name !== pr.base.repo.full_name) {
    reasons.push('It comes from a fork. Only branches in this repository can be merged by the agents.');
    return result('not-eligible');
  }
  if (pr.base.ref !== pr.base.repo.default_branch) {
    reasons.push(`It targets ${pr.base.ref}, not ${pr.base.repo.default_branch}.`);
    return result('not-eligible');
  }
  if (!author) {
    reasons.push('Its branch is not an agent branch (claude/ or codex/), so Captain merges it by hand.');
    return result('not-eligible');
  }

  const marks = collectMarks(items, headSha, config);
  const agents = Object.keys(config.agents);
  const reviewer = agents.find((a) => a !== author);
  const rounds = new Set(marks.all.filter((m) => m.verdict === 'changes').map((m) => m.sha)).size;
  const bothReady = agents.every((a) => marks.current[a] && marks.current[a].verdict === 'ready');

  let held = false;
  const holdLabels = (pr.labels || []).map((l) => l.name).filter((n) => (config.hold_labels || []).includes(n));
  if (holdLabels.length) {
    held = true;
    reasons.push(`Held for Captain by the label ${holdLabels.join(', ')}.`);
  }
  const touched = captainFiles(files, config);
  if (touched.length) {
    held = true;
    const shown = touched.slice(0, 8).join(', ') + (touched.length > 8 ? `, and ${touched.length - 8} more` : '');
    reasons.push(`It changes files that only Captain merges: ${shown}.`);
  }
  if (!bothReady && rounds >= (config.max_review_rounds || Infinity)) {
    held = true;
    reasons.push(`${rounds} review rounds have asked for changes without both agents agreeing, so it waits for Captain.`);
  }

  const waits = [];
  if (pr.draft) waits.push('It is still a draft.');
  for (const a of agents) {
    const m = marks.current[a];
    const role = a === author ? 'author' : 'reviewer';
    if (!m) waits.push(`${a} (${role}) has not marked ${headSha.slice(0, 7)} ready.`);
    else if (m.verdict === 'changes') waits.push(`${a} (${role}) asked for changes on ${headSha.slice(0, 7)}.`);
    else if (m.verdict !== 'ready') waits.push(`${a} (${role}) commented on ${headSha.slice(0, 7)} without marking it ready.`);
  }
  const ci = ciState(checks, statuses, config);
  if (ci.failing.length) waits.push(`CI is failing: ${ci.failing.join(', ')}.`);
  if (ci.pending.length) waits.push(`CI is still running: ${ci.pending.join(', ')}.`);
  if (ci.missing.length) waits.push(`Required checks have not reported: ${ci.missing.join(', ')}.`);
  if (pr.mergeable === false) waits.push('It conflicts with main.');

  const extra = { marks, reviewer, rounds, ci };
  if (held) return (reasons.push(...waits), result('held', extra));
  if (waits.length) return (reasons.push(...waits), result('waiting', extra));
  reasons.push(`BORG and SHRAN both marked ${headSha.slice(0, 7)} ready and CI is green.`);
  return result(config.merge ? 'merge' : 'ready', extra);
}

const STATUS = {
  'not-eligible': ['pending', 'Not an agent PR: Captain merges it by hand'],
  held: ['failure', 'Held for Captain'],
  waiting: ['pending', 'Waiting for both agents, CI or a draft to clear'],
  ready: ['success', 'Both agents ready and CI green (auto-merge off)'],
  merge: ['success', 'Both agents ready and CI green'],
};

function summaryBody(verdict) {
  const heading = {
    'not-eligible': 'The two-agent gate does not apply to this pull request.',
    held: 'This pull request is held for Captain.',
    waiting: 'This pull request is waiting before it can merge.',
    ready: 'Both agents marked this pull request ready and CI is green. Automatic merging is switched off, so Captain merges it.',
    merge: 'Both agents marked this pull request ready and CI is green, so it is being merged.',
  }[verdict.conclusion];
  const lines = [SUMMARY_MARKER, `**Two-agent gate:** ${heading}`, ''];
  for (const r of verdict.reasons) lines.push(`- ${r}`);
  if (verdict.author) {
    lines.push('', `Author: ${verdict.author}. Reviewer: ${verdict.reviewer}. Head: \`${verdict.headSha}\`.`);
    lines.push('Marks count only for that exact commit; a new push clears them. How to mark: docs/two-agent-workflow.md.');
  }
  return lines.join('\n');
}

async function paginate(github, fn, params) {
  return github.paginate(fn, { per_page: 100, ...params });
}

async function evaluateOne({ github, core, owner, repo, number, config }) {
  const { data: pr } = await github.rest.pulls.get({ owner, repo, pull_number: number });
  const files = (await paginate(github, github.rest.pulls.listFiles, { owner, repo, pull_number: number }))
    .flatMap((f) => [f.filename, f.previous_filename].filter(Boolean));
  const comments = await paginate(github, github.rest.issues.listComments, { owner, repo, issue_number: number });
  const reviews = await paginate(github, github.rest.pulls.listReviews, { owner, repo, pull_number: number });
  const checks = (await paginate(github, github.rest.checks.listForRef, { owner, repo, ref: pr.head.sha }))
    .map((c) => ({ name: c.name, status: c.status, conclusion: c.conclusion }));
  const { data: combined } = await github.rest.repos.getCombinedStatusForRef({ owner, repo, ref: pr.head.sha });
  const statuses = combined.statuses.map((s) => ({ context: s.context, state: s.state }));

  const permission = new Map();
  async function canWrite(login) {
    if (!permission.has(login)) {
      try {
        const { data } = await github.rest.repos.getCollaboratorPermissionLevel({ owner, repo, username: login });
        permission.set(login, WRITE_PERMISSIONS.has(data.permission));
      } catch (e) {
        permission.set(login, false);
      }
    }
    return permission.get(login);
  }

  const items = [];
  for (const c of comments) {
    if (!c.body || !c.body.includes('council-review')) continue;
    const isBot = c.user.type === 'Bot';
    items.push({ id: c.id, login: c.user.login, isBot, canWrite: isBot ? false : await canWrite(c.user.login), body: c.body, at: c.updated_at || c.created_at });
  }
  for (const r of reviews) {
    if (!r.body || !r.body.includes('council-review') || r.state === 'DISMISSED') continue;
    const isBot = r.user.type === 'Bot';
    items.push({ id: r.id, login: r.user.login, isBot, canWrite: isBot ? false : await canWrite(r.user.login), body: r.body, at: r.submitted_at });
  }

  const verdict = evaluate({ pr, files, items, checks, statuses, config });
  core.info(`#${number}: ${verdict.conclusion} - ${verdict.reasons.join(' ')}`);
  if (verdict.marks && verdict.marks.ignored) core.info(`#${number}: ignored ${verdict.marks.ignored} marker(s) from accounts that cannot set them`);

  if (pr.state !== 'open') return verdict;

  const [state, description] = STATUS[verdict.conclusion];
  const mineStatus = combined.statuses.find((x) => x.context === config.status_context);
  if (!mineStatus || mineStatus.state !== state || mineStatus.description !== description) {
    await github.rest.repos.createCommitStatus({ owner, repo, sha: pr.head.sha, state, context: config.status_context, description });
  }

  // Only agent pull requests get a summary comment; Captain's own are left quiet.
  if (verdict.author) {
    const body = summaryBody(verdict);
    const mine = comments.find((c) => c.user.login === 'github-actions[bot]' && c.body && c.body.startsWith(SUMMARY_MARKER));
    if (!mine) await github.rest.issues.createComment({ owner, repo, issue_number: number, body });
    else if (mine.body !== body) await github.rest.issues.updateComment({ owner, repo, comment_id: mine.id, body });
  }

  if (verdict.conclusion === 'merge') {
    try {
      await github.rest.pulls.merge({ owner, repo, pull_number: number, sha: pr.head.sha, merge_method: config.merge_method || 'merge' });
      core.notice(`Merged #${number} at ${pr.head.sha}`);
      // A merge made with the workflow's own token does not start push
      // workflows on main, but a dispatch does, so main is still tested.
      try {
        await github.rest.actions.createWorkflowDispatch({ owner, repo, workflow_id: 'test.yml', ref: pr.base.repo.default_branch });
      } catch (e) {
        core.warning(`Could not start Tests on main after merging #${number}: ${e.message}`);
      }
    } catch (e) {
      // Most often the head moved between reading and merging; the next event re-evaluates.
      core.warning(`Merge of #${number} refused: ${e.message}`);
    }
  }
  return verdict;
}

async function prNumbers({ github, context, owner, repo }) {
  const p = context.payload;
  switch (context.eventName) {
    case 'pull_request_target':
    case 'pull_request_review':
      return [p.pull_request.number];
    case 'issue_comment':
      return p.issue && p.issue.pull_request ? [p.issue.number] : [];
    case 'workflow_run':
      return (p.workflow_run.pull_requests || []).map((x) => x.number);
    case 'workflow_dispatch':
      if (p.inputs && p.inputs.pr) return [Number(p.inputs.pr)];
    // fall through: no number given means sweep every open pull request
    default: {
      const open = await paginate(github, github.rest.pulls.list, { owner, repo, state: 'open' });
      return open.map((x) => x.number);
    }
  }
}

async function run({ github, context, core, configPath }) {
  const fs = require('fs');
  const config = JSON.parse(fs.readFileSync(configPath, 'utf8'));
  const { owner, repo } = context.repo;
  const numbers = await prNumbers({ github, context, owner, repo });
  for (const number of numbers) {
    try {
      await evaluateOne({ github, core, owner, repo, number, config });
    } catch (e) {
      core.warning(`Could not evaluate #${number}: ${e.message}`);
    }
  }
}

module.exports = { parseMarkers, authorAgent, collectMarks, globToRegExp, captainFiles, ciState, evaluate, summaryBody, run, SUMMARY_MARKER };
