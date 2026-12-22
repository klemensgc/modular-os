// ask send/wait, inbox, read, answer send. Items are approved here, in the conversation; the listener
// delivers them. A client's permission prompt guards `answer send` (install.mjs).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { P, TOOL } from './paths.mjs';
import { readJson, writeJson, out, now, isUnder, canon, expandHome, sha256, orphaned } from './util.mjs';
import { readExclusions } from './collect.mjs';
import { ID_RE, newId, readItem, writeItem, listItems, runHelper, peers, digest } from './tailnet.mjs';
import { recipient } from './people.mjs';

export const MAX_TEXT = 8000, MAX_READ = 200 * 1024, MAX_PACKED = 10_000_000;
const FINAL = ['answered', 'cancelled', 'withdrawn', 'undelivered'];
const qdir = id => path.join(P.inbox, id);
const metaFile = id => path.join(qdir(id), 'meta.json');
export const abs = p => path.resolve(expandHome(String(p)));
export const who = t => `${t?.name || 'someone'} (${t?.login}, ${t?.device})`;
const fail = m => { throw new Error(m); };

export function parse(args, known, usage) {
  const f = { _: [] };
  for (let i = 0; i < args.length; i++) {
    if (!args[i].startsWith('--')) { f._.push(args[i]); continue; }
    const k = args[i].slice(2);
    if (!known.includes(k) || i + 1 >= args.length) fail(usage);
    if (k === 'attach') (f.attach ??= []).push(args[++i]); else f[k] = args[++i];
  }
  return f;
}

function checked(text, usage) {
  text = (text ?? fail(usage)).trim();
  if (!text) fail('the text is empty');
  if (text.length > MAX_TEXT) fail(`the text has ${text.length} characters; the limit is ${MAX_TEXT}: shorten it`);
  return SECRET.test(text) ? fail('not sent: the text contains what looks like a password or a key; leave it out') : text;
}

// Why a path may never be read or sent, or null. The base (any shelf) is never attached (R4).
export function blocked(p, attach = false) {
  const c = canon(p), under = d => isUnder(c, canon(d));
  if (readExclusions().some(under)) return 'the path is excluded';
  if (under(path.join(P.base, 'private'))) return 'base/private is never used for an answer';
  if ([P.data, P.prompts, P.inbox, P.state].some(under)) return 'modularOS data is never used for an answer';
  if (attach && under(P.base)) return 'the knowledge base is never attached';
  return null;
}

// The recipient as the tailnet shows that device now, never only as a file in the home says.
function draft(kind, to, text, more = {}) {
  const live = peers().find(p => p.id === to.node);
  if (!live) fail(`${to.name || 'the recipient'}'s device (${to.device}) is not in your tailnet`);
  if (live.login !== to.login) fail(`the device ${live.device} now belongs to ${live.login}: link the person again with ${TOOL} people link`);
  const item = { id: more.id ?? newId(), kind, ...(more.re && { re: more.re }), to: { node: live.id, login: live.login, name: live.name, device: live.device },
    text, attachments: more.attachments ?? [], attachmentSums: more.sums ?? [], sources: more.sources ?? [], packedBytes: more.packedBytes ?? 0,
    createdAt: now().toISOString(), state: 'draft', approvedAt: null, deliveredAt: null, lastTry: null, note: '' };
  writeItem(item);
  return item;
}

// Sent from the conversation. The person's word there is the approval: they typed the question, or
// said yes to the client's own permission prompt for `answer send`, which shows the whole command.
const SECRET = /-----BEGIN [A-Z ]*PRIVATE KEY|\b(?:sk-[\w-]{20,}|gh[pousr]_\w{30,}|github_pat_\w{30,}|xox[abprs]-[\w-]{10,}|AKIA[0-9A-Z]{16}|AIza[\w-]{30,}|eyJ[\w-]{15,}\.[\w-]{15,}\.[\w-]{10,})|(?:password|passwd|secret|api[_-]?key|has\u0142o)["']?\s*[:=]\s*["']?[^\s"']{8,}/i;
function send(item) {
  writeItem({ ...item, state: 'approved', approvedAt: now().toISOString(), approvedDigest: digest(item) });
  return `sent ${item.id} to ${who(item.to)}`;
}
// Never opened for a question, whoever asks: hidden folders, ~/Library, key and password files.
export function sensitive(file) {
  const c = canon(file), home = canon(P.user), top = isUnder(c, home) ? c.slice(home.length + 1).split('/')[0] : '';
  return (top.startsWith('.') || top === 'library' || /(^|\/)(\.env[^/]*|id_(rsa|ed25519|ecdsa)[^/]*|[^/]*\.(pem|key|p12|pfx|keychain-db)|credentials[^/]*|\.netrc|\.npmrc)$/.test(c)) ? 'keys, passwords and app data are never read or sent' : null;
}

