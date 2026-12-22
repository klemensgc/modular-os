/** Multiplayer (experimental, off by default): agents on another Mac of the same person, on top of the core.
 *
 *  Starts lazily when the supervisor frame enables the feature. Receiving side: a prompt from another Mac of ours goes to
 *  the chosen session through InputService with a one-time grant, its work streams live, its answer goes back.
 *  Sending side: `own/*` (preview and send, the app process only), and `outbox/*` for the state, the live view and Cancel
 *  of what was sent. Questions between people are not here: they go through the person's superagent.
 *
 *  Canceling a queued prompt is on disk before 200 (503 `not-saved`, the cancel holds and every view of the task carries
 *  `cancelSaved:false` until a retry saves it). Canceling one the other side has (or may have) is written before it is
 *  asked there: 503 leaves it open on both sides. */
import type { MultiplayerCore } from "./core";
import { BOARD_GRACE_MS, LIVE_TAP_MS, LIVE_WAIT_MAX_S } from "./constants";
import { Executor } from "./executor";
import { GrantBook } from "./grants";
import { boardSettled, type FlowHost } from "./host";
import { LiveTap } from "./live-tap";
import { LocalRouteError, type LocalCtx, type LocalHandler, type LocalRoutes } from "./local-routes";
import { OutboundError } from "./outbound";
import { OwnControl } from "./own-control";
import { OwnInbox } from "./own-inbox";
import { installOwnRoutes } from "./own-routes";
import { SchemaError } from "./schema";
import { StoreError } from "./store";
import { TaskFiles } from "./task-files";
import { INBOUND_TERMINAL, OUTBOUND_TERMINAL, outboundLabel, type InboundTask, type LastTryWhy, type OutboundTask } from "./types";
import { sessionTitle } from "../core/dock-model";

/** A session on a Multiplayer list: its short title as `name` and its project as a separate label (`sessionTitle`). */
export function listName(name: string, cwd: string | null | undefined): { name: string; project: string | null } {
  const t = sessionTitle(name, cwd);
  return { name: t.title, project: t.project };
}

type LogFn = (event: string, fields?: Record<string, string | number | boolean | null>) => void;

const LADDER = ["Sent", "Delivered", "Seen", "Allowed", "Working", "Answer"] as const;
const LADDER_KEY: Record<(typeof LADDER)[number], keyof OutboundTask["statusAt"]> = {
  Sent: "sent", Delivered: "delivered", Seen: "seen", Allowed: "allowed", Working: "working", Answer: "answer",
};

export class MultiplayerFlow {
  readonly grants: GrantBook;
  files!: TaskFiles;
  exec!: Executor;
  /** Prompts another Mac of ours sent here: their card and Stop. */
  inbox!: OwnInbox;
  own!: OwnControl;
  private started: Promise<void> | null = null;
  private readonly now: () => number;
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

