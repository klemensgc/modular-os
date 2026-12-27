// Edits to files that are the person's own: a marked block in a text file, permission rules and a hook in
// ~/.claude/settings.json. Everything around our part stays as it was.
import fs from 'node:fs';
import { P, TOOL } from './paths.mjs';
import { atomicWrite, fail, tildify } from './util.mjs';
import { q } from './open.mjs';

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

export const BLOCK = block('modularos-engine'); // what install adds to the person's CLAUDE.md and AGENTS.md

// One change to the person's settings: change(s) edits the parsed file in place.
function edit(change) {
  const f = P.claudeSettings, has = fs.existsSync(f), raw = has ? fs.readFileSync(f, 'utf8') : '{}\n', nl = raw.endsWith('\n') ? '\n' : '';
  let s; try { s = JSON.parse(raw); } catch { fail(`${tildify(f)} is not valid JSON; fix it first`); }
  const indent = [2, 4, '\t', 0].find(i => JSON.stringify(s, null, i) + nl === raw) ?? 2; // the person's own formatting stays
  change(s);
  if (!Object.keys(s).length) return fs.rmSync(f, { force: true });
  const text = JSON.stringify(s, null, has ? indent : 2) + nl;
  if (text === raw) return;
  const real = has ? fs.realpathSync(f) : f, mode = has ? fs.statSync(f).mode & 0o777 : 0o600;
  atomicWrite(real, text, mode);
}

// lists: {ask: [...], allow: [...], ...}. on: our rules are there once; off: they are gone.
export const editRules = (lists, on) => edit(s => {
  s.permissions = { ...s.permissions };
  for (const [list, rules] of Object.entries(lists)) {
    s.permissions[list] = (s.permissions[list] ?? []).filter(r => !rules.includes(r)).concat(on ? rules : []);
    if (!s.permissions[list].length) delete s.permissions[list];
  }
  if (!Object.keys(s.permissions).length) delete s.permissions;
});

// The hook that brings a result of /delegate back into its conversation. on: ours is there once; off: it is gone,
// everything else stays. Only on a Mac that sends work: `delegate use` puts it in, the last `use --remove` takes it out.
export const editHook = on => edit(s => {
  const ours = h => String(h.command).endsWith(`/${TOOL}' delegate hook`), groups = s.hooks?.SessionStart ?? [];
  if (!on && !groups.some(g => g.hooks?.some(ours))) return;
  const next = groups.filter(g => !g.hooks?.length || !g.hooks.every(ours)).map(g => (g.hooks?.some(ours) ? { ...g, hooks: g.hooks.filter(h => !ours(h)) } : g));
  if (on) next.push({ matcher: 'resume|fork', hooks: [{ type: 'command', command: `${q(P.shim)} delegate hook`, asyncRewake: true, timeout: 86400 }] });
  s.hooks = { ...s.hooks, SessionStart: next };
  if (!next.length) delete s.hooks.SessionStart;
  if (!Object.keys(s.hooks).length) delete s.hooks;
});
