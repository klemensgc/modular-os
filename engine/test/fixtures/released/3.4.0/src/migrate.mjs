// Moves an installation from before 3.0 (everything was called modularos-c) to the new names: the
// first step of install. Folders are renamed, never copied or merged. A journal next to the data
// folder says which step ended, so an interrupted install goes on from there.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { P, SKILLS } from './paths.mjs';
import { readJson, writeJson, atomicWrite, sha256, now, say, fail, readText as text, tildify, testEnv, launchd, domain, running as processes } from './util.mjs';
import { block, editRules } from './clients.mjs';

const OLD = 'modularos-c', LABEL = 'ai.modularos.c';
const RULES = { ask: ['Bash(*modularos-c*answer*send*)', 'Bash(*modularos-c*file*send*--re*)'] };
export const OLD_MARK = `<!-- ${OLD} -->`;
const old = {
  get data() { return path.join(path.dirname(P.data), OLD); },
  get home() { return path.join(P.user, OLD); },
  get program() { return path.join(path.dirname(P.program), OLD); },
  get plist() { return path.join(path.dirname(P.launchAgent), `${LABEL}.plist`); },
};
const journal = () => `${P.data}.migration.json`;
const manifest = () => path.join(P.data, `manifest-${OLD}.json`); // under its old name install would take it for its own
export const migrating = () => fs.existsSync(journal()) || fs.existsSync(path.join(old.data, 'manifest.json'));
export const oldDirs = () => (readJson(manifest(), {}).dirs ?? []).filter(d => ![old.data, old.home, old.program].includes(d));
export const hadPathBlock = () => !!readJson(journal(), {}).path || (migrating() && block(OLD).has(text(path.join(P.user, '.zprofile'))));

const list = d => (fs.existsSync(d) ? fs.readdirSync(d) : []);
const empty = d => list(d).every(n => ['exclusions.json', '.DS_Store'].includes(n)); // an uninstall leaves the exclusions
const running = part => processes(`${old.program}/${part}`);

function counted(home, data) {
  const nodes = d => list(d).reduce((n, f) => n + (fs.statSync(path.join(d, f)).isDirectory() ? nodes(path.join(d, f)) : f.endsWith('.md') && f !== 'index.md' ? 1 : 0), 0);
  return { people: Object.keys(readJson(path.join(home, 'state', 'people.json'), {})).length, 'knowledge base nodes': nodes(path.join(home, 'base')),
    questions: list(path.join(home, 'inbox')).length, 'sent items': list(path.join(data, 'queue')).filter(f => f.endsWith('.json')).length };
}

// Everything the old version runs has to end first: a process left waiting would create the old folder again.
function stop() {
  const all = running('src/');
  launchd('bootout', `${domain()}/${LABEL}`);
  for (const l of all) { try { process.kill(parseInt(l, 10)); } catch {} }
  for (let i = 0; running('src/').length; i++) {
    if (i === 40) fail('the old version is still running; restart the Mac and run install again');
    spawnSync('/bin/sleep', ['0.25']);
  }
  if (all.some(l => l.includes('cli.mjs inbox wait'))) say('Type /superagent again in the conversation that was receiving questions.');
  if (all.some(l => l.includes('cli.mjs file send'))) say('A file was still on its way; send it again.');
}

