// The knowledge base built in the background, after the person's click in the app (`modularos app build`) and never
// without it. The listener does the work itself: it collects the prompts, gives the person's own client one batch at a
// time on its input, and writes what comes back. The client gets no commands, no web and no connectors, because old
// prompts hold other people's text too. build.json is there while it runs or needs the person.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { P, GENERATED } from './paths.mjs';
import { readJson, writeJson, readText, now, testing, testEnv, unmark } from './util.mjs';
import { collect } from './collect.mjs';
import { start } from './start.mjs';
import { nodeFiles, parseNode, tilde, applyChanges } from './base.mjs';
import { openProjects, nextBatch, commitBatch, printBatch } from './batch.mjs';
import { installedClient, claudeApp } from './open.mjs';

const PER_PROJECT = 3, BASE_CHARS = 40000; // the newest batches of each of the 10 projects; the rest waits for a conversation
const reply = () => path.join(P.state, 'build-reply.txt');
const OFF = ['shell_tool', 'unified_exec', 'apps', 'plugins', 'browser_use', 'computer_use', 'image_generation', 'view_image', 'goals', 'multi_agent', 'hooks'];
const COMMAND = {
  claude: () => ['-p', '--safe-mode', '--tools', '', '--strict-mcp-config', '--no-session-persistence', '--permission-mode', 'dontAsk', '--model', 'sonnet', '--output-format', 'json'],
  // Without the person's rules: ours let `modularos` out of the sandbox. -c takes also names that a version does not know.
  codex: file => ['exec', '--json', '--ephemeral', '--skip-git-repo-check', '--ignore-user-config', '--ignore-rules', '-s', 'read-only',
    '-c', `features={${OFF.map(f => `${f}=false`).join(',')}}`, '-c', 'web_search="disabled"', '-c', 'project_doc_max_bytes=0', '-o', file, '-'],
};
// What the person has to do, by the words of the client's error. Anything else is tried once more, then "failed".
const NEEDS = {
  'old-client': /unknown option|unexpected argument/i,
  'sign-in': /not logged in|no_credential|\/login\b|authentication_error|\b401\b/i,
  limit: /hit your [\w -]*limit|usage[ _]limit|limit reached|quota|\b429\b/i,
};
// All that goes along. No API keys: nothing is billed to one without a word.
const ENV = ['USER', 'LOGNAME', 'PATH', 'LANG', 'TMPDIR', 'CLAUDE_CONFIG_DIR', 'CODEX_HOME', ...['http_proxy', 'https_proxy', 'all_proxy', 'no_proxy'].flatMap(k => [k, k.toUpperCase()])];

// For app.json. No build.json: an analysis in a conversation counts too. "ready" with done < total: the person stopped it.
export function buildState() {
  const { state, projects = [], total = 0, need } = readJson(P.build, {});
  return state ? { state, done: total - projects.length, total, need } : { state: fs.existsSync(P.analysedState) ? 'ready' : 'idle' };
}

const kills = new Set();
let job = null, halted = false;
// In a process group of its own, so that everything the client started ends with it.
export function run(cmd, args, env, input, ms) {
  return new Promise(done => {
    if (halted) return done({});
    const c = spawn(cmd, args, { cwd: fs.existsSync(P.home) ? P.home : P.user, env, detached: true }), r = { out: '', err: '' };
    const kill = () => { try { process.kill(-c.pid, 'SIGKILL'); } catch {} };
    const timer = setTimeout(kill, ms), end = code => { clearTimeout(timer); kills.delete(kill); done({ ...r, code }); };
    kills.add(kill);
    c.stdout.setEncoding('utf8').on('data', d => { r.out += d; });
    c.stderr.setEncoding('utf8').on('data', d => { r.err += d; });
    c.stdin.on('error', () => {}).end(input);
    c.on('error', e => end(e.code)).on('close', end);
  });
}

// The background process has only macOS's own PATH; the person's shell knows where their client and its folder are, and
// their proxy. Written down for open.mjs: whether Terminal knows the client. No answer from the shell says nothing.
export async function environment() {
  const shell = testing() ? testEnv('MODULAROS_ENGINE_SHELL') : os.userInfo().shell, r = shell && await run(shell, ['-ilc', '/usr/bin/env'], process.env, '', 10e3);
  const all = { ...process.env, ...Object.fromEntries((r?.out ?? '').split('\n').map(l => [l.split('=', 1)[0], l.slice(l.indexOf('=') + 1)])) };
  // Linux: before the system's own, which may have an old one that nobody updates.
  all.PATH = (process.platform === 'darwin' ? [all.PATH, path.dirname(P.shim)] : [path.dirname(P.shim), all.PATH]).join(':');
  for (const k of ['CLAUDE_CONFIG_DIR', 'CODEX_HOME']) if (all[k]) process.env[k] = all[k]; // collecting reads there too
  if (/^PATH=/m.test(r?.out)) writeJson(P.listenerState, { ...readJson(P.listenerState, {}), terminal: all.PATH.split(':').some(d => fs.existsSync(path.join(d, installedClient() ?? 'claude'))) });
  return { HOME: P.user, ...Object.fromEntries(ENV.filter(k => all[k]).map(k => [k, all[k]])) };
}

// The client's full path, as the person's shell would find it.
export const found = (client, env) => env.PATH.split(':').map(d => path.join(d, client)).find(f => fs.existsSync(f));

// Listener, once an hour: somebody may have Claude Code only inside the Claude app.
export const lookForClient = async () => { if (claudeApp() && !job) await environment(); };

