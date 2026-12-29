// A shared computer (Linux) that writes to people: whose words it can and cannot say, the one yes it needs, and versions
// from before 3.4.0. Two instances on loopback: A is the computer, on Tom's account, B is Ben's Mac. Ports 48916-48919,
// 48922-48924; the last ones for the real scripts/box.mjs --work.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { start } from './helpers/two-macs.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url)), REPO = path.dirname(HERE), RELEASED = path.join(HERE, 'fixtures', 'released');
const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-computer-')));
const BOX = { id: 'nP', login: 'tom@x', name: 'Tom Baker', device: 'Studio_01', host: 'studio-box', os: 'linux' };
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what, ms = 15000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const v = await fn(); if (v) return v; } assert.fail(`timed out: ${what}`); }
const json = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const put = (f, s, mode) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s, { mode }); return f; };
const item = (i, id) => json(path.join(i.queue, `${id}.json`)) ?? {}, meta = (i, id) => json(path.join(i.inbox, id, 'meta.json'));
const items = i => (fs.existsSync(i.queue) ? fs.readdirSync(i.queue) : []).filter(f => /^\w{12}\.json$/.test(f)).map(f => json(path.join(i.queue, f))).filter(Boolean);
const app = i => json(path.join(i.data, 'app.json')), got = (i, n) => path.join(i.home, 'modularos-received', n);
const offers = i => items(i).filter(x => x.state === 'offer');
const tool = i => path.join(i.home, '.local/bin/modularos');
const run = (i, args, input = '', env = {}) => JSON.parse(spawnSync(tool(i), ['app', ...args], { env: { ...i.env, ...env }, input, encoding: 'utf8' }).stdout);
async function ask(i, to, text) {
  const p = spawn(tool(i), ['ask', 'send', '--confirm', '--to', to, '--text', text], { env: i.env, stdio: ['ignore', 'pipe', 'pipe'] });
  let o = ''; for (const s of [p.stdout, p.stderr]) s.on('data', d => { o += d; });
  try { return await until(() => /^sent (\w{12}) to/m.exec(o)?.[1], 'sent'); } catch (e) { throw new Error(`${e.message}: ${o}`); } finally { p.kill('SIGKILL'); }
}
const call = (port, method, url, body, headers = {}) => new Promise(resolve => {
  const r = http.request({ host: '127.0.0.1', port, method, path: url, agent: false, headers }, res => { let s = ''; res.on('data', d => { s += d; }); res.on('end', () => resolve([res.statusCode, s])); });
  r.on('error', () => resolve([0, '']));
  r.end(body && (typeof body === 'string' ? body : JSON.stringify(body)));
});
// Every file under a home that holds one of these words, in its text or its name.
const holds = (dir, ...words) => fs.readdirSync(dir, { recursive: true, withFileTypes: true }).filter(e => e.isFile()).map(e => path.join(e.parentPath, e.name)).filter(f => words.some(w => f.includes(w) || fs.readFileSync(f).includes(w)));
// Ben sees a computer on somebody's account; it sees Ben's Mac.
function network(M, more = {}, extra = []) {
  const { A, B } = M, who = { ...BOX, ...more };
  A.setTailnet({ self: { ...who, ip: '127.0.0.1' }, peers: [{ ...B.defaultTailnet.self, port: B.port, os: 'macOS' }], whois: { '127.0.0.1': 'nB' } });
  B.setTailnet({ ...B.defaultTailnet, peers: [{ ...who, ip: '127.0.0.1', port: A.port }, ...extra], whois: { '127.0.0.1': who.id } });
}
const as = (i, peer) => i.setTailnet({ ...i.defaultTailnet, peers: [{ ...peer, ip: '127.0.0.1', port: 1 }], whois: { '127.0.0.1': peer.id } });
const FILE = `/v1/file?name=ZQ-NAME.txt&sum=${'0'.repeat(64)}`, Q = { id: 'abcdefabcdef', text: 'ZQ-WORDS' };

