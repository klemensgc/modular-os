// The card at the top of the screen (K0-161): a question starts the superagent by itself, what it proposes waits for one
// click, and only one conversation receives. Two instances, ports 48994-48995; Claude Code is a stand-in on PATH.
import { test, before, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { start } from './helpers/two-macs.mjs';

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-card-')));
let M, A, B, shows;
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what, ms = 10000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const v = fn(); if (v) return v; } assert.fail(`timed out: ${what}`); }
const json = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const put = (f, s, mode) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, typeof s === 'string' ? s : JSON.stringify(s), { mode }); return f; };
const app = i => json(path.join(i.data, 'app.json')), item = (i, id) => json(path.join(i.queue, `${id}.json`));
const metaFile = (i, id) => path.join(i.inbox, id, 'meta.json'), meta = (i, id) => json(metaFile(i, id));
const change = (i, id, more) => put(metaFile(i, id), { ...meta(i, id), ...more });
const tool = i => path.join(i.home, '.local/bin/modularos');
const run = (i, args, env = {}) => JSON.parse(spawnSync(tool(i), ['app', ...args], { env: { ...i.env, ...env }, input: '', encoding: 'utf8' }).stdout);
const claude = id => ({ CLAUDE_CODE_SESSION_ID: id, CLAUDECODE: '1' });
const procs = [];
const open = (i, args, env = {}) => { const p = spawn(tool(i), args, { env: { ...i.env, ...env }, stdio: ['ignore', 'pipe', 'pipe'] }); p.o = ''; for (const s of [p.stdout, p.stderr]) s.on('data', d => { p.o += d; }); p.done = new Promise(r => p.on('close', () => r(p.o))); procs.push(p); return p; };
const S = 'aaaaaaaa-1111-2222-3333-444444444444';
const ago = min => new Date(Date.now() - min * 60e3).toISOString();
async function ask(text, i = B) {
  const p = open(i, ['ask', 'send', '--to', i === A ? 'mac-b' : 'mac-a', '--text', text], claude('asker')), to = i === A ? B : A;
  const id = await until(() => /^sent (\w{12}) to/m.exec(p.o)?.[1], `sent: ${p.o}`);
  await until(() => meta(to, id), 'arrived');
  return { p, id };
}
const calls = () => (fs.existsSync(path.join(A.home, 'claude.log')) ? fs.readFileSync(path.join(A.home, 'claude.log'), 'utf8').trim().split('\n') : []);
const card = (id, kind) => until(() => app(A).proposals?.find(p => p.id === id && (!kind || p.kind === kind)), `card ${kind} for ${id}`);
const none = id => until(() => app(A).proposals && !app(A).proposals.some(p => p.id === id), `no card for ${id}`);
const letAll = i => { for (const d of fs.existsSync(i.inbox) ? fs.readdirSync(i.inbox) : []) if (!['answered', 'declined', undefined].includes(meta(i, d)?.state)) i.cli(['inbox', 'drop', d]); };
// The app is closed for a moment.
async function closed(fn) {
  const p = spawn('/bin/sleep', ['600']);
  procs.push(p);
  assert.equal(run(A, ['cards', String(p.pid)]).ok, true);
  p.kill('SIGKILL');
  await until(() => app(A).cards === false, 'closed');
  await fn();
  assert.equal(run(A, ['cards', String(shows.pid)]).ok, true);
  await until(() => app(A).cards, 'open again');
}
const starts = () => calls().filter(c => c.startsWith('--bg'));

before(async () => {
  fs.mkdirSync(path.join(ROOT, 'A', '.claude'), { recursive: true });
  M = await start(ROOT, { port: 48994, retryMs: 300 });
  ({ A, B } = M);
  A.env.MODULAROS_ENGINE_CLAUDE_APP = '/nowhere';
  put(path.join(A.home, '.local/bin/claude'), `#!/bin/sh
echo "$*" >> "$HOME/claude.log"
case "$1" in
  auth) [ ! -f "$HOME/signed-out" ] ;;
  --bg) echo "backgrounded · 0123abcd" ;;
esac
`, 0o755);
  shows = spawn('/bin/sleep', ['600']); // the app
  procs.push(shows);
});
after(async () => { for (const p of procs) p.kill('SIGKILL'); await M?.stop(); fs.rmSync(ROOT, { recursive: true, force: true }); });
beforeEach(() => { for (const f of ['superagent.json', 'watch.json']) fs.rmSync(path.join(A.data, f), { force: true }); fs.rmSync(path.join(A.home, 'claude.log'), { force: true }); });

