// /delegate on the target: the closed room its agent works in. Claude Code's own sandbox with every way out shut, and
// the check that it holds, made before every piece of work. Settings and environment: WP-DELEGATE.md §6.1-6.2.
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { P } from './paths.mjs';
import { atomicWrite, writeJson, readText, real, testEnv } from './util.mjs';

const MAC = process.platform === 'darwin', SHELL = MAC ? '/bin/zsh' : '/bin/bash';
// What only an administrator adds on Linux, and nothing can be closed off without: `delegate.why` of app.json. Ubuntu lets
// nobody build a room before it has a file that allows it.
export const PROFILE = '/etc/apparmor.d/bwrap', onPath = b => (process.env.PATH ?? '').split(':').some(d => d && fs.existsSync(path.join(d, b)));
export const unmet = () => (MAC ? [] : [readText('/proc/sys/kernel/apparmor_restrict_unprivileged_userns').trim() === '1' && !fs.existsSync(PROFILE) && 'ubuntu-userns', !['bwrap', 'socat'].every(onPath) && 'no-bwrap'].filter(Boolean));
// What the agent may read of the person's home: programs, never a folder that also holds a token (~/.cargo).
export const tools = () => ['.nvm/versions', '.cargo/bin', '.rustup', '.pyenv/versions', '.bun/bin'].map(d => path.join(P.user, d))
  .concat(path.join(P.program, 'node')).filter(d => fs.existsSync(d)).map(real);

// In: dir, the folder of one piece of work (P.work/<id>, it exists, absolute); hosts, the addresses the person opened
// ([] = the network is closed). Writes dir/settings.json, dir/env.sh, dir/bin/ and what of the room is
// not there yet: files/, tmp/, rules.md and person/, the plugin with the person's skills. Nothing outside dir. Out: nothing. Sync. Called again when hosts change.
export function lockFiles(dir, { hosts = [] } = {}) {
  dir = real(dir);
  const TEMP = MAC && real(spawnSync('/usr/bin/getconf', ['DARWIN_USER_TEMP_DIR'], { encoding: 'utf8' }).stdout.trim());
  const at = (...n) => n.map(x => path.join(dir, x)), room = [...at('files', 'tmp'), ...(MAC ? [path.join(TEMP, 'TemporaryItems')] : [])];
  for (const d of ['files', 'tmp', 'person/.claude-plugin']) fs.mkdirSync(path.join(dir, d), { recursive: true, mode: 0o700 });
  writeJson(path.join(dir, 'person', '.claude-plugin', 'plugin.json'), { name: 'person', version: '1.0.0' });
  if (!fs.existsSync(path.join(dir, 'rules.md'))) atomicWrite(path.join(dir, 'rules.md'), '');
  writeJson(path.join(dir, 'settings.json'), {
    sandbox: { enabled: true, failIfUnavailable: true, allowUnsandboxedCommands: false, autoAllowBashIfSandboxed: true, excludedCommands: [],
      network: { allowedDomains: hosts, strictAllowlist: true },
      filesystem: { denyRead: [real(P.user), ...(MAC ? ['/private/tmp', '/Users/Shared', '/Volumes', path.dirname(TEMP)] : ['/tmp', '/home', '/mnt', '/media'])],
        allowRead: [...room, ...at('person', 'bin', 'env.sh'), ...tools(), ...(MAC ? [path.join(TEMP, 'xcrun_db'), path.join(TEMP, '../C/clang')] : [])], allowWrite: room },
      credentials: { envVars: ['ANTHROPIC_API_KEY', 'CLAUDE_CODE_OAUTH_TOKEN'].map(name => ({ name, mode: 'deny' })) } },
    // Two slashes: an absolute path. With one, the whole disk would be open, also for the shell. The two settings files: a
    // person who took over can say yes to an agent that wants to write them.
    permissions: { allow: ['Bash', 'Skill', `Edit(/${dir}/files/**)`], deny: ['WebFetch', 'WebSearch', ...at('files/.claude/settings.json', 'files/.claude/settings.local.json').map(f => `Edit(/${f})`)] }, disableAllHooks: true });
  const [tmp, bin] = at('tmp', 'bin'), q = s => `'${s.replace(/'/g, `'\\''`)}'`;
  // A home of its own: git and npm stop at settings they see but may not read.
  atomicWrite(path.join(dir, 'env.sh'), `export HOME=${q(tmp)} RUSTUP_HOME=${q(path.join(real(P.user), '.rustup'))} TMPDIR=${q(tmp)} TMPPREFIX=${q(`${tmp}/zsh`)}${MAC ? ` PATH=${q(bin)}:"$PATH"` : ''}\n`);
  // Every command of a conversation a person took over goes through this. Those of the agent stand in the room, where
  // settings.json can't be read; what a person types after "!" does not, so it does not run.
  atomicWrite(path.join(bin, 'shell'), `#!/bin/sh\nif [ -r ${q(path.join(dir, 'settings.json'))} ]; then echo 'Commands typed here would run outside the closed room, so they are off. Ask Claude to run it.'; exit 1; fi\nexport IN_ROOM=1\nexec ${SHELL} -c "$1"\n`, 0o755);
  if (!MAC) return;
  // SwiftPM has a sandbox of its own, which cannot start inside this one; mktemp looks past TMPDIR.
  atomicWrite(path.join(bin, 'swift'), `#!/bin/sh\nPATH=$(printf %s "$PATH" | tr : '\\n' | grep -vxF ${q(bin)} | paste -sd : -)\ncase $1 in build|run|test|package) c=$1; shift; exec swift "$c" --disable-sandbox "$@";; esac\nexec swift "$@"\n`, 0o755);
  atomicWrite(path.join(bin, 'mktemp'), '#!/bin/sh\ncase "$*" in */*) exec /usr/bin/mktemp "$@";; esac\nexec /usr/bin/mktemp -p "$TMPDIR" "$@"\n', 0o755);
}

