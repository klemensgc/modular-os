#!/usr/bin/env node
// The team's mailbox, for one computer in the tailnet that is always on (Linux or macOS, Node 20+). It keeps sealed
// letters for Macs that are away, for three days. It cannot read them: src/mailbox.mjs seals and opens. One file, no
// dependencies, nothing to set up: node box.mjs. The Macs find it by themselves.
//
//   <folder>/<to>/<from>.<name>.json   the sealed head      <folder>/<to>/<from>.<name>.body   a sealed file
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import { execFileSync } from 'node:child_process';

const DIR = process.env.BOX_DIR || path.join(process.env.HOME, 'modularos-mailbox'), PORT = Number(process.env.BOX_PORT) || 48231;
const HOUR = 3600e3, DAY = 24 * HOUR, PER_PAIR = 200, PER_MAC = 1000, UPLOADS = 3, FREE = 2e9;
const NODE = /^[A-Za-z0-9]{1,64}$/, NAME = /^(got-)?(question|answer|opened|closed|file)-[0-9a-f]{12}$/;

const BIN = ['/usr/bin/tailscale', '/usr/local/bin/tailscale', '/opt/homebrew/bin/tailscale', '/Applications/Tailscale.app/Contents/MacOS/Tailscale'];
const ts = (...args) => execFileSync(process.env.BOX_TAILSCALE || BIN.find(f => fs.existsSync(f)) || 'tailscale', args, { encoding: 'utf8', timeout: 5000, env: { ...process.env, TAILSCALE_BE_CLI: '1' }, stdio: ['ignore', 'pipe', 'ignore'] });
// Who calls: only what Tailscale says about the address, never what the caller says. A tagged or shared computer is nobody.
const seen = new Map();
function caller(req) {
  const ip = String(req.socket.remoteAddress).replace(/^::ffff:/, ''), known = seen.get(ip);
  if (known && Date.now() - known.at < (known.id ? 60e3 : 5e3)) return known.id;
  let id = null;
  try { const n = JSON.parse(ts('whois', '--json', ip)).Node; if (!n.Tags?.length && !n.Sharer && NODE.test(n.StableID)) id = n.StableID; } catch {}
  if (seen.size > 1000) seen.clear();
  seen.set(ip, { id, at: Date.now() });
  return id;
}

const names = d => { try { return fs.readdirSync(d); } catch { return []; } };
const age = f => { try { return Date.now() - fs.statSync(f).mtimeMs; } catch { return Infinity; } };
// Receipts stay as long as the sender keeps an undelivered thing.
const old = f => age(f) > (f.includes('.got-') ? 30 : 3) * DAY;
const letters = to => names(path.join(DIR, to)).filter(f => f.endsWith('.json') && !old(path.join(DIR, to, f)));
// The caller is always one of the two: {to} is a letter from the caller, {from} one for the caller.
function place(me, { to, from, name }) {
  const [t, f] = to ? [to, me] : [me, from];
  if (![t, f, name].every(x => typeof x === 'string') || !NODE.test(t) || !NODE.test(f) || !NAME.test(name)) throw 400;
  return { file: path.join(DIR, t, `${f}.${name}`), to: t, name };
}
const remove = p => { for (const x of ['.json', '.body']) fs.rmSync(p.file + x, { force: true }); };
// Room for one more. Everything counts for the Mac that left it, whoever it is for, also half a file: one Mac can take
// neither the place of the others nor the disk.
const coming = []; // files on their way: [from, size]
function room(me, p, size) {
  const mine = names(DIR).flatMap(d => names(path.join(DIR, d)).filter(f => f.startsWith(`${me}.`)).map(f => path.join(DIR, d, f))).filter(f => !f.startsWith(`${p.file}.`));
  const count = to => new Set(mine.filter(f => f.startsWith(to)).map(f => f.split('.').slice(0, -1).join('.'))).size;
  if (count(path.join(DIR, p.to, '/')) >= PER_PAIR || count(DIR) >= PER_MAC) throw 429;
  fs.mkdirSync(path.dirname(p.file), { recursive: true, mode: 0o700 });
  const disk = fs.statfsSync(DIR), kept = mine.reduce((n, f) => n + (fs.statSync(f, { throwIfNoEntry: false })?.size ?? 0), 0) + coming.reduce((n, c) => n + (c[0] === me ? c[1] : 0), 0);
  if (kept + size > (disk.bavail * disk.bsize - FREE) / 2) throw 507;
}
const temp = p => `${p.file}.${crypto.randomBytes(6).toString('hex')}.tmp`;

