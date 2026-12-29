import { test, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

// Temp HOME, fake tailnet and the fake helper before any module reads a path. No network here.
const ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-ask-'));
const HOME = path.join(ROOT, 'home');
fs.mkdirSync(HOME, { recursive: true });
process.env.HOME = HOME;
delete process.env.CLAUDE_CODE_SESSION_ID;
const NOW = '2026-12-20T12:00:00.000Z';
process.env.MODULAROS_TEST_NOW = NOW;
const TS = path.join(ROOT, 'tailscale.json');
fs.writeFileSync(TS, JSON.stringify({ self: { ip: '127.0.0.1', id: 'nA', login: 'a@x', name: 'Ann A', device: 'mac-a' },
  peers: [{ id: 'nB', ip: '127.0.0.1', port: 48921, login: 'b@x', name: 'Ben B', device: 'mac-b', tags: [], shared: false, online: true }], whois: {} }));
process.env.MODULAROS_ENGINE_FAKE_TAILSCALE = TS;
const LOG = path.join(ROOT, 'helper.log');
process.env.MODULAROS_FAKE_HELPER_LOG = LOG;
const WRAP = path.join(ROOT, 'helper.sh');
const FAKE = fileURLToPath(new URL('./helpers/fake-helper.mjs', import.meta.url));
fs.writeFileSync(WRAP, `#!/bin/sh\nexec '${process.execPath}' '${FAKE}' "$@"\n`, { mode: 0o755 });
process.env.MODULAROS_ENGINE_HELPER = WRAP;

const util = await import('../src/util.mjs');
const { P } = await import('../src/paths.mjs');
const tailnet = await import('../src/tailnet.mjs');
const { askCommand, inboxCommand, readCommand, answerCommand } = await import('../src/ask.mjs');
let output = '';
util.io.write = s => { output += s; };
const run = async (fn, args) => { output = ''; await fn(args); return output; };
const rd = args => run(readCommand, args);
// ask send up to the point where it waits; its wait ends when the item is final.
async function ask(...args) {
  output = '';
  const before = new Set(tailnet.listItems().map(i => i.id)), p = askCommand(['send', ...args]);
  p.catch(() => {});
  for (let i = 0; i < 100; i++) { const it = tailnet.listItems().find(x => !before.has(x.id)); if (it) { tailnet.writeItem({ ...it, state: 'cancelled' }); await p; return it; } await Promise.race([p, sleep(10)]); }
}
after(() => fs.rmSync(ROOT, { recursive: true, force: true }));

const MC = path.join(HOME, 'modularos-superagent'), DRAFTS = path.join(MC, 'drafts'), W = path.join(HOME, 'w');
const BEN = { node: 'nB', login: 'b@x', name: 'Ben B', device: 'mac-b' };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const put = (file, data) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, data); return file; };
const json = (file, v) => put(file, JSON.stringify(v));
const queueFiles = () => (fs.existsSync(P.queue) ? fs.readdirSync(P.queue).sort() : []);
const meta = id => JSON.parse(fs.readFileSync(path.join(P.inbox, id, 'meta.json'), 'utf8'));
const logLines = () => (fs.existsSync(LOG) ? fs.readFileSync(LOG, 'utf8').trim().split('\n').filter(Boolean).map(l => JSON.parse(l)) : []);
async function helperCalls(n) {
  for (let i = 0; i < 200 && logLines().length < n; i++) await sleep(25);
  const l = logLines();
  assert.equal(l.length, n, 'helper calls');
  return l;
}
function question(id, from = BEN, extra = {}) {
  put(path.join(P.inbox, id, 'question.md'), `[[modularos-generated]]\n<<<QUESTION from ${from.name} (${from.login}, ${from.device})\nSECRET-Q where is the plan?\nQUESTION>>>\n`);
  json(path.join(P.inbox, id, 'meta.json'), { id, from, receivedAt: NOW, firstContact: true, state: 'opened', read: [], heldBy: { codex: NOW }, ...extra });
}
const item = (id, state, extra = {}) => tailnet.writeItem({ id, kind: 'question', to: BEN, text: 'SECRET-Q', attachments: [], sources: [], packedBytes: 0,
  createdAt: NOW, state, approvedAt: null, deliveredAt: null, lastTry: null, note: '', ...extra });

