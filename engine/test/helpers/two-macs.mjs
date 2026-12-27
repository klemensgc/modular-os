#!/usr/bin/env node
// Two modularOS instances, A (Ann) and B (Ben), on loopback, for tests and rehearsals.
// Each gets HOME <dir>/A or <dir>/B, a fake tailnet, the fake helper (fake-helper.mjs) and a port
// in 48900-48999 or 47960-47999. The program is installed with src/install.mjs --yes --no-open (no launchd, no
// helper build, no Terminal); each listener runs from the installed copy as a child process, with
// a probe that logs every process it starts, and is stopped by PID only.
//
//   node test/helpers/two-macs.mjs start <dir> [--port <A port, B = +1>] [--action-b <fake helper action>]
//     installs (unless already installed), starts both listeners, writes <dir>/run/env-a.sh,
//     <dir>/run/env-b.sh and <dir>/run/pids.json, prints the environment of A and B.
//   node test/helpers/two-macs.mjs stop <dir>
//     stops the listeners whose PIDs are in <dir>/run/pids.json (only if they are still ours).
//
// repos: { B: dir } runs a released engine on that Mac (test/fixtures/released).
// From a test: const macs = await start(dir, { port }); ... await macs.stop();
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';

const REPO = path.dirname(path.dirname(path.dirname(fileURLToPath(import.meta.url))));
const FAKE = path.join(REPO, 'test', 'helpers', 'fake-helper.mjs');
export const WHO = {
  A: { id: 'nA', login: 'ann@x', name: 'Ann A', device: 'mac-a' },
  B: { id: 'nB', login: 'ben@x', name: 'Ben B', device: 'mac-b' },
};
const sleep = ms => new Promise(r => setTimeout(r, ms));
const q = s => `'${String(s).replace(/'/g, `'\\''`)}'`;
const NEW = { repo: REPO, tool: 'modularos', program: 'modularos-engine', data: 'modularos-engine', home: 'modularos-superagent' };
// The version from before 3.0 (old: ['B']): the other Mac may still run it.
const OLD = { repo: path.join(REPO, 'test', 'fixtures', '17a8932'), tool: 'modularos-c', program: 'modularos-c', data: 'modularos-c', home: 'modularos-c' };
// Where the engine keeps its data. Before 3.4.0 in ~/Library on Linux too.
export const dataOf = (home, name = 'modularos-engine', before = false) => path.join(home, process.platform === 'darwin' || before ? 'Library/Application Support' : '.local/state', name);
const listenerOf = i => path.join(i.home, '.local', 'share', i.names.program, 'src', 'listener.mjs');
const alive = pid => { try { process.kill(pid, 0); return true; } catch { return false; } };
const SPY = `import { createRequire, syncBuiltinESMExports } from 'node:module';
import fs from 'node:fs';
import { promisify } from 'node:util';
const cp = createRequire(import.meta.url)('node:child_process');
for (const k of ['spawn', 'spawnSync', 'exec', 'execSync', 'execFile', 'execFileSync', 'fork']) {
  const orig = cp[k], spy = f => function (...a) { fs.appendFileSync(process.env.SPY_LOG, JSON.stringify([k, a[0], a[1]]) + '\\n'); return f.apply(this, a); };
  cp[k] = spy(orig);
  if (orig[promisify.custom]) cp[k][promisify.custom] = spy(orig[promisify.custom]); // {stdout, stderr}, as without the spy
}
syncBuiltinESMExports();
`;

const hello = port => new Promise(resolve => {
  const req = http.get({ host: '127.0.0.1', port, path: '/v1/hello', agent: false, timeout: 500 }, res => {
    let s = ''; res.on('data', c => { s += c; }); res.on('end', () => resolve(s.includes('"modularos-c"')));
  });
  req.on('timeout', () => req.destroy());
  req.on('error', () => resolve(false));
});
const lines = f => (fs.existsSync(f) ? fs.readFileSync(f, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l)) : []);

export async function start(dir, { port = 48980, actions = {}, tickMs = 100, old = [], repos = {}, retryMs = 60000 } = {}) {
  if (!(port >= 48900 && port + 1 <= 48999) && !(port >= 47960 && port + 1 <= 47999)) throw new Error('ports must be in 48900-48999, for /delegate 47960-47999');
  fs.mkdirSync(dir, { recursive: true });
  dir = fs.realpathSync(dir);
  const run = path.join(dir, 'run');
  fs.mkdirSync(path.join(run, 'tmp'), { recursive: true });
  fs.writeFileSync(path.join(run, 'spy.mjs'), SPY);
  const wrap = path.join(run, 'helper.sh');
  fs.writeFileSync(wrap, `#!/bin/sh\nexec ${q(process.execPath)} ${q(FAKE)} "$@"\n`, { mode: 0o755 });
  const pidsFile = path.join(run, 'pids.json');
  const savePids = () => fs.writeFileSync(pidsFile, JSON.stringify({ A: macs.A.pid, B: macs.B.pid, listeners: [listenerOf(macs.A), listenerOf(macs.B)] }));

  const make = (key, p, other, otherPort) => {
    const names = old.includes(key) ? OLD : repos[key] ? { ...NEW, repo: repos[key] } : NEW, home = path.join(dir, key), k = key.toLowerCase();
    fs.mkdirSync(home, { recursive: true });
    const data = dataOf(home, names.data, names !== NEW);
    const inst = {
      key, names, home, port: p, pid: null, data, queue: path.join(data, 'queue'), mc: path.join(home, names.home),
      tailscaleFile: path.join(run, `tailscale-${k}.json`), helperLog: path.join(run, `helper-${k}.log`), spawnLog: path.join(run, `spawns-${k}.log`),
      defaultTailnet: { self: { ...WHO[key], ip: '127.0.0.1' }, peers: [{ ...WHO[other], ip: '127.0.0.1', port: otherPort }], whois: { '127.0.0.1': WHO[other].id } },
    };
    inst.inbox = path.join(inst.mc, 'inbox');
    inst.drafts = path.join(inst.mc, 'drafts');
    inst.env = { PATH: `${path.join(home, '.local', 'bin')}:/usr/bin:/bin`, HOME: home, TMPDIR: path.join(run, 'tmp'),
      MODULAROS_ENGINE_FAKE_TAILSCALE: inst.tailscaleFile, MODULAROS_ENGINE_PORT: String(p), MODULAROS_ENGINE_HELPER: wrap,
      MODULAROS_FAKE_HELPER_LOG: inst.helperLog, MODULAROS_FAKE_HELPER_ACTION: actions[key] || 'none', MODULAROS_ENGINE_TICK_MS: String(tickMs),
      MODULAROS_ENGINE_NO_LAUNCHD: '1', MODULAROS_ENGINE_NO_HELPER_BUILD: '1', MODULAROS_ENGINE_DRY_OPEN: '1', MODULAROS_ENGINE_PS: ' ', MODULAROS_ENGINE_RETRY_MS: String(retryMs) };
    for (const [k, v] of Object.entries(inst.env)) if (names === OLD && k.startsWith('MODULAROS_ENGINE_')) inst.env[k.replace('ENGINE', 'C')] = v;
    inst.setTailnet = (t = inst.defaultTailnet) => fs.writeFileSync(inst.tailscaleFile, JSON.stringify(t));
    // The tool as this person, through the installed command.
    inst.cli = (args, extra = {}) => {
      const r = spawnSync(path.join(home, '.local', 'bin', names.tool), args, { env: { ...inst.env, ...extra }, encoding: 'utf8', input: '' });
      return { status: r.status, stdout: r.stdout, stderr: r.stderr };
    };
    // The person's click: the fake helper run as this Mac would run it, with one action.
    inst.gesture = (mode, id, action, extra = {}) => {
      const r = spawnSync(wrap, [mode, id], { env: { ...inst.env, MODULAROS_FAKE_HELPER_LOG: '', MODULAROS_FAKE_HELPER_ACTION: action, ...extra }, encoding: 'utf8' });
      if (r.status !== 0) throw new Error(`fake helper failed: ${r.stderr}`);
    };
    inst.helperCalls = () => lines(inst.helperLog);
    inst.spawns = () => lines(inst.spawnLog);
    inst.startListener = async () => {
      const c = spawn(process.execPath, ['--import', path.join(run, 'spy.mjs'), listenerOf(inst)],
        { env: { ...inst.env, SPY_LOG: inst.spawnLog }, stdio: 'ignore', detached: true });
      c.unref();
      inst.pid = c.pid;
      savePids();
      for (let i = 0; i < 200; i++) { if (await hello(p)) return; await sleep(25); }
      throw new Error(`listener ${key} did not start`);
    };
    inst.stopListener = async () => {
      const pid = inst.pid;
      inst.pid = null;
      savePids();
      if (!pid || !alive(pid)) return;
      process.kill(pid, 'SIGTERM');
      for (let i = 0; i < 120 && alive(pid); i++) await sleep(25);
      if (alive(pid)) process.kill(pid, 'SIGKILL');
    };
    return inst;
  };
  const macs = { dir, A: make('A', port, 'B', port + 1), B: make('B', port + 1, 'A', port) };
  for (const inst of [macs.A, macs.B]) {
    inst.setTailnet();
    if (!fs.existsSync(listenerOf(inst))) {
      const r = spawnSync(process.execPath, [path.join(inst.names.repo, 'src', 'install.mjs'), '--yes', '--no-open'], { env: inst.env, encoding: 'utf8', input: '' });
      if (r.status !== 0) throw new Error(`install ${inst.key} failed: ${r.stdout}${r.stderr}`);
    }
    fs.writeFileSync(path.join(run, `env-${inst.key.toLowerCase()}.sh`), Object.entries(inst.env).map(([k, v]) => `export ${k}=${q(v)}`).join('\n') + '\n');
  }
  macs.stop = async () => { await macs.A.stopListener(); await macs.B.stopListener(); };
  try { await macs.A.startListener(); await macs.B.startListener(); } catch (e) { await macs.stop(); throw e; }
  return macs;
}

