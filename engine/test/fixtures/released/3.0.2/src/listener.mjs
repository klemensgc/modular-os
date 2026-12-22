#!/usr/bin/env node
// The one background process (LaunchAgent ai.modularos.engine). Listens on this Mac's Tailscale address
// only, turns the helper's gesture files into state changes, runs the send-time gate (R9) before
// every attempt and delivers. Logs ids, sizes, times and states, never text (R12). An incoming
// question starts nothing but the helper (R1).
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { pathToFileURL } from 'node:url';
import { P, WIRE, VERSION, GENERATED } from './paths.mjs';
import { readJson, writeJson, atomicWrite, now, cut, io, testEnv, sha256, alive, unmark } from './util.mjs';
import { collect } from './collect.mjs';
import { MAX_TEXT, MAX_PACKED, qdir, metaFile, who, blocked, packFiles, fileBytes } from './ask.mjs';
import { receiveFile, accept, push, refusal } from './files.mjs';
import { copyOf, forget } from './outbox.mjs';
import { hello } from './people.mjs';
import { publish, unheard, wasAway } from './app.mjs';
import { holdOf, lateNote } from './why.mjs';
import { updateState, autoUpdate } from './update.mjs';
import { status, whois, trusted, port, ID_RE, newId, readItem, writeItem, listItems, questions, unanswered, holder, runHelper, httpJson, digest } from './tailnet.mjs';

const RETRY = Number(testEnv('MODULAROS_ENGINE_RETRY_MS')) || 60e3, DAY = 86400e3, HOUR = 3600e3, MAX_BODY = 65536, MAX_OPEN = 20; // open questions per sender
const LIMITS = { 'GET /v1/hello': 0, 'POST /v1/question': MAX_BODY, 'POST /v1/answer': MAX_BODY, 'POST /v1/status': MAX_BODY, 'POST /v1/attachment': MAX_PACKED, 'POST /v1/file': 0 };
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
const post = async (peer, p, body) => (await httpJson(peer, 'POST', p, body))?.status ?? null; // null: nothing answered

// ---- server ----

function reply(res, code, json) {
  const body = json ? JSON.stringify(json) : '';
  res.writeHead(code, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body), connection: 'close' });
  res.end(body);
}

function readBody(req, limit) {
  return new Promise(resolve => {
    if (Number(req.headers['content-length']) > limit) return resolve(null);
    const chunks = [];
    let n = 0;
    req.on('data', c => { n += c.length; if (n > limit) { resolve(null); req.destroy(); } else chunks.push(c); });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', () => resolve(null));
  });
}

// An answer, attachment or status counts only for our own question, sent to that same node.
// "answered" too, so a resend after a lost reply gets 200 again (and changes nothing). "closed" too: a late answer
// still counts. more: a status may come while this Mac thinks its question is on its way, after a lost reply.
function ours(id, node, more = []) {
  let it = null;
  try { it = ID_RE.test(String(id)) ? readItem(id) : null; } catch {}
  return it?.kind === 'question' && it.to?.node === node.id && ['delivered', 'opened', 'answered', 'closed', ...more].includes(it.state) ? it : null;
}

// The person there answered our question, or closed it. When nobody waits for it any more (a question sent again
// after a day), the superagent gets it, or a notification.
// told: a conversation waits, so no other one takes it. heard: a conversation has really printed it.
function settle(it, state, note) {
  const mark = path.join(P.data, `wait-${it.id}.json`), awaited = alive(mark);
  // A wait begun before 3.0.2 goes on after the update and does not know "closed": it would take it and say nothing.
  const deaf = awaited && state === 'closed' && !readJson(mark, {}).closed;
  writeItem({ ...it, state, endedAt: now().toISOString(), told: awaited, heard: false, note });
  if (deaf || (!awaited && !alive(P.watch))) runHelper('info', it.id);
}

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
  // The conversation where /superagent runs takes it from its inbox wait; without one, a notification.
  if (alive(P.watch)) routed.set(j.id, performance.now()); else runHelper('notify', j.id);
  return 200;
}
const routed = new Map(); // left to an open session; not taken within 10 seconds: a notification after all
function unclaimed() {
  for (const [id, t] of routed) {
    if (readMeta(id)?.state !== 'waiting') routed.delete(id);
    else if (performance.now() - t > 10e3) { routed.delete(id); runHelper('notify', id); }
  }
}

