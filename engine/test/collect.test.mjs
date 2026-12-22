import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { io } from '../src/util.mjs';
import { P } from '../src/paths.mjs';
import { collect, scope, classify, codexKind, readSources, evaluate, context, storeText } from '../src/collect.mjs';

const homes = [];
after(() => { for (const d of homes) fs.rmSync(d, { recursive: true, force: true }); });

function tempHome() {
  const h = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mos-c-collect-')));
  homes.push(h);
  process.env.HOME = h;
  delete process.env.CLAUDE_CONFIG_DIR;
  delete process.env.CODEX_HOME;
  assert.equal(os.homedir(), h);
  return h;
}

function run(fn, args) {
  let s = '';
  const w = io.write;
  io.write = x => { s += x; };
  try { fn(args); } finally { io.write = w; }
  assert.ok(s.startsWith('[[modularos-generated]]\n'));
  return s;
}

const ms = t => Date.parse(`2026-${t}Z`);
const DROPPED = ['ZX-PRIV', 'ZX-LOOP', 'ZX-LOOP2', 'ZX-SYS', 'ZX-HEAD', 'ZX-SUB', 'ZX-SUB2', 'ZX-SAMPLE', 'ZX-ANGLE', 'ZX-PASTE'];

// Small hand-made history in both client formats.
function fixture(h, reverse = false) {
  const w = n => `${h}/w/${n}`;
  const cc = [
    ['12-01T09:05:10', w('port'), 'Start Portu 8 stycznia ustala Leon. ZX-T01'],
    ['12-01T09:05:12', w('port'), 'Moze 9 stycznia? ZX-T02'],
    ['12-11T08:00:00', w('port/'), 'Moje maile zaczynaj od decyzji [Pasted text #1 +3 lines] ZX-T06'],
    ['12-12T08:00:00', w('sklep'), 'Lena zatwierdza start. ZX-T08'],
    ['12-09T10:00:00', w('Prywatne'), 'Nina i tak nie ma pojecia. ZX-PRIV'],
    ['12-15T10:00:00', `${h}/modularos-superagent`, 'Zrob pierwszy skan. ZX-LOOP'],
    ['12-15T10:00:01', `${h}/modularos-c/sub`, 'other home ZX-LOOP2'],
    ['12-16T10:00:00', w('port'), '  <system-reminder> ZX-SYS'],
    ['12-16T10:00:01', '', 'no folder ZX-NOFOLDER'],
    ['12-16T10:00:02', w('port'), '   '],
  ].map(([t, project, display], i) => JSON.stringify({ display, pastedContents: { 1: { content: 'ZX-PASTE' } },
    timestamp: ms(t), project, sessionId: i % 2 ? `cc-${i}` : '' }));
  cc.push('not json {', JSON.stringify({ display: 'seconds stamp ZX-SEC', timestamp: ms('12-02T00:00:00') / 1000, project: w('sklep') }));
  const S = { a: 'aaaaaaaa-0000-0000-0000-000000000001', b: 'bbbbbbbb-0000-0000-0000-000000000002',
    c: 'cccccccc-0000-0000-0000-000000000003', d: 'dddddddd-0000-0000-0000-000000000004', e: 'eeeeeeee-0000-0000-0000-000000000005' };
  const meta = { a: { source: 'cli', cwd: w('port'), thread_source: 'user' }, b: { source: 'exec', cwd: w('port') },
    c: { source: { subagent: { thread_spawn: { depth: 1 } } }, cwd: w('port') }, d: { source: 'cli', cwd: w('port'), parent_thread_id: 'x' },
    e: { source: 'vscode', cwd: w('sklep') } };
  const cx = [
    ['a', '12-10T12:00:00', 'Zmiana w Porcie. ZX-T05'], ['e', '12-14T12:00:00', 'Poprawka: nie Lena, tylko Nina. ZX-T11'],
    ['b', '12-15T12:00:00', 'Notatka z automatu ZX-HEAD'], ['c', '12-15T12:00:01', 'Rozpisz role ZX-SUB'],
    ['d', '12-15T12:00:02', 'thread child ZX-SUB2'], ['a', '12-15T12:00:03', '[[modularos-generated]] batch ZX-SAMPLE'],
    ['e', '12-15T12:00:04', '<environment_context> ZX-ANGLE'], ['z', '12-15T12:00:05', 'no session file ZX-NOSESS'],
  ].map(([s, t, text]) => JSON.stringify({ session_id: S[s] || 'zzzz', ts: ms(t) / 1000, text }));
  const order = l => (reverse ? [...l].reverse() : l);
  fs.mkdirSync(`${h}/.claude`, { recursive: true });
  fs.writeFileSync(`${h}/.claude/history.jsonl`, order(cc).join('\n') + '\n');
  fs.mkdirSync(`${h}/.codex`, { recursive: true });
  fs.writeFileSync(`${h}/.codex/history.jsonl`, order(cx).join('\n') + '\n');
  fs.rmSync(`${h}/.codex/sessions`, { recursive: true, force: true });
  for (const k of order(Object.keys(meta))) {
    const dir = `${h}/.codex/sessions/2026/12/0${'abcde'.indexOf(k) + 1}`;
    fs.mkdirSync(dir, { recursive: true });
    const first = { timestamp: '2026-12-04T10:00:00.000Z', type: 'session_meta', payload: { id: S[k], originator: 'codex_cli_rs', ...meta[k] } };
    fs.writeFileSync(`${dir}/rollout-2026-12-0${k}-${S[k]}.jsonl`, JSON.stringify(first) + '\n{"type":"x"}\n');
  }
}

