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
import { readJson, writeJson, out, now, canon, isUnder, tidy, fail, KEEP } from './util.mjs';
import { ID_RE, newId, readItem, writeItem, listItems, selfInfo, digest, isShared, refrain } from './tailnet.mjs';
import { linkedPeople, letIn, recipient, recentQuestion } from './people.mjs';
import { parse, abs, who, blocked, sensitive, secretFile, held, SENDING } from './ask.mjs';
import { keep, forget } from './outbox.mjs';
import { holdOf, why as reason, reachable } from './why.mjs';
import { q } from './open.mjs';

export const bytes = n => (n < 1e6 ? `${Math.max(1, Math.round(n / 1e3))} KB` : n < 1e9 ? `${(n / 1e6).toFixed(1)} MB` : `${(n / 1e9).toFixed(2)} GB`);
export async function sha(file) { const h = crypto.createHash('sha256'); for await (const c of fs.createReadStream(file)) h.update(c); return h.digest('hex'); }

// Whose files are saved without asking: the person's own Macs, people linked in the base or accepted
// once, and anyone this Mac already sent something to. A shared computer only when accepted: that lets in its questions too.
const accepted = login => isShared(login) ? letIn(login) : login === selfInfo()?.login || readJson(P.accepted, []).includes(login) || Object.values(linkedPeople()).some(p => p.login === login)
  || listItems().some(i => i.to?.login === login && ['delivered', 'opened', 'answered', 'closed'].includes(i.state));
// computer: the person knows that it is one.
export function accept(id, computer) {
  const it = ID_RE.test(String(id)) ? readItem(id) : null;
  if (it?.state !== 'offer') fail(`no file waits under ${id}`);
  if (it.computer && !computer) fail(`${it.from.name} is a shared computer: use file accept --computer ${id}, so that the person confirms it`);
  writeJson(P.accepted, [...new Set([...readJson(P.accepted, []), it.from.login])]);
  writeItem({ ...it, state: 'accepted' });
  return it.from;
}
// "Stop" in the app. What is here already stays; the next thing from there asks again.
export const unaccept = login => writeJson(P.accepted, readJson(P.accepted, []).filter(l => l !== login));

// ---- receiving (listener) ----

const safeName = s => tidy(String(s ?? '').normalize('NFC').split('/').pop().replace(/[:\\]/g, ' '), 120).replace(/^[.\s]+/, '');
const receiving = new Set();
// Somebody new asks once in three days, however often they try. note: the sentence for the person.
export function offer(node, more, note, notify) {
  if (listItems().some(i => i.from?.node === node.id && ['offer', 'declined'].includes(i.state) && now() - Date.parse(i.createdAt) < KEEP)) return 428;
  const id = newId(), from = { node: node.id, login: node.login, name: node.name, device: node.device };
  writeItem({ id, kind: 'offer', from, createdAt: now().toISOString(), state: 'offer', seen: false, ...more, note });
  notify(id);
  return 428;
}
// Nothing it sent is read before that: not the words, not the name of a file.
export const offerComputer = (node, notify) => offer(node, { computer: true }, `${node.name}, a shared computer on ${node.whose}'s account, wants to write to you. Anyone who uses it could.`, notify);
// The HTTP status it gets. open(): its bytes. at: when it was sent, for one out of the mailbox.
export async function receiveFile({ name, sum, size, at }, node, open, { log, notify }) {
  name = safeName(name);
  if (!name || !/^[0-9a-f]{64}$/.test(sum) || !(size >= 0)) return 400;
  const from = { node: node.id, login: node.login, name: node.name, device: node.device }, mine = listItems().filter(i => i.from?.node === node.id);
  if (!accepted(node.login)) return offer(node, { name, size }, `${node.name || node.login} (${node.device}) wants to send you ${name} (${bytes(size)}).`, notify);
  // A resend after a lost reply, or a letter that came another way since: also when the person moved the file away.
  if (mine.some(i => i.sum === sum && i.name === name && (fs.existsSync(i.path) || at <= i.createdAt))) return 200;
  const key = `${node.id} ${sum} ${name}`; // straight and out of the mailbox at one moment
  if (receiving.size >= 3 || receiving.has(key)) return 429;
  fs.mkdirSync(P.received, { recursive: true, mode: 0o700 });
  const disk = fs.statfsSync(P.received);
  if (size > disk.bavail * disk.bsize - 1e9) return 507;
  const part = path.join(P.received, `.${newId()}.part`), h = crypto.createHash('sha256');
  receiving.add(key);
  try {
    await pipeline(open(), async function* (src) { for await (const c of src) { h.update(c); yield c; } }, fs.createWriteStream(part, { flags: 'wx', mode: 0o600 }));
    if (h.digest('hex') !== sum) return 422;
    const { name: stem, ext } = path.parse(name);
    let file = path.join(P.received, name);
    for (let n = 2; ; n++) { try { fs.linkSync(part, file); break; } catch (e) { if (e.code !== 'EEXIST') throw e; file = path.join(P.received, `${stem} ${n}${ext}`); } }
    // Marked as downloaded, so macOS checks an app or a script before its first start.
    spawnSync('/usr/bin/xattr', ['-w', 'com.apple.quarantine', `0081;${Math.floor(Date.now() / 1000).toString(16)};modularOS;`, file], { stdio: 'ignore' });
    const id = newId();
    writeItem({ id, kind: 'received', from, name, path: file, size, sum, createdAt: now().toISOString(), state: 'received', seen: false, note: `${node.name || node.login} sent you ${name} (${bytes(size)}).` });
    log('file-in', id, size);
    notify(id);
    return 200;
  } catch { log('file-broken'); return 500; } finally { receiving.delete(key); fs.rmSync(part, { force: true }); }
}

