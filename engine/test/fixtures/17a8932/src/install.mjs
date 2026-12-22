// install, uninstall, doctor, open. Every change install makes is recorded in the
// manifest (outside home) with the original bytes; uninstall works only from it (R8).
import fs from 'node:fs';
import path from 'node:path';
import readline from 'node:readline';
import { spawnSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { P, TOOL, GENERATED, BLOCK_START, BLOCK_END, SKILL_MARK, SHELVES, LABEL } from './paths.mjs';
import { atomicWrite, readJson, writeJson, sha256, now, out, io, tildify, testing, testEnv } from './util.mjs';
import { writeDenyRules } from './collect.mjs';
import { reindex } from './base.mjs';
import { selfInfo, port, httpJson, listItems } from './tailnet.mjs';

const REPO = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const VALUE_FLAGS = ['--client', '--question'];
const esc = s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const BLOCK_RE = new RegExp(`[^\\n]*${esc(BLOCK_START)}[\\s\\S]*?${esc(BLOCK_END)}`);
const read = f => (fs.existsSync(f) && fs.statSync(f).isFile() ? fs.readFileSync(f) : null);
const q = s => `'${String(s).replace(/'/g, `'\\''`)}'`;
const say = s => io.write(s + '\n');
const fail = msg => { throw new Error(msg); };
// Markers that do not pair (one start, one end, in that order) mean a hand-edited block: never guess.
const count = (t, m) => t.split(m).length - 1;
const broken = t => count(t, BLOCK_START) !== count(t, BLOCK_END) || count(t, BLOCK_START) > 1 || (t.includes(BLOCK_START) && !BLOCK_RE.test(t));
// Subcommands the agent may run without asking; install and uninstall are not among them.
const AGENT_CMDS = ['scope', 'collect', 'exclude', 'batch', 'base', 'search', 'inbox', 'people', 'ask', 'read', 'answer', 'file', 'guide', 'doctor', 'open'];
// The one question the person always gets, in every conversation and permission mode (ask wins over
// allow): their yes to what leaves because somebody else asked - an answer, or a file with it.
const ASK_RULES = [`Bash(*${TOOL}*answer*send*)`, `Bash(*${TOOL}*file*send*--re*)`];
function askRules(on) {
  const f = P.claudeSettings, has = fs.existsSync(f), raw = has ? fs.readFileSync(f, 'utf8') : '{}\n', s = JSON.parse(raw), nl = raw.endsWith('\n') ? '\n' : '';
  const indent = [2, 4, '\t', 0].find(i => JSON.stringify(s, null, i) + nl === raw) ?? 2; // the person's own formatting stays
  const ask = (s.permissions?.ask ?? []).filter(r => !ASK_RULES.includes(r)).concat(on ? ASK_RULES : []);
  s.permissions = { ...s.permissions, ask };
  if (!ask.length) delete s.permissions.ask;
  if (!Object.keys(s.permissions).length) delete s.permissions;
  if (!Object.keys(s).length) return fs.rmSync(f, { force: true });
  const text = JSON.stringify(s, null, has ? indent : 2) + nl;
  if (text === raw) return;
  const real = has ? fs.realpathSync(f) : f, mode = has ? fs.statSync(f).mode & 0o777 : 0o600;
  atomicWrite(real, text);
  fs.chmodSync(real, mode);
}
const zprofile = () => path.join(P.user, '.zprofile');
// launchd and the helper build only for the account's own home: a relocated HOME (tests) never
// reaches the real login session, even when a test forgets MODULAROS_C_NO_LAUNCHD.
const ownHome = () => !testing();
const launchd = (...a) => (process.env.MODULAROS_C_NO_LAUNCHD === '1' || !ownHome() ? null
  : spawnSync('launchctl', a, { stdio: 'ignore' }).status);
const domain = () => `gui/${process.getuid()}`;
const xml = s => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const plist = node => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>${LABEL}</string>
<key>ProgramArguments</key><array><string>${xml(node)}</string><string>${xml(path.join(P.program, 'src', 'listener.mjs'))}</string></array>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
</dict></plist>
`;
const NO_HELPER = `questions and files then show only in ${TOOL} inbox and in the superagent`;

function parse(args, known) {
  const f = {};
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (!known.includes(a)) fail(`unknown argument: ${a}`);
    const key = a.slice(2).replace(/-(\w)/g, (_, c) => c.toUpperCase());
    if (VALUE_FLAGS.includes(a)) { f[key] = args[++i]; if (!f[key]) fail(`${a} needs a value`); } else f[key] = true;
  }
  if (f.client && !['claude', 'codex'].includes(f.client)) fail('--client must be claude or codex');
  if (f.question && !/^[0-9a-f]{12}$/.test(f.question)) fail('bad question id');
  return f;
}

