// The truth about what became of a question, an answer and a file: why it has not arrived, what the
// conversation hears, a question whose conversation is gone, and one closed without an answer. Two instances, ports 48954-48955.
import { test, before, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { start } from './helpers/two-macs.mjs';

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-delivery-')));
let M, A, B;
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what, ms = 10000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const v = fn(); if (v) return v; } assert.fail(`timed out: ${what}`); }
const json = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const put = (f, d) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, typeof d === 'string' ? d : JSON.stringify(d)); return f; };
const tool = i => path.join(i.home, '.local/bin/modularos');
const item = (i, id) => json(path.join(i.queue, `${id}.json`));
const items = i => (fs.existsSync(i.queue) ? fs.readdirSync(i.queue) : []).map(f => json(path.join(i.queue, f))).filter(Boolean);
const metaFile = (i, id) => path.join(i.inbox, id, 'meta.json');
const meta = (i, id) => json(metaFile(i, id));
const row = (i, id) => json(path.join(i.data, 'app.json'))?.sent.find(x => x.id === id);
const hold = (i, id, h) => until(() => item(i, id).hold === h && row(i, id)?.hold === h, `${h}, has ${item(i, id).hold}`);
const log = i => fs.readFileSync(path.join(i.data, 'listener.log'), 'utf8');
const ago = hours => new Date(Date.now() - hours * 3600e3).toISOString();
const peer = (i, o) => i.setTailnet({ ...i.defaultTailnet, peers: [{ ...i.defaultTailnet.peers[0], ...o }] });
const backs = i => i.helperCalls().filter(c => c.mode === 'back').length;
const procs = [];
function bg(i, args, env = {}) {
  const p = spawn(tool(i), args, { env: { ...i.env, ...env }, stdio: ['ignore', 'pipe', 'pipe'] }), b = { out: '', kill: () => p.kill('SIGKILL') };
  for (const s of [p.stdout, p.stderr]) s.on('data', d => { b.out += d; });
  b.done = new Promise(r => p.on('close', () => r(b.out)));
  procs.push(b);
  return b;
}
async function ask(i, text, extra) {
  const b = bg(i, ['ask', 'send', '--to', i === A ? 'mac-b' : 'mac-a', '--text', text], extra);
  const id = await until(() => /^sent (\w{12}) to/m.exec(b.out)?.[1], 'sent');
  b.kill();
  return id;
}
const arrived = async (text, i = B) => { const id = await ask(A, text); await until(() => meta(i, id), 'arrived'); return id; };
// Every test on its own: both Macs run, on the network, and nothing waits at Ben's.
beforeEach(async () => {
  for (const i of [A, B]) { i.setTailnet(); if (!i.pid) await i.startListener(); }
  await until(() => !items(A).some(i => i.kind === 'question' && i.state === 'approved'), 'nothing on its way');
  const files = items(A).filter(i => i.kind === 'file' && ['approved', 'undelivered'].includes(i.state));
  if (files.length) { await A.stopListener(); for (const i of files) put(path.join(A.queue, `${i.id}.json`), { ...i, state: 'cancelled' }); await A.startListener(); }
  for (const i of items(B)) if (i.state === 'offer') B.cli(['inbox', 'drop', i.id]);
  for (const d of fs.existsSync(B.inbox) ? fs.readdirSync(B.inbox) : []) if (!['answered', 'declined'].includes(meta(B, d).state)) B.cli(['inbox', 'drop', d]);
});
// The item as it is after three days; tried: hours since its last try.
async function dayLater(i, id, tried = 0) {
  await i.stopListener();
  put(path.join(i.queue, `${id}.json`), { ...item(i, id), approvedAt: ago(73), lastTry: ago(tried) });
  await i.startListener();
  await until(() => row(i, id)?.state === 'undelivered', 'undelivered');
  return item(i, id).note;
}
// A conversation: a process whose shell runs one command, and which stays until it is ended.
function conversation(i, ...args) {
  const p = spawn('/bin/sh', ['-c', `/bin/sh -c "'${tool(i)}' ${args.join(' ')}; :"; exec sleep 100`], { env: i.env, stdio: ['ignore', 'pipe', 'inherit'] }), c = { out: '' };
  p.stdout.on('data', d => { c.out += d; });
  c.end = () => new Promise(r => { p.on('exit', r); p.kill('SIGKILL'); });
  c.kill = () => p.kill('SIGKILL');
  procs.push(c);
  return c;
}