// ---- sending ----

// HTTP status, null when the Mac was not reached, or 'old'. The body starts only after the other side agreed.
export const push = async (self, peer, f) => { const no = await refrain(self, peer); return no !== undefined ? no : upload(peer, `/v1/file?name=${encodeURIComponent(f.name)}&sum=${f.sum}`, f.size, () => [fs.createReadStream(f.file)]); };
export function upload(peer, url, size, from, signal) {
  return new Promise(resolve => {
    const req = http.request({ host: peer.ip, port: peer.port, method: 'POST', path: url, agent: false, signal,
      headers: { 'content-type': 'application/octet-stream', 'content-length': size, expect: '100-continue' } });
    req.setTimeout(90e3, () => req.destroy());
    const connect = setTimeout(() => req.destroy(), 8000);
    req.on('continue', () => { clearTimeout(connect); pipeline(...from(), req).catch(() => {}); });
    req.on('response', res => { clearTimeout(connect); res.resume(); resolve(res.statusCode); if (res.statusCode !== 200) req.destroy(); });
    req.on('error', () => { clearTimeout(connect); resolve(null); });
    req.on('close', () => { clearTimeout(connect); resolve(null); });
  });
}

const secrets = dir => fs.readdirSync(dir, { withFileTypes: true }).flatMap(e => {
  const f = path.join(dir, e.name);
  return secretFile(f) ? [f] : e.isDirectory() ? secrets(f) : [];
});
function pick(p, tmp) {
  const given = abs(p), st0 = fs.statSync(given, { throwIfNoEntry: false });
  if (!st0) fail(`no such file: ${given}`);
  const file = fs.realpathSync(given), cloud = isUnder(canon(file), canon(path.join(P.user, 'Library/Mobile Documents')));
  const why = blocked(file, true) || (cloud && !secretFile(file) ? null : sensitive(file));
  if (why) fail(`refused: ${why}: ${given}`);
  if (!st0.isDirectory()) return { file, from: file, name: path.basename(given), size: st0.size };
  if (isUnder(canon(P.user), canon(file)) || blocked(file, true, true)) fail(`refused: the folder contains an excluded folder or the whole home: ${given}`);
  // Keys and passwords inside stay here: then a copy without them is packed (on APFS it takes no space).
  const left = secrets(file), copy = left.length ? path.join(tmp, 'copy', path.basename(file)) : file, zip = path.join(tmp, `${path.basename(given)}.zip`);
  if (left.length) fs.cpSync(file, copy, { recursive: true, verbatimSymlinks: true, mode: fs.constants.COPYFILE_FICLONE, filter: f => !left.includes(f) });
  const [cmd, ...how] = process.platform === 'darwin' ? ['/usr/bin/ditto', '-c', '-k', '--keepParent', copy, zip] : ['/usr/bin/zip', '-qry', zip, path.basename(copy)];
  if (spawnSync(cmd, how, { cwd: path.dirname(copy), stdio: 'ignore' }).status !== 0) fail(`could not pack the folder ${given}`);
  return { file: zip, from: file, name: path.basename(zip), size: fs.statSync(zip).size, left: left.map(f => path.relative(file, f)) };
}

// Why the other Mac will never take this file, or null: then it is worth trying again.
export function refusal(code, it) {
  if (code === 404) return `${who(it.to)} has an older modularOS without files; it has to be updated there`;
  if (code === 422) return `${it.name} changed while it was sent`;
  return [400, 403].includes(code) ? `${who(it.to)}'s Mac refused it` : null;
}

