#!/usr/bin/env node
// The one background process (LaunchAgent ai.modularos.engine). Listens on this Mac's Tailscale address
// only, turns the helper's gesture files into state changes, runs the send-time gate (R9) before
// every attempt and delivers. Logs ids, sizes, times and states, never text (R12). An incoming
// question starts nothing but the helper (R1), and the superagent when the person's app shows its card (K0-161).
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { pathToFileURL } from 'node:url';
import { P, WIRE, VERSION, GENERATED } from './paths.mjs';
import { readJson, writeJson, atomicWrite, now, cut, io, testEnv, sha256, alive, unmark, KEEP } from './util.mjs';
import { collect } from './collect.mjs';
import { MAX_TEXT, MAX_PACKED, SENDING, qdir, metaFile, who, blocked, packFiles, fileBytes } from './ask.mjs';
import { receiveFile, offerComputer, accept, push, refusal } from './files.mjs';
import { copyOf, forget } from './outbox.mjs';
import { hello, letIn } from './people.mjs';
import { publish, unheard, wasAway, attend } from './app.mjs';
import { cards, windowless } from './card.mjs';
import { lately } from './lately.mjs';
import { build, haltBuild, lookForClient } from './build.mjs';
import { holdOf, lateNote } from './why.mjs';
import { workHello, workRequest, workStep } from './work.mjs';
import { delegateStep } from './delegate.mjs';
import { updateState, autoUpdate } from './update.mjs';
import { myKey, knownMacs, hint, afresh, meet, leave, mailboxes, takeBack, look } from './mailbox.mjs';
import { status, whois, trusted, isMac, port, ID_RE, newId, readItem, writeItem, listItems, questions, unanswered, holder, runHelper, httpJson, digest, refrain } from './tailnet.mjs';

const RETRY = Number(testEnv('MODULAROS_ENGINE_RETRY_MS')) || 60e3, DAY = 86400e3, HOUR = 3600e3, MAX_BODY = 65536, MAX_OPEN = 20; // open questions per sender
const LIMITS = { 'GET /v1/hello': 0, 'POST /v1/question': MAX_BODY, 'POST /v1/answer': MAX_BODY, 'POST /v1/status': MAX_BODY, 'POST /v1/attachment': MAX_PACKED, 'POST /v1/file': 0, 'GET /v1/work': 0, 'POST /v1/work': 0 };
const readMeta = id => { try { return readJson(metaFile(id), null); } catch { return null; } };
// Data from another person goes between markers (R5); marker look-alikes inside are broken up.
const frame = (kind, from, text) => `${GENERATED}\n<<<${kind} from ${who(from)}\n${unmark(text)}\n${kind}>>>\n`;

function log(...fields) {
  try {
    fs.mkdirSync(P.data, { recursive: true, mode: 0o700 });
    fs.appendFileSync(P.listenerLog, `${now().toISOString()} ${fields.join(' ')}\n`, { mode: 0o600 });
  } catch {}
}

// Retry spacing: 60 s of test time (MODULAROS_TEST_NOW) or of monotonic time, whichever passes first;
// a clock set back never stops retries.
const tries = new Map(), gone = new Set();
const due = key => { const t = tries.get(key), d = t && now() - t[0]; return !t || d >= RETRY || d < 0 || performance.now() - t[1] >= RETRY; };
const tried = key => tries.set(key, [now().getTime(), performance.now()]);
// null: nothing answered. 'old': a version this shared computer must not write to.
const post = async (peer, p, body) => { const no = await refrain(st.self, peer); return no !== undefined ? no : (await httpJson(peer, 'POST', p, body))?.status ?? null; };

// ---- server ----

function reply(res, code, json) {
  const body = json ? JSON.stringify(json) : '';
  res.writeHead(code, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body), connection: 'close' });
  res.end(body);
}

async function readBody(req, limit) {
  if (Number(req.headers['content-length']) > limit) return null;
  const chunks = [];
  let n = 0;
  try {
    for await (const c of req) { if ((n += c.length) > limit) return null; chunks.push(c); }
    return Buffer.concat(chunks);
  } catch { return null; }
}

