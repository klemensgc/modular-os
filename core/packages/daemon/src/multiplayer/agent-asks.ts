/** Multiplayer: an agent of this Mac asks a paired person a question, and nothing leaves until the person here decides.
 *
 *  The agent records a request (`agent/ask`); the service previews it (masking, strong secret blocks) and keeps it in
 *  memory as `waiting`. Only the app process sends it (`agent/ask/{id}/send`) or declines it; the send previews the same
 *  draft again and goes only when the content hash is unchanged. The session that asked is never taken from the
 *  request body: it comes from the caller's identity (the session id in the agent's argv) or from the process chain of
 *  the caller (`FlowHost.sessionOfChain`), and an answer goes back only to that session, pasted without Enter.
 *
 *  Off by default (`agentAsks` in `agent-asks.json` next to the other Multiplayer files): while off the three agent
 *  routes answer 404, waiting requests are dropped and no answer is pasted into a session. Turning it on is written
 *  before it counts and only the app process may do it; turning it off is open to any human and holds at once.
 *
 *  Limits: one waiting request per session, five per Mac, a quiet period for a session after a decline, and a daily
 *  cap of requests per Mac (kept on disk, so a restart does not reset it). Every send leaves a journal line and an
 *  entry in the trail the app lists (`agent/asks` → `sent`). Requests themselves live in memory (lost on restart).
 *
 *  Etap 4, `/ask` from the terminal (`modularos ask`): the session is the one the `modularos` verdict found, the person
 *  is named by the first words of the question (a confirmed pair of another person, `resolveAsk`, `person-match.ts`).
 *  A question the person typed and the service vouched for (`ask-typed.ts`) is sent at once (`sendTyped`, mode
 *  `typed`); any other is a request that waits for "Send" here with the limits above (mode `agent`). Such questions
 *  carry no `returnTo`:
 *  nothing is pasted, the answer is handed once to the command that waits in the asking session (`returnAnswer`,
 *  recorded on disk before the text leaves), and only to a session that asks permission questions. The trail keeps
 *  the session of every sent question, so a restart does not lose who waits for it.
 *
 *  WP-SUPERAGENT-CC (2.10): `modularos ask PERSON` leaves at once (mode `approved`) only with an approval of
 *  `AskApprovals` (the person saw the Claude Code window for exactly this command, §4.2), under the same limits; the
 *  kind of the frame follows the other Mac's protocol (`kindFor`, §5.2: `ask-agent` from protocol 3, a plain
 *  `ask-person` with a request to update at most once per UPDATE_NOTE_MS per pair for protocol 2, an unknown protocol
 *  is read first without content). An answer goes back as text only to a session in a safe mode (`default`, `plan`;
 *  §4.4). The engine of drafts no longer lives here (`drafts.json`, `draft-engine.ts`); `answerProvider` of an older
 *  file is kept as it is (a rollback to 2.9 still reads it) but never read. */
import { randomBytes } from "node:crypto";
import { join } from "node:path";
import type { PeerInfo } from "../core/peer-guard";
import type { MultiplayerCore } from "./core";
import { AtomicJsonFile, PersistError, persistCause, readJsonFile } from "./fsx";
import type { FlowHost } from "./host";
import { OutboundError, parseDraft, type Outbound, type OutboundDraft, type Preview } from "./outbound";
import { isObj, needsUpdate, SchemaError } from "./schema";
import { outboundLabel, type OutboundTask, type PeerRecord } from "./types";
import { sessionTitle } from "../core/dock-model";
import { ASK_FINAL, askStage, safeAskName, type AskPosition } from "./ask-line";
import { matchLeading, matchName, type MatchTier, type NameMatch } from "./person-match";
import type { AskApprovals } from "./ask-approved";
import { AGENT_TURNS } from "../core/agent-verdict";

export const AGENT_ASKS_FILE = "agent-asks.json";
/** Waiting requests one session may have. */
export const ASK_PENDING_PER_SESSION = 1;
/** Waiting requests of all sessions of this Mac. */
export const ASK_PENDING_PER_MAC = 5;
/** After a decline the same session may not ask again for this long. */
export const ASK_QUIET_MS = 10 * 60 * 1000;
/** Requests agents of this Mac may record in 24 hours. */
export const ASK_DAY_MAX = 20;
/** A request nobody decided on expires after this long. */
export const ASK_TTL_MS = 24 * 60 * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;
const TRAIL_MAX = 200;
const TRAIL_KEEP_MS = 30 * DAY_MS;
/** Finished requests kept in memory for `check_request`. */
const FINISHED_KEEP = 50;
const NAME_MAX = 64;

export type AskState = "waiting" | "sent" | "declined" | "expired" | "withdrawn";
/** `typed`: the person typed `/ask` and the service vouched for it (sent without a click); `approved` (2.10): the
 *  person saw the Claude Code window for exactly this command (`AskApprovals`); `agent`: everything else. A 2.9 parser
 *  keeps an entry with an unknown mode and drops only the mode (T7b). */
export type AskMode = "agent" | "typed" | "approved";
/** Permission modes in which an answer of another person may go back to the session as text (§4.4, P-1 = A). For every
 *  ordinary session this list stays as it is. WP-SUPERAGENT-CC §21 (2.11.0): the one exception is the Superagent's
 *  day session that the service opened in `auto` with its profile (`superagentAuto`): its answers come back as text too
 *  (the person asked through it and approved the question in the Claude Code window), and the turn that read the
 *  answer is marked foreign at once (`markData`), so `modularos set`/`start` are refused and a further question waits
 *  for Send in People until the person types a new prompt. */
export const SAFE_RETURN_MODES: ReadonlySet<string> = new Set(["default", "plan"]);
/** Modes in which Claude Code shows its window for a Bash command (a question may get an approval, `ask --check`). */
const DIALOG_MODES: ReadonlySet<string> = new Set(["default", "plan", "acceptEdits"]);
/** A request to update rides along a question to a pair on protocol 2 at most once in this time (§5.2). */
export const UPDATE_NOTE_MS = 7 * 24 * 60 * 60 * 1000;
/** The frame a question of an agent goes in (§5.2). */
export interface AskKind { kind: "ask-agent" | "ask-person"; note?: "update"; asUpdate: boolean }
/** Longest question `modularos ask` takes (stdin or a typed `/ask`). */
export const ASK_COMMAND_TEXT_MAX = 4000;

