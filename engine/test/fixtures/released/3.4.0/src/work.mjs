// /delegate on the target: takes work from this person's own computers, runs it in the closed room (lock.mjs) and keeps
// the result until they fetch it. It never calls the laptop. Called by the listener (a private Mac: only the devices in
// P.workAllow) and by scripts/box.mjs --work (a shared computer). States and folders: WP-DELEGATE.md §5.
//
// What goes over the network. Both sides keep to it; after a release only new fields and codes are added (K0-128).
//   GET /v1/hello                      {..., work}: 'private' | 'shared' | left out
//   POST /v1/work?id&part&sum          part 1 or 2, a tar.gz (Expect: 100-continue), sum: its sha256 in hex. 200: it is
//                                      kept, what came of it says GET. The same part again: 200, nothing starts twice
//   GET /v1/work?id                    {state, reason?, until?, need?, size?, sum?}, at most 60 KB
//   GET /v1/work?id&get=result         result.tgz; 404 while GET ?id has no size
//   POST /v1/work?id&do=stop           200 at once, GET says 'stopped' when it is; over already: 200, nothing changes
//   POST /v1/work?id&do=got            200, also twice; everything but the state is deleted. Not over yet: 409
// state: checking | needs | starting | working | waiting | done | failed | stopped | taken (after got)
// reason: limit | offline | disk (these also with waiting) | sign-in | old-client | lock | busy | time | cut-off | no-reply
// until: ISO time, with limit when it is known. waiting, disk: also finished work that finds no room to be packed
// need: {whole: bool, files: [{path, why}], hosts: [{host, why}], other: [string]}, only with needs
// size, sum: of result.tgz. An end before the work began has none: nothing to fetch, only got to send
// Codes: 200, 400, 403 not an allowed device, or Tailscale did not say who asks, 404 no such work of this device, 409 the
// same id with other content or part 2 outside needs, 422 the sum, 429 three works run or this part is just coming (GET
// says that too), 507 too little room.
//
// Part: order.json, chat.md, rules.md, files/<path in the project>, outside/<absolute path without its first slash>,
// skills/<name>/... Part 2: order.json {v, part: 2, files, hosts, left, absent, text?} and files; hosts are added to those
// of part 1, text is one more word of the person's agent. order.files: {path in the project: sha256}, never outside/.
// result.tgz: result.json, report.md (it may be empty), files/<path in the project>. result.json: {v: 1, state, reason?,
// files: [{path, change: 'changed' | 'new' | 'removed', sum, exec?}], apps: [path], left: [path]}. sum: sha256 of the new
// content, none for removed. exec: true for a program. apps: built .app folders, whole in files/. left: too big to come.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { promisify } from 'node:util';
import { execFile, spawn, spawnSync } from 'node:child_process';
import { pipeline } from 'node:stream/promises';
import { P, TOOL } from './paths.mjs';
import { readJson, readText, writeJson, atomicWrite, sha256, now, out, fail, line, tidy, cut, real, isUnder, running, alive, testing, tildify } from './util.mjs';
import { ID_RE, status, trusted, account } from './tailnet.mjs';
import { sha } from './files.mjs';
import { clean } from './ask.mjs';
import { environment, found } from './build.mjs';
import { forgetLately } from './base.mjs';
import { newer } from './update.mjs';
import { lockFiles, command, lockHolds, tools, inside, loosen, unmet } from './lock.mjs';

const MAC = process.platform === 'darwin', DAY = 86400e3, MIN = 60e3, TEN = 10e3, OLDEST = '2.1.356', GB = 1e9;
const LIMIT = { check: 10 * MIN, work: 360 * MIN }, OVER = ['done', 'failed', 'stopped', 'taken'];
const SKIP = ['.git', 'node_modules', '.venv', '.build', '.cc-writes'], HOST = /^([a-z0-9-]+\.)+[a-z][a-z0-9-]*$/i;
const run = promisify(execFile), tar = (...a) => run('/usr/bin/tar', a, { env: { PATH: '/usr/bin:/bin', COPYFILE_DISABLE: '1', LC_ALL: MAC ? 'en_US.UTF-8' : 'C.UTF-8' } });
const at = (id, ...n) => path.join(real(P.work) ?? P.work, id, ...n), rm = f => fs.rmSync(f, { recursive: true, force: true, maxRetries: 5 });
const ids = () => (fs.existsSync(P.work) ? fs.readdirSync(P.work) : []).filter(d => ID_RE.test(d));
const free = () => { const d = fs.statfsSync(P.work); return d.bavail * d.bsize; }, OURS = /^\.([0-9a-f]{12}\.(part|new)|trial)$/; // beside the works; anything else in that folder is the person's
// state.json: {node, sums, state, phase, session, model, hosts, n, on, ...}. n: which run, on: that run was started, wrote: when it came,
// used: how long it has worked, seen: when that was last counted, since: when it began to wait. held: 'asked', a person at
// this computer wants to go on by hand and the agent is being stopped; 'ready' since `hand`: it is theirs. The laptop goes
// on seeing 'working'. For 30 days after the end only title, from and said stay, and was: how it ended, once it is fetched.
const read = id => readJson(at(id, 'state.json'), null);
// On a full disk the last words still find room: a file kept for that goes first.
const spare = () => path.join(P.delegate, 'spare'), squeeze = fn => { try { return fn(); } catch (e) { if (e.code !== 'ENOSPC') throw e; rm(spare()); return fn(); } };
const put = (id, more) => squeeze(() => writeJson(at(id, 'state.json'), { ...read(id), ...more }));
const full = new Set(); // works whose state could not be written even so
const after = ms => new Date(now().getTime() + ms).toISOString(), past = t => now() - Date.parse(t);

