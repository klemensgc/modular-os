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
const { peopleCommand, linkedPeople, hello, recipient } = await import('../src/people.mjs');
const HERE = `this ${process.platform === 'linux' ? 'computer' : 'Mac'}`;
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

test('people lists the untagged, unshared devices that answer hello within 1.5 s, and names who does not answer', async () => {
  const t0 = Date.now();
  const o = await run([]);
  assert.ok(Date.now() - t0 < 3000);
  const lines = o.trim().split('\n');
  assert.equal(lines[0], '[[modularos-generated]]');
  assert.deepEqual(lines.slice(1), ['Ben B | nB@x | mac-b', 'No answer from modularOS now, but a question waits for them up to 3 days: Eve E (mac-e), Gus G (mac-g), Hal H (mac-h, offline)']);
  for (const n of ['Cid', 'Dee']) assert.ok(!o.includes(n));
});

// Another tailnet for one test. question: somebody's question that came into the inbox, hours ago.
async function on(change, fn) {
  const old = fs.readFileSync(TS, 'utf8');
  fs.writeFileSync(TS, JSON.stringify({ ...JSON.parse(old), ...change }));
  try { return await fn(); } finally { fs.writeFileSync(TS, old); }
}
const question = (id, login, hours) => {
  fs.mkdirSync(path.join(MC, 'inbox', id), { recursive: true });
  fs.writeFileSync(path.join(MC, 'inbox', id, 'meta.json'), JSON.stringify({ id, state: 'answered', from: { node: 'nZ', name: 'Z', login, device: 'mac-z' }, receivedAt: new Date(Date.now() - hours * 3600e3).toISOString() }));
};
const down = (id, name, device, more = {}) => peer(id, name, device, DEAD_PORT, { online: false, ...more });

test('people: without a network, without anybody in it, and waiting for approval, it says what helps', async () => {
  const off = { self: null, peers: [] };
  assert.equal(await on(off, () => run([])), '[[modularos-generated]]\nTailscale is not on this Mac. You and your teammates need it, in the same network: https://tailscale.com/download\n'.replace('this Mac', HERE));
  assert.match(await on({ ...off, network: 'signed-out' }, () => run([])), new RegExp(`^Tailscale is off or signed out on ${HERE}\\. Open Tailscale and turn it on\\.$`, 'm'));
  const wait = `${HERE.replace('t', 'T')} is waiting for approval in Tailscale. Ask whoever runs your team's Tailscale to approve you and ${HERE}.`;
  assert.ok((await on({ ...off, network: 'needs-approval' }, () => run([]))).includes(wait));
  // ask and file send say the same: they take their people from the same place
  await on({ ...off, network: 'needs-approval' }, () => assert.rejects(recipient('ben'), { message: wait }));
  // her own other Mac, a phone, a tagged and a shared one are nobody to ask
  const nobody = `You see no teammate's Mac in Tailscale. ${HERE.replace('t', 'T')} is mac-a, signed in as a@x, network team.example. Ask whoever runs your team's Tailscale if this is the right network and if you are approved.`;
  const mine = { tailnet: 'team.example', peers: [peer('nM', 'Ann A', 'mac-mini', OK_PORT, { login: 'a@x' }), peer('nI', 'Ben B', 'phone', OK_PORT, { os: 'iOS' }), peer('nC', 'Cid C', 'srv-c', OK_PORT, { tags: ['tag:server'] }), peer('nD', 'Dee D', 'mac-d', OK_PORT, { shared: true })] };
  assert.equal(await on(mine, () => run([])), `[[modularos-generated]]\nAnn A | a@x | mac-mini\n${nobody}\n`);
  await on(mine, () => assert.rejects(recipient('ben'), { message: `no device ben in your tailnet. ${nobody}` }));
  assert.match(await on({ peers: [] }, () => run([])), /signed in as a@x\. Ask whoever/, 'no name of the network known: none said');
});

test('people: who does not answer stands there once, by the Mac seen last, and at most five of them', async () => {
  const peers = [peer('nB', 'Ben B', 'mac-b', OK_PORT), down('nB2', 'Ben B', 'mac-b2', { login: 'nB@x' }),
    down('nC1', 'Cid C', 'mac-old', { login: 'cid@x', seen: '2026-01-01T00:00:00Z' }), down('nC2', 'Cid C', 'mac-new', { login: 'cid@x', seen: '2026-12-01T00:00:00Z' }), down('nC3', 'Cid C', 'phone', { login: 'cid@x', os: 'iOS', online: true }),
    down('nM', 'Ann A', 'mac-mini', { login: 'a@x' }), ...['D', 'E', 'F', 'G', 'H', 'I'].map(n => down(`n${n}`, `${n}`, `mac-${n}`))];
  assert.deepEqual((await on({ peers }, () => run([]))).trim().split('\n').slice(1), ['Ben B | nB@x | mac-b',
    'No answer from modularOS now, but a question waits for them up to 3 days: Cid C (mac-new, offline), D (mac-D, offline), E (mac-E, offline), F (mac-F, offline), G (mac-G, offline) and 2 more']);
});

