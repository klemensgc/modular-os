// Installer tests. Each test gets its own temp dir with a repo copy (dummy skills and
// instructions) and a fake HOME; nothing opens, nothing touches the real home.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawn, spawnSync, execFile } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const REPO = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const START = '<!-- modularos-engine:start -->';

function setup(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-install-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, 'repo'), home = path.join(root, 'home');
  fs.cpSync(path.join(REPO, 'src'), path.join(repo, 'src'), { recursive: true });
  fs.copyFileSync(path.join(REPO, 'package.json'), path.join(repo, 'package.json'));
  const write = (f, s) => { fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, s); };
  // A launchctl stand-in first on PATH records any call; tests must never reach launchd.
  const calls = path.join(root, 'launchctl.log');
  write(path.join(root, 'bin', 'launchctl'), `#!/bin/sh\necho "$@" >> '${calls}'\n`);
  fs.chmodSync(path.join(root, 'bin', 'launchctl'), 0o755);
  write(path.join(root, 'tailnet.json'), JSON.stringify({ self: { ip: '127.0.0.1', id: 'nA', login: 'a@x', name: 'Ann A', device: 'mac-a' }, peers: [], whois: {} }));
  for (const s of ['superagent', 'ask', 'send-file', 'delegate']) {
    write(path.join(repo, 'skills', s, 'SKILL.md'),
      `---\nname: ${s}\ndescription: dummy\nallowed-tools: Bash(modularos *)\n---\n<!-- modularos-engine -->\nDummy ${s}.\n`);
  }
  write(path.join(repo, 'home', 'INSTRUCTIONS.md'), 'Dummy instructions.\n');
  write(path.join(repo, 'home', 'block.md'), 'Dummy block: ask the team with /ask.\n');
  fs.mkdirSync(home);
  const env = { PATH: `${path.join(root, 'bin')}:/usr/bin:/bin`, HOME: home, MODULAROS_ENGINE_DRY_OPEN: '1', MODULAROS_ENGINE_NO_LAUNCHD: '1',
    MODULAROS_ENGINE_NO_HELPER_BUILD: '1', MODULAROS_ENGINE_FAKE_TAILSCALE: path.join(root, 'tailnet.json'), MODULAROS_ENGINE_PORT: '48999' };
  // install.sh starts install.mjs; everything else a person types goes through the command.
  const program = ([a]) => path.join(repo, 'src', a && !a.startsWith('-') ? 'cli.mjs' : 'install.mjs');
  const run = (args, input = '') => {
    const r = spawnSync(process.execPath, [program(args), ...args], { env, input, encoding: 'utf8' });
    return { ...r, text: r.stdout + r.stderr };
  };
  // A person's terminal: script(1) gives the program a pty; its input ends at once (answers "no").
  // answer: what they type at the one question.
  const tty = (args, answer) => {
    const cmd = ['script', '-q', '/dev/null', process.execPath, program(args), ...args];
    const r = answer ? spawnSync('/bin/sh', ['-c', `(sleep 0.5; echo ${answer}; sleep 0.5) | "$@"`, 'sh', ...cmd], { env, encoding: 'utf8' })
      : spawnSync(cmd[0], cmd.slice(1), { env, stdio: [fs.openSync('/dev/null', 'r'), 'pipe', 'pipe'], encoding: 'utf8' });
    const stdout = r.stdout.replace(/\r\n/g, '\n').replace(/^\^D\x08\x08/, '');
    return { ...r, stdout, text: stdout + r.stderr };
  };
  // Async run, for tests that serve /v1/hello in this process meanwhile.
  const runAsync = args => new Promise(done => execFile(process.execPath, [program(args), ...args], { env },
    (e, stdout, stderr) => done({ status: e ? e.code : 0, stdout, text: stdout + stderr })));
  const h = (...a) => path.join(home, ...a);
  return { home, repo, env, run, runAsync, tty, h, launchctlCalled: () => fs.existsSync(calls), write: (rel, s) => write(h(rel), s), read: rel => fs.readFileSync(h(rel), 'utf8') };
}

function tree(dir) {
  const r = {};
  (function walk(d) {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name), k = path.relative(dir, p);
      if (e.isDirectory()) { r[k + '/'] = 'dir'; walk(p); } else r[k] = fs.readFileSync(p).toString('base64');
    }
  })(dir);
  return r;
}

const ok = r => assert.equal(r.status, 0, r.text);
const count = (s, sub) => s.split(sub).length - 1;

const ASK = ['Bash(*modularos*answer*send*--text*)', 'Bash(*modularos*file*send*--re *)', 'Bash(*modularos*file*accept*--computer*)', 'Bash(*modularos*ask*send*--confirm*)', 'Bash(*modularos*trust*add*--answers*)', 'Bash(*modularos*people*link*--confirm*)', 'Bash(*modularos*install*--yes*)', 'Bash(*modularos*uninstall*--yes*)',
  ...['allow *', 'use *', 'apply *'].map(c => `Bash(*modularos*delegate ${c})`), ...['net', 'secret', 'confirm'].map(o => `Bash(*modularos*delegate*--${o} *)`)];
const DENY = ['Bash(modularos app say*)', 'Bash(*/modularos app say*)', 'Bash(modularos app answer*)', 'Bash(*/modularos app answer*)', 'Bash(modularos app thread*)', 'Bash(*/modularos app thread*)', 'Bash(modularos app build*)', 'Bash(*/modularos app build*)',
  ...['file', 'forget', 'find', 'open --from', 'allow', 'later', 'passed', 'cards'].flatMap(c => [`Bash(modularos app ${c}*)`, `Bash(*/modularos app ${c}*)`])];
const ALLOW = ['Bash(modularos *)', 'Bash(~/.local/bin/modularos *)', 'Read(~/modularos-superagent/drafts/**)', 'Read(~/modularos-received/**)', 'Edit(~/modularos-superagent/drafts/**)'];
const PERMISSIONS = { ask: ASK, deny: DENY, allow: ALLOW };

test('--plan lists the changes and changes nothing', t => {
  const s = setup(t);
  s.write('.claude/CLAUDE.md', 'mine');
  const before = tree(s.home);
  const r = s.run(['--plan']);
  ok(r);
  assert.match(r.stdout, /^\[\[modularos-generated\]\]\n/);
  assert.match(r.stdout, /Superagent runs in: Claude Code/);
  assert.match(r.stdout, /modularos\.rules/);
  assert.doesNotMatch(r.stdout, /Install\? \[y\/N\]/);
  assert.deepEqual(tree(s.home), before);
});

test('answering no to the one question changes nothing', t => {
  const s = setup(t);
  const before = tree(s.home);
  const r = s.run([], 'n\n');
  ok(r);
  assert.equal(count(r.stdout, 'Install? [y/N]'), 1);
  assert.deepEqual(tree(s.home), before);
});

