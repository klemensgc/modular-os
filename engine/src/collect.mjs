// Sources -> classification -> prompt store (PLAN 7 "Zbieranie", FAKTY 1).
import fs from 'node:fs';
import path from 'node:path';
import { P, GENERATED, TOOL } from './paths.mjs';
import { atomicWrite, readJson, writeJson, sha256, now, out, isUnder, trimSlash, tildify, canonMemo, testEnv } from './util.mjs';

const SYSTEM_PREFIXES = ['<bash-', '<local-command-', '<command-', '<task-notification', '<system-reminder',
  '<user-memory-input', '<tool_use_error', '<persisted-output', '[Request interrupted', 'Caveat: The messages below'];
export const REASONS = ['non-interactive', 'subagent', 'own-home', 'own-marker'];
const INTERACTIVE = new Set(['cli', 'vscode', 'appServer', 'app_server', 'app-server']);

function jsonl(file) {
  let raw;
  try { raw = fs.readFileSync(file, 'utf8'); } catch { return []; }
  const rows = [];
  for (const line of raw.split('\n')) {
    if (!line.trim()) continue;
    try { const v = JSON.parse(line); if (v && typeof v === 'object') rows.push(v); } catch { /* skipped silently */ }
  }
  return rows;
}

function toMs(t) {
  if (typeof t === 'number') return Math.round(t < 1e12 ? t * 1000 : t);
  if (typeof t === 'string') return /^\d+(\.\d+)?$/.test(t) ? toMs(Number(t)) : Date.parse(t);
  return NaN;
}

function firstLine(file) {
  const fd = fs.openSync(file, 'r'), buf = Buffer.alloc(65536), parts = [];
  try {
    for (let n; (n = fs.readSync(fd, buf)) > 0;) {
      const i = buf.subarray(0, n).indexOf(10);
      parts.push(Buffer.from(buf.subarray(0, i < 0 ? n : i)));
      if (i >= 0) break;
    }
  } finally { fs.closeSync(fd); }
  return Buffer.concat(parts).toString('utf8');
}

// FAKTY 1: subagent signals first, then the interactive whitelist, else non-interactive.
export function codexKind(p = {}) {
  const s = p.source, norm = k => String(k).toLowerCase().replace(/_/g, '');
  if ((s && typeof s === 'object' && Object.keys(s).some(k => norm(k) === 'subagent'))
    || (typeof s === 'string' && norm(s) === 'subagent') || p.thread_source === 'subagent'
    || p.parent_thread_id != null || p.agent_nickname != null || p.agent_role != null) return 'subagent';
  if (typeof s === 'string' && INTERACTIVE.has(s) && (p.thread_source == null || p.thread_source === 'user')) return 'interactive';
  return 'non-interactive';
}

function codexSessions() {
  const map = new Map();
  let names;
  try { names = fs.readdirSync(P.codexSessions, { recursive: true }); } catch { return map; }
  for (const rel of names.map(String).sort()) {
    const name = path.basename(rel);
    if (!/^rollout-.*\.jsonl$/.test(name)) continue;
    let meta;
    try { meta = JSON.parse(firstLine(path.join(P.codexSessions, rel))); } catch { continue; }
    if (meta?.type !== 'session_meta') continue;
    const p = meta.payload || {};
    const id = p.id || name.match(/([0-9a-f]{8}-[0-9a-f-]{27})\.jsonl$/i)?.[1];
    if (id && !map.has(id)) map.set(id, { folder: folderOf(p.cwd), kind: codexKind(p) });
  }
  return map;
}

const folderOf = f => (typeof f === 'string' && f ? trimSlash(f) : null);
const str = v => (typeof v === 'string' ? v : '');

