/** Multiplayer (experimental, off by default): the flow package (A8–A12) on top of the core.
 *
 *  Starts lazily when the supervisor frame enables the feature: approval card and decisions, the agent that answers
 *  other people (`superagent-exec.ts`), prompts from another Mac of ours through InputService with one-time grants,
 *  sending with a preview of what leaves, chained requests, and one read route for the widget (`board`).
 *
 *  WP-SUPERAGENT-CC (2.10): nothing of another person is typed into a session (no `give`, no paste of an answer, no
 *  session or Codex task as the executor of a person's request); a question of an agent of this Mac leaves at once
 *  only after the person approved its command in the Claude Code window (`ask-approved.ts`), otherwise it waits for
 *  Send in People.
 *
 *  Agents of this Mac asking a person (`agent/*`, see `agent-asks.ts`): the only routes an agent may call. They record
 *  a request and read its state; they answer 404 while the service setting is off. Sending or declining such a request,
 *  and listing them with their text, is for the app process only.
 *
 *  What the other person will see leaves only from the app process (sealed cores, 403 `app-only` otherwise):
 *  `outbox/preview`, `outbox/send`, `inbox/{id}/answer`, `inbox/{id}/seen`, a decline with a reason, and the approval
 *  of an agent request (`inbox/{id}/allow`, `inbox/{id}/send`). In the beta the routes of parts without screens
 *  (answer review, files, chains, always-open questions) answer 409 `not-in-beta`, whoever calls. Canceling a queued request is on disk before 200 (503 `not-saved`, the cancel holds
 *  and every view of the task carries `cancelSaved:false` until a retry saves it). Canceling a request the other side
 *  has (or may have) is written before it is asked there: 503 leaves it open on both sides. */
import type { MultiplayerCore } from "./core";
import { AgentAsks, approvalOf, returnsOf } from "./agent-asks";
import { AnswerDelivery } from "./answer-delivery";
import { Chains } from "./chain";
import { CodexRunner, projectName, projectReal } from "./codex-exec";
import { Consent } from "./consent";
import { Executor } from "./executor";
import { SuperagentRunner, type RunContext } from "./superagent-exec";
import { ReadScope } from "./read-scope";
import { AgentTrace } from "./agent-trace";
import { AskApprovals } from "./ask-approved";
import { type LearnConsentView } from "./read-scope";
import type { PeerBrief } from "./superagent-exec";
import { cutAtLine, readSuperagentFile, superagentFilePath } from "../core/superagent-file";
import { maskForPeer } from "./mask";
import { AGENT_NOTES_MAX } from "./constants";
import { GrantBook } from "./grants";
import { boardSettled, type FlowHost } from "./host";
import { buildThread, outDecideBy, outWait, threadLimit, type ThreadView } from "./thread";
import { appOnly, callerOf, LocalRouteError, type LocalCtx, type LocalHandler, type LocalRoutes } from "./local-routes";
import { Outbound, OutboundError, parseDraft } from "./outbound";
import { isObj, parsePeerIdInput, SchemaError } from "./schema";
import { StoreError } from "./store";
import { TaskFiles } from "./task-files";
import { BOARD_GRACE_MS, LIVE_TAP_MS, LIVE_WAIT_MAX_S } from "./constants";
import { LiveTap } from "./live-tap";
import { runPs, sameProcess, type PsRun, type SameProcess } from "./proc-tree";
import { OwnControl } from "./own-control";
import { installOwnRoutes } from "./own-routes";
import { INBOUND_TERMINAL, OUTBOUND_TERMINAL, outboundLabel, type InboundTask, type OutboundTask } from "./types";
import { sessionTitle } from "../core/dock-model";
import type { AgentAskBridge, AskReply } from "../core/agent-ask-routes";
import { safeAskName } from "./ask-line";
import { PersistError } from "./fsx";

/** A session on a Multiplayer list: its short title as `name` and its project as a separate label (`sessionTitle`). */
export function listName(name: string, cwd: string | null | undefined): { name: string; project: string | null } {
  const t = sessionTitle(name, cwd);
  return { name: t.title, project: t.project };
}

/** How long a "same" answer about a recorded Codex process holds before `ps` is asked again. */
const PROOF_MS = 5_000;

type LogFn = (event: string, fields?: Record<string, string | number | boolean | null>) => void;

const LADDER = ["Sent", "Delivered", "Seen", "Allowed", "Working", "Answer"] as const;
const LADDER_KEY: Record<(typeof LADDER)[number], keyof OutboundTask["statusAt"]> = {
  Sent: "sent", Delivered: "delivered", Seen: "seen", Allowed: "allowed", Working: "working", Answer: "answer",
};

const INBOUND_LABEL: Record<InboundTask["state"], string> = {
  received: "Waiting for you", answering: "Answering", allowed: "Allowed", working: "Working", "answer-ready": "Review answer",
  answered: "Answered", declined: "Declined", expired: "Expired", failed: "Failed", canceled: "Canceled",
};

export class MultiplayerFlow {
  readonly grants: GrantBook;
  files!: TaskFiles;
  exec!: Executor;
  /** New Codex tasks that answer approved requests (recipient side). */
  codex!: CodexRunner;
  /** Etap 2: the agent that answers other people (Superagent); etap 6: what it may read and its visible steps. */
  superagent!: SuperagentRunner;
  readScope!: ReadScope;
  readonly trace: AgentTrace;
  /** Etap 6: superagent.md (the owner's notes and the block `modularos:routing`); tests point it elsewhere. */
  superagentFile: string = superagentFilePath();
  /** WP-SUPERAGENT-CC §4.2: approvals of questions in the Claude Code window (memory only). */
  readonly approvals: AskApprovals;
  delivery!: AnswerDelivery;
  consent!: Consent;
  outbound!: Outbound;
  chains!: Chains;
  agentAsks!: AgentAsks;
  own!: OwnControl;
  private started: Promise<void> | null = null;
  private readonly now: () => number;
  /** §10.5: the Superagent's session of the day (never throws). */
  superagentSid(): string | null { try { return this.sidOfDay() ?? null; } catch { return null; } }

  /** When this service process built the flow: a task that started working before it belongs to an earlier process. */
  private readonly bootAt: number;
  /** `ps` for telling a recorded Codex process from a reused pid. */
  private readonly ps: PsRun;
  /** Task id → what `ps` said about its recorded Codex process (tasks from before this process, see `codexTaskPids`). */
  private readonly proofs = new Map<string, { pid: number; started: string; res: SameProcess; at: number }>();
  private readonly proving = new Map<string, Promise<void>>();
  private readonly log: LogFn;
  /** Live view taps of working tasks (recipient side). */
  private readonly taps = new Map<string, LiveTap>();
  private tapTimer: ReturnType<typeof setInterval> | null = null;
  private readonly tapMs: number;
  /** Cancels of queued requests this process holds but has not saved yet (503 `not-saved`), with the outbox mark of
   *  the change: the views say so until a write of outbox.json taken after it lands (the retry, or any other write),
   *  and a retry only saves. A cancel the other side would read never waits here; it is written first. */
  private readonly unsavedCancel = new Map<string, number>();
  private cancelUnsaved(id: string): boolean {
    const mark = this.unsavedCancel.get(id);
    return mark !== undefined && this.core.store.savedMark("outbox") <= mark;
  }

