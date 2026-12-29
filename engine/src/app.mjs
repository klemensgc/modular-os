// Everything the modularOS app (the dots at the top of the screen) shares with the engine: one file it
// reads, app.json, written only by the listener, and `modularos app ...`, which it runs after a click.
import fs from 'node:fs';
import path from 'node:path';
import { P, VERSION } from './paths.mjs';
import { readJson, writeJson, atomicWrite, now, line, io, alive, living, building, batchOpen, locked, byAgent, framed } from './util.mjs';
import { ID_RE, readItem, listItems, questions, unanswered, digest, gestureFile, isShared, alone } from './tailnet.mjs';
import { linkedPeople } from './people.mjs';
import { answerFromApp, parse, qdir, metaFile, pick } from './ask.mjs';
import { cards, showCards, proposals, click } from './card.mjs';
import { naming, resendable, bySlug, team, recent, personOf, thread } from './thread.mjs';
import { fileFromApp, unaccept } from './files.mjs';
import { whyNot } from './why.mjs';
import { find } from './search.mjs';
import { nodeFiles, shelves, noteOf } from './base.mjs';
import { works, delegateState, workCommand } from './work.mjs';
import { dailyOn, setDaily, began } from './lately.mjs';
import { say, sweep, lastSaid, typed } from './say.mjs';
import { updateState } from './update.mjs';
import { openSession, commandFor, installedClient, places, chosen } from './open.mjs';
import { buildState, environment, run, found } from './build.mjs';

const HOUR = 3600e3, DAY = 24 * HOUR, here = () => places(installedClient() ?? 'claude');
const age = t => now() - Date.parse(t);
// "Is back" is said only of somebody who was away, not of one who did not accept a file or answered all the time.
export const wasAway = i => i.state === 'undelivered' && ['offline', 'silent'].includes(i.hold);

// Open: it waits for a question, or its conversation is still there and answering one, or only just stopped waiting. startedAt: the app
// has just started one, and until its first wait nothing else tells of it.
function superagent(open = questions()) {
  const s = readJson(P.superagent, null);
  const on = alive(P.watch) || age(s?.startedAt) < 120e3 || (!!s && living(s.owner) && (age(s.waitEndedAt) < HOUR / 6 || open.some(m => m.state === 'opened' && m.owner === s.owner && !m.card)));
  return { open: on, client: s?.client ?? installedClient(), session: on ? s?.session ?? null : null, where: chosen(), apps: here() };
}