export interface AgentAsk {
  id: string;
  /** The session that asked (resolved by the service, never from the body). */
  sid: string;
  createdAt: number;
  draft: OutboundDraft;
  preview: Preview;
  state: AskState;
  decidedAt: number | null;
  outboundId: string | null;
  /** Etap 4: how the question came (absent = `agent`, the MCP path). */
  mode?: AskMode;
  /** Etap 4: asked through `modularos ask` (the answer goes to the waiting command, never pasted). */
  command?: boolean;
}

/** `mode`, `command`, `returned` (etap 4, optional: an older build skips them): how it was asked, through the command,
 *  and when its answer was handed to the waiting command (once). */
/** 2.10 adds: `agent` (the asking session's agent when it was sent), `asUpdate` (went as a plain message to an older
 *  Mac), `bound` (pinned to the Superagent's session by "Continue in Superagent", §4.5). */
interface TrailEntry { outId: string; askId: string; sid: string; to: string; at: number; mode?: AskMode; command?: boolean; returned?: number;
  agent?: "claude" | "codex"; asUpdate?: boolean; bound?: number }

/** Why a person named in `modularos ask` cannot be asked (codes; the command holds the sentences). */
export type PersonRefusal = "no-person" | "unknown-person" | "ambiguous-person" | "no-question" | "too-long" | "paused" | "update-needed" | "not-connected";

/** A person `/ask` named: the pair, its safe name, the question, how loosely the name matched (`person-match.ts`). */
export interface ResolvedPerson { peerId: string; name: string; question: string; tier: MatchTier }
/** At most this many candidates and people in a refusal. */
const CANDIDATES_MAX = 10;
const PEOPLE_IN_REFUSAL = 20;

/** A person as `modularos people` shows them: a safe name and a state from a closed list. */
export type PersonState = "connected" | "asleep or offline" | "app closed" | "needs reconnect" | "update needed" | "paused" | "waiting to connect";
export type AnswerProvider = "auto" | "codex" | "claude";
interface Saved { v: 1; on: boolean;
  /** Written by 2.9 (the engine of drafts); 2.10 keeps it on disk as it was so a rollback finds it, and never reads it. */
  answerProvider?: AnswerProvider; created: number[]; sent: TrailEntry[];
  /** §5.2: when a request to update last rode along a question to each pair (peerId → ms). */
  updateAsked?: Record<string, number> }

const ID_RE = /^mpa_[0-9a-f]{24}$/;

/** Characters that never reach an agent in a name chosen by another person. */
const cleanName = (s: string): string => s.replace(/[\u0000-\u001f\u007f-\u009f​-‏‪-‮⁦-⁩؜﻿]/g, " ").trim().slice(0, NAME_MAX);

export class AgentAsks {
  private readonly returning = new Set<string>();
  private readonly asks = new Map<string, AgentAsk>();
  // Every preview mints a different token. Reserve the ask itself before the first await, through the outbox commit.
  private readonly sending = new Map<string, { saving: boolean; withdrawOnFailure: boolean }>();
  private readonly quietUntil = new Map<string, number>();
  private saved: Saved = { v: 1, on: false, created: [], sent: [] };
  private readonly file: AtomicJsonFile;
  private loaded = false;
  /** Answers whose `UserPromptSubmit` line was given once (this process). */
  private readonly noted = new Set<string>();
  /** §5.2: a read without content that makes the other Mac say its protocol (the outbox runner's `probeProtocol`). */
  probe: ((peerId: string) => Promise<void>) | null = null;
  /** §21: the Superagent's day session opened by the service in `auto` (`SuperagentSession.autoAllowed`); absent = none. */
  superagentAuto: ((sid: string) => boolean) | null = null;
  /** §21: marks the turn of a session foreign after another person's answer reached it in `auto` (tests replace it). */
  markData: (sid: string) => void = (sid) => AGENT_TURNS.markAllow(sid);

  constructor(private readonly core: MultiplayerCore, private readonly outbound: Outbound, private readonly host: FlowHost,
    private readonly now: () => number, private readonly approvals: AskApprovals | null = null) {
    this.file = new AtomicJsonFile(join(core.store.dir, AGENT_ASKS_FILE));
  }

  async load(): Promise<void> {
    const raw = await readJsonFile(join(this.core.store.dir, AGENT_ASKS_FILE), this.now);
    this.saved = parseSaved(raw);
    // The durable receipt lives with the answer. A restart can precede the secondary trail write.
    for (const e of this.saved.sent) {
      if (!e.command || e.returned !== undefined) continue;
      const task = this.core.store.getOutbound(e.outId);
      if (task?.delivery === "delivered-to-agent" && task.deliveryNote === "returned") e.returned = task.deliveryAt ?? e.at;
    }
    this.loaded = true;
  }

  /** The service setting; false until loaded. */
  get on(): boolean { return this.loaded && this.saved.on; }

  /** Turning on counts only once it is on disk (PersistError = nothing changed). Turning off holds at once and drops
   *  every waiting request; a failed write is reported and the setting stays off in this process. */
  async setOn(on: boolean): Promise<void> {
    if (on) { await this.persist({ on: true }); return; }
    this.saved = { ...this.saved, on: false };
    for (const a of this.asks.values()) if (a.state === "waiting") this.withdrawWaiting(a);
    await this.persist({ on: false });
  }

  /** An outgoing task that came from an agent's request this Mac sent (its answer may be pasted into that session). */
  sentFromAsk(outId: string): boolean {
    return this.on && this.saved.sent.some((e) => e.outId === outId);
  }

  /** The session of the caller: the session id in the agent's argv, or the board row whose process is in the caller's
   *  chain. Both known and different, or neither on the board: null. */
  sessionOf(peer: PeerInfo): string | null {
    if (peer.remote) return null;
    const rows = new Set(this.host.sessions().map((s) => s.sid));
    const found = new Set<string>();
    if (peer.agentSid && rows.has(peer.agentSid)) found.add(peer.agentSid);
    const chain = peer.chain?.length ? peer.chain : peer.pid ? [peer.pid] : [];
    const byChain = chain.length && this.host.sessionOfChain ? this.host.sessionOfChain(chain) : null;
    if (byChain && rows.has(byChain)) found.add(byChain);
    return found.size === 1 ? [...found][0] : null;
  }

