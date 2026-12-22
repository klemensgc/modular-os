/** Multiplayer: what the flow needs from the rest of the service. The daemon adapts DockCore and InputService to this
 *  interface; tests and the two-instance trial use stand-ins (no real terminal, no real transcript). */
export interface FlowSession {
  sid: string;
  name: string;
  /** Project directory of the session. */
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
}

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
  /** One send through InputService with a one-time grant: a prompt from another Mac of ours. */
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
