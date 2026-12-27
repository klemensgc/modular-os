import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { io } from '../src/util.mjs';
import { P } from '../src/paths.mjs';
import { collect, denyRules } from '../src/collect.mjs';
import { exclude } from '../src/exclude.mjs';
import { dataOf } from './helpers/two-macs.mjs';

const homes = [];
after(() => { for (const d of homes) fs.rmSync(d, { recursive: true, force: true }); });

function tempHome() {
  const h = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mos-c-exclude-')));
  homes.push(h);
  process.env.HOME = h;
  delete process.env.CLAUDE_CONFIG_DIR;
  delete process.env.CODEX_HOME;
  assert.equal(os.homedir(), h);
  return h;
}

async function run(fn, args) {
  let s = '';
  const w = io.write;
  io.write = x => { s += x; };
  try { await fn(args); } finally { io.write = w; }
  assert.ok(s.startsWith('[[modularos-generated]]\n'));
  return s;
}

function history(h) {
  const rows = [['port', 'port prompt ZX-PORT'], ['Prywatne', 'Nina i tak nie ma pojecia. ZX-PRIV'], ['Prywatne/sub', 'deeper ZX-PRIV2']]
    .map(([d, display], i) => JSON.stringify({ display, timestamp: Date.parse('2026-12-01T00:00:00Z') + i * 1000, project: `${h}/w/${d}`, sessionId: 's' }));
  fs.mkdirSync(`${h}/.claude`, { recursive: true });
  fs.writeFileSync(`${h}/.claude/history.jsonl`, rows.join('\n') + '\n');
}

function leaks(h, markers) {
  const hits = [];
  for (const f of fs.readdirSync(h, { recursive: true })) {
    if (/^(\.claude\/history\.jsonl|\.codex(\/|$)|w(\/|$))/.test(f)) continue;
    const p = path.join(h, f);
    if (fs.statSync(p).isFile() && markers.some(m => fs.readFileSync(p, 'utf8').includes(m))) hits.push(f);
  }
  return hits;
}

test('exclusion works retroactively', async () => {
  const h = tempHome();
  history(h);
  await run(collect, ['--init']);
  assert.match(fs.readFileSync(P.promptsFile, 'utf8'), /ZX-PRIV/);
  const ids = fs.readFileSync(P.promptsFile, 'utf8').trim().split('\n').map(l => JSON.parse(l).id);
  fs.writeFileSync(P.batchState, JSON.stringify({ id: 'b1', project: `${h}/w/Prywatne`, ids: ids.slice(1).map(i => i.slice(0, 8)) }));
  fs.mkdirSync(path.dirname(P.homeSettings), { recursive: true });
  fs.writeFileSync(P.homeSettings, JSON.stringify({ permissions: { allow: ['Bash(x)'] }, other: 1 }));
  const text = await run(exclude, ['add', '~/w/Prywatne/']);
  assert.match(text, /excluded: ~\/w\/Prywatne\nremoved from prompt store: 2/);
  assert.ok(fs.existsSync(P.baseIndex), 'base reindexed');
  assert.deepEqual(JSON.parse(fs.readFileSync(P.exclusions, 'utf8')), { paths: [`${h}/w/Prywatne`] });
  assert.ok(P.exclusions.startsWith(`${dataOf(h)}/`));
  const store = fs.readFileSync(P.promptsFile, 'utf8');
  assert.ok(store.includes('ZX-PORT') && !store.includes('ZX-PRIV'));
  assert.equal(fs.existsSync(P.batchState), false, 'open batch of excluded prompts is dropped');
  const st = JSON.parse(fs.readFileSync(P.collectState, 'utf8'));
  assert.equal(st.counts.collected, 1);
  assert.equal(st.counts.excluded, 2);
  const s = JSON.parse(fs.readFileSync(P.homeSettings, 'utf8'));
  assert.equal(s.other, 1);
  assert.deepEqual(s.permissions.allow, ['Bash(x)']);
  assert.ok(s.permissions.deny.includes(`Read(/${h}/w/Prywatne/**)`));
  assert.ok(s.permissions.deny.includes(`Edit(/${h}/modularos-superagent/base/**)`));
  assert.ok(!s.permissions.deny.some(r => r.startsWith('Write(')), 'Claude Code warns at every start that such a rule matches nothing');
  assert.ok(s.permissions.deny.includes('WebFetch') === false, 'the superagent may use the web');
  assert.deepEqual(leaks(h, ['ZX-PRIV']), []);
  await run(collect, []);
  assert.ok(!fs.readFileSync(P.promptsFile, 'utf8').includes('ZX-PRIV'), 'stays out on the next collect');
  assert.deepEqual(leaks(h, ['ZX-PRIV']), []);
  assert.equal(JSON.parse(fs.readFileSync(P.collectState, 'utf8')).counts.excluded, 2);
});