// st: tailnet status(). back: ids of the devices that were away and answer again.
function appState(st, back) {
  const items = listItems(), names = linkedPeople(), person = naming(), all = bySlug(person);
  const waiting = unanswered();
  const question = m => ({ id: m.id, kind: 'question', from: person(m.from), at: m.receivedAt, state: m.state,
    text: line(framed(path.join(qdir(m.id), 'question.md'))) });
  const offer = i => ({ id: i.id, kind: 'file', from: person(i.from), at: i.createdAt, state: 'waiting', text: line(i.name ?? i.note), ...(i.computer && { computer: true }) });
  const shown = i => (i.state === 'undelivered' || i.state === 'approved' || (i.kind === 'question' && ['delivered', 'opened'].includes(i.state))
    ? age(i.approvedAt ?? i.createdAt) < 30 * DAY : ['delivered', 'answered', 'closed', 'withdrawn'].includes(i.state) && age(i.answeredAt ?? i.endedAt ?? i.deliveredAt ?? i.createdAt) < DAY);
  const sent = items.filter(i => i.to && ['question', 'answer', 'file'].includes(i.kind) && shown(i)).slice(-50);
  const lost = sent.filter(i => wasAway(i) && back.has(i.to.node));
  return {
    v: 1, engine: VERSION, at: now().toISOString(), network: st.network, alone: alone(st),
    alertStyle: fs.existsSync(P.helperApp) ? readJson(P.helperState, {}).alertStyle ?? null : null,
    superagent: superagent(waiting),
    waiting: [...waiting.map(question), ...items.filter(i => i.state === 'offer').map(offer)].filter(w => age(w.at) < 7 * DAY).sort((a, b) => a.at.localeCompare(b.at)).slice(-20),
    sent: sent.map(i => ({ id: i.id, kind: i.kind, to: person(i.to), text: line(i.text || i.name), at: i.createdAt, state: i.state,
      online: !!st.peers.find(p => p.id === i.to.node)?.online, canResend: resendable(i), auto: !!i.auto, ...(['answered', 'closed'].includes(i.state) && { told: i.heard ?? i.told !== false }),
      ...(['approved', 'undelivered'].includes(i.state) && i.hold && { hold: i.hold }), ...(i.state === 'withdrawn' && i.note && { note: line(i.note) }), why: whyNot(i) })),
    back: [...new Set(lost.map(i => i.to.node))].map(n => { const mine = lost.filter(i => i.to.node === n), { slug, name } = person(mine[0].to); return { slug, name, ids: mine.map(i => i.id) }; }),
    cards: cards(), ...(cards() && { proposals: proposals(person) }), team: team(st, person, all), recent: recent(st.peers, person, all), trusted: Object.keys(readJson(P.trust, {})),
    said: lastSaid(), people: Object.keys(names).length, base: { nodes: nodeFiles().filter(f => !f.startsWith('private/')).length, build: buildState(), ...shelves(), daily: dailyOn() }, works: works(), delegate: delegateState(st), update: updateState(),
  };
}

const USAGE = 'usage: app resend <id>... | app open [<id>] | app thread <person> [--read] | app say --from <owl|menu|look|voice> [--image <png>] | app say --from person --to <person> [--re <question id>] | app answer <question id> | app cards <pid> | app allow|later <id> <sum> | app passed <id> <sum> <claude|codex|gone> | app where <terminal|claude> | app build [--stop] | app open --from window [<id>] | app file --to <person> <path> | app forget <shared computer> | app find | app work <take|run|finish|send> <id> | app daily <on|off> | app began | app note <path>';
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

