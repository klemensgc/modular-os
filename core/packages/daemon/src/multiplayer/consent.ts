/** Multiplayer, recipient side: the approval card and the person's decisions (A8).
 *
 *  The person approves a request ONCE; the approval is bound to the content hash they saw (another hash → 409
 *  `content-changed`) and to the 24-hour decision window (later → 409 `expired`). ask-person: nothing runs, the person
 *  types the answer (with `alwaysOpenQuestions` the card opens straight in `answering`). ask-agent and
 *  review-attachment: the person picks the session; the executor hands it one prompt. With `reviewAnswers` the agent's
 *  answer waits for the person's `send`.
 *
 *  What the other person will read (an answer, a decline reason) is masked; a strong secret blocks it, and a masked
 *  answer is sent only after the person read the masked text again (`confirm`, 409 `reconfirm-required` with that text
 *  otherwise). It is sealed (sealed cores) and written before the other side can read it: a failed write answers 503
 *  `not-saved` and changes nothing. A decline without a reason is written the same way (nothing runs for a question,
 *  so holding it before the write gains nothing). A stop holds at once (the turn is interrupted) and the other side
 *  reads it only once it is on disk; until then the card carries `declineSaved:false`.
 *
 *  WP-SUPERAGENT-CC (2.10): a request of a person to this Mac's agent (`ask-agent`) has one executor, the agent that
 *  answers (`superagent-exec.ts`): "Let my agent answer" / "Always for <name>" (`allow {executor:{kind:"superagent"}}`);
 *  any other executor is refused (`executor-retired`), nothing of another person is typed into a session. Its answer
 *  waits in `answer-ready`: stage `review` (Send / Edit / Don't send) or `needs-owner` (the agent did not know: only
 *  "Answer yourself", `inbox/{id}/answer`; `send` answers 409 `needs-text`). A plain message (`ask-person`) has no
 *  approval card and no answerer. */
import { createHash } from "node:crypto";
import { ANSWER_MAX, ATTACHMENT_PREVIEW_MAX, CODEX_MINUTES, DECLINE_TEXT_MAX, ESC_CONFIRM_MS, OWN_TEXT_MAX, PLAN_NOTE,
  STOP_UNCONFIRMED_TEXT } from "./constants";
import { projectName, projectReal, type CodexRunner } from "./codex-exec";
import type { MultiplayerCore } from "./core";
import type { Executor } from "./executor";
import type { GrantBook } from "./grants";
import type { FlowHost } from "./host";
import { maskForPeer } from "./mask";
import { confirmHashOf, OutboundError } from "./outbound";
import { canonicalHash } from "./request-handler";
import { agentRequestScope, computeScope, executorScope, superagentScope } from "./scope";
import { localDay } from "./superagent-context";
import { nowOf, type AgentTrace } from "./agent-trace";
import type { SuperagentRunner } from "./superagent-exec";
import { isObj, safeText, SchemaError } from "./schema";
import { keyWords } from "./signer";
import { INBOUND_TERMINAL, inboundWait, type AnswerSource, type InboundTask } from "./types";
import type { FlowSession } from "./host";
import { sessionTitle } from "../core/dock-model";

/** A project offered for a new Codex task on one card: an id valid for that card only, its real path, its folder name,
 *  the path as the person reads it (home as `~`) and the name the card uses for it (`label`: the folder name, or, when
 *  two projects share it, the end of the shown path that tells them apart). */
interface CardProject { id: string; real: string; name: string; path: string; label: string }

/** WP-SUPERAGENT-CC §10.2: where the agent that answers is with a request, as the card and the board say it. */
export type SuperagentStage = "queued" | "working" | "review" | "needs-owner" | "sent" | "failed";

const PROJECT_ID_RE = /^prj_[A-Za-z0-9_-]{22}$/;

/** A real path as the person reads it: the home folder as `~` (the full home path is never shown). */
export function shownPath(real: string, home: string): string {
  if (home !== "/" && real.startsWith(`${home}/`)) return `~${real.slice(home.length)}`;
  return real;
}

/** The name each project goes by on the card: its folder name when no other project has it, otherwise the shortest
 *  end of its shown path that no other project of that name ends with (`work/api`, `side/api`). */
export function projectLabels<T extends { name: string; path: string; label: string }>(ps: T[]): T[] {
  return ps.map((p) => {
    const same = ps.filter((x) => x !== p && x.name === p.name);
    if (same.length === 0) return { ...p, label: p.name };
    const parts = p.path.split("/");
    const tail = (path: string, k: number) => path.split("/").slice(-k).join("/");
    for (let k = 2; k < parts.length; k++) {
      const end = tail(p.path, k);
      if (same.every((x) => tail(x.path, k) !== end)) return { ...p, label: end };
    }
    return { ...p, label: p.path };
  });
}

