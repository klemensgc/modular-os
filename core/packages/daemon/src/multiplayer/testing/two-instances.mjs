// Multiplayer, two-instance trial: Macs of one person end to end between separate processes. A and D (then E and F, whose
// installation key comes from the app, never a file) are paired; prompts go from A to a session of another Mac. B is
// another person: it can neither pair nor ask. Scenario numbers are the ones of 2.x (gaps = parts between people, gone).
//
//   node src/multiplayer/testing/two-instances.mjs        (from core/packages/daemon; npm run test:multiplayer)
//
// Every node is a separate process running the real Multiplayer core and flow (bundled with the daemon build options)
// with its own MC_DOCK_DIR in /private/tmp and its own ports; stand-ins for `tailscale serve` (one per caller →
// recipient pair) run in this process and inject the caller's login, as the real one does. Only the Mac-specific parts
// are stand-ins: InputService (checks and spends the one-time grant) and the session transcript.
// Scenario 19 starts the real dockd bundle without the supervisor frame. Free ports from 47960–47999 on 127.0.0.1 only; never the
// live service (47823/47824/47825) and never Tailscale. Processes are stopped by PID; directories removed by path.
// `MP_TRIAL_D=<bundle>` (or `_A`) runs that Mac from another build, to try 3.0 with 2.14.x. Exit codes: 0 PASS, 1 FAIL.
import { spawn } from 'node:child_process';
import { generateKeyPairSync } from 'node:crypto';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { connect } from 'node:net';
import { request } from 'node:http';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '../../..'); // packages/daemon
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const SID_A = 'aaaaaaaa-1111-4111-8111-111111111111';
const SID_D = 'dddddddd-4444-4444-8444-444444444444';

// Ports are taken from the free ones in 47960–47999 (another process may hold some of them).
const NODES = ['a', 'b', 'd', 'e', 'f'];
const PORTS = {};
const SERVE = { 'a>b': 0, 'b>a': 0, 'a>d': 0, 'd>a': 0, 'b>d': 0, 'a>e': 0, 'e>a': 0, 'a>f': 0, 'f>a': 0 };
const DOCKD = {};
async function allocatePorts() {
  const free = [];
  for (let p = 47960; p <= 47999; p++) if (!(await portOpen(p))) free.push(p);
  const need = NODES.length * 2 + Object.keys(SERVE).length + 4;
  if (free.length < need) { console.log(`NOT_RUN: only ${free.length} free ports in 47960–47999`); process.exit(77); }
  for (const n of NODES) PORTS[n] = { local: free.shift(), peer: free.shift() };
  for (const k of Object.keys(SERVE)) SERVE[k] = free.shift();
  Object.assign(DOCKD, { main: free.shift(), remote: free.shift(), peer: free.shift() });
}
const addr = (n) => `https://${n}.example.ts.net:8443`;
/** B is another person; every other node is a Mac of A's person (one login, another key and address). */
const login = (n) => (n === 'b' ? 'b@example.test' : 'a@example.test');

/** One Mac runs another build (`MP_TRIAL_A`/`_D`): what only 3.0 refuses is not tried. */
const OTHER_BUILD = !!(process.env.MP_TRIAL_A || process.env.MP_TRIAL_D);

// ── report ──
const R = new Map();
let cur = null;
const scen = (id, title) => { cur = id; R.set(id, { title, pass: 0, fail: 0, fails: [] }); console.log(`\n[${id}] ${title}`); };
function check(cond, label, detail) {
  const r = R.get(cur);
  if (cond) r.pass++;
  else { r.fail++; r.fails.push(label); console.log(`  FAIL ${label}${detail !== undefined ? ` — ${JSON.stringify(detail).slice(0, 300)}` : ''}`); }
  return !!cond;
}

function http(port, method, path, body, headers = {}, timeout = 15000) {
  return new Promise((resolve) => {
    const b = body === undefined ? '' : typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body);
    const req = request({ host: '127.0.0.1', port, method, path, agent: false, timeout,
      headers: { 'content-length': String(Buffer.byteLength(b)), ...(method === 'POST' && !headers['content-type'] ? { 'x-mc-dock': '1', 'content-type': 'application/json' } : {}), ...headers } }, (res) => {
      const c = [];
      res.on('data', (d) => c.push(d));
      res.on('end', () => { const t = Buffer.concat(c).toString('utf8'); let json = null; try { json = JSON.parse(t); } catch { json = null; } resolve({ status: res.statusCode, json, text: t, headers: res.headers }); });
    });
    req.on('error', (e) => resolve({ status: 0, json: null, text: String(e.code ?? e) }));
    req.on('timeout', () => req.destroy());
    req.end(b);
  });
}

const portOpen = (port) => new Promise((r) => { const s = connect(port, '127.0.0.1'); s.once('connect', () => { s.destroy(); r(true); }); s.once('error', () => r(false)); });

// ── nodes ──
const tmp = mkdtempSync('/private/tmp/mp-trial-');
const procs = new Map();
let lab = null;
let offset = 0;
let bundle = null;

async function build() {
  const { DOCKD_BUILD } = await import(pathToFileURL(join(root, 'esbuild.config.mjs')).href);
  const { build: esb } = await import('esbuild');
  bundle = join(tmp, 'peer-node.cjs');
  // Scenario 9 verifies B's refusal with the same response verifier as the sender.
  await esb({ ...DOCKD_BUILD, entryPoints: { 'peer-node': join(here, 'peer-node.ts'), signature: join(here, '../signature.ts') },
    outdir: tmp, outExtension: { '.js': '.cjs' }, logLevel: 'error' });
  lab = createRequire(import.meta.url)(bundle);
}