test('list, duplicates, remove refused, bad paths', async () => {
  const h = tempHome();
  assert.match(await run(exclude, ['list']), /no exclusions/);
  await run(exclude, ['add', `${h}/w/b`]);
  await run(exclude, ['add', `${h}/w/a`]);
  await run(exclude, ['add', `${h}/w/a/`]);
  assert.match(await run(exclude, ['list']), /\n~\/w\/a\n~\/w\/b\n$/);
  assert.equal(fs.existsSync(P.promptsFile), false, 'no store before collect --init');
  assert.match(await run(exclude, ['remove', `${h}/w/a`]), /Only the person can remove one; the modularOS helper is not installed/);
  assert.throws(() => exclude(['add', 'relative/dir']), /absolute/);
  assert.throws(() => exclude(['add']), /usage/);
  assert.deepEqual(JSON.parse(fs.readFileSync(P.exclusions, 'utf8')).paths, [`${h}/w/a`, `${h}/w/b`]);
  assert.deepEqual(denyRules().filter(r => r.startsWith('Read')),
    [`Read(/${h}/w/a/**)`, `Read(/${h}/w/b/**)`, `Read(/${h}/modularos-superagent/base/private/**)`, `Read(/${h}/modularos-superagent/inbox/*/question.md)`]);
  assert.ok(denyRules().includes('Bash(modularos install *)'));
  assert.ok(!denyRules().some(r => r.includes('uninstall')), 'uninstall asks the person instead');
});

test('another spelling of an excluded folder (case, //, symlink) is excluded too, in store, nodes and collect', async () => {
  const h = tempHome();
  fs.mkdirSync(`${h}/w/Prywatne`, { recursive: true });
  fs.symlinkSync(`${h}/w/Prywatne`, `${h}/lnk`);
  const darwin = process.platform === 'darwin';
  const spellings = [[`${h}/w//Prywatne`, 'ZX-DSL'], [`${h}/lnk/sub`, 'ZX-LNK'], [`${h}/w/port`, 'ZX-PORT'],
    ...(darwin ? [[`${h}/w/prywatne`, 'ZX-CASE'], [`${h}/MODULAROS-C`, 'ZX-OWN']] : [])];
  fs.mkdirSync(`${h}/.claude`, { recursive: true });
  fs.writeFileSync(`${h}/.claude/history.jsonl`, spellings.map(([project, display], i) =>
    JSON.stringify({ display, timestamp: Date.parse('2026-12-01T00:00:00Z') + i * 1000, project, sessionId: 's' })).join('\n') + '\n');
  await run(collect, ['--init']);
  fs.mkdirSync(`${P.base}/projects`, { recursive: true });
  fs.writeFileSync(`${P.base}/projects/sklep.md`, '---\ntype: project\nstatus: confirmed\nupdated: 2026-12-01\npeople: []\nwhere:\n  - ~/lnk/docs\n  - ~/w/sklep\nsources: []\n---\n\n## State\n\nShop.\n\n## Open questions\n\n- None.\n');
  await run(exclude, ['add', '~/lnk']); // the link: its real path is stored too
  assert.deepEqual(JSON.parse(fs.readFileSync(P.exclusions, 'utf8')).paths, [`${h}/lnk`, `${h}/w/Prywatne`]);
  const store = fs.readFileSync(P.promptsFile, 'utf8');
  assert.deepEqual(['ZX-DSL', 'ZX-LNK', 'ZX-CASE', 'ZX-OWN'].filter(m => store.includes(m)), []);
  assert.ok(store.includes('ZX-PORT'));
  const node = fs.readFileSync(`${P.base}/projects/sklep.md`, 'utf8');
  assert.ok(!node.includes('lnk') && node.includes('~/w/sklep') && node.includes('status: hypothesis'), node);
  assert.ok(denyRules().includes(`Read(/${h}/w/Prywatne/**)`) && denyRules().includes(`Read(/${h}/lnk/**)`));
  await run(collect, []);
  assert.ok(!fs.readFileSync(P.promptsFile, 'utf8').includes('ZX-LNK'));
});