let shared = false, looking = false, fresh = true;
export const shareWork = () => { shared = true; };
const allowed = () => readJson(P.workAllow, {});

export function workHello(node) {
  if (shared) return node?.id ? 'shared' : undefined;
  try { return node?.login && allowed()[node.id]?.login === account(node) ? 'private' : undefined; } catch {}
}

export async function workRequest(node, { id, part, sum, get, do: act }, method, size, open) {
  if (!workHello(node)) return { status: 403 };
  if (!ID_RE.test(String(id))) return { status: 400 };
  if (method === 'POST' && !act) return { status: await receive(node, id, part, sum, size, open) };
  const s = read(id), over = OVER.includes(s?.state);
  if (!s && coming.has(id)) return { status: 429 };
  if (s?.node !== node.id) return { status: 404 };
  if (get === 'result') return s.size ? { status: 200, file: at(id, 'result.tgz'), size: s.size } : { status: 404 };
  if (method === 'GET') return { status: 200, json: full.has(id) ? { state: 'waiting', reason: 'disk' } : { state: s.state, reason: s.reason, until: s.until, need: s.need, size: s.size, sum: s.sum } };
  if (!['stop', 'got'].includes(act)) return { status: 400 };
  if (act === 'stop' && !over) put(id, { stop: true });
  if (act === 'got' && !over) return { status: 409 };
  if (act === 'got' && s.state !== 'taken') { rm(at(id, 'result.tgz')); const { node: n, sums, at: when, wrote, title, from, said, state, reason } = s; writeJson(at(id, 'state.json'), { node: n, sums, state: 'taken', at: when, wrote, title, from, said, was: { state, reason } }); }
  return { status: 200 };
}

// Files under a folder; an app counts as one. inside: everything in an app, with those links that stay in it.
function* walk(root, inside = false, rel = '') {
  for (const e of fs.readdirSync(path.join(root, rel), { withFileTypes: true })) {
    const p = path.join(rel, e.name), dir = e.isDirectory();
    if (dir && (inside || !e.name.endsWith('.app'))) { if (inside || !SKIP.includes(e.name)) yield* walk(root, inside, p); } else if (dir || e.isFile()) yield p;
    else if (inside && e.isSymbolicLink()) { const to = fs.readlinkSync(path.join(root, p)); if (!path.isAbsolute(to) && isUnder(path.resolve(root, rel, to), root)) yield p; }
  }
}
async function sumOf(f) {
  const st = fs.lstatSync(f);
  if (st.isSymbolicLink()) return `link ${fs.readlinkSync(f)}`;
  if (st.isFile()) return sha(f);
  let s = ''; for (const p of walk(f, true)) s += `${p}\n${await sumOf(path.join(f, p))}\n`;
  return sha256(s);
}

// ---- receiving ----

