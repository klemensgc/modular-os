// What Claude Code and Codex may do without asking, and what they always ask about. install writes it;
// `modularos permissions` adds, after the person's yes in their own terminal, what is missing.
import fs from 'node:fs';
import path from 'node:path';
import { P, TOOL } from './paths.mjs';
import { atomicWrite, readJson, writeJson, readText as read } from './util.mjs';
import { editRules } from './clients.mjs';

const HOME = '~/modularos-superagent';
// ask wins over allow in every mode: what leaves because somebody else asked, and who is trusted, is the
// person's yes. So is which computer gets work or gives it, what goes into the project, and an opened address. The endings keep work in a folder called modularos-... free of questions.
export const RULES = {
  ask: ['answer*send*--text*', 'file*send*--re *', 'file*accept*--computer*', 'ask*send*--confirm*', 'trust*add*--answers*', 'people*link*--confirm*', 'install*--yes*', 'uninstall*--yes*',
    'delegate allow *', 'delegate use *', 'delegate apply *', 'delegate*--net *', 'delegate*--secret *', 'delegate*--confirm *'].map(r => `Bash(*${TOOL}*${r})`),
  // Only the app speaks and clicks for the person, and shows them a thread; an agent never does.
  deny: ['say', 'answer', 'thread', 'build', 'file', 'forget', 'find', 'open --from', 'allow', 'later', 'passed', 'cards'].flatMap(c => [`Bash(${TOOL} app ${c}*)`, `Bash(*/${TOOL} app ${c}*)`]),
};
export const ALLOW = [`Bash(${TOOL} *)`, `Bash(~/.local/bin/${TOOL} *)`, `Read(${HOME}/drafts/**)`, 'Read(~/modularos-received/**)', `Edit(${HOME}/drafts/**)`];
// Codex: install, uninstall and permissions are not here.
const CMDS = ['collect', 'exclude', 'batch', 'base', 'search', 'inbox', 'people', 'ask', 'read', 'answer', 'file', 'delegate', 'guide', 'doctor', 'open', 'app', 'said', 'trust', 'start', 'update', 'app-install'];
const rule = (cmd, decision, why) => `prefix_rule(pattern=[${JSON.stringify([TOOL, `~/.local/bin/${TOOL}`, P.shim])}, ${cmd}], decision="${decision}", justification="${why}")\n`;
const words = s => s.split(' ').map(w => `"${w}"`).join(', ');
// The strictest matching rule wins in Codex. allow: the commands that run without a question.
export const codexRules = (allow = CMDS) => (allow.length ? rule(JSON.stringify(allow), 'allow', 'modularOS') : '')
  + rule(words('answer send'), 'prompt', 'Sends this answer to a teammate') + rule(words('file send --re'), 'prompt', 'Sends this file after a question from somebody else')
  + rule(words('file accept --computer'), 'prompt', 'Lets anyone who uses this shared computer write to you')
  + rule(words('ask send --confirm'), 'prompt', 'Sends this to a teammate') + rule(words('trust add'), 'prompt', 'Answers to this person will go out without your yes')
  + rule(words('people link --confirm'), 'prompt', 'Changes whose Mac gets questions to this person') + rule(words('install'), 'prompt', 'Installs modularOS again')
  + rule('"delegate", ["allow", "use"]', 'prompt', 'Lets one of your computers send work to another') + rule(words('delegate apply'), 'prompt', 'Puts the finished work into your project')
  + rule('"delegate", "send", ["--confirm", "--net", "--secret"]', 'prompt', 'Sends this work to another computer') + rule(words('delegate more'), 'prompt', 'Sends more of this work to another computer')
  + rule(words('uninstall'), 'prompt', 'Removes modularOS') + rule(words('app say'), 'forbidden', 'Only the modularOS app speaks for you')
  + rule(words('app answer'), 'forbidden', 'Only you answer in the modularOS app')
  + rule(words('app thread'), 'forbidden', 'Only the modularOS app shows a thread; use inbox take')
  + rule(words('app build'), 'forbidden', 'Only your click in the modularOS app starts this')
  + ['file', 'forget', 'find', 'open --from', 'allow', 'later', 'passed', 'cards'].map(c => rule(words(`app ${c}`), 'forbidden', 'Only you do this in the modularOS app')).join('');
export const codexAllowed = () => { try { return JSON.parse(/, (\[[^\]]*\])\], decision="allow"/.exec(read(P.codexRules))[1]); } catch { return []; } };

// Codex can let a model answer its permission prompts. Then the prompt is not the person's yes.
export const codexReviewer = () => /^\s*approvals_reviewer\s*=\s*["'](?!user)/m.test(read(path.join(P.codexDir, 'config.toml')));

export function missing() {
  const s = readJson(P.claudeSettings, {})?.permissions ?? {}, has = codexAllowed(), lists = { ...RULES, allow: ALLOW };
  const claude = Object.fromEntries(Object.entries(lists).map(([k, rules]) => [k, rules.filter(r => !s[k]?.includes(r))]));
  return { claude, codex: fs.existsSync(P.codexRules) ? CMDS.filter(c => !has.includes(c) && (c !== 'delegate' || fs.existsSync(P.targets))) : [] }; // an update brought it; who sends no work misses nothing
}
export const allow = () => {
  editRules({ ...RULES, allow: ALLOW }, true);
  if (fs.existsSync(P.codexRules)) atomicWrite(P.codexRules, codexRules());
  const m = readJson(P.manifest, {});
  writeJson(P.manifest, { ...m, noAllow: undefined });
};