  /** Etap 4: people `modularos people` lists and `/ask` may name: pairs of other people (not this login), each with a
   *  safe name (`safeAskName`) and a state from the last contact (no network probe). */
  peopleView(): { name: string; state: PersonState }[] {
    const outs = this.core.store.listOutbound();
    return this.askablePairs()
      .map((p) => ({ name: safeAskName(p.displayName) || "Unnamed", state: this.personState(p, outs) }))
      .slice(0, 50);
  }

  /** Pairs `/ask` may name and `modularos people` lists: other people only. This login's own Macs (same login, or the
   *  "own" role) are not people to ask; an own Mac on another login is paired as a person and stays one. */
  private askablePairs(): PeerRecord[] {
    const self = this.core.selfLogin;
    return this.core.trust.list()
      .filter((p) => !!p.key && !(self && p.login === self) && !this.core.ownRoleValid(p) && p.state !== "invited-out" && p.state !== "invited-in");
  }

  private personState(p: PeerRecord, outs: OutboundTask[]): PersonState {
    if (needsUpdate(p)) return "update needed";
    if (p.gone || p.repairInviteId) return "needs reconnect";
    if (p.untrusted || p.state === "unconfirmed" || p.state === "key-changed") return "waiting to connect";
    if (p.state === "paused") return "paused";
    if (p.state !== "active") return "waiting to connect";
    // The newest question still waiting for that Mac says what the last try found.
    const w = outs.filter((t) => t.peerId === p.peerId && (t.state === "queued" || t.state === "waiting-for-peer" || t.state === "held") && t.lastTry)
      .sort((a, b) => b.createdAt - a.createdAt)[0];
    const why = w?.lastTry?.why;
    return why === "offline" ? "asleep or offline" : why === "closed" ? "app closed" : why === "repair" ? "needs reconnect" : why === "update" ? "update needed" : "connected";
  }

  /** Etap 4 (WP-MP6 §8 p. 5: loose): the person named in a `/ask` and the question. `person` given = the whole name
   *  (the PERSON argument of `modularos ask`) and `text` is the question; without it the name is at the start of `text`
   *  (a typed `/ask NAME question`). The name is matched loosely (`person-match.ts`: the Mac's name, the login, the
   *  Mac's address; case, Polish letters, endings and short forms do not matter; an exact name beats a loose one).
   *  `tier` 2 = only a start of a name or a typo. A refusal carries the safe names of the candidates (ambiguous) or of
   *  the people one may ask (unknown); never a login or an address (CONTRACT §13). */
  resolveAsk(text: string, person?: string): ResolvedPerson | { refusal: PersonRefusal; candidates?: string[]; people?: string[] } {
    const body = text.replace(/\r\n?/g, "\n").trim();
    if (person === undefined ? !body : !person.trim()) return { refusal: "no-person" };
    const keys = this.askablePairs().map((p) => ({ id: p.peerId, displayName: p.displayName, login: p.login, address: p.address }));
    let match: NameMatch;
    let question: string;
    if (person === undefined) {
      const r = matchLeading(body, keys);
      match = r.match;
      question = r.rest.replace(/^[\s,:;]+/, "").trim();
    } else {
      match = matchName(person, keys);
      question = body.replace(/^[\s,:;]+/, "").trim();
    }
    if (match.result === "none") return { refusal: "unknown-person", people: this.peopleView().map((x) => x.name).slice(0, PEOPLE_IN_REFUSAL) };
    if (match.result === "many") {
      const candidates = match.ids.map((id) => this.core.trust.byId(id)).filter((p): p is PeerRecord => !!p)
        .map((p) => safeAskName(p.displayName) || "Unnamed").slice(0, CANDIDATES_MAX);
      return { refusal: "ambiguous-person", candidates };
    }
    if (!question) return { refusal: "no-question" };
    if ([...question].length > ASK_COMMAND_TEXT_MAX) return { refusal: "too-long" };
    const p = this.core.trust.byId(match.id)!;
    if (needsUpdate(p)) return { refusal: "update-needed" };
    if (p.state === "paused") return { refusal: "paused" };
    if (p.untrusted || p.state !== "active") return { refusal: "not-connected" };
    return { peerId: p.peerId, name: safeAskName(p.displayName), question, tier: match.tier };
  }

  /** `resolveAsk` with the refusal as a bare code. */
  resolvePerson(args: string): ResolvedPerson | PersonRefusal {
    const r = this.resolveAsk(args);
    return "refusal" in r ? r.refusal : r;
  }

  private resolved(args: string, person?: string): ResolvedPerson {
    const r = this.resolveAsk(args, person);
    if ("refusal" in r) throw new OutboundError(409, r.refusal, { ...(r.candidates ? { candidates: r.candidates } : {}), ...(r.people ? { people: r.people } : {}) });
    return r;
  }

  /** Etap 4, `modularos ask PERSON` (question on stdin) or a typed `/ask` without the service's consent: a request that
   *  waits for "Send" here, under the same limits as every agent's request. Nothing is pasted back. */
  async proposeFromCommand(sid: string, args: string, mode: AskMode = "agent", person?: string): Promise<AgentAsk> {
    const who = this.resolved(args, person);
    return this.proposeFor(sid, { to: who.peerId, kind: "ask-person", quote: who.question, attachment: null, returnTo: null }, { command: true, mode });
  }

  /** Etap 4: a `/ask` the person typed, with the service's consent for this one send: previewed (a strong secret blocks,
   *  a masked part leaves masked) and sent at once, on disk before it is queued. */
  async sendTyped(sid: string, args: string): Promise<{ ask: AgentAsk; task: OutboundTask; masked: number }> {
    const who = this.resolved(args);
    return this.sendNow(sid, who, "typed");
  }

