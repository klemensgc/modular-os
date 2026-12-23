// Installer tests. Each test gets its own temp dir with a repo copy (dummy skills and
// instructions) and a fake HOME; nothing opens, nothing touches the real home.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { spawnSync, execFile } from 'node:child_process';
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
  for (const s of ['superagent', 'ask', 'send-file']) {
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

const ASK = ['Bash(*modularos*answer*send*--text*)', 'Bash(*modularos*file*send*--re *)', 'Bash(*modularos*ask*send*--confirm*)', 'Bash(*modularos*trust*add*--answers*)', 'Bash(*modularos*people*link*--confirm*)', 'Bash(*modularos*install*--yes*)', 'Bash(*modularos*uninstall*--yes*)'];
const DENY = ['Bash(modularos app say*)', 'Bash(*/modularos app say*)', 'Bash(modularos app build*)', 'Bash(*/modularos app build*)'];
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
  assert.deepEqual(of('prompt'), ['"answer", "send"', '"file", "send", "--re"', '"ask", "send", "--confirm"', '"trust", "add"', '"people", "link", "--confirm"', '"install"', '"uninstall"']);
  assert.deepEqual(of('forbidden'), ['"app", "say"', '"app", "build"']);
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
  const u = s.tty(['uninstall', '--delete-data']);
  ok(u);
  assert.match(u.stdout, /^1 unsent question\(s\), answer\(s\) or file\(s\) will not be sent any more$/m);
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

test('home settings: the agent writes only in drafts/; private reads stay denied', t => {
  const s = setup(t);
  ok(s.run(['--yes', '--no-open']));
  const local = JSON.parse(s.read('modularos-superagent/.claude/settings.local.json')).permissions.deny;
  for (const r of ['base/**', 'prompts/**', 'inbox/**', 'state/**', '.claude/**', 'CLAUDE.md']) {
    for (const tool of ['Edit', 'Write']) assert.ok(local.includes(`${tool}(/${s.h('modularos-superagent', r)})`), `${tool} ${r}`);
  }
  assert.ok(!local.some(r => r.includes('drafts')));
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
