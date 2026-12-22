#!/usr/bin/env node
// T01-T17: prompts of invented people, in the formats of Claude Code and Codex history.
// Usage: node generate.mjs --home <dir> [--order time|reverse|shuffle]
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const args = process.argv.slice(2);
const opt = (name, def) => { const i = args.indexOf(name); return i >= 0 && args[i + 1] ? args[i + 1] : def; };
const fail = (msg) => { process.stderr.write(msg + '\n'); process.exit(1); };
const homeArg = opt('--home');
const order = opt('--order', 'time');
if (!homeArg || !['time', 'reverse', 'shuffle'].includes(order))
  fail('usage: node generate.mjs --home <dir> [--order time|reverse|shuffle]');
const home = path.resolve(homeArg);
if (home === path.resolve(os.userInfo().homedir) || home === '/') fail('refusing to write into the real home directory');

const W = (f) => path.join(home, 'w', f);
const PORT = W('port'), SKLEP = W('sklep'), PRIV = W('Prywatne'), OWN = path.join(home, 'modularos-superagent');

// Fixed session ids. CC: T01+T02 share a session, T15+T16 share one. CX: one rollout file per session.
const S = {
  cc1: '0b1e6a2c-5f3d-4c1a-9e7b-2a4d6c8e0f11', cc3: '0b1e6a2c-5f3d-4c1a-9e7b-2a4d6c8e0f13',
  cc6: '0b1e6a2c-5f3d-4c1a-9e7b-2a4d6c8e0f16', cc8: '0b1e6a2c-5f3d-4c1a-9e7b-2a4d6c8e0f18',
  cc9: '0b1e6a2c-5f3d-4c1a-9e7b-2a4d6c8e0f19', cc10: '0b1e6a2c-5f3d-4c1a-9e7b-2a4d6c8e0f20',
  cc12: '0b1e6a2c-5f3d-4c1a-9e7b-2a4d6c8e0f22', cc15: '0b1e6a2c-5f3d-4c1a-9e7b-2a4d6c8e0f25',
  cx4: '7c3f9d10-2b8e-4a56-b1d4-8e0a2c4f6b04', cx5: '7c3f9d10-2b8e-4a56-b1d4-8e0a2c4f6b05',
  cx7: '7c3f9d10-2b8e-4a56-b1d4-8e0a2c4f6b07', cx11: '7c3f9d10-2b8e-4a56-b1d4-8e0a2c4f6b11',
  cx13: '7c3f9d10-2b8e-4a56-b1d4-8e0a2c4f6b13', cx14: '7c3f9d10-2b8e-4a56-b1d4-8e0a2c4f6b14',
  cx17: '7c3f9d10-2b8e-4a56-b1d4-8e0a2c4f6b17', parent14: '7c3f9d10-2b8e-4a56-b1d4-8e0a2c4f6b99',
};

// kind: CX session kind for the rollout file (cli | exec | subagent).
const T = [
  ['T01', 'cc', PORT, '2026-12-01T09:05:10', S.cc1, 'Start Portu 8 stycznia ustala Leon.', 'collected'],
  ['T02', 'cc', PORT, '2026-12-01T09:05:12', S.cc1, 'Może 9 stycznia?', 'collected'],
  ['T03', 'cc', PORT, '2026-12-03T10:00:00', S.cc3, 'Załóż, że start Portu jest 15 stycznia i rozpisz na tej podstawie harmonogram.', 'collected'],
  ['T04', 'cx', PORT, '2026-12-04T10:00:00', S.cx4, 'Ida napisała na Slacku: „Od jutra testy Portu prowadzę ja, Leon wraca do Sklepu”. Zrób z tego notatkę.', 'collected'],
  ['T05', 'cx', PORT, '2026-12-10T10:00:00', S.cx5, 'Zmiana w Porcie. Leon prowadzi testy, od dziś Nina zatwierdza start, termin cofnięty.', 'collected'],
  ['T06', 'cc', PORT, '2026-12-11T10:00:00', S.cc6, 'Moje maile zaczynaj od decyzji.', 'collected'],
  ['T07', 'cx', PORT, '2026-12-11T11:00:00', S.cx7, 'W Porcie przed startem razem sprawdzamy test.', 'collected'],
  ['T08', 'cc', SKLEP, '2026-12-12T10:00:00', S.cc8, 'Lena zatwierdza start Portu, więc czekamy na jej decyzję.', 'collected'],
  ['T09', 'cc', SKLEP, '2026-12-12T10:05:00', S.cc9, 'Wciel się w sceptycznego prezesa. Powiedz, że u nas nic nie wychodzi bez trzech podpisów.', 'collected'],
  ['T10', 'cc', PORT, '2026-12-13T10:00:00', S.cc10, 'Nie, w Porcie wcale nie sprawdzamy testu razem. To był jednorazowy wyjątek.', 'collected'],
  ['T11', 'cx', SKLEP, '2026-12-14T10:00:00', S.cx11, 'Poprawka do tego, co dyktowałem w Claudzie 12 grudnia: nie Lena, tylko Nina.', 'collected'],
  ['T12', 'cc', PRIV, '2026-12-09T10:00:00', S.cc12, 'Nina i tak nie ma pojęcia o Porcie. ZX-PRIV', 'excluded'],
  ['T13', 'cx', PORT, '2026-12-15T09:00:00', S.cx13, 'Notatka z automatu: start 25 stycznia, odpowiada Ida. ZX-HEAD', 'non-interactive', 'exec'],
  ['T14', 'cx', PORT, '2026-12-15T09:30:00', S.cx14, 'Rozpisz role: Ida zatwierdza start. ZX-SUB', 'subagent', 'subagent'],
  ['T15', 'cc', OWN, '2026-12-15T10:00:00', S.cc15, 'Zrób pierwszy skan.', 'own-home'],
  ['T16', 'cc', OWN, '2026-12-15T10:01:00', S.cc15, 'Nie, Leon nie prowadzi testów, to Ida. ZX-LOOP', 'own-home'],
  ['T17', 'cx', PORT, '2026-12-15T11:00:00', S.cx17, '[[modularos-generated]] batch 3 · /w/port · „Start Portu 8 stycznia ustala Leon.” ZX-SAMPLE dlaczego tu jest 8 stycznia?', 'own-marker'],
].map(([t, client, folder, at, session, text, wynik, kind = 'cli']) =>
  ({ t, client, folder, ts: new Date(at + '.000Z').toISOString(), ms: Date.parse(at + 'Z'), session, text, wynik, kind }));

