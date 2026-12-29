// The exchange with each person, for the app: who there was something with lately (app.json) and one person's thread.
import fs from 'node:fs';
import path from 'node:path';
import { P } from './paths.mjs';
import { readJson, readText, now, line, framed, sha256 } from './util.mjs';
import { readItem, writeItem, listItems, questions, unanswered, status, digest, isShared } from './tailnet.mjs';
import { linkedPeople, slugOf, letIn } from './people.mjs';
import { qdir } from './ask.mjs';
import { asked } from './say.mjs';
import { whyNot } from './why.mjs';

const DAY = 86400e3, age = t => now() - Date.parse(t);
// How the app names people. It sends to whom the name means, so two logins never share one: people of one name, and names with
// no Latin letters (all "someone"), get a piece of their login. A linked person keeps their own, on each of their Macs. The
// person's own other Macs are named each by itself, by the computer.
const known = () => readJson(P.listenerState, {}).team ?? []; // listener.mjs remember
export function naming(me = readJson(P.listenerState, {}).login) {
  const mine = n => n.login === me, id = n => (mine(n) ? n.node : n.login), links = Object.entries(linkedPeople());
  const linked = n => { const all = mine(n) ? [] : links.filter(([, p]) => p.login === n.login); return (all.find(([, p]) => p.node === n.node) ?? all[0])?.[0]; };
  const short = n => linked(n) ?? slugOf(mine(n) ? { login: n.device } : n);
  const ids = Map.groupBy([...links.map(([, p]) => p), ...known(), ...questions().map(m => m.from), ...listItems().map(i => i.to ?? i.from)].filter(Boolean), short);
  return n => {
    const s = short(n), own = linked(n) || (s !== 'someone' && (ids.get(s) ?? []).every(o => id(o) === id(n)));
    return { slug: own ? s : `${s}-${sha256(String(id(n))).slice(0, 6)}`, name: mine(n) ? n.device : n.name || n.login, device: n.device, ...(isShared(n.login) && { computer: true }) };
  };
}
const kind = n => ({ mine: n.login === readJson(P.listenerState, {}).login, computer: isShared(n.login) });
export const resendable = it => it?.state === 'undelivered' && digest(it) === it.approvedDigest;

// Everything that passed between this Mac and other people, oldest first. text() reads files, so only a thread calls it.
// unread: no conversation printed the answer yet. One asked in the app is read only there: its conversation runs unseen.
function exchange() {
  const open = new Set(unanswered().map(m => m.id));
  const list = questions().map(m => ({ who: m.from, id: m.id, kind: 'question', mine: false, at: m.receivedAt, text: () => framed(path.join(qdir(m.id), 'question.md')),
    state: open.has(m.id) || m.state === 'declined' ? m.state : 'answered', draft: open.has(m.id) ? m.draft : undefined }));
  for (const i of listItems()) {
    const { id, kind, state, name, session } = i;
    if (kind === 'received' || state === 'offer') list.push({ who: i.from, id, kind: 'file', mine: false, at: i.createdAt, text: () => name ?? i.note, state: state === 'offer' ? 'waiting' : state, path: i.path });
    if (!i.approvedAt) continue;
    list.push({ who: i.to, id, kind, mine: true, why: whyNot(i), at: i.createdAt, text: () => i.text || readText(path.join(P.drafts, `returned-${id}.md`)).trim(), state, session, re: i.re, said: i.said, shownAt: i.shownAt,
      hold: ['approved', 'undelivered'].includes(state) ? i.hold : undefined, note: ['undelivered', 'withdrawn', 'closed'].includes(state) ? i.note : undefined, path: kind === 'file' ? i.attachments[0] : undefined, files: kind === 'answer' && i.attachments.length ? i.attachments : undefined, canResend: resendable(i) || undefined });
    const zip = path.join(qdir(id), 'attachment.zip');
    if (state === 'answered') list.push({ who: i.to, id: `answer-${id}`, kind: 'answer', mine: false, at: i.endedAt ?? i.answeredAt ?? i.createdAt, text: () => framed(path.join(qdir(id), 'answer.md')), state, re: id, session, files: fs.existsSync(zip) ? [zip] : undefined, unread: !i.read && (!!i.said || i.heard === false) });
  }
  for (const s of asked()) list.push({ who: s.to, id: s.id, kind: 'question', mine: true, at: s.at, text: () => s.ask, state: s.note ? 'withdrawn' : 'sending', note: s.note, why: s.note, said: s.id });
  return list.sort((a, b) => String(a.at).localeCompare(String(b.at)));
}