let M, A, B;
before(async () => { M = await start(path.join(ROOT, 'pair'), { port: 48916, retryMs: 300 }); ({ A, B } = M); network(M); });
after(async () => { await M?.stop(); fs.rmSync(ROOT, { recursive: true, force: true }); });

test('before the yes: one request that names the computer, and nothing of what it wrote; after it everything goes both ways', async () => {
  const q = await ask(A, 'mac-b', 'ZQ-WORDS which price list?');
  assert.match(A.cli(['file', 'send', '--to', 'mac-b', put(path.join(A.home, 'w', 'ZQ-NAME.txt'), 'ZQ-BYTES')]).stdout, /^not accepted yet: ZQ-NAME\.txt/m);
  await until(() => item(A, q).hold === 'accept', 'it waits for the yes');
  await until(() => app(A).sent.find(s => s.id === q)?.why === 'Ben B has to accept this computer first. It goes out by itself then', 'why');
  const tries = () => fs.readFileSync(path.join(A.data, 'listener.log'), 'utf8').split('\n').filter(l => /not-reached .* accept/.test(l)).length;
  await until(() => tries() >= 10, 'ten tries');
  const [o, ...more] = offers(B);
  assert.equal(more.length, 0);
  assert.deepEqual([o.computer, o.name, o.size, o.from], [true, undefined, undefined, { node: 'nP', login: 'shared computer nP', name: 'studio-box', device: 'studio-box' }]);
  assert.equal(B.helperCalls().filter(c => c.id === o.id).length, 1, 'one notification');
  assert.deepEqual(holds(B.home, 'ZQ-'), []);
  const [w, ...others] = await until(() => app(B).waiting.length && app(B).waiting, 'in the app');
  assert.deepEqual([{ ...w, at: 0 }, others], [{ id: o.id, kind: 'file', computer: true, at: 0, state: 'waiting', from: { slug: 'studio-box', name: 'studio-box', device: 'studio-box', computer: true }, text: "studio-box, a shared computer on Tom Baker's account, wants to write to you. Anyone who uses it could." }, []]);
  assert.ok(!app(B).team.some(t => t.slug === 'studio-box'), 'not one of the team yet');
  assert.match(B.cli(['ask', 'send', '--to', 'studio-box', '--text', 'x']).stderr, /no device studio-box/);

  // the yes names the computer, in a command that both clients always ask about
  assert.match(B.cli(['inbox', 'take', o.id]).stdout, new RegExp(`Anyone who uses it could\\. Accept: modularos file accept --computer ${o.id}$`, 'm'));
  const no = B.cli(['file', 'accept', o.id]);
  assert.equal(no.status, 1);
  assert.match(no.stderr, new RegExp(`studio-box is a shared computer: use file accept --computer ${o.id}`));
  assert.equal(offers(B).length, 1, 'nothing changed');
  assert.match(B.cli(['file', 'accept', '--computer', o.id]).stdout, /^questions and files from studio-box .* come in from now on/m);
  assert.deepEqual(json(path.join(B.data, 'accepted.json')), ['shared computer nP'], 'the number, not the name');

  await until(() => meta(B, q) && fs.existsSync(got(B, 'ZQ-NAME.txt')), 'both arrive by themselves');
  assert.deepEqual(meta(B, q).from, o.from);
  assert.match(B.cli(['inbox', 'take', q]).stdout, /from studio-box \(shared computer nP, studio-box\)[\s\S]*ZQ-WORDS/);
  assert.equal(holds(path.join(B.home, 'modularos-superagent'), 'Tom Baker', 'tom@x').length, 0, "nowhere signed with the account's name");
  await until(() => item(A, q).state === 'opened', 'opened goes back');
  assert.equal(B.cli(['answer', 'send', q, '--text', 'The one from December.', '--attach', put(path.join(B.home, 'w', 'list.txt'), 'x')]).status, 0);
  await until(() => item(A, q).state === 'answered', 'answered');
  assert.ok(fs.readFileSync(path.join(A.inbox, q, 'answer.md'), 'utf8').includes('from Ben B (ben@x, mac-b)\nThe one from December.'));
  assert.ok(fs.existsSync(path.join(A.inbox, q, 'attachment.zip')));

  // and the other way: a question to the computer, its answer, a file
  await until(() => app(B).team.find(t => t.slug === 'studio-box'), 'in the team');
  assert.deepEqual(app(B).team, [{ slug: 'studio-box', name: 'studio-box', device: 'studio-box', online: true, mine: false, computer: true, met: true }]);
  assert.deepEqual(app(A).team, [{ slug: 'ben-b', name: 'Ben B', device: 'mac-b', online: true, mine: false, computer: false, met: true }]);
  const r = await ask(B, 'studio-box', 'Is the page done?');
  await until(() => meta(A, r), 'arrives there');
  assert.deepEqual(run(A, ['answer', r], 'Yes, until Friday.').ok, true);
  await until(() => item(B, r).state === 'answered', 'its answer');
  const back = run(B, ['file', '--to', 'studio-box', put(path.join(B.home, 'w', 'photo.png'), 'PNG')]);
  assert.equal(back.ok, true, back.note);
  await until(() => fs.existsSync(got(A, 'photo.png')), 'the file');
  const t = run(B, ['thread', 'studio-box']);
  assert.deepEqual(t.person, { slug: 'studio-box', name: 'studio-box', device: 'studio-box', online: true, mine: false, computer: true });
  assert.deepEqual(t.items.filter(x => x.kind === 'answer').map(x => x.text), ['The one from December.', 'Yes, until Friday.']);
});

