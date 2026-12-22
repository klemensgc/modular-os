import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { GENERATED, P } from './paths.mjs';

// New files are private to the account (0600, dirs 0700); callers restore other modes.
export function atomicWrite(file, data) {
  fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
  const tmp = `${file}.${process.pid}.${crypto.randomBytes(4).toString('hex')}.tmp`;
  fs.writeFileSync(tmp, data, { mode: 0o600 });
  fs.renameSync(tmp, file);
}

// Missing file -> fallback. A corrupt file throws: silently dropping e.g.
// exclusions would be worse than stopping.
export function readJson(file, fallback = null) {
  let raw;
  try { raw = fs.readFileSync(file, 'utf8'); } catch (e) { if (e.code === 'ENOENT') return fallback; throw e; }
  try { return JSON.parse(raw); } catch { throw new Error(`corrupt file: ${file}`); }
}

export const writeJson = (file, value) => atomicWrite(file, JSON.stringify(value, null, 2) + '\n');
export const sha256 = s => crypto.createHash('sha256').update(s).digest('hex');
// Test seams (MODULAROS_*) count only when HOME is not the account's own home: in the real home no
// variable can fake a gesture, the clock or the tailnet; in a relocated HOME nothing reaches the real queue.
export const testing = () => os.userInfo().homedir !== os.homedir();
export const testEnv = k => (testing() ? process.env[k] : undefined);
export const now = () => (testEnv('MODULAROS_TEST_NOW') ? new Date(testEnv('MODULAROS_TEST_NOW')) : new Date());

// A process recorded as {"pid":n} in file still runs.
export function alive(file) {
  try { const { pid } = readJson(file, {}); return Number.isInteger(pid) && process.kill(pid, 0); } catch { return false; }
}

// Whether the session that started this command has ended. Its shell outlives it, so the shell's parent
// is watched too: a wait nobody reads must not take a question or silence a notification.
export function orphaned() {
  const shell = process.ppid, session = Number(spawnSync('/bin/ps', ['-o', 'ppid=', '-p', String(shell)], { encoding: 'utf8' }).stdout);
  return () => {
    if (process.ppid !== shell) return true;
    try { if (session > 1) process.kill(session, 0); return false; } catch (e) { return e.code === 'ESRCH'; }
  };
}

// Output sink; tests replace io.write. Every command calls out() once (R7 marker first).
export const io = { write: s => process.stdout.write(s) };
export const out = (...lines) => io.write([GENERATED, ...lines].join('\n') + '\n');

export const trimSlash = p => p.replace(/\/+$/, '') || (p.startsWith('/') ? '/' : p);
export function isUnder(p, root) {
  const a = trimSlash(p), r = trimSlash(root);
  return r === '/' ? a.startsWith('/') : a === r || a.startsWith(r + '/');
}
// Comparable form of a path: resolved, symlinks followed as far as the path exists,
// lower case on macOS (APFS ignores case by default).
export function canon(p) {
  let head = path.resolve(p), tail = '';
  for (;;) {
    try { head = fs.realpathSync(head); break; } catch {
      const up = path.dirname(head);
      if (up === head) break;
      tail = path.join(path.basename(head), tail); head = up;
    }
  }
  const c = trimSlash(tail ? path.join(head, tail) : head);
  return process.platform === 'darwin' ? c.toLowerCase() : c;
}
export const canonMemo = () => { const m = new Map(); return p => (m.has(p) ? m.get(p) : m.set(p, canon(p)).get(p)); };
// Cut to at most n UTF-16 units without splitting a surrogate pair.
export const cut = (s, n) => { const t = s.slice(0, n); return /[\uD800-\uDBFF]$/.test(t) ? t.slice(0, -1) : t; };
export const expandHome = p => (p === '~' ? P.user : p.startsWith('~/') ? path.join(P.user, p.slice(2)) : p);
export const tildify = p => (isUnder(p, P.user) ? '~' + trimSlash(p).slice(trimSlash(P.user).length) : p);
