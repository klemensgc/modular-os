/** Multiplayer, recipient side: the agent that answers other people (WP-SUPERAGENT-CC §6, 2.10).
 *
 *  For each approved question (a card's "Let my agent answer", or "Always for <name>") a fresh `claude -p` process
 *  starts; it only reads and ends after its answer. There is no other engine (Codex is not an answerer any more) and
 *  no verdict other than an answer:
 *  - Read only. `--restricted` removes every tool that runs commands or code and WebFetch and keeps the file tools to
 *    the working folder and the `--add-dir` folders; `--tools "Read,Glob,Grep"` leaves no tool that writes; files with
 *    passwords and keys are denied by rules (`SECRET_FILE_PATTERNS`); no MCP server, hook, plugin, skill, CLAUDE.md or
 *    slash command (`--safe-mode`, `--strict-mcp-config`, `disableAllHooks`); nothing is kept as a session
 *    (`--no-session-persistence`); whatever would ask for a permission is denied (`--permission-mode dontAsk`,
 *    `--permission-prompts none`).
 *  - What it reads: the folders of the read scope (`read-scope.ts`, computed right before the start), the past sessions
 *    of those folders (`superagent-context.ts`) only after the Learn consent, and the brief `peer` (P3's
 *    `buildBrief("peer")`: today.md, work.md, notes.md) in its system prompt after the fixed `ANSWERER_SYSTEM`. Without
 *    a brief: the day, the owner's name and superagent.md (masked, cut). Its working folder is a new empty temporary
 *    folder (0700) per question, removed after the run: question A and question B never share a folder or a process.
 *  - Its steps are visible: the stream (`stream-json --verbose`) is read line by line; tool calls become step lines
 *    (`agent-trace.ts`, names and paths only); events with tool results are dropped unread.
 *  - The question reaches it only on stdin, between markers with a random tag, as data; the system prompt and the
 *    arguments are the same bytes whatever the question says.
 *  - Its answer (`text`, `knows`, `source`) goes through the unsafe-character list, masking and the 16 000-character
 *    cut; one that holds a strong secret never leaves (`secret-blocked`). `knows: true` → `answer-ready` (review, the
 *    card's Send/Edit/Don't send) or `answered` at once for a pair with "Send without asking"; `knows: false` →
 *    `answer-ready` with `knows: false` (the card "Your agent doesn't know", only "Answer yourself"; never sent as it
 *    is, whatever the pair's setting).
 *  - Model: Glauka's choice (`runWithModel`); without one no `--model` (the account's default; journal
 *    `answerer.model-default`; S1 pkt 9: SessionStart carries no model).
 *  - Valves (not usage limits): AGENT_RUNNING_PER_PAIR runs per pair and AGENT_RUNNING_MAX per Mac; more wait in a
 *    queue. A wall-clock limit (AGENT_RUN_MAX_MS) and an output limit end the process group. Stop ends it as well.
 *  - The request stays `allowed` while the agent works (`agentStage` `queued` | `working`).
 *  - 2.10.5: the process gets the login shell's environment like every other `claude` of the service (`loginEnv`,
 *    the service's own only without one; the journal names which). Before the start Claude Code is checked with that
 *    environment (`claude auth status`, `claude --version`, kept per binary and its modification time): signed out →
 *    `agent-signed-out`, older than SUPERAGENT_MIN_CLAUDE → `agent-claude-old`; a check that cannot tell does not
 *    block. A failed run leaves its exit code and the class of its stderr (`stderrClass`) in `in.agent.end`, never the
 *    text; a stderr of a signed-out CLI or an unknown flag ends with the same two reasons.
 *  - Restart: a recorded process that `ps` still shows exactly is ended and the request runs once more; after
 *    AGENT_TRIES_MAX runs it fails `recipient-restarted`. A request an older build left waiting for a proposal or a
 *    question to its person (`needs-person`, `asks-owner`) fails `recipient-restarted` (§7.4). */
