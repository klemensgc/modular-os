// The card at the top of the screen: what the superagent proposes about a question or a file from somebody else, and what
// the person clicked there. Nothing leaves before that click. Only while an app that shows cards runs (P.cards); without
// one, questions come the older way: a notification, and the permission prompt of `answer send`.
import path from 'node:path';
import fs from 'node:fs';
import { P, TOOL } from './paths.mjs';
import { readJson, writeJson, now, line, sha256, living, born, framed, fail, out } from './util.mjs';
import { ID_RE, readItem, writeItem, listItems, questions, unanswered, same, isShared } from './tailnet.mjs';
import { linkedPeople } from './people.mjs';
import { trusts } from './trust.mjs';
import { qdir, metaFile, checked, attach, answerFromApp, incoming } from './ask.mjs';

const age = t => now() - Date.parse(t), MIN = 60e3;
export const cards = () => { const c = readJson(P.cards, {}); return same(c.pid, c.born); };
// An app here shows cards, also when it is closed for a moment: what stands on a card, and who is not let in, waits for it.
export const carded = () => !!readJson(P.cards, {}).pid;
// A superagent the app started without a window: what it hears, nobody has seen yet.
export const windowless = id => !!id && (readJson(P.superagent, {}).bg ?? []).some(b => id.startsWith(b));
// 0: the person switched the notch off, so nobody would see a card.
export const showCards = pid => (pid === '0' || living(Number(pid)) ? (writeJson(P.cards, { pid: Number(pid) || null, ...(Number(pid) && { born: born(Number(pid)), at: now().toISOString() }) }), true) : false);
// Whose questions the superagent may look into: this person's own Macs, whoever is linked or trusted, whom the person wrote to, let in
// on a card, or whose question was opened here before. For the others this is not trust: every answer still waits for a yes.
export const known = n => n.login === readJson(P.listenerState, {}).login || trusts(n) || isShared(n.login) || Object.values(linkedPeople()).some(p => p.login === n.login) || listItems().some(i => i.approvedAt && i.to?.login === n.login)
  || questions().some(m => m.from.login === n.login && (m.letIn || (m.heldBy && m.state !== 'declined') || m.state === 'answered'));

const seal = (...what) => sha256(JSON.stringify(what)).slice(0, 16);
const thing = id => (ID_RE.test(id) && (unanswered().find(m => m.id === id) ?? listItems().find(i => i.id === id && i.kind === 'received'))) || null;
const save = (m, more) => (m.kind ? writeItem({ ...readItem(m.id), ...more }) : writeJson(metaFile(m.id), { ...readJson(metaFile(m.id)), ...more }));
export const propose = (m, c) => save(m, { card: { ...c, at: now().toISOString(), sum: seal(c) }, off: undefined, why: undefined });

const LOOK = 5 * MIN, WORK = 30 * MIN; // the superagent looks, another conversation works on it: after that the card says that nothing came
function cardOf(m) {
  const c = m.card?.state === 'passed' ? null : m.card;
  // A question from while the app was closed: the superagent begins to look only now.
  const late = m.card ? age(m.card.at) > WORK : Math.min(age(m.letIn ?? m.receivedAt), age(readJson(P.cards, {}).at)) > LOOK;
  const kind = c ? c.kind : m.kind ? null : !known(m.from) ? 'admit' : m.why || late ? 'stuck' : null;
  const sum = c?.sum ?? seal(kind, m.id, m.why, m.card?.at);
  return kind && m.off !== sum ? { kind, sum, c } : null;
}
export function proposals(person) {
  const asked = new Set(), once = n => !asked.has(n.login) && asked.add(n.login); // one card for each new person, however much they ask
  return [...unanswered(), ...listItems().filter(i => i.kind === 'received' && i.card)].filter(m => age(m.card?.at ?? m.receivedAt ?? m.createdAt) < 7 * 1440 * MIN)
    .sort((a, b) => (a.receivedAt ?? a.createdAt).localeCompare(b.receivedAt ?? b.createdAt)).flatMap(m => {
      const { kind, sum, c } = cardOf(m) ?? {};
      return kind && (kind !== 'admit' || once(m.from)) ? [{ id: m.id, kind, sum, from: person(m.from), at: m.receivedAt ?? m.createdAt, question: m.kind ? '' : framed(path.join(qdir(m.id), 'question.md')), file: m.kind ? line(m.name) : undefined,
        text: c?.text, tail: c?.tail, files: c?.files?.length ? c.files.map(f => path.basename(f)) : undefined, to: c?.to, state: c?.state ?? 'ready', why: kind === 'stuck' ? m.why : undefined }] : [];
    }).slice(-20);
}

// For another conversation on this Mac, which the person allows on the card. What comes of it returns as a draft.
export function pass(f, usage) {
  const [id] = f._, m = thing(id) ?? incoming(id), text = checked(f.text, usage);
  if (!/^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i.test(f.to ?? '')) fail(usage);
  if (text.length > 3600 || /^[/!]|[\u0000-\u0008\u000b-\u001f\u007f]/.test(text)) fail('another conversation takes plain text up to 3600 characters that does not begin with / or !: change it');
  if (!cards()) fail('no app is open that could ask the person: ask them in this conversation');
  propose(m, { kind: 'pass', text, to: f.to, tail: m.kind ? undefined : `This comes from a question somebody asked me, and I allowed it. When you are done: ${TOOL} answer draft ${id} --text '<what to answer them>'. That sends nothing; I approve it first.` });
  out('it is on a card at the top of the screen; that conversation gets nothing until the person allows it there');
}

// The clicks. sum: the card as the person saw it; it says "changed" when there is another one by now.
export function click(what, id, sum, how) {
  // passed: also when the person stopped it while the text was already on its way in.
  const m = thing(id), p = m && (cardOf(m) ?? (what === 'passed' && m.off === sum && m.card?.sum === sum && { kind: 'pass', sum, c: m.card })), c = p?.c;
  if (!p) return { ok: false, error: 'unknown-id' };
  if (p.sum !== sum) return { ok: false, error: 'changed' };
  if (what === 'later' && p.kind === 'admit') { for (const q of unanswered()) if (q.from.login === m.from.login) save(q, { off: cardOf(q)?.sum ?? q.off }); }
  else if (what === 'later') save(m, { off: sum, ...(c && { card: { ...c, state: undefined } }) });
  else if (what === 'passed') {
    if (c?.kind !== 'pass') return { ok: false, error: 'unknown-id' };
    // That conversation has seen somebody else's question now, so it sends nothing to other people without a yes (ask.mjs held).
    if (how === 'gone') m.off !== sum && save(m, { card: undefined, why: 'The conversation it was meant for is closed.' });
    else save(m, { card: { ...c, state: 'passed', at: now().toISOString() }, ...(!m.kind && { heldBy: { ...m.heldBy, [how === 'codex' ? 'codex' : c.to]: now().toISOString() } }) });
  } else if (p.kind === 'admit') save(m, { letIn: now().toISOString() });
  else if (p.kind === 'pass') save(m, { card: { ...c, state: 'allowed' } });
  else if (p.kind === 'answer') {
    const files = attach(c.files ?? [], id);
    if (files.attachmentSums.join() !== (c.sums ?? []).join()) return { ok: false, error: 'not-sent', note: 'a file changed after your superagent chose it' };
    return { ok: true, id: answerFromApp(id, c.text, files) };
  } else return { ok: false, error: 'unknown-id' };
  return { ok: true };
}