const coming = new Set();
async function receive(node, id, part, sum, size, open) {
  if (!['1', '2'].includes(part) || !/^[0-9a-f]{64}$/.test(sum) || !(size > 0)) return 400;
  const s = read(id), had = s?.sums[part - 1];
  if (part === '2' && s?.node !== node.id) return 404;
  if (had || (part === '2' && s.state !== 'needs')) return had === sum && s.node === node.id ? 200 : 409;
  if (coming.has(id) || (part === '1' && coming.size + ids().filter(i => !['needs', ...OVER].includes(read(i)?.state)).length >= 3)) return 429;
  if (!fs.existsSync(P.work)) { fs.mkdirSync(P.work, { recursive: true, mode: 0o700 }); if (MAC && !testing()) spawn('/usr/bin/tmutil', ['addexclusion', P.work], { stdio: 'ignore' }).on('error', () => {}); } // it may take ten seconds
  const tgz = at(`.${id}.part`), dir = at(`.${id}.new`), raw = path.join(dir, 'raw'), files = path.join(dir, 'files');
  if (free() < 3 * size + 5 * GB) return 507;
  if (!fs.existsSync(spare())) atomicWrite(spare(), Buffer.alloc(2e7));
  coming.add(id);
  try {
    const h = crypto.createHash('sha256');
    await pipeline(open(), async function* (src) { for await (const c of src) { h.update(c); yield c; } }, fs.createWriteStream(tgz, { fd: fs.openSync(tgz, 'w', 0o600) }));
    if (h.digest('hex') !== sum) return 422;
    rm(dir);
    fs.mkdirSync(raw, { recursive: true, mode: 0o700 });
    fs.mkdirSync(files, { mode: 0o700 });
    await tar('-xzf', tgz, '-C', raw);
    await run('/usr/bin/find', [raw, '!', '-type', 'f', '!', '-type', 'd', '-delete']); // nothing that leads out of the folder
    let o; try { o = readJson(path.join(raw, 'order.json'), {}); } catch { return 400; }
    const hosts = o.hosts ?? [], copy = (from, to) => fs.existsSync(path.join(raw, from)) && fs.cpSync(path.join(raw, from), to, { recursive: true, force: true, mode: fs.constants.COPYFILE_FICLONE });
    if (o.v !== 1 || !Array.isArray(hosts) || !hosts.every(x => HOST.test(x))) return 400;
    if (part === '2') {
      if (read(id).state !== 'needs' || read(id).stop) return 409;
      copy('files', at(id, 'files')); copy('outside', at(id, 'files', 'outside')); copy('order.json', at(id, 'more.json'));
      writeJson(at(id, 'sums.json'), await sums(at(id, 'files')));
      put(id, { ...PHASE('work'), sums: [s.sums[0], sum], hosts: [...new Set([...s.hosts, ...hosts])], need: undefined });
      return 200;
    }
    copy('files', files); copy('outside', path.join(files, 'outside')); copy('skills', path.join(dir, 'person', 'skills'));
    for (const f of ['order.json', 'chat.md', 'rules.md']) atomicWrite(path.join(dir, f), readText(path.join(raw, f)));
    writeJson(path.join(dir, 'sums.json'), await sums(files));
    rm(raw);
    const when = now().toISOString();
    writeJson(path.join(dir, 'state.json'), { node: node.id, from: node.device, sums: [sum], ...PHASE('check'), hosts, session: crypto.randomUUID(), model: /^claude-[\w.-]+$/.test(o.model) ? o.model : 'opus', n: 0, at: when, wrote: when });
    fs.renameSync(dir, at(id));
    return 200;
  } finally { coming.delete(id); rm(tgz); rm(dir); }
}
const sums = async files => { const r = {}; for (const p of walk(files)) r[p] = await sumOf(path.join(files, p)); return r; };
const PHASE = phase => ({ phase, state: phase === 'check' ? 'checking' : 'starting', on: false, ran: false, cuts: 0, busy: 0, used: 0, next: undefined });

// ---- running ----

const CHECK = have => `You will finish this work alone on another computer, unattended. Do not do it yet. Read the order, the conversation and the files in this folder, and say what is missing. \`files\`: paths in the project you need and do not see. \`whole\`: true when most of the project is missing. \`hosts\`: internet addresses the work cannot do without (package registries, APIs); everything else is closed. \`other\`: programs or sign-ins that are not here. \`ready\`: true when you can start. Ask once and for everything: there is no second time. Programs here: ${have}.`;
const WORK = (project, hosts) => `Do the work now. Nobody can answer questions: decide yourself, and finish what can be finished. This folder is the project (\`${project}\` on the person's Mac); there is no git repository here and you cannot make one. Files from outside the project are in \`outside/\`. The network is closed${hosts.length ? `, except: ${hosts.join(', ')}` : ''}. Do not try to get around that. Prepare messages, posts, payments and pushes as files; the person sends them. If a test or tool fails because of these limits, say so. End with, in the language of the conversation: what is done, what is not and why, what you did not verify, what you still needed.`;
const PROGRAMS = 'git node npm pnpm yarn bun python3 pip3 uv swift xcodebuild cargo go java ruby make cmake ffmpeg pandoc jq docker'.split(' ');
function prompt(id, s, env) {
  const o = readJson(at(id, 'order.json'), {}), more = readJson(at(id, 'more.json'), {}), few = a => (Array.isArray(a) ? a.slice(0, 100).map(line).join(', ') : ''), left = few(more.left ?? o.left), absent = few(more.absent ?? o.absent);
  const dirs = env.PATH.split(':').filter(d => !isUnder(d, P.user) || tools().some(t => isUnder(real(d) ?? d, t))), have = PROGRAMS.filter(p => dirs.some(d => fs.existsSync(path.join(d, p)))).join(', ');
  return [s.back ? 'A person at this computer had taken over this conversation and gave it back to you; what they said there holds. Before you repeat anything that sends, posts, pays or pushes, check whether it already went out.' : s.ran && 'You were cut off. Look at what is already in the folder and go on.', s.phase === 'check' ? CHECK(have) : WORK(line(o.project), s.hosts), left && `Left on the person's Mac: ${left}.`, absent && `Not on the person's Mac either: ${absent}.`,
    ...(s.phase === 'check' ? [`# The order\n\n${o.text}`, `# The conversation\n\n${readText(at(id, 'chat.md'))}`] : [more.text])].filter(Boolean).join('\n\n');
}

