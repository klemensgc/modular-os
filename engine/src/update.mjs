// The engine updates itself: a signed package from the official releases replaces the whole program folder,
// and the previous version comes back when the new one does not start. Data and the home are never touched.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { P, VERSION, LABEL } from './paths.mjs';
import { readJson, writeJson, out, now, sha256, living, running, testing, testEnv, launchd, domain, linux, systemd, UNITS, building, batchOpen } from './util.mjs';

export const KEY = 'O68m4PgoX/mcWVt/Nt7aGzXM0LfFy+er+hv5Ltxj658='; // the app's SUPublicEDKey: one key signs both
const LATEST = 'https://github.com/klemensgc/modular-os/releases/latest/download/modularos-engine.json', MAX = 100e6;
const SRC = path.dirname(fileURLToPath(import.meta.url));
const next = () => `${P.program}.next`, prev = () => `${P.program}.prev`;
const fail = (m, dead = false) => { throw Object.assign(new Error(m), { dead }); }; // dead: trying the same version again makes no sense
const state = () => readJson(P.update, {});
const note = s => writeJson(P.update, { ...(state().off && { off: true }), ...s });
export const updateState = () => { const { version, state: s } = state(); return ['ready', 'failed'].includes(s) ? { version, state: s } : null; };
export const newer = (a, b) => { const [x, y] = [a, b].map(v => v.split('.').map(Number)), i = [0, 1, 2].find(n => (x[n] ?? 0) !== (y[n] ?? 0)); return i !== undefined && (x[i] ?? 0) > (y[i] ?? 0); };

export function signed(data, sig, key = testEnv('MODULAROS_ENGINE_KEY') ?? KEY) {
  const der = Buffer.concat([Buffer.from('302a300506032b6570032100', 'hex'), Buffer.from(key, 'base64')]);
  return crypto.verify(null, data, crypto.createPublicKey({ key: der, format: 'der', type: 'spki' }), Buffer.from(String(sig), 'base64'));
}

async function get(url) {
  const r = await fetch(url, { signal: AbortSignal.timeout(300e3) });
  if (r.status === 404) return null; // a release without the engine's files is no update, not an error
  if (!r.ok || Number(r.headers.get('content-length')) > MAX) fail(`could not download the update (${r.status})`);
  return Buffer.from(await r.arrayBuffer());
}

// Not while the person has the exclusions window open or the knowledge base is being written.
const busy = () => running(`${P.program}/Helper.app`).some(l => l.endsWith(' manage')) || batchOpen() || building();

// The new version in <program>.next, checked: checksum, signature, version, and that it loads.
async function unpack(d, tgz) {
  const file = path.join(next(), 'package.tgz');
  if (sha256(tgz) !== d.sha256) fail('the update was damaged on the way (checksum)');
  if (!signed(tgz, d.ed)) fail('the update is not signed by modularOS');
  fs.writeFileSync(file, tgz);
  if (spawnSync('/usr/bin/tar', ['-xzf', file, '-C', next()], { stdio: 'ignore' }).status !== 0) fail('the update could not be unpacked');
  fs.rmSync(file);
  // The signature covers the package only: an older signed one must not pass for new.
  if (readJson(path.join(next(), 'package.json'))?.version !== d.version) fail('the update holds another version than it says');
  for (const n of ['node', 'Helper.app']) if (!fs.existsSync(path.join(next(), n)) && fs.existsSync(path.join(P.program, n))) spawnSync('/bin/cp', [linux ? '-Rp' : '-cRp', path.join(P.program, n), next()]);
  if (spawnSync(process.execPath, [path.join(next(), 'src', 'cli.mjs'), 'selftest'], { stdio: 'ignore', timeout: 30e3 }).status !== 0) fail('the new version does not start on this computer', true);
}

