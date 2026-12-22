// From the version before 3.0 (test/fixtures/17a8932, really installed in a temp HOME) to this one:
// nothing of the person's is lost, nothing of the old version stays, also after an interruption.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const REPO = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const OLD = path.join(REPO, 'test', 'fixtures', '17a8932');
const LIB = 'Library/Application Support', Q = 'aaaaaaaaaaa1', S = 'aaaaaaaaaaa2';
const sleep = ms => new Promise(r => setTimeout(r, ms));
async function until(fn, what, ms = 8000) { for (const end = Date.now() + ms; Date.now() < end; await sleep(25)) { const v = fn(); if (v) return v; } assert.fail(`timed out: ${what}`); }

function setup(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-migrate-'))), home = path.join(root, 'home'), h = (...a) => path.join(home, ...a), kids = [];
  t.after(() => { for (const k of kids) { try { k.kill('SIGKILL'); } catch {} } fs.rmSync(root, { recursive: true, force: true }); });
  const write = (rel, s) => { fs.mkdirSync(path.dirname(h(rel)), { recursive: true }); fs.writeFileSync(h(rel), s); };
  const read = rel => fs.readFileSync(h(rel), 'utf8'), json = rel => JSON.parse(read(rel)), has = rel => fs.existsSync(h(rel));
  write('../tailnet.json', JSON.stringify({ self: { ip: '127.0.0.1', id: 'nA', login: 'a@x', name: 'Ann Lee', device: 'mac-a' }, peers: [], whois: {} }));
  const env = { PATH: '/usr/bin:/bin', HOME: home };
  for (const [k, v] of Object.entries({ NO_LAUNCHD: '1', NO_HELPER_BUILD: '1', DRY_OPEN: '1', PORT: '48935', FAKE_TAILSCALE: path.join(root, 'tailnet.json') })) env[`MODULAROS_C_${k}`] = env[`MODULAROS_ENGINE_${k}`] = v;
  const node = (dir, args, extra) => { const r = spawnSync(process.execPath, [path.join(dir, 'src', 'install.mjs'), ...args], { env: { ...env, ...extra }, encoding: 'utf8', input: '' }); return { ...r, text: r.stdout + r.stderr }; };
  const start = (...args) => { const k = spawn(process.execPath, args, { env, stdio: 'ignore' }); kids.push(k); return k; };

  write('.claude/CLAUDE.md', 'My rules, no newline at end');
  write('.claude/settings.json', '{\n    "model": "opus"\n}\n');
  assert.equal(node(OLD, ['--yes', '--no-open']).status, 0);
  fs.appendFileSync(h('.claude/CLAUDE.md'), 'Written later.\n');
  // an even older name of the ask skill, and what the person has
  write('.claude/skills/ask-mini/SKILL.md', '---\nname: ask-mini\n---\n<!-- modularos-c -->\n');
  write('modularos-c/base/projects/kiln.md', 'node'); write('modularos-c/base/people/tom-reed.md', 'node');
  write('modularos-c/state/people.json', JSON.stringify({ 'tom-reed': { node: 'nT', login: 't@x', name: 'Tom Reed', device: 'mac-t' } }));
  write('modularos-c/prompts/prompts.jsonl', '{}\n');
  const from = { node: 'nT', login: 't@x', name: 'Tom Reed', device: 'mac-t' };
  write(`modularos-c/inbox/${Q}/meta.json`, JSON.stringify({ id: Q, from, receivedAt: '2026-12-20T12:00:00.000Z', firstContact: true, state: 'waiting', read: [] }));
  write(`modularos-c/inbox/${Q}/question.md`, 'Which limit?\n');
  write(`${LIB}/modularos-c/queue/${S}.json`, JSON.stringify({ id: S, kind: 'question', to: from, text: 'Q', attachments: [], sources: [], createdAt: '2026-12-20T12:00:00.000Z', state: 'undelivered', note: '' }));
  write(`${LIB}/modularos-c/exclusions.json`, JSON.stringify({ paths: ['/w/private'] }));
  write(`${LIB}/modularos-c/window.lock`, ''); write(`${LIB}/modularos-c/consents.json`, '{}');
  return { h, write, read, json, has, node, start, env, install: extra => node(REPO, ['--yes'], extra) };
}