// Claude Code as the person's shell finds it, and the room it will work in; or {reason}.
async function prepare(dir, hosts, held) {
  const env = await environment(), claude = found('claude', env);
  const v = claude && /^\d+\.\d+\.\d+/.exec((await run(claude, ['--version'], { env, timeout: 20e3 }).catch(() => ({}))).stdout)?.[0];
  if (!v || newer(OLDEST, v)) return { reason: 'old-client', none: !claude };
  lockFiles(dir, { hosts });
  return await lockHolds(claude, dir, env, held) || await lockHolds(claude, dir, env, held) ? { env, claude } : { reason: 'lock' };
}
const saved = s => { const d = path.join(P.claudeDir, 'projects'); return (fs.existsSync(d) ? fs.readdirSync(d) : []).map(x => path.join(d, x)).filter(x => fs.existsSync(path.join(x, `${s.session}.jsonl`))); };
// Not a terminal that was given the whole start (hold): it may hold other windows of the person too.
const mine = id => running(at(id, 'settings.json')).filter(l => !/^ *\d+ (?!\/bin\/sh -c ).*exec "\$@"/.test(l)).map(l => parseInt(l, 10));
const slay = l => { for (const p of l) try { process.kill(p, 'SIGKILL'); } catch {} return l.length; };
// want: what the person at this computer asked for, one at a time (a link, so that it appears whole or not at all). run: the
// start of the conversation for a terminal; whoever takes it renames it to ran, so it starts once. A terminal that comes
// late finds no ran and starts nothing.
const RAN = id => at(id, 'ran'), wanted = id => { try { return fs.readlinkSync(at(id, 'want')); } catch {} };
// Also what it started and let go of: that would go on after the end, with an open address even to the network.
const kill = id => { rm(at(id, 'run')); rm(RAN(id)); slay(mine(id).flatMap(p => [-p, p])); for (let i = 0; i < 10 && slay(inside(at(id))); i++); };
const halt = id => { kill(id); loosen(at(id)); };
// First it may finish its line and close.
async function quit(id) {
  rm(at(id, 'run')); rm(RAN(id));
  for (const p of mine(id)) try { process.kill(p, 'SIGTERM'); } catch {}
  for (let i = 0; i < 40 && mine(id).length; i++) await new Promise(r => setTimeout(r, 250));
  kill(id);
}

async function launch(id, log) {
  kill(id); // a look at the room that outlived its listener
  const dir = at(id), { env, claude, reason } = await prepare(dir, read(id).phase === 'work' ? read(id).hosts : []), s = read(id);
  if (reason === 'lock' && free() < GB / 5 && s.phase === 'work' && !(past(s.since) > DAY)) return put(id, { state: 'waiting', reason: 'disk', since: s.since ?? now().toISOString(), next: after(5 * MIN) }); // nothing can be tried out without room
  if (reason) return end(id, 'failed', reason, log);
  if (s.stop) return; // meanwhile; the next look ends it
  const { args, env: more } = command(dir, s.phase, { session: s.session, resume: saved(s).length > 0, model: s.model }), n = s.n + 1;
  fs.writeFileSync(at(id, 'in.txt'), prompt(id, s, env), { mode: 0o600 });
  put(id, { n, on: true, ran: true, claude, state: s.phase === 'check' ? 'checking' : 'starting', seen: now().toISOString(), next: undefined, until: undefined, reason: undefined, back: undefined }); // before the start: nothing starts twice
  const files = [fs.openSync(at(id, 'in.txt')), fs.openSync(at(id, `${s.phase}-${n}.jsonl`), 'a', 0o600)];
  // In a group of its own and writing to a file, so it goes on when the listener restarts.
  spawn(MAC ? '/usr/bin/caffeinate' : claude, [...(MAC ? ['-i', claude] : []), ...args], { cwd: at(id, 'files'), env: { ...env, ...more }, stdio: [...files, files[1]], detached: true }).on('error', () => {}).unref();
  files.forEach(f => fs.closeSync(f));
  log('work', id, s.phase, n);
}

const events = raw => raw.split('\n').flatMap(l => { try { return l.startsWith('{') ? [JSON.parse(l)] : []; } catch { return []; } });
// The model itself spoke: at a limit or signed out Claude Code writes such a line on its own.
const spoke = e => e.type === 'assistant' && e.message?.model && e.message.model !== '<synthetic>';
function why(raw, ev, r) {
  const limit = ev.findLast(e => e.type === 'rate_limit_event')?.rate_limit_info, words = raw.split('\n').filter(l => !l.startsWith('{')).join('\n');
  if (r?.api_error === 'usage_limit_reached' || (r && limit?.status === 'rejected')) return { reason: 'limit', until: limit?.resetsAt && new Date(limit.resetsAt * 1000).toISOString() };
  if (['no_credential', 'token_revoked'].includes(r?.api_error) || [401, 403].includes(r?.api_error_status) || /OAuth session expired/.test(r?.result)) return { reason: 'sign-in' };
  if (!r && /unknown option/.test(words)) return { reason: 'old-client' };
  if (r?.api_error === 'connection_failed') return { reason: 'offline' };
  return { reason: !r && free() < GB / 5 ? 'disk' : r && [429, 529].includes(r.api_error_status) ? 'busy' : 'cut-off' };
}
// What the model asked for, small enough for one reply.
function wishes(a) {
  const all = (k, n) => (Array.isArray(a[k]) ? a[k] : []).slice(0, 200).map(x => ({ [n]: String(x?.[n]).slice(0, 500), why: line(x?.why) })), need = { whole: !!a.whole, files: all('files', 'path'), hosts: all('hosts', 'host').filter(h => HOST.test(h.host)), other: (Array.isArray(a.other) ? a.other : []).slice(0, 50).map(line) };
  while (Buffer.byteLength(JSON.stringify(need)) > 50e3) need.files.pop();
  return need;
}

