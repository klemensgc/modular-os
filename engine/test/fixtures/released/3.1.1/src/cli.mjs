#!/usr/bin/env node
// argv dispatch only.
import fs from 'node:fs';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { GENERATED, TOOL, P } from './paths.mjs';
import { out } from './util.mjs';
import { fileCommand } from './files.mjs';
import { collect, scope } from './collect.mjs';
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
import { askCommand, inboxCommand, readCommand, answerCommand } from './ask.mjs';

const COMMANDS = { scope, collect, exclude, batch: batchCommand, base: baseCommand, search: searchCommand, install, uninstall, doctor, open, permissions, start,
  people: peopleCommand, ask: askCommand, inbox: inboxCommand, read: readCommand, answer: answerCommand, file: fileCommand, app: appCommand, said: saidCommand, trust: trustCommand, update, selftest,
  'app-install': args => { process.exitCode = spawnSync('/bin/sh', [fileURLToPath(new URL('../scripts/app-install.sh', import.meta.url)), ...args], { stdio: 'inherit' }).status ?? 1; },
  guide: () => out(fs.readFileSync(P.homeClaudeMd, 'utf8')) };
const APP = ['status', 'list', 'get', 'log', 'set', 'do', 'show', 'report', 'mark']; // the app's own command before 3.0 had this name
const HELP = `usage: ${TOOL} <command>
  start --json | start --yes [--skip <person>]... | guide | scope [--json] | collect [--init] [--include-unknown]
  exclude add <path> | exclude list | exclude remove | batch next [--all] | batch commit <batch-id> <file.json>
  base apply <file.json> | base reindex | base index | base show <node> | search <words...>
  people | people link [--confirm] <slug> <device> | trust add <person> --answers | trust remove <person> | trust list
  ask send [--confirm] --to <person or device> --text <text> | ask wait <id> [--seconds n]
  inbox [wait | take <id> | drop <id>] | read <question id> <path>
  answer send <question id> --text <text> [--attach <path>]... | answer auto <question id> --text <text>
  file send --to <person or device> <path>... | file send --re <question id> [--to <person or device>] <path>... | file accept <id>
  app resend <id>... | app open [<id>] | said <id> --text <one sentence> | open | doctor | permissions
  update | update on | update off | app-install
  install [--plan] [--yes] [--open] [--no-allow] [--client claude|codex] | uninstall [--yes | --delete-data]`;

const [cmd, ...args] = process.argv.slice(2);
const fn = Object.hasOwn(COMMANDS, cmd) ? COMMANDS[cmd] : null;
if (!fn && APP.includes(cmd)) {
  process.stderr.write(`${GENERATED}\nThat is an app command: use ${TOOL}-app ${cmd}\n`);
  process.exit(2);
}
if (!fn) {
  process.stderr.write(`${GENERATED}\n${cmd && cmd !== 'help' ? `unknown command: ${cmd}\n` : ''}${HELP}\n`);
  process.exit(1);
}
try {
  await fn(args);
} catch (e) {
  process.stderr.write(`${GENERATED}\n${TOOL}: ${e.message}\n`);
  process.exit(1);
}