  /** `sessionsRoot`: where Claude Code keeps sessions (past sessions for the agent that answers); absent = none read. */
  private readonly sessionsRoot: string | null;
  private readonly codexSessionsRoot?: string;
  private readonly offline?: () => boolean;
  /** §10.5: the brief `peer`; absent = the minimum (day, name, superagent.md). Tests replace it. */
  brief: ((profile: "peer") => Promise<PeerBrief | null>) | undefined;
  /** §10.5: the session of the day of the Superagent; null = none known. Tests replace it. */
  sidOfDay: () => string | null;
  /** §21: that day session runs in `auto`, opened so by the service (`SuperagentSession.autoAllowed`). Tests replace it. */
  autoOfDay: (sid: string) => boolean;
  /** §6.3: the Learn consent (`PromptCollection.consent()`); null = never given (no past session is read). Tests
   *  replace it. */
  learn: () => Promise<LearnConsentView | null>;

  constructor(readonly core: MultiplayerCore, readonly host: FlowHost, opts: { now?: () => number; log?: LogFn; tapMs?: number; ps?: PsRun;
    sessionsRoot?: string; codexSessionsRoot?: string;
    offline?: () => boolean; brief?: (profile: "peer") => Promise<PeerBrief | null>; superagentSid?: () => string | null;
    superagentAuto?: (sid: string) => boolean;
    learn?: () => Promise<LearnConsentView | null>; home?: string } = {}) {
    this.brief = opts.brief;
    this.sidOfDay = opts.superagentSid ?? (() => null);
    this.autoOfDay = opts.superagentAuto ?? (() => false);
    this.learn = opts.learn ?? (async () => null);
    this.codexSessionsRoot = opts.codexSessionsRoot;
    this.offline = opts.offline;
    this.sessionsRoot = opts.sessionsRoot ?? null;
    this.now = opts.now ?? Date.now;
    this.bootAt = this.now();
    this.ps = opts.ps ?? runPs;
    this.log = opts.log ?? (() => undefined);
    this.tapMs = opts.tapMs ?? LIVE_TAP_MS;
    this.grants = new GrantBook(this.now);
    this.trace = new AgentTrace(this.now);
    this.approvals = new AskApprovals(this.now, opts.home);
    core.events.onEnabled = () => { void this.start().catch(() => this.log("mp.flow.start-failed")); };
  }

  /** Idempotent; runs after the core is initialised. A start that failed is not remembered: the next one (the next
   *  frame that enables the feature) tries again from the beginning. */
  start(): Promise<void> {
    if (this.started) return this.started;
    const run = (async () => {
      const c = this.core;
      await c.init();
      this.files = new TaskFiles(c.store.dir);
      // Right after a restart the board may not have read its sessions yet: a missing one is not taken as gone.
      const settled = boardSettled(this.host, this.now, BOARD_GRACE_MS);
      this.exec = new Executor({ store: c.store, trust: c.trust, journal: c.journal, grants: this.grants, host: this.host, files: this.files, now: this.now,
        review: (peerId) => this.review(peerId), log: this.log, seal: (id, peerId, text) => c.sealText(id, peerId, "answer", text),
        permitted: (t) => c.inboundPermitted(t), settled, onWorking: (t) => this.startTap(t), beforeFinish: (t) => this.drainTap(t) });
      this.delivery = new AnswerDelivery({ store: c.store, journal: c.journal, now: this.now });
      this.codex = new CodexRunner({ store: c.store, trust: c.trust, journal: c.journal, now: this.now, log: this.log,
        codexBin: () => this.host.codexBin?.() ?? Promise.resolve(null), seal: (id, peerId, text) => c.sealText(id, peerId, "answer", text),
        review: (peerId) => this.review(peerId),
        displayName: () => c.displayName, sealDecline: (id, peerId, text) => c.sealText(id, peerId, "decline", text) });
      this.consent = new Consent(c, this.exec, this.grants, this.host, this.now, this.codex);
      // Etap 2: the agent that answers other people. Claude Code and the model come from the same source as a draft
      // (Glauka's binary and the conversation's model); etap 6: the folders from the read scope, computed per run.
      this.readScope = new ReadScope(this.host, () => ({ home: this.codex.home, dockDir: this.codex.dockDir }),
        () => this.superagent.sessionsRoot, this.now, this.codexSessionsRoot, () => this.learn());
      this.outbound = new Outbound(c, this.host, this.now);
      this.chains = new Chains(c, this.outbound, this.now);
      this.agentAsks = new AgentAsks(c, this.outbound, this.host, this.now, this.approvals);
      // §5.2: a Mac whose protocol was never said is asked for it (a read without content) before the frame is picked.
      this.agentAsks.probe = (peerId) => c.runner.probeProtocol(peerId);
      this.agentAsks.superagentAuto = (sid) => this.autoOfDay(sid);
      await this.agentAsks.load();
      // WP-SUPERAGENT-CC §16.3 (2.10.0): the draft of an answer and its engine choice are gone; `drafts.json` and the
      // older `answerProvider` in agent-asks.json stay on disk unread (going back to 2.9 finds them).
      this.superagent = new SuperagentRunner({ store: c.store, trust: c.trust, journal: c.journal, now: this.now, log: this.log,
        offline: this.offline, codexSessionsRoot: this.codexSessionsRoot,
        brief: async () => (this.brief ? this.brief("peer") : null), owner: () => c.displayName ?? "",
        claude: async () => {
          if (this.offline?.()) return null;
          const src = this.host.answerer?.() ?? null;
          if (!src) return null;
          const bin = await Promise.resolve(src.claudeBin()).catch(() => null);
          if (!bin) return null;
          let model: { model?: unknown; effort?: unknown } | null = null;
          try { model = src.model?.() ?? null; } catch { model = null; }
          return { bin, model };
        },
        // 2.10.5: the same login shell environment as every other `claude` of the service (none = the service's own).
        loginEnv: () => this.host.answerer?.()?.loginEnv?.() ?? null,
        context: () => this.runContext(), trace: this.trace, sessionsRoot: this.sessionsRoot ?? "/nonexistent",
        seal: (id, peerId, text) => c.sealText(id, peerId, "answer", text),
        permitted: (t) => c.enabled && c.store.config().acceptRequests === true && c.inboundPermitted(t)
          && (t.executor?.kind !== "superagent" || !t.executor.auto || c.trust.byId(t.peerId)?.alwaysOpenQuestions === true),
        hold: (peerId) => this.review(peerId) });
      this.consent.superagent = this.superagent;
      this.consent.trace = this.trace;
      this.consent.scope = this.readScope;
      c.agentCounts = () => ({ answersDay: (peerId) => this.consent.agentAnswersDay(peerId) });
      void this.superagent.available();
      this.migrateAlwaysAllow();
      // A request of a pair with "Always allow" goes to the agent as soon as it is on disk.
      c.events.onInbound = (t) => { void this.consent.autoAllow(t).catch(() => undefined); };
      this.own = new OwnControl(c, this.now);
      c.events.onOutboundUpdate = (t) => this.delivery.consider(t);
      // Stage 1c: an own-prompt is approved by the role on arrival; the sender's cancel of a working one is Esc.
      c.events.onOwnPrompt = (t) => {
        void this.core.journal.append({ ev: "in.own.control", side: "in", taskId: t.id, kind: t.kind,
          peer: { login: t.owner, displayName: this.core.trust.byId(t.peerId)?.displayName ?? t.owner }, content: { reason: `controlled by ${this.core.trust.byId(t.peerId)?.displayName ?? t.owner}` } });
        this.exec.start(t.id);
      };
      c.events.onCanceled = (before) => {
        this.grants.revokeTask(before.id);
        if (before.executor?.kind === "superagent") {
          // The sender's cancel ends the agent's run (it only read; nothing of it leaves now).
          void this.superagent.stop(before.id).then((ok) => {
            try { this.core.store.updateInbound(before.id, { interrupt: ok ? "confirmed" : "unconfirmed", agentStage: null }, { expectState: "canceled" }); } catch { /* gone */ }
          });
          return;
        }
        if (before.executor?.kind === "codex-task") {
          // The sender's cancel ends the Codex task's processes; it is confirmed only when none is left.
          if (before.state !== "working" && before.state !== "allowed") return;
          void this.codex.stop(before.id).then((ok) => {
            try { this.core.store.updateInbound(before.id, { interrupt: ok ? "confirmed" : "unconfirmed" }, { expectState: "canceled" }); } catch { /* gone */ }
          });
          return;
        }
        if (before.state !== "working" && !(before.state === "allowed" && before.handedOffAt)) return;
        // Handed off but not confirmed yet counts as working: the text may be in the terminal.
        // Only an own-prompt is interrupted (Esc: the turn stops, the session stays). The outcome is recorded for this
        // task, so the sender can tell an asked interrupt from a confirmed one.
        const sid = before.agentSid;
        const tried = before.kind === "own-prompt" && sid && this.host.interrupt ? this.host.interrupt(sid).catch(() => false) : Promise.resolve(false);
        void tried.then((ok) => {
          try { this.core.store.updateInbound(before.id, { interrupt: ok === true ? "confirmed" : "unconfirmed" }, { expectState: "canceled" }); } catch { /* gone */ }
        });
      };
      // Lowering stops what agents of this Mac do for other people (Sam turning requests off, or Multiplayer off).
      c.events.onLowered = (why) => this.consent.stopPeopleWork().then((n) => { if (n) this.log("mp.lowered.stop", { why, tasks: n }); });
      // Trust taken back (a pair paused, removed or re-keyed, the role `own` dropped, `ownControl` off): every approved
      // request that may no longer run ends now, the way the person's own stop ends it; one of a pair that is gone is
      // closed (pair-removed) and its session interrupted.
      c.events.onTrustLowered = () => this.endUnpermitted().then((n) => { if (n) this.log("mp.lowered.stop", { why: "trust", tasks: n }); });
      c.events.onClosed = (before) => {
        this.grants.revokeTask(before.id);
        const sid = before.agentSid;
        const tried = sid && this.host.interrupt ? this.host.interrupt(sid).catch(() => false) : Promise.resolve(false);
        void tried.then((ok) => {
          try { this.core.store.updateInbound(before.id, { interrupt: ok === true ? "confirmed" : "unconfirmed" }, { expectState: "failed" }); } catch { /* gone */ }
        });
      };
      c.ownAgents = () => this.ownAgentRows();
      this.exec.attach();
      if (this.tapMs > 0 && c.hub && this.host.readLive) {
        this.tapTimer = setInterval(() => { void this.liveTick(); }, this.tapMs);
        this.tapTimer.unref?.();
      }
      await this.migrate();
      await this.codex.recover();
      await this.superagent.recover();
      this.superagent.attach();
      await this.exec.recover();
      // Sender restart rule: an answer whose delivery to the waiting session did not finish is tried once more.
      for (const t of c.store.listOutbound()) this.delivery.consider(t);
    })();
    this.started = run;
    run.catch(() => {
      if (this.started !== run) return;
      this.stop();
      this.started = null;
    });
    return run;
  }

