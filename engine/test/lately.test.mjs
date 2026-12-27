// Daily summaries: which conversations are read, what goes out, what stays in base/lately.md and what takes it away again.
// The client is a script that writes down what it was asked. Own HOME, no network, no port.
import { test, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-lately-'))), CLI = fileURLToPath(new URL('../src/cli.mjs', import.meta.url));
for (const k of Object.keys(process.env)) if (/^(CLAUDE|CODEX|ANTHROPIC|MODULAROS)/.test(k)) delete process.env[k];
Object.assign(process.env, { HOME: path.join(ROOT, 'h0'), PATH: '/usr/bin:/bin', MODULAROS_ENGINE_FAKE_TAILSCALE: path.join(ROOT, 'none.json'), MODULAROS_ENGINE_CLAUDE_APP: path.join(ROOT, 'no.app'), MODULAROS_ENGINE_HELPER: path.join(ROOT, 'no-helper'), MODULAROS_ENGINE_NO_LAUNCHD: '1' });
fs.writeFileSync(path.join(ROOT, 'none.json'), '{"self":null,"peers":[]}');
const { P } = await import('../src/paths.mjs');
const { readJson, writeJson, io } = await import('../src/util.mjs');
const { lately, began, setDaily } = await import('../src/lately.mjs');
const { workStep } = await import('../src/work.mjs');
const { exclude } = await import('../src/exclude.mjs');
const { localStep } = await import('../src/listener.mjs');
io.write = () => {};

const DAY = 86400e3, HOUR = 3600e3, HIDDEN = 'glaze-recipe-77', S = i => `00000000-0000-4000-8000-00000000000${i}`;
const put = (f, s, mode) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s, { mode }); return f; };
const H = (...a) => path.join(process.env.HOME, ...a), text = f => { try { return fs.readFileSync(f, 'utf8'); } catch { return ''; } };
const calls = () => text(H('calls.jsonl')).split('\n').filter(Boolean).map(l => JSON.parse(l)), rows = () => text(path.join(P.base, 'lately.md')).split('\n').filter(l => l.startsWith('- '));
const aged = (f, ms) => { const t = new Date(Date.now() - ms); fs.utimesSync(f, t, t); return f; };
const line = (type, t, more) => JSON.stringify({ type, message: { role: type, content: type === 'user' ? t : [{ type: 'text', text: t }, { type: 'tool_use', name: 'Bash', input: { command: 'TOOL-INPUT' } }] }, ...more });
// A conversation of Claude Code that ended so long ago.
function talk(i, said, { ago = 2 * DAY, cwd = H('w', 'site'), report = true } = {}) {
  fs.mkdirSync(cwd, { recursive: true });
  const f = put(H('.claude', 'projects', 'x', `${S(i)}.jsonl`), [line('user', 'Fix the page.'), JSON.stringify({ type: 'user', message: { content: [{ type: 'tool_result', content: 'TOOL-OUTPUT' }] } }), line('assistant', 'from a helper', { isSidechain: true }), line('assistant', said)].join('\n') + '\n');
  if (report) began({ session: S(i), client: 'claude', cwd });
  return aged(f, ago);
}
const work = (id, more) => writeJson(path.join(P.work, id, 'state.json'), { node: 'nLap', sums: ['x'], state: 'done', title: 'Port the shop', from: 'ann-laptop', said: 'All 14 tests pass.', at: new Date(Date.now() - 2 * DAY).toISOString(), ...more });
const answer = (a, code = 0) => put(H('answer.json'), JSON.stringify({ a, code }));
const logged = [], log = (...x) => logged.push(x.join(' '));
let n = 0;