test('install on an empty HOME, then doctor and open', t => {
  const s = setup(t);
  const r = s.run(['--no-open'], 'y\n');
  ok(r);
  assert.match(r.stdout, /Superagent runs in: Codex/);
  for (const d of ['.claude/skills', '.agents/skills']) for (const n of ['superagent', 'ask', 'send-file']) {
    assert.match(s.read(`${d}/${n}/SKILL.md`), /<!-- modularos-engine -->/);
  }
  assert.equal(count(s.read('.claude/CLAUDE.md'), START), 1);
  assert.equal(count(s.read('.codex/AGENTS.md'), START), 1);
  const rules = s.read('.codex/rules/modularos.rules').trim().split('\n'), of = d => rules.filter(l => l.includes(`decision="${d}"`)).map(l => /\], (.*)\], decision/.exec(l)[1]);
  assert.ok(rules.every(l => l.startsWith(`prefix_rule(pattern=[["modularos","~/.local/bin/modularos","${s.h('.local/bin/modularos')}"], `)));
  assert.equal(of('allow').length, 1);
  assert.doesNotMatch(of('allow')[0], /"(un)?install"|permissions/);
  assert.deepEqual(of('prompt'), ['"answer", "send"', '"file", "send", "--re"', '"file", "accept", "--computer"', '"ask", "send", "--confirm"', '"trust", "add"', '"people", "link", "--confirm"', '"install"',
    '"delegate", ["allow", "use"]', '"delegate", "apply"', '"delegate", "send", ["--confirm", "--net", "--secret"]', '"delegate", "more"', '"uninstall"']);
  assert.deepEqual(of('forbidden'), ['"app", "say"', '"app", "answer"', '"app", "thread"', '"app", "build"', '"app", "file"', '"app", "forget"', '"app", "find"', '"app", "open", "--from"', '"app", "allow"', '"app", "later"', '"app", "passed"', '"app", "cards"']);
  assert.deepEqual(JSON.parse(s.read('.claude/settings.json')), { permissions: PERMISSIONS });
  assert.equal(s.read('modularos-superagent/CLAUDE.md'), 'Dummy instructions.\n');
  assert.equal(s.read('modularos-superagent/AGENTS.md'), 'Dummy instructions.\n');
  for (const d of ['projects', 'people', 'rules', 'me', 'private']) assert.ok(fs.statSync(s.h('modularos-superagent/base', d)).isDirectory());
  const deny = JSON.parse(s.read('modularos-superagent/.claude/settings.json')).permissions.deny;
  assert.ok(!deny.includes('WebFetch') && deny.some(x => x.startsWith('Edit(') && x.includes('/modularos-superagent/base/')));
  assert.ok(fs.statSync(s.h('.local/bin/modularos')).mode & 0o100);
  assert.ok(fs.existsSync(s.h('.local/share/modularos-engine/src/cli.mjs')) || fs.existsSync(s.h('.local/share/modularos-engine/src/install.mjs')));
  assert.ok(fs.existsSync(s.h('Library/Application Support/modularos-engine/manifest.json')));
  assert.match(s.read('.zprofile'), /export PATH=".*\.local\/bin:\$PATH"/);

  const d = s.run(['doctor']);
  ok(d);
  assert.doesNotMatch(d.stdout.replace(/^problem: (listener not running|helper missing).*$/gm, ''), /problem:/);
  const o = s.run(['open']);
  ok(o);
  const cmd = o.stdout.trim().split('\n').pop();
  assert.ok(cmd.endsWith('superagent.command'));
  // Codex: writes only in the home, no network (its sandbox); Claude Code: the home settings
  assert.match(fs.readFileSync(cmd, 'utf8'), /cd '.*\/modularos-superagent' \|\| exit 1\n[\s\S]*exec codex -s workspace-write -a on-request '\$superagent'\n$/);
  assert.match(d.stdout, /^sent log ~\/Library\/Application Support\/modularos-engine\/sent\.log: nothing sent yet$/m);
  s.write('Library/Application Support/modularos-engine/sent.log', Array.from({ length: 7 }, (_, i) => `2026-12-20T12:00:0${i}.000Z question 00000000000${i} to b@x mac-b 5 chars 0 files`).join('\n') + '\n');
  assert.match(s.run(['doctor']).stdout, /: last entries\n  \S+ question 000000000002 [^\n]*\n[\s\S]*question 000000000006 to b@x mac-b 5 chars 0 files\n$/);
});

test('uninstall --delete-data restores existing global files byte for byte and leaves nothing', t => {
  const s = setup(t);
  s.write('.claude/CLAUDE.md', 'My rules, no newline at end');
  s.write('.claude/settings.json', '{"theme":"dark"}\n');
  s.write('.codex/AGENTS.md', '# Agents\n\nBe brief.\n');
  s.write('.codex/config.toml', 'model = "x"\n');
  const before = tree(s.home);
  ok(s.run(['--yes', '--no-open']));
  assert.match(s.read('.claude/CLAUDE.md'), /^My rules, no newline at end\n\n<!-- modularos-engine:start -->/);
  assert.equal(s.read('.claude/settings.json'), `{"theme":"dark","permissions":${JSON.stringify(PERMISSIONS)}}\n`, 'their own formatting stays');
  ok(s.run(['--yes']));
  ok(s.run(['--yes', '--no-open'])); // reinstall: same block once, originals kept
  assert.equal(count(s.read('.claude/CLAUDE.md'), START), 1);
  assert.equal(count(s.read('.codex/AGENTS.md'), START), 1);
  ok(s.tty(['uninstall', '--delete-data']));
  assert.deepEqual(tree(s.home), before);
});

test('stopped right after a file was written: the next install knows it, and uninstall gives back what was there', t => {
  for (const at of ['.local/bin/modularos', '.claude/CLAUDE.md', 'Library/LaunchAgents/ai.modularos.engine.plist']) {
    const s = setup(t), kill = path.join(s.repo, 'kill.mjs');
    s.write('.claude/CLAUDE.md', 'Mine.\n');
    fs.writeFileSync(kill, `import fs from 'node:fs';\nconst r = fs.renameSync;\nfs.renameSync = (a, b) => { r(a, b); if (b.endsWith(${JSON.stringify(at)})) process.kill(process.pid, 'SIGKILL'); };\n`);
    assert.equal(spawnSync(process.execPath, ['--import', kill, path.join(s.repo, 'src', 'install.mjs'), '--yes'], { env: s.env }).signal, 'SIGKILL', at);
    const r = s.run(['--yes']);
    ok(r);
    assert.doesNotMatch(r.text, /not ours/, at);
    assert.equal(fs.statSync(s.h('.local/bin/modularos')).mode & 0o777, 0o755);
    ok(s.tty(['uninstall', '--delete-data']));
    assert.equal(s.read('.claude/CLAUDE.md'), 'Mine.\n');
    assert.ok(!fs.existsSync(s.h(at)) || at.endsWith('.md'), at);
  }
});

test('a foreign ask skill is left alone and reported', t => {
  const s = setup(t);
  const foreign = '<!-- modularOS /ask: installed by modularOS -->\nOld ask.\n';
  s.write('.claude/skills/ask/SKILL.md', foreign);
  const before = tree(s.home);
  const r = s.run(['--yes', '--no-open']);
  ok(r);
  assert.match(r.stdout, /skip ~\/\.claude\/skills\/ask: the path is taken by ~\/\.claude\/skills\/ask\/SKILL\.md/);
  assert.equal(s.read('.claude/skills/ask/SKILL.md'), foreign);
  assert.match(s.read('.claude/skills/superagent/SKILL.md'), /modularos/);
  assert.match(s.read('.agents/skills/ask/SKILL.md'), /modularos/);
  assert.match(s.run(['doctor']).stdout, /problem: ~\/\.claude\/skills\/ask\/SKILL\.md is not ours/);
  ok(s.tty(['uninstall', '--delete-data']));
  assert.deepEqual(tree(s.home), before);
});

