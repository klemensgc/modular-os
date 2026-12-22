// A Mac on 3.0 and a Mac that still runs the version before it (test/fixtures/17a8932) on one network:
// hello, a question, "opened", an answer with an attachment and files, in both directions. Ports 48930-48931.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { start } from './helpers/two-macs.mjs';

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-compat-')));
let M, A, B;
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what, ms = 10000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const v = fn(); if (v) return v; } assert.fail(`timed out: ${what}`); }
const put = (f, s) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s); return f; };
const item = (i, id) => JSON.parse(fs.readFileSync(path.join(i.queue, `${id}.json`), 'utf8'));
const got = (i, n) => { const f = path.join(i.home, 'modularos-received', n); return fs.existsSync(f) && fs.readFileSync(f, 'utf8'); };

before(async () => { M = await start(ROOT, { port: 48930, old: ['B'], retryMs: 300 }); ({ A, B } = M); });
after(async () => { await M?.stop(); fs.rmSync(ROOT, { recursive: true, force: true }); });

test('each sees the other', () => {
  assert.match(A.cli(['people']).stdout, /^Ben B \| ben@x \| mac-b$/m);
  assert.match(B.cli(['people']).stdout, /^Ann A \| ann@x \| mac-a$/m);
});

let asked = null; // after a question the file goes back with --re, and a question with --confirm
for (const [from, to] of [['A', 'B'], ['B', 'A']]) {
  test(`${from} asks ${to}: opened, answered with an attachment, a file`, async () => {
    const x = M[from], y = M[to], device = `mac-${to.toLowerCase()}`;
    const ask = spawn(path.join(x.home, '.local', 'bin', x.names.tool), ['ask', 'send', ...(asked && from === 'A' ? ['--confirm'] : []), '--to', device, '--text', `Which limit, ${from}?`], { env: x.env, stdio: ['ignore', 'pipe', 'inherit'] });
    let o = ''; ask.stdout.on('data', d => { o += d; });
    const ended = new Promise(r => ask.on('close', r));
    const id = await until(() => /^sent (\w{12}) to/m.exec(o)?.[1], 'sent');
    await until(() => fs.existsSync(path.join(y.inbox, id, 'meta.json')), 'the question arrives');
    assert.match(y.cli(['inbox', 'take', id]).stdout, new RegExp(`Which limit, ${from}\\?`));
    await until(() => item(x, id).state === 'opened', 'opened goes back');
    const note = put(path.join(y.home, 'w', 'limits.txt'), `limit ${to}`);
    const r = y.cli(['answer', 'send', id, '--text', 'It is 500.', '--attach', note]);
    assert.equal(r.status, 0, r.stderr);
    await ended;
    assert.match(o, /<<<ANSWER from [\s\S]*It is 500\.\nANSWER>>>/);
    assert.match(o, /^attachment: .*attachment\.zip$/m);
    // x asked y and y answered, so each already knows the other's account
    const f = put(path.join(x.home, 'w', `from-${from}.txt`), `FILE ${from}`);
    assert.match(x.cli(['file', 'send', ...(asked ? ['--re', asked] : ['--to', device]), f]).stdout, /^sent from-/m);
    await until(() => got(y, `from-${from}.txt`) === `FILE ${from}`, 'the file arrives');
    asked = id;
  });
}

test('an older Mac does not know "closed": said so, not tried again, and it goes on waiting as before', async () => {
  const ask = spawn(path.join(B.home, '.local', 'bin', B.names.tool), ['ask', 'send', '--to', 'mac-a', '--text', 'Anyone?'], { env: B.env, stdio: ['ignore', 'pipe', 'inherit'] });
  let o = ''; ask.stdout.on('data', d => { o += d; });
  const id = await until(() => /^sent (\w{12}) to/m.exec(o)?.[1], 'sent'), meta = () => JSON.parse(fs.readFileSync(path.join(A.inbox, id, 'meta.json'), 'utf8'));
  await until(() => fs.existsSync(path.join(A.inbox, id, 'meta.json')), 'arrives');
  const r = A.cli(['inbox', 'drop', id]);
  assert.deepEqual([r.status, r.stderr], [0, '']);
  assert.match(r.stdout, new RegExp(`^closed ${id}; Ben B was not told: the modularOS on that Mac is older`, 'm'));
  await sleep(900);
  assert.equal(fs.readFileSync(path.join(A.data, 'listener.log'), 'utf8').split(`status closed ${id}`).length, 2, 'one try');
  assert.deepEqual([meta().state, meta().statusPending, item(B, id).state], ['declined', false, 'delivered']);
  assert.equal(A.cli(['inbox']).stdout.includes(id), false);
  ask.kill();
});