test('accepted, it asks and sends files; never work, trust, a key for letters or somebody else\'s name', async () => {
  assert.deepEqual(json(path.join(B.data, 'accepted.json')), ['shared computer nP']);
  assert.equal((await call(B.port, 'POST', `/v1/work?id=${Q.id}&part=1`))[0], 403);
  for (const p of ['answer', 'status', 'attachment?id=abcdefabcdef']) assert.equal((await call(B.port, 'POST', `/v1/${p}`, { ...Q, state: 'opened' }))[0], 404, `${p}: not to our question`);
  assert.equal((await call(B.port, 'POST', '/v1/question', Q, { origin: 'http://x' }))[0], 403, 'a web page there');
  assert.match(B.cli(['trust', 'add', 'studio-box', '--answers']).stderr, /studio-box is a shared computer: anyone could be asking/);
  assert.deepEqual(json(path.join(B.data, 'trust.json')) ?? {}, {});
  put(path.join(B.mc, 'base/people/tom-baker.md'), '# Tom\n');
  assert.match(B.cli(['people', 'link', 'tom-baker', 'studio-box']).stderr, /no device studio-box/, 'a computer never gets the name of a person');
  await until(() => json(path.join(A.data, 'mailbox.json'))?.keys.nB, 'it knows who has modularOS');
  assert.equal(json(path.join(B.data, 'mailbox.json')).keys.nP, undefined, 'its own key is not kept, so no letter of it can be opened');

  // the yes is for one computer: the same name, or the name of a person, with another number asks again
  for (const more of [{ id: 'nQ' }, { id: 'nR', host: 'Ann', name: 'Ann A' }, { id: 'nS', host: undefined, device: 'MacBook Pro' }]) {
    as(B, { ...BOX, ...more });
    for (const [url, body] of [['/v1/question', Q], [FILE, 'ZQ-BYTES']]) assert.equal((await call(B.port, 'POST', url, body))[0], 428);
    const o = offers(B).filter(x => x.from.node === more.id);
    assert.deepEqual([o.length, o[0].from.login, / a shared computer on /.test(o[0].note)], [1, `shared computer ${more.id}`, true]);
    for (const p of ['answer', 'status', 'attachment?id=abcdefabcdef', 'work?id=abcdefabcdef&part=1']) assert.equal((await call(B.port, 'POST', `/v1/${p}`, Q))[0], 403, p);
    B.cli(['inbox', 'drop', o[0].id]);
    assert.equal((await call(B.port, 'POST', '/v1/question', Q))[0], 428);
    assert.equal(offers(B).length, 0, 'declined: it does not ask again for three days');
    fs.rmSync(path.join(B.queue, `${o[0].id}.json`)); // two of one name would each get a longer one
  }
  // tagged, or shared in from another network: nobody
  for (const more of [{ id: 'nT', tags: ['tag:server'] }, { id: 'nU', shared: true }, { tags: ['tag:x'] }]) {
    as(B, { ...BOX, ...more });
    for (const url of ['/v1/question', FILE, '/v1/hello']) assert.equal((await call(B.port, url === '/v1/hello' ? 'GET' : 'POST', url, url === '/v1/hello' ? null : Q))[0], 403);
  }
  assert.deepEqual([meta(B, Q.id), offers(B), holds(B.home, 'ZQ-').filter(f => !/ZQ-NAME\.txt|inbox/.test(f) && !items(B).some(i => f.includes(i.id)))], [null, [], []]);
  network(M);
});