// One y/N question; anything but y/yes (or end of input) is no.
function ask(question) {
  io.write(question + ' ');
  return new Promise(resolve => {
    const rl = readline.createInterface({ input: process.stdin });
    let done = false;
    rl.once('line', l => { done = true; rl.close(); resolve(/^y(es)?$/i.test(l.trim())); });
    rl.once('close', () => { if (!done) { io.write('\n'); resolve(false); } });
  });
}

// mkdir -p that records every directory it created, so uninstall can remove exactly those.
// The manifest is saved before anything it lists is filled, so an interrupted install can be undone.
function mkdirs(m, dir) {
  const made = fs.mkdirSync(dir, { recursive: true });
  if (made) for (let d = dir; d.length >= made.length; d = path.dirname(d)) if (!m.dirs.includes(d)) m.dirs.push(d);
  if (made) writeJson(P.manifest, m);
}

// Write a file, keeping the bytes and mode it had before the first install.
// A symlinked file (dotfiles) is written through to its target, so the link survives.
function put(m, file, data, kind = 'file') {
  try { file = fs.realpathSync(file); } catch {}
  mkdirs(m, path.dirname(file));
  const cur = read(file), mode = cur && fs.statSync(file).mode & 0o777;
  let e = m.entries[file];
  if (!e) e = m.entries[file] = { kind, original: cur && cur.toString('base64'), mode, after: null, restorable: true };
  else if (e.after && (!cur || sha256(cur) !== e.after)) e.restorable = false; // changed by someone since
  atomicWrite(file, data);
  if (mode) fs.chmodSync(file, mode);
  e.after = sha256(data);
}

function withBlock(text, body, pre) {
  const block = `${pre}${BLOCK_START}\n${body.trim()}\n${pre}${BLOCK_END}`;
  if (BLOCK_RE.test(text)) return text.replace(BLOCK_RE, () => block);
  return text + (text === '' ? '' : text.endsWith('\n') ? '\n' : '\n\n') + block + '\n';
}
const putBlock = (m, file, body, pre = '') => put(m, file, withBlock(String(read(file) ?? ''), body, pre), 'block');

function copyTree(m, from, to) {
  fs.rmSync(to, { recursive: true, force: true });
  mkdirs(m, path.dirname(to));
  m.entries[to] = { kind: 'dir' };
  writeJson(P.manifest, m);
  fs.cpSync(from, to, { recursive: true });
}

// A new conversation with the superagent, for a click on a notification and the end of install: in the
// Claude app when it is there (the prompt is filled in, the person presses Enter), otherwise in Terminal.
// Codex gets its sandbox on the command line; answering a question it is read-only.
function openSession(client, question) {
  const prompt = (client === 'claude' ? '/superagent' : '$superagent') + (question ? ` answer ${question}` : '');
  const file = path.join(P.program, 'superagent.command'), dry = process.env.MODULAROS_C_DRY_OPEN === '1';
  if (client === 'claude' && fs.existsSync(testEnv('MODULAROS_C_CLAUDE_APP') ?? '/Applications/Claude.app')) {
    const url = `claude://code/new?folder=${encodeURIComponent(P.home)}&q=${encodeURIComponent(prompt)}`;
    if (dry) return url;
    if (spawnSync('/usr/bin/open', [url], { stdio: 'ignore' }).status === 0) return 'Opened a new conversation in the Claude app: press Enter there.';
  }
  const flags = client === 'codex' ? ` -s ${question ? 'read-only' : 'workspace-write'} -a on-request` : '';
  atomicWrite(file, `#!/bin/sh\ncd ${q(P.home)} || exit 1\nexport PATH=${q(path.dirname(P.shim))}:"$PATH"\nexec ${client}${flags} ${q(prompt)}\n`);
  fs.chmodSync(file, 0o755);
  if (dry) return file;
  if (spawnSync('/usr/bin/open', ['-a', 'Terminal', file], { stdio: 'ignore' }).status !== 0) fail('could not open Terminal');
  return `Opened a new Terminal in ${tildify(P.home)} with ${client}.`;
}

