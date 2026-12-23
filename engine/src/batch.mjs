// batch next / batch commit: one project per batch, cursor saved with the nodes in one step.
import fs from 'node:fs';
import { P } from './paths.mjs';
import { atomicWrite, readJson, sha256, out, cut, unmark, building } from './util.mjs';
import { readStore } from './collect.mjs';
import { applyChanges, reindex, readChangeFile, tilde } from './base.mjs';

const MAX_PROMPTS = 120, MAX_CHARS = 24000, WINDOW_MS = 90 * 86400000, TOP = 10;

// The protocol, and its one end that fits: "save" in a conversation, "answer" in the background (build.mjs).
function protocol(how) {
  const [text, ...ends] = fs.readFileSync(new URL('../home/PROTOCOL.md', import.meta.url), 'utf8').split('\n## How to ');
  return `${text}\n## How to ${ends.find((e) => e.startsWith(how))}`;
}

const flat = (t) => t.replace(/\r?\n/g, '\\n');
// A single prompt longer than the batch limit is cut, so no batch exceeds it.
const clip = (t) => (t.length > MAX_CHARS ? cut(t, MAX_CHARS) + ' …[truncated]' : t);

// Projects (folders) ranked by prompt count in the 90 days before the newest stored prompt.
function ranking(prompts, all, includeUnknown) {
  const newest = prompts.reduce((m, p) => Math.max(m, Date.parse(p.ts)), 0);
  const groups = new Map();
  for (const p of prompts) {
    if (p.folder === null && !includeUnknown) continue;
    const g = groups.get(p.folder) ?? { folder: p.folder, count: 0, latest: '' };
    if (Date.parse(p.ts) >= newest - WINDOW_MS) g.count++;
    if (p.ts > g.latest) g.latest = p.ts;
    groups.set(p.folder, g);
  }
  const ranked = [...groups.values()].sort((a, b) => b.count - a.count || b.latest.localeCompare(a.latest) || String(a.folder).localeCompare(String(b.folder)));
  return (all ? ranked : ranked.slice(0, TOP)).map((g) => g.folder);
}

// What is there to analyse, and in which projects: the 10 most active ones, or all.
function pending(all) {
  const prompts = readStore(), done = new Set(readJson(P.analysedState, { ids: [] }).ids);
  return { prompts, done, projects: ranking(prompts, all, !!readJson(P.collectState, {}).includeUnknown) };
}
export function openProjects() {
  const { prompts, done, projects } = pending(false);
  return projects.filter((f) => prompts.some((p) => p.folder === f && !done.has(p.id)));
}

// only: this project instead of the most active ones.
export function nextBatch(all = false, only = undefined) {
  const { prompts, done, projects: active } = pending(all), projects = only === undefined ? active : [only], byId = new Map(prompts.map((p) => [p.id, p]));
  const todo = prompts.filter((p) => !done.has(p.id) && projects.includes(p.folder));
  // An open batch already marked analysed (commit cut short) is not served again.
  let open = readJson(P.batchState, null), items = open ? open.ids.filter((id) => !done.has(id)).map((id) => byId.get(id)).filter(Boolean) : [];
  if (!items.length) {
    const project = projects.find((f) => todo.some((p) => p.folder === f));
    if (project === undefined) {
      if (open) fs.rmSync(P.batchState, { force: true });
      const wait = prompts.filter((p) => !done.has(p.id) && !projects.includes(p.folder));
      return { open: null, others: wait.filter((p) => p.folder !== null).length, unknown: wait.filter((p) => p.folder === null).length };
    }
    const cand = todo.filter((p) => p.folder === project).sort((a, b) => b.ts.localeCompare(a.ts) || a.id.localeCompare(b.id));
    let chars = 0;
    for (const p of cand) {
      const len = Math.min(flat(p.text).length, MAX_CHARS);
      if (items.length === MAX_PROMPTS || (items.length && chars + len > MAX_CHARS)) break;
      items.push(p);
      chars += len;
    }
    const ids = items.map((p) => p.id);
    open = { id: sha256(ids.join('\n')).slice(0, 12), project, ids };
    atomicWrite(P.batchState, JSON.stringify(open) + '\n');
  }
  const inBatch = new Set(open.ids);
  return { open, items, remaining: todo.filter((p) => !inBatch.has(p.id)).length };
}

export function commitBatch(id, change) {
  const open = readJson(P.batchState, null);
  if (!open) throw new Error('no open batch');
  if (open.id !== id) throw new Error(`batch id does not match the open batch ${open.id}`);
  const ids = [...new Set([...readJson(P.analysedState, { ids: [] }).ids, ...open.ids])].sort();
  const r = applyChanges(change, [{ file: P.analysedState, data: JSON.stringify({ ids }) + '\n' }, { file: P.batchState, data: null }]);
  reindex();
  return { ...r, analysed: open.ids.length };
}

// A batch as the agent reads it. extra: lines before the prompts.
export function printBatch(b, how, extra = []) {
  return [protocol(how), `batch: ${b.open.id}`, `project: ${b.open.project === null ? '(unknown folder)' : tilde(b.open.project)}`, `prompts in batch: ${b.items.length}`, ...extra,
    '<<<PROMPTS', ...b.items.map((p) => `[${p.id.slice(0, 8)}] ${p.ts.slice(0, 10)} ${p.client} ${clip(unmark(flat(p.text)))}`), 'PROMPTS>>>'].join('\n');
}

export function batchCommand([sub, ...rest] = []) {
  if (building()) throw new Error('your knowledge base is being built in the background');
  if (sub === 'next' && rest.every((a) => a === '--all')) {
    const b = nextBatch(rest.includes('--all'));
    if (b.open) return out(printBatch(b, 'save', [`remaining after this batch: ${b.remaining}`]));
    out('nothing to analyse', ...(b.others ? [`${b.others} prompts wait in less active projects; only if the person asks: modularos batch next --all`] : []),
      ...(b.unknown ? [`${b.unknown} prompts have no known folder; they are analysed only with the person's consent (collect --include-unknown)`] : []));
  } else if (sub === 'commit' && rest.length === 2) {
    const r = commitBatch(rest[0], readChangeFile(rest[1]));
    fs.rmSync(P.build, { force: true }); // what stopped in the background goes on here
    out(`committed: ${r.written} nodes written, ${r.removed} removed, ${r.analysed} prompts marked analysed`);
  } else throw new Error('usage: modularos batch next [--all] | batch commit <batch-id> <file.json>');
}