test('/delegate is a private beta: no skill before the first target; a skill of that name stays, and doctor names it only then', t => {
  const s = setup(t), mine = '---\nname: delegate\n---\nTo our server.\n';
  s.write('.claude/skills/delegate/SKILL.md', mine);
  s.write('.claude/skills/delegate/spark.sh', 'echo hi\n');
  const before = tree(s.home), r = s.run(['--yes']);
  ok(r);
  ok(s.run(['--refresh']));
  assert.deepEqual((r.stdout + s.run(['doctor']).stdout).split('\n').filter(l => /delegate/.test(l)), [], 'who does not use it reads nothing about it');
  assert.ok(!fs.existsSync(s.h('.agents/skills/delegate')));
  assert.match(s.read('.claude/skills/ask/SKILL.md'), /<!-- modularos-engine -->/);
  s.write(`${DATA}/delegate/targets.json`, TARGETS);
  ok(s.run(['--refresh']));
  assert.match(s.run(['--plan']).stdout, /skip ~\/\.claude\/skills\/delegate: the path is taken by ~\/\.claude\/skills\/delegate\/SKILL\.md, which is not ours/);
  assert.equal(s.read('.claude/skills/delegate/SKILL.md'), mine);
  assert.match(s.read('.agents/skills/delegate/SKILL.md'), /<!-- modularos-engine -->/);
  const d = s.run(['doctor']).stdout;
  assert.match(d, /^note: ~\/\.claude\/skills\/delegate\/SKILL\.md is not ours, so \/delegate of modularOS is not there; to have it, move that folder away/m);
  assert.doesNotMatch(d, /^problem: .*skill|remove that folder/m);
  ok(s.tty(['uninstall', '--delete-data']));
  assert.deepEqual(tree(s.home), before);
});

test('uninstall after a manual edit cuts out only the block', t => {
  const s = setup(t);
  s.write('.claude/CLAUDE.md', 'Mine.\n');
  ok(s.run(['--yes', '--no-open']));
  fs.appendFileSync(s.h('.claude/CLAUDE.md'), 'Added later.\n');
  ok(s.tty(['uninstall', '--delete-data']));
  assert.equal(s.read('.claude/CLAUDE.md'), 'Mine.\nAdded later.\n');
  assert.ok(!fs.existsSync(s.h('.codex')));
});

test('uninstall from a conversation: only with --yes; the home, received files and exclusions stay, trust goes', t => {
  const s = setup(t);
  ok(s.run(['--yes', '--no-open']));
  s.write('modularos-superagent/base/projects/port.md', 'node\n');
  s.write('modularos-received/a.txt', 'a');
  const data = 'Library/Application Support/modularos-engine';
  for (const n of ['exclusions', 'trust', 'accepted']) s.write(`${data}/${n}.json`, '{"paths":[]}\n');
  assert.match(s.run(['uninstall']).stderr, /only in your own terminal/);
  assert.match(s.run(['uninstall', '--delete-data', '--yes']).stderr, /data is deleted only in your own terminal/);
  const r = s.run(['uninstall', '--yes']);
  ok(r);
  assert.match(r.stdout, /^left ~\/modularos-superagent: your knowledge base and questions$/m);
  assert.equal(s.read('modularos-superagent/base/projects/port.md'), 'node\n');
  assert.equal(s.read('modularos-received/a.txt'), 'a');
  assert.deepEqual(fs.readdirSync(s.h(data)), ['exclusions.json']);
  for (const p of ['.local', '.agents', '.claude', '.codex', '.zprofile']) assert.ok(!fs.existsSync(s.h(p)), p);
  ok(s.run(['--yes'])); // and back again over what stayed
  assert.equal(s.read('modularos-superagent/base/projects/port.md'), 'node\n');
});

test('uninstall in a terminal asks once about the data; no answer keeps it, yes deletes it', t => {
  const s = setup(t);
  ok(s.run(['--yes', '--no-open']));
  const r = s.tty(['uninstall']);
  ok(r);
  assert.equal(count(r.stdout, 'Delete your knowledge base and questions in ~/modularos-superagent too? [y/N]'), 1);
  assert.ok(fs.existsSync(s.h('modularos-superagent/base/index.md')));
  assert.notEqual(s.tty(['uninstall', '--yes']).status, 0); // manifest is gone
  ok(s.run(['--yes']));
  s.tty(['uninstall'], 'y');
  assert.ok(!fs.existsSync(s.h('modularos-superagent')) && !fs.existsSync(s.h('Library')));
});

test('errors carry the generated marker; a foreign shim or rules file is left alone', t => {
  const s = setup(t);
  for (const args of [['--client', 'foo'], ['--bogus']]) {
    const r = s.run(args);
    assert.equal(r.status, 1);
    assert.match(r.stderr, /^\[\[modularos-generated\]\]\nmodularos: /);
  }
  assert.match(s.run(['open']).stderr, /^\[\[modularos-generated\]\]\n/);
  s.write('.local/bin/modularos', '#!/bin/sh\necho other tool\n');
  s.write('.codex/rules/modularos.rules', '# someone else\n');
  const before = tree(s.home);
  const r = s.run(['--yes', '--no-open']);
  ok(r);
  assert.match(r.stdout, /! skip ~\/\.local\/bin\/modularos: the file exists and is not ours/);
  assert.match(r.stdout, /! skip ~\/\.codex\/rules\/modularos\.rules: the file exists and is not ours/);
  assert.equal(s.read('.local/bin/modularos'), '#!/bin/sh\necho other tool\n');
  assert.equal(s.read('.codex/rules/modularos.rules'), '# someone else\n');
  ok(s.tty(['uninstall', '--delete-data']));
  assert.deepEqual(tree(s.home), before);
});

test('a symlinked CLAUDE.md is written through and stays a link; private modes', t => {
  const s = setup(t);
  s.write('dot/CLAUDE.md', 'dotfiles\n');
  fs.mkdirSync(s.h('.claude'));
  fs.symlinkSync(s.h('dot/CLAUDE.md'), s.h('.claude/CLAUDE.md'));
  s.write('.zprofile', 'export TOKEN=abc\n');
  fs.chmodSync(s.h('.zprofile'), 0o600);
  const before = tree(s.home);
  ok(s.run(['--yes', '--no-open']));
  assert.ok(fs.lstatSync(s.h('.claude/CLAUDE.md')).isSymbolicLink());
  assert.match(s.read('dot/CLAUDE.md'), /^dotfiles\n\n<!-- modularos-engine:start -->/);
  const mode = rel => fs.statSync(s.h(rel)).mode & 0o777;
  assert.equal(mode('Library/Application Support/modularos-engine/manifest.json'), 0o600);
  assert.equal(mode('Library/Application Support/modularos-engine'), 0o700);
  assert.equal(mode('modularos-superagent'), 0o700);
  assert.equal(mode('.zprofile'), 0o600);
  ok(s.tty(['uninstall', '--delete-data']));
  assert.ok(fs.lstatSync(s.h('.claude/CLAUDE.md')).isSymbolicLink());
  assert.deepEqual(tree(s.home), before);
});

