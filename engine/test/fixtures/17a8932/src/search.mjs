// Local search over base/ (never base/private/) and the prompt store.
import fs from 'node:fs';
import path from 'node:path';
import { P } from './paths.mjs';
import { out, cut } from './util.mjs';
import { readPrompts, nodeFiles, tilde } from './base.mjs';

const MAX_HITS = 20, MAX_LEN = 300;

// Any word matches; hits with more of the words come first (then base before prompts, newest first).
export function search(words) {
  const ws = [...new Set(words.map((w) => w.toLowerCase()).filter(Boolean))];
  const score = (t) => { const l = t.toLowerCase(); return ws.filter((w) => l.includes(w)).length; };
  const snippet = (t) => {
    const flat = t.replace(/\s+/g, ' ').trim(), l = flat.toLowerCase();
    const i = ws.reduce((m, w) => { const j = l.indexOf(w); return j >= 0 && (m < 0 || j < m) ? j : m; }, -1);
    const a = i - 60 - (/[\uDC00-\uDFFF]/.test(flat[i - 60] ?? '') ? 1 : 0);
    return i > 80 ? '…' + flat.slice(a) : flat;
  };
  const hits = [];
  for (const rel of nodeFiles().filter((r) => !r.startsWith('private/'))) {
    const raw = fs.readFileSync(path.join(P.base, rel), 'utf8'), n = score(rel + '\n' + raw);
    if (n) hits.push([n, `base/${rel} | ${snippet(raw.replace(/^---\n[\s\S]*?\n---\n/, '').replace(/^(## .*|- None\.)$/gm, ''))}`]);
  }
  for (const p of readPrompts().sort((a, b) => b.ts.localeCompare(a.ts))) {
    const n = score(`${tilde(p.folder)}\n${p.text}`);
    if (n) hits.push([n, `prompt [${p.id.slice(0, 8)}] ${p.ts.slice(0, 10)} ${p.client} ${tilde(p.folder)} | ${snippet(p.text)}`]);
  }
  return hits.sort((a, b) => b[0] - a[0]).slice(0, MAX_HITS).map(([, h]) => (h.length > MAX_LEN ? cut(h, MAX_LEN - 1) + '…' : h));
}

export function searchCommand(words = []) {
  if (!words.join('').trim()) throw new Error('usage: modularos-c search <words...>');
  const hits = search(words);
  out(hits.length ? hits.join('\n') : 'no matches');
}