test('an excluded folder with accents is out in both spellings of its letters, also under the other name of the disk', async () => {
  const h = tempHome(), nfd = 'Kółko'.normalize('NFD'), nfc = 'Żółć'.normalize('NFC');
  for (const d of [nfd, nfc]) fs.mkdirSync(`${h}/w/${d}`, { recursive: true });
  fs.mkdirSync(`${h}/.claude`, { recursive: true });
  const folders = [nfd, nfd.normalize('NFC'), nfc, nfc.normalize('NFD')].map(d => `${h}/w/${d}/sub`);
  fs.writeFileSync(`${h}/.claude/history.jsonl`, [...folders, `/System/Volumes/Data${h}/w/${nfc}`, `${h}/w/port`].map((project, i) =>
    JSON.stringify({ display: `ZX-${i}`, timestamp: Date.parse('2026-12-01T00:00:00Z') + i * 1000, project, sessionId: 's' })).join('\n') + '\n');
  await run(exclude, ['add', `~/w/${nfd.normalize('NFC')}`]);
  await run(exclude, ['add', `~/w/${nfc.normalize('NFD')}`]);
  await run(collect, ['--init']);
  assert.deepEqual(fs.readFileSync(P.promptsFile, 'utf8').match(/ZX-\d/g), ['ZX-5']);
  for (const d of [nfd, nfd.normalize('NFC'), nfc, nfc.normalize('NFD')]) assert.ok(denyRules().includes(`Read(/${h}/w/${d}/**)`));
});

// The manage window (Helper.swift) is the only place an exclusion goes away; the fake
// helper clicks its Remove. Without a helper nothing changes.
const FAKE = new URL('./helpers/fake-helper.mjs', import.meta.url).pathname;
async function withFakeHelper(h, action, fn) {
  const wrap = path.join(h, 'helper.sh'), log = path.join(h, 'helper.log');
  fs.writeFileSync(wrap, `#!/bin/sh\nexec '${process.execPath}' '${FAKE}' "$@"\n`, { mode: 0o755 });
  fs.rmSync(log, { force: true });
  Object.assign(process.env, { MODULAROS_ENGINE_HELPER: wrap, MODULAROS_FAKE_HELPER_LOG: log, MODULAROS_FAKE_HELPER_ACTION: action });
  try {
    const s = await fn();
    for (let i = 0; i < 200 && !fs.existsSync(log); i++) await new Promise(r => setTimeout(r, 25));
    return [s, fs.readFileSync(log, 'utf8').trim().split('\n').map(l => JSON.parse(l))];
  } finally {
    for (const k of ['MODULAROS_ENGINE_HELPER', 'MODULAROS_FAKE_HELPER_LOG', 'MODULAROS_FAKE_HELPER_ACTION']) delete process.env[k];
  }
}

test('exclude remove: nothing without the helper; Remove in the window, then collect reopens the folder', async () => {
  const h = tempHome();
  fs.mkdirSync(path.dirname(P.homeSettings), { recursive: true });
  fs.writeFileSync(P.homeSettings, '{}');
  await run(exclude, ['add', `${h}/w/a`]);
  await run(exclude, ['add', `${h}/w/b`]);
  const before = fs.readFileSync(P.exclusions, 'utf8');
  process.env.MODULAROS_ENGINE_HELPER = path.join(h, 'missing');
  assert.match(await run(exclude, ['remove']), /the modularOS helper is not installed/);
  delete process.env.MODULAROS_ENGINE_HELPER;
  assert.equal(fs.readFileSync(P.exclusions, 'utf8'), before);
  const [text, calls] = await withFakeHelper(h, `manage-remove-exclusion:${h}/w/a`, () => run(exclude, ['remove']));
  assert.match(text, /Only the person can remove an exclusion: the modularOS window lists them/);
  assert.deepEqual(calls, [{ mode: 'manage', argv: ['manage'] }]);
  assert.equal(fs.readFileSync(P.exclusions, 'utf8'), JSON.stringify({ paths: [`${h}/w/b`] }), 'the format Helper.swift writes');
  assert.ok(denyRules().every(r => !r.includes('/w/a/')) && JSON.parse(fs.readFileSync(P.homeSettings, 'utf8')).permissions.deny.includes(`Read(/${h}/w/a/**)`));
  assert.match(await run(collect, []), /not initialised/);
  const deny = JSON.parse(fs.readFileSync(P.homeSettings, 'utf8')).permissions.deny;
  assert.ok(!deny.includes(`Read(/${h}/w/a/**)`) && deny.includes(`Read(/${h}/w/b/**)`), 'collect refreshed the deny rules');
});

