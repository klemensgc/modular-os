// Edits to files that are the person's own: a marked block in a text file and permission rules in
// ~/.claude/settings.json. Everything around our part stays as it was.
import fs from 'node:fs';
import { P } from './paths.mjs';
import { atomicWrite } from './util.mjs';

const esc = s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const count = (t, m) => t.split(m).length - 1;

// The block between <!-- name:start --> and <!-- name:end -->.
export function block(name) {
  const start = `<!-- ${name}:start -->`, end = `<!-- ${name}:end -->`, re = new RegExp(`[^\\n]*${esc(start)}[\\s\\S]*?${esc(end)}`);
  return {
    has: t => t.includes(start),
    // Markers that do not pair (one start, one end, in that order) mean a hand-edited block: never guess.
    broken: t => count(t, start) !== count(t, end) || count(t, start) > 1 || (t.includes(start) && !re.test(t)),
    put(text, body, pre = '') {
      const b = `${pre}${start}\n${body.trim()}\n${pre}${end}`;
      if (re.test(text)) return text.replace(re, () => b);
      return text + (text === '' ? '' : text.endsWith('\n') ? '\n' : '\n\n') + b + '\n';
    },
    // The block with its line end, plus the blank line install put before it: never two lines joined.
    cut(t) {
      const c = re.exec(t), a = c.index - (t.slice(c.index - 2, c.index) === '\n\n' ? 1 : 0), b = c.index + c[0].length;
      return t.slice(0, a) + t.slice(t[b] === '\n' ? b + 1 : b);
    },
  };
}

// lists: {ask: [...], allow: [...], ...}. on: our rules are there once; off: they are gone.
export function editRules(lists, on) {
  const f = P.claudeSettings, has = fs.existsSync(f), raw = has ? fs.readFileSync(f, 'utf8') : '{}\n', s = JSON.parse(raw), nl = raw.endsWith('\n') ? '\n' : '';
  const indent = [2, 4, '\t', 0].find(i => JSON.stringify(s, null, i) + nl === raw) ?? 2; // the person's own formatting stays
  s.permissions = { ...s.permissions };
  for (const [list, rules] of Object.entries(lists)) {
    s.permissions[list] = (s.permissions[list] ?? []).filter(r => !rules.includes(r)).concat(on ? rules : []);
    if (!s.permissions[list].length) delete s.permissions[list];
  }
  if (!Object.keys(s.permissions).length) delete s.permissions;
  if (!Object.keys(s).length) return fs.rmSync(f, { force: true });
  const text = JSON.stringify(s, null, has ? indent : 2) + nl;
  if (text === raw) return;
  const real = has ? fs.realpathSync(f) : f, mode = has ? fs.statSync(f).mode & 0o777 : 0o600;
  atomicWrite(real, text, mode);
}
