// Every path and constant of build C. Paths are getters, so a changed HOME
// (tests) relocates the whole program even after import.
import os from 'node:os';
import { join } from 'node:path';

export const TOOL = 'modularos-c';
export const SKILLS = ['superagent', 'ask', 'send-file'];
export const PORT = 48231;
export const LABEL = 'ai.modularos.c';
export const HELPER_ID = 'ai.modularos.c.helper';
export const BLOCK_START = '<!-- modularos-c:start -->';
export const BLOCK_END = '<!-- modularos-c:end -->';
export const SKILL_MARK = '<!-- modularos-c -->';
export const GENERATED = '[[modularos-generated]]';
export const SHELVES = ['projects', 'people', 'rules', 'me', 'private'];
export const RULES_FILE = `${TOOL}.rules`;

const H = () => os.homedir();
const claude = () => process.env.CLAUDE_CONFIG_DIR || join(H(), '.claude');
const codex = () => process.env.CODEX_HOME || join(H(), '.codex');
const home = () => join(H(), TOOL);
const data = () => join(H(), 'Library', 'Application Support', TOOL);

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
  get homeSettings() { return join(home(), '.claude', 'settings.json'); },
  get homeSettingsLocal() { return join(home(), '.claude', 'settings.local.json'); },
  // outside home
  get data() { return data(); },
  get exclusions() { return join(data(), 'exclusions.json'); },
  get queue() { return join(data(), 'queue'); },
  get sentLog() { return join(data(), 'sent.log'); },
  get manifest() { return join(data(), 'manifest.json'); },
  get program() { return join(H(), '.local', 'share', TOOL); },
  get shim() { return join(H(), '.local', 'bin', TOOL); },
  get launchAgent() { return join(H(), 'Library', 'LaunchAgents', `${LABEL}.plist`); },
  // stage 2: the helper bundle in the program dir and the state file it may leave in the data dir
  get helperApp() { return join(H(), '.local', 'share', TOOL, 'Helper.app'); },
  get helperBin() { return join(H(), '.local', 'share', TOOL, 'Helper.app', 'Contents', 'MacOS', 'Helper'); },
  get helperState() { return join(data(), 'helper.json'); },
  get listenerLog() { return join(data(), 'listener.log'); },
  get listenerState() { return join(data(), 'listener.json'); },
  get watch() { return join(data(), 'watch.json'); }, // the running inbox wait: {pid}
  get received() { return join(H(), 'modularos-received'); }, // files from other people; uninstall leaves them
  get accepted() { return join(data(), 'accepted.json'); }, // logins whose files the person accepted
  // never collected (R7, FAKTY 6)
  get ownHomes() {
    return [home(), join(H(), 'modularos-x'), join(H(), 'modularOS-guide'), join(H(), '.modular-context')];
  },
};
