// Knowledge base: node parse/render, change files, index, source drops.
import fs from 'node:fs';
import path from 'node:path';
import { P } from './paths.mjs';
import { atomicWrite, now, out, isUnder, tildify, expandHome, canon, canonMemo, cut } from './util.mjs';
import { readStore } from './collect.mjs';

const TYPES = { projects: ['project'], people: ['person'], rules: ['rule'], me: ['me'], private: ['project', 'person', 'rule', 'me'] };
const ORDER = ['projects', 'people', 'rules', 'me'];
const PATH_RE = /^(projects|people|rules|me|private)\/[a-z0-9-]+\.md$/;
const CLIENTS = { cc: 'claude-code', cx: 'codex' };
const EXCLUDED_NOTE = 'Some sources were excluded; re-check this node.';
const HEADER = '# Base index\n\nOne line per node: path | what it is | people | updated.\n\n';
const MAX_INDEX_LINES = 200, RECENT = 50;

const today = () => now().toISOString().slice(0, 10);
export const tilde = (p) => (p === null ? 'unknown' : tildify(p));
const arr = (v) => (Array.isArray(v) ? v : v ? [v] : []);

export const readPrompts = readStore;

export function parseNode(text) {
  const m = /^---\n([\s\S]*?)\n---\n([\s\S]*)$/.exec(text.replace(/\r\n/g, '\n'));
  if (!m) return null;
  const head = {};
  let list = null;
  for (const line of m[1].split('\n')) {
    const item = /^\s+- (.*)$/.exec(line);
    if (item && list) { list.push(item[1]); continue; }
    const kv = /^([a-z]+):\s*(.*)$/.exec(line);
    if (!kv) continue;
    list = null;
    if (kv[2] === '') head[kv[1]] = list = [];
    else head[kv[1]] = kv[2].startsWith('[') ? kv[2].slice(1, -1).split(',').map((s) => s.trim()).filter(Boolean) : kv[2];
  }
  const sec = (name) => (new RegExp(`^## ${name}\\n([\\s\\S]*?)(?=^## |(?![\\s\\S]))`, 'm').exec(m[2])?.[1] ?? '').trim();
  const sources = arr(head.sources).flatMap((s) => {
    const r = /^\{client: (.*?), date: (.*?), folder: (.*)\}$/.exec(s);
    return r ? [{ client: r[1], date: r[2], folder: r[3] }] : [];
  });
  const open = sec('Open questions').split('\n').filter((l) => l.startsWith('- ')).map((l) => l.slice(2).trim()).filter((q) => q && q !== 'None.');
  return { type: head.type ?? '', status: head.status ?? '', updated: head.updated ?? '', people: arr(head.people), where: arr(head.where), sources, state: sec('State'), open };
}

export function renderNode(n) {
  const list = (k, a, f = (x) => x) => (a.length ? `${k}:\n${a.map((x) => `  - ${f(x)}`).join('\n')}` : `${k}: []`);
  return ['---', `type: ${n.type}`, `status: ${n.status}`, `updated: ${n.updated}`, `people: [${n.people.join(', ')}]`,
    list('where', n.where), list('sources', n.sources, (s) => `{client: ${s.client}, date: ${s.date}, folder: ${s.folder}}`),
    '---', '', '## State', '', n.state, '', '## Open questions', '',
    ...(n.open.length ? n.open.map((q) => `- ${q}`) : ['- None.']), ''].join('\n');
}

// Relative paths of every .md file on the shelves (not shelf indexes, not symlinks).
export function nodeFiles() {
  return Object.keys(TYPES).flatMap((s) => {
    const d = path.join(P.base, s);
    if (!fs.existsSync(d)) return [];
    return fs.readdirSync(d, { withFileTypes: true })
      .filter((e) => e.isFile() && e.name.endsWith('.md') && e.name !== 'index.md').map((e) => `${s}/${e.name}`).sort();
  });
}
const readNode = (rel) => parseNode(fs.readFileSync(path.join(P.base, rel), 'utf8'));

function target(rel) {
  if (typeof rel !== 'string' || !PATH_RE.test(rel) || rel.endsWith('/index.md')) throw new Error(`invalid node path: ${String(rel).slice(0, 80)}`);
  const [shelf] = rel.split('/');
  fs.mkdirSync(path.join(P.base, shelf), { recursive: true });
  const real = fs.realpathSync(P.base);
  if (fs.realpathSync(path.join(P.base, shelf)) !== path.join(real, shelf)) throw new Error(`shelf leaves the base: ${shelf}`);
  const file = path.join(P.base, rel);
  if (fs.lstatSync(file, { throwIfNoEntry: false })?.isSymbolicLink()) throw new Error(`node is a symlink: ${rel}`);
  return file;
}