// Entries {client, ms, folder, session, text, kind}. MODULAROS_TEST_SOURCE_ORDER=cx,cc reverses sources (plan 11).
export function readSources(order = (testEnv('MODULAROS_TEST_SOURCE_ORDER') || 'cc,cx').split(',')) {
  const read = {
    cc: () => jsonl(P.claudeHistory).map(r => ({ client: 'cc', ms: toMs(r.timestamp), folder: folderOf(r.project),
      session: str(r.sessionId), text: r.display, kind: 'interactive' })),
    cx: () => {
      const sessions = codexSessions();
      return jsonl(P.codexHistory).map(r => {
        const m = sessions.get(r.session_id);
        return { client: 'cx', ms: toMs(r.ts), folder: m?.folder ?? null, session: str(r.session_id), text: r.text,
          kind: m?.kind ?? 'interactive' };
      });
    },
  };
  return order.flatMap(k => read[k]())
    .filter(e => typeof e.text === 'string' && e.text.trim() && Number.isFinite(e.ms) && Math.abs(e.ms) <= 8.64e15);
}

export const readExclusions = () => (readJson(P.exclusions, { paths: [] }).paths || []).map(trimSlash);
const glob = p => `//${trimSlash(p).replace(/^\/+/, '')}/**`;

// Also used by install for the home .claude/settings.json. base/private/ is closed for reading
// too (PLAN 8); install stays with the person's own terminal.
export const denyRules = () => [
  // An accent has two spellings, and the client compares letter by letter.
  ...new Set(readExclusions().flatMap(p => ['NFC', 'NFD'].map(f => `Read(${glob(p.normalize(f))})`))), `Read(${glob(path.join(P.base, 'private'))})`,
  `Read(${glob(P.inbox).replace('**', '*/question.md')})`, // a question comes through `inbox take`, so that the conversation is known to hold it
  `Bash(${TOOL} install)`, `Bash(${TOOL} install *)`,
  `Edit(${glob(P.base)})`, `Write(${glob(P.base)})`,
  `Edit(${glob(P.data)})`, `Write(${glob(P.data)})`,
];

export function writeDenyRules() {
  const s = readJson(P.homeSettings, {});
  s.permissions = { ...s.permissions, deny: denyRules() };
  writeJson(P.homeSettings, s);
}

export const context = () => ({ exclusions: readExclusions(), ownHomes: P.ownHomes, canon: canonMemo() });

// Returns null (collect) or the reason; the order is the contract's. Paths compare in
// canonical form (symlinks, case, '..'), so no spelling of a folder slips past an exclusion.
export function classify(e, ctx) {
  const c = ctx.canon ??= canonMemo(), f = e.folder && c(e.folder);
  if (f && ctx.exclusions.some(x => isUnder(f, c(x)))) return 'excluded';
  if (f && ctx.ownHomes.some(x => isUnder(f, c(x)))) return 'own-home';
  if (e.text.includes(GENERATED)) return 'own-marker';
  if (e.kind && e.kind !== 'interactive') return e.kind;
  const t = e.text.trimStart();
  if (SYSTEM_PREFIXES.some(p => t.startsWith(p)) || (e.client === 'cx' && t.startsWith('<'))) return 'non-interactive';
  return null;
}

const record = ({ id, client, ts, folder, session, text }) => ({ id, client, ts, folder, session, text });
function toRecord(e) {
  const id = sha256(`${e.client}\n${e.session}\n${e.ms}\n${e.text}`).slice(0, 16);
  return record({ id, client: e.client, ts: new Date(e.ms).toISOString(), folder: e.folder, session: e.session, text: e.text });
}

export function evaluate(entries, ctx) {
  const counts = { collected: 0, excluded: 0, unknownFolder: 0, rejected: Object.fromEntries(REASONS.map(r => [r, 0])) };
  const kept = new Map(), dropped = new Set();
  for (const e of entries) {
    const why = classify(e, ctx), r = toRecord(e);
    if (why === 'excluded') counts.excluded++;
    else if (why) counts.rejected[why]++;
    if (why) dropped.add(r.id); else kept.set(r.id, r);
  }
  return { kept, counts, dropped };
}

