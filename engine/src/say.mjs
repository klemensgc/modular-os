// Words from the modularOS app (the owl, the menu, a picture of the screen, the thread with a person) for the superagent,
// and its one sentence back. Any program on this account could write here, so they are a yes to one thing only: the
// question in them, to the person the app named (ask send --said).
import fs from 'node:fs';
import path from 'node:path';
import { P, TOOL } from './paths.mjs';
import { readJson, writeJson, out, now, unmark, line, fail, born, KEEP } from './util.mjs';
import { ID_RE, newId, holder, unanswered } from './tailnet.mjs';

const FROM = ['owl', 'menu', 'look', 'voice', 'person'], MAX = 4000, PER_HOUR = 20, MAX_PNG = 10_000_000;
const file = (id, ext = 'json') => path.join(P.say, `${id}.${ext}`);
const all = () => (fs.existsSync(P.say) ? fs.readdirSync(P.say) : []).filter(f => f.endsWith('.json')).map(f => readJson(path.join(P.say, f), null)).filter(Boolean);
const age = s => now() - Date.parse(s.at);
// Handed over: the words go, the id stays for a day (for `said` and for the hourly limit). A question to a person, or a
// wish for a draft, stays whole until it is sent or written, for three days: when the conversation that took it is gone,
// the next one gets it. After that nobody sends a question any more, but the app shows its words for 30 days.
const done = ({ id, from, at, to, ask, re, text }, owner) => writeJson(file(id), { id, from, at, taken: true, ...((ask || re) && { to, ask, re, text, owner, ownerBorn: owner > 1 ? born(owner) : undefined }) });
const late = s => age(s) > KEEP, left = s => s.owner > 1 && holder(s) === false;
export const asked = () => all().filter(s => s.ask).map(s => ({ ...s, note: late(s) ? "Not sent: your superagent didn't get to it in 3 days." : undefined }));
export const unsent = () => asked().filter(s => !s.note);
export const toSend = id => (ID_RE.test(id) && unsent().find(s => s.id === id)) || fail(`no question from the app to send under ${id}: it is sent already, or older than three days`);
export const sent = s => done({ ...s, ask: undefined, re: undefined });
export const drafted = question => { for (const s of all()) if (s.re === question) sent(s); };

export const typed = text => String(text ?? '').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, ' ').trim();
// {error} or {id, prompt}. running: the open superagent takes it from its inbox wait; otherwise prompt opens a new
// conversation. to: a question to that person, or with re (their question) a draft of the answer; always left for inbox wait.
export function say({ from, image, to, re }, text, running) {
  text = typed(text);
  if (!FROM.includes(from) || (!text && !re)) return { error: 'bad-text' };
  if (text.length > MAX) return { error: 'too-long' };
  if (all().filter(s => age(s) < 3600e3).length >= PER_HOUR) return { error: 'rate-limited' };
  const s = { id: newId(), from, text, at: now().toISOString(), ...(to && (re ? { to, re, text: `Write a draft of my answer to ${to.name || to.login}, question ${re}. ${text}`.trim() } : { to, ask: text, text: `Ask ${to.name || to.login}: ${text}` })) };
  if (image) {
    const st = fs.statSync(image, { throwIfNoEntry: false }), b = st?.isFile() && st.size <= MAX_PNG ? fs.readFileSync(image) : null;
    if (!b) return { error: st?.isFile() ? 'too-long' : 'bad-text' };
    if (b.readUInt32BE(0) !== 0x89504e47) return { error: 'bad-text' };
    fs.mkdirSync(P.say, { recursive: true, mode: 0o700 });
    fs.writeFileSync(s.image = file(s.id, 'png'), b, { mode: 0o600 });
  }
  if (running || to) writeJson(file(s.id), s); else done(s);
  return { id: s.id, prompt: s.image ? `${text}\n\nPicture: ${s.image}` : text };
}

// For inbox wait: the oldest words nobody took yet, framed so that no question can pass for them. What to do with the ones
// about a person stands below, so that a conversation from before an update knows it too.
export function heard(owner) {
  const s = all().filter(x => !late(x) && (!x.taken || left(x)) && (!x.re || unanswered().some(m => m.id === x.re))).sort((a, b) => a.at.localeCompare(b.at))[0];
  if (!s) return null;
  done(s, owner);
  return [`from the app (${s.from}) ${s.id}`, '<<<OWNER', unmark(s.text), 'OWNER>>>', ...(s.image ? [`picture: ${s.image}`] : []),
    ...(s.ask ? [`The person pressed Send, which is their yes to this question: do not ask again. Add only what the other person needs to understand it, then run in the background: ${TOOL} ask send --said ${s.id} --text '<question>'`] : []),
    ...(s.re ? [`Take it: ${TOOL} inbox take ${s.re}. Send nothing: ${TOOL} answer draft ${s.re} --text '<answer>' puts it in the app, where the person corrects and sends it.`] : [])];
}

export function saidCommand([id, flag, text, ...more] = []) {
  if (!ID_RE.test(String(id)) || flag !== '--text' || !text?.trim() || more.length) throw new Error('usage: said <id> --text <one sentence>');
  if (!fs.existsSync(file(id))) throw new Error(`nothing from the app under ${id}`);
  if (text.length > 200) throw new Error('the sentence is over 200 characters: shorten it');
  writeJson(P.said, { id, text: line(text), at: now().toISOString() });
  out('shown in the app');
}
export const lastSaid = () => { const s = readJson(P.said, null); return s && age(s) < 86400e3 ? s : null; };

// Listener: words nobody took for ten minutes, with no superagent open, are answered here; a day later they are gone.
export function sweep(open) {
  for (const s of all()) if (!s.taken && !s.to && !open && age(s) > 600e3) {
    done(s);
    writeJson(P.said, { id: s.id, text: 'Not picked up. Open your superagent.', at: now().toISOString() });
  }
  for (const s of all()) if (age(s) > (s.ask ? 30 * 86400e3 : s.re ? KEEP : 86400e3)) for (const ext of ['json', 'png']) fs.rmSync(file(s.id, ext), { force: true });
}