// In the person's hands, or nobody took the start yet.
const theirs = id => !fs.existsSync(RAN(id)) || mine(id).length > 0;
// The work somebody at this computer took over. True: this step has nothing more to do with it.
async function hold(id, s, want, log) {
  const over = () => rm(at(id, 'want')), back = { held: undefined, hand: undefined, on: false, back: true, next: undefined };
  if (want === 'take' && !(s.held === 'ready' && theirs(id))) {
    put(id, { held: 'asked' });
    await quit(id);
    if (s.on && events(readText(at(id, `${s.phase}-${s.n}.jsonl`))).some(e => e.type === 'result' && !e.is_error)) { put(id, { held: undefined }); return over(); } // its last word came first
    const { claude, env, reason } = await prepare(at(id), s.hosts, true);
    if (reason) { put(id, back); over(); return; }
    const { args, env: more } = command(at(id), 'held', { session: s.session, resume: true, model: s.model });
    writeJson(at(id, 'run'), { cwd: at(id, 'files'), args: ['/bin/sh', '-c', '[ -f "$0" ] && exec "$@"', RAN(id), claude, ...args], env: { PATH: env.PATH, ...more } });
    put(id, { ...back, held: 'ready', hand: now().toISOString(), person: true, state: 'working', reason: undefined, until: undefined, since: undefined });
    log('work', id, 'taken over');
  } else if (s.held === 'ready' && want === 'send') { await quit(id); await end(id, 'done', undefined, log); return true; }
  else if (s.held === 'ready' && want !== 'take') {
    const f = saved(s).map(d => path.join(d, `${s.session}.jsonl`))[0], quiet = Math.min(past(s.hand), f ? now() - fs.statSync(f).mtimeMs : Infinity);
    if (want !== 'finish' && (fs.existsSync(RAN(id)) ? quiet < DAY : past(s.hand) < MIN)) return true;
    await quit(id);
    put(id, back);
    log('work', id, 'given back');
  }
  over();
  return read(id).held === 'ready';
}

async function look(id, log) {
  let s = read(id);
  if (!s) return;
  if (!shared && !Object.hasOwn(allowed(), s.node)) { log('work', id, 'dropped'); return drop(id, s); }
  if (OVER.includes(s.state)) { if (past(s.at) > 30 * DAY) forget(id); return; }
  if (s.end) return finish(id, log);
  if (s.stop) return end(id, 'stopped', undefined, log);
  const want = wanted(id);
  if (want || s.held) { const done = await hold(id, s, want, log); if (done) return; s = read(id); }
  if (s.state === 'needs') return past(s.at) > DAY ? end(id, 'failed', 'no-reply', log) : undefined;
  if (!s.on) return past(s.next) < 0 || (s.reason === 'disk' && free() < GB && past(s.since) < DAY) ? undefined : launch(id, log);
  const live = mine(id).length, file = at(id, `${s.phase}-${s.n}.jsonl`), raw = !live || s.state === 'starting' ? readText(file) : '', ev = events(raw);
  if (s.state === 'starting' && ev.some(spoke)) { put(id, { state: 'working', since: undefined }); log('work', id, 'working'); }
  if (live) { // only the time it worked: a Mac that slept or was off takes nothing away
    if (past(s.seen) > TEN) put(id, { seen: now().toISOString(), used: s.used += Math.min(past(s.seen), MIN) });
    return s.used > LIMIT[s.phase] ? end(id, 'failed', 'time', log) : undefined;
  }
  const r = ev.findLast(e => e.type === 'result'), check = s.phase === 'check';
  if (r && !r.is_error) {
    if (!check) return end(id, 'done', undefined, log);
    const a = r.structured_output;
    if (a?.ready === false) { log('work', id, 'needs'); return put(id, { state: 'needs', need: wishes(a), at: now().toISOString() }); }
    put(id, PHASE('work'));
    return launch(id, log);
  }
  const { reason, until } = why(raw, ev, r), sent = !r && raw && !check && s.hosts.length, again = more => { put(id, { on: false, ...more }); return more.next ? undefined : launch(id, log); };
  // Cut off with an open address (sent) nobody knows what already went out; without a line of its own nothing did.
  if (['limit', 'offline', 'disk'].includes(reason)) { // these pass: until the hour that was named, a weekly limit is the longest; without one a day
    if (check || sent || past(s.since) > (until ? 8 : 1) * DAY) return end(id, 'failed', reason, log, until);
    const hour = until > after(0) ? until : undefined;
    return again({ state: 'waiting', reason, since: s.since ?? now().toISOString(), until: hour, next: hour ?? after(reason === 'limit' ? 30 * MIN : 5 * MIN), ...(reason === 'limit' && { used: 0 }) });
  }
  if (['sign-in', 'old-client'].includes(reason)) return end(id, 'failed', reason, log);
  const busy = reason === 'busy' && ev.some(spoke) ? 0 : s.busy; // it did get on meanwhile
  if (r) return busy < 3 ? again({ busy: busy + 1, next: after(MIN) }) : end(id, 'failed', reason, log);
  return s.cuts < 5 && !sent ? again({ cuts: s.cuts + 1 }) : end(id, 'failed', 'cut-off', log);
}

// ---- the end ----