const byTsId = (a, b) => (a.ts < b.ts ? -1 : a.ts > b.ts ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
export const storeText = recs => [...new Map(recs.map(r => [r.id, record(r)])).values()]
  .sort(byTsId).map(r => JSON.stringify(r) + '\n').join('');
export const readStore = () => jsonl(P.promptsFile)
  .filter(r => typeof r.id === 'string' && typeof r.ts === 'string' && typeof r.text === 'string').map(record);
export const writeStore = recs => atomicWrite(P.promptsFile, storeText(recs));

const countLines = c => [
  `collected: ${c.collected}`, `excluded: ${c.excluded}`, `unknown folder: ${c.unknownFolder}`,
  `rejected: ${REASONS.map(r => `${r} ${c.rejected[r]}`).join(', ')}`];

function flags(args, allowed) {
  const bad = args.find(a => !allowed.includes(a));
  if (bad) throw new Error(`unknown argument: ${bad}`);
  return Object.fromEntries(allowed.map(a => [a, args.includes(a)]));
}

export function collect(args = []) {
  const f = flags(args, ['--init', '--include-unknown']);
  const prev = readJson(P.collectState, null);
  // An exclusion removed in the window opens its folder again for reading here.
  if (fs.existsSync(P.homeSettings)) writeDenyRules();
  if (!f['--init'] && !prev?.initialised) { out('not initialised'); return 0; }
  const ctx = context(), stored = readStore(), known = new Set(stored.map(r => r.id));
  const { kept, counts, dropped } = evaluate(readSources(), ctx);
  for (const r of stored) if (!kept.has(r.id) && !dropped.has(r.id) && !classify(r, ctx)) kept.set(r.id, r);
  const recs = [...kept.values()];
  writeStore(recs);
  counts.collected = recs.length;
  counts.unknownFolder = recs.filter(r => r.folder === null).length;
  const includeUnknown = f['--include-unknown'] || !!prev?.includeUnknown;
  writeJson(P.collectState, { initialised: true, includeUnknown, lastRun: now().toISOString(), counts });
  // Counts only, no text: lets the agent propose an analysis without reading new prompts.
  const done = new Set(readJson(P.analysedState, { ids: [] }).ids), seen = new Set();
  for (const r of recs) if (done.has(r.id)) seen.add(r.folder);
  const todo = recs.filter(r => !done.has(r.id) && (r.folder !== null || includeUnknown));
  const old = todo.filter(r => seen.has(r.folder)).length;
  out(`new: ${recs.filter(r => !known.has(r.id)).length}, total: ${recs.length}`, ...countLines(counts), `unknown-folder prompts analysed: ${includeUnknown ? 'yes' : 'no'}`,
    `not analysed yet: ${old} in projects already analysed, ${todo.length - old} in other projects`);
  return 0;
}

// What collecting would take. Reads sources only; writes nothing; never gives prompt text.
export function measure() {
  const { kept, counts } = evaluate(readSources(), context());
  const recs = [...kept.values()].sort(byTsId);
  const per = new Map();
  for (const r of recs) if (r.folder) per.set(r.folder, (per.get(r.folder) || 0) + 1);
  const projects = [...per].sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : 1)).map(([folder, count]) => ({ folder: tildify(folder), count }));
  return { collected: recs.length, conversations: new Set(recs.map(r => `${r.client} ${r.session}`)).size, first: recs[0]?.ts.slice(0, 10) ?? null, last: recs.at(-1)?.ts.slice(0, 10) ?? null,
    projects, excluded: counts.excluded, unknownFolder: recs.filter(r => r.folder === null).length, rejected: counts.rejected };
}
export function scope(args = []) {
  const f = flags(args, ['--json']), res = measure();
  if (f['--json']) { out(JSON.stringify(res, null, 2)); return 0; }
  out(`would collect: ${res.collected} prompts from ${res.conversations} conversations`, `period: ${res.first ?? '-'} .. ${res.last ?? '-'}`, 'projects:',
    ...res.projects.map(p => `  ${p.count}  ${p.folder}`), ...countLines(res).slice(1));
  return 0;
}
