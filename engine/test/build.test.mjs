// The knowledge base built in the background, with a fake client: a script in a temporary home that writes down how it
// was started and answers what the test told it. No real claude or codex is ever started and nothing leaves this Mac.
import { test, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { CLIENT } from './helpers/fake-client.mjs';

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-build-')));
const TAILNET = path.join(ROOT, 'tailnet.json');
fs.writeFileSync(TAILNET, JSON.stringify({ self: { ip: '127.0.0.1', id: 'nA', login: 'a@x', name: 'Ann A', device: 'mac-a' }, peers: [], whois: {} }));
for (const k of ['CLAUDE_CONFIG_DIR', 'CODEX_HOME', 'CLAUDE_CODE_SESSION_ID', 'CLAUDECODE']) delete process.env[k];
Object.assign(process.env, { HOME: path.join(ROOT, 'h0'), PATH: '/usr/bin:/bin', MODULAROS_ENGINE_FAKE_TAILSCALE: TAILNET, MODULAROS_ENGINE_PORT: '48955',
  MODULAROS_ENGINE_CLAUDE_APP: path.join(ROOT, 'no', 'Claude.app'), MODULAROS_ENGINE_APP: path.join(ROOT, 'no', 'moduleONE.app') });
const { P, GENERATED } = await import('../src/paths.mjs');
const { io, building } = await import('../src/util.mjs');
const { build, haltBuild, buildState, lookForClient } = await import('../src/build.mjs');
const { batchCommand, nextBatch } = await import('../src/batch.mjs');
const { appCommand } = await import('../src/app.mjs');
const { applyChanges, reindex } = await import('../src/base.mjs');
const { exclude } = await import('../src/exclude.mjs');
const { collect } = await import('../src/collect.mjs');
const { places, openSession } = await import('../src/open.mjs');
after(() => fs.rmSync(ROOT, { recursive: true, force: true }));

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const H = (...a) => path.join(process.env.HOME, ...a);
const write = (f, s, mode) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s, { mode }); };
const json = (f) => (fs.existsSync(f) ? JSON.parse(fs.readFileSync(f, 'utf8')) : null);
let n = 0, said = '';
io.write = (s) => { said += s; };
const spoken = (fn) => { said = ''; fn(); return said; };
const logged = [], log = (...f) => logged.push(f.join(' '));

// Whole lines only: the client may be writing one just now.
const calls = () => (fs.existsSync(H('calls.jsonl')) ? fs.readFileSync(H('calls.jsonl'), 'utf8').split('\n').slice(0, -1).map((l) => JSON.parse(l)) : []);
const plan = (...p) => write(H('plan.json'), JSON.stringify(p.length ? p : [{}]));
function history(rows) { // [folder, text] each a minute apart, the newest last
  const t = Date.now() - rows.length * 60e3;
  write(H('.claude', 'history.jsonl'), rows.map(([folder, display], i) => JSON.stringify({ display, timestamp: t + i * 60e3, project: H('w', folder), sessionId: `s${i}` }) + '\n').join(''));
}
function home(client = 'claude') {
  process.env.HOME = path.join(ROOT, `h${++n}`);
  write(P.manifest, JSON.stringify({ client }));
  fs.mkdirSync(P.home, { recursive: true });
  write(H('.local', 'bin', client), CLIENT, 0o755);
  plan();
  history([['kiln', 'the glaze tests are Ada\'s'], ['kiln', 'and Tom signs them off'], ['shop', 'prices go up in May']]);
}
const click = (...a) => { const s = spoken(() => appCommand(['build', ...a])); process.exitCode = 0; return JSON.parse(s); };
// Ticks like the listener's until the build has ended or needs the person.
async function finish(ms = 20000) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(10)) { build(log); if (!fs.existsSync(P.buildAsk) && buildState().state !== 'building') return sleep(20); }
  assert.fail('the build did not end');
}
async function until(fn, ms = 10000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(10)) { const v = fn(); if (v) return v; } assert.fail('timed out'); }
const node = (rel) => fs.readFileSync(path.join(P.base, rel), 'utf8');

beforeEach(async () => { await haltBuild(); home(); logged.length = 0; });