  /** Ends every approved request whose pair no longer allows it (`core.inboundPermitted`); resolves once each has an
   *  outcome. */
  private endUnpermitted(): Promise<number> {
    const ended: Promise<unknown>[] = [];
    for (const t of this.core.store.listInbound()) {
      if ((t.state !== "allowed" && t.state !== "working") || this.core.inboundPermitted(t)) continue;
      const p = this.core.trust.byId(t.peerId);
      if (!p || p.untrusted) this.core.closeInbound(t, "pair-removed");
      else ended.push(this.consent.stop(t.id).catch(() => undefined));
    }
    return Promise.all(ended).then(() => ended.length);
  }

  stop(): void {
    this.superagent?.detach();
    this.exec?.detach();
    if (this.tapTimer) clearInterval(this.tapTimer);
    this.tapTimer = null;
  }

  // ── live view, recipient side ──

  /** A task started working with the live view offered and not refused: start reading its transcript. */
  private startTap(t: InboundTask): void {
    const hub = this.core.hub;
    if (!hub || !this.host.readLive || !t.agentSid || !t.promptMarker || this.taps.has(t.id)) return;
    if (t.live !== "ready" && t.live !== "on") return;
    hub.begin(t);
    const read = this.host.readLive.bind(this.host);
    const tap = new LiveTap(t.id, t.agentSid, t.promptMarker, (sid, m, cur) => read(sid, m, cur), (e) => hub.push(t.id, e),
      // Etap 6: with review (the default) the agent's words never stream to the other side before Send.
      { say: t.kind === "own-prompt" || !this.review(t.peerId) });
    this.taps.set(t.id, tap);
    void tap.pump().then(() => hub.flush(t.id));
  }

  /** Last read before the answer is taken, so every event precedes the answer on the stream. */
  private async drainTap(t: InboundTask): Promise<void> {
    const tap = this.taps.get(t.id);
    this.taps.delete(t.id);
    if (tap) await tap.pump();
    this.core.hub?.end(t.id);
  }

  /** One step of every tap (timer every second; tests call it directly). */
  async liveTick(): Promise<void> {
    const hub = this.core.hub;
    if (!hub) return;
    for (const [id, tap] of [...this.taps]) {
      const t = this.core.store.getInbound(id);
      if (!t || INBOUND_TERMINAL.has(t.state) || t.state !== "working" || t.live === "stopped" || t.live === "limit" || hub.isClosed(id)) {
        this.taps.delete(id);
        if (t && t.live !== "stopped") hub.end(id);
        continue;
      }
      await tap.pump();
      hub.flush(id);
      if (tap.done) { this.taps.delete(id); hub.end(id); }
    }
  }

  get liveTaps(): number { return this.taps.size; }

  /** Pids of Codex task processes this service started that are not known to have ended (`InboundTask.codex`). The
   *  service tree of the `modularos` verdict takes them as roots, so a task's orphaned child is still the service's.
   *  A pid counts only while it still names that task's process; a finished, failed or answered task may name a pid
   *  the system has since given to another process.
   *  - A running task (`allowed` / `working`, process not ended) of this service process counts as it is.
   *  - A running task that started working before this process (read back after a restart), and a task whose stop was
   *    not confirmed (`ended: false`), count only once `ps` shows exactly the recorded process: same pid, the start
   *    time recorded at spawn and the binary (`sameProcess`). A reused pid has another start time and never counts.
   *    The check runs in the background; until its first answer such a task is not a root (the restart's own recovery
   *    stops that process and fails the task right after start). */
  codexTaskPids(): number[] {
    const out: number[] = [];
    try {
      for (const t of this.core.store?.listInbound() ?? []) {
        const c = t.codex;
        const pid = c?.pid;
        if (!c || c.ended === true || typeof pid !== "number" || !Number.isSafeInteger(pid) || pid <= 1) continue;
        const running = t.state === "allowed" || t.state === "working";
        const earlier = typeof t.workingAt === "number" && t.workingAt < this.bootAt;
        if (running && !earlier) { out.push(pid); continue; }
        if (!running && c.ended !== false) continue;
        if (this.provenSame(t.id, pid, c.started, c.bin)) out.push(pid);
      }
    } catch { /* store not loaded yet */ }
    return out;
  }

