// The only module that calls tailscale (or reads MODULAROS_ENGINE_FAKE_TAILSCALE), plus the queue's
// file layout, the helper launch and the HTTP client. Platform assumptions (unmeasured, FAKTY 5):
// binary order, status/whois field names, "shared" = ShareeNode (status; whois keeps it in Hostinfo),
// Sharer (whois), AltSharerUserID or a DNSName outside MagicDNSSuffix (status).
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { P, PORT } from './paths.mjs';
import { readJson, writeJson, sha256, testEnv, tidy, now, living, born } from './util.mjs';

const BINS = [['/usr/local/bin/tailscale'], ['/opt/homebrew/bin/tailscale'], ['tailscale'], ['/Applications/Tailscale.app/Contents/MacOS/Tailscale', { TAILSCALE_BE_CLI: '1' }]];
function ts(args) {
  for (const [bin, env] of BINS) {
    if (bin.startsWith('/') && !fs.existsSync(bin)) continue;
    const r = spawnSync(bin, args, { encoding: 'utf8', timeout: 5000, env: { ...process.env, ...env }, stdio: ['ignore', 'pipe', 'ignore'] });
    if (['ENOENT', 'EACCES'].includes(r.error?.code)) continue; // EACCES: a folder on PATH this account may not read
    try { return r.status === 0 ? JSON.parse(r.stdout) : null; } catch { return null; }
  }
  return undefined; // no such program here
}
const fake = () => (testEnv('MODULAROS_ENGINE_FAKE_TAILSCALE') ? readJson(testEnv('MODULAROS_ENGINE_FAKE_TAILSCALE'), {}) : null);
// Names come from the tailnet and end up in files and windows: one line, no markers, short.
const clean = s => tidy(s, 64);
const v4 = ips => (ips ?? []).map(a => a.split('/')[0]).find(a => /^\d+\.\d+\.\d+\.\d+$/.test(a)) ?? null;
const node = (n, u = {}) => ({
  id: String(n.StableID ?? n.ID ?? ''), ip: v4(n.TailscaleIPs ?? n.Addresses), login: clean(u.LoginName), name: clean(u.DisplayName),
  device: clean(n.HostName ?? n.Hostinfo?.Hostname ?? n.ComputedName), tags: n.Tags ?? [], shared: !!(n.ShareeNode || n.Hostinfo?.ShareeNode || n.Sharer),
  online: !!n.Online, seen: n.LastSeen, os: clean(n.OS ?? n.Hostinfo?.OS), port: PORT, host: clean((n.DNSName ?? n.Name)?.split('.')[0]),
});
const withDefaults = n => itself({ port: PORT, tags: [], shared: false, online: true, ...n, login: clean(n.login), name: clean(n.name), device: clean(n.device) });
// Another system on somebody's account (a server, the mailbox, a shared computer) is never that person: here every
// identity gets its own number and name instead, also this computer's. No account has a space in it. owner, whose: that
// account and its name.
const itself = n => (isMac(n) ? n : { ...n, login: `shared computer ${n.id}`, name: n.host || n.device, device: n.host || n.device, owner: n.login, whose: n.name || n.login });
export const isShared = login => /^shared computer /.test(login);
// Only /delegate asks whose computer it is: work goes between the computers of one account.
export const account = n => n.owner ?? n.login;

export function status() {
  const f = fake();
  if (f) return { tailnet: f.tailnet, network: f.network ?? (f.self ? 'ok' : 'no-tailscale'), self: f.self ? withDefaults(f.self) : null, peers: (f.peers ?? []).map(withDefaults) };
  const s = ts(['status', '--json']);
  // Off or signed out it may still list this Mac, with no peers: then nobody has left the network.
  if (!s?.Self || (s.BackendState && s.BackendState !== 'Running')) return { network: s === undefined ? 'no-tailscale' : s?.BackendState === 'NeedsMachineAuth' ? 'needs-approval' : 'signed-out', self: null, peers: [] };
  // Shared in from another network: its name there ends like that network, or somebody else than its owner shared it.
  const end = `.${s.MagicDNSSuffix ?? ''}`.toLowerCase(), foreign = x => !!x.AltSharerUserID || (end !== '.' && !!x.DNSName && !x.DNSName.toLowerCase().replace(/\.$/, '').endsWith(end));
  const n = x => { const it = itself(node(x, s.User?.[x.UserID])); return { ...it, shared: it.shared || foreign(x) }; };
  return { network: 'ok', tailnet: clean(s.CurrentTailnet?.Name), self: { ...n(s.Self), online: s.Self.Online !== false }, peers: Object.values(s.Peer ?? {}).map(n) };
}