// An answer, attachment or status counts only for our own question, sent to that same node.
// "answered" too, so a resend after a lost reply gets 200 again (and changes nothing). "closed" too: a late answer
// still counts. "approved" too: it may be there while this Mac thinks it is on its way (a lost reply, the mailbox).
function ours(id, node) {
  let it = null;
  try { it = ID_RE.test(String(id)) ? readItem(id) : null; } catch {}
  return it?.kind === 'question' && it.to?.node === node.id && ['approved', 'undelivered', 'delivered', 'opened', 'answered', 'closed'].includes(it.state) ? it : null;
}

// The person there answered our question, or closed it. When nobody waits for it any more (a question sent again
// after a day), the superagent gets it, or a notification.
// told: a conversation waits, so no other one takes it. heard: a conversation has really printed it.
function settle(it, state, note) {
  const mark = path.join(P.data, `wait-${it.id}.json`), awaited = alive(mark);
  // A wait begun before 3.0.2 goes on after the update and does not know "closed": it would take it and say nothing.
  const deaf = awaited && state === 'closed' && !readJson(mark, {}).closed;
  writeItem({ ...it, state, endedAt: now().toISOString(), told: awaited, heard: false, note });
  if (deaf || (!awaited && !watched())) runHelper('info', it.id);
}
// A conversation waits where the person sees what it prints.
const watched = () => alive(P.watch) && !windowless(readJson(P.superagent, {}).session);

function receive(j, node) {
  // meta.json is written last: with it the question is complete (a resend after a lost reply gets 200),
  // without it an interrupted write is written again.
  const m = fs.existsSync(qdir(j.id)) && readMeta(j.id);
  if (m) return m.from?.node === node.id ? 200 : 409;
  const all = questions();
  if (all.filter(x => x.from.node === node.id && ['waiting', 'later', 'opened'].includes(x.state)).length >= MAX_OPEN) { log('too-many', node.id); return 429; }
  const firstContact = !all.some(x => x.from.login === node.login);
  const from = { node: node.id, login: node.login, name: node.name, device: node.device };
  atomicWrite(path.join(qdir(j.id), 'question.md'), frame('QUESTION', from, j.text.trim()));
  writeJson(metaFile(j.id), { id: j.id, from, receivedAt: now().toISOString(), firstContact, state: 'waiting', read: [] });
  log('question-in', j.id, j.text.length);
  // The conversation where /superagent runs takes it from its inbox wait. Without one: a superagent of its own and a card
  // (app.mjs attend), or, with no app that shows cards, a notification.
  if (alive(P.watch) || cards()) routed.set(j.id, performance.now()); else runHelper('notify', j.id);
  return 200;
}
// Left to an open session or to a card. Not taken within 10 seconds, or the app is closed since then: a notification after all.
const routed = new Map();
function unclaimed() {
  for (const [id, t] of routed) {
    const m = readMeta(id);
    if (m?.state !== 'waiting' && (m?.state !== 'opened' || !(cards() || m.card || windowless(m.session)))) routed.delete(id);
    else if (cards()) routed.set(id, performance.now());
    else if (performance.now() - t > 10e3) { routed.delete(id); if (!m.off && unanswered().some(x => x.id === id)) runHelper('notify', id); }
  }
}

const filed = { log, notify: id => { if (!watched() || readItem(id).state === 'offer') runHelper('info', id); } };