test('Stop takes the yes back: what is here stays, having written to it is no yes, the next thing asks again', async () => {
  assert.ok(items(B).some(i => i.to?.login === 'shared computer nP' && i.state === 'delivered'), 'Ben sent it things');
  assert.deepEqual([run(B, ['forget', 'nobody']), run(B, ['forget'])], Array(2).fill({ ok: false, error: 'unknown-person' }));
  assert.deepEqual(run(B, ['forget', 'studio-box']), { ok: true });
  assert.deepEqual(json(path.join(B.data, 'accepted.json')), []);
  await until(() => !app(B).team.length, 'out of the team');
  const before = run(B, ['thread', 'studio-box']).items.length;
  assert.ok(before >= 4, 'the thread stays');
  assert.equal(app(B).recent.find(r => r.slug === 'studio-box').computer, true, 'still a computer, not a person');
  assert.equal(run(B, ['file', '--to', 'studio-box', put(path.join(B.home, 'w', 'x.txt'), 'x')]).error, 'unknown-person');
  assert.equal(run(B, ['say', '--from', 'person', '--to', 'studio-box'], 'Hi').error, 'unknown-person');
  const q = await ask(A, 'mac-b', 'ZQ-AGAIN and now?');
  const f = A.cli(['file', 'send', '--re', fs.readdirSync(A.inbox).find(d => meta(A, d)?.from), put(path.join(A.home, 'w', 'ZQ-SECOND.txt'), 'x')]);
  assert.match(f.stdout, /not accepted yet/);
  await until(() => item(A, q).hold === 'accept' && offers(B).length, 'asks again');
  assert.deepEqual([offers(B).length, meta(B, q), holds(B.home, 'ZQ-AGAIN', 'ZQ-SECOND')], [1, null, []]);
  // "Accept" in the notification is the click of a person
  B.gesture('info', offers(B)[0].id, 'accept');
  await until(() => meta(B, q) && fs.existsSync(got(B, 'ZQ-SECOND.txt')), 'arrives');
  // a person is not a computer: nothing to stop there
  assert.deepEqual(run(A, ['forget', 'ben-b']), { ok: false, error: 'unknown-person' });
});