export async function install(args) {
  const f = parse(args, ['--plan', '--yes', '--no-open', '--client']);
  const client = f.client || (fs.existsSync(P.claudeDir) ? 'claude' : 'codex');
  const m = readJson(P.manifest, null) || { entries: {}, dirs: [] };
  // A file at our path that the manifest does not know is someone else's: leave it (R8).
  const foreign = file => fs.existsSync(file) && !m.entries[file] && !m.entries[fs.realpathSync(file)];
  const putOwn = (file, text, fn) => {
    if (foreign(file)) return notes.push(`skip ${tildify(file)}: the file exists and is not ours. Move it away and run install again.`);
    add(`${fs.existsSync(file) ? 'replace' : 'add'} ${text}`, fn);
  };
  const putMarked = (file, body, pre, what) => {
    const cur = String(read(file) ?? ''), t = tildify(file);
    if (broken(cur)) return notes.push(`skip ${t}: its ${TOOL} block markers do not pair. Fix or remove them by hand, then run install again.`);
    add(!read(file) ? `create ${t} with ${what}` : cur.includes(BLOCK_START) ? `refresh ${what} in ${t}` : `append ${what} to ${t}`,
      () => putBlock(m, file, body, pre));
  };
  const fetched = process.env.MODULAROS_C_FETCHED_NODE; // set by install.sh when it downloaded Node
  const given = process.env.MODULAROS_C_NODE; // install.sh: node as found on PATH, survives upgrades
  const node = fetched ? path.join(P.program, 'node', 'bin', 'node') : given && path.isAbsolute(given) ? given : process.execPath;
  const steps = [], notes = [];
  const add = (text, fn) => steps.push([text, fn]);

  add(`create ${tildify(P.data)} (install manifest, exclusions)`, () => {
    mkdirs(m, P.data);
    fs.chmodSync(P.data, 0o700);
    m.entries[P.data] = { kind: 'dir' };
  });
  add(`copy the program to ${tildify(P.program)}${fetched ? ' with Node' : ''}`, () => {
    mkdirs(m, P.program);
    m.entries[P.program] = { kind: 'dir' };
    if (REPO !== P.program) for (const d of ['src', 'skills', 'home', 'helper']) {
      if (fs.existsSync(path.join(REPO, d))) copyTree(m, path.join(REPO, d), path.join(P.program, d));
    }
    if (fetched) copyTree(m, fetched, path.join(P.program, 'node'));
  });
  putOwn(P.shim, `the command ${tildify(P.shim)}`, () => {
    put(m, P.shim, `#!/bin/sh\nexec ${q(node)} ${q(path.join(P.program, 'src', 'cli.mjs'))} "$@"\n`);
    fs.chmodSync(P.shim, 0o755);
  });
  const bin = path.dirname(P.shim);
  if (!(process.env.PATH || '').split(':').includes(bin)) {
    // $HOME, not the literal path: a home folder name must never become shell code.
    putMarked(zprofile(), `export PATH="$HOME/${path.relative(P.user, bin)}:$PATH"`, '# ', `a marked block adding ${tildify(bin)} to PATH`);
  }
  for (const { dir } of P.skillDirs) {
    const file = path.join(dir, 'SKILL.md');
    if (fs.existsSync(dir) && !String(read(file) ?? '').includes(SKILL_MARK)) {
      notes.push(`skip ${tildify(dir)}: the path is taken by ${tildify(file)}, which is not ours. ` +
        `To free it, remove that folder (for the old modularOS app: remove /ask there), then run install again.`);
      continue;
    }
    const name = path.basename(dir);
    add(`${fs.existsSync(dir) ? 'replace' : 'add'} skill ${tildify(dir)}`, () => copyTree(m, path.join(REPO, 'skills', name), dir));
  }
  const body = fs.readFileSync(path.join(REPO, 'home', 'block.md'), 'utf8');
  for (const file of [P.claudeGlobal, P.codexGlobal]) putMarked(file, body, '', 'a marked block');
  putOwn(P.codexRules, `${tildify(P.codexRules)} (${TOOL} runs without asking, except sending an answer or a file for a question)`,
    () => put(m, P.codexRules, `prefix_rule(pattern=["${TOOL}", ${JSON.stringify(AGENT_CMDS)}], decision="allow", justification="modularOS")\nprefix_rule(pattern=["${TOOL}", "answer", "send"], decision="prompt", justification="Sends this answer to a teammate")\nprefix_rule(pattern=["${TOOL}", "file", "send", "--re"], decision="prompt", justification="Sends this file to the person who asked")\n`));
  let settingsOk = true; try { readJson(P.claudeSettings, {}); } catch { settingsOk = false; }
  if (settingsOk) add(`add two rules to ${tildify(P.claudeSettings)}: always ask before an answer, or a file for a question, is sent`, () => { mkdirs(m, path.dirname(P.claudeSettings)); askRules(true); });
  else notes.push(`skip ${tildify(P.claudeSettings)}: it is not valid JSON, so Claude Code will not ask before an answer is sent. Fix it and run install again.`);
  add(`create the home ${tildify(P.home)} (CLAUDE.md, AGENTS.md, base/, .claude/settings.json deny rules, .claude/settings.local.json allowing ${TOOL})`, () => {
    mkdirs(m, P.home);
    fs.chmodSync(P.home, 0o700);
    const text = fs.readFileSync(path.join(REPO, 'home', 'INSTRUCTIONS.md'));
    atomicWrite(P.homeClaudeMd, text);
    atomicWrite(P.homeAgentsMd, text);
    for (const d of [...SHELVES.map(s => path.join(P.base, s)), P.prompts, P.inbox, P.drafts, P.state]) fs.mkdirSync(d, { recursive: true });
    if (!fs.existsSync(P.baseIndex)) reindex();
    writeDenyRules();
    // Kept apart from settings.json, which collect and exclude add rewrite: the agent writes only in drafts/.
    const rule = r => `//${path.join(P.home, r).replace(/^\/+/, '')}`, ew = r => [`Edit(${rule(r)})`, `Write(${rule(r)})`];
    writeJson(P.homeSettingsLocal, { permissions: { allow: [`Bash(${TOOL} *)`, ...ew('drafts/**')], ask: ASK_RULES,
      deny: [...['base', 'prompts', 'inbox', 'state', '.claude'].map(d => `${d}/**`), 'CLAUDE.md', 'AGENTS.md'].flatMap(ew) } });
  });
  const helperFrom = ['build/Helper.app', 'Helper.app'].map(n => path.join(REPO, 'helper', n)).find(p => fs.existsSync(p));
  const build = path.join(REPO, 'scripts', 'build-helper.sh');
  const canBuild = !helperFrom && process.env.MODULAROS_C_NO_HELPER_BUILD !== '1' && ownHome() && fs.existsSync(build) &&
    spawnSync('/bin/sh', ['-c', 'xcode-select -p && command -v swiftc'], { stdio: 'ignore' }).status === 0;
  if (helperFrom || canBuild) {
    add(`${helperFrom ? 'install' : 'build with swiftc and install'} the helper ${tildify(P.helperApp)} (notifications)`, () => {
      if (!helperFrom && spawnSync('/bin/sh', [build], { cwd: REPO, stdio: ['ignore', 'ignore', 'inherit'] }).status !== 0) {
        return say(`The helper did not build, so it is not installed; ${NO_HELPER}.`);
      }
      copyTree(m, helperFrom || path.join(REPO, 'helper', 'build', 'Helper.app'), P.helperApp);
      // The notification consent belongs to the install, not to the first question (R13); real home only.
      if (ownHome()) spawnSync('/usr/bin/open', ['-W', '-n', '-a', P.helperApp, '--args', 'status'], { stdio: 'ignore', timeout: 120000 });
    });
  } else notes.push(`no helper: there is no prebuilt Helper.app and no swiftc, so it is not installed; ${NO_HELPER}`);
  putOwn(P.launchAgent, `the background process ${tildify(P.launchAgent)} (LaunchAgent ${LABEL}: listener and daily collect, starts at login)`, () => {
    put(m, P.launchAgent, plist(node));
    launchd('bootout', `${domain()}/${LABEL}`); // a reinstall reloads the new plist
    let tries = 20; // bootout returns before the old process is gone; bootstrap fails until then
    while (launchd('bootstrap', domain(), P.launchAgent) > 0 && --tries) spawnSync('/bin/sleep', ['0.5']);
    if (!tries) say(`The background process did not start; ${TOOL} doctor shows the listener state.`);
  });
  if (fs.existsSync(P.codexOverride)) notes.push(`note: ${tildify(P.codexOverride)} exists and hides the block from Codex (doctor reports it)`);
  if (!f.noOpen) add(`open the superagent in a new conversation with ${client}`);

  out(`${TOOL} install plan`,
    `Superagent runs in: ${client === 'claude' ? 'Claude Code' : 'Codex'} (change with --client claude|codex)`,
    ...steps.map(([t]) => `  - ${t}`), ...notes.map(n => `  ! ${n}`));
  if (f.plan) return;
  if (!f.yes && !(await ask('Install? [y/N]'))) return say('Nothing changed.');
  for (const [, fn] of steps) {
    if (!fn) continue;
    fn();
    Object.assign(m, { client, installed: now().toISOString() });
    writeJson(P.manifest, m); // after every step, so a failed install can still be uninstalled
  }
  say(`Installed${notes.length ? ', with the notes above' : ''}.`);
  if (!f.noOpen) say(openSession(client));
}

