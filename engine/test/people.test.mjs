import { test, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';

// Temp HOME and a fake tailnet before any module reads a path. Listeners only on 127.0.0.1:489xx.
const ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-people-'));
const HOME = path.join(ROOT, 'home');
fs.mkdirSync(HOME, { recursive: true });
process.env.HOME = HOME;
delete process.env.CLAUDE_CODE_SESSION_ID;
delete process.env.MODULAROS_ENGINE_HELPER;
delete process.env.MODULAROS_ENGINE_PORT;
const TS = path.join(ROOT, 'tailscale.json');
process.env.MODULAROS_ENGINE_FAKE_TAILSCALE = TS;
const OK_PORT = 48911, OTHER_PORT = 48912, HANG_PORT = 48913, DEAD_PORT = 48914;
const peer = (id, name, device, port, extra = {}) => ({ id, ip: '127.0.0.1', port, login: `${id}@x`, name, device, tags: [], shared: false, online: true, ...extra });
fs.writeFileSync(TS, JSON.stringify({
  self: { ip: '127.0.0.1', id: 'nA', login: 'a@x', name: 'Ann A', device: 'mac-a' },
  peers: [
    peer('nB', 'Ben B', 'mac-b', OK_PORT),
    peer('nC', 'Cid C', 'srv-c', OK_PORT, { tags: ['tag:server'] }),
    peer('nD', 'Dee D', 'mac-d', OK_PORT, { shared: true }),
    peer('nE', 'Eve E', 'mac-e', OTHER_PORT),
    peer('nG', 'Gus G', 'mac-g', HANG_PORT),
    peer('nH', 'Hal H', 'mac-h', DEAD_PORT, { online: false }),
  ],
  whois: { '127.0.0.1': 'nB', '127.0.0.2': 'nC', '127.0.0.3': 'nZ' },
}));

const util = await import('../src/util.mjs');
const tailnet = await import('../src/tailnet.mjs');
const { peopleCommand, linkedPeople, hello } = await import('../src/people.mjs');
let output = '';
util.io.write = s => { output += s; };
const run = async args => { output = ''; await peopleCommand(args); return output; };

const servers = [];
function serve(port, handler) {
  return new Promise(r => { const s = http.createServer(handler); servers.push(s); s.listen(port, '127.0.0.1', r); });
}
before(async () => {
  await serve(OK_PORT, (req, res) => {
    if (req.method === 'GET' && req.url === '/v1/hello') { res.setHeader('content-type', 'application/json'); res.end('{"program":"modularos-c","v":1}'); } else { res.statusCode = 404; res.end(); }
  });
  await serve(OTHER_PORT, (req, res) => res.end('{"program":"something-else"}'));
  await serve(HANG_PORT, () => {}); // never answers
});
after(() => {
  for (const s of servers) { s.closeAllConnections?.(); s.close(); }
  fs.rmSync(ROOT, { recursive: true, force: true });
});
const MC = path.join(HOME, 'modularos-superagent');
beforeEach(() => {
  fs.rmSync(MC, { recursive: true, force: true });
  fs.mkdirSync(path.join(MC, 'base', 'people'), { recursive: true });
});

test('tailnet: peers without tags or sharing, whois from the socket address, port', () => {
  assert.equal(tailnet.selfInfo().id, 'nA');
  assert.deepEqual(tailnet.peers().map(p => p.id), ['nB', 'nE', 'nG', 'nH'], 'nH: offline is still in the tailnet');
  const b = tailnet.whois('127.0.0.1');
  assert.equal(b.id, 'nB'); assert.equal(b.login, 'nB@x'); assert.ok(tailnet.trusted(b));
  const c = tailnet.whois('127.0.0.2');
  assert.deepEqual(c.tags, ['tag:server']); assert.equal(tailnet.trusted(c), false);
  assert.equal(tailnet.whois('127.0.0.3'), null);
  assert.equal(tailnet.whois('10.0.0.9'), null);
  assert.equal(tailnet.port(), 48231);
  process.env.MODULAROS_ENGINE_PORT = '48950';
  try { assert.equal(tailnet.port(), 48950); } finally { delete process.env.MODULAROS_ENGINE_PORT; }
});

test('httpJson: json reply, 404, and null on timeout or refused connection', async () => {
  const b = tailnet.peers()[0];
  assert.deepEqual(await tailnet.httpJson(b, 'GET', '/v1/hello', null, 1500), { status: 200, json: { program: 'modularos-c', v: 1 } });
  assert.deepEqual(await tailnet.httpJson(b, 'GET', '/v1/nothing', null, 1500), { status: 404, json: null });
  const t0 = Date.now();
  assert.equal(await tailnet.httpJson({ ip: '127.0.0.1', port: HANG_PORT }, 'GET', '/v1/hello', null, 300), null);
  assert.ok(Date.now() - t0 < 1500);
  assert.equal(await tailnet.httpJson({ ip: '127.0.0.1', port: DEAD_PORT }, 'POST', '/v1/question', { id: 'x' }, 1000), null);
  assert.equal(await hello({ ip: '127.0.0.1', port: OTHER_PORT }), false);
});

test('people lists only untagged, unshared devices that answer hello within 1.5 s', async () => {
  const t0 = Date.now();
  const o = await run([]);
  assert.ok(Date.now() - t0 < 3000);
  const lines = o.trim().split('\n');
  assert.equal(lines[0], '[[modularos-generated]]');
  assert.deepEqual(lines.slice(1), ['Ben B | nB@x | mac-b']);
  for (const n of ['Cid', 'Dee', 'Eve', 'Gus', 'Hal']) assert.ok(!o.includes(n));
});

test('people link: needs a person node and exactly one trusted device', async () => {
  await assert.rejects(run(['link', 'ben-b', 'mac-b']), /no person node people\/ben-b\.md.*base apply/);
  fs.writeFileSync(path.join(MC, 'base', 'people', 'ben-b.md'), '---\ntype: person\n---\n');
  fs.writeFileSync(path.join(MC, 'base', 'people', 'cid-c.md'), '---\ntype: person\n---\n');
  await assert.rejects(run(['link', 'ben-b', 'mac-zz']), /no device mac-zz/);
  await assert.rejects(run(['link', 'cid-c', 'srv-c']), /no device srv-c/, 'tagged devices cannot be linked');
  await assert.rejects(run(['link', 'Ben B', 'mac-b']), /usage/);
  await assert.rejects(run(['link', 'ben-b']), /usage/);
  await assert.rejects(run(['link', 'index', 'mac-b']), /usage/);
  await assert.rejects(run(['nope']), /usage/);
  assert.deepEqual(linkedPeople(), {});
  assert.match(await run(['link', 'ben-b', 'MAC-B']), /linked: ben-b -> Ben B \(nB@x, mac-b\)/);
  assert.deepEqual(linkedPeople(), { 'ben-b': { node: 'nB', login: 'nB@x', name: 'Ben B', device: 'mac-b' } });
  assert.match(await run(['link', 'cid-c', 'mac-h']), /linked: cid-c/, 'offline devices can be linked');
  assert.match(await run([]), /^Ben B \| nB@x \| mac-b \| linked: ben-b$/m);
  // a link that is there, or any while somebody's question is open, changes only with the form the clients ask about
  await assert.rejects(run(['link', 'cid-c', 'mac-b']), /cid-c is linked to mac-h: use people link --confirm cid-c 'mac-b'/);
  assert.match(await run(['link', 'cid-c', 'mac-h']), /linked: cid-c/, 'the same again is no change');
  assert.match(await run(['link', '--confirm', 'cid-c', 'mac-b']), /linked: cid-c -> Ben B/);
  fs.writeFileSync(path.join(MC, 'base', 'people', 'gus-g.md'), 'x');
  const q = path.join(MC, 'inbox', 'abcdefabcdef');
  fs.mkdirSync(q, { recursive: true });
  fs.writeFileSync(path.join(q, 'meta.json'), JSON.stringify({ id: 'abcdefabcdef', state: 'opened', from: { name: 'Ben B', login: 'nB@x' }, heldBy: { codex: new Date().toISOString() } }));
  await assert.rejects(run(['link', 'gus-g', 'mac-g']), /has seen a question from Ben B: use people link --confirm/);
  assert.match(await run(['link', '--confirm', 'gus-g', 'mac-g']), /linked: gus-g/);
});

test('people link: a name somebody else already goes by is not given away without a word', async () => {
  fs.writeFileSync(path.join(MC, 'base', 'people', 'gus-g.md'), 'x');
  const q = path.join(MC, 'inbox', 'abcdefabcdee');
  fs.mkdirSync(q, { recursive: true });
  fs.writeFileSync(path.join(q, 'meta.json'), JSON.stringify({ id: 'abcdefabcdee', state: 'answered', from: { node: 'nZ', name: 'Gus G', login: 'gus@old', device: 'mac-old' } }));
  await assert.rejects(run(['link', 'gus-g', 'mac-g']), /gus-g is Gus G \(gus@old, mac-old\) until now: use people link --confirm gus-g 'mac-g'/);
  assert.match(await run(['link', '--confirm', 'gus-g', 'mac-g']), /linked: gus-g/);
});

test('httpJson: a large body gets time by its size (1 s per 100 KB), so a slow link still delivers', async t => {
  // A receiver that reads about 1 MB/s: 1.5 MB takes ~1.5 s, far over the 300 ms base timeout.
  const srv = http.createServer((req, res) => {
    let n = 0;
    req.on('data', c => { n += c.length; req.pause(); setTimeout(() => req.resume(), c.length / 1000); });
    req.on('end', () => res.end(JSON.stringify({ n })));
  });
  await new Promise(r => srv.listen(48915, '127.0.0.1', r));
  t.after(() => srv.close());
  const t0 = Date.now(), r = await tailnet.httpJson({ ip: '127.0.0.1', port: 48915 }, 'POST', '/v1/attachment', Buffer.alloc(1_500_000), 300);
  assert.deepEqual(r, { status: 200, json: { n: 1_500_000 } });
  assert.ok(Date.now() - t0 > 300, 'took longer than the base timeout');
});

test('names from the tailnet: one line, no markers, at most 64 characters', () => {
  const ts = JSON.parse(fs.readFileSync(TS, 'utf8'));
  fs.writeFileSync(TS, JSON.stringify({ ...ts, peers: [peer('nB', 'Ben\n<<<B>>>', `mac-b\r\n${'x'.repeat(100)}`, OK_PORT)] }));
  try {
    const [b] = tailnet.peers();
    assert.equal(b.name, 'Ben B');
    assert.equal(b.device, `mac-b ${'x'.repeat(58)}`);
  } finally { fs.writeFileSync(TS, JSON.stringify(ts)); }
});

test('two devices with one name: the one that answers is linked', async () => {
  const t = JSON.parse(fs.readFileSync(TS, 'utf8')), old = fs.readFileSync(TS, 'utf8');
  t.peers.unshift(peer('nB2', 'Ben B', 'mac-b', DEAD_PORT, { online: false }));
  fs.writeFileSync(TS, JSON.stringify(t));
  try {
    fs.mkdirSync(path.join(MC, 'base', 'people'), { recursive: true });
    fs.writeFileSync(path.join(MC, 'base', 'people', 'ben-b.md'), 'x');
    await run(['link', 'ben-b', 'mac-b']);
    assert.equal(linkedPeople()['ben-b'].node, 'nB');
  } finally { fs.writeFileSync(TS, old); }
});

test('a folder on PATH that may not be read does not hide the Tailscale app', { skip: process.getuid() === 0 }, () => {
  const closed = path.join(ROOT, 'closed'), was = { PATH: process.env.PATH, fake: process.env.MODULAROS_ENGINE_FAKE_TAILSCALE, exists: fs.existsSync }, looked = [];
  fs.mkdirSync(closed, { mode: 0 });
  process.env.PATH = closed;
  delete process.env.MODULAROS_ENGINE_FAKE_TAILSCALE;
  fs.existsSync = p => { looked.push(p); return false; };
  try { assert.equal(tailnet.status().network, 'no-tailscale'); } finally {
    fs.existsSync = was.exists;
    process.env.PATH = was.PATH;
    process.env.MODULAROS_ENGINE_FAKE_TAILSCALE = was.fake;
    fs.chmodSync(closed, 0o700);
  }
  assert.ok(looked.includes('/Applications/Tailscale.app/Contents/MacOS/Tailscale'));
});
