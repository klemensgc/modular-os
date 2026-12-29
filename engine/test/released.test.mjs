// Every version people may still have (test/fixtures/released, the package of each release) and this one on one network,
// in both directions: a question, "opened", an answer with an attachment, "closed", a file, and things that wait until
// the other Mac is back. From 3.1.1 also through a mailbox, the released one and this one. /delegate to one of them says
// that it is older and sends nothing. A red test here means that
// people who have not updated yet would stop getting things: change this version, never the fixture. Ports 48980-48986.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { start } from './helpers/two-macs.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url)), RELEASED = path.join(HERE, 'fixtures', 'released');
const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-released-')));
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what, ms = 15000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const v = fn(); if (v) return v; } assert.fail(`timed out: ${what}`); }
const json = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const put = (f, s) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s); return f; };
const item = (i, id) => json(path.join(i.queue, `${id}.json`)) ?? {};
const names = d => { try { return fs.readdirSync(d).filter(n => n.endsWith('.json')); } catch { return []; } }; // the box makes and removes its folders
const got = (i, n) => fs.existsSync(path.join(i.home, 'modularos-received', n));
const device = i => `mac-${i.key.toLowerCase()}`;
async function ask(x, y, text) {
  const p = spawn(path.join(x.home, '.local', 'bin', 'modularos'), ['ask', 'send', '--confirm', '--to', device(y), '--text', text], { env: x.env, stdio: ['ignore', 'pipe', 'pipe'] });
  let o = ''; for (const s of [p.stdout, p.stderr]) s.on('data', d => { o += d; });
  try { return await until(() => /^sent (\w{12}) to/m.exec(o)?.[1], 'sent'); } catch (e) { throw new Error(`${e.message}: ${o}`); } finally { p.kill('SIGKILL'); }
}
const arrived = (y, id) => until(() => json(path.join(y.inbox, id, 'meta.json')), 'the question arrives');
function answer(y, id, text) {
  assert.match(y.cli(['inbox', 'take', id]).stdout, /\?/);
  const r = y.cli(['answer', 'send', id, '--text', text, '--attach', put(path.join(y.home, 'w', `${id}.txt`), text)]);
  assert.equal(r.status, 0, r.stderr);
}
const answered = async (x, id, text) => {
  await until(() => item(x, id).state === 'answered', 'answered');
  assert.ok(fs.readFileSync(path.join(x.inbox, id, 'answer.md'), 'utf8').includes(text));
  assert.ok(fs.readFileSync(path.join(x.inbox, id, 'attachment.zip')).includes(`${id}.txt`));
};
// After a question from there, the person confirms a file by naming that question.
function send(x, y, n) {
  const re = (fs.existsSync(x.inbox) ? fs.readdirSync(x.inbox) : []).find(id => json(path.join(x.inbox, id, 'meta.json'))?.from), r = x.cli(['file', 'send', ...(re ? ['--re', re] : []), '--to', device(y), put(path.join(x.home, 'w', n), n)]);
  assert.match(r.stdout + r.stderr, /^(sent|not sent yet:) /m); // not yet: that Mac is away
}

// Before 3.4.0 a Mac took no work, and a mailbox takes some only with --work. It is told apart by its hello alone.
function older(x, number, name, says = `${name} has an older modularOS; update it there\\.`) {
  const cwd = path.join(x.home, 'w', 'shop'), delegate = (args, input = '') => spawnSync(path.join(x.home, '.local', 'bin', 'modularos'), ['delegate', ...args], { env: x.env, cwd, input, encoding: 'utf8' });
  put(path.join(cwd, 'a.txt'), 'ZQ-WORK');
  assert.match(delegate(['use', number, '--name', 'there']).stdout, new RegExp(`^${says}$`, 'm'));
  const r = delegate(['send', '--file', 'a.txt', '-'], 'Goal: count the letters.\n');
  assert.equal(r.status, 1, r.stdout);
  assert.match(r.stderr, new RegExp(says.split(' Run there')[0]));
  assert.match(r.stderr, /Nothing was sent\./);
}

after(() => fs.rmSync(ROOT, { recursive: true, force: true }));
const versions = fs.readdirSync(RELEASED).filter(v => /^\d+\.\d+\.\d+$/.test(v)), hasBox = v => fs.existsSync(path.join(RELEASED, v, 'scripts', 'box.mjs'));

