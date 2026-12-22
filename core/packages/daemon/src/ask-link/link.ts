/** `dockd ask-link uninstall` and the service's start: take away the `/ask` command modularOS installed before 3.0
 *  (since 3.0 the engine has its own `/ask`). Nothing here installs anything.
 *    - the skills `<claudeDir>/skills/ask/SKILL.md` and Codex's one, only with our marker and a text we wrote
 *      (`texts.ts` or the sum in the state file); one the person edited stays with the warning `edited`; a foreign file
 *      (the engine's skill has another marker), a link or a non-file stays without a word;
 *    - our http hook to `/ask/typed` in `<claudeDir>/settings.json`: while the file is exactly what we wrote, its bytes
 *      from before come back; otherwise only our entry is taken out and everything else stays, keys in place;
 *    - then the state file goes. Twice = `nothing-to-remove`. Writes under the shared `<dir>/hooks.lock`. */
import { createHash } from "node:crypto";
import { lstat, readFile, rmdir, unlink } from "node:fs/promises";
import { atomicWrite, childPath } from "../hooks/install";
import { withHooksLock, type HooksLockDeps } from "../hooks/hooks-lock";
import { HOOK_EVENT, isKnownCodexSkill, isKnownSkill, isOurHook, isOwnCodexSkill, isOwnSkill } from "./texts";

export const ASK_STATE_FILE = "ask-link-state.json";
const STATE_SCHEMA = 1;

export interface AskLinkOptions {
  claudeDir: string;
  clientDir: string;
  /** Codex's skill roots to look in: `CODEX_HOME` or `~/.codex`, and `~/.agents`. */
  codexRoots?: readonly string[];
}

export interface AskLinkReport {
  result: "uninstalled" | "nothing-to-remove";
  paths: { skill: string; settings: string };
  warnings: { code: "edited" | "settings-changed"; message: string; path: string }[];
  summary: string;
}

interface StateDoc {
  schema: number;
  skillSha: string | null;
  createdSkillDirs: string[];
  /** settings.json: did not exist before us; its bytes before our first change (backup path); sha we wrote. */
  settingsCreated: boolean;
  settingsBackup: string | null;
  settingsSha: string | null;
  createdHooksKey: boolean;
  createdEvent: boolean;
  /** The Codex skill we wrote and the folders we created for it (absent in an older state file). */
  codexSkillSha?: string | null;
  createdCodexDirs?: string[];
}

const errCode = (e: unknown): string | undefined => (e as NodeJS.ErrnoException | null)?.code;
const sha = (b: Uint8Array): string => createHash("sha256").update(b).digest("hex");
const isObj = (v: unknown): v is Record<string, unknown> => !!v && typeof v === "object" && !Array.isArray(v);

export function askLinkPaths(claudeDir: string): { skill: string; settings: string } {
  return { skill: childPath(childPath(childPath(claudeDir, "skills"), "ask"), "SKILL.md"), settings: childPath(claudeDir, "settings.json") };
}

async function readState(clientDir: string): Promise<StateDoc | null> {
  try {
    const raw = JSON.parse(await readFile(childPath(clientDir, ASK_STATE_FILE), "utf8")) as StateDoc;
    return raw && raw.schema === STATE_SCHEMA ? raw : null;
  } catch (e) {
    if (errCode(e) === "ENOENT" || e instanceof SyntaxError) return null;
    throw e;
  }
}

type Kind = "absent" | "file" | "link" | "dir" | "other";
async function kindOf(p: string): Promise<Kind> {
  try {
    const st = await lstat(p);
    return st.isSymbolicLink() ? "link" : st.isFile() ? "file" : st.isDirectory() ? "dir" : "other";
  } catch (e) {
    if (errCode(e) === "ENOENT") return "absent";
    if (errCode(e) === "ENOTDIR") return "other";
    throw e;
  }
}