export const bySlug = person => Map.groupBy(exchange(), e => person(e.who).slug);
// The device of a person the app names, and whether it is there: the linked one, else (none, or it is off) the one there was
// something with last, else one of those that said they have modularOS. A Mac the person chose stays, also while it is off.
// One that is gone from the network (set up again, a Mac has another number) is taken only when there is no other.
function deviceOf(slug, all, person, peers = status().peers) {
  const linked = Object.hasOwn(linkedPeople(), slug) ? linkedPeople()[slug] : null, on = n => !!peers.find(p => p.id === n?.node)?.online, here = n => !peers.length || peers.some(p => p.id === n.node);
  const theirs = known().filter(n => person(n).slug === slug), any = [...(all ?? []).map(e => e.who).reverse(), linked, theirs.find(on), ...theirs].filter(Boolean);
  const who = linked && ((linked.chosen && here(linked)) || on(linked)) ? linked : any.find(here) ?? any[0];
  return who && { who, online: on(who) };
}
// Nothing goes to a shared computer that the person did not accept, or took it back.
export const personOf = (slug, person = naming()) => { const n = deviceOf(slug, bySlug(person).get(slug), person)?.who; return n && letIn(n.login) ? n : undefined; };

// Everyone the app can show: whoever has modularOS here, is linked, or was heard of in a month. One row for each person.
export function team({ self, peers }, person, all) {
  const old = [...all.values()].map(l => l.at(-1)).filter(e => age(e.at) < 30 * DAY || peers.some(p => p.id === e.who.node)).map(e => e.who);
  return [...new Set([...known(), ...Object.values(linkedPeople()), ...old].filter(n => n.node !== self?.id && letIn(n.login)).map(n => person(n).slug))]
    .map(slug => { const { who, online } = deviceOf(slug, all.get(slug), person, peers); return { ...person(who), slug, online, ...kind(who), met: !!all.get(slug)?.some(e => e.mine || e.kind === 'question' || e.state !== 'waiting') }; });
}

// People there was something with in the last day, whose answer nobody has seen yet, or whom a question did not reach yet,
// the newest first.
export function recent(peers, person, everyone = bySlug(person)) {
  return [...everyone].map(([slug, all]) => {
    const { who, online } = deviceOf(slug, all, person, peers), last = all.findLast(e => e.unread) ?? all.at(-1);
    return { ...person(who), slug, at: all.at(-1).at, online, unread: all.some(e => e.unread && age(e.at) < 30 * DAY), last };
  }).filter(p => p.unread || p.last.id === p.last.said || age(p.at) < DAY).sort((a, b) => String(b.at).localeCompare(String(a.at))).slice(0, 10)
    // asked: the last thing is a question still with the superagent, or one it could not send.
    .map(({ last, ...p }) => ({ ...p, last: line(last.text()), ...(last.id === last.said && { asked: { id: last.id, state: last.state, why: last.why } }) }));
}

// The last 60, and before them whatever still waits for the person.
export function thread(slug, read) {
  const person = naming(), all = bySlug(person).get(slug), at = deviceOf(slug, all, person);
  if (!at) return null;
  if (read) for (const e of all ?? []) if (e.unread) writeItem({ ...readItem(e.re), read: true });
  return { person: { ...person(at.who), slug, online: at.online, ...kind(at.who) },
    items: (all ?? []).filter(e => age(e.at) < 30 * DAY).filter((e, i, l) => i >= l.length - 60 || (!e.mine && ['waiting', 'later', 'opened'].includes(e.state))).map(({ who: _, unread, text, ...e }) => ({ ...e, text: text() })) };
}
