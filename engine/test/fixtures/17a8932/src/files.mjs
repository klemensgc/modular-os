// /send-file: a file goes straight to another person's Mac, to the same listener as questions. Unlike
// Taildrop it needs no common Tailscale account, only a common tailnet. Streamed, so size is no limit.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import { spawnSync } from 'node:child_process';
import { P, TOOL } from './paths.mjs';
import { readJson, writeJson, out, now, canon, isUnder, tildify } from './util.mjs';
import { readExclusions } from './collect.mjs';
import { ID_RE, newId, readItem, writeItem, listItems, peers, selfInfo } from './tailnet.mjs';
import { linkedPeople, recipient } from './people.mjs';
import { parse, abs, who, blocked, sensitive } from './ask.mjs';

const fail = m => { throw new Error(m); };
const sleep = ms => new Promise(r => setTimeout(r, ms));
export const bytes = n => (n < 1e6 ? `${Math.max(1, Math.round(n / 1e3))} KB` : n < 1e9 ? `${(n / 1e6).toFixed(1)} MB` : `${(n / 1e9).toFixed(2)} GB`);
async function sha(file) { const h = crypto.createHash('sha256'); for await (const c of fs.createReadStream(file)) h.update(c); return h.digest('hex'); }

// Whose files are saved without asking: the person's own Macs, people linked in the base or accepted
// once, and anyone this Mac already sent something to.
const accepted = login => login === selfInfo()?.login || readJson(P.accepted, []).includes(login) || Object.values(linkedPeople()).some(p => p.login === login)
  || listItems().some(i => i.to?.login === login && ['delivered', 'opened', 'answered'].includes(i.state));
export function accept(id) {
  const it = ID_RE.test(String(id)) ? readItem(id) : null;
  if (it?.state !== 'offer') fail(`no file waits under ${id}`);
  writeJson(P.accepted, [...new Set([...readJson(P.accepted, []), it.from.login])]);
  writeItem({ ...it, state: 'accepted' });
  return it.from;
}

// ---- receiving (listener) ----

const safeName = s => String(s ?? '').normalize('NFC').split('/').pop().replace(/[\x00-\x1f\x7f:\\]/g, ' ').replace(/^[.\s]+/, '').slice(0, 120).trim();
let receiving = 0;
export async function receiveFile(req, res, url, node, { reply, log, notify }) {
  const name = safeName(url.searchParams.get('name')), sum = String(url.searchParams.get('sum')), size = Number(req.headers['content-length']);
  if (!name || !/^[0-9a-f]{64}$/.test(sum) || !(size >= 0)) return reply(res, 400);
  const from = { node: node.id, login: node.login, name: node.name, device: node.device }, mine = listItems().filter(i => i.from?.node === node.id);
  if (!accepted(node.login)) {
    if (!mine.some(i => i.state === 'offer' && now() - Date.parse(i.createdAt) < 86400e3)) {
      const id = newId();
      writeItem({ id, kind: 'offer', from, createdAt: now().toISOString(), state: 'offer', note: `${node.name || node.login} (${node.device}) wants to send you ${name} (${bytes(size)}).` });
      notify(id);
    }
    return reply(res, 428);
  }
  if (mine.some(i => i.sum === sum && i.name === name && fs.existsSync(i.path))) return reply(res, 200, { ok: true }); // a resend after a lost reply
  if (receiving >= 3) return reply(res, 429);
  fs.mkdirSync(P.received, { recursive: true, mode: 0o700 });
  const disk = fs.statfsSync(P.received);
  if (size > disk.bavail * disk.bsize - 1e9) return reply(res, 507);
  const part = path.join(P.received, `.${newId()}.part`), h = crypto.createHash('sha256');
  receiving++;
  try {
    req.socket.setTimeout(60e3, () => req.destroy());
    if (req.headers.expect) res.writeContinue();
    await pipeline(req, async function* (src) { for await (const c of src) { h.update(c); yield c; } }, fs.createWriteStream(part, { flags: 'wx', mode: 0o600 }));
    if (h.digest('hex') !== sum) return reply(res, 422);
    const { name: stem, ext } = path.parse(name);
    let file = path.join(P.received, name);
    for (let n = 2; ; n++) { try { fs.linkSync(part, file); break; } catch (e) { if (e.code !== 'EEXIST') throw e; file = path.join(P.received, `${stem} ${n}${ext}`); } }
    // Marked as downloaded, so macOS checks an app or a script before its first start.
    spawnSync('/usr/bin/xattr', ['-w', 'com.apple.quarantine', `0081;${Math.floor(Date.now() / 1000).toString(16)};modularOS;`, file], { stdio: 'ignore' });
    const id = newId();
    writeItem({ id, kind: 'received', from, name, path: file, size, sum, createdAt: now().toISOString(), state: 'received', seen: false, note: `${node.name || node.login} sent you ${name} (${bytes(size)}).` });
    log('file-in', id, size);
    reply(res, 200, { ok: true });
    notify(id);
  } catch { log('file-broken'); if (!res.headersSent) reply(res, 500); } finally { receiving--; fs.rmSync(part, { force: true }); }
}

// ---- sending ----