beforeEach(() => {
  delete process.env.MODULAROS_TEST_NOW;
  process.env.HOME = path.join(ROOT, `h${++n}`); logged.length = 0;
  put(H('.local', 'bin', 'claude'), `#!${process.execPath}\nconst fs = require('node:fs'), H = process.env.HOME, prompt = fs.readFileSync(0, 'utf8'); fs.appendFileSync(H + '/calls.jsonl', JSON.stringify({ args: process.argv.slice(2), prompt, env: Object.keys(process.env) }) + '\\n'); const { a, code } = JSON.parse(fs.readFileSync(H + '/answer.json', 'utf8')); if (fs.existsSync(H + '/meanwhile.sh')) require('node:child_process').spawnSync('/bin/sh', [H + '/meanwhile.sh']); console.log(typeof a === 'string' && code ? a : JSON.stringify({ is_error: false, result: typeof a === 'string' ? a : JSON.stringify(a) })); process.exitCode = code;\n`, 0o755);
  writeJson(P.workAllow, { nLap: { login: 'ann@x', device: 'ann-laptop', at: '2026-12-23T10:00:00.000Z' } }); writeJson(P.workReady, { at: 'x' });
  answer([{ n: 1, title: 'The page', said: 'The page is | fixed.' }]);
});
after(() => fs.rmSync(ROOT, { recursive: true, force: true }));

test('only what the window began and works of /delegate, once nothing moved for a day; one question for all of it, without tools', async () => {
  talk(1, `The page works on a phone now.\npassword: ${HIDDEN}`);
  talk(2, 'NEVER-REPORTED', { report: false });
  talk(3, 'STILL-FRESH', { ago: 23 * HOUR });
  talk(4, 'TOO-OLD', { ago: 9 * DAY });
  talk(5, 'OWN-HOME', { cwd: P.home });
  work('aaaaaaaaaaaa'); work('bbbbbbbbbbbb', { said: 'NOT-YET', at: new Date().toISOString() });
  answer([{ n: 1, title: 'The page', said: 'The page is | fixed.' }, { n: 2, title: 'ignored', said: 'The shop is ported.' }]);
  await lately(log);
  assert.equal(calls().length, 1);
  const [{ prompt, args, env }] = calls();
  for (const w of ['Fix the page.', 'works on a phone', 'All 14 tests pass.', 'Port the shop']) assert.ok(prompt.includes(w), w);
  for (const w of ['NEVER-REPORTED', 'STILL-FRESH', 'TOO-OLD', 'OWN-HOME', 'NOT-YET', 'TOOL-OUTPUT', 'TOOL-INPUT', 'from a helper', HIDDEN]) assert.ok(!prompt.includes(w), w);
  assert.equal(args[args.indexOf('--tools') + 1], '');
  assert.ok(args.includes('--no-session-persistence') && !env.some(k => /KEY|TOKEN/.test(k)));
  const day = new Date(Date.now() - 2 * DAY).toISOString().slice(0, 10);
  assert.deepEqual(rows().sort(), [`- ${day} | Port the shop | The shop is ported. | aaaaaaaaaaaa`, `- ${day} | The page | The page is / fixed. | ~/w/site`]);
  await lately(log);
  assert.equal(calls().length, 1, 'nothing new: nothing asked');
  assert.deepEqual(fs.readdirSync(P.began), [`${S(3)}.json`], 'what is done, too old or its own is forgotten');
  assert.ok(!logged.join().match(/page|shop/), 'the log has no text');
});

test('nothing new: no question at all; at most one a day through the background process, and none when it is off', async () => {
  await lately(log);
  assert.equal(calls().length, 0);
  assert.ok(!fs.existsSync(path.join(P.base, 'lately.md')));
  talk(1, 'Done.');
  setDaily(false);
  await lately(log);
  assert.equal(calls().length, 0);
  setDaily(true);
  const settled = async () => { for (const end = Date.now() + 10e3; !logged.some(l => l.startsWith('lately')) && Date.now() < end;) await new Promise(r => setTimeout(r, 20)); };
  answer('Not logged in', 1);
  localStep(log); await settled();
  assert.deepEqual([calls().length, rows()], [1, []]);
  assert.match(logged.join('\n'), /^lately sign-in$/m);
  for (let i = 0; i < 5; i++) { localStep(log); await new Promise(r => setTimeout(r, 50)); }
  assert.equal(calls().length, 1, 'tomorrow again, not at the next tick');
  process.env.MODULAROS_TEST_NOW = new Date(Date.now() + 25 * HOUR).toISOString();
  logged.length = 0; answer([{ n: 1, title: 'T', said: 'S.' }]);
  localStep(log); await settled();
  assert.deepEqual([calls().length, rows().length], [2, 1]);
});

