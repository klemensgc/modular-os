#!/usr/bin/env node
// Real app.json files and answers of `modularos app ...` for the app's tests (apps/macos/Tests/MOCoreTests/Fixtures/
// engine-rozmowa.json): two instances on loopback talk to each other, seen from Ann's Mac. Nothing here is written by
// hand, so a change of the engine that the app does not expect shows up there. Run it after changing thread.mjs or app.mjs:
//   node scripts/app-samples.mjs <file>
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { start } from '../test/helpers/two-macs.mjs';

const target = process.argv[2];
if (!target) { console.error('usage: app-samples.mjs <file>'); process.exit(1); }
const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-samples-'))), samples = {}, replies = {};
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what) { for (const end = Date.now() + 15000; Date.now() < end; await sleep(25)) { const v = fn(); if (v) return v; } throw new Error(`timed out: ${what}: ${JSON.stringify(state())}`); }
const json = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const put = (f, s, mode) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s, { mode }); return f; };
fs.mkdirSync(path.join(ROOT, 'A', '.claude'), { recursive: true });
const M = await start(ROOT, { port: 48927, retryMs: 300 }), { A, B } = M;
const tool = i => path.join(i.home, '.local/bin/modularos'), claude = id => ({ CLAUDE_CODE_SESSION_ID: id, CLAUDECODE: '1' });
const app = (i, args, input = '', env = {}) => JSON.parse(spawnSync(tool(i), ['app', ...args], { env: { ...i.env, ...env }, input, encoding: 'utf8' }).stdout);
const thread = (i, slug, ...more) => app(i, ['thread', slug, ...more]).items ?? [];
const bg = (i, args, env = {}) => { const p = spawn(tool(i), args, { env: { ...i.env, ...env }, stdio: ['ignore', 'pipe', 'pipe'] }); p.o = ''; for (const s of [p.stdout, p.stderr]) s.on('data', d => { p.o += d; }); return p; };
const ask = async (i, text, env) => { const p = bg(i, ['ask', 'send', '--to', i === A ? 'mac-b' : 'mac-a', '--text', text], env); return { p, id: await until(() => /^sent (\w{12}) to/m.exec(p.o)?.[1], p.o) }; };
const state = () => json(path.join(A.data, 'app.json'));
// Both at one moment: app.json says already what `ready` waits for.
async function sample(name, ready) {
  await until(() => ready(state()), name);
  samples[name] = { app: state(), thread: app(A, ['thread', 'ben-b']) };
}