function servesFor(name) {
  const out = {};
  for (const [k, port] of Object.entries(SERVE)) { const [from, to] = k.split('>'); if (from === name) out[addr(to)] = typeof port === 'object' ? port.port : port; }
  return out;
}

async function start(name, extra = {}, appVersion = null) {
  const dir = join(tmp, name);
  mkdirSync(dir, { recursive: true });
  const opts = { name, dir, localPort: PORTS[name].local, peerPort: PORTS[name].peer, serves: servesFor(name), offset, login: login(name), beta: true, ...extra };
  // MP_TRIAL_A / MP_TRIAL_D: that node runs a peer-node bundle of another build (2.14.x with 3.0).
  const child = spawn(process.execPath, [process.env[`MP_TRIAL_${name.toUpperCase()}`] ?? bundle], { env: { PATH: process.env.PATH, HOME: dir, MC_DOCK_DIR: dir, MP_TRIAL_NODE: JSON.stringify(opts),
    ...(appVersion ? { MC_APP_VERSION: appVersion } : {}) },
    stdio: ['ignore', 'pipe', 'inherit'] });
  const exited = new Promise((r) => child.on('exit', (code) => r(code)));
  await new Promise((resolve, reject) => {
    let buf = '';
    const t = setTimeout(() => reject(new Error(`node ${name} did not start`)), 20000);
    child.stdout.on('data', (d) => { buf += d; if (buf.includes('"ready":true')) { clearTimeout(t); resolve(); } });
    child.on('exit', () => { clearTimeout(t); reject(new Error(`node ${name} exited`)); });
  });
  procs.set(name, { child, exited });
}

async function stop(name) {
  const p = procs.get(name);
  if (!p) return;
  procs.delete(name);
  process.kill(p.child.pid, 'SIGTERM');
  const code = await Promise.race([p.exited, sleep(4000).then(() => 'timeout')]);
  if (code === 'timeout') { process.kill(p.child.pid, 'SIGKILL'); await p.exited; }
}

const L = (name, path, body) => http(PORTS[name].local, 'POST', `/lab/${path}`, body ?? {});
const state = async (name) => (await http(PORTS[name].local, 'POST', '/lab/state', {})).json;
const api = (name, method, path, body) => http(PORTS[name].local, method, `/api/multiplayer/${path}`, body);
async function advance(ms) {
  offset += ms;
  for (const name of procs.keys()) await L(name, 'offset', { offset });
}

async function until(fn, label, { ticks = [], step = 0, tries = 60, wait = 100 } = {}) {
  for (let i = 0; i < tries; i++) {
    const v = await fn();
    if (v) return v;
    if (step) await advance(step);
    for (const n of ticks) if (procs.has(n)) await L(n, 'tick');
    await sleep(wait);
  }
  check(false, `timeout: ${label}`);
  return null;
}

const live = async (name, body) => (await L(name, 'live', body ?? {})).json;
const kindsOf = (evs) => evs.map((e) => (e.kind === 'state' ? `state:${e.text}` : e.kind));

const outTask = async (name, id) => (await state(name)).outbox.find((t) => t.id === id);
const peerOf = async (name, other) => (await state(name)).peers.find((p) => p.address === addr(other));

async function pair(x, y) {
  const inv = await api(x, 'POST', 'peers/invite', { address: addr(y), displayName: y.toUpperCase() });
  if (!check(inv.status === 200 && inv.json.delivered === true, `${x} invites ${y}`, inv.json)) return;
  const incoming = await peerOf(y, x);
  const acc = await api(y, 'POST', 'peers/accept', { peerId: incoming.peerId, keyId: incoming.keyId });
  check(acc.status === 200 && acc.json.delivered === true, `${y} accepts ${x}`, acc.json);
  // The inviting side compares the code before the pair is active there.
  const out = await peerOf(x, y);
  if (out?.state === 'unconfirmed') {
    const c = await api(x, 'POST', 'peers/confirm', { peerId: out.peerId, keyId: out.keyId });
    check(c.status === 200 && c.json.peer.state === 'active', `${x} compares ${y}'s code`, c.json);
  }
}

/** The app on `on` lets `from` send prompts there. */
async function letSend(on, from) {
  const p = await peerOf(on, from);
  const g = await api(on, 'POST', 'peers/own', { peerId: p.peerId, keyId: p.keyId, on: true });
  check(g.status === 200 && g.json.peer.role === 'own', `${on} lets ${from} send`, g.json);
  const s = await api(on, 'POST', 'settings', { ownControl: true });
  check(s.status === 200 && s.json.settings.ownControl === true, `${on}: the switch is on`, s.json);
}
/** Preview and send of a prompt through the real routes of `from`; the task id. */
async function own(to, sid, text, from = 'a') {
  const pv = await api(from, 'POST', 'own/preview', { to: (await peerOf(from, to)).peerId, sid, text });
  if (!check(pv.status === 200 && pv.json.preview.previewToken, 'own preview', pv.json)) return null;
  const s = await api(from, 'POST', 'own/send', { previewToken: pv.json.preview.previewToken });
  check(s.status === 200 && s.json.task.kind === 'own-prompt', 'own send', s.json);
  return s.json.task.id;
}
const ownOut = (text, sid = SID_D) => own('d', sid, text);
const outFinal = (id, label) => until(async () => { const t = await outTask('a', id); return ['answered', 'failed', 'canceled', 'declined'].includes(t?.state) ? t : null; },
  label, { ticks: ['a'], step: 15000 });