export async function uninstall(args) {
  const f = parse(args, ['--all', '--yes']);
  // Only the person, in their own terminal: an agent's shell has no terminal, so a rule that
  // lets the agent run modularos-c can never delete the base or the exclusions.
  if (!process.stdin.isTTY || !process.stdout.isTTY) fail(`uninstall runs only in your own terminal: type ${TOOL} uninstall there`);
  const m = readJson(P.manifest, null);
  if (!m) fail(`not installed: no manifest at ${tildify(P.manifest)}`);
  out(`${TOOL} uninstall`);
  // Nothing unsent goes without a word: the queue and returned drafts go with the data (R8, no copies).
  let unsent = 0; try { unsent = listItems().filter(i => ['draft', 'approved', 'undelivered'].includes(i.state)).length; } catch {}
  const returned = fs.existsSync(P.drafts) ? fs.readdirSync(P.drafts).filter(n => n.startsWith('returned-')).length : 0;
  if (unsent || returned) say(`deleting ${unsent} unsent question(s) or answer(s) and ${returned} returned draft(s) with the rest`);
  const dropBase = f.all || (!f.yes && fs.existsSync(P.base) && await ask('Delete the knowledge base too? [y/N]'));
  try { askRules(false); } catch { say(`left ${tildify(P.claudeSettings)}: it is not valid JSON`); }
  if (Object.keys(m.entries).some(k => path.basename(k) === `${LABEL}.plist`)) launchd('bootout', `${domain()}/${LABEL}`);
  for (const [p, e] of Object.entries(m.entries).reverse()) {
    if (e.kind === 'dir') {
      const skill = read(path.join(p, 'SKILL.md'));
      if (skill && !String(skill).includes(SKILL_MARK)) { say(`left ${tildify(p)}: no longer ours`); continue; }
      fs.rmSync(p, { recursive: true, force: true });
      say(`removed ${tildify(p)}`);
      continue;
    }
    const cur = read(p);
    if (e.kind === 'file' || (e.restorable && cur && sha256(cur) === e.after)) {
      if (e.original == null) fs.rmSync(p, { force: true });
      else { atomicWrite(p, Buffer.from(e.original, 'base64')); if (e.mode) fs.chmodSync(p, e.mode); }
      say(`${e.original == null ? 'removed' : 'restored'} ${tildify(p)}`);
    } else if (cur) {
      const t = String(cur), c = BLOCK_RE.exec(t);
      if (!c || broken(t)) { say(`left ${tildify(p)} unchanged: its block is gone or its markers do not pair`); continue; }
      // The block with its line end, plus the blank line install put before it: never two lines joined.
      const a = c.index - (t.slice(c.index - 2, c.index) === '\n\n' ? 1 : 0), b = c.index + c[0].length;
      atomicWrite(p, t.slice(0, a) + t.slice(t[b] === '\n' ? b + 1 : b));
      say(`cut the block out of ${tildify(p)} (changed since install)`);
    }
  }
  if (fs.existsSync(P.home)) {
    for (const n of fs.readdirSync(P.home)) if (dropBase || n !== 'base') fs.rmSync(path.join(P.home, n), { recursive: true, force: true });
    say(dropBase ? `removed ${tildify(P.home)}` : `removed ${tildify(P.home)} except base/`);
  }
  for (const d of [...m.dirs, P.home].sort((a, b) => b.length - a.length)) { try { fs.rmdirSync(d); } catch {} }
  say('Uninstalled.');
}