function moved(s, r) {
  assert.equal(r.status, 0, r.text);
  assert.match(r.stdout, /^Moved from the version before 3\.0: 1 people, 2 knowledge base nodes, 1 questions, 1 sent items\.$/m);
  assert.equal(s.read('modularos-superagent/base/projects/kiln.md'), 'node');
  assert.equal(s.json(`modularos-superagent/inbox/${Q}/meta.json`).state, 'waiting');
  assert.equal(s.json(`${LIB}/modularos-engine/queue/${S}.json`).state, 'undelivered');
  assert.deepEqual(s.json(`${LIB}/modularos-engine/exclusions.json`).paths, ['/w/private']);
  // nothing with the old name is left, but the renamed manifest
  const names = fs.readdirSync(s.h(), { recursive: true }).map(String).filter(f => /modularos-c|modularos\.c|ask-mini/.test(f));
  assert.deepEqual(names, [`${LIB}/modularos-engine/manifest-modularos-c.json`]);
  for (const f of ['.claude/CLAUDE.md', '.codex/AGENTS.md', '.zprofile', '.claude/settings.json', '.codex/rules/modularos.rules', '.claude/skills/ask/SKILL.md',
    'modularos-superagent/.claude/settings.json', 'modularos-superagent/.claude/settings.local.json', 'modularos-superagent/CLAUDE.md']) assert.doesNotMatch(s.read(f), /modularos-c/, f);
  assert.match(s.read('.claude/CLAUDE.md'), /^My rules, no newline at end\n\n?Written later\.\n\n<!-- modularos-engine:start -->/);
  assert.match(s.read('.zprofile'), /export PATH="\$HOME\/\.local\/bin:\$PATH"/);
  assert.match(s.read('.claude/settings.json'), /^\{\n    "model": "opus",\n/);
  assert.ok(s.has('Library/LaunchAgents/ai.modularos.engine.plist') && !s.has(`${LIB}/modularos-engine.migration.json`));
  assert.equal(s.node(REPO, ['doctor']).text.match(/^problem: (?!listener not running|helper missing).*$/m), null);
}

test('everything the person has moves; the old version ends, also a conversation that was waiting', async t => {
  const s = setup(t), program = s.h('.local/share/modularos-c/src');
  const listener = s.start(path.join(program, 'listener.mjs'));
  fs.writeFileSync(s.h(`modularos-c/inbox/${Q}/meta.json`), s.read(`modularos-c/inbox/${Q}/meta.json`).replace('waiting', 'opened')); // so that the wait keeps waiting
  const wait = s.start(path.join(program, 'cli.mjs'), 'inbox', 'wait');
  await until(() => s.has(`${LIB}/modularos-c/watch.json`) && s.has(`${LIB}/modularos-c/listener.json`), 'the old version runs');
  const plan = s.node(REPO, ['--plan']);
  assert.match(plan.stdout, /  - move your knowledge base, people and questions from ~\/modularos-c to ~\/modularos-superagent/);
  assert.doesNotMatch(plan.stdout, /! skip/);
  const r = s.install();
  fs.writeFileSync(s.h(`modularos-superagent/inbox/${Q}/meta.json`), s.read(`modularos-superagent/inbox/${Q}/meta.json`).replace('opened', 'waiting'));
  assert.match(r.stdout, /^Type \/superagent again in the conversation that was receiving questions\.$/m);
  await until(() => (listener.exitCode ?? listener.signalCode) !== null && (wait.exitCode ?? wait.signalCode) !== null, 'both processes end');
  moved(s, r);
  // installing once more changes nothing, and is not a move
  const again = s.install();
  assert.equal(again.status, 0, again.text);
  assert.doesNotMatch(again.stdout, /Moved|move your/);
});

test('interrupted after any step, install goes on from there', t => {
  for (const stop of ['1', '2', '3', '4']) {
    const s = setup(t);
    assert.equal(s.install({ MODULAROS_ENGINE_STOP_AFTER: stop }).status, 9, stop);
    if (stop === '2') fs.renameSync(s.h(LIB, 'modularos-c'), s.h(LIB, 'modularos-engine')); // the power went out half way through the move
    assert.ok(s.has(`${LIB}/modularos-engine.migration.json`), stop);
    moved(s, s.install());
  }
});

test('a failed move puts the names back', t => {
  const s = setup(t);
  fs.chmodSync(s.h('Library/LaunchAgents'), 0o500); // the last thing of the move is to remove the old LaunchAgent
  const r = s.install();
  fs.chmodSync(s.h('Library/LaunchAgents'), 0o700);
  assert.equal(r.status, 1);
  assert.ok(s.has(`${LIB}/modularos-c/manifest.json`) && s.has('modularos-c/base/projects/kiln.md') && !s.has('modularos-superagent') && !s.has(`${LIB}/modularos-engine`) && !s.has(`${LIB}/modularos-engine.migration.json`));
  moved(s, s.install());
});

test('refused when the new folders already hold something; exclusions left by an uninstall are joined', t => {
  const s = setup(t);
  s.write('modularos-superagent/base/x.md', 'x');
  const r = s.install();
  assert.equal(r.status, 1);
  assert.match(r.stderr, /~\/modularos-superagent and ~\/modularos-c both hold data/);
  assert.ok(s.has('modularos-c/base/projects/kiln.md') && s.has('.local/bin/modularos-c'));
  fs.rmSync(s.h('modularos-superagent'), { recursive: true });
  s.write(`${LIB}/modularos-engine/exclusions.json`, JSON.stringify({ paths: ['/w/more'] }));
  assert.equal(s.install().status, 0);
  assert.deepEqual(s.json(`${LIB}/modularos-engine/exclusions.json`).paths, ['/w/more', '/w/private']);
});

test('files changed by hand stay, with a note', t => {
  const s = setup(t);
  s.write('.codex/rules/modularos-c.rules', '# mine now\n');
  s.write('.agents/skills/ask/SKILL.md', 'my own skill\n');
  const r = s.install();
  assert.equal(r.status, 0, r.text);
  assert.match(r.stdout, /^left ~\/\.codex\/rules\/modularos-c\.rules: it was changed by hand$/m);
  assert.match(r.stdout, /! skip ~\/\.agents\/skills\/ask: /);
  assert.equal(s.read('.agents/skills/ask/SKILL.md'), 'my own skill\n');
  assert.equal(s.read('.codex/rules/modularos-c.rules'), '# mine now\n');
});
