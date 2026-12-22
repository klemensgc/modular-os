import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// The digest the window binds to Send (Helper.swift) must equal the listener's (tailnet.mjs).
// Compiles the helper into a temp dir and runs it only in its "digest" mode, which exits before
// any AppKit object exists: no window, no notification. Skipped without swiftc.
const ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'mosc-digest-'));
process.env.HOME = path.join(ROOT, 'home');
fs.mkdirSync(process.env.HOME);
const { digest } = await import('../src/tailnet.mjs');
after(() => fs.rmSync(ROOT, { recursive: true, force: true }));

const REPO = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const swiftc = spawnSync('/bin/sh', ['-c', 'xcode-select -p && command -v swiftc'], { stdio: 'ignore' }).status === 0;

const ITEMS = [
  { id: 'aaaaaaaaaaaa', kind: 'question', to: { node: 'nB', login: 'b@x', name: 'Ben B', device: 'mac-b' },
    text: 'Who runs the Port tests?', attachments: [], attachmentSums: [], state: 'draft' },
  { id: 'bbbbbbbbbbbb', kind: 'answer', re: 'cccccccccccc', to: { node: 'nA', login: 'ann@x', name: 'Zoë Łukasiewicz 🧪', device: 'mąc-ä' },
    text: 'Źródło: notes.md\n\n- Leon runs the tests.\n- 日本語 and emoji 👩‍🔬, "quotes", tab\tend',
    attachments: ['/Users/x/w/port/notes.md', '/Users/x/w/port/plan ü.pdf'], attachmentSums: ['a'.repeat(64), 'b'.repeat(64)], state: 'draft' },
  { id: 'dddddddddddd', kind: 'answer', re: '', to: { node: '', login: '', name: '', device: '' }, text: '', state: 'draft' },
];

test('Swift and Node compute the same digest (Unicode, attachments, empty fields)', { skip: !swiftc && 'no swiftc' }, () => {
  const out = path.join(ROOT, 'build');
  assert.equal(spawnSync('/bin/sh', [path.join(REPO, 'scripts', 'build-helper.sh'), out], { stdio: 'ignore' }).status, 0, 'build');
  const bin = path.join(out, 'Helper.app', 'Contents', 'MacOS', 'Helper');
  for (const item of ITEMS) {
    const file = path.join(ROOT, `${item.id}.json`);
    fs.writeFileSync(file, JSON.stringify(item, null, 2));
    const r = spawnSync(bin, ['digest', file], { encoding: 'utf8', env: { HOME: process.env.HOME, PATH: '/usr/bin:/bin' }, timeout: 20000 });
    assert.equal(r.status, 0, item.id);
    assert.equal(r.stdout.trim(), digest(item), item.id);
  }
  assert.notEqual(digest(ITEMS[1]), digest({ ...ITEMS[1], attachmentSums: ['b'.repeat(64), 'a'.repeat(64)] }));
});