test('a home folder name never becomes shell code in .zprofile', t => {
  const s = setup(t);
  const odd = path.join(path.dirname(s.home), `c "q$(id)'x`);
  fs.mkdirSync(odd);
  const r = spawnSync(process.execPath, [path.join(path.dirname(s.home), 'repo', 'src', 'install.mjs'), '--yes', '--no-open'],
    { env: { PATH: '/usr/bin:/bin', HOME: odd, MODULAROS_ENGINE_DRY_OPEN: '1', MODULAROS_ENGINE_NO_LAUNCHD: '1', MODULAROS_ENGINE_NO_HELPER_BUILD: '1' }, encoding: 'utf8' });
  ok(r);
  const line = fs.readFileSync(path.join(odd, '.zprofile'), 'utf8').split('\n').find(l => l.startsWith('export'));
  assert.equal(line, 'export PATH="$HOME/.local/bin:$PATH"');
});

test('a block with unpaired markers is never guessed at; a cut never joins two lines', t => {
  const s = setup(t);
  s.write('.claude/CLAUDE.md', `before\n${START}\nUSER NOTES MID\n`);
  const r = s.run(['--yes', '--no-open']);
  ok(r);
  assert.match(r.stdout, /! skip ~\/\.claude\/CLAUDE\.md: its modularos block markers do not pair/);
  assert.equal(s.read('.claude/CLAUDE.md'), `before\n${START}\nUSER NOTES MID\n`);
  s.write('.codex/AGENTS.md', 'A\n');
  ok(s.run(['--yes', '--no-open']));
  const block = s.read('.codex/AGENTS.md').slice(3);
  s.write('.codex/AGENTS.md', `top\n${block}bottom\n`); // block moved between two lines by hand
  const u = s.tty(['uninstall', '--delete-data']);
  ok(u);
  assert.equal(s.read('.codex/AGENTS.md'), 'top\nbottom\n');
  assert.equal(s.read('.claude/CLAUDE.md'), `before\n${START}\nUSER NOTES MID\n`);
});

test('doctor says when settings.json is broken, and when company settings switch the rules or hooks off', t => {
  const s = setup(t);
  ok(s.run(['--yes', '--no-open']));
  const file = path.join(s.home, '.claude', 'settings.json');
  assert.match(s.run(['doctor']).stdout, /^ok: permission rules$/m);
  fs.writeFileSync(file, '{"a":1,}');
  assert.match(s.run(['doctor']).stdout, /^problem: ~\/\.claude\/settings\.json is not valid JSON, so Claude Code does not ask/m);
  fs.writeFileSync(path.join(s.home, '.claude', 'managed-settings.json'), '{"allowManagedPermissionRulesOnly":true,"allowManagedHooksOnly":true}');
  assert.equal(s.run(['doctor']).stdout.match(/^problem: company settings/gm).length, 2);
  s.write('.claude/managed-settings.json', '{}');
  s.write('.claude/managed-settings.d/10.json', '{"allowManagedPermissionRulesOnly":true}');
  assert.equal(s.run(['doctor']).stdout.match(/^problem: company settings/gm).length, 1);
});

test('doctor sees a missing program behind the command', t => {
  const s = setup(t);
  ok(s.run(['--yes', '--no-open']));
  fs.rmSync(s.h('.local/share/modularos-engine'), { recursive: true });
  assert.match(s.run(['doctor']).stdout, /problem: program ~\/\.local\/share\/modularos-engine is missing/);
});

// A loopback server on a free port of the test range; handler null = take a port and free it again.
async function serve(t, handler) {
  for (;;) {
    const srv = http.createServer(handler), port = 48990 + Math.floor(Math.random() * 9);
    try { await new Promise((res, rej) => srv.once('error', rej).listen(port, '127.0.0.1', res)); } catch { continue; }
    if (!handler) await new Promise(res => srv.close(res)); else t.after(() => srv.close());
    return port;
  }
}

test('background process: listed, plist in the manifest, no launchctl; uninstall --delete-data removes it with the queue', t => {
  const s = setup(t);
  const before = tree(s.home);
  assert.match(s.run(['--plan']).stdout, /  - add the background process ~\/Library\/LaunchAgents\/ai\.modularos\.engine\.plist/);
  ok(s.run(['--yes', '--no-open']));
  const plist = s.read('Library/LaunchAgents/ai.modularos.engine.plist');
  assert.match(plist, /<key>Label<\/key><string>ai\.modularos\.engine<\/string>/);
  assert.ok(plist.includes(`<string>${process.execPath}</string><string>${s.h('.local/share/modularos-engine/src/listener.mjs')}</string>`));
  assert.match(plist, /<key>RunAtLoad<\/key><true\/><key>KeepAlive<\/key><true\/>/);
  assert.doesNotMatch(plist, /MODULAROS|EnvironmentVariables/);
  const m = JSON.parse(s.read('Library/Application Support/modularos-engine/manifest.json'));
  assert.ok(Object.keys(m.entries).some(k => k.endsWith('/Library/LaunchAgents/ai.modularos.engine.plist')));
  ok(s.run(['--yes', '--no-open'])); // reinstall replaces its own plist
  s.write('Library/Application Support/modularos-engine/queue/0123456789ab.json', '{}\n');
  s.write('Library/Application Support/modularos-engine/queue/0123456789ac.json', '{"id":"0123456789ac","state":"undelivered"}\n');
  s.write('modularos-superagent/drafts/returned-0123456789ac.md', 'x\n');
  s.write('Library/Application Support/modularos-engine/say/0123456789ad.json', '{"id":"0123456789ad","ask":"Written in the app, not sent yet"}\n');
  const u = s.tty(['uninstall', '--delete-data']);
  ok(u);
  assert.match(u.stdout, /^2 unsent question\(s\), answer\(s\) or file\(s\) will not be sent any more$/m);
  assert.deepEqual(tree(s.home), before);
  assert.ok(!s.launchctlCalled(), 'launchctl was called');
});

test('the helper: copied from the package when prebuilt, otherwise one note', t => {
  const s = setup(t);
  assert.match(s.run(['--plan']).stdout, /  ! no helper: .*questions and files then show only in/);
  fs.mkdirSync(path.join(s.repo, 'helper/build/Helper.app/Contents/MacOS'), { recursive: true });
  fs.writeFileSync(path.join(s.repo, 'helper/build/Helper.app/Contents/MacOS/Helper'), 'bin');
  const r = s.run(['--yes', '--no-open']);
  ok(r);
  assert.match(r.stdout, /  - install the helper ~\/\.local\/share\/modularos-engine\/Helper\.app/);
  assert.doesNotMatch(r.stdout, /no helper/);
  assert.equal(s.read('.local/share/modularos-engine/Helper.app/Contents/MacOS/Helper'), 'bin');
});