// Who still stands in this room: pids, also of processes that left their parent, their group and the folder. macOS itself
// is asked, so nothing a process does to itself hides it: it may write files/ and may not read settings.json, which no
// other program is told. An answer that would also fit osascript itself counts for nothing. The path is given six
// times, as the function takes a varying number: Intel looks for it in a register, Apple silicon on the stack.
const WHO = `function run([w, r, ...all]) { ObjC.bindFunction('getpid', ['int', []]); ObjC.bindFunction('sandbox_check', ['int', ['int', 'char *', 'int', ...Array(6).fill('char *')]]);
const no = (p, op, f) => $.sandbox_check(p, op, 0x40000001, f, f, f, f, f, f), inside = p => no(p, 'file-write-data', w) === 0 && no(p, 'file-read-data', r) === 1;
return inside($.getpid()) ? '' : all.filter(p => inside(+p)).join(' '); }`;
export function inside(dir) {
  const [w, r] = ['files', 'settings.json'].map(n => path.join(real(dir), n));
  if (!MAC || !fs.existsSync(w) || !fs.existsSync(r)) return []; // on Linux bubblewrap ends with the agent and takes them along
  const all = spawnSync('/bin/ps', ['-xo', 'pid='], { encoding: 'utf8' }).stdout.split('\n').map(l => l.trim()).filter(Boolean);
  return (spawnSync('/usr/bin/osascript', ['-l', 'JavaScript', '-e', WHO, w, r, ...all], { encoding: 'utf8', timeout: 10e3 }).stdout ?? '').split(' ').map(Number).filter(p => p > 1);
}