beforeEach(() => {
  for (const d of [MC, P.data, W]) fs.rmSync(d, { recursive: true, force: true });
  fs.rmSync(LOG, { force: true });
  process.env.MODULAROS_TEST_NOW = NOW;
  process.env.MODULAROS_ENGINE_HELPER = WRAP;
  process.env.MODULAROS_FAKE_HELPER_ACTION = 'none';
  json(path.join(MC, 'state', 'people.json'), { 'ben-b': BEN });
  fs.mkdirSync(DRAFTS, { recursive: true });
  put(path.join(W, 'proj', 'notes.md'), 'NOTES-CONTENT about the plan\n');
  put(path.join(W, 'secret', 's.md'), 'SECRET-EXCLUDED\n');
  put(path.join(MC, 'base', 'private', 'p.md'), 'SECRET-PRIVATE\n');
  json(P.exclusions, { paths: [path.join(W, 'secret')] });
});

test('ask wait: every final state, still waiting, and never the answer text', async () => {
  const ids = ['a00000000001', 'a00000000002', 'a00000000003', 'a00000000004', 'a00000000005'];
  item(ids[0], 'answered');
  put(path.join(P.inbox, ids[0], 'answer.md'), '[[modularos-generated]]\n<<<ANSWER\nSECRET-A\nANSWER>>>\n');
  put(path.join(P.inbox, ids[0], 'attachment.zip'), 'PK');
  item(ids[1], 'cancelled');
  item(ids[2], 'withdrawn', { note: 'Ben B left your tailnet, so the question came back.\nsecond line' });
  item(ids[3], 'undelivered');
  item(ids[4], 'delivered');
  const w = async id => (await run(askCommand, ['wait', id, '--seconds', '0'])).replace('[[modularos-generated]]\n', '');
  const a = await w(ids[0]);
  assert.equal(a, `answer: ${path.join(P.inbox, ids[0], 'answer.md')}\nattachment: ${path.join(P.inbox, ids[0], 'attachment.zip')}\n${fs.readFileSync(path.join(P.inbox, ids[0], 'answer.md'), 'utf8').trim()}\n`);
  assert.ok(a.includes('SECRET-A'), 'the framed answer itself, so the asking agent needs no second read');
  assert.equal(await w(ids[1]), 'cancelled\n');
  assert.equal(await w(ids[2]), 'withdrawn: Ben B left your tailnet, so the question came back.\n');
  assert.equal(await w(ids[3]), "not delivered: it did not get through to Ben B's Mac in 3 days. It can be sent again.\n");
  assert.equal(await w(ids[4]), 'still waiting: delivered\n');
  // blocks until the state changes
  item('a00000000006', 'approved');
  setTimeout(() => item('a00000000006', 'answered'), 300);
  const t0 = Date.now();
  assert.match(await w2('a00000000006'), /^answer: .*answer\.md\n$/);
  assert.ok(Date.now() - t0 < 3000);
  await assert.rejects(run(askCommand, ['wait', 'ffffffffffff', '--seconds', '0']), /no question ffffffffffff/);
  await assert.rejects(run(askCommand, ['wait', ids[0], '--seconds', 'x']), /usage/);
  async function w2(id) { return (await run(askCommand, ['wait', id, '--seconds', '5'])).replace('[[modularos-generated]]\n', ''); }
});