/** When the request ended at the recipient: the answer's time, otherwise the last change of an ended request. */
const decidedAt = (t: InboundTask): number | null =>
  t.state === "answered" ? (t.answeredAt ?? t.updatedAt) : INBOUND_TERMINAL.has(t.state) ? t.updatedAt : null;

/** The live view line of the card: "<name> will watch your agent work on this, live." */
export const liveViewText = (name: string): string => `${name} will watch your agent work on this, live.`;

const HASH_RE = /^[A-Za-z0-9_-]{43}$/;
const SID_RE = /^[A-Za-z0-9_-]{8,128}$/;

export class Consent {
  constructor(private readonly core: MultiplayerCore, private readonly exec: Executor, private readonly grants: GrantBook,
    private readonly host: FlowHost, private readonly now: () => number, private readonly codex: CodexRunner | null = null) {}


  /** Etap 2: the agent that answers other people (set by the flow; null = none on this host). */
  superagent: SuperagentRunner | null = null;

  /** Etap 6: the visible steps of the agent's runs (set by the flow; null = none). */
  trace: AgentTrace | null = null;

  /** Etap 6: the read scope of the agent that answers (`ReadScope`): empty = nothing to read, no Allow. */
  scope: { emptyNow(): boolean; folders(): Promise<string[]> } | null = null;

  /** The answers to this pair wait for the person here's Send (etap 6: the default; off = "Send without review"; an
   *  old `reviewAnswers: true` adds review for everyone, see `MultiplayerFlow.review`). */
  review(peerId: string): boolean {
    return this.core.store.config().reviewAnswers === true || this.core.trust.byId(peerId)?.holdAnswers !== false;
  }

  private get(id: string): InboundTask {
    const t = this.core.store.getInbound(id);
    if (!t) throw new OutboundError(404, "unknown-task");
    return this.core.handler.expireIfDue(t);
  }

  /** A decision about a request of a pair that is gone is refused (its requests are closed with the pair). */
  private paired(t: InboundTask): void {
    if (!this.core.trust.byId(t.peerId)) throw new OutboundError(409, "not-paired");
  }

  private fromOf(t: InboundTask): { displayName: string; login: string; verified: true; keyWords: string | null } {
    const p = this.core.trust.byId(t.peerId);
    return { displayName: p?.displayName ?? t.owner, login: t.owner, verified: true, keyWords: p?.key ? keyWords(p.key) : null };
  }

  /** Live view is offered for requests that run an agent (stage 1b, when the node has a hub). */
  liveView(t: InboundTask): { offered: true; text: string } | null {
    // The beta has no live view between people: the card never offers it.
    if (t.kind === "ask-person" || !this.core.hub || this.core.beta) return null;
    return { offered: true, text: liveViewText(this.fromOf(t).displayName) };
  }

  /** What the person approves: the request content AND the live view line. The API field stays `contentHash`. */
  consentHash(t: InboundTask): string {
    return canonicalHash({ content: t.contentHash, liveView: this.liveView(t) });
  }

  summary(t: InboundTask): object {
    const from = this.fromOf(t);
    return { id: t.id, peerId: t.peerId, from: { displayName: from.displayName, login: from.login }, kind: t.kind, state: t.state,
      remainingMs: t.state === "received" || t.state === "answering" ? Math.max(0, t.decideBy - this.now()) : 0,
      quoteHead: maskForPeer(t.quote.slice(0, 160)).text, deliveredAt: t.deliveredAt, seenAt: t.seenAt, wait: inboundWait(t), ...this.unsavedMark(t),
      // §10.2: the person here must act while the agent's answer waits (stage `review` or `needs-owner`).
      ...(t.state === "answer-ready" && t.executor?.kind === "superagent" ? { ownerActionNeeded: true } : {}),
      ...noteOf(t) };
  }

  /** A stop held in this process but not on disk: a restart brings the task back, so no screen may call it saved. */
  private unsavedMark(t: InboundTask): { declineSaved?: false } {
    return this.core.unsavedInbound(t.id) ? { declineSaved: false } : {};
  }

  list(): object[] {
    return this.core.store.listInbound().map((t) => this.core.handler.expireIfDue(t)).sort((a, b) => b.deliveredAt - a.deliveredAt).map((t) => this.summary(t));
  }

