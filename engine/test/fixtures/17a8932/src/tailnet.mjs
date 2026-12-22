// The only module that calls tailscale (or reads MODULAROS_C_FAKE_TAILSCALE), plus the queue's
// file layout, the helper launch and the HTTP client. Platform assumptions (unmeasured, FAKTY 5):
// binary order, status/whois field names, "shared" = ShareeNode (status) or Sharer (whois).
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { P, PORT } from './paths.mjs';
import { readJson, writeJson, sha256, testEnv } from './util.mjs';

const BINS = [['/usr/local/bin/tailscale'], ['/opt/homebrew/bin/tailscale'], ['tailscale'], ['/Applications/Tailscale.app/Contents/MacOS/Tailscale', { TAILSCALE_BE_CLI: '1' }]];
function ts(args) {
  for (const [bin, env] of BINS) {
    if (bin.startsWith('/') && !fs.existsSync(bin)) continue;
    const r = spawnSync(bin, args, { encoding: 'utf8', timeout: 5000, env: { ...process.env, ...env }, stdio: ['ignore', 'pipe', 'ignore'] });
    if (r.error?.code === 'ENOENT') continue;
    try { return r.status === 0 ? JSON.parse(r.stdout) : null; } catch { return null; }
  }
  return null;
}
const fake = () => (testEnv('MODULAROS_C_FAKE_TAILSCALE') ? readJson(testEnv('MODULAROS_C_FAKE_TAILSCALE'), {}) : null);
// Names come from the tailnet and end up in files and windows: one line, no markers, short.
const clean = s => String(s ?? '').replace(/[\x00-\x1f\x7f<>]/g, ' ').slice(0, 64);
const v4 = ips => (ips ?? []).map(a => a.split('/')[0]).find(a => /^\d+\.\d+\.\d+\.\d+$/.test(a)) ?? null;
const node = (n, u = {}) => ({
  id: String(n.StableID ?? n.ID ?? ''), ip: v4(n.TailscaleIPs ?? n.Addresses), login: clean(u.LoginName), name: clean(u.DisplayName),
  device: clean(n.HostName ?? n.Hostinfo?.Hostname ?? n.ComputedName), tags: n.Tags ?? [], shared: !!(n.ShareeNode || n.Sharer),
  online: !!n.Online, port: PORT,
});
const withDefaults = n => ({ port: PORT, tags: [], shared: false, online: true, ...n, login: clean(n.login), name: clean(n.name), device: clean(n.device) });

export function status() {
  const f = fake();
  if (f) return { self: f.self ? withDefaults(f.self) : null, peers: (f.peers ?? []).map(withDefaults) };
  const s = ts(['status', '--json']);
  if (!s?.Self) return { self: null, peers: [] };
  const n = x => node(x, s.User?.[x.UserID]);
  return { self: n(s.Self), peers: Object.values(s.Peer ?? {}).map(n) };
}

// A node we deal with: a person's device in this tailnet, not tagged, not shared in.
export const trusted = n => !!n && !n.tags?.length && !n.shared;
export const selfInfo = () => status().self;
export const peers = () => status().peers.filter(trusted);
export const inTailnet = id => peers().some(p => p.id === id);
// whois blocks while tailscale runs: one call per address per 10 s, whatever the sender sends.
const seen = new Map();
export function whois(ip) {
  const f = fake();
  if (!f) {
    const c = seen.get(ip);
    if (c && Date.now() - c[0] < 10e3) return c[1];
    const w = ts(['whois', '--json', ip]), n = w?.Node ? node(w.Node, w.UserProfile) : null;
    if (seen.size > 1000) seen.clear();
    seen.set(ip, [Date.now(), n]);
    return n;
  }
  const id = f.whois?.[ip], n = id && [f.self, ...(f.peers ?? [])].find(p => p?.id === id);
  return n ? withDefaults(n) : null;
}
export const port = () => Number(testEnv('MODULAROS_C_PORT')) || PORT;