before(async () => { M = await start(ROOT, { port: 48954, retryMs: 300 }); ({ A, B } = M); });
after(async () => { for (const p of procs) p.kill(); await M?.stop(); fs.rmSync(ROOT, { recursive: true, force: true }); });

test('a file that waits to be accepted: never "could not be reached", never "is back"', async () => {
  const f = put(path.join(A.home, 'w', 'plan.pdf'), 'PLAN');
  assert.match(A.cli(['file', 'send', '--to', 'mac-b', f]).stdout, /^not accepted yet: plan\.pdf/m);
  const id = await until(() => json(path.join(A.data, 'app.json'))?.sent[0]?.id, 'listed');
  await hold(A, id, 'accept');
  assert.match(A.cli(['inbox']).stdout, new RegExp(`^file ${id} .*: in transit: Ben B has to accept your files first`, 'm'));
  assert.equal(await dayLater(A, id), 'Not delivered: Ben B did not accept plan.pdf within 3 days. It can be sent again.');
  assert.equal(row(A, id).hold, 'accept');
  await sleep(900);
  assert.deepEqual([backs(A), json(path.join(A.data, 'app.json')).back], [0, []]);
  assert.match(log(A), new RegExp(`not-reached ${id} accept$`, 'm'));
});

test('a file that waits to be accepted when their Mac goes to sleep: still not accepted, not "could not be reached"', async () => {
  const f = put(path.join(A.home, 'w', 'night.pdf'), 'NIGHT');
  assert.match(A.cli(['file', 'send', '--to', 'mac-b', f]).stdout, /^not accepted yet/m);
  const id = items(A).find(i => i.name === 'night.pdf').id, b0 = backs(A);
  await hold(A, id, 'accept');
  await B.stopListener();
  peer(A, { online: false });
  await hold(A, id, 'offline');
  assert.equal(await dayLater(A, id), 'Not delivered: Ben B did not accept night.pdf within 3 days. It can be sent again.');
  peer(A, { online: true });
  await B.startListener();
  await sleep(900);
  assert.deepEqual([backs(A), row(A, id).hold], [b0, 'accept']);
  // sent again while they are away: that day nobody was asked
  await B.stopListener();
  peer(A, { online: false });
  A.cli(['app', 'resend', id]);
  await hold(A, id, 'offline');
  assert.match(await dayLater(A, id), /could not be reached for 3 days/);
});

test('this Mac is on the network again: what waited goes out at once, not a minute later', async () => {
  await B.stopListener();
  await A.stopListener();
  const retry = A.env.MODULAROS_ENGINE_RETRY_MS;
  A.env.MODULAROS_ENGINE_RETRY_MS = '60000';
  await A.startListener();
  try {
    const q = await ask(A, 'Awake?');
    await hold(A, q, 'silent');
    for (const off of [{ self: null, peers: [], network: 'signed-out' }, { ...A.defaultTailnet, self: { ...A.defaultTailnet.self, online: false } }]) {
      const tries = log(A).split(q).length;
      A.setTailnet(off);
      if (!off.self) await hold(A, q, 'self'); else await sleep(500);
      A.setTailnet();
      await until(() => log(A).split(q).length > tries && item(A, q).hold === 'silent', 'tried again', 3000);
    }
    A.setTailnet({ self: null, peers: [], network: 'signed-out' });
    await hold(A, q, 'self');
    await B.startListener();
    A.setTailnet();
    await until(() => item(A, q).state === 'delivered', 'delivered', 3000);
  } finally {
    await A.stopListener();
    A.env.MODULAROS_ENGINE_RETRY_MS = retry;
    await A.startListener();
  }
});