function snapshot(dir) {
  const m = {};
  for (const f of fs.readdirSync(dir, { recursive: true })) {
    const p = path.join(dir, f);
    m[f] = fs.statSync(p).isFile() ? fs.readFileSync(p, 'utf8') : 'dir';
  }
  return m;
}

// Every file under HOME except the sources themselves and the person's folders.
function leaks(h, markers) {
  const hits = [];
  for (const f of fs.readdirSync(h, { recursive: true })) {
    if (/^(\.claude\/history\.jsonl|\.codex(\/|$)|w(\/|$))/.test(f)) continue;
    const p = path.join(h, f);
    if (!fs.statSync(p).isFile()) continue;
    const s = fs.readFileSync(p, 'utf8');
    for (const m of markers) if (new RegExp(`${m}\\b`).test(s)) hits.push(`${f}: ${m}`);
  }
  return hits;
}

const store = () => fs.readFileSync(P.promptsFile, 'utf8');

test('classification order', () => {
  const h = tempHome();
  const ctx = { exclusions: [`${h}/modularos-superagent/x`, `${h}/w/priv/`], ownHomes: P.ownHomes };
  const e = (folder, text, kind = 'interactive', client = 'cc') => classify({ folder, text, kind, client }, ctx);
  const M = '[[modularos-generated]]';
  assert.equal(e(`${h}/modularos-superagent/x/y`, `${M} <bash-x`, 'subagent'), 'excluded');
  assert.equal(e(`${h}/w/priv`, M), 'excluded');
  assert.equal(e(`${h}/w/private`, 'ok'), null, 'path-segment match only');
  assert.equal(e(`${h}/modularos-superagent`, M, 'non-interactive'), 'own-home');
  assert.equal(e(`${h}/.modular-context/a`, 'x'), 'own-home');
  assert.equal(e(`${h}/modularOS-guide`, 'x'), 'own-home');
  assert.equal(e(`${h}/w/port`, `x ${M}`, 'non-interactive'), 'own-marker');
  assert.equal(e(null, M), 'own-marker');
  assert.equal(e(`${h}/w/port`, '<bash-input>', 'subagent', 'cx'), 'subagent');
  assert.equal(e(`${h}/w/port`, ' \n[Request interrupted by user]'), 'non-interactive');
  assert.equal(e(`${h}/w/port`, 'Caveat: The messages below were generated'), 'non-interactive');
  assert.equal(e(`${h}/w/port`, '<div> html question'), null, 'only Codex rejects any <');
  assert.equal(e(`${h}/w/port`, '<div> html question', 'interactive', 'cx'), 'non-interactive');
  assert.equal(e(null, 'plain'), null);
});

