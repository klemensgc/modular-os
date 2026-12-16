/** Multiplayer: what the flow needs from the rest of the service. The daemon adapts DockCore and InputService to this
 *  interface; tests and the two-instance trial use stand-ins (no real terminal, no real transcript). */
import type { LoginEnv } from "../core/login-env";

export interface FlowSession {
  sid: string;
  name: string;
  /** Project directory of the session (attachments are read only from inside it). */
  cwd: string | null;
  agent: "claude" | "codex";
  /** At a prompt and ready to take one (best effort; InputService decides). */
  idle: boolean;
  /** Terminal.app takes one short line only. */
  terminalApp: boolean;
  /** A permission question or decision waits in this session (stage 1c: shown to the controlling Mac, never its text). */
  pending?: boolean;
  /** Permission mode known from the session's hooks; absent or null = not known. */
  permissionMode?: string | null;
  /** Etap 6: the last sign of life of the session (the flow's clock); absent = not known. */
  activeAt?: number;
}

/** A project this Mac knows (the board's project list and the folders of open sessions): real path and folder name. */
export interface FlowProject { cwd: string; name: string }

export interface FlowSendResult {
  outcome: "sent" | "refused" | "typed-not-submitted";
  reason?: string;
  requestId: string;
  uncertain?: boolean;
}

export interface TurnRead {
  /** The prompt with the task marker exists in the transcript. */
  found: boolean;
  /** Assistant text of the first turn after that prompt (before masking and cutting). */
  text: string;
}

export interface FlowHost {
  sessions(): FlowSession[];
  /** Since when the board serves (on the flow's clock); null = not yet. Right after a restart the session list is empty
   *  until the board serves and its terminals show their sessions again. Absent = the list is always complete. */
  readySince?(): number | null;
  /** One send through InputService with a one-time grant. Since WP-SUPERAGENT-CC only `own` (a prompt from another Mac
   *  of ours): another person's text and an answer are never typed into a session (callers `peer` / `peer-answer`). */
  send(r: { sid: string; text: string; caller: "own"; grant: string }): Promise<FlowSendResult>;
  /** true = UserPromptSubmit of this send arrived; false = it did not; null = cannot be confirmed. */
  confirmed(requestId: string, sid: string): Promise<boolean | null>;
  readTurn(sid: string, marker: string): Promise<TurnRead>;
  /** Stop / StopFailure of a session. Returns an unsubscribe function. */
  onTurnEnd(cb: (sid: string, failed: boolean) => void): () => void;
  sleep?(ms: number): Promise<void>;
  /** Live view: forward read of the session transcript from the marked prompt (`cursor` null = find it first and
   *  return records from it). Absent = no live view on this host. */
  readLive?(sid: string, marker: string, cursor: number | null): Promise<{ found: boolean; records: unknown[]; cursor: number }>;
  /** Esc to the session's terminal (stop the turn); false = could not. Absent = not supported. */
  interrupt?(sid: string): Promise<boolean>;
  /** Path of the `codex` binary a new Codex task runs (never searched in PATH by the flow); null = not installed. */
  codexBin?(): Promise<string | null>;
  /** Projects a new Codex task may run in (the person picks one on the card). Absent = none. */
  projects?(): FlowProject[];
  /** Etap 6: the board's projects a new session can start in (`spawn`), as the board lists them. Absent = none. */
  spawnable?(): FlowProject[];
  /** The session whose live process is in this process chain (a caller and its ancestors); null when none or more
   *  than one is. Absent = a caller's session is known only from its identity. */
  sessionOfChain?(chain: number[]): string | null;
  /** Claude Code and the model of the agent that answers other people (the answerer, `superagent-exec.ts`). Absent or
   *  null = no executor on this host. WP-SUPERAGENT-CC §16.3 (2.10.0): the draft of an answer (`draft.ts`) is gone. */
  answerer?(): AnswererSource | null;
  /** Etap 2 ("Start an agent"): a new Claude Code session in the project at this real path, without a first prompt;
   *  its session id, or null when the board could not start one (no such project, no terminal). Absent = never. */
  spawn?(cwd: string): Promise<string | null>;
}

/** What the answerer runs with: the same Claude Code binary and model the service already has. */
export interface AnswererSource {
  /** The Claude Code binary of the service; null = none. */
  claudeBin(): string | null | Promise<string | null>;
  /** Model and effort of the conversation from settings (absent = the default of the conversation). */
  model?(): { model?: unknown; effort?: unknown } | null;
  /** 2.10.5: the login shell's environment of the service's `claude` processes (`ClaudeCli.loginEnv`); absent or null =
   *  the service's own environment. */
  loginEnv?(): Pick<LoginEnv, "childEnv" | "peek"> | null;
}

/** Whether a session missing from the list is really gone: the board serves, and terminals that come back after a
 *  restart had `graceMs` since the board started serving to show up again. A host without `readySince` is complete at
 *  once. */
export function boardSettled(host: FlowHost, now: () => number, graceMs: number): () => boolean {
  return () => {
    if (!host.readySince) return true;
    const since = host.readySince();
    return since !== null && now() - since >= graceMs;
  };
}

/** Retryable InputService refusals while the chosen session is busy. */
export const BUSY_REASONS: ReadonlySet<string> = new Set([
  "busy", "not-idle", "pending", "unstable", "stale-cli", "not-ready", "draft", "screen-unknown", "rate-limited", "rev-mismatch",
]);