// Stops listeners recorded in pids.json, only while the PID still runs one of our listeners.
export async function stop(dir) {
  const f = path.join(fs.realpathSync(dir), 'run', 'pids.json');
  const p = fs.existsSync(f) ? JSON.parse(fs.readFileSync(f, 'utf8')) : {};
  for (const [i, pid] of [p.A, p.B].entries()) {
    if (!pid || !alive(pid)) continue;
    const cmd = spawnSync('/bin/ps', ['-p', String(pid), '-o', 'command='], { encoding: 'utf8' }).stdout;
    if (!cmd.includes(p.listeners[i])) continue;
    process.kill(pid, 'SIGTERM');
    for (let n = 0; n < 120 && alive(pid); n++) await sleep(25);
    if (alive(pid)) process.kill(pid, 'SIGKILL');
  }
  fs.writeFileSync(f, JSON.stringify({ ...p, A: null, B: null }));
}

const main = process.argv[1] && import.meta.url === pathToFileURL(fs.realpathSync(process.argv[1])).href;
if (main) {
  const [cmd, dir, ...rest] = process.argv.slice(2);
  const opt = n => { const i = rest.indexOf(n); return i >= 0 ? rest[i + 1] : undefined; };
  if (!dir || !['start', 'stop'].includes(cmd)) {
    console.error('usage: two-macs.mjs start <dir> [--port n] [--action-b <action>] | stop <dir>');
    process.exit(cmd ? 1 : 0); // bare `node --test` loads every file under test/, this one without arguments
  }
  if (cmd === 'stop') await stop(dir);
  else {
    const m = await start(dir, { port: Number(opt('--port') ?? 48980), actions: { B: opt('--action-b') } });
    for (const k of ['a', 'b']) console.log(`# ${k.toUpperCase()}: . ${path.join(m.dir, 'run', `env-${k}.sh`)}\n${fs.readFileSync(path.join(m.dir, 'run', `env-${k}.sh`), 'utf8')}`);
    console.log(`# listener PIDs: ${path.join(m.dir, 'run', 'pids.json')} (A ${m.A.pid}, B ${m.B.pid})`);
  }
}