test('codex session kind', () => {
  const k = codexKind;
  assert.equal(k({ source: 'cli' }), 'interactive');
  for (const s of ['vscode', 'appServer', 'app_server', 'app-server']) assert.equal(k({ source: s, thread_source: 'user' }), 'interactive');
  assert.equal(k({ source: 'exec' }), 'non-interactive');
  assert.equal(k({ source: 'mcp' }), 'non-interactive');
  assert.equal(k({}), 'non-interactive');
  assert.equal(k({ source: 'cli', thread_source: 'other' }), 'non-interactive');
  assert.equal(k({ source: { SubAgent: 'review' } }), 'subagent');
  assert.equal(k({ source: { sub_agent: {} } }), 'subagent');
  assert.equal(k({ source: 'Sub_Agent' }), 'subagent');
  assert.equal(k({ source: 'cli', parent_thread_id: 'p' }), 'subagent');
  assert.equal(k({ source: 'cli', agent_nickname: 'n' }), 'subagent');
  assert.equal(k({ source: 'cli', agent_role: 'r' }), 'subagent');
  assert.equal(k({ source: 'vscode', thread_source: 'subagent' }), 'subagent');
});

test('scope writes nothing and prints no prompt text', () => {
  const h = tempHome();
  fixture(h);
  fs.mkdirSync(path.dirname(P.exclusions), { recursive: true });
  fs.writeFileSync(P.exclusions, JSON.stringify({ paths: [`${h}/w/Prywatne`] }));
  const before = snapshot(h);
  const text = run(scope, []);
  const json = JSON.parse(run(scope, ['--json']).split('\n').slice(1).join('\n'));
  assert.deepEqual(snapshot(h), before);
  assert.ok(!/ZX-/.test(text));
  assert.deepEqual(json, {
    collected: 9, conversations: json.conversations, first: '2026-12-01', last: '2026-12-16',
    projects: [{ folder: '~/w/port', count: 4 }, { folder: '~/w/sklep', count: 3 }],
    excluded: 1, unknownFolder: 2,
    rejected: { 'non-interactive': 3, subagent: 2, 'own-home': 2, 'own-marker': 1 },
  });
  assert.ok(json.conversations > 1 && json.conversations <= 9);
  assert.match(text, /would collect: 9 prompts from \d+ conversations\nperiod: 2026-12-01 \.\. 2026-12-16\nprojects:\n {2}4 {2}~\/w\/port\n {2}3 {2}~\/w\/sklep\nexcluded: 1/);
});

test('collect without --init writes nothing', () => {
  const h = tempHome();
  fixture(h);
  const before = snapshot(h);
  assert.match(run(collect, []), /not initialised/);
  assert.match(run(collect, ['--include-unknown']), /not initialised/);
  assert.deepEqual(snapshot(h), before);
  assert.throws(() => collect(['--bogus']), /unknown argument/);
});