async function handle(req, res) {
  // Identity only from the socket's address (never headers): a person's device in this tailnet.
  const node = whois(String(req.socket.remoteAddress).replace(/^::ffff:/, ''));
  if (!trusted(node) || !node.id) { log('refused', 403); return reply(res, 403); }
  const url = new URL(req.url, 'http://x'), route = `${req.method} ${url.pathname}`;
  if (!Object.hasOwn(LIMITS, route)) return reply(res, 404); // R4: nothing else is served
  if (route === 'GET /v1/hello') return reply(res, 200, { program: WIRE, v: 1, version: VERSION });
  if (route === 'POST /v1/file') return receiveFile(req, res, url, node, { reply, log, notify: id => { if (!alive(P.watch) || readItem(id).state === 'offer') runHelper('info', id); } });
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
  if (!j || !ID_RE.test(String(j.id))) return reply(res, 400);
  if (route === 'POST /v1/status') {
    const it = ours(j.id, node, ['approved', 'undelivered']);
    if (!it || it.state === 'answered' || !['opened', 'closed'].includes(j.state)) return reply(res, 404);
    if (it.state !== 'closed' && j.state === 'closed') settle(it, 'closed', `${who(node)} closed your question without an answer.`);
    else if (!['opened', 'closed'].includes(it.state)) writeItem({ ...it, state: 'opened' });
    log(j.state, it.id);
    return reply(res, 200, { ok: true });
  }
  if (typeof j.text !== 'string' || !j.text.trim() || j.text.length > MAX_TEXT) return reply(res, 400);
  if (route === 'POST /v1/question') { const code = receive(j, node); return reply(res, code, code === 200 && { ok: true }); }
  const it = ours(j.id, node);
  if (!it) return reply(res, 404);
  if (it.state === 'answered') return reply(res, 200, { ok: true }); // already here: never overwritten
  atomicWrite(path.join(qdir(it.id), 'answer.md'), frame('ANSWER', node, j.text.trim()));
  settle(it, 'answered', `${who(node)} answered your question.`);
  log('answer-in', it.id, j.text.length);
  return reply(res, 200, { ok: true });
}