  card(id: string): object {
    const t = this.get(id);
    const from = this.fromOf(t);
    const att = t.attachment ? (() => {
      const m = maskForPeer(t.attachment.text.slice(0, ATTACHMENT_PREVIEW_MAX));
      return { name: t.attachment.filename, mediaType: t.attachment.mediaType, bytes: t.attachment.bytes, sha256: t.attachment.sha256, preview: m.text,
        previewTruncated: t.attachment.text.length > ATTACHMENT_PREVIEW_MAX, masked: m.hits };
    })() : null;
    const parent = t.parentLogin ? this.core.trust.byLogin(t.parentLogin) : null;
    const ex = t.executor ?? null;
    return {
      id: t.id, peerId: t.peerId, from, kind: t.kind,
      scope: this.core.beta && t.kind === "ask-agent" ? this.chosenScope(t) ?? agentRequestScope(from.displayName, this.review(t.peerId))
        : computeScope(t, { reviewAnswers: this.review(t.peerId), fromName: from.displayName, liveView: this.liveView(t)?.text ?? null }),
      liveView: this.liveView(t), live: t.live ?? "off",
      quote: maskForPeer(t.quote).text, attachment: att, plan: t.kind === "ask-person" ? null : PLAN_NOTE,
      // Who answers, as chosen (the names the card showed: a folder name, or the end of the shown path when two projects
      // share a name; never the home folder), and what a stop achieved: requested, confirmed, failed.
      executor: ex?.kind === "codex-task" ? { kind: ex.kind, project: ex.projectName, mode: ex.mode, session: null }
        : ex?.kind === "claude-session" ? { kind: ex.kind, project: null, mode: null, session: this.sessionName(t.agentSid) }
        : ex?.kind === "superagent" ? { kind: ex.kind, project: null, mode: null, session: null } : null,
      // Etap 2: the agent that answers (offer before the decision, its stage, proposal and question after it).
      superagent: this.superagentView(t),
      // Etap 6: where the draft answer came from (labels only); null = not named or no draft.
      source: this.sourceOf(t),
      stop: this.stopOf(t),
      remainingMs: t.state === "received" || t.state === "answering" ? Math.max(0, t.decideBy - this.now()) : 0,
      state: t.state, reason: t.reason, contentHash: this.consentHash(t), agentSid: t.agentSid,
      // Approved, not typed yet: the input guard of the session that holds it back, and since when.
      wait: inboundWait(t),
      chain: t.depth > 0 ? { depth: t.depth, parentFrom: parent?.displayName ?? t.parentLogin } : null,
      answer: t.answer ? { ...t.answer, viaAgent: t.answer.viaAgent === true } : null, seenAt: t.seenAt, deliveredAt: t.deliveredAt, answerReadAt: t.answerReadAt ?? null,
      // An answer the other side will never get: withheld after the pair's key was replaced, or read from disk without
      // its seal (the other side reads the task as declined or failed).
      withheld: t.withheld ?? (t.state === "answered" && t.answer && !this.core.answerShareable(t) ? "unsealed" : null),
      // What this person wrote when declining, and when the request ended here (the card reads the same after a restart).
      declineText: t.declineText, decidedAt: decidedAt(t), ...this.unsavedMark(t),
      // The sender's marker (`update` = a request to update modularOS); absent = none.
      ...noteOf(t),
    };
  }

  /** What a stop achieved: requested, confirmed, failed. A stop of this person asked before a restart and never
   *  finished reads failed (nothing here confirms it any more). */
  private stopOf(t: InboundTask): "requested" | "confirmed" | "failed" | null {
    if (t.interrupt === "confirmed") return "confirmed";
    if (t.interrupt === "unconfirmed") return "failed";
    if (t.interrupt !== "requested") return null;
    return t.state === "declined" && !this.stopping.has(t.id) ? "failed" : "requested";
  }