// Skills, blocks and the rules that ask, from the program now in place; then the background process.
function restart() {
  const r = spawnSync(process.execPath, [path.join(P.program, 'src', 'install.mjs'), '--refresh'], { stdio: 'ignore', timeout: 60e3 });
  const test = testEnv('MODULAROS_ENGINE_RESTART');
  if (test) spawnSync('/bin/sh', [test], { stdio: 'ignore' }); else if (linux) systemd('restart', UNITS[0]); else launchd('kickstart', '-k', `${domain()}/${LABEL}`);
  return r.status === 0;
}
const up = version => { const l = readJson(P.listenerState, {}); return l.version === version && Date.now() - Date.parse(l.started) > 1500 && living(l.pid) ? Date.parse(l.started) : 0; };
function runs(version, since) {
  for (const end = Date.now() + (Number(testEnv('MODULAROS_ENGINE_UPDATE_MS')) || 30e3); Date.now() < end; spawnSync('/bin/sleep', ['0.5'])) {
    if (up(version) >= since) return true;
  }
  return false;
}
function swap(version) {
  const since = Date.now();
  fs.rmSync(prev(), { recursive: true, force: true });
  note({ version, state: 'trying', pid: process.pid, at: now().toISOString() });
  fs.renameSync(P.program, prev());
  try { fs.renameSync(next(), P.program); if (restart() && runs(version, since)) return true; } catch {}
  return back();
}
function back() {
  fs.rmSync(P.program, { recursive: true, force: true });
  fs.renameSync(prev(), P.program);
  restart();
  return false;
}
// The update itself was stopped while it tried a new version (the Mac was switched off): decide now.
// What it did as a sentence, or null.
export function recover() {
  const { version, state: s, pid, at } = state();
  if (s !== 'trying' || (living(pid) && now() - Date.parse(at) < 300e3)) return null;
  const inPlace = () => readJson(path.join(P.program, 'package.json'), {}).version, since = Date.now();
  const works = inPlace() !== version || up(version) || !fs.existsSync(prev());
  if (works) fs.rmSync(prev(), { recursive: true, force: true }); else { back(); runs(inPlace(), since); }
  note(works ? {} : { version, state: 'failed', why: 'it did not start', at: now().toISOString(), dead: version });
  return works ? null : `modularOS ${version} did not start; the version before it is back.`;
}

async function run(auto) {
  const raw = await get(testEnv('MODULAROS_ENGINE_LATEST') ?? LATEST), d = raw && JSON.parse(raw);
  if (d?.v !== 1 || !/^\d+\.\d+\.\d+$/.test(d.version) || !newer(d.version, VERSION)) { note({}); return `modularOS ${VERSION} is the newest version.`; }
  if (auto && state().dead === d.version) return; // only by hand
  if (!linux && d.minMacOS && newer(d.minMacOS, spawnSync('/usr/bin/sw_vers', ['-productVersion'], { encoding: 'utf8' }).stdout.trim())) return `modularOS ${d.version} needs macOS ${d.minMacOS}.`;
  if (Date.now() - (fs.statSync(next(), { throwIfNoEntry: false })?.mtimeMs ?? 0) < 600e3) fail('an update is already running');
  const tgz = await get(d.url) ?? fail('the update is not there yet; try again later');
  fs.rmSync(next(), { recursive: true, force: true });
  fs.mkdirSync(next());
  try {
    await unpack(d, tgz);
    if (busy()) { note({ version: d.version, state: 'ready' }); return `modularOS ${d.version} is ready; it goes in by itself when the analysis is done.`; }
    if (!swap(d.version)) fail(`modularOS ${d.version} did not start; ${VERSION} is back`, true);
    fs.rmSync(prev(), { recursive: true, force: true });
    note({});
    return `Updated to modularOS ${d.version}.`;
  } catch (e) { note({ version: d.version, state: 'failed', why: e.message, at: now().toISOString(), ...(e.dead && { dead: d.version }) }); throw e; } finally { fs.rmSync(next(), { recursive: true, force: true }); }
}

export async function update([sub, ...more] = []) {
  if (more.length || ![undefined, 'on', 'off', '--auto'].includes(sub)) throw new Error('usage: update | update on | update off');
  const repaired = recover();
  if (repaired && !sub) return out(repaired);
  if (sub === 'off') { writeJson(P.update, { off: true }); return out('Updates are off. By hand: modularos update'); }
  if (sub === 'on') { writeJson(P.update, {}); return out('modularOS keeps itself up to date.'); }
  if (SRC !== path.join(P.program, 'src')) fail('only an installed modularOS updates itself');
  if (sub && state().off) return;
  const said = await run(sub === '--auto');
  if (said) out(said);
}

// Listener: once a day, in a process of its own, because the update restarts the listener.
export function autoUpdate() {
  if (state().off || (testing() && !testEnv('MODULAROS_ENGINE_LATEST'))) return;
  spawn(process.execPath, [path.join(SRC, 'cli.mjs'), 'update', '--auto'], { detached: true, stdio: 'ignore' }).on('error', () => {}).unref();
}

// A new version proves that it loads and reads what is on this Mac. Writes nothing.
export async function selftest() {
  for (const f of fs.readdirSync(SRC)) if (f.endsWith('.mjs') && f !== 'cli.mjs') await import(`./${f}`);
  for (const f of [P.manifest, P.peopleState, P.exclusions, P.trust]) readJson(f, {});
  out(`ok: ${VERSION}`);
}