// Also of scripts/box.mjs --work, for the questions and files of people.
export async function handle(req, res) {
  // Identity only from the socket's address (never headers): a person's device in this tailnet.
  const node = whois(String(req.socket.remoteAddress).replace(/^::ffff:/, ''));
  if (!trusted(node) || !node.id) { log('refused', 403); return reply(res, 403); }
  const url = new URL(req.url, 'http://x'), route = `${req.method} ${url.pathname}`;
  if (!Object.hasOwn(LIMITS, route)) return reply(res, 404); // R4: nothing else is served
  if (route === 'GET /v1/hello') { hint(node, url.searchParams.get('key')); return reply(res, 200, { program: WIRE, v: 1, version: VERSION, key: myKey(), work: workHello(node), people: true }); }
  // Origin: a web page opened on that Mac sends it, not its person. Not a Mac: a shared computer. It may ask for the
  // person's yes; with it, it may ask questions and send files, never work.
  const asks = ['/v1/question', '/v1/file'].includes(url.pathname), known = letIn(node.login);
  if (req.headers.origin || (!isMac(node) && (url.pathname === '/v1/work' || !(known || asks)))) { log('refused', 403); return reply(res, 403); }
  if (!known) return reply(res, offerComputer(node, filed.notify));
  const idle = () => req.socket.setTimeout(60e3, () => req.destroy()), bytes = () => { idle(); if (req.headers.expect) res.writeContinue(); return req; };
  if (route === 'POST /v1/file') {
    const code = await receiveFile({ name: url.searchParams.get('name'), sum: url.searchParams.get('sum'), size: Number(req.headers['content-length']) }, node, bytes, filed);
    return reply(res, code, code === 200 && { ok: true });
  }
  if (url.pathname === '/v1/work') {
    const r = await workRequest(node, Object.fromEntries(url.searchParams), req.method, Number(req.headers['content-length']), bytes);
    if (r.status === 403) log('refused', 403);
    if (!r.file) return reply(res, r.status, r.json);
    idle();
    res.writeHead(r.status, { 'content-type': 'application/gzip', 'content-length': r.size, connection: 'close' });
    return pipeline(fs.createReadStream(r.file), res);
  }
  // An attachment is read only for our own question: no 10 MB body is held for anyone else.
  const att = route === 'POST /v1/attachment' && ours(url.searchParams.get('id'), node);
  if (route === 'POST /v1/attachment' && !att) return reply(res, 404);
  const body = await readBody(req, LIMITS[route]);
  if (!body) { log('too-large', url.pathname); return reply(res, 413); }
  if (att) {
    const it = ours(att.id, node);
    if (!it || !body.length) return reply(res, 404);
    if (it.state !== 'answered') atomicWrite(path.join(qdir(it.id), 'attachment.zip'), body);
    log('attachment-in', it.id, body.length);
    return reply(res, 200, { ok: true });
  }
  let j = null;
  try { j = JSON.parse(body.toString('utf8')); } catch {}
  const code = await take(node, url.pathname, j);
  return reply(res, code, code === 200 && { ok: true });
}

// Anything from another Mac, straight or out of the mailbox (then with at, and blob: its file or attachment).
async function take(node, route, j, blob, at) {
  if (route === '/v1/file' && blob) return receiveFile({ ...j, size: blob.size, at }, node, blob.read, filed);
  if (!j || !ID_RE.test(String(j.id))) return 400;
  if (route === '/v1/status' && j.state === 'shown') { // our answer stands in a conversation there
    const a = listItems().find(i => i.kind === 'answer' && i.re === j.id && i.to.node === node.id && ['approved', 'delivered'].includes(i.state));
    if (a) writeItem({ ...a, shownAt: a.shownAt ?? now().toISOString() });
    return a ? 200 : 404;
  }
  if (route === '/v1/status') {
    const it = ours(j.id, node);
    if (!it || it.state === 'answered' || !['opened', 'closed'].includes(j.state)) return 404;
    if (it.state !== 'closed' && j.state === 'closed') settle(it, 'closed', `${who(node)} closed your question without an answer.`);
    else if (!['opened', 'closed'].includes(it.state)) writeItem({ ...it, state: 'opened' });
    log(j.state, it.id);
    return 200;
  }
  if (typeof j.text !== 'string' || !j.text.trim() || j.text.length > MAX_TEXT || blob?.size > MAX_PACKED) return 400;
  if (route === '/v1/question') return receive(j, node);
  if (route !== '/v1/answer' || !ours(j.id, node)) return 404;
  const zip = blob && Buffer.concat(await Array.fromAsync(blob.read())), it = ours(j.id, node);
  if (it.state === 'answered') return 200; // already here: never overwritten
  if (zip) atomicWrite(path.join(qdir(it.id), 'attachment.zip'), zip);
  atomicWrite(path.join(qdir(it.id), 'answer.md'), frame('ANSWER', node, j.text.trim()));
  settle(it, 'answered', `${who(node)} answered your question.`);
  log('answer-in', it.id, j.text.length);
  return 200;
}