const end = (id, state, reason, log, until) => { put(id, { held: undefined, title: title(id, read(id)), end: { state, reason, until, at: now().toISOString() }, next: undefined }); return finish(id, log); };
// Also after a restart in the middle: `end` stays until everything of the person is gone from here.
async function finish(id, log) {
  const s = read(id), tgz = at(id, 'result.tgz'), work = s.phase === 'work', got = {}, only = (...names) => { for (const f of fs.readdirSync(at(id))) if (!names.includes(f)) rm(at(id, f)); };
  if (past(s.next) < 0) return;
  halt(id);
  rm(at(id, 'tmp'));
  if (work && ![tgz, at(id, 'list')].some(f => fs.existsSync(f))) await collect(id, s);
  purge(id, s);
  only('state.json', ...(work ? ['list', 'out', 'result.tgz'] : []));
  if (work) try {
    if (!fs.existsSync(tgz)) await pack(id, tgz);
    Object.assign(got, { size: fs.statSync(tgz).size, sum: await sha(tgz) });
  } catch (e) { // what it made is not thrown away because there is no room to pack it: it waits like a result nobody fetched
    rm(`${tgz}.new`);
    if (e.need > free() && past(s.end.at) < 30 * DAY) return put(id, { state: 'waiting', reason: 'disk', until: undefined, next: after(5 * MIN) });
    if (past(s.end.at) < 10 * MIN) throw e;
    s.end = { ...s.end, state: 'failed', reason: e.need > free() ? 'disk' : undefined };
  }
  only('state.json', ...(got.size ? ['result.tgz'] : []));
  put(id, { ...s.end, ...got, need: undefined, end: undefined, stop: undefined, next: undefined });
  log('work', id, s.end.state, s.end.reason ?? '');
}
function purge(id, s) {
  if (s.claude) spawnSync(s.claude, ['purge', '--yes', at(id, 'files')], { env: { ...process.env, HOME: P.user }, stdio: 'ignore', timeout: 30e3 });
  saved(s).forEach(rm);
}
const forget = id => { forgetLately(from => from === id); rm(at(id)); }, drop = (id, s) => { halt(id); purge(id, s); forget(id); };

// What changed: result.json and report.md in out/, and list, the names that are packed.
async function collect(id, s) {
  const was = readJson(at(id, 'sums.json'), {}), dir = at(id, 'out'), files = path.join(dir, 'files'), seen = new Set(), pack = ['result.json', 'report.md'], r = { v: 1, state: s.end.state, reason: s.end.reason, files: [], apps: [], left: [] };
  if (!fs.existsSync(files)) { fs.mkdirSync(dir, { recursive: true }); fs.renameSync(at(id, 'files'), files); } // out of the agent's reach, whatever of it still runs
  let room = GB;
  for (const p of walk(files)) {
    const f = path.join(files, p), sum = await sumOf(f), app = fs.lstatSync(f).isDirectory(), all = app ? [...walk(f, true)].map(x => path.join(p, x)) : [p];
    seen.add(p);
    if (was[p] === sum) continue;
    const size = all.reduce((n, x) => n + fs.lstatSync(path.join(files, x)).size, 0);
    if (size > room) { r.left.push(p); continue; }
    room -= size;
    pack.push(...all.map(x => `files/${x}`));
    if (app) r.apps.push(p); else r.files.push({ path: p, change: was[p] ? 'changed' : 'new', sum, ...(fs.statSync(f).mode & 0o111 && { exec: true }) });
  }
  for (const p of Object.keys(was)) if (!seen.has(p) && !p.endsWith('.app')) r.files.push({ path: p, change: 'removed' });
  const ev = fs.readdirSync(at(id)).filter(f => /^work-\d+\.jsonl$/.test(f)).sort((a, b) => parseInt(a.slice(5), 10) - parseInt(b.slice(5), 10)).flatMap(f => events(readText(at(id, f))));
  // What was said after somebody took over is only in the conversation itself.
  if (s.person) ev.push(...saved(s).flatMap(d => events(readText(path.join(d, `${s.session}.jsonl`)))).filter(e => !e.isSidechain));
  const said = ev.findLast(e => (e.type === 'result' && !e.is_error && e.result) || (spoke(e) && !e.parent_tool_use_id && e.message.content?.some?.(b => b.type === 'text')));
  const report = said?.result ?? said?.message.content.filter(b => b.type === 'text').map(b => b.text).join('\n') ?? '';
  squeeze(() => { atomicWrite(path.join(dir, 'report.md'), report); writeJson(path.join(dir, 'result.json'), r); put(id, { said: cut(clean(report).trim(), 600) || undefined }); atomicWrite(at(id, 'list'), pack.join('\0')); });
}
async function pack(id, tgz) {
  const dir = at(id, 'out'), names = readText(at(id, 'list')).split('\0'), keep = new Set(), need = names.reduce((n, p) => n + fs.lstatSync(path.join(dir, p)).size, 0);
  for (let p of names) for (; p !== '.'; p = path.dirname(p)) keep.add(path.join(dir, p));
  // Everything else makes room now: what nobody changed, passwords among it, and what was only built.
  const prune = d => { for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = path.join(d, e.name); if (!keep.has(p)) rm(p); else if (e.isDirectory()) prune(p); } };
  prune(dir);
  await tar('--no-xattrs', '-czf', `${tgz}.new`, '-C', dir, '--null', '-T', at(id, 'list')).catch(e => { throw Object.assign(e, { need }); });
  fs.renameSync(`${tgz}.new`, tgz);
}