// Queue: queue/<id>.json items and the helper's gesture files (formats: test/helpers/fake-helper.mjs).
export const ID_RE = /^[0-9a-f]{12}$/;
export const newId = () => crypto.randomBytes(6).toString('hex');
const checkId = id => { if (!ID_RE.test(String(id))) throw new Error('invalid id'); return id; };
export const itemFile = id => path.join(P.queue, `${checkId(id)}.json`);
export const readItem = id => readJson(itemFile(id), null);
export const writeItem = item => writeJson(itemFile(item.id), item);
// A corrupt item file is skipped, so it cannot stop every other delivery.
export const listItems = () => (fs.existsSync(P.queue) ? fs.readdirSync(P.queue) : [])
  .filter(f => /^[0-9a-f]{12}\.json$/.test(f)).flatMap(f => { try { return [readJson(path.join(P.queue, f), null)].filter(Boolean); } catch { return []; } })
  .sort((a, b) => String(a.createdAt).localeCompare(String(b.createdAt)) || a.id.localeCompare(b.id));
export const GESTURES = ['send', 'reply', 'open', 'later', 'accept'];
export function gestureFile(kind, id) {
  if (!GESTURES.includes(kind)) throw new Error(`unknown gesture: ${kind}`);
  return path.join(P.queue, kind === 'reply' ? `reply-${checkId(id)}.txt` : `${checkId(id)}.${kind}`);
}

// Starts the helper detached with the mode and id only (R5; manage has no id). false when there is none.
export function runHelper(mode, id) {
  if (!['notify', 'info', 'manage'].includes(mode)) throw new Error(`unknown helper mode: ${mode}`);
  const a = mode === 'manage' ? [mode] : [mode, checkId(id)];
  const exe = testEnv('MODULAROS_C_HELPER'), app = path.join(P.program, 'Helper.app');
  if (!fs.existsSync(exe || app)) return false;
  const [cmd, args] = exe ? [exe, a] : ['/usr/bin/open', ['-n', '-a', app, '--args', ...a]];
  try { spawn(cmd, args, { detached: true, stdio: 'ignore' }).on('error', () => {}).unref(); return true; } catch { return false; }
}

// What the person approved; the listener sends only an item that still has it. Retry in a
// notification: the helper computes the same value and writes it into <id>.send. Each field is hashed
// alone, so no field can bleed into the next. Attachments are bound by their sha256 at draft time.
export function digest(it) {
  const t = it.to ?? {};
  const f = [it.kind, it.re, t.node, t.login, t.name, t.device, it.text, (it.attachments ?? []).join('\n'), (it.attachmentSums ?? []).join('\n')];
  return sha256(f.map(x => sha256(String(x ?? ''))).join('\n'));
}

// Resolves {status, json|null}, or null on any network error or after timeoutMs
// (plus 1 s per 100 KB of body, so a 10 MB attachment has time on a slow link).
// body: undefined/null (none), a Buffer (sent raw as a zip) or a value sent as JSON.
export function httpJson(peer, method, urlPath, body, timeoutMs = 5000) {
  return new Promise(resolve => {
    const raw = body == null ? null : Buffer.isBuffer(body) ? body : Buffer.from(JSON.stringify(body));
    const headers = raw ? { 'content-type': Buffer.isBuffer(body) ? 'application/zip' : 'application/json', 'content-length': raw.length } : {};
    const done = v => { clearTimeout(timer); resolve(v); };
    const req = http.request({ host: peer.ip, port: peer.port ?? PORT, method, path: urlPath, headers, agent: false }, res => {
      const chunks = [];
      let n = 0;
      res.on('data', c => { n += c.length; if (n > 65536) req.destroy(); else chunks.push(c); });
      res.on('end', () => {
        let json = null;
        try { json = JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch {}
        done({ status: res.statusCode, json });
      });
      res.on('error', () => done(null));
      res.on('close', () => done(null));
    });
    const timer = setTimeout(() => req.destroy(), timeoutMs + (raw?.length ?? 0) / 100);
    req.on('error', () => done(null));
    req.end(raw ?? undefined);
  });
}
