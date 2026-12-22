import { test, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

// Temp HOME set before any path is read; paths follow HOME.
const ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-search-'));
process.env.HOME = path.join(ROOT, 'home');
process.env.MODULAROS_TEST_NOW = '2026-12-20T12:00:00.000Z';
const REF = fileURLToPath(new URL('./fixtures/base/', import.meta.url));
const search = await import('../src/search.mjs');
after(() => fs.rmSync(ROOT, { recursive: true, force: true }));

const HOME = process.env.HOME, MC = path.join(HOME, 'modularos-superagent');
function store(rows) {
  fs.mkdirSync(path.join(MC, 'prompts'), { recursive: true });
  fs.writeFileSync(path.join(MC, 'prompts', 'prompts.jsonl'), rows.map((r, i) => JSON.stringify({
    id: crypto.createHash('sha256').update(String(i)).digest('hex').slice(0, 16), client: 'cc', ts: r.ts, folder: r.folder ?? path.join(HOME, 'code', 'harbor'), session: '', text: r.text }) + '\n').join(''));
}
function capture(fn) {
  const orig = process.stdout.write;
  let s = '';
  process.stdout.write = (c) => { s += c; return true; };
  try { fn(); } finally { process.stdout.write = orig; }
  return s;
}

beforeEach(() => {
  fs.rmSync(MC, { recursive: true, force: true });
  fs.cpSync(REF, path.join(MC, 'base'), { recursive: true });
});

test('any word matches, case-insensitive, in base and prompts; more matched words first', () => {
  store([{ ts: '2026-12-01T10:00:00.000Z', text: 'Ask GRETA about the Harbor ROADMAP order' }, { ts: '2026-12-02T10:00:00.000Z', text: 'only greta here' }]);
  const hits = search.search(['greta', 'Roadmap']);
  assert.ok(hits.includes(hits.find((h) => h.startsWith('base/people/greta-lund.md | '))));
  assert.ok(hits.some((h) => h.startsWith('base/projects/harbor.md')));
  const p = hits.filter((h) => h.startsWith('prompt '));
  assert.equal(p.length, 2);
  assert.match(p[0], /^prompt \[[0-9a-f]{8}\] 2026-12-01 cc ~\/code\/harbor \| Ask GRETA about the Harbor ROADMAP order$/, 'both words before one, though older');
  assert.match(p[1], /only greta here$/);
  assert.deepEqual(search.search(['zzzz-nothing', 'qqqq-nothing']), []);
  assert.deepEqual(search.search(['greta', 'zzzz-nothing']).filter((h) => h.startsWith('prompt ')).length, 2);
});

test('base/private is never searched', () => {
  assert.deepEqual(search.search(['ZX-BASEPRIV']), []);
  assert.deepEqual(search.search(['machine-learning']), []);
  const out = capture(() => search.searchCommand(['ZX-BASEPRIV']));
  assert.match(out, /no matches/);
  assert.ok(!out.includes('ZX-BASEPRIV\n') && !out.includes('confidence'));
});

test('at most 20 hits of at most 300 characters', () => {
  store(Array.from({ length: 40 }, (_, i) => ({ ts: `2026-12-${String(i % 28 + 1).padStart(2, '0')}T10:00:00.000Z`, text: `${'z'.repeat(500)} needle ${'q'.repeat(500)} ${i}` })));
  const hits = search.search(['NEEDLE']);
  assert.equal(hits.length, 20);
  for (const h of hits) { assert.ok(h.length <= 300); assert.ok(h.includes('needle')); }
  assert.throws(() => search.searchCommand([]), /usage/);
});
