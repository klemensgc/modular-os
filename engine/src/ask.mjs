// ask send/wait, inbox, read, answer send. Items are approved here, in the conversation; the listener
// delivers them. A client's permission prompt guards `answer send` (install.mjs).
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { P, TOOL } from './paths.mjs';
import { readJson, writeJson, out, now, isUnder, canon, expandHome, sha256, orphaned, alive, living, born, fail, locked } from './util.mjs';
import { readExclusions } from './collect.mjs';
import { ID_RE, newId, readItem, writeItem, listItems, questions, unanswered, holder, selfInfo, digest, isShared } from './tailnet.mjs';
import { trusts } from './trust.mjs';
import { heard, toSend, sent, drafted } from './say.mjs';
import { codexReviewer } from './permissions.mjs';
import { recipient } from './people.mjs';
import { keep } from './outbox.mjs';
import { why as reason, lateNote, reachable } from './why.mjs';
import { cards, carded, windowless, known, propose, pass } from './card.mjs';

export const MAX_TEXT = 8000, MAX_READ = 200 * 1024, MAX_PACKED = 10_000_000;
const FINAL = ['answered', 'closed', 'cancelled', 'withdrawn', 'undelivered'];
export const qdir = id => path.join(P.inbox, id);
export const metaFile = id => path.join(qdir(id), 'meta.json');
export const abs = p => path.resolve(expandHome(String(p)));
export const who = t => `${t?.name || 'someone'} (${t?.login}, ${t?.device})`;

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

export function checked(text, usage) {
  text = (text ?? fail(usage)).trim();
  if (!text) fail('the text is empty');
  if (text.length > MAX_TEXT) fail(`the text has ${text.length} characters; the limit is ${MAX_TEXT}: shorten it`);
  return SECRET.test(text) ? fail('not sent: the text contains what looks like a password or a key; leave it out') : text;
}

// Why a path may never be read or sent, or null. The base (any shelf) is never attached (R4).
// whole: a folder that goes as a zip, so nothing inside it may be excluded either.
export function blocked(p, attach = false, whole = false) {
  const c = canon(p), under = d => isUnder(c, canon(d));
  // /.vol, /.nofollow, /.resolve: other names of the same file, which cannot be compared.
  if (c.startsWith('/.')) return 'name the file by its usual path';
  if (readExclusions().some(x => under(x) || (whole && isUnder(canon(x), c)))) return 'the path is excluded';
  if (under(path.join(P.base, 'private'))) return 'base/private is never used for an answer';
  if ([P.data, P.prompts, P.inbox, P.state].some(under)) return 'modularOS data is never used for an answer';
  if (attach && under(P.base)) return 'the knowledge base is never attached';
  return null;
}

// The fields every item has on its way out.
export const SENDING = { text: '', attachments: [], attachmentSums: [], sources: [], packedBytes: 0, state: 'draft', approvedAt: null, deliveredAt: null, lastTry: null, note: '' };

// The recipient as the tailnet shows that device now, never only as a file in the home says.
function draft(kind, to, text, more = {}) {
  const live = reachable().find(p => p.id === to.node);
  if (!live) fail(`${to.name || 'the recipient'}'s device (${to.device}) is not in your tailnet`);
  if (live.login !== to.login) fail(`the device ${live.device} now belongs to ${live.login}: link the person again with ${TOOL} people link`);
  const item = { ...SENDING, id: newId(), kind, ...more, to: { node: live.id, login: live.login, name: live.name, device: live.device }, text, createdAt: now().toISOString() };
  writeItem(item);
  return item;
}