test('collect --init: store, counts, both entries 2 seconds apart', () => {
  const h = tempHome();
  fixture(h);
  const outText = run(collect, ['--init']);
  const recs = store().trim().split('\n').map(l => JSON.parse(l));
  const texts = recs.map(r => r.text).join('\n');
  for (const m of ['ZX-T01', 'ZX-T02', 'ZX-T05', 'ZX-T06', 'ZX-T08', 'ZX-T11', 'ZX-PRIV', 'ZX-NOFOLDER', 'ZX-NOSESS', 'ZX-SEC']) assert.ok(texts.includes(m), m);
  assert.equal(recs.length, 10);
  assert.deepEqual(Object.keys(recs[0]), ['id', 'client', 'ts', 'folder', 'session', 'text']);
  assert.equal(recs[0].ts, '2026-12-01T09:05:10.000Z');
  assert.equal(recs[1].ts, '2026-12-01T09:05:12.000Z');
  assert.match(recs[0].id, /^[0-9a-f]{16}$/);
  assert.ok(recs.find(r => r.text.includes('ZX-T06')).text.includes('[Pasted text #1 +3 lines]'));
  assert.equal(recs.find(r => r.text.includes('ZX-T06')).folder, `${h}/w/port`);
  assert.equal(recs.find(r => r.text.includes('ZX-NOSESS')).folder, null);
  const st = JSON.parse(fs.readFileSync(P.collectState, 'utf8'));
  assert.deepEqual(Object.keys(st), ['initialised', 'includeUnknown', 'lastRun', 'counts']);
  assert.deepEqual(st.counts, { collected: 10, excluded: 0, unknownFolder: 2,
    rejected: { 'non-interactive': 3, subagent: 2, 'own-home': 2, 'own-marker': 1 } });
  assert.equal(st.includeUnknown, false);
  assert.ok(!/ZX-/.test(outText));
  run(collect, ['--include-unknown']);
  assert.equal(JSON.parse(fs.readFileSync(P.collectState, 'utf8')).includeUnknown, true);
  run(collect, []);
  assert.equal(JSON.parse(fs.readFileSync(P.collectState, 'utf8')).includeUnknown, true, 'consent sticks');
});

test('store is byte-identical whatever the order of lines and sources', () => {
  const h = tempHome();
  process.env.MODULAROS_TEST_NOW = '2026-12-20T10:00:00Z';
  fixture(h);
  run(collect, ['--init']);
  const a = store();
  run(collect, []);
  assert.equal(store(), a, 'second run on the same files');
  fs.rmSync(P.home, { recursive: true });
  fixture(h, true);
  run(collect, ['--init']);
  assert.equal(store(), a, 'reversed lines');
  const { kept } = evaluate(readSources(['cx', 'cc']), context());
  assert.equal(storeText([...kept.values()].reverse()), a, 'Codex read first');
  delete process.env.MODULAROS_TEST_NOW;
});

test('store keeps the union, minus what is now excluded; nothing dropped leaks', () => {
  const h = tempHome();
  fixture(h);
  fs.mkdirSync(path.dirname(P.exclusions), { recursive: true });
  fs.writeFileSync(P.exclusions, JSON.stringify({ paths: [`${h}/w/Prywatne`] }));
  run(collect, ['--init']);
  assert.deepEqual(leaks(h, DROPPED), []);
  const cc = fs.readFileSync(P.claudeHistory, 'utf8').split('\n').filter(l => !l.includes('ZX-T08'));
  fs.writeFileSync(P.claudeHistory, cc.join('\n'));
  run(collect, []);
  assert.ok(store().includes('ZX-T08'), 'entry gone from source stays in the store');
  fs.writeFileSync(P.exclusions, JSON.stringify({ paths: [`${h}/w/Prywatne`, `${h}/w/sklep`] }));
  run(collect, []);
  assert.ok(!/ZX-T08|ZX-T11|ZX-SEC/.test(store()), 'now-excluded entries leave the store');
  assert.deepEqual(leaks(h, [...DROPPED, 'ZX-T08', 'ZX-T11', 'ZX-SEC']), []);
});

test('a stored Codex prompt whose session file later shows a subagent leaves the store', () => {
  const h = tempHome();
  fixture(h);
  run(collect, ['--init']);
  assert.ok(store().includes('ZX-NOSESS'), 'no session file yet: kept as interactive');
  const dir = `${h}/.codex/sessions/2026/12/09`;
  fs.mkdirSync(dir, { recursive: true });
  const first = { type: 'session_meta', payload: { id: 'zzzz', source: { subagent: {} }, cwd: `${h}/w/port` } };
  fs.writeFileSync(`${dir}/rollout-2026-12-09-zzzz.jsonl`, JSON.stringify(first) + '\n');
  const out = run(collect, []);
  assert.ok(!store().includes('ZX-NOSESS'));
  assert.match(out, /subagent 3,/);
  assert.match(out, /^not analysed yet: 0 in projects already analysed, \d+ in other projects$/m);
});
