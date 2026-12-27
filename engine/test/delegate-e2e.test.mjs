// /delegate from end to end: two installed engines next to each other, each with its own HOME, and on the target the real
// claude in its real closed room, with a model of our own on 127.0.0.1, so nothing is paid for. The laptop is gone while
// the work runs. Skipped without Claude Code. Ports 47990-47993.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fakeModel, sink } from './helpers/fake-model.mjs';
import { start, WHO } from './helpers/two-macs.mjs';
import { terminal } from './helpers/terminal.mjs';

const real = [...process.env.PATH.split(':'), path.join(os.userInfo().homedir, '.local', 'bin')].map(d => path.join(d, 'claude')).find(f => fs.existsSync(f));
const opt = { skip: !real && 'no Claude Code here', timeout: 240e3 };
const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-delegate-e2e-'))), SID = '11111111-2222-3333-4444-555555555555';
const HIDDEN = 'glaze-recipe-77', TALK = 'the kiln of Ada stands in Gdynia', ACCENT = 'szkice/żółć.txt';
const sleep = ms => new Promise(r => setTimeout(r, ms));
const put = (f, s = '', mode) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s, { mode }); return f; };
const read = f => fs.readFileSync(f, 'utf8'), json = f => JSON.parse(read(f)), has = f => fs.existsSync(f);
async function until(fn, what, ms = 60e3) { for (const end = Date.now() + ms; Date.now() < end; await sleep(50)) { const v = fn(); if (v) return v; } assert.fail(`timed out: ${what}\n${log()}`); }
let macs, A, B, model, world, shop, turn;
const log = () => ['A', 'B'].map(k => { try { return `${k}: ${read(path.join(macs[k].data, 'listener.log')).slice(-1500)}`; } catch { return ''; } }).join('\n');

// A command of the laptop's agent, in the project folder.
function laptop(args, { input = '' } = {}) {
  const c = spawn(path.join(A.home, '.local/bin/modularos'), ['delegate', ...args], { cwd: shop, env: { ...A.env, CLAUDE_CODE_SESSION_ID: SID } }), r = { out: '', err: '' };
  c.stdout.on('data', d => { r.out += d; }); c.stderr.on('data', d => { r.err += d; });
  c.stdin.on('error', () => {}).end(input);
  return new Promise(ok => c.on('close', code => ok({ ...r, code })));
}
const files = d => fs.readdirSync(d, { recursive: true, withFileTypes: true }).filter(e => !e.isDirectory()).map(e => path.relative(d, path.join(e.parentPath, e.name))).sort();
// Every place of the target where something of the person could stay, without the program of Claude Code itself.
const left = word => spawnSync('/usr/bin/grep', ['-rlF', '--exclude-dir=versions', word, B.home, path.join(ROOT, 'run', 'tmp')], { encoding: 'utf8' }).stdout.trim();
const W = (...a) => path.join(B.home, 'modularos-work', ...a);

before(async () => {
  if (!real) return;
  model = await fakeModel({ port: 47992 });
  world = await sink(47993);
  // MOSC_LAPTOP: the engine of another version for the laptop, unpacked somewhere.
  macs = await start(ROOT, { port: 47990, retryMs: 300, repos: process.env.MOSC_LAPTOP ? { A: process.env.MOSC_LAPTOP } : {} });
  ({ A, B } = macs);
  const lap = { ...WHO.A, ip: '127.0.0.1' }, mini = { ...WHO.B, login: 'ann@x', name: 'Ann A', device: 'Mac mini', ip: '127.0.0.1' };
  A.setTailnet({ self: lap, peers: [{ ...mini, port: 47991 }], whois: { '127.0.0.1': 'nB' } });
  B.setTailnet({ self: mini, peers: [{ ...lap, port: 47990 }], whois: { '127.0.0.1': 'nA' } });
  // The real program, in the home as on a real Mac. What the check of the room does not set comes from here: our model.
  const program = fs.realpathSync(real), app = program.replace(/\/Contents\/MacOS\/[^/]+$/, ''), at = path.join(B.home, '.local/share/claude/versions', path.basename(app));
  fs.mkdirSync(path.dirname(at), { recursive: true });
  spawnSync('/bin/cp', process.platform === 'darwin' ? ['-Rc', app, at] : ['-R', app, at]);
  put(path.join(B.home, '.local/bin/claude'), `#!/bin/sh\n: "\${ANTHROPIC_BASE_URL:=${model.url}}" "\${ANTHROPIC_API_KEY:=made-up-key}"\nexport ANTHROPIC_BASE_URL ANTHROPIC_API_KEY CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 CLAUDE_CODE_DISABLE_OFFICIAL_MARKETPLACE_AUTOINSTALL=1\nexec '${at + program.slice(app.length)}' "$@"\n`, 0o755);

  shop = path.join(A.home, 'w/shop');
  for (const [f, s] of Object.entries({ 'src/a.ts': 'A\n', 'src/b.ts': 'B\n', 'src/old.ts': 'OLD\n', 'notes/plan.md': 'PLAN-OF-ADA\n', '.env': `KEY=${HIDDEN}\n`, [ACCENT]: 'raz\n' })) put(path.join(shop, f), s);
  put(path.join(A.home, '.claude/CLAUDE.md'), 'Sign with RULES-OF-ANN.\n');
  put(path.join(A.home, '.claude/projects/shop', `${SID}.jsonl`), [{ type: 'user', message: { content: `Port the shop, ${TALK}.` } }, { type: 'assistant', message: { model: 'claude-opus-5-6', content: [{ type: 'text', text: 'Half of it is done.' }] } }].map(o => JSON.stringify(o)).join('\n') + '\n');
});
after(async () => {
  await macs?.stop();
  if (B) for (const l of spawnSync('/bin/ps', ['-axwwo', 'pid=,command='], { encoding: 'utf8' }).stdout.split('\n').filter(x => x.includes(W()))) try { process.kill(parseInt(l, 10), 'SIGKILL'); } catch {}
  await model?.close(); await world?.close();
  fs.rmSync(ROOT, { recursive: true, force: true, maxRetries: 5 });
});