// No superagent is open: one starts in the background, without a window. Gives why it cannot, or nothing: for a card, and
// for a window that opens instead. It always asks before it does anything that
// is not allowed, also when the person has that switched off: other people's questions come to it too.
async function background(client) {
  if (client !== 'claude') return ["Codex can't look into it by itself.", "Codex can't work without a window, so one opened."];
  const env = await environment(), claude = (...a) => run('claude', a, env, '', 20e3), { code } = await claude('auth', 'status');
  if (code === 'ENOENT') return ["Terminal doesn't know Claude Code.", "Terminal doesn't know Claude Code, so a window opened."];
  if (code !== 0) return ["Claude Code isn't signed in.", "Claude Code isn't signed in. Sign in where the window opened."];
  const r = await claude('--bg', '--permission-mode', 'default', '--name', 'Superagent', '/superagent app'), s = readJson(P.superagent, {});
  if (r.code !== 0) return /not trusted/i.test(r.err + r.out) ? ["Claude Code asks once if you trust your superagent's folder.", "Claude Code asks once if you trust your superagent's folder. Say yes in the window that opened."]
    : ["This Claude Code can't work in the background. Update it.", "This Claude Code can't work in the background, so a window opened. Update it."];
  // How its number begins; the whole one comes with its first inbox wait. The app can open it at once. bg: uninstall stops them.
  const id = /backgrounded\W+([0-9a-f]{8})\b/.exec(r.out)?.[1];
  if (id) writeJson(P.superagent, { ...s, session: s.session ?? id, bg: [...(s.bg ?? []), id].slice(-9) });
}
// Uninstall: nobody sees a superagent without a window, so it would work on. Its conversation stays in Claude Code. The one
// this runs in is only named: stopped here, it would take the uninstall with it.
export async function leaveSuperagents() {
  const { bg = [] } = readJson(P.superagent, {}), env = bg.length && await environment(), lines = [];
  for (const id of bg) {
    const r = process.env.CLAUDE_CODE_SESSION_ID?.startsWith(id) ? { code: 1 } : await run('claude', ['stop', id], env, '', 20e3);
    if (r.code === 0) lines.push('stopped the superagent that worked without a window; its conversation stays in Claude Code');
    else if (!/No session matching/i.test(r.err + r.out)) lines.push(`a superagent may still work without a window; to stop it, type: claude stop ${id}`);
  }
  return lines;
}
// Linux: nothing here can open a window, so the app gets the start of the conversation for its own terminal. null: no client.
const linux = () => process.platform === 'linux';
async function startFor(client, request) {
  const program = found(client, await environment());
  return program ? { to: 'start', run: { cwd: P.home, args: [program, ...commandFor(client, request)], env: {} } } : null;
}
// The words lie in P.say already. Two quick clicks start one: the second finds the mark of the first. start: for Linux.
async function wake(client, start, quiet) {
  const { bg, past } = readJson(P.superagent, {});
  if (!locked(() => !superagent().open && (writeJson(P.superagent, { client, session: null, bg, past, startedAt: now().toISOString() }), true))) return { to: 'running' };
  const [short, why] = await background(client) ?? [];
  if (!why) return { to: 'background' };
  if (quiet) { writeJson(P.superagent, { client, session: null, bg, past }); return { why: short }; }
  if (start) return start;
  openSession(client, 'app');
  return { to: 'new', why };
}
// Somebody asked, and no superagent is there: one starts by itself. For each question three times at most, ten minutes apart.
export async function attend() {
  const m = cards() && !superagent().open && pick(q => age(q.receivedAt) < 7 * DAY && !(q.woke?.length > 2 || age(q.woke?.at(-1)) < HOUR / 6));
  if (!m) return;
  const note = more => writeJson(metaFile(m.id), { ...readJson(metaFile(m.id)), ...more });
  note({ woke: [...(m.woke ?? []), now().toISOString()] });
  const { why } = await wake(fs.existsSync(path.join(P.claudeSkills, 'superagent')) ? 'claude' : 'codex', null, true);
  if (why) note({ why });
}

// What the superagent is asked for with a number: undefined when there is nothing under it.
const requestFor = id => { const it = ID_RE.test(id) ? readItem(id) : null, kind = questions().some(m => m.id === id && ['waiting', 'later', 'opened'].includes(m.state)) ? 'answer' : it?.kind === 'offer' ? 'file' : it ? 'show' : null; return kind ? `${kind} ${id}` : undefined; };
const given = () => { try { return process.stdin.isTTY ? '' : fs.readFileSync(0, 'utf8'); } catch { return ''; } }; // no input: no words
// The superagent in the window: "+", with or without words, and "Open" at something that waits.
async function fresh(id) {
  const client = installedClient() ?? 'claude', words = id ? '' : given().trim(), request = id ? requestFor(id) : typed(words && JSON.parse(words).text);
  if (request === undefined || request.length > 4000) return { ok: false, error: id ? 'unknown-id' : 'too-long' };
  const start = linux() ? await startFor(client, request) : anyClient();
  if (!start) return { ok: false, error: 'no-client' };
  if (!linux()) openSession(client, request);
  return { ok: true, ...(linux() ? start : { to: 'running' }) };
}

