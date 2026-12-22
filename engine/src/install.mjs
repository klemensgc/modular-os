// install, uninstall, doctor, open. Every change install makes is recorded in the
// manifest (outside home) with the original bytes; uninstall works only from it (R8).
import fs from 'node:fs';
import path from 'node:path';
import readline from 'node:readline';
import { spawnSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { P, TOOL, WIRE, GENERATED, SKILL_MARK, SHELVES, LABEL, VERSION } from './paths.mjs';
import { atomicWrite, readJson, writeJson, sha256, now, out, io, say, fail, tildify, testing, launchd, domain, running } from './util.mjs';
import { block, editRules } from './clients.mjs';
import { RULES, ALLOW, codexRules, codexAllowed, codexReviewer, missing, allow } from './permissions.mjs';
import { migrating, migrate, migrated, oldDirs, hadPathBlock, OLD_MARK } from './migrate.mjs';
import { writeDenyRules } from './collect.mjs';
import { reindex } from './base.mjs';
import { openSession, q } from './open.mjs';
import { recover } from './update.mjs';
import { selfInfo, port, httpJson, listItems } from './tailnet.mjs';

const REPO = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const VALUE_FLAGS = ['--client'];
const read = f => (fs.existsSync(f) && fs.statSync(f).isFile() ? fs.readFileSync(f) : null);
const BLOCK = block('modularos-engine');
// The app before 3.0 owned the command and the ask skill; the engine takes both over. Unchanged skill texts of the app, by sha256.
const APP_COMMAND = '# modularOS command for agents';
const APP_SKILLS = ['6ba53d592c3ed8f0', 'bb5d36052d83864e', 'ac212166c99258a0', '0c903766f877bca9', 'b317df6866467568', '450454a33acca60e'];
const zprofile = () => path.join(P.user, '.zprofile');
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
function put(m, file, data, kind = 'file', mode = null) {
  try { file = fs.realpathSync(file); } catch {}
  mkdirs(m, path.dirname(file));
  const cur = read(file), old = cur && fs.statSync(file).mode & 0o777;
  let e = m.entries[file];
  if (!e) e = { kind, original: cur && !cur.includes(APP_COMMAND) ? cur.toString('base64') : null, mode: old, after: null, restorable: true };
  else if ((cur?.toString('base64') ?? null) !== e.original && (!cur || sha256(cur) !== e.after)) e.restorable = false; // changed by someone since
  m.entries[file] = { ...e, after: sha256(data) };
  writeJson(P.manifest, m); // before the file: an interrupted install knows it as ours, with its original
  atomicWrite(file, data, mode ?? old ?? undefined);
}

const putBlock = (m, file, body, pre = '') => put(m, file, BLOCK.put(String(read(file) ?? ''), body, pre), 'block');

function copyTree(m, from, to) {
  fs.rmSync(to, { recursive: true, force: true });
  mkdirs(m, path.dirname(to));
  m.entries[to] = { kind: 'dir' };
  writeJson(P.manifest, m);
  fs.cpSync(from, to, { recursive: true });
}

// --refresh: after an update (update.mjs), only the texts and the rules that ask; new rules that allow wait
// for `modularos permissions`.
export async function install(args) {
  const f = parse(args, ['--plan', '--yes', '--open', '--no-open', '--no-allow', '--refresh', '--client']);
  const client = f.client || readJson(P.manifest, null)?.client || (fs.existsSync(P.claudeDir) ? 'claude' : 'codex');
  const m = readJson(P.manifest, null) || { entries: {}, dirs: [] };
  // Once left out, the rules that allow come only through `modularos permissions`, which the person types.
  if (f.noAllow) m.noAllow = true;
  const noAllow = m.noAllow;
  // A file at our path that the manifest does not know is someone else's: leave it (R8).
  const foreign = file => fs.existsSync(file) && !String(read(file)).includes(APP_COMMAND) && !m.entries[file] && !m.entries[fs.realpathSync(file)];
  const putOwn = (file, text, fn, fresh) => {
    if (foreign(file)) return notes.push(`skip ${tildify(file)}: the file exists and is not ours. Move it away and run install again.`);
    add(`${fs.existsSync(file) ? 'replace' : 'add'} ${text}`, fn, fresh);
  };
  const putMarked = (file, body, pre, what) => {
    const cur = String(read(file) ?? ''), t = tildify(file);
    if (BLOCK.broken(cur)) return notes.push(`skip ${t}: its ${TOOL} block markers do not pair. Fix or remove them by hand, then run install again.`);
    add(!read(file) ? `create ${t} with ${what}` : BLOCK.has(cur) ? `refresh ${what} in ${t}` : `append ${what} to ${t}`,
      () => putBlock(m, file, body, pre), true);
  };
  const fetched = process.env.MODULAROS_ENGINE_FETCHED_NODE; // set by install.sh when it downloaded Node
  const given = process.env.MODULAROS_ENGINE_NODE; // install.sh: node as found on PATH, survives upgrades
  const node = fetched ? path.join(P.program, 'node', 'bin', 'node') : given && path.isAbsolute(given) ? given : process.execPath;
  const steps = [], notes = [];
  const add = (text, fn, fresh = false) => (fresh || !f.refresh) && steps.push([text, fn]);
  if (migrating()) add(`move your knowledge base, people and questions from ~/${WIRE} to ${tildify(P.home)}, and remove the version before 3.0`,
    () => { migrate(); m.dirs.push(...oldDirs()); });

  add(`create ${tildify(P.data)} (install manifest, exclusions)`, () => {
    mkdirs(m, P.data);
    fs.chmodSync(P.data, 0o700);
    m.entries[P.data] = { kind: 'dir' };
  });
  add(`copy the program to ${tildify(P.program)}${fetched ? ' with Node' : ''}`, () => {
    mkdirs(m, P.program);
    m.entries[P.program] = { kind: 'dir' };
    if (REPO !== P.program) for (const d of ['src', 'skills', 'home', 'scripts']) {
      if (fs.existsSync(path.join(REPO, d))) copyTree(m, path.join(REPO, d), path.join(P.program, d));
    }
    if (REPO !== P.program) for (const n of ['package.json', 'LICENSE']) if (fs.existsSync(path.join(REPO, n))) fs.copyFileSync(path.join(REPO, n), path.join(P.program, n));
    if (fetched) copyTree(m, fetched, path.join(P.program, 'node'));
  });
  putOwn(P.shim, `the command ${tildify(P.shim)}`, () => {
    put(m, P.shim, `#!/bin/sh\nexec ${q(node)} ${q(path.join(P.program, 'src', 'cli.mjs'))} "$@"\n`, 'file', 0o755);
  });
  const bin = path.dirname(P.shim);
  if (hadPathBlock() || !(process.env.PATH || '').split(':').includes(bin)) {
    // $HOME, not the literal path: a home folder name must never become shell code.
    putMarked(zprofile(), `export PATH="$HOME/${path.relative(P.user, bin)}:$PATH"`, '# ', `a marked block adding ${tildify(bin)} to PATH`);
  }
  for (const { dir } of P.skillDirs) {
    const file = path.join(dir, 'SKILL.md');
    const cur = String(read(file) ?? ''), ours = cur.includes(SKILL_MARK) || (migrating() && cur.includes(OLD_MARK)) || APP_SKILLS.includes(sha256(cur).slice(0, 16));
    if (fs.existsSync(dir) && !ours) {
      notes.push(`skip ${tildify(dir)}: the path is taken by ${tildify(file)}, which is not ours. ` +
        `To free it, remove that folder, then run install again.`);
      continue;
    }
    const name = path.basename(dir);
    add(`${fs.existsSync(dir) ? 'replace' : 'add'} skill ${tildify(dir)}`, () => copyTree(m, path.join(REPO, 'skills', name), dir), true);
  }
  const body = fs.readFileSync(path.join(REPO, 'home', 'block.md'), 'utf8');
  for (const file of [P.claudeGlobal, P.codexGlobal]) putMarked(file, body, '', 'a marked block');
  // The rules that ask always come; those that let commands run without asking are a piece of their own (--no-allow).
  const later = `Your client did not let me change its permission rules. Type ${TOOL} permissions in Terminal to add them.`;
  const guarded = fn => () => { try { fn(); } catch (e) { if (!['EPERM', 'EACCES', 'EROFS'].includes(e.code)) throw e; say(later); } };
  const without = noAllow ? '' : `let Claude Code and Codex use ${TOOL} without asking each time, and `;
  putOwn(P.codexRules, `${tildify(P.codexRules)}: ${without}always ask before an answer, or a file for a question, is sent`,
    guarded(() => put(m, P.codexRules, codexRules(f.refresh ? codexAllowed() : noAllow ? [] : undefined))), true);
  let settingsOk = true; try { readJson(P.claudeSettings, {}); } catch { settingsOk = false; }
  if (settingsOk) add(`change the permission rules in ${tildify(P.claudeSettings)}: ${without}always ask before an answer, or a file for a question, is sent`, guarded(() => {
    mkdirs(m, path.dirname(P.claudeSettings));
    editRules(noAllow || f.refresh ? RULES : { ...RULES, allow: ALLOW }, true);
  }), true);
  else notes.push(`skip ${tildify(P.claudeSettings)}: it is not valid JSON, so Claude Code will not ask before an answer is sent. Fix it and run install again.`);
  add(`create the home ${tildify(P.home)} (CLAUDE.md, AGENTS.md, base/, .claude/ with what may not be read or changed there)`, () => {
    mkdirs(m, P.home);
    fs.chmodSync(P.home, 0o700);
    const text = fs.readFileSync(path.join(REPO, 'home', 'INSTRUCTIONS.md'));
    atomicWrite(P.homeClaudeMd, text);
    atomicWrite(P.homeAgentsMd, text);
    for (const d of [...SHELVES.map(s => path.join(P.base, s)), P.prompts, P.inbox, P.drafts, P.state]) fs.mkdirSync(d, { recursive: true });
    if (!fs.existsSync(P.baseIndex)) reindex();
    writeDenyRules();
    // Kept apart from settings.json, which collect and exclude add rewrite: the agent writes only in drafts/.
    const ew = r => ['Edit', 'Write'].map(t => `${t}(/${path.join(P.home, r)})`);
    writeJson(P.homeSettingsLocal, { permissions: { ask: RULES.ask,
      deny: [...RULES.deny, ...[...['base', 'prompts', 'inbox', 'state', '.claude'].map(d => `${d}/**`), 'CLAUDE.md', 'AGENTS.md'].flatMap(ew)] } });
  }, true);
  const helperFrom = ['helper/build/Helper.app', 'Helper.app'].map(n => path.join(REPO, n)).find(p => fs.existsSync(p));
  const build = path.join(REPO, 'scripts', 'build-helper.sh');
  // The helper is built, installed and asked only for the account's own home, never for a relocated one (tests).
  const canBuild = !helperFrom && process.env.MODULAROS_ENGINE_NO_HELPER_BUILD !== '1' && !testing() && fs.existsSync(build) &&
    spawnSync('/bin/sh', ['-c', 'xcode-select -p && command -v swiftc'], { stdio: 'ignore' }).status === 0;
  if (helperFrom || canBuild) {
    add(`${helperFrom ? 'install' : 'build with swiftc and install'} the helper ${tildify(P.helperApp)} (notifications)`, () => {
      if (!helperFrom && spawnSync('/bin/sh', [build], { cwd: REPO, stdio: ['ignore', 'ignore', 'inherit'] }).status !== 0) {
        return say(`The helper did not build, so it is not installed; ${NO_HELPER}.`);
      }
      if (helperFrom !== P.helperApp) copyTree(m, helperFrom || path.join(REPO, 'helper', 'build', 'Helper.app'), P.helperApp);
    });
  } else notes.push(`no helper: there is no prebuilt Helper.app and no swiftc, so it is not installed; ${NO_HELPER}`);
  putOwn(P.launchAgent, `the background process ${tildify(P.launchAgent)} (LaunchAgent ${LABEL}: listener and daily collect, starts at login)`, () => {
    put(m, P.launchAgent, plist(node));
    launchd('bootout', `${domain()}/${LABEL}`); // a reinstall reloads the new plist
    let tries = 20; // bootout returns before the old process is gone; bootstrap fails until then
    while (launchd('bootstrap', domain(), P.launchAgent) > 0 && --tries) spawnSync('/bin/sleep', ['0.5']);
    if (!tries) say(`The background process did not start; ${TOOL} doctor shows the listener state.`);
    // The notification consent belongs to the install, not to the first question (R13); real home only. Last, because
    // it waits for a click: an install cut off here already receives questions.
    if (!testing() && fs.existsSync(P.helperApp)) spawnSync('/usr/bin/open', ['-W', '-n', '-a', P.helperApp, '--args', 'status'], { stdio: 'ignore', timeout: 90000 });
  });
  if (fs.existsSync(P.codexOverride)) notes.push(`note: ${tildify(P.codexOverride)} exists and hides the block from Codex (doctor reports it)`);
  if (f.open) add(`open the superagent in a new conversation with ${client}`);

  if (f.refresh) {
    if (!fs.existsSync(P.manifest)) fail('not installed');
    for (const [, fn] of steps) fn();
    return writeJson(P.manifest, m);
  }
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
  if (migrating()) say(migrated());
  if (f.open) say(openSession(client).text);
}

// Rules that are missing, after install --no-allow or an update that brought new ones. Only the person adds
// them, in their own terminal: an agent never loosens its own permissions.
export async function permissions(args) {
  parse(args, []);
  if (!fs.existsSync(P.manifest)) fail('not installed');
  const { claude, codex } = missing(), lines = [...Object.entries(claude).flatMap(([k, rules]) => rules.map(r => `  Claude Code, ${k}: ${r}`)), ...(codex.length ? [`  Codex, allow: ${TOOL} ${codex.join('|')}`] : [])];
  if (!lines.length) return out('Claude Code and Codex have all the modularOS rules.');
  out('With these rules Claude Code and Codex use modularOS without asking each time. An answer, or a file for a question, still needs your yes:', ...lines);
  if (!process.stdin.isTTY) return say(`Only the person adds them: type ${TOOL} permissions in Terminal.`);
  if (!(await ask('Add them? [y/N]'))) return say('Nothing changed.');
  allow();
  say('Added. They work in every conversation from now on.');
}

// Takes the program away. The home (knowledge base, questions), received files and the exclusions stay,
// so that a later install does not collect an excluded folder; only --delete-data removes them.
export async function uninstall(args) {
  const f = parse(args, ['--yes', '--delete-data']), here = process.stdin.isTTY && process.stdout.isTTY;
  // From a conversation only with --yes: Claude Code and Codex then ask the person. Data goes only from their terminal.
  if (!here && (f.deleteData || !f.yes)) fail(`${f.deleteData ? 'data is deleted' : 'uninstall runs'} only in your own terminal: type ${TOOL} uninstall there`);
  const m = readJson(P.manifest, null);
  if (!m) fail(`not installed: no manifest at ${tildify(P.manifest)}`);
  out(`${TOOL} uninstall`);
  // Nothing unsent goes without a word.
  let unsent = 0; try { unsent = listItems().filter(i => ['draft', 'approved', 'undelivered'].includes(i.state)).length; } catch {}
  if (unsent) say(`${unsent} unsent question(s), answer(s) or file(s) will not be sent any more`);
  const drop = f.deleteData || (!f.yes && fs.existsSync(P.home) && await ask(`Delete your knowledge base and questions in ${tildify(P.home)} too? [y/N]`));
  try { editRules({ ...RULES, allow: ALLOW }, false); } catch { say(`left ${tildify(P.claudeSettings)}: it is not valid JSON`); }
  if (Object.keys(m.entries).some(k => path.basename(k) === `${LABEL}.plist`)) launchd('bootout', `${domain()}/${LABEL}`);
  // A process left waiting would create the data folder again.
  for (const l of running(`${P.program}/src/`)) if (parseInt(l, 10) !== process.pid) { try { process.kill(parseInt(l, 10)); } catch {} }
  for (const s of ['next', 'prev']) fs.rmSync(`${P.program}.${s}`, { recursive: true, force: true });
  for (const [p, e] of Object.entries(m.entries).reverse()) {
    if (e.kind === 'dir') {
      const skill = read(path.join(p, 'SKILL.md'));
      if (skill && !String(skill).includes(SKILL_MARK)) { say(`left ${tildify(p)}: no longer ours`); continue; }
      const kept = p === P.data && !drop && fs.existsSync(P.exclusions);
      for (const n of kept ? fs.readdirSync(p) : []) if (n !== path.basename(P.exclusions)) fs.rmSync(path.join(p, n), { recursive: true, force: true });
      if (!kept) fs.rmSync(p, { recursive: true, force: true });
      say(kept ? `removed ${tildify(p)} except the list of excluded folders` : `removed ${tildify(p)}`);
      continue;
    }
    const cur = read(p);
    if (e.kind === 'file' || (e.restorable && cur && sha256(cur) === e.after)) {
      if (e.original == null) fs.rmSync(p, { force: true });
      else atomicWrite(p, Buffer.from(e.original, 'base64'), e.mode ?? undefined);
      say(`${e.original == null ? 'removed' : 'restored'} ${tildify(p)}`);
    } else if (cur) {
      const t = String(cur);
      if (!BLOCK.has(t) || BLOCK.broken(t)) { say(`left ${tildify(p)} unchanged: its block is gone or its markers do not pair`); continue; }
      atomicWrite(p, BLOCK.cut(t));
      say(`cut the block out of ${tildify(p)} (changed since install)`);
    }
  }
  if (drop) fs.rmSync(P.home, { recursive: true, force: true });
  if (fs.existsSync(P.home)) say(`left ${tildify(P.home)}: your knowledge base and questions`); else say(`removed ${tildify(P.home)}`);
  for (const d of [...m.dirs, P.home].sort((a, b) => b.length - a.length)) { try { fs.rmdirSync(d); } catch {} }
  say('Uninstalled.');
}

// GET /v1/hello on this Mac's Tailscale address, as a peer would ask.
async function listenerLine() {
  const me = selfInfo(), r = me?.ip && await httpJson({ ip: me.ip, port: port() }, 'GET', '/v1/hello', null, 1500);
  return r?.json?.program === WIRE ? `ok: listener on ${me.ip}`
    : r && r.status !== 403 ? `problem: port ${port()} is taken by another program, so the listener cannot start; quit that program`
    : `problem: listener not running: no answer on this Mac's Tailscale address; connect Tailscale, then run install again`;
}

export async function doctor() {
  const back = recover(), lines = [];
  const check = (ok, good, bad) => lines.push(ok ? `ok: ${good}` : `problem: ${bad}`);
  for (const { dir } of P.skillDirs) {
    const file = path.join(dir, 'SKILL.md'), t = read(file);
    check(t && String(t).includes(SKILL_MARK), `skill ${tildify(dir)}`, fs.existsSync(dir)
      ? `${tildify(file)} is not ours, so the path is taken; remove that folder and run install again`
      : `skill ${tildify(dir)} is missing; run install again`);
  }
  for (const file of [P.claudeGlobal, P.codexGlobal]) {
    check(BLOCK.has(String(read(file) ?? '')), `block in ${tildify(file)}`, `no ${TOOL} block in ${tildify(file)}; run install again`);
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
  if (!testing() && fs.existsSync(P.helperApp)) spawnSync('/usr/bin/open', ['-W', '-n', '-a', P.helperApp, '--args', 'status'], { stdio: 'ignore', timeout: 15000 });
  let st; try { st = readJson(P.helperState, {})?.notifications; } catch {}
  lines.push(!fs.existsSync(P.helperApp) ? `problem: helper missing: ${NO_HELPER}; install Xcode Command Line Tools and run install again`
    : st === 'allowed' ? 'ok: helper, notifications allowed'
    : st === 'denied' ? 'problem: notifications not allowed for the helper: allow them in System Settings > Notifications'
    : 'unknown: notifications (the helper has not reported whether they are allowed)');
  let gaps = null; try { const { claude, codex } = missing(); gaps = [...Object.values(claude).flat(), ...codex]; } catch {}
  check(gaps?.length === 0, 'permission rules', gaps ? `${gaps.length} permission rule(s) missing, so the client asks more often or not at all; type ${TOOL} permissions in Terminal`
    : `${tildify(P.claudeSettings)} is not valid JSON, so Claude Code does not ask before an answer is sent; fix it and run install again`);
  const company = {}, dir = P.claudeManaged.replace(/json$/, 'd');
  let parts = []; try { parts = fs.readdirSync(dir).filter(f => f.endsWith('.json')).sort().map(f => path.join(dir, f)); } catch {}
  for (const f of [P.claudeManaged, ...parts]) try { Object.assign(company, readJson(f, {})); } catch {}
  if (company.allowManagedPermissionRulesOnly) lines.push('problem: company settings of Claude Code switch our permission rules off, so it does not ask before an answer is sent; read each answer in the chat first');
  if (company.allowManagedHooksOnly || company.disableAllHooks) lines.push('problem: company settings of Claude Code switch hooks off, so the app does not see your agents');
  if (codexReviewer()) lines.push('problem: Codex answers its own permission prompts (approvals_reviewer in ~/.codex/config.toml), so its yes to an answer is not yours; answer in Claude Code, or remove that line');
  const u = readJson(P.update, {});
  lines.push(back ? `repaired: ${back}` : u.state === 'failed' ? `problem: ${VERSION} works, but the update to ${u.version} failed: ${u.why}; ${TOOL} update tries again` : `ok: version ${VERSION}${u.off ? `, automatic updates off (${TOOL} update on)` : ''}`);
  // The send log the person can read (plan 8): ids, recipients and sizes, never text.
  const sent = fs.existsSync(P.sentLog) ? fs.readFileSync(P.sentLog, 'utf8').trim().split('\n').filter(Boolean).slice(-5) : [];
  out(...lines, `sent log ${tildify(P.sentLog)}: ${sent.length ? 'last entries' : 'nothing sent yet'}`, ...sent.map(l => `  ${l}`));
}

export function open(args) {
  const f = parse(args, ['--client']);
  const m = readJson(P.manifest, null);
  if (!m || !fs.existsSync(P.home)) fail('not installed');
  out(openSession(f.client || m.client || 'claude').text);
}

const main = process.argv[1] && import.meta.url === pathToFileURL(fs.realpathSync(process.argv[1])).href;
if (main) {
  const [cmd, ...rest] = process.argv.slice(2);
  const fn = { uninstall, doctor, open, permissions }[cmd];
  try { await (fn ? fn(rest) : install(process.argv.slice(2))); } catch (e) {
    process.stderr.write(`${GENERATED}\n${TOOL}: ${e.message}\n`);
    process.exit(1);
  }
}