const working = (name, id, label) => until(async () => { const x = (await state(name)).inbox.find((i) => i.senderTaskId === id); return x?.state === 'working' ? x : null; }, label, { ticks: ['a'] });

async function main() {
  await allocatePorts();
  await build();
  for (const [k, port] of Object.entries(SERVE)) {
    const [from, to] = k.split('>');
    SERVE[k] = await lab.startFakeServe({ port, targetPort: PORTS[to].peer, login: login(from) });
  }
  await start('a');
  await start('d');
  await L('d', 'session', { sid: SID_D, name: 'api', cwd: '/Users/nobody/work/northwind-api' });

  scen(1, 'Pairing two Macs of one person: A invites, D accepts, A compares the code');
  await pair('a', 'd');
  {
    const pa = await peerOf('a', 'd'), pb = await peerOf('d', 'a');
    const sa = await state('a'), sb = await state('d');
    check(pa?.state === 'active' && pb?.state === 'active', 'both active', [pa?.state, pb?.state]);
    check(pa?.keyId === sb.keyId && pb?.keyId === sa.keyId, 'pinned keys match');
    const wa = (await api('a', 'GET', 'peers')).json.peers[0].words, wb = (await api('d', 'GET', 'status')).json.words;
    check(wa && wa === wb, 'words agree', [wa, wb]);
  }

  scen(32, 'Your Macs: the role is given only by a human on D; switch off refuses; then a prompt runs without a card, live, answer back, trail and journals');
  {
    const pa = await peerOf('d', 'a');
    await L('d', 'who', { pid: 9, kind: 'agent', agent: 'claude', agentSid: SID_D });
    check((await api('d', 'POST', 'peers/own', { peerId: pa.peerId, keyId: pa.keyId, on: true })).status === 403, 'agent 403');
    await L('d', 'who', { pid: 1, kind: 'human', supervisor: true });
    check((await api('d', 'POST', 'peers/own', { peerId: pa.peerId, keyId: 'A'.repeat(43), on: true })).json?.error === 'key-mismatch', 'wrong key refused');
    const g = await api('d', 'POST', 'peers/own', { peerId: pa.peerId, keyId: pa.keyId, on: true });
    check(g.status === 200 && g.json.peer.role === 'own', 'role own given by D\'s human', g.json);
    const off = await ownOut('git status');
    const f = await outFinal(off, 'refused while the switch is off');
    check(f?.state === 'failed' && f.failReason === 'own-off', 'switch off → own-off', f && [f.state, f.failReason]);
    check(!(await state('d')).inbox.some((t) => t.senderTaskId === off), 'nothing created on D');
    await api('d', 'POST', 'settings', { ownControl: true });
    const ag = await api('a', 'GET', `own/${(await peerOf('a', 'd')).peerId}/agents`);
    check(ag.status === 200 && ag.json.agents[0]?.project === 'northwind-api' && !JSON.stringify(ag.json).includes('/Users/'), 'agents without content', ag.json);
    await L('a', 'who', { pid: 9, kind: 'agent', agent: 'claude', agentSid: SID_D });
    const toD = (await peerOf('a', 'd')).peerId;
    check((await api('a', 'POST', 'own/preview', { to: toD, sid: SID_D, text: 'deploy' })).status === 403, 'own/preview 403 for an agent on A');
    await L('a', 'who', { pid: 1, kind: 'human', supervisor: true });
    const mark = SERVE['a>d'].captured.length;
    const id = await ownOut('Run the unit tests and report the count.');
    const t = await until(async () => { const x = (await state('d')).inbox.find((i) => i.senderTaskId === id); return x?.state === 'working' ? x : null; }, 'D working without a card', { ticks: ['a'] });
    const sent = (await state('d')).sends.at(-1);
    check(sent?.caller === 'own' && /^\[modularOS\] From your Mac A \(MP-/.test(sent.text), 'caller own, template From your Mac', sent);
    const ctl = (await L('d', 'control', { sid: SID_D })).json;
    check(ctl.control?.byName === 'A', 'trail controlled by A', ctl);
    await L('d', 'tool', { sid: SID_D, name: 'Bash', input: { command: 'npm test' }, result: { text: 'NEEDLE-OWN-RESULT' } });
    await L('d', 'reply', { sid: SID_D, text: '412 passed.' });
    const v = await until(async () => { const x = (await live('a', { id })).view; return x && x.events.some((e) => e.kind === 'say') ? x : null; }, 'live view at A', { tries: 100, wait: 50 });
    check(v && v.events.some((e) => e.kind === 'tool'), 'live steps at A', v && kindsOf(v.events));
    await L('d', 'stop', { sid: SID_D });
    const done = await outFinal(id, 'answer at A');
    check(done?.answer?.text === '412 passed.', 'answer back', done?.answer);
    check(!Buffer.concat(SERVE['a>d'].captured.slice(mark)).toString('utf8').includes('NEEDLE-OWN-RESULT'), 'tool result never on the wire');
    const jd = (await L('d', 'journal')).json.text, ja = (await L('a', 'journal')).json.text;
    check(/in\.own\.received.*Run the unit tests/.test(jd) && /in\.own\.control/.test(jd) && /peer\.own-granted/.test(jd), 'journal at D');
    check(/out\.created.*own-prompt.*Run the unit tests/.test(ja), 'journal at A');
    check(t?.kind === 'own-prompt', 'kind own-prompt');
  }

  scen(33, 'Your Macs: cancel from A interrupts the turn on D (Esc)');
  {
    const id = await ownOut('long job');
    await until(async () => (await state('d')).inbox.find((i) => i.senderTaskId === id)?.state === 'working', 'D working', { ticks: ['a'] });
    await api('a', 'POST', `outbox/${id}/cancel`, {});
    const f = await outFinal(id, 'A canceled');
    check(f?.state === 'canceled', 'A Canceled', f?.state);
    check((await live('d')).interrupts.includes(SID_D), 'Esc sent on D');
    check((await state('d')).inbox.find((i) => i.senderTaskId === id)?.state === 'canceled', 'D canceled');
  }

  scen(34, 'Your Macs: a prompt older than 10 minutes is refused; revoke from A drops the role on D');
  {
    const raw = (await L('a', 'raw-own', { to: addr('d'), sid: SID_D, text: 'old', ageMs: 11 * 60 * 1000 })).json.result;
    check(raw?.kind === 'error' && raw.json?.error === 'own-off', 'stale sentAt → own-off', raw);
    const rv = await api('a', 'POST', `own/${(await peerOf('a', 'd')).peerId}/revoke`, {});
    check(rv.status === 200 && rv.json.revoked === true, 'revoke', rv.json);
    check((await peerOf('d', 'a')).role === 'own' ? false : true, 'role dropped on D');
    const f = await outFinal(await ownOut('after revoke'), 'refused after revoke');
    check(f?.failReason === 'own-off', 'own-off after revoke', f?.failReason);
    const pa = await peerOf('d', 'a');
    await api('d', 'POST', 'peers/own', { peerId: pa.peerId, keyId: pa.keyId, on: true });
  }

  scen(5, 'D offline → the prompt waits → delivered; 10 minutes → failed, never sent later');
  {
    await stop('d');
    const id = await ownOut('Are you there?');
    await until(async () => (await outTask('a', id)).state === 'waiting-for-peer', 'A waits for D', { ticks: ['a'] });
    await start('d');
    check(!!await working('d', id, 'delivered after D returns'), 'D works on it');
    await L('d', 'reply', { sid: SID_D, text: 'here' });
    await L('d', 'stop', { sid: SID_D });
    check((await outFinal(id, 'answer'))?.answer?.text === 'here', 'answer back');
    await stop('d');
    const id2 = await ownOut('Later?');
    await until(async () => (await outTask('a', id2)).state === 'waiting-for-peer', 'waits again', { ticks: ['a'] });
    await advance(10 * 60 * 1000 + 1000);
    const f = await until(async () => { const t = await outTask('a', id2); return t.state === 'failed' ? t : null; }, '10 min → failed', { ticks: ['a'] });
    check(f?.failReason === 'unreachable', 'the reason is unreachable', f?.failReason);
    await start('d');
    await L('a', 'tick');
    check(!(await state('d')).inbox.some((t) => t.quote === 'Later?'), 'nothing arrives later');
  }

  // A raw copy of the last A→D prompt for scenarios 7–9.
  const peerAD = await peerOf('a', 'd');
  const again = await ownOut('Replay me');
  await until(() => SERVE['a>d'].last?.path.includes('message:send'), 'the prompt went out', { ticks: ['a'] });
  const last = SERVE['a>d'].last;
  const replay = (o = {}) => http(SERVE['a>d'].port, last.method, last.path, o.body ?? last.body, { ...last.headers, ...(o.headers ?? {}) });
  await working('d', again, 'D working');
  await L('d', 'reply', { sid: SID_D, text: 'ok' });
  await L('d', 'stop', { sid: SID_D });
  await outFinal(again, 'answer');

  scen(7, 'Replay of a captured request');
  {
    const before = (await state('d')).inbox.length;
    const r = await replay();
    check(r.status === 401, 'replay → 401', r.status);
    check((await state('d')).inbox.length === before, 'no new task');
  }

  scen(8, 'Bad signature / digest / authority');
  {
    const body = Buffer.from(last.body.toString('utf8').replace('Replay me', 'Replay us'));
    const d = await replay({ body });
    check(d.status === 401, 'changed body (digest) → 401', [d.status, d.text]);
    const o = await replay({ headers: { host: 'other.example.ts.net:8443' } });
    check(o.status === 401 || o.status === 403, 'other @authority → refused', [o.status, o.text]);
    check((await replay({ headers: { signature: 'mo=:AAAA:' } })).status === 401, 'broken signature → 401');
  }

  scen(9, 'No pair (another person\'s B, unknown at D): empty refusal for protocol 1, signed not-paired for protocol 2');
  {
    await start('b');
    const before = (await state('d')).inbox.length;
    const fromB = (headers) => http(SERVE['b>d'].port, last.method, last.path, last.body, headers);
    // Older senders omit the two protocol headers. They are outside the signed request components.
    const legacy = { ...last.headers };
    delete legacy['modularos-protocol'];
    delete legacy['modularos-protocol-min'];
    const old = await fromB(legacy);
    check(old.status === 403 && old.text === '' && old.headers.signature === undefined && old.headers['signature-input'] === undefined,
      'protocol 1: empty unsigned 403', [old.status, old.text]);
    const r = await fromB({ ...last.headers, 'modularos-protocol': '2' });
    check(r.status === 403 && isDeepStrictEqual(r.json, { error: 'not-paired' }), 'protocol 2: 403 not-paired', [r.status, r.text]);
    const { parseSignatureHeaders, verifyResponse } = createRequire(import.meta.url)(join(tmp, 'signature.cjs'));
    const nonce = parseSignatureHeaders(last.headers['signature-input'], last.headers.signature)?.params.nonce;
    const after = await state('d');
    check(typeof nonce === 'string' && nonce.length > 0 && r.status === 403 && verifyResponse({
      signatureInput: r.headers['signature-input'], signature: r.headers.signature, contentDigest: r.headers['content-digest'],
    }, r.status, Buffer.from(r.text), peerAD.key, nonce, after.now), 'protocol 2: refusal signed by D for the request nonce');
    check(after.inbox.length === before, 'neither request entered the inbox');
  }

  if (!OTHER_BUILD) {
  scen(83, 'Another person: B can neither pair nor ask; a question between people from a paired Mac (a 2.x build) is refused too');
  {
    const inv = await api('b', 'POST', 'peers/invite', { address: addr('d'), displayName: 'D' });
    check(!(await state('d')).peers.some((p) => p.login === 'b@example.test'), 'D records no invite of B', inv.json);
    const q = (await L('a', 'raw-question', { to: addr('d'), quote: 'Lunch?' })).json.result;
    check(q?.status === 403 && q.verified && q.json?.error === 'not-accepting', 'a question → 403 not-accepting', q);
    check(!(await state('d')).inbox.some((t) => t.kind !== 'own-prompt'), 'nothing created on D');
  }
  }

  await stop('b');

  scen(19, 'Without the flag (real dockd bundle): entrance closed, /api/multiplayer/* 404');
  {
    const { DOCKD_BUILD } = await import(pathToFileURL(join(root, 'esbuild.config.mjs')).href);
    const { build: esb } = await import('esbuild');
    const dockd = join(tmp, 'dockd.cjs');
    await esb({ ...DOCKD_BUILD, outfile: dockd, logLevel: 'error' });
    const dir = join(tmp, 'dockd');
    mkdirSync(join(dir, 'codex'), { recursive: true });
    writeFileSync(join(dir, 'settings.json'), JSON.stringify({ version: 1, bins: { claude: null } }));
    const child = spawn(process.execPath, [dockd, 'run'], {
      env: { PATH: process.env.PATH, HOME: dir, MC_DOCK_DIR: dir, CODEX_HOME: join(dir, 'codex'), MC_DOCK_PORT: String(DOCKD.main), MC_DOCK_REMOTE_PORT: String(DOCKD.remote),
        MC_DOCK_PEER_PORT: String(DOCKD.peer), MC_DOCK_SUPERVISOR: 'stdin', MC_DOCK_NOTIFY: '0', MC_DOCK_OFFLINE: '1', LANG: 'en_US.UTF-8' },
      stdio: ['pipe', 'ignore', 'ignore'] });
    const exited = new Promise((r) => child.on('exit', r));
    try {
      const h = await until(async () => (await http(DOCKD.main, 'GET', '/api/health')).json?.mode === 'daemon', 'dockd health', { tries: 200 });
      if (h) {
        check(!(await portOpen(DOCKD.peer)), `peer port ${DOCKD.peer} closed`);
        for (const p of ['status', 'peers', 'outbox']) check((await http(DOCKD.main, 'GET', `/api/multiplayer/${p}`)).status === 404, `${p} → 404`);
        check((await http(DOCKD.main, 'POST', '/api/multiplayer/own/preview', {})).status === 404, 'POST → 404');
      }
    } finally {
      try { child.stdin.end(); } catch { /* closed */ }
      const code = await Promise.race([exited, sleep(4000).then(() => 'timeout')]);
      if (code === 'timeout') { process.kill(child.pid, 'SIGKILL'); await exited; }
    }
  }
  scen(59, 'Your Macs: a prompt D\'s terminal takes late is typed (working, answer back); one it never confirms reads not-confirmed at A, sent once; nothing sent reads agent-unavailable; a stop and a restart inside the second look never type it again');
  {
    if (!procs.has('d')) await start('d');
    const inD = async (id) => (await state('d')).inbox.find((i) => i.senderTaskId === id);
    const typedD = async (text) => (await state('d')).sends.filter((x) => x.result.outcome !== 'refused' && x.text.includes(text)).length;
    const handed = (id, label) => until(async () => { const x = await inD(id); return x?.state === 'allowed' && x.handedOffAt ? x : null; }, label, { ticks: ['a'], tries: 100 });

    // Typed late: the hook stays silent, the prompt lands in the transcript 100 ms after the send.
    await L('d', 'typing', { confirm: false, typing: 100 });
    const late = await ownOut('Late terminal: count the tests.');
    const lt = await until(async () => { const x = await inD(late); return x?.state === 'working' ? x : null; }, 'D working after the second look', { ticks: ['a'], tries: 100 });
    check(!!lt?.handedOffAt, 'late: handed off');
    await L('d', 'reply', { sid: SID_D, text: '412 passed (late).' });
    await L('d', 'stop', { sid: SID_D });
    const lf = await outFinal(late, 'late: answer at A');
    check(lf?.state === 'answered' && lf.answer?.text === '412 passed (late).', 'late: A reads the answer', lf && [lf.state, lf.failReason]);
    check(await typedD('Late terminal') === 1, 'late: typed once');

    // Never confirmed: no hook, nothing in the transcript (the text may sit in the editor).
    await L('d', 'typing', { confirm: false, typing: 'never' });
    const never = await ownOut('Silent terminal: deploy the worker.');
    const nf = await outFinal(never, 'never: final at A');
    check(nf?.state === 'failed' && nf.failReason === 'not-confirmed', 'never: A reads not-confirmed', nf && [nf.state, nf.failReason]);
    const ni = await inD(never);
    check(ni?.state === 'failed' && ni.reason === 'not-confirmed' && !!ni.handedOffAt, 'never: D failed not-confirmed after the hand-off', ni && [ni.state, ni.reason]);
    check(await typedD('Silent terminal') === 1, 'never: sent once, never again');

    // Nothing went out: a refusal that is not "busy" fails at once and types nothing.
    await L('d', 'typing', { confirm: true });
    await L('d', 'refuse', { reasons: ['not-foreground'] });
    const none = await ownOut('Refused terminal: run the linter.');
    const ff = await outFinal(none, 'refused: final at A');
    check(ff?.state === 'failed' && ff.failReason === 'agent-unavailable', 'refused: A reads agent-unavailable', ff && [ff.state, ff.failReason]);
    check(await typedD('Refused terminal') === 0 && !(await inD(none))?.handedOffAt, 'refused: nothing typed, never handed off');

    // A stop from A inside the second look: the prompt may be in the terminal, so Esc goes there; the look that
    // follows changes nothing and nothing is sent again.
    await L('d', 'typing', { confirm: false, typing: 'never', hold: true });
    const held = await ownOut('Held terminal: migrate the database.');
    await handed(held, 'held: D handed off, waiting for the second look');
    const esc = (await live('d')).interrupts.length;
    check((await api('a', 'POST', `outbox/${held}/cancel`, {})).status === 200, 'held: A cancels');
    const hf = await outFinal(held, 'held: final at A');
    check(hf?.state === 'canceled' && hf.stop !== 'queue-canceled', 'held: A reads canceled, never "nothing was typed"', hf && [hf.state, hf.stop]);
    check((await live('d')).interrupts.length === esc + 1, 'held: Esc sent on D');
    await L('d', 'typing', { confirm: false, typing: 'never', hold: false });
    await sleep(400);
    const hi = await inD(held);
    check(hi?.state !== 'working' && hi?.reason !== 'not-confirmed' && await typedD('Held terminal') === 1, 'held: the second look changes nothing, sent once', hi && [hi.state, hi.reason]);

    // A restart of D inside the second look: after it the task fails not-confirmed and nothing is typed again.
    await L('d', 'typing', { confirm: false, typing: 'never', hold: true });
    const rs = await ownOut('Restart terminal: rebuild the index.');
    await handed(rs, 'restart: D handed off, waiting for the second look');
    await sleep(300);
    await stop('d');
    await start('d');
    const ri = await until(async () => { const x = await inD(rs); return x && x.state !== 'allowed' ? x : null; }, 'restart: D after the restart', { tries: 100 });
    check(ri?.state === 'failed' && ri.reason === 'not-confirmed', 'restart: D failed not-confirmed', ri && [ri.state, ri.reason]);
    check((await state('d')).sends.length === 0, 'restart: nothing typed after the restart');
    const rf = await outFinal(rs, 'restart: final at A');
    check(rf?.state === 'failed' && rf.failReason === 'not-confirmed', 'restart: A reads not-confirmed', rf && [rf.state, rf.failReason]);
    await stop('d');
  }
}

/** A fresh private JWK, held only in this process's memory (the app keeps it in the keychain). */
function appKey() {
  const j = generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ format: 'jwk' });
  return { kty: j.kty, crv: j.crv, x: j.x, y: j.y, d: j.d };
}

