// The engine's own update, with packages from scripts/pack.mjs, a test key and a release page on loopback:
// a good one goes in, every bad one leaves the version before it running, and every released version
// (test/fixtures/released) gets to this one with its data. Ports 48944-48946, 48901-48902.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { execFile, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { start } from './helpers/two-macs.mjs';
import { KEY } from '../src/update.mjs';
import { RULES } from '../src/permissions.mjs';

// The version under test and the ones after it, so that raising the version breaks no test.
const V = JSON.parse(fs.readFileSync(new URL('../package.json', import.meta.url), 'utf8')).version;
const later = n => V.replace(/\d+$/, d => Number(d) + n), re = v => v.replaceAll('.', '\\.');

const REPO = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-update-')));
const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
const PUB = publicKey.export({ format: 'der', type: 'spki' }).subarray(-32).toString('base64');
let M, A, srv, page = {}, tgz = null, env;
const json = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const program = f => path.join(A.home, '.local/share/modularos-engine', f), data = f => path.join(A.data, f);
const version = () => json(program('package.json')).version;
// Async: this process is also the release page.
const cli = (args, more = {}) => new Promise(done => execFile(path.join(A.home, '.local/bin/modularos'), args, { env: { ...env, ...more } }, (e, stdout, stderr) => done({ status: e ? e.code : 0, text: stdout + stderr })));