let server = null, boundIp = null, bindFailed = false, timer = null, shown = null, running = null;
// Only this Mac's Tailscale IPv4; without one, nothing listens and the next tick tries again.
async function bind(ip) {
  if (server && boundIp === ip) return;
  if (server) { server.close(); server.closeAllConnections(); server = null; boundIp = null; }
  if (!ip) return;
  const on = (req, res) => {
    const t = setTimeout(() => !/^\/v1\/(file|work)\?/.test(req.url) && req.destroy(), 120000); // a 10 MB attachment on a slow link; a file and /delegate have their own idle limit
    res.on('close', () => clearTimeout(t));
    handle(req, res).catch(() => (res.headersSent ? res.destroy() : reply(res, 500)));
  };
  const s = http.createServer(on).on('checkContinue', on); // a refused file is refused before its body
  s.requestTimeout = 0;
  s.maxConnections = 32;
  s.headersTimeout = 10000;
  const ok = await new Promise(r => { s.once('listening', () => r(true)); s.once('error', () => r(false)); s.listen(port(), ip); });
  if (!ok) { s.close(); if (!bindFailed) log('listen-failed', port()); bindFailed = true; return; }
  s.on('error', () => {});
  server = s; boundIp = ip; bindFailed = false;
  log('listening', ip, port());
}

// ---- gestures (written only by the helper) ----

function gesture(kind, id, content) {
  if (kind === 'accept') { accept(id, true); tries.delete('mailbox'); return log('accepted', id); }
  if (kind === 'send') {
    const it = readItem(id), [time, dg] = content.split(' ');
    if (it?.state !== 'undelivered') return log('ignored', kind, id);
    // "Send again" sends exactly what was approved: the digest must match the item now and then.
    if (dg !== digest(it) || dg !== it.approvedDigest) return end(it, 'withdrawn', `Not sent: your ${it.kind} to ${it.to?.name} changed after you approved it.`);
    // Already answered another way, or a newer answer is on its way.
    if (it.kind === 'answer' && (readMeta(it.re)?.state === 'answered' || listItems().some(i => i.kind === 'answer' && i.re === it.re && i.state === 'approved'))) return log('ignored', kind, id);
    const t = Date.parse(time), at = t <= now().getTime() ? new Date(t) : now(); // the gesture's own time starts the three days
    writeItem({ ...it, state: 'approved', approvedAt: at.toISOString(), approvedDigest: dg, lastTry: null, hold: undefined, boxed: undefined, asked: undefined, backNotified: false, note: '' });
    tries.delete(id);
    return log('approved', id);
  }
  const m = readMeta(id);
  if (!m?.from || ['answered', 'declined'].includes(m.state)) return log('ignored', kind, id);
  // Later on an old notification takes nothing from the conversation that has the question by now.
  if (kind === 'later' && (m.state !== 'opened' || holder(m) === false)) writeJson(metaFile(id), { ...m, state: 'later' });
  // The click opens a conversation that takes the question; openedAt gives it ten minutes to come (holder).
  if (kind === 'open') writeJson(metaFile(id), { ...m, state: 'opened', statusPending: true, ...((m.state !== 'opened' || holder(m) === false) && { owner: undefined, session: undefined, openedAt: now().toISOString() }) });
  if (kind === 'reply') {
    // The person's own text sent from the notification field: that gesture is the approval (R2).
    const text = cut(content.trim(), MAX_TEXT), t = now().toISOString();
    if (!text || listItems().some(i => i.kind === 'answer' && i.re === id && ['approved', 'delivered'].includes(i.state))) return log('ignored', kind, id);
    const a = { ...SENDING, id: newId(), kind: 'answer', re: id, to: m.from, text, createdAt: t, state: 'approved', approvedAt: t };
    writeItem({ ...a, approvedDigest: digest(a) });
    return log('approved', a.id, 're', id, text.length);
  }
  log(kind, id);
}

function gestures() {
  for (const f of fs.existsSync(P.queue) ? fs.readdirSync(P.queue).sort() : []) {
    const g = /^(?:reply-([0-9a-f]{12})\.txt|([0-9a-f]{12})\.(send|open|later|accept))$/.exec(f);
    if (!g) continue;
    const file = path.join(P.queue, f);
    try { gesture(g[3] ?? 'reply', g[1] ?? g[2], fs.readFileSync(file, 'utf8')); } catch { log('gesture-failed', g[3] ?? 'reply', g[1] ?? g[2]); }
    fs.rmSync(file, { force: true });
  }
}

// ---- delivery ----