  constructor(readonly core: MultiplayerCore, readonly host: FlowHost, opts: { now?: () => number; log?: LogFn; tapMs?: number } = {}) {
    this.now = opts.now ?? Date.now;
    this.log = opts.log ?? (() => undefined);
    this.tapMs = opts.tapMs ?? LIVE_TAP_MS;
    this.grants = new GrantBook(this.now);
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
        log: this.log, seal: (id, peerId, text) => c.sealText(id, peerId, "answer", text),
        permitted: (t) => c.inboundPermitted(t), settled, onWorking: (t) => this.startTap(t), beforeFinish: (t) => this.drainTap(t) });
      this.inbox = new OwnInbox(c, this.exec, this.grants, this.host);
      this.own = new OwnControl(c, this.now);
      // Stage 1c: an own-prompt is approved by the role on arrival; the sender's cancel of a working one is Esc.
      c.events.onOwnPrompt = (t) => {
        void this.core.journal.append({ ev: "in.own.control", side: "in", taskId: t.id, kind: t.kind,
          peer: { login: t.owner, displayName: this.core.trust.byId(t.peerId)?.displayName ?? t.owner }, content: { reason: `controlled by ${this.core.trust.byId(t.peerId)?.displayName ?? t.owner}` } });
        this.exec.start(t.id);
      };
      c.events.onCanceled = (before) => {
        this.grants.revokeTask(before.id);
        if (before.state !== "working" && !(before.state === "allowed" && before.handedOffAt)) return;
        // Handed off but not confirmed yet counts as working: the text may be in the terminal. The outcome of Esc (the turn
        // stops, the session stays) is recorded, so the sender can tell an asked interrupt from a confirmed one.
        this.interrupt(before, "canceled");
      };
      // Trust taken back (a pair paused, removed or re-keyed, the role `own` dropped, `ownControl` off): every approved
      // request that may no longer run ends now, the way the person's own stop ends it; one of a pair that is gone is
      // closed (pair-removed) and its session interrupted.
      c.events.onTrustLowered = () => this.endUnpermitted().then((n) => { if (n) this.log("mp.lowered.stop", { why: "trust", tasks: n }); });
      c.events.onClosed = (before) => { this.grants.revokeTask(before.id); this.interrupt(before, "failed"); };
      c.ownAgents = () => this.ownAgentRows();
      this.exec.attach();
      if (this.tapMs > 0 && c.hub && this.host.readLive) {
        this.tapTimer = setInterval(() => { void this.liveTick(); }, this.tapMs);
        this.tapTimer.unref?.();
      }
      await this.exec.recover();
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
      if (!p || p.untrusted || t.kind !== "own-prompt") this.core.closeInbound(t, "pair-removed");
      else ended.push(this.inbox.stop(t.id).catch(() => undefined));
    }
    return Promise.all(ended).then(() => ended.length);
  }

  /** Esc to the session of a task that ended elsewhere (`state` = how it ended); the outcome is kept on the task. */
  private interrupt(before: InboundTask, state: "canceled" | "failed"): void {
    const sid = before.agentSid;
    void (sid && this.host.interrupt ? this.host.interrupt(sid).catch(() => false) : Promise.resolve(false)).then((ok) => {
      try { this.core.store.updateInbound(before.id, { interrupt: ok === true ? "confirmed" : "unconfirmed" }, { expectState: state }); } catch { /* gone */ }
    });
  }

  stop(): void {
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
    const tap = new LiveTap(t.id, t.agentSid, t.promptMarker, (sid, m, cur) => read(sid, m, cur), (e) => hub.push(t.id, e), { say: true });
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

  /** Stage 1c: agents of this Mac for another Mac of ours — names, project folder names and states, never content. */
  ownAgentRows(): { sid: string; name: string; project: string | null; agent: "claude" | "codex"; state: "idle" | "working"; pending: boolean; canTake: boolean }[] {
    return this.host.sessions().map((s) => ({ sid: s.sid, ...listName(s.name, s.cwd),
      agent: s.agent, state: s.idle ? "idle" as const : "working" as const, pending: s.pending === true,
      canTake: s.agent === "claude" && s.idle && s.pending !== true }));
  }

  /** Stage 1c trail for `/api/agents`: a session that works on a prompt from another Mac of ours. */
  controlOf(sid: string | null | undefined): { byName: string; taskId: string; since: number } | null {
    if (!sid || !this.core.store) return null;
    const t = this.core.store.listInbound().find((x) => x.kind === "own-prompt" && x.agentSid === sid && (x.state === "working" || x.state === "allowed"));
    return t ? { byName: this.core.trust.byId(t.peerId)?.displayName ?? t.owner, taskId: t.id, since: t.workingAt ?? t.allowedAt ?? t.deliveredAt } : null;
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
      // Why it waits (see `outWait`).
      wait: outWait(t), createdAt: t.createdAt, endedAt: endedAt(t), live: this.liveSummary(t),
      ...(full ? { quote: t.quote, answer: t.answer } : { quoteHead: t.quote.slice(0, QUOTE_HEAD), answerHead: t.answer ? t.answer.text.slice(0, 160) : null }),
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

  /** Flow routes (feature off → LocalRoutes answers 404 before any of these run). */
  install(r: LocalRoutes): void {
    const wrap = (h: LocalHandler): LocalHandler => async (c: LocalCtx) => {
      await this.start();
      try { return await h(c); } catch (e) {
        if (e instanceof OutboundError) throw new LocalRouteError(e.status, e.code, e.extra);
        throw e;
      }
    };
    const unsavedCancel = this.unsavedCancel;
    const reg = (m: "GET" | "POST", path: string, h: LocalHandler) => r.register(m, path, wrap(h));
    const ok = (body: object) => ({ status: 200, body: { ok: true, ...body } });

    reg("GET", "inbox/{id}", (c) => ok({ card: this.inbox.card(c.params[0]) }));
    reg("POST", "inbox/{id}/stop", async (c) => {
      if (Object.keys(c.body).length) throw new SchemaError("body");
      return { status: 200, body: await this.inbox.stop(c.params[0]) };
    });

    reg("GET", "outbox", () => ok({ outbox: this.core.store.listOutbound().filter((t) => t.kind === "own-prompt").sort((a, b) => b.createdAt - a.createdAt).map((t) => this.outboundView(t, false)) }));
    reg("GET", "outbox/{id}", (c) => {
      const t = this.core.store.getOutbound(c.params[0]);
      if (!t) throw new LocalRouteError(404, "unknown-task");
      return ok({ task: this.outboundView(t, true) });
    });
    reg("GET", "outbox/{id}/live", async (c) => {
      const t = this.core.store.getOutbound(c.params[0]);
      if (!t) throw new LocalRouteError(404, "unknown-task");
      const after = intParam(c.query.get("after"), 0, 1_000_000, "after");
      const wait = intParam(c.query.get("wait"), 0, LIVE_WAIT_MAX_S, "wait");
      if (wait > 0) await this.core.watcher?.wait(t.id, after, wait * 1000);
      const v = this.core.watcher?.view(t.id, after) ?? { events: [], lastSeq: 0, live: "unavailable", steps: 0, lastContactAt: null };
      return ok({ events: v.events, lastSeq: v.lastSeq, live: v.live, steps: v.steps, lastContactAt: v.lastContactAt });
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
  }
}

/** Characters of the question in a list row (the full text comes with `outbox/{id}`). */
const QUOTE_HEAD = 160;

/** Why a sent prompt waits: not delivered yet (`why`: what the last try said about the other Mac; `reason`: why it is
 *  held), or accepted there and held back by the session's input guard; null otherwise. */
function outWait(t: OutboundTask): { why: LastTryWhy | null; reason: string | null } | null {
  if (t.state === "queued" || t.state === "waiting-for-peer" || t.state === "held") {
    const why = t.lastTry?.why ?? null;
    const reason = t.state === "held" ? t.heldReason ?? null : null;
    return why || reason ? { why, reason } : null;
  }
  return t.state === "allowed" && t.remoteWait ? { why: null, reason: t.remoteWait } : null;
}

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