test('a person at a terminal reads what it comes to in a few sentences; the marker and the list of files come with --plan', t => {
  const s = setup(t), short = s.tty([], 'n').stdout;
  assert.doesNotMatch(short, /modularos-generated|SKILL|copy the program/);
  assert.match(short, /~\/modularos-superagent[\s\S]*without asking each time\. Nothing goes to another person without your yes\.[\s\S]*uninstall[\s\S]*--plan[\s\S]*Install\? \[y\/N\]/);
  assert.ok(short.split('\n').length < 10, short);
  assert.match(s.tty(['--plan']).stdout, /^\[\[modularos-generated\]\]\n[\s\S]*copy the program to/);
});

test('home settings: the agent writes only in drafts/; private reads stay denied', t => {
  const s = setup(t);
  ok(s.run(['--yes', '--no-open']));
  const local = JSON.parse(s.read('modularos-superagent/.claude/settings.local.json')).permissions.deny;
  for (const r of ['base/**', 'prompts/**', 'inbox/**', 'state/**', '.claude/**', 'CLAUDE.md']) {
    assert.ok(local.includes(`Edit(/${s.h('modularos-superagent', r)})`), r);
  }
  assert.ok(!local.some(r => r.includes('drafts')));
  assert.ok(!local.some(r => r.startsWith('Write(')), 'Edit holds for every tool that writes; Claude Code warns that a rule named Write matches nothing');
  const deny = JSON.parse(s.read('modularos-superagent/.claude/settings.json')).permissions.deny;
  for (const r of [`Read(/${s.h('modularos-superagent/base/private')}/**)`]) assert.ok(deny.includes(r), r);
});

test('doctor names the four states: listener, helper and notifications, override, taken skill path', async t => {
  const s = setup(t);
  s.write('.claude/skills/ask/SKILL.md', 'someone else\n');
  ok(s.run(['--yes', '--no-open']));
  s.write('.codex/AGENTS.override.md', 'override\n');
  s.env.MODULAROS_ENGINE_PORT = String(await serve(t, null));
  let d = (await s.runAsync(['doctor'])).stdout;
  assert.match(d, /^problem: listener not running: /m);
  assert.match(d, /^problem: helper missing: /m);
  assert.match(d, /^problem: ~\/\.codex\/AGENTS\.override\.md shadows the block/m);
  assert.match(d, /^problem: ~\/\.claude\/skills\/ask\/SKILL\.md is not ours, so the path is taken/m);
  fs.mkdirSync(s.h('.local/share/modularos-engine/Helper.app'));
  assert.match(s.run(['doctor']).stdout, /^unknown: notifications/m);
  s.write('Library/Application Support/modularos-engine/helper.json', '{"notifications":"denied"}');
  assert.match(s.run(['doctor']).stdout, /^problem: notifications not allowed/m);
  s.write('Library/Application Support/modularos-engine/helper.json', '{"notifications":"allowed"}');
  s.env.MODULAROS_ENGINE_PORT = String(await serve(t, (q, r) => r.end('<html>')));
  assert.match((await s.runAsync(['doctor'])).stdout, /^problem: port \d+ is taken by another program/m);
  s.env.MODULAROS_ENGINE_PORT = String(await serve(t, (q, r) => r.end(q.url === '/v1/hello' ? '{"program":"modularos-c","v":1}' : '')));
  d = (await s.runAsync(['doctor'])).stdout;
  assert.match(d, /^ok: listener on 127\.0\.0\.1$/m);
  assert.match(d, /^ok: helper, notifications allowed$/m);
});

test('doctor: why nobody can reach this Mac, and that the rest happens by itself; the version of the app', { skip: process.platform === 'linux' }, async t => {
  const s = setup(t), root = path.dirname(s.home), net = o => fs.writeFileSync(path.join(root, 'tailnet.json'), JSON.stringify(o));
  s.env.MODULAROS_ENGINE_APP = path.join(root, 'moduleONE.app');
  ok(s.run(['--yes', '--no-open']));
  const V = JSON.parse(fs.readFileSync(path.join(REPO, 'package.json'), 'utf8')).version, listener = () => /^problem: (listener not running: .*)$/m.exec(s.run(['doctor']).stdout)[1];
  assert.equal(listener(), "listener not running: no answer on this computer's Tailscale address; wait ten seconds and look again, then run install again");
  for (const [network, says] of [['no-tailscale', 'Tailscale is not on this Mac. You and your teammates need it, in the same network: https://tailscale.com/download'], ['signed-out', 'Tailscale is off or signed out on this Mac. Open Tailscale and turn it on.'],
    ['needs-approval', "This Mac is waiting for approval in Tailscale. Ask whoever runs your team's Tailscale to approve you and this Mac."]]) {
    net({ self: null, peers: [], network });
    assert.equal(listener(), `listener not running: ${says} The rest happens by itself.`);
  }
  assert.ok(s.run(['doctor']).stdout.includes(`\nok: version ${V}\nnote: the app is not in Applications\n`));
  fakeApp(root, '3.4.0');
  assert.ok(s.run(['doctor']).stdout.includes(`\nok: version ${V}\nok: app 3.4.0\n`));
});

