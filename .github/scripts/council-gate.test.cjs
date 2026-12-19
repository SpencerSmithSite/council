'use strict';

// Tests for the two-agent merge gate. Run with:
//   node --test .github/scripts/*.test.cjs
// They need nothing but Node 20 or later: no network, no packages.

const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const fs = require('node:fs');
const gate = require('./council-gate.cjs');

const config = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'council-gate.json'), 'utf8'));
const SHA = 'a'.repeat(40);
const OLD = 'b'.repeat(40);

function pr(overrides = {}) {
  const repo = { full_name: 'SpencerSmithSite/council', default_branch: 'main' };
  return {
    state: 'open',
    draft: false,
    mergeable: true,
    labels: [],
    head: { sha: SHA, ref: 'claude/some-work', repo },
    base: { ref: 'main', repo },
    ...overrides,
  };
}

function mark(agent, verdict, sha = SHA) {
  return `**${agent} review: ${verdict}**\n<!-- council-review agent="${agent}" verdict="${verdict}" sha="${sha}" -->`;
}

let nextId = 1;
function item(body, extra = {}) {
  const id = nextId++;
  return { id, login: 'SpencerSmithSite', isBot: false, canWrite: true, body, at: `2026-12-19T00:00:${String(id).padStart(2, '0')}Z`, ...extra };
}

const greenChecks = [{ name: 'Analyse and test', status: 'completed', conclusion: 'success' }];

function run(overrides = {}) {
  return gate.evaluate({
    pr: pr(overrides.pr),
    files: overrides.files || ['lib/src/screens/home.dart'],
    items: overrides.items || [item(mark('BORG', 'ready')), item(mark('SHRAN', 'ready'))],
    checks: overrides.checks || greenChecks,
    statuses: overrides.statuses || [],
    config: overrides.config || config,
  });
}

test('parses a marker and drops malformed ones', () => {
  const names = Object.keys(config.agents);
  assert.deepEqual(gate.parseMarkers(mark('SHRAN', 'ready'), names), [{ agent: 'SHRAN', verdict: 'ready', sha: SHA }]);
  assert.deepEqual(gate.parseMarkers('<!-- council-review agent="MALLORY" verdict="ready" sha="' + SHA + '" -->', names), []);
  assert.deepEqual(gate.parseMarkers('<!-- council-review agent="BORG" verdict="ship it" sha="' + SHA + '" -->', names), []);
  assert.deepEqual(gate.parseMarkers('<!-- council-review agent="BORG" verdict="ready" sha="abc1234" -->', names), []);
  assert.deepEqual(gate.parseMarkers('agent="BORG" verdict="ready"', names), []);
});

test('merges when both agents marked the head commit ready and CI is green', () => {
  const v = run();
  assert.equal(v.conclusion, 'merge', v.reasons.join(' '));
  assert.equal(v.author, 'BORG');
  assert.equal(v.reviewer, 'SHRAN');
});

test('reports ready but does not merge when merging is switched off', () => {
  assert.equal(run({ config: { ...config, merge: false } }).conclusion, 'ready');
});

test('a new commit clears both marks', () => {
  const v = run({ items: [item(mark('BORG', 'ready', OLD)), item(mark('SHRAN', 'ready', OLD))] });
  assert.equal(v.conclusion, 'waiting');
  assert.match(v.reasons.join(' '), /BORG \(author\) has not marked aaaaaaa ready/);
});

test('one mark is not enough', () => {
  assert.equal(run({ items: [item(mark('BORG', 'ready'))] }).conclusion, 'waiting');
});

test('the latest mark for the head commit wins', () => {
  assert.equal(run({ items: [item(mark('BORG', 'ready')), item(mark('SHRAN', 'changes')), item(mark('SHRAN', 'ready'))] }).conclusion, 'merge');
  assert.equal(run({ items: [item(mark('BORG', 'ready')), item(mark('SHRAN', 'ready')), item(mark('SHRAN', 'changes'))] }).conclusion, 'waiting');
});

test('marks from accounts without write access count for nothing', () => {
  const v = run({ items: [item(mark('BORG', 'ready')), item(mark('SHRAN', 'ready'), { login: 'stranger', canWrite: false })] });
  assert.equal(v.conclusion, 'waiting');
  assert.equal(v.marks.ignored, 1);
});

test('a bot counts only for the agent that lists it', () => {
  const bot = { login: 'chatgpt-codex-connector[bot]', isBot: true, canWrite: false };
  const untrusted = run({ items: [item(mark('BORG', 'ready')), item(mark('SHRAN', 'ready'), bot)] });
  assert.equal(untrusted.conclusion, 'waiting');
  const withBot = { ...config, agents: { ...config.agents, SHRAN: { ...config.agents.SHRAN, trusted_bots: [bot.login] } } };
  assert.equal(run({ config: withBot, items: [item(mark('BORG', 'ready')), item(mark('SHRAN', 'ready'), bot)] }).conclusion, 'merge');
  assert.equal(run({ config: withBot, items: [item(mark('BORG', 'ready'), bot), item(mark('SHRAN', 'ready'), bot)] }).conclusion, 'waiting');
});

