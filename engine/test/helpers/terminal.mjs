// The real claude in a terminal of its own, for tests: python3 gives it one, and the test types. t.since(): what it wrote
// since the last key; t.until(re), t.press(keys), t.say(text), t.agree(done). The question about the folder is answered first.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';

export async function terminal({ args, cwd, env }, fn) {
  // It closes when its program ends, as a terminal does; Python 3.9 alone would wait for more keys.
  const c = spawn('python3', ['-c', 'import os,pty,sys; pty.spawn(["/bin/sh","-c","stty rows 50 cols 150; exec \\"$@\\"","x"]+sys.argv[1:], lambda fd: os.read(fd,1024) or os._exit(0))', ...args], { cwd, env: { TERM: 'xterm-256color', ...env } });
  const wait = ms => new Promise(r => setTimeout(r, ms)), t = { all: '', from: 0 };
  c.stdout.on('data', d => { t.all += d; }); c.stdin.on('error', () => {});
  t.ended = new Promise(r => c.on('close', () => r(true)));
  t.since = () => t.all.slice(t.from).replace(/\x1b\[\d*[CG]/g, ' ').replace(/\x1b(\[[0-9;?<>=]*[ -/]*[@-~]|\][^\x07]*\x07|.)/g, '');
  t.until = async (re, ms = 20e3) => { for (const end = Date.now() + ms; Date.now() < end; await wait(100)) if (re.test(t.since())) return true; return false; };
  t.press = async (keys, ms = 500) => { t.from = t.all.length; c.stdin.write(keys); await wait(ms); };
  t.say = async text => { await t.press(text); await t.press('\r', 1500); };
  // Says yes to whatever it is asked ("1. Yes", or "No" and under it "Yes"), until the model is through with its steps.
  t.agree = async done => { for (const end = Date.now() + 90e3; !done() && Date.now() < end; await wait(300)) if (/❯\s*No\s*Yes/.test(t.since())) { await t.press('\x1b[B', 300); await t.press('\r'); } else if (/enter\s*to\s*stay/.test(t.since())) await t.press('\r'); else if (/1\.\s*Yes/.test(t.since())) await t.press('1'); };
  try {
    assert.ok(await t.until(/Trust\s*this\s*folder/), t.since());
    await wait(700);
    for (let i = 0; i < 5 && !/❯\s*Yes[^❯]*$/.test(t.since()); i++) await t.press('\x1b[B', 700);
    await t.press('\r', 2500);
    return await fn(t);
  } finally { c.kill('SIGKILL'); }
}
