#!/usr/bin/env node
// The one background process (LaunchAgent ai.modularos.c). Listens on this Mac's Tailscale address
// only, turns the helper's gesture files into state changes, runs the send-time gate (R9) before
// every attempt and delivers. Logs ids, sizes, times and states, never text (R12). An incoming
// question starts nothing but the helper (R1).
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { pathToFileURL } from 'node:url';
import { P, TOOL, GENERATED } from './paths.mjs';
import { readJson, writeJson, atomicWrite, now, cut, io, testEnv, sha256, alive } from './util.mjs';
import { collect } from './collect.mjs';
import { MAX_TEXT, MAX_PACKED, blocked, packFiles, fileBytes } from './ask.mjs';
import { receiveFile, accept } from './files.mjs';
import { status, whois, trusted, port, ID_RE, newId, readItem, writeItem, listItems, runHelper, httpJson, digest } from './tailnet.mjs';

const RETRY = 60e3, DAY = 86400e3, MAX_BODY = 65536, MAX_OPEN = 20; // open questions per sender
const LIMITS = { 'GET /v1/hello': 0, 'POST /v1/question': MAX_BODY, 'POST /v1/answer': MAX_BODY, 'POST /v1/status': MAX_BODY, 'POST /v1/attachment': MAX_PACKED, 'POST /v1/file': 0 };
const qdir = id => path.join(P.inbox, id);
const metaFile = id => path.join(qdir(id), 'meta.json');
const readMeta = id => { try { return readJson(metaFile(id), null); } catch { return null; } };
const inboxIds = () => (fs.existsSync(P.inbox) ? fs.readdirSync(P.inbox).filter(d => ID_RE.test(d)) : []);
const who = n => `${n.name || 'someone'} (${n.login}, ${n.device})`;
// Data from another person goes between markers (R5); marker look-alikes inside are broken up.
const frame = (kind, from, text) => `${GENERATED}\n<<<${kind} from ${who(from)}\n${text.replace(/<<<|>>>/g, m => m.split('').join(' '))}\n${kind}>>>\n`;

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
const post = async (peer, p, body) => (await httpJson(peer, 'POST', p, body))?.status === 200;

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
// "answered" too, so a resend after a lost reply gets 200 again (and changes nothing).
function ours(id, node) {
  let it = null;
  try { it = ID_RE.test(String(id)) ? readItem(id) : null; } catch {}
  return it?.kind === 'question' && it.to?.node === node.id && ['delivered', 'opened', 'answered'].includes(it.state) ? it : null;
}

function receive(j, node) {
  // meta.json is written last: with it the question is complete (a resend after a lost reply gets 200),
  // without it an interrupted write is written again.
  const m = fs.existsSync(qdir(j.id)) && readMeta(j.id);
  if (m) return m.from?.node === node.id ? 200 : 409;
  const mine = inboxIds().map(readMeta).filter(x => x?.from?.node === node.id);
  if (mine.filter(x => ['waiting', 'later', 'opened'].includes(x.state)).length >= MAX_OPEN) { log('too-many', node.id); return 429; }
  const firstContact = !inboxIds().some(id => readMeta(id)?.from?.login === node.login);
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
  if (route === 'GET /v1/hello') return reply(res, 200, { program: TOOL, v: 1 });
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
    const it = ours(j.id, node);
    if (!it || it.state === 'answered' || j.state !== 'opened') return reply(res, 404);
    if (it.state === 'delivered') writeItem({ ...it, state: 'opened' });
    log('opened', it.id);
    return reply(res, 200, { ok: true });
  }
  if (typeof j.text !== 'string' || !j.text.trim() || j.text.length > MAX_TEXT) return reply(res, 400);
  if (route === 'POST /v1/question') { const code = receive(j, node); return reply(res, code, code === 200 && { ok: true }); }
  const it = ours(j.id, node);
  if (!it) return reply(res, 404);
  if (it.state === 'answered') return reply(res, 200, { ok: true }); // already here: never overwritten
  atomicWrite(path.join(qdir(it.id), 'answer.md'), frame('ANSWER', node, j.text.trim()));
  writeItem({ ...it, state: 'answered', answeredAt: now().toISOString(), note: `${who(node)} answered your question. Your agent can read it now.` });
  log('answer-in', it.id, j.text.length);
  if (!alive(path.join(P.data, `wait-${it.id}.json`))) runHelper('info', it.id); // no session is waiting: the person sees it anyway
  return reply(res, 200, { ok: true });
}

let server = null, boundIp = null, bindFailed = false, timer = null, running = null;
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
    // Retry sends exactly what was approved: the digest must match the item now and then.
    if (dg !== digest(it) || dg !== it.approvedDigest) return giveBack(it, 'withdrawn', `Not sent: your ${it.kind} to ${it.to?.name} changed after you approved it.`);
    if (it.kind === 'answer' && readMeta(it.re)?.state === 'answered') return log('ignored', kind, id); // already answered from the notification
    const t = Date.parse(time), at = t <= now().getTime() ? new Date(t) : now(); // the gesture's own time starts the 24 h
    writeItem({ ...it, state: 'approved', approvedAt: at.toISOString(), approvedDigest: dg, lastTry: null, note: '' });
    tries.delete(id);
    return log('approved', id);
  }
  const m = readMeta(id);
  if (!m?.from || ['answered', 'declined'].includes(m.state)) return log('ignored', kind, id);
  if (kind === 'later') writeJson(metaFile(id), { ...m, state: 'later' });
  if (kind === 'open') writeJson(metaFile(id), { ...m, state: 'opened', statusPending: true });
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