// A file the person chose in the app, for the background process to send. The copy they gave it goes away, so no path stays.
export async function fileFromApp(to, p) {
  const st = fs.lstatSync(p, { throwIfNoEntry: false }), why = secretFile(p) ? 'keys and passwords are never sent' : !st?.isFile() ? 'it is not a file' : blocked(p, true) || sensitive(p);
  if (why) fail(why);
  const at = now().toISOString(), name = path.basename(p), it = { ...SENDING, id: newId(), kind: 'file', to, text: name, name, size: st.size, sum: await sha(p), createdAt: at, approvedAt: at, state: 'approved' };
  try { keep(it, [p]); } catch (e) { forget(it.id); fail(e.code === 'ENOSPC' ? 'there is not enough free space on this computer' : 'it could not be read'); }
  writeItem({ ...it, attachmentSums: [it.sum], approvedDigest: digest({ ...it, attachmentSums: [it.sum] }) });
  return it.id;
}

export async function fileCommand([sub, ...rest] = []) {
  const usage = 'usage: file send --to <person or device> <path>... | file send --re <question id> [--to <person or device>] <path>... | file accept [--computer] <id>';
  // --computer comes first: the permission rules match on it.
  const box = rest[0] === '--computer';
  if (sub === 'accept' && rest.length === 1 + box) {
    const from = accept(rest.at(-1), box);
    return out(isShared(from.login) ? `questions and files from ${who(from)} come in from now on; the first one arrives by itself` : `files from ${who(from)} are saved from now on; theirs arrives by itself if their Mac still sends it`);
  }
  const f = parse(rest, ['to', 're'], usage);
  // --re comes first: the permission rules (install.mjs) match on it.
  if (sub !== 'send' || !f._.length || !(f.to || f.re) || (f.re && rest[0] !== '--re')) fail(usage);
  const from = f.re && (readJson(path.join(P.inbox, ID_RE.test(f.re) ? f.re : fail(usage), 'meta.json'), null)?.from ?? fail(`no question ${f.re}`)), to = f.to ? await recipient(f.to) : from;
  // Somebody else's question can talk an agent into sending things, so for a day the person confirms. The command to run holds
  // what was typed here, as one word: the name of a computer comes from its owner and could hold a command of its own.
  const asked = !f.re && to.login !== selfInfo()?.login && recentQuestion(to.login), other = !f.re && !asked && held(to);
  if (asked) fail(`${who(to)} asked you something today: use file send --re ${asked.id} --to ${q(f.to)} <path>, so that the person confirms the file`);
  if (other) fail(`this conversation has seen a question from ${who(other.from)}: use file send --re ${other.id} --to ${q(f.to)} <path>, so that the person confirms the file`);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), `${TOOL}-`)), lines = [];
  try {
    for (const x of f._.map(p => pick(p, tmp))) {
      x.sum = await sha(x.file);
      if (x.left?.length) lines.push(`left out of ${x.name}, because keys and passwords are never sent: ${x.left.slice(0, 5).join(', ')}${x.left.length > 5 ? ` and ${x.left.length - 5} more` : ''}`);
      const peer = reachable().find(p => p.id === to.node && p.login === to.login) ?? fail(`${who(to)} is no longer in your tailnet`);
      const t = Date.now(), at = now().toISOString(), code = await push(selfInfo(), peer, x), it = { ...SENDING, id: newId(), kind: 'file', to, text: x.name, name: x.name, size: x.size, sum: x.sum,
        attachments: [x.from], attachmentSums: [x.sum], createdAt: at, approvedAt: at, lastTry: at }, why = refusal(code, it);
      if (why) fail(`not sent: ${why}`);
      if (code === 507) fail(`not sent: not enough free space on ${to.device}`);
      if (code === 200) {
        writeItem({ ...it, state: 'delivered', deliveredAt: at });
        fs.appendFileSync(P.sentLog, `${at} file ${it.id} to ${to.login} ${to.device} ${x.size} bytes\n`, { mode: 0o600 });
        lines.push(`sent ${x.name} (${bytes(x.size)}) to ${who(to)} in ${Math.max(1, Math.round((Date.now() - t) / 1000))} s`);
        continue;
      }
      // Not now: the background process goes on with a copy, also after this conversation is closed.
      keep(it, [x.file]);
      Object.assign(it, { hold: holdOf(code, 'file', peer, selfInfo()), asked: code === 428 });
      writeItem({ ...it, state: 'approved', approvedDigest: digest(it) });
      lines.push(code === 428 ? `not accepted yet: ${x.name}: ${who(to)} got a notification and has to accept your files once; it goes out by itself then`
        : `not sent yet: ${x.name}: ${reason(it)}`);
    }
    out(...lines);
  } finally { fs.rmSync(tmp, { recursive: true, force: true }); }
}