  /** WP-SUPERAGENT-CC §4.2 pkt 5, `modularos ask PERSON` (text on stdin): with a matching approval of this session the
   *  question leaves at once (mode `approved`, the same way as a typed `/ask`); without one it waits for "Send". The
   *  limits of every request hold before the approval is used. */
  async askFromCommand(sid: string, text: string, person: string): Promise<{ sent: true; ask: AgentAsk; masked: number; asUpdate: boolean; updateAsked: boolean } | { sent: false; ask: AgentAsk }> {
    const who = this.resolved(text, person);
    this.limits(sid, who.peerId, this.now());
    if (this.approvals?.consume(sid, person, text)) {
      const r = await this.sendNow(sid, who, "approved");
      return { sent: true, ask: r.ask, masked: r.masked, asUpdate: r.asUpdate, updateAsked: r.updateAsked };
    }
    const kind = await this.kindFor(who.peerId);
    const a = await this.proposeFor(sid, { to: who.peerId, kind: kind.kind, quote: who.question, attachment: null, returnTo: null, ...(kind.note ? { note: kind.note } : {}) },
      { command: true, mode: "agent" });
    return { sent: false, ask: a };
  }

  /** A question sent without "Send" here (a typed `/ask` the service vouched for, or an approved command): previewed (a
   *  strong secret blocks, a masked part leaves masked), on disk before it is queued, in the frame `kindFor` says.
   *  `asUpdate`: it went as a plain message to an older Mac; `updateAsked`: and the frame carried `note:"update"` (not
   *  on protocol 1, and at most once in 7 days per pair), so the command says "asked to update" only then. */
  private async sendNow(sid: string, who: ResolvedPerson, mode: "typed" | "approved"): Promise<{ ask: AgentAsk; task: OutboundTask; masked: number; asUpdate: boolean; updateAsked: boolean }> {
    const now0 = this.now();
    if (mode === "approved") {
      this.limits(sid, who.peerId, now0);
      const created = this.saved.created.filter((t) => now0 - t < DAY_MS);
      if (created.length >= ASK_DAY_MAX) throw new OutboundError(429, "daily-limit", { retryAfter: Math.ceil((created[0] + DAY_MS - now0) / 1000) });
    }
    const kind = await this.kindFor(who.peerId);
    const draft: OutboundDraft = { to: who.peerId, kind: kind.kind, quote: who.question, attachment: null, returnTo: null, ...(kind.note ? { note: kind.note } : {}) };
    const preview = await this.outbound.preview(draft, null, { fromAgentAsk: true });
    if (preview.blocked || !preview.previewToken) throw new OutboundError(422, "strong-secret");
    if (mode === "approved") await this.persist((cur) => ({ created: [...cur.created.filter((t) => now0 - t < DAY_MS), now0] }));
    // The person typed this text (or saw it in the Claude Code window and allowed it): that is the consent to the
    // masked text too.
    const t = await this.outbound.sendDurable(preview.previewToken, preview.confirm);
    const now = this.now();
    const a: AgentAsk = { id: `mpa_${randomBytes(12).toString("hex")}`, sid, createdAt: now, draft, preview, state: "sent", decidedAt: now,
      outboundId: t.id, mode, command: true };
    this.asks.set(a.id, a);
    this.prune();
    this.trail(a, t, kind.asUpdate);
    const p = this.core.trust.byId(draft.to);
    void this.core.journal.append({ ev: mode === "typed" ? "agent-ask.typed" : "agent-ask.approved", side: "out", taskId: t.id, kind: draft.kind, caller: "agent",
      peer: p ? { login: p.login, displayName: p.displayName } : null, content: { quote: preview.exact.quote } });
    return { ask: a, task: t, masked: preview.masked.hits, asUpdate: kind.asUpdate, updateAsked: kind.note === "update" };
  }

  /** The limits of every request of a session (quiet after a decline, waiting requests, own Mac). */
  private limits(sid: string, to: string, now: number): void {
    this.expire(now);
    const quiet = this.quietUntil.get(sid) ?? 0;
    if (now < quiet) throw new OutboundError(409, "declined-recently", { retryAfter: Math.ceil((quiet - now) / 1000) });
    const p = this.core.trust.byId(to);
    const self = this.core.selfLogin;
    if (p && self && p.login === self) throw new OutboundError(409, "own-mac");
    const waiting = [...this.asks.values()].filter((a) => a.state === "waiting");
    if (waiting.filter((a) => a.sid.toLowerCase() === sid.toLowerCase()).length >= ASK_PENDING_PER_SESSION) throw new OutboundError(409, "one-pending");
    if (waiting.length >= ASK_PENDING_PER_MAC) throw new OutboundError(409, "too-many-pending");
  }

  /** WP-SUPERAGENT-CC §5.2: the frame of an agent's question to this pair. Protocol ≥ 3 → `ask-agent`; 2 → a plain
   *  `ask-person` with a request to update (at most once per UPDATE_NOTE_MS per pair); 1 → a plain `ask-person`; not
   *  known → one read without content first, then the same rule, no answer = 2. Without agent requests in the beta
   *  (`core.agentRequests`) every question is a plain message. */
  async kindFor(peerId: string): Promise<AskKind> {
    let p = this.core.trust.byId(peerId);
    if (p && typeof p.peerProtocol !== "number" && this.probe) {
      await this.probe(peerId).catch(() => undefined);
      p = this.core.trust.byId(peerId);
    }
    const proto = typeof p?.peerProtocol === "number" ? p.peerProtocol : 2;
    if (proto >= 3) return this.core.agentRequests ? { kind: "ask-agent", asUpdate: false } : { kind: "ask-person", asUpdate: false };
    if (proto < 2) return { kind: "ask-person", asUpdate: true };
    const last = this.saved.updateAsked?.[peerId] ?? -Infinity;
    return this.now() - last >= UPDATE_NOTE_MS ? { kind: "ask-person", note: "update", asUpdate: true } : { kind: "ask-person", asUpdate: true };
  }