test('without an app that shows cards nothing is new: a notification, nothing starts, no proposals', async () => {
  const { id } = await ask('Old way?');
  await until(() => A.helperCalls().some(c => c.mode === 'notify' && c.id === id), 'the notification');
  assert.deepEqual([app(A).cards, app(A).proposals, starts()], [false, undefined, []]);
  assert.equal(run(A, ['cards', '999999']).ok, false, 'a process that is not there');
  assert.equal(run(A, ['cards', String(shows.pid)], claude('x')).error, 'not-the-app');
  assert.equal(run(A, ['cards', String(shows.pid)]).ok, true);
  await until(() => app(A).cards && app(A).proposals, 'cards');
  assert.equal(run(A, ['cards', '0']).ok, true);
  await until(() => app(A).cards === false && !app(A).proposals, 'the notch is off');
  run(A, ['cards', String(shows.pid)]);
  await until(() => app(A).cards, 'and on again');
  const mark = path.join(A.data, 'cards.json'), was = json(mark);
  put(mark, { pid: process.pid, born: 'another time' });
  await until(() => app(A).cards === false, 'its number belongs to another program now');
  put(mark, was);
  await until(() => app(A).cards, 'the app again');
  A.cli(['inbox', 'drop', id]);
});

test('somebody new: nobody takes the question until the person lets them in; then the superagent starts by itself', async () => {
  const { id } = await ask('Hello,\nare you there?'), c = await card(id, 'admit'), notes = A.helperCalls().length;
  assert.deepEqual([c.from.name, c.question, c.state, c.text], ['Ben B', 'Hello,\nare you there?', 'ready', undefined]);
  const w = open(A, ['inbox', 'wait', '--start'], claude('early'));
  await sleep(1500);
  assert.equal(w.o, '');
  assert.match(A.cli(['inbox'], claude('early')).stdout, new RegExp(`${id}.*lets them in first`));
  const { id: id2 } = await ask('Still there?');
  await sleep(600);
  assert.deepEqual(app(A).proposals.map(p => p.id), [id], 'one card for one new person');
  await closed(async () => { await sleep(1500); assert.equal(w.o, '', 'a closed app lets nobody in'); });
  w.kill('SIGKILL'); await w.done;
  fs.rmSync(path.join(A.data, 'superagent.json'), { force: true });
  assert.deepEqual(starts(), []);
  assert.equal(run(A, ['allow', id, 'other']).error, 'changed');
  assert.equal(run(A, ['allow', id, c.sum], claude('x')).error, 'not-the-app');
  assert.equal(run(A, ['allow', id, c.sum]).ok, true);
  await until(() => starts().length, 'the superagent');
  assert.deepEqual(starts(), ['--bg --permission-mode default --name Superagent /superagent app'], 'it always asks, and no text of the question on the command line');
  await none(id2);
  assert.deepEqual(A.helperCalls().slice(notes).filter(c => c.mode === 'notify'), [], 'no notification beside the card');
  await sleep(2500);
  assert.equal(starts().length, 1);
  letAll(A);
});

test('a proposed answer: the card has all of it, one click sends exactly that with its files', async () => {
  const { p, id } = await ask('Which limit?'), f = put(path.join(A.home, 'w', 'limits.json'), '{"n":5}');
  const got = A.cli(['inbox', 'wait', '--start'], claude('s1')).stdout;
  assert.match(got, /Do not use answer send\. Propose: modularos answer draft/);
  assert.match(A.cli(['answer', 'draft', id, '--text', 'Five.\nSource: x', '--attach', f], claude('s1')).stdout, /gets nothing until/);
  const c = await card(id, 'answer');
  assert.deepEqual([c.text, c.files, c.question], ['Five.\nSource: x', ['limits.json'], 'Which limit?']);
  A.cli(['answer', 'draft', id, '--text', 'Six.', '--attach', f], claude('s1'));
  assert.equal(run(A, ['allow', id, c.sum]).error, 'changed', 'not what the person saw');
  const c2 = await until(() => app(A).proposals.find(x => x.id === id && x.text === 'Six.'), 'the new one');
  put(f, '{"n":6}');
  assert.match(run(A, ['allow', id, c2.sum]).note, /a file changed/);
  put(f, '{"n":5}');
  const r = run(A, ['allow', id, c2.sum]);
  assert.equal(r.ok, true, r.note);
  assert.equal(run(A, ['allow', id, c2.sum]).error, 'unknown-id', 'once');
  assert.match(await until(() => /ANSWER>>>/.test(p.o) && p.o, 'the answer'), /attachment: [\s\S]*Six\./);
  await none(id);
  assert.deepEqual(item(A, r.id).attachments, [f]);
});