let server = null, boundIp = null, bindFailed = false, timer = null, shown = null, running = null;
// Only this Mac's Tailscale IPv4; without one, nothing listens and the next tick tries again.
async function bind(ip) {
  if (server && boundIp === ip) return;
  if (server) { server.close(); server.closeAllConnections(); server = null; boundIp = null; }
  if (!ip) return;
  const on = (req, res) => {
    const t = setTimeout(() => !req.url.startsWith('/v1/file?') && req.destroy(), 120000); // a 10 MB attachment on a slow link; a file has its own idle limit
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
  if (kind === 'accept') { accept(id); return log('accepted', id); }
  if (kind === 'send') {
    const it = readItem(id), [time, dg] = content.split(' ');
    if (it?.state !== 'undelivered') return log('ignored', kind, id);
    // "Send again" sends exactly what was approved: the digest must match the item now and then.
    if (dg !== digest(it) || dg !== it.approvedDigest) return end(it, 'withdrawn', `Not sent: your ${it.kind} to ${it.to?.name} changed after you approved it.`);
    // Already answered another way, or a newer answer is on its way.
    if (it.kind === 'answer' && (readMeta(it.re)?.state === 'answered' || listItems().some(i => i.kind === 'answer' && i.re === it.re && i.state === 'approved'))) return log('ignored', kind, id);
    const t = Date.parse(time), at = t <= now().getTime() ? new Date(t) : now(); // the gesture's own time starts the 24 h
    writeItem({ ...it, state: 'approved', approvedAt: at.toISOString(), approvedDigest: dg, lastTry: null, hold: undefined, asked: undefined, backNotified: false, note: '' });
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
    const a = { id: newId(), kind: 'answer', re: id, to: { node: m.from.node, login: m.from.login, name: m.from.name, device: m.from.device },
      text, attachments: [], attachmentSums: [], sources: [], packedBytes: 0, createdAt: t, state: 'approved', approvedAt: t, deliveredAt: null, lastTry: null, note: '' };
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
  const text = state === 'withdrawn' && it.kind !== 'file';
  if (text) atomicWrite(path.join(P.drafts, `returned-${it.id}.md`), `${it.text}\n`);
  if (state === 'withdrawn') forget(it.id);
  writeItem({ ...it, state, note, endedAt: now().toISOString(), ...(text && { text: '' }) });
  log(state, it.id);
  if (!quiet) runHelper('info', it.id);
}

async function deliver(it, list) {
  // R9, before every attempt: 1 exclusions, 2 recipient still in the tailnet, 3 under 24 h since Send.
  // Then: the item is still what Send approved.
  if ([...it.sources, ...it.attachments].some(p => blocked(p, it.attachments.includes(p), it.kind === 'file'))) {
    return end(it, 'withdrawn', `Not sent: a file your ${it.kind} to ${it.to.name} used is now excluded.`);
  }
  const peer = list.find(p => p.id === it.to.node);
  if (!peer) {
    if (!gone.has(it.id)) return gone.add(it.id); // one failed tailscale call is not a removal: confirm on the next tick
    return end(it, 'withdrawn', `Not sent: ${it.to.name} left your network (${it.to.device}).`);
  }
  gone.delete(it.id);
  if (peer.login !== it.to.login) return end(it, 'withdrawn', `Not sent: the Mac ${it.to.device} no longer belongs to ${it.to.name}.`);
  if (now() - Date.parse(it.approvedAt) >= DAY) {
    // No try for an hour although one is due every minute: this Mac slept, whatever the last one said.
    // A file their Mac did ask about was not accepted, also when that Mac is off by now.
    if (it.lastTry && now() - Date.parse(it.lastTry) > HOUR) it.hold = 'self';
    else if (it.asked && it.hold !== 'self') it.hold = 'accept';
    return end(it, 'undelivered', lateNote(it));
  }
  if (digest(it) !== it.approvedDigest) return end(it, 'withdrawn', `Not sent: your ${it.kind} to ${it.to.name} changed after Send.`);
  if (it.kind === 'answer' && readMeta(it.re)?.state === 'answered') return end(it, 'withdrawn', `Not sent: ${it.to.name} already got an answer to this question.`); // from the notification, or two at one moment
  tried(it.id);
  let code;
  if (it.kind === 'file') {
    code = await push(peer, { file: copyOf(it, 0), name: it.name, size: it.size, sum: it.sum });
    const why = refusal(code, it);
    if (why) return end(it, 'withdrawn', `Not sent: ${why}.`);
  } else if (it.kind === 'question') code = await post(peer, '/v1/question', { id: it.id, text: it.text });
  else {
    // Packed only now, after the gate, from plain files that still have the sha256 the window approved.
    const bufs = it.attachments.map((_, i) => fileBytes(copyOf(it, i)));
    if (bufs.some((b, i) => !b || sha256(b) !== it.attachmentSums?.[i])) return end(it, 'withdrawn', `Not sent: a file attached for ${it.to.name} changed after Send.`);
    const zip = it.attachments.length ? packFiles(it.attachments, bufs) : null;
    if (it.attachments.length && (!zip || zip.length > MAX_PACKED)) return end(it, 'withdrawn', `Not sent: the attachments for ${it.to.name} could not be packed under 10 MB.`);
    code = zip ? await post(peer, `/v1/attachment?id=${it.re}`, zip) : 200;
    if (code === 200) code = await post(peer, '/v1/answer', { id: it.re, text: it.text });
  }
  if (readItem(it.id)?.state !== 'approved') return; // while this try ran, its person closed the question there
  const t = now().toISOString();
  if (code !== 200) { const hold = holdOf(code, it.kind, peer, st.self); writeItem({ ...it, lastTry: t, hold, asked: it.asked || code === 428 }); return log('not-reached', it.id, hold ?? `http-${code}`); }
  writeItem({ ...it, state: 'delivered', deliveredAt: t, lastTry: t, hold: undefined });
  forget(it.id);
  fs.appendFileSync(P.sentLog, `${t} ${it.kind} ${it.id} to ${it.to.login} ${it.to.device} ${it.kind === 'file' ? `${it.size} bytes` : `${it.text.length} chars ${it.attachments.length} files`}${it.auto ? ' without review' : ''}\n`, { mode: 0o600 });
  if (it.kind === 'answer') {
    const m = readMeta(it.re), old = listItems().filter(i => i.kind === 'answer' && i.re === it.re && i.state === 'undelivered');
    if (m) writeJson(metaFile(it.re), { ...m, state: 'answered' });
    for (const i of old) end(i, 'withdrawn', `Not sent: ${it.to.name} got a newer answer.`, true);
  }
  log('delivered', it.id, it.size ?? it.text.length);
}

// "opened" and "closed" go back to the asker: the word alone, no reason. 404 ends it: that Mac has no such question,
// or a version before 3.0.2, which knows only "opened". statusCame is for the conversation that closed it (ask.mjs).
const word = m => (m?.state === 'declined' ? 'closed' : 'opened');
async function tellAsker(m, list) {
  const state = word(m), key = `${state} ${m.id}`, peer = list.find(p => p.id === m.from.node);
  if (!peer || !due(key)) return;
  tried(key);
  const code = await post(peer, '/v1/status', { id: m.id, state }), over = { 200: 'told', 404: 'unknown' }[code], cur = readMeta(m.id);
  const came = over ?? holdOf(code, 'status', peer, st.self) ?? `http-${code}`;
  if (!cur || word(cur) !== state || (!over && cur.statusCame === came)) return; // closed meanwhile: that word goes out next
  writeJson(metaFile(m.id), { ...cur, statusPending: !over, statusCame: came });
  log('status', key, came);
}
// All at once: a Mac that does not answer takes five seconds each time.
const statuses = list => Promise.all(questions().filter(m => m.statusPending).map(m => tellAsker(m, list)));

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
function daily() {
  const last = readJson(P.listenerState, {})?.lastDaily, d = now() - Date.parse(last);
  if (d >= 0 && d < DAY) return; // a clock set back runs it, it never stops it
  writeJson(P.listenerState, { ...readJson(P.listenerState, {}), lastDaily: now().toISOString() });
  if (readJson(P.collectState, null)?.initialised) {
    const w = io.write;
    io.write = () => {};
    try { collect([]); log('collected'); } catch { log('collect-failed'); } finally { io.write = w; }
  }
  for (const m of unanswered()) if (m.state !== 'opened' || !holder(m)) runHelper('notify', m.id); // opened: its conversation is gone
  autoUpdate();
  for (const it of listItems()) if (it.state === 'undelivered' && now() - Date.parse(it.approvedAt) > 30 * DAY) end(it, 'withdrawn', `Not delivered to ${it.to.name} in 30 days.`, true);
}

let st = { network: 'no-tailscale', self: null, peers: [] }, files = null, off = 0, up = false, styleAsked = -Infinity;
async function step() {
  st = status(); // one tailscale call per tick: self and peers agree
  const me = st.self;
  await bind(me?.ip);
  // How notifications look is the person's choice in System Settings; the helper writes it down for the app.
  if (performance.now() - styleAsked > 3600e3) { styleAsked = performance.now(); runHelper('check'); if (updateState()?.state === 'ready') autoUpdate(); }
  for (const [name, fn] of [['gestures', gestures], ['daily', daily], ['unclaimed', unclaimed], ['unheard', unheard]]) { try { fn(); } catch { log('error', name); } }
  off = me ? 0 : off + 1; // twice in a row: this Mac is off the network, not one slow call
  if (off > 1) for (const i of listItems()) if (i.state === 'approved' && i.hold !== 'self') { writeItem({ ...i, hold: 'self' }); log('not-reached', i.id, 'self'); }
  if (me?.online && !up) tries.clear(); up = !!me?.online; // on the network again: try now, so that hold is not "self" for another minute
  if (!me) return; // tailscale not answering: no gate decision can be made now
  const list = st.peers.filter(trusted);
  const go = async its => { for (const it of its) { try { await deliver(it, list); } catch { log('error', 'deliver', it.id); } } };
  const ready = listItems().filter(i => i.state === 'approved' && due(i.id));
  await go(ready.filter(i => i.kind !== 'file'));
  // A big file takes minutes: it goes beside the ticks, one at a time, so that questions never wait for it.
  const next = ready.filter(i => i.kind === 'file');
  if (next.length) files ??= go(next).finally(() => { files = null; });
  await statuses(list);
  if (me.online) await returns(list); // without the internet every other Mac looks away
}

const show = () => { try { publish(st, backNow()); } catch { log('error', 'app'); } };
export const tick = () => (running ??= step().catch(() => log('error', 'tick')).finally(() => { running = null; show(); }));

export async function start() {
  writeJson(P.listenerState, { ...readJson(P.listenerState, {}), version: VERSION, pid: process.pid, started: new Date().toISOString() }); // update.mjs waits for it
  await tick();
  shown ??= setInterval(show, 10e3); // also while one tick waits for a slow Mac
  timer ??= setInterval(tick, Number(testEnv('MODULAROS_ENGINE_TICK_MS')) || 2000);
}

export async function stop() {
  clearInterval(timer); clearInterval(shown);
  timer = shown = null;
  await running;
  const s = server;
  server = null; boundIp = null;
  if (s) await new Promise(r => { s.close(r); s.closeAllConnections(); });
}

const main = process.argv[1] && import.meta.url === pathToFileURL(fs.realpathSync(process.argv[1])).href;
if (main) {
  for (const sig of ['SIGTERM', 'SIGINT']) process.on(sig, () => stop().then(() => process.exit(0)));
  start();
}