  /** Etap 4: the newest question of a session asked through the command whose answer was not handed back yet, as the
   *  command sees it (code, minutes, safe name); null = none. A waiting request is in memory; a sent one is found in
   *  the trail on disk, so a restart does not lose it. */
  position(sid: string): { askId: string; outId: string | null; pos: AskPosition; name: string } | null {
    const now = this.now();
    this.expire(now);
    const k = sid.toLowerCase();
    const mem = [...this.asks.values()].reverse().filter((a) => a.command && a.sid.toLowerCase() === k).sort((a, b) => b.createdAt - a.createdAt)[0];
    const trail = [...this.saved.sent].reverse().filter((e) => e.command && e.sid.toLowerCase() === k).sort((a, b) => b.at - a.at)[0];
    const nameOf = (peerId: string) => safeAskName(this.core.trust.byId(peerId)?.displayName ?? "");
    if (mem && (!trail || mem.createdAt >= trail.at || mem.outboundId === trail.outId)) {
      if (mem.state !== "sent") {
        const stage = mem.state === "waiting" ? "needs-send" : mem.state === "expired" ? "expired" : mem.state === "declined" ? "declined" : "not-sent";
        return { askId: mem.id, outId: null, pos: { stage }, name: nameOf(mem.draft.to) };
      }
    }
    if (!trail || trail.returned !== undefined) return null;
    const t = this.core.store.getOutbound(trail.outId);
    if (!t) return { askId: trail.askId, outId: trail.outId, pos: { stage: "failed" }, name: nameOf(trail.to) };
    const p = this.core.trust.byId(t.peerId);
    const byHand = typeof p?.peerProtocol === "number" && p.peerProtocol < 2;
    return { askId: trail.askId, outId: t.id, pos: askStage(t, now, { byHand }), name: nameOf(t.peerId) };
  }

  /** Etap 4: the answer of a sent question, handed once to the command that waits in the asking session. Recorded on
   *  disk first (on the task `delivered-to-agent` / `returned`); a failed write gives no text (the
   *  answer stays in the conversation). A session that skips permission questions, or whose mode is not known, gets
   *  no text from another person. */
  async returnAnswer(sid: string, outId: string): Promise<{ text: string; from: string; viaAgent: boolean } | "permissions" | "not-saved" | "returned" | null> {
    const k = sid.toLowerCase();
    const e = this.saved.sent.find((x) => x.outId === outId && x.command && x.sid.toLowerCase() === k);
    if (!e) return null;
    if (e.returned !== undefined) return "returned";
    const t = this.core.store.getOutbound(outId);
    if (!t || t.state !== "answered" || !t.answer || typeof t.answer.text !== "string") return null;
    if (t.delivery === "delivered-to-agent" && t.deliveryNote === "returned") return "returned";
    const allowed = () => {
      const current = this.host.sessions().find((x) => x.sid.toLowerCase() === k);
      // §4.4 (P-1 = A): only a session whose every tool outside its allow list waits for the person's click; §21: or the
      // Superagent's own day session in `auto` (its profile asks before every modularos change, start and question).
      return this.on && this.core.enabled && !!current?.permissionMode
        && (SAFE_RETURN_MODES.has(current.permissionMode) || this.superagentAutoOf(sid, current.permissionMode));
    };
    if (!allowed()) return "permissions";
    if (this.returning.has(outId)) return "not-saved";
    this.returning.add(outId);
    const now = this.now();
    try {
      // Only a successful outbox write consumes an answer. Do not lose it if the disk is full.
      await this.core.store.commitOutbound(outId, { delivery: "delivered-to-agent", deliveryNote: "returned", deliveryAt: now }, { expectState: "answered" });
      if (!allowed()) {
        await this.core.store.commitOutbound(outId, { delivery: "card-only", deliveryNote: null, deliveryAt: null }, { expectState: "answered" });
        return "permissions";
      }
      this.saved = { ...this.saved, sent: this.saved.sent.map((x) => x.outId === outId ? { ...x, returned: now } : x) };
      void this.file.write(() => this.saved);
    } catch { return "not-saved"; }
    finally { this.returning.delete(outId); }
    void this.core.journal.append({ ev: "out.delivery", side: "out", taskId: outId, kind: t.kind, content: { reason: "delivered-to-agent returned" } });
    // §21: text of another person in an `auto` session = the rest of this turn is foreign for `modularos`.
    const mode = this.host.sessions().find((x) => x.sid.toLowerCase() === k)?.permissionMode;
    if (mode === "auto") { try { this.markData(sid); } catch { /* the mark is an extra; the profile still asks */ } }
    const p = this.core.trust.byId(t.peerId);
    return { text: t.answer.text, from: safeAskName(p?.displayName ?? ""), viaAgent: t.answer.viaAgent === true || t.executorKind === "superagent" };
  }

  /** §21: `auto` counts as a mode with the window only for the Superagent's day session opened in `auto`. */
  superagentAutoOf(sid: string, mode: string | null | undefined): boolean {
    if (mode !== "auto" || !this.superagentAuto) return false;
    try { return this.superagentAuto(sid) === true; } catch { return false; }
  }

  /** §4.4: the code of an answer for the line "Read it in modularOS People" (`A<n>`: the n-th question this Mac sent to
   *  that person through `modularos ask`, counted in the trail); null = not a question of this session. */
  answerRef(sid: string, outId: string): string | null {
    const k = sid.toLowerCase();
    const e = this.saved.sent.find((x) => x.outId === outId && x.command && x.sid.toLowerCase() === k);
    if (!e) return null;
    const n = this.saved.sent.filter((x) => x.command && x.to === e.to && x.at <= e.at).length;
    return `A${Math.max(1, n)}`;
  }

  /** §4.5 (S1 pkt 7 fallback): the line `UserPromptSubmit` of this session gets once per answer, when a question it
   *  sent was answered and the answer was not handed back yet. A safe name and a code only, never the answer. */
  promptNote(sid: string): string | null {
    const k = sid.toLowerCase();
    for (const e of [...this.saved.sent].reverse()) {
      if (!e.command || e.sid.toLowerCase() !== k || e.returned !== undefined || this.noted.has(e.outId)) continue;
      const t = this.core.store.getOutbound(e.outId);
      if (!t || t.state !== "answered" || !t.answer) continue;
      if (t.delivery === "delivered-to-agent" && t.deliveryNote === "returned") continue;
      this.noted.add(e.outId);
      const name = safeAskName(this.core.trust.byId(t.peerId)?.displayName ?? "") || "The other person";
      return `[modularOS] ${name} answered your question (${this.answerRef(sid, e.outId) ?? "A1"}). To read it, run ~/.local/bin/modularos ask --wait`;
    }
    return null;
  }