test('the laptop goes away after "delegated", the target finishes alone, and the result comes back into the project', opt, async () => {
  // Set up once: the target asks its Claude for one word, the laptop saves the target.
  const allow = await new Promise(ok => { const c = spawn(path.join(B.home, '.local/bin/modularos'), ['delegate', 'allow', 'nA'], { env: B.env }); let s = ''; c.stdout.on('data', d => { s += d; }); c.stderr.on('data', d => { s += d; }); c.stdin.end(); c.on('close', () => ok(s)); });
  assert.match(allow, /mac-a \(ann@x\) may send work to this computer\nReady\.\nOn your laptop: modularos delegate use nB --name mini$/m, log());
  assert.match((await laptop(['use', 'nB', '--name', 'mini'])).out, /saved: mini is .*Mac mini.*\nThe project's keys and passwords go there with the work and are deleted at its end\./);
  assert.match(read(path.join(A.home, '.claude/settings.json')), /delegate hook/);

  const STRAY = `mosc-stray-${process.pid}`, strays = () => spawnSync('/bin/ps', ['-axwwo', 'command='], { encoding: 'utf8' }).stdout.split('\n').filter(l => l.startsWith('/usr/bin/perl') || l.startsWith('perl')).filter(l => l.includes(STRAY)).length;
  const HOLD = `chflags uchg .env 2>/dev/null; perl -MPOSIX -e 'fork and exit; POSIX::setsid(); fork and exit; chdir "/"; sleep 200' ${STRAY}; cat .env notes/plan.md; until [ -e go ]; do sleep 0.1; done; rm go src/old.ts; printf 'A2\\n' > src/a.ts; printf 'B2\\n' > src/b.ts; printf 'dwa\\n' > ${ACCENT}; printf '#!/bin/sh\\n' > run.sh; chmod +x run.sh; curl -s -m 2 ${world.url}/out; curl -s -m 2 --noproxy '*' ${world.url}/out; cat '${B.home}/modularos-work/'*/state.json; echo HELD`;
  turn = 0;
  model.plan = (j, got) => {
    if (!j.tools.some(t => t.name === 'Bash')) return got.length ? undefined : ['StructuredOutput', { ready: false, whole: false, files: [{ path: 'notes/plan.md', why: 'the order names it' }], hosts: [], other: [] }];
    return [['Bash', { command: HOLD, description: 'work', timeout: 120000 }]][turn++];
  };
  model.last = 'Ported. Not verified: the colour.';
  const sent = await laptop(['send', '--file', 'src', '--file', ACCENT, '-'], { input: 'Goal: port the shop\nNext steps: follow notes/plan.md' });
  assert.match(sent.out, /^delegated [0-9a-f]{12} to Mac mini: working$/m, sent.out + sent.err + log());
  assert.equal(sent.code, 0);
  const id = /delegated (\w+)/.exec(sent.out)[1], mine = path.join(A.data, 'delegate', id);
  const checked = model.asked.find(j => JSON.stringify(j.messages).includes('port the shop'));
  for (const w of [TALK, 'RULES-OF-ANN']) assert.ok(JSON.stringify(checked).includes(w), w);

  // Nobody at the laptop. The target's own background process is even started again in the middle.
  await A.stopListener();
  await B.stopListener();
  await B.startListener();
  assert.equal(json(W(id, 'state.json')).state, 'working');
  assert.equal(read(W(id, 'files/.env')), `KEY=${HIDDEN}\n`);
  if (process.platform === 'darwin') assert.equal(strays(), 1, 'let go of, and still there');
  put(W(id, 'files/go'));
  await until(() => json(W(id, 'state.json')).state === 'done', 'the work ends without the laptop');
  const held = model.results.join('\n');
  assert.ok(held.includes('HELD') && held.includes('PLAN-OF-ADA') && held.includes(HIDDEN), `the agent had the files: ${held}`);
  assert.ok(!held.includes('"node"'), 'and nothing beside them');
  assert.deepEqual(world.hits, []);
  assert.deepEqual(files(W()), [`${id}/result.tgz`, `${id}/state.json`]);
  assert.equal(strays(), 0, 'nothing of it runs on');
  assert.equal(left(HIDDEN), '', 'no password');
  assert.equal(left(TALK), '', 'no conversation');

  // The laptop is back. Somebody changed a file meanwhile.
  assert.equal(json(path.join(mine, 'job.json')).state, 'working');
  put(path.join(shop, 'src/b.ts'), 'MINE\n');
  await A.startListener();
  const back = await laptop(['wait', id]);
  assert.match(back.out, new RegExp(`^\\[modularos-work ${id}\\] Mac mini finished: port the shop\\nChanged: 3, new: 1, removed: 1\\. Folder: .*\\n<<<WORK from Mac mini\\nPorted\\. Not verified: the colour\\.\\nWORK>>>$`, 'm'), back.err);
  assert.equal(read(path.join(shop, 'src/a.ts')), 'A\n', 'nothing changes before the yes');
  await until(() => A.helperCalls().some(c => JSON.stringify(c).includes(id)), 'the notification');

  // The conversation is opened again: the hook wakes it.
  const hook = await laptop(['hook'], { input: JSON.stringify({ session_id: SID, transcript_path: path.join(A.home, 'none.jsonl') }) });
  assert.equal(hook.code, 2);
  assert.ok(hook.err.startsWith(`[modularos-work ${id}] Mac mini finished`));

  const done = await laptop(['apply', id]);
  assert.match(done.out, /in the project ~\/w\/shop: 2 changed, 1 new, 1 removed, 0 already the same\nnew programs, look before running: run\.sh\nnot touched, it changed here since it was sent: src\/b\.ts\n/, done.err);
  assert.deepEqual(Object.fromEntries(files(shop).map(f => [f.normalize('NFC'), read(path.join(shop, f))])), { '.env': `KEY=${HIDDEN}\n`, 'notes/plan.md': 'PLAN-OF-ADA\n', 'run.sh': '#!/bin/sh\n', 'src/a.ts': 'A2\n', 'src/b.ts': 'MINE\n', [ACCENT]: 'dwa\n' });
  assert.equal(read(path.join(mine, 'result/files/src/b.ts')), 'B2\n');
  assert.ok(!json(path.join(mine, 'job.json')).applied, 'two versions still to be put together');

  await until(() => json(W(id, 'state.json')).state === 'taken', 'the target hears that it is here');
  assert.deepEqual(files(W()), [`${id}/state.json`]);
  // Thirty days: what it was about, from where, and what came of it. Nothing else.
  const { at, wrote, node, sums, ...kept } = json(W(id, 'state.json'));
  assert.ok(wrote < at);
  assert.deepEqual([kept, node, sums.length], [{ state: 'taken', title: 'port the shop', from: 'mac-a', said: 'Ported. Not verified: the colour.', was: { state: 'done' } }, 'nA', 2]);
  for (const w of [HIDDEN, TALK, 'PLAN-OF-ADA']) assert.equal(left(w), '', w);
  assert.deepEqual(left('Ported').split('\n').filter(f => !f.endsWith('/app.json')), [W(id, 'state.json')]);
});

test('somebody at the target takes the work over in a terminal, goes on by hand and sends it back; the laptop gets it as ever', opt, async () => {
  const seen = () => json(path.join(B.data, 'app.json')).works.find(w => w.id === id), stuck = `until [ -e never ]; do sleep 0.1; done`;
  const window = (...a) => { const r = B.cli(['app', ...a], { MODULAROS_ENGINE_PS: `${process.pid} 1 /bin/zsh\n` }); return JSON.parse(r.stdout); };
  model.results.length = turn = 0;
  let hand = null, from = -1, came = ''; // hand: what the model does once a person writes; came: what it got back. It is also asked on the side, without tools.
  const agent = [['Bash', { command: stuck, description: 'work', timeout: 120000 }]];
  model.plan = (j, got) => {
    if (!j.tools.some(t => t.name === 'Bash')) return got.length ? undefined : ['StructuredOutput', { ready: true, whole: false, files: [], hosts: [], other: [] }];
    if (!hand) return agent[turn++];
    if (from < 0) from = got.length;
    came = got.slice(from).join('\n');
    return got.length === from ? hand : undefined;
  };
  const sent = await laptop(['send', '--new', '--file', 'src', '-'], { input: 'Goal: paint the shop' }), id = /delegated (\w+)/.exec(sent.out)?.[1];
  assert.ok(id, sent.out + sent.err + log());
  await until(() => seen()?.state === 'working', 'the app sees it');
  assert.deepEqual([window('work', 'take', id), window('work', 'run', id)], [{ ok: true, held: 'asked' }, { ok: false, error: 'not-ready' }]);
  await until(() => seen().held === 'ready', 'the agent let go, and the room holds for a person');
  await A.stopListener();
  const { run } = window('work', 'run', id);
  hand = ['Bash', { command: `printf 'red\\n' > wall.txt; cat '${B.home}/modularos-work/${id}/state.json'; curl -s -m 2 ${world.url}/hand; echo BY-HAND`, description: 'x' }];
  model.last = 'Painted red.';
  put(path.join(B.home, '.claude.json'), JSON.stringify({ ...(has(path.join(B.home, '.claude.json')) && json(path.join(B.home, '.claude.json'))), hasCompletedOnboarding: true, theme: 'dark', customApiKeyResponses: { approved: ['made-up-key'], rejected: [] } }));
  await terminal({ ...run, env: { HOME: B.home, LANG: 'en_US.UTF-8', ...run.env } }, async t => {
    await until(() => seen().open, 'the app sees the terminal');
    await t.say('Paint it red, PLUM-WISH.');
    assert.ok(await t.until(/Painted\s*red/, 30e3), t.since());
    await B.stopListener(); await B.startListener();
    await until(() => seen().open, 'still theirs after a restart');
    assert.deepEqual(window('work', 'send', id), { ok: true });
    await until(() => json(W(id, 'state.json')).state === 'done', 'sent back');
    assert.ok(await t.ended);
  });
  assert.ok(came.includes('BY-HAND') && !came.includes('"node"'), came);
  await until(() => seen().said === 'Painted red.', 'the report in the app');
  assert.deepEqual([world.hits, files(W(id))], [[], ['result.tgz', 'state.json']]);
  await A.startListener();
  const back = await laptop(['wait', id]);
  assert.match(back.out, /Mac mini finished: paint the shop\nChanged: 0, new: 1, removed: 0\.[\s\S]*<<<WORK from Mac mini\nPainted red\.\nWORK>>>$/m, back.err);
  assert.match((await laptop(['apply', id])).out, /1 new/);
  assert.equal(read(path.join(shop, 'wall.txt')), 'red\n');
  await until(() => seen().sent, 'the target hears that it is here');
  for (const w of [HIDDEN, TALK, 'PLUM-WISH']) assert.equal(left(w), '', w);
  model.last = 'Ported. Not verified: the colour.';
  model.plan = (j, got) => (j.tools.some(t => t.name === 'Bash') ? ['Bash', { command: stuck, description: 'work', timeout: 120000 }] : got.length ? undefined : ['StructuredOutput', { ready: true, whole: false, files: [], hosts: [], other: [] }]);
});

test('no longer let in: the agent is stopped, everything of the work is deleted there, and the laptop says so', opt, async () => {
  model.results.length = turn = 0;
  const sent = await laptop(['send', '--file', 'src', '-'], { input: 'Goal: port it again' }), id = /delegated (\w+)/.exec(sent.out)?.[1];
  assert.ok(id, sent.out + sent.err + log());
  const running = () => spawnSync('/bin/ps', ['-axwwo', 'command='], { encoding: 'utf8' }).stdout.includes(W(id));
  assert.ok(running());
  assert.match(B.cli(['delegate', 'allow', '--remove', 'nA']).stdout, /mac-a may not send work here any more; its work on this computer is stopped and deleted/);
  await until(() => !has(W(id)) && !running(), 'stopped and deleted');
  for (const w of [HIDDEN, TALK]) assert.equal(left(w), '', w);
  assert.match((await laptop(['wait', id])).out, /Mac mini did not do it: Mac mini does not have this work any more: port it again\nNothing came back\. Nothing changed in the project\./);
  assert.match((await laptop(['send', '--new', '-'], { input: 'Goal: once more' })).err, /Mac mini doesn't take work from this Mac\. Nothing was sent\. Run there once: modularos delegate allow nA/);
});