test('nothing starts without the click: no client, no reading of the prompts', async () => {
  for (let i = 0; i < 5; i++) { build(log); await sleep(20); }
  assert.deepEqual([calls().length, fs.existsSync(P.promptsFile), buildState()], [0, false, { state: 'idle' }]);
});

test('one click builds the base; a second one while it runs changes nothing', async () => {
  Object.assign(process.env, { ANTHROPIC_API_KEY: 'key-a', OPENAI_API_KEY: 'key-o', GITHUB_TOKEN: 'key-g', HTTPS_PROXY: 'http://proxy:1' });
  assert.deepEqual(click(), { ok: true });
  build(log);
  assert.equal(buildState().state, 'building');
  assert.deepEqual(click(), { ok: true });
  build(log);
  await finish();
  for (const k of ['ANTHROPIC_API_KEY', 'OPENAI_API_KEY', 'GITHUB_TOKEN', 'HTTPS_PROXY']) delete process.env[k];
  const c = calls();
  assert.equal(c.length, 2, 'one call per project');
  assert.deepEqual(c[0].args, ['-p', '--safe-mode', '--tools', '', '--strict-mcp-config', '--no-session-persistence', '--permission-mode', 'dontAsk', '--model', 'sonnet', '--output-format', 'json']);
  assert.equal(c[0].cwd, fs.realpathSync(P.home));
  for (const { env } of c) {
    assert.deepEqual(Object.keys(env).filter((k) => !['HOME', 'USER', 'LOGNAME', 'PATH', 'LANG', 'TMPDIR', 'HTTPS_PROXY', '__CF_USER_TEXT_ENCODING'].includes(k)), []);
    assert.deepEqual([env.HOME, env.HTTPS_PROXY], [process.env.HOME, 'http://proxy:1']);
  }
  const p = c[0].prompt;
  assert.ok(p.startsWith(`${GENERATED}\n`), 'the engine never collects its own words');
  assert.match(p, /# Analysis protocol[\s\S]*## How to answer[\s\S]*\nbatch: [0-9a-f]{12}\nproject: ~\/w\/kiln\nprompts in batch: 2\n<<<BASE\n[\s\S]*\nBASE>>>\n<<<PROMPTS\n\[\w{8}\] \S+ cc and Tom signs them off\n\[\w{8}\] \S+ cc the glaze tests are Ada's\nPROMPTS>>>\n$/);
  assert.doesNotMatch(p, /How to save|batch commit/);
  assert.match(c[1].prompt, /<<<BASE\n[\s\S]*== base\/projects\/n\w{12}\.md\n[\s\S]*BASE>>>/, 'the second batch sees what the first one wrote');
  const files = fs.readdirSync(path.join(P.base, 'projects'));
  assert.equal(files.length, 2);
  for (const f of files) assert.match(node(`projects/${f}`), /^status: hypothesis$/m);
  assert.equal(json(P.analysedState).ids.length, 3);
  assert.deepEqual([buildState(), fs.existsSync(P.build), fs.existsSync(P.batchState)], [{ state: 'ready' }, false, false]);
  assert.doesNotMatch(logged.join('\n'), /glaze|kiln|shop/, 'the log holds no text and no names');
});

test('Codex: read-only, without the person\'s rules, without tools; the answer comes from a file', async () => {
  home('codex');
  click();
  await finish();
  const [c] = calls(), features = c.args.find((a) => a.startsWith('features='));
  assert.deepEqual(c.args.slice(0, 8), ['exec', '--json', '--ephemeral', '--skip-git-repo-check', '--ignore-user-config', '--ignore-rules', '-s', 'read-only']);
  for (const f of ['shell_tool', 'unified_exec', 'apps', 'plugins', 'browser_use', 'computer_use']) assert.match(features, new RegExp(`\\b${f}=false`));
  assert.ok(c.args.includes('web_search="disabled"') && c.args.at(-1) === '-');
  assert.deepEqual([buildState().state, calls().length, fs.existsSync(c.args[c.args.indexOf('-o') + 1])], ['ready', 2, false]);
});

const CODEX_401 = '{"type":"item.completed","item":{"text":"usage limit reached"}}\n{"type":"turn.failed","error":{"message":"unexpected status 401 Unauthorized"}}\n';
for (const [need, client, answer] of [
  ['sign-in', 'claude', { out: '{"is_error":true,"api_error":"no_credential","result":"Not logged in · Please run /login"}' }],
  ['sign-in', 'codex', { out: CODEX_401 }],
  ['limit', 'claude', { out: '{"is_error":true,"result":"You\'ve hit your session limit · resets 3am"}' }],
  ['limit', 'codex', { out: '{"type":"error","message":"You\'ve hit your usage limit."}\n' }],
  ['old-client', 'claude', { err: "error: unknown option '--safe-mode'\n" }],
  ['old-client', 'codex', { err: "error: unexpected argument '--ephemeral' found\n" }],
]) {
  test(`needs the person: ${need} (${client}); it waits, and the next click goes on with the same batch`, async () => {
    home(client);
    plan({}, answer, {});
    click();
    await finish();
    assert.deepEqual(buildState(), { state: 'needs', done: 1, total: 2, need });
    const open = json(P.batchState).id;
    for (let i = 0; i < 5; i++) { build(log); await sleep(10); }
    assert.equal(calls().length, 2, 'nothing tries again by itself');
    click();
    await finish();
    assert.deepEqual([buildState(), calls().length], [{ state: 'ready' }, 3]);
    assert.ok(calls()[2].prompt.includes(`\nbatch: ${open}\n`));
  });
}

test('needs the person: no client on this Mac, and no prompts', async () => {
  fs.rmSync(H('.local', 'bin', 'claude'));
  click();
  await finish();
  assert.deepEqual(buildState(), { state: 'needs', done: 0, total: 2, need: 'no-client' });
  assert.match(spoken(() => collect()), /\nthe knowledge base is not built yet\n$/, 'the superagent offers it, also for three prompts');
  home();
  history([]);
  click();
  await finish();
  assert.deepEqual(buildState(), { state: 'needs', done: 0, total: 0, need: 'no-prompts' });
  history([['kiln', 'hello']]);
  click();
  await finish();
  assert.deepEqual([buildState(), calls().length], [{ state: 'ready' }, 1]);
});

const BAD = { nodes: [{ path: 'projects/a.md', type: 'project', sources: ['00000000'], state: 'A.' }] };
test('an answer that cannot be saved is asked for once more, with the reason; two projects in a row is "failed"', async () => {
  plan({ text: 'I could not do it.' }, BAD);
  click();
  await finish();
  assert.deepEqual(buildState(), { state: 'needs', done: 0, total: 2, need: 'failed' });
  assert.deepEqual([calls().length, json(P.analysedState), fs.existsSync(path.join(P.base, 'projects', 'a.md')), fs.existsSync(P.batchState)], [4, null, false, false]);
  assert.deepEqual(logged.filter((l) => /answer/.test(l)), Array(4).fill('build bad-answer'), 'the class of the error, no text');
  plan(...Array(4).fill(BAD), {});
  click();
  await finish();
  assert.deepEqual([buildState(), json(P.analysedState).ids.length], [{ state: 'ready' }, 3], 'Try again reaches every project');
  home();
  history([['kiln', 'one prompt']]);
  plan(BAD);
  click();
  await finish();
  assert.deepEqual([buildState(), calls().length], [{ state: 'needs', done: 0, total: 1, need: 'failed' }, 2], 'the only project');
  home();
  plan({ nodes: 'none' }, {});
  click();
  await finish();
  assert.deepEqual([buildState(), calls().length], [{ state: 'ready' }, 3]);
  assert.match(calls()[1].prompt, /Your last answer could not be saved \(there is no list "nodes"\)\. Answer again\.\n$/);
  assert.doesNotMatch(calls()[2].prompt, /could not be saved/);
});

test('one project that cannot be saved does not hold up the others; from a second bad answer the good nodes stay', async () => {
  plan(BAD, BAD, {});
  click();
  await finish();
  assert.deepEqual([buildState(), calls().length, json(P.analysedState).ids.length], [{ state: 'ready' }, 3, 1]);
  assert.match(calls()[2].prompt, /project: ~\/w\/shop/);
  assert.match(nextBatch().open.project, /kiln$/, 'it waits for a conversation');
  home();
  const mixed = { nodes: [{ path: 'projects/good.md', type: 'project', state: 'Good.' }, null, { path: 'Bad Slug', type: 'project', state: 'x' }, ...BAD.nodes] };
  plan(mixed, mixed, {});
  click();
  await finish();
  assert.deepEqual([buildState(), calls().length, json(P.analysedState).ids.length], [{ state: 'ready' }, 3, 3]);
  assert.match(node('projects/good.md'), /Good\./);
  assert.equal(fs.existsSync(path.join(P.base, 'projects', 'a.md')), false);
});

test('a client that hangs is stopped with all it started, and that counts as one try', async () => {
  process.env.MODULAROS_ENGINE_BUILD_MS = '1500';
  write(H('.local', 'bin', 'claude'), `#!/bin/sh\n/bin/sleep 300 & echo $! >> "$HOME/pids"\nwait\n`, 0o755);
  try { click(); await finish(); } finally { delete process.env.MODULAROS_ENGINE_BUILD_MS; }
  assert.deepEqual([buildState().need, logged.includes('build no-answer')], ['failed', true]);
  const pids = fs.readFileSync(H('pids'), 'utf8').trim().split('\n').map(Number);
  assert.equal(pids.length, 4, 'two tries of two projects');
  await until(() => pids.every((p) => { try { process.kill(p, 0); return false; } catch { return true; } }));
});

test('it removes nothing, and changes neither what the person confirmed, nor what it did not see, nor what changed meanwhile', async () => {
  const mk = (p, type, status, state) => ({ path: p, type, status, state });
  applyChanges({ nodes: [mk('projects/sure.md', 'project', 'confirmed', 'Sure.'), mk('projects/old.md', 'project', 'hypothesis', 'Old.'),
    mk('projects/busy.md', 'project', 'hypothesis', 'Busy.'), mk('private/pay.md', 'person', 'hypothesis', 'ZX-PAY.')] });
  reindex();
  const sure = node('projects/sure.md'), pay = node('private/pay.md');
  history([['kiln', 'one prompt']]);
  plan({ touch: 'modularos-superagent/base/projects/busy.md', more: { remove: ['projects/sure.md', 'projects/old.md'] },
    nodes: [mk('projects/sure.md', 'project', 'hypothesis', 'Changed.'), mk('projects/busy.md', 'project', 'hypothesis', 'Changed.'), mk('private/pay.md', 'person', 'hypothesis', 'Changed.'),
      mk('projects/old.md', 'project', 'confirmed', 'New.'), mk('me/new.md', 'me', 'confirmed', 'Me.')] });
  click();
  await finish();
  assert.equal(buildState().state, 'ready');
  assert.doesNotMatch(calls()[0].prompt, /ZX-PAY|private\/pay/);
  assert.deepEqual([node('projects/sure.md'), node('private/pay.md')], [sure, pay]);
  assert.match(node('projects/busy.md'), /Busy\.[\s\S]*one more/);
  assert.match(node('projects/old.md'), /^status: hypothesis$[\s\S]*New\./m);
  assert.match(node('me/new.md'), /^status: hypothesis$/m);
});

test('a path out of the base is refused', async () => {
  plan({ nodes: [{ path: '../../.zshrc', type: 'project', state: 'x' }] });
  click();
  await finish();
  assert.deepEqual([buildState().need, fs.existsSync(H('.zshrc'))], ['failed', false]);
});

test('the background process ends in the middle of a batch: the next one goes on with the same one', async () => {
  plan({ ms: 60000 }, {});
  click();
  build(log);
  await until(() => calls().length === 1);
  const open = json(P.batchState).id;
  await haltBuild();
  assert.deepEqual([buildState(), json(P.batchState).id, json(P.analysedState)], [{ state: 'building', done: 0, total: 2, need: undefined }, open, null]);
  await finish();
  assert.deepEqual([buildState().state, calls().length, json(P.analysedState).ids.length], ['ready', 3, 3]);
  assert.ok(calls()[1].prompt.includes(`\nbatch: ${open}\n`));
});

test('Stop: the batch it is at is still saved, then it ends; Build goes on with the rest', async () => {
  plan({ ms: 300 }, {});
  click();
  build(log);
  await until(() => calls().length === 1);
  assert.deepEqual(click('--stop'), { ok: true });
  await finish();
  const left = { state: 'ready', done: 0, total: 2, need: undefined }; // the person may go on: done < total
  assert.deepEqual([buildState(), calls().length, json(P.analysedState).ids.length], [left, 1, 2]);
  assert.deepEqual(click('--stop'), { ok: true }, 'nothing to stop');
  await finish();
  for (let i = 0; i < 5; i++) { build(log); await sleep(10); }
  assert.deepEqual([buildState(), building(), calls().length], [left, false, 1], 'it goes on only after a click');
  click();
  await finish();
  assert.deepEqual([buildState(), calls().length, json(P.analysedState).ids.length], [{ state: 'ready' }, 2, 3]);
});

test('Stop before anything is saved: as if it never started', async () => {
  click();
  click('--stop');
  await finish();
  assert.deepEqual([buildState(), calls().length], [{ state: 'idle' }, 0]);
});

test('build.json cannot be written: the background process lives on, and the class of the error is in the log', async () => {
  click();
  fs.mkdirSync(P.build); // a folder in its place: rename fails
  build(log);
  await until(() => logged.includes('error build'));
  await haltBuild();
  assert.equal(calls().length, 0);
  fs.rmdirSync(P.build);
});

test('at most three batches of each of the ten most active projects', async () => {
  const long = 'x'.repeat(23900);
  history(Array.from({ length: 12 }, (_, p) => Array.from({ length: 4 }, (_, i) => [`p${p}`, `${p}-${i} ${long}`])).flat());
  click();
  await finish(60000);
  assert.deepEqual([calls().length, json(P.analysedState).ids.length, buildState().state], [30, 30, 'ready']);
});

test('while it is built a conversation takes no batch; a batch open in a conversation holds the build back', async () => {
  collect(['--init']);
  nextBatch();
  assert.equal(click().ok, true, 'a batch left by a conversation that is gone');
  fs.rmSync(P.buildAsk);
  write(P.watch, JSON.stringify({ pid: process.pid })); // an open superagent
  assert.deepEqual(click(), { ok: false, error: 'in-conversation' });
  assert.equal(fs.existsSync(P.buildAsk), false);
  fs.rmSync(P.watch);

  write(P.listenerState, JSON.stringify({ pid: process.pid }));
  plan({ ms: 300 }, {});
  click();
  build(log);
  assert.equal(building(), true);
  for (const a of [['next'], ['commit', '000000000000', 'x.json']]) assert.throws(() => batchCommand(a), /^Error: your knowledge base is being built in the background$/);
  assert.match(spoken(() => collect()), /being built in the background right now\n$/);
  await finish();
  assert.match(spoken(() => batchCommand(['next'])), /nothing to analyse/);
  assert.doesNotMatch(spoken(() => collect()), /being built|not built/);
});

test('a batch saved in a conversation takes back "needs you"', async () => {
  plan({ err: 'You have hit your limit' });
  click();
  await finish();
  assert.equal(buildState().need, 'limit');
  const id = /^batch: (\w+)$/m.exec(spoken(() => batchCommand(['next'])))[1], f = path.join(P.drafts, 'b.json');
  write(f, '{"nodes":[]}');
  spoken(() => batchCommand(['commit', id, f]));
  assert.deepEqual(buildState(), { state: 'ready' });
});

test('a folder excluded while the client reads it: nothing is saved from that answer', async () => {
  plan({ ms: 300 }, {});
  click();
  build(log);
  await until(() => calls().length === 1);
  exclude(['add', H('w', 'kiln')]);
  await finish();
  assert.deepEqual([calls().length, json(P.analysedState).ids.length, buildState().state], [2, 1, 'ready']);
  assert.match(calls()[1].prompt, /project: ~\/w\/shop/);
  assert.doesNotMatch(calls()[1].prompt.split('\nbatch: ')[1], /glaze|kiln/);
});

test('a folder excluded while the client reads another project: its node does not come back', async () => {
  await excludedMeanwhile(() => exclude(['add', H('w', 'kiln')]));
  assert.doesNotMatch(fs.readdirSync(path.join(P.base, 'projects')).join(), /kiln/);
  assert.doesNotMatch(calls().at(-1).prompt, /SECRET/);
});
test('a node the person removes while the client works does not come back', async () => {
  await excludedMeanwhile(() => { applyChanges({ remove: ['projects/kiln.md'] }); reindex(); });
  assert.equal(fs.existsSync(path.join(P.base, 'projects', 'kiln.md')), false);
});
// kiln is in the base already; the client, busy with shop, answers with the node of kiln that it was shown.
async function excludedMeanwhile(act) {
  history([['kiln', 'the glaze is lead']]);
  collect(['--init']);
  const b = nextBatch(), f = path.join(P.drafts, 'k.json');
  write(f, JSON.stringify({ nodes: [{ path: 'projects/kiln.md', type: 'project', sources: [b.items[0].id], state: 'SECRET glaze is lead.' }] }));
  spoken(() => batchCommand(['commit', b.open.id, f]));
  fs.appendFileSync(H('.claude', 'history.jsonl'), JSON.stringify({ display: 'prices go up in May', timestamp: Date.now(), project: H('w', 'shop'), sessionId: 's9' }) + '\n');
  plan({ ms: 300, nodes: [{ path: 'projects/kiln.md', type: 'project', state: 'SECRET glaze is lead, still.' }] }, {});
  click();
  build(log);
  await until(() => calls().length === 1);
  assert.match(calls()[0].prompt, /project: ~\/w\/shop[\s\S]*SECRET/);
  act();
  await finish();
  assert.equal(buildState().state, 'ready');
}

// A login shell of the person that says what it is told to.
async function withShell(lines, fn) {
  write(H('shell'), `#!/bin/sh\nexport PATH=/usr/bin:/bin ${lines}\nexec /bin/sh -c "$2"\n`, 0o755);
  process.env.MODULAROS_ENGINE_SHELL = H('shell');
  try { await fn(); } finally { for (const k of ['MODULAROS_ENGINE_SHELL', 'CLAUDE_CONFIG_DIR', 'CODEX_HOME']) delete process.env[k]; }
}

test('prompts are collected from where the person\'s shell keeps their client\'s folder', async () => {
  fs.mkdirSync(H('cfg'));
  fs.renameSync(H('.claude', 'history.jsonl'), H('cfg', 'history.jsonl'));
  await withShell(`CLAUDE_CONFIG_DIR=${H('cfg')}`, async () => {
    click();
    await finish();
    assert.deepEqual([buildState().state, calls().length, calls()[0].env.CLAUDE_CONFIG_DIR], ['ready', 2, H('cfg')]);
  });
});

test('Claude Code only inside the Claude app: Terminal is no place to open in, also when it was chosen before', async () => {
  const APP = process.env.MODULAROS_ENGINE_CLAUDE_APP;
  write(P.where, '{"where":"terminal"}');
  write(P.listenerState, '{"pid":1}');
  process.env.MODULAROS_ENGINE_CLAUDE_APP = H('Claude.app');
  fs.mkdirSync(H('Claude.app'));
  try {
    assert.deepEqual(places('claude'), ['terminal', 'claude'], 'not known yet');
    await lookForClient();
    assert.deepEqual(places('claude'), ['terminal', 'claude'], 'the shell said nothing');
    await withShell('', async () => {
      await lookForClient();
      assert.deepEqual([places('claude'), json(P.listenerState)], [['terminal', 'claude'], { pid: 1, terminal: true }]);
      fs.renameSync(H('.local', 'bin', 'claude'), H('claude-away'));
      click();
      await finish();
      assert.deepEqual([buildState().need, places('claude'), places('codex')], ['no-client', ['claude'], ['terminal']]);
      assert.equal(openSession('claude').opened, 'claude');
    });
    fs.rmdirSync(H('Claude.app'));
    assert.deepEqual(places('claude'), ['terminal']);
  } finally { process.env.MODULAROS_ENGINE_CLAUDE_APP = APP; }
});

test('the client is found where the person\'s shell finds it', async () => {
  fs.mkdirSync(H('elsewhere'));
  fs.renameSync(H('.local', 'bin', 'claude'), H('elsewhere', 'claude'));
  write(H('shell'), `#!/bin/sh\n[ "$1" = -ilc ] || exit 1\necho "Welcome back"\nexport PATH=${H('elsewhere')}:/usr/bin:/bin ANTHROPIC_API_KEY=key-a https_proxy=http://p:2\nexec /bin/sh -c "$2"\n`, 0o755);
  process.env.MODULAROS_ENGINE_SHELL = H('shell');
  try { click(); await finish(); } finally { delete process.env.MODULAROS_ENGINE_SHELL; }
  assert.deepEqual([buildState().state, calls()[0].env.https_proxy, calls()[0].env.ANTHROPIC_API_KEY], ['ready', 'http://p:2', undefined]);
});

test('app open --from window: on Linux its start for a terminal, on a Mac the way of the dots; with words, or for one thing', async () => {
  const ORDERS = JSON.parse(fs.readFileSync(new URL('../../core/packages/daemon/testing/window/orders.json', import.meta.url), 'utf8'));
  const on = platform => Object.defineProperty(process, 'platform', { ...Object.getOwnPropertyDescriptor(process, 'platform'), value: platform }), was = process.platform, read = fs.readFileSync;
  // input: what the window wrote, on the input of the command
  const open = async (id, input = '') => {
    let s = ''; const w = io.write; io.write = x => { s += x; }; fs.readFileSync = (f, ...o) => (f === 0 ? input : read(f, ...o));
    try { await appCommand(['open', '--from', 'window', ...(id ? [id] : [])]); } finally { io.write = w; fs.readFileSync = read; }
    process.exitCode = 0; return JSON.parse(s);
  };
  const like = (name, id, client) => { const o = structuredClone(ORDERS[name].output); o.run.cwd = P.home; o.run.args[0] = H('.local', 'bin', client); if (id) o.run.args[1] = o.run.args[1].replace(/\w{12}$/, id); return o; };
  const id = '3d4e5f607182', from = { node: 'nB', login: 'b@x', name: 'Ben B', device: 'mac-b' };
  process.env.MODULAROS_ENGINE_PS = `${process.ppid} 1 /bin/zsh\n`;
  try {
    on('linux');
    assert.deepEqual(await open(), { ok: true, to: 'start', run: { cwd: P.home, args: [H('.local', 'bin', 'claude'), '/superagent'], env: {} } });
    assert.deepEqual(await open('', JSON.stringify(ORDERS.openWithText.input)), like('openWithText', '', 'claude'));
    assert.deepEqual((await open('', '{"text":"two\\nlines\\u001b[31m"}')).run.args[1], '/superagent two\nlines [31m');
    assert.deepEqual(await open('', JSON.stringify({ text: 'x'.repeat(4001) })), { ok: false, error: 'too-long' });
    assert.deepEqual([await open(id), await open('../x')], Array(2).fill({ ok: false, error: 'unknown-id' }));
    write(path.join(P.queue, `${id}.json`), JSON.stringify({ id, kind: 'offer', state: 'offer', computer: true, from, createdAt: new Date().toISOString(), note: 'x' }));
    assert.deepEqual(await open(id), like('openRequest', id, 'claude'));
    write(path.join(P.inbox, 'aaaaaaaaaaaa', 'meta.json'), JSON.stringify({ id: 'aaaaaaaaaaaa', from, state: 'waiting', receivedAt: new Date().toISOString() }));
    assert.equal((await open('aaaaaaaaaaaa')).run.args[1], '/superagent answer aaaaaaaaaaaa');
    write(P.manifest, JSON.stringify({ client: 'codex' }));
    assert.deepEqual(await open(), { ok: false, error: 'no-client' });
    write(H('.local', 'bin', 'codex'), CLIENT, 0o755);
    assert.deepEqual((await open()).run.args, [H('.local', 'bin', 'codex'), '$superagent']);
    assert.deepEqual((await open('aaaaaaaaaaaa')).run.args.slice(1), ['-s', 'read-only', '-a', 'on-request', '$superagent answer aaaaaaaaaaaa'], "somebody else's question: it changes nothing here");
    on('darwin');
    assert.deepEqual(await open(), { ok: true, to: 'running' });
    assert.match(fs.readFileSync(path.join(P.program, 'superagent.command'), 'utf8'), /exec codex .*superagent/);
    assert.deepEqual(await open('', '{"text":"Plan it"}'), { ok: true, to: 'running' });
    assert.match(fs.readFileSync(path.join(P.program, 'superagent.command'), 'utf8'), /exec codex -s workspace-write -a on-request '\$superagent Plan it'/);
    for (const i of ['', id]) { process.env.CLAUDECODE = '1'; assert.deepEqual(await open(i), { ok: false, error: 'not-the-app' }); delete process.env.CLAUDECODE; }
  } finally { on(was); delete process.env.CLAUDECODE; delete process.env.MODULAROS_ENGINE_PS; }
});

test('a question from the window on Linux, and nobody is signed in: its start for the terminal, and the question is kept', async () => {
  const { say: [want] } = { say: [JSON.parse(fs.readFileSync(new URL('../../core/packages/daemon/testing/window/orders.json', import.meta.url), 'utf8')).sayStart] };
  const platform = Object.getOwnPropertyDescriptor(process, 'platform'), read = fs.readFileSync;
  const say = async () => {
    let s = ''; const w = io.write; io.write = x => { s += x; }; fs.readFileSync = (f, ...o) => (f === 0 ? want.input : read(f, ...o));
    try { await appCommand(['say', '--from', 'person', '--to', 'ann']); } finally { io.write = w; fs.readFileSync = read; }
    process.exitCode = 0; return JSON.parse(s);
  }, kept = () => (fs.existsSync(P.say) ? fs.readdirSync(P.say) : []);
  write(P.peopleState, JSON.stringify({ ann: { node: 'nB', login: 'b@x', name: 'Ann Miller', device: 'mac-b' } }));
  process.env.MODULAROS_ENGINE_PS = `${process.ppid} 1 /bin/zsh\n`;
  Object.defineProperty(process, 'platform', { ...platform, value: 'linux' });
  try {
    write(H('.local', 'bin', 'claude'), '#!/bin/sh\nexit 1\n', 0o755); // auth status
    const r = await say();
    assert.deepEqual({ ...r, id: want.output.id }, { ...want.output, run: { ...want.output.run, cwd: P.home, args: [H('.local', 'bin', 'claude'), want.output.run.args[1]] } });
    assert.equal(json(path.join(P.say, `${r.id}.json`)).ask, want.input, 'the superagent finds it when it starts');
    fs.rmSync(P.say, { recursive: true }); fs.rmSync(P.superagent, { force: true });
    fs.rmSync(H('.local', 'bin', 'claude')); fs.mkdirSync(H('.claude'), { recursive: true });
    assert.deepEqual([await say(), kept()], [{ ok: false, error: 'no-client' }, []], 'nothing is left behind that would go out later');
  } finally { Object.defineProperty(process, 'platform', platform); delete process.env.MODULAROS_ENGINE_PS; }
});

test('app where: kept, obeyed by every new conversation; only places this Mac has', () => {
  const at = (...a) => { const s = spoken(() => appCommand(a)); process.exitCode = 0; return JSON.parse(s); }, opens = () => at('open').opened;
  const APP = process.env.MODULAROS_ENGINE_CLAUDE_APP;
  assert.deepEqual([at('where', 'claude'), at('where', 'moon')], [{ ok: false, error: 'bad-place' }, { ok: false, error: 'bad-place' }]);
  fs.mkdirSync(H('.claude'), { recursive: true });
  assert.equal(opens(), 'terminal');
  fs.mkdirSync(H('Claude.app'));
  process.env.MODULAROS_ENGINE_CLAUDE_APP = H('Claude.app');
  try {
    assert.equal(opens(), 'claude', 'no choice yet: as before');
    assert.deepEqual([at('where', 'terminal'), opens(), json(P.where)], [{ ok: true }, 'terminal', { where: 'terminal' }]);
    assert.deepEqual([at('where', 'claude'), opens()], [{ ok: true }, 'claude']);
    fs.rmdirSync(H('Claude.app'));
    assert.equal(opens(), 'terminal', 'the app is gone');
    fs.mkdirSync(H('Claude.app'));
    write(P.manifest, JSON.stringify({ client: 'codex' }));
    assert.deepEqual([at('where', 'claude'), opens()], [{ ok: false, error: 'bad-place' }, 'terminal'], 'Codex opens in Terminal');
  } finally { process.env.MODULAROS_ENGINE_CLAUDE_APP = APP; }
});