test('inbox: waiting questions and own items, without text', async () => {
  assert.equal(await run(inboxCommand, []), '[[modularos-generated]]\nno questions waiting\n');
  question('b00000000001');
  question('b00000000002', BEN, { state: 'answered' });
  item('c00000000001', 'delivered');
  item('c00000000002', 'cancelled');
  const o = await run(inboxCommand, []);
  assert.match(o, new RegExp(`^question b00000000001 from Ben B \\(b@x, mac-b\\), first contact, received ${NOW}, opened: modularos inbox take b00000000001$`, 'm'));
  assert.ok(!o.includes('b00000000002') && !o.includes('c00000000002'));
  assert.match(o, /^question c00000000001 to Ben B \(b@x, mac-b\): delivered$/m);
  assert.ok(!o.includes('SECRET'));
});

test('read: exclusions, base/private and modularOS data are refused, also through links', async () => {
  question('d00000000001');
  fs.symlinkSync(path.join(W, 'secret', 's.md'), path.join(W, 'proj', 'link.md'));
  for (const p of [path.join(W, 'secret', 's.md'), path.join(W, 'secret'), path.join(W, 'proj', 'link.md'), path.join(MC, 'base', 'private', 'p.md'), P.exclusions]) {
    await assert.rejects(rd(['d00000000001', p]), e => /^refused: /.test(e.message) && !e.message.includes('SECRET'), p);
  }
  const listing = await rd(['d00000000001', W]);
  assert.match(listing, /^proj\/$/m);
  assert.ok(!listing.includes('secret'), 'excluded names are not listed');
  await assert.rejects(rd(['eeeeeeeeeeee', path.join(W, 'proj', 'notes.md')]), /no incoming question/);
  await sleep(100);
  assert.deepEqual(logLines(), []);
});

test('read: another name of the same path opens nothing that is closed; the question is taken first', { skip: process.platform !== 'darwin' }, async () => {
  const id = 'd00000000011', data = '/System/Volumes/Data', st = fs.statSync(path.join(W, 'secret', 's.md')), ssh = put(path.join(HOME, '.ssh', 'config'), 'SECRET-SSH');
  const root = fs.realpathSync(W), nfd = path.join(root, 'Klienci Kółko'.normalize('NFD')), nfc = path.join(root, 'Firma Żółć');
  question(id);
  put(path.join(nfd, 'a.md'), 'SECRET-NFD'); put(path.join(nfc, 'a.md'), 'SECRET-NFC');
  json(P.exclusions, { paths: [path.join(W, 'secret'), nfd.normalize('NFC'), nfc.normalize('NFD')] });
  const closed = [path.join(root, 'secret', 's.md'), path.join(root, 'SECRET', 'none.md'), path.join(fs.realpathSync(MC), 'base', 'private', 'p.md'), fs.realpathSync(ssh), fs.realpathSync(P.data)].flatMap(p => [data + p, data.toUpperCase() + p, `/.nofollow${p}`, `/.resolve/1${p}`]);
  fs.symlinkSync(`/.nofollow${path.join(root, 'secret', 's.md')}`, path.join(W, 'proj', 'link2.md'));
  for (const p of [...closed, `/.vol/${st.dev}/${st.ino}`, path.join(W, 'proj', 'link2.md'), path.join(root, '\u017fecret', 's.md'), path.join(nfd, 'a.md'), path.join(nfd.normalize('NFC'), 'a.md'), path.join(nfc, 'a.md'), path.join(nfc.normalize('NFD'), 'a.md')]) {
    await assert.rejects(rd([id, p]), e => /^refused: /.test(e.message) && !e.message.includes('SECRET-'), p);
    await assert.rejects(run(answerCommand, ['send', id, '--text', 'x', '--attach', p]), /attachment refused/, p);
  }
  assert.match(await rd([id, data + path.join(root, 'proj', 'notes.md')]), /NOTES-CONTENT/);
  question('d00000000012', BEN, { heldBy: undefined });
  await assert.rejects(rd(['d00000000012', path.join(W, 'proj', 'notes.md')]), /take the question first: modularos inbox take d00000000012/);
});

test('read asks nobody: no window, meta.read records the path', async () => {
  question('d00000000002');
  const file = path.join(W, 'proj', 'notes.md');
  assert.equal(await rd(['d00000000002', file]), `[[modularos-generated]]\nmodified: ${fs.statSync(file).mtime.toISOString().slice(0, 10)}\nfile: ${file}\nNOTES-CONTENT about the plan\n\n`);
  assert.deepEqual(meta('d00000000002').read, [file]);
  await sleep(100);
  assert.deepEqual(logLines(), []);
});