function fakeApp(dir, version) {
  fs.mkdirSync(path.join(dir, 'moduleONE.app', 'Contents'), { recursive: true });
  fs.writeFileSync(path.join(dir, 'moduleONE.app', 'Contents', 'Info.plist'), `<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>${version}</string></dict></plist>`);
}
test('app-install: an app that is there stays, and its version says how it gets the next one', { skip: process.platform === 'linux' }, t => {
  const { home } = setup(t), app = path.join(home, 'moduleONE.app'), run = () => { const r = spawnSync('/bin/sh', [path.join(REPO, 'scripts', 'app-install.sh'), '--to', home], { encoding: 'utf8', env: { PATH: '/usr/bin:/bin', HOME: home } }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
  for (const [v, says] of [['1.1.0-beta.7', 'This old one needs a click to update: the modularOS icon in the menu bar, then "Install Update" or "Check for Updates".'], ['3.4.0', 'It updates itself.'], ['10.0.0', 'It updates itself.']]) {
    fakeApp(home, v);
    const before = tree(app);
    assert.equal(run(), `The modularOS app is already here: ${v}. ${says}`);
    assert.deepEqual(tree(app), before);
  }
  // no version to read: nothing is promised about an update
  const broken = "The modularOS app is already here, but its version can't be read. If it doesn't open, move it to the Trash and run this again.";
  fakeApp(home, '');
  assert.equal(run(), broken);
  fs.rmSync(path.join(app, 'Contents', 'Info.plist'));
  assert.equal(run(), broken);
});

test('app open: fixed first prompt with a checked id', t => {
  const s = setup(t);
  ok(s.run(['--yes', '--no-open']));
  const app = (...a) => JSON.parse(spawnSync(s.h('.local/bin/modularos'), ['app', ...a], { env: s.env, encoding: 'utf8' }).stdout);
  for (const id of ['abc', '../0123456789', '0123456789AB', '0123456789abc', 'x 0123456789ab', '0123456789ab']) assert.deepEqual(app('open', id), { ok: false, error: 'unknown-id' });
  s.write('modularos-superagent/inbox/0123456789ab/meta.json', JSON.stringify({ id: '0123456789ab', from: { node: 'nB', login: 'b@x', name: 'Ben B', device: 'mac-b' }, state: 'waiting' }));
  const file = () => { const r = app('open', '0123456789ab'); assert.ok(r.ok); return r.dry; };
  assert.match(fs.readFileSync(file(), 'utf8'), /exec codex -s read-only -a on-request '\$superagent answer 0123456789ab'\n$/, 'answering: read-only sandbox');
  const manifest = 'Library/Application Support/modularos-engine/manifest.json';
  s.write(manifest, s.read(manifest).replace('"client": "codex"', '"client": "claude"'));
  s.env.MODULAROS_ENGINE_CLAUDE_APP = s.h('nowhere/Claude.app');
  assert.match(fs.readFileSync(file(), 'utf8'), /exec claude '\/superagent answer 0123456789ab'\n$/, 'no Claude app: Terminal');
  s.env.MODULAROS_ENGINE_CLAUDE_APP = s.home;
  const url = new URL(file());
  assert.deepEqual([url.protocol, url.searchParams.get('q'), url.searchParams.get('folder')], ['claude:', '/superagent answer 0123456789ab', s.h('modularos-superagent')]);
});

test('~/.claude/settings.json: the rules added once, everything else kept; broken JSON is left alone', t => {
  const s = setup(t), mine = { permissions: { allow: ['Bash(ls *)'], ask: ['Bash(rm *)'] }, env: { A: '1' } }, text = JSON.stringify(mine, null, 2) + '\n';
  s.write('.claude/settings.json', text);
  fs.chmodSync(s.h('.claude/settings.json'), 0o644);
  assert.match(s.run(['--plan']).stdout, /  - change the permission rules in ~\/\.claude\/settings\.json: let Claude Code and Codex use modularos without asking each time, and always ask before/);
  ok(s.run(['--yes', '--no-open']));
  ok(s.run(['--yes', '--no-open']));
  assert.deepEqual(JSON.parse(s.read('.claude/settings.json')), { ...mine, permissions: { allow: ['Bash(ls *)', ...ALLOW], ask: ['Bash(rm *)', ...ASK], deny: DENY } });
  assert.equal(fs.statSync(s.h('.claude/settings.json')).mode & 0o777, 0o644);
  ok(s.tty(['uninstall', '--delete-data']));
  assert.equal(s.read('.claude/settings.json'), text);
  s.write('.claude/settings.json', '{ broken');
  const r = s.run(['--yes', '--no-open']);
  ok(r);
  assert.match(r.stdout, /skip ~\/\.claude\/settings\.json: it is not valid JSON/);
  assert.equal(s.read('.claude/settings.json'), '{ broken');
});

test('the command and the ask skill of the app before 3.0 are taken over and not brought back; a changed skill stays', async t => {
  const s = setup(t);
  s.write('.local/bin/modularos', '#!/bin/bash\n# modularOS command for agents\n');
  s.write('.claude/skills/ask/SKILL.md', '---\nname: ask\n---\n<!-- modularOS /ask: installed by modularOS (x) -->\nmine now\n');
  const r = s.run(['--yes']);
  ok(r);
  assert.match(r.stdout, /  - replace the command ~\/\.local\/bin\/modularos\n/);
  assert.match(s.read('.local/bin/modularos'), /modularos-engine\/src\/cli\.mjs/);
  assert.match(r.stdout, /! skip ~\/\.claude\/skills\/ask: /);
  assert.match(s.read('.claude/skills/ask/SKILL.md'), /mine now/);
  ok(s.tty(['uninstall', '--delete-data']));
  assert.ok(!fs.existsSync(s.h('.local/bin/modularos')));
});

test('an app command typed at the engine names the right one', t => {
  const s = setup(t);
  ok(s.run(['--yes']));
  const r = spawnSync(s.h('.local/bin/modularos'), ['set', 'x'], { env: s.env, encoding: 'utf8' });
  assert.equal(r.status, 2);
  assert.match(r.stderr, /^That is an app command: use modularos-app set$/m);
});

test('--no-allow leaves out only what loosens; modularos permissions adds it, and only in a terminal', t => {
  const s = setup(t);
  ok(s.run(['--yes', '--no-allow']));
  assert.deepEqual(JSON.parse(s.read('.claude/settings.json')), { permissions: { ask: ASK, deny: DENY } });
  assert.doesNotMatch(s.read('.codex/rules/modularos.rules'), /decision="allow"/);
  assert.match(s.run(['doctor']).stdout, /^problem: \d+ permission rule\(s\) missing.*type modularos permissions in Terminal$/m);
  const r = s.run(['permissions'], 'y\n'); // from a conversation: a list, nothing written
  ok(r);
  assert.match(r.stdout, /  Claude Code, allow: Bash\(modularos \*\)\n[\s\S]*  Codex, allow: modularos collect\|[\s\S]*Only the person adds them: type modularos permissions in Terminal\./);
  assert.deepEqual(JSON.parse(s.read('.claude/settings.json')), { permissions: { ask: ASK, deny: DENY } });
  ok(s.run(['--yes'])); // installed again, by whomever: still without them
  assert.deepEqual(JSON.parse(s.read('.claude/settings.json')), { permissions: { ask: ASK, deny: DENY } });
  assert.doesNotMatch(s.read('.codex/rules/modularos.rules'), /decision="allow"/);
  const yes = s.tty(['permissions'], 'y');
  assert.match(yes.stdout, /Add them\? \[y\/N\]/);
  assert.match(yes.stdout, /Added\./);
  assert.deepEqual(JSON.parse(s.read('.claude/settings.json')), { permissions: PERMISSIONS });
  assert.match(s.run(['permissions']).stdout, /have all the modularOS rules/);
  ok(s.run(['--yes']));
  assert.deepEqual(JSON.parse(s.read('.claude/settings.json')), { permissions: PERMISSIONS });
  assert.match(s.run(['doctor']).stdout, /^ok: permission rules$/m);
});

test('an update that brings the delegate rule for Codex is no problem for somebody who sends no work', t => {
  const s = setup(t), rules = '.codex/rules/modularos.rules';
  ok(s.run(['--yes']));
  s.write(rules, s.read(rules).replace('"delegate",', '')); // the list of 3.2.0
  ok(s.run(['--refresh']));
  assert.doesNotMatch(/.*decision="allow".*/.exec(s.read(rules))[0], /"delegate"/, 'an update adds nothing that allows');
  assert.match(s.run(['doctor']).stdout, /^ok: permission rules$/m);
  s.write(`${DATA}/delegate/targets.json`, TARGETS);
  assert.match(s.run(['doctor']).stdout, /^problem: 1 permission rule\(s\) missing/m);
});

test('a client that refuses the rules does not break the install', t => {
  const s = setup(t);
  s.write('locked/settings.json', '{}\n');
  fs.mkdirSync(s.h('.claude'));
  fs.symlinkSync(s.h('locked/settings.json'), s.h('.claude/settings.json'));
  fs.chmodSync(s.h('locked'), 0o500);
  s.write('.codex/config.toml', 'approvals_reviewer = "auto_review"\n');
  const r = s.run(['--yes']);
  fs.chmodSync(s.h('locked'), 0o700);
  ok(r);
  assert.match(r.stdout, /^Installed, with the notes above\.$/m);
  assert.match(r.text, /Your client did not let me change its permission rules\. Type modularos permissions in Terminal/);
  assert.match(s.run(['doctor']).stdout, /^problem: Codex answers its own permission prompts/m);
});

// What delegate.mjs and the listener leave: a saved target, and work of another computer.
const DATA = 'Library/Application Support/modularos-engine', TARGETS = JSON.stringify({ default: 'mini', list: { mini: { node: 'nM', login: 'a@x', device: 'mini', name: 'Mac mini' } } });
const hook = s => ({ matcher: 'resume|fork', hooks: [{ type: 'command', command: `'${s.h('.local/bin/modularos')}' delegate hook`, asyncRewake: true, timeout: 86400 }] });

test('the hook of /delegate: only on a Mac that has a target, once, beside the ones of others; uninstall takes ours out', t => {
  const s = setup(t), theirs = { matcher: 'resume', hooks: [{ type: 'command', command: 'say hi' }] }, text = JSON.stringify({ hooks: { SessionStart: [theirs], Stop: [theirs] } }, null, 2) + '\n';
  const starts = () => JSON.parse(s.read('.claude/settings.json')).hooks.SessionStart;
  s.write('.claude/settings.json', text);
  ok(s.run(['--yes']));
  assert.deepEqual(starts(), [theirs]);
  s.write(`${DATA}/delegate/targets.json`, TARGETS);
  assert.match(s.run(['--plan']).stdout, /  - refresh the hook in ~\/\.claude\/settings\.json that brings finished work back/);
  for (const args of [['--yes'], ['--refresh'], ['--refresh']]) ok(s.run(args));
  assert.deepEqual(starts(), [theirs, hook(s)]);
  // one piece of work is still away, one came back, one never went; and here is work that another computer sent
  for (const [i, j] of [{ state: 'working' }, { state: 'done', fetched: true }, { state: 'not-sent' }, { state: 'done', fetched: true, size: 9 }, { state: 'done', fetched: true, size: 9, applied: true }].entries()) s.write(`${DATA}/delegate/${String(i).repeat(12)}/job.json`, JSON.stringify({ id: String(i).repeat(12), at: '2026-12-23', to: { node: 'nMini', login: 'a@x', device: 'Mac mini' }, ...j }));
  for (const i of '34') s.write(`${DATA}/delegate/${i.repeat(12)}/result/files/a.txt`, 'made there');
  s.write('modularos-work/0123456789ab/state.json', '{"state":"done"}');
  const u = s.run(['uninstall', '--yes']);
  ok(u);
  assert.match(u.stdout, /^1 piece\(s\) of work on another computer will not come back any more$\n^Mac mini doesn't answer, so work may go on there$/m);
  assert.match(u.stdout, /^finished work that is not in a project yet: moved to ~\/modularos-received\/work-333333333333$/m);
  assert.equal(s.read('modularos-received/work-333333333333/files/a.txt'), 'made there');
  assert.deepEqual(fs.readdirSync(s.h('modularos-received')), ['work-333333333333']);
  assert.ok(!fs.existsSync(s.h('modularos-work')));
  assert.equal(s.read('.claude/settings.json'), text);
  assert.ok(!fs.existsSync(s.h(DATA)));
});

test('uninstall stops the superagents that work without a window; one that is over is no news, the one it runs in is only named', t => {
  const s = setup(t), log = s.h('claude.log');
  ok(s.run(['--yes']));
  s.write('.local/bin/claude', `#!/bin/sh\necho "$*" >> '${log}'\ncase "$2" in\n  aaaaaaaa) echo stopped ;;\n  bbbbbbbb) echo "No session matching 'bbbbbbbb'. Run 'claude agents'" >&2; exit 1 ;;\n  *) echo broken >&2; exit 1 ;;\nesac\n`);
  fs.chmodSync(s.h('.local/bin/claude'), 0o755);
  s.write(`${DATA}/superagent.json`, JSON.stringify({ client: 'claude', bg: ['aaaaaaaa', 'bbbbbbbb', 'cccccccc', 'dddddddd'] }));
  s.env.CLAUDE_CODE_SESSION_ID = 'dddddddd-1111-2222-3333-444444444444';
  const u = s.run(['uninstall', '--yes']);
  ok(u);
  assert.deepEqual(s.read('claude.log').trim().split('\n'), ['stop aaaaaaaa', 'stop bbbbbbbb', 'stop cccccccc']);
  assert.deepEqual(u.stdout.split('\n').filter(l => /superagent (that|may)/.test(l)), ['stopped the superagent that worked without a window; its conversation stays in Claude Code',
    ...['cccccccc', 'dddddddd'].map(i => `a superagent may still work without a window; to stop it, type: claude stop ${i}`)]);
  assert.match(u.stdout, /Uninstalled\./);
});

test('editHook: moved in with a hook of the person, on and off; settings that are not JSON are named and stay', t => {
  const s = setup(t), edit = on => spawnSync(process.execPath, ['--input-type=module', '-e', `import { editHook } from ${JSON.stringify(path.join(s.repo, 'src', 'clients.mjs'))}; editHook(${on});`], { env: s.env, encoding: 'utf8' });
  const mine = { type: 'command', command: 'modularos delegate hook --mine' }, read = () => JSON.parse(s.read('.claude/settings.json'));
  assert.equal(edit(false).status, 0);
  assert.ok(!fs.existsSync(s.h('.claude')));
  assert.equal(edit(true).status, 0);
  assert.deepEqual(read(), { hooks: { SessionStart: [hook(s)] } });
  s.write('.claude/settings.json', JSON.stringify({ hooks: { SessionStart: [{ matcher: '', hooks: [mine, ...hook(s).hooks] }, { matcher: 'x' }] } }));
  assert.equal(edit(true).status, 0);
  assert.deepEqual(read().hooks.SessionStart, [{ matcher: '', hooks: [mine] }, { matcher: 'x' }, hook(s)]);
  assert.equal(edit(false).status, 0);
  assert.deepEqual(read().hooks.SessionStart, [{ matcher: '', hooks: [mine] }, { matcher: 'x' }]);
  s.write('.claude/settings.json', '{ broken');
  assert.match(edit(true).stderr, /~\/\.claude\/settings\.json is not valid JSON; fix it first/);
  assert.equal(s.read('.claude/settings.json'), '{ broken');
});

// ---- Linux, where the package also carries linux/ (apps/linux and the agents service). systemctl and the service are stand-ins;
// so is Ubuntu itself (helpers/as-linux.mjs), so they run on a Mac too.
const asLinux = w => { w.env.NODE_OPTIONS = `--import=${new URL('helpers/as-linux.mjs', import.meta.url)}`; return w; };
function linux(t, as = true) {
  const w = setup(t), root = path.dirname(w.repo), log = path.join(root, 'calls.log'), bin = path.join(root, 'bin', 'systemctl');
  fs.cpSync(path.join(REPO, '..', 'apps', 'linux', 'home'), path.join(w.repo, 'linux', 'home'), { recursive: true });
  fs.cpSync(path.join(REPO, '..', 'apps', 'linux', 'modularos-window'), path.join(w.repo, 'linux', 'modularos-window'));
  fs.writeFileSync(path.join(w.repo, 'linux', 'dockd.cjs'), `const fs = require('fs'), dir = process.env.HOME + '/.modular-context/dock';
fs.appendFileSync(${JSON.stringify(log)}, 'dockd ' + process.argv.slice(2).join(' ') + '\\n'); if (process.argv[3] === 'install') { fs.mkdirSync(dir, { recursive: true }); fs.writeFileSync(dir + '/dockd.log', ''); fs.writeFileSync(process.env.HOME + '/.claude/mc-dock-sessions.json', '{}'); }\n`);
  fs.writeFileSync(bin, `#!/bin/sh\necho "$@" >> '${log}'\n`, { mode: 0o755 });
  w.env.MODULAROS_ENGINE_SYSTEMCTL = bin;
  if (as) asLinux(w);
  const calls = () => { const s = fs.existsSync(log) ? fs.readFileSync(log, 'utf8').trim().split('\n') : []; fs.rmSync(log, { force: true }); return s; };
  return { ...w, calls };
}
const UNIT = '.config/systemd/user/modularos-engine.service', BOTH = 'modularos-engine modularos-window';
const OURS = [UNIT, '.config/systemd/user/modularos-window.service', '.config/autostart/ai.modularos.window.desktop', '.local/share/applications/ai.modularos.window.desktop', '.local/share/icons/hicolor/512x512/apps/ai.modularos.window.png'];

test('Linux: both services, the window in the menu and at sign-in; a second time changes nothing; uninstall leaves only the knowledge base', t => {
  const w = linux(t);
  w.write('.profile', 'export A=1\n');
  w.write('.claude/CLAUDE.md', 'Mine.\n');
  const before = tree(w.home);
  const r = w.run(['--yes', '--no-open']); ok(r);
  assert.deepEqual(w.calls(), ['--user daemon-reload', `--user enable ${BOTH}`, `--user restart ${BOTH}`, 'dockd hooks install --json --codex']);
  for (const f of OURS) assert.ok(fs.existsSync(w.h(f)), f);
  assert.match(w.read(UNIT), /^ExecStart="\/[^"@]+" %h\/\.local\/share\/modularos-engine\/src\/listener\.mjs$/m);
  assert.match(w.read(UNIT), /^KillMode=process$/m);
  assert.match(w.read(OURS[1]), /^ExecStart="\/[^"@]+" %h\/\.local\/share\/modularos-engine\/linux\/dockd\.cjs run$/m);
  // What an administrator has to add comes first, whole and once.
  assert.match(r.text, /The window: modularOS in the menu of your programs\nLaptops can't send work here yet[^]*sudo apt-get install bubblewrap socat\n[^]*sudo tee \/etc\/apparmor\.d\/bwrap[^]*sudo apparmor_parser -r \/etc\/apparmor\.d\/bwrap/);
  assert.ok(!fs.existsSync(w.h('Library')) && !fs.existsSync(w.h('.zprofile')) && !/LaunchAgent|[Hh]elper/.test(r.text), r.text);
  const once = tree(w.home), same = o => Object.fromEntries(Object.entries(o).filter(([k]) => !k.endsWith('manifest.json')));
  ok(w.run(['--yes', '--no-open']));
  assert.deepEqual(same(tree(w.home)), same(once));
  w.calls();
  // After an update the person's window and terminals stay; only the engine restarts, and update.mjs does that.
  ok(w.run(['--refresh']));
  assert.ok(w.calls().includes(`--user start ${BOTH}`));
  assert.match(w.run(['doctor']).text, /ok: service modularos-engine\nok: service modularos-window\n/);
  w.calls();
  ok(w.run(['uninstall', '--yes']));
  assert.deepEqual(w.calls(), [`--user disable --now ${BOTH}`, 'dockd hooks uninstall --json --codex', '--user daemon-reload']);
  fs.rmSync(w.h('modularos-superagent'), { recursive: true }); // the person's own; it stays on a Mac too
  assert.deepEqual(tree(w.home), before);
});

test('Linux: --shared runs the box, and an update keeps it; a mailbox started by hand stops the install before any change', async t => {
  const w = linux(t), before = tree(w.home);
  const old = http.createServer((q, r) => r.end('{"program":"modularos-box","v":1}'));
  await new Promise(done => old.listen(48999, '127.0.0.1', done));
  const r = await w.runAsync(['--yes', '--no-open', '--shared']);
  old.closeAllConnections(); await new Promise(done => old.close(done));
  assert.equal(r.status, 1);
  assert.match(r.text, /port 48999 is taken.*systemctl --user disable --now modularos-mailbox.*run this again; its letters stay/);
  assert.deepEqual(tree(w.home), before);
  const s = w.run(['--yes', '--no-open', '--shared']); ok(s);
  assert.match(s.text, /loginctl enable-linger/);
  for (const again of [['--refresh'], ['--yes', '--no-open']]) {
    assert.match(w.read(UNIT), /modularos-engine\/scripts\/box\.mjs --work$/m);
    ok(w.run(again));
  }
});

test('uninstall also ends a mailbox of ours that somebody started by hand: it would make its folders again', async t => {
  const w = setup(t); ok(w.run(['--yes', '--no-open']));
  const box = w.h('.local/share/modularos-engine/scripts/box.mjs');
  w.write('.local/share/modularos-engine/scripts/box.mjs', "console.log('on'); setInterval(() => {}, 1000);\n");
  const p = spawn(process.execPath, [box, '--work'], { env: w.env, stdio: ['ignore', 'pipe', 'ignore'] }), gone = new Promise(done => p.on('exit', (_, signal) => done(signal)));
  t.after(() => p.kill('SIGKILL'));
  await new Promise(done => p.stdout.once('data', done));
  ok(w.run(['uninstall', '--yes']));
  assert.equal(await Promise.race([gone, new Promise(done => setTimeout(done, 3000, 'still on').unref())]), 'SIGTERM');
});

test('Linux: a copy without its Linux part says so and installs the rest', t => {
  const w = asLinux(setup(t)), r = w.run(['--yes', '--no-open']);
  ok(r);
  assert.match(r.text, /no window and no background services/);
  assert.doesNotMatch(r.text, /The window:|Laptops/);
  assert.ok(!fs.existsSync(w.h('.config')));
});

test('a Mac takes the same package: nothing of Linux outside the program folder', { skip: process.platform !== 'darwin' }, t => {
  const w = linux(t, false), r = w.run(['--yes', '--no-open']);
  ok(r);
  assert.deepEqual(w.calls(), []);
  assert.ok(!fs.existsSync(w.h('.config')) && !fs.existsSync(w.h('.modular-context')) && fs.existsSync(w.h('Library/LaunchAgents/ai.modularos.engine.plist')));
  assert.doesNotMatch(r.text, /systemd|The window|Laptops/);
  assert.equal(w.run(['--shared', '--yes']).status, 1);
});