// A node we deal with: a person's device in this tailnet, not tagged, not shared in.
export const trusted = n => !!n && !n.tags?.length && !n.shared;
export const isMac = n => !n.os || /mac/i.test(n.os);
// The Macs of other people, and whether there is not one: true or nothing, for app.json and start --json.
export const theirMacs = st => st.peers.filter(p => trusted(p) && isMac(p) && p.login !== st.self?.login);
export const alone = st => (st.network === 'ok' && st.self && !theirMacs(st).length) || undefined;
export const selfInfo = () => status().self;
export const peers = () => status().peers.filter(trusted);
// whois blocks while tailscale runs: one call per address per 10 s, whatever the sender sends.
const seen = new Map();
export function whois(ip) {
  const f = fake();
  if (!f) {
    const c = seen.get(ip);
    if (c && Date.now() - c[0] < 10e3) return c[1];
    const w = ts(['whois', '--json', ip]), n = w?.Node ? itself(node(w.Node, w.UserProfile)) : null;
    if (seen.size > 1000) seen.clear();
    seen.set(ip, [Date.now(), n]);
    return n;
  }
  const id = f.whois?.[ip], n = id && [f.self, ...(f.peers ?? [])].find(p => p?.id === id);
  return n ? withDefaults(n) : null;
}
export const port = () => Number(testEnv('MODULAROS_ENGINE_PORT')) || PORT;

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
// Questions from other people (inbox/<id>/meta.json); one that does not parse is skipped.
export const questions = () => (fs.existsSync(P.inbox) ? fs.readdirSync(P.inbox) : []).filter(d => ID_RE.test(d))
  .flatMap(d => { try { return [readJson(path.join(P.inbox, d, 'meta.json'), null)].filter(m => m?.from); } catch { return []; } });
// Those that still need an answer: none of ours is on its way.
export function unanswered() {
  const sent = new Set(listItems().filter(i => i.kind === 'answer' && ['approved', 'undelivered', 'delivered'].includes(i.state)).map(i => i.re));
  return questions().filter(m => ['waiting', 'later', 'opened'].includes(m.state) && !sent.has(m.id));
}
// Is an opened question held: true, its conversation lives; false, that one is gone, or a click opened the
// question and no conversation came for it; null, unknown (Codex may hide its process). Only false is taken over.
const births = new Map();
export function holder(m) {
  if (!(m.owner > 1)) return (m.openedAt ? now() - Date.parse(m.openedAt) < 600e3 : m.heldBy) ? null : false;
  return same(m.owner, m.ownerBorn);
}
// Still that process, and not another one that got its number after a restart.
export function same(pid, start) {
  if (!living(pid)) return false;
  if (!(performance.now() - births.get(pid)?.[0] < 60e3)) births.set(pid, [performance.now(), born(pid)]); // not two looks a second
  const [, was] = births.get(pid);
  return !start || !was || was === start;
}
export const GESTURES = ['send', 'reply', 'open', 'later', 'accept'];
export function gestureFile(kind, id) {
  if (!GESTURES.includes(kind)) throw new Error(`unknown gesture: ${kind}`);
  return path.join(P.queue, kind === 'reply' ? `reply-${checkId(id)}.txt` : `${checkId(id)}.${kind}`);
}

// Starts the helper detached with the mode and id only (R5; manage and check have no id). false when there is none.
export function runHelper(mode, id) {
  if (!['notify', 'info', 'back', 'manage', 'check'].includes(mode)) throw new Error(`unknown helper mode: ${mode}`);
  const a = ['manage', 'check'].includes(mode) ? [mode] : [mode, checkId(id)];
  const exe = testEnv('MODULAROS_ENGINE_HELPER'), app = path.join(P.program, 'Helper.app');
  if (!fs.existsSync(exe || app)) return false;
  const [cmd, args] = exe ? [exe, a] : ['/usr/bin/open', ['-n', '-a', app, '--args', ...a]];
  try { spawn(cmd, args, { detached: true, stdio: 'ignore' }).on('error', () => {}).unref(); return true; } catch { return false; }
}

// What the person approved; the listener sends only an item that still has it. "Send again" in a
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

// A version before 3.4.0 knows no shared computers, and 3.0.2 would take one for the person on whose account it is. So
// such a computer looks before everything it sends. Why it must not: 'old', or null when nothing answered.
export async function refrain(self, peer) {
  if (isMac(self)) return undefined;
  const r = await httpJson(peer, 'GET', '/v1/hello');
  return r?.status !== 200 ? null : r.json?.people ? undefined : 'old';
}
