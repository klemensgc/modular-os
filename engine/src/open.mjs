// A new conversation with the superagent, only ever after a person's click: in the Claude app when it is
// there (the prompt is filled in, the person presses Enter), otherwise in Terminal.
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { P } from './paths.mjs';
import { atomicWrite, readJson, tildify, testEnv, testing } from './util.mjs';

// One word for a shell.
export const q = s => `'${String(s).replace(/'/g, `'\\''`)}'`;
export const installedClient = () => readJson(P.manifest, null)?.client ?? null;

export const appPath = () => testEnv('MODULAROS_ENGINE_APP') ?? '/Applications/moduleONE.app';
export const claudeApp = () => fs.existsSync(testEnv('MODULAROS_ENGINE_CLAUDE_APP') ?? '/Applications/Claude.app');
// Where it can open: not in Terminal when only the Claude app has Claude Code (build.mjs looks). And where the person
// wants it to: null until they chose. A choice that is gone, or none: the Claude app when it is there.
export const places = (client, app = client === 'claude' && claudeApp()) =>
  [...(app && readJson(P.listenerState, {}).terminal === false ? [] : ['terminal']), ...(app ? ['claude'] : [])];
export const chosen = () => readJson(P.where, {}).where ?? null;

// request: what stands after /superagent, for example "answer <id>". Codex gets its sandbox on the
// command line; answering a question it is read-only.
const promptFor = (client, request) => `${client === 'claude' ? '/' : '$'}superagent${request && ` ${request}`}`;
const sandbox = (client, request) => (client === 'codex' ? ['-s', /^answer [0-9a-f]{12}$/.test(request) ? 'read-only' : 'workspace-write', '-a', 'on-request'] : []);
export const commandFor = (client, request) => [...(request ? sandbox(client, request) : []), promptFor(client, request)];
// A test (another home) opens nothing, whatever it forgot to set.
export function openSession(client, request = '') {
  const prompt = promptFor(client, request);
  const file = path.join(P.program, 'superagent.command'), dry = testing();
  const all = places(client), run = args => dry || spawnSync('/usr/bin/open', args, { stdio: 'ignore' }).status === 0;
  if ((all.includes(chosen()) ? chosen() : all.at(-1)) === 'claude') {
    const url = `claude://code/new?folder=${encodeURIComponent(P.home)}&q=${encodeURIComponent(prompt)}`;
    if (run([url])) return { opened: 'claude', text: dry ? url : 'Opened a new conversation in the Claude app: press Enter there.' };
  }
  atomicWrite(file, `#!/bin/sh\ncd ${q(P.home)} || exit 1\nexport PATH=${q(path.dirname(P.shim))}:"$PATH"\nexec ${[client, ...sandbox(client, request)].join(' ')} ${q(prompt)}\n`);
  fs.chmodSync(file, 0o755);
  if (!run(['-a', 'Terminal', file])) throw new Error('could not open Terminal');
  return { opened: 'terminal', text: dry ? file : `Opened a new Terminal in ${tildify(P.home)} with ${client}.` };
}