  /** Whether `ps` last showed exactly the recorded process; asks again in the background when the answer is missing,
   *  for another pid, or a few seconds old while it still could change ("same" or "unknown"). */
  private provenSame(id: string, pid: number, started: string, bin: string): boolean {
    const p = this.proofs.get(id);
    const fresh = p && p.pid === pid && p.started === started;
    if (!fresh || ((p.res === "same" || p.res === "unknown") && this.now() - p.at > PROOF_MS)) void this.prove(id, pid, started, bin);
    return !!fresh && p.res === "same";
  }

  /** One `ps` check of a recorded Codex process; a check already under way is shared (tests await it). */
  prove(id: string, pid: number, started: string, bin: string): Promise<void> {
    const busy = this.proving.get(id);
    if (busy) return busy;
    const run = (async () => {
      let res: SameProcess;
      try { res = await sameProcess(pid, started, bin, this.ps); } catch { res = "unknown"; }
      this.proofs.delete(id);
      this.proofs.set(id, { pid, started, res, at: this.now() });
      while (this.proofs.size > 256) this.proofs.delete(this.proofs.keys().next().value!);
    })().finally(() => this.proving.delete(id));
    this.proving.set(id, run);
    return run;
  }

  /** Etap 6: answers to this pair wait for the person here's Send unless the pair has "Send without review"
   *  (`holdAnswers: false`, counted only under the pair's seal). The retired setting `reviewAnswers` still adds review
   *  for everyone when config.json holds `true` from before etap 6 (outside the beta; `POST settings` no longer changes
   *  it, so such a Mac has no working "Send without review"). */
  review(peerId: string): boolean {
    return this.core.store.config().reviewAnswers === true || this.core.trust.byId(peerId)?.holdAnswers !== false;
  }

  /** What the next run of the agent that answers may read (WP-SUPERAGENT-CC §6.3): the read scope computed now,
   *  the owner's notes (the minimum without a brief) and whether past sessions may be read (the Learn consent; never
   *  the sessions of the Superagent's folder or of the service's folders). */
  async runContext(): Promise<RunContext> {
    const folders = await this.readScope.folders();
    const labels = this.readScope.labels(folders);
    const consent = await this.readScope.pastAllowed();
    let notes: string | null = null;
    if (!this.brief) {
      // Without a brief (P3 not wired): superagent.md as it is, masked and cut (the minimum, §6.2).
      const notesRead = await readSuperagentFile(this.superagentFile, { routingFirst: true }).catch(() => null);
      notes = notesRead?.state === "notes" && notesRead.text ? cutAtLine(maskForPeer(notesRead.text).text, AGENT_NOTES_MAX).text || null : null;
    }
    return { folders, labels, notes, past: !!consent, exclude: [...this.readScope.excluded(), ...(consent?.excluded ?? [])] };
  }

