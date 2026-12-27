// /delegate on the target: what comes in, what runs, what goes back. claude is a script that writes a planned stream
// (helpers/fake-model.mjs), so nothing is paid for. Own HOME; the listener on loopback, port 47965;
// the trial of the room takes whichever port is free, as for a person: a fixed one could belong to another program just then.
import { test, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { CLAUDE } from './helpers/fake-model.mjs';

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-work-'))), TS = path.join(ROOT, 'tailscale.json'), PORT = 47965;
const MINI = { ip: '127.0.0.1', id: 'nMini', login: 'ann@x', name: 'Ann A', device: "Ann's Mac mini" };
const LAP = { ip: '127.0.0.2', id: 'nLap', login: 'ann@x', name: 'Ann A', device: 'ann-laptop' }, TWIN = { ...LAP, id: 'nTwin' }, OTHER = { ...LAP, id: 'nOld', device: 'old-mac' };
const BEN = { ...LAP, id: 'nBen', login: 'ben@x', name: 'Ben B', device: 'ben' }, SRV = { ...LAP, id: 'nSrv', tags: ['tag:x'] };
const net = (caller, o = {}) => fs.writeFileSync(TS, JSON.stringify({ self: MINI, peers: [LAP, TWIN, OTHER, BEN, SRV], whois: caller ? { '127.0.0.1': caller } : {}, ...o }));
for (const k of Object.keys(process.env)) if (/^(CLAUDE|ANTHROPIC|MODULAROS)/.test(k)) delete process.env[k];
Object.assign(process.env, { HOME: path.join(ROOT, 'h0'), PATH: '/usr/bin:/bin', MODULAROS_ENGINE_FAKE_TAILSCALE: TS, MODULAROS_ENGINE_PORT: String(PORT),
  MODULAROS_ENGINE_HELPER: path.join(ROOT, 'no-helper'), MODULAROS_ENGINE_CLAUDE_APP: path.join(ROOT, 'no.app'), MODULAROS_ENGINE_NO_LAUNCHD: '1' });
net('nLap');
const { P } = await import('../src/paths.mjs');
const { io, readJson, writeJson, running } = await import('../src/util.mjs');
const { unmet } = await import('../src/lock.mjs');
const { workHello, workRequest, workStep, shareWork, allowCommand, dropWork, workCommand, works, delegateState } = await import('../src/work.mjs');

const sleep = ms => new Promise(r => setTimeout(r, ms)), ID = 'aaaaaaaaaaaa', HIDDEN = 'glaze-recipe-77';
const sha = b => crypto.createHash('sha256').update(b).digest('hex');
const put = (f, s, mode) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s, { mode }); return f; };
const H = (...a) => path.join(process.env.HOME, ...a), W = (...a) => H('modularos-work', ...a);
const logged = [], log = (...f) => logged.push(f.join(' '));
const starts = (cmd = 'run') => (fs.existsSync(H('runs.jsonl')) ? fs.readFileSync(H('runs.jsonl'), 'utf8').trim().split('\n').map(l => JSON.parse(l)).filter(r => r.cmd === cmd) : []);
const plan = (runs, more) => put(H('plan.json'), JSON.stringify({ runs, ...more }));
const READY = { answer: { ready: true, whole: false, files: [], hosts: [], other: [] } }, NEEDS = { answer: { ready: false, whole: false, files: [{ path: 'b.txt', why: 'it is\nused' }], hosts: [{ host: 'registry.npmjs.org', why: 'packages' }, { host: '10.0.0.1', why: 'no' }], other: ['docker'] } };
let n = 0, said = '';
io.write = s => { said += s; };

function part(files, more = {}) {
  const d = fs.mkdtempSync(path.join(ROOT, 'part-')), all = { 'order.json': JSON.stringify({ v: 1, part: 1, text: 'Fire the kiln.', project: '/Users/anna/shop', model: 'claude-opus-5-6', hosts: [], files: {}, left: ['.env.old'], absent: [], ...more }), ...files };
  for (const [f, t] of Object.entries(all)) put(path.join(d, f), t);
  more.make?.(d);
  assert.equal(spawnSync('/usr/bin/tar', ['-czf', `${d}.tgz`, '-C', d, '.'], { env: { COPYFILE_DISABLE: '1' } }).status, 0);
  return fs.readFileSync(`${d}.tgz`);
}
const ONE = () => part({ 'chat.md': 'Person: the glaze is Ada\'s', 'rules.md': 'Be brief.', 'files/a.txt': 'plain\n', 'files/old.txt': 'old\n', 'files/.env': `KEY=${HIDDEN}\n`, 'files/node_modules/x/i.js': 'x', 'outside/Users/anna/notes.txt': 'notes', 'skills/kiln/SKILL.md': 'Fire it.' });
const ask = (node, q, method = 'GET', body) => workRequest(node, q, method, body?.length ?? NaN, async function* () { yield body; });
const send = (body, { id = ID, p = '1', node = LAP, sum = sha(body) } = {}) => ask(node, { id, part: p, sum }, 'POST', body);
const state = async (id = ID, node = LAP) => (await ask(node, { id })).json;
const step = () => workStep(log);
// Ticks like the listener's, until the state is one of these.
async function until(states, { id = ID, ms = 15000 } = {}) {
  for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) { await step(); const s = await state(id); if ([states].flat().includes(s?.state)) return s; }
  assert.fail(`never ${states}: ${JSON.stringify(await state(id))} ${logged.join('; ')} ${JSON.stringify(readJson(W(id, 'state.json'), null))}`);
}
async function result(id = ID) {
  const r = await ask(LAP, { id, get: 'result' });
  assert.equal(r.status, 200);
  const s = await state(id), d = fs.mkdtempSync(path.join(ROOT, 'result-'));
  assert.deepEqual([r.size, sha(fs.readFileSync(r.file))], [s.size, s.sum]);
  assert.equal(spawnSync('/usr/bin/tar', ['-xzf', r.file, '-C', d]).status, 0);
  return { d, j: readJson(path.join(d, 'result.json')), report: fs.readFileSync(path.join(d, 'report.md'), 'utf8'), names: spawnSync('/usr/bin/tar', ['-tzf', r.file], { encoding: 'utf8' }).stdout.trim().split('\n').sort() };
}
const find = word => spawnSync('/usr/bin/grep', ['-rl', word, W(), H('.claude', 'projects')], { encoding: 'utf8' }).stdout;
const at = ms => { process.env.MODULAROS_TEST_NOW = new Date(Date.now() + ms).toISOString(); };
const mine = () => running(ROOT).filter(l => l.includes('settings.json') && !l.includes('grep')), stopAll = () => { for (const l of mine()) try { process.kill(parseInt(l, 10), 'SIGKILL'); } catch {} };
const MIN = 60e3, HOUR = 60 * MIN;

beforeEach(async () => {
  stopAll();
  delete process.env.MODULAROS_TEST_NOW;
  process.env.HOME = path.join(ROOT, `h${++n}`); logged.length = 0; said = '';
  put(H('.local', 'bin', 'claude'), CLAUDE, 0o755);
  plan([READY, {}]);
  writeJson(P.workAllow, { nLap: { login: 'ann@x', device: 'ann-laptop', at: '2026-12-23T10:00:00.000Z' }, nOld: { login: 'ann@x', device: 'old-mac', at: '2026-12-23T10:00:00.000Z' } });
  writeJson(P.workReady, { at: 'x' });
  net('nLap');
});
after(() => { stopAll(); fs.rmSync(ROOT, { recursive: true, force: true }); });

test('a device that is not allowed gets 403 and leaves nothing: another account, another number of the same account and name, no whois, a tag', async () => {
  const { tick, stop } = await import('../src/listener.mjs');
  const body = ONE(), hit = (method, p) => new Promise((done, no) => {
    const req = http.request({ host: '127.0.0.1', port: PORT, method, path: p, agent: false, headers: method === 'POST' && !p.includes('do=') ? { 'content-length': body.length, expect: '100-continue' } : {} }, res => { let s = ''; res.on('data', c => { s += c; }).on('end', () => done({ code: res.statusCode, s })); });
    req.on('error', no).on('continue', () => done({ code: 100 }));
    if (!(method === 'POST' && !p.includes('do='))) req.end(); else req.flushHeaders();
  });
  await tick();
  try {
    for (const who of ['nBen', 'nTwin', null, 'nSrv']) {
      net(who);
      for (const [m, q] of [['POST', `part=1&sum=${sha(body)}`], ['GET', ''], ['GET', 'get=result'], ['POST', 'do=stop'], ['POST', 'do=got']]) assert.deepEqual(await hit(m, `/v1/work?id=${ID}&${q}`), { code: 403, s: '' }, `${who} ${m} ${q}`);
      const h = await hit('GET', '/v1/hello');
      assert.ok(h.code === 403 || !('work' in JSON.parse(h.s)), who);
    }
    assert.ok(!fs.existsSync(W()));
    assert.deepEqual(starts('lock'), []);
    net('nLap');
    assert.equal(JSON.parse((await hit('GET', '/v1/hello')).s).work, 'private');
    assert.equal((await hit('POST', `/v1/work?id=${'f'.repeat(12)}&part=1&sum=${sha(body)}`)).code, 100, 'an allowed one may begin');
  } finally { await stop(); }
  assert.equal(workHello({ ...LAP, login: 'ben@x' }), undefined, 'a number that went to another account');
  for (const x of [undefined, null, {}, { id: 'constructor' }]) assert.equal(workHello(x), undefined);
});