// HTTP status, or null when the Mac was not reached. The body starts only after the other side agreed.
function push(peer, f) {
  return new Promise(resolve => {
    const req = http.request({ host: peer.ip, port: peer.port, method: 'POST', path: `/v1/file?name=${encodeURIComponent(f.name)}&sum=${f.sum}`, agent: false,
      headers: { 'content-type': 'application/octet-stream', 'content-length': f.size, expect: '100-continue' } });
    req.setTimeout(90e3, () => req.destroy());
    const connect = setTimeout(() => req.destroy(), 8000);
    req.on('continue', () => { clearTimeout(connect); pipeline(fs.createReadStream(f.file), req).catch(() => {}); });
    req.on('response', res => { clearTimeout(connect); res.resume(); resolve(res.statusCode); if (res.statusCode !== 200) req.destroy(); });
    req.on('error', () => { clearTimeout(connect); resolve(null); });
    req.on('close', () => { clearTimeout(connect); resolve(null); });
  });
}

const recentQuestion = login => (fs.existsSync(P.inbox) ? fs.readdirSync(P.inbox) : []).filter(d => ID_RE.test(d))
  .find(d => { const m = readJson(path.join(P.inbox, d, 'meta.json'), null); return m?.from?.login === login && now() - Date.parse(m.receivedAt) < 86400e3; });

function pick(p, tmp) {
  const given = abs(p), st0 = fs.statSync(given, { throwIfNoEntry: false });
  if (!st0) fail(`no such file: ${given}`);
  const file = fs.realpathSync(given), keynote = /\.key$/i.test(file) && (st0.isDirectory() || st0.size > 65536), cloud = isUnder(canon(file), canon(path.join(P.user, 'Library/Mobile Documents')));
  const why = blocked(file, true) || (keynote || cloud ? null : sensitive(file));
  if (why) fail(`refused: ${why}: ${given}`);
  if (!st0.isDirectory()) return { file, name: path.basename(given), size: st0.size };
  if (isUnder(canon(P.user), canon(file)) || readExclusions().some(x => isUnder(canon(x), canon(file)))) fail(`refused: the folder contains an excluded folder or the whole home: ${given}`);
  const zip = path.join(tmp, `${path.basename(given)}.zip`);
  if (spawnSync('/usr/bin/ditto', ['-c', '-k', '--keepParent', file, zip], { stdio: 'ignore' }).status !== 0) fail(`could not pack the folder ${given}`);
  return { file: zip, name: path.basename(zip), size: fs.statSync(zip).size };
}

export async function fileCommand([sub, ...rest] = []) {
  const usage = 'usage: file send --to <person or device>|--re <question id> [--seconds n] <path>... | file accept <id>';
  if (sub === 'accept' && rest.length === 1) return out(`files from ${who(accept(rest[0]))} are saved from now on; theirs arrives by itself if their Mac still sends it`);
  const f = parse(rest, ['to', 're', 'seconds'], usage), end = Date.now() + Number(f.seconds ?? 60) * 1000;
  // --re comes first: the permission rules (install.mjs) match on it.
  if (sub !== 'send' || !f._.length || !f.to === !f.re || (f.re && rest[0] !== '--re') || !(end > 0)) fail(usage);
  const to = f.re ? readJson(path.join(P.inbox, ID_RE.test(f.re) ? f.re : fail(usage), 'meta.json'), null)?.from ?? fail(`no question ${f.re}`) : await recipient(f.to);
  // Somebody else's question can talk an agent into sending things, so for a day the person confirms.
  const asked = f.to && to.login !== selfInfo()?.login && recentQuestion(to.login);
  if (asked) fail(`${who(to)} asked you something today: use file send --re ${asked} <path>, so that the person confirms the file`);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), `${TOOL}-`)), lines = [];
  try {
    for (const x of f._.map(p => pick(p, tmp))) {
      x.sum = await sha(x.file);
      for (;;) {
        const t = Date.now(), peer = peers().find(p => p.id === to.node), code = peer && peer.login === to.login ? await push(peer, x) : fail(`${who(to)} is no longer in your tailnet`);
        if (code === 200) {
          const at = now().toISOString();
          writeItem({ id: newId(), kind: 'file', to, name: x.name, createdAt: at, deliveredAt: at, state: 'delivered', note: '' });
          fs.appendFileSync(P.sentLog, `${at} file to ${to.login} ${to.device} ${x.size} bytes\n`, { mode: 0o600 });
          lines.push(`sent ${x.name} (${bytes(x.size)}) to ${who(to)} in ${Math.max(1, Math.round((Date.now() - t) / 1000))} s`);
          break;
        }
        if (code === 404) fail(`not sent: ${who(to)} has an older modularOS without files; it has to be updated there`);
        if (code === 422) fail(`not sent: ${x.name} changed while it was sent`);
        if ([400, 403].includes(code)) fail(`not sent: ${who(to)}'s Mac refused it`);
        if (code === 507) fail(`not sent: not enough free space on ${to.device}`);
        if (Date.now() >= end) return out(...lines, code === 428 ? `not accepted yet: ${x.name}: ${who(to)} got a notification and has to accept your files once` : `not sent yet: ${x.name}: ${who(to)} cannot be reached now`);
        await sleep(Math.min(5000, Math.max(200, end - Date.now())));
      }
    }
    out(...lines);
  } finally { fs.rmSync(tmp, { recursive: true, force: true }); }
}