  /** §4.5, "Continue in Superagent": the answer of `outId` is pinned to the session `sid` (the Superagent's session of
   *  the day): a trail entry of that session through the command, so its `ask --wait` hands the answer back once (only
   *  in a safe mode, §4.4). `unknown` = no such outgoing request; `not-answered`; `returned` = already handed back. */
  async bind(sid: string, outId: string): Promise<"bound" | "unknown" | "not-answered" | "returned"> {
    const t = this.core.store.getOutbound(outId);
    if (!t || t.kind === "own-prompt") return "unknown";
    if (t.state !== "answered" || !t.answer || typeof t.answer.text !== "string") return "not-answered";
    if (t.delivery === "delivered-to-agent" && t.deliveryNote === "returned") return "returned";
    const k = sid.toLowerCase();
    const old = this.saved.sent.find((x) => x.outId === outId);
    if (old?.returned !== undefined) return "returned";
    if (old && old.command && old.sid.toLowerCase() === k) return "bound";
    const now = this.now();
    const entry: TrailEntry = { outId, askId: old?.askId ?? `mpa_${randomBytes(12).toString("hex")}`, sid, to: t.peerId, at: old?.at ?? now,
      ...(old?.mode ? { mode: old.mode } : {}), command: true, bound: now, ...(old?.agent ? { agent: old.agent } : {}), ...(old?.asUpdate ? { asUpdate: true } : {}) };
    const rest = this.saved.sent.filter((x) => x.outId !== outId);
    try {
      await this.persist({ sent: [...rest.filter((e) => now - e.at < TRAIL_KEEP_MS).slice(-(TRAIL_MAX - 1)), entry] });
    } catch { return "unknown"; }
    return "bound";
  }

  /** Etap 4: the command stopped waiting (Ctrl+C) before "Send": the request is withdrawn and the pill goes away. A
   *  sent question stays (its answer goes to the conversation). */
  withdraw(sid: string, askId?: string): "withdrawn" | "kept" | "none" {
    const k = sid.toLowerCase();
    const a = [...this.asks.values()].filter((x) => x.command && x.sid.toLowerCase() === k && x.state === "waiting").sort((x, y) => y.createdAt - x.createdAt)[0];
    if (a && (askId === undefined || a.id === askId)) return this.withdrawWaiting(a);
    return this.position(sid) ? "kept" : "none";
  }

  private withdrawWaiting(a: AgentAsk): "withdrawn" | "kept" {
    const send = this.sending.get(a.id);
    // A durable write already in progress cannot be cancelled. Never promise that nothing was sent.
    if (send?.saving) { send.withdrawOnFailure = true; return "kept"; }
    a.state = "withdrawn";
    a.decidedAt = this.now();
    return "withdrawn";
  }

  /** Etap 4: requests waiting for "Send" (the menu bar counter). */
  waitingCount(): number {
    this.expire(this.now());
    return [...this.asks.values()].filter((a) => a.state === "waiting").length;
  }

  /** Etap 4: the pairs that have a request waiting for "Send" (a dot at the person in the People column). */
  waitingPeers(): string[] {
    this.expire(this.now());
    return [...new Set([...this.asks.values()].filter((a) => a.state === "waiting").map((a) => a.draft.to))].sort();
  }

  /** Etap 4: requests waiting for "Send" to one pair, for its conversation (the app shows a "Send" pill). */
  waitingFor(peerId: string): AgentAsk[] {
    this.expire(this.now());
    return [...this.asks.values()].filter((a) => a.state === "waiting" && a.draft.to === peerId);
  }

  /** Etap 4: how an outgoing task was asked (`thread`): by an agent or `/ask` of a session of this Mac. */
  askOf(outId: string): { sid: string; mode: AskMode; command: boolean; returned: boolean; agent: "claude" | "codex" | null; asUpdate: boolean } | null {
    const e = this.saved.sent.find((x) => x.outId === outId);
    return e ? { sid: e.sid, mode: e.mode ?? "agent", command: e.command === true, returned: !!e.returned, agent: e.agent ?? null, asUpdate: e.asUpdate === true } : null;
  }

  /** People an agent may ask: confirmed pairs of other people, name and pair state only. */
  people(): { id: string; name: string; state: string }[] {
    const self = this.core.selfLogin;
    return this.core.trust.list()
      .filter((p) => !p.untrusted && !!p.key && (p.state === "active" || p.state === "paused") && !(self && p.login === self))
      .map((p) => ({ id: p.peerId, name: cleanName(p.displayName) || "Unnamed", state: p.state }));
  }

  /** An agent records a request. Nothing is queued: it waits for the person here. */
  async propose(body: unknown, peer: PeerInfo): Promise<AgentAsk> {
    if (!isObj(body) || Object.keys(body).some((k) => k !== "to" && k !== "quote")) throw new SchemaError("body");
    const draft = parseDraft({ to: body.to, kind: "ask-person", quote: body.quote }, { allowReturnTo: false });
    const sid = this.sessionOf(peer);
    if (!sid) throw new OutboundError(409, "no-session");
    return this.proposeFor(sid, { ...draft, returnTo: sid }, {});
  }