test('an answer that cannot be read, or that forgets one: its own last line, and it is not asked again', async () => {
  talk(1, 'First line.\nThe page works.'); work('aaaaaaaaaaaa');
  answer('I would rather not.');
  await lately(log);
  assert.deepEqual(rows().map(r => r.split(' | ').slice(1)), [['site', 'The page works.', '~/w/site'], ['Port the shop', 'All 14 tests pass.', 'aaaaaaaaaaaa']]);
  await lately(log);
  assert.equal(calls().length, 1);
});

test('a password in the answer does not get into the base either', async () => {
  talk(1, 'Done.');
  answer([{ n: 1, title: 'password=abcdefgh12', said: `password: ${HIDDEN}` }]);
  await lately(log);
  assert.deepEqual(rows().map(r => r.split(' | ').slice(1)), [['site', 'Done.', '~/w/site']]);
});

test('an excluded folder: not read, its rows go, also when it is excluded while the client answers', async () => {
  talk(1, 'Done.'); await lately(log);
  assert.equal(rows().length, 1);
  exclude(['add', H('w', 'site')]);
  assert.deepEqual(rows(), []);
  talk(2, 'AGAIN'); await lately(log);
  assert.equal(calls().length, 1, 'not read');
  talk(3, 'Other.', { cwd: H('w', 'other') });
  put(H('meanwhile.sh'), `printf '%s' '${JSON.stringify({ paths: [H('w')] })}' > '${P.exclusions}'`);
  await lately(log);
  assert.deepEqual([calls().length, rows()], [2, []]);
});

test('the row of a work goes with the work: after 30 days, and at once when its laptop is no longer let in', async () => {
  work('aaaaaaaaaaaa'); work('cccccccccccc', { node: 'nOld' }); talk(1, 'Done.');
  writeJson(P.workAllow, { ...readJson(P.workAllow), nOld: { login: 'ann@x', device: 'old', at: 'x' } });
  answer([]); await lately(log);
  assert.equal(rows().length, 3);
  writeJson(P.workAllow, { nLap: { login: 'ann@x', device: 'ann-laptop', at: 'x' } });
  await workStep(log);
  assert.deepEqual([rows().length, rows().join().includes('cccccccccccc'), fs.existsSync(path.join(P.work, 'cccccccccccc'))], [2, false, false]);
  process.env.MODULAROS_TEST_NOW = new Date(Date.now() + 29 * DAY).toISOString();
  await workStep(log);
  assert.deepEqual([rows().length, fs.existsSync(P.work) && fs.readdirSync(P.work).includes('aaaaaaaaaaaa')], [1, false]);
});

test('90 days and 200 rows at most', async () => {
  const day = i => new Date(Date.now() - i * DAY).toISOString().slice(0, 10);
  put(path.join(P.base, 'lately.md'), `# Daily summaries\n\n${[...Array.from({ length: 220 }, (_, i) => `- ${day(3 + i % 80)} | T${i} | S. | ~/w/a`), `- ${day(95)} | OLD | S. | ~/w/a`].join('\n')}\n`);
  talk(1, 'Done.'); await lately(log);
  assert.equal(rows().length, 200);
  assert.ok(!rows().join().includes('OLD') && rows()[0].includes('The page is'));
});