  /** The other side reads "Seen" only once it is on disk (PersistError otherwise: 503, nothing marked). */
  async seen(id: string): Promise<object> {
    const t = this.get(id);
    if (t.seenAt || INBOUND_TERMINAL.has(t.state)) return { ok: true, seenAt: t.seenAt };
    const u = await this.core.store.commitInbound(t.id, { seenAt: this.now() });
    void this.core.journal.append({ ev: "in.seen", side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.fromOf(t).displayName } });
    return { ok: true, seenAt: u.seenAt };
  }

  private checkOpen(t: InboundTask, body: Record<string, unknown>): void {
    if (t.state === "expired") throw new OutboundError(409, "expired");
    if (t.state !== "received" && t.state !== "answering") throw new OutboundError(409, "state-changed");
    if (typeof body.contentHash !== "string" || !HASH_RE.test(body.contentHash)) throw new SchemaError("contentHash");
    if (body.contentHash !== this.consentHash(t)) throw new OutboundError(409, "content-changed");
  }

  /** The session's short title (`sessionTitle`): the card's executor line names it without the project in front. */
  private sessionName(sid: string | null): string | null {
    const s = sid ? this.host.sessions().find((x) => x.sid === sid) : undefined;
    return s ? sessionTitle(s.name, s.cwd).title : null;
  }

  /** Scope lines of the executor chosen at approval (null before a choice). */
  private chosenScope(t: InboundTask): string[] | null {
    const ex = t.executor;
    const fromName = this.fromOf(t).displayName;
    const hold = this.review(t.peerId);
    if (ex?.kind === "codex-task") return executorScope({ kind: "codex-task", project: ex.projectName, mode: ex.mode, minutes: CODEX_MINUTES }, fromName, hold);
    if (ex?.kind === "claude-session") {
      const s = this.host.sessions().find((x) => x.sid === t.agentSid);
      // The lines as approved: an approval recorded without the permission state says nothing is known about it.
      return executorScope({ kind: "claude-session", session: s ? sessionTitle(s.name, s.cwd).title : "the session", project: s?.cwd ? projectName(s.cwd) : null,
        permissions: ex.permissions ?? "unknown" }, fromName, hold);
    }
    return null;
  }

  /** Etap 6: the card's source of a draft answer (`answer-ready` / `answered` only): as the agent named it, or the
   *  session or Codex task that answered. */
  sourceOf(t: InboundTask): AnswerSource | null {
    if (t.state !== "answer-ready" && t.state !== "answered") return null;
    if (t.source !== undefined) return t.source ?? null;
    const ex = t.executor;
    if (ex?.kind === "codex-task") return { kind: "session", project: ex.projectName, session: null, at: t.answeredAt ?? t.updatedAt };
    if ((ex?.kind === "claude-session" || !ex) && t.agentSid) {
      const s = this.host.sessions().find((x) => x.sid === t.agentSid);
      if (!s) return null;
      const named = sessionTitle(s.name, s.cwd);
      return { kind: "session", project: s.cwd ? projectName(s.cwd) : named.project, session: named.title, at: t.answeredAt ?? t.updatedAt };
    }
    return null;
  }

  // ── Etap 2: the agent that answers other people (Superagent) ──

  /** The request may go to the agent that answers: a request of a person to this Mac's agent (WP-SUPERAGENT-CC §6.1;
   *  a plain message `ask-person` never does), never a request to update modularOS, no chain, no file. */
  static superagentKind(t: InboundTask): boolean {
    return t.kind === "ask-agent" && t.note !== "update" && t.depth === 0 && !t.attachment;
  }

  /** Why the agent cannot take a request now (null = it can): requests to agents are off here (`agentRequests`), no
   *  local agent (`no-claude`, retained for previous clients), or nothing to read: no open session, board project or recent
   *  folder (`ReadScope.emptyNow`). No list of projects any more (`no-projects` is gone). */
  superagentBar(): "not-in-beta" | "no-claude" | "no-scope" | null {
    if (!this.superagent) return "no-claude";
    if (this.core.beta && !this.core.agentRequests) return "not-in-beta";
    if (this.superagent.lastAvailable === false) return "no-claude";
    if (this.scope?.emptyNow() === true) return "no-scope";
    return null;
  }

  /** The scope and the hash of approving the agent for this request: the content, the executor and the lines (they
   *  do not name folders, so a session opened meanwhile does not change the hash). */
  private superagentPick(t: InboundTask): { scope: string[]; contentHash: string } {
    const scope = superagentScope({ hold: this.review(t.peerId) }, this.fromOf(t).displayName);
    return { scope, contentHash: canonicalHash({ content: t.contentHash, executor: { kind: "superagent" }, scope }) };
  }

  /** §10.2: where the agent is with this request (null before the decision and after a decline). */
  superagentStage(t: InboundTask): SuperagentStage | null {
    if (t.executor?.kind !== "superagent") return null;
    if (t.state === "allowed") return t.agentStage?.stage === "working" ? "working" : t.agentStage?.stage === "queued" ? "queued" : null;
    if (t.state === "answer-ready") return t.knows === false ? "needs-owner" : "review";
    if (t.state === "answered") return "sent";
    if (t.state === "failed") return "failed";
    return null;
  }

  /** The card's label of a source (labels only, never a path): `api · 13.12`, a folder's label, `your notes`. */
  private sourceLabel(src: AnswerSource | null): { kind: AnswerSource["kind"]; label: string } | null {
    if (!src) return null;
    if (src.kind === "past-session") {
      const day = src.at ? localDay(src.at).slice(5).split("-").reverse().join(".") : null;
      return { kind: src.kind, label: [src.project, day].filter((x) => !!x).join(" · ") || "a past session" };
    }
    if (src.kind === "notes") return { kind: src.kind, label: "your notes" };
    if (src.kind === "files") return { kind: src.kind, label: src.project === "git" ? "git log" : src.project ?? "files" };
    return { kind: src.kind, label: src.session ?? src.project ?? "a session" };
  }

  /** WP-SUPERAGENT-CC §10.2: what the card says about the agent that answers (null = not for this request). One shape
   *  before and after the decision: `available`/`why`/`scope`/`contentHash` offer it on an open card; `auto`/`stage`/
   *  `since`/`steps`/`answer` say where it is once approved (`answer` only at `review` and `needs-owner`). */
  private superagentView(t: InboundTask): object | null {
    if (!Consent.superagentKind(t)) return null;
    const ex = t.executor?.kind === "superagent" ? t.executor : null;
    const open = t.state === "received" || t.state === "answering";
    if (!open && !ex) return null;
    const bar = open ? this.superagentBar() : null;
    const pick = open && bar === null ? this.superagentPick(t) : null;
    const stage = open ? null : this.superagentStage(t);
    const since = stage === "queued" || stage === "working" ? t.agentStage?.since ?? null
      : stage === "sent" ? t.answeredAt ?? t.updatedAt : stage ? t.updatedAt : null;
    const answer = (stage === "review" || stage === "needs-owner") && t.answer
      ? { text: t.answer.text, knows: stage === "review", source: this.sourceLabel(t.source ?? null) } : null;
    return { available: open ? bar === null : true, why: bar, scope: pick?.scope ?? null, contentHash: pick?.contentHash ?? null,
      alwaysAllow: this.core.trust.byId(t.peerId)?.alwaysOpenQuestions === true, auto: ex ? ex.auto : null,
      holdAnswers: this.review(t.peerId), stage, since, steps: this.trace?.read(t.id, 0).lines.length ?? 0, answer };
  }

  /** Checks of an approval for the agent that answers (nothing is written; `allow` repeats them right before writing). */
  checkSuperagent(id: string, body: Record<string, unknown>): { t: InboundTask } {
    if (!this.accepting()) throw new OutboundError(409, "not-accepting");
    if (Object.keys(body).some((k) => k !== "contentHash" && k !== "executor" && k !== "always")) throw new SchemaError("body");
    if (body.always !== undefined && body.always !== true) throw new SchemaError("always");
    if (typeof body.contentHash !== "string" || !HASH_RE.test(body.contentHash)) throw new SchemaError("contentHash");
    const ex = body.executor;
    if (!isObj(ex) || ex.kind !== "superagent" || Object.keys(ex).some((k) => k !== "kind")) throw new SchemaError("executor");
    const t = this.get(id);
    this.paired(t);
    if (!Consent.superagentKind(t)) throw new OutboundError(409, "not-for-agent");
    if (t.state === "expired") throw new OutboundError(409, "expired");
    if (t.state !== "received" && t.state !== "answering") throw new OutboundError(409, "state-changed");
    const bar = this.superagentBar();
    if (bar) throw new OutboundError(409, bar);
    if (body.contentHash !== this.superagentPick(t).contentHash) throw new OutboundError(409, "content-changed");
    return { t };
  }

  /** Approves the agent for one request (`auto`: by "Always allow", without a card). On disk before it counts; the
   *  runner starts it when a slot is free. */
  async allowSuperagent(t: InboundTask, auto: boolean): Promise<InboundTask> {
    const permitted = () => this.accepting() && (!auto || (this.core.trust.byId(t.peerId)?.alwaysOpenQuestions === true
      && this.core.inboundPermitted(t) && (!this.core.beta || this.core.agentRequests)));
    if (!permitted()) throw new OutboundError(409, "not-accepting");
    const u = await this.core.store.commitInbound(t.id, { state: "allowed", allowedAt: this.now(), live: "off",
      executor: { kind: "superagent", auto }, agentStage: { stage: "queued", since: this.now() } }, { expectState: t.state });
    void this.core.journal.append({ ev: "in.allowed", side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.fromOf(t).displayName },
      exec: { executor: "superagent", outcome: auto ? "always" : "once", code: null } });
    if (!permitted()) {
      await this.stop(u.id).catch(() => undefined);
      throw new OutboundError(409, "not-accepting");
    }
    this.superagent?.enqueue();
    return u;
  }

  /** "Always allow": a request of a pair with the flag goes to the agent at once when the agent can take it; otherwise
   *  it stays a card. Never a request to update modularOS, never with requests off. */
  async autoAllow(t: InboundTask): Promise<boolean> {
    if (t.state !== "received" || !Consent.superagentKind(t) || !this.accepting() || !this.superagent) return false;
    const p = this.core.trust.byId(t.peerId);
    if (!p || p.alwaysOpenQuestions !== true || !this.core.inboundPermitted(t)) return false;
    if (this.core.beta && !this.core.agentRequests) return false;
    if (!(await this.superagent.available())) return false;
    // Nothing to read here: the request stays a card that says so.
    if (this.scope && (await this.scope.folders().catch(() => [])).length === 0) return false;
    const cur = this.core.store.getInbound(t.id);
    if (!cur || cur.state !== "received") return false;
    try { await this.allowSuperagent(cur, true); return true; } catch { return false; }
  }

  /** Answers of the agent to one pair in the last 24 hours that left without a click ("Always allow"). */
  agentAnswersDay(peerId?: string): number {
    const since = this.now() - 24 * 60 * 60 * 1000;
    return this.core.store.listInbound().filter((t) => (!peerId || t.peerId === peerId) && t.executor?.kind === "superagent" && t.executor.auto
      && t.state === "answered" && typeof t.answeredAt === "number" && t.answeredAt > since).length;
  }

  /** "Always allow" off (or the pair lowered): every automatic run of that pair, running or waiting, stops. */
  async stopAuto(peerId: string): Promise<number> {
    const ids = this.core.store.listInbound().filter((t) => t.peerId === peerId && t.state === "allowed" && t.executor?.kind === "superagent" && t.executor.auto)
      .map((t) => t.id);
    await Promise.all(ids.map((id) => this.stop(id).catch(() => undefined)));
    return ids.length;
  }

  /** The board's rows of the agent that answers (no text: the person's name, the stage and since when). Etap 6:
   *  `review` = a draft answer waits for Send (any executor); `now` = the agent's last step while it reads. */
  runs(): { taskId: string; name: string; state: string; since: number; peerId: string; now?: string }[] {
    // WP-SUPERAGENT-CC §10.2: `state` ∈ queued | working | review | needs-owner.
    const rows = this.core.store.listInbound()
      .filter((t) => (t.state === "allowed" && t.executor?.kind === "superagent" && (t.agentStage?.stage === "queued" || t.agentStage?.stage === "working"))
        || (t.state === "answer-ready" && t.kind !== "own-prompt"))
      .sort((a, b) => (a.allowedAt ?? 0) - (b.allowedAt ?? 0));
    // Etap 3: `peerId` so a click on the board row opens that person's conversation.
    return rows.map((t) => {
      if (t.state === "answer-ready") {
        return { taskId: t.id, name: this.fromOf(t).displayName, state: t.executor?.kind === "superagent" && t.knows === false ? "needs-owner" : "review",
          since: t.updatedAt, peerId: t.peerId };
      }
      const now = t.agentStage!.stage === "working" ? nowOf(this.trace?.last(t.id) ?? null) : null;
      return { taskId: t.id, name: this.fromOf(t).displayName, state: t.agentStage!.stage, since: t.agentStage!.since, peerId: t.peerId, ...(now ? { now } : {}) };
    });
  }

  /** WP-SUPERAGENT-CC §6.1: the only executor of a request of a person is the agent that answers
   *  (`{executor:{kind:"superagent"}, contentHash, always?}`). Any other executor is retired (`409 executor-retired`;
   *  a plain message answers `answer-instead`); a body without an executor is malformed (400). The approval counts,
   *  and the agent gets the request, only once it is on disk (PersistError otherwise: 503, the card stays). */
  async allow(id: string, body: Record<string, unknown>): Promise<object> {
    // Requests from people no longer accepted here (or Multiplayer off): nothing more starts for them.
    if (!this.accepting()) throw new OutboundError(409, "not-accepting");
    const ex = body.executor;
    if (isObj(ex) && ex.kind === "superagent") {
      const { t } = this.checkSuperagent(id, body);
      const u = await this.allowSuperagent(t, false);
      return { ok: true, state: u.state, codex: false };
    }
    if (!isObj(ex) || typeof ex.kind !== "string") throw new SchemaError("executor");
    const t = this.get(id);
    this.paired(t);
    if (t.kind === "ask-person") throw new OutboundError(409, "answer-instead");
    throw new OutboundError(409, "executor-retired");
  }

  /** The reason a decline carries, checked (empty = none). A secret of any kind blocks it: it is one short line. */
  static declineReason(body: Record<string, unknown>): string {
    if (Object.keys(body).some((k) => k !== "reason")) throw new SchemaError("body");
    const reason = body.reason === undefined || body.reason === "" ? "" : safeText(body.reason, DECLINE_TEXT_MAX, "reason", { singleLine: true });
    if (reason && maskForPeer(reason).hits > 0) throw new OutboundError(409, "secret-in-reason");
    return reason;
  }

  async decline(id: string, body: Record<string, unknown>): Promise<object> {
    const reason = Consent.declineReason(body);
    const t = this.get(id);
    this.paired(t);
    if (t.state === "expired") throw new OutboundError(409, "expired");
    if (t.state !== "received" && t.state !== "answering" && t.state !== "answer-ready") throw new OutboundError(409, "state-changed");
    // With or without a reason, the other side reads the decline only once it is on disk (PersistError otherwise: 503,
    // the card stays open and a retry declines again).
    const seal = reason ? await this.core.sealText(t.id, t.peerId, "decline", reason) : null;
    const u = await this.core.store.commitInbound(t.id, { state: "declined", reason: "declined", declineText: reason || null, ...(seal ? { declineSeal: seal } : {}) },
      { expectState: t.state });
    this.grants.revokeTask(t.id);
    void this.core.journal.append({ ev: "in.declined", side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.fromOf(t).displayName },
      content: { reason } });
    return { ok: true, state: u.state };
  }

  async answer(id: string, body: Record<string, unknown>): Promise<object> {
    if (Object.keys(body).some((k) => k !== "contentHash" && k !== "text" && k !== "confirm")) throw new SchemaError("body");
    const t = this.get(id);
    this.paired(t);
    // WP-SUPERAGENT-CC §10.2: "Answer yourself" to a draft of the agent that answers (`review`, `needs-owner`): the
    // person's own text instead of the draft (`viaAgent:false`); no content hash (the card is past its decision).
    const own = t.state === "answer-ready" && t.executor?.kind === "superagent";
    // §16.5 (2.10.0): "Answer yourself" also on an open `ask-agent` card before Allow — the person's own text, the agents
    // of this Mac are not asked (no draft any more, `draft.ts` is gone). Other kinds are not questions.
    if (!own && t.kind !== "ask-person" && t.kind !== "ask-agent") throw new OutboundError(409, "not-a-question");
    if (own) {
      if (body.contentHash !== undefined && (typeof body.contentHash !== "string" || !HASH_RE.test(body.contentHash))) throw new SchemaError("contentHash");
    } else this.checkOpen(t, body);
    const text = safeText(body.text, ANSWER_MAX, "text");
    const m = maskForPeer(text);
    if (m.strong > 0) throw new OutboundError(409, "strong-secret");
    if (m.hits > 0 && body.confirm !== confirmHashOf(m.text)) {
      throw new OutboundError(409, "reconfirm-required", { masked: { text: m.text, hits: m.hits }, confirm: confirmHashOf(m.text) });
    }
    // The person's own words never carry `viaAgent` (only the answerer's answer sent from review does).
    const seal = await this.core.sealText(t.id, t.peerId, "answer", m.text);
    const u = await this.core.store.commitInbound(t.id, { state: "answered", answer: { text: m.text, truncated: false, masked: m.hits },
      answeredAt: this.now(), ...(seal ? { answerSeal: seal } : {}) }, { expectState: t.state });
    void this.core.journal.append({ ev: "in.answer", side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.fromOf(t).displayName },
      content: { answer: m.text } });
    return { ok: true, state: u.state, masked: m.hits };
  }

  /** The person sends a draft answer waiting for review (of the agent that answers, a session or a Codex task), as it
   *  is or as they edited it (`text`: masked; a strong secret = 409 `strong-secret`, nothing leaves). The other side
   *  reads it only once it is on disk (PersistError otherwise). */
  async send(id: string, body: Record<string, unknown>): Promise<object> {
    if (Object.keys(body).some((k) => k !== "text" && k !== "confirm")) throw new SchemaError("body");
    const t = this.get(id);
    this.paired(t);
    if (t.state === "expired") throw new OutboundError(409, "expired");
    if (t.state !== "answer-ready" || !t.answer) throw new OutboundError(409, "state-changed");
    // §10.2: the agent did not know; its sentence is for the person here, never sent (only "Answer yourself").
    if (t.executor?.kind === "superagent" && t.knows === false) throw new OutboundError(409, "needs-text");
    let answer = t.answer;
    if (body.text !== undefined) {
      const text = safeText(body.text, ANSWER_MAX, "text");
      const m = maskForPeer(text);
      if (m.strong > 0) throw new OutboundError(409, "strong-secret");
      // The person's own text changed by masking goes out only once they read it masked (like `answer`): the masked
      // text comes back, and sending it as it is passes (masking leaves it unchanged).
      if (m.text !== text && body.confirm !== confirmHashOf(m.text)) {
        throw new OutboundError(409, "reconfirm-required", { masked: { text: m.text, hits: m.hits }, confirm: confirmHashOf(m.text) });
      }
      if (m.text !== t.answer.text) answer = { text: m.text, truncated: false, masked: m.hits, ...(t.answer.viaAgent ? { viaAgent: true } : {}) };
    }
    const seal = await this.core.sealText(t.id, t.peerId, "answer", answer.text);
    const u = await this.core.store.commitInbound(t.id, { state: "answered", answer, answeredAt: this.now(), ...(seal ? { answerSeal: seal } : {}) },
      { expectState: "answer-ready" });
    void this.core.journal.append({ ev: "in.answer", side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.fromOf(t).displayName },
      content: { answer: answer.text } });
    return { ok: true, state: u.state };
  }

  /** "Stop sharing": the sender stops seeing the work at once (no way back for this task); the work and the answer go on.
   *  Reported only once on disk (503 `not-saved` otherwise, the stop holds; a retry only saves). */
  async stopSharing(id: string): Promise<object> {
    const t = this.get(id);
    if (INBOUND_TERMINAL.has(t.state)) throw new OutboundError(409, "finished");
    const live = t.live ?? "off";
    if (live === "stopped") { await this.core.store.persistInbox(); return { ok: true, live }; }
    if (live === "off") throw new OutboundError(409, "not-sharing");
    this.core.hub?.stopSharing(t.id);
    const u = this.core.store.updateInbound(t.id, { live: "stopped" });
    void this.core.journal.append({ ev: "in.live.stop-sharing", side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.fromOf(t).displayName } });
    await this.core.store.persistInbox();
    return { ok: true, live: u.live };
  }

  /** Requests from people are accepted here now: Multiplayer on and `acceptRequests` on. */
  private accepting(): boolean { return this.core.enabled && this.core.store.config().acceptRequests === true; }

  /** Lowering (`acceptRequests:false`, or Multiplayer switched off): every request of another person that an agent of
   *  this Mac works on, or is about to, is stopped the way the person's own stop does it (the other side reads
   *  "Stopped by <name>" only once the end is confirmed, "Stop not confirmed" otherwise). Prompts from another Mac of
   *  ours (`own-prompt`) follow `ownControl`, not this. Resolves once every stop has an outcome. */
  async stopPeopleWork(): Promise<number> {
    const ids = this.core.store.listInbound().filter((t) => t.kind !== "own-prompt" && (t.state === "allowed" || t.state === "working")).map((t) => t.id);
    await Promise.all(ids.map((id) => this.stop(id).catch(() => undefined)));
    return ids.length;
  }

  /** Stops in flight, by task: a second click gets the same outcome. */
  private readonly stopping = new Map<string, Promise<object>>();

  /** "Stop", from approval on: the request ends at once (nothing it produces is taken), and what runs is asked to end:
   *  Esc to the session's turn (only when its prompt may have reached it), or the whole process tree of a Codex task
   *  (one still starting is waited for). The line the other side reads is "Stopped by <name>" only once that end is
   *  confirmed; until then, and when it is not, it reads "Stop not confirmed" (reason `stop-unconfirmed`, the card's
   *  stop `failed`). The stop holds at once and is reported only once on disk (503 `not-saved` otherwise; a retry
   *  only saves). Until then the other side keeps reading the task as it is on disk (`core.unsavedInbound`), and the
   *  card carries `declineSaved:false`; any later write of inbox.json that carries the stop ends that, as the retry
   *  does. The answer says whether the prompt may have reached the agent (`reached`). This covers a prompt from
   *  another Mac of ours (`own-prompt`) as well, also one accepted and not typed in yet. */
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
    const codex = t.executor?.kind === "codex-task" && this.codex !== null;
    const agent = t.executor?.kind === "superagent";
    const pending = STOP_UNCONFIRMED_TEXT;
    const pendingSeal = await this.core.sealText(t.id, t.peerId, "decline", pending);
    // Read again after the await: the copy held is the one on disk now.
    const before = this.get(id);
    if (before.state !== "working" && before.state !== "allowed") throw new OutboundError(409, "state-changed");
    this.core.holdInbound(before);
    let u = this.core.store.updateInbound(t.id, { state: "declined", reason: "stop-unconfirmed", declineText: pending,
      ...(pendingSeal ? { declineSeal: pendingSeal } : {}), interrupt: "requested" }, { expectState: before.state });
    this.grants.revokeTask(t.id);
    let interrupted = false;
    // A Codex task is stopped when none of its processes is left; a session gets Esc (its turn ends, it stays open)
    // when its prompt may have reached it, and nothing at all when it never did: an accepted prompt not typed in yet
    // is then never typed in (the hand-off reads the state before every try, and a restart fails what is allowed).
    let reached = !!before.handedOffAt;
    // The agent that answers only reads: its run ends with its process group (nothing it read has left).
    if (agent) { reached = before.agentStage?.stage === "working"; interrupted = this.superagent ? await this.superagent.stop(t.id) : true; }
    else if (codex) interrupted = await this.codex!.stop(t.id);
    else {
      reached = await this.exec.handedOff(t.id);
      if (!reached) interrupted = true;
      else if (t.agentSid && this.host.interrupt) interrupted = await this.escStopped(t.agentSid);
    }
    const text = interrupted ? `Stopped by ${this.core.displayName}`.slice(0, DECLINE_TEXT_MAX) : pending;
    const seal = interrupted ? await this.core.sealText(t.id, t.peerId, "decline", text) : null;
    u = this.core.store.updateInbound(t.id, interrupted
      ? { reason: "stopped", declineText: text, ...(seal ? { declineSeal: seal } : {}), interrupt: "confirmed" }
      : { interrupt: "unconfirmed" }, { expectState: "declined" });
    void this.core.journal.append({ ev: "in.stopped", side: "in", taskId: t.id, kind: t.kind, peer: { login: t.owner, displayName: this.fromOf(t).displayName },
      content: { reason: text } });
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

  /** Widget data: origin of a permission question of a session that works on a request. */
  originOf(sid: string | null | undefined): { mpTaskId: string; fromDisplayName: string } | null {
    if (!sid) return null;
    // A prompt from another Mac of ours is not another person's request (it shows as `mpControl`, see the flow).
    const t = this.core.store.listInbound().find((x) => x.kind !== "own-prompt" && x.agentSid === sid && (x.state === "working" || x.state === "allowed"));
    return t ? { mpTaskId: t.id, fromDisplayName: this.fromOf(t).displayName } : null;
  }

  static isBody(v: unknown): v is Record<string, unknown> { return isObj(v); }
}

/** The sender's marker on a request (protocol 2), only when there is one. */
function noteOf(t: { note?: InboundTask["note"] }): { note?: "update" } {
  return t.note === "update" ? { note: "update" } : {};
}