/** Every file under `dir` (recursively), as raw bytes. */
function filesUnder(dir) {
  const out = [];
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    const st = statSync(p);
    if (st.isDirectory()) out.push(...filesUnder(p));
    else if (st.isFile()) out.push({ p, bytes: readFileSync(p) });
  }
  return out;
}

/** Files under `dir` that contain the private part `d`, as base64url text or as raw bytes. */
function filesWithKey(dir, jwk) {
  const raw = Buffer.from(jwk.d, 'base64url');
  return filesUnder(dir).filter((f) => f.bytes.includes(Buffer.from(jwk.d, 'utf8')) || f.bytes.includes(raw)).map((f) => f.p);
}

async function keyScenarios() {
  const SID_E = 'ffffffff-6666-4666-8666-666666666666';
  const k1 = appKey();
  scen(37, 'Key from the app: E gets its key as a frame, pairs with A, answers a prompt; no identity.json, the key never on disk');
  {
    await start('e', { keyPolicy: 'supervisor-only', appJwk: k1 });
    await L('e', 'session', { sid: SID_E, name: 'api' });
    const se = await state('e');
    check(se.keyFromApp === true && se.gate === 'listening', 'E enabled with the key from the frame', [se.keyFromApp, se.gate]);
    await pair('a', 'e');
    const pa = await peerOf('a', 'e');
    check(pa?.state === 'active' && pa.keyId === se.keyId, 'A pinned the key given by the app', pa?.state);
    await letSend('e', 'a');
    const id = await own('e', SID_E, 'Key from the app?');
    await working('e', id, 'E working');
    await L('e', 'reply', { sid: SID_E, text: 'Signed with the app key.' });
    await L('e', 'stop', { sid: SID_E });
    const t = await outFinal(id, 'A answered by E');
    check(t?.answer?.text === 'Signed with the app key.', 'answer from E', t?.answer);
    const files = readdirSync(join(tmp, 'e', 'multiplayer'));
    check(!files.includes('identity.json'), 'no identity.json in E', files);
    check(filesWithKey(join(tmp, 'e'), k1).length === 0, 'the private key is in no file of E', filesWithKey(join(tmp, 'e'), k1));
    const wire = Buffer.concat([...SERVE['a>e'].captured, ...SERVE['e>a'].captured]);
    check(!wire.includes(Buffer.from(k1.d, 'utf8')) && !wire.includes(Buffer.from(k1.d, 'base64url')), 'the private key never on the wire');
  }

  scen(38, 'Key change from the app: E restarts with a new key, A sees key-changed, confirm-key restores the flow');
  {
    await stop('e');
    const k2 = appKey();
    await start('e', { keyPolicy: 'supervisor-only', appJwk: k2 });
    const se = await state('e');
    const pe = await peerOf('e', 'a');
    // E's files were sealed by the old key: the pair is shown, not trusted, until E's human compares A's code again.
    const shown = (await api('e', 'GET', 'peers')).json.peers.find((p) => p.peerId === pe.peerId);
    check(shown?.state === 'unconfirmed' && pe.untrusted === true, 'old pair under the new key waits for the code comparison', shown?.state);
    const re = await api('e', 'POST', 'peers/confirm', { peerId: pe.peerId, keyId: pe.keyId });
    check(re.status === 200 && re.json.peer.state === 'active', 'E\'s human confirms A\'s code', re.json);
    await L('a', 'session', { sid: SID_A, name: 'planner' });
    const id = await own('a', SID_A, 'From E, new key', 'e');
    const held = await until(async () => { const x = await outTask('e', id); return x.state === 'held' ? x : null; }, 'E→A held', { ticks: ['e'] });
    check(held?.heldReason === 'key-changed', 'A refuses the new key until a human confirms', held?.heldReason);
    const kc = await until(async () => { const p = await peerOf('a', 'e'); return p.state === 'key-changed' ? p : null; }, 'A sees the offered key', { ticks: ['e'], step: 6000 });
    check(kc?.candidateKeyId === se.keyId, 'the offered key is the new app key', [kc?.candidateKeyId, se.keyId]);
    const conf = kc ? await api('a', 'POST', 'peers/confirm-key', { peerId: kc.peerId, keyId: kc.candidateKeyId }) : null;
    check(conf?.status === 200 && conf.json.peer.state === 'active', 'confirm-key', conf?.json);
    await letSend('a', 'e');
    await until(async () => (await state('a')).inbox.some((t) => t.senderTaskId === id), 'E→A flows again', { ticks: ['e'], step: 30000 });
    check(!readdirSync(join(tmp, 'e', 'multiplayer')).includes('identity.json'), 'still no identity.json in E');
    check(filesWithKey(join(tmp, 'e'), k1).length === 0 && filesWithKey(join(tmp, 'e'), k2).length === 0, 'neither key is in a file of E');
    await stop('e');
  }
}