  /** A request of session `sid` (resolved by the service) with the limits; `draft.returnTo` is the session the answer
   *  is pasted into (the MCP path) or null (etap 4: the command waits for it). */
  private async proposeFor(sid: string, draft: OutboundDraft, o: { command?: boolean; mode?: AskMode }): Promise<AgentAsk> {
    const now = this.now();
    this.expire(now);
    const quiet = this.quietUntil.get(sid) ?? 0;
    if (now < quiet) throw new OutboundError(409, "declined-recently", { retryAfter: Math.ceil((quiet - now) / 1000) });
    const p = this.core.trust.byId(draft.to);
    const self = this.core.selfLogin;
    if (p && self && p.login === self) throw new OutboundError(409, "own-mac");
    const waiting = [...this.asks.values()].filter((a) => a.state === "waiting");
    const mine = waiting.filter((a) => a.sid.toLowerCase() === sid.toLowerCase());
    // The same question again (an agent retrying) is the request already waiting, not a new one.
    const same = mine.find((a) => a.draft.to === draft.to && a.draft.quote === draft.quote && a.draft.returnTo === draft.returnTo);
    if (same) return same;
    if (mine.length >= ASK_PENDING_PER_SESSION) throw new OutboundError(409, "one-pending");
    if (waiting.length >= ASK_PENDING_PER_MAC) throw new OutboundError(409, "too-many-pending");
    const created = this.saved.created.filter((t) => now - t < DAY_MS);
    if (created.length >= ASK_DAY_MAX) throw new OutboundError(429, "daily-limit", { retryAfter: Math.ceil((created[0] + DAY_MS - now) / 1000) });
    const preview = await this.outbound.preview(draft, null, { fromAgentAsk: true });
    if (preview.blocked) throw new OutboundError(422, "strong-secret");
    // The count is on disk before the request exists (503 `not-saved` = no request).
    await this.persist((cur) => ({ created: [...cur.created.filter((t) => now - t < DAY_MS), now] }));
    // Another request of this session (or of this Mac) may have been recorded while the count was written.
    const now2 = [...this.asks.values()].filter((x) => x.state === "waiting");
    if (!this.on) throw new OutboundError(409, "asks-off");
    if (now2.some((x) => x.sid.toLowerCase() === sid.toLowerCase())) throw new OutboundError(409, "one-pending");
    if (now2.length >= ASK_PENDING_PER_MAC) throw new OutboundError(409, "too-many-pending");
    const a: AgentAsk = { id: `mpa_${randomBytes(12).toString("hex")}`, sid, createdAt: now, draft, preview, state: "waiting", decidedAt: null, outboundId: null,
      ...(o.command ? { command: true, mode: o.mode ?? "agent" } : {}) };
    this.asks.set(a.id, a);
    this.prune();
    void this.core.journal.append({ ev: "agent-ask.proposed", side: "out", kind: draft.kind, caller: "agent",
      peer: p ? { login: p.login, displayName: p.displayName } : null, content: { quote: preview.exact.quote } });
    return a;
  }

  /** The caller's own request; another session's request is not found. */
  ownAsk(id: string, peer: PeerInfo): AgentAsk {
    const sid = this.sessionOf(peer);
    if (!sid) throw new OutboundError(409, "no-session");
    this.expire(this.now());
    const a = ID_RE.test(id) ? this.asks.get(id) : undefined;
    if (!a || a.sid !== sid) throw new OutboundError(404, "unknown-request");
    return a;
  }

  /** What an agent may read about its request: states only, never the text of anyone. */
  agentView(a: AgentAsk): object {
    const p = this.core.trust.byId(a.draft.to);
    const t: OutboundTask | null = a.outboundId ? this.core.store.getOutbound(a.outboundId) : null;
    return { id: a.id, state: a.state, to: p ? cleanName(p.displayName) : null, createdAt: a.createdAt,
      request: t ? outboundLabel(t) : null,
      answer: t?.state === "answered" ? (t.delivery === "delivered-to-agent" ? "pasted" : t.delivery === "pending" ? "pending" : "card") : null };
  }

  /** The app's list: every request with its exact text and the session name from the board, plus the trail of sends. */
  list(): { enabled: boolean; asks: object[]; sent: object[] } {
    this.expire(this.now());
    // The session's short title, without the project in front (`sessionTitle`, the rule of every Multiplayer list).
    const names = new Map(this.host.sessions().map((s) => [s.sid, sessionTitle(s.name, s.cwd).title]));
    const asks = [...this.asks.values()].sort((a, b) => b.createdAt - a.createdAt).map((a) => {
      const p = this.core.trust.byId(a.draft.to);
      return { id: a.id, state: a.state, session: { sid: a.sid, name: names.get(a.sid)?.slice(0, 80) ?? null },
        to: { peerId: a.draft.to, displayName: p?.displayName ?? null }, quote: a.preview.exact.quote, masked: a.preview.masked,
        confirm: a.preview.confirm, contentHash: a.preview.contentHash, createdAt: a.createdAt, decidedAt: a.decidedAt, outboundId: a.outboundId,
        ...(a.command ? { mode: a.mode ?? "agent", command: true } : {}) };
    });
    const sent = [...this.saved.sent].sort((a, b) => b.at - a.at).map((e) => ({ outboundId: e.outId, askId: e.askId, sid: e.sid, to: e.to, at: e.at,
      ...(e.mode ? { mode: e.mode } : {}), ...(e.command ? { command: true } : {}), ...(e.returned ? { returned: e.returned } : {}) }));
    return { enabled: this.on, asks, sent };
  }

  private waitingAsk(id: string): AgentAsk {
    this.expire(this.now());
    const a = ID_RE.test(id) ? this.asks.get(id) : undefined;
    if (!a) throw new OutboundError(404, "unknown-request");
    if (a.state !== "waiting" || this.sending.has(id)) throw new OutboundError(409, "bad-state");
    return a;
  }

  /** The person here sends the request: the same draft is previewed again and goes only with the same content hash. */
  async send(id: string, confirm: unknown): Promise<OutboundTask> {
    const a = this.waitingAsk(id);
    const send = { saving: false, withdrawOnFailure: false };
    this.sending.set(id, send);
    try {
      const fresh = await this.outbound.preview(a.draft, null, { fromAgentAsk: true });
      this.expire(this.now());
      if (a.state !== "waiting") throw new OutboundError(409, "bad-state");
      if (fresh.blocked || !fresh.previewToken) throw new OutboundError(409, "strong-secret");
      if (fresh.contentHash !== a.preview.contentHash) throw new OutboundError(409, "content-changed");
      send.saving = true;
      const t = await this.outbound.sendDurable(fresh.previewToken, confirm);
      a.state = "sent";
      a.decidedAt = this.now();
      a.outboundId = t.id;
      const proto = this.core.trust.byId(a.draft.to)?.peerProtocol;
      this.trail(a, t, a.draft.kind === "ask-person" && a.command === true && !(typeof proto === "number" && proto >= 3));
      const p = this.core.trust.byId(a.draft.to);
      void this.core.journal.append({ ev: "agent-ask.sent", side: "out", taskId: t.id, kind: a.draft.kind, caller: "app",
        peer: p ? { login: p.login, displayName: p.displayName } : null, content: { quote: a.preview.exact.quote } });
      return t;
    } finally {
      this.sending.delete(id);
      if (a.state === "waiting" && send.withdrawOnFailure) this.withdrawWaiting(a);
    }
  }