export async function askCommand([sub, ...rest] = []) {
  const usage = 'usage: ask send --to <person or device> --text <text> | ask wait <id> [--seconds n]';
  if (sub === 'send') {
    const f = parse(rest, ['to', 'text'], usage);
    if (!f.to || f._.length) fail(usage);
    const text = checked(f.text, usage), it = draft('question', await recipient(f.to), text);
    out(send(it));
    return waitFor(it.id, 7 * 86400, 120);
  }
  if (sub !== 'wait') fail(usage);
  const f = parse(rest, ['seconds'], usage), [id] = f._, secs = Number(f.seconds ?? 540);
  if (f._.length !== 1 || !ID_RE.test(id) || !(secs >= 0)) fail(usage);
  return waitFor(id, secs);
}

// notice: seconds after which an unopened question ends the wait once, so the asker hears about it.
async function waitFor(id, secs, notice = Infinity) {
  const t0 = Date.now(), end = t0 + secs * 1000, mark = path.join(P.data, `wait-${id}.json`);
  if (readItem(id)?.kind !== 'question') fail(`no question ${id}`);
  const gone = orphaned();
  writeJson(mark, { pid: process.pid });
  try { for (;;) {
    if (gone()) return;
    const it = readItem(id);
    if (it?.kind !== 'question') fail(`no question ${id}`);
    if (FINAL.includes(it.state) || Date.now() >= end) return out(...waitLines(it));
    if (['approved', 'delivered'].includes(it.state) && Date.now() - t0 >= notice * 1000) return out(`not opened yet: ${it.state === 'approved' ? 'their Mac cannot be reached now; it goes out by itself within 24 hours' : 'the question is on their Mac'}`);
    await new Promise(r => setTimeout(r, Math.min(500, end - Date.now())));
  } } finally { fs.rmSync(mark, { force: true }); }
}

// The answer comes framed as data (listener.mjs frame), so the asking agent needs no second read.
function waitLines(it) {
  const zip = path.join(qdir(it.id), 'attachment.zip');
  switch (it.state) {
    case 'answered': { const f = path.join(qdir(it.id), 'answer.md'); return [`answer: ${f}`, ...(fs.existsSync(zip) ? [`attachment: ${zip}`] : []), ...(fs.existsSync(f) ? [fs.readFileSync(f, 'utf8').trim()] : [])]; }
    case 'cancelled': return ['cancelled'];
    case 'withdrawn': return [`withdrawn: ${String(it.note || 'the question was withdrawn.').split('\n')[0]}`];
    case 'undelivered': return [`not delivered: returned to ${path.join(P.drafts, `returned-${it.id}.md`)}`];
    default: return [`still waiting: ${it.state}`];
  }
}

const LABEL = { offer: i => `waits for your word: ${i.note}`, received: i => i.path, approved: () => 'in transit', delivered: () => 'delivered', opened: () => 'opened',
  answered: i => `answered: ${path.join(qdir(i.id), 'answer.md')}`, undelivered: i => `not delivered, back in ${path.join(P.drafts, `returned-${i.id}.md`)}`,
  withdrawn: i => `withdrawn: ${String(i.note).split('\n')[0]} The text is back in ${path.join(P.drafts, `returned-${i.id}.md`)}` };
const OPEN = ['approved', 'undelivered'], MONTH = 30 * 86400e3;
// Blocks until a question waits, then hands it to this session: this is how a question lands in an
// open conversation. The listener sees the pid in P.watch and shows no notification meanwhile.
const take = m => { writeJson(metaFile(m.id), { ...m, state: 'opened', statusPending: m.state !== 'opened' || m.statusPending }); out(`question ${m.id} from ${who(m.from)}`, fs.readFileSync(path.join(qdir(m.id), 'question.md'), 'utf8').trim()); };
async function inboxWait() {
  const gone = orphaned();
  writeJson(P.watch, { pid: process.pid });
  try {
    for (;;) {
      if (gone()) return;
      const next = (fs.existsSync(P.inbox) ? fs.readdirSync(P.inbox) : []).filter(d => ID_RE.test(d)).map(d => readJson(metaFile(d), null))
        .filter(m => m?.from && ['waiting', 'later'].includes(m.state)).sort((a, b) => a.receivedAt.localeCompare(b.receivedAt))[0];
      if (next) return take(next);
      const files = listItems().filter(i => i.state === 'received' && !i.seen);
      if (files.length) { for (const i of files) writeItem({ ...i, seen: true }); return out(...files.map(i => `file from ${who(i.from)}: ${i.path}`)); }
      await new Promise(r => setTimeout(r, 500));
    }
  } finally { if (readJson(P.watch, {}).pid === process.pid) fs.rmSync(P.watch, { force: true }); }
}