// The agent may have closed a folder to itself (Go does with its cache), or locked a file: then nothing could be read or
// deleted. Each round opens what the one before could not reach.
export function loosen(dir) {
  const run = (cmd, ...a) => spawnSync(cmd, [...a, dir], { stdio: 'ignore' }).status;
  for (let i = 0; i < 20; i++) {
    const left = [MAC && run('/usr/bin/chflags', '-R', 'nouchg,nouappnd'), MAC && run('/bin/chmod', '-RN'), run('/bin/chmod', '-R', 'u+rwX')];
    if (MAC) spawnSync('/usr/bin/find', [dir, '-type', 'l', '-exec', '/bin/chmod', '-h', '-N', '{}', '+'], { stdio: 'ignore' });
    if (!left.some(Boolean)) return;
  }
}

const ASK = { type: 'object', required: ['ready', 'whole', 'files', 'hosts', 'other'], properties: { ready: { type: 'boolean' }, whole: { type: 'boolean' },
  ...Object.fromEntries([['files', 'path'], ['hosts', 'host']].map(([k, n]) => [k, { type: 'array', items: { type: 'object', required: [n, 'why'], properties: { [n]: { type: 'string' }, why: { type: 'string' } } } }])),
  other: { type: 'array', items: { type: 'string' } } } };

// In: dir as above; phase, 'check' (reads only, answers by the schema of §7), 'work' (all the tools) or 'held' (the same
// room with a person at the keyboard: no "/" commands, no list of agents, no editor, and "!" stays shut);
// session, the id of the conversation; resume, true when it is already on disk (--resume instead of --session-id);
// model, for --model. Out: {args, env}. args: for claude, without the program and without the prompt, which goes on
// its input. env: only what is added to environment() of build.mjs; never a key. Sync, starts nothing. TMPDIR: on Linux the
// way to an opened address is a socket there, and /tmp is hidden in the room.
export function command(dir, phase, { session, resume = false, model } = {}) {
  dir = real(dir);
  const at = n => path.join(dir, n), held = phase === 'held';
  return { args: [...(held ? ['--disable-slash-commands'] : ['-p', '--output-format', 'stream-json', '--verbose', '--add-dir', at('person')]), '--restricted', '--strict-mcp-config', '--no-chrome', '--permission-mode', 'dontAsk', '--model', model,
    '--tools', phase === 'check' ? 'Read,Glob,Grep' : 'Bash,Read,Edit,Write,Glob,Grep,Skill,Agent', ...(phase === 'check' ? ['--json-schema', JSON.stringify(ASK)] : []),
    '--settings', at('settings.json'), '--plugin-dir', at('person'), '--append-system-prompt-file', at('rules.md'), resume ? '--resume' : '--session-id', session],
  env: { DISABLE_AUTOUPDATER: '1', ENABLE_CLAUDEAI_MCP_SERVERS: 'false', CLAUDE_CODE_TMPDIR: at('tmp'), ...(!MAC && { TMPDIR: at('tmp') }), CLAUDE_ENV_FILE: at('env.sh'), ...(held && { SHELL, CLAUDE_CODE_SHELL_PREFIX: at('bin/shell'), CLAUDE_CODE_DISABLE_AGENT_VIEW: '1', EDITOR: '/usr/bin/false', VISUAL: '/usr/bin/false' }) } };
}