async function sealScenarios() {
  const SID_F = '99999999-7777-4777-8777-777777777777';
  const kf = appKey();
  const dirF = join(tmp, 'f', 'multiplayer');
  const readJson = (name) => JSON.parse(readFileSync(join(dirF, name), 'utf8'));
  const ownToF = (text) => own('f', SID_F, text);
  let sealedPeers = null, sealedConfig = null;

  scen(39, 'Sealed role: F (key from the app) takes the role and the switch only from the app process (403 app-only for another human); then A\'s prompt runs on F and answers, also across a restart of F');
  {
    await start('f', { keyPolicy: 'supervisor-only', appJwk: kf });
    await L('f', 'session', { sid: SID_F, name: 'api' });
    check((await state('f')).keyFromApp === true, 'F enabled with the key from the frame');
    await pair('a', 'f');
    const pa = await peerOf('f', 'a');
    await L('f', 'who', { pid: 1, kind: 'human' });
    const r1 = await api('f', 'POST', 'peers/own', { peerId: pa.peerId, keyId: pa.keyId, on: true });
    check(r1.status === 403 && r1.json?.error === 'app-only', 'role from a human outside the app → 403 app-only', r1);
    const r2 = await api('f', 'POST', 'settings', { ownControl: true });
    check(r2.status === 403 && r2.json?.error === 'app-only', 'switch from a human outside the app → 403 app-only', r2);
    await L('f', 'who', { pid: 1, kind: 'human', supervisor: true });
    const g = await api('f', 'POST', 'peers/own', { peerId: pa.peerId, keyId: pa.keyId, on: true });
    check(g.status === 200 && g.json.peer.role === 'own', 'role from the app process', g.json);
    const s = await api('f', 'POST', 'settings', { ownControl: true });
    check(s.status === 200 && s.json.settings.ownControl === true, 'switch from the app process', s.json);
    await L('f', 'who', { pid: 1, kind: 'human' });
    const onDisk = await until(async () => { try { return readJson('peers.json').peers.find((p) => p.peerId === pa.peerId)?.ownGrant?.v === 1
      && readJson('config.json').ownControlSeal?.v === 1; } catch { return false; } }, 'seals written', { tries: 50, wait: 50 });
    check(onDisk, 'role and switch carry seals on disk');
    sealedPeers = readFileSync(join(dirF, 'peers.json'));
    sealedConfig = readFileSync(join(dirF, 'config.json'));
    const id = await ownToF('Run the unit tests on F.');
    await until(async () => (await state('f')).inbox.find((i) => i.senderTaskId === id)?.state === 'working', 'F working without a card', { ticks: ['a'] });
    await L('f', 'reply', { sid: SID_F, text: 'F: 7 passed.' });
    await L('f', 'stop', { sid: SID_F });
    const done = await until(async () => { const t = await outTask('a', id); return ['answered', 'failed', 'canceled', 'declined'].includes(t?.state) ? t : null; },
      'answer from F', { ticks: ['a'], step: 15000 });
    check(done?.answer?.text === 'F: 7 passed.', 'answer back from F', done && [done.state, done.failReason]);
    // An answer F saved and A reads only after F's service restarted (an update in the background): it is sealed by F.
    const id2 = await ownToF('Run the lint on F.');
    await until(async () => (await state('f')).inbox.find((i) => i.senderTaskId === id2)?.state === 'working', 'F working on the second prompt', { ticks: ['a'] });
    // A is away (a closed lid) while F answers, so the first read of the answer comes after F's restart.
    await stop('a');
    await L('f', 'reply', { sid: SID_F, text: 'F: lint clean.' });
    await L('f', 'stop', { sid: SID_F });
    await until(async () => (await state('f')).inbox.find((i) => i.senderTaskId === id2)?.state === 'answered', 'F saved the answer');
    await stop('f');
    await start('f', { keyPolicy: 'supervisor-only', appJwk: kf });
    await start('a');
    const back = await until(async () => { const t = await outTask('a', id2); return ['answered', 'failed', 'canceled', 'declined'].includes(t?.state) ? t : null; },
      'answer from F after its restart', { ticks: ['a'], step: 15000 });
    check(back?.state === 'answered' && back.answer?.text === 'F: lint clean.', 'A reads the answer F saved before its restart', back && [back.state, back.failReason]);
  }

  scen(40, 'A role and a switch written into F\'s files between restarts give nothing (own-off); old sealed files under a new key give nothing either');
  {
    await stop('f');
    const peers = JSON.parse(sealedPeers.toString('utf8'));
    for (const p of peers.peers) if (p.role === 'own') delete p.ownGrant;
    writeFileSync(join(dirF, 'peers.json'), JSON.stringify(peers), { mode: 0o600 });
    const cfg = JSON.parse(sealedConfig.toString('utf8'));
    delete cfg.ownControlSeal;
    writeFileSync(join(dirF, 'config.json'), JSON.stringify(cfg), { mode: 0o600 });
    await start('f', { keyPolicy: 'supervisor-only', appJwk: kf });
    const pa = await peerOf('f', 'a');
    check(pa?.role !== 'own', 'role written by hand is read as a person', pa?.role);
    check((await api('f', 'GET', 'status')).json.ownControl === false, 'switch written by hand is off');
    const raw = (await L('a', 'raw-own', { to: addr('f'), sid: SID_F, text: 'planted role' })).json.result;
    check(raw?.kind === 'error' && raw.json?.error === 'own-off', 'own-prompt refused with own-off', raw);
    check(!(await state('f')).inbox.some((t) => t.quote === 'planted role'), 'nothing created on F');
    await stop('f');
    writeFileSync(join(dirF, 'peers.json'), sealedPeers, { mode: 0o600 });
    writeFileSync(join(dirF, 'config.json'), sealedConfig, { mode: 0o600 });
    await start('f', { keyPolicy: 'supervisor-only', appJwk: appKey() });
    check((await peerOf('f', 'a'))?.role !== 'own', 'old sealed role is dead under a new installation key');
    check((await api('f', 'GET', 'status')).json.ownControl === false, 'old sealed switch is dead under a new installation key');
    await stop('f');
  }
}

let crashed = null;
try {
  await main(); await keyScenarios(); await sealScenarios();
} catch (e) { crashed = e; console.log(`CRASH in scenario ${cur}: ${e?.stack ?? e}`); }
finally {
  for (const name of [...procs.keys()]) await stop(name);
  for (const s of Object.values(SERVE)) if (s && typeof s.close === 'function') await s.close();
  rmSync(tmp, { recursive: true, force: true });
}
console.log('\n── Multiplayer two-instance trial ──');
let fails = 0;
for (const [id, r] of R) {
  fails += r.fail;
  console.log(`${String(id).padStart(2)}  ${r.fail ? 'FAIL' : 'PASS'}  ${r.pass}/${r.pass + r.fail}  ${r.title}${r.fail ? `  (${r.fails.join('; ')})` : ''}`);
}
const ok = !crashed && fails === 0 && R.size === (OTHER_BUILD ? 14 : 15);
console.log(ok ? 'PASS' : 'FAIL');
process.exit(ok ? 0 : 1);