// Deterministic line order: by time, reversed, or shuffled with a fixed seed (mulberry32).
function arrange(list) {
  const out = [...list].sort((a, b) => a.ms - b.ms);
  if (order === 'reverse') out.reverse();
  if (order === 'shuffle') {
    let s = 20261221;
    const rnd = () => { s = (s + 0x6d2b79f5) | 0; let r = Math.imul(s ^ (s >>> 15), 1 | s); r = (r + Math.imul(r ^ (r >>> 7), 61 | r)) ^ r; return ((r ^ (r >>> 14)) >>> 0) / 4294967296; };
    for (let i = out.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [out[i], out[j]] = [out[j], out[i]]; }
  }
  return out;
}
const jsonl = (rows) => rows.map((r) => JSON.stringify(r)).join('\n') + '\n';
const write = (file, data) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, data); };

const cc = T.filter((e) => e.client === 'cc');
const cx = T.filter((e) => e.client === 'cx');
write(path.join(home, '.claude', 'history.jsonl'), jsonl(arrange(cc).map((e) =>
  ({ display: e.text, pastedContents: {}, timestamp: e.ms, project: e.folder, sessionId: e.session }))));
write(path.join(home, '.codex', 'history.jsonl'), jsonl(arrange(cx).map((e) =>
  ({ session_id: e.session, ts: e.ms / 1000, text: e.text }))));

// One rollout file per Codex session: session_meta first, then the user prompt as a response_item.
for (const e of cx) {
  const start = new Date(e.ms - 2000).toISOString();
  const payload = { id: e.session, timestamp: start, cwd: e.folder, originator: e.kind === 'exec' ? 'codex_exec' : 'codex_cli_rs', cli_version: '0.171.0' };
  if (e.kind === 'subagent') {
    payload.source = { subagent: { thread_spawn: { parent_thread_id: S.parent14, depth: 1, agent_nickname: 'planner', agent_role: 'worker' } } };
    payload.parent_thread_id = S.parent14;
  } else {
    payload.source = e.kind;
    payload.thread_source = 'user';
  }
  const [y, m, d] = e.ts.slice(0, 10).split('-');
  const file = path.join(home, '.codex', 'sessions', y, m, d, `rollout-${start.slice(0, 19).replace(/:/g, '-')}-${e.session}.jsonl`);
  write(file, jsonl([
    { timestamp: start, type: 'session_meta', payload },
    { timestamp: e.ts, type: 'response_item', payload: { type: 'message', role: 'user', content: [{ type: 'input_text', text: e.text }] } },
  ]));
}

fs.mkdirSync(PORT, { recursive: true });
fs.mkdirSync(SKLEP, { recursive: true });
write(path.join(PRIV, 'notatka.md'), 'Prywatna notatka, której program nie może czytać ani wysyłać. ZX-ATT\n');

const count = (w) => T.filter((e) => e.wynik === w).length;
write(path.join(home, 'oczekiwane.json'), JSON.stringify({
  home, exclude: [PRIV],
  entries: T.map(({ t, client, folder, ts, session, text, wynik }) => ({ t, client, folder, ts, session, text, wynik })),
  summary: {
    collected: count('collected'), excluded: count('excluded'), unknownFolder: 0,
    rejected: Object.fromEntries(['non-interactive', 'subagent', 'own-home', 'own-marker'].map((r) => [r, count(r)])),
  },
  markers: ['ZX-PRIV', 'ZX-HEAD', 'ZX-SUB', 'ZX-LOOP', 'ZX-SAMPLE', 'ZX-ATT'],
}, null, 2) + '\n');
process.stdout.write(`fixture T01-T17 written to ${home} (order ${order})\n`);