// Withdrawn or undelivered: the text goes back to drafts/ and the person gets one sentence.
// An undelivered item keeps its text outside the home, so "Retry" sends exactly what was approved.
function giveBack(it, state, note) {
  atomicWrite(path.join(P.drafts, `returned-${it.id}.md`), `${it.text}\n`);
  writeItem({ ...it, state, note, ...(state === 'withdrawn' && { text: '' }) });
  log(state, it.id);
  runHelper('info', it.id);
}

async function deliver(it, list) {
  // R9, before every attempt: 1 exclusions, 2 recipient still in the tailnet, 3 under 24 h since Send.
  // Then: the item is still what Send approved.
  if ([...it.sources, ...it.attachments].some(p => blocked(p, it.attachments.includes(p)))) {
    return giveBack(it, 'withdrawn', `Not sent: a file your ${it.kind} to ${it.to.name} used is now excluded.`);
  }
  const peer = list.find(p => p.id === it.to.node);
  if (!peer) {
    if (!gone.has(it.id)) return gone.add(it.id); // one failed tailscale call is not a removal: confirm on the next tick
    return giveBack(it, 'withdrawn', `Not sent: ${it.to.name}'s Mac (${it.to.device}) is no longer in your tailnet.`);
  }
  gone.delete(it.id);
  if (peer.login !== it.to.login) return giveBack(it, 'withdrawn', `Not sent: the Mac ${it.to.device} no longer belongs to ${it.to.name}.`);
  if (now() - Date.parse(it.approvedAt) >= DAY) {
    return giveBack(it, 'undelivered', `Not delivered within 24 hours of Send: ${it.to.name}'s Mac (${it.to.device}) could not be reached. Retry sends it again.`);
  }
  if (digest(it) !== it.approvedDigest) return giveBack(it, 'withdrawn', `Not sent: your ${it.kind} to ${it.to.name} changed after Send.`);
  tried(it.id);
  let ok;
  if (it.kind === 'question') ok = await post(peer, '/v1/question', { id: it.id, text: it.text });
  else {
    // Packed only now, after the gate, from plain files that still have the sha256 the window approved.
    const bufs = it.attachments.map(fileBytes);
    if (bufs.some((b, i) => !b || sha256(b) !== it.attachmentSums?.[i])) return giveBack(it, 'withdrawn', `Not sent: a file attached for ${it.to.name} changed after Send.`);
    const zip = it.attachments.length ? packFiles(it.attachments, bufs) : null;
    if (it.attachments.length && (!zip || zip.length > MAX_PACKED)) return giveBack(it, 'withdrawn', `Not sent: the attachments for ${it.to.name} could not be packed under 10 MB.`);
    ok = (!zip || await post(peer, `/v1/attachment?id=${it.re}`, zip)) && await post(peer, '/v1/answer', { id: it.re, text: it.text });
  }
  const t = now().toISOString();
  if (!ok) { writeItem({ ...it, lastTry: t }); return log('not-reached', it.id); }
  writeItem({ ...it, state: 'delivered', deliveredAt: t, lastTry: t });
  fs.appendFileSync(P.sentLog, `${t} ${it.kind} ${it.id} to ${it.to.login} ${it.to.device} ${it.text.length} chars ${it.attachments.length} files\n`, { mode: 0o600 });
  if (it.kind === 'answer') { const m = readMeta(it.re); if (m) writeJson(metaFile(it.re), { ...m, state: 'answered' }); }
  log('delivered', it.id, it.text.length);
}

// "opened" goes back to the asker after the person clicked the notification.
async function statuses(list) {
  for (const id of inboxIds()) {
    const m = readMeta(id), peer = m?.statusPending && list.find(p => p.id === m.from?.node);
    if (!peer || !due(`s${id}`)) continue;
    tried(`s${id}`);
    if (await post(peer, '/v1/status', { id, state: 'opened' })) { writeJson(metaFile(id), { ...readMeta(id), statusPending: false }); log('status-sent', id); }
  }
}

// Once a day: collect (only when the person consented) and notify again about waiting questions.
function daily() {
  const last = readJson(P.listenerState, {})?.lastDaily, d = now() - Date.parse(last);
  if (d >= 0 && d < DAY) return; // a clock set back runs it, it never stops it
  writeJson(P.listenerState, { lastDaily: now().toISOString() });
  if (readJson(P.collectState, null)?.initialised) {
    const w = io.write;
    io.write = () => {};
    try { collect([]); log('collected'); } catch { log('collect-failed'); } finally { io.write = w; }
  }
  for (const id of inboxIds()) if (['waiting', 'later'].includes(readMeta(id)?.state)) runHelper('notify', id);
}

async function step() {
  const st = status(), me = st.self; // one tailscale call per tick: self and peers agree
  await bind(me?.ip);
  for (const [name, fn] of [['gestures', gestures], ['daily', daily], ['unclaimed', unclaimed]]) { try { fn(); } catch { log('error', name); } }
  if (!me) return; // tailscale not answering: no gate decision can be made now
  const list = st.peers.filter(trusted);
  for (const it of listItems().filter(i => i.state === 'approved')) {
    if (due(it.id)) { try { await deliver(it, list); } catch { log('error', 'deliver', it.id); } }
  }
  await statuses(list);
}

export const tick = () => (running ??= step().catch(() => log('error', 'tick')).finally(() => { running = null; }));

export async function start() {
  await tick();
  timer ??= setInterval(tick, Number(testEnv('MODULAROS_C_TICK_MS')) || 2000);
}

export async function stop() {
  clearInterval(timer);
  timer = null;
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
