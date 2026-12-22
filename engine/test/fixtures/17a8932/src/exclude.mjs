// Exclusions live outside the home; the agent may only add them (R6). Adding one
// purges the store, the nodes' sources and refreshes the home deny rules. Removing one is
// the person's alone, in the helper's manage window.
import fs from 'node:fs';
import path from 'node:path';
import { P } from './paths.mjs';
import { readJson, writeJson, out, isUnder, expandHome, trimSlash, tildify, canon, canonMemo } from './util.mjs';
import { readExclusions, readStore, writeStore, writeDenyRules } from './collect.mjs';
import { dropSourcesUnder, reindex } from './base.mjs';
import { runHelper } from './tailnet.mjs';

function purge(dir) {
  const recs = readStore(), c = canonMemo(), root = canon(dir);
  const keep = recs.filter(r => !(r.folder && isUnder(c(r.folder), root)));
  const removed = recs.length - keep.length;
  if (!removed) return 0;
  writeStore(keep);
  const st = readJson(P.collectState, null);
  if (st?.counts) { st.counts.collected = keep.length; st.counts.excluded += removed; writeJson(P.collectState, st); }
  const batch = readJson(P.batchState, null);
  if (Array.isArray(batch?.ids)) {
    batch.ids = batch.ids.filter(i => keep.some(r => r.id.startsWith(i)));
    if (batch.ids.length) writeJson(P.batchState, batch); else fs.rmSync(P.batchState, { force: true });
  }
  return removed;
}

export function exclude(args = []) {
  const [sub, ...rest] = args;
  if (sub === 'list' && !rest.length) {
    const list = readExclusions();
    out(...(list.length ? list.map(tildify) : ['no exclusions']));
    return 0;
  }
  if (sub === 'remove') return manage();
  if (sub !== 'add' || rest.length !== 1) throw new Error('usage: exclude add <path> | exclude list | exclude remove');
  const dir = trimSlash(path.normalize(expandHome(rest[0])));
  if (!path.isAbsolute(dir)) throw new Error('exclude add needs an absolute path or one starting with ~');
  // Keep the real path too when it differs (symlink), so the deny rules cover both spellings.
  let real = dir;
  try { real = fs.realpathSync(dir); } catch {}
  writeJson(P.exclusions, { paths: [...new Set([...readExclusions(), dir, real])].sort() });
  const removed = purge(dir);
  dropSourcesUnder(dir);
  writeDenyRules();
  reindex();
  out(`excluded: ${tildify(dir)}`, `removed from prompt store: ${removed}`);
  return 0;
}

// Opens the window and says so in one sentence; nothing here changes the file.
function manage() {
  out(runHelper('manage') ? 'Only the person can remove an exclusion: the modularOS window lists them, each with Remove.'
    : `Only the person can remove one; the modularOS helper is not installed, so they edit ${tildify(P.exclusions)} by hand.`);
  return 0;
}