// ---- called by the listener and by the person ----

// The works for the app, the newest first. One from before 3.4.0 has no title and no computer: the order tells while it is here.
const title = (id, s) => s.title ?? (tidy(clean(String(readJson(at(id, 'order.json'), {}).text ?? '')).split('\n')[0].replace(/^\W*goal\W+/i, ''), 80) || undefined);
export const works = () => ids().map(id => ({ id, ...read(id) })).filter(s => s.sums && (s.state !== 'taken' || s.was)).map(s => {
  const { state, reason, until, at: when } = { ...s, ...s.end, ...s.was }, on = !OVER.includes(state), going = on && ['working', 'waiting'].includes(state);
  return { id: s.id, session: going ? s.session : null, title: title(s.id, s) ?? 'Work from a laptop', from: (s.from ?? (shared ? null : allowed()[s.node]?.device)) || null, state, reason: reason ?? null, until: until ?? null,
    held: on ? s.held ?? (going && wanted(s.id) === 'take' ? 'asked' : null) : null, open: on && s.held === 'ready' && mine(s.id).length > 0, at: when, wrote: s.wrote ?? when, said: s.said ?? null, sent: s.state === 'taken' };
}).sort((a, b) => b.at.localeCompare(a.at)).slice(0, 50);

// The person's other computers that may not send work here yet, each with the command that lets it.
const others = ({ self, peers }) => peers.filter(p => self && trusted(p) && account(p) === account(self) && !/^(ios|android|tvos)$/i.test(p.os) && !Object.hasOwn(allowed(), p.id)).map(p => ({ name: p.device, run: `${tildify(P.shim)} delegate allow ${p.id}` }));
// Whether laptops can send work here, and if not, why. Claude at its limit or out of reach is no reason: the work waits by itself.
// st: tailnet status(). What an administrator has to add comes first: without it a yes to a laptop helps nobody.
export function delegateState(st) {
  const r = readJson(P.workReady, {}), nobody = !shared && !Object.keys(allowed()).length;
  const why = ((nobody || ['lock', 'old-client'].includes(r.reason)) && unmet()[0]) || (st && !st.self ? 'no-tailscale' : nobody ? 'nobody' : r.none ? 'no-client' : ['limit', 'busy', 'offline'].includes(r.reason) ? null : r.reason ?? null);
  return { ready: !why && !!r.at, why, ...(why === 'nobody' && { allow: st ? others(st) : [] }) };
}

// `app work take|run|finish|send <id>`: leaves a word for the step above, which alone changes the state.
export function workCommand(act, id) {
  const s = ID_RE.test(String(id)) ? read(id) : null, no = error => ({ ok: false, error }), ready = s?.held === 'ready';
  if (!['take', 'run', 'finish', 'send'].includes(act)) throw new Error('usage: app work <take|run|finish|send> <id>');
  if (!s) return no('gone');
  if (OVER.includes(s.state) || s.end || s.stop) return no('over');
  if (act === 'run') {
    try { if (ready) fs.renameSync(at(id, 'run'), RAN(id)); return ready ? { ok: true, run: readJson(RAN(id)) } : no('not-ready'); } catch { return no('not-ready'); }
  }
  if (act === 'take' && ready && theirs(id) && !wanted(id)) return { ok: true, held: 'ready' };
  if (act === 'take' ? !ready && (s.phase !== 'work' || !['working', 'waiting'].includes(s.state)) : !ready) return no(act === 'take' ? 'not-yet' : 'not-held');
  try { fs.symlinkSync(act, at(id, 'want')); } catch (e) { if (e.code !== 'EEXIST') throw e; if (wanted(id) !== act) return no('busy'); }
  return { ok: true, ...(act === 'take' && { held: 'asked' }) };
}

export async function workStep(log) {
  if (looking) return;
  looking = true;
  try {
    if (fresh) { fresh = false; for (const f of fs.existsSync(P.work) ? fs.readdirSync(P.work) : []) if (OURS.test(f) && !coming.has(f.slice(1, 13))) rm(at(f)); } // cut off with the process
    for (const id of ids()) try { await look(id, log); full.delete(id); } catch (e) { if (e.code === 'ENOSPC') full.add(id); log('error', 'work', id, e.code ?? e.name); }
    // Again after ten minutes while it cannot, at once when the administrator has just allowed it, and on a shared computer once a day.
    const r = readJson(P.workReady, null), again = r?.reason && (past(r.at) > 10 * MIN || (r.unmet && !unmet().length));
    if (again || (shared ? !r?.at || past(r.at) > DAY : fs.existsSync(P.workAllow) && !r)) await trial(log, shared || !!r);
  } finally { looking = false; }
}