try {
  A.env.MODULAROS_ENGINE_CLAUDE_APP = '/nowhere';
  put(path.join(A.home, '.local/bin/claude'), '#!/bin/sh\n[ "$1" != auth ] || [ ! -f "$HOME/signed-out" ] || exit 1\n[ "$1" != --bg ] || echo "backgrounded · 0123abcd · Superagent"\n', 0o755);

  // A picture came and a file went out; Ben asked, Ann answered in the app; Ann asked, Ben answered.
  const png = put(path.join(B.home, 'w/poster.png'), Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64'));
  B.cli(['file', 'send', '--to', 'mac-a', png]);
  await sample('file-offer', s => s.waiting.some(w => w.kind === 'file'));
  A.cli(['file', 'accept', samples['file-offer'].app.waiting[0].id]);
  await until(() => thread(A, 'ben-b').at(-1)?.state === 'received', 'the picture');
  A.cli(['file', 'send', '--to', 'mac-b', put(path.join(A.home, 'w/plan.pdf'), 'PLAN')]);
  await until(() => thread(A, 'ben-b').at(-1).state === 'delivered', 'the plan');
  const q1 = await ask(B, 'Older build with\nthe driver?', claude('ben'));
  await until(() => thread(A, 'ben-b').length, 'the question');
  replies.answered = app(A, ['answer', q1.id], 'Take 0.2.0, the first one.');
  replies.twice = app(A, ['answer', q1.id], 'Take 0.2.1.');
  await until(() => thread(A, 'ben-b').at(-1).shownAt, 'shown');
  const q2 = await ask(A, 'Did my answer arrive?', claude('5e551011-0000-4000-8000-00000000000a'));
  q2.p.kill('SIGKILL');
  await until(() => thread(B, 'ann-a').at(-1).id === q2.id, 'arrives');
  B.cli(['inbox', 'take', q2.id], claude('ben-answers'));
  B.cli(['answer', 'send', q2.id, '--text', 'Yes, all of it.', '--attach', put(path.join(B.home, 'w/badges.txt'), '40')], claude('ben-answers'));
  await sample('talk', s => s.recent[0].unread && !s.waiting.length);
  app(A, ['thread', 'ben-b', '--read']);

  // Ann writes in the app and nobody runs her superagent; then it runs, asks, and drafts an answer.
  replies.background = app(A, ['say', '--from', 'person', '--to', 'ben-b'], 'Is the film ready?');
  await sample('sending', s => s.superagent.session);
  const sup = claude('5e551011-0000-4000-8000-0000000000aa');
  A.cli(['inbox', 'wait'], sup);
  const q3 = bg(A, ['ask', 'send', '--said', replies.background.id, '--text', 'Is the launch film ready? The one for modularOS.'], sup);
  await until(() => thread(A, 'ben-b').at(-1).state === 'delivered', 'asked');
  await sample('asked', s => s.superagent.session === sup.CLAUDE_CODE_SESSION_ID);
  const q4 = await ask(B, 'Do we need badges?', claude('ben'));
  await ask(B, 'And how many?', claude('ben'));
  await sample('two-questions', s => s.waiting.length === 2);
  replies.running = app(A, ['say', '--from', 'person', '--to', 'ben-b', '--re', q4.id]);
  A.cli(['inbox', 'take', q4.id], sup);
  A.cli(['answer', 'draft', q4.id, '--text', "Yes, for everybody.\nI'll send the list."], sup);
  await sample('draft', s => s.waiting[0].state === 'opened');
  q3.kill('SIGKILL');

  // Ben's Mac is off: one thing waits, one was given up after three days, one was closed by hand.
  await B.stopListener();
  const away = { ...A.defaultTailnet, peers: A.defaultTailnet.peers.map(p => ({ ...p, online: false })) };
  A.setTailnet(away);
  const early = { MODULAROS_TEST_NOW: new Date(Date.now() - 73 * 3600e3).toISOString() };
  bg(A, ['ask', 'send', '--to', 'mac-b', '--text', 'Lost?'], { ...claude('x'), ...early });
  await until(() => thread(A, 'ben-b').some(x => x.state === 'undelivered'), 'given up');
  bg(A, ['ask', 'send', '--to', 'mac-b', '--text', 'Can you send the list before noon?'], claude('x'));
  await sample('offline', s => s.sent.some(i => i.state === 'approved' && i.hold === 'offline') && !s.recent[0].online);

  put(path.join(A.home, 'signed-out'), '');
  for (const f of ['superagent.json', 'watch.json']) fs.rmSync(path.join(A.data, f), { force: true });
  replies.window = app(A, ['say', '--from', 'person', '--to', 'ben-b'], 'Still there?');
  replies.unknown = app(A, ['thread', 'nobody']);
  replies.agent = app(A, ['answer', q4.id], 'x', claude('x'));
  fs.writeFileSync(target, JSON.stringify({ samples, replies }, null, 1).replaceAll(ROOT + '/A', '/Users/anna').replaceAll(ROOT + '/B', '/Users/other') + '\n');
  console.log(`${Object.keys(samples).length} samples in ${target}`);
} finally {
  await M.stop();
  spawnSync('/usr/bin/pkill', ['-f', ROOT]);
  fs.rmSync(ROOT, { recursive: true, force: true });
}