test('read and attach: hidden folders, ~/Library, key and password files, and folders as wide as the home are refused', async () => {
  question('d00000000003');
  for (const p of [path.join(HOME, '.ssh', 'id_x'), path.join(HOME, 'Library', 'Prefs', 'a.plist'), path.join(HOME, 'library', 'Prefs', 'b.plist'), path.join(W, 'proj', '.env'), path.join(W, 'proj', '.env.local'), path.join(W, 'proj', 'x.pem'), path.join(W, 'proj', 'credentials.json')]) {
    put(p, 'SECRET-KEY');
    await assert.rejects(rd(['d00000000003', p]), e => /refused: keys, passwords/.test(e.message) && !e.message.includes('SECRET'), p);
    await assert.rejects(run(answerCommand, ['send', 'd00000000003', '--text', 'x', '--attach', p]), /attachment refused: keys, passwords/, p);
  }
  for (const p of [HOME, '/']) await assert.rejects(rd(['d00000000003', p]), /a folder this wide is never read/, p);
});

test('answer send: from any folder, approved with its digest, no window; a key in the text is not sent', async () => {
  question('d00000000004');
  {
    for (const t of ['key sk-abcdefghijklmnopqrstuvwx', 'password: hunter2hunter2', 'ghp_' + 'a'.repeat(36), '-----BEGIN RSA PRIVATE KEY-----']) {
      await assert.rejects(run(answerCommand, ['send', 'd00000000004', '--text', t]), e => /looks like a password or a key/.test(e.message) && !e.message.includes(t));
    }
    assert.deepEqual(tailnet.listItems(), []);
    const o = await run(answerCommand, ['send', 'd00000000004', '--text', 'SECRET-A the plan']);
    const it = tailnet.readItem(/^on its way ([0-9a-f]{12}) to Ben B \(b@x, mac-b\): not there yet$/m.exec(o)[1]);
    assert.deepEqual([it.state, it.approvedAt, it.approvedDigest, it.text], ['approved', NOW, tailnet.digest(it), 'SECRET-A the plan']);
  }
  assert.deepEqual(logLines(), []);
});

test('ask send: sends at once and waits; the framed answer comes back in the same command', async () => {
  output = '';
  const p = askCommand(['send', '--to', 'ben-b', '--text', 'SECRET-Q where?']);
  for (let i = 0; i < 100 && !tailnet.listItems().length; i++) await sleep(10);
  const [it] = tailnet.listItems();
  assert.deepEqual([it.state, it.approvedDigest], ['approved', tailnet.digest(it)]);
  await sleep(50);
  assert.ok(util.alive(path.join(P.data, `wait-${it.id}.json`)), 'the listener sees that a session waits');
  put(path.join(P.inbox, it.id, 'answer.md'), '[[modularos-generated]]\n<<<ANSWER from Ben B (b@x, mac-b)\nin notes\nANSWER>>>\n');
  tailnet.writeItem({ ...it, state: 'answered' });
  await p;
  assert.match(output, /^answer: .*answer\.md\n\[\[modularos-generated\]\]\n<<<ANSWER from Ben B \(b@x, mac-b\)\nin notes\nANSWER>>>$/m);
  assert.ok(!fs.existsSync(path.join(P.data, `wait-${it.id}.json`)));
  assert.deepEqual(logLines(), []);
});