test('three days without the yes: said so, and it can be sent again', async () => {
  run(B, ['forget', 'studio-box']);
  const q = await ask(A, 'mac-b', 'Too late?');
  await until(() => item(A, q).hold === 'accept', 'waits');
  await A.stopListener();
  put(path.join(A.queue, `${q}.json`), JSON.stringify({ ...item(A, q), approvedAt: new Date(Date.now() - 73 * 3600e3).toISOString() }));
  await A.startListener();
  await until(() => item(A, q).state === 'undelivered', 'given up');
  assert.equal(item(A, q).note, 'Not delivered: Ben B did not accept this computer within 3 days. It can be sent again.');
  const s = await until(() => app(A).sent.find(x => x.id === q && x.state === 'undelivered'), 'in the app');
  assert.deepEqual([s.why, s.canResend], ['Not delivered: Ben B did not accept this computer within 3 days.', true]);
  await sleep(400); // the version of the request is from before: the same three days
  B.cli(['file', 'accept', '--computer', offers(B)[0].id]);
  assert.deepEqual(run(A, ['resend', q]), { ok: true });
  await until(() => meta(B, q), 'arrives');
});

// The worst case for 3.0.2, which took such a computer for the person on whose account it is: Ben's own.
// 3.4.0 knows such a computer, so it is not one of them.
for (const v of fs.readdirSync(RELEASED).filter(d => /^\d+\.\d+\.\d+$/.test(d) && d.localeCompare('3.4.0', 'en', { numeric: true }) < 0)) {
  test(`${v} on Ben's Mac: nothing goes out to it, the reason is said, and after an update the question arrives by itself`, { skip: process.platform === 'linux' && 'the update of a Mac' }, async () => {
    const N = await start(path.join(ROOT, `v${v}`), { port: 48918, retryMs: 300, repos: { B: path.join(RELEASED, v) } });
    try {
      network(N, { login: 'ben@x', name: 'Ben B' });
      const q = await ask(N.A, 'mac-b', 'ZQ-WORDS for the new one?');
      const f = N.A.cli(['file', 'send', '--to', 'mac-b', put(path.join(N.A.home, 'w', 'ZQ-NAME.txt'), 'ZQ-BYTES')]);
      assert.match(f.stdout, /^not sent yet: ZQ-NAME\.txt: Ben B needs modularOS 3\.4\.0 to get this\. It goes out as soon as it is there$/m);
      await until(() => item(N.A, q).hold === 'old', 'too old');
      await until(() => app(N.A).sent.find(s => s.id === q)?.why === 'Ben B needs modularOS 3.4.0 to get this. It goes out as soon as it is there', 'why');
      await sleep(1000); // more tries
      assert.deepEqual([holds(N.B.home, 'ZQ-'), items(N.B), fs.existsSync(path.join(N.B.inbox, q))], [[], [], false]);

      // three days with that version
      await N.A.stopListener();
      const kept = item(N.A, q);
      put(path.join(N.A.queue, `${q}.json`), JSON.stringify({ ...kept, approvedAt: new Date(Date.now() - 73 * 3600e3).toISOString() }));
      await N.A.startListener();
      await until(() => item(N.A, q).state === 'undelivered', 'given up');
      assert.equal(item(N.A, q).note, 'Not delivered: Ben B did not get modularOS 3.4.0 within 3 days. It can be sent again.');
      assert.deepEqual(run(N.A, ['resend', q]), { ok: true });

      await N.B.stopListener();
      const up = spawnSync(process.execPath, [path.join(REPO, 'src', 'install.mjs'), '--yes', '--no-open'], { env: N.B.env, encoding: 'utf8', input: '' });
      assert.equal(up.status, 0, up.stdout + up.stderr);
      await N.B.startListener();
      const [o] = await until(() => offers(N.B).length && offers(N.B), 'the new version asks for the yes');
      assert.deepEqual([o.from.login, o.note, holds(N.B.home, 'ZQ-')], ['shared computer nP', "studio-box, a shared computer on Ben B's account, wants to write to you. Anyone who uses it could.", []]);
      assert.equal(N.B.cli(['file', 'accept', '--computer', o.id]).status, 0);
      await until(() => meta(N.B, q) && fs.existsSync(got(N.B, 'ZQ-NAME.txt')), 'both arrive');
      assert.equal(meta(N.B, q).from.name, 'studio-box');
    } finally { await N.stop(); }
  });
}