function rename(from, to) {
  if (!fs.existsSync(from)) return;
  if (empty(to)) fs.rmSync(to, { recursive: true, force: true });
  else to = path.join(to, `left-by-${OLD}`); // moved before the interruption, and the old version started once more since
  fs.renameSync(from, to);
}
function move() {
  const paths = [old.data, P.data].flatMap(d => (d === P.data && !empty(d) ? [] : readJson(path.join(d, 'exclusions.json'), {}).paths ?? []));
  if (fs.existsSync(old.data) && paths.length) writeJson(path.join(old.data, 'exclusions.json'), { paths: [...new Set(paths)].sort() });
  rename(old.data, P.data);
  if (fs.existsSync(P.manifest)) fs.renameSync(P.manifest, manifest());
  rename(old.home, P.home);
  for (const n of ['helper.json', 'listener.json', 'watch.json', 'window.lock', 'active.json', 'consents.json', ...list(P.data).filter(n => /^wait-.*\.json$/.test(n))]) fs.rmSync(path.join(P.data, n), { force: true });
  fs.rmSync(old.plist, { force: true });
}
function moveBack() {
  if (fs.existsSync(manifest())) fs.renameSync(manifest(), P.manifest);
  for (const [from, to] of [[P.data, old.data], [P.home, old.home]]) if (fs.existsSync(from) && !fs.existsSync(to)) fs.renameSync(from, to);
  fs.rmSync(journal(), { force: true });
  launchd('bootstrap', domain(), old.plist);
}

// What the old installer added, by its own manifest. A file changed by hand stays, with a note.
function clean() {
  const b = block(OLD), left = (p, why) => say(`left ${tildify(p)}: ${why}`);
  for (const [p, e] of Object.entries(readJson(manifest(), {}).entries ?? {})) {
    if (!fs.existsSync(p) || p === old.data) continue;
    const t = e.kind === 'dir' ? text(path.join(p, 'SKILL.md')) : text(p);
    if (e.kind === 'dir') { if (t && !t.includes(OLD_MARK)) left(p, 'it is no longer ours'); else fs.rmSync(p, { recursive: true, force: true }); continue; }
    if (e.kind === 'file') { if (sha256(t) !== e.after) left(p, 'it was changed by hand'); else fs.rmSync(p); continue; }
    if (!b.has(t)) continue;
    if (b.broken(t)) { left(p, `its ${OLD} block markers do not pair; remove that block by hand`); continue; }
    const rest = b.cut(t), mode = fs.statSync(p).mode & 0o777;
    if (e.original == null && !rest.trim()) { fs.rmSync(p); continue; }
    atomicWrite(p, rest);
    fs.chmodSync(p, mode);
  }
  for (const root of [P.claudeSkills, P.codexSkills]) for (const n of [...SKILLS, 'ask-mini']) {
    if (text(path.join(root, n, 'SKILL.md')).includes(OLD_MARK)) fs.rmSync(path.join(root, n), { recursive: true });
  }
  try { if (fs.existsSync(P.claudeSettings)) editRules(RULES, false); } catch { left(P.claudeSettings, 'it is not valid JSON'); }
}

export function migrate() {
  let j = readJson(journal(), null);
  const step = n => {
    writeJson(journal(), j = { ...j, step: n, at: now().toISOString() });
    if (testEnv('MODULAROS_ENGINE_STOP_AFTER') === String(n)) process.exit(9); // a test pulls the plug here
  };
  if (!j) {
    for (const [d, o] of [[P.data, old.data], [P.home, old.home]]) if (!empty(d)) fail(`${tildify(d)} and ${tildify(o)} both hold data: move one of them away, then run install again`);
    if (running('Helper.app').some(l => l.endsWith(' manage'))) fail('the modularOS exclusions window is open: close it, then run install again');
    j = { path: hadPathBlock(), before: counted(old.home, old.data) };
    step(1);
  }
  if (j.step < 3) {
    try { stop(); if (j.step < 2) step(2); move(); } catch (e) { moveBack(); throw e; }
    step(3);
  }
  if (j.step < 4) { clean(); step(4); }
}

// The end of install: nothing got lost on the way.
export function migrated() {
  const { before } = readJson(journal()), after = counted(P.home, P.data);
  fs.rmSync(journal());
  const same = Object.keys(before).every(k => before[k] === after[k]), line = c => Object.entries(c).map(([k, n]) => `${n} ${k}`).join(', ');
  return same ? `Moved from the version before 3.0: ${line(after)}.` : `Check your data in ${tildify(P.home)}: before the move ${line(before)}; now ${line(after)}.`;
}