// The person gets one sentence. Undelivered: everything stays in the queue for 30 days, so "Send again"
// sends exactly what was approved. Withdrawn: it never goes out, and a text goes back to drafts/.
function end(it, state, note, quiet = false) {
  if (it.maybe) takeBack(st, it.maybe, it.to.node, letterOf(it));
  const text = state === 'withdrawn' && it.kind !== 'file';
  if (text) atomicWrite(path.join(P.drafts, `returned-${it.id}.md`), `${it.text}\n`);
  if (state === 'withdrawn') forget(it.id);
  writeItem({ ...it, state, note, endedAt: now().toISOString(), ...(text && { text: '' }) });
  log(state, it.id);
  if (!quiet) runHelper('info', it.id);
}

const letterOf = it => `${it.kind}-${it.id}`;
// Under three days a mailbox may still hand it over: nobody says "not sent" before it is out of there. Else again in a minute.
async function withdraw(it, note) {
  if (it.maybe && now() - Date.parse(it.approvedAt) < KEEP) {
    tried(it.id);
    const out = await takeBack(st, it.maybe, it.to.node, letterOf(it));
    if (readItem(it.id)?.state !== 'approved') return; // it arrived meanwhile
    if (!out) return writeItem({ ...it, hold: 'box', pull: true });
  }
  end({ ...it, boxed: undefined, maybe: undefined }, 'withdrawn', note);
}
async function deliver(it, list) {
  // R9, before every attempt: 1 exclusions, 2 recipient still in the tailnet, 3 under three days since Send.
  // Then: the item is still what Send approved.
  if ([...it.sources, ...it.attachments].some(p => blocked(p, it.attachments.includes(p), it.kind === 'file'))) {
    return withdraw(it, `Not sent: a file your ${it.kind} to ${it.to.name} used is now excluded.`);
  }
  const peer = list.find(p => p.id === it.to.node);
  if (!peer) {
    if (!gone.has(it.id)) return gone.add(it.id); // one failed tailscale call is not a removal: confirm on the next tick
    return withdraw(it, `Not sent: ${it.to.name} left your network (${it.to.device}).`);
  }
  gone.delete(it.id);
  if (peer.login !== it.to.login) return withdraw(it, `Not sent: the Mac ${it.to.device} no longer belongs to ${it.to.name}.`);
  if (now() - Date.parse(it.approvedAt) >= KEEP) {
    // No try for an hour although one is due every minute: this Mac slept, whatever the last one said.
    // A file their Mac did ask about was not accepted, also when that Mac is off by now.
    if (!it.boxed && it.lastTry && now() - Date.parse(it.lastTry) > HOUR) it.hold = 'self';
    else if (it.asked && it.hold !== 'self') it.hold = 'accept';
    else if (it.boxed) it.hold = 'box';
    return end(it, 'undelivered', lateNote(it));
  }
  if (digest(it) !== it.approvedDigest) return withdraw(it, `Not sent: your ${it.kind} to ${it.to.name} changed after Send.`);
  if (it.kind === 'answer' && readMeta(it.re)?.state === 'answered') return withdraw(it, `Not sent: ${it.to.name} already got an answer to this question.`); // from the notification, or two at one moment
  tried(it.id);
  let code, letter; // letter: the same for the mailbox, when nothing answers
  if (it.kind === 'file') {
    code = await push(st.self, peer, { file: copyOf(it, 0), name: it.name, size: it.size, sum: it.sum });
    const why = refusal(code, it);
    if (why) return withdraw(it, `Not sent: ${why}.`);
    letter = ['/v1/file', { name: it.name, sum: it.sum }, it.size, () => fs.createReadStream(copyOf(it, 0))];
  } else if (it.kind === 'question') code = await post(peer, ...(letter = ['/v1/question', { id: it.id, text: it.text }]));
  else {
    // Packed only now, after the gate, from plain files that still have the sha256 the window approved.
    const bufs = it.attachments.map((_, i) => fileBytes(copyOf(it, i)));
    if (bufs.some((b, i) => !b || sha256(b) !== it.attachmentSums?.[i])) return withdraw(it, `Not sent: a file attached for ${it.to.name} changed after Send.`);
    const zip = it.attachments.length ? packFiles(it.attachments, bufs) : null;
    if (it.attachments.length && (!zip || zip.length > MAX_PACKED)) return withdraw(it, `Not sent: the attachments for ${it.to.name} could not be packed under 10 MB.`);
    code = zip ? await post(peer, `/v1/attachment?id=${it.re}`, zip) : 200;
    letter = ['/v1/answer', { id: it.re, text: it.text }, zip?.length, zip && (() => Readable.from([zip]))];
    if (code === 200) code = await post(peer, letter[0], letter[1]);
  }
  // maybe: the mailboxes that can have it, boxed: the ones that said so.
  const maybe = code === null ? [...new Set([...it.maybe ?? [], ...mailboxes(st, peer.id)])] : [];
  if (maybe.length > (it.maybe?.length ?? 0)) { if (readItem(it.id)?.state !== 'approved') return; writeItem(it = { ...it, maybe }); }
  const left = code === null ? await leave(st, peer.id, letterOf(it), it.approvedAt, ...letter) : [], boxed = [...new Set([...it.boxed ?? [], ...left])];
  if (readItem(it.id)?.state !== 'approved') return; // while this try ran, its person closed the question there
  const t = now().toISOString();
  if (code !== 200) {
    const hold = left[0] || (it.boxed && st.self?.online === false) ? 'box' : holdOf(code, it.kind, peer, st.self);
    writeItem({ ...it, lastTry: t, hold, boxed: boxed[0] && boxed, pull: undefined, asked: it.asked || code === 428 });
    return log('not-reached', it.id, hold ?? `http-${code}`);
  }
  if (it.maybe) takeBack(st, it.maybe, peer.id, letterOf(it));
  arrived(it, t);
}

