// The mailbox: two Macs that are never on at the same time, and scripts/box.mjs between them. The box runs twice over
// one folder, once as each Mac sees it, because on loopback both have one address. Ports 48956-48957, 48964-48968, 48973-48974.
import { test, before, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import net from 'node:net';
import crypto from 'node:crypto';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { start } from './helpers/two-macs.mjs';

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-box-'))), DIR = path.join(ROOT, 'box');
const BOX = path.join(path.dirname(path.dirname(fileURLToPath(import.meta.url))), 'scripts', 'box.mjs'), PORTS = { nA: 48964, nB: 48965 };
let M, A, B, said = '';
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what, ms = 20000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const v = fn(); if (v) return v; } assert.fail(`timed out: ${what}`); }
const json = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const put = (f, d) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, d); return f; };
const item = (i, id) => json(path.join(i.queue, `${id}.json`));
const items = i => (fs.existsSync(i.queue) ? fs.readdirSync(i.queue) : []).map(f => json(path.join(i.queue, f))).filter(Boolean);
const meta = (i, id) => json(path.join(i.inbox, id, 'meta.json'));
const got = (i, n) => path.join(i.home, 'modularos-received', n);
const keys = i => json(path.join(i.data, 'mailbox.json'))?.keys ?? {};
const inBox = to => (fs.existsSync(path.join(DIR, to)) ? fs.readdirSync(path.join(DIR, to)) : []).sort();
const letter = (to, from, name) => path.join(DIR, to, `${from}.${name}.json`);

const boxes = {};
async function boxOn(who = ['nA', 'nB'], dir = DIR) {
  for (const id of who) {
    const ts = path.join(ROOT, `tailscale-${id}`);
    fs.writeFileSync(ts, `#!/bin/sh\n[ "$1" = ip ] && echo 127.0.0.1 && exit; [ -e '${ROOT}/no-whois' ] && exit 1; echo '${id === 'nobody' ? '{"Node":{"StableID":"nT","Tags":["tag:x"]}}' : id === 'nE' ? '{"Node":{"StableID":"nE","Hostinfo":{"ShareeNode":true}}}' : `{"Node":{"StableID":"${id}"}}`}'\n`, { mode: 0o755 });
    // On a busy Mac `tailscale ip` may take longer than the box waits: it ends then, and whoever started it tries again.
    for (let n = 3, up = false; !up; n--) {
      const p = boxes[id] = spawn(process.execPath, [BOX], { env: { PATH: '/usr/bin:/bin', HOME: ROOT, BOX_DIR: dir, BOX_PORT: String(PORTS[id] ?? 48966), BOX_TAILSCALE: ts }, stdio: ['ignore', 'pipe', 'pipe'] });
      for (const s of [p.stdout, p.stderr]) s.on('data', d => { said += d; up ||= s === p.stdout; });
      await until(() => up || p.exitCode !== null, 'the box starts');
      assert.ok(up || n > 1, `the box ended: ${said.slice(-300)}`);
    }
  }
}
const boxOff = async () => { for (const [id, p] of Object.entries(boxes)) { delete boxes[id]; if (p.exitCode === null) await new Promise(r => { p.on('exit', r); p.kill(); }); } }; // one that found its port taken has ended already
// both: each sees the other on the network; otherwise the other one is away.
function network(both, more = {}, first = []) {
  for (const [i, me] of [[A, 'nA'], [B, 'nB']]) {
    const t = structuredClone(i.defaultTailnet);
    Object.assign(t.peers[0], { online: both, os: 'macOS' }, more);
    t.peers.push(...first, { id: 'nS', login: 'ann@x', name: 'Box', device: 'box', ip: '127.0.0.1', port: PORTS[me], os: 'linux' });
    i.setTailnet(t);
  }
}
const only = async on => { const off = on === A ? B : A; await off.stopListener(); if (!on.pid) await on.startListener(); };
function run(i, args) {
  const p = spawn(path.join(i.home, '.local/bin/modularos'), args, { env: i.env, stdio: ['ignore', 'pipe', 'pipe'] }), r = { out: '', kill: () => p.kill('SIGKILL') };
  for (const s of [p.stdout, p.stderr]) s.on('data', d => { r.out += d; });
  r.done = new Promise(ok => p.on('close', () => ok(r.out)));
  return r;
}
async function ask(i, text) {
  const r = run(i, ['ask', 'send', '--confirm', '--to', i.key === 'A' ? 'mac-b' : 'mac-a', '--text', text]), id = await until(() => /^sent (\w{12}) to/m.exec(r.out)?.[1], 'sent');
  r.kill();
  return id;
}
async function sendFile(i, file) {
  const had = new Set(items(i).map(x => x.id)), dev = i.key === 'A' ? 'mac-b' : 'mac-a';
  await run(i, ['file', 'send', '--to', dev, file]).done;
  return items(i).find(x => !had.has(x.id) && x.kind === 'file').id;
}
const boxed = (i, id) => until(() => item(i, id).hold === 'box', 'in the box');
const call = (port, method, url, body, headers = {}) => new Promise(resolve => {
  const r = http.request({ host: '127.0.0.1', port, method, path: url, agent: false, headers }, res => { let s = ''; res.on('data', d => { s += d; }); res.on('end', () => resolve([res.statusCode, s])); });
  r.on('error', () => resolve([0, '']));
  r.end(body && (typeof body === 'string' ? body : JSON.stringify(body)));
});

before(async () => {
  M = await start(ROOT, { port: 48956, retryMs: 300 });
  ({ A, B } = M);
  // each once accepted the other's files, but for the test of a file nobody accepted
  put(path.join(A.data, 'accepted.json'), '["ben@x"]'); put(path.join(B.data, 'accepted.json'), '["ann@x"]');
});
// Every test on its own: they have met, both are off now, and the box is empty.
beforeEach(async () => {
  await A.stopListener(); await B.stopListener(); await boxOff();
  fs.rmSync(DIR, { recursive: true, force: true });
  for (const i of [A, B]) for (const x of items(i)) if (x.state === 'approved') fs.rmSync(path.join(i.queue, `${x.id}.json`));
  await boxOn();
  network(true);
  await A.startListener(); await B.startListener();
  await until(() => keys(A).nB && keys(B).nA, 'they know each other');
  await A.stopListener(); await B.stopListener();
  network(false);
});
after(async () => { await boxOff(); await M?.stop(); fs.rmSync(ROOT, { recursive: true, force: true }); });

