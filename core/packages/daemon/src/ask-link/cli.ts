/** `dockd ask-link uninstall [--json] [--claude-dir <abs>] [--codex-dir <abs>] [--client-dir <dir>]`: the CLI over
 *  `removeAskLink` (`link.ts`), used by `scripts/odinstaluj.sh`; `removeAskLinkAtStart` is the same step at the
 *  service's start.
 *
 *  Claude directory: `--claude-dir` > `CLAUDE_CONFIG_DIR` (env, then the login shell) > `~/.claude`. Codex: `--codex-dir`
 *  > `CODEX_HOME` (env) > `~/.codex` together with `~/.agents`. `<dir>` of the service from `resolveDockPaths(env)`.
 *  `--json`: `{schema: 1, command, result, exitCode, paths, warnings, summary, error?}`. Exit codes: 0 result; 1 lock or
 *  I/O; 2 wrong usage. */
import { homedir } from "node:os";
import { HooksLockedError, type HooksLockDeps } from "../hooks/hooks-lock";
import { absolutePath } from "../hooks/install";
import { DockPathsError, resolveDockPaths } from "../paths";
import { claudeConfigDir, processAgentLinkIo, type AgentLinkIo } from "../agent-link/cli";
import { removeAskLink, type AskLinkReport } from "./link";

export const ASK_LINK_SCHEMA = 1;
const FLAGS = ["--claude-dir", "--codex-dir", "--client-dir"] as const;
interface Dirs { claudeDir: string | null; codexDir: string | null; clientDir: string | null }

class AskLinkUsageError extends Error {}

function parse(argv: readonly string[]): Dirs {
  const seen = new Map<string, string>();
  const words: string[] = [];
  for (let i = 0; i < argv.length; i++) {
    const t = argv[i];
    if (t === "--json") continue;
    if (!t.startsWith("-")) { words.push(t); continue; }
    if (!(FLAGS as readonly string[]).includes(t)) throw new AskLinkUsageError(`unknown flag: ${t}`);
    const v = argv[++i];
    if (!v || !v.startsWith("/") || v.includes("\0")) throw new AskLinkUsageError(`${t} must be an absolute path`);
    seen.set(t, v);
  }
  if (words.length !== 1 || words[0] !== "uninstall") throw new AskLinkUsageError("the only command is uninstall");
  const [claudeDir, codexDir, clientDir] = FLAGS.map((f) => seen.get(f) ?? null);
  return { claudeDir, codexDir, clientDir };
}

async function remove(dirs: Dirs, io: AgentLinkIo, home: string, deps: { lock?: HooksLockDeps }): Promise<AskLinkReport> {
  const claudeDir = await claudeConfigDir({ command: "status", json: false, dryRun: false, expect: null, claudeDir: dirs.claudeDir, app: null, clientDir: null }, io, home);
  const env = io.env.CODEX_HOME;
  const codexDir = dirs.codexDir ?? (env?.startsWith("/") && !env.includes("\0") ? env : null);
  // A custom Codex root stays self-contained.
  const codexRoots = codexDir ? [codexDir] : [`${home}/.codex`, `${home}/.agents`];
  const clientDir = absolutePath(dirs.clientDir ?? resolveDockPaths({ env: { ...io.env }, home }).dir, { home, cwd: io.cwd });
  return removeAskLink({ claudeDir, clientDir, codexRoots }, deps);
}

export async function askLinkMain(argv: readonly string[], io: Partial<AgentLinkIo> = {}, deps: { lock?: HooksLockDeps } = {}): Promise<number> {
  const full: AgentLinkIo = { ...processAgentLinkIo(), ...io };
  if (!io.loginVar && io.env) delete full.loginVar;
  const doc = { schema: ASK_LINK_SCHEMA, command: "uninstall" };
  const json = argv.includes("--json");
  try {
    const r = await remove(parse(argv), full, absolutePath(full.env.HOME || homedir(), { cwd: full.cwd }), deps);
    if (json) await full.stdout(`${JSON.stringify({ ...doc, ...r, exitCode: 0 }, null, 2)}\n`);
    else {
      await full.stdout(`${r.summary}\n`);
      if (r.warnings.length) await full.stderr(r.warnings.map((w) => `warning: ${w.message}\n`).join(""));
    }
    return 0;
  } catch (e) {
    const usage = e instanceof AskLinkUsageError || e instanceof DockPathsError;
    const locked = e instanceof HooksLockedError;
    const code = (e as NodeJS.ErrnoException | null)?.code;
    const message = usage ? (e as Error).message : locked ? "Another modularOS step is writing these files. Try again in a moment."
      : typeof code === "string" && /^E[A-Z0-9]+$/.test(code) ? code : "unexpected";
    const exitCode = usage ? 2 : 1;
    if (json) await full.stdout(`${JSON.stringify({ ...doc, result: "error", exitCode, paths: null, warnings: [], summary: message, error: { kind: usage ? "usage" : locked ? "locked" : "io", message } }, null, 2)}\n`);
    else await full.stderr(`dockd ask-link: ${message}\n`);
    return exitCode;
  }
}

/** Once at the service's start, after it holds its lock. `custom` (a `MC_DOCK_DIR` service: tests, sandboxes) =
 *  `skipped`, so no test run ever touches a real `~/.claude`. Never throws: tried again at the next start. */
export async function removeAskLinkAtStart(o: { env: NodeJS.ProcessEnv; home: string; clientDir: string; custom: boolean;
  loginVar?: (name: string) => Promise<string | null> }): Promise<AskLinkReport["result"] | "skipped"> {
  if (o.custom) return "skipped";
  const io: AgentLinkIo = { stdout: () => undefined, stderr: () => undefined, env: o.env, cwd: o.home, script: "", ...(o.loginVar ? { loginVar: o.loginVar } : {}) };
  return remove({ claudeDir: null, codexDir: null, clientDir: o.clientDir }, io, o.home, {}).then((r) => r.result, () => "skipped" as const);
}