  /** WP-SUPERAGENT-CC §7.4, once per start: a request of a person approved by an older build for a session or a Codex
   *  task and never handed off fails `recipient-restarted` (the other side knows the reason); one handed off ends as
   *  before. A request left by the agent with a proposal or a question to its person is failed by its runner's
   *  `recover`. Returns how many ended here. */
  async migrate(): Promise<number> {
    let n = 0;
    for (const t of this.core.store.listInbound()) {
      if (t.state !== "allowed" || t.kind === "own-prompt" || t.handedOffAt) continue;
      const kind = t.executor?.kind ?? (t.agentSid ? "claude-session" : null);
      if (kind !== "claude-session" && kind !== "codex-task") continue;
      try {
        await this.core.store.commitInbound(t.id, { state: "failed", reason: "recipient-restarted", agentStage: null }, { expectState: "allowed" });
        n++;
        void this.core.journal.append({ ev: "in.failed", side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.core.trust.byId(t.peerId)?.displayName ?? t.owner },
          content: { reason: "recipient-restarted" } });
      } catch { /* moved meanwhile, or not saved: the next start tries again */ }
    }
    return n;
  }

  /** Etap 2: "Always allow" once meant "open questions for my answer". Its new meaning is stronger (answers leave
   *  without a click), so every flag set before this build is lowered once (never raised by an update); the marker
   *  `agentV` in config.json says it was done. Returns how many flags were lowered. */
  migrateAlwaysAllow(): number {
    const c = this.core;
    if (c.store.config().agentV === 1) return 0;
    let n = 0;
    for (const p of c.trust.list()) if (p.alwaysOpenQuestions) { c.trust.closeAlwaysOpen(p.peerId); n++; }
    c.store.setConfig({ agentV: 1 });
    if (n) void c.journal.append({ ev: "settings.always-allow", side: "peer", content: { reason: "migrated" }, counts: { peers: n } });
    return n;
  }

  /** Etap 2: pids of runs of the agent that answers (the service tree of the `modularos` verdict takes them as roots). */
  superagentPids(): number[] { try { return this.superagent?.pids() ?? []; } catch { return []; } }

  /** Etap 2: rows of the agent that answers for the board (`mpRuns` in `/api/agents`); null before the flow started. */
  mpRuns(): { taskId: string; name: string; state: string; since: number; peerId: string; now?: string }[] | null {
    try { return this.consent ? this.consent.runs() : null; } catch { return null; }
  }

  /** Checks under way (tests). */
  proofsSettled(): Promise<void> { return Promise.all([...this.proving.values()]).then(() => undefined); }

  /** Stage 1c: agents of this Mac for another Mac of ours — names, project folder names and states, never content. */
  ownAgentRows(): { sid: string; name: string; project: string | null; agent: "claude" | "codex"; state: "idle" | "working"; pending: boolean; canTake: boolean }[] {
    return this.host.sessions().map((s) => ({ sid: s.sid, ...listName(s.name, s.cwd),
      agent: s.agent, state: s.idle ? "idle" as const : "working" as const, pending: s.pending === true,
      canTake: s.agent === "claude" && s.idle && s.pending !== true }));
  }

  /** Sessions an answer may go to (`outbox/sessions`): the same conditions the delivery checks for the session itself
   *  (Claude Code or Codex, known to ask permission questions). */
  returnSessions(): { sid: string; name: string; project: string | null }[] {
    return this.host.sessions()
      // `auto` (zapisywany od 2.11.0, wcześniej null) jak dawniej poza listą.
      .filter((s) => (s.agent === "claude" || s.agent === "codex") && !!s.permissionMode && s.permissionMode !== "bypassPermissions" && s.permissionMode !== "auto")
      .map((s) => ({ sid: s.sid, ...listName(s.name, s.cwd) }));
  }

  /** Stage 1c trail for `/api/agents`: a session that works on a prompt from another Mac of ours. */
  controlOf(sid: string | null | undefined): { byName: string; taskId: string; since: number } | null {
    if (!sid || !this.core.store) return null;
    const t = this.core.store.listInbound().find((x) => x.kind === "own-prompt" && x.agentSid === sid && (x.state === "working" || x.state === "allowed"));
    return t ? { byName: this.core.trust.byId(t.peerId)?.displayName ?? t.owner, taskId: t.id, since: t.workingAt ?? t.allowedAt ?? t.deliveredAt } : null;
  }

  /** The session works for someone else: on another person's request or controlled by another Mac of ours. Such a
   *  session takes no `give` and is never read for a draft. */
  foreignSession(sid: string): boolean { return this.originOf(sid) !== null || this.controlOf(sid) !== null; }

  /** Permission questions of a session working on a request carry this origin (data for the widget). */
  originOf(sid: string | null | undefined): { mpTaskId: string; fromDisplayName: string } | null {
    return this.consent ? this.consent.originOf(sid) : null;
  }

  outboundView(t: OutboundTask, full: boolean): object {
    const p = this.core.trust.byId(t.peerId);
    const label = outboundLabel(t);
    return {
      id: t.id, to: { peerId: t.peerId, displayName: p?.displayName ?? null, login: p?.login ?? null }, kind: t.kind, state: t.state, label,
      ladder: LADDER.map((l) => ({ label: l, at: t.statusAt[LADDER_KEY[l]] ?? null })),
      // `why`: what the last failed delivery says about the other Mac (offline, closed, repair, update; null = none did).
      side: t.state === "held" || t.state === "waiting-for-peer" ? { label: "Waiting for his Mac", reason: t.heldReason, why: t.lastTry?.why ?? null }
        : t.state === "declined" ? { label: "Declined", reason: t.declineText }
        // Expired without a known task there, while a send whose answer was lost may have reached it.
        : t.state === "expired" ? { label: "Expired", reason: !t.remoteTaskId && t.mayHaveReachedAt ? "may-have-reached" : null }
        : t.state === "failed" ? { label: "Failed", reason: t.failReason } : t.state === "canceled" || t.state === "canceling" ? { label: "Canceled", reason: null } : null,
      stop: t.stop ?? null,
      // Why it waits (see `outWait`) and the other Mac's deadline for its person's decision (see `outDecideBy`).
      wait: outWait(t), decideBy: outDecideBy(t),
      delivery: t.delivery, returnTo: t.returnTo, deliveryNote: t.deliveryNote ?? null, deliveryAt: t.deliveryAt ?? null,
      returnName: t.returnName ?? null, executor: t.executorKind ?? null,
      // Etap 2: where the other Mac's agent that answers is with it (`queued`, `working`, `needs-person`, `asks-owner`).
      agent: t.state === "allowed" && t.remoteAgent ? t.remoteAgent : null, depth: t.depth, createdAt: t.createdAt, endedAt: endedAt(t), live: this.liveSummary(t),
      ...(full ? { quote: t.quote, attachment: t.attachment ? { filename: t.attachment.filename, mediaType: t.attachment.mediaType, bytes: t.attachment.bytes, sha256: t.attachment.sha256 } : null,
        answer: t.answer ? { ...t.answer, viaAgent: t.answer.viaAgent === true } : null } : { quoteHead: t.quote.slice(0, QUOTE_HEAD), answerHead: t.answer ? t.answer.text.slice(0, 160) : null }),
      // A cancel held only in this process: a restart before the next save brings the task back, so no screen may
      // call it canceled.
      ...(this.cancelUnsaved(t.id) ? { cancelSaved: false } : {}),
    };
  }

  /** Live view without any text (board, lists). */
  liveSummary(t: OutboundTask): { state: string; lastSeq: number; steps: number; lastContactAt: number | null } | null {
    const v = this.core.watcher?.view(t.id);
    if (!v) return t.live ? { state: t.live, lastSeq: 0, steps: 0, lastContactAt: null } : null;
    return { state: v.live, lastSeq: v.lastSeq, steps: v.steps, lastContactAt: v.lastContactAt };
  }

  board(): object {
    const inbox = this.core.store.listInbound().map((t) => this.core.handler.expireIfDue(t)).sort((a, b) => b.deliveredAt - a.deliveredAt)
      .map((t) => ({ ...this.consent.summary(t) as object, label: INBOUND_LABEL[t.state] }));
    const outbox = this.core.store.listOutbound().sort((a, b) => b.createdAt - a.createdAt).map((t) => this.outboundView(t, false));
    return { ok: true, enabled: this.core.enabled, inbox, outbox, proposals: this.chains.list().filter((p) => p.state === "pending-human").length,
      // Etap 4: requests of agents of this Mac waiting for "Send" (the menu bar counter adds them) and the pairs they go
      // to (a dot at the person in the People column).
      asksWaiting: this.agentAsks?.on ? this.agentAsks.waitingCount() : 0,
      asksWaitingPeers: this.agentAsks?.on ? this.agentAsks.waitingPeers() : [] };
  }

  /** The conversation with one pair (I1): incoming and outgoing requests by `peerId`, oldest first, at most `limit`. */
  thread(peerId: string, limit: number): ThreadView {
    const c = this.core;
    return buildThread({
      inbound: () => c.store.listInbound(), outbound: () => c.store.listOutbound(),
      displayName: (id) => c.trust.byId(id)?.displayName ?? null, known: (id) => !!c.trust.byId(id),
      current: (t) => c.handler.expireIfDue(t), ladder: (t) => LADDER.map((l) => ({ label: l, at: t.statusAt[LADDER_KEY[l]] ?? null })),
      now: this.now,
      // Etap 3: the agent that answers people (why it cannot run here, Always allow), names of sessions and projects.
      // The thread keeps its two values (§3.5); an empty read scope shows on the card only (`why: no-scope`).
      agentBar: () => { const b = this.consent ? this.consent.superagentBar() : null; return b === "no-scope" ? null : b; },
      alwaysAllow: (id) => c.trust.byId(id)?.alwaysOpenQuestions === true,
      sessionName: (sid) => { const s = this.host.sessions().find((x) => x.sid === sid); return s ? sessionTitle(s.name, s.cwd).title : null; },
      projectOf: (sid) => { const s = this.host.sessions().find((x) => x.sid === sid); return s ? sessionTitle(s.name, s.cwd).project : null; },
      source: (t) => this.consent ? this.consent.sourceOf(t) : null,
      // Etap 4: questions agents of this Mac asked (and those waiting for "Send"), with the session they came from.
      askOf: (outId) => {
        const a = this.agentAsks?.askOf(outId);
        return a ? { ...this.askSession(a.sid), typed: a.mode === "typed", returned: a.returned } : null;
      },
      // §10.4: who asked (the Superagent's session of the day, another session, Codex, or the person in the app).
      viaOf: (outId) => {
        const a = this.agentAsks?.askOf(outId);
        if (!a) return null;
        const sa = this.superagentSid();
        // (the session of the day of the Superagent, as P3 knows it)
        const via = sa && a.sid.toLowerCase() === sa.toLowerCase() ? "superagent" as const
          : (a.agent ?? this.host.sessions().find((x) => x.sid.toLowerCase() === a.sid.toLowerCase())?.agent) === "codex" ? "codex" as const : "session" as const;
        return { via, asUpdate: a.asUpdate };
      },
      waiting: (id) => (this.agentAsks?.waitingFor(id) ?? []).map((a) => ({ id: a.id, quote: a.preview.exact.quote, at: a.createdAt,
        ask: { ...this.askSession(a.sid), typed: false, returned: false, masked: a.preview.masked.hits, confirm: a.preview.confirm } })),
    }, peerId, limit);
  }

  /** Etap 4: the agent and the short title of a session that asked (null title = gone from the board). */
  private askSession(sid: string): { by: "claude" | "codex" | "agent"; session: string | null } {
    const s = this.host.sessions().find((x) => x.sid === sid);
    return { by: s?.agent ?? "agent", session: s ? listName(s.name, s.cwd).name.slice(0, 80) : null };
  }

  /** Etap 4, `/ask` from the terminal: what the `modularos people` / `modularos ask` routes ask of Multiplayer (see
   *  `core/agent-ask-routes.ts`). Multiplayer off = `off`; questions from agents off = `asks-off`. Errors become codes. */
  askBridge(): AgentAskBridge {
    const ready = async (): Promise<"off" | "asks-off" | null> => {
      if (!this.core.enabled) return "off";
      try { await this.start(); } catch { return "off"; }
      return this.agentAsks.on ? null : "asks-off";
    };
    const refused = (e: unknown): AskReply => e instanceof OutboundError
      ? { result: "refused", code: e.code, ...(typeof e.extra.retryAfter === "number" ? { retryAfter: e.extra.retryAfter } : {}),
        ...(Array.isArray(e.extra.candidates) ? { candidates: e.extra.candidates.filter((n): n is string => typeof n === "string") } : {}),
        ...(Array.isArray(e.extra.people) ? { people: e.extra.people.filter((n): n is string => typeof n === "string") } : {}) }
      : { result: "refused", code: e instanceof PersistError ? "not-saved" : "failed" };
    const nameOf = (a: { draft: { to: string } }) => safeAskName(this.core.trust.byId(a.draft.to)?.displayName ?? "");
    return {
      people: async () => (await ready()) ?? this.agentAsks.peopleView(),
      check: async (sid) => {
        const no = await ready();
        if (no) return no;
        const s = this.host.sessions().find((row) => row.sid.toLowerCase() === sid.toLowerCase());
        if (!s) return "no-session";
        // §4.4: `replies` keeps its older meaning; `returns` says whether the text comes back (a safe mode only).
        const sa = this.agentAsks.superagentAutoOf(s.sid, s.permissionMode);
        // `auto` (dawniej null) = `people`, jak przed 2.11.0; sesja dnia Superagenta w `auto` = `session` (§21).
        return { agent: s.agent, replies: s.permissionMode && s.permissionMode !== "bypassPermissions" && (s.permissionMode !== "auto" || sa) ? "session" : "people",
          approval: approvalOf(s, sa), returns: returnsOf(s, sa) };
      },
      typed: async (sid, taken) => {
        const no = await ready();
        if (no) return { result: "refused", code: no };
        try {
          // WP-MP6 §8 p. 5: a name found only as its start or with a typo (`tier` 2) waits for "Send" like any request.
          const claude = this.host.sessions().some((s) => s.sid === sid && s.agent === "claude");
          const who = taken.consent && claude ? this.agentAsks.resolveAsk(taken.text) : null;
          if (who && !("refusal" in who) && who.tier < 2) {
            const r = await this.agentAsks.sendTyped(sid, taken.text);
            return { result: "sent", name: nameOf(r.ask), masked: r.masked };
          }
          const a = await this.agentAsks.proposeFromCommand(sid, taken.text, "typed");
          return { result: "waiting", name: nameOf(a) };
        } catch (e) { return refused(e); }
      },
      propose: async (sid, person, text) => {
        const no = await ready();
        if (no) return { result: "refused", code: no };
        // The name is the whole PERSON argument; the question is never taken from argv.
        try {
          const r = await this.agentAsks.askFromCommand(sid, text, person);
          if (r.sent) return { result: "sent", name: nameOf(r.ask), masked: r.masked, via: "approved", ...(r.asUpdate ? { asUpdate: true } : {}), ...(r.updateAsked ? { updateAsked: true } : {}) };
          return { result: "waiting", name: nameOf(r.ask), why: "no-approval" };
        } catch (e) { return refused(e); }
      },
      position: async (sid) => {
        const no = await ready();
        if (no) return no;
        const p = this.agentAsks.position(sid);
        return p ? { askId: p.askId, stage: p.pos.stage, ...(p.pos.minutes !== undefined ? { minutes: p.pos.minutes } : {}), name: p.name, outId: p.outId } : null;
      },
      answer: async (sid, outId) => {
        const no = await ready();
        if (no) return null;
        return this.agentAsks.returnAnswer(sid, outId);
      },
      detach: async (sid, askId) => {
        const no = await ready();
        if (no) return "none";
        return this.agentAsks.withdraw(sid, askId);
      },
      // §10.5: what hook-intake sees of the Claude Code window (never changes an answer of a hook; memory only).
      noteRequest: (sid, command, requestId, at) => { if (this.core.enabled) this.approvals.noteRequest(sid, command, requestId, at); },
      noteWindow: (sid, requestId, at) => this.approvals.noteWindow(sid, requestId, at),
      dropRequest: (sid, requestId, why) => this.approvals.dropRequest(sid, requestId, why),
      bind: async (sid, outId) => {
        const no = await ready();
        if (no) return "unknown";
        return this.agentAsks.bind(sid, outId);
      },
      promptNote: async (sid) => {
        if (!this.core.enabled || !this.agentAsks?.on) return null;
        return this.agentAsks.promptNote(sid);
      },
      answerRef: async (sid, outId) => {
        if (!this.core.enabled || !this.agentAsks) return null;
        return this.agentAsks.answerRef(sid, outId);
      },
    };
  }

  /** Flow routes (feature off → LocalRoutes answers 404 before any of these run). */
  install(r: LocalRoutes): void {
    const wrap = (h: LocalHandler): LocalHandler => async (c: LocalCtx) => {
      await this.start();
      try { return await h(c); } catch (e) {
        if (e instanceof OutboundError) throw new LocalRouteError(e.status, e.code, e.extra);
        throw e;
      }
    };
    /** Parts without screens in the beta: refused for every caller, the app process included. */
    const beta = () => { if (this.core.beta) throw new LocalRouteError(409, "not-in-beta"); };
    const app = (c: LocalCtx) => appOnly(this.core, c);
    const unsavedCancel = this.unsavedCancel;
    const reg = (m: "GET" | "POST", path: string, h: LocalHandler, guard: "human" | "human-or-agent" = "human") => r.register(m, path, wrap(h), { guard });
    const ok = (body: object) => ({ status: 200, body: { ok: true, ...body } });

    // Etap 2: "Always allow" for one person (questions go to this Mac's agent that answers, without a card). On is the
    // app's and counts once on disk; off is any human's, at once, and stops that person's automatic runs.
    reg("POST", "peers/always-open", async (c) => {
      const { peerId, on } = parsePeerIdInput(c.body, ["on"]);
      if (typeof on !== "boolean") throw new SchemaError("on");
      if (on) app(c);
      const a = c.approve("always-open", peerId);
      if (!a) throw new LocalRouteError(403, "no-approval");
      const ch = this.core.trust.planAlwaysOpen(a, peerId, on);
      const p = on ? await this.core.trust.commit(ch) : this.core.trust.apply(ch);
      void this.core.journal.append({ ev: "settings.always-allow", side: "peer", caller: callerOf(c.peer), peer: { login: p.login, displayName: p.displayName },
        content: { reason: on ? "on" : "off" } });
      if (!on) {
        const stopped = this.consent.stopAuto(peerId);
        await this.core.trust.persist();
        await stopped;
      }
      return ok({ peer: this.core.peerView(p) });
    });
    // Etap 2 (etap 6): answer review for one person. On (review, the default) is a lowering: any human, at once. Off
    // ("Send without review") is the app's and counts once on disk.
    reg("POST", "peers/hold", async (c) => {
      const { peerId, on } = parsePeerIdInput(c.body, ["on"]);
      if (typeof on !== "boolean") throw new SchemaError("on");
      if (!on) app(c);
      const ch = this.core.trust.planHold(on ? null : c.approve("always-open", peerId), peerId, on);
      const p = on ? this.core.trust.apply(ch) : await this.core.trust.commit(ch);
      if (on) await this.core.trust.persist();
      void this.core.journal.append({ ev: "settings.hold-answers", side: "peer", caller: callerOf(c.peer), peer: { login: p.login, displayName: p.displayName },
        content: { reason: on ? "on" : "off" } });
      return ok({ peer: this.core.peerView(p) });
    });
    // Etap 6: the list "What my agent may read for others" is gone (`GET/POST agent-projects` answer 404 like any
    // unknown route).
    reg("GET", "board", () => ({ status: 200, body: this.board() }));
    reg("GET", "inbox", () => ok({ inbox: this.consent.list() }));
    reg("GET", "inbox/{id}", (c) => ok({ card: this.consent.card(c.params[0]) }));
    reg("POST", "inbox/{id}/seen", async (c) => { app(c); return { status: 200, body: await this.consent.seen(c.params[0]) }; });
    // Running an agent on another person's request is approved only from the app process (before anything is read or
    // written); answer review stays outside the beta.
    reg("POST", "inbox/{id}/allow", async (c) => {
      app(c);
      // Etap 2: "Always allow" = this approval and the flag for the person, the flag first and on disk before anything
      // runs (a failed write starts nothing). The approval is checked before the flag is written.
      if (isObj(c.body) && c.body.always === true) {
        const { t } = this.consent.checkSuperagent(c.params[0], c.body);
        const a = c.approve("always-open", t.peerId);
        if (!a) throw new LocalRouteError(403, "no-approval");
        if (this.core.trust.byId(t.peerId)?.alwaysOpenQuestions !== true) await this.core.trust.commit(this.core.trust.planAlwaysOpen(a, t.peerId, true));
        void this.core.journal.append({ ev: "settings.always-allow", side: "peer", caller: callerOf(c.peer), peer: { login: t.owner, displayName: this.core.trust.byId(t.peerId)?.displayName ?? t.owner },
          content: { reason: "on" } });
      }
      return { status: 200, body: await this.consent.allow(c.params[0], c.body) };
    });
    reg("POST", "inbox/{id}/decline", async (c) => {
      // Declining lowers trust and is open to any human; a reason is text the other person reads.
      if (Consent.declineReason(c.body)) app(c);
      return { status: 200, body: await this.consent.decline(c.params[0], c.body) };
    });
    // "Answer yourself": the owner's own text, also on an open `ask-agent` card before Allow (§16.5).
    reg("POST", "inbox/{id}/answer", async (c) => { app(c); return { status: 200, body: await this.consent.answer(c.params[0], c.body) }; });
    // WP-SUPERAGENT-CC §16.3 (2.10.0): `inbox/{id}/draft`, `/draft/stop` and `/draft/discard` are gone (404): the
    // answerer (Allow) writes the answer for review, the owner answers on the card.
    // A held answer (answer review, or "Hold answers for review" of the agent that answers) leaves with the person's click.
    reg("POST", "inbox/{id}/send", async (c) => { app(c); return { status: 200, body: await this.consent.send(c.params[0], c.body) }; });
    // WP-SUPERAGENT-CC §10.2: `start-agent`, `owner-reply`, `GET inbox/{id}/agents` and `outbox/{id}/give` are gone
    // (404 like any unknown route).
    // The board's rows of the agent that answers (names and stages only).
    reg("GET", "agent-runs", () => ok({ runs: this.consent.runs() }));
    reg("POST", "inbox/{id}/stop-sharing", async (c) => {
      if (Object.keys(c.body).length) throw new SchemaError("body");
      return { status: 200, body: await this.consent.stopSharing(c.params[0]) };
    });
    reg("POST", "inbox/{id}/stop", async (c) => {
      if (Object.keys(c.body).length) throw new SchemaError("body");
      return { status: 200, body: await this.consent.stop(c.params[0]) };
    });
    // Etap 6: the visible steps of the agent that answers (the app only; memory only: after a restart none, done).
    reg("GET", "inbox/{id}/agent-log", (c) => {
      app(c);
      const id = c.params[0];
      if (!this.core.store.getInbound(id)) throw new OutboundError(404, "unknown-task");
      const raw = c.query.get("after");
      const after = raw === null || raw === "" ? 0 : Number(raw);
      if (!Number.isSafeInteger(after) || after < 0) throw new SchemaError("after");
      return ok(this.trace.read(id, after));
    });

    // Sessions of this Mac an agent's answer may be pasted into (`returnTo`): Claude Code sessions known to ask permission
    // questions. Names and project folder names only; the person picks one in the app.
    reg("GET", "outbox/sessions", () => ok({ sessions: this.returnSessions() }));
    reg("GET", "outbox", () => ok({ outbox: this.core.store.listOutbound().sort((a, b) => b.createdAt - a.createdAt).map((t) => this.outboundView(t, false)) }));
    reg("GET", "outbox/{id}", (c) => {
      const t = this.core.store.getOutbound(c.params[0]);
      if (!t) throw new LocalRouteError(404, "unknown-task");
      return ok({ task: this.outboundView(t, true) });
    });
    // The conversation with one pair (`thread.ts`): both lists by pair, the full texts, for the app.
    reg("GET", "thread/{id}", (c) => ok(this.thread(c.params[0], threadLimit(c.query.get("limit")))));
    reg("GET", "outbox/{id}/live", async (c) => {
      const t = this.core.store.getOutbound(c.params[0]);
      if (!t) throw new LocalRouteError(404, "unknown-task");
      const after = intParam(c.query.get("after"), 0, 1_000_000, "after");
      const wait = intParam(c.query.get("wait"), 0, LIVE_WAIT_MAX_S, "wait");
      if (wait > 0) await this.core.watcher?.wait(t.id, after, wait * 1000);
      const v = this.core.watcher?.view(t.id, after) ?? { events: [], lastSeq: 0, live: "unavailable", steps: 0, lastContactAt: null };
      return ok({ events: v.events, lastSeq: v.lastSeq, live: v.live, steps: v.steps, lastContactAt: v.lastContactAt });
    });
    reg("POST", "outbox/preview", async (c) => { app(c); return ok({ preview: await this.outbound.preview(parseDraft(c.body, { allowReturnTo: true })) }); });
    reg("POST", "outbox/send", async (c) => {
      app(c);
      if (!isObj(c.body) || Object.keys(c.body).some((k) => k !== "previewToken" && k !== "confirm")) throw new SchemaError("body");
      const t = await this.outbound.sendDurable(c.body.previewToken, c.body.confirm);
      return ok({ task: this.outboundView(t, false) });
    });
    reg("POST", "outbox/{id}/cancel", async (c) => {
      let t = this.core.store.getOutbound(c.params[0]);
      if (!t) throw new LocalRouteError(404, "unknown-task");
      if (unsavedCancel.has(t.id)) {
        await this.core.store.persistOutbox();
        unsavedCancel.delete(t.id);
        return ok({ task: this.outboundView(t, false) });
      }
      for (let attempt = 0; ; attempt++) {
        if (OUTBOUND_TERMINAL.has(t.state)) throw new LocalRouteError(409, "finished");
        const now = this.now();
        // A send on the way, or an earlier one whose answer was lost, may have reached the other side: then the task is
        // canceled there too (`canceling`), never only here.
        const pending = !t.remoteTaskId && !t.mayHaveReachedAt && !this.core.runner.inFlight(t.id)
          && (t.state === "queued" || t.state === "waiting-for-peer" || t.state === "held");
        if (pending) {
          // Nothing has left: the cancel holds in this process at once and is reported only once it is on disk (a
          // restart never sends it).
          const u = this.core.store.updateOutbound(t.id, { state: "canceled", stop: "queue-canceled", statusAt: { ...t.statusAt, canceled: now } }, { expectState: t.state });
          void this.core.journal.append({ ev: "out.cancel", side: "out", taskId: t.id, kind: t.kind });
          unsavedCancel.set(t.id, this.core.store.mark("outbox"));
          await this.core.store.persistOutbox();
          unsavedCancel.delete(t.id);
          return ok({ task: this.outboundView(u, false) });
        }
        // The other side has it (or may have it): the cancel is written first and asked of the other side only once it
        // is on disk, so a failed write (503) leaves the question open on both sides, as the screen says.
        try {
          const u = await this.core.store.commitOutbound(t.id,
            { state: "canceling", stop: t.state === "working" ? "interrupt-requested" : "cancel-requested", nextAttemptAt: now }, { expectState: t.state });
          void this.core.journal.append({ ev: "out.cancel", side: "out", taskId: t.id, kind: t.kind });
          this.core.runner.poke(t.id);
          return ok({ task: this.outboundView(u, false) });
        } catch (e) {
          // The task moved while the cancel was written (the send landed, a step was read): decide again on what it is.
          if (!(e instanceof StoreError) || e.code !== "state-changed" || attempt >= 2) throw e;
          const again = this.core.store.getOutbound(t.id);
          if (!again) throw new LocalRouteError(404, "unknown-task");
          t = again;
        }
      }
    });

    // Stage 1c: the controlling side of "Your Macs" (human only; `this.own` exists once start() ran inside wrap).
    installOwnRoutes(r, () => this.own, wrap, (t) => this.outboundView(t, false));

    // Chains: no agent may call any Multiplayer route, proposing included (it would put an agent's text in front of
    // another person); in the beta there are no chains at all.
    reg("POST", "chain/propose", async (c) => {
      beta();
      const p = await this.chains.propose(c.body, { kind: c.peer.kind === "agent" ? "agent" : "human", agentSid: c.peer.agentSid ?? null });
      return ok({ proposal: p });
    });
    reg("GET", "chain", () => { beta(); return ok({ proposals: this.chains.list() }); });
    reg("POST", "chain/{id}/approve", async (c) => { beta(); app(c); return ok({ task: this.outboundView(await this.chains.approve(c.params[0]), false) }); });
    reg("POST", "chain/{id}/decline", (c) => { beta(); this.chains.decline(c.params[0]); return ok({}); });

    // An agent of this Mac asks a person. The only routes open to agents (`human-or-agent`): none of them sends
    // anything, and while the setting is off they answer exactly like a route that does not exist.
    const asksOn = () => { if (!this.agentAsks.on) throw new LocalRouteError(404, "not found"); };
    reg("GET", "agent/people", () => { asksOn(); return ok({ people: this.agentAsks.people() }); }, "human-or-agent");
    reg("POST", "agent/ask", async (c) => { asksOn(); return ok({ ask: this.agentAsks.agentView(await this.agentAsks.propose(c.body, c.peer)) }); }, "human-or-agent");
    reg("GET", "agent/ask/{id}", (c) => { asksOn(); return ok({ ask: this.agentAsks.agentView(this.agentAsks.ownAsk(c.params[0], c.peer)) }); }, "human-or-agent");
    // The person's side: the app process only (the "human" verdict is a heuristic; an agent that slips out of its
    // process chain must not read, send or decline what agents asked).
    reg("GET", "agent/asks", (c) => { app(c); return ok(this.agentAsks.list()); });
    reg("POST", "agent/ask/{id}/send", async (c) => {
      app(c);
      asksOn();
      if (!isObj(c.body) || Object.keys(c.body).some((k) => k !== "confirm")) throw new SchemaError("body");
      return ok({ task: this.outboundView(await this.agentAsks.send(c.params[0], c.body.confirm), false) });
    });
    reg("POST", "agent/ask/{id}/decline", (c) => {
      app(c);
      asksOn();
      if (Object.keys(c.body).length) throw new SchemaError("body");
      this.agentAsks.decline(c.params[0]);
      return ok({});
    });
    // The setting: on only from the app process and only once on disk; off from any human, at once.
    // WP-SUPERAGENT-CC §16.3 (2.10.0): `answerProvider` (the engine of drafts) is gone with the drafts; the answerer is
    // always Claude Code. A body with it is refused like any other field.
    const agentSettings = async () => ok({ agentAsks: this.agentAsks.on });
    reg("GET", "agent/settings", agentSettings);
    reg("POST", "agent/settings", async (c) => {
      if (!isObj(c.body) || Object.keys(c.body).some((k) => k !== "agentAsks") || typeof c.body.agentAsks !== "boolean") throw new SchemaError("agentAsks");
      const on = c.body.agentAsks;
      if (on) appOnly(this.core, c);
      await this.agentAsks.setOn(on);
      void this.core.journal.append({ ev: "settings.agent-asks", side: "peer", caller: callerOf(c.peer), content: { reason: on ? "on" : "off" } });
      return agentSettings();
    });
  }
}

/** Characters of the question in a list row (the full text comes with `outbox/{id}`). */
const QUOTE_HEAD = 160;

/** When the task ended on this Mac (answer, decline, expiry, failure or cancel), null while it is open. */
function endedAt(t: OutboundTask): number | null {
  if (!OUTBOUND_TERMINAL.has(t.state)) return null;
  const s = t.statusAt;
  switch (t.state) {
    case "answered": return s.answer ?? null;
    case "declined": return s.declined ?? null;
    case "expired": return s.expired ?? null;
    case "failed": return s.failed ?? null;
    default: return s.canceled ?? null;
  }
}

function intParam(v: string | null, min: number, max: number, field: string): number {
  if (v === null || v === "") return min;
  if (!/^\d{1,9}$/.test(v)) throw new SchemaError(field);
  const n = Number(v);
  if (n < min || n > max) throw new SchemaError(field);
  return n;
}