// Sent from the conversation. The person's word there is the approval: they typed the question, or
// said yes to the client's own permission prompt for `answer send`, which shows the whole command.
export const SECRET = /-----BEGIN [A-Z ]*PRIVATE KEY|\b(?:sk-[\w-]{20,}|gh[pousr]_\w{30,}|github_pat_\w{30,}|xox[abprs]-[\w-]{10,}|AKIA[0-9A-Z]{16}|AIza[\w-]{30,}|eyJ[\w-]{15,}\.[\w-]{15,}\.[\w-]{10,})|(?:password|passwd|secret|api[_-]?key|has\u0142o)["']?\s*[:=]\s*["']?[^\s"']{8,}/i;
// Text for a shared computer, and what stays of a conversation, goes without the lines that hold what looks like one.
export const clean = s => s.replace(/-----BEGIN [A-Z ]*PRIVATE KEY[\s\S]*?(-----END [^\n]*|$)/g, '').split('\n').filter(l => !SECRET.test(l)).join('\n');
function send(item) {
  writeItem({ ...item, state: 'approved', approvedAt: now().toISOString(), approvedDigest: digest(item) });
  return `sent ${item.id} to ${who(item.to)}`;
}
const sleep = ms => new Promise(r => setTimeout(r, ms));
// What came of the first try, which the listener makes within seconds; no longer than that, the conversation goes on.
async function firstTry(read, tried, end = Date.now() + 4000) {
  while (alive(P.listenerState) && Date.now() < end && !tried(read())) await sleep(100);
  return read();
}
// Files with keys and passwords, by name. A Keynote document also ends in .key.
export const secretFile = f => /(^|\/)(\.env[^/]*|id_(rsa|ed25519|ecdsa)[^/]*|[^/]*\.(pem|key|p12|pfx|keychain-db)|credentials[^/]*|\.netrc|\.npmrc)$/i.test(f) && !keynote(f);
const keynote = f => { const st = /\.key$/i.test(f) && fs.statSync(f, { throwIfNoEntry: false }); return !!st && (st.isDirectory() || st.size > 65536); };
// Never opened for a question, whoever asks: hidden folders, ~/Library, key and password files.
export function sensitive(file) {
  const c = canon(file), home = canon(P.user), top = isUnder(c, home) ? c.slice(home.length + 1).split('/')[0] : '';
  return (top.startsWith('.') || top.toLowerCase() === 'library' || secretFile(c)) ? 'keys, passwords and app data are never read or sent' : null;
}

// Somebody else's question can talk an agent into sending things. A conversation that saw one sends nothing to
// other people without the person's yes, until half an hour after it was answered or closed. Codex does not
// say which conversation it is, so there every one counts, for half an hour.
const session = () => process.env.CLAUDE_CODE_SESSION_ID ?? null;
const hold = m => ({ ...m, heldBy: { ...m.heldBy, [session() ?? 'codex']: now().toISOString() } });
const holds = m => m.heldBy?.[session() ?? 'codex'];
export function held(to, by) {
  const mine = selfInfo()?.login;
  if (to?.login === mine) return null;
  const answered = new Set(listItems().filter(i => i.kind === 'answer' && i.state !== 'withdrawn').map(i => i.re));
  return questions().find(m => holds(m) && m.from.login !== mine && (!by || m.from.login === by) && ((session() && m.state === 'opened' && !answered.has(m.id)) || now() - Date.parse(holds(m)) < 1800e3)) ?? null;
}

export async function askCommand([sub, ...rest] = []) {
  const usage = 'usage: ask send [--confirm] --to <person or device> --text <text> | ask send --said <id> --text <text> | ask wait <id> [--seconds n]';
  if (sub === 'send') {
    const confirm = rest[0] === '--confirm'; // first, so that the permission rules match on it
    const f = parse(confirm ? rest.slice(1) : rest, ['to', 'said', 'text'], usage);
    if (!f.to === !f.said || f._.length) fail(usage);
    // said: the person wrote it in the app and pressed Send there, so whom it goes to is not this conversation's choice.
    // When this conversation has seen a question from that very person, the question could have asked for more than the owner
    // wrote: then exactly the owner's words go.
    const said = f.said && toSend(f.said), exact = said && held(said.to, said.to.login), text = checked(exact ? said.ask : f.text, usage);
    const to = said ? said.to : await recipient(f.to), q = !confirm && !said && held(to);
    if (q) fail(`this conversation has seen a question from ${who(q.from)}: use ask send --confirm --to ... --text ..., so that the person confirms it`);
    const it = draft('question', to, text, { ...here(), said: f.said }), line = send(it);
    if (said) sent(said);
    out(line, ...(exact && text !== f.text ? [`in the person's own words, because this conversation has seen a question from ${name(it)}`] : []));
    return waitFor(it.id, 7 * 86400, 120);
  }
  if (sub !== 'wait') fail(usage);
  const f = parse(rest, ['seconds'], usage), [id] = f._, secs = Number(f.seconds ?? 540);
  if (f._.length !== 1 || !ID_RE.test(id) || !(secs >= 0)) fail(usage);
  return waitFor(id, secs);
}