// scripts/box.mjs --work as it runs on a shared Linux computer. busy: the work of a laptop that never ends.
test('the real loop on the computer: a person there answers, sends a file and asks, beside a work, and without the network too', async t => {
  const dir = path.join(ROOT, 'spark'), HOME = path.join(dir, 'home'), ts = path.join(dir, 'tailscale'), net = path.join(dir, 'net.json'), PORT = 48922;
  for (const f of ['src', 'scripts', 'package.json']) fs.cpSync(path.join(REPO, f), path.join(dir, 'engine', f), { recursive: true });
  fs.renameSync(path.join(dir, 'engine/src/work.mjs'), path.join(dir, 'engine/src/real-work.mjs'));
  put(path.join(dir, 'engine/src/work.mjs'), "export * from './real-work.mjs';\nexport const workStep = () => new Promise(() => {});\nexport const works = () => [{ id: 'aaaaaaaaaaaa', state: 'working' }];\n");
  put(ts, `#!/bin/sh\n[ "$1" = ip ] && echo 127.0.0.1 && exit; [ "$1" = status ] && echo '{"Self":{"ID":"nP","HostName":"studio-box"}}' && exit; echo '{"Node":{"StableID":"nB","Hostinfo":{"Hostname":"mac-b","OS":"macOS"}}}'\n`, 0o755);
  const online = (on = true) => put(net, JSON.stringify(on ? { self: { ...BOX, ip: '127.0.0.1' }, peers: [{ ...B.defaultTailnet.self, port: B.port, os: 'macOS' }], whois: { '127.0.0.1': 'nB' } } : { self: null, peers: [] }));
  online();
  const env = { HOME, PATH: `${path.join(HOME, '.local/bin')}:/usr/bin:/bin`, MODULAROS_ENGINE_FAKE_TAILSCALE: net, MODULAROS_ENGINE_RETRY_MS: '300', BOX_DIR: path.join(dir, 'letters'), BOX_PORT: String(PORT), BOX_TAILSCALE: ts, MODULAROS_ENGINE_PS: ' ' };
  fs.mkdirSync(HOME);
  const box = spawn(process.execPath, [path.join(dir, 'engine/scripts/box.mjs'), '--work'], { env, stdio: ['ignore', 'pipe', 'pipe'] });
  t.after(() => box.kill());
  let said = ''; for (const s of [box.stdout, box.stderr]) s.on('data', d => { said += d; });
  const data = await until(() => { const f = fs.readdirSync(HOME, { recursive: true }).find(x => x.endsWith('/app.json')); return f && path.dirname(path.join(HOME, f)); }, 'app.json');
  const S = { home: HOME, data, queue: path.join(data, 'queue'), inbox: path.join(HOME, 'modularos-superagent/inbox') };
  const here = (args, input = '') => JSON.parse(spawnSync(process.execPath, [path.join(dir, 'engine/src/cli.mjs'), 'app', ...args], { env, input, encoding: 'utf8' }).stdout);
  assert.deepEqual(JSON.parse((await call(PORT, 'GET', '/v1/hello'))[1]).people, true);

  network(M); // the same computer for Ben, now where the box listens
  B.setTailnet({ ...B.defaultTailnet, peers: [{ ...BOX, ip: '127.0.0.1', port: PORT }], whois: { '127.0.0.1': 'nP' } });
  put(path.join(B.data, 'accepted.json'), '["shared computer nP"]');
  await A.stopListener();
  // a file from somebody new: it asks, like a Mac does
  assert.match(B.cli(['file', 'send', '--re', fs.readdirSync(B.inbox).find(d => meta(B, d)?.from), put(path.join(B.home, 'w', 'photo.jpg'), 'JPG')]).stdout, /^not accepted yet: photo\.jpg/m);
  assert.deepEqual(offers(S).map(o => [o.computer, o.name, o.from.name]), [[undefined, 'photo.jpg', 'Ben B']]);
  spawnSync(process.execPath, [path.join(dir, 'engine/src/cli.mjs'), 'file', 'accept', offers(S)[0].id], { env });
  await until(() => fs.existsSync(got(S, 'photo.jpg')), 'the picture');
  const q = await ask(B, 'studio-box', 'Which list is current?');
  await until(() => meta(S, q), 'the question arrives');
  await until(() => app(S).waiting.length, 'in the window');
  assert.deepEqual([app(S).waiting.map(w => [w.id, w.from.name]), app(S).works.map(w => w.state)], [[[q, 'Ben B']], ['working']]);
  assert.equal(here(['answer', q], 'The one from December.').ok, true);
  await until(() => item(B, q).state === 'answered', 'the answer, beside the work');
  const f = here(['file', '--to', 'ben-b', put(path.join(HOME, 'w', 'prices.pdf'), 'PDF')]);
  assert.equal(f.ok, true, f.note);
  await until(() => fs.existsSync(got(B, 'prices.pdf')), 'the file');
  assert.equal((await until(() => items(B).find(i => i.name === 'prices.pdf'), 'written down')).from.name, 'studio-box');
  assert.equal((await call(PORT, 'POST', '/v1/question', Q, { origin: 'http://x' }))[0], 403);
  assert.equal((await call(PORT, 'GET', '/v1/letters'))[0], 200, 'still the mailbox');
  // Ben's Mac is off: it is tried again, and no mailbox is spoken of
  await B.stopListener();
  const g = here(['file', '--to', 'ben-b', put(path.join(HOME, 'w', 'later.pdf'), 'L')]).id;
  await until(() => item(S, g).hold === 'silent', 'not there', 40e3);
  assert.doesNotMatch(app(S).sent.find(s => s.id === g)?.why ?? '', /mailbox/);
  // no network: the window goes on with everybody in it
  online(false);
  await until(() => app(S).network === 'no-tailscale' && item(S, g).hold === 'self', 'off', 70e3);
  assert.deepEqual([app(S).team, app(S).sent.find(s => s.id === g).why], [[{ slug: 'ben-b', name: 'Ben B', device: 'mac-b', online: false, mine: false, computer: false, met: true }], `this ${process.platform === 'linux' ? 'computer' : 'Mac'} isn't on the network. It goes out as soon as it is`]);
  online();
  await B.startListener();
  await until(() => fs.existsSync(got(B, 'later.pdf')), 'and then it goes out', 40e3);
  assert.doesNotMatch(said, /error|December|prices/);
});

test('a computer with an engine from before 3.4.0 answers 404: "modularOS doesn\'t answer there"', async () => {
  const s = http.createServer((req, res) => { req.resume(); const ok = req.url.startsWith('/v1/hello'); res.writeHead(ok ? 200 : 404).end(ok ? '{"program":"modularos-box","v":1,"version":"3.3.0","work":"shared"}' : '{}'); });
  await new Promise(r => s.listen(48923, '127.0.0.1', r));
  try {
    B.setTailnet({ ...B.defaultTailnet, peers: [{ ...BOX, ip: '127.0.0.1', port: 48923 }], whois: { '127.0.0.1': 'nP' } });
    put(path.join(B.data, 'accepted.json'), '["shared computer nP"]');
    assert.doesNotMatch(B.cli(['people']).stdout, /studio-box/);
    const q = await ask(B, 'studio-box', 'Anyone?');
    await until(() => app(B).sent.find(x => x.id === q)?.why === "studio-box is on the network, but modularOS doesn't answer there. It goes out as soon as it does", 'why');
  } finally { s.closeAllConnections(); await new Promise(r => s.close(r)); }
});