test('a conversation of Codex: the words of both, nothing of the program around them', async () => {
  const f = put(path.join(P.codexSessions, '2026', '12', '20', `rollout-2026-12-20T10-00-00-${S(7)}.jsonl`), [{ type: 'session_meta', payload: { id: S(7) } }, ...[['developer', 'input_text', 'DEVELOPER'], ['user', 'input_text', '<environment_context>CWD'], ['user', 'input_text', 'Count the letters.'], ['assistant', 'output_text', 'There are nine.']].map(([role, type, t]) => ({ type: 'response_item', payload: { type: 'message', role, content: [{ type, text: t }] } })), { type: 'response_item', payload: { type: 'function_call_output', output: 'TOOL-OUTPUT' } }].map(o => JSON.stringify(o)).join('\n'));
  began({ session: S(7), client: 'codex', cwd: H('w') }); aged(f, 2 * DAY);
  await lately(log);
  const [{ prompt }] = calls();
  assert.ok(prompt.includes('Person: Count the letters.\n\nAgent: There are nine.'), prompt);
  for (const w of ['DEVELOPER', 'environment_context', 'TOOL-OUTPUT']) assert.ok(!prompt.includes(w), w);
});

test('the buttons: app daily, app began, app note; never for an agent', async () => {
  const ps = agent => ({ MODULAROS_ENGINE_PS: agent ? `${process.pid} 1 claude\n` : `${process.pid} 1 /bin/zsh\n` });
  const app = (args, input = '', agent = false) => { const r = spawnSync(process.execPath, [CLI, 'app', ...args], { env: { ...process.env, ...ps(agent) }, input, encoding: 'utf8' }); return r.stdout ? { ...JSON.parse(r.stdout), code: r.status } : r.stderr; };
  const cwd = H('w', 'site'), body = JSON.stringify({ session: S(1), client: 'claude', cwd });
  assert.deepEqual(app(['daily', 'off']), { ok: true, daily: false, code: 0 });
  assert.deepEqual(app(['daily', 'on']), { ok: true, daily: true, code: 0 });
  assert.deepEqual(app(['began'], body), { ok: true, code: 0 });
  assert.equal(readJson(path.join(P.began, `${S(1)}.json`)).cwd, cwd);
  for (const bad of ['{}', JSON.stringify({ session: '../../x', client: 'claude', cwd }), JSON.stringify({ session: S(1), client: 'x', cwd }), JSON.stringify({ session: S(1), client: 'claude', cwd: 'w' }), 'x']) assert.match(String(app(['began'], bad)), /modularos: /);
  for (const args of [['daily', 'off'], ['began'], ['note', 'people/ann.md'], ['work', 'take', 'a'.repeat(12)], ['work', 'run', 'a'.repeat(12)], ['work', 'finish', 'a'.repeat(12)], ['work', 'send', 'a'.repeat(12)], ['open', '--from', 'window']]) assert.deepEqual(app(args, body, true), { ok: false, error: 'not-the-app', code: 1 }, args.join(' '));
  assert.deepEqual(app(['work', 'take', 'a'.repeat(12)]), { ok: false, error: 'gone', code: 1 });
  for (const args of [['work', 'steal', 'a'.repeat(12)], ['daily'], ['daily', 'maybe']]) assert.match(String(app(args)), /usage/);
  assert.deepEqual(app(['note', 'lately.md']), { ok: false, error: 'gone', code: 1 });
  put(path.join(P.base, 'lately.md'), '- 2026-12-24 | The page | The page is fixed. | ~/w/site\n- 2026-12-23 | Port the shop | It is ported. | aaaaaaaaaaaa\n');
  assert.deepEqual(app(['note', 'lately.md']), { ok: true, path: 'lately.md', title: 'Daily summaries', at: '2026-12-24', sure: true, text: '2026-12-24 · The page\nThe page is fixed.\n\n2026-12-23 · Port the shop\nIt is ported.', open: [], people: [], related: [], code: 0 });
});