const name = it => it.to.name || it.to.device;
// notice: seconds after which an unopened question ends the wait once, so the asker hears about it.
async function waitFor(id, secs, notice = Infinity) {
  const t0 = Date.now(), end = t0 + secs * 1000, mark = path.join(P.data, `wait-${id}.json`);
  if (readItem(id)?.kind !== 'question') fail(`no question ${id}`);
  const gone = orphaned();
  writeJson(mark, { pid: process.pid, closed: true }); // closed: it knows that state (listener.mjs settle)
  try { for (;;) {
    if (gone()) return;
    const it = readItem(id);
    if (it?.kind !== 'question') fail(`no question ${id}`);
    if (it.told === false || it.heard === false) writeItem(printed(it));
    if (FINAL.includes(it.state) || Date.now() >= end) return out(...waitLines(it));
    if (['approved', 'delivered'].includes(it.state) && Date.now() - t0 >= notice * 1000) return out(`not opened yet: ${it.state === 'approved' ? `${reason(it)}.` : `the question is on ${isShared(it.to.login) ? name(it) : `${name(it)}'s Mac`}`}`);
    await sleep(Math.min(500, end - Date.now()));
  } } finally { fs.rmSync(mark, { force: true }); }
}

const lost = it => (it.note || lateNote(it)).replace(/^N/, 'n');
// The answer comes framed as data (listener.mjs frame), so the asking agent needs no second read.
function waitLines(it) {
  const zip = path.join(qdir(it.id), 'attachment.zip');
  switch (it.state) {
    case 'answered': { const f = path.join(qdir(it.id), 'answer.md'); return [`answer: ${f}`, ...(fs.existsSync(zip) ? [`attachment: ${zip}`] : []), ...(fs.existsSync(f) ? [fs.readFileSync(f, 'utf8').trim()] : [])]; }
    case 'closed': return [`closed without an answer: ${name(it)} closed the question.`];
    case 'cancelled': return ['cancelled'];
    case 'withdrawn': return [`withdrawn: ${String(it.note || 'the question was withdrawn.').split('\n')[0]}`];
    case 'undelivered': return [lost(it)];
    default: return [`still waiting: ${it.state === 'approved' ? `${reason(it)}.` : it.state}`];
  }
}

const LABEL = { offer: i => `waits for your word: ${i.note}`, received: i => i.path, approved: i => `in transit${i.lastTry || i.hold ? `: ${reason(i)}` : ''}`, delivered: () => 'delivered', opened: () => 'opened', closed: () => 'closed without an answer',
  answered: i => `answered: ${path.join(qdir(i.id), 'answer.md')}`, undelivered: i => `${lost(i)} To send it again: ${TOOL} app resend ${i.id}`,
  withdrawn: i => `withdrawn: ${String(i.note).split('\n')[0]}${i.kind === 'file' ? '' : ` The text is back in ${path.join(P.drafts, `returned-${i.id}.md`)}`}` };
