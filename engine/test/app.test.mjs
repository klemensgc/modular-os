// What the app sees and does: app.json, `modularos app resend` and `app open`, somebody coming back after
// a day, closing a question, and which conversation is the superagent. Two instances, ports 48970-48971.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { start } from './helpers/two-macs.mjs';
import { CLIENT } from './helpers/fake-client.mjs';
import { unmet } from '../src/lock.mjs';

// The version under test and the ones after it, so that raising the version breaks no test.
const V = JSON.parse(fs.readFileSync(new URL('../package.json', import.meta.url), 'utf8')).version;

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-app-')));
let M, A, B;
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what, ms = 10000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const v = fn(); if (v) return v; } assert.fail(`timed out: ${what}`); }
const app = i => { try { return JSON.parse(fs.readFileSync(path.join(i.data, 'app.json'), 'utf8')); } catch { return null; } };
const item = (i, id) => JSON.parse(fs.readFileSync(path.join(i.queue, `${id}.json`), 'utf8'));
const run = (i, ...args) => { const r = i.cli(['app', ...args]); assert.equal(r.stdout.trim().split('\n').length, 1, 'one line'); return JSON.parse(r.stdout); };
const online = on => A.setTailnet({ ...A.defaultTailnet, peers: [{ ...A.defaultTailnet.peers[0], online: on }] });
const old = hours => ({ MODULAROS_TEST_NOW: new Date(Date.now() - hours * 3600e3).toISOString() });
// ask send stays open until the answer; the question itself is out at once.
async function ask(i, text, extra = {}) {
  const p = spawn(path.join(i.home, '.local/bin/modularos'), ['ask', 'send', '--to', i === A ? 'mac-b' : 'mac-a', '--text', text], { env: { ...i.env, ...extra }, stdio: ['ignore', 'pipe', 'inherit'] });
  let o = ''; p.stdout.on('data', d => { o += d; });
  const id = await until(() => /^sent (\w{12}) to/m.exec(o)?.[1], 'sent');
  p.kill('SIGKILL'); // the conversation that asked is closed
  return id;
}

before(async () => { M = await start(ROOT, { port: 48970, retryMs: 300 }); ({ A, B } = M); });
after(async () => { await M?.stop(); fs.rmSync(ROOT, { recursive: true, force: true }); });

test('app.json: the shape both sides agreed on; written again when nothing changes only for the time', async () => {
  await until(() => app(A)?.network === 'ok', 'app.json');
  await until(() => app(A).team[0], 'the team');
  assert.deepEqual({ ...app(A), at: 0 }, { v: 1, engine: V, at: 0, network: 'ok', alertStyle: null, superagent: { open: false, client: 'codex', session: null, where: null, apps: ['terminal'] },
    waiting: [], sent: [], back: [], cards: false, team: [{ slug: 'ben-b', name: 'Ben B', device: 'mac-b', online: true, mine: false, computer: false, met: false }], recent: [], trusted: [], said: null, people: 0, base: { nodes: 0, build: { state: 'idle' }, files: [], private: 0, daily: true }, works: [], delegate: { ready: false, ...(unmet().length ? { why: unmet()[0] } : { why: 'nobody', allow: [] }) }, update: null });
  assert.equal(fs.statSync(path.join(A.data, 'app.json')).mode & 0o777, 0o600);
  const { at } = app(A);
  await sleep(500);
  assert.equal(app(A).at, at);
  A.setTailnet({ self: null, peers: [], network: 'signed-out' });
  await until(() => app(A).network === 'signed-out', 'signed out');
  A.setTailnet({ self: null, peers: [], network: 'needs-approval' });
  await until(() => app(A).network === 'needs-approval', 'waits for approval');
  assert.ok(!('alone' in app(A)), 'only when the network works');
  A.setTailnet({ ...A.defaultTailnet, peers: [] });
  await until(() => app(A).network === 'ok' && app(A).alone === true, 'nobody there: a field of its own, never a new word for the network');
  A.setTailnet({ ...A.defaultTailnet, peers: [{ ...A.defaultTailnet.peers[0], online: false }] });
  await until(() => !('alone' in app(A)), 'a Mac that is off is somebody');
  A.setTailnet();
  await until(() => app(A).network === 'ok' && app(A).team[0]?.online, 'back online');
});