async function store(me, p, req, res) {
  const size = Number(req.headers['content-length']), tmp = temp(p), entry = [me, size];
  if (!(size >= 0)) throw 400;
  if (coming.filter(c => c[0] === me).length >= UPLOADS) throw 429;
  room(me, p, size);
  coming.push(entry);
  try {
    if (req.headers.expect) res.writeContinue();
    await pipeline(req, fs.createWriteStream(tmp, { flags: 'wx', mode: 0o600 }));
    fs.renameSync(tmp, `${p.file}.body`);
  } finally { fs.rmSync(tmp, { force: true }); coming.splice(coming.indexOf(entry), 1); }
}

// The oldest first, but in turns, so that nobody's many letters hide the ones of others: a Mac reads at most 64 KB.
function list(me) {
  const turn = {};
  return letters(me).map(f => ({ f, age: age(path.join(DIR, me, f)) })).sort((a, b) => b.age - a.age)
    .map(l => ({ ...l, turn: turn[l.f.split('.')[0]] = (turn[l.f.split('.')[0]] ?? 0) + 1 })).sort((a, b) => a.turn - b.turn).slice(0, 500).map(l => l.f.slice(0, -5));
}

const routes = {
  'GET /v1/hello': () => ({ program: 'modularos-box', v: 1 }),
  'GET /v1/letters': me => ({ letters: list(me) }),
  // With a head: keep it. Without: is it there, and what is it.
  'POST /v1/letter': (me, j) => {
    const p = place(me, j);
    if (j.head === undefined) { if (!fs.existsSync(`${p.file}.json`) || old(`${p.file}.json`)) throw 404; return { head: fs.readFileSync(`${p.file}.json`, 'utf8') }; }
    if (!j.to || typeof j.head !== 'string') throw 400;
    room(me, p, j.head.length);
    const tmp = temp(p);
    fs.writeFileSync(tmp, j.head, { mode: 0o600 });
    fs.renameSync(tmp, `${p.file}.json`);
    return {};
  },
  'POST /v1/drop': (me, j) => { remove(place(me, j)); return {}; },
};

async function handle(req, res) {
  const end = (code, j = {}) => { const b = JSON.stringify(j); res.writeHead(code, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(b), connection: 'close' }); res.end(b); };
  try {
    const url = new URL(req.url, 'http://x'), route = `${req.method} ${url.pathname}`, q = Object.fromEntries(url.searchParams), me = !req.headers.origin && caller(req); // a web page opened on a Mac is not that Mac
    if (!me) return end(403);
    if (route === 'POST /v1/body') { await store(me, place(me, q), req, res); return end(200); }
    if (route === 'GET /v1/body') {
      const f = `${place(me, q).file}.body`;
      if (!fs.existsSync(f)) return end(404);
      res.writeHead(200, { 'content-length': fs.statSync(f).size, connection: 'close' });
      return await pipeline(fs.createReadStream(f), res);
    }
    if (!Object.hasOwn(routes, route)) return end(404);
    let s = '';
    if (req.method === 'POST') for await (const c of req) if ((s += c).length > 62e3) return end(413); // a Mac reads at most 64 KB
    end(200, routes[route](me, s ? JSON.parse(s) : {}));
  } catch (e) { if (res.headersSent) res.destroy(); else end(typeof e === 'number' ? e : e instanceof SyntaxError ? 400 : 500); }
}

// Letters nobody took; what was cut off in the middle: half a file, or one whose head never came.
function sweep() {
  for (const d of names(DIR).filter(n => NODE.test(n)).map(n => path.join(DIR, n))) {
    for (const n of names(d)) {
      const f = path.join(d, n), head = n.endsWith('.body') && f.replace(/body$/, 'json');
      if (head ? !fs.existsSync(head) && age(f) > HOUR : n.endsWith('.json') ? old(f) : age(f) > HOUR) { fs.rmSync(f, { force: true }); if (n.endsWith('.json')) fs.rmSync(f.replace(/json$/, 'body'), { force: true }); }
    }
    try { fs.rmdirSync(d); } catch {} // only an empty one goes
  }
}

fs.mkdirSync(DIR, { recursive: true, mode: 0o700 });
sweep();
setInterval(sweep, HOUR);
const ip = ts('ip', '-4').trim().split('\n')[0]; // no Tailscale yet: it ends, and whoever started it tries again
const server = http.createServer(handle).on('checkContinue', handle);
server.requestTimeout = 0; // a big file takes long; silence for a minute ends it
server.maxConnections = 100;
server.setTimeout(60e3, s => s.destroy());
server.listen(PORT, ip, () => console.log(`modularOS mailbox on ${ip}:${PORT}, letters in ${DIR}`));