/** Removes our skill under `root`; false = nothing of ours there. A link anywhere on the way = not ours. */
async function removeSkill(root: string, written: string | null | undefined, created: readonly string[], codex: boolean,
  warnings: AskLinkReport["warnings"]): Promise<boolean> {
  const skills = childPath(root, "skills");
  const dir = childPath(skills, "ask");
  const path = childPath(dir, "SKILL.md");
  if (await kindOf(skills) !== "dir" || await kindOf(dir) !== "dir" || await kindOf(path) !== "file") return false;
  const bytes = await readFile(path);
  if (!(codex ? isOwnCodexSkill : isOwnSkill)(bytes)) return false;
  if (!(codex ? isKnownCodexSkill : isKnownSkill)(bytes) && sha(bytes) !== written) {
    warnings.push({ code: "edited", message: `The ${codex ? "Codex " : ""}/ask skill was changed by hand, so modularOS kept it.`, path });
    return false;
  }
  await unlink(path);
  for (const d of [dir, ...(created.includes(skills) ? [skills] : []), ...(created.includes(root) ? [root] : [])]) {
    try { await rmdir(d); } catch (e) { if (!["ENOENT", "ENOTEMPTY", "EEXIST"].includes(errCode(e) ?? "")) throw e; }
  }
  return true;
}

/** settings.json as an object; null = missing, a link (a dotfiles manager), or not the shape we would have written. */
async function readSettings(path: string): Promise<{ bytes: Buffer; mode: number; data: Record<string, unknown> } | null> {
  if (await kindOf(path) !== "file") return null;
  const mode = (await lstat(path)).mode & 0o777;
  const bytes = await readFile(path);
  try {
    const data: unknown = JSON.parse(bytes.toString("utf8"));
    return isObj(data) ? { bytes, mode, data } : null;
  } catch { return null; }
}

function hasOurHook(data: Record<string, unknown>): boolean {
  const ev = isObj(data.hooks) ? (data.hooks as Record<string, unknown>)[HOOK_EVENT] : undefined;
  return Array.isArray(ev) && ev.some((g) => isObj(g) && Array.isArray(g.hooks) && g.hooks.some(isOurHook));
}

/** Our hook groups taken out; an emptied event / `hooks` key goes only when we created it. Input not modified. */
function withoutOurHook(data: Record<string, unknown>, s: StateDoc | null): Record<string, unknown> {
  const out = structuredClone(data);
  if (!isObj(out.hooks)) return out;
  const hooks = out.hooks as Record<string, unknown>;
  const ev = hooks[HOOK_EVENT];
  if (!Array.isArray(ev)) return out;
  const kept: unknown[] = [];
  for (const g of ev) {
    if (!isObj(g) || !Array.isArray(g.hooks)) { kept.push(g); continue; }
    const rest = g.hooks.filter((h) => !isOurHook(h));
    if (rest.length === g.hooks.length) kept.push(g);
    else if (rest.length) kept.push({ ...g, hooks: rest });
  }
  if (kept.length || !(s?.createdEvent ?? true)) hooks[HOOK_EVENT] = kept;
  else delete hooks[HOOK_EVENT];
  if (!Object.keys(hooks).length && (s?.createdHooksKey ?? false)) delete out.hooks;
  return out;
}

const serialize = (d: Record<string, unknown>): Buffer => Buffer.from(`${JSON.stringify(d, null, 2)}\n`, "utf8");

export async function removeAskLink(o: AskLinkOptions, deps: { lock?: HooksLockDeps } = {}): Promise<AskLinkReport> {
  const paths = askLinkPaths(o.claudeDir);
  return withHooksLock(childPath(o.clientDir, "hooks.lock"), async () => {
    const state = await readState(o.clientDir);
    const warnings: AskLinkReport["warnings"] = [];
    let removed = await removeSkill(o.claudeDir, state?.skillSha, state?.createdSkillDirs ?? [], false, warnings);
    for (const root of o.codexRoots ?? []) {
      if (await kindOf(root) === "dir" && await removeSkill(root, state?.codexSkillSha, state?.createdCodexDirs ?? [], true, warnings)) removed = true;
    }
    const set = await readSettings(paths.settings);
    if (set && hasOurHook(set.data)) {
      const same = !!state?.settingsSha && sha(set.bytes) === state.settingsSha;
      const before = same && state.settingsBackup ? await readFile(state.settingsBackup).catch(() => null) : null;
      if (same && state.settingsCreated) await unlink(paths.settings);
      else await atomicWrite(paths.settings, before ?? serialize(withoutOurHook(set.data, state)), set.mode);
      if (!same) warnings.push({ code: "settings-changed", message: "settings.json changed after /ask was installed, so only the /ask hook was taken out.", path: paths.settings });
      removed = true;
    }
    await unlink(childPath(o.clientDir, ASK_STATE_FILE)).catch((e) => { if (errCode(e) !== "ENOENT") throw e; });
    return { result: removed ? "uninstalled" : "nothing-to-remove", paths, warnings,
      summary: removed ? "The old /ask command is removed." : "The old /ask command was not installed." };
  }, deps.lock);
}
