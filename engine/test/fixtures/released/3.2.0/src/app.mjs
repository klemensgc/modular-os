// Everything the modularOS app (the dots at the top of the screen) shares with the engine: one file it
// reads, app.json, written only by the listener, and `modularos app ...`, which it runs after a click.
import fs from 'node:fs';
import path from 'node:path';
import { P, VERSION } from './paths.mjs';
import { readJson, writeJson, atomicWrite, now, line, io, alive, living, building, batchOpen } from './util.mjs';
import { ID_RE, readItem, listItems, questions, unanswered, digest, gestureFile } from './tailnet.mjs';
import { linkedPeople, slugOf } from './people.mjs';
import { nodeFiles } from './base.mjs';
import { say, sweep, lastSaid } from './say.mjs';
import { updateState } from './update.mjs';
import { openSession, installedClient, places, chosen } from './open.mjs';
import { buildState } from './build.mjs';

const HOUR = 3600e3, DAY = 24 * HOUR, here = () => places(installedClient() ?? 'claude');
const age = t => now() - Date.parse(t);
const person = n => ({ slug: slugOf(n), name: n.name || n.login, device: n.device });
// "Is back" is said only of somebody who was away, not of one who did not accept a file or answered all the time.
export const wasAway = i => i.state === 'undelivered' && ['offline', 'silent'].includes(i.hold);
export const resendable = it => it?.state === 'undelivered' && digest(it) === it.approvedDigest;

// Open: it waits for a question, or its conversation is still there and answering one, or only just stopped waiting.
function superagent(open = questions()) {
  const s = readJson(P.superagent, null);
  const on = alive(P.watch) || (!!s && living(s.owner) && (age(s.waitEndedAt) < HOUR / 6 || open.some(m => m.state === 'opened' && m.owner === s.owner)));
  return { open: on, client: s?.client ?? installedClient(), session: on ? s?.session ?? null : null, where: chosen(), apps: here() };
}

// st: tailnet status(). back: ids of the devices that were away and answer again.
function appState(st, back) {
  const items = listItems(), names = linkedPeople();
  const waiting = unanswered();
  const question = m => ({ id: m.id, kind: 'question', from: person(m.from), at: m.receivedAt, state: m.state,
    text: line(fs.readFileSync(path.join(P.inbox, m.id, 'question.md'), 'utf8').split('\n').slice(2, -2).join('\n')) });
  const offer = i => ({ id: i.id, kind: 'file', from: person(i.from), at: i.createdAt, state: 'waiting', text: line(i.name ?? i.note) });
  const recent = i => (i.state === 'undelivered' || i.state === 'approved' || (i.kind === 'question' && ['delivered', 'opened'].includes(i.state))
    ? age(i.approvedAt ?? i.createdAt) < 30 * DAY : ['delivered', 'answered', 'closed', 'withdrawn'].includes(i.state) && age(i.answeredAt ?? i.endedAt ?? i.deliveredAt ?? i.createdAt) < DAY);
  const sent = items.filter(i => i.to && ['question', 'answer', 'file'].includes(i.kind) && recent(i)).slice(-50);
  const lost = sent.filter(i => wasAway(i) && back.has(i.to.node));
  return {
    v: 1, engine: VERSION, at: now().toISOString(), network: st.network,
    alertStyle: fs.existsSync(P.helperApp) ? readJson(P.helperState, {}).alertStyle ?? null : null,
    superagent: superagent(waiting),
    waiting: [...waiting.map(question), ...items.filter(i => i.state === 'offer').map(offer)].filter(w => age(w.at) < 7 * DAY).sort((a, b) => a.at.localeCompare(b.at)).slice(-20),
    sent: sent.map(i => ({ id: i.id, kind: i.kind, to: person(i.to), text: line(i.text || i.name), at: i.createdAt, state: i.state,
      online: !!st.peers.find(p => p.id === i.to.node)?.online, canResend: resendable(i), auto: !!i.auto, ...(['answered', 'closed'].includes(i.state) && { told: i.heard ?? i.told !== false }),
      ...(['approved', 'undelivered'].includes(i.state) && i.hold && { hold: i.hold }), ...(i.state === 'withdrawn' && i.note && { note: line(i.note) }) })),
    back: [...new Set(lost.map(i => i.to.node))].map(n => { const mine = lost.filter(i => i.to.node === n), { slug, name } = person(mine[0].to); return { slug, name, ids: mine.map(i => i.id) }; }),
    trusted: Object.keys(readJson(P.trust, {})),
    said: lastSaid(), people: Object.keys(names).length, base: { nodes: nodeFiles().filter(f => !f.startsWith('private/')).length, build: buildState() }, update: updateState(),
  };
}