test('from the parts to the result: a look, the work, what changed; then only the state stays', async () => {
  plan([READY, { say: 'Fired. Not verified: the colour.', files: { 'a.txt': 'changed\n', 'new.sh': '#!/bin/sh\n', 'dir/deep.txt': 'deep', 'old.txt': null, 'node_modules/y.js': 'y', '.git/config': 'x', 'outside/Users/anna/notes.txt': 'more notes' }, sh: 'chmod +x new.sh' }]);
  assert.equal((await send(ONE())).status, 200);
  assert.deepEqual(await state(), { state: 'checking', reason: undefined, until: undefined, need: undefined, size: undefined, sum: undefined });
  for (const f of ['files/a.txt', 'files/outside/Users/anna/notes.txt', 'person/skills/kiln/SKILL.md', 'rules.md', 'sums.json']) assert.ok(fs.existsSync(W(ID, f)), f);
  assert.equal(fs.statSync(W(ID)).mode & 0o777, 0o700);
  assert.equal((await ask(LAP, { id: ID, do: 'got' }, 'POST')).status, 409);
  assert.equal((await ask(LAP, { id: ID, get: 'result' })).status, 404);
  const s = await until('done');
  assert.ok(s.size > 0);
  const [look, work] = starts();
  assert.match(look.prompt, /^You will finish this work alone[\s\S]*Programs here: [\s\S]*git[\s\S]*\.env\.old[\s\S]*Fire the kiln\.[\s\S]*the glaze is Ada's/);
  assert.match(work.prompt, /^Do the work now\.[\s\S]*`\/Users\/anna\/shop`[\s\S]*The network is closed\. /);
  assert.deepEqual([look.args.includes('--session-id'), work.args[work.args.indexOf('--resume') + 1]], [true, look.args[look.args.indexOf('--session-id') + 1]], 'one conversation');
  assert.deepEqual([look.args[look.args.indexOf('--tools') + 1], work.args[work.args.indexOf('--model') + 1], work.cwd], ['Read,Glob,Grep', 'claude-opus-5-6', W(ID, 'files')]);
  assert.equal(work.env.CLAUDE_CODE_TMPDIR, W(ID, 'tmp'));
  assert.ok(!Object.keys(work.env).some(k => /KEY|TOKEN|MODULAROS/.test(k)), 'no key goes along');
  assert.equal(starts('lock').length, 2, 'the room is looked at before each start');
  const { d, j, report, names } = await result();
  assert.equal(report, 'Fired. Not verified: the colour.');
  assert.deepEqual({ ...j, files: j.files.sort((a, b) => a.path.localeCompare(b.path)) }, { v: 1, state: 'done', files: [
    { path: 'a.txt', change: 'changed', sum: sha('changed\n') }, { path: 'dir/deep.txt', change: 'new', sum: sha('deep') }, { path: 'new.sh', change: 'new', sum: sha('#!/bin/sh\n'), exec: true },
    { path: 'old.txt', change: 'removed' }, { path: 'outside/Users/anna/notes.txt', change: 'changed', sum: sha('more notes') }], apps: [], left: [] });
  assert.deepEqual(names, ['files/a.txt', 'files/dir/deep.txt', 'files/new.sh', 'files/outside/Users/anna/notes.txt', 'report.md', 'result.json'], 'only what changed');
  assert.equal(fs.readFileSync(path.join(d, 'files', 'a.txt'), 'utf8'), 'changed\n');
  assert.deepEqual(fs.readdirSync(W(ID)).sort(), ['result.tgz', 'state.json']);
  assert.equal(starts('purge').length, 1);
  assert.equal(find(HIDDEN), '');
  for (let i = 0; i < 2; i++) assert.equal((await ask(LAP, { id: ID, do: 'got' }, 'POST')).status, 200);
  assert.deepEqual(fs.readdirSync(W(ID)), ['state.json']);
  assert.equal((await state()).state, 'taken');
  assert.equal((await ask(LAP, { id: ID, get: 'result' })).status, 404);
  at(29 * 24 * HOUR); await step(); assert.ok(fs.existsSync(W(ID)));
  at(31 * 24 * HOUR); await step(); assert.ok(!fs.existsSync(W(ID)));
  assert.ok(!logged.join().includes('kiln'), 'the log has no text');
});

test('the same part twice, one after the other, at once, after the end and after got: one work; other content: 409', async () => {
  plan([READY, { hang: true }]);
  const one = ONE(), two = part({ 'files/a.txt': 'x' });
  assert.deepEqual((await Promise.all([send(one), send(one), send(one)])).map(r => r.status).sort(), [200, 429, 429], 'it is just coming');
  assert.equal((await send(one)).status, 200);
  assert.equal((await send(two)).status, 409);
  await Promise.all([step(), step(), step()]);
  await until('working');
  assert.equal((await send(one)).status, 200);
  for (let i = 0; i < 5; i++) await step();
  assert.equal(starts().length, 2, 'the look and the work, once each');
  await ask(LAP, { id: ID, do: 'stop' }, 'POST');
  await until('stopped');
  assert.equal((await send(one)).status, 200);
  await ask(LAP, { id: ID, do: 'got' }, 'POST');
  assert.equal((await send(one)).status, 200);
  assert.equal((await send(two)).status, 409);
  await step();
  assert.deepEqual([(await state()).state, starts().length], ['taken', 2]);
});

test('what does not fit is refused and leaves nothing: broken off, another sum, no archive, no order, an address that is none', async () => {
  const one = ONE();
  await assert.rejects(workRequest(LAP, { id: ID, part: '1', sum: sha(one) }, 'POST', one.length, async function* () { yield one.subarray(0, one.length / 2); throw new Error('gone'); }));
  assert.deepEqual(fs.readdirSync(W()), []);
  assert.equal((await send(one, { sum: sha('x') })).status, 422);
  await assert.rejects(send(Buffer.from('not an archive')));
  assert.equal((await send(part({ 'order.json': '{"v":' }))).status, 400);
  for (const h of ['*.x.com', '10.0.0.1', 'localhost', 'a.com:443', 'a.com/x', '']) assert.equal((await send(part({}, { hosts: [h] }))).status, 400, h);
  for (const q of [{ id: '../x', part: '1', sum: sha(one) }, { id: ID, part: '3', sum: sha(one) }, { id: ID, part: '1', sum: 'x' }]) assert.equal((await ask(LAP, q, 'POST', one)).status, 400);
  assert.equal((await workRequest(LAP, { id: ID, part: '1', sum: sha(one) }, 'POST', 1e15, () => assert.fail('read'))).status, 507);
  assert.equal((await send(one, { p: '2' })).status, 404);
  // still on its way: not "no such work", or the laptop would call it not sent while it begins here
  let go; const slow = workRequest(LAP, { id: ID, part: '1', sum: sha('x') }, 'POST', one.length, async function* () { yield one; await new Promise(r => { go = r; }); });
  await sleep(50);
  assert.equal((await ask(LAP, { id: ID })).status, 429);
  go();
  assert.equal((await slow).status, 422);
  assert.deepEqual([(await ask(LAP, { id: ID })).status, (await ask(LAP, { id: ID, do: 'stop' }, 'POST')).status], [404, 404]);
  assert.deepEqual(fs.readdirSync(W()), []);
});

test('three works run at once, a fourth waits its turn', async () => {
  plan([{ hang: true }]);
  const ids = ['1', '2', '3', '4'].map(c => c.repeat(12)), one = ONE();
  for (const id of ids.slice(0, 3)) assert.equal((await send(one, { id })).status, 200);
  assert.equal((await send(one, { id: ids[3] })).status, 429);
  await ask(LAP, { id: ids[0], do: 'stop' }, 'POST');
  await until('stopped', { id: ids[0] });
  assert.equal((await send(one, { id: ids[3] })).status, 200);
});

test('needs: what is missing, one more part, then it always begins; a day without a word ends it', async () => {
  plan([NEEDS, {}]);
  await send(ONE());
  const s = await until('needs');
  assert.deepEqual(s.need, { whole: false, files: [{ path: 'b.txt', why: 'it is used' }], hosts: [{ host: 'registry.npmjs.org', why: 'packages' }], other: ['docker'] });
  const two = part({ 'files/b.txt': 'glue', 'files/a.txt': 'newer\n' }, { part: 2, text: 'No docker, go on.', hosts: ['registry.npmjs.org'], left: [], absent: ['c.txt'] });
  assert.equal((await send(two, { p: '2', node: OTHER })).status, 404);
  assert.equal((await send(two, { p: '2' })).status, 200);
  assert.equal((await send(two, { p: '2' })).status, 200);
  assert.equal((await send(ONE(), { p: '2' })).status, 409);
  await until('done');
  const work = starts()[1];
  assert.match(work.prompt, /except: registry\.npmjs\.org\.[\s\S]*c\.txt[\s\S]*No docker, go on\.$/);
  assert.deepEqual((await result()).j.files, [], 'part 2 is the beginning, not a change');
  // The work itself had the address, the look before it not.
  plan([NEEDS]);
  await send(ONE(), { id: 'b'.repeat(12) });
  await until('needs', { id: 'b'.repeat(12) });
  at(25 * HOUR);
  assert.deepEqual(await until('failed', { id: 'b'.repeat(12) }).then(x => [x.reason, x.size]), ['no-reply', undefined]);
  assert.equal(find(HIDDEN), '');
  assert.equal((await ask(LAP, { id: 'b'.repeat(12), get: 'result' })).status, 404);
});

test('"working" only after the model itself spoke; every reason has its word', async () => {
  const soon = Math.floor(Date.now() / 1000) + 3600, cases = [
    [{ limit: soon }, 'limit'], [{ error: { api_error: 'usage_limit_reached' } }, 'limit'], [{ error: { api_error: 'no_credential' } }, 'sign-in'], [{ error: { api_error: 'token_revoked', api_error_status: 403 } }, 'sign-in'],
    [{ error: { api_error_status: 401 } }, 'sign-in'], [{ error: {}, say: 'Failed to authenticate: OAuth session expired and could not be refreshed' }, 'sign-in'], [{ words: "error: unknown option '--restricted'" }, 'old-client']];
  for (const [i, [p, reason]] of cases.entries()) {
    const id = String(i).repeat(12);
    plan([p]); fs.rmSync(H('runs.jsonl'), { force: true });
    await send(ONE(), { id });
    const s = await until('failed', { id });
    assert.deepEqual([s.reason, s.size], [reason, undefined], JSON.stringify(p));
    if (p.limit) assert.equal(s.until, new Date(soon * 1000).toISOString());
    // The same in the work.
    if (reason === 'limit') continue;
    plan([READY, p]); fs.rmSync(H('runs.jsonl'), { force: true });
    await send(ONE(), { id: `f${id.slice(1)}` });
    const w = await until('failed', { id: `f${id.slice(1)}` });
    assert.equal(w.reason, reason); assert.ok(w.size, 'an end of the work has a result');
  }
  assert.ok(!logged.some(l => l.endsWith(' working')));
  assert.equal(find(HIDDEN), '');
  for (const [more, reason] of [[{ version: '2.1.355' }, 'old-client'], [{ lock: false }, 'lock']]) {
    plan([READY], more); fs.rmSync(H('runs.jsonl'), { force: true });
    await send(ONE(), { id: 'e'.repeat(12) });
    assert.equal((await until('failed', { id: 'e'.repeat(12) })).reason, reason);
    assert.deepEqual(starts(), [], 'nothing ran');
    fs.rmSync(W('e'.repeat(12)), { recursive: true });
  }
});

test('a limit in the work: it waits until the hour that was named, a week too, and goes on in the same conversation; without an hour a day at most', async () => {
  const soon = Math.floor(Date.now() / 1000) + 2 * 3600;
  plan([READY, { limit: soon, files: { 'half.txt': 'half' } }, { files: { 'half.txt': 'whole' } }]);
  await send(ONE());
  assert.deepEqual(await until('waiting'), { state: 'waiting', reason: 'limit', until: new Date(soon * 1000).toISOString(), need: undefined, size: undefined, sum: undefined });
  at(HOUR); await step(); assert.equal((await state()).state, 'waiting'); assert.equal(starts().length, 2);
  at(2 * HOUR + MIN);
  await until('done');
  assert.match(starts()[2].prompt, /^You were cut off\./);
  assert.ok(starts()[2].args.includes('--resume'));
  assert.deepEqual((await result()).j.files.map(f => f.path), ['half.txt']);
  delete process.env.MODULAROS_TEST_NOW;
  // Three days: what the laptop was told holds. The Mac was off when the hour came, and past the day as well: it still tries.
  const id = 'b'.repeat(12), c = 'c'.repeat(12);
  plan([READY, { limit: soon + 3 * 86400 }, {}]); fs.rmSync(H('runs.jsonl'));
  await send(ONE(), { id });
  await until('waiting', { id });
  at(25 * HOUR); await step(); assert.deepEqual([(await state(id)).state, starts().length], ['waiting', 2]);
  at(5 * 24 * HOUR);
  await until('done', { id });
  delete process.env.MODULAROS_TEST_NOW;
  plan([READY, { error: { api_error: 'usage_limit_reached' } }]); fs.rmSync(H('runs.jsonl'));
  await send(ONE(), { id: c });
  assert.equal((await until('waiting', { id: c })).until, undefined, 'nobody said when');
  at(31 * MIN); for (const end = Date.now() + 10e3; starts().length < 3 || mine().length;) { assert.ok(Date.now() < end); await step(); await sleep(20); }
  assert.equal((await until('waiting', { id: c })).reason, 'limit');
  at(26 * HOUR);
  assert.deepEqual(await until('failed', { id: c }).then(s => [s.reason, s.size > 0]), ['limit', true]);
});

test('no internet there: in the work it waits and goes on by itself, for a day; in the look it says so at once', async () => {
  const off = { error: { api_error: 'connection_failed' } };
  plan([READY, off, off, off, off, off, {}]);
  await send(ONE());
  for (let i = 1; i <= 5; i++) {
    for (const end = Date.now() + 10e3; starts().length < i + 1 || mine().length;) { assert.ok(Date.now() < end); await step(); await sleep(20); }
    assert.equal((await until('waiting')).reason, 'offline');
    at(i * 6 * MIN);
  }
  await until('done');
  delete process.env.MODULAROS_TEST_NOW;
  plan([READY, off]); fs.rmSync(H('runs.jsonl'));
  await send(ONE(), { id: 'b'.repeat(12) });
  await until('waiting', { id: 'b'.repeat(12) });
  at(25 * HOUR);
  assert.equal((await until('failed', { id: 'b'.repeat(12) })).reason, 'offline');
  plan([off]); fs.rmSync(H('runs.jsonl'));
  await send(ONE(), { id: 'c'.repeat(12) });
  assert.equal((await until('failed', { id: 'c'.repeat(12) })).reason, 'offline');
});

test('busy: three more tries, a minute apart', async () => {
  plan([{ error: { api_error_status: 529 } }]);
  await send(ONE());
  for (let i = 1; i <= 4; i++) {
    for (const end = Date.now() + 10e3; starts().length < i || mine().length;) { assert.ok(Date.now() < end); await step(); await sleep(20); }
    await step(); await step();
    assert.equal(starts().length, i);
    at(i * 61e3);
  }
  assert.equal((await until('failed')).reason, 'busy');
});

test('an agent that was cut off goes on, five times at most; with an open address never', async () => {
  plan([{ cut: true }, READY, { cut: true, files: { 'half.txt': 'half' } }, { say: 'Done.' }]);
  await send(ONE());
  await until('done');
  assert.equal(starts().length, 4);
  assert.deepEqual([(await result()).report, (await result()).j.files.map(f => f.path)], ['Done.', ['half.txt']]);
  plan([READY, { cut: true, say: 'Halfway.' }]); fs.rmSync(H('runs.jsonl'));
  await send(ONE(), { id: 'b'.repeat(12) });
  assert.equal((await until('failed', { id: 'b'.repeat(12), ms: 40000 })).reason, 'cut-off');
  assert.equal(starts().length, 1 + 6);
  assert.equal((await result('b'.repeat(12))).report, 'Halfway.');
  fs.rmSync(H('runs.jsonl'));
  await send(part({}, { hosts: ['api.example.com'] }), { id: 'c'.repeat(12) });
  assert.equal((await until('failed', { id: 'c'.repeat(12) })).reason, 'cut-off');
  assert.equal(starts().length, 2);
});

test('too long: ten minutes to look, six hours to work; stop at once; nothing of it stays', async () => {
  plan([{ hang: true }]);
  await send(ONE());
  for (const end = Date.now() + 10e3; !starts().length;) { assert.ok(Date.now() < end); await step(); await sleep(20); }
  const worked = (id, ms) => writeJson(W(id, 'state.json'), { ...readJson(W(id, 'state.json')), used: ms });
  worked(ID, 9 * MIN); await step(); assert.equal((await state()).state, 'checking');
  worked(ID, 10 * MIN); at(30e3); assert.equal((await until('failed')).reason, 'time');
  delete process.env.MODULAROS_TEST_NOW;
  for (const [id, end, reason] of [['b'.repeat(12), 'failed', 'time'], ['c'.repeat(12), 'stopped', undefined]]) {
    plan([READY, { hang: true, files: { 'half.txt': 'half', 'k.txt': HIDDEN }, sh: `mkdir -p ../tmp/go; echo ${HIDDEN} > ../tmp/go/x; chmod 500 ../tmp/go; mkdir shut; echo x > shut/y; chmod 0 shut` }]); fs.rmSync(H('runs.jsonl'));
    await send(ONE(), { id });
    await until('working', { id });
    assert.notEqual(find(HIDDEN), '');
    at(7 * HOUR); await step(); assert.equal((await state(id)).state, 'working', 'a Mac that slept has not worked');
    delete process.env.MODULAROS_TEST_NOW; writeJson(W(id, 'state.json'), { ...readJson(W(id, 'state.json')), seen: new Date().toISOString() });
    if (reason) { worked(id, 6 * HOUR); at(MIN); } else assert.equal((await ask(LAP, { id, do: 'stop' }, 'POST')).status, 200);
    const s = await until(end, { id });
    assert.equal(s.reason, reason);
    assert.equal((await ask(LAP, { id, do: 'stop' }, 'POST')).status, 200);
    assert.equal((await state(id)).state, end, 'stop after the end changes nothing');
    assert.deepEqual((await result(id)).j.files.map(f => f.path).sort(), ['half.txt', 'k.txt', 'shut/y']);
    assert.equal(find(HIDDEN), '', 'only inside the packed result');
    assert.deepEqual(mine(), []);
    delete process.env.MODULAROS_TEST_NOW;
  }
});

test('off for a night in the middle of the work: it goes on, the time that passed is not held against it', async () => {
  plan([READY, { hang: true }, { say: 'Done.', sh: 'sleep 1' }]);
  await send(ONE());
  await until('working');
  stopAll(); at(9 * HOUR);
  await until('done');
  assert.equal((await result()).report, 'Done.');
});

const MACONLY = { skip: process.platform !== 'darwin' && 'only a Mac' };
test('what the agent locks against deleting goes at the end all the same, and comes back in the result', MACONLY, async () => {
  const sh = `mkdir -p in/deep; echo ${HIDDEN} > in/deep/x; ln -s nowhere l; chflags uchg .env; chmod +a 'everyone deny delete,writeattr' a.txt; chmod -h +a 'everyone deny delete' l; chmod 0 in/deep/x; chflags uchg in/deep/x; chmod +a 'everyone deny list,search,delete_child' in/deep; chflags uchg in/deep; chmod 0 in; chflags uchg in; chflags uchg .`;
  plan([READY, { hang: true, sh }]);
  for (const [id, end] of [['a', 'stop'], ['b', 'remove'], ['c', 'drop']].map(([c, e]) => [c.repeat(12), e])) {
    fs.rmSync(H('runs.jsonl'), { force: true });
    await send(ONE(), { id });
    await until('working', { id });
    for (const till = Date.now() + 5000; spawnSync('/bin/ls', ['-ldO', W(id, 'files')], { encoding: 'utf8' }).stdout.split(/\s+/)[4] !== 'uchg';) { assert.ok(Date.now() < till, 'locked'); await sleep(20); }
    if (end === 'stop') { await ask(LAP, { id, do: 'stop' }, 'POST'); await until('stopped', { id }); assert.deepEqual((await result(id)).j.files.map(f => f.path), ['in/deep/x']); assert.deepEqual(fs.readdirSync(W(id)).sort(), ['result.tgz', 'state.json']); }
    else if (end === 'remove') { const all = readJson(P.workAllow); writeJson(P.workAllow, {}); await step(); writeJson(P.workAllow, all); assert.ok(!fs.existsSync(W(id))); } else { dropWork(); assert.ok(!fs.existsSync(W())); return; }
    assert.equal(find(HIDDEN), '');
  }
});

test('what the agent started and let go of does not outlive the work, nor does it take a program of the person along', MACONLY, async () => {
  const room = W(ID), rules = `(version 1)(allow default)(deny file-read* (subpath "${room}"))(allow file-read* (subpath "${room}/files"))(deny file-write*)(allow file-write* (subpath "${room}/files"))`;
  const mark = `mosc-stray-${process.pid}`, there = m => running(m).filter(l => !l.includes('sandbox-exec')).length;
  put(H('stray.sh'), `/usr/bin/perl -MPOSIX -e 'fork and exit; POSIX::setsid(); fork and exit; chdir "/"; sleep 60' ${mark}\n(cd /; exec /usr/bin/perl -e 'sleep 60' ${mark}) &\n`);
  plan([READY, { hang: true, sh: `sandbox-exec -p '${rules}' /bin/sh -s < '${H('stray.sh')}'` }]);
  const other = spawn('/usr/bin/perl', ['-e', 'sleep 60', `mine-${mark}`], { cwd: ROOT, stdio: 'ignore' });
  const box = spawn('/usr/bin/sandbox-exec', ['-p', rules.replaceAll(room, H('elsewhere')), '/usr/bin/perl', '-e', 'sleep 60', `box-${mark}`], { stdio: 'ignore' });
  try {
    await send(ONE());
    await until('working');
    for (const end = Date.now() + 5000; there(` ${mark}`) < 2;) { assert.ok(Date.now() < end, 'both run'); await sleep(20); }
    await ask(LAP, { id: ID, do: 'stop' }, 'POST');
    await until('stopped');
    await sleep(50);
    assert.deepEqual([there(` ${mark}`), there(`mine-${mark}`), there(`box-${mark}`)], [0, 1, 1]);
  } finally { other.kill('SIGKILL'); box.kill('SIGKILL'); for (const l of running(mark)) try { process.kill(parseInt(l, 10), 'SIGKILL'); } catch {} }
});

test('a full disk: the laptop hears it, finished work is not thrown away, and it goes on once there is room', MACONLY, async () => {
  const image = path.join(ROOT, 'small.sparseimage'), disk = path.join(ROOT, 'small'), hd = (...a) => assert.equal(spawnSync('/usr/bin/hdiutil', a, { stdio: 'ignore' }).status, 0, a[0]);
  const real = fs.statfsSync, fill = () => { const fd = fs.openSync(path.join(disk, 'fill'), 'a'); for (const n of [1e6, 1e4, 512]) try { for (;;) fs.writeSync(fd, crypto.randomBytes(n)); } catch {} fs.closeSync(fd); };
  fs.mkdirSync(disk);
  hd('create', '-size', '60m', '-type', 'SPARSE', '-fs', 'APFS', '-volname', 'mosc', image);
  hd('attach', image, '-nobrowse', '-noautoopen', '-mountpoint', disk);
  try {
    fs.mkdirSync(path.join(disk, 'work')); fs.mkdirSync(H(), { recursive: true }); fs.symlinkSync(path.join(disk, 'work'), W());
    const roomy = async (...a) => { fs.statfsSync = () => ({ bavail: 1e8, bsize: 1e3 }); try { return await send(...a); } finally { fs.statfsSync = real; } };
    // It made more than can be packed beside it.
    plan([READY, { say: 'Fired.', sh: 'head -c 34000000 /dev/urandom > big.bin; mkdir node_modules 2>/dev/null; head -c 9000000 /dev/urandom > node_modules/junk' }]);
    assert.equal((await roomy(ONE())).status, 200);
    const s = await until(['waiting', 'done']);
    assert.deepEqual([s.state, s.reason], ['waiting', 'disk'], JSON.stringify(s));
    assert.equal(find(HIDDEN), '', 'the passwords do not wait along');
    assert.ok(!fs.existsSync(W(ID, 'out', 'files', 'node_modules')) && fs.existsSync(W(ID, 'out', 'files', 'big.bin')));
    fs.statfsSync = () => ({ bavail: 0, bsize: 1 });
    at(29 * 24 * HOUR); await step(); assert.equal((await state()).state, 'waiting');
    fs.statfsSync = real;
    hd('detach', disk, '-force'); hd('resize', '-size', '200m', image); hd('attach', image, '-nobrowse', '-noautoopen', '-mountpoint', disk);
    at(29 * 24 * HOUR + 10 * MIN);
    await until('done');
    const { j, report } = await result();
    assert.deepEqual([report, j.files.map(f => f.path)], ['Fired.', ['big.bin']]);
    // Full while the agent works: it dies, and not even its state can be written.
    delete process.env.MODULAROS_TEST_NOW;
    const id = 'b'.repeat(12);
    plan([READY, { hang: true }, { say: 'Went on.' }]); fs.rmSync(H('runs.jsonl'));
    await roomy(ONE(), { id });
    await until('working', { id });
    fill(); stopAll();
    assert.deepEqual(await until('waiting', { id }).then(x => x.reason), 'disk');
    await sleep(100); await step();
    assert.equal(starts().length, 2, 'it does not start on a full disk');
    fs.rmSync(path.join(disk, 'fill'));
    // Given back, or its time came: the room cannot be tried out either, and that is no reason to give the work up.
    writeJson(W(id, 'state.json'), { ...readJson(W(id, 'state.json')), reason: undefined, next: undefined });
    fs.statfsSync = () => ({ bavail: 0, bsize: 1 }); plan([READY, { hang: true }, { say: 'Went on.' }], { lock: false });
    await step();
    assert.deepEqual(await state(id).then(x => [x.state, x.reason]), ['waiting', 'disk']);
    plan([READY, { hang: true }, { say: 'Went on.' }]);
    fs.statfsSync = () => ({ bavail: 1e8, bsize: 1e3 });
    at(6 * MIN);
    await until('done', { id });
    assert.equal((await result(id)).report, 'Went on.');
  } finally { fs.statfsSync = real; delete process.env.MODULAROS_TEST_NOW; spawnSync('/usr/bin/hdiutil', ['detach', disk, '-force'], { stdio: 'ignore' }); }
});

test('the last words find room: a file kept for them goes first', async () => {
  plan([READY, { hang: true }]);
  await send(ONE());
  await until('working');
  const kept = path.join(P.delegate, 'spare'), real = fs.writeFileSync;
  assert.ok(fs.statSync(kept).blocks * 512 >= 2e7);
  fs.writeFileSync = (f, ...a) => { if (String(f).includes('state.json') && fs.existsSync(kept)) throw Object.assign(new Error('full'), { code: 'ENOSPC' }); return real(f, ...a); };
  try { assert.equal((await ask(LAP, { id: ID, do: 'stop' }, 'POST')).status, 200); } finally { fs.writeFileSync = real; }
  assert.ok(!fs.existsSync(kept));
  await until('stopped');
});

test('a folder of the person that has the same name stays as it is, through the start, a piece of work and the uninstall', async () => {
  const theirs = ['thesis/ch1.md', '.git/HEAD', '.notes', '.trial.txt', 'abc'];
  for (const f of theirs) put(W(f), 'mine');
  put(W('.aaaaaaaaaaaa.part'), 'half');
  const fresh = spawnSync(process.execPath, ['-e', `import(${JSON.stringify(new URL('../src/work.mjs', import.meta.url).href)}).then(m => m.workStep(() => {}))`], { env: process.env });
  assert.equal(fresh.status, 0);
  assert.ok(!fs.existsSync(W('.aaaaaaaaaaaa.part')), 'only our own leftovers');
  await send(ONE());
  await until('done');
  dropWork();
  for (const f of theirs) assert.equal(fs.readFileSync(W(f), 'utf8'), 'mine', f);
  assert.ok(!fs.existsSync(W(ID)));
});

test('links lead nowhere, neither in a part nor in the result; an app comes back whole with its own links', async () => {
  put(H('private.txt'), HIDDEN);
  const evil = part({}, { make: d => { fs.mkdirSync(path.join(d, 'files')); fs.symlinkSync(H('.ssh'), path.join(d, 'files', 'keys')); put(path.join(d, 'person', 'x'), 'x'); put(path.join(d, 'state.json'), '{"node":"nBen"}'); } });
  const app = 'dist/Kiln.app/Contents';
  plan([NEEDS, { files: { [`${app}/MacOS/Kiln`]: 'program', [`${app}/Frameworks/F.framework/Versions/A/F`]: 'lib' }, sh: `ln -s ${H('private.txt')} soft; ln -s ${H()} home; ln -s A ${app}/Frameworks/F.framework/Versions/Current; ln -s Versions/Current/F ${app}/Frameworks/F.framework/F; ln -s ${H('private.txt')} ${app}/leak; ln -s ../../../.. ${app}/up; mkfifo pipe` }]);
  await send(evil);
  assert.ok(!fs.existsSync(W(ID, 'files', 'keys')) && !fs.existsSync(W(ID, 'person', 'x')));
  await until('needs');
  await send(part({ 'files/keys/authorized_keys': 'mine' }, { part: 2 }), { p: '2' });
  assert.ok(!fs.existsSync(H('.ssh')));
  await until('done');
  const { d, j, names } = await result(), f = path.join(d, 'files', app, 'Frameworks', 'F.framework');
  assert.deepEqual([j.files, j.apps], [[], ['dist/Kiln.app']]);
  assert.deepEqual(names.filter(x => !/^(result.json|report.md)$/.test(x)).map(x => x.slice(`files/${app}/`.length)), ['Frameworks/F.framework/F', 'Frameworks/F.framework/Versions/A/F', 'Frameworks/F.framework/Versions/Current', 'MacOS/Kiln']);
  assert.equal(fs.readFileSync(path.join(f, 'F'), 'utf8'), 'lib');
  assert.equal(fs.readlinkSync(path.join(f, 'Versions', 'Current')), 'A');
});

test('only the device that sent it sees, stops and takes a work; one that is no longer allowed loses its work', async () => {
  plan([READY, { hang: true }]);
  await send(ONE());
  await until('working');
  for (const [q, m] of [[{}, 'GET'], [{ get: 'result' }, 'GET'], [{ do: 'stop' }, 'POST'], [{ do: 'got' }, 'POST']]) assert.equal((await ask(OTHER, { id: ID, ...q }, m)).status, 404);
  assert.equal((await send(ONE(), { node: OTHER })).status, 409);
  await step();
  assert.equal((await state()).state, 'working');
  await allowCommand([]);
  assert.match(said, /nLap ann-laptop, since 2026-12-23\nnOld old-mac/);
  await allowCommand(['--remove', 'nLap']);
  assert.equal((await ask(LAP, { id: ID })).status, 403);
  await step();
  assert.ok(!fs.existsSync(W(ID)));
  assert.deepEqual(mine(), []);
  assert.equal(find(HIDDEN), '');
});

// The listener dies at any moment. A child does the steps and is killed; this process goes on in its place.
test('killed at any moment, the next one goes on: one agent, never two, and the end comes once', async () => {
  const CHILD = path.join(ROOT, 'steps.mjs');
  put(CHILD, `import { workStep } from ${JSON.stringify(new URL('../src/work.mjs', import.meta.url).href)}; for (;;) { await workStep(() => {}); await new Promise(r => setTimeout(r, 5)); }`);
  plan([{ ...READY, sh: 'sleep 0.1' }, { sh: 'sleep 0.3; echo x >> count.txt' }]);
  for (const [i, ms] of [60, 120, 180, 250, 320, 400, 500, 650, 800, 1000].entries()) {
    const id = String(i).repeat(12);
    fs.rmSync(H('runs.jsonl'), { force: true });
    await send(ONE(), { id });
    const c = spawn(process.execPath, [CHILD], { env: process.env, stdio: 'ignore' });
    await sleep(ms); c.kill('SIGKILL'); await new Promise(r => c.on('close', r));
    let most = 0;
    for (const end = Date.now() + 20e3; Date.now() < end; await sleep(20)) { await step(); most = Math.max(most, mine().filter(l => !l.includes('caffeinate') && l.includes('--output-format') && !l.includes('--no-session-persistence')).length); if ((await state(id)).state === 'done') break; }
    assert.equal((await state(id)).state, 'done', `after ${ms} ms: ${logged.join('; ')}`);
    assert.ok(most <= 1, 'one agent');
    assert.equal(starts().length, 2, `after ${ms} ms: ${starts().map(r => r.args.at(-2))}`);
    const { d } = await result(id);
    assert.equal(fs.readFileSync(path.join(d, 'files', 'count.txt'), 'utf8'), 'x\n');
  }
});

test('delegate allow: the number, the name and account behind it, and a trial by the listener', async () => {
  writeJson(P.workAllow, {}); fs.rmSync(P.workReady);
  writeJson(P.listenerState, { pid: process.pid });
  const timer = setInterval(step, 50);
  try {
    for (const [id, e] of [['nNobody', /no computer nNobody/], ['nBen', /ben does not belong to ann@x/], ['nSrv', /does not belong/]]) await assert.rejects(allowCommand([id]), e);
    assert.deepEqual(readJson(P.workAllow), {});
    await allowCommand(['nLap']);
    assert.match(said, /ann-laptop \(ann@x\) may send work to this computer\nReady\.\nOn your laptop: modularos delegate use nMini --name mini\n/);
    assert.deepEqual([starts('trial').length, starts('lock').length, workHello(LAP)], [1, 1, 'private']);
    assert.ok(!fs.existsSync(W('.trial')));
    for (const [device, name] of [["Łucja's MacBook Pro", 'lucja-s-macbook-pro'], ["Christopher's MacBook Pro 16-inch", 'christopher-s-macbook-pro-16-in'], ['書斎', 'mac']]) {
      net('nLap', { self: { ...MINI, device } }); said = ''; await allowCommand(['nLap']);
      assert.ok(said.includes(`use nMini --name ${name}\n`), said); assert.match(name, /^[a-z0-9][a-z0-9-]{0,30}$/);
    }
    net('nLap');
    for (const [more, e] of [[{ trial: { error: { api_error: 'no_credential' } } }, /Not ready: Claude Code here is signed out/], [{ version: '2.0.1' }, /too old/], [{ lock: false }, /cannot close the network/]]) { plan([], more); said = ''; await allowCommand(['nLap']); assert.match(said, e); }
    fs.rmSync(P.listenerState);
    await assert.rejects(allowCommand(['nLap']), /background process does not run/);
    for (const a of [['a', 'b'], ['--remove'], ['--x']]) await assert.rejects(allowCommand(a), /usage/);
  } finally { clearInterval(timer); }
});

// ---- somebody at the target takes a work over ----

const DAY = 24 * HOUR, app = (id = ID) => works().find(w => w.id === id), held = () => mine().filter(l => l.includes('--disable-slash-commands') && !l.includes('--no-session-persistence'));
const agents = () => mine().filter(l => l.includes('--output-format') && !l.includes('caffeinate') && !l.includes('--no-session-persistence'));
// A terminal of the person, as the app would open it.
const terminal = run => spawn(run.args[0], run.args.slice(1), { cwd: run.cwd, env: { HOME: process.env.HOME, ...run.env }, stdio: 'ignore', detached: true });
const gone = (c, ms = 5000) => Promise.race([new Promise(r => (c.exitCode !== null || c.signalCode ? r(true) : c.on('close', () => r(true)))), sleep(ms).then(() => false)]);
const soon = async (fn, what, ms = 8000) => { for (const end = Date.now() + ms; Date.now() < end; await sleep(20)) { const v = fn(); if (v) return v; } assert.fail(`never: ${what}`); };
async function taken(runs = [READY, { hang: true, say: 'I fire it.' }, { say: 'Fired by the agent.', files: { 'a.txt': 'agent\n' } }], more) {
  plan(runs, more);
  await send(part({ 'files/a.txt': 'plain\n', 'files/.env': `KEY=${HIDDEN}\n` }, { text: 'Goal: fire the <kiln>\nNext: nothing', ...more?.order }));
  await until('working');
  assert.deepEqual(workCommand('take', ID), { ok: true, held: 'asked' });
  await step();
}
const over = () => { assert.deepEqual(mine(), []); assert.deepEqual(fs.readdirSync(W(ID)).filter(f => f !== 'result.tgz'), ['state.json']); assert.equal(find(HIDDEN), ''); };

test('taken over, looked at in a terminal, given back: one writer at a time, the laptop sees "working"', async () => {
  plan([READY, { hang: true }, { say: 'Fired by the agent.', files: { 'a.txt': 'agent\n' } }]);
  await send(part({ 'files/a.txt': 'plain\n' }, { text: 'Goal: fire the <kiln>\nNext: nothing' }));
  assert.deepEqual(app(), { id: ID, session: null, title: 'fire the kiln', from: 'ann-laptop', state: 'checking', reason: null, until: null, held: null, open: false, at: app().at, wrote: app().wrote, said: null, sent: false });
  const { wrote } = app(); // when the person sent it: no word of the agent moves it
  assert.ok(Math.abs(Date.parse(wrote) - Date.now()) < 60e3);
  assert.deepEqual([workCommand('take', ID), workCommand('take', 'f'.repeat(12)), workCommand('take', '../x')].map(r => r.error), ['not-yet', 'gone', 'gone']);
  await until('working');
  const session = app().session, seen = await state();
  assert.match(session, /^[0-9a-f-]{36}$/);
  for (const a of ['finish', 'send']) assert.deepEqual(workCommand(a, ID), { ok: false, error: 'not-held' });
  assert.deepEqual(workCommand('run', ID), { ok: false, error: 'not-ready' });
  for (let i = 0; i < 2; i++) assert.deepEqual(workCommand('take', ID), { ok: true, held: 'asked' }, 'twice is once');
  assert.deepEqual([app().held, app().open], ['asked', false]);
  await step();
  assert.deepEqual([agents(), app().held, app().open, app().state, app().session], [[], 'ready', false, 'working', session]);
  assert.deepEqual(workCommand('take', ID), { ok: true, held: 'ready' }, 'a second click finds it ready');
  const { ok, run } = workCommand('run', ID);
  assert.deepEqual([ok, run.cwd, run.args.includes('-p'), run.args.includes('--add-dir'), run.args[run.args.indexOf('--resume') + 1]], [true, W(ID, 'files'), false, false, session]);
  assert.deepEqual(workCommand('run', ID), { ok: false, error: 'not-ready' }, 'it starts once');
  const t = terminal(run);
  await soon(() => app().open, 'open');
  at(DAY / 2);
  for (let i = 0; i < 3; i++) await step();
  assert.deepEqual([held().length, agents().length, await state()], [1, 0, seen], 'nothing touches it, and the laptop notices nothing');
  assert.deepEqual(workCommand('take', ID), { ok: true, held: 'ready' });
  for (let i = 0; i < 2; i++) assert.deepEqual(workCommand('finish', ID), { ok: true });
  assert.deepEqual(workCommand('send', ID), { ok: false, error: 'busy' }, 'the first word holds');
  await until('done');
  assert.ok(await gone(t));
  assert.equal(starts('left').length, 1, 'it was asked to go, not killed');
  const runs = starts();
  assert.equal(runs.length, 3);
  assert.equal(runs[2].args[runs[2].args.indexOf('--resume') + 1], session);
  assert.match(runs[2].prompt, /^A person at this computer had taken over[\s\S]*already went out\./);
  assert.equal((await result()).report, 'Fired by the agent.');
  assert.deepEqual(app(), { id: ID, session: null, title: 'fire the kiln', from: 'ann-laptop', state: 'done', reason: null, until: null, held: null, open: false, at: app().at, wrote, said: 'Fired by the agent.', sent: false });
  assert.notEqual(app().at, wrote);
  for (const a of ['take', 'run', 'finish', 'send']) assert.deepEqual(workCommand(a, ID), { ok: false, error: 'over' });
  over();
  await ask(LAP, { id: ID, do: 'got' }, 'POST');
  assert.deepEqual(app(), { ...app(), title: 'fire the kiln', state: 'done', said: 'Fired by the agent.', wrote, sent: true });
  assert.deepEqual(await state(), { state: 'taken', reason: undefined, until: undefined, need: undefined, size: undefined, sum: undefined }, 'the laptop hears what it always did');
  assert.deepEqual(fs.readdirSync(W(ID)), ['state.json']);
});

test('sent back by the person: the last words of the conversation are the report, without a password; also when it does not want to go', async () => {
  for (const deaf of [false, true]) {
    await taken(undefined, { held: { say: `The kiln is warm.\npassword: ${HIDDEN}\nAnn did the rest.`, deaf } });
    const t = terminal(workCommand('run', ID).run);
    await soon(() => app().open && starts('held').length, 'open');
    put(W(ID, 'files', 'by-hand.txt'), 'ann\n');
    for (let i = 0; i < 2; i++) assert.deepEqual(workCommand('send', ID), { ok: true });
    await until('done', { ms: 30e3 });
    assert.ok(await gone(t));
    const { report, d } = await result();
    assert.match(report, /^The kiln is warm\.[\s\S]*Ann did the rest\.$/);
    assert.equal(fs.readFileSync(path.join(d, 'files', 'by-hand.txt'), 'utf8'), 'ann\n');
    assert.equal(app().said, 'The kiln is warm.\nAnn did the rest.');
    assert.equal(starts().length, 2, 'the agent did not start again');
    over();
    await ask(LAP, { id: ID, do: 'got' }, 'POST'); at(31 * DAY); await step(); assert.ok(!fs.existsSync(W(ID)) && !app()); delete process.env.MODULAROS_TEST_NOW;
    fs.rmSync(H('runs.jsonl'));
  }
});

// Several Linux terminals keep all windows in one process, and it carries the start it was given among its arguments.
test('the terminal it was opened in is not the agent: giving back leaves it alone with the other windows in it', async () => {
  await taken();
  const { run } = workCommand('run', ID);
  const host = spawn(process.execPath, ['-e', 'const [cmd, ...a] = process.argv.slice(1); require("child_process").spawn(cmd, a, { stdio: "ignore", detached: true }); setInterval(() => {}, 1e3)', ...run.args],
    { cwd: run.cwd, env: { HOME: process.env.HOME, ...run.env }, stdio: 'ignore', detached: true });
  try {
    await soon(() => app().open && starts('held').length, 'open');
    workCommand('finish', ID); await until('done');
    assert.equal(host.exitCode ?? host.signalCode, null, 'the terminal lives');
    assert.deepEqual(held().filter(l => parseInt(l, 10) !== host.pid), []);
  } finally { process.kill(host.pid, 'SIGKILL'); }
});

test('nobody came for it in a minute: the agent goes on, and a terminal that comes late starts nothing', async () => {
  await taken();
  at(50e3); await step(); assert.equal(app().held, 'ready');
  at(70e3); await step();
  assert.deepEqual([app().held, workCommand('run', ID).error], [null, 'not-ready']);
  await until('done');
  assert.equal(starts().length, 3);
  await ask(LAP, { id: ID, do: 'got' }, 'POST'); fs.rmSync(W(ID), { recursive: true }); fs.rmSync(H('runs.jsonl')); delete process.env.MODULAROS_TEST_NOW;
  // The start was fetched, but the work went back before the window came.
  await taken([READY, { hang: true }, { hang: true }]);
  const { run } = workCommand('run', ID);
  workCommand('finish', ID); await step();
  assert.ok(await gone(terminal(run)));
  assert.deepEqual([starts('held').length, held().length, agents().length], [0, 0, 1]);
});

test('its terminal was closed: open again is a new look at the room and a new start; a day without a word gives it back', async () => {
  await taken();
  let t = terminal(workCommand('run', ID).run);
  await soon(() => app().open, 'open');
  process.kill(-t.pid, 'SIGKILL'); await gone(t);
  await step();
  assert.deepEqual([app().held, app().open, agents().length], ['ready', false, 0]);
  const looks = starts('lock').length;
  assert.deepEqual(workCommand('take', ID), { ok: true, held: 'asked' });
  assert.equal(app().held, 'ready');
  await step();
  assert.equal(starts('lock').length, looks + 1);
  t = terminal(workCommand('run', ID).run);
  await soon(() => app().open, 'open again');
  at(23 * HOUR); await step(); assert.equal(app().held, 'ready');
  at(25 * HOUR); await step();
  assert.ok(await gone(t));
  assert.equal(app().held, null);
  assert.equal(readJson(W(ID, 'state.json')).used < MIN, true, 'the day of the person is not held against the agent');
  await until('done');
});

test('stop from the laptop, or no longer let in, at every point of a takeover', async () => {
  const points = [async () => plan([READY, { hang: true }]), async () => {}, async () => workCommand('run', ID), async () => { terminal(workCommand('run', ID).run); await soon(() => app().open, 'open'); }, async () => { terminal(workCommand('run', ID).run); await soon(() => app().open, 'open'); workCommand('finish', ID); }];
  for (const how of ['stop', 'drop']) for (const [i, point] of points.entries()) {
    fs.rmSync(H('runs.jsonl'), { force: true });
    if (i === 0) { await point(); await send(ONE()); await until('working'); workCommand('take', ID); } else { await taken(); await point(); }
    if (how === 'stop') {
      assert.equal((await ask(LAP, { id: ID, do: 'stop' }, 'POST')).status, 200);
      assert.equal(workCommand('take', ID).error, 'over');
      assert.equal((await until('stopped')).state, 'stopped', String(i));
      assert.ok((await result()).j);
      over();
    } else { const was = readJson(P.workAllow); writeJson(P.workAllow, {}); await step(); assert.ok(!fs.existsSync(W(ID))); assert.deepEqual([mine(), find(HIDDEN)], [[], '']); writeJson(P.workAllow, was); }
    fs.rmSync(W(ID), { recursive: true, force: true });
  }
});

test('the room does not hold for a person at the keyboard: nobody gets it, the agent goes on', async () => {
  await taken(undefined, { typed: true });
  assert.equal(app().held, null);
  await until('done');
  assert.equal((await result()).report, 'Fired by the agent.');
});

test('asked for in the moment the agent finished: it is simply done; and with an open address giving back is no cut-off', async () => {
  plan([READY, { say: 'Fired.', sh: 'sleep 0.4' }]);
  await send(ONE()); await until('working');
  workCommand('take', ID); await sleep(1500);
  await until('done');
  assert.equal((await result()).report, 'Fired.');
  fs.rmSync(W(ID), { recursive: true }); fs.rmSync(H('runs.jsonl'));
  await taken(undefined, { order: { hosts: ['registry.npmjs.org'] } });
  workCommand('finish', ID);
  assert.equal((await until(['done', 'failed'])).state, 'done');
  const s = readJson(W(ID, 'state.json'));
  assert.equal(s.cuts, 0);
});

test('taken over while it waits for the limit; the six hours of the agent stand still', async () => {
  plan([READY, { limit: Math.round(Date.now() / 1000) + 7200 }, { say: 'Fired.' }]);
  await send(ONE()); await until('waiting');
  assert.deepEqual([app().state, app().reason, !!app().until, !!app().session], ['waiting', 'limit', true, true]);
  workCommand('take', ID); await step();
  assert.deepEqual([app().state, app().reason, app().until, app().held], ['working', null, null, 'ready']);
  terminal(workCommand('run', ID).run); await soon(() => app().open, 'open');
  at(10 * HOUR); await step();
  workCommand('finish', ID);
  await until('done');
});

// As in 'killed at any moment' above, with the person in the middle.
test('the background process dies at any moment of a takeover: the next one goes on, never two writers, nothing is lost', async () => {
  const CHILD = path.join(ROOT, 'steps2.mjs');
  put(CHILD, `import { workStep } from ${JSON.stringify(new URL('../src/work.mjs', import.meta.url).href)}; for (;;) { await workStep(() => {}); await new Promise(r => setTimeout(r, 5)); }`);
  for (const act of ['take', 'finish', 'send']) for (const [i, ms] of [70, 110, 160, 220, 300, 400, 550, 800].entries()) {
    const id = ({ take: 'a', finish: 'b', send: 'c' }[act] + i).repeat(6), what = `${act} after ${ms} ms`;
    fs.rmSync(H('runs.jsonl'), { force: true });
    plan([READY, { hang: true, files: { 'one.txt': '1' } }, { say: 'Fired.', files: { 'two.txt': '2' }, sh: 'sleep 0.2' }], { held: { say: 'By hand.' } });
    await send(ONE(), { id }); await until('working', { id });
    if (act !== 'take') { workCommand('take', id); await step(); terminal(workCommand('run', id).run); await soon(() => app(id).open && starts('held').length, 'open'); }
    workCommand(act, id);
    const c = spawn(process.execPath, [CHILD], { env: process.env, stdio: 'ignore' });
    await sleep(ms); c.kill('SIGKILL'); await new Promise(r => c.on('close', r));
    let most = 0;
    if (act === 'take') {
      for (const end = Date.now() + 15e3; app(id).held !== 'ready' && Date.now() < end;) await step();
      assert.deepEqual([app(id).held, agents().length], ['ready', 0], what);
      workCommand('send', id);
    }
    for (const end = Date.now() + 20e3; Date.now() < end; await sleep(20)) { await step(); most = Math.max(most, agents().length + held().length); if ((await state(id)).state === 'done') break; }
    assert.equal((await state(id)).state, 'done', `${what}: ${logged.join('; ')}`);
    assert.ok(most <= 1, what);
    assert.equal(starts().length, act === 'finish' ? 3 : 2, what);
    const { d, report } = await result(id);
    assert.equal(fs.readFileSync(path.join(d, 'files', 'one.txt'), 'utf8'), '1');
    assert.equal(report, act === 'finish' ? 'Fired.' : act === 'send' ? 'By hand.' : 'I look at it.', what);
    assert.deepEqual(fs.readdirSync(W(id)).sort(), ['result.tgz', 'state.json']);
  }
});

test('works of before 3.4.0 for the app: without a title, without a computer, and not at all once they were fetched', async () => {
  const old = { node: 'nGone', sums: ['x'], phase: 'work', state: 'working', session: 's', hosts: [], n: 1, on: true, used: 0, at: '2026-12-25T13:08:00.000Z' };
  writeJson(W('d34eaaf50c17', 'state.json'), old); writeJson(W('d34eaaf50c18', 'state.json'), { node: 'nLap', sums: ['x'], state: 'taken', at: '2026-12-25T13:08:00.000Z' });
  assert.deepEqual(works(), [{ id: 'd34eaaf50c17', session: 's', title: 'Work from a laptop', from: null, state: 'working', reason: null, until: null, held: null, open: false, at: old.at, wrote: old.at, said: null, sent: false }]);
  writeJson(W('d34eaaf50c17', 'state.json'), { ...old, node: 'nLap' }); writeJson(W('d34eaaf50c17', 'order.json'), { text: 'Old banner' });
  assert.deepEqual([works()[0].title, works()[0].from], ['Old banner', 'ann-laptop']);
});

// The examples both sides build from: every state is reached for real, and what the app gets has exactly that shape.
const SAMPLES = JSON.parse(fs.readFileSync(new URL('../../core/packages/daemon/testing/window/works.json', import.meta.url), 'utf8'));
test('every state of the contract, from a real work', async () => {
  const seen = new Set(), like = (name, id = ID) => {
    const { busy, ...want } = SAMPLES[name], { wrote, ...w } = app(id), free = ['session', 'title', 'from', 'until', 'said'];
    assert.deepEqual(w, { ...want, id, at: w.at, ...Object.fromEntries(free.map(k => [k, want[k] && w[k]])) }, name);
    for (const k of free) assert.equal(!!w[k], !!want[k], `${name}: ${k}`);
    assert.ok(wrote <= w.at, 'when it was sent, for the order of the list');
    seen.add(name);
  }, stop = id => ask(LAP, { id, do: 'stop' }, 'POST'), next = c => { fs.rmSync(H('runs.jsonl'), { force: true }); return c.repeat(12); };
  // A clock that is never asked twice at the same moment: two looks at it are not one time.
  const Clock = Date; let ticks = 0;
  globalThis.Date = class extends Clock { constructor(...a) { super(...(a.length ? a : [Clock.now() + ++ticks])); } };
  try { plan([NEEDS]); await send(ONE()); } finally { globalThis.Date = Clock; }
  assert.equal(app(ID).wrote, app(ID).at, 'one moment'); like('checking'); await until('needs'); like('needs');
  await stop(ID); await until('stopped'); like('stopped');
  let id = next('b');
  plan([READY, { limit: Math.round(Date.now() / 1000) + 7200, say: 'Half of it.' }]); await send(ONE(), { id });
  await until('starting', { id }); like('starting', id); await until('waiting', { id }); like('waiting', id);
  await stop(id); await until('stopped', { id });
  id = next('c');
  plan([READY, { hang: true }, { say: 'All 14 page tests pass.' }]); await send(ONE(), { id });
  await until('working', { id }); like('working', id);
  workCommand('take', id); like('asked', id); await step(); like('readyClosed', id);
  terminal(workCommand('run', id).run); await soon(() => app(id).open, 'open'); like('ready', id); like('readyBusy', id);
  workCommand('finish', id); await until('done', { id }); like('done', id);
  await ask(LAP, { id, do: 'got' }, 'POST'); like('sent', id);
  id = next('d');
  plan([READY, { cut: true, say: 'Two chapters of five.' }]); await send(part({}, { hosts: ['api.example.com'] }), { id });
  await until('failed', { id }); like('failed', id);
  assert.deepEqual(Object.keys(SAMPLES).filter(k => !seen.has(k)), ['untitled'], 'that one is the test above');
});

test('can laptops send work here, and if not, why', () => {
  const now = new Date().toISOString(), say = r => { writeJson(P.workReady, r); return delegateState(); };
  assert.deepEqual(say({ at: now }), { ready: true, why: null });
  assert.deepEqual(say({}), { ready: false, why: null }, 'being tried');
  for (const [reason, more, why = reason] of [['sign-in'], ['old-client'], ['old-client', { none: true }, 'no-client']]) assert.deepEqual(say({ at: now, reason, ...more }), { ready: false, why: (reason === 'old-client' && unmet()[0]) || why }, 'an update helps nobody before the administrator allows the room');
  assert.equal(say({ at: now, reason: 'lock' }).why, unmet()[0] ?? 'lock');
  for (const reason of ['limit', 'offline']) assert.deepEqual(say({ at: now, reason }), { ready: true, why: null }, 'the room holds, and the work waits by itself');
  writeJson(P.workAllow, {});
  if (unmet().length) return assert.equal(delegateState().why, unmet()[0], 'what an administrator has to add comes before a yes to a laptop');
  assert.deepEqual(delegateState(), { ready: false, why: 'nobody', allow: [] });
  // The person's own computers by name, each with a command that can be pasted; not Ben's, not a server, not a phone.
  const st = { self: MINI, peers: [LAP, BEN, SRV, { ...OTHER, os: 'iOS' }] };
  assert.deepEqual(delegateState(st).allow, [{ name: 'ann-laptop', run: '~/.local/bin/modularos delegate allow nLap' }]);
  assert.deepEqual(delegateState({ network: 'no-tailscale', self: null, peers: [] }), { ready: false, why: 'no-tailscale' });
});

test('on the person\'s own computer a trial that failed is made again by itself, and never with a paid answer', async () => {
  const says = m => { plan([], m); at(m.after); return step(); };
  fs.rmSync(P.workReady);
  await says({ signedOut: true, trial: { error: { api_error: 'no_credential' } }, after: 0 });
  assert.deepEqual([delegateState().why, starts('trial').length], ['sign-in', 1]);
  await says({ after: 9 * MIN }); assert.equal(delegateState().why, 'sign-in');
  await says({ after: 11 * MIN }); assert.deepEqual([delegateState(), starts('trial').length], [{ ready: true, why: null }, 1]);
  await says({ version: '2.0.1', after: 40 * HOUR }); assert.equal(delegateState().ready, true, 'what holds is not tried again');
  // The administrator has just added what was missing: nobody waits ten minutes.
  writeJson(P.workReady, { at: new Date(Date.now() - 1000).toISOString(), reason: 'lock', unmet: 'ubuntu-userns' });
  if (unmet().length) return;
  await says({ after: 0 }); assert.equal(delegateState().ready, true);
});

test('uninstall: running work stops, what nobody fetched is named, nothing stays', async () => {
  assert.deepEqual(dropWork(), []);
  plan([READY, { hang: true }]);
  await send(ONE());
  await until('working');
  assert.deepEqual(dropWork(), ['1 piece(s) of work from your other computers that nobody fetched were deleted here']);
  assert.ok(!fs.existsSync(W()));
  assert.deepEqual(mine(), []);
  assert.equal(spawnSync('/usr/bin/grep', ['-rl', HIDDEN, H('.claude')], { encoding: 'utf8' }).stdout, '');
});

test('a shared computer takes work from every device, and each sees only its own', async () => { // the last test: it stays shared
  writeJson(P.workAllow, {}); fs.rmSync(P.workReady);
  shareWork();
  assert.deepEqual([workHello({ id: 'nX' }), workHello({}), workHello(null)], ['shared', undefined, undefined]);
  await send(ONE(), { node: { id: 'nX' } });
  await step();
  for (const end = Date.now() + 10e3; (await state(ID, { id: 'nX' })).state !== 'done' && Date.now() < end; await sleep(20)) await step();
  assert.equal((await state(ID, { id: 'nX' })).state, 'done', JSON.stringify([await state(ID, { id: 'nX' }), logged, starts().map(r => r.args.at(-2)), starts('lock').length, starts('lock')[0]]));
  assert.equal((await ask({ id: 'nY' }, { id: ID })).status, 404);
  // Asked without a paid answer; while something is missing again after ten minutes, then once a day.
  assert.deepEqual([starts('trial'), delegateState()], [[], { ready: true, why: null }]);
  const asked = () => starts('lock').length, had = asked();
  at(HOUR); await step(); assert.equal(asked(), had);
  plan([], { version: '2.0.1' }); at(25 * HOUR); await step(); assert.deepEqual(delegateState(), { ready: false, why: unmet()[0] ?? 'old-client' });
  plan([], { signedOut: true }); at(25 * HOUR + 5 * MIN); await step(); assert.equal(delegateState().why, unmet()[0] ?? 'old-client');
  at(25 * HOUR + 11 * MIN); await step(); assert.equal(delegateState().why, 'sign-in');
  plan([]);
  at(25 * HOUR + 22 * MIN); await step(); assert.deepEqual([delegateState().ready, starts('trial')], [true, []]);
});