test('not now: the card goes, the question stays, a new proposal brings a card again', async () => {
  const { id } = await ask('Later?');
  A.cli(['inbox', 'take', id], claude('s1'));
  A.cli(['answer', 'draft', id, '--text', 'One'], claude('s1'));
  assert.equal(run(A, ['later', id, (await card(id, 'answer')).sum]).ok, true);
  await none(id);
  assert.ok(app(A).waiting.some(w => w.id === id));
  A.cli(['answer', 'draft', id, '--text', 'Two'], claude('s1'));
  assert.equal((await card(id, 'answer')).text, 'Two');
  letAll(A);
});

test('passed to another conversation: only after the click, and what came of it is a card again', async () => {
  const { id } = await ask('Can you fix the build?');
  A.cli(['inbox', 'take', id], claude('s1'));
  assert.match(A.cli(['answer', 'pass', id, '--text', 'x'], claude('s1')).stderr, /usage/);
  assert.match(A.cli(['answer', 'pass', id, '--to', 'aaaaaaaa', '--text', 'x'], claude('s1')).stderr, /usage/, 'the whole number, or what it may send is not held back');
  assert.match(A.cli(['answer', 'pass', id, '--to', S, '--text', 'x'.repeat(3601)], claude('s1')).stderr, /up to 3600/);
  assert.match(A.cli(['answer', 'pass', id, '--to', S, '--text', '/clear'], claude('s1')).stderr, /does not begin with/);
  assert.match(A.cli(['answer', 'pass', id, '--to', S, '--text', 'Fix the build.'], claude('s1')).stdout, /gets nothing until/);
  let c = await card(id, 'pass');
  assert.deepEqual([c.text, c.to, c.state], ['Fix the build.', S, 'ready']);
  assert.match(c.tail, new RegExp(`answer draft ${id} --text`));
  run(A, ['allow', id, c.sum]);
  c = await until(() => app(A).proposals.find(x => x.id === id && x.state === 'allowed'), 'allowed');
  assert.equal(run(A, ['passed', id, c.sum, 'claude']).ok, true);
  await none(id);
  assert.ok(meta(A, id).heldBy[S], 'that conversation has seen it');
  const w = open(A, ['inbox', 'wait', '--start'], claude('s2'));
  await sleep(1200);
  assert.equal(w.o, '', 'the superagent does not take it again');
  w.kill('SIGKILL');
  A.cli(['answer', 'draft', id, '--text', 'Fixed.'], claude(S));
  assert.equal((await card(id, 'answer')).text, 'Fixed.');
  // the conversation closed before the text went in
  A.cli(['answer', 'pass', id, '--to', S, '--text', 'Again.'], claude('s1'));
  c = await card(id, 'pass');
  run(A, ['allow', id, c.sum]);
  assert.equal(run(A, ['passed', id, c.sum, 'gone']).ok, true);
  assert.match((await card(id, 'stuck')).why, /is closed/);
  letAll(A);
});

test('a file that came can go to a conversation too', async () => {
  const f = put(path.join(B.home, 'w', 'plan.pdf'), 'PLAN');
  B.cli(['file', 'send', '--to', 'mac-a', f]);
  const items = () => fs.readdirSync(A.queue).map(n => json(path.join(A.queue, n))).filter(Boolean);
  const offer = await until(() => items().find(i => i.state === 'offer' || i.kind === 'received'), 'the file');
  if (offer.state === 'offer') A.cli(['file', 'accept', offer.id]);
  const got = await until(() => items().find(i => i.kind === 'received'), 'received');
  assert.match(A.cli(['inbox', 'wait', '--start'], claude('s1')).stdout, /file from Ben B/);
  A.cli(['answer', 'pass', got.id, '--to', S, '--text', `Read ${got.path}`], claude('s1'));
  const c = await card(got.id, 'pass');
  assert.deepEqual([c.file, c.question, c.tail], ['plan.pdf', '', undefined]);
  run(A, ['allow', got.id, c.sum]);
  assert.equal(run(A, ['passed', got.id, c.sum, 'codex']).ok, true);
  await none(got.id);
});