test('people: the linked Mac stands there also when it does not answer; who asked in the last day has the form for files', async () => {
  fs.mkdirSync(path.join(MC, 'state'), { recursive: true });
  fs.writeFileSync(path.join(MC, 'state', 'people.json'), JSON.stringify({ 'ben-b': { node: 'nPRO', login: 'ben@x', name: 'Ben B', device: 'Pro (Ben)' } }));
  const peers = [down('nPRO', 'Ben B', 'Pro (Ben)', { login: 'ben@x' }), peer('nAIR', 'Ben B', 'Air (Nina)', OK_PORT, { login: 'ben@x' }), down('nC', 'Cid C', 'mac-c', { login: 'cid@x' }), down('nD', 'Dee D', 'mac-d', { login: 'dee@x' }), peer('nM', 'Ann A', 'mac-mini', OK_PORT, { login: 'a@x' })];
  const look = async () => (await on({ peers }, () => run([]))).trim().split('\n').slice(1), own = 'Ann A | a@x | mac-mini', wait = 'not answering now, waits up to 3 days';
  assert.deepEqual(await look(), [`Ben B | ben@x | Pro (Ben) | linked: ben-b | ${wait}`, 'Ben B | ben@x | Air (Nina)', own, 'No answer from modularOS now, but a question waits for them up to 3 days: Cid C (mac-c, offline), Dee D (mac-d, offline)']);
  question('b0b0b0b0b0b0', 'ben@x', 2); question('c0c0c0c0c0c0', 'cid@x', 23); question('d0d0d0d0d0d0', 'dee@x', 25); question('a0a0a0a0a0a0', 'a@x', 1);
  assert.deepEqual(await look(), [`Ben B | ben@x | Pro (Ben) | linked: ben-b | ${wait} | asked today, files: --re b0b0b0b0b0b0`, 'Ben B | ben@x | Air (Nina) | asked today, files: --re b0b0b0b0b0b0', own,
    `Cid C | cid@x | mac-c | ${wait} | asked today, files: --re c0c0c0c0c0c0`, 'No answer from modularOS now, but a question waits for them up to 3 days: Dee D (mac-d, offline)']);
});

test('--to: the Mac the person chose, by name and login too; only the exact name of a computer means another one', async () => {
  const f = path.join(MC, 'state', 'people.json'), link = more => fs.writeFileSync(f, JSON.stringify({ 'ben-b': { node: 'nPRO', login: 'ben@x', name: 'Ben B', device: 'mac-pro', ...more } }));
  fs.mkdirSync(path.dirname(f), { recursive: true });
  const pro = down('nPRO', 'Ben B', 'mac-pro', { login: 'ben@x' }), air = peer('nAIR', 'Ben B', 'mac-air', OK_PORT, { login: 'ben@x' });
  const to = (peers, ...who) => on({ peers }, async () => { const l = []; for (const w of who) l.push(await recipient(w).then(r => r.node, e => e.message)); return l; });
  link({ chosen: true });
  assert.deepEqual(await to([pro, air], 'ben-b', 'Ben B', 'BEN@x', 'mac-pro', 'mac-air'), ['nPRO', 'nPRO', 'nPRO', 'nPRO', 'nAIR']);
  assert.deepEqual(await to([{ ...pro, online: true, port: OK_PORT }, air], 'ben b'), ['nPRO'], 'both answer');
  const eve = peer('nE', 'Ben B', 'mac-e', OK_PORT, { login: 'eve@y' });
  assert.deepEqual(await to([pro, air, eve], 'Ben B', 'ben@x'), ['2 devices match Ben B: name the device', 'nPRO'], 'two people of one name');
  assert.deepEqual(await to([air], 'Ben B', 'ben-b'), ['nAIR', "Ben B's device (mac-pro) is not in your tailnet any more. Find the one they use now in modularos people, then: modularos people link --confirm ben-b '<device>'"]);
  link();
  assert.deepEqual(await to([pro, air], 'ben-b', 'Ben B'), ['nPRO', 'nAIR'], 'a link that start made by itself decides nothing here');
});

// What Tailscale itself prints (ipnstate.Status, apitype.WhoIsResponse), from a stand-in on PATH, whatever this Mac has.
async function real(replies, fn) {
  const bin = path.join(ROOT, 'bin'), was = { PATH: process.env.PATH, fake: process.env.MODULAROS_ENGINE_FAKE_TAILSCALE, exists: fs.existsSync };
  fs.mkdirSync(bin, { recursive: true });
  fs.rmSync(path.join(bin, 'tailscale'), { force: true });
  if (replies) fs.writeFileSync(path.join(bin, 'tailscale'), `#!/bin/sh\ncase "$1" in\n${Object.entries(replies).map(([k, v]) => `${k}) echo '${JSON.stringify(v)}' ;;`).join('\n')}\n*) exit 1 ;;\nesac\n`, { mode: 0o755 });
  process.env.PATH = `${bin}:/usr/bin:/bin`;
  delete process.env.MODULAROS_ENGINE_FAKE_TAILSCALE;
  fs.existsSync = p => !/tailscale$/i.test(p) && was.exists(p);
  try { return await fn(); } finally { fs.existsSync = was.exists; process.env.PATH = was.PATH; process.env.MODULAROS_ENGINE_FAKE_TAILSCALE = was.fake; }
}

