import { test, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { dataOf } from './helpers/two-macs.mjs';

// Temp HOME set before any path is read; paths follow HOME.
const ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-base-'));
process.env.HOME = path.join(ROOT, 'home');
process.env.MODULAROS_TEST_NOW = '2026-12-20T12:00:00.000Z';
const REF = fileURLToPath(new URL('./fixtures/base/', import.meta.url));
const base = await import('../src/base.mjs'), { P } = await import('../src/paths.mjs');
after(() => fs.rmSync(ROOT, { recursive: true, force: true }));

const HOME = process.env.HOME, MC = path.join(HOME, 'modularos-superagent'), BASE = path.join(MC, 'base');
const rd = (rel) => fs.readFileSync(path.join(BASE, rel), 'utf8');
const has = (rel) => fs.existsSync(path.join(BASE, rel));
function prompts(list) {
  const rows = list.map((p, i) => ({ id: p.id ?? crypto.createHash('sha256').update(`${i}\n${p.ts}`).digest('hex').slice(0, 16),
    client: p.client ?? 'cc', ts: p.ts, folder: p.folder === undefined ? path.join(HOME, 'w', 'port') : p.folder, session: '', text: p.text ?? 'x' }));
  fs.mkdirSync(path.join(MC, 'prompts'), { recursive: true });
  fs.writeFileSync(path.join(MC, 'prompts', 'prompts.jsonl'), rows.map((r) => JSON.stringify(r) + '\n').join(''));
  return rows;
}
const node = (p, extra = {}) => ({ path: p, type: 'project', status: 'hypothesis', people: [], where: [], sources: [], state: 'Something.', open: [], ...extra });

beforeEach(() => fs.rmSync(MC, { recursive: true, force: true }));

test('reference nodes: parse -> render -> parse is identical (and render is byte-identical)', () => {
  fs.cpSync(REF, BASE, { recursive: true });
  let count = 0;
  for (const rel of base.nodeFiles()) {
    const text = rd(rel), n = base.parseNode(text);
    if (rel === 'private/notes.md') { assert.equal(n, null); continue; }
    assert.equal(base.renderNode(n), text, rel);
    assert.deepEqual(base.parseNode(base.renderNode(n)), n, rel);
    count++;
  }
  assert.equal(count, 17);
  const atlas = base.parseNode(rd('projects/atlas.md'));
  assert.deepEqual(atlas.people, ['greta-lund', 'priya-halden']);
  assert.deepEqual(atlas.sources[0], { client: 'codex', date: '2026-11-16', folder: '~/code/atlas' });
  assert.deepEqual(base.parseNode(rd('people/jonas-vik.md')).where, []);
  assert.equal(base.parseNode(rd('people/greta-lund.md')).open.length, 0);
});

test('reindex writes the reference index format, shelf then path, no private', () => {
  fs.cpSync(REF, BASE, { recursive: true });
  base.reindex();
  const idx = rd('index.md').split('\n');
  assert.deepEqual(idx.slice(0, 4), fs.readFileSync(path.join(REF, 'index.md'), 'utf8').split('\n').slice(0, 4));
  const lines = idx.slice(4).filter(Boolean);
  assert.equal(lines.length, 17);
  for (const l of lines) assert.match(l, /^- (projects|people|rules|me)\/[a-z0-9-]+\.md \| [^|]+ \| [^|]+ \| \d{4}-\d\d-\d\d$/);
  const order = lines.map((l) => l.slice(2).split(' | ')[0]);
  assert.deepEqual(order.map((p) => p.split('/')[0]).filter((s, i, a) => a.indexOf(s) === i), ['projects', 'people', 'rules', 'me']);
  assert.ok(order.indexOf('projects/atlas.md') < order.indexOf('projects/spoke.md'));
  assert.ok(lines.includes('- projects/atlas.md | Atlas is the internal analytics warehouse with dashboards for the shops and for the team. | greta-lund, priya-halden | 2026-11-20'));
  assert.ok(!rd('index.md').includes('private') && !rd('index.md').includes('ZX-BASEPRIV'));
});

test('apply resolves sources, keeps old ones, sets updated, reads back the same', () => {
  const [a, b, c] = prompts([{ ts: '2026-12-01T10:00:00.000Z' }, { ts: '2026-12-05T10:00:00.000Z', client: 'cx' }, { ts: '2026-12-09T10:00:00.000Z', folder: null }]);
  base.applyChanges({ nodes: [{ path: 'projects/port.md', type: 'project', people: ['nina-k'], where: ['~/w/port'], sources: [b.id.slice(0, 8), a.id, a.id], state: 'Port is a service.', open: ['Who owns it?'] }] });
  let n = base.parseNode(rd('projects/port.md'));
  assert.equal(n.status, 'hypothesis');
  assert.equal(n.updated, '2026-12-05');
  assert.deepEqual(n.sources, [{ client: 'claude-code', date: '2026-12-01', folder: '~/w/port' }, { client: 'codex', date: '2026-12-05', folder: '~/w/port' }]);
  assert.equal(base.renderNode(n), rd('projects/port.md'));
  base.applyChanges({ nodes: [{ path: 'projects/port.md', sources: [c.id], state: 'Port moved.' }] });
  n = base.parseNode(rd('projects/port.md'));
  assert.equal(n.sources.length, 3);
  assert.equal(n.sources[2].folder, 'unknown');
  assert.equal(n.updated, '2026-12-09');
  assert.deepEqual(n.people, ['nina-k']);
  assert.equal(n.state, 'Port moved.');
  base.applyChanges({ nodes: [node('rules/no-sources.md', { type: 'rule' })] });
  assert.equal(base.parseNode(rd('rules/no-sources.md')).updated, '2026-12-20');
});

test('apply rejects paths outside the shelves and wrong types; nothing is written', () => {
  for (const p of ['../x.md', 'projects/../../x.md', 'projects/Bad.md', 'notes/x.md', '/etc/x.md', 'projects/index.md', 'projects/a/b.md', 'projects/x.txt', 42]) {
    assert.throws(() => base.applyChanges({ nodes: [node('projects/ok.md'), node(p)] }), /invalid node path/, String(p));
    assert.throws(() => base.applyChanges({ nodes: [node('projects/ok.md')], remove: [p] }), /invalid node path/, String(p));
  }
  assert.throws(() => base.applyChanges({ nodes: [node('projects/ok.md'), node('people/x.md')] }), /type does not fit/);
  assert.throws(() => base.applyChanges({ nodes: [node('projects/ok.md', { status: 'sure' })] }), /status/);
  assert.throws(() => base.applyChanges({ nodes: [node('projects/ok.md', { state: 'a\n## Sneaky' })] }), /state/);
  assert.throws(() => base.applyChanges({ nodes: [node('projects/ok.md', { people: ['Nina K'] })] }), /slugs/);
  assert.ok(!has('projects/ok.md'));
  assert.deepEqual(fs.readdirSync(HOME).sort(), ['modularos-superagent']);
  base.applyChanges({ nodes: [node('private/x.md', { type: 'person' })] });
  assert.ok(has('private/x.md'));
});

test('apply is all or nothing: bad source or failed write leaves every file as it was', () => {
  const [a] = prompts([{ ts: '2026-12-01T10:00:00.000Z' }]);
  base.applyChanges({ nodes: [node('projects/c.md', { sources: [a.id] })] });
  const before = rd('projects/c.md');
  assert.throws(() => base.applyChanges({ nodes: [node('projects/a.md'), node('projects/c.md', { state: 'New.' }), node('projects/b.md', { sources: ['deadbeefdeadbeef'] })] }), /unknown source/);
  assert.ok(!has('projects/a.md'));
  assert.equal(rd('projects/c.md'), before);
  fs.writeFileSync(path.join(BASE, 'blocker'), 'x'); // the last write fails: its parent is a file
  assert.throws(() => base.applyChanges({ nodes: [node('projects/a.md'), node('projects/c.md', { state: 'New.' })] }, [{ file: path.join(BASE, 'blocker', 'x'), data: 'y' }]));
  assert.ok(!has('projects/a.md'));
  assert.equal(rd('projects/c.md'), before);
  assert.throws(() => base.applyChanges({ remove: ['projects/zzz.md'] }), /no such node/);
});

test('a shelf symlinked outside the base is refused', () => {
  const outside = path.join(ROOT, 'outside');
  fs.mkdirSync(outside, { recursive: true });
  fs.mkdirSync(BASE, { recursive: true });
  fs.symlinkSync(outside, path.join(BASE, 'rules'));
  assert.throws(() => base.applyChanges({ nodes: [node('rules/x.md', { type: 'rule' })] }), /leaves the base/);
  assert.deepEqual(fs.readdirSync(outside), []);
});

test('index above 200 lines keeps the 50 newest and writes shelf indexes', () => {
  const rows = prompts(Array.from({ length: 205 }, (_, i) => ({ ts: new Date(Date.UTC(2026, 0, 1) + i * 86400000).toISOString() })));
  base.applyChanges({ nodes: rows.map((r, i) => node(`projects/p-${String(i).padStart(3, '0')}.md`, { sources: [r.id] })) });
  base.applyChanges({ nodes: [node('people/ann.md', { type: 'person', people: ['ann'] })] });
  const r = base.reindex();
  assert.equal(r.split, true);
  const main = rd('index.md').split('\n').filter((l) => l.startsWith('- '));
  assert.equal(main.length, 50);
  assert.ok(main.some((l) => l.startsWith('- people/ann.md')));
  assert.ok(main.some((l) => l.startsWith('- projects/p-204.md')));
  assert.ok(!main.some((l) => l.startsWith('- projects/p-155.md')));
  assert.ok(rd('index.md').split('\n').length <= 200);
  assert.equal(rd('projects/index.md').split('\n').filter((l) => l.startsWith('- ')).length, 205);
  assert.equal(base.nodeFiles().length, 206);
  base.applyChanges({ remove: rows.slice(0, 200).map((_, i) => `projects/p-${String(i).padStart(3, '0')}.md`) });
  assert.equal(base.reindex().split, false);
  assert.ok(!has('projects/index.md'));
  assert.equal(rd('index.md').split('\n').filter((l) => l.startsWith('- ')).length, 6);
});

test('for the app: the shelves with names and dates, private/ only as a number, a node to read with its people and neighbours', () => {
  base.applyChanges({ nodes: [
    node('people/ann.md', { type: 'person', state: 'Ann runs partnerships.\n\nShe likes short messages.', open: ['Does she sign off the list?'], people: ['tom'] }), node('people/tom.md', { type: 'person' }),
    node('projects/partner-list.md', { people: ['ann'], status: 'confirmed' }), node('projects/launch.md'), node('setup/this-computer.md', { type: 'setup' }), node('me/writing.md', { type: 'me' }), node('private/pay.md', { people: ['ann'] })] });
  assert.throws(() => base.applyChanges({ nodes: [node('setup/x.md', { type: 'rule' })] }));
  base.reindex();
  assert.match(rd('index.md'), /^- setup\/this-computer\.md \| /m);
  const at = '2026-12-20', rows = ['me/writing.md', 'people/ann.md', 'people/tom.md', 'projects/launch.md', 'projects/partner-list.md', 'setup/this-computer.md'];
  assert.deepEqual([base.shelves().files.map(f => f.path), base.shelves().private, base.shelves().files.at(-1)], [rows, 1, { path: 'setup/this-computer.md', title: 'This computer', at }]);
  assert.deepEqual(base.noteOf('people/ann.md'), { ok: true, path: 'people/ann.md', title: 'Ann', at, sure: false, text: 'Ann runs partnerships.\n\nShe likes short messages.', open: ['Does she sign off the list?'],
    people: [{ path: 'people/tom.md', title: 'Tom' }], related: [{ path: 'projects/partner-list.md', title: 'Partner list' }] });
  assert.equal(base.noteOf('projects/partner-list.md').sure, true);
  for (const p of ['private/pay.md', '../state/people.json', 'projects/../private/pay.md', 'projects/none.md', 'index.md', 'lately.md', 'undefined']) assert.deepEqual(base.noteOf(p), { ok: false, error: 'gone' }, p);
  // On a shared computer nobody sees what was written about one person.
  const state = path.join(dataOf(process.env.HOME), 'listener.json');
  assert.equal(P.listenerState, state);
  fs.mkdirSync(path.dirname(state), { recursive: true }); fs.writeFileSync(state, '{"shared":true}');
  try {
    assert.deepEqual([base.shelves().files.map(f => f.path), base.noteOf('me/writing.md')], [rows.slice(1), { ok: false, error: 'gone' }]);
  } finally { fs.rmSync(state); }
});

test('dropSourcesUnder deletes emptied nodes and downgrades partly excluded ones', () => {
  const secret = path.join(HOME, 'w', 'secret');
  const [s1, s2, k, o] = prompts([
    { ts: '2026-12-01T10:00:00.000Z', folder: secret }, { ts: '2026-12-08T10:00:00.000Z', folder: path.join(secret, 'sub') },
    { ts: '2026-12-03T10:00:00.000Z', folder: path.join(HOME, 'w', 'secret2') }, { ts: '2026-12-04T10:00:00.000Z' }]);
  base.applyChanges({ nodes: [
    node('projects/gone.md', { sources: [s1.id, s2.id] }),
    node('projects/mixed.md', { status: 'confirmed', sources: [s2.id, k.id], open: ['Q?'] }),
    node('projects/kept.md', { sources: [k.id, o.id] }),
    node('rules/none.md', { type: 'rule' })] });
  const kept = rd('projects/kept.md'), none = rd('rules/none.md');
  base.dropSourcesUnder(secret + '/');
  assert.ok(!has('projects/gone.md'));
  const m = base.parseNode(rd('projects/mixed.md'));
  assert.equal(m.status, 'hypothesis');
  assert.equal(m.updated, '2026-12-03');
  assert.deepEqual(m.sources, [{ client: 'claude-code', date: '2026-12-03', folder: '~/w/secret2' }]);
  assert.deepEqual(m.open, ['Q?', 'Some sources were excluded; re-check this node.']);
  assert.equal(rd('projects/kept.md'), kept);
  assert.equal(rd('rules/none.md'), none);
});

test('the index line never splits an emoji when it cuts the first sentence', () => {
  base.applyChanges({ nodes: [node('projects/emoji.md', { state: 'a'.repeat(158) + '😀 and more text without a full stop' })] });
  base.reindex();
  const line = rd('index.md').split('\n').find((l) => l.includes('projects/emoji.md'));
  assert.ok(!/\uFFFD/.test(Buffer.from(line, 'utf8').toString('utf8')) && !/[\uD800-\uDFFF]/.test(line.replace(/\uD83D\uDE00/g, '')), line);
  assert.match(line, / a{158}… \|/);
});

test('base index and base show: the ask skill reads the base only through these; never private/, never outside', async () => {
  const { io } = await import('../src/util.mjs');
  let s = '';
  const w = io.write;
  io.write = (x) => { s += x; };
  const run = (...a) => { s = ''; base.baseCommand(a); return s; };
  try {
    assert.throws(() => run('index'), /the base is not built yet/);
    base.applyChanges({ nodes: [node('projects/port.md', { state: 'Port is a service. ZX-PUBLIC' }), node('private/hid.md', { state: 'ZX-PRIV' })] });
    base.reindex();
    const idx = run('index');
    assert.match(idx, /^\[\[modularos-generated\]\]\n== base\/index\.md\n# Base index\n/);
    assert.ok(idx.includes('- projects/port.md | Port is a service. | - | 2026-12-20') && !idx.includes('ZX-PRIV') && !idx.includes('private'));
    for (const p of ['projects/port.md', 'base/projects/port.md', path.join(BASE, 'projects/port.md'), '~/modularos-superagent/base/projects/port.md']) {
      assert.equal(run('show', p), `[[modularos-generated]]\nnode: base/projects/port.md\n${rd('projects/port.md')}`, p);
    }
    fs.symlinkSync(path.join(BASE, 'private', 'hid.md'), path.join(BASE, 'projects', 'lnk.md'));
    for (const p of ['private/hid.md', 'base/private/hid.md', 'projects/../private/hid.md', '../state/people.json', 'projects/../../x.md', '/etc/hosts', 'projects/index.md/../../private/hid.md']) {
      assert.throws(() => run('show', p), (e) => /^refused: base show reads only nodes/.test(e.message) && !s.includes('ZX-PRIV'), p);
    }
    assert.throws(() => run('show', 'projects/lnk.md'), /no such node: projects\/lnk\.md/);
    assert.throws(() => run('show', 'projects/none.md'), /no such node/);
    assert.throws(() => run('show'), /usage/);
    assert.throws(() => run('index', 'x'), /usage/);
  } finally { io.write = w; }
});