  /** A sent request in the trail the app lists (and, etap 4, the session the waiting command finds after a restart).
   *  The task is already on disk and queued; a failed trail write is retried with the next change. */
  private trail(a: AgentAsk, t: OutboundTask, asUpdate = false): void {
    const at = a.decidedAt ?? this.now();
    let agent: "claude" | "codex" | undefined;
    try { agent = this.host.sessions().find((s) => s.sid.toLowerCase() === a.sid.toLowerCase())?.agent; } catch { agent = undefined; }
    const entry: TrailEntry = { outId: t.id, askId: a.id, sid: a.sid, to: a.draft.to, at, ...(a.mode ? { mode: a.mode } : {}), ...(a.command ? { command: true } : {}),
      ...(agent ? { agent } : {}), ...(asUpdate ? { asUpdate: true } : {}) };
    const keep = this.saved.sent.filter((e) => at - e.at < TRAIL_KEEP_MS).slice(-(TRAIL_MAX - 1));
    const updateAsked = t.note === "update" || a.draft.note === "update" ? { ...(this.saved.updateAsked ?? {}), [a.draft.to]: at } : this.saved.updateAsked;
    this.saved = { ...this.saved, sent: [...keep, entry], ...(updateAsked ? { updateAsked } : {}) };
    void this.file.write(() => this.saved);
  }

  /** The person here declines: the session stays quiet for a while. */
  decline(id: string): AgentAsk {
    const a = this.waitingAsk(id);
    a.state = "declined";
    a.decidedAt = this.now();
    this.quietUntil.set(a.sid, a.decidedAt + ASK_QUIET_MS);
    void this.core.journal.append({ ev: "agent-ask.declined", side: "out", kind: "ask-person", caller: "app" });
    return a;
  }

  private expire(now: number): void {
    for (const a of this.asks.values()) if (a.state === "waiting" && now - a.createdAt >= ASK_TTL_MS && !this.sending.get(a.id)?.saving) {
      a.state = "expired"; a.decidedAt = now;
    }
  }

  private prune(): void {
    const done = [...this.asks.values()].filter((a) => a.state !== "waiting").sort((a, b) => a.createdAt - b.createdAt);
    for (const a of done.slice(0, Math.max(0, done.length - FINISHED_KEEP))) this.asks.delete(a.id);
  }

  /** Writes the current state with `patch` and applies the patch in memory once it is on disk (PersistError = not
   *  applied). The snapshot is taken when the write runs, so a change saved in between is never overwritten. */
  private async persist(patch: Partial<Saved> | ((cur: Saved) => Partial<Saved>)): Promise<void> {
    try {
      // trail() can append a sent question while an unrelated settings/count update is on disk.
      // Apply only that update so a later queued write still sees the new question.
      let update: Partial<Saved>;
      await this.file.commit(() => {
        update = typeof patch === "function" ? patch(this.saved) : patch;
        return { ...this.saved, ...update };
      }, () => { this.saved = { ...this.saved, ...update }; });
    } catch (e) { throw new PersistError(persistCause(e)); }
  }
}

function parseSaved(raw: unknown): Saved {
  if (!isObj(raw) || raw.v !== 1) return { v: 1, on: false, created: [], sent: [] };
  const created = Array.isArray(raw.created) ? raw.created.filter((t): t is number => typeof t === "number" && Number.isFinite(t)).slice(-ASK_DAY_MAX * 2) : [];
  const sent = Array.isArray(raw.sent) ? raw.sent.filter((e): e is TrailEntry => isObj(e) && typeof e.outId === "string" && typeof e.askId === "string"
    && typeof e.sid === "string" && typeof e.to === "string" && typeof e.at === "number")
    .map((e) => ({ outId: e.outId, askId: e.askId, sid: e.sid, to: e.to, at: e.at,
      ...(e.mode === "typed" || e.mode === "agent" || e.mode === "approved" ? { mode: e.mode } : {}), ...(e.command === true ? { command: true } : {}),
      ...(typeof e.returned === "number" && Number.isFinite(e.returned) ? { returned: e.returned } : {}),
      ...(e.agent === "claude" || e.agent === "codex" ? { agent: e.agent } : {}), ...(e.asUpdate === true ? { asUpdate: true } : {}),
      ...(typeof e.bound === "number" && Number.isFinite(e.bound) ? { bound: e.bound } : {}) }))
    .slice(-TRAIL_MAX) : [];
  // Kept as it was written (a rollback to 2.9 reads it); 2.10 never reads it for answers.
  const answerProvider = raw.answerProvider === "codex" || raw.answerProvider === "claude" || raw.answerProvider === "auto" ? raw.answerProvider : undefined;
  const updateAsked: Record<string, number> = {};
  if (isObj(raw.updateAsked)) for (const [k, v] of Object.entries(raw.updateAsked)) if (typeof v === "number" && Number.isFinite(v) && Object.keys(updateAsked).length < 500) updateAsked[k] = v;
  return { v: 1, on: raw.on === true, ...(answerProvider ? { answerProvider } : {}), created, sent, ...(Object.keys(updateAsked).length ? { updateAsked } : {}) };
}

/** The approval mode of a session for `ask --check` (§10.4): a Claude Code session in a mode with the window. `superagent`
 *  (§21): the session is the Superagent's day session opened in `auto`, whose profile asks before every question. */
export function approvalOf(s: { agent: "claude" | "codex"; permissionMode?: string | null } | undefined, superagent = false): "claude-dialog" | "people" {
  return s?.agent === "claude" && !!s.permissionMode && (DIALOG_MODES.has(s.permissionMode) || (superagent && s.permissionMode === "auto"))
    ? "claude-dialog" : "people";
}

/** Where an answer of this session goes (§4.4): back as text only in a safe mode (§21: or the Superagent in `auto`). */
export function returnsOf(s: { permissionMode?: string | null } | undefined, superagent = false): "text" | "people" {
  return !!s?.permissionMode && (SAFE_RETURN_MODES.has(s.permissionMode) || (superagent && s.permissionMode === "auto")) ? "text" : "people";
}