test('status: the five states of the network, as Tailscale prints them', async () => {
  const Self = { ID: 'nA', HostName: 'mac-a', OS: 'macOS', UserID: 1, TailscaleIPs: ['100.64.0.1'], Online: true }, state = s => real(s && { status: s }, () => tailnet.status().network);
  assert.equal(await state(null), 'no-tailscale', 'no such program');
  assert.equal(await real({}, () => tailnet.status().network), 'signed-out', 'the app is closed: the command is there and fails');
  for (const [s, is] of [['Stopped', 'signed-out'], ['NeedsLogin', 'signed-out'], ['NeedsMachineAuth', 'needs-approval'], ['Running', 'ok']]) assert.equal(await state({ BackendState: s, Self }), is, s);
  assert.equal(await state({ BackendState: 'NeedsMachineAuth' }), 'needs-approval');
  const User = { 1: { LoginName: 'a@x', DisplayName: 'Ann A' }, 2: { LoginName: 'ben@x', DisplayName: 'Ben B' } }, CurrentTailnet = { Name: 'team.example' };
  const ben = { ID: 'nB', HostName: 'mac-b', OS: 'macOS', UserID: 2, TailscaleIPs: ['100.64.0.2'], Online: false, LastSeen: '2026-12-01T00:00:00Z' };
  const alone = Peer => real({ status: { BackendState: 'Running', Self, User, CurrentTailnet, Peer } }, () => { const s = tailnet.status(); return [tailnet.alone(s), s.tailnet]; });
  assert.deepEqual(await alone(undefined), [true, 'team.example']);
  assert.deepEqual(await alone({ k: { ...ben, ShareeNode: true } }), [true, 'team.example']);
  assert.deepEqual(await alone({ k: { ...ben, OS: 'iOS' } }), [true, 'team.example']);
  assert.deepEqual(await alone({ k: ben }), [undefined, 'team.example'], 'also while it is off');
  // A computer somebody in another network shared with this one: it refuses what comes from here, so it is nobody to ask.
  const at = (DNSName, more, net = { MagicDNSSuffix: 'aaa.ts.net' }) => real({ status: { BackendState: 'Running', Self, User, CurrentTailnet, ...net, Peer: { k: { ...ben, DNSName, ...more } } } }, () => tailnet.alone(tailnet.status()));
  assert.equal(await at('mac-b.other.ts.net.'), true);
  assert.equal(await at('mac-b.aaa.ts.net.', { AltSharerUserID: 7 }), true);
  assert.equal(await at('mac-b.AAA.ts.net.', { AltSharerUserID: 0 }), undefined, 'of this network');
  assert.deepEqual([await at('', {}), await at('mac-b.other.ts.net.', {}, {})], [undefined, undefined], 'one of the names is not known: not shared');
});

test('whois: a computer shared in from another network is not one of ours', async () => {
  const w = (Addresses, Hostinfo, more) => ({ Node: { ID: 5, StableID: 'nE', Name: 'mac-eve.other.ts.net.', Addresses, Hostinfo: { OS: 'macOS', Hostname: 'mac-eve', ...Hostinfo }, ...more }, UserProfile: { LoginName: 'eve@other.com', DisplayName: 'Eve E' } });
  for (const [ip, info, more, ours] of [['100.64.0.9', { ShareeNode: true }, {}, false], ['100.64.0.10', {}, { ShareeNode: true }, false], ['100.64.0.11', {}, { Sharer: 7 }, false], ['100.64.0.12', {}, {}, true]]) {
    const n = await real({ whois: w([`${ip}/32`], info, more) }, () => tailnet.whois(ip));
    assert.deepEqual([n.login, tailnet.trusted(n)], ['eve@other.com', ours], ip);
  }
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
  assert.deepEqual(linkedPeople(), { 'ben-b': { node: 'nB', login: 'nB@x', name: 'Ben B', device: 'mac-b', chosen: true } }, 'the person chose it');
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
  // a computer is called what its owner likes; the command to run stays one command
  fs.writeFileSync(path.join(MC, 'base', 'people', 'eve-e.md'), 'x');
  const name = "Eve's Mac; touch PWNED #";
  await on({ peers: [peer('nE', 'Eve E', name, OK_PORT)] }, () => assert.rejects(run(['link', 'eve-e', name]), e => e.message.includes("--confirm eve-e 'Eve'\\''s Mac; touch PWNED #', so that")));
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
