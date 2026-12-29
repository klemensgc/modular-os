// Every name, path and constant of the engine. Paths are getters, so a changed HOME
// (tests) relocates the whole program even after import.
import fs from 'node:fs';
import os from 'node:os';
import { join } from 'node:path';

export const TOOL = 'modularos';
export const WIRE = 'modularos-c'; // the name on the network: Macs from before 3.0 answer only to it
export const VERSION = JSON.parse(fs.readFileSync(new URL('../package.json', import.meta.url), 'utf8')).version;
const ENGINE = 'modularos-engine';
export const SKILLS = ['superagent', 'ask', 'send-file', 'delegate'];
export const PORT = 48231;
export const WORK_SINCE = '3.4.0'; // the release that brings /delegate: an older one says no `work` in hello
export const LABEL = 'ai.modularos.engine';
export const SKILL_MARK = '<!-- modularos-engine -->';
export const GENERATED = '[[modularos-generated]]';
export const SHELVES = ['projects', 'people', 'setup', 'rules', 'me', 'private'];
export const RULES_FILE = `${TOOL}.rules`;

const H = () => os.homedir();
const claude = () => process.env.CLAUDE_CONFIG_DIR || join(H(), '.claude');
const codex = () => process.env.CODEX_HOME || join(H(), '.codex');
const home = () => join(H(), 'modularos-superagent');
const MAC = process.platform === 'darwin', data = () => (MAC ? join(H(), 'Library', 'Application Support', ENGINE) : join(H(), '.local', 'state', ENGINE));

export const P = {
  get user() { return H(); },
  // clients
  get claudeDir() { return claude(); },
  get codexDir() { return codex(); },
  get claudeHistory() { return join(claude(), 'history.jsonl'); },
  get codexHistory() { return join(codex(), 'history.jsonl'); },
  get codexSessions() { return join(codex(), 'sessions'); },
  get claudeGlobal() { return join(claude(), 'CLAUDE.md'); },
  get codexGlobal() { return join(codex(), 'AGENTS.md'); },
  get codexOverride() { return join(codex(), 'AGENTS.override.md'); },
  get codexRules() { return join(codex(), 'rules', RULES_FILE); },
  get claudeSkills() { return join(claude(), 'skills'); },
  get codexSkills() { return join(H(), '.agents', 'skills'); },
  get skillDirs() {
    return ['claude', 'codex'].flatMap(client => SKILLS.map(name =>
      ({ client, name, dir: join(client === 'claude' ? P.claudeSkills : P.codexSkills, name) })));
  },
  // home
  get home() { return home(); },
  get homeClaudeMd() { return join(home(), 'CLAUDE.md'); },
  get homeAgentsMd() { return join(home(), 'AGENTS.md'); },
  get base() { return join(home(), 'base'); },
  get baseIndex() { return join(home(), 'base', 'index.md'); },
  get prompts() { return join(home(), 'prompts'); },
  get promptsFile() { return join(home(), 'prompts', 'prompts.jsonl'); },
  get inbox() { return join(home(), 'inbox'); },
  get drafts() { return join(home(), 'drafts'); },
  get state() { return join(home(), 'state'); },
  get collectState() { return join(home(), 'state', 'collect.json'); },
  get analysedState() { return join(home(), 'state', 'analysed.json'); },
  get batchState() { return join(home(), 'state', 'batch.json'); },
  get peopleState() { return join(home(), 'state', 'people.json'); },
  get claudeSettings() { return join(claude(), 'settings.json'); },
  get claudeManaged() { return join(os.userInfo().homedir !== H() ? claude() : MAC ? '/Library/Application Support/ClaudeCode' : '/etc/claude-code', 'managed-settings.json'); },
  get homeSettings() { return join(home(), '.claude', 'settings.json'); },
  get homeSettingsLocal() { return join(home(), '.claude', 'settings.local.json'); },
  // outside home
  get data() { return data(); },
  get exclusions() { return join(data(), 'exclusions.json'); },
  get queue() { return join(data(), 'queue'); },
  get sentLog() { return join(data(), 'sent.log'); },
  get manifest() { return join(data(), 'manifest.json'); },
  get program() { return join(H(), '.local', 'share', ENGINE); },
  get shim() { return join(H(), '.local', 'bin', TOOL); },
  get launchAgent() { return join(H(), 'Library', 'LaunchAgents', `${LABEL}.plist`); },
  // stage 2: the helper bundle in the program dir and the state file it may leave in the data dir
  get helperApp() { return join(H(), '.local', 'share', ENGINE, 'Helper.app'); },
  get helperState() { return join(data(), 'helper.json'); },
  get listenerLog() { return join(data(), 'listener.log'); },
  get listenerState() { return join(data(), 'listener.json'); },
  get app() { return join(data(), 'app.json'); }, // what the app shows; written only by the listener
  get superagent() { return join(data(), 'superagent.json'); }, // the conversation that ran inbox wait last
  get trust() { return join(data(), 'trust.json'); }, // people whose questions may be answered without a yes
  // where the base built in the background is; not in the home, so that a new installation never goes on with it by itself
  get build() { return join(data(), 'build.json'); },
  get buildAsk() { return join(data(), 'build'); }, // the app's click: start or stop
  get where() { return join(data(), 'where.json'); }, // where the person wants the superagent to open
  get say() { return join(data(), 'say'); }, // words from the app for the superagent
  get began() { return join(data(), 'began'); }, // conversations the window began or opened again: they may be summed up
  get daily() { return join(data(), 'daily.json'); }, // {off}: no daily summaries
  get said() { return join(data(), 'said.json'); }, // the superagent's last sentence for the app
  get update() { return join(data(), 'update.json'); }, // {off} and what became of the last update
  get outbox() { return join(data(), 'outbox'); }, // copies of files on their way
  get slow() { return join(data(), 'slow.json'); }, // ids of answers whose delay a conversation heard of
  get lock() { return join(data(), 'take.lock'); }, // held while an inbox wait picks a question
  get watch() { return join(data(), 'watch.json'); }, // the running inbox wait: {pid}
  get cards() { return join(data(), 'cards.json'); }, // the running app that shows cards: {pid}
  get received() { return join(H(), 'modularos-received'); }, // files from other people; uninstall leaves them
  get accepted() { return join(data(), 'accepted.json'); }, // logins whose files the person accepted
  // /delegate. The laptop: its targets, and a folder for each piece of work. The target: who may send, and its last trial
  get delegate() { return join(data(), 'delegate'); },
  get targets() { return join(data(), 'delegate', 'targets.json'); },
  get workAllow() { return join(data(), 'delegate', 'allow.json'); },
  get workReady() { return join(data(), 'delegate', 'ready.json'); },
  get work() { return join(H(), 'modularos-work'); }, // the work itself, on the target
  // never collected (R7, FAKTY 6)
  get ownHomes() {
    return [home(), P.work, join(H(), 'modularos-c'), join(H(), 'modularOS-guide'), join(H(), '.modular-context')];
  },
};