import { spawn, type ChildProcess } from "node:child_process";
import { mkdtemp, rm, stat, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { claudeAuthStatus, claudeVersion, compareClaudeVersions } from "../core/claude-cli";
import { childEnv, isGlaukaModel, runWithModel, type ClaudeRun } from "../core/glauka-model";
import type { Env, LoginEnv, Runner } from "../core/login-env";
import {
  AGENT_CHECK_CACHE_MS, AGENT_CHECK_TIMEOUT_MS, AGENT_EVENT_MAX, AGENT_RUN_MAX_MS, AGENT_RUNNING_MAX, AGENT_RUNNING_PER_PAIR, AGENT_STDOUT_MAX, AGENT_STREAM_MAX, AGENT_TASK_ENV, AGENT_TRIES_MAX,
  CODEX_STOP_GRACE_MS, CODEX_STOP_VERIFY_MS,
} from "./constants";
import { buildAnswer } from "./answer-reader";
import { storedPath, caseBlind } from "./codex-exec";
import type { MpJournal } from "./journal";
import { maskForPeer } from "./mask";
import type { ContentSeal } from "./own-seal";
import { sameProcess, startTimeOf, stopTree, type PsRun } from "./proc-tree";
import { ANSWER_SCHEMA, ANSWERER_SYSTEM, answererInput, answererSystem, newMarker, type BriefFile } from "./prompt-templates";
import { StoreError, type MultiplayerStore } from "./store";
import { localDay, pastSessions, type PastRef, type PastSessions } from "./superagent-context";
import type { TrustStore } from "./trust-store";
import { stepOf, type AgentTrace } from "./agent-trace";
import type { AgentStage, AnswerSource, InboundReason, InboundTask, JournalEvent } from "./types";
import type { ExecFileException } from "node:child_process";

type LogFn = (event: string, fields?: Record<string, string | number | boolean | null>) => void;
// Powód przekazywany drugiej osobie pozostaje ogólny. Tu tylko zamknięta lista etapów bez wyjścia procesu.
// 2.10.5: dwa etapy kontroli przed startem (`signed-out`, `claude-old`).
type AgentFailure = "launch" | "process" | "cli" | "no-result" | "format" | "empty" | "save" | "internal" | "signed-out" | "claude-old";
/** 2.10.5: what the journal line of a run may say about its process and checks (fixed classes and numbers only). */
type ExecDiag = Pick<NonNullable<JournalEvent["exec"]>, "env" | "version" | "auth" | "exit" | "stderr">;
export type AnswererEnvSource = NonNullable<ExecDiag["env"]>;
export type StderrClass = NonNullable<ExecDiag["stderr"]>;

/** The only tools of the agent: reading files and folders. */
export const SUPERAGENT_TOOLS = ["Read", "Glob", "Grep"] as const;

/** Files with passwords and keys: denied to every reading tool, in every folder the agent may read. */
export const SECRET_FILE_PATTERNS: readonly string[] = Object.freeze([
  "**/.env", "**/.env.*", "**/*.pem", "**/*.key", "**/*.p12", "**/*.pfx", "**/id_rsa*", "**/id_ed25519*", "**/id_ecdsa*",
  "**/.ssh/**", "**/.aws/**", "**/.gnupg/**", "**/.netrc", "**/.npmrc", "**/.pypirc", "**/credentials*", "**/secrets*",
  "**/*.keychain*", "**/.git/config", "**/.modular-context/**",
  // Etap 2 review notes: local tokens of Cloudflare, direnv, MCP servers, Terraform, service accounts, git, kube, docker.
  "**/.dev.vars", "**/.dev.vars.*", "**/.envrc", "**/.mcp.json", "**/*.tfvars", "**/*.tfvars.json", "**/*.tfstate*",
  "**/service-account*.json", "**/.git-credentials", "**/.kube/config", "**/.docker/config.json",
]);

/** `--settings` of every run: no hooks, and reading of secret files denied (as relative patterns and under each
 *  project by its absolute path, `//<path>/…`). Deny rules on `Read` cover Grep and Glob too. */
export function superagentSettings(projects: readonly string[]): string {
  const deny: string[] = [];
  for (const p of SECRET_FILE_PATTERNS) deny.push(`Read(${p})`);
  for (const dir of projects) for (const p of SECRET_FILE_PATTERNS) deny.push(`Read(/${dir}/${p})`);
  return JSON.stringify({ disableAllHooks: true, permissions: { deny, defaultMode: "dontAsk" } });
}

/** The arguments of every run (Claude Code 2.1.341, checked with `claude --help` on 2026-12-10):
 *  - `-p` print mode, `--output-format stream-json --verbose` + `--json-schema`: one event per line and the structured
 *    result in the last event (sonda D1 of WP-MP6, 2026-12-10);
 *  - `--safe-mode`: no CLAUDE.md, skills, plugins, hooks, MCP servers, custom commands or agents;
 *  - `--restricted`: removes Bash, PowerShell, the other code-running tools and WebFetch, ignores user, project and
 *    local settings files, refuses bypassPermissions and keeps the file tools inside the working folders;
 *  - `--tools "Read,Glob,Grep"`: the only built-in tools (no Write, Edit, NotebookEdit, WebSearch, Task…), and the same
 *    three pre-approved (`--allowedTools`), so nothing ever waits for a permission;
 *  - `--permission-mode dontAsk` and `--permission-prompts none`: anything that would ask is denied, nobody answers;
 *  - `--strict-mcp-config` with an empty `--mcp-config`: no MCP server at all;
 *  - `--no-session-persistence`: the run leaves no session to resume (and no transcript other runs could read);
 *  - `--add-dir` only for the folders of the read scope (real paths); the working folder is an empty temporary folder.
 *  `--bare` is not used: it reads only an API key and would not run on the person's Claude subscription. There is no
 *  turn limit flag in this version; the wall-clock limit of the runner ends a run. */
export function superagentArgs(model: string[], projects: readonly string[], o: { schema?: string; system?: string } = {}): string[] {
  return ["-p", ...model, "--safe-mode", "--restricted", "--no-session-persistence",
    "--tools", SUPERAGENT_TOOLS.join(","), "--allowedTools", ...SUPERAGENT_TOOLS,
    "--permission-mode", "dontAsk", "--permission-prompts", "none", "--disable-slash-commands",
    "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}', "--setting-sources", "local",
    "--settings", superagentSettings(projects),
    ...projects.flatMap((p) => ["--add-dir", p]),
    "--output-format", "stream-json", "--verbose", "--json-schema", o.schema ?? ANSWER_SCHEMA, "--system-prompt", o.system ?? ANSWERER_SYSTEM];
}

/** The oldest Claude Code that knows every flag of `superagentArgs` (the version they were checked on: `--safe-mode`,
 *  `--restricted`, `--permission-prompts`). An older one is not started: the request fails `agent-claude-old`. */
export const SUPERAGENT_MIN_CLAUDE = "2.1.341";

/** The environment of a run (2.10.5): the login shell's, as every other `claude` of the service gets it
 *  (`LoginEnv.childEnv`; the service under moduleONE.app does not see `.zprofile`), or the service's own when there is
 *  no login shell; without the variables that change the child's model or effort, plus the marker the peer guard
 *  reads as an agent. */
export function superagentEnv(base: NodeJS.ProcessEnv | Env = process.env): NodeJS.ProcessEnv {
  return { ...childEnv(base), [AGENT_TASK_ENV]: "1" };
}

/** 2.10.5: the class of what a failed run wrote on stderr (and, for an error result of the CLI, its message), by fixed
 *  patterns. Only the class is ever kept; the text is not. The first matching class wins. */
const STDERR_CLASSES: readonly (readonly [Exclude<StderrClass, "other" | "none">, RegExp])[] = [
  ["unknown-option", /\bunknown (?:option|argument|command)\b|\bunrecognized option\b|\binvalid option\b/i],
  ["node-missing", /\benv: node\b|\bnode: (?:command )?not found\b|\bnode: No such file\b|\bCannot find module\b|\brequires Node(?:\.js)?\b/i],
  ["not-logged-in", /\bnot logged in\b|\bplease run \/login\b|\binvalid api key\b|\bauthentication_error\b|\boauth token (?:has )?expired\b/i],
  ["rate-limit", /\brate[ _-]?limit|\busage limit\b|\b429\b|\boverloaded\b/i],
  ["network", /\bENOTFOUND\b|\bECONNREFUSED\b|\bECONNRESET\b|\bETIMEDOUT\b|\bEAI_AGAIN\b|\bgetaddrinfo\b|\bsocket hang up\b|\bfetch failed\b|\bnetwork\b|\bproxy\b|\bcertificate\b/i],
];
export function stderrClass(text: string | null | undefined): StderrClass {
  const t = String(text ?? "");
  if (!t.trim()) return "none";
  for (const [c, re] of STDERR_CLASSES) if (re.test(t)) return c;
  return "other";
}

/** WP-SUPERAGENT-CC §6.2: what a run answered (the structured output), or null when it is not `{text, knows, source}`. */
export interface AnswererReply { text: string; knows: boolean; source: string | null }
export function answererReply(result: Record<string, unknown> | null): AnswererReply | null {
  const out = result && typeof result === "object" ? result.structured_output : null;
  if (!out || typeof out !== "object" || Array.isArray(out)) return null;
  const o = out as Record<string, unknown>;
  if (typeof o.text !== "string" || typeof o.knows !== "boolean") return null;
  if (Object.keys(o).some((k) => k !== "text" && k !== "knows" && k !== "source")) return null;
  const src = typeof o.source === "string" && o.source.trim() ? o.source.trim().slice(0, 40) : null;
  return { text: o.text, knows: o.knows, source: src };
}

/** What one run may read, built right before it starts (the flow computes it). */
export interface RunContext {
  /** The read scope (real paths) and the label of each. */
  folders: string[];
  labels: Map<string, string>;
  /** The owner's notes (superagent.md), masked and cut; null = none (the minimum without a brief). */
  notes: string | null;
  /** Past sessions may be read (the person allowed Learn, §6.3). */
  past?: boolean;
  /** Folders whose sessions are never read (the Superagent's folder, the service's folders). */
  exclude?: string[];
}

/** The brief `peer` (P3, `superagent-brief.ts`, §10.6): only what the answerer reads of it. */
export interface PeerBrief { day: string; owner: string; files: BriefFile[] }

/** Numbers the service gave in one run's input: only these resolve. */
interface RunRefs { past: Map<string, PastRef>; folders: Map<string, string>; notes: boolean; git: boolean }

/** The process of one run (stop, timeout and output limit are read after it ends). */
export interface RunProcess {
  child: ChildProcess | null;
  pid: number | null;
  stop: boolean;
  timedOut: boolean;
  tooLong: boolean;
  closed: Promise<void>;
  kill: () => void;
  stopping?: Promise<boolean>;
  /** 2.10.5: how the last process ended: its exit code or the name of its signal (null = it did not start). */
  exit?: number | string | null;
}

const idleRun = (): RunProcess => ({ child: null, pid: null, stop: false, timedOut: false, tooLong: false, closed: Promise.resolve(), kill: () => undefined });

/** Reads a `stream-json` stream line by line without keeping what it does not need: events of tool results (`user`)
 *  are dropped as they come, any other event over `event` bytes is skipped unread, the final `result` is kept up to
 *  `result` bytes (more = too long), the whole stream up to `stream` bytes (more = too long). */
export class StreamLines {
  result: string | null = null;
  tooLong = false;
  private parts: Buffer[] = [];
  private size = 0;
  private total = 0;
  private skip = false;
  private head = "";
  constructor(private readonly limits: { stream: number; event: number; result: number }, private readonly onEvent: (o: Record<string, unknown>) => void) {}

  push(b: Buffer): void {
    if (this.tooLong) return;
    this.total += b.length;
    if (this.total > this.limits.stream) { this.tooLong = true; return; }
    let start = 0;
    while (start <= b.length) {
      const nl = b.indexOf(10, start);
      const piece = b.subarray(start, nl === -1 ? b.length : nl);
      if (!this.skip && piece.length) {
        if (this.head.length < 32) this.head += piece.subarray(0, 32 - this.head.length).toString("latin1");
        const kind = /^\s*\{\s*"type"\s*:\s*"(\w+)"/.exec(this.head)?.[1] ?? null;
        if (kind === "user") { this.drop(); this.skip = true; }
        else {
          const cap = kind === "result" ? this.limits.result : this.limits.event;
          if (this.size + piece.length > cap) {
            if (kind === "result") { this.tooLong = true; this.drop(); return; }
            this.drop(); this.skip = true;
          } else { this.parts.push(Buffer.from(piece)); this.size += piece.length; }
        }
      }
      if (nl === -1) break;
      this.line();
      start = nl + 1;
    }
  }

  /** The end of the stream: a last line without a newline still counts. */
  end(): void { if (!this.tooLong) this.line(); }

  private drop(): void { this.parts = []; this.size = 0; }

  private line(): void {
    const keep = !this.skip && this.size > 0;
    const text = keep ? Buffer.concat(this.parts).toString("utf8") : "";
    this.drop(); this.skip = false; this.head = "";
    if (!keep) return;
    let o: unknown;
    try { o = JSON.parse(text); } catch { return; }
    if (!o || typeof o !== "object" || Array.isArray(o)) return;
    const r = o as Record<string, unknown>;
    if (r.type === "result") { this.result = text; return; }
    if (r.type === "user") return;
    try { this.onEvent(r); } catch { /* a step line is never worth a failed run */ }
  }
}

export interface SuperagentLimits { maxMs: number; stdoutMax: number; streamMax: number; eventMax: number; perPair: number; perMac: number; tries: number; sweepMs: number }

export interface SuperagentDeps {
  store: MultiplayerStore;
  trust: TrustStore;
  journal: MpJournal;
  now: () => number;
  log?: LogFn;
  /** Claude Code for the agent (the same binary Glauka runs) and Glauka's model choice; null = none. */
  claude: () => Promise<{ bin: string; model?: { model?: unknown; effort?: unknown } | null } | null>;
  codexSessionsRoot?: string;
  /** What the next run may read (scope, notes, whether past sessions may be read). */
  context: () => Promise<RunContext>;
  /** WP-SUPERAGENT-CC §10.5: the brief `peer`; absent or null = the minimum (day, name, superagent.md). */
  brief?: () => Promise<PeerBrief | null>;
  /** The owner's safe name when there is no brief. */
  owner?: () => string;
  /** The visible steps of runs (memory only). */
  trace?: AgentTrace;
  /** `~/.claude/projects` (past sessions). */
  sessionsRoot: string;
  /** Seals an answer the service writes (sealed cores; null otherwise). */
  seal?: (taskId: string, peerId: string, text: string) => Promise<ContentSeal | null>;
  /** The request may still run: the pair is trusted and active, and requests are accepted here. */
  permitted: (t: InboundTask) => boolean;
  /** The person here reads this pair's answers first (the default; off = "Send without asking"). */
  hold: (peerId: string) => boolean;
  /** A request ended or changed here (the board's row and the person's screens follow). */
  changed?: () => void;
  /** Offline mode of the service: nothing starts. */
  offline?: () => boolean;
  /** 2.10.5: the login shell's environment, the same `LoginEnv` every other `claude` of the service runs with
   *  (`ClaudeCli.loginEnv`); absent, null or failing = the service's own environment (`env`). */
  loginEnv?: () => Pick<LoginEnv, "childEnv" | "peek"> | null;
  /** 2.10.5: runs `claude auth status` and `claude --version` before a run (absent = `runBounded`). */
  run?: Runner;
}

/** 2.10.5: what the checks before a run found (classes only). */
interface CheckResult { version: NonNullable<ExecDiag["version"]>; auth: NonNullable<ExecDiag["auth"]> }

export class SuperagentRunner {
  readonly limits: SuperagentLimits = { maxMs: AGENT_RUN_MAX_MS, stdoutMax: AGENT_STDOUT_MAX, streamMax: AGENT_STREAM_MAX, eventMax: AGENT_EVENT_MAX,
    perPair: AGENT_RUNNING_PER_PAIR, perMac: AGENT_RUNNING_MAX, tries: AGENT_TRIES_MAX, sweepMs: 5_000 };
  /** Where projects may not be (see `forbiddenProject`). */
  home = storedPath(homedir());
  /** `~/.claude/projects` (tests: a folder of their own). */
  sessionsRoot: string;
  /** Tests: the environment of the next runs and the `ps` of every check. */
  env: NodeJS.ProcessEnv = process.env;
  ps: PsRun | undefined = undefined;
  /** Processes started, counted at `spawn` (tests). */
  spawned = 0;
  /** The last answer of `available()` (status screens read it without waiting). */
  lastAvailable: boolean | null = null;
  private readonly running = new Map<string, RunProcess>();
  private readonly starting = new Map<string, string>();
  private readonly log: LogFn;
  private sweepTimer: ReturnType<typeof setInterval> | null = null;
  /** Passed checks per binary and its modification time (AGENT_CHECK_CACHE_MS). */
  private readonly checked = new Map<string, CheckResult & { at: number }>();
  /** Checks run (tests). */
  checks = 0;
  private pumping = false;
  private again = false;

  constructor(private readonly d: SuperagentDeps) { this.log = d.log ?? (() => undefined); this.sessionsRoot = d.sessionsRoot; }

  get dockDir(): string { return storedPath(dirname(this.d.store.dir)); }

  /** Runs and starts under way (tests wait for them). */
  get busy(): boolean { return this.running.size > 0 || this.starting.size > 0; }
  get live(): number { return this.running.size; }

  /** Pids of runs of this process (the service tree of the `modularos` verdict takes them as roots). */
  pids(): number[] { return [...this.running.values()].map((r) => r.pid).filter((p): p is number => typeof p === "number" && p > 1); }

  /** Claude Code is on this Mac (and the service is not offline). */
  async available(): Promise<boolean> {
    let ok = false;
    if (!this.d.offline?.()) { try { ok = !!(await this.d.claude())?.bin; } catch { ok = false; } }
    this.lastAvailable = ok;
    return ok;
  }

  /** Requests of the agent approved and not ended: in the queue or reading, of one pair and in total. */
  load(peerId: string): { pair: number; mac: number } {
    const runs = [...new Set([...this.running.keys(), ...this.starting.keys()])];
    const peers = runs.map((id) => this.d.store.getInbound(id)?.peerId ?? this.starting.get(id) ?? null);
    return { pair: peers.filter((p) => p === peerId).length, mac: runs.length };
  }

  /** Starts the periodic sweep (availability and the queue). */
  attach(): void {
    if (this.sweepTimer || this.limits.sweepMs <= 0) return;
    this.sweepTimer = setInterval(() => { void this.sweep(); }, this.limits.sweepMs);
    this.sweepTimer.unref?.();
  }
  detach(): void { if (this.sweepTimer) clearInterval(this.sweepTimer); this.sweepTimer = null; }

  private nameOf(t: InboundTask): string { return this.d.trust.byId(t.peerId)?.displayName ?? t.owner; }

  private journalExec(ev: string, t: InboundTask, outcome: string | null, code: string | null, counts?: Record<string, number>, diag?: ExecDiag): void {
    const extra = diag ? Object.fromEntries(Object.entries(diag).filter(([, v]) => v !== undefined)) as ExecDiag : {};
    void this.d.journal.append({ ev, side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.nameOf(t) },
      exec: { executor: "superagent", outcome, code, ...extra }, ...(counts ? { counts } : {}) });
    this.log(`mp.${ev}`, { outcome, code, ...extra });
  }

  private stage(stage: AgentStage): { stage: AgentStage; since: number } { return { stage, since: this.d.now() }; }

  /** Ends a request as failed: on disk first when it can be; a failed write still ends it here. */
  private async fail(id: string, reason: InboundReason, stage?: AgentFailure, diag?: ExecDiag): Promise<void> {
    const t = this.d.store.getInbound(id);
    if (!t || t.state !== "allowed") return;
    const patch: Partial<InboundTask> = { state: "failed", reason, agentStage: null };
    try { await this.d.store.commitInbound(id, patch, { expectState: "allowed" }); } catch (e) {
      if (e instanceof StoreError && e.code !== "in-progress") return;
      try { this.d.store.updateInbound(id, patch, { expectState: "allowed" }); } catch { return; }
    }
    this.journalExec("in.agent.end", t, "failed", stage ?? reason, undefined, diag);
    // Po zmianie stanu, raz na prośbę. Stałe nazwy trafiają do istniejącego filtra błędów i respektują jego zgodę.
    switch (stage) {
      case "launch": this.log("mp.agent.launch.failed"); break;
      case "process": this.log("mp.agent.process.failed"); break;
      case "cli": this.log("mp.agent.cli.failed"); break;
      case "no-result": this.log("mp.agent.no-result.failed"); break;
      case "format": this.log("mp.agent.format.failed"); break;
      case "empty": this.log("mp.agent.empty.failed"); break;
      case "save": this.log("mp.agent.save.failed"); break;
      case "signed-out": this.log("mp.agent.signed-out.failed"); break;
      case "claude-old": this.log("mp.agent.claude-old.failed"); break;
      case "internal": this.log("mp.agent.error"); break;
    }
    this.d.changed?.();
  }

  /** A request was approved for the agent (or put back in its queue): runs start in the order of approval. */
  enqueue(): void { void this.pump(); }

  /** Starts queued requests while the valves allow (first approved, first run). */
  async pump(): Promise<void> {
    if (this.pumping) { this.again = true; return; }
    this.pumping = true;
    try {
      do {
        this.again = false;
        const queued = this.d.store.listInbound()
          .filter((t) => t.state === "allowed" && t.executor?.kind === "superagent" && t.agentStage?.stage === "queued"
            && !this.running.has(t.id) && !this.starting.has(t.id))
          .sort((a, b) => (a.allowedAt ?? 0) - (b.allowedAt ?? 0) || (a.id < b.id ? -1 : 1));
        for (const t of queued) {
          const load = this.load(t.peerId);
          if (load.mac >= this.limits.perMac) break;
          if (load.pair >= this.limits.perPair) continue;
          if (!this.d.permitted(t)) continue;
          this.starting.set(t.id, t.peerId);
          void this.run(t.id).catch(async () => {
            await this.fail(t.id, "error", "internal");
          }).catch(() => undefined).finally(() => {
            this.starting.delete(t.id);
            void this.pump();
          });
        }
      } while (this.again);
    } finally { this.pumping = false; }
  }

  private async run(id: string): Promise<void> {
    let t = this.d.store.getInbound(id);
    if (!t || t.state !== "allowed" || t.executor?.kind !== "superagent" || t.agentStage?.stage !== "queued") return;
    const claude = this.d.offline?.() ? null : await this.d.claude().catch(() => null);
    this.lastAvailable = !!claude?.bin;
    if (!claude?.bin) { await this.fail(id, "no-agent"); return; }
    // The scope is computed right before the start: what exists now, never a list kept with the request.
    const scope = await this.d.context().catch(() => null);
    if (!scope?.folders.length) { await this.fail(id, "no-agent"); return; }
    const tries = (t.agent?.tries ?? 0) + 1;
    if (tries > this.limits.tries) { await this.fail(id, "recipient-restarted"); return; }
    // 2.10.5: the environment every other `claude` of the service gets, and Claude Code checked before the start
    // (signed in, new enough for the flags); a check that cannot tell does not block.
    const { env, source } = await this.runEnv(claude.bin);
    const check = await this.check(claude.bin, env);
    if (check.auth === "out") { await this.fail(id, "agent-signed-out", "signed-out", { env: source, ...check }); return; }
    if (check.version === "old") { await this.fail(id, "agent-claude-old", "claude-old", { env: source, ...check }); return; }
    if (this.d.store.getInbound(id)?.state !== "allowed") return;
    try {
      t = await this.d.store.commitInbound(id, { agentStage: this.stage("working"), agent: { pid: 0, started: "", bin: claude.bin, tries } }, { expectState: "allowed" });
    } catch { return; }
    this.d.changed?.();
    const run = idleRun();
    this.running.set(id, run);
    let dir: string | null = null;
    const watch = setInterval(() => {
      const cur = this.d.store.getInbound(id);
      if (!cur || cur.state !== "allowed" || cur.agentStage?.stage !== "working" || !this.d.permitted(cur)) { run.stop = true; run.kill(); }
    }, 250);
    watch.unref?.();
    this.d.trace?.begin(id);
    try {
      const tag = `SA-${newMarker()}`;
      const quote = maskForPeer(t.quote).text;
      const now = this.d.now();
      const past: PastSessions = scope.past
        ? await pastSessions({ root: this.sessionsRoot, codexRoot: this.d.codexSessionsRoot, projects: scope.folders, labels: scope.labels, now,
          fold: caseBlind(this.home), exclude: scope.exclude ?? [] }, tag).catch(() => emptyPast(tag))
        : emptyPast(tag);
      const brief = await (this.d.brief?.() ?? Promise.resolve(null)).catch(() => null);
      const owner = brief?.owner || this.ownerName();
      const date = brief?.day || localDay(now);
      const files: BriefFile[] = brief ? brief.files.filter((f) => typeof f.text === "string" && f.text.trim())
        : scope.notes ? [{ name: "notes.md", text: scope.notes }] : [];
      const folders = scope.folders.map((p, i) => ({ ref: `F${i + 1}`, label: scope.labels.get(p) ?? p, path: p }));
      const refs: RunRefs = { past: past.refs, folders: new Map(folders.map((f) => [f.ref, f.label])),
        notes: files.some((f) => f.name === "notes.md"), git: files.some((f) => f.name === "work.md") };
      const system = answererSystem({ owner, date, brief: files });
      // Model (§6.2, W4): Glauka's choice; without one no `--model` (the account's default), and the journal says so
      // (`answerer.model-default` as the start line's code).
      const explicit = isGlaukaModel(claude.model?.model);
      this.journalExec("in.agent.start", t, null, explicit ? null : "answerer.model-default", { projects: folders.length, sessions: past.sessions,
        messages: past.messages, foreign: past.skippedForeign, secrets: past.droppedSecrets, try: tries, brief: brief ? 1 : 0 }, { env: source, ...check });
      // The last look before the start: a request stopped or canceled meanwhile starts nothing.
      if (run.stop || this.d.store.getInbound(id)?.state !== "allowed" || !this.d.permitted(t)) return;
      if (this.d.offline?.()) { await this.fail(id, "no-agent"); return; }
      const deadline = Date.now() + this.limits.maxMs;
      const workDir = dir = await mkdtemp(join(tmpdir(), "mc-dock-agent-"));
      if (scope.past) await writeFile(join(dir, "past-sessions.txt"), past.text, { mode: 0o600, flag: "wx" });
      const input = answererInput({ marker: newMarker(), fromName: this.nameOf(t), kind: t.kind, date, quote, folders, past: !!scope.past });
      const where = { folders: folders.map((f) => ({ path: f.path, label: f.label })), workDir };
      const onEvent = (o: Record<string, unknown>) => {
        if (o.type !== "assistant") return;
        const msg = o.message && typeof o.message === "object" ? o.message as Record<string, unknown> : null;
        const content = Array.isArray(msg?.content) ? msg!.content as unknown[] : [];
        for (const c of content) {
          if (!c || typeof c !== "object") continue;
          const b = c as Record<string, unknown>;
          if (b.type !== "tool_use") continue;
          const line = stepOf(b.name, b.input, where);
          if (line) { this.d.trace?.add(id, line); this.d.changed?.(); }
        }
      };
      // Without Glauka's model (SessionStart carries no model, S1 pkt 9) no `--model`: see the start line above.
      let noted = false;
      const r = await runWithModel(claude.model ?? {}, (flags) => {
        const f = explicit ? flags : withoutModel(flags);
        if (!noted && !f.includes("--model")) { noted = true; this.log("answerer.model-default"); }
        return superagentArgs(f, scope.folders, { schema: ANSWER_SCHEMA, system });
      }, (args) => this.exec(id, run, claude.bin, args, input, deadline, workDir, tries, onEvent, env));
      if (run.stop) return;
      // 2.10.5: how the process ended and the class of its stderr (with the CLI's own error message), never the text.
      const cliError = r.result?.is_error === true;
      const diag: ExecDiag = { exit: run.exit ?? null,
        stderr: stderrClass(`${r.stderr ?? ""}\n${cliError && typeof r.result?.result === "string" ? r.result.result : ""}`) };
      if (this.d.offline?.()) { await this.fail(id, "no-agent", undefined, diag); return; }
      if (run.timedOut) { await this.fail(id, "timeout", undefined, diag); return; }
      if (run.tooLong) { await this.fail(id, "too-much-output", undefined, diag); return; }
      // A run that failed because Claude Code is signed out or refused a flag ends with the reason its check would give.
      const named = (): InboundReason => {
        if (diag.stderr === "not-logged-in") { this.uncheck(claude.bin); return "agent-signed-out"; }
        if (diag.stderr === "unknown-option") { this.uncheck(claude.bin); return "agent-claude-old"; }
        return "error";
      };
      if (cliError) { await this.fail(id, named(), "cli", diag); return; }
      if (r.error) {
        // A string code is a spawn error (no binary, no permission): the process never ran, nothing to name.
        const launch = typeof r.error.code === "string";
        await this.fail(id, launch ? "error" : named(), launch ? "launch" : "process", diag);
        return;
      }
      const v = answererReply(r.result);
      if (!v) { await this.fail(id, r.result ? "error" : named(), r.result ? "format" : "no-result", diag); return; }
      await this.finish(id, v, refs);
    } finally {
      clearInterval(watch);
      this.running.delete(id);
      this.d.trace?.end(id);
      try { const cur = this.d.store.getInbound(id); if (cur?.agent) this.d.store.updateInbound(id, { agent: { ...cur.agent, ended: true } }); } catch { /* gone */ }
      if (dir) await rm(dir, { recursive: true, force: true }).catch(() => undefined);
    }
  }

  /** 2.10.5: the environment of a run and where it came from (the login shell, its fallback, or the service's own). */
  private async runEnv(bin: string): Promise<{ env: NodeJS.ProcessEnv; source: AnswererEnvSource }> {
    let login: Pick<LoginEnv, "childEnv" | "peek"> | null = null;
    try { login = this.d.loginEnv?.() ?? null; } catch { login = null; }
    if (login) {
      try {
        const base = await login.childEnv(bin);
        return { env: superagentEnv(base), source: login.peek()?.ok === true ? "login" : "login-fallback" };
      } catch { /* the service's own below */ }
    }
    return { env: superagentEnv(this.env), source: "service" };
  }

  /** 2.10.5: Claude Code before a run: `claude auth status` and `claude --version` with the run's environment, at
   *  once, each at most AGENT_CHECK_TIMEOUT_MS. A passed check is kept per binary and its modification time for
   *  AGENT_CHECK_CACHE_MS; a failed one is not kept (signing in or updating counts at the next request). */
  private async check(bin: string, env: NodeJS.ProcessEnv): Promise<CheckResult> {
    const mtime = await stat(bin).then((st) => st.mtimeMs, () => null);
    const key = mtime === null ? null : `${bin}\0${mtime}`;
    const now = this.d.now();
    const hit = key ? this.checked.get(key) : undefined;
    if (hit && now - hit.at < AGENT_CHECK_CACHE_MS) return { version: hit.version, auth: hit.auth };
    this.checks++;
    const clean: Env = Object.fromEntries(Object.entries(env).filter((e): e is [string, string] => typeof e[1] === "string"));
    const opts = { run: this.d.run, env: clean, cwd: homedir(), timeoutMs: AGENT_CHECK_TIMEOUT_MS };
    const [loggedIn, version] = await Promise.all([
      claudeAuthStatus(bin, opts).catch(() => null),
      claudeVersion(bin, opts).catch(() => null),
    ]);
    const cmp = version ? compareClaudeVersions(version, SUPERAGENT_MIN_CLAUDE) : null;
    const out: CheckResult = { auth: loggedIn === true ? "in" : loggedIn === false ? "out" : "unknown",
      version: cmp === null ? "version-unknown" : cmp < 0 ? "old" : "ok" };
    if (key && out.auth !== "out" && out.version !== "old") {
      for (const [k, v] of this.checked) if (now - v.at >= AGENT_CHECK_CACHE_MS) this.checked.delete(k);
      this.checked.set(key, { ...out, at: now });
    }
    return out;
  }

  /** A run said Claude Code is signed out or too old: the next request checks again. */
  private uncheck(bin: string): void {
    for (const k of [...this.checked.keys()]) if (k.startsWith(`${bin}\0`)) this.checked.delete(k);
  }

  /** The owner's name without a brief: the Multiplayer display name's first word, else a neutral phrase. */
  private ownerName(): string {
    try { const n = this.d.owner?.() ?? ""; return n.trim().split(/\s+/)[0] || "the owner of this Mac"; } catch { return "the owner of this Mac"; }
  }

  /** One process: its own group in the run's temporary folder, stdin = the input, stdout read up to a limit. The
   *  deadline, an output over the limit and a stop end the whole group by its pid. */
  private exec(id: string, run: RunProcess, bin: string, args: string[], input: string, deadline: number, cwd: string, tries: number,
    onEvent: (o: Record<string, unknown>) => void = () => undefined, env: NodeJS.ProcessEnv = superagentEnv(this.env)): Promise<ClaudeRun> {
    return new Promise<ClaudeRun>((resolve) => {
      const killedErr = (): ExecFileException => Object.assign(new Error("killed"), { killed: true, signal: "SIGKILL" as NodeJS.Signals });
      const current = this.d.store.getInbound(id);
      if (run.stop || run.timedOut || this.d.offline?.() || current?.state !== "allowed" || !this.d.permitted(current)) {
        return resolve({ error: killedErr(), stdout: "", stderr: "" });
      }
      let child: ChildProcess;
      try {
        this.spawned++;
        child = spawn(bin, args, { cwd, env, stdio: ["pipe", "pipe", "pipe"], detached: true, shell: false });
      } catch (e) {
        run.exit = null;
        return resolve({ error: Object.assign(new Error("spawn"), { code: (e as NodeJS.ErrnoException).code }) as ExecFileException, stdout: "", stderr: "" });
      }
      const pid = child.pid ?? null;
      run.child = child;
      run.pid = pid;
      let ended = false;
      let closedNow!: () => void;
      run.closed = new Promise<void>((r) => { closedNow = r; });
      run.kill = () => {
        if (ended) return;
        try { if (pid) process.kill(-pid, "SIGKILL"); else child.kill("SIGKILL"); } catch { try { child.kill("SIGKILL"); } catch { /* gone */ } }
      };
      if (pid) {
        // The process is on disk while it runs: a restart ends exactly this one (same pid, start time and binary).
        void startTimeOf(pid, this.ps).then((started) => {
          if (ended) return;
          try { this.d.store.updateInbound(id, { agent: { pid, started: started ?? "", bin, tries } }, { expectState: "allowed" }); } catch { /* moved */ }
        });
      }
      const lines = new StreamLines({ stream: this.limits.streamMax, event: this.limits.eventMax, result: this.limits.stdoutMax }, onEvent);
      let err = "";
      const timer = setTimeout(() => { run.timedOut = true; run.kill(); }, Math.max(0, deadline - Date.now()));
      timer.unref?.();
      child.stdout?.on("data", (b: Buffer) => {
        lines.push(b);
        if (lines.tooLong && !run.tooLong) { run.tooLong = true; run.kill(); }
      });
      child.stderr?.on("data", (b: Buffer) => { if (err.length < 16_384) err += b.toString("utf8"); });
      child.stdin?.on("error", () => undefined);
      let settled = false;
      const done = (code: number | null, signal: NodeJS.Signals | null, spawnErr?: Error) => {
        if (settled) return;
        settled = true;
        ended = true;
        run.exit = spawnErr ? null : signal ?? code;
        clearTimeout(timer);
        // Whatever the group left behind ends with it.
        try { if (pid) process.kill(-pid, "SIGKILL"); } catch { /* none left */ }
        closedNow();
        const stopped = run.stop || run.timedOut || run.tooLong;
        const error = spawnErr ? spawnErr as ExecFileException
          : stopped || signal ? killedErr() : code !== 0 ? Object.assign(new Error(`exit ${code}`), { code: code ?? undefined }) as ExecFileException : null;
        lines.end();
        // Only the final result event goes on (runWithModel reads it as the run's JSON).
        resolve({ error, stdout: lines.result ?? "", stderr: err });
      };
      child.on("error", (e) => done(null, null, e));
      child.on("close", (code, signal) => done(code, signal));
      child.stdin?.end(input);
    });
  }

  /** The answer of a run, written before anything of it is shown or sent. A source resolves only from the numbers
   *  this run's input gave (`refs`); anything else is no source. */
  private async finish(id: string, v: AnswererReply, refs: RunRefs): Promise<void> {
    const t = this.d.store.getInbound(id);
    if (!t || t.state !== "allowed" || t.executor?.kind !== "superagent") return;
    // A strong secret blocks the answer whole (masking would still say what surrounded it).
    if (maskForPeer(v.text).strong > 0) { await this.fail(id, "secret-blocked"); return; }
    if (!v.text.trim()) { await this.fail(id, "error", "empty"); return; }
    const a = { ...buildAnswer(v.text), viaAgent: true as const };
    const source = resolveSource(v.source, refs);
    const seal = v.knows ? (this.d.seal ? await this.d.seal(t.id, t.peerId, a.text) : null) : null;
    // Sealing can await Keychain or disk. A stricter review policy wins even if it changed mid-operation.
    const current = this.d.store.getInbound(id);
    if (current?.state !== "allowed") return;
    if (!this.d.permitted(current) || this.running.get(id)?.stop) { await this.fail(id, "stopped"); return; }
    // `knows: false` always waits for the person here (§1.3 pkt 4): "Send without asking" never sends it.
    const hold = !v.knows || this.d.hold(t.peerId);
    const sealed = seal ? { answerSeal: seal } : {};
    try {
      await this.d.store.commitInbound(id, hold ? { state: "answer-ready", answer: a, agentStage: null, source, knows: v.knows, ...sealed }
        : { state: "answered", answer: a, answeredAt: this.d.now(), agentStage: null, source, knows: true, ...sealed }, { expectState: "allowed" });
    } catch (e) {
      if (e instanceof StoreError && e.code !== "in-progress") return;
      await this.fail(id, "error", "save");
      return;
    }
    void this.d.journal.append({ ev: hold ? "in.answer-ready" : "in.answer", side: "in", taskId: t.id, kind: t.kind,
      peer: { login: t.owner, displayName: this.nameOf(t) }, content: { answer: a.text } });
    this.journalExec("in.agent.end", t, !v.knows ? "needs-owner" : hold ? "held" : "answered", null);
    this.d.changed?.();
  }

  /** Stop: the run's process group ends; true = nothing of it is left. A request not running has nothing to stop. */
  async stop(id: string): Promise<boolean> {
    const run = this.running.get(id);
    if (run) {
      run.stop = true;
      run.kill();
      const closed = await Promise.race([run.closed.then(() => run.stopping ?? true), new Promise<boolean>((r) => {
        const x = setTimeout(() => r(false), CODEX_STOP_VERIFY_MS + (run.stopping ? CODEX_STOP_GRACE_MS : 0)); x.unref?.();
      })]);
      return closed;
    }
    const t = this.d.store.getInbound(id);
    const rec = t?.agent;
    if (!rec || rec.ended === true || !rec.pid || !rec.started) return true;
    const who = await sameProcess(rec.pid, rec.started, rec.bin, this.ps);
    if (who === "same") return stopTree(rec.pid, { graceMs: CODEX_STOP_GRACE_MS, verifyMs: CODEX_STOP_VERIFY_MS, ps: this.ps });
    // Gone, or the pid belongs to another process now: nothing of the run is left; not known = not confirmed.
    return who !== "unknown";
  }

  /** Restart: a run of an earlier process is ended (only the exact recorded process) and the request goes back to the
   *  queue once; past AGENT_TRIES_MAX runs it fails `recipient-restarted`. A request an older build left with a
   *  proposal or a question to its person fails `recipient-restarted` (§7.4). */
  async recover(): Promise<void> {
    for (const t of this.d.store.listInbound()) {
      if (t.state !== "allowed" || t.executor?.kind !== "superagent") continue;
      const st = t.agentStage?.stage;
      if (st === "needs-person" || st === "asks-owner" || t.proposal || t.ownerAsk) { await this.fail(t.id, "recipient-restarted"); continue; }
      if (st !== "working" && t.agentStage) continue;
      const rec = t.agent;
      if (rec && rec.ended !== true && rec.pid > 1 && rec.started) {
        if (await sameProcess(rec.pid, rec.started, rec.bin, this.ps) === "same") {
          await stopTree(rec.pid, { graceMs: CODEX_STOP_GRACE_MS, verifyMs: CODEX_STOP_VERIFY_MS, ps: this.ps });
        }
      }
      if ((rec?.tries ?? 0) >= this.limits.tries) { await this.fail(t.id, "recipient-restarted"); continue; }
      try {
        this.d.store.updateInbound(t.id, { agentStage: this.stage("queued"), ...(rec ? { agent: { ...rec, ended: true } } : {}) }, { expectState: "allowed" });
      } catch { /* moved */ }
    }
    this.enqueue();
  }

  /** Availability stays fresh (Claude Code installed or removed); then the queue moves on. */
  async sweep(): Promise<void> {
    await this.available();
    await this.pump();
  }

  /** Tests of a restart: this runner stops touching the store, as if its process had died; its processes keep running. */
  abandon(): void {
    for (const r of this.running.values()) { r.child?.removeAllListeners(); r.child?.stdout?.removeAllListeners(); }
    this.running.clear();
    this.starting.clear();
    this.detach();
  }
}

/** Model flags without `--model <id>` (the effort stays). */
function withoutModel(flags: string[]): string[] {
  const i = flags.indexOf("--model");
  return i < 0 ? flags : [...flags.slice(0, i), ...flags.slice(i + 2)];
}

/** No past sessions (no Learn consent, or a failed read). */
function emptyPast(tag: string): PastSessions {
  return { text: `<<<${tag} sessions\n(none)\n${tag} sessions>>>`, sessions: 0, messages: 0, skippedForeign: 0, droppedSecrets: 0, refs: new Map(), blocks: new Map() };
}

/** The source of an answer from the number the agent named (only numbers of this run's input). */
function resolveSource(ref: string | null, refs: RunRefs): AnswerSource | null {
  if (!ref) return null;
  const r = ref.trim();
  const p = refs.past.get(r.toUpperCase());
  if (p) return { kind: "past-session", project: p.project, session: p.title, at: p.at };
  const f = refs.folders.get(r.toUpperCase());
  if (f) return { kind: "files", project: f, session: null, at: null };
  if (r.toLowerCase() === "notes") return refs.notes ? { kind: "notes", project: null, session: null, at: null } : null;
  if (r.toLowerCase() === "git") return refs.git ? { kind: "files", project: "git", session: null, at: null } : null;
  return null;
}
