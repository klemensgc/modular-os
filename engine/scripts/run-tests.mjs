// `node --test test/`: newer Node resolves a directory argument as a module (test/package.json
// "main" points here) instead of searching it, so this runs every test/*.test.mjs in a child runner.
// The tests have ports of their own, one set for the whole Mac: a second run, also from another copy, waits for the first.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const dir = path.join(path.dirname(path.dirname(fileURLToPath(import.meta.url))), 'test');
const files = fs.readdirSync(dir).filter(f => f.endsWith('.test.mjs')).sort().map(f => path.join(dir, f));
const env = { ...process.env }, turn = path.join(os.tmpdir(), 'modularos-engine-tests.pid');
delete env.NODE_TEST_CONTEXT;
for (let said = false; ;) {
  try { fs.writeFileSync(turn, String(process.pid), { flag: 'wx' }); break; } catch (e) { if (e.code !== 'EEXIST') throw e; }
  const pid = fs.readFileSync(turn, 'utf8');
  if (pid && !spawnSync('/bin/ps', ['-o', 'command=', '-p', pid], { encoding: 'utf8' }).stdout.includes('run-tests')) { fs.rmSync(turn, { force: true }); continue; }
  if (!said) console.error('another run of these tests is on; waiting for its end');
  said = true;
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1000);
}
const r = spawnSync(process.execPath, ['--test', '--test-reporter=spec', ...files], { env, stdio: 'inherit' });
fs.rmSync(turn, { force: true });
process.exitCode = r.status ?? 1;