// Writes [{file, data|null}] (null deletes); on any failure restores every file it touched.
function commitWrites(writes) {
  const backup = writes.map((w) => ({ file: w.file, data: fs.existsSync(w.file) ? fs.readFileSync(w.file) : null }));
  try {
    for (const w of writes) w.data === null ? fs.rmSync(w.file, { force: true }) : atomicWrite(w.file, w.data);
  } catch (e) {
    for (const b of backup) {
      try { b.data === null ? fs.rmSync(b.file, { force: true }) : atomicWrite(b.file, b.data); } catch {}
    }
    throw e;
  }
}

function resolver() {
  const prompts = readPrompts();
  return (ref) => {
    if (typeof ref !== 'string' || !/^[0-9a-f]{8,16}$/.test(ref)) throw new Error(`invalid source: ${String(ref).slice(0, 20)}`);
    const hits = prompts.filter((p) => p.id.startsWith(ref));
    if (hits.length !== 1) throw new Error(`${hits.length ? 'ambiguous' : 'unknown'} source: ${ref}`);
    const p = hits[0];
    return { client: CLIENTS[p.client] ?? p.client, date: p.ts.slice(0, 10), folder: tilde(p.folder) };
  };
}
const mergeSources = (list) => {
  const m = new Map(list.map((s) => [`${s.date}|${s.client}|${s.folder}`, s]));
  return [...m.keys()].sort().map((k) => m.get(k));
};
const updatedOf = (sources) => (sources.length ? sources.map((s) => s.date).sort().at(-1) : today());