// {text} or {need}: undefined when nobody knows why. file: where Codex leaves its answer; two at one moment need two.
export async function ask(client, env, prompt, ms = Number(testEnv('MODULAROS_ENGINE_BUILD_MS')) || 300e3, file = reply()) {
  const r = await run(client, COMMAND[client](file), env, prompt, ms);
  let j = null; try { j = JSON.parse(r.out); } catch {}
  const text = client === 'codex' ? readText(file) : j?.result;
  fs.rmSync(file, { force: true });
  if (r.code === 0 && !j?.is_error && text) return { text };
  const said = `${r.err}\n${r.out}`.replace(/^\{"type":"item\..*$/gm, ''); // not what the model wrote
  return { need: r.code === 'ENOENT' ? 'no-client' : Object.keys(NEEDS).find(k => NEEDS[k].test(said)) };
}

// The nodes the model sees: those of this project first, as many as fit. Never private/.
function visible(project) {
  const all = nodeFiles().filter(f => !f.startsWith('private/')).map(f => [f, readText(path.join(P.base, f))]), here = t => t.includes(`folder: ${tilde(project)}}`);
  let room = BASE_CHARS;
  return new Map(all.sort((a, b) => here(b[1]) - here(a[1])).filter(([, t]) => (room -= t.length) > 0));
}
// Nobody looks at it before it is written: it never removes a node, and changes only one that it saw, that is still
// the same and that the person has not confirmed. One that is gone meanwhile (excluded, removed) does not come back.
// last: the second try; a node that cannot be saved is left out, the others are kept.
function save(id, seen, text, last) {
  const { nodes } = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1));
  if (!Array.isArray(nodes)) throw new Error('there is no list "nodes"');
  const free = n => { const old = readText(path.join(P.base, String(n?.path))); return old === (seen.get(n?.path) ?? '') && parseNode(old)?.status !== 'confirmed'; };
  const good = nodes.filter(free).map(n => ({ ...n, status: 'hypothesis' }));
  if (last && good.length && !good.filter(n => { try { return applyChanges({ nodes: [n] }); } catch { return false; } }).length) throw new Error('no node could be saved');
  commitBatch(id, { nodes: last ? [] : good });
}

const stopped = () => readText(P.buildAsk) === 'stop';
// The end. What a Stop left stays in build.json, and the next click goes on from there.
function over() {
  const s = readJson(P.build, {});
  if (s.projects?.length && fs.existsSync(P.analysedState)) writeJson(P.build, { ...s, state: 'ready', need: undefined }); else fs.rmSync(P.build, { force: true });
  fs.rmSync(P.buildAsk, { force: true });
}

async function work(log) {
  let s = readJson(P.build, {}), wrong = null, bad = []; // bad: projects without an answer that can be saved, in a row
  const put = more => { writeJson(P.build, s = { ...s, need: undefined, ...more, at: now().toISOString() }); log('build', s.state, s.need ?? `${s.projects?.length ?? '?'}-left`); };
  const need = why => { put({ state: 'needs', need: why, projects: s.projects && [...s.projects, ...bad] }); fs.rmSync(P.buildAsk, { force: true }); };
  try {
    put({ state: 'building' });
    const env = await environment(), client = installedClient() ?? 'claude';
    if (halted) return;
    if (!s.projects) {
      if (readJson(P.collectState, null)?.initialised) collect(); else await start(['--yes']);
      const projects = openProjects();
      if (!projects.length) return fs.existsSync(P.analysedState) ? over() : need('no-prompts');
      put({ projects, total: projects.length, batches: 0 });
    }
    while (s.projects.length && !stopped()) {
      const b = s.batches < PER_PROJECT && nextBatch(false, s.projects[0]);
      if (!b?.open) { put({ projects: s.projects.slice(1), batches: 0 }); continue; }
      const seen = visible(b.open.project), rules = readText(P.exclusions), base = ['<<<BASE', unmark([readText(P.baseIndex), ...[...seen].map(([f, t]) => `== base/${f}\n${t}`)].join('\n')), 'BASE>>>'];
      const { text, need: why } = await ask(client, env, `${GENERATED}\n${printBatch(b, 'answer', base)}${wrong ? `\n\nYour last answer could not be saved (${wrong}). Answer again.` : ''}\n`);
      if (halted) return; // this process ends; the next one goes on with the same batch
      if (why) return need(why);
      // Something was excluded meanwhile: the client may have read it.
      if (readText(P.exclusions) !== rules || readJson(P.batchState, null)?.ids.length !== b.open.ids.length) continue;
      try { if (!text) throw new Error('no answer came'); save(b.open.id, seen, text, wrong); } catch (e) {
        log('build', text ? 'bad-answer' : 'no-answer');
        if (!wrong) { wrong = e.message; continue; }
        // This project waits for a conversation. A second one in a row, or nothing at all saved: it is not about the project.
        bad.push(s.projects[0]);
        wrong = null;
        fs.rmSync(P.batchState, { force: true });
        put({ projects: s.projects.slice(1), batches: 0 });
        if (bad.length > 1 || (!s.projects.length && !fs.existsSync(P.analysedState))) return need('failed');
        continue;
      }
      wrong = null; bad = [];
      put({ batches: s.batches + 1 });
    }
    over();
  } catch (e) { log('error', 'build', e.code ?? e.name); need('failed'); }
}

// Listener, at every tick: takes the click, and goes on after a restart.
export function build(log) {
  if (job) return;
  if (stopped()) return over();
  if (readText(P.buildAsk) === 'start' || readJson(P.build, {}).state === 'building') job = work(log).catch(() => log('error', 'build')).finally(() => { job = null; });
}
export async function haltBuild() {
  halted = true;
  for (const kill of kills) kill();
  await job;
  halted = false;
}
