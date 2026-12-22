#!/usr/bin/env node
// Test stand-in for Helper.app (helper/Helper.swift). Called as `<this file> <mode> <id>`, or
// `<this file> manage` (MODULAROS_ENGINE_HELPER, through a sh wrapper that runs it with the test's node).
//
// It performs ONE gesture, chosen by MODULAROS_FAKE_HELPER_ACTION, then appends one line
// {"mode","id","argv"} to the file in MODULAROS_FAKE_HELPER_LOG (after the gesture, so a test
// that sees the line also sees the files). Actions that do not fit the mode do nothing.
//
//   mode     action           writes (all under ~/Library/Application Support/modularos-engine/)
//   any      none (default)   nothing: nobody clicked
//   back     send             queue/<id>.send     "Send again" of an undelivered item (the helper does it for each to that Mac)
//   info     accept           queue/<id>.accept   "Accept" of a file somebody new wants to send
//   notify   open             queue/<id>.open     click on the notification body; then, like the helper,
//                             runs `modularos app open <id>` when the command is installed
//   notify   later            queue/<id>.later    "Later"
//   notify   reply:<text>     queue/reply-<id>.txt the person's own answer, sent from the field
//   manage   manage-remove-exclusion:<path>  exclusions.json without <path>   "Remove" on that row
//
// Exact formats (the same as Helper.swift writes):
// - <id>.open, <id>.later, <id>.accept: UTF-8, the time of the gesture as Date.toISOString(), no newline.
// - <id>.send: the time, one space, the digest (tailnet.mjs digest(), Helper.swift digest()) of the
//   queue item. The listener sends only an item that still has that digest.
// - reply-<id>.txt: UTF-8, the person's text trimmed of surrounding white space, no framing. Never empty.
// - manage: exclusions.json is written back as the same object with "paths" filtered, compact JSON, no
//   newline; a file that does not parse is left alone.
// Every file is written atomically (temp file + rename). "now" is MODULAROS_TEST_NOW when set.
import fs from 'node:fs';
import { P } from '../../src/paths.mjs';
import { spawnSync } from 'node:child_process';
import { atomicWrite, now } from '../../src/util.mjs';
import { gestureFile, readItem, digest } from '../../src/tailnet.mjs';

const argv = process.argv.slice(2), [mode, id] = argv;
const action = process.env.MODULAROS_FAKE_HELPER_ACTION || 'none';
const at = now().toISOString();
const fits = { info: ['accept'], back: ['send'], notify: ['open', 'later', 'reply'], manage: ['manage-remove-exclusion'] };

if ((fits[mode] ?? []).includes(action.split(':')[0])) {
  if (['open', 'later', 'accept'].includes(action)) atomicWrite(gestureFile(action, id), at);
  if (action === 'send') { const it = readItem(id); if (it) atomicWrite(gestureFile('send', id), `${at} ${digest(it)}`); }
  if (action === 'open' && fs.existsSync(P.shim)) spawnSync(P.shim, ['app', 'open', id], { stdio: 'ignore' });
  if (action.startsWith('reply:') && action.slice(6).trim()) atomicWrite(gestureFile('reply', id), action.slice(6).trim());
  if (mode === 'manage') {
    try {
      const obj = JSON.parse(fs.readFileSync(P.exclusions, 'utf8')), gone = action.slice(action.indexOf(':') + 1);
      atomicWrite(P.exclusions, JSON.stringify({ ...obj, paths: obj.paths.filter(x => x !== gone) }));
    } catch {}
  }
}
if (process.env.MODULAROS_FAKE_HELPER_LOG) fs.appendFileSync(process.env.MODULAROS_FAKE_HELPER_LOG, JSON.stringify({ mode, id, argv }) + '\n');