function checkNode(n, rel) {
  const bad = (what) => { throw new Error(`${what} in ${rel}`); };
  const shelf = rel.split('/')[0];
  if (!TYPES[shelf].includes(n.type)) bad(`type does not fit ${shelf}/`);
  if (!['hypothesis', 'confirmed'].includes(n.status)) bad('invalid status');
  for (const k of ['people', 'where', 'open']) {
    if (!Array.isArray(n[k]) || n[k].some((x) => typeof x !== 'string' || !x.trim() || /\n/.test(x))) bad(`invalid ${k}`);
  }
  if (n.people.some((p) => !/^[a-z0-9-]+$/.test(p))) bad('people must be slugs');
  if (typeof n.state !== 'string' || /^## /m.test(n.state)) bad('invalid state');
}

// change = {nodes:[Node], remove:[path]}; extra = more writes in the same all-or-nothing step.
export function applyChanges(change, extra = []) {
  if (!change || typeof change !== 'object' || Array.isArray(change)) throw new Error('change must be an object');
  const nodes = change.nodes ?? [], remove = change.remove ?? [];
  if (!Array.isArray(nodes) || !Array.isArray(remove)) throw new Error('nodes and remove must be arrays');
  fs.mkdirSync(P.base, { recursive: true });
  const resolve = resolver(), seen = new Set(), writes = [];
  for (const n of nodes) {
    if (!n || typeof n !== 'object') throw new Error('invalid node');
    const file = target(n.path);
    if (seen.has(n.path)) throw new Error(`duplicate path: ${n.path}`);
    seen.add(n.path);
    const old = fs.existsSync(file) ? parseNode(fs.readFileSync(file, 'utf8')) : null;
    if (fs.existsSync(file) && !old) throw new Error(`not a node file: ${n.path}`);
    const node = { type: n.type ?? old?.type, status: n.status ?? old?.status ?? 'hypothesis', people: n.people ?? old?.people ?? [],
      where: n.where ?? old?.where ?? [], state: n.state ?? old?.state ?? '', open: n.open ?? old?.open ?? [] };
    checkNode(node, n.path);
    node.state = node.state.trim();
    if (!Array.isArray(n.sources ?? [])) throw new Error(`invalid sources in ${n.path}`);
    node.sources = mergeSources([...(old?.sources ?? []), ...(n.sources ?? []).map(resolve)]);
    node.updated = updatedOf(node.sources);
    writes.push({ file, data: renderNode(node) });
  }
  for (const rel of remove) {
    const file = target(rel);
    if (seen.has(rel)) throw new Error(`duplicate path: ${rel}`);
    seen.add(rel);
    if (!fs.existsSync(file)) throw new Error(`no such node: ${rel}`);
    writes.push({ file, data: null });
  }
  commitWrites([...writes, ...extra]);
  return { written: nodes.length, removed: remove.length };
}

// After a new exclusion: strip sources and where entries under absPath; nodes left with no
// sources (that had some) are deleted, the others go back to hypothesis.
export function dropSourcesUnder(absPath) {
  const root = canon(expandHome(absPath)), c = canonMemo(), writes = [], changed = [], removed = [];
  const gone = (p) => p !== 'unknown' && isUnder(c(expandHome(p)), root);
  for (const rel of nodeFiles()) {
    const n = readNode(rel);
    if (!n) continue;
    const keep = n.sources.filter((s) => !gone(s.folder)), where = n.where.filter((w) => !gone(w));
    if (keep.length === n.sources.length && where.length === n.where.length) continue;
    const file = path.join(P.base, rel);
    if (n.sources.length && !keep.length) { writes.push({ file, data: null }); removed.push(rel); continue; }
    Object.assign(n, { sources: keep, where, status: 'hypothesis', updated: updatedOf(keep) });
    if (!n.open.includes(EXCLUDED_NOTE)) n.open.push(EXCLUDED_NOTE);
    writes.push({ file, data: renderNode(n) });
    changed.push(rel);
  }
  commitWrites(writes);
  return { changed, removed };
}

function firstSentence(state) {
  const t = state.replace(/^\s*[-*]\s+/gm, '').replace(/\s+/g, ' ').replace(/\|/g, '/').trim();
  const s = /^.*?[.!?](?=\s|$)/.exec(t)?.[0] ?? t;
  return !s ? '-' : s.length > 160 ? cut(s, 159) + '…' : s;
}

export function reindex() {
  fs.mkdirSync(P.base, { recursive: true });
  const rows = nodeFiles().filter((r) => !r.startsWith('private/')).flatMap((rel) => {
    const n = readNode(rel);
    return n ? [{ rel, n, shelf: rel.split('/')[0] }] : [];
  });
  const byShelf = (a, b) => ORDER.indexOf(a.shelf) - ORDER.indexOf(b.shelf) || (a.rel < b.rel ? -1 : 1);
  const lines = (rs) => rs.sort(byShelf).map(({ rel, n }) => `- ${rel} | ${firstSentence(n.state)} | ${n.people.join(', ') || '-'} | ${n.updated}\n`).join('');
  const full = HEADER + lines([...rows]);
  const split = full.split('\n').length - 1 > MAX_INDEX_LINES;
  const writes = [];
  if (!split) writes.push({ file: path.join(P.base, 'index.md'), data: full });
  else {
    const recent = [...rows].sort((a, b) => b.n.updated.localeCompare(a.n.updated) || byShelf(a, b)).slice(0, RECENT);
    const note = `\nThe ${RECENT} most recently updated of ${rows.length} nodes. Full lists: ${ORDER.map((s) => `${s}/index.md`).join(', ')}.\n`;
    writes.push({ file: path.join(P.base, 'index.md'), data: HEADER + lines(recent) + note });
  }
  for (const s of ORDER) {
    const file = path.join(P.base, s, 'index.md');
    if (split) writes.push({ file, data: HEADER.replace('# Base index', `# Base index: ${s}`) + lines(rows.filter((r) => r.shelf === s)) });
    else if (fs.existsSync(file)) writes.push({ file, data: null });
  }
  commitWrites(writes);
  return { nodes: rows.length, split };
}

export function readChangeFile(file) {
  let text;
  try { text = fs.readFileSync(path.resolve(file), 'utf8'); } catch { throw new Error(`cannot read ${file}`); }
  try { return JSON.parse(text); } catch { throw new Error(`${file} is not valid JSON`); }
}

// Read access for the ask skill, so it never opens base files itself: the index with any shelf
// indexes, and one node. Never private/, never a path outside the base or through a link.
function showIndex() {
  if (!fs.existsSync(P.baseIndex)) throw new Error('no base index: the base is not built yet');
  const files = [P.baseIndex, ...ORDER.map((s) => path.join(P.base, s, 'index.md')).filter((f) => fs.existsSync(f))];
  out(...files.flatMap((f) => [`== base/${path.relative(P.base, f)}`, fs.readFileSync(f, 'utf8').trimEnd()]));
}
function showNode(arg) {
  const rel = [`${P.base}/`, `${tildify(P.base)}/`, 'base/'].reduce((r, p) => (r.startsWith(p) ? r.slice(p.length) : r), arg), file = path.join(P.base, rel);
  if (!PATH_RE.test(rel) || rel.startsWith('private/')) throw new Error('refused: base show reads only nodes under base/projects, people, rules and me');
  if (!fs.lstatSync(file, { throwIfNoEntry: false })?.isFile() || !isUnder(canon(file), path.join(canon(P.base), rel.split('/')[0]))) throw new Error(`no such node: ${rel}`);
  out(`node: base/${rel}`, fs.readFileSync(file, 'utf8').trimEnd());
}

const USAGE = 'usage: modularos-c base apply <file.json> | base reindex | base index | base show <node>';
export function baseCommand([sub, file, ...more] = []) {
  if (more.length) throw new Error(USAGE);
  if (sub === 'apply' && file) {
    const r = applyChanges(readChangeFile(file));
    const i = reindex();
    out(`applied: ${r.written} nodes written, ${r.removed} removed; index: ${i.nodes} nodes`);
  } else if (sub === 'reindex') {
    const i = reindex();
    out(`index: ${i.nodes} nodes${i.split ? ', shelf indexes written' : ''}`);
  } else if (sub === 'index' && !file) showIndex();
  else if (sub === 'show' && file) showNode(file);
  else throw new Error(USAGE);
}
