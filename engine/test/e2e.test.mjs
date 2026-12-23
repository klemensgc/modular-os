// End to end on the shared T01-T17 fixture (PLAN section 11): install, start --json, exclude,
// four collect runs, batch, retroactive exclusion, uninstall. Always in a temp HOME.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const REPO = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const GEN = path.join(REPO, 'test', 'fixtures', 'generate.mjs');

function tree(dir, skip = () => false) {
  const r = {};
  (function walk(d) {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name), k = path.relative(dir, p);
      if (skip(k)) continue;
      if (e.isDirectory()) { r[k + '/'] = 'dir'; walk(p); } else r[k] = fs.readFileSync(p).toString('base64');
    }
  })(dir);
  return r;
}

test('T01-T17: install, start --json, exclude, collect x4, batch, exclusion after the fact, uninstall', t => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-e2e-')));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const home = path.join(root, 'home'), h = (...a) => path.join(home, ...a);
  fs.mkdirSync(home);
  const env = { PATH: '/usr/bin:/bin', HOME: home, MODULAROS_ENGINE_DRY_OPEN: '1', MODULAROS_ENGINE_NO_LAUNCHD: '1', MODULAROS_ENGINE_NO_HELPER_BUILD: '1',
    MODULAROS_TEST_NOW: '2026-12-20T12:00:00.000Z' };
  const outputs = [];
  const exec = (cmd, args, extra = {}) => {
    const r = spawnSync(cmd, args, { env: { ...env, ...extra }, encoding: 'utf8', input: '' });
    outputs.push(r.stdout + r.stderr);
    assert.equal(r.status, 0, `${args.join(' ')}\n${r.stdout}${r.stderr}`);
    return r.stdout;
  };
  const gen = (order = 'time') => spawnSync(process.execPath, [GEN, '--home', home, '--order', order], { encoding: 'utf8' }).status;
  const mos = (args, extra) => exec(h('.local/bin/modularos'), args, extra);

  assert.equal(gen(), 0);
  const expected = JSON.parse(fs.readFileSync(h('oczekiwane.json'), 'utf8'));
  const before = tree(home);

  exec(process.execPath, [path.join(REPO, 'src', 'install.mjs'), '--yes', '--no-open']);
  const MC = h('modularos-superagent'), store = path.join(MC, 'prompts', 'prompts.jsonl');

  // what start --json says before anything: writes nothing, prints no prompt text
  const snap = tree(home);
  const sc = mos(['start', '--json']);
  assert.deepEqual(tree(home), snap);
  for (const e of expected.entries) assert.ok(!sc.includes(e.text), `start --json printed ${e.t}`);
  assert.match(sc, /"skippedByExclusions": 0/); // T12 not excluded yet

  // the texts run inbox on every use; with nothing received it says so
  assert.match(mos(['inbox']), /^\[\[modularos-generated\]\]\nno questions waiting\n$/);
  mos(['exclude', 'add', h('w', 'Prywatne')]);
  const cs = mos(['collect', '--init']);
  assert.match(cs, /collected: 11\nexcluded: 1\nunknown folder: 0\nrejected: non-interactive 1, subagent 1, own-home 2, own-marker 1/);
  const counts = JSON.parse(fs.readFileSync(path.join(MC, 'state', 'collect.json'), 'utf8')).counts;
  assert.deepEqual(counts, expected.summary);
  const texts = fs.readFileSync(store, 'utf8').trim().split('\n').map(l => JSON.parse(l).text).sort();
  assert.deepEqual(texts, expected.entries.filter(e => e.wynik === 'collected').map(e => e.text).sort());
  assert.match(mos(['start', '--json']), /"skippedByExclusions": 1/);

  // four runs, each from zero, give the same store byte for byte
  const fresh = (extra, order = 'time') => {
    assert.equal(gen(order), 0);
    fs.rmSync(store); fs.rmSync(path.join(MC, 'state', 'collect.json'));
    mos(['collect', '--init'], extra);
    return fs.readFileSync(store);
  };
  const a = fresh({}), b = fresh({}, 'reverse');
  mos(['collect']);
  const c = fs.readFileSync(store), d = fresh({ MODULAROS_TEST_SOURCE_ORDER: 'cx,cc' });
  for (const x of [b, c, d]) assert.ok(a.equals(x));

  // batch next -> change file -> batch commit
  const bn = mos(['batch', 'next']);
  const id = /^batch: (\w+)$/m.exec(bn)[1];
  assert.match(bn, /^project: ~\/w\/port$/m);
  const inBatch = [...bn.matchAll(/^\[([0-9a-f]{8})\] /gm)].map(m => m[1]);
  assert.equal(inBatch.length, 8);
  const sklep = fs.readFileSync(store, 'utf8').trim().split('\n').map(l => JSON.parse(l)).find(p => p.folder === h('w', 'sklep'));
  const change = { nodes: [
    { path: 'projects/port.md', type: 'project', status: 'hypothesis', people: ['leon-b'], where: ['~/w/port'],
      sources: inBatch.slice(0, 3), state: 'Port has no current start date.', open: ['Which Nina approves the start?'] },
    { path: 'rules/joint-test.md', type: 'rule', status: 'hypothesis', people: [], where: [],
      sources: [inBatch[0], sklep.id.slice(0, 8)], state: 'Joint test checks were a one-off.', open: [] },
  ] };
  fs.writeFileSync(path.join(MC, 'drafts', 'change.json'), JSON.stringify(change));
  mos(['batch', 'commit', id, path.join(MC, 'drafts', 'change.json')]);
  const port = fs.readFileSync(path.join(MC, 'base', 'projects', 'port.md'), 'utf8');
  assert.match(port, /folder: ~\/w\/port\}/);
  const index = fs.readFileSync(path.join(MC, 'base', 'index.md'), 'utf8');
  assert.match(index, /^- projects\/port\.md \| Port has no current start date\. \| leon-b \| 2026-12-\d\d$/m);
  assert.match(index, /^- rules\/joint-test\.md /m);
  assert.notEqual(/^batch: (\w+)$/m.exec(mos(['batch', 'next']))?.[1], id);
  // collect reports what waits for analysis as numbers only (8 in port minus the 8 analysed)
  assert.match(mos(['collect']), /^not analysed yet: 0 in projects already analysed, 3 in other projects$/m);
  assert.match(mos(['search', 'port', 'start']), /base\/projects\/port\.md/);

  // no marker anywhere the program writes, nor in any output
  const leaks = () => {
    const hits = [];
    for (const dir of [MC, h('Library')]) for (const f of fs.readdirSync(dir, { recursive: true })) {
      const p = path.join(dir, String(f));
      if (fs.statSync(p).isFile()) for (const m of expected.markers) if (fs.readFileSync(p, 'utf8').includes(m)) hits.push(`${m} in ${p}`);
    }
    for (const o of outputs) for (const m of expected.markers) if (o.includes(m)) hits.push(`${m} in output`);
    return hits;
  };
  assert.deepEqual(leaks(), []);

  // exclusion after collecting: entries, sources and source-only nodes go
  mos(['exclude', 'add', '~/w/port']);
  const left = fs.readFileSync(store, 'utf8');
  assert.ok(!left.includes(h('w', 'port')) && left.includes(h('w', 'sklep')));
  assert.ok(!fs.existsSync(path.join(MC, 'base', 'projects', 'port.md')));
  const rule = fs.readFileSync(path.join(MC, 'base', 'rules', 'joint-test.md'), 'utf8');
  assert.ok(!rule.includes('~/w/port') && rule.includes('~/w/sklep'));
  assert.match(rule, /Some sources were excluded; re-check this node\./);
  assert.doesNotMatch(fs.readFileSync(path.join(MC, 'base', 'index.md'), 'utf8'), /projects\/port\.md/);
  mos(['collect']);
  assert.ok(!fs.readFileSync(store, 'utf8').includes(h('w', 'port')));
  assert.deepEqual(leaks(), []);

  // uninstall --delete-data: HOME byte-identical to before install
  assert.equal(gen(), 0);
  // from an agent's shell (no terminal) uninstall refuses and changes nothing
  const snap2 = tree(home);
  const r = spawnSync(h('.local/bin/modularos'), ['uninstall', '--delete-data'], { env, encoding: 'utf8', input: '' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /^\[\[modularos-generated\]\]\nmodularos: data is deleted only in your own terminal/);
  assert.deepEqual(tree(home), snap2);
  const u = spawnSync('script', ['-q', '/dev/null', h('.local/bin/modularos'), 'uninstall', '--delete-data'],
    { env, stdio: [fs.openSync('/dev/null', 'r'), 'pipe', 'pipe'], encoding: 'utf8' });
  assert.equal(u.status, 0, u.stdout + u.stderr);
  assert.deepEqual(tree(home), before);
});