// GET /v1/hello on this Mac's Tailscale address, as a peer would ask.
async function listenerLine() {
  const me = selfInfo(), r = me?.ip && await httpJson({ ip: me.ip, port: port() }, 'GET', '/v1/hello', null, 1500);
  return r?.json?.program === TOOL ? `ok: listener on ${me.ip}`
    : r && r.status !== 403 ? `problem: port ${port()} is taken by another program, so the listener cannot start; quit that program`
    : `problem: listener not running: no answer on this Mac's Tailscale address; connect Tailscale, then run install again`;
}

export async function doctor() {
  const lines = [];
  const check = (ok, good, bad) => lines.push(ok ? `ok: ${good}` : `problem: ${bad}`);
  for (const { dir } of P.skillDirs) {
    const file = path.join(dir, 'SKILL.md'), t = read(file);
    check(t && String(t).includes(SKILL_MARK), `skill ${tildify(dir)}`, fs.existsSync(dir)
      ? `${tildify(file)} is not ours, so the path is taken; remove that folder and run install again`
      : `skill ${tildify(dir)} is missing; run install again`);
  }
  for (const file of [P.claudeGlobal, P.codexGlobal]) {
    check(String(read(file) ?? '').includes(BLOCK_START), `block in ${tildify(file)}`, `no ${TOOL} block in ${tildify(file)}; run install again`);
  }
  check(!fs.existsSync(P.codexOverride), `no ${tildify(P.codexOverride)}`,
    `${tildify(P.codexOverride)} shadows the block: Codex ignores ${tildify(P.codexGlobal)}; move the block into it or remove it`);
  check(fs.existsSync(P.shim), `command ${tildify(P.shim)}`, `command ${tildify(P.shim)} is missing; run install again`);
  check(fs.existsSync(path.join(P.program, 'src', 'cli.mjs')), `program ${tildify(P.program)}`, `program ${tildify(P.program)} is missing; run install again`);
  check(fs.existsSync(P.manifest), `install manifest`, `no install manifest at ${tildify(P.manifest)}; run install again`);
  check(fs.existsSync(P.home), `home ${tildify(P.home)}`, `home ${tildify(P.home)} is missing; run install again`);
  lines.push(await listenerLine());
  // The helper writes {"notifications":"allowed"|"denied"} to the data dir; asked again now (real home only),
  // so a later change in System Settings shows.
  if (ownHome() && fs.existsSync(P.helperApp)) spawnSync('/usr/bin/open', ['-W', '-n', '-a', P.helperApp, '--args', 'status'], { stdio: 'ignore', timeout: 15000 });
  let st; try { st = readJson(P.helperState, {})?.notifications; } catch {}
  lines.push(!fs.existsSync(P.helperApp) ? `problem: helper missing: ${NO_HELPER}; install Xcode Command Line Tools and run install again`
    : st === 'allowed' ? 'ok: helper, notifications allowed'
    : st ? 'problem: notifications not allowed for the helper: allow them in System Settings > Notifications'
    : 'unknown: notifications (the helper has not reported whether they are allowed)');
  // The send log the person can read (plan 8): ids, recipients and sizes, never text.
  const sent = fs.existsSync(P.sentLog) ? fs.readFileSync(P.sentLog, 'utf8').trim().split('\n').filter(Boolean).slice(-5) : [];
  out(...lines, `sent log ${tildify(P.sentLog)}: ${sent.length ? 'last entries' : 'nothing sent yet'}`, ...sent.map(l => `  ${l}`));
}

export function open(args) {
  const f = parse(args, ['--question', '--client']);
  const m = readJson(P.manifest, null);
  if (!m || !fs.existsSync(P.home)) fail('not installed');
  out(openSession(f.client || m.client || 'claude', f.question));
}

const main = process.argv[1] && import.meta.url === pathToFileURL(fs.realpathSync(process.argv[1])).href;
if (main) {
  const [cmd, ...rest] = process.argv.slice(2);
  const fn = { uninstall, doctor, open }[cmd];
  try { await (fn ? fn(rest) : install(process.argv.slice(2))); } catch (e) {
    process.stderr.write(`${GENERATED}\n${TOOL}: ${e.message}\n`);
    process.exit(1);
  }
}
