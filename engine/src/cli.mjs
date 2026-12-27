#!/usr/bin/env node
// argv dispatch only.
import fs from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { GENERATED, TOOL, P } from './paths.mjs';
import { out } from './util.mjs';
import { fileCommand } from './files.mjs';
import { collect } from './collect.mjs';
import { exclude } from './exclude.mjs';
import { batchCommand } from './batch.mjs';
import { baseCommand } from './base.mjs';
import { searchCommand } from './search.mjs';
import { install, uninstall, doctor, open, permissions } from './install.mjs';
import { appCommand } from './app.mjs';
import { saidCommand } from './say.mjs';
import { trustCommand } from './trust.mjs';
import { start } from './start.mjs';
import { update, selftest } from './update.mjs';
import { peopleCommand } from './people.mjs';
import { delegateCommand } from './delegate.mjs';
import { askCommand, inboxCommand, readCommand, answerCommand } from './ask.mjs';

const COMMANDS = { collect, exclude, batch: batchCommand, base: baseCommand, search: searchCommand, install, uninstall, doctor, open, permissions, start,
  people: peopleCommand, ask: askCommand, inbox: inboxCommand, read: readCommand, answer: answerCommand, file: fileCommand, delegate: delegateCommand, app: appCommand, said: saidCommand, trust: trustCommand, update, selftest,
  'app-install': args => { process.exitCode = spawnSync('/bin/sh', [fileURLToPath(new URL('../scripts/app-install.sh', import.meta.url)), ...args], { stdio: 'inherit' }).status ?? 1; },
  guide: () => out(fs.readFileSync(P.homeClaudeMd, 'utf8')) };
const APP = ['status', 'list', 'get', 'log', 'set', 'do', 'show', 'report', 'mark']; // the app's own command before 3.0 had this name
// How each is used: its own error says it, and the guide has them all in one place.
const HELP = `usage: ${TOOL} <${Object.keys(COMMANDS).join('|')}>\nAll of them in full: ${TOOL} guide`;

const [cmd, ...args] = process.argv.slice(2);
const fn = Object.hasOwn(COMMANDS, cmd) ? COMMANDS[cmd] : null;
if (!fn) {
  const app = APP.includes(cmd);
  process.stderr.write(`${GENERATED}\n${app ? `That is an app command: use ${TOOL}-app ${cmd}` : `${cmd && cmd !== 'help' ? `unknown command: ${cmd}\n` : ''}${HELP}`}\n`);
  process.exit(app ? 2 : 1);
}
try {
  await fn(args);
} catch (e) {
  process.stderr.write(`${GENERATED}\n${TOOL}: ${e.message}\n`);
  process.exit(1);
}