test('never on at the same time: a question, opened, an answer with an attachment, and every receipt', async () => {
  await only(A);
  const q = await ask(A, 'ZQ-SEALED who signs?');
  await boxed(A, q);
  assert.match(A.cli(['inbox']).stdout, /in transit: Ben B's Mac doesn't answer\. It waits in your team's mailbox and arrives when that Mac is back, also while this Mac is off/);
  assert.deepEqual(inBox('nB'), [`nA.question-${q}.json`]);
  await only(B);
  await until(() => meta(B, q), 'the question arrives');
  assert.match(B.cli(['inbox', 'take', q]).stdout, /from Ann A \(ann@x, mac-a\)[\s\S]*ZQ-SEALED/);
  await until(() => meta(B, q).statusCame === 'box', 'opened left');
  const f = put(path.join(B.home, 'w', 'who.txt'), 'ZQ-ATTACHED');
  B.cli(['answer', 'send', q, '--text', 'ZQ-ANSWER Ben.', '--attach', f]);
  const a = items(B).find(i => i.re === q).id;
  await boxed(B, a);
  assert.deepEqual(inBox('nA'), [`nB.answer-${a}.body`, `nB.answer-${a}.json`, `nB.got-question-${q}.json`, `nB.opened-${q}.json`]);
  const kept = inBox('nA').map(n => fs.readFileSync(path.join(DIR, 'nA', n), 'latin1')).join('');
  assert.doesNotMatch(kept + Buffer.from(kept, 'base64').toString('latin1') + said, /ZQ-|who\.txt/);
  await only(A);
  await until(() => item(A, q).state === 'answered', 'answered');
  assert.match(fs.readFileSync(path.join(A.inbox, q, 'answer.md'), 'utf8'), /Ben B[\s\S]*ZQ-ANSWER/);
  assert.ok(fs.readFileSync(path.join(A.inbox, q, 'attachment.zip')).includes('who.txt'));
  await until(() => !inBox('nA').length, 'taken');
  await only(B);
  await until(() => item(B, a).state === 'delivered' && meta(B, q).statusCame === 'told' && !meta(B, q).statusPending, 'the receipts');
  await until(() => !inBox('nB').length, 'nothing is left');
});

test('closed without an answer', async () => {
  await only(A);
  const q = await ask(A, 'Anyone?');
  await boxed(A, q);
  await only(B);
  await until(() => meta(B, q), 'arrives');
  assert.match(B.cli(['inbox', 'drop', q]).stdout, /was not told yet: Ann A's Mac doesn't answer\. It waits in your team's mailbox/);
  await only(A);
  await until(() => item(A, q).state === 'closed', 'closed');
});

test('a big file, and the same file straight and from the box at once: one copy', async () => {
  const data = crypto.randomBytes(30e6), f = put(path.join(A.home, 'w', 'big.bin'), data);
  await only(A);
  const id = await sendFile(A, f);
  await boxed(A, id);
  assert.equal(fs.statSync(letter('nB', 'nA', `file-${id}`).replace('.json', '.body')).size, 30e6);
  await only(B);
  await until(() => fs.existsSync(got(B, 'big.bin')) && fs.statSync(got(B, 'big.bin')).size === 30e6, 'arrives');
  assert.ok(fs.readFileSync(got(B, 'big.bin')).equals(data));
  await until(() => inBox('nA').includes(`nB.got-file-${id}.json`) && !inBox('nB').length, 'the receipt');
  await only(A);
  await until(() => item(A, id).state === 'delivered', 'delivered');
  // now both ways at one moment
  put(f, crypto.randomBytes(30e6));
  const two = await sendFile(A, f);
  await boxed(A, two);
  network(true);
  await B.startListener();
  await until(() => item(A, two).state === 'delivered' && !inBox('nB').length, 'delivered');
  await sleep(1000);
  assert.deepEqual(fs.readdirSync(got(B, '')).sort(), ['big 2.bin', 'big.bin']);
  assert.deepEqual([fs.existsSync(path.join(A.data, 'outbox', id)), fs.existsSync(path.join(A.data, 'outbox', two))], [false, false]);
});

test('a letter played again: nothing twice, also when the person moved the file away', async () => {
  await only(A);
  const q = await ask(A, 'Again?'), id = await sendFile(A, put(path.join(A.home, 'w', 'once.txt'), 'ONCE'));
  await boxed(A, q); await boxed(A, id);
  await A.stopListener();
  fs.cpSync(path.join(DIR, 'nB'), path.join(ROOT, 'copy'), { recursive: true });
  await only(B);
  await until(() => fs.existsSync(got(B, 'once.txt')) && meta(B, q) && !inBox('nB').length, 'taken');
  fs.rmSync(got(B, 'once.txt'));
  B.cli(['inbox', 'drop', q]);
  fs.cpSync(path.join(ROOT, 'copy'), path.join(DIR, 'nB'), { recursive: true });
  await until(() => !inBox('nB').length, 'taken again');
  assert.deepEqual([fs.existsSync(got(B, 'once.txt')), meta(B, q).state, items(B).filter(i => i.name === 'once.txt').length], [false, 'declined', 1]);
});

test('a file from somebody not accepted: only an offer; it stays in the box and comes after the yes', async () => {
  for (const x of items(B)) if (x.to || x.from) fs.rmSync(path.join(B.queue, `${x.id}.json`));
  fs.rmSync(path.join(B.data, 'accepted.json'), { force: true });
  await only(A);
  const id = await sendFile(A, put(path.join(A.home, 'w', 'new.pdf'), 'NEW'));
  await boxed(A, id);
  await only(B);
  const o = await until(() => items(B).find(i => i.state === 'offer'), 'the offer');
  assert.deepEqual([o.name, o.size, o.from.login], ['new.pdf', 3, 'ann@x']);
  await sleep(1000);
  assert.deepEqual([fs.existsSync(got(B, 'new.pdf')), items(B).filter(i => i.state === 'offer').length, inBox('nB').length, inBox('nA').length], [false, 1, 2, 0]);
  B.cli(['file', 'accept', o.id]);
  await until(() => fs.existsSync(got(B, 'new.pdf')) && !inBox('nB').length, 'arrives');
  await only(A);
  await until(() => item(A, id).state === 'delivered', 'delivered');
});

test('a forged receipt and a changed letter count for nothing, and the sender leaves a good one again', async () => {
  await only(A);
  const old = await ask(A, 'First?');
  await boxed(A, old);
  await only(B);
  let real; // a letter is on the way to its place for a moment
  await until(() => { try { return (real = fs.readFileSync(letter('nA', 'nB', `got-question-${old}`), 'utf8')); } catch {} }, 'a real receipt');
  await only(A);
  await until(() => item(A, old).state === 'delivered', 'delivered');
  const q = await ask(A, 'Second?'), f = await sendFile(A, put(path.join(A.home, 'w', 'f.bin'), crypto.randomBytes(1e6)));
  await boxed(A, q); await boxed(A, f);
  const own = fs.readFileSync(letter('nB', 'nA', `question-${q}`), 'utf8');
  for (const fake of ['{"code":200}', Buffer.from('{"code":200}').toString('base64'), real, own]) {
    put(letter('nA', 'nB', `got-question-${q}`), fake);
    await A.stopListener(); await A.startListener();
    await sleep(900);
    assert.equal(item(A, q).state, 'approved', fake.slice(0, 20));
  }
  fs.rmSync(letter('nA', 'nB', `got-question-${q}`));
  await A.stopListener();
  const flip = (file, enc) => { const b = Buffer.from(fs.readFileSync(file, enc && 'utf8'), enc); b[b.length - 5] ^= 1; fs.writeFileSync(file, enc ? b.toString(enc) : b); };
  flip(letter('nB', 'nA', `question-${q}`), 'base64');
  flip(letter('nB', 'nA', `file-${f}`).replace('.json', '.body'));
  await B.startListener();
  await until(() => /file-broken/.test(fs.readFileSync(path.join(B.data, 'listener.log'), 'utf8')), 'the file is refused');
  await sleep(600);
  assert.deepEqual([meta(B, q), fs.existsSync(got(B, 'f.bin')), fs.readdirSync(got(B, '')).filter(n => n.endsWith('.part')), inBox('nA')], [null, false, [], []]);
  await only(A);
  await until(() => fs.readFileSync(letter('nB', 'nA', `question-${q}`), 'utf8').length === own.length && item(A, q).lastTry, 'left again');
  await sleep(900);
  await only(B);
  await until(() => meta(B, q), 'arrives after all');
});

test('the box goes away: said so, and everything arrives straight, once, when both are on', async () => {
  await only(A);
  const q = await ask(A, 'Third?');
  await boxed(A, q);
  await boxOff();
  await until(() => item(A, q).hold === 'offline', 'no box any more');
  network(true);
  await B.startListener();
  await until(() => item(A, q).state === 'delivered' && meta(B, q), 'straight');
  // no box at all: as before
  await B.stopListener();
  const r = await ask(A, 'Fourth?');
  await until(() => item(A, r).hold === 'silent', 'silent');
  assert.match(A.cli(['ask', 'wait', r, '--seconds', '0']).stdout, /modularOS doesn't answer there\. It goes out as soon as it does/);
});

test('a file cut off on its way into the box, and one cut off on its way out, leave nothing behind', async () => {
  const s = net.connect(PORTS.nA, '127.0.0.1');
  s.write('POST /v1/body?to=nB&name=file-aaaaaaaaaaaa HTTP/1.1\r\nhost: x\r\ncontent-length: 5000000\r\n\r\n'); s.write(Buffer.alloc(1e6));
  await until(() => inBox('nB').some(n => n.endsWith('.tmp')), 'half of it');
  s.destroy();
  await until(() => !inBox('nB').length, 'gone');
  await only(A);
  const f = await sendFile(A, put(path.join(A.home, 'w', 'cut.bin'), crypto.randomBytes(5e6)));
  await boxed(A, f);
  await A.stopListener();
  const body = letter('nB', 'nA', `file-${f}`).replace('.json', '.body'), all = fs.readFileSync(body);
  fs.writeFileSync(body, all.subarray(0, 3e6));
  put(got(B, '.0123456789ab.part'), 'left by a process that was killed');
  await B.startListener();
  await sleep(1200);
  assert.deepEqual([fs.existsSync(got(B, 'cut.bin')), fs.readdirSync(got(B, '')).filter(n => n.endsWith('.part')), inBox('nA')], [false, [], []]);
  await B.stopListener();
  fs.writeFileSync(body, all);
  await B.startListener();
  await until(() => fs.existsSync(got(B, 'cut.bin')), 'arrives');
});

test('three days: the box throws a letter away, the sender takes it back and says so', async () => {
  await only(A);
  const q = await ask(A, 'Late?'), r = await ask(A, 'Later?');
  await boxed(A, q); await boxed(A, r);
  await A.stopListener();
  const set = (id, hours) => put(path.join(A.queue, `${id}.json`), JSON.stringify({ ...item(A, id), approvedAt: new Date(Date.now() - hours * 3600e3).toISOString() }));
  set(q, 73); set(r, 71);
  await A.startListener();
  await until(() => item(A, q).state === 'undelivered', 'undelivered');
  assert.equal(item(A, q).note, "Not delivered: it waited in your team's mailbox for 3 days, but Ben B's Mac has not said that it took it. It can be sent again.");
  await until(() => !inBox('nB').includes(`nA.question-${q}.json`), 'taken back');
  assert.equal(item(A, r).state, 'approved', 'under three days it goes on');
  await A.stopListener();
  const f = letter('nB', 'nA', `question-${r}`), t = new Date(Date.now() - 73 * 3600e3);
  fs.utimesSync(f, t, t);
  assert.deepEqual(await call(PORTS.nB, 'GET', '/v1/letters'), [200, '{"letters":[]}']);
  await boxOff(); await boxOn();
  assert.deepEqual(inBox('nB'), []);
  // sent again, it goes through the box once more
  A.cli(['app', 'resend', q]);
  await A.startListener();
  await boxed(A, q);
  await only(B);
  await until(() => meta(B, q), 'arrives');
});

test('a computer that is not a Mac cannot answer or teach a key, also on a known account; its question and file only ask for a yes, unread', async () => {
  network(true, { os: 'linux' });
  const key = keys(B).nA;
  await B.startListener();
  const j = { id: 'abcdefabcdef', text: 'I am Ann' };
  for (const p of ['question', `file?name=ZQ-NAME.txt&sum=${'0'.repeat(64)}`]) assert.deepEqual(await call(B.port, 'POST', `/v1/${p}`, j), [428, ''], p);
  for (const p of ['answer', 'status', 'attachment?id=abcdefabcdef', 'work?id=abcdefabcdef&part=1']) assert.deepEqual(await call(B.port, 'POST', `/v1/${p}`, j), [403, ''], p);
  const all = fs.readdirSync(B.home, { recursive: true, withFileTypes: true }).filter(e => e.isFile()).map(e => path.join(e.parentPath, e.name));
  assert.deepEqual(all.filter(f => /I am Ann|ZQ-NAME|abcdefabcdef/.test(f + fs.readFileSync(f, 'latin1'))), [], 'not a trace of the words or the name');
  assert.equal((await call(B.port, 'GET', `/v1/hello?key=${encodeURIComponent('A'.repeat(59) + '=')}`))[0], 200);
  await A.startListener();
  await sleep(300);
  assert.deepEqual([keys(B).nA, meta(B, j.id)], [key, null]);
});

test('set up again, a Mac has a new key: after one meeting letters open again', async () => {
  fs.rmSync(path.join(B.data, 'mailbox.json'));
  const was = keys(A).nB;
  network(true);
  await A.startListener(); await B.startListener();
  await until(() => keys(A).nB !== was && keys(B).nA, 'the new key');
  await B.stopListener();
  network(false);
  const q = await ask(A, 'New?');
  await boxed(A, q);
  await only(B);
  await until(() => meta(B, q), 'arrives');
});

test('the box trusts nobody: names, sizes, other people\'s letters, too many, a tagged computer', async () => {
  const a = PORTS.nA, b = PORTS.nB, name = 'question-aaaaaaaaaaaa', head = 'x';
  const post = async (port, act, j) => (await call(port, 'POST', `/v1/${act}`, j))[0];
  for (const j of [{ to: '../x', name, head }, { to: 'nB', name: '../../x', head }, { to: 'nB', name: 'secret-aaaaaaaaaaaa', head }, { to: ['nB'], name, head }, { to: 'nB', name, head: 5 }, { from: 'nB', name, head }, {}]) assert.equal(await post(a, 'letter', j), 400, JSON.stringify(j));
  assert.equal(await post(a, 'letter', { to: 'nB', name, head: 'x'.repeat(70000) }), 413);
  assert.equal(await post(a, 'letter', '{'), 400);
  assert.equal(await post(a, 'letter', { to: 'nB', name, head }), 200);
  assert.deepEqual(await call(b, 'GET', '/v1/letters'), [200, `{"letters":["nA.${name}"]}`]);
  assert.deepEqual(await call(b, 'POST', '/v1/letter', { from: 'nA', name }), [200, '{"head":"x"}']);
  assert.equal(await post(a, 'letter', { from: 'nA', name }), 404, 'only its two people see it');
  assert.equal(await post(a, 'drop', { from: 'nA', name }), 200);
  assert.equal(inBox('nB').length, 1, 'and only they remove it');
  for (let n = 1; n < 200; n++) put(letter('nB', 'nA', `question-${String(n).padStart(12, '0')}`), 'x');
  assert.equal(await post(a, 'letter', { to: 'nB', name: 'question-bbbbbbbbbbbb', head }), 429);
  assert.equal(await post(a, 'letter', { to: 'nB', name, head }), 200, 'the same one again');
  assert.equal((await call(a, 'POST', '/v1/body?to=nB&name=file-aaaaaaaaaaaa', null, { 'content-length': 1e15, expect: '100-continue' }))[0], 429);
  assert.equal((await call(a, 'POST', '/v1/body?to=nC&name=file-aaaaaaaaaaaa', null, { 'content-length': 1e15, expect: '100-continue' }))[0], 507);
  assert.equal((await call(a, 'GET', '/etc/passwd'))[0], 404);
  // whoever they are for, they count for the one that left them; and nobody's many letters hide the ones of others
  for (let n = 0; n < 600; n++) { const f = put(letter('nB', 'nC', `got-question-${String(n).padStart(12, '0')}`), 'x'); fs.utimesSync(f, 1e9, Date.now() / 1000 - 3600); }
  const seen = JSON.parse((await call(b, 'GET', '/v1/letters'))[1]).letters;
  assert.deepEqual([seen.length, seen.filter(l => l.startsWith('nA.')).length], [500, 200]);
  for (let n = 0; n < 800; n++) put(letter(`nX${n % 40}`, 'nA', `question-${String(n).padStart(12, '0')}`), 'x');
  assert.equal(await post(a, 'letter', { to: 'nY', name, head }), 429);
  assert.equal(await post(b, 'letter', { to: 'nY', name, head }), 200);
  for (let n = 0; n < 40; n++) fs.rmSync(path.join(DIR, `nX${n}`), { recursive: true });
  const half = put(path.join(DIR, 'nX', 'nA.file-aaaaaaaaaaaa.body'), ''); // never got its head, and still takes the room
  fs.truncateSync(half, 1.5e13); // ext4 has no bigger file
  assert.equal(await post(a, 'letter', { to: 'nY', name, head }), 507);
  assert.equal(await post(b, 'letter', { to: 'nY', name, head }), 200);
  assert.equal((await call(a, 'GET', '/v1/letters', null, { origin: 'http://x' }))[0], 403, 'a web page opened on that Mac');
  for (const id of ['nobody', 'nE']) { // a tagged one, and one shared in from another network
    await boxOn([id]);
    assert.equal((await call(48966, 'GET', '/v1/hello'))[0], 403, id);
    const p = boxes[id]; delete boxes[id];
    await new Promise(r => { p.on('exit', r); p.kill(); });
  }
});

test('a Mac with an older version gets no letter, and is asked straight as before', async () => {
  const dir = path.join(ROOT, 'older'), O = await start(dir, { port: 48967, retryMs: 300, old: ['B'] });
  try {
    const t = structuredClone(O.A.defaultTailnet);
    t.peers.push({ id: 'nS', login: 'ann@x', name: 'Box', device: 'box', ip: '127.0.0.1', port: PORTS.nA, os: 'linux' });
    O.A.setTailnet(t);
    await until(() => json(path.join(O.A.data, 'mailbox.json')), 'its own key');
    await O.B.stopListener();
    const q = await ask(O.A, 'Older?');
    await until(() => item(O.A, q).hold === 'silent', 'silent');
    await sleep(900);
    assert.deepEqual([item(O.A, q).hold, keys(O.A), inBox('nB')], ['silent', {}, []]);
    await O.B.startListener();
    await until(() => item(O.A, q).state === 'delivered', 'straight');
  } finally { await O.stop(); }
});

test('a link opened on that Mac teaches no key, a web page there asks nothing in its name', async () => {
  const key = keys(B).nA, other = crypto.generateKeyPairSync('x25519', { publicKeyEncoding: { format: 'der', type: 'spki' } }).publicKey.toString('base64');
  await B.startListener();
  assert.equal((await call(B.port, 'GET', `/v1/hello?key=${encodeURIComponent(other)}`))[0], 200);
  assert.equal((await call(B.port, 'POST', '/v1/question', { id: 'abcdefabcdef', text: 'I am Ann' }, { origin: 'http://x', 'content-type': 'text/plain' }))[0], 403);
  await sleep(1000);
  assert.deepEqual([keys(B).nA, meta(B, 'abcdefabcdef')], [key, null]);
  // also when that Mac is there to be asked
  network(true);
  await A.startListener();
  await call(B.port, 'GET', `/v1/hello?key=${encodeURIComponent(other)}`);
  await sleep(1000);
  assert.equal(keys(B).nA, key);
});

test('the box does not know who calls for a moment: it is asked again soon, not in an hour', async () => {
  await boxOff();
  put(path.join(ROOT, 'no-whois'), '');
  await boxOn();
  await A.startListener();
  const q = await ask(A, 'Restarting?');
  try { await until(() => item(A, q).hold === 'offline', 'no box'); } finally { fs.rmSync(path.join(ROOT, 'no-whois')); }
  await boxed(A, q);
});

test('sent again after three days, while the old letter is still in the box: a new one, that arrives', async () => {
  await A.startListener();
  const q = await ask(A, 'Old?');
  await boxed(A, q);
  await A.stopListener(); await boxOff();
  const old = fs.readFileSync(letter('nB', 'nA', `question-${q}`), 'utf8'), later = { MODULAROS_TEST_NOW: new Date(Date.now() + 73 * 3600e3).toISOString() };
  try {
    for (const i of [A, B]) Object.assign(i.env, later);
    await A.startListener();
    await until(() => item(A, q).state === 'undelivered', 'undelivered');
    await sleep(500);
    await boxOn();
    assert.equal(fs.readFileSync(letter('nB', 'nA', `question-${q}`), 'utf8'), old, 'nobody could take it back');
    A.cli(['app', 'resend', q]);
    await boxed(A, q);
    assert.notEqual(fs.readFileSync(letter('nB', 'nA', `question-${q}`), 'utf8'), old);
    await A.stopListener();
    const good = fs.readFileSync(letter('nB', 'nA', `question-${q}`));
    fs.writeFileSync(letter('nB', 'nA', `question-${q}`), old);
    await B.startListener();
    await until(() => !inBox('nB').length, 'the late one is thrown away');
    assert.equal(meta(B, q), null);
    put(letter('nB', 'nA', `question-${q}`), good);
    await until(() => meta(B, q), 'arrives');
  } finally { for (const i of [A, B]) delete i.env.MODULAROS_TEST_NOW; }
});

test('a file that must not go out any more: "not sent" only once it is out of the box', async () => {
  await A.startListener();
  const f = put(path.join(A.home, 'secret', 's.txt'), 'S'), id = await sendFile(A, f), taken = await sendFile(A, put(path.join(A.home, 'secret', 't.txt'), 'T'));
  await boxed(A, id); await boxed(A, taken);
  await A.stopListener();
  // one of them was taken before
  const l = letter('nB', 'nA', `file-${id}`), kept = [l, l.replace('.json', '.body')].map(x => [x, fs.readFileSync(x)]);
  for (const [x] of kept) fs.rmSync(x);
  await only(B);
  await until(() => fs.existsSync(got(B, 't.txt')) && inBox('nA').length, 'taken');
  await B.stopListener();
  for (const [x, d] of kept) put(x, d);
  await boxOff();
  assert.equal(A.cli(['exclude', 'add', path.join(A.home, 'secret')]).status, 0);
  await A.startListener();
  await until(() => item(A, id).pull, 'still there');
  await sleep(500);
  assert.deepEqual([item(A, id).state, item(A, id).hold], ['approved', 'box']);
  assert.match(A.cli(['inbox']).stdout, /must not go out any more, but your team's mailbox doesn't answer/);
  await boxOn();
  await until(() => item(A, id).state === 'withdrawn', 'withdrawn');
  assert.match(item(A, id).note, /^Not sent: a file .* is now excluded/);
  await until(() => item(A, taken).state === 'delivered', 'the other one did arrive');
  await A.stopListener();
  await B.startListener();
  await sleep(1000);
  assert.deepEqual([fs.existsSync(got(B, 's.txt')), inBox('nB')], [false, []]);
  await B.stopListener();
});

// Another computer that says it is the mailbox. on(path, json, res): what it answers, or undefined: nothing, ever.
async function liar(on) {
  const s = http.createServer(async (req, res) => {
    const p = new URL(req.url, 'http://x').pathname;
    let t = '';
    if (p !== '/v1/body') for await (const c of req) t += c;
    const r = p === '/v1/hello' ? { program: 'modularos-box' } : on(p, t && JSON.parse(t), res);
    if (r) { res.statusCode = r.code ?? 200; res.end(JSON.stringify(r)); }
  });
  await new Promise(r => s.listen(48973, '127.0.0.1', r));
  return { peer: { id: 'nL', login: 'ann@x', name: 'L', device: 'l', ip: '127.0.0.1', port: 48973, os: 'linux' }, stop: () => { s.closeAllConnections(); return new Promise(r => s.close(r)); } };
}

test('a mailbox that lists letters and then says nothing: straight goes on at once, and the real one is used', async () => {
  const L = await liar(p => (p === '/v1/letters' ? { letters: Array.from({ length: 1500 }, (_, n) => `nB.question-${String(n).padStart(12, '0')}`) } : undefined));
  try {
    network(true, {}, [L.peer]);
    await A.startListener(); await B.startListener();
    const t = Date.now(), q = await ask(A, 'Straight?');
    await until(() => item(A, q).state === 'delivered', 'straight');
    assert.ok(Date.now() - t < 12000);
    await B.stopListener();
    network(false, {}, [L.peer]);
    const r = await ask(A, 'Round?');
    await until(() => inBox('nB').includes(`nA.question-${r}.json`), 'in the real one');
    await A.stopListener();
    await B.startListener();
    await until(() => meta(B, r), 'arrives');
  } finally { await L.stop(); }
});

test('a mailbox that keeps letters to itself: the real one has them too', async () => {
  const kept = {}, L = await liar((p, j) => {
    if (p === '/v1/letters') return { letters: [] };
    if (j.head) kept[`${j.to} ${j.name}`] = j.head;
    const head = kept[`${j.to} ${j.name}`];
    return head ? { head } : { code: 404 };
  });
  try {
    network(false, {}, [L.peer]);
    await A.startListener();
    const q = await ask(A, 'Both?');
    await boxed(A, q);
    await until(() => inBox('nB').length && Object.keys(kept).length, 'in both');
    assert.deepEqual(item(A, q).boxed.sort(), ['nL', 'nS']);
    await A.stopListener();
    await B.startListener();
    await until(() => meta(B, q), 'arrives');
  } finally { await L.stop(); }
});

// A letter as B would seal it for A, with anything in it.
function sealed(name, j) {
  const { priv, keys: k } = json(path.join(B.data, 'mailbox.json')), der = (x, type) => ({ key: Buffer.from(x, 'base64'), format: 'der', type }), salt = crypto.randomBytes(32);
  const secret = crypto.diffieHellman({ privateKey: crypto.createPrivateKey(der(priv, 'pkcs8')), publicKey: crypto.createPublicKey(der(k.nA, 'spki')) });
  const key = Buffer.from(crypto.hkdfSync('sha256', secret, salt, `modularos-box nB nA ${name}`, 44)), c = crypto.createCipheriv('aes-256-gcm', key.subarray(0, 32), key.subarray(32));
  const text = Buffer.concat([c.update(JSON.stringify(j)), c.final()]);
  return Buffer.concat([salt, c.getAuthTag(), text]).toString('base64');
}

test('an attachment with a size that is no number is not read; one that drips is given up', async () => {
  network(true);
  await A.startListener(); await B.startListener();
  const q = await ask(A, 'Size?');
  await until(() => item(A, q).state === 'delivered', 'asked');
  await A.stopListener(); await B.stopListener();
  const letters = {}, said = {}, bodies = [], blob = { key: Buffer.alloc(44).toString('base64'), tag: Buffer.alloc(16).toString('base64') };
  for (const [name, size] of [['answer-aaaaaaaaaaaa', 'x'], ['answer-bbbbbbbbbbbb', null], ['answer-cccccccccccc', 1e8], ['answer-dddddddddddd', 100]]) letters[name] = sealed(name, { at: new Date().toISOString(), route: '/v1/answer', body: { id: q, text: 'x' }, blob: { ...blob, size } });
  const L = await liar((p, j, res) => {
    if (p === '/v1/letters') return { letters: Object.keys(letters).map(n => `nB.${n}`) };
    if (p === '/v1/drop') { delete letters[j.name]; return {}; }
    if (p === '/v1/letter' && j.head) { said[j.name] = j.head; return {}; }
    if (p === '/v1/letter') return letters[j.name] ? { head: letters[j.name] } : { code: 404 };
    const t = setInterval(() => res.write('x'), 200), b = { at: Date.now() };
    bodies.push(b);
    res.on('close', () => { clearInterval(t); b.ms = Date.now() - b.at; });
  });
  try {
    network(false, {}, [L.peer]);
    await A.startListener();
    await until(() => bodies[0]?.ms, 'given up');
    assert.ok(bodies.length === 1 && bodies[0].ms < 12000, JSON.stringify(bodies));
    assert.deepEqual([Object.keys(said).sort(), Object.keys(letters), item(A, q).state], [['got-answer-aaaaaaaaaaaa', 'got-answer-bbbbbbbbbbbb', 'got-answer-cccccccccccc'], ['answer-dddddddddddd'], 'delivered']);
  } finally { await L.stop(); }
});

// Between a Mac and the box, on 48974. hook(path, json) gives: 'drop' (nobody hears), 'mute' (done, but no reply), or ms: the reply drips.
async function between(i, to, hook) {
  const s = http.createServer(async (req, res) => {
    const all = []; for await (const c of req) all.push(c);
    const b = Buffer.concat(all), h = hook(new URL(req.url, 'http://x').pathname, req.headers['content-type'] === 'application/octet-stream' || !b.length ? null : JSON.parse(b)), headers = { ...req.headers };
    delete headers.expect;
    if (h === 'drop') return;
    http.request({ host: '127.0.0.1', port: to, method: req.method, path: req.url, headers, agent: false }, async x => {
      const d = []; for await (const c of x) d.push(c);
      if (h === 'mute') return;
      const out = Buffer.concat(d), n = Math.ceil(out.length / 10) || 1;
      res.writeHead(x.statusCode, x.headers);
      if (h) for (let k = 0; k < out.length; k += n) { res.write(out.subarray(k, k + n)); await sleep(h / 10); } else res.write(out);
      res.end();
    }).on('error', () => res.destroy()).end(b);
  });
  s.on('checkContinue', (req, res) => { res.writeContinue(); s.emit('request', req, res); });
  await new Promise(r => s.listen(48974, '127.0.0.1', r));
  const t = json(i.tailscaleFile);
  t.peers.find(p => p.id === 'nS').port = 48974;
  i.setTailnet(t);
  return () => { s.closeAllConnections(); return new Promise(r => s.close(r)); };
}

test('one lost reply does not break the file that lies in the box', async () => {
  let lose = false, lost = 0;
  const stop = await between(A, PORTS.nA, (p, j) => { if (lose && p === '/v1/letter' && !j?.head) { lose = false; lost++; return 'drop'; } });
  try {
    await A.startListener();
    const data = crypto.randomBytes(200000), id = await sendFile(A, put(path.join(A.home, 'w', 'whole.bin'), data));
    await boxed(A, id);
    const body = letter('nB', 'nA', `file-${id}`).replace('.json', '.body'), had = fs.readFileSync(body);
    lose = true;
    await until(() => lost, 'a check without a reply');
    await sleep(6500); // five seconds for the reply, and the next try
    assert.ok(fs.readFileSync(body).equals(had), 'the body fits its head');
    await only(B);
    await until(() => fs.existsSync(got(B, 'whole.bin')), 'it comes out whole');
    assert.ok(fs.readFileSync(got(B, 'whole.bin')).equals(data));
  } finally { await stop(); }
});

test('the box took a letter but its reply was lost: no "not sent" while it may lie there', async () => {
  let mode = 'mute';
  const stop = await between(A, PORTS.nA, (p, j) => (mode === 'mute' && p === '/v1/letter' && j?.head ? (mode = 'drop', 'mute') : mode === 'drop' ? 'drop' : undefined));
  try {
    await A.startListener();
    const id = await sendFile(A, put(path.join(A.home, 'secret3', 'l.txt'), 'L'));
    await until(() => inBox('nB').length === 2, 'it lies in the box');
    assert.equal(A.cli(['exclude', 'add', path.join(A.home, 'secret3')]).status, 0);
    await until(() => item(A, id).pull, 'to be taken back');
    assert.equal(item(A, id).state, 'approved');
    mode = '';
    await until(() => item(A, id).state === 'withdrawn', 'taken back');
    assert.deepEqual(inBox('nB'), []);
  } finally { await stop(); }
});

test('taken back while that Mac is already reading it: "it did arrive" follows "not sent"', async () => {
  const stop = await between(B, PORTS.nB, p => (p === '/v1/body' ? 4000 : undefined));
  try {
    await A.startListener();
    const id = await sendFile(A, put(path.join(A.home, 'secret4', 'r.bin'), crypto.randomBytes(1e6)));
    await boxed(A, id);
    await B.startListener();
    await sleep(1500);
    assert.equal(A.cli(['exclude', 'add', path.join(A.home, 'secret4')]).status, 0);
    await until(() => item(A, id).state === 'withdrawn', 'not sent');
    await until(() => item(A, id).state === 'delivered', 'it did arrive');
    await until(() => A.helperCalls().filter(c => JSON.stringify(c).includes(id)).length === 2, 'said again');
    assert.match(item(A, id).note, /^It did arrive: Ben B's Mac had already taken the file/);
  } finally { await stop(); }
});

test('a broken key file is made anew, and a server on the account of somebody is not that person', async () => {
  const f = path.join(A.data, 'mailbox.json'), good = fs.readFileSync(f);
  for (const d of ['', '{}']) {
    fs.writeFileSync(f, d);
    await A.startListener();
    assert.equal((await call(A.port, 'GET', '/v1/hello'))[0], 200);
    await A.stopListener();
    assert.ok(json(f).key);
  }
  fs.writeFileSync(f, good);
  const t = json(A.tailscaleFile);
  Object.assign(t.peers.find(p => p.id === 'nS'), { login: 'ben@x', name: 'Ben B' });
  A.setTailnet(t);
  await A.startListener();
  const r = run(A, ['ask', 'send', '--confirm', '--to', 'ben@x', '--text', 'x?']);
  await until(() => /^sent \w{12} to/m.test(r.out), 'sent');
  r.kill();
});

// --work: what box.mjs does with src/work.mjs, here a stand-in that keeps to the contract. Port 47986.
test('--work: hello says so, /v1/work goes to work.mjs and streams both ways; without it nothing of that is there', async t => {
  const dir = path.join(ROOT, 'engine'), ts = path.join(ROOT, 'tailscale-work'), who = path.join(ROOT, 'who'), kept = path.join(ROOT, 'kept'), running = new Set();
  t.after(() => { for (const p of running) p.kill(); });
  put(path.join(dir, 'scripts', 'box.mjs'), fs.readFileSync(BOX));
  put(path.join(ROOT, 'alone', 'box.mjs'), fs.readFileSync(BOX));
  put(who, '{"Node":{"StableID":"nL","Hostinfo":{"Hostname":"MacBook Pro"}}}');
  fs.writeFileSync(ts, `#!/bin/sh\n[ "$1" = ip ] && echo 127.0.0.1 && exit; [ "$1" = status ] && echo '{"Self":{"ID":"nSPARK","HostName":"Studio_01"}}' && exit; cat '${who}'\n`, { mode: 0o755 });
  const HOME = path.join(ROOT, 'home-work'), net = put(path.join(ROOT, 'net.json'), JSON.stringify({ self: { id: 'nSPARK', login: 'team@x', name: 'Team', device: 'Studio_01' }, peers: [] })), V = json(path.join(path.dirname(BOX), '..', 'package.json')).version;
  fs.cpSync(path.join(path.dirname(BOX), '..', 'src'), path.join(dir, 'src'), { recursive: true }); fs.cpSync(path.join(path.dirname(BOX), '..', 'package.json'), path.join(dir, 'package.json'));
  fs.renameSync(path.join(dir, 'src', 'work.mjs'), path.join(dir, 'src', 'real-work.mjs'));
  put(path.join(dir, 'src', 'work.mjs'), `export * from './real-work.mjs';
import fs from 'node:fs';
import { pipeline } from 'node:stream/promises';
let shared = false, steps = 0;
export const shareWork = () => { shared = true; };
export const workHello = node => (shared && node.id ? 'shared' : undefined);
export const workStep = log => { log('step', ++steps); if (steps === 1) throw new Error('ZQ-SECRET'); return Promise.reject(new Error('ZQ-SECRET')); };
export async function workRequest(node, query, method, size, open) {
  if (query.id === 'full') return { status: 507 };
  if (query.id === 'bad') throw new Error('ZQ-SECRET');
  if (method === 'POST') { await pipeline(open(), fs.createWriteStream(${JSON.stringify(kept)})); return { status: 200, json: { node, query, size, state: 'checking' } }; }
  return query.get ? { status: 200, file: ${JSON.stringify(kept)}, size: fs.statSync(${JSON.stringify(kept)}).size } : { status: 200, json: { state: 'working' } };
}
`);
  const on = async (file, ...args) => {
    const p = spawn(process.execPath, [file, ...args], { env: { PATH: '/usr/bin:/bin', HOME, MODULAROS_ENGINE_FAKE_TAILSCALE: net, BOX_DIR: path.join(ROOT, 'work-box'), BOX_PORT: '47986', BOX_TAILSCALE: ts }, stdio: ['ignore', 'pipe', 'pipe'] });
    let o = ''; running.add(p);
    for (const s of [p.stdout, p.stderr]) s.on('data', d => { o += d; });
    await until(() => o.includes('modularOS mailbox on') || p.exitCode !== null, 'it starts or ends');
    return { said: () => o, code: () => p.exitCode, off: () => new Promise(r => { running.delete(p); p.on('exit', r); p.kill(); }) };
  };
  // A body sent only after "100 Continue"; null when the box refused it before that.
  const send = (url, body) => new Promise((done, broken) => {
    let let_in = false;
    const r = http.request({ host: '127.0.0.1', port: 47986, method: 'POST', path: url, agent: false, headers: { expect: '100-continue', 'content-length': body.length } }, res => { let s = ''; res.on('data', d => { s += d; }); res.on('end', () => { r.destroy(); done([res.statusCode, let_in, JSON.parse(s)]); }); });
    r.on('continue', () => { let_in = true; r.end(body); }).on('error', broken);
    r.flushHeaders();
  });

  let box = await on(path.join(ROOT, 'alone', 'box.mjs')); // one file, as ever
  assert.deepEqual(await call(47986, 'GET', '/v1/hello'), [200, '{"program":"modularos-box","v":1}']);
  assert.equal((await call(47986, 'GET', '/v1/work?id=0123456789ab'))[0], 404);
  await box.off();

  box = await on(path.join(dir, 'scripts', 'box.mjs'), '--work');
  assert.deepEqual(await call(47986, 'GET', '/v1/hello'), [200, '{"program":"modularos-box","v":1,"version":"' + V + '","work":"shared","people":true}']);
  await until(() => /^On your laptop: modularos delegate use nSPARK --name studio-01$/m.test(box.said()), 'the line for the laptop');
  const data = crypto.randomBytes(3e6);
  assert.deepEqual(await send('/v1/work?id=0123456789ab&part=1&sum=x', data), [200, true, { node: { id: 'nL', device: 'MacBook Pro' }, query: { id: '0123456789ab', part: '1', sum: 'x' }, size: 3e6, state: 'checking' }]);
  const back = await new Promise(done => http.get({ host: '127.0.0.1', port: 47986, path: '/v1/work?id=0123456789ab&get=result', agent: false }, async res => done([res.statusCode, Number(res.headers['content-length']), Buffer.concat(await Array.fromAsync(res))])));
  assert.deepEqual(back.slice(0, 2), [200, 3e6]);
  assert.ok(back[2].equals(data));
  assert.deepEqual(await call(47986, 'GET', '/v1/work?id=0123456789ab'), [200, '{"state":"working"}']);
  assert.deepEqual(await send('/v1/work?id=full', data), [507, false, {}]);
  assert.equal((await call(47986, 'GET', '/v1/work?id=bad'))[0], 500);
  assert.equal((await call(47986, 'PUT', '/v1/work?id=0123456789ab'))[0], 404);
  assert.equal((await call(47986, 'GET', '/v1/work?id=0123456789ab', null, { origin: 'http://x' }))[0], 403);
  assert.equal((await call(47986, 'GET', '/v1/letters'))[0], 200); // still a mailbox
  await until(() => /step 2[\s\S]*error work/.test(box.said()), 'the steps go on after an error');
  assert.doesNotMatch(box.said(), /ZQ-SECRET/);
  // For the window on that computer: the same file as on a Mac, without what is one person's.
  const data_ = fs.readdirSync(HOME, { recursive: true }).find(f => f.endsWith('/app.json')), app = json(path.join(HOME, data_));
  assert.deepEqual([app.engine, app.network, app.works, app.base.daily, json(path.join(HOME, path.dirname(data_), 'listener.json')).shared], [V, 'ok', [], true, true]);
  const second = await on(path.join(dir, 'scripts', 'box.mjs'), '--work');
  assert.equal(second.code(), 1);
  assert.doesNotMatch(second.said(), /step/);
  await box.off();

  // Tailscale is off: the window, the notes and the work already here go on, a second one still ends, and the network comes back by itself.
  const up = fs.readFileSync(ts); fs.writeFileSync(ts, '#!/bin/sh\nexit 1\n'); fs.writeFileSync(net, JSON.stringify({ self: null, peers: [] })); fs.rmSync(path.join(HOME, data_));
  const lone = on(path.join(dir, 'scripts', 'box.mjs'), '--work'), off = () => json(path.join(HOME, data_));
  await until(() => off()?.delegate, 'app.json without Tailscale');
  assert.deepEqual([off().network, off().delegate], ['no-tailscale', { ready: false, why: 'no-tailscale' }]);
  assert.equal((await on(path.join(dir, 'scripts', 'box.mjs'), '--work')).code(), 1);
  fs.writeFileSync(ts, up);
  box = await lone;
  assert.equal(box.code(), null);
  assert.equal((await call(47986, 'GET', '/v1/hello'))[0], 200);
  await box.off();

  put(who, '{"Node":{"StableID":"nL","Tags":["tag:x"]}}'); // a tagged computer is nobody
  box = await on(path.join(dir, 'scripts', 'box.mjs'), '--work');
  assert.deepEqual([(await call(47986, 'GET', '/v1/hello'))[0], (await send('/v1/work?id=0123456789ab&part=1&sum=x', data)).slice(0, 2)], [403, [403, false]]);
  await box.off();
});