// A release of version v; edit changes its source first.
function release(v, edit = () => {}, change = {}) {
  const repo = path.join(ROOT, 'next'), out = path.join(ROOT, 'out');
  for (const d of [repo, out]) fs.rmSync(d, { recursive: true, force: true });
  for (const n of ['src', 'skills', 'home', 'scripts', 'LICENSE']) fs.cpSync(path.join(REPO, n), path.join(repo, n), { recursive: true });
  fs.writeFileSync(path.join(repo, 'package.json'), JSON.stringify({ ...json(path.join(REPO, 'package.json')), version: v }));
  edit(repo);
  const r = spawnSync(process.execPath, [path.join(repo, 'scripts/pack.mjs'), '--out', out], { env: { PATH: '/usr/bin:/bin', HOME: ROOT, TMPDIR: ROOT }, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /NOT signed, for tests only, without Helper\.app/);
  tgz = fs.readFileSync(path.join(out, `modularos-engine-${v}.tar.gz`));
  page = { ...json(path.join(out, 'modularos-engine.json')), url: 'http://127.0.0.1:48946/engine.tgz', ed: crypto.sign(null, tgz, privateKey).toString('base64'), ...change };
}
const append = (f, s) => repo => fs.appendFileSync(path.join(repo, f), s);

before(async () => {
  M = await start(ROOT, { port: 48944 });
  A = M.A;
  // What launchd does on a real Mac: the listener again, from the program folder as it is now.
  const again = path.join(ROOT, 'again.sh');
  fs.writeFileSync(again, `kill "$(plutil -extract pid raw '${data('listener.json')}')"; sleep 0.3\nnohup '${process.execPath}' '${program('src/listener.mjs')}' >/dev/null 2>&1 &\n`);
  env = { ...A.env, MODULAROS_ENGINE_LATEST: 'http://127.0.0.1:48946/latest.json', MODULAROS_ENGINE_KEY: PUB, MODULAROS_ENGINE_RESTART: again, MODULAROS_ENGINE_UPDATE_MS: '4000' };
  srv = http.createServer((q, r) => (q.url === '/latest.json' ? page ? r.end(JSON.stringify(page)) : r.writeHead(404).end() : r.end(tgz)));
  await new Promise(r => srv.listen(48946, '127.0.0.1', r));
});
after(async () => {
  try { process.kill(json(data('listener.json')).pid); } catch {}
  await M?.stop(); srv?.close(); fs.rmSync(ROOT, { recursive: true, force: true });
});

test('install.sh and the engine trust the same key', () => assert.ok(fs.readFileSync(path.join(REPO, 'install.sh'), 'utf8').includes(`KEY=${KEY} `)));

test('install.sh | sh ends by itself: after it takes the keyboard, sh on Ubuntu would read more commands from there', () => assert.match(fs.readFileSync(path.join(REPO, 'install.sh'), 'utf8'), /install\.mjs" "\$@"; exit\n$/));

test('nothing newer, no engine in the release, an older version: nothing happens', async () => {
  page = null;
  assert.match((await cli(['update'])).text, new RegExp(`${re(V)} is the newest version`));
  release('2.9.9');
  assert.match((await cli(['update'])).text, new RegExp(`${re(V)} is the newest version`));
  release(later(1), undefined, { minMacOS: '99.0' });
  assert.match((await cli(['update'])).text, /needs macOS 99\.0/);
  assert.equal(version(), V);
});

test('a bad package never goes in: checksum, signature, another version inside, code that does not load', async () => {
  const bad = async why => {
    const r = await cli(['update']);
    assert.equal(r.status, 1);
    assert.match(r.text, why);
    assert.equal(version(), V);
    assert.ok(!fs.existsSync(program('') .replace(/\/$/, '') + '.next') && !fs.existsSync(program('').replace(/\/$/, '') + '.prev'));
    assert.deepEqual([json(data('update.json')).version, json(data('update.json')).state], [page.version, 'failed']);
  };
  release(later(1), undefined, { sha256: '0'.repeat(64) });
  await bad(/damaged on the way/);
  release(later(1), undefined, { ed: Buffer.alloc(64).toString('base64') });
  await bad(/not signed by modularOS/);
  release(later(1), undefined, { version: later(2) }); // an old signed package under a new number
  await bad(/another version than it says/);
  release(later(1), append('src/say.mjs', '\nsyntax error'));
  await bad(/does not start on this computer/);
});

test('a version that loads but does not run: the one before is back and running; not tried again by itself', async () => {
  release(later(1), append('src/listener.mjs', '\nif (main) process.exit(1);\n'));
  const r = await cli(['update']);
  assert.match(r.text, new RegExp(`${re(later(1))} did not start; ${re(V)} is back`));
  assert.equal(version(), V);
  await new Promise(done => setTimeout(done, 1000));
  const l = json(data('listener.json'));
  assert.equal(l.version, V);
  process.kill(l.pid, 0); // it runs
  assert.deepEqual(json(data('app.json')).update, { version: later(1), state: 'failed' });
  assert.match((await cli(['doctor'])).text, new RegExp(`${re(V)} works, but the update to ${re(later(1))} failed`));
  const t = json(data('update.json')).at;
  assert.equal((await cli(['update', '--auto'])).status, 0);
  assert.equal(json(data('update.json')).at, t);
});

test('stopped in the middle of trying a version that does not run: update or doctor brings the one before back', async () => {
  for (const [cmd, says] of [['update', new RegExp(`${re(later(1))} did not start; the version before it is back`)], ['doctor', new RegExp(`^repaired: modularOS ${re(later(1))} did not start`, 'm')]]) {
    release(later(1), append('src/listener.mjs', '\nif (main) process.exit(1);\n'));
    const p = execFile(process.execPath, [program('src/cli.mjs'), 'update'], { env: { ...env, MODULAROS_ENGINE_UPDATE_MS: '30000' } }, () => {});
    for (let i = 0; i < 400 && !(json(data('update.json'))?.state === 'trying' && version() === later(1) && fs.existsSync(path.join(A.home, '.local/share/modularos-engine.prev'))); i++) await new Promise(r => setTimeout(r, 25));
    assert.match((await cli(['doctor'])).text, new RegExp(`ok: version ${re(later(1))}`), 'left alone while the update runs');
    await new Promise(r => setTimeout(r, 1500)); // the refresh and the restart are through, the wait for the new listener is not
    p.kill('SIGKILL');
    assert.match((await cli([cmd])).text, says);
    assert.equal(version(), V);
    assert.equal(json(data('listener.json')).version, V);
    process.kill(json(data('listener.json')).pid, 0);
    assert.deepEqual([json(data('update.json')).state, json(data('update.json')).dead], ['failed', later(1)]);
    fs.rmSync(path.join(A.home, '.local/share/modularos-engine.next'), { recursive: true, force: true });
  }
});

test('a good one: ready while a batch is open, off means off, then it goes in with its texts and keeps the data', async () => {
  release(later(2), append('skills/ask/SKILL.md', `\nNew in ${later(2)}.\n`));
  fs.writeFileSync(path.join(A.mc, 'state', 'batch.json'), '{}');
  assert.match((await cli(['update'])).text, new RegExp(`${re(later(2))} is ready; it goes in by itself`));
  assert.equal(json(data('update.json')).state, 'ready');
  fs.rmSync(path.join(A.mc, 'state', 'batch.json'));
  await cli(['update', 'off']);
  await cli(['update', '--auto']);
  assert.equal(version(), V);
  await cli(['update', 'on']);
  // what the package does not carry moves over from the version before
  fs.mkdirSync(program('node/bin'), { recursive: true }); fs.writeFileSync(program('node/bin/npm.js'), 'N'); fs.symlinkSync('npm.js', program('node/bin/npm'));
  fs.mkdirSync(program('Helper.app/Contents'), { recursive: true }); fs.writeFileSync(program('Helper.app/Contents/x'), 'H');
  // a permission the person took away does not come back with an update; the rules that ask do
  const settings = path.join(A.home, '.claude', 'settings.json');
  fs.writeFileSync(settings, '{}');
  fs.writeFileSync(path.join(A.mc, 'base', 'projects', 'kiln.md'), 'mine');
  const r = await cli(['update', '--auto']);
  assert.match(r.text, new RegExp(`Updated to modularOS ${re(later(2))}`));
  assert.equal(version(), later(2));
  assert.match(fs.readFileSync(path.join(A.home, '.claude/skills/ask/SKILL.md'), 'utf8'), new RegExp(`New in ${re(later(2))}`));
  const p = json(settings).permissions;
  assert.deepEqual([p.ask, p.allow], [RULES.ask, undefined]);
  assert.equal(p.ask.length, 14);
  assert.match(fs.readFileSync(path.join(A.home, '.codex/rules/modularos.rules'), 'utf8'), /decision="allow"/);
  assert.equal(fs.readFileSync(path.join(A.mc, 'base', 'projects', 'kiln.md'), 'utf8'), 'mine');
  assert.equal(json(data('listener.json')).version, later(2));
  assert.deepEqual(fs.readdirSync(path.join(A.home, '.local/share')), ['modularos-engine']);
  assert.match((await cli(['selftest'])).text, new RegExp(`ok: ${re(later(2))}`));
  assert.deepEqual([fs.readlinkSync(program('node/bin/npm')), fs.readFileSync(program('Helper.app/Contents/x'), 'utf8')], ['npm.js', 'H']);
});

test('install.sh: the package from the release page, only with the right signature', async () => {
  release(later(3));
  const sh = path.join(ROOT, 'install.sh'), home = path.join(ROOT, 'new');
  fs.writeFileSync(sh, fs.readFileSync(path.join(REPO, 'install.sh'), 'utf8').replace(/^RELEASE=.*$/m, 'RELEASE=http://127.0.0.1:48946/latest.json').replace(KEY, PUB));
  fs.mkdirSync(home);
  const run = () => new Promise(done => execFile('/bin/sh', [sh, '--yes'], { env: { ...A.env, HOME: home, PATH: `${path.dirname(process.execPath)}:/usr/bin:/bin` } }, (e, stdout, stderr) => done({ status: e ? e.code : 0, text: stdout + stderr })));
  const good = page.ed;
  page.ed = Buffer.alloc(64).toString('base64');
  const r = await run();
  assert.equal(r.status, 1);
  assert.match(r.text, /damaged or not signed by modularOS; nothing was installed/);
  assert.deepEqual(fs.readdirSync(home), []);
  page.ed = good;
  assert.match((await run()).text, /^Installed/m);
  assert.equal(json(path.join(home, '.local/share/modularos-engine/package.json')).version, later(3));
});

// What a person who has a released version gets: its own updater takes this version in.
const RELEASED = path.join(REPO, 'test', 'fixtures', 'released');
for (const from of fs.readdirSync(RELEASED).filter(v => /^\d+\.\d+\.\d+$/.test(v) && v !== V)) test(`${from} updates itself to ${V}: what the person has and what they took away stays`, async () => {
  release(V);
  const X = await start(path.join(ROOT, `from-${from}`), { port: 48901, repos: { A: path.join(RELEASED, from) } }), a = X.A;
  const file = (...f) => path.join(a.home, ...f), read = f => fs.readFileSync(f, 'utf8'), at = () => json(file('.local/share/modularos-engine/package.json')).version, again = path.join(ROOT, `again-${from}.sh`);
  const run = args => new Promise(done => execFile(file('.local/bin/modularos'), args, { env: { ...a.env, MODULAROS_ENGINE_LATEST: env.MODULAROS_ENGINE_LATEST, MODULAROS_ENGINE_KEY: PUB, MODULAROS_ENGINE_RESTART: again, MODULAROS_ENGINE_UPDATE_MS: '8000' } }, (e, stdout, stderr) => done({ status: e ? e.code : 0, text: stdout + stderr })));
  fs.writeFileSync(again, `kill "$(plutil -extract pid raw '${path.join(a.data, 'listener.json')}')"; sleep 0.3\nnohup '${process.execPath}' '${file('.local/share/modularos-engine/src/listener.mjs')}' >/dev/null 2>&1 &\n`);
  try {
    assert.equal(at(), from);
    const settings = file('.claude/settings.json'), own = { model: 'opus', permissions: { allow: ['Bash(ls:*)'] }, hooks: { Stop: [{ hooks: [{ type: 'command', command: 'true' }] }] } };
    fs.writeFileSync(settings, JSON.stringify(own));
    fs.appendFileSync(file('.claude/CLAUDE.md'), '\nMy own line.\n');
    fs.mkdirSync(path.join(a.mc, 'base', 'projects'), { recursive: true });
    fs.writeFileSync(path.join(a.mc, 'base', 'projects', 'kiln.md'), 'mine');
    fs.mkdirSync(file('.claude/skills/delegate'), { recursive: true });
    fs.writeFileSync(file('.claude/skills/delegate/SKILL.md'), 'my own delegate');
    const r = await run(['update']);
    assert.match(r.text, new RegExp(`Updated to modularOS ${re(V)}`));
    assert.deepEqual([at(), json(path.join(a.data, 'listener.json')).version], [V, V]);
    const now = json(settings);
    assert.deepEqual([now.model, now.permissions.allow, now.hooks], [own.model, own.permissions.allow, own.hooks]);
    assert.deepEqual(now.permissions.ask, RULES.ask);
    assert.match(read(file('.claude/CLAUDE.md')), /My own line\./);
    assert.equal(read(path.join(a.mc, 'base', 'projects', 'kiln.md')), 'mine');
    assert.equal(read(file('.claude/skills/delegate/SKILL.md')), 'my own delegate');
    assert.ok(!fs.existsSync(file('.agents/skills/delegate')), 'a private beta: nobody gets /delegate with an update');
    const d = (await run(['doctor'])).text;
    assert.match(d, new RegExp(`ok: version ${re(V)}`));
    assert.doesNotMatch(d, /delegate/);
  } finally { try { process.kill(json(path.join(a.data, 'listener.json')).pid); } catch {} await X.stop(); }
});
