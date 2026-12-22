#!/usr/bin/env node
// argv dispatch only.
import fs from 'node:fs';
import { GENERATED, TOOL, P } from './paths.mjs';
import { out } from './util.mjs';
import { fileCommand } from './files.mjs';
import { collect, scope } from './collect.mjs';
import { exclude } from './exclude.mjs';
import { batchCommand } from './batch.mjs';
import { baseCommand } from './base.mjs';
import { searchCommand } from './search.mjs';
import { install, uninstall, doctor, open } from './install.mjs';
import { peopleCommand } from './people.mjs';
import { askCommand, inboxCommand, readCommand, answerCommand } from './ask.mjs';

const COMMANDS = { scope, collect, exclude, batch: batchCommand, base: baseCommand, search: searchCommand, install, uninstall, doctor, open,
  people: peopleCommand, ask: askCommand, inbox: inboxCommand, read: readCommand, answer: answerCommand, file: fileCommand,
  guide: () => out(fs.readFileSync(P.homeClaudeMd, 'utf8')) };
const HELP = `usage: ${TOOL} <command>
  scope [--json] | collect [--init] [--include-unknown] | exclude add <path> | exclude list | exclude remove | guide
  batch next [--all] | batch commit <batch-id> <file.json> | base apply <file.json> | base reindex | base index | base show <node>
  search <words...> | people | people link <slug> <device> | inbox [wait | take <question id>]
  ask send --to <person or device> --text <text> | ask wait <id> [--seconds n] | read <question id> <path>
  answer send <question id> --text <text> [--attach <path>]...
  file send --to <person or device>|--re <question id> [--seconds n] <path>... | file accept <id>
  install [--plan] [--yes] [--no-open] [--client claude|codex] | uninstall [--all] [--yes] | doctor | open [--question <id>]`;

const [cmd, ...args] = process.argv.slice(2);
const fn = Object.hasOwn(COMMANDS, cmd) ? COMMANDS[cmd] : null;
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