const anyClient = () => [P.claudeDir, P.codexDir].some(d => fs.existsSync(d));
export const unheard = () => sweep(superagent().open);

let last = '', written = -Infinity;
// On every change, and every 30 s so that the app can tell the engine is alive.
export function publish(st, back) {
  const s = appState(st, back), text = JSON.stringify({ ...s, at: null });
  if (text === last && performance.now() - written < 30e3) return;
  atomicWrite(P.app, JSON.stringify(s) + '\n');
  last = text; written = performance.now();
}

// One line of JSON for the app. There is no command here that answers, accepts a file or changes who is trusted.
export function appCommand([sub, ...args] = []) {
  const reply = o => { io.write(JSON.stringify(o) + '\n'); if (!o.ok) process.exitCode = 1; };
  const no = error => reply({ ok: false, error }), get = id => (ID_RE.test(id) ? readItem(id) : null);
  if (sub === 'resend' && args.length) {
    const its = args.map(get);
    if (its.some(i => !i)) return no('unknown-id');
    if (!its.some(resendable)) return no('not-resendable');
    // The listener alone changes the state; this is the same file the notification's button writes.
    for (const i of its.filter(resendable)) atomicWrite(gestureFile('send', i.id), `${now().toISOString()} ${digest(i)}`);
    return reply({ ok: true });
  }
  if (sub === 'open' && args.length < 2) {
    const [id] = args, it = id && get(id), kind = !id ? '' : questions().some(m => m.id === id && ['waiting', 'later', 'opened'].includes(m.state)) ? 'answer' : it?.kind === 'offer' ? 'file' : it ? 'show' : null;
    if (kind === null) return no('unknown-id');
    if (!anyClient()) return no('no-client');
    try {
      const { opened, text } = openSession(installedClient() ?? 'claude', id ? `${kind} ${id}` : '');
      return reply({ ok: true, opened, ...(/^claude:|^\//.test(text) && { dry: text }) });
    } catch { return no('no-client'); }
  }
  if (sub === 'where' && args.length === 1) {
    if (!here().includes(args[0])) return no('bad-place');
    writeJson(P.where, { where: args[0] });
    return reply({ ok: true });
  }
  // The person's click that lets their client read their old prompts. The listener does the rest.
  if (sub === 'build' && ['', '--stop'].includes(args.join(' '))) {
    if (!args.length && batchOpen() && !building() && buildState().state !== 'needs' && superagent().open) return no('in-conversation');
    atomicWrite(P.buildAsk, args.length ? 'stop' : 'start');
    return reply({ ok: true });
  }
  if (sub === 'say' && args[0] === '--from' && (args.length === 2 || (args.length === 4 && args[2] === '--image'))) {
    const { open, client } = superagent();
    if (!open && !anyClient()) return no('no-client');
    const r = say({ from: args[1], image: args[3] }, fs.readFileSync(0, 'utf8'), open);
    if (r.error) return no(r.error);
    if (open) return reply({ ok: true, to: 'running', id: r.id });
    try { openSession(client ?? 'claude', r.prompt); return reply({ ok: true, to: 'new', id: r.id }); } catch { return no('no-client'); }
  }
  throw new Error('usage: app resend <id>... | app open [<id>] | app say --from <owl|menu|look|voice> [--image <png>] | app where <terminal|claude> | app build [--stop]');
}