test('nothing came of it: the card says so after five minutes, or at once why it could not start', async () => {
  const { id } = await ask('Anyone?');
  A.cli(['inbox', 'take', id], claude('s1'));
  await sleep(500);
  assert.equal(app(A).proposals.length, 0);
  change(A, id, { receivedAt: ago(6) });
  await sleep(500);
  assert.equal(app(A).proposals.length, 0, 'the app is open for a moment only: the superagent begins to look now');
  put(path.join(A.data, 'cards.json'), { ...json(path.join(A.data, 'cards.json')), at: ago(6) });
  const c = await card(id, 'stuck');
  assert.deepEqual([c.why, run(A, ['allow', id, c.sum]).error], [undefined, 'unknown-id']);
  assert.equal(run(A, ['later', id, c.sum]).ok, true);
  await none(id);
  letAll(A);
  fs.rmSync(path.join(A.data, 'superagent.json'), { force: true });
  put(path.join(A.home, 'signed-out'), '');
  const { id: q } = await ask('And now?');
  assert.equal((await card(q, 'stuck')).why, "Claude Code isn't signed in.");
  fs.rmSync(path.join(A.home, 'signed-out'));
  assert.equal(fs.existsSync(path.join(A.home, '.local/share/modularos-engine/superagent.command')), false, 'no window');
  assert.equal(app(A).superagent.open, false);
  // ten minutes later it is tried once more
  change(A, q, { woke: [ago(11)] });
  await until(() => starts().length, 'tried again');
  letAll(A);
});

test('one question that could not be looked into holds up no other, and one with a card is not taken again', async () => {
  const { id: old } = await ask('An old one?');
  await until(() => starts().length, 'the superagent');
  change(A, old, { woke: [ago(50), ago(40), ago(30)] });
  fs.rmSync(path.join(A.data, 'superagent.json'), { force: true });
  await sleep(1000);
  assert.equal(starts().length, 1, 'three times at most');
  const { id } = await ask('A new one?');
  await until(() => starts().length === 2, 'for the new one');
  for (const q of [old, id]) { A.cli(['inbox', 'take', q], claude('s1')); A.cli(['answer', 'draft', q, '--text', 'Yes'], claude('s1')); }
  assert.equal(run(A, ['later', id, (await card(id, 'answer')).sum]).ok, true);
  for (const q of [old, id]) change(A, q, { owner: 999999, woke: undefined });
  fs.rmSync(path.join(A.data, 'superagent.json'), { force: true });
  await sleep(1500);
  assert.equal(starts().length, 2, 'its conversation is gone, the card is not');
  assert.deepEqual(app(A).proposals.map(p => p.id), [old]);
  const list = A.cli(['inbox'], claude('s9')).stdout;
  assert.match(list, new RegExp(`${old}.*: its card is at the top of the screen, leave it`));
  assert.match(list, new RegExp(`${id}.*: the person put it aside, only if they ask: modularos inbox take`));
  // its superagent lives, but has long stopped waiting: what stands on a card does not count as work
  change(A, id, { owner: shows.pid });
  put(path.join(A.data, 'superagent.json'), { client: 'claude', session: 's1', owner: shows.pid, waitEndedAt: ago(600) });
  await until(() => app(A).superagent.open === false, 'not open');
  letAll(A);
});

test('stopped while the text went in: that conversation counts as one that has seen the question', async () => {
  const { id } = await ask('Stop it?');
  A.cli(['inbox', 'take', id], claude('s1'));
  A.cli(['answer', 'pass', id, '--to', S, '--text', 'Do it.'], claude('s1'));
  const { sum } = await card(id, 'pass');
  run(A, ['allow', id, sum]);
  assert.equal(run(A, ['later', id, sum]).ok, true);
  assert.equal(run(A, ['passed', id, sum, 'claude']).ok, true);
  assert.ok(meta(A, id).heldBy[S]);
  letAll(A);
});