test('CI must be green, finished and include the required checks', () => {
  assert.equal(run({ checks: [{ name: 'Analyse and test', status: 'completed', conclusion: 'failure' }] }).conclusion, 'waiting');
  assert.equal(run({ checks: [{ name: 'Analyse and test', status: 'in_progress', conclusion: null }] }).conclusion, 'waiting');
  assert.equal(run({ checks: [] }).conclusion, 'waiting');
  assert.equal(run({ checks: [...greenChecks, { name: 'Apple', status: 'completed', conclusion: 'skipped' }] }).conclusion, 'merge');
  assert.equal(run({ statuses: [{ context: config.status_context, state: 'pending' }] }).conclusion, 'merge');
  assert.equal(run({ statuses: [{ context: 'other', state: 'failure' }] }).conclusion, 'waiting');
});

test('drafts and conflicts wait', () => {
  assert.equal(run({ pr: { draft: true } }).conclusion, 'waiting');
  assert.equal(run({ pr: { mergeable: false } }).conclusion, 'waiting');
});

test('hold labels and Captain files hold the pull request even when both are ready', () => {
  assert.equal(run({ pr: { labels: [{ name: 'needs-captain' }] } }).conclusion, 'held');
  for (const f of ['.github/workflows/test.yml', '.github/council-gate.json', 'AGENTS.md', 'pubspec.yaml', 'apple/project.yml',
    'tools/data/id_ledger.json', 'release-notes/2026.12.20-apple.txt', 'models/catalogue.json', 'backend/migrations/0002.sql']) {
    assert.equal(run({ files: [f] }).conclusion, 'held', f);
  }
  for (const f of ['TODO.md', 'lib/src/reader/reader.dart', 'tools/ingest_wesley.py', 'apple/Council/Home/HomeView.swift', 'docs/x.md']) {
    assert.equal(run({ files: [f] }).conclusion, 'merge', f);
  }
});

test('the gate does not apply to Captain, forks or other bases', () => {
  assert.equal(run({ pr: { head: { sha: SHA, ref: 'feature/x', repo: { full_name: 'SpencerSmithSite/council' } } } }).conclusion, 'not-eligible');
  assert.equal(run({ pr: { head: { sha: SHA, ref: 'claude/x', repo: { full_name: 'someone/council' } } } }).conclusion, 'not-eligible');
  assert.equal(run({ pr: { head: { sha: SHA, ref: 'claude/x', repo: null } } }).conclusion, 'not-eligible');
  const repo = { full_name: 'SpencerSmithSite/council', default_branch: 'main' };
  assert.equal(run({ pr: { base: { ref: 'release', repo } } }).conclusion, 'not-eligible');
  assert.equal(run({ config: { ...config, enabled: false } }).conclusion, 'not-eligible');
});

test('SHRAN branches are authored by SHRAN', () => {
  const repo = { full_name: 'SpencerSmithSite/council', default_branch: 'main' };
  const v = run({ pr: { head: { sha: SHA, ref: 'codex/old-spelling-search', repo } } });
  assert.equal(v.author, 'SHRAN');
  assert.equal(v.reviewer, 'BORG');
});

test('too many review rounds hold for Captain unless they now agree', () => {
  const shas = ['c', 'd', 'e'].map((x) => x.repeat(40));
  const rounds = shas.map((s) => item(mark('SHRAN', 'changes', s)));
  assert.equal(run({ items: [...rounds, item(mark('BORG', 'ready'))] }).conclusion, 'held');
  assert.equal(run({ items: [...rounds, item(mark('BORG', 'ready')), item(mark('SHRAN', 'ready'))] }).conclusion, 'merge');
});

test('globs', () => {
  assert.ok(gate.globToRegExp('.github/**').test('.github/workflows/a.yml'));
  assert.ok(gate.globToRegExp('android/**/build.gradle*').test('android/app/build.gradle.kts'));
  assert.ok(gate.globToRegExp('android/**/build.gradle*').test('android/build.gradle.kts'));
  assert.ok(!gate.globToRegExp('AGENTS.md').test('docs/AGENTS.md'));
  assert.ok(!gate.globToRegExp('release-notes/**').test('release-notes.md'));
});

test('the summary names the author, the reviewer and the head commit', () => {
  const body = gate.summaryBody(run({ items: [item(mark('BORG', 'ready'))] }));
  assert.ok(body.startsWith(gate.SUMMARY_MARKER));
  assert.match(body, /Author: BORG\. Reviewer: SHRAN\./);
  assert.ok(!body.includes('<!-- council-review'));
});