test('undelivered after a day; "is back" only when the other Mac answers; Send again; the late answer finds its way', async () => {
  online(false);
  await B.stopListener();
  const q = await ask(A, 'Did the \u202estaging\ndeploy finish?', old(73)), f = path.join(A.home, 'w', 'plan.pdf');
  fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, 'PLAN');
  const r = A.cli(['file', 'send', '--to', 'mac-b', f], old(73));
  assert.match(r.stdout, /^not sent yet: plan\.pdf: Ben B's Mac \(mac-b\) isn't on the network/m, r.stderr);
  await until(() => app(A).sent.filter(x => x.state === 'undelivered').length === 2, 'undelivered');
  const [s, file] = app(A).sent;
  assert.deepEqual({ ...s, at: 0 }, { id: q, kind: 'question', to: { slug: 'ben-b', name: 'Ben B', device: 'mac-b' }, text: 'Did the staging deploy finish?', at: 0, state: 'undelivered', online: false, canResend: true, auto: false, hold: 'offline', why: "Not delivered: it did not get through to Ben B's Mac in 3 days." });
  assert.deepEqual([file.kind, file.text, file.canResend], ['file', 'plan.pdf', true]);
  assert.match(A.cli(['inbox']).stdout, new RegExp(`^question ${q} .*not delivered: .* To send it again: modularos app resend ${q}$`, 'm'));

  online(true); // on the network, but modularOS does not answer there yet
  await until(() => app(A).sent[0].online, 'online');
  await sleep(700);
  assert.deepEqual(app(A).back, []);
  await B.startListener();
  await until(() => app(A).back.length, 'back');
  assert.deepEqual(app(A).back, [{ slug: 'ben-b', name: 'Ben B', ids: [q, file.id] }]);
  await sleep(700);
  assert.equal(A.helperCalls().filter(c => c.mode === 'back').length, 1, 'one notification per return');
  assert.equal(item(A, q).state, 'undelivered', 'nothing goes out by itself after a day');

  assert.deepEqual(run(A, 'resend', 'ffffffffffff'), { ok: false, error: 'unknown-id' });
  assert.deepEqual(run(A, 'resend', q, file.id), { ok: true });
  await until(() => item(A, q).state === 'delivered', 'delivered');
  await until(() => app(A).back.length === 0, 'nothing left');
  assert.deepEqual(run(A, 'resend', q), { ok: false, error: 'not-resendable' });
  const offer = await until(() => app(B).waiting.find(w => w.kind === 'file'), 'the file asks to be accepted');
  assert.deepEqual([offer.text, offer.from.name, offer.state], ['plan.pdf', 'Ann A', 'waiting']);
  assert.match(run(B, 'open', offer.id).dry, /superagent\.command$/);
  assert.equal(B.cli(['file', 'accept', offer.id]).status, 0);
  await until(() => item(A, file.id).state === 'delivered', 'the file arrives');

  // the answer: nobody waits in a conversation any more
  assert.equal(B.cli(['answer', 'send', q, '--text', 'Yes, at noon.']).status, 0);
  await until(() => app(A).sent.find(x => x.id === q).state === 'answered', 'answered');
  // Nobody read it yet; once the conversation has it, the app stops showing it.
  assert.equal(app(A).sent.find(x => x.id === q).told, false);
  await until(() => A.helperCalls().some(c => c.mode === 'info' && c.id === q), 'a notification says so');
  assert.match(fs.readFileSync(run(A, 'open', q).dry, 'utf8'), new RegExp(`'\\$superagent show ${q}'`));
  const w = A.cli(['inbox', 'wait']).stdout; // or the open superagent gets it
  assert.match(w, new RegExp(`^question ${q} to Ben B`, 'm'));
  assert.match(w, /<<<ANSWER from [^\n]*\nYes, at noon\.\nANSWER>>>/);
  assert.match(A.cli(['inbox', 'take', q]).stdout, /Yes, at noon\./);
  await until(() => app(A).sent.find(x => x.id === q).told === true, 'told');
});

test('text changed after it was approved cannot be sent again', async () => {
  online(false);
  const q = await ask(A, 'Old text', old(73));
  await until(() => app(A).sent.find(x => x.id === q)?.state === 'undelivered', 'undelivered');
  fs.writeFileSync(path.join(A.queue, `${q}.json`), JSON.stringify({ ...item(A, q), text: 'Other text' }));
  await until(() => app(A).sent.find(x => x.id === q).canResend === false, 'canResend');
  assert.deepEqual(run(A, 'resend', q), { ok: false, error: 'not-resendable' });
  online(true);
});

test('the superagent stays open while it answers; a question is closed without an answer', async () => {
  const q = await ask(A, 'Which contract version?');
  await until(() => app(B).waiting.some(w => w.id === q && w.state === 'waiting'), 'waiting');
  assert.match(fs.readFileSync(run(B, 'open', q).dry, 'utf8'), new RegExp(`'\\$superagent answer ${q}'`));
  assert.ok(JSON.parse(B.cli(['app', 'open', q], { MODULAROS_ENGINE_DRY_OPEN: '' }).stdout).dry, 'a test never opens a window, whatever it forgot to set');
  const w = B.cli(['inbox', 'wait'], { CLAUDE_CODE_SESSION_ID: 'session-1' });
  assert.match(w.stdout, /Which contract version\?/);
  await until(() => app(B).superagent.open, 'open');
  assert.deepEqual(app(B).superagent, { open: true, client: 'claude', session: 'session-1', where: null, apps: ['terminal'] });
  assert.equal(JSON.parse(fs.readFileSync(path.join(B.inbox, q, 'meta.json'))).session, 'session-1');
  // more than ten minutes later it still holds the question
  const f = path.join(B.data, 'superagent.json'), s = JSON.parse(fs.readFileSync(f, 'utf8'));
  fs.writeFileSync(f, JSON.stringify({ ...s, waitEndedAt: old(1).MODULAROS_TEST_NOW }));
  await sleep(300);
  assert.equal(app(B).superagent.open, true);
  assert.match(B.cli(['inbox', 'drop', q]).stdout, new RegExp(`^closed ${q}; Ann A was told: closed without an answer$`, 'm'), 'at once, also right after "opened"');
  await until(() => !app(B).waiting.length && !app(B).superagent.open, 'closed');
  assert.match(B.cli(['answer', 'send', q, '--text', 'x']).stderr, /already declined/);
});

