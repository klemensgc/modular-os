import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { GENERATED, P } from './paths.mjs';

// New files are private to the account (0600, dirs 0700) unless the caller says otherwise.
export function atomicWrite(file, data, mode = 0o600) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const tmp = `${file}.${process.pid}.${crypto.randomBytes(4).toString('hex')}.tmp`;
  try {
    fs.writeFileSync(tmp, data, { mode: 0o600 });
    if (mode !== 0o600) fs.chmodSync(tmp, mode);
    fs.renameSync(tmp, file);
  } catch (e) { fs.rmSync(tmp, { force: true }); throw e; } // a full disk, for instance
}

// Missing file -> fallback. A corrupt file throws: silently dropping e.g.
// exclusions would be worse than stopping.
export function readJson(file, fallback = null) {
  let raw;
  try { raw = fs.readFileSync(file, 'utf8'); } catch (e) { if (e.code === 'ENOENT') return fallback; throw e; }
  try { return JSON.parse(raw); } catch { throw new Error(`corrupt file: ${file}`); }
}

// A text file, empty when there is none or it cannot be read.
export const readText = f => { try { return fs.readFileSync(f, 'utf8'); } catch { return ''; } };
export const writeJson = (file, value) => atomicWrite(file, JSON.stringify(value, null, 2) + '\n');
export const sha256 = s => crypto.createHash('sha256').update(s).digest('hex');
// Test seams (MODULAROS_*) count only when HOME is not the account's own home: in the real home no
// variable can fake a gesture, the clock or the tailnet; in a relocated HOME nothing reaches the real queue.
export const testing = () => path.resolve(os.userInfo().homedir) !== path.resolve(os.homedir());
export const testEnv = k => (testing() ? process.env[k] : undefined);
export const KEEP = 3 * 86400e3; // how long a thing on its way is tried, and waits in the mailbox
export const now = () => (testEnv('MODULAROS_TEST_NOW') ? new Date(testEnv('MODULAROS_TEST_NOW')) : new Date());

// launchd only for the account's own home: a relocated HOME (tests) never reaches the real login
// session, even when a test forgets MODULAROS_ENGINE_NO_LAUNCHD.
export const launchd = (...a) => (process.env.MODULAROS_ENGINE_NO_LAUNCHD === '1' || testing() ? null
  : spawnSync('launchctl', a, { stdio: 'ignore' }).status);
export const domain = () => `gui/${process.getuid()}`;
// The same on Linux, where a test brings a systemctl of its own. The engine first: it takes questions and work.
export const linux = process.platform === 'linux', UNITS = ['modularos-engine', 'modularos-window'];
export function systemd(...a) {
  const own = testEnv('MODULAROS_ENGINE_SYSTEMCTL');
  return own || !(process.env.MODULAROS_ENGINE_NO_LAUNCHD === '1' || testing()) ? spawnSync(own ?? 'systemctl', ['--user', ...a], { stdio: 'ignore' }).status : null;
}

export function living(pid) { try { return Number.isInteger(pid) && process.kill(pid, 0); } catch { return false; } }
// Lines "pid command" of the processes whose command holds this path.
export const running = part => spawnSync('/bin/ps', ['-axwwo', 'pid=,command='], { encoding: 'utf8' }).stdout.split('\n').filter(l => l.includes(part));
// When a process started: a restart gives its number to another program. UTC, so that travelling changes nothing.
export const born = pid => spawnSync('/bin/ps', ['-o', 'lstart=', '-p', String(pid)], { encoding: 'utf8', env: { TZ: 'UTC', LC_ALL: 'C' } }).stdout?.trim() || undefined;
// A process recorded as {"pid":n} in file still runs.
export function alive(file) { try { return living(readJson(file, {}).pid); } catch { return false; } }

// The knowledge base: built in the background now (build.mjs), or a batch of it taken within the hour.
export const building = () => alive(P.listenerState) && readJson(P.build, {}).state === 'building';
export const batchOpen = () => Date.now() - (fs.statSync(P.batchState, { throwIfNoEntry: false })?.mtimeMs ?? 0) < 3600e3;

// Whether the session that started this command has ended. Its shell outlives it, so the shell's parent
// is watched too: a wait nobody reads must not take a question or silence a notification.
export function orphaned() {
  const shell = process.ppid, session = Number(spawnSync('/bin/ps', ['-o', 'ppid=', '-p', String(shell)], { encoding: 'utf8' }).stdout);
  const gone = () => {
    if (process.ppid !== shell) return true;
    try { if (session > 1) process.kill(session, 0); return false; } catch (e) { return e.code === 'ESRCH'; }
  };
  gone.owner = session; // the pid of the conversation
  return gone;
}