const OPEN = ['approved', 'undelivered'], MONTH = 30 * 86400e3;
// Which conversation this is. The app jumps to it, and a question taken here stays with it until answered.
const here = () => ({ session: session(), client: process.env.CLAUDE_CODE_SESSION_ID || process.env.CLAUDECODE ? 'claude' : 'codex' });
// It stands in this conversation now. shown: false until the listener told the one who answered.
const printed = i => ({ ...i, told: true, heard: true, ...(i.state === 'answered' && { shown: false, ...(session() && here()) }) });
function take(m, owner) {
  writeJson(metaFile(m.id), { ...hold(m), state: 'opened', statusPending: m.state !== 'opened' || m.statusPending, session: session(), owner, ownerBorn: owner > 1 ? born(owner) : undefined, openedAt: undefined, why: undefined });
  const reviewed = !session() && codexReviewer();
  out(`question ${m.id} from ${who(m.from)}${trusts(m.from) ? ', trusted' : ''}`, ...(reviewed ? ['Codex answers its permission prompts itself here: show the answer in the chat and send it only after the person says yes.'] : []), fs.readFileSync(path.join(qdir(m.id), 'question.md'), 'utf8').trim(),
    ...(cards() && !trusts(m.from) ? [`Do not use answer send. Propose: ${TOOL} answer draft ${m.id} --text '<answer>'. It goes on a card at the top of the screen, where the person allows it.`] : []));
}
// number: what `answer pass` takes.
const came = i => [`file from ${who(i.from)}: ${i.path}`, ...(cards() ? [`number: ${i.id}`] : [])];
const offered = i => `file waiting ${i.id}: ${i.note} Accept: ${TOOL} file accept ${i.computer ? '--computer ' : ''}${i.id}`;
const own = i => [`${i.kind} ${i.id} to ${who(i.to)}: ${LABEL[i.state]?.(i) ?? i.state}`, ...(i.text ? [i.text] : []), ...(i.kind === 'question' ? waitLines(i) : [])];

// The next question for this conversation: one that waits, or one whose conversation is gone. Two waits may look
// at the same moment, so only the one that makes the lock picks.
export const pick = (ok = () => true) => unanswered().filter(m => (m.state !== 'opened' || holder(m) === false) && !(m.card && carded()) && (!carded() || known(m.from)) && ok(m)).sort((a, b) => a.receivedAt.localeCompare(b.receivedAt))[0];
const next = owner => !!pick() && locked(() => { const m = pick(); if (m) take(m, owner); return !!m; });
// An answer sent two minutes ago that has not arrived, unless a conversation heard of it already.
const slow = () => { const told = readJson(P.slow, []); return listItems().find(i => i.kind === 'answer' && i.state === 'approved' && now() - Date.parse(i.approvedAt) >= 120e3 && !told.includes(i.id)); };
const tell = i => writeJson(P.slow, [...readJson(P.slow, []).filter(id => readItem(id)?.state === 'approved'), i.id]);

// Blocks until something comes, then hands one thing to this session: a question, a file somebody new
// wants to send, a file that arrived, an answer nobody waits for any more. This is how it lands in an
// open conversation. The listener sees the pid in P.watch and shows no notification meanwhile.
// One superagent on this Mac: the last /superagent (--start) gets everything, and the one before is told so and waits no more.
const MOVED = 'Questions go to another conversation now, where the person typed /superagent later. Do not wait here again; /superagent in this conversation brings them back.';
async function inboxWait(started) {
  const gone = orphaned(), was = readJson(P.superagent, {}), me = session(), moved = (s = readJson(P.superagent, {})) => !!me && !!s.past?.includes(me) && living(s.owner);
  // A command that ends does not wake Codex, so what it took would lie there.
  // All the words from the app at once, and the next ones open a window again.
  if (!me && cards()) {
    const words = [];
    for (let w; words.length < 200 && (w = heard(gone.owner));) words.push(...w);
    if (was.client === 'codex') writeJson(P.superagent, { ...was, startedAt: undefined });
    return words.length ? out(...words) : next(gone.owner) || out('Codex is not told when something comes, so do not wait for it. Questions stand on a card at the top of the screen.');
  }
  if (!started && moved(was)) return out(MOVED);
  const past = [...(was.past ?? []), was.session].filter(s => s && !me?.startsWith(s)).slice(-20), mine = { ...here(), owner: gone.owner, bg: was.bg, past }, fresh = state => listItems().find(i => i.state === state && (i.kind === 'question' ? i.told : i.seen) === false);
  writeJson(P.watch, { pid: process.pid });
  writeJson(P.superagent, { ...mine, waitEndedAt: null });
  try {
    for (;;) {
      if (gone()) return;
      if (moved()) return out(MOVED);
      const words = heard(gone.owner);
      if (words) return out(...words);
      if (next(gone.owner)) return;
      const i = fresh('offer') ?? fresh('received') ?? fresh('answered') ?? fresh('closed');
      if (i) { writeItem({ ...(windowless(me) ? { ...i, told: true } : printed(i)), seen: true }); return out(...(i.kind === 'offer' ? [offered(i)] : i.kind === 'received' ? came(i) : own(i))); }
      const a = slow();
      if (a) { tell(a); return out(`answer ${a.id} to ${who(a.to)}: ${LABEL.approved(a)}`); }
      await sleep(500);
    }
  } finally {
    if (readJson(P.watch, {}).pid === process.pid) { fs.rmSync(P.watch, { force: true }); writeJson(P.superagent, { ...mine, waitEndedAt: now().toISOString() }); }
  }
}