for (const v of versions) {
  test(`${v} and this version, straight, both ways`, async () => {
    const M = await start(path.join(ROOT, `s-${v}`), { port: 48980, repos: { B: path.join(RELEASED, v) }, retryMs: 300 });
    try {
      assert.equal(json(path.join(M.B.home, '.local/share/modularos-engine/package.json')).version, v);
      for (const i of [M.A, M.B]) put(path.join(i.data, 'accepted.json'), '["ann@x","ben@x"]');
      // From 3.4.0 it knows such work, and takes none before its person allows that.
      older(M.A, 'nB', 'mac-b', v.localeCompare('3.4.0', 'en', { numeric: true }) < 0 ? undefined : "mac-b doesn't take work from this Mac\\. Run there once: modularos delegate allow nA");
      assert.equal(fs.existsSync(path.join(M.B.home, 'modularos-work')), false);
      for (const [x, y] of [[M.A, M.B], [M.B, M.A]]) {
        assert.match(x.cli(['people']).stdout, new RegExp(`${device(y)}$`, 'm'));
        const q = await ask(x, y, `Which limit, ${x.key}?`);
        await arrived(y, q);
        answer(y, q, `It is 500, ${y.key}.`);
        await answered(x, q, `It is 500, ${y.key}.`);
        assert.match(x.cli(['ask', 'wait', q]).stdout, /It is 500/); // "shown" goes back; an older version answers 404, once
        await until(() => !Object.hasOwn(item(x, q), 'shown'), 'told, or given up');
        const c = await ask(x, y, 'Anyone?');
        await arrived(y, c);
        assert.equal(y.cli(['inbox', 'drop', c]).status, 0);
        await until(() => item(x, c).state === 'closed', 'closed');
        send(x, y, `from-${x.key}.txt`);
        await until(() => got(y, `from-${x.key}.txt`), 'the file arrives');
        // away: it waits, and goes out when that Mac is back
        await y.stopListener();
        const w = await ask(x, y, 'Later?');
        send(x, y, `later-${x.key}.txt`);
        await until(() => item(x, w).hold, 'it waits');
        await y.startListener();
        await arrived(y, w);
        await until(() => got(y, `later-${x.key}.txt`), 'the file that waited');
      }
    } finally { await M.stop(); }
  });

  // Whose box: a mailbox is updated by hand, so an old one stays for long.
  if (hasBox(v)) for (const [whose, box] of [[v, path.join(RELEASED, v, 'scripts', 'box.mjs')], ['this version', path.join(HERE, '..', 'scripts', 'box.mjs')]]) {
    test(`${v} and this version, never on at the same time, the mailbox of ${whose}`, async () => {
      const dir = path.join(ROOT, `b-${v}-${whose === v}`), M = await start(dir, { port: 48982, repos: { B: path.join(RELEASED, v) }, retryMs: 300 }), PORT = { nA: 48984, nB: 48985 }, boxes = [];
      try {
        for (const i of [M.A, M.B]) put(path.join(i.data, 'accepted.json'), '["ann@x","ben@x"]');
        for (const id of ['nA', 'nB']) { // once as each Mac sees it: on loopback both have one address
          const ts = path.join(dir, `ts-${id}`);
          fs.writeFileSync(ts, `#!/bin/sh\n[ "$1" = ip ] && echo 127.0.0.1 && exit; echo '{"Node":{"StableID":"${id}"}}'\n`, { mode: 0o755 });
          for (let n = 3, up = false; !up; n--) { // slow Tailscale: it ends, and whoever started it tries again
            const p = spawn(process.execPath, [box], { env: { PATH: '/usr/bin:/bin', HOME: dir, BOX_DIR: path.join(dir, 'box'), BOX_PORT: String(PORT[id]), BOX_TAILSCALE: ts }, stdio: ['ignore', 'pipe', 'inherit'] });
            boxes.push(p);
            up = await new Promise(r => { p.stdout.once('data', () => r(true)); p.once('exit', () => r(false)); });
            assert.ok(up || n > 1, 'the box does not start');
          }
        }
        for (const i of [M.A, M.B]) {
          const t = structuredClone(i.defaultTailnet);
          t.peers.push({ id: 'nS', login: 'ann@x', name: 'Box', device: 'box', ip: '127.0.0.1', port: PORT[`n${i.key}`], os: 'linux' });
          i.setTailnet(t);
        }
        const keys = i => Object.keys(json(path.join(i.data, 'mailbox.json'))?.keys ?? {}).length;
        await until(() => keys(M.A) && keys(M.B), 'they know each other');
        older(M.A, 'nS', 'box', "box only keeps the team's mailbox: start box\\.mjs there with --work, from modularOS 3\\.4\\.0 or newer\\.");
        for (const [x, y] of [[M.A, M.B], [M.B, M.A]]) {
          const only = async i => { await (i === x ? y : x).stopListener(); if (!i.pid) await i.startListener(); };
          await only(x);
          const q = await ask(x, y, `Boxed, ${x.key}?`);
          send(x, y, `boxed-${x.key}.txt`);
          await until(() => names(path.join(dir, 'box', `n${y.key}`)).length >= 2, 'both lie in the box');
          await only(y);
          await arrived(y, q);
          await until(() => got(y, `boxed-${x.key}.txt`), 'the file');
          answer(y, q, `Yes, ${y.key}.`);
          await until(() => names(path.join(dir, 'box', `n${x.key}`)).some(n => n.includes('.answer-')), 'the answer lies in the box');
          await only(x);
          await answered(x, q, `Yes, ${y.key}.`);
          await y.startListener();
        }
      } finally { for (const p of boxes) p.kill(); await M.stop(); }
    });
  }
}
