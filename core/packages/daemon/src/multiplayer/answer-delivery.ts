/** Multiplayer, sender side: what happens to an answer that came back (WP-SUPERAGENT-CC §4.5, 2.10).
 *
 *  The text of an answer is never pasted into any session, and the service types nothing into a terminal on its own:
 *  an answer is a card in People (`card-only`). It reaches a session only one way, and only on that session's own
 *  initiative: the command `modularos ask --wait` of the session that asked (AgentAsks.returnAnswer, a safe permission
 *  mode only, §4.4), which marks the task `delivered-to-agent` / `returned` itself. No InputService call is made here
 *  (the caller `peer-answer` is gone). The full answer stays in the outbox and in the journal.
 *
 *  An older build may have left an attempt on disk (`deliveryTryAt`): the answer stays a card and says it may also be
 *  in that session (`unsure`), as before. */
import { StoreError, type MultiplayerStore } from "./store";
import type { MpJournal } from "./journal";
import type { DeliveryNote, OutboundTask } from "./types";

export interface AnswerDeliveryDeps {
  store: MultiplayerStore;
  journal: MpJournal;
  now: () => number;
}

export class AnswerDelivery {
  constructor(private readonly d: AnswerDeliveryDeps) {}

  /** Nothing runs in the background any more (tests still ask). */
  get busy(): boolean { return false; }

  /** Outbound update hook: an answered task with a pending delivery becomes a card at once. */
  consider(t: OutboundTask): void {
    if (t.state !== "answered" || t.delivery !== "pending") return;
    this.settle(t.id, t.deliveryTryAt ? "unsure" : "refused");
  }

  private settle(id: string, note: DeliveryNote): void {
    try {
      const u = this.d.store.updateOutbound(id, { delivery: "card-only", deliveryNote: note, deliveryTryAt: null });
      void this.d.journal.append({ ev: "out.delivery", side: "out", taskId: id, kind: u.kind, content: { reason: `card-only ${note}` } });
    } catch (e) { if (!(e instanceof StoreError)) throw e; }
  }
}