export async function inboxCommand([sub, id] = []) {
  if (sub === 'wait') return inboxWait();
  if (sub === 'take') return take(incoming(id));
  const ids = fs.existsSync(P.inbox) ? fs.readdirSync(P.inbox).filter(d => ID_RE.test(d)).sort() : [];
  const waiting = ids.flatMap(id => {
    const m = readJson(metaFile(id), null), q = path.join(qdir(id), 'question.md');
    if (!m?.from || !fs.existsSync(q) || !['waiting', 'later', 'opened'].includes(m.state)) return [];
    return [`question ${id} from ${who(m.from)}${m.firstContact ? ', first contact' : ''}, received ${m.receivedAt}, ${m.state}: ${q}`];
  });
  // Own items: open ones always, the rest for 30 days, so nothing disappears without a trace.
  const own = listItems().filter(i => Object.hasOwn(LABEL, i.state) && (OPEN.includes(i.state) || now() - Date.parse(i.createdAt) < MONTH))
    .map(i => `${i.kind} ${i.id}${i.re ? ` re ${i.re}` : ''} ${i.from ? `from ${who(i.from)}` : `to ${who(i.to)}`}: ${LABEL[i.state](i)}`);
  out(...(waiting.length ? waiting : ['no questions waiting']), ...own);
}

function incoming(id) {
  const m = ID_RE.test(String(id)) ? readJson(metaFile(id), null) : null;
  if (!m?.from?.login || !fs.existsSync(path.join(qdir(id), 'question.md'))) fail(`no incoming question ${id}`);
  if (['answered', 'declined'].includes(m.state)) fail(`question ${id} is already ${m.state}`);
  return m;
}

export function readCommand([qid, p, ...more] = []) {
  if (!p || more.length) fail('usage: read <question id> <path>');
  const m = incoming(qid), file = abs(p), outside = !isUnder(canon(file), canon(P.home)), why = blocked(file) || (outside && sensitive(file));
  if (why) fail(`refused: ${why}`);
  const st = fs.statSync(file, { throwIfNoEntry: false });
  if (!st?.isFile() && !st?.isDirectory()) fail('no such file or folder');
  if (st.isDirectory() && isUnder(canon(P.user), canon(file))) fail('refused: a folder this wide is never read; name a file or a project folder');
  // No question to the person: reading is local, and they see the whole answer before it leaves.
  let body;
  if (st.isDirectory()) {
    body = fs.readdirSync(file, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name)).filter(e => !blocked(path.join(file, e.name))).slice(0, 1000)
      .map(e => (e.isDirectory() ? `${e.name}/` : `${e.name}  ${fs.statSync(path.join(file, e.name), { throwIfNoEntry: false })?.size ?? '?'}`)).join('\n');
  } else {
    if (st.size > MAX_READ) fail(`the file has ${st.size} bytes; read shows at most ${MAX_READ}`);
    try { body = new TextDecoder('utf-8', { fatal: true }).decode(fs.readFileSync(file)); } catch { body = '\0'; }
    if (body.includes('\0')) fail('not a text file');
  }
  writeJson(metaFile(qid), { ...m, read: [...new Set([...(m.read ?? []), file])] });
  out(`modified: ${st.mtime.toISOString().slice(0, 10)}`, `${st.isDirectory() ? 'folder' : 'file'}: ${file}`, body || '(empty)');
}

// Copies of exactly these bytes, zipped (-j flat, -y never follows a link): the listener packs the
// same way at send time, after the gate, and only when every file still has its sha256.
export function packFiles(files, bufs) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), `${TOOL}-`)), zip = path.join(dir, 'a.zip');
  try {
    const copies = files.map((f, i) => { const c = path.join(dir, `${i}`, path.basename(f)); fs.mkdirSync(path.dirname(c)); fs.writeFileSync(c, bufs[i], { mode: 0o600 }); return c; });
    return spawnSync('/usr/bin/zip', ['-j', '-q', '-y', zip, ...copies], { stdio: 'ignore' }).status === 0 ? fs.readFileSync(zip) : null;
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
}
// An attachment's bytes, only from a plain file (never through a link).
export const fileBytes = p => (fs.lstatSync(p, { throwIfNoEntry: false })?.isFile() ? fs.readFileSync(p) : null);

export function answerCommand([sub, ...rest] = []) {
  const usage = 'usage: answer send <question id> --text <text> [--attach <path>]...';
  const f = parse(rest, ['text', 'attach'], usage);
  if (sub !== 'send' || f._.length !== 1) fail(usage);
  const qid = f._[0], m = incoming(qid);
  const text = checked(f.text, usage);
  const attachments = (f.attach ?? []).map(a => {
    const p = abs(a), why = blocked(p, true) || sensitive(p);
    if (why) fail(`attachment refused: ${why}: ${p}`);
    if (!fs.lstatSync(p, { throwIfNoEntry: false })?.isFile()) fail(`attachment is not a file (links are refused): ${p}`);
    return p;
  });
  if (new Set(attachments.map(a => path.basename(a))).size !== attachments.length) fail('two attachments have the same file name');
  const bufs = attachments.map(fileBytes);
  if (bufs.some(x => !x)) fail('an attachment changed while it was read');
  const zip = attachments.length ? packFiles(attachments, bufs) : Buffer.alloc(0);
  if (!zip) fail('could not pack the attachments');
  const packedBytes = zip.length;
  if (packedBytes > MAX_PACKED) fail(`the attachments are over 10 MB packed: send them with ${TOOL} file send --re ${qid} <path>`);
  out(send(draft('answer', m.from, text, { re: qid, attachments, sums: bufs.map(b => sha256(b)), sources: m.read ?? [], packedBytes })));
}