// One at a time: false when somebody else has the lock; one left by a killed process lasts ten seconds.
export function locked(fn) {
  if (Date.now() - fs.statSync(P.lock, { throwIfNoEntry: false })?.mtimeMs > 10e3) fs.rmSync(P.lock, { force: true });
  try { fs.writeFileSync(P.lock, '', { flag: 'wx' }); } catch { return false; }
  try { return fn(); } finally { fs.rmSync(P.lock, { force: true }); }
}

// Whether Claude Code or Codex runs this command: the nearest one of the processes above it that is an agent or the app.
// Neither is there: the environment. Never that first: an agent may have opened the app, which then has inherited it.
export function byAgent() {
  const ps = testEnv('MODULAROS_ENGINE_PS') ?? spawnSync('/bin/ps', ['-axwwo', 'pid=,ppid=,command='], { encoding: 'utf8', maxBuffer: 1e8 }).stdout ?? '';
  const all = new Map([...ps.matchAll(/^ *(\d+) +(\d+) +(.*)$/gm)].map(([, pid, up, cmd]) => [pid, { up, cmd: cmd.split(' -')[0] }]));
  for (let p = all.get(String(process.ppid)); p; p = all.get(p.up)) {
    if (/^\/.*\/moduleONE\.app\/Contents\/MacOS\/moduleONE$/.test(p.cmd)) return false;
    if (/(^|\/)(claude|codex)( |$)|\/claude-code\//.test(p.cmd)) return true;
  }
  return Object.keys(process.env).some(k => /^(CLAUDECODE|CLAUDE_CODE_SESSION_ID|CODEX_SANDBOX|CODEX_THREAD_ID)$/.test(k));
}

// Output sink; tests replace io.write. Every command calls out() once (R7 marker first); say() adds a line later.
export const io = { write: s => process.stdout.write(s) };
export const say = s => io.write(s + '\n');
export const fail = m => { throw new Error(m); };
export const out = (...lines) => io.write([GENERATED, ...lines].join('\n') + '\n');

export const trimSlash = p => p.replace(/\/+$/, '') || (p.startsWith('/') ? '/' : p);
export function isUnder(p, root) {
  const a = trimSlash(p), r = trimSlash(root);
  return r === '/' ? a.startsWith('/') : a === r || a.startsWith(r + '/');
}
// macOS also opens every file of the account under this prefix, and realpath keeps it.
const trueName = p => trimSlash(p).replace(/^\/system\/volumes\/data(?=\/|$)/i, '') || '/';
// The path of something that exists, spelled as on disk; null when there is none.
export const real = p => { try { return trueName(fs.realpathSync.native(p)); } catch { return null; } };
// Comparable form of a path: resolved, symlinks followed as far as the path exists, letters in one
// form (a disk may hold "o" and its accent apart), lower case on macOS (APFS ignores case by default).
export function canon(p) {
  let head = path.resolve(p), tail = '';
  for (;;) {
    const r = real(head), up = path.dirname(head);
    if (r || up === head) { head = r ?? head; break; }
    tail = path.join(path.basename(head), tail); head = up;
  }
  const c = trueName(tail ? path.join(head, tail) : head);
  return (process.platform === 'darwin' ? c.toLowerCase() : c).normalize('NFC');
}
export const canonMemo = () => { const m = new Map(); return p => (m.has(p) ? m.get(p) : m.set(p, canon(p)).get(p)); };
// Cut to at most n UTF-16 units without splitting a surrogate pair.
export const cut = (s, n) => { const t = s.slice(0, n); return /[\uD800-\uDBFF]$/.test(t) ? t.slice(0, -1) : t; };
// Text from another person cannot close or open a marker (<<<QUESTION ... QUESTION>>>).
export const unmark = s => s.replace(/<<<|>>>/g, m => m.split('').join(' '));
// The text inside such a file (listener.mjs frame).
export const framed = file => readText(file).split('\n').slice(2, -2).join('\n');
// One short line without control or direction characters.
export const line = s => cut(String(s ?? '').replace(/[\p{Cc}\p{Zl}\p{Zp}\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/gu, ' ').replace(/ +/g, ' ').trim(), 200);
// A name from another Mac: one line that cannot hold a marker.
export const tidy = (s, n) => cut(line(String(s ?? '').replace(/[<>]/g, ' ')), n).trim();
export const expandHome = p => (p === '~' ? P.user : p.startsWith('~/') ? path.join(P.user, p.slice(2)) : p);
export const tildify = p => (isUnder(p, P.user) ? '~' + trimSlash(p).slice(trimSlash(P.user).length) : p);