test('a superagent without a window: what it hears still reaches the person', async () => {
  const bg = '0123abcd-1111-2222-3333-444444444444', told = (mode, id) => () => A.helperCalls().some(c => c.mode === mode && c.id === id);
  const { p, id: mine } = await ask('What do you think?', A);
  p.kill('SIGKILL'); await p.done;
  put(path.join(A.data, 'superagent.json'), { client: 'claude', session: null, bg: ['0123abcd'] });
  let w = open(A, ['inbox', 'wait', '--start'], claude(bg));
  await until(() => json(path.join(A.data, 'superagent.json')).session === bg, 'waits');
  B.cli(['answer', 'send', mine, '--text', 'Good.']);
  assert.match(await w.done, /Good\./);
  await until(told('info', mine), 'the notification');
  assert.notEqual(item(A, mine).heard, true, 'new in the app');
  await closed(async () => {
    w = open(A, ['inbox', 'wait', '--start'], claude(bg));
    await until(() => json(path.join(A.data, 'watch.json')), 'waits');
    const { id } = await ask('And without the app?');
    assert.match(await w.done, new RegExp(`question ${id}`));
    await until(told('notify', id), 'the notification', 15000);
  });
  letAll(A);
});

test('the app closes before anybody took the question: a notification after all', async () => {
  put(path.join(A.data, 'superagent.json'), { client: 'claude', session: null, startedAt: ago(0) }); // one is just starting
  const { id } = await ask('Anybody?'), came = () => A.helperCalls().some(c => c.mode === 'notify' && c.id === id);
  await sleep(1000);
  assert.equal(came(), false);
  await closed(() => until(came, 'the notification', 15000));
  letAll(A);
});

test('only Codex: words from the app reach it at once, all of them, and it does not wait after that', async () => {
  const say = text => JSON.parse(spawnSync(tool(A), ['app', 'say', '--from', 'person', '--to', 'ben-b'], { env: A.env, input: text, encoding: 'utf8' }).stdout);
  fs.renameSync(path.join(A.home, '.claude'), path.join(A.home, 'no-claude'));
  put(path.join(A.data, 'superagent.json'), { client: 'codex', session: null, startedAt: ago(0) });
  assert.equal(say('What is the limit?').to, 'running');
  assert.equal(say('And the date?').to, 'running');
  const got = A.cli(['inbox', 'wait', '--start']).stdout;
  assert.match(got, /What is the limit\?[\s\S]*And the date\?/);
  assert.equal(json(path.join(A.data, 'superagent.json')).startedAt, undefined, 'the next words open a window');
  assert.match(A.cli(['inbox', 'wait', '--start']).stdout, /Codex is not told when something comes/);
  fs.renameSync(path.join(A.home, 'no-claude'), path.join(A.home, '.claude'));
});

test('one superagent: Codex does not wait, the last /superagent gets everything, the one before is told once', async () => {
  const c = open(A, ['inbox', 'wait']);
  assert.match(await c.done, /Codex is not told when something comes/);
  const first = open(A, ['inbox', 'wait', '--start'], claude('one-1111'));
  await until(() => json(path.join(A.data, 'watch.json')), 'waits');
  const second = open(A, ['inbox', 'wait'], claude('two-2222')); // a skill from before this version
  assert.match(await first.done, /Questions go to another conversation now/);
  assert.match(A.cli(['inbox', 'wait'], claude('one-1111')).stdout, /Questions go to another conversation now/);
  const { id } = await ask('Who takes it?');
  assert.match(await second.done, new RegExp(`question ${id}`));
  assert.equal(meta(A, id).session, 'two-2222');
  const back = open(A, ['inbox', 'wait', '--start'], claude('one-1111'));
  await until(() => json(path.join(A.data, 'superagent.json')).session === 'one-1111', 'typed again there');
  assert.equal(back.o, '');
  back.kill('SIGKILL');
  letAll(A);
});

test('trusted: nobody has to let them in', async () => {
  for (const d of fs.readdirSync(A.inbox)) fs.rmSync(path.join(A.inbox, d), { recursive: true });
  for (const f of fs.readdirSync(A.queue)) fs.rmSync(path.join(A.queue, f), { force: true });
  const { id } = await ask('Again a stranger?');
  await card(id, 'admit');
  put(path.join(A.data, 'trust.json'), { 'ben-b': { node: 'nB', login: 'ben@x', at: ago(1) } });
  await until(() => starts().length, 'the superagent');
  await none(id);
  fs.rmSync(path.join(A.data, 'trust.json'));
  fs.rmSync(path.join(A.data, 'superagent.json'), { force: true });
  // the notch is off: as before there were cards
  run(A, ['cards', '0']);
  const w = open(A, ['inbox', 'wait', '--start'], claude('s1'));
  assert.match(await w.done, new RegExp(`question ${id}`));
  run(A, ['cards', String(shows.pid)]);
  letAll(A);
});