test('why a question has not arrived: away, no modularOS there, this Mac off the network, too many open', async () => {
  peer(A, { online: false });
  await B.stopListener();
  const q = await ask(A, 'ZQ-ONE where?');
  await hold(A, q, 'offline');
  const says = re => { for (const o of [A.cli(['ask', 'wait', q, '--seconds', '0']).stdout, A.cli(['inbox']).stdout]) assert.match(o, re); };
  says(/(still waiting|in transit): Ben B's Mac \(mac-b\) isn't on the network\. It goes out as soon as it is back/);
  peer(A, { online: true });
  await hold(A, q, 'silent');
  says(/(still waiting|in transit): Ben B's Mac is on the network, but modularOS doesn't answer there\./);
  assert.doesNotMatch(A.cli(['inbox']).stdout, /isn't on the network/);
  const f = put(path.join(A.home, 'w', 'b.txt'), 'B');
  assert.match(A.cli(['file', 'send', '--to', 'mac-b', f]).stdout, /^not sent yet: b\.txt: Ben B's Mac is on the network, but modularOS doesn't answer there\./m);
  A.setTailnet({ self: null, peers: [], network: 'signed-out' });
  await hold(A, q, 'self');
  says(/(still waiting|in transit): this Mac isn't on the network\./);
  assert.match(A.cli(['ask', 'send', '--to', 'mac-b', '--text', 'x']).stderr, /Tailscale is off or signed out on this Mac\. Open Tailscale and turn it on\./);
  assert.match(A.cli(['file', 'send', '--to', 'mac-b', f]).stderr, /Tailscale is off or signed out on this Mac\./);
  A.setTailnet();
  await hold(A, q, 'silent');
  A.setTailnet({ ...A.defaultTailnet, self: { ...A.defaultTailnet.self, online: false } }); // Tailscale runs, the internet is gone
  await hold(A, q, 'self');
  A.setTailnet();
  for (let n = 0; n < 20; n++) put(metaFile(B, `eeeeeeeeee${n + 10}`), { id: `eeeeeeeeee${n + 10}`, from: { node: 'nA', login: 'ann@x', name: 'Ann A', device: 'mac-a' }, receivedAt: ago(0), state: 'waiting', read: [] });
  await B.startListener();
  await hold(A, q, 'busy');
  says(/(still waiting|in transit): Ben B has too many open questions from you\./);
  for (let n = 0; n < 20; n++) fs.rmSync(path.join(B.inbox, `eeeeeeeeee${n + 10}`), { recursive: true });
  await until(() => row(A, q).state === 'delivered', 'delivered');
  assert.ok(!('hold' in row(A, q)) && !('note' in row(A, q)));
  for (const h of ['offline', 'silent', 'self', 'busy']) assert.match(log(A), new RegExp(`not-reached ${q} ${h}$`, 'm'));
  assert.doesNotMatch(log(A), /ZQ-ONE/);
});

test('after a day: the sentence for the real reason; "is back" only for somebody who was away', async () => {
  await B.stopListener();
  const q = await ask(A, 'Silent?'), b0 = backs(A);
  await hold(A, q, 'silent');
  assert.match(await dayLater(A, q), /^Not delivered: modularOS did not answer on Ben B's Mac \(mac-b\) for 3 days/);
  assert.match(A.cli(['ask', 'wait', q, '--seconds', '0']).stdout, /^not delivered: modularOS did not answer on Ben B's Mac/m);
  assert.match(A.cli(['inbox']).stdout, new RegExp(`^question ${q} .*: not delivered: modularOS did not answer .* To send it again: modularos app resend ${q}$`, 'm'));
  peer(A, { online: false });
  const away = await ask(A, 'Away?');
  await hold(A, away, 'offline');
  assert.equal(await dayLater(A, away), "Not delivered: Ben B's Mac (mac-b) could not be reached for 3 days. You will hear when it is back.");
  A.cli(['app', 'resend', q]); // so that only one item waits for Ben to come back
  await until(() => item(A, q).state === 'approved', 'sent again');
  peer(A, { online: true });
  await B.startListener();
  await until(() => backs(A) === b0 + 1, 'Ben is back');
  await until(() => item(A, q).state === 'delivered', 'delivered');
  A.cli(['app', 'resend', away]);
  await until(() => item(A, away).state === 'delivered', 'delivered');
  // this Mac slept: nobody else was away
  await B.stopListener();
  const slept = await ask(A, 'Slept?');
  await hold(A, slept, 'silent');
  await B.startListener();
  assert.match(await dayLater(A, slept, 20), /^Not delivered: 3 days passed while this Mac was asleep or not on the network\./);
  assert.equal(row(A, slept).hold, 'self');
  await sleep(900);
  assert.deepEqual([backs(A), json(path.join(A.data, 'app.json')).back], [b0 + 1, []]);
  peer(A, { online: false }); // now Ben really leaves and comes back
  await hold(A, slept, 'offline');
  peer(A, { online: true });
  await until(() => backs(A) === b0 + 2, 'back');
  A.cli(['app', 'resend', slept]);
  await until(() => item(A, slept).state === 'delivered', 'delivered');
});

test('a withdrawn question carries its real reason', async () => {
  await B.stopListener();
  const q = await ask(A, 'Gone?');
  await hold(A, q, 'silent');
  peer(A, { id: 'nZ' });
  await until(() => row(A, q).state === 'withdrawn', 'withdrawn');
  assert.deepEqual([row(A, q).note, row(A, q).hold], ['Not sent: Ben B left your network (mac-b).', undefined]);
  assert.equal(row(A, q).text, '', 'the app shows both, so the reason is not said twice');
  A.setTailnet();
  await B.startListener();
});

test('answer send says delivered or on its way; a second answer waits for nothing; a late one is said once', async () => {
  const q1 = await arrived('One?'), q2 = await arrived('Two?');
  for (const q of [q1, q2]) B.cli(['inbox', 'take', q]);
  assert.match(B.cli(['answer', 'send', q1, '--text', 'Yes.']).stdout, /^delivered \w{12} to Ann A \(ann@x, mac-a\)$/m);
  await A.stopListener();
  const t0 = Date.now(), o = B.cli(['answer', 'send', q2, '--text', 'ZA-SECOND']).stdout;
  assert.ok(Date.now() - t0 < 6000, 'the conversation is not held up');
  const a = /^on its way (\w{12}) to Ann A \(ann@x, mac-a\): Ann A's Mac is on the network, but modularOS doesn't answer there\./m.exec(o)?.[1];
  assert.ok(a, o);
  assert.match(B.cli(['inbox']).stdout, /^no questions waiting$/m, 'nothing left to answer');
  for (const sub of ['send', 'auto']) {
    const r = B.cli(['answer', sub, q2, '--text', 'Other.']);
    assert.equal(r.status, 1);
    assert.match(r.stderr, new RegExp(`an answer to Ann A is already on its way \\(${a}\\)`));
  }
  assert.equal(items(B).filter(i => i.re === q2).length, 1);
  const closed = B.cli(['inbox', 'drop', q2]);
  assert.match(`${closed.status} ${closed.stderr}`, new RegExp(`^1 [^]*an answer to Ann A is already on its way \\(${a}\\)`), 'never "nothing was sent"');
  // withdrawn: then another one may go
  assert.equal(B.cli(['exclude', 'add', path.join(B.home, 'none')]).status, 0);
  put(path.join(B.queue, `${a}.json`), { ...item(B, a), text: 'changed' });
  await until(() => item(B, a).state === 'withdrawn', 'withdrawn');
  await B.stopListener(); // nothing is known yet when this one is sent
  const b = /^on its way (\w{12}) to Ann A \(ann@x, mac-a\)/m.exec(B.cli(['answer', 'send', q2, '--text', 'Third.']).stdout)[1];
  await B.startListener();
  await hold(B, b, 'silent');
  const early = bg(B, ['inbox', 'wait']);
  await sleep(900);
  assert.equal(early.out, '', 'not at once');
  early.kill();
  const later = { MODULAROS_TEST_NOW: ago(-0.05) };
  assert.match(await bg(B, ['inbox', 'wait'], later).done, new RegExp(`^answer ${b} to Ann A \\(ann@x, mac-a\\): in transit: Ann A's Mac is on the network`, 'm'));
  const again = bg(B, ['inbox', 'wait'], later);
  await sleep(900);
  assert.equal(again.out, '', 'once');
  again.kill();
  await A.startListener();
  await until(() => item(A, q2).state === 'answered', 'arrives by itself');
});

test('an answer that lay a day and a newer one: only one goes out', async () => {
  const q = await arrived('Which?');
  B.cli(['inbox', 'take', q]);
  await A.stopListener();
  const old = /^on its way (\w{12})/m.exec(B.cli(['answer', 'send', q, '--text', 'Old.']).stdout)[1];
  await hold(B, old, 'silent');
  await dayLater(B, old);
  const fresh = /^on its way (\w{12})/m.exec(B.cli(['answer', 'send', q, '--text', 'New.']).stdout)[1];
  B.cli(['app', 'resend', old]);
  await sleep(400);
  assert.equal(item(B, old).state, 'undelivered');
  await A.startListener();
  await until(() => item(B, fresh).state === 'delivered' && item(B, old).state === 'withdrawn', 'the old one is closed');
  assert.match(fs.readFileSync(path.join(A.inbox, q, 'answer.md'), 'utf8'), /\nNew\.\n/);
});

test('a question held by a conversation that is gone goes to the next one; a living one keeps it', async () => {
  const q = await arrived('Who takes it?'), first = conversation(B, 'inbox', 'wait');
  await until(() => first.out.includes('Who takes it?'), 'taken');
  await until(() => item(A, q).state === 'opened', 'opened');
  const one = conversation(B, 'inbox', 'wait'), two = conversation(B, 'inbox', 'wait');
  await sleep(1500);
  assert.equal(one.out + two.out, '', 'its conversation lives');
  assert.match(B.cli(['inbox']).stdout, new RegExp(`^question ${q} .*, opened in another conversation$`, 'm'));
  B.gesture('notify', q, 'later'); // a notification left over from before it was taken
  await until(() => new RegExp(`later ${q}$`, 'm').test(log(B)), 'clicked');
  await sleep(900);
  assert.deepEqual([one.out + two.out, meta(B, q).state], ['', 'opened'], 'nor after Later');
  await first.end();
  await until(() => (one.out + two.out).includes('Who takes it?'), 'the next conversation has it');
  await sleep(1200);
  assert.equal((one.out + two.out).split('<<<QUESTION').length, 2, 'only one of them');
  await one.end(); await two.end();
  // its number runs again after a restart, as another program
  const third = conversation(B, 'inbox', 'wait');
  await until(() => third.out.includes('Who takes it?'), 'taken again');
  put(metaFile(B, q), { ...meta(B, q), ownerBorn: 'Thu Jan  1 00:00:00 1970' });
  const fourth = conversation(B, 'inbox', 'wait');
  await until(() => fourth.out.includes('Who takes it?'), 'a reused number is not that conversation');
  await third.end();
  // answered, but the answer is still on its way: nobody gets it again
  await A.stopListener();
  assert.match(B.cli(['answer', 'send', q, '--text', 'Me.']).stdout, /^on its way/m);
  await fourth.end();
  const fifth = conversation(B, 'inbox', 'wait');
  await sleep(1200);
  assert.equal(fifth.out, '');
  await fifth.end();
  await A.startListener();
  await until(() => item(A, q).state === 'answered', 'answered');
});

test('two answers sent at the same moment: one arrives, the other says why not', async () => {
  const q = await arrived('Both?');
  B.cli(['inbox', 'take', q]);
  const said = await Promise.all(['ZX-ONE', 'ZX-TWO'].map(t => bg(B, ['answer', 'send', q, '--text', t]).done));
  assert.equal(said.filter(o => /^delivered /m.test(o)).length, 1, said.join());
  assert.equal(said.filter(o => /already (got an answer|on its way|answered)/.test(o)).length, 1, said.join());
  assert.equal(items(B).filter(i => i.re === q && i.state === 'delivered').length, 1);
});

test('the daily reminder names a question nobody holds any more; a click gives its new conversation time', async () => {
  const lost = await arrived('Lost?'), kept = await arrived('Kept?');
  const x = conversation(B, 'inbox', 'take', lost), y = conversation(B, 'inbox', 'take', kept);
  await until(() => meta(B, lost).owner && meta(B, kept).owner, 'taken');
  await x.end();
  const n = id => B.helperCalls().filter(c => c.mode === 'notify' && c.id === id).length, was = [n(lost), n(kept)];
  const f = path.join(B.data, 'listener.json');
  put(f, { ...json(f), lastDaily: ago(25) });
  await until(() => n(lost) === was[0] + 1, 'reminded');
  await sleep(300);
  assert.equal(n(kept), was[1]);
  B.gesture('notify', lost, 'open');
  await until(() => meta(B, lost).openedAt, 'clicked');
  const wait = conversation(B, 'inbox', 'wait');
  await sleep(1000);
  assert.equal(wait.out, '', 'the conversation the click opens comes first');
  put(metaFile(B, lost), { ...meta(B, lost), openedAt: ago(0.2) });
  await until(() => wait.out.includes('Lost?'), 'nobody came');
  assert.ok(!wait.out.includes('Kept?'));
  await y.end(); await wait.end();
});

const infos = (i, id) => i.helperCalls().filter(c => c.mode === 'info' && c.id === id).length;
// What Ben's Mac says to Ann's about question id.
const say = (id, state) => new Promise((r, no) => {
  const req = http.request({ host: '127.0.0.1', port: A.port, method: 'POST', path: '/v1/status', agent: false }, res => { res.resume(); r(res.statusCode); });
  req.on('error', no); req.end(JSON.stringify({ id, state }));
});

test('a question closed without an answer: the conversation that waits hears it in one line, with no reason', async () => {
  const wait = bg(A, ['ask', 'send', '--to', 'mac-b', '--text', 'ZC-ONE ready?']);
  const q = await until(() => /^sent (\w{12}) to/m.exec(wait.out)?.[1], 'sent');
  await until(() => meta(B, q), 'arrived');
  assert.match(B.cli(['inbox', 'take', q]).stdout, /ZC-ONE ready\?/);
  assert.match(B.cli(['inbox', 'drop', q]).stdout, new RegExp(`^closed ${q}; Ann A was told: closed without an answer$`, 'm'));
  assert.equal((await wait.done).trim().split('\n').at(-1), 'closed without an answer: Ben B closed the question.');
  await until(() => row(A, q).state === 'closed' && row(A, q).told === true, 'told');
  assert.equal(row(A, q).text, 'ZC-ONE ready?');
  assert.ok(!('note' in row(A, q)) && !('hold' in row(A, q)));
  assert.deepEqual([infos(A, q), fs.existsSync(path.join(A.inbox, q))], [0, false], 'nothing but the state came');
  assert.match(A.cli(['ask', 'wait', q, '--seconds', '0']).stdout, /^closed without an answer: Ben B closed the question\.$/m);
  assert.match(A.cli(['inbox']).stdout, new RegExp(`^question ${q} to Ben B .*: closed without an answer$`, 'm'));
  assert.match(B.cli(['answer', 'send', q, '--text', 'x']).stderr, /already declined/);
  assert.doesNotMatch(log(A) + log(B), /ZC-ONE/);
  await sleep(900);
  assert.equal(log(B).split(`status closed ${q}`).length, 2, 'said once');
});

test('closed while nobody waits: one notification, or the open superagent; each says it once', async () => {
  const q = await arrived('ZC-TWO?');
  B.cli(['inbox', 'drop', q]);
  await until(() => row(A, q).state === 'closed', 'closed');
  assert.equal(row(A, q).told, false);
  assert.equal(item(A, q).note, 'Ben B (ben@x, mac-b) closed your question without an answer.');
  await sleep(600);
  assert.equal(infos(A, q), 1);
  let o = '';
  while (!o.includes(q)) o = await bg(A, ['inbox', 'wait']).done; // first what earlier tests left
  assert.match(o, new RegExp(`^question ${q} to Ben B \\(ben@x, mac-b\\): closed without an answer\nZC-TWO\\?\nclosed without an answer: Ben B closed the question\\.$`, 'm'));
  await until(() => row(A, q).told === true, 'told');
  const open = bg(A, ['inbox', 'wait']);
  await until(() => json(path.join(A.data, 'watch.json')), 'waits');
  await sleep(600);
  assert.equal(open.out, '', 'once');
  const r = await arrived('ZC-THREE?');
  B.cli(['inbox', 'drop', r]);
  assert.match(await open.done, /ZC-THREE\?\nclosed without an answer/);
  assert.equal(infos(A, r), 0);
});

test('closed while a wait from before 3.0.2 still runs: it cannot say so, a notification does, also beside the superagent', async () => {
  const q = await arrived('ZC-OLD?'), old = spawn('/bin/sleep', ['100'], { stdio: 'ignore' }), mark = path.join(A.data, `wait-${q}.json`);
  const open = bg(A, ['inbox', 'wait']);
  try {
    await until(() => json(path.join(A.data, 'watch.json')), 'waits');
    put(mark, { pid: old.pid });
    B.cli(['inbox', 'drop', q]);
    await until(() => infos(A, q) === 1, 'a notification');
    await sleep(600);
    assert.deepEqual([infos(A, q), item(A, q).state], [1, 'closed']);
  } finally { old.kill(); open.kill(); fs.rmSync(mark, { force: true }); fs.rmSync(path.join(A.data, 'watch.json'), { force: true }); }
});

test('closed while the asker is away: said so, and it goes out when they are back', async () => {
  const q = await arrived('Away?');
  await A.stopListener();
  peer(B, { online: false });
  assert.match(B.cli(['inbox', 'drop', q]).stdout, new RegExp(`^closed ${q}; Ann A was not told yet: Ann A's Mac \\(mac-a\\) isn't on the network\\. It goes out as soon as it is back\\.$`, 'm'));
  assert.equal(B.cli(['inbox']).stdout.includes(q), false, 'closed here at once');
  peer(B, { online: true });
  await A.startListener();
  await until(() => item(A, q).state === 'closed', 'closed');
  await until(() => meta(B, q).statusPending === false, 'done');
});

test('closed while "opened" is on its way: that is not lost; a refusal is tried again, "I do not know it" is not', async () => {
  const [q, r, s] = [await arrived('Fast?'), await arrived('Refused?'), await arrived('Old?')], got = [];
  await A.stopListener();
  // Ann's Mac, slow and then with the answers of an older version.
  const slow = http.createServer((req, res) => {
    let b = ''; req.on('data', d => { b += d; });
    req.on('end', () => {
      const { id, state } = b ? JSON.parse(b) : {};
      if (id) got.push(`${id} ${state}`);
      const code = state !== 'closed' || id === q ? 200 : id === s ? 404 : got.filter(g => g === `${r} closed`).length < 3 ? 403 : 200;
      setTimeout(() => { res.writeHead(code); res.end('{}'); }, state === 'opened' ? 700 : 0);
    });
  });
  await new Promise(done => slow.listen(A.port, '127.0.0.1', done));
  try {
    const drop = id => bg(B, ['inbox', 'drop', id]).done; // the server above lives in this process
    B.cli(['inbox', 'take', q]);
    await until(() => got.includes(`${q} opened`), 'opened is on its way');
    assert.match(await drop(q), /Ann A was told: closed without an answer/);
    assert.match(await drop(r), new RegExp(`^closed ${r}; Ann A was not told yet: it has not got through to Ann A's Mac yet`, 'm'));
    await until(() => got.filter(g => g === `${r} closed`).length === 3 && meta(B, r).statusPending === false, 'tried again');
    assert.match(await drop(s), new RegExp(`^closed ${s}; Ann A was not told: the modularOS on that Mac is older, or it no longer has the question$`, 'm'));
    await sleep(900);
    assert.equal(got.filter(g => g === `${s} closed`).length, 1, 'never again');
    assert.deepEqual(got.filter(g => g.startsWith(q)), [`${q} opened`, `${q} closed`]);
  } finally { await new Promise(done => { slow.close(done); slow.closeAllConnections(); }); }
});

test('closed in the same instant as "opened" is written down: the close is not lost', async () => {
  const q = await arrived('At once?');
  B.cli(['inbox', 'take', q]);
  const old = await until(() => { const m = meta(B, q); return m.statusCame === 'told' && !m.statusPending && m; }, 'opened is told');
  const drop = bg(B, ['inbox', 'drop', q]);
  while (meta(B, q)?.state !== 'declined') await sleep(1);
  put(metaFile(B, q), old); // the listener read the file before the close and writes it after
  assert.match(await drop.done, /Ann A was told: closed without an answer/);
  await until(() => row(A, q).state === 'closed', 'closed');
  assert.equal(meta(B, q).state, 'declined');
});

test('closed and answered: a late answer still arrives, a late "closed" changes nothing', async () => {
  const q = await arrived('Both ways?');
  B.cli(['inbox', 'take', q]);
  await A.stopListener();
  const a = /^on its way (\w{12})/m.exec(B.cli(['answer', 'send', q, '--text', 'ZC-LATE']).stdout)[1];
  await hold(B, a, 'silent');
  await dayLater(B, a);
  await A.startListener();
  assert.match(B.cli(['inbox', 'drop', q]).stdout, /Ann A was told/);
  assert.match(A.cli(['ask', 'wait', q]).stdout, /^closed without an answer/m);
  B.cli(['app', 'resend', a]);
  await until(() => row(A, q).state === 'answered', 'answered');
  assert.equal(row(A, q).told, false, 'news again');
  await until(() => infos(A, q) === 2, 'a notification for each');
  assert.match(A.cli(['ask', 'wait', q]).stdout, /ZC-LATE/);
  assert.equal(await say(q, 'closed'), 404);
  assert.deepEqual([item(A, q).state, item(A, q).heard], ['answered', true]);
  assert.equal(await say(q, 'reopened'), 404);
});

test('closed there while this Mac still thinks the question is on its way', async () => {
  const q = await arrived('Lost reply?');
  await A.stopListener();
  put(path.join(A.queue, `${q}.json`), { ...item(A, q), state: 'approved', deliveredAt: null });
  peer(A, { port: 1 }); // it cannot be sent again
  await A.startListener();
  await hold(A, q, 'silent');
  assert.match(B.cli(['inbox', 'drop', q]).stdout, /Ann A was told/);
  await sleep(700);
  assert.equal(item(A, q).state, 'closed', 'and stays so');
});