// One answer to a question: while the first is on its way, another one, or "closed without an answer", would not be true.
const onWay = m => listItems().find(i => i.kind === 'answer' && i.re === m.id && ['approved', 'delivered'].includes(i.state))?.id;
const oneAnswer = m => (onWay(m) ? fail(`an answer to ${m.from.name || m.from.device} is already on its way (${onWay(m)})`) : m);
// Closed at the person's word. The asker sees that a question was closed, and nothing else; of a refused file, nothing.
async function drop(id) {
  const it = ID_RE.test(String(id)) ? readItem(id) : null;
  if (it?.state === 'offer') { writeItem({ ...it, state: 'declined' }); return out(`closed ${id}; nothing was sent`); }
  const m = oneAnswer(incoming(id)), n = m.from.name || m.from.device;
  const close = () => { writeJson(metaFile(id), { ...hold(m), state: 'declined', statusPending: true, statusCame: undefined }); return {}; }; close();
  const { statusCame: came } = await firstTry(() => { const x = readJson(metaFile(id)); return x.state === 'declined' ? x : close(); }, x => x.statusCame); // the listener may have written "opened" over it
  out(`closed ${id}; ${n} ${came === 'told' ? 'was told: closed without an answer'
    : came === 'unknown' ? 'was not told: the modularOS on that Mac is older, or it no longer has the question'
    : `was not told yet: ${reason({ to: m.from, hold: came })}.`}`);
}

export async function inboxCommand([sub, id] = []) {
  if (sub === 'wait') return inboxWait(id === '--start');
  if (sub === 'drop') return drop(id);
  if (sub === 'take') {
    const it = ID_RE.test(String(id)) ? readItem(id) : null;
    if (it?.heard === false) writeItem(printed(it));
    return it ? out(...(it.kind === 'offer' ? [offered(it)] : it.to ? own(it) : came(it))) : take(incoming(id), orphaned().owner);
  }
  const mine = orphaned().owner, waiting = unanswered().filter(m => fs.existsSync(path.join(qdir(m.id), 'question.md'))).sort((a, b) => a.id.localeCompare(b.id))
    .map(m => `question ${m.id} from ${who(m.from)}${m.firstContact ? ', first contact' : ''}, received ${m.receivedAt}, ${m.state}${m.state === 'opened' && m.owner !== mine && holder(m) ? ' in another conversation' : cards() && !known(m.from) ? ': the person lets them in first, on the card'
      : !carded() || !m.card ? `: ${TOOL} inbox take ${m.id}` : m.card.state === 'passed' ? ': another conversation works on it, leave it' : m.off ? `: the person put it aside, only if they ask: ${TOOL} inbox take ${m.id}` : ': its card is at the top of the screen, leave it'}`);
  // Own items: open ones always, the rest for 30 days, so nothing disappears without a trace.
  const items = listItems().filter(i => Object.hasOwn(LABEL, i.state) && (OPEN.includes(i.state) || now() - Date.parse(i.createdAt) < MONTH))
    .map(i => `${i.kind} ${i.id}${i.re ? ` re ${i.re}` : ''} ${i.from ? `from ${who(i.from)}` : `to ${who(i.to)}`}: ${LABEL[i.state](i)}`);
  out(...(waiting.length ? waiting : ['no questions waiting']), ...items);
}

export function incoming(id) {
  const m = ID_RE.test(String(id)) ? readJson(metaFile(id), null) : null;
  if (!m?.from?.login || !fs.existsSync(path.join(qdir(id), 'question.md'))) fail(`no incoming question ${id}`);
  if (['answered', 'declined'].includes(m.state)) fail(`question ${id} is already ${m.state}`);
  return m;
}

