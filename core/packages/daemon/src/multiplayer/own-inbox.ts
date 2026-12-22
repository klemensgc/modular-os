/** Multiplayer, recipient side: what the person sees about a prompt another Mac of theirs sent here, and its Stop.
 *
 *  There is no approval card: the role `own` accepts the prompt when it arrives. A stop holds at once (the turn is
 *  interrupted) and the other Mac reads it only once it is on disk; "Stopped by <name>" is said only when the end is
 *  confirmed, "Stop not confirmed" otherwise. */
import { DECLINE_TEXT_MAX, ESC_CONFIRM_MS, STOP_UNCONFIRMED_TEXT } from "./constants";
import type { MultiplayerCore } from "./core";
import type { Executor } from "./executor";
import type { GrantBook } from "./grants";
import type { FlowHost } from "./host";
import { maskForPeer } from "./mask";
import { OutboundError } from "./outbound";
import { keyWords } from "./signer";
import { INBOUND_TERMINAL, inboundWait, type InboundTask } from "./types";

export class OwnInbox {
  constructor(private readonly core: MultiplayerCore, private readonly exec: Executor, private readonly grants: GrantBook,
    private readonly host: FlowHost) {}

  private get(id: string): InboundTask {
    const t = this.core.store.getInbound(id);
    if (!t || t.kind !== "own-prompt") throw new OutboundError(404, "unknown-task");
    return this.core.handler.expireIfDue(t);
  }

  card(id: string): object {
    const t = this.get(id);
    const p = this.core.trust.byId(t.peerId);
    return {
      id: t.id, peerId: t.peerId, from: { displayName: p?.displayName ?? t.owner, login: t.owner, verified: true, keyWords: p?.key ? keyWords(p.key) : null },
      kind: t.kind, state: t.state, reason: t.reason, quote: maskForPeer(t.quote).text, live: t.live ?? "off", agentSid: t.agentSid,
      // Accepted, not typed yet: the input guard of the session that holds it back, and since when.
      wait: inboundWait(t), stop: this.stopOf(t), answer: t.answer, deliveredAt: t.deliveredAt, declineText: t.declineText,
      decidedAt: t.state === "answered" ? t.answeredAt ?? t.updatedAt : INBOUND_TERMINAL.has(t.state) ? t.updatedAt : null,
      // A stop held in this process but not on disk: a restart brings the task back, so no screen may call it saved.
      ...(this.core.unsavedInbound(t.id) ? { declineSaved: false } : {}),
    };
  }

  /** What a stop achieved. One asked before a restart and never finished reads failed. */
  private stopOf(t: InboundTask): "requested" | "confirmed" | "failed" | null {
    if (t.interrupt === "confirmed") return "confirmed";
    if (t.interrupt === "unconfirmed") return "failed";
    if (t.interrupt !== "requested") return null;
    return t.state === "declined" && !this.stopping.has(t.id) ? "failed" : "requested";
  }

  /** Stops in flight, by task: a second click gets the same outcome. */
  private readonly stopping = new Map<string, Promise<object>>();

  /** "Stop", from acceptance on: the prompt ends at once (nothing it produces is taken) and the session's turn gets Esc
   *  when the prompt may have reached it. Reported only once on disk (503 `not-saved` otherwise; a retry only saves);
   *  until then the other Mac keeps reading the task as it is on disk (`core.unsavedInbound`). The answer says whether
   *  the prompt may have reached the agent (`reached`). */
  stop(id: string): Promise<object> {
    const inFlight = this.stopping.get(id);
    if (inFlight) return inFlight;
    const p = this.stopNow(id).finally(() => this.stopping.delete(id));
    this.stopping.set(id, p);
    return p;
  }

  private async stopNow(id: string): Promise<object> {
    const t = this.get(id);
    if (t.state === "declined" && (t.reason === "stopped" || t.reason === "stop-unconfirmed") && this.core.heldInbound.has(t.id)) {
      await this.core.store.persistInbox();
      this.core.heldInbound.delete(t.id);
      return { ok: true, state: t.state, interrupted: null };
    }
    if (t.state !== "working" && t.state !== "allowed") throw new OutboundError(409, "state-changed");
    const pendingSeal = await this.core.sealText(t.id, t.peerId, "decline", STOP_UNCONFIRMED_TEXT);
    // Read again after the await: the copy held is the one on disk now.
    const before = this.get(id);
    if (before.state !== "working" && before.state !== "allowed") throw new OutboundError(409, "state-changed");
    this.core.holdInbound(before);
    let u = this.core.store.updateInbound(t.id, { state: "declined", reason: "stop-unconfirmed", declineText: STOP_UNCONFIRMED_TEXT,
      ...(pendingSeal ? { declineSeal: pendingSeal } : {}), interrupt: "requested" }, { expectState: before.state });
    this.grants.revokeTask(t.id);
    // An accepted prompt not typed in yet is never typed in (the hand-off reads the state before every try): no Esc.
    const reached = await this.exec.handedOff(t.id);
    const interrupted = !reached || (!!t.agentSid && !!this.host.interrupt && await this.escStopped(t.agentSid));
    const text = interrupted ? `Stopped by ${this.core.displayName}`.slice(0, DECLINE_TEXT_MAX) : STOP_UNCONFIRMED_TEXT;
    const seal = interrupted ? await this.core.sealText(t.id, t.peerId, "decline", text) : null;
    u = this.core.store.updateInbound(t.id, interrupted
      ? { reason: "stopped", declineText: text, ...(seal ? { declineSeal: seal } : {}), interrupt: "confirmed" }
      : { interrupt: "unconfirmed" }, { expectState: "declined" });
    void this.core.journal.append({ ev: "in.stopped", side: "in", taskId: t.id, kind: t.kind,
      peer: { login: t.owner, displayName: this.core.trust.byId(t.peerId)?.displayName ?? t.owner }, content: { reason: text } });
    await this.core.store.persistInbox();
    this.core.heldInbound.delete(t.id);
    return { ok: true, state: u.state, interrupted, reached };
  }

  /** How long a session's return to its prompt is awaited after Esc (tests shorten it). */
  escConfirmMs = ESC_CONFIRM_MS;

  /** Esc to the session, confirmed: the host took Esc for its terminal AND the session is back at its prompt (idle)
   *  within `escConfirmMs`. Esc refused or failing, a session that is gone or still busy: not confirmed. */
  private async escStopped(sid: string): Promise<boolean> {
    let sent: boolean;
    try { sent = await this.host.interrupt!(sid); } catch { return false; }
    if (sent !== true) return false;
    const end = Date.now() + this.escConfirmMs;
    for (;;) {
      const s = this.host.sessions().find((x) => x.sid === sid);
      if (!s) return false;
      if (s.idle === true) return true;
      if (Date.now() >= end) return false;
      await new Promise<void>((r) => { const x = setTimeout(r, 50); x.unref?.(); });
    }
  }
}