function arrived(it, t) {
  writeItem({ ...it, state: 'delivered', deliveredAt: t, lastTry: t, hold: undefined, boxed: undefined, maybe: undefined, note: '' });
  forget(it.id);
  fs.appendFileSync(P.sentLog, `${t} ${it.kind} ${it.id} to ${it.to.login} ${it.to.device} ${it.kind === 'file' ? `${it.size} bytes` : `${it.text.length} chars ${it.attachments.length} files`}${it.auto ? ' without review' : ''}\n`, { mode: 0o600 });
  if (it.kind === 'answer') {
    const m = readMeta(it.re), old = listItems().filter(i => i.kind === 'answer' && i.re === it.re && i.state === 'undelivered');
    if (m) writeJson(metaFile(it.re), { ...m, state: 'answered' });
    for (const i of old) end(i, 'withdrawn', `Not sent: ${it.to.name} got a newer answer.`, true);
  }
  log('delivered', it.id, it.size ?? it.text.length);
}

// Their Mac took our letter out of the mailbox, and says so itself: the receipt is sealed like the letter.
function receipt(node, name, code) {
  const [kind, id] = name.split('-'), m = kind === word(readMeta(id)) && readMeta(id), it = readItem(id);
  if (m?.statusPending && m.from.node === node.id) writeJson(metaFile(id), { ...m, statusPending: false, statusCame: code === 200 ? 'told' : 'unknown' });
  if (it?.kind !== kind || it.to?.node !== node.id || !['approved', 'undelivered', 'withdrawn'].includes(it.state)) return; // withdrawn: they took it just before
  const why = kind === 'file' && refusal(code, it);
  if (code === 200) {
    arrived(it, now().toISOString());
    if (it.state !== 'withdrawn') return;
    writeItem({ ...readItem(id), note: `It did arrive: ${it.to.name}'s Mac had already taken the ${kind} when it was taken back.` });
    runHelper('info', id); // the person read "Not sent"
  } else if (why && it.state !== 'withdrawn') end(it, 'withdrawn', `Not sent: ${why}.`);
}