test('an answer is heard only when a conversation printed it, not when one was waiting', async () => {
  const q = await ask(A, 'Is it done?');
  await until(() => app(B).waiting.some(w => w.id === q), 'waiting');
  // The conversation that asked died, and its mark still names a living process.
  fs.writeFileSync(path.join(A.data, `wait-${q}.json`), JSON.stringify({ pid: process.pid }));
  B.cli(['inbox', 'take', q]); B.cli(['answer', 'send', q, '--text', 'Done.']);
  await until(() => app(A).sent.find(x => x.id === q).state === 'answered', 'answered');
  assert.deepEqual([item(A, q).told, app(A).sent.find(x => x.id === q).told], [true, false]);
  assert.match(A.cli(['ask', 'wait', q]).stdout, /Done\./);
  await until(() => app(A).sent.find(x => x.id === q).told === true, 'heard');
});

test('an answer on its way hides the question', async () => {
  const q = await ask(A, 'And now?');
  await until(() => app(B).waiting.some(w => w.id === q), 'waiting');
  await A.stopListener();
  assert.equal(B.cli(['answer', 'send', q, '--text', 'Soon.']).status, 0);
  await until(() => !app(B).waiting.some(w => w.id === q) && app(B).sent.some(x => x.kind === 'answer' && x.state === 'approved'), 'on its way');
  await A.startListener();
  await until(() => item(A, q).state === 'answered', 'arrives by itself');
});

test('app build and app where, through the background process: app.json follows, a restart goes on, Stop ends it', async () => {
  const write = (f, s, mode) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s, { mode }); }, built = () => app(A).base.build;
  const calls = () => (fs.existsSync(path.join(A.home, 'calls.jsonl')) ? fs.readFileSync(path.join(A.home, 'calls.jsonl'), 'utf8').trim().split('\n').map(l => JSON.parse(l)) : []);
  write(path.join(A.home, '.local/bin/codex'), CLIENT, 0o755);
  write(path.join(A.home, 'plan.json'), JSON.stringify([{ ms: 60000 }, {}]));
  write(path.join(A.home, '.codex/history.jsonl'), ['Ada owns the glaze tests', 'the launch moved to May'].map((text, i) => JSON.stringify({ session_id: `s${i}`, ts: Math.round(Date.now() / 1000) - i, text })).join('\n'));
  for (const i of [0, 1]) write(path.join(A.home, `.codex/sessions/2026/12/01/rollout-${i}.jsonl`), JSON.stringify({ type: 'session_meta', payload: { id: `s${i}`, cwd: path.join(A.home, 'w', `p${i}`), source: 'cli' } }) + '\n');
  assert.deepEqual([run(A, 'where', 'claude'), run(A, 'where', 'terminal')], [{ ok: false, error: 'bad-place' }, { ok: true }]);
  await until(() => app(A).superagent.where === 'terminal', 'where');
  assert.deepEqual([built(), calls().length], [{ state: 'idle' }, 0]);

  assert.deepEqual(run(A, 'build'), { ok: true });
  await until(() => calls().length === 1, 'the client runs');
  await until(() => built().state === 'building' && built().total === 2, 'building');
  assert.deepEqual(built(), { state: 'building', done: 0, total: 2 });
  assert.match(A.cli(['batch', 'next']).stderr, /being built in the background/);
  await A.stopListener();
  assert.equal(spawnSync('/usr/bin/pgrep', ['-f', path.join(A.home, '.local/bin/codex')]).status, 1, 'the client ended with it');
  await A.startListener();
  await until(() => built().state === 'ready', 'ready');
  assert.deepEqual([calls().length, app(A).base.nodes], [3, 3]); // two projects, and Ben
  assert.match(A.cli(['batch', 'next']).stdout, /nothing to analyse/);
  assert.doesNotMatch(fs.readFileSync(path.join(A.data, 'listener.log'), 'utf8'), /glaze|launch/);
  assert.deepEqual(run(A, 'build', '--stop'), { ok: true });
  await until(() => !fs.existsSync(path.join(A.data, 'build')), 'nothing to stop');
  assert.equal(built().state, 'ready');
});