// One line of JSON for the app. Its words and its answers are the person's own, and a thread is other people's text with
// nothing around it that says so: an agent cannot use these three (byAgent). It has inbox take.
// There is no command here that accepts a file or lets anybody in. forget only takes a yes back.
export async function appCommand([sub, ...args] = []) {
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
  // The buttons of the modularOS window: a person's, never an agent's.
  const key = [sub, ...args.slice(0, sub === 'open' ? 2 : 1)].join(' '), button = ['work', 'note', 'file', 'forget', 'find', 'cards', 'allow', 'later', 'passed'].includes(sub) || ['daily on', 'daily off', 'began', 'open --from window'].includes(key);
  if (button && byAgent()) return no('not-the-app');
  if (sub === 'cards') return showCards(args[0]) ? reply({ ok: true }) : no('unknown-id');
  if (['allow', 'later', 'passed'].includes(sub)) try { return reply(click(sub, ...args)); } catch (e) { return reply({ ok: false, error: 'not-sent', note: e.message }); }
  if (sub === 'file' || sub === 'forget') {
    process.once('SIGTERM', () => process.exit(143)); // the person took it back: either nothing is queued, or the reply says that it is
    const f = sub === 'file' ? parse(args, ['to'], USAGE) : { to: args[0], _: args }, to = f.to && f._.length === 1 && personOf(f.to);
    if (!to || (sub === 'forget' && !isShared(to.login))) return no('unknown-person');
    if (sub === 'forget') { unaccept(to.login); return reply({ ok: true }); }
    try { return reply({ ok: true, id: await fileFromApp(to, f._[0]) }); } catch (e) { return reply({ ok: false, error: 'not-sent', note: e.message }); }
  }
  if (sub === 'find') return reply(await find(JSON.parse(fs.readFileSync(0, 'utf8'))));
  if (button) return reply(sub === 'work' ? workCommand(...args) : sub === 'note' ? noteOf(String(args[0])) : sub === 'daily' ? setDaily(args[0] === 'on') : sub === 'open' ? await fresh(args[2]) : began(JSON.parse(fs.readFileSync(0, 'utf8'))));
  if (sub === 'open' && args.length < 2) {
    const [id] = args, request = id ? requestFor(id) : '';
    if (request === undefined) return no('unknown-id');
    if (!anyClient()) return no('no-client');
    try {
      const { opened, text } = openSession(installedClient() ?? 'claude', request);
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
  if (['say', 'answer', 'thread'].includes(sub) && byAgent()) return no('not-the-app');
  if (sub === 'thread' && args[0] && (args.length === 1 || args[1] === '--read')) {
    const t = thread(args[0], args.length > 1);
    return t ? reply({ ok: true, ...t }) : no('unknown-person');
  }
  if (sub === 'answer' && args.length === 1) {
    if (!unanswered().some(m => m.id === args[0])) return no('unknown-id'); // settled meanwhile, here or in the superagent
    try { return reply({ ok: true, id: answerFromApp(args[0], fs.readFileSync(0, 'utf8')) }); } catch (e) { return reply({ ok: false, error: 'not-sent', note: e.message }); }
  }
  if (sub === 'say') {
    const f = parse(args, ['from', 'image', 'to', 're'], USAGE), { open, client } = superagent(), q = f.re && unanswered().find(m => m.id === f.re);
    const to = f.to && (q && naming()(q.from).slug === f.to ? q.from : personOf(f.to)); // a draft is for the Mac that asked
    if (f._.length || !f.from) throw new Error(USAGE);
    if (!to !== (f.from !== 'person')) return no('unknown-person');
    if (f.re && to !== q?.from) return no('unknown-id');
    const start = !open && to && linux() ? await startFor(client ?? 'claude', 'app') : undefined;
    if (!open && (!anyClient() || start === null)) return no('no-client');
    const r = say({ ...f, to }, fs.readFileSync(0, 'utf8'), open);
    if (r.error) return no(r.error);
    try {
      if (open) return reply({ ok: true, to: 'running', id: r.id });
      if (to) return reply({ ok: true, id: r.id, ...await wake(client ?? 'claude', start) });
      openSession(client ?? 'claude', r.prompt);
      return reply({ ok: true, to: 'new', id: r.id });
    } catch { return no('no-client'); }
  }
  throw new Error(USAGE);
}