test('inbox wait: hands the oldest waiting question to the session, marks it opened, leaves no mark behind', async () => {
  output = '';
  const p = inboxCommand(['wait']);
  await sleep(50);
  assert.ok(util.alive(P.watch));
  question('d00000000008', BEN, { state: 'waiting', receivedAt: '2026-12-20T12:00:02.000Z' });
  question('d00000000007', BEN, { state: 'waiting', receivedAt: '2026-12-20T12:00:01.000Z' });
  await p;
  assert.match(output, /^question d00000000007 from Ben B \(b@x, mac-b\)\n\[\[modularos-generated\]\]\n<<<QUESTION from[^]*QUESTION>>>$/m);
  assert.deepEqual([meta('d00000000007').state, meta('d00000000007').statusPending, meta('d00000000008').state], ['opened', true, 'waiting']);
  assert.ok(!fs.existsSync(P.watch));
  // a click on a notification names the question; a file that came is handed over once
  assert.match(await run(inboxCommand, ['take', 'd00000000008']), /^question d00000000008 from Ben B/m);
  assert.equal(meta('d00000000008').state, 'opened');
  await assert.rejects(run(inboxCommand, ['take', 'dddddddddddd']), /no incoming question/);
  tailnet.writeItem({ id: 'd00000000009', kind: 'received', from: BEN, name: 'a.pdf', path: '/x/a.pdf', createdAt: NOW, state: 'received', seen: false, note: '' });
  assert.match(await run(inboxCommand, ['wait']), /^file from Ben B \(b@x, mac-b\): \/x\/a\.pdf$/m);
  assert.equal(tailnet.readItem('d00000000009').seen, true);
  assert.match(await run(inboxCommand, []), /^received d00000000009 from Ben B \(b@x, mac-b\): \/x\/a\.pdf$/m);
});

test('read: only text files up to 200 KB', async () => {
  question('d00000000007');
  put(path.join(W, 'proj', 'big.txt'), 'z'.repeat(200 * 1024 + 1));
  put(path.join(W, 'proj', 'bin.dat'), Buffer.from([0, 1, 2, 255]));
  await assert.rejects(rd(['d00000000007', path.join(W, 'proj', 'big.txt')]), /at most 204800/);
  await assert.rejects(rd(['d00000000007', path.join(W, 'proj', 'bin.dat')]), /not a text file/);
  await assert.rejects(rd(['d00000000007', path.join(W, 'proj', 'none.md')]), /no such file/);
  assert.match(await rd(['d00000000007', path.join(W, 'proj')]), /^folder: .*\nbig\.txt  204801\nbin\.dat  4\nnotes\.md  29$/m);
});

test('ask send: 8000 characters, no keys, known devices only; the recipient comes from the live tailnet', async () => {
  const refuse = (args, re) => assert.rejects(run(askCommand, ['send', ...args]), e => re.test(e.message) && !e.message.includes('SECRET'));
  await refuse(['--to', 'ben-b', '--text', 'SECRET-Q ' + 'x'.repeat(7992)], /8001 characters; the limit is 8000/);
  await refuse(['--to', 'ben-b', '--text', '  \n '], /the text is empty/);
  await refuse(['--to', 'ben-b', '--text', 'password: SECRET-hunter2'], /looks like a password or a key/);
  await refuse(['--to', 'nina-k', '--text', 'Who?'], /no device nina-k in your tailnet \(see modularos people\)/);
  await refuse(['--to', 'constructor', '--text', 'Who?'], /no device constructor/);
  await refuse(['--to', 'ben-b'], /usage/);
  await assert.rejects(run(askCommand, ['draft', '--to', 'ben-b', '--text', 'x']), /usage/);
  json(path.join(MC, 'state', 'people.json'), { 'ben-b': { ...BEN, login: 'eve@x' } });
  await refuse(['--to', 'ben-b', '--text', 'x'], /now belongs to b@x/);
  json(path.join(MC, 'state', 'people.json'), { 'ben-b': { ...BEN, node: 'nGone' } });
  await refuse(['--to', 'ben-b', '--text', 'x'], /not in your tailnet/);
  assert.deepEqual(queueFiles(), []);
  json(path.join(MC, 'state', 'people.json'), { 'ben-b': { ...BEN, name: 'Someone Else', device: 'fake' } });
  for (const to of ['ben-b', 'mac-b', 'MAC-B', 'b@x', 'Ben B']) assert.deepEqual((await ask('--to', to, '--text', 'SECRET-Q')).to, BEN, to);
});