// Whether work would run here, asked by the process that will start it: the room, and one short real answer; free, where it
// is asked again and again: only whether Claude Code is signed in.
async function trial(log, free) {
  const dir = at('.trial');
  if (!free) writeJson(P.workReady, {}); // before anything is asked: one real answer for one allow
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  try {
    let { env, claude, reason, none } = await prepare(real(dir), []);
    if (!reason && free) reason = await run(claude, ['auth', 'status'], { env, timeout: 20e3 }).then(() => undefined, () => 'sign-in');
    else if (!reason) {
      const p = run(claude, ['-p', '--restricted', '--strict-mcp-config', '--no-session-persistence', '--tools', '', '--model', 'haiku', '--output-format', 'stream-json', '--verbose', 'Say only OK'], { env, cwd: path.join(dir, 'files'), timeout: MIN });
      p.child.stdin.end();
      const { stdout = '' } = await p.catch(e => e), ev = events(stdout), r = ev.findLast(e => e.type === 'result');
      if (!r || r.is_error) reason = why(stdout, ev, r).reason;
    }
    writeJson(P.workReady, { at: now().toISOString(), reason, none, unmet: unmet()[0] });
    log('work', 'trial', reason ?? 'ready');
  } finally { rm(dir); }
}

export const NOT = { 'no-client': 'Claude Code is not installed here', 'old-client': 'Claude Code here is missing or too old: update it', lock: 'Claude Code here cannot close the network and your files off from the agent', 'sign-in': 'Claude Code here is signed out: sign in', limit: 'Claude here is at its limit; try again when it is over', busy: 'Claude did not answer; try again in a minute', offline: 'this computer has no internet right now' };
export async function allowCommand(args) {
  const all = allowed(), [a, b] = args;
  if (!args.length) return out(...(Object.keys(all).length ? Object.entries(all).map(([n, d]) => `${n} ${d.device}, since ${d.at.slice(0, 10)}`) : ['no computer may send work here']), ...others(status()).map(o => `to let ${o.name} send work here: ${o.run}`));
  if (a === '--remove' && b && !args[2]) {
    if (!all[b]) fail(`${b} may not send work here anyway`);
    const { [b]: gone, ...rest } = all;
    writeJson(P.workAllow, rest);
    return out(`${gone.device} may not send work here any more; its work on this computer is stopped and deleted`);
  }
  if (args.length > 1 || a.startsWith('--')) fail(`usage: ${TOOL} delegate allow [<number> | --remove <number>]`);
  const { self, peers } = status(), n = peers.find(p => p.id === a);
  if (!self) fail('Tailscale is off or signed out on this computer');
  if (!n) fail(`there is no computer ${a} on your network`);
  if (!trusted(n) || account(n) !== account(self)) fail(`${n.device} does not belong to ${account(self)}`);
  if (!alive(P.listenerState)) fail(`the background process does not run here; see: ${TOOL} doctor`);
  fs.rmSync(P.workReady, { force: true });
  writeJson(P.workAllow, { ...all, [a]: { login: account(n), device: n.device, at: now().toISOString() } });
  let r; for (const until = Date.now() + 90e3; !(r = readJson(P.workReady, null))?.at && Date.now() < until;) await new Promise(t => setTimeout(t, 200));
  const name = /mini|studio|imac/i.exec(self.device)?.[0].toLowerCase() ?? (self.device.normalize('NFD').toLowerCase().replace(/\p{M}/gu, '').replace(/ł/g, 'l').replace(/[^a-z0-9]+/g, '-').replace(/^-/, '').slice(0, 31).replace(/-$/, '') || 'mac'); // `use` takes it as it is
  out(`${n.device} (${account(n)}) may send work to this computer`, ...(r?.at && !r.reason ? ['Ready.', `On your laptop: ${TOOL} delegate use ${self.id} --name ${name}`] : [`Not ready: ${r?.at ? NOT[r.reason] ?? 'Claude Code broke off' : 'no answer came in 90 seconds'}${r?.reason === 'lock' && !MAC ? `; ${TOOL} doctor says how to allow it` : ''}. Then: ${TOOL} delegate allow ${a}`]), ...warnings());
}
function warnings() {
  const say = (cmd, ...a) => spawnSync(cmd, a, { encoding: 'utf8' }).stdout ?? '', disk = fs.statfsSync(P.user), room = disk.bavail * disk.bsize;
  return [!/SleepDisabled\s+1/.test(say('/usr/bin/pmset', '-g')) && /AC Power:(?:\n .*)*?\n\s+sleep\s+[1-9]/.test(say('/usr/bin/pmset', '-g', 'custom')) && 'This Mac goes to sleep by itself, and work stops then: System Settings, Energy.',
    /is On/.test(say('/usr/bin/fdesetup', 'status')) && 'FileVault is on: after a restart work waits until you sign in here.', room < 20 * GB && `Little free space: ${Math.round(room / GB)} GB.`].filter(Boolean);
}

export function dropWork() {
  let n = 0;
  for (const id of ids()) try { const s = read(id); if (s) { drop(id, s); if (s.state !== 'taken') n++; } } catch {}
  for (const f of fs.existsSync(P.work) ? fs.readdirSync(P.work) : []) if (OURS.test(f)) rm(at(f));
  try { fs.rmdirSync(P.work); } catch {} // only an empty one: the person may have had a folder of that name
  return n ? [`${n} piece(s) of work from your other computers that nobody fetched were deleted here`] : [];
}