// "opened" and "closed" go back to the asker: the word alone, no reason. 404 ends it: that Mac has no such question,
// or a version before 3.0.2, which knows only "opened". statusCame is for the conversation that closed it (ask.mjs).
const word = m => (m?.state === 'declined' ? 'closed' : 'opened');
async function tellAsker(m, list) {
  const state = word(m), key = `${state} ${m.id}`, peer = list.find(p => p.id === m.from.node);
  if (!peer || !due(key)) return;
  tried(key);
  const say = ['/v1/status', { id: m.id, state }], code = await post(peer, ...say), over = { 200: 'told', 404: 'unknown' }[code];
  const left = code === null ? await leave(st, peer.id, `${state}-${m.id}`, now().toISOString(), ...say) : [], cur = readMeta(m.id);
  const came = over ?? (left[0] && 'box') ?? holdOf(code, 'status', peer, st.self) ?? `http-${code}`;
  if (!cur?.statusPending || word(cur) !== state || (!over && cur.statusCame === came)) return; // closed meanwhile: that word goes out next
  writeJson(metaFile(m.id), { ...cur, statusPending: !over, statusCame: came });
  log('status', key, came);
}
// "shown" goes to the one who answered: a conversation here printed it. Straight only, and any reply ends it: a version
// before 3.3 does not know the word (404).
async function tellShown(i, list) {
  const peer = list.find(p => p.id === i.to.node && p.online), key = `shown ${i.id}`;
  if (!peer || !due(key)) return;
  tried(key);
  if (await post(peer, '/v1/status', { id: i.id, state: 'shown' }) !== null) writeItem({ ...readItem(i.id), shown: undefined });
}
// All at once: a Mac that does not answer takes five seconds each time.
const statuses = list => Promise.all([...questions().filter(m => m.statusPending).map(m => tellAsker(m, list)), ...listItems().filter(i => i.shown === false).map(i => tellShown(i, list))]);

// Somebody we could not reach for a day is back: on the network and answering. Said once per return.
const reached = new Map();
async function returns(list) {
  const lost = listItems().filter(i => i.state === 'undelivered' && i.hold !== 'accept');
  for (const n of reached.keys()) if (!lost.some(i => i.to.node === n)) reached.delete(n);
  for (const node of new Set(lost.map(i => i.to.node))) {
    const mine = lost.filter(i => i.to.node === node), peer = list.find(p => p.id === node && p.online && p.login === mine[0].to.login);
    if (!peer) reached.set(node, false);
    else if (due(`b${node}`)) { tried(`b${node}`); reached.set(node, await hello(peer)); }
    if (peer && !reached.get(node)) continue; // on the network, not answering (yet)
    // Whatever stopped it that day: once its person is away, that is what stops it now.
    const news = mine.filter(i => (peer ? wasAway(i) && !i.backNotified : i.backNotified || i.hold !== 'offline'));
    for (const i of news) writeItem({ ...i, backNotified: !!peer, ...(!peer && { hold: 'offline' }) });
    if (peer && news.length) runHelper('back', news[0].id);
  }
}
const backNow = () => new Set([...reached].filter(([, ok]) => ok).map(([n]) => n));

// Once a day: collect (only when the person consented) and notify again about waiting questions.
function daily(log) {
  const last = readJson(P.listenerState, {})?.lastDaily, d = now() - Date.parse(last);
  if (d >= 0 && d < DAY) return; // a clock set back runs it, it never stops it
  writeJson(P.listenerState, { ...readJson(P.listenerState, {}), lastDaily: now().toISOString() });
  if (readJson(P.collectState, null)?.initialised) {
    try { collect(); log('collected'); } catch { log('collect-failed'); }
  }
  if (!cards()) for (const m of unanswered()) if (m.state !== 'opened' || !holder(m) || windowless(m.session)) runHelper('notify', m.id); // opened: its conversation is gone, or has no window
  autoUpdate();
  for (const it of listItems()) if (it.state === 'undelivered' && now() - Date.parse(it.approvedAt) > 30 * DAY) end(it, 'withdrawn', `Not delivered to ${it.to.name} in 30 days.`, true);
  return lately(log);
}

const each = (log, fns) => { for (const [name, fn] of Object.entries(fns)) try { fn()?.catch?.(() => log('error', name)); } catch { log('error', name); } };
// What a computer does without the network, at every tick.
export const localStep = log => each(log, { daily: () => daily(log), build: () => build(log), unheard, attend, work: () => workStep(log) });

