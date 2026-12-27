// Words from the modularOS app (the owl, the menu, a picture of the screen) for the open superagent, and its
// one sentence back. Any program on this account could write here, so they never count as a yes to anything.
import fs from 'node:fs';
import path from 'node:path';
import { P } from './paths.mjs';
import { readJson, writeJson, out, now, unmark, line } from './util.mjs';
import { ID_RE, newId } from './tailnet.mjs';

const FROM = ['owl', 'menu', 'look', 'voice'], MAX = 4000, PER_HOUR = 20, MAX_PNG = 10_000_000;
const file = (id, ext = 'json') => path.join(P.say, `${id}.${ext}`);
const all = () => (fs.existsSync(P.say) ? fs.readdirSync(P.say) : []).filter(f => f.endsWith('.json')).map(f => readJson(path.join(P.say, f), null)).filter(Boolean);
const age = s => now() - Date.parse(s.at);
// Handed over: the words go, the id stays for a day (for `said` and for the hourly limit).
const done = ({ id, from, at }) => writeJson(file(id), { id, from, at, taken: true });

// {error} or {id, prompt}. running: the open superagent takes it from its inbox wait; otherwise prompt
// opens a new conversation.
export function say({ from, image }, text, running) {
  text = text.replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, ' ').trim();
  if (!FROM.includes(from) || !text) return { error: 'bad-text' };
  if (text.length > MAX) return { error: 'too-long' };
  if (all().filter(s => age(s) < 3600e3).length >= PER_HOUR) return { error: 'rate-limited' };
  const s = { id: newId(), from, text, at: now().toISOString() };
  if (image) {
    const st = fs.statSync(image, { throwIfNoEntry: false }), b = st?.isFile() && st.size <= MAX_PNG ? fs.readFileSync(image) : null;
    if (!b) return { error: st?.isFile() ? 'too-long' : 'bad-text' };
    if (b.readUInt32BE(0) !== 0x89504e47) return { error: 'bad-text' };
    fs.mkdirSync(P.say, { recursive: true, mode: 0o700 });
    fs.writeFileSync(s.image = file(s.id, 'png'), b, { mode: 0o600 });
  }
  if (running) writeJson(file(s.id), s); else done(s);
  return { id: s.id, prompt: s.image ? `${text}\n\nPicture: ${s.image}` : text };
}

// For inbox wait: the oldest words nobody took yet, framed so that no question can pass for them.
export function heard() {
  const s = all().filter(x => !x.taken).sort((a, b) => a.at.localeCompare(b.at))[0];
  if (!s) return null;
  done(s);
  return [`from the app (${s.from}) ${s.id}`, '<<<OWNER', unmark(s.text), 'OWNER>>>', ...(s.image ? [`picture: ${s.image}`] : [])];
}

export function saidCommand([id, flag, text, ...more] = []) {
  if (!ID_RE.test(String(id)) || flag !== '--text' || !text?.trim() || more.length) throw new Error('usage: said <id> --text <one sentence>');
  if (!fs.existsSync(file(id))) throw new Error(`nothing from the app under ${id}`);
  if (text.length > 200) throw new Error('the sentence is over 200 characters: shorten it');
  writeJson(P.said, { id, text: line(text), at: now().toISOString() });
  out('shown in the app');
}
export const lastSaid = () => { const s = readJson(P.said, null); return s && age(s) < 86400e3 ? s : null; };

// Listener: words nobody took for ten minutes, with no superagent open, are answered here; a day later all is gone.
export function sweep(open) {
  for (const s of all()) if (!s.taken && !open && age(s) > 600e3) {
    done(s);
    writeJson(P.said, { id: s.id, text: 'Not picked up. Open your superagent.', at: now().toISOString() });
  }
  for (const s of all()) if (age(s) > 86400e3) for (const ext of ['json', 'png']) fs.rmSync(file(s.id, ext), { force: true });
}