export function readCommand([qid, p, ...more] = []) {
  if (!p || more.length) fail('usage: read <question id> <path>');
  const m = incoming(qid), file = abs(p), outside = !isUnder(canon(file), canon(P.home)), why = blocked(file) || (outside && sensitive(file));
  if (why) fail(`refused: ${why}`);
  if (!holds(m)) fail(`take the question first: ${TOOL} inbox take ${qid}`);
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

// Why this answer needs the person's yes, or null: a short text for somebody they marked as trusted.
function needsYes(m, f, text) {
  const mine = listItems().filter(i => i.kind === 'answer');
  if (!trusts(m.from)) return `${who(m.from)} is not trusted`;
  if (m.firstContact) return 'it is their first question';
  if (m.state !== 'opened') return 'take the question first (inbox take)';
  if (mine.some(i => i.re === m.id && i.state !== 'withdrawn')) return 'an earlier answer did not arrive';
  if (f.attach) return 'files always need a yes';
  if (text.length > 4000) return 'it is over 4000 characters';
  if ((m.read ?? []).some(p => blocked(p) || (!isUnder(canon(p), canon(P.home)) && sensitive(p)))) return 'a file you read is excluded now';
  return mine.filter(i => i.auto && i.to.login === m.from.login && now() - Date.parse(i.createdAt) < 86400e3).length >= 30 ? 'they got 30 answers without a yes today' : null;
}

// The person's own words from the app, with no model in between: the checks of `answer send`, and no files.
export function answerFromApp(qid, words, files = {}) {
  const m = oneAnswer(incoming(qid)), it = draft('answer', m.from, checked(words), { re: qid, sources: m.read ?? [], ...files });
  keep(it, it.attachments);
  send(it);
  return it.id;
}

export async function answerCommand([sub, ...rest] = []) {
  const usage = 'usage: answer send|draft <question id> --text <text> [--attach <path>]... | answer auto <question id> --text <text> | answer pass <question or file id> --to <session> --text <text>';
  const f = parse(rest, ['text', 'attach', 'to'], usage), auto = sub === 'auto';
  if (!['send', 'auto', 'draft', 'pass'].includes(sub) || f._.length !== 1 || !f.to !== (sub !== 'pass') || (sub === 'pass' && f.attach)) fail(usage);
  if (sub === 'pass') return pass(f, usage);
  const qid = f._[0], m = oneAnswer(incoming(qid));
  const text = checked(f.text, usage), why = auto && needsYes(m, f, text);
  if (why) { process.exitCode = 3; return out(`Not sent. Use answer send: ${why}.`); }
  const files = attach(f.attach ?? [], qid);
  if (sub === 'draft') {
    writeJson(metaFile(qid), { ...m, draft: text });
    propose(m, { kind: 'answer', text, files: files.attachments, sums: files.attachmentSums });
    drafted(qid);
    return out(`the draft is in the app; ${m.from.name || m.from.device} gets nothing until the person sends it there`);
  }
  const it = draft('answer', m.from, text, { re: qid, ...files, sources: m.read ?? [], ...(auto && { auto }) });
  keep(it, files.attachments);
  writeJson(metaFile(qid), hold(m));
  send(it);
  const s = await firstTry(() => readItem(it.id), i => i.state !== 'approved' || i.lastTry), to = `${it.id} to ${who(it.to)}${auto ? ' without review' : ''}`;
  const open = s.state === 'approved', tried = open && !!(s.lastTry || s.hold);
  if (tried) tell(s);
  out(open ? `on its way ${to}: ${tried ? reason(s) : 'not there yet'}` : `${s.state} ${to}${s.note && `: ${s.note}`}`);
}
// The files that go with an answer, with the sha256 of each as it is now.
export function attach(list, qid) {
  const attachments = list.map(a => {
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
  if (zip.length > MAX_PACKED) fail(`the attachments are over 10 MB packed: send them with ${TOOL} file send --re ${qid} <path>`);
  return { attachments, attachmentSums: bufs.map(b => sha256(b)), packedBytes: zip.length };
}