test('ask send: not opened within two minutes is said once; ask wait goes on', async t => {
  const real = Date.now;
  t.after(() => { Date.now = real; });
  output = '';
  const p = askCommand(['send', '--to', 'ben-b', '--text', 'SECRET-Q']);
  for (let i = 0; i < 100 && !tailnet.listItems().length; i++) await sleep(10);
  tailnet.writeItem({ ...tailnet.listItems()[0], state: 'delivered' });
  Date.now = () => real() + 121e3;
  await p;
  assert.match(output, /^not opened yet: the question is on Ben B's Mac$/m);
  // still here: the reason of the last try, never a guess that Ben is away
  for (const [hold, says] of [['offline', "Ben B's Mac (mac-b) isn't on the network. It goes out as soon as it is back."], ['silent', "Ben B's Mac is on the network, but modularOS doesn't answer there. It goes out as soon as it does."],
    ['busy', 'Ben B has too many open questions from you. It goes out as soon as Ben B closes some.'], ['self', "this Mac isn't on the network. It goes out as soon as it is."], [undefined, "it has not got through to Ben B's Mac yet. It goes out as soon as it can."]]) {
    Date.now = real; output = '';
    const n = tailnet.listItems().length, w = askCommand(['send', '--to', 'ben-b', '--text', 'SECRET-Q']);
    for (let i = 0; i < 100 && tailnet.listItems().length === n; i++) await sleep(10);
    const it = tailnet.readItem(/^sent (\w+)/m.exec(output)[1]);
    tailnet.writeItem({ ...it, hold });
    Date.now = () => real() + 121e3;
    await w;
    assert.equal(output.split('\n').at(-2), `not opened yet: ${says}`);
  }
});

test('answer send: sources = meta.read, attachments checked, packed size measured', async () => {
  const read = [path.join(W, 'proj', 'notes.md')], id = 'f00000000001';
  question(id, BEN, { read });
  const att = put(path.join(W, 'proj', 'data.bin'), crypto.randomBytes(5000));
  put(path.join(W, 'other', 'data.bin'), 'same name');
  const answer = (...args) => run(answerCommand, ['send', id, '--text', 'SECRET-A the plan is in notes', ...args]);
  await assert.rejects(answer('--attach', path.join(W, 'secret', 's.md')), /attachment refused: the path is excluded/);
  await assert.rejects(answer('--attach', path.join(MC, 'base', 'private', 'p.md')), /attachment refused: base\/private/);
  await assert.rejects(answer('--attach', path.join(W, 'proj', 'missing.bin')), /attachment is not a file/);
  fs.symlinkSync(att, path.join(W, 'proj', 'link.bin'));
  await assert.rejects(answer('--attach', path.join(W, 'proj', 'link.bin')), /links are refused/);
  for (const p of [P.promptsFile, path.join(MC, 'state', 'people.json'), path.join(MC, 'base', 'projects', 'x.md')]) {
    put(p, '{}');
    await assert.rejects(answer('--attach', p), /attachment refused: (modularOS data|the knowledge base)/, p);
  }
  await assert.rejects(answer('--attach', att, '--attach', path.join(W, 'other', 'data.bin')), /same file name/);
  await assert.rejects(answer('--attach', put(path.join(W, 'proj', 'huge.bin'), crypto.randomBytes(10_100_000))), /over 10 MB packed: send them with modularos file send --re f00000000001/);
  await assert.rejects(run(answerCommand, ['send', id, '--text', 'a'.repeat(8001)]), /limit is 8000/);
  assert.deepEqual(queueFiles(), []);
  const it = tailnet.readItem(/^on its way ([0-9a-f]{12})/m.exec(await answer('--attach', att))[1]);
  assert.ok(it.packedBytes > 5000 && it.packedBytes < 6000, String(it.packedBytes));
  assert.deepEqual([it.kind, it.re, it.to, it.attachments, it.attachmentSums, it.sources, it.state], ['answer', id, BEN, [att], [util.sha256(fs.readFileSync(att))], read, 'approved']);
  assert.ok(!output.includes('SECRET'));
  question('f00000000002', BEN, { state: 'answered' });
  await assert.rejects(run(answerCommand, ['send', 'f00000000002', '--text', 'x']), /already answered/);
});

test('read serves an open question only, never modularOS data', async () => {
  question('e00000000001');
  question('e00000000003', BEN, { state: 'answered' });
  await assert.rejects(rd(['e00000000003', path.join(W, 'proj', 'notes.md')]), /already answered/);
  put(path.join(MC, 'drafts', 'x.md'), 'DRAFT');
  assert.match(await rd(['e00000000001', path.join(MC, 'drafts', 'x.md')]), /DRAFT/);
  for (const p of [P.promptsFile, path.join(P.inbox, 'e00000000009', 'x.md'), path.join(MC, 'state', 'people.json')]) {
    put(p, 'SECRET');
    await assert.rejects(rd(['e00000000001', p]), /refused: modularOS data/, p);
  }
});

test('inbox: answered and withdrawn own questions stay visible with their paths', async () => {
  item('c00000000003', 'answered');
  item('c00000000004', 'withdrawn', { note: "Not sent: Ben B's Mac (mac-b) is no longer in your tailnet." });
  item('c00000000005', 'delivered', { createdAt: '2026-10-01T00:00:00.000Z' });
  item('c00000000006', 'undelivered', { createdAt: '2026-10-01T00:00:00.000Z' });
  const o = await run(inboxCommand, []);
  assert.match(o, new RegExp(`^question c00000000003 to Ben B \\(b@x, mac-b\\): answered: ${path.join(P.inbox, 'c00000000003', 'answer.md')}$`, 'm'));
  assert.match(o, new RegExp(`^question c00000000004 .*: withdrawn: Not sent: .*tailnet\\. The text is back in ${path.join(DRAFTS, 'returned-c00000000004.md')}$`, 'm'));
  assert.ok(!o.includes('c00000000005'), 'finished items older than 30 days drop off');
  assert.match(o, /^question c00000000006 .*: not delivered: it did not get through .* To send it again: modularos app resend c00000000006$/m);
});

test('test seams count only in a relocated HOME', () => {
  assert.equal(util.testing(), true);
  assert.equal(util.testEnv('MODULAROS_TEST_NOW'), NOW);
  const h = process.env.HOME;
  process.env.HOME = os.userInfo().homedir; // nothing is read or written while it is set
  try {
    assert.equal(util.testing(), false);
    assert.equal(util.testEnv('MODULAROS_ENGINE_HELPER'), undefined);
    assert.ok(Math.abs(util.now() - Date.now()) < 5000, 'real clock');
  } finally { process.env.HOME = h; }
});

test('a wait ends with its session: the shell survives a closed session, the wait does not', async () => {
  const { spawn } = await import('node:child_process');
  const cli = path.resolve(import.meta.dirname, '../src/cli.mjs'), id = item('e10000000001', 'delivered') ?? 'e10000000001';
  for (const [args, mark] of [['inbox wait', P.watch], [`ask wait ${id}`, path.join(P.data, `wait-${id}.json`)]]) {
    const session = spawn('/bin/sh', ['-c', `/bin/sh -c "'${process.execPath}' '${cli}' ${args}; :"; :`], { env: process.env, stdio: 'ignore' });
    for (let i = 0; i < 200 && !util.alive(mark); i++) await sleep(25);
    assert.ok(util.alive(mark), `${args} runs`);
    const { pid } = JSON.parse(fs.readFileSync(mark, 'utf8'));
    session.kill('SIGKILL');
    for (let i = 0; i < 160 && fs.existsSync(mark); i++) await sleep(25);
    assert.ok(!fs.existsSync(mark), `${args} ended with its session`);
    await sleep(100);
    assert.throws(() => process.kill(pid, 0));
  }
});