// Whoever is slow holds up the ticks for three seconds, not longer: it goes on beside them.
const going = new Map(), brief = p => Promise.race([p, new Promise(r => setTimeout(r, 3000).unref())]);
let st = { network: 'no-tailscale', self: null, peers: [] }, off = 0, up = false, styleAsked = -Infinity;
// Something for somebody else is due now.
export const waits = () => listItems().some(i => i.state === 'approved' && due(i.id)) || questions().some(m => m.statusPending && due(`${word(m)} ${m.id}`));
// Who the app can name without a word between you: Macs that said they have modularOS, and accepted shared computers.
// Written down with this account, so that the names stay the same while there is no network.
function remember(me, list) {
  const keys = knownMacs(), s = readJson(P.listenerState, {}), login = me.login, team = list.filter(p => (isMac(p) ? keys.includes(p.id) : letIn(p.login))).map(p => ({ node: p.id, login: p.login, name: p.name, device: p.device }));
  if (JSON.stringify([s.login, s.team]) !== JSON.stringify([login, team])) writeJson(P.listenerState, { ...s, login, team });
}
// net, say: from scripts/box.mjs --work, which asks Tailscale and listens itself, and writes what happens elsewhere.
async function step(net, say = log) {
  st = net ?? status(); // one tailscale call per tick: self and peers agree
  const me = st.self;
  if (!net) await bind(me?.ip);
  // How notifications look is the person's choice in System Settings; the helper writes it down for the app.
  if (!net && performance.now() - styleAsked > 3600e3) { styleAsked = performance.now(); runHelper('check'); lookForClient().catch(() => log('error', 'client')); if (updateState()?.state === 'ready') autoUpdate(); }
  each(say, { gestures, unclaimed });
  localStep(say);
  off = me ? 0 : off + 1; // twice in a row: this Mac is off the network, not one slow call
  if (off > 1) for (const i of listItems()) if (i.state === 'approved' && !['self', 'box'].includes(i.hold)) { writeItem({ ...i, hold: 'self' }); log('not-reached', i.id, 'self'); }
  if (me?.online && !up) { tries.clear(); afresh(); } up = !!me?.online; // on the network again: try now, so that hold is not "self" for another minute
  if (!me) return; // tailscale not answering: no gate decision can be made now
  const list = st.peers.filter(trusted);
  remember(me, list);
  if (me.online && due('mailbox')) { tried('mailbox'); await meet(list, 3 * RETRY); await brief(look(st, list, take, receipt)); }
  const go = async its => { for (const it of its) { try { await deliver(it, list); } catch { log('error', 'deliver', it.id); } } };
  const ready = listItems().filter(i => i.state === 'approved' && due(i.id));
  // One after another for each person. A big file takes minutes: files go beside the ticks, so that nothing waits for them.
  const sending = file => Object.entries(Object.groupBy(ready.filter(i => (i.kind === 'file') === file), i => `${file} ${i.to?.node}`)).filter(([n]) => !going.has(n))
    .map(([n, its]) => { const p = go(its).finally(() => going.delete(n)); going.set(n, p); return p; });
  sending(true);
  if (me.online && due('delegate') && !going.has('delegate')) {
    tried('delegate');
    going.set('delegate', delegateStep(list, log).catch(() => log('error', 'delegate')).finally(() => going.delete('delegate')));
  }
  await brief(Promise.all(sending(false)));
  await brief(statuses(list));
  if (me.online) await returns(list); // without the internet every other Mac looks away
}

const show = () => { try { publish(st, backNow()); } catch { log('error', 'app'); } };
export const tick = (...from) => (running ??= step(...from).catch(() => log('error', 'tick')).finally(() => { running = null; show(); }));

// This process is the one now. shared: on a computer several people use.
export function begin(shared) {
  writeJson(P.listenerState, { ...readJson(P.listenerState, {}), version: VERSION, pid: process.pid, shared, started: new Date().toISOString() }); // update.mjs waits for it
  for (const f of fs.existsSync(P.received) ? fs.readdirSync(P.received) : []) if (/^\.[0-9a-f]{12}\.part$/.test(f)) fs.rmSync(path.join(P.received, f)); // cut off with the process
}

export async function start() {
  begin();
  await tick();
  shown ??= setInterval(show, 10e3); // also while one tick waits for a slow Mac
  timer ??= setInterval(() => tick(), Number(testEnv('MODULAROS_ENGINE_TICK_MS')) || 2000);
}

export async function stop() {
  clearInterval(timer); clearInterval(shown);
  timer = shown = null;
  await haltBuild();
  await running;
  const s = server;
  server = null; boundIp = null;
  if (s) await new Promise(r => { s.close(r); s.closeAllConnections(); });
}

const main = process.argv[1] && import.meta.url === pathToFileURL(fs.realpathSync(process.argv[1])).href;
if (main) {
  io.write = () => {}; // collect and start speak to a conversation
  for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => stop().then(() => process.exit(0)));
  start();
}
