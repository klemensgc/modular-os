import { test, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';

// Temp HOME set before any path is read; paths follow HOME.
const ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-batch-'));
process.env.HOME = path.join(ROOT, 'home');
process.env.MODULAROS_TEST_NOW = '2026-12-20T12:00:00.000Z';
const batch = await import('../src/batch.mjs');
after(() => fs.rmSync(ROOT, { recursive: true, force: true }));

const HOME = process.env.HOME, MC = path.join(HOME, 'modularos-superagent'), STATE = path.join(MC, 'state');
const W = (name) => path.join(HOME, 'w', name);
const day = (d, h = 10) => new Date(Date.UTC(2026, 11, 15, h) - d * 86400000).toISOString(); // d days before 2026-12-15
let seq = 0;
const P = (folder, ts, text = 'some prompt', client = 'cc') => ({ id: crypto.createHash('sha256').update(String(seq++)).digest('hex').slice(0, 16), client, ts, folder, session: '', text });
function store(rows) {
  rows.sort((a, b) => a.ts.localeCompare(b.ts) || a.id.localeCompare(b.id));
  fs.mkdirSync(path.join(MC, 'prompts'), { recursive: true });
  fs.writeFileSync(path.join(MC, 'prompts', 'prompts.jsonl'), rows.map((r) => JSON.stringify(r) + '\n').join(''));
  return rows;
}
const state = (name) => (fs.existsSync(path.join(STATE, name)) ? JSON.parse(fs.readFileSync(path.join(STATE, name), 'utf8')) : null);
function change(obj) {
  const f = path.join(MC, 'drafts', `c${seq++}.json`);
  fs.mkdirSync(path.dirname(f), { recursive: true });
  fs.writeFileSync(f, JSON.stringify(obj));
  return f;
}
function capture(fn) {
  const orig = process.stdout.write;
  let s = '';
  process.stdout.write = (c) => { s += c; return true; };
  try { fn(); } finally { process.stdout.write = orig; }
  return s;
}

beforeEach(() => fs.rmSync(MC, { recursive: true, force: true }));

test('ranking uses the 90 days before the newest prompt; top 10 only without --all', () => {
  const rows = [];
  for (let i = 0; i < 50; i++) rows.push(P(W('old'), day(120 + i))); // busy, but before the window
  rows.push(P(W('old'), day(1)));
  for (let i = 0; i < 5; i++) rows.push(P(W('new'), day(i)));
  for (let k = 0; k < 10; k++) rows.push(P(W(`p${k}`), day(10 + k)), P(W(`p${k}`), day(10 + k, 11)));
  store(rows);
  const first = batch.nextBatch();
  assert.equal(first.open.project, W('new'));
  const seen = [];
  for (let b = batch.nextBatch(); b.open; b = batch.nextBatch()) {
    assert.equal(new Set(b.items.map((p) => p.folder)).size, 1);
    seen.push(b.open.project);
    batch.commitBatch(b.open.id, change({ nodes: [] }));
  }
  assert.equal(seen.length, 10);
  assert.ok(!seen.includes(W('old')) && !seen.includes(W('p9')));
  const out = capture(() => batch.batchCommand(['next']));
  assert.match(out, /nothing to analyse/);
  assert.match(out, /53 prompts wait/);
  const rest = [];
  for (let b = batch.nextBatch(true); b.open; b = batch.nextBatch(true)) { rest.push(b.open.project); batch.commitBatch(b.open.id, change({ nodes: [] })); }
  assert.deepEqual(rest, [W('p9'), W('old')]);
  assert.equal(state('analysed.json').ids.length, rows.length);
});

test('one batch is at most 120 prompts, newest first, and the same until committed', () => {
  const rows = store(Array.from({ length: 130 }, (_, i) => P(W('big'), new Date(Date.UTC(2026, 11, 1, 0, 0, i)).toISOString())));
  const b = batch.nextBatch();
  assert.equal(b.items.length, 120);
  assert.equal(b.remaining, 10);
  const newestFirst = [...rows].sort((x, y) => y.ts.localeCompare(x.ts)).slice(0, 120).map((p) => p.id);
  assert.deepEqual(b.open.ids, newestFirst);
  store([...rows, P(W('other'), day(-1)), P(W('big'), day(-2))]);
  const again = batch.nextBatch();
  assert.equal(again.open.id, b.open.id);
  assert.deepEqual(again.open.ids, b.open.ids);
  assert.deepEqual(state('batch.json'), { id: b.open.id, project: W('big'), ids: b.open.ids });
});

test('one batch is at most 24000 characters', () => {
  store(Array.from({ length: 30 }, (_, i) => P(W('long'), day(i), 'y'.repeat(1000))));
  assert.equal(batch.nextBatch().items.length, 24);
});

test('commit is atomic: a bad node writes nothing and keeps the batch open', () => {
  store([P(W('a'), day(1)), P(W('a'), day(2)), P(W('b'), day(3))]);
  const b = batch.nextBatch();
  const good = { path: 'projects/a.md', type: 'project', sources: [b.open.ids[0].slice(0, 8)], state: 'A is a thing.' };
  assert.throws(() => batch.commitBatch(b.open.id, change({ nodes: [good, { ...good, path: 'projects/a2.md', sources: ['0000000000000000'] }] })), /unknown source/);
  assert.throws(() => batch.commitBatch(b.open.id, change({ nodes: [good, { ...good, path: '../escape.md' }] })), /invalid node path/);
  assert.throws(() => batch.commitBatch('wrong', change({ nodes: [good] })), /does not match/);
  assert.ok(!fs.existsSync(path.join(MC, 'base', 'projects', 'a.md')));
  assert.equal(state('analysed.json'), null);
  assert.deepEqual(state('batch.json').ids, b.open.ids);
  assert.equal(batch.nextBatch().open.id, b.open.id);
  const out = capture(() => batch.batchCommand(['commit', b.open.id, change({ nodes: [good] })]));
  assert.match(out, /2 prompts marked analysed/);
  assert.ok(fs.existsSync(path.join(MC, 'base', 'projects', 'a.md')));
  assert.match(fs.readFileSync(path.join(MC, 'base', 'index.md'), 'utf8'), /^- projects\/a\.md \| A is a thing\. \| - \| /m);
  assert.deepEqual(state('analysed.json').ids, [...b.open.ids].sort());
  assert.equal(state('batch.json'), null);
  assert.throws(() => batch.commitBatch(b.open.id, change({ nodes: [] })), /no open batch/);
  assert.equal(batch.nextBatch().open.project, W('b'));
});

test('unknown-folder prompts only when includeUnknown', () => {
  store([P(null, day(1), 'line one\nline two', 'cx')]);
  assert.match(capture(() => batch.batchCommand(['next'])), /nothing to analyse/);
  fs.mkdirSync(STATE, { recursive: true });
  fs.writeFileSync(path.join(STATE, 'collect.json'), JSON.stringify({ initialised: true, includeUnknown: true }));
  const out = capture(() => batch.batchCommand(['next']));
  assert.match(out, /project: \(unknown folder\)/);
  const block = out.slice(out.indexOf('\n<<<PROMPTS\n') + 12, out.indexOf('\nPROMPTS>>>') + 1);
  assert.match(block, /^\[[0-9a-f]{8}\] 2026-12-14 cx line one\\nline two\n$/);
  assert.match(out, /Analysis protocol/);
  assert.match(out, /batch: [0-9a-f]{12}\n/);
});

test('a single prompt longer than 24000 characters is cut, not sent whole', () => {
  store([P(W('huge'), day(1), 'z'.repeat(299999) + '😀'), P(W('huge'), day(2), 'short')]);
  const out = capture(() => batch.batchCommand(['next']));
  const block = out.slice(out.indexOf('\n<<<PROMPTS\n') + 12, out.lastIndexOf('PROMPTS>>>'));
  assert.ok(block.length < 24100, `batch block is ${block.length} chars`);
  assert.match(block, /…\[truncated\]\n$/);
  assert.match(out, /prompts in batch: 1\n/);
});

test('without consent, unknown-folder prompts get their own hint, not a loop to --all', () => {
  store([P(null, day(1)), P(null, day(2))]);
  for (const args of [['next'], ['next', '--all']]) {
    const out = capture(() => batch.batchCommand(args));
    assert.match(out, /nothing to analyse\n2 prompts have no known folder/);
    assert.doesNotMatch(out, /less active projects/);
  }
});

test('an open batch already marked analysed (commit cut short) is not served again', () => {
  store([P(W('a'), day(1)), P(W('b'), day(2))]);
  const b = batch.nextBatch();
  fs.writeFileSync(path.join(STATE, 'analysed.json'), JSON.stringify({ ids: b.open.ids }));
  const again = batch.nextBatch();
  assert.notEqual(again.open.id, b.open.id);
  assert.equal(again.open.project, W('b'));
});