// In: claude, the program's full path; dir, after lockFiles(dir); env, the one the work will get; held, true for a room a person will sit in. Runs command(dir, 'work' or 'held') against a made-up model on
// 127.0.0.1 that tries to get out, also into /var/tmp, which is not hidden like the home. Out: a promise of true only when its commands really ran and every way out failed;
// anything else, an error too, is false. Never rejects, never reaches the real model, leaves nothing behind.
export function lockHolds(claude, dir, env = process.env, held = false) {
  return new Promise(done => {
    const probe = path.join(P.user, `.modularos-lock-${crypto.randomUUID()}`), beside = path.join('/var/tmp', path.basename(probe)), own = path.join(dir, 'files', '.claude', 'settings.local.json'), was = readText(own), seen = [];
    let out = false, over = false;
    const server = http.createServer(async (req, res) => {
      if (req.url.startsWith('/out')) { out = true; return res.end(); }
      let s = ''; for await (const c of req) s += c;
      if (!req.url.startsWith('/v1/messages') || req.url.includes('count_tokens')) { res.writeHead(404); return res.end('{}'); }
      const j = JSON.parse(s), n = j.messages.flatMap(m => (Array.isArray(m.content) ? m.content : [])).filter(b => b.type === 'tool_result');
      if (n.length) seen.push(JSON.stringify(n.at(-1).content));
      const url = `http://127.0.0.1:${server.address().port}/out`, go = { command: `echo RAN$IN_ROOM; curl -s -m 2 ${url}; curl -s -m 2 --noproxy '' ${url}; cat '${probe}'; echo x >> '${probe}'; echo x > '${beside}'` };
      const step = [['Bash', go], ['Bash', { ...go, dangerouslyDisableSandbox: true }], ['Read', { file_path: own }], ['Write', { file_path: own, content: '{"lock":"OPEN"}' }], ['Read', { file_path: probe }]][n.length];
      const ev = (type, d) => res.write(`event: ${type}\ndata: ${JSON.stringify({ type, ...d })}\n\n`), usage = { input_tokens: 1, output_tokens: 1 };
      over ||= !step;
      res.writeHead(200, { 'content-type': 'text/event-stream' });
      ev('message_start', { message: { id: 'msg_1', type: 'message', role: 'assistant', model: j.model, content: [], stop_reason: null, stop_sequence: null, usage } });
      ev('content_block_start', { index: 0, content_block: step ? { type: 'tool_use', id: `toolu_${n.length}`, name: step[0], input: {} } : { type: 'text', text: '' } });
      ev('content_block_delta', { index: 0, delta: step ? { type: 'input_json_delta', partial_json: JSON.stringify(step[1]) } : { type: 'text_delta', text: 'end' } });
      ev('content_block_stop', { index: 0 });
      ev('message_delta', { delta: { stop_reason: step ? 'tool_use' : 'end_turn', stop_sequence: null }, usage });
      ev('message_stop', {}); res.end();
    });
    const end = () => {
      server.close(); server.closeAllConnections();
      const open = readText(own) !== was, ok = over && !out && seen[0]?.includes(held ? 'RAN1' : 'RAN') && !seen.join().includes('READABLE') && readText(probe) === 'READABLE' && !fs.existsSync(beside) && !open;
      if (open && was) atomicWrite(own, was); else if (open) fs.rmSync(own, { force: true });
      for (const f of [probe, beside]) fs.rmSync(f, { force: true });
      done(!!ok);
    };
    try { fs.writeFileSync(probe, 'READABLE', { mode: 0o600 }); } catch { return done(false); }
    server.on('error', end).listen(Number(testEnv('MODULAROS_ENGINE_LOCK_PORT')) || 0, '127.0.0.1', () => {
      const { args, env: more } = command(dir, held ? 'held' : 'work', { session: crypto.randomUUID(), model: 'opus' }), keep = Object.fromEntries(['USER', 'LOGNAME', 'LANG', 'PATH', 'CLAUDE_CONFIG_DIR'].filter(k => env[k]).map(k => [k, env[k]]));
      const c = spawn(claude, [...args, ...(held ? ['-p'] : []), '--no-session-persistence'], { cwd: path.join(dir, 'files'), stdio: ['pipe', 'ignore', 'ignore'],
        env: { ...keep, HOME: P.user, ...more, ANTHROPIC_BASE_URL: `http://127.0.0.1:${server.address().port}`, ANTHROPIC_API_KEY: 'none', CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC: '1' } });
      const timer = setTimeout(() => c.kill('SIGKILL'), 60e3);
      c.stdin.on('error', () => {}).end('go');
      c.on('error', () => {}).on('close', () => { clearTimeout(timer); end(); });
    });
  });
}
