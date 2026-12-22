/** Multiplayer (experimental, off by default): assembly of the core package.
 *
 *  Lives only in daemon mode with a supervisor on stdin; switched on and off only by the `multiplayer.state` frame.
 *  Disabled = the entrance socket is closed, the sender queue is stopped and every `/api/multiplayer/*` route answers
 *  404; state on disk stays. The clock is injected (tests run 10 min and 24 h on a fake clock).
 *
 *  Installation key (`keyPolicy`): `"supervisor-only"` = the key comes only from the app (frame `multiplayer.key`, in
 *  memory, never on disk); without it the feature stays off. `"file-ok"` = `identity.json` in the directory, only for
 *  cores built directly in tests. The real service always uses `"supervisor-only"`.
 *
 *  Role `own` (`ownReady`, seals): with `"supervisor-only"` a role and the switch `ownControl` count only when the key
 *  came from the app and they carry a seal of that key (`own-seal.ts`); only the app process may raise them (local
 *  routes, 403 `app-only`). With `"file-ok"` the older sandbox behaviour stays (no seals).
 *
 *  Seals of pairs and content (`"supervisor-only"`): a pair counts as trusted only with a seal of the installation key
 *  over its id, key, login and address, and a question, an answer or a decline reason read from disk leaves this Mac
 *  only with the seal this service made when it wrote it (at the human's gesture, or when it saved the agent's answer). Raising trust is written first and takes effect only once it is on
 *  disk (503 `not-saved` otherwise); lowering takes effect at once.
 *
 *  3.0: only Macs of one person are paired, and only prompts between them travel. A question of another person (a build
 *  before 3.0) is refused at the entrance with `not-accepting`; pairs with other people are copied and taken away once
 *  (`retirePeople`).
 *
 *  Etap 5 (connecting without a link): `nearby` tells which Macs of a list (the app reads them from `tailscale status`)
 *  answer as modularOS, by the key route (`GET key`, a key proven at that address) or, for an older build, its agent
 *  card. A trust change may carry the Tailscale identity the app confirmed (`identity`, `tsLogin`): the service then
 *  proves the key at the pair's address again and compares the login before anything changes (409
 *  `identity-unconfirmed` otherwise, nothing changed). The human's click (`HumanApproval` from the app) is still
 *  required. */
import { randomBytes } from "node:crypto";
import { lstat, rm } from "node:fs/promises";
import { join } from "node:path";
import type { AgentCard } from "@a2a-js/sdk";
import { A2A_BASE_PATH, A2A_VERSION, BYE_OWED_MS, EXT_MP, EXT_OWN, EXT_SIG, FILES, MP_PROTOCOL, MP_PROTOCOL_MIN, OUTBOX_TTL_MS, OWED_RETRY_FIRST_MS,
  OWN_PEER_TIMEOUT_MS, RETRY_MAX_MS, RUNNER_TICK_MS, KEY_PROOF_MS, NEARBY_PROBE_MS } from "./constants";
import { OutboundError } from "./outbound";
import { parseMultiplayerFrame, parseMultiplayerKeyFrame, type MultiplayerStateFrame } from "./frames";
import { ensurePrivateDir } from "./fsx";
import { MpJournal } from "./journal";
import { NonceCache } from "./nonce-cache";
import { PeerClient, type ConnectTarget, type KeyProof, type PeerResult } from "./peer-client";
import { PeerGate, type PeerGateStatus } from "./peer-gate";
import { canonicalHash, MultiplayerRequestHandler } from "./request-handler";
import { newMessageId, OutboxRunner } from "./outbox-runner";
import { keyWords, loadFileSigner, retireIdentityFile, signerFromJwk, type RetireOutcome, type Signer } from "./signer";
import { contentSealValid, expectSealValid, ownControlSealValid, ownGrantValid, pairSealCheck, sealContent, sealExpect, sealOwnControl, sealOwnGrant, sealPair,
  type ContentSubject } from "./own-seal";
import { sha256hex } from "./signature";
import { MultiplayerStore } from "./store";
import { FileTrustStore, HumanApproval, TrustError, type PeerChange, type TrustStore } from "./trust-store";
import { archivePeopleFiles } from "./people-archive";
import { needsUpdate, sameLogin, type TailscaleIdentityInput } from "./schema";
import { LiveHub } from "./live-hub";
import { LiveWatcher } from "./live-client";
import { INBOUND_TERMINAL, OUTBOUND_TERMINAL, type AttachmentRecord, type InboundTask, type JournalEvent, type JwkP256, type MpConfig, type OutboundTask, type PeerRecord,
  type RemovalRecord, type RequestKind } from "./types";

type LogFn = (event: string, fields?: Record<string, string | number | boolean | null>) => void;

/** Where the installation key may come from (see the file header). */
export type KeyPolicy = "supervisor-only" | "file-ok";

/** Outcome of a key frame; every value except `ok` is a class for the log, never the key itself. */
export type KeyFrameOutcome = "ok" | "key-unwanted" | "key-again" | "key-late" | "bad";

export interface MultiplayerCoreOptions {
  /** `<dockDir>/multiplayer` */
  dir: string;
  /** `DockPaths.peerPort`; null = the entrance never opens (`no-port`). */
  peerPort: number | null;
  /** Local http addresses on test ports are accepted (custom MC_DOCK_DIR). It does not decide where the key comes from. */
  sandbox: boolean;
  /** Default: `"file-ok"` only when `sandbox === true`, otherwise `"supervisor-only"`. `dockd` always passes `"supervisor-only"`. */
  keyPolicy?: KeyPolicy;
  version: string;
  now?: () => number;
  log?: LogFn;
  /** Tests: where to connect for a peer address (stand-in for `tailscale serve`). */
  connect?: (address: string) => ConnectTarget;
  /** Tests: a ready signer instead of `identity.json` (with `"supervisor-only"` it does not count as a key from the app). */
  signer?: Signer;
  /** Timer period of the sender queue and expiry sweep (0 = no timers; tests call `tick()`). */
  tickMs?: number;
  /** Live view (stage 1b). false = behave as a stage-1 node: no streaming in the card, entrance answers
   *  UnsupportedOperation, no subscriptions as a sender (tests of backward compatibility). Default true. */
  liveView?: boolean;
  /** Tests: shorter live view timings. */
  liveTimings?: { hbMs?: number; connMaxMs?: number; silenceMs?: number; reconnectMs?: number };
}

export interface MultiplayerEvents {
  onPeer?: (ev: string, p: PeerRecord) => void;
  /** The supervisor frame switched the feature on (the flow package starts its parts lazily here). */
  onEnabled?: () => void;
  /** Stage 1c: an own-prompt arrived already approved (the flow starts the hand-off). */
  onOwnPrompt?: (t: InboundTask) => void;
  /** The sender canceled an inbound task (the flow drops grants and interrupts a working own-prompt). */
  onCanceled?: (before: InboundTask, after: InboundTask) => void;
  /** Trust may have gone down (a pair changed, or `ownControl` was turned off): the flow ends every approved request
   *  that may no longer run here (`inboundPermitted`). */
  onTrustLowered?: () => Promise<unknown>;
  /** A request that may have reached a session was closed because its pair lost trust (the flow sends Esc). */
  onClosed?: (before: InboundTask) => void;
}

export interface NewOutbound {
  peerId: string;
  kind: RequestKind;
  quote: string;
  attachment: AttachmentRecord | null;
  returnTo: string | null;
  /** Name of the `returnTo` session at the preview (display only). */
  returnName?: string | null;
  depth?: number;
  chainParent?: string | null;
  referenceTaskIds?: string[];
  /** Chain: login of the person who asked us (the owner of the parent inbound task). */
  parentLogin?: string | null;
  /** own-prompt (stage 1c): the session on the target Mac. */
  ownSid?: string | null;
  /** `update`: a request to update modularOS (a question to the person; see `OutboundTask.note`). */
  note?: "update" | null;
  /** Etap 3: fragments the mask hid at the preview (see `OutboundTask.hidden`). */
  hidden?: number;
}

export class MultiplayerCore {
  readonly events: MultiplayerEvents = {};
  signer!: Signer;
  trust!: FileTrustStore;
  store!: MultiplayerStore;
  nonces!: NonceCache;
  journal!: MpJournal;
  handler!: MultiplayerRequestHandler;
  gate!: PeerGate;
  client!: PeerClient;
  runner!: OutboxRunner;
  /** Live view: recipient buffer and streams (null on a stage-1 node). */
  hub: LiveHub | null = null;
  /** Live view: sender subscriptions (null on a stage-1 node). */
  watcher: LiveWatcher | null = null;
  /** Stage 1c: agents of this Mac for another Mac of ours with the role `own` (set by the flow; rows without content). */
  ownAgents: (() => unknown[]) | null = null;
  private frame: MultiplayerStateFrame | null = null;
  private sweep: ReturnType<typeof setInterval> | null = null;
  private readonly now: () => number;
  private readonly log: LogFn;
  private ready: Promise<void> | null = null;
  /** Inbound tasks lowered in this process but not yet on disk (a stop), as they are on disk, with the inbox mark of
   *  the change: the other side reads this copy until a write of inbox.json taken after the change lands (the retry,
   *  or any other write), so it never reads a change a restart would undo. */
  readonly heldInbound = new Map<string, { before: InboundTask; mark: number }>();
  /** Inbound answers and decline reasons read from disk without a valid seal: never handed to the other side. */
  private readonly unsealedIn = new Set<string>();
  readonly keyPolicy: KeyPolicy;
  /** Key from the app's frame (memory only). */
  private appSigner: Signer | null = null;
  private keyFrameSeen = false;
  private retired: Exclude<RetireOutcome, "none"> | null = null;
  /** Removal of an old key file, started by the key frame; `init()` waits for it (the state frame may follow at once). */
  private retiring: Promise<void> = Promise.resolve();

  constructor(private readonly o: MultiplayerCoreOptions) {
    this.now = o.now ?? Date.now;
    this.log = o.log ?? (() => undefined);
    this.keyPolicy = o.keyPolicy ?? (o.sandbox === true ? "file-ok" : "supervisor-only");
  }

  /** The installation key came from the app with the supervisor frame. */
  get keyFromApp(): boolean { return this.appSigner !== null; }

  /** A key is available for `init()`: the app's key, a test signer, or (only with `"file-ok"`) the file. */
  private get hasKey(): boolean { return this.keyPolicy === "file-ok" || this.appSigner !== null || this.o.signer !== undefined; }

  /** Supervisor frame `multiplayer.key` (raw object after JSON.parse). Accepted once, only with `"supervisor-only"`,
   *  only before the core is initialised. An old `identity.json` is removed (never imported). Logs carry the class only. */
  async acceptKey(raw: Record<string, unknown>): Promise<KeyFrameOutcome> {
    const out = await this.takeKey(raw);
    if (out !== "ok") this.log("mp.key.skipped", { why: out });
    return out;
  }

  private async takeKey(raw: Record<string, unknown>): Promise<KeyFrameOutcome> {
    if (this.keyPolicy !== "supervisor-only") return "key-unwanted";
    if (this.keyFrameSeen) return "key-again";
    this.keyFrameSeen = true;
    const f = parseMultiplayerKeyFrame(raw);
    const s = f ? signerFromJwk(f.jwk) : null;
    if (!s) return "bad";
    if (this.ready) return "key-late";
    this.appSigner = s;
    this.log("mp.key.accepted", { keyId: s.keyId() });
    this.retiring = retireIdentityFile(this.o.dir).then((r) => {
      if (r === "none") return;
      this.retired = r;
      this.log(r === "failed" ? "mp.identity.retire-failed" : "mp.identity.retired", r === "failed" ? {} : { kind: r });
    });
    await this.retiring;
    return "ok";
  }

  init(): Promise<void> {
    // Without a key nothing is built and nothing is remembered: a later key frame can still start the core.
    if (!this.ready && !this.hasKey) return Promise.reject(new Error("mp-no-key"));
    if (this.ready) return this.ready;
    const run = (async () => {
      await this.retiring;
      await ensurePrivateDir(this.o.dir);
      const onErr = () => this.log("mp.store.write-failed");
      this.signer = this.keyPolicy === "file-ok"
        ? this.o.signer ?? await loadFileSigner(this.o.dir, this.now)
        : (this.appSigner ?? this.o.signer)!;
      this.trust = new FileTrustStore(this.o.dir, this.now, onErr);
      this.store = new MultiplayerStore(this.o.dir, this.now, onErr);
      this.nonces = new NonceCache(this.o.dir, this.now, onErr);
      const signer = this.signer;
      // Addresses on local test ports are read from the file only in a sandbox.
      this.trust.sandbox = this.o.sandbox;
      // The key an invite expects is kept on disk only under a seal of the installation key (every core has one), so a file
      // edit never makes a pair active without the code comparison, and a restart before the answer keeps it.
      this.trust.expectSealer = { seal: (e) => sealExpect(signer, e, this.now()), check: (e, seal) => expectSealValid(signer, e, seal) };
      if (this.sealed) {
        // Only the seal of the pair proves its address. The role seal binds the key and login, never the address, so it
        // never stands in for a pair seal that is missing or does not match: such a pair waits for the code comparison.
        this.trust.sealer = { seal: (p) => sealPair(signer, p, this.now()), check: (p) => pairSealCheck(signer, p) };
        this.trust.appOnly = true;
      }
      await Promise.all([
        this.trust.load(this.sealed ? (p) => ownGrantValid(signer, p) : undefined),
        this.store.load(this.sealed ? (c) => ownControlSealValid(signer, c.ownControlSeal) : undefined),
        this.nonces.load()]);
      this.journal = new MpJournal(this.o.dir, this.now);
      this.handler = new MultiplayerRequestHandler({ store: this.store, journal: this.journal, card: () => this.card(), now: this.now,
        onOwnPrompt: (t) => this.events.onOwnPrompt?.(t),
        onCanceled: (b, a) => this.events.onCanceled?.(b, a),
        share: (t) => ({ answer: this.answerShareable(t), decline: this.declineShareable(t) }), shown: (t) => this.unsavedInbound(t.id) ?? t });
      const live = this.o.liveView !== false;
      const lt = this.o.liveTimings ?? {};
      if (live) {
        this.hub = new LiveHub({ signer: this.signer, store: this.store, trust: this.trust, journal: this.journal, now: this.now, log: this.log,
          ...(lt.hbMs ? { hbMs: lt.hbMs } : {}), ...(lt.connMaxMs ? { connMaxMs: lt.connMaxMs } : {}) });
        const hub = this.hub;
        this.store.onInboundChange = (t) => hub.onTaskChange(t);
      }
      this.trust.onChange = () => { this.hub?.revalidate(); this.trustLowered(); };
      this.gate = new PeerGate({ live: this.hub, port: this.o.peerPort, signer: this.signer, trust: this.trust, nonces: this.nonces, handler: this.handler,
        card: () => this.card(), config: () => this.store.config(), sandbox: this.o.sandbox, now: this.now, log: this.log,
        ownReady: () => this.ownReady, ownRole: (p) => this.ownRoleValid(p), ownControl: () => this.ownControlOn,
        selfLogin: () => this.selfLogin, ownAgents: () => this.ownAgents?.() ?? [],
        recordInvite: (input) => this.recordInvite(input), completeInvite: (id, login, key, inv, ver) => this.completeInvite(id, login, key, inv, ver),
        onBye: (p) => this.peerGone(p), removedFor: (login, keyId) => this.trust.removedFor(login, keyId),
        repairOf: (inv, keyId, login, address) => this.trust.repairOf(inv, keyId, login, address), finishRepair: (p) => this.finishRepair(p.peerId),
        rejoin: (p, inviteId) => this.rejoin(p.peerId, inviteId),
        onPeerEvent: (ev, p) => { void this.journal.append({ ev: `peer.${ev}`, side: "peer", peer: { login: p.login, displayName: p.displayName } }); this.events.onPeer?.(ev, p); } });
      this.client = new PeerClient({ signer: this.signer, now: this.now, ...(this.o.connect ? { connect: this.o.connect } : {}) });
      this.runner = new OutboxRunner({ store: this.store, trust: this.trust, client: this.client, journal: this.journal, now: this.now, log: this.log,
        onUpdate: () => { this.watcher?.sync(); }, repair: (p) => this.offerKey(p), active: () => this.enabled,
        autoRepair: (p) => this.autoRepair(p) });
      if (live) {
        this.watcher = new LiveWatcher({ store: this.store, trust: this.trust, client: this.client, journal: this.journal, now: this.now, log: this.log,
          poke: (id) => this.runner.wake(id), ...(lt.silenceMs ? { silenceMs: lt.silenceMs } : {}), ...(lt.reconnectMs ? { reconnectMs: lt.reconnectMs } : {}) });
      }
      if (this.retired) {
        const kind = this.retired;
        void this.journal.append(kind === "failed" ? { ev: "identity.file-retire-failed", side: "peer" }
          : { ev: "identity.file-retired", side: "peer", content: { reason: kind } });
      }
      this.recover();
    })();
    // A failed start is not remembered: once its cause is gone the next frame builds everything again (the entrance
    // opens only after a start that succeeded).
    this.ready = run;
    run.catch(() => { if (this.ready === run) this.ready = null; });
    return run;
  }

  /** Restart rules (plan §6.3) for what the core owns: an approved request without a confirmed hand-off to the
   *  agent is FAILED (`not-confirmed` once its prompt went to a session, else `recipient-restarted`; never send twice); a request of a pair that no longer exists is
   *  closed; content read from disk without the seal of the gesture never leaves (sealed cores). Every outgoing task
   *  not yet ended is checked (its seal binds the session an answer may go to, `returnTo`): without a valid seal it
   *  ends `failed`, reason `unsealed`; an answer waiting for its hand-off stays a card. */
  private recover(): void {
    for (const t of this.store.listInbound()) {
      if (t.state === "allowed") {
        // A prompt already handed to a session may be in its terminal: the sender reads "not confirmed", not a
        // restart that implies nothing happened.
        const reached = !!t.handedOffAt;
        this.store.updateInbound(t.id, { state: "failed", reason: reached ? "not-confirmed" : "recipient-restarted" }, { expectState: "allowed" });
      } else if (!INBOUND_TERMINAL.has(t.state) && !this.trust.byId(t.peerId)) {
        this.closeInbound(t, "pair-removed");
      }
      if (this.sealed && t.answer && !this.contentValid({ taskId: t.id, peerId: t.peerId, field: "answer", hash: sha256hex(t.answer.text) }, t.answerSeal)) this.unsealedIn.add(`a:${t.id}`);
      if (this.sealed && t.declineText && !this.contentValid({ taskId: t.id, peerId: t.peerId, field: "decline", hash: sha256hex(t.declineText) }, t.declineSeal)) this.unsealedIn.add(`d:${t.id}`);
    }
    if (this.sealed) {
      for (const t of this.store.listOutbound()) {
        const waiting = t.state === "answered" && t.delivery === "pending";
        if ((OUTBOUND_TERMINAL.has(t.state) && !waiting) || this.contentValid(this.outSubject(t), t.seal)) continue;
        if (waiting) this.store.updateOutbound(t.id, { delivery: "card-only" });
        else this.store.updateOutbound(t.id, { state: "failed", failReason: "unsealed", statusAt: { ...t.statusAt, failed: this.now() } }, { expectState: t.state });
      }
    }
  }

  private contentValid(c: ContentSubject, seal: unknown): boolean {
    return !!this.signer && contentSealValid(this.signer, c, seal as never);
  }

  /** What the seal of an outgoing task binds: its id, pair, the exact content (kind, quote, attachment, chain) and the
   *  session an answer may be typed into (`returnTo`). */
  outSubject(t: Pick<OutboundTask, "id" | "peerId" | "kind" | "quote" | "attachment" | "depth" | "parentLogin" | "returnTo" | "note">): ContentSubject {
    // The attachment is bound by its text, not by the hash stored next to it.
    const attachment = t.attachment ? { ...t.attachment, sha256: sha256hex(t.attachment.text) } : null;
    const content = outContent({ ...t, attachment });
    return { taskId: t.id, peerId: t.peerId, field: "quote", hash: canonicalHash(t.returnTo ? { content, returnTo: t.returnTo } : content) };
  }

  /** Seals a text this service writes for the other side: at the human's gesture, or when the agent's answer is saved
   *  (sealed cores; null otherwise). The seal says that this service wrote it, so a copy edited on disk never leaves. */
  async sealText(taskId: string, peerId: string, field: "answer" | "decline", text: string): Promise<{ v: 1; sealedAt: number; sig: string } | null> {
    return this.sealed ? sealContent(this.signer, { taskId, peerId, field, hash: sha256hex(text) }, this.now()) : null;
  }

  /** Holds the copy of an inbound task as it is on disk, right after it was lowered in memory (`stop`). */
  holdInbound(before: InboundTask): void { this.heldInbound.set(before.id, { before, mark: this.store.mark("inbox") }); }
  /** The held copy while the lowering is not on disk yet; null once any later write of inbox.json carried it. */
  unsavedInbound(id: string): InboundTask | null {
    const h = this.heldInbound.get(id);
    return h && this.store.savedMark("inbox") <= h.mark ? h.before : null;
  }

  /** The answer / decline reason of an inbound task may be handed to the other side (false = read without its seal). */
  answerShareable(t: InboundTask): boolean { return !this.unsealedIn.has(`a:${t.id}`); }
  declineShareable(t: InboundTask): boolean { return !this.unsealedIn.has(`d:${t.id}`); }

  /** Closes a request of a pair that lost trust (removed, or its key replaced): nothing more can be done with it here
   *  and the other side reads it as rejected; an answer not yet read is withheld. */
  closeInbound(t: InboundTask, why: "pair-removed" | "key-changed"): void {
    try {
      if (t.state === "received" || t.state === "answering" || t.state === "answer-ready") {
        this.store.updateInbound(t.id, { state: "declined", reason: why, declineText: null }, { expectState: t.state });
      } else if (t.state === "allowed" || t.state === "working") {
        this.store.updateInbound(t.id, { state: "failed", reason: why }, { expectState: t.state });
        // A prompt that may be in a session's terminal: its turn is interrupted.
        if (t.state === "working" || t.handedOffAt) {
          try { this.events.onClosed?.(t); } catch { /* listener */ }
        }
      } else if (t.state === "answered" && !t.answerReadAt && why === "key-changed") {
        this.store.updateInbound(t.id, { withheld: "key-changed" });
      }
    } catch { /* raced */ }
  }

  get sandbox(): boolean { return this.o.sandbox; }
  /** The role `own` may exist at all: `"file-ok"` (tests), or the installation key came from the app. A test signer
   *  with `"supervisor-only"` does not count (it keeps both refusals, 409 `own-needs-stage-2` and 403 `own-off`). */
  get ownReady(): boolean { return this.keyPolicy === "file-ok" || this.appSigner !== null; }
  /** Seals and the app-only guard apply (never with `"file-ok"`). */
  get sealed(): boolean { return this.keyPolicy === "supervisor-only"; }
  /** The pair has the role `own` and (when sealed) a valid seal of this installation key for its current key. */
  ownRoleValid(p: PeerRecord): boolean {
    if (p.role !== "own") return false;
    return !this.sealed || (!!this.signer && ownGrantValid(this.signer, p));
  }
  /** The switch `ownControl` is on and (when sealed) carries a valid seal of this installation key. */
  get ownControlOn(): boolean {
    const c = this.store?.config();
    if (c?.ownControl !== true) return false;
    return !this.sealed || (!!this.signer && ownControlSealValid(this.signer, c.ownControlSeal));
  }

  /** Gives the role `own` (sealed with the installation key when seals apply). */
  grantOwn(a: HumanApproval, peerId: string, keyId: string): Promise<PeerRecord> {
    const signer = this.signer;
    return this.trust.grantOwn(a, peerId, keyId, this.selfLogin, this.sealed ? (p) => sealOwnGrant(signer, p, this.now()) : undefined);
  }

  /** Settings from the local route. Lowering (`acceptRequests:false`, `ownControl:false`) takes effect
   *  at once; raising (`acceptRequests:true`, `ownControl:true`) counts only once it is on disk (PersistError otherwise,
   *  nothing raised). `ownControl:true` is sealed with the installation key when seals apply. */
  async setConfig(patch: Partial<Pick<MpConfig, "acceptRequests" | "ownControl">>): Promise<MpConfig> {
    const raise: Partial<Pick<MpConfig, "acceptRequests" | "ownControl" | "ownControlSeal">> = {};
    const lower: Partial<Pick<MpConfig, "acceptRequests" | "ownControl">> = {};
    for (const [k, v] of Object.entries(patch) as [keyof typeof patch, boolean][]) {
      if (v === true && (k === "acceptRequests" || k === "ownControl")) raise[k] = true;
      else if (v !== undefined) lower[k] = v;
    }
    if (Object.keys(lower).length) this.store.setConfig(lower);
    if (lower.ownControl === false) this.trustLowered();
    if (!Object.keys(raise).length) return this.store.config();
    if (raise.ownControl && this.sealed) raise.ownControlSeal = await sealOwnControl(this.signer, this.now());
    return this.store.commitConfig(raise);
  }
  get enabled(): boolean { return this.frame?.enabled === true; }
  get selfAddress(): string | null { return this.frame?.selfAddress ?? null; }
  get displayName(): string { return this.frame?.displayName ?? "modularOS"; }
  /** Tailscale login of this Mac from the supervisor frame (stage 1c); null = the role `own` is impossible. */
  get selfLogin(): string | null { return this.frame?.selfLogin ?? null; }
  get gateStatus(): PeerGateStatus { return this.gate?.status ?? "off"; }

  /** Supervisor frame (raw object after JSON.parse); bad shape = ignored. Frames apply one after another: opening the
   *  entrance waits for the socket, and a later "off" must not finish before an earlier "on" (the last intent wins). */
  acceptFrame(raw: Record<string, unknown>): Promise<boolean> {
    const run = this.frames.then(() => this.applyFrame(raw));
    this.frames = run.catch(() => undefined);
    return run;
  }
  private frames: Promise<unknown> = Promise.resolve();

  private async applyFrame(raw: Record<string, unknown>): Promise<boolean> {
    const f = parseMultiplayerFrame(raw, { sandbox: this.o.sandbox });
    if (!f) { this.log("mp.frame.bad"); return false; }
    if (this.frame && f.n <= this.frame.n) { this.log("mp.frame.stale"); return false; }
    if (!this.ready && !this.hasKey) {
      // No key from the app: the feature stays off whatever the frame says (routes 404, nothing on disk).
      if (f.enabled) this.log("mp.no-key");
      this.frame = { ...f, enabled: false };
      this.log("mp.state", { enabled: false, gate: this.gateStatus });
      return true;
    }
    await this.init();
    this.frame = f;
    if (f.selfLogin) await this.retirePeople(f.selfLogin);
    if (f.enabled) {
      this.watcher?.resume();
      if (!this.store.config().entranceHeld) await this.gate.open(f.selfAddress);
      if (!this.runner.running && this.o.tickMs !== 0) this.runner.start(this.o.tickMs ?? RUNNER_TICK_MS);
      try { this.events.onEnabled?.(); } catch { /* listener */ }
      if (!this.sweep && this.o.tickMs !== 0) {
        this.sweep = setInterval(() => { void this.tickExtras(); }, this.o.tickMs ?? RUNNER_TICK_MS);
        this.sweep.unref?.();
      }
    } else {
      if (this.store.config().entranceHeld) this.store.setConfig({ entranceHeld: undefined });
      await this.disable();
    }
    this.log("mp.state", { enabled: f.enabled, gate: this.gate.status });
    return true;
  }

  /** Stops that a lowering started, until each has an outcome (tests wait on it; the lowering itself counts at once). */
  lowering: Promise<unknown> = Promise.resolve();
  private trustLowered(): void {
    const run = this.events.onTrustLowered?.();
    if (run) this.lowering = Promise.all([this.lowering, run.catch(() => undefined)]);
  }

  /** 3.0 pairs only Macs of one person. Pairs with other people (an account other than this Mac's; a Mac with the role
   *  `own` always stays), the invite links and the open requests between people are taken away once this Mac's own
   *  account is known; everything is copied first (`archive-2.x`), and without that copy nothing is touched (the next
   *  frame tries again). The other Macs get the ordinary disconnect notice. With no pair left the entrance stays closed
   *  (`entranceHeld`). */
  private async retirePeople(self: string): Promise<void> {
    const people = this.trust.list().filter((p) => p.role !== "own" && (p.login ? !sameLogin(p.login, self) : p.viaLink === true || (!!p.tsLogin && !sameLogin(p.tsLogin, self))));
    const links = join(this.o.dir, FILES.links);
    const asksIn = this.store.listInbound().filter((t) => t.kind !== "own-prompt" && !INBOUND_TERMINAL.has(t.state));
    const asksOut = this.store.listOutbound().filter((t) => t.kind !== "own-prompt" && !OUTBOUND_TERMINAL.has(t.state));
    if (!people.length && !asksIn.length && !asksOut.length && !(await lstat(links).catch(() => null))) return;
    try {
      await Promise.all([this.trust.flush(), this.store.flush()]);
      await archivePeopleFiles(this.o.dir);
      for (const p of people) {
        this.trust.retire(p.peerId, this.now() + BYE_OWED_MS);
        this.journalPeer("peer.retired", p);
      }
      for (const t of asksIn) this.closeInbound(t, "pair-removed");
      for (const t of asksOut) this.store.updateOutbound(t.id, { state: "failed", failReason: "pair-removed", statusAt: { ...t.statusAt, failed: this.now() } });
      if (people.length) this.store.setConfig({ peopleRetired: true, ...(this.trust.list().length ? {} : { entranceHeld: true }) });
      await Promise.all([this.trust.persist(), this.store.persistInbox(), this.store.persistOutbox(), this.store.persistConfig()]);
      await rm(links, { force: true });
      this.log("mp.people.retired", { peers: people.length });
    } catch { this.log("mp.people.retire-failed"); }
  }

  /** An accepted prompt may still go to (or keep working in) a session of this Mac: its pair is trusted and active, with
   *  the role `own`, the switch `ownControl` on and the login of this Mac, as the gate asks on arrival. Checked right
   *  before every hand-off and whenever trust may have gone down. */
  inboundPermitted(t: InboundTask): boolean {
    const p = this.trust?.byId(t.peerId);
    if (!p || p.untrusted || !p.key) return false;
    return t.kind === "own-prompt" && p.state === "active" && this.ownRoleValid(p) && this.ownControlOn && !!this.selfLogin && p.login === this.selfLogin;
  }

  private async disable(): Promise<void> {
    this.runner?.stop();
    this.watcher?.stopAll();
    this.hub?.closeAll();
    if (this.sweep) clearInterval(this.sweep);
    this.sweep = null;
    await this.gate?.close();
  }

  /** One manual step (tests and timers): sender queue, expiry of waiting requests, owed pairing messages. */
  async tick(): Promise<void> {
    if (!this.enabled) return;
    await this.runner.tick();
    await this.runner.settled();
    await this.tickExtras();
  }

  private async tickExtras(): Promise<void> {
    if (!this.enabled) return;
    this.watcher?.sync();
    for (const t of this.store.listInbound()) {
      if (t.state === "received" || t.state === "answering" || t.state === "answer-ready") { try { this.handler.expireIfDue(t); } catch { /* raced */ } }
    }
    await this.owed();
  }

  /** Owed pairing messages that failed: when each may be tried again and the pause before that (memory only; a
   *  restart tries at once). */
  private readonly owedNext = new Map<string, { at: number; wait: number }>();
  private owing: Promise<void> | null = null;
  /** Why the last try of an owed message failed (memory only, by the same key). */
  private readonly owedWhy = new Map<string, "unreachable" | "clock-skew" | "key-changed">();
  /** Owed messages on the way now (same keys): a route and the owed pass never send two copies at once. */
  private readonly sending = new Set<string>();

  /** One owed message sent while no other copy of it is on the way; its outcome is remembered. */
  private async sendOnce<R extends string>(key: string, send: () => Promise<R>): Promise<R> {
    this.sending.add(key);
    try {
      const r = await send();
      if (r === "unreachable" || r === "clock-skew" || r === "key-changed") this.owedWhy.set(key, r as "unreachable" | "clock-skew" | "key-changed");
      else this.owedWhy.delete(key);
      return r;
    } finally { this.sending.delete(key); }
  }

  /** Pairing messages we owe the other Mac (kept in the pair record, so a restart retries them too). One pass at a
   *  time: a timer tick while a pass waits on the network joins that pass. */
  private owed(): Promise<void> {
    this.owing ??= this.owedPass().finally(() => { this.owing = null; });
    return this.owing;
  }

  /** One owed message: skipped until its next try; each failure doubles the pause, up to RETRY_MAX_MS. */
  private async owedTry(key: string, send: () => Promise<string>): Promise<boolean> {
    const b = this.owedNext.get(key);
    if ((b && this.now() < b.at) || this.sending.has(key)) return false;
    if ((await this.sendOnce(key, send)) === "ok") { this.owedNext.delete(key); return true; }
    const wait = b ? Math.min(b.wait * 2, RETRY_MAX_MS) : OWED_RETRY_FIRST_MS;
    this.owedNext.set(key, { at: this.now() + wait, wait });
    return false;
  }

  private async owedPass(): Promise<void> {
    try { await this.owedSend(); } finally { this.owedPrune(); }
  }

  /** Pauses are kept only for messages still owed: a debt that expired, was paid or whose pair is gone drops its entry. */
  private owedPrune(): void {
    const owes = (key: string): boolean => {
      const sep = key.indexOf(":");
      const kind = key.slice(0, sep), id = key.slice(sep + 1);
      if (kind === "bye") return this.trust.removals().some((r) => r.keyId === id && !!r.byeOwedUntil);
      const p = this.trust.byId(id);
      return !!(kind === "accept" ? p?.owedAcceptUntil : p?.owedInviteUntil);
    };
    for (const key of [...this.owedNext.keys()]) if (!owes(key)) this.owedNext.delete(key);
    for (const key of [...this.owedWhy.keys()]) if (!owes(key)) this.owedWhy.delete(key);
  }

  private async owedSend(): Promise<void> {
    const now = this.now();
    // Each pair is read again before its message: a send to another pair may wait on the network meanwhile, and the
    // feature may be switched off then (nothing more goes out). A pair read without its seal gets nothing: its
    // address is not proven.
    for (const { peerId } of this.trust.list()) {
      if (!this.enabled) return;
      const p = this.trust.byId(peerId);
      if (!p || p.untrusted) continue;
      if (p.owedAcceptUntil) {
        if (now > p.owedAcceptUntil || !p.key || (p.state !== "active" && p.state !== "paused")) this.trust.setOwed(p.peerId, { owedAcceptUntil: null });
        else if (await this.owedTry(`accept:${p.peerId}`, () => this.sendAccept(p.peerId))) this.trust.setOwed(p.peerId, { owedAcceptUntil: null });
      }
      const q = this.trust.byId(peerId);
      if (!this.enabled) return;
      if (q?.owedInviteUntil && q.repairInviteId && q.key && (q.state === "active" || q.state === "paused")) {
        // Etap 1: a person's Reconnect that did not reach the other Mac yet (sent again without the repair header).
        if (now > q.owedInviteUntil) this.trust.setOwed(peerId, { owedInviteUntil: null });
        else if (await this.owedTry(`invite:${peerId}`, async () => {
          const st = await this.sendRepair(peerId, { repair: false });
          return st === "unreachable" ? "unreachable" : "ok";
        })) this.trust.setOwed(peerId, { owedInviteUntil: null });
      } else if (q?.owedInviteUntil && !q.untrusted) {
        if (now > q.owedInviteUntil || q.state !== "invited-out") this.trust.setOwed(peerId, { owedInviteUntil: null });
        else if (await this.owedTry(`invite:${peerId}`, () => this.sendInvite(q))) this.trust.setOwed(peerId, { owedInviteUntil: null });
      }
    }
    // Etap 1: disconnect notices still owed to Macs whose pair a person removed here (until BYE_OWED_MS after Remove).
    for (const r of this.trust.removals()) {
      if (!this.enabled) return;
      if (!r.byeOwedUntil || !r.key) continue;
      if (now > r.byeOwedUntil) {
        this.trust.setByeOwed(r.keyId, r.login, null);
        this.journalPeer("peer.bye-sent", { login: r.login, displayName: "" }, undefined, "dropped");
        continue;
      }
      const key = r.key;
      await this.owedTry(`bye:${r.keyId}`, () => this.sendBye({ ...r, key }, false));
    }
  }

  card(): AgentCard {
    const url = `${this.selfAddress ?? "http://127.0.0.1"}${A2A_BASE_PATH}`;
    return {
      name: "modularOS Multiplayer",
      description: "Macs of one person, paired on the same Tailscale network.",
      version: this.o.version, provider: undefined,
      supportedInterfaces: [{ url, protocolBinding: "HTTP+JSON", protocolVersion: A2A_VERSION, tenant: "" }],
      capabilities: { streaming: false, pushNotifications: false, extendedAgentCard: false, extensions: [
        { uri: EXT_MP, required: true, description: "Request kind, sender quote, approval and timing.", params: undefined },
        { uri: EXT_SIG, required: true, description: "Authentication: an RFC 9421 request signature with a P-256 key pinned at pairing, sent through the Tailscale network (tailscale serve adds the caller identity). Unsigned requests are refused.", params: undefined },
        { uri: EXT_OWN, required: false, description: `A prompt from another Mac of the same person (same login, pinned key, role given by a human on this Mac). Required on such a message; never used between people.${
          this.hub ? " Its live view events (signed per event) are read with tasks/{id}:subscribe." : ""}`, params: undefined },
      ] },
      // Authentication is not one of the A2A security schemes (it is not mTLS, an API key, OAuth or an
      // Authorization header): the tailnet identity added by `tailscale serve` plus the required request-signature
      // extension. Declaring a scheme here would misdescribe it, so none is declared.
      securitySchemes: {},
      securityRequirements: [],
      defaultInputModes: ["text/plain"],
      defaultOutputModes: ["text/plain"],
      skills: [
        { id: "own-prompt", name: "Prompt from your other Mac", description: "A prompt from another Mac of the same person, for a session chosen there.", tags: ["multiplayer"], examples: [], inputModes: [], outputModes: [], securityRequirements: [] },
      ],
      signatures: [],
    } as AgentCard;
  }

  status(): object {
    const cfg = this.store?.config();
    const inbox = this.store?.listInbound() ?? [];
    const outbox = this.store?.listOutbound() ?? [];
    return {
      enabled: this.enabled, listening: this.gateStatus === "listening", gate: this.gateStatus, selfAddress: this.selfAddress,
      keyId: this.signer?.keyId() ?? null, words: this.signer ? keyWords(this.signer.publicJwk()) : null,
      acceptRequests: cfg?.acceptRequests ?? true, ownControl: this.store ? this.ownControlOn : false,
      selfLogin: this.selfLogin,
      // This build's protocol number (the other Mac reads it in a header; see `MP_PROTOCOL`).
      protocol: MP_PROTOCOL, protocolMin: MP_PROTOCOL_MIN,
      // 3.0: pairs with other people were taken away here (Settings says so once), and the entrance waits closed because no
      // Mac of this person was left (the app drops its `tailscale serve` entry; off and on, or an invite, opens it).
      peopleRetired: cfg?.peopleRetired === true, entranceHeld: cfg?.entranceHeld === true,
      counts: { peers: this.trust?.list().length ?? 0, inbox: inbox.length, outbox: outbox.length },
    };
  }

  peerView(p: PeerRecord): object {
    // A record read without its seal is shown as waiting for the code comparison (the app offers "confirm" or "remove").
    return { peerId: p.peerId, login: p.login, displayName: p.displayName, address: p.address, state: p.untrusted ? "unconfirmed" : p.state, keyId: p.keyId,
      words: p.key ? keyWords(p.key) : null, candidateKeyId: p.candidateKeyId ?? null, candidateWords: p.candidateKey ? keyWords(p.candidateKey) : null,
      createdAt: p.createdAt, updatedAt: p.updatedAt, version: p.peerVersion ?? null,
      pausedBy: p.pausedBy ?? null,
      // Why a pair waits for the code comparison although it was paired before (`update` / `check`; null otherwise).
      untrustedBy: p.untrusted ? (p.untrustedBy ?? "check") : null,
      // Stage 1c: another Mac of this login ("A new Mac claims to be yours" while invited-in) and its role here.
      role: this.ownRoleValid(p) ? "own" : "person", sameLogin: !!this.selfLogin && p.login === this.selfLogin,
      // The protocol the other Mac last said (null = not yet) and which side must update before the two can talk
      // (`they` / `you`; null = none). The app shows the update request from this, never from comparing versions.
      protocol: p.peerProtocol ?? null, needsUpdate: needsUpdate(p),
      // Etap 1, pair lifecycle: the other Mac said it removed this pair; a repair under way (`auto`: this Mac asks by
      // itself; `waiting-them`: the other person sees a card); whether a person may reconnect it in place.
      gone: !!p.gone, repair: p.repairInviteId ? (p.repairSentAt ? "waiting-them" : "auto") : null,
      canReconnect: !!p.key && !!p.login && (p.state === "active" || p.state === "paused"),
      // Etap 5: an invite from the list of the same network (display only), and an invite the other Mac answered with
      // "key changed" (this Mac was set up again): it waits for their person to trust this Mac's new key.
      ...(p.viaTailnet === true ? { viaTailnet: true } : {}),
      ...(p.state === "invited-out" && this.owedWhy.get(`invite:${p.peerId}`) === "key-changed" ? { trustWait: true } : {}),
      ...(p.state === "invited-in" && !!this.selfLogin && p.login === this.selfLogin ? { notice: "A new Mac claims to be yours." } : {}) };
  }

  private pairBody(inviteId: string): object {
    return { v: 1, displayName: this.displayName, address: this.selfAddress, key: this.signer.publicJwk(), invite: inviteId, version: this.o.version };
  }

  /** One journal line for a change of trust: the event, the pair and who made it (never content). */
  journalPeer(ev: string, p: Pick<PeerRecord, "login" | "displayName"> | null, caller?: JournalEvent["caller"], verdict?: string): void {
    void this.journal.append({ ev, side: "peer", peer: p ? { login: p.login, displayName: p.displayName } : null, ...(caller ? { caller } : {}),
      ...(verdict ? { verdict } : {}) });
  }

  // ── pairing (local routes call these with a HumanApproval; raising trust is on disk before it counts) ──

  async invite(a: HumanApproval, input: { address: string; displayName: string; identity?: TailscaleIdentityInput }, caller?: JournalEvent["caller"]): Promise<{ peer: PeerRecord; delivered: boolean; hint: string | null }> {
    if (!this.selfAddress) throw new TrustError("bad-state");
    // The answer to this invite comes through the entrance: one held closed after the upgrade to 3.0 opens now.
    if (this.store.config().entranceHeld) {
      this.store.setConfig({ entranceHeld: undefined });
      if (this.enabled) await this.gate.open(this.selfAddress);
    }
    // Etap 5: from the list of the same network with the account the app confirmed: the key at that address is proven
    // first (a build without the key route, or no answer, refuses here and nothing is recorded).
    let proven: string | null = null;
    if (input.identity) {
      const pr = await this.client.proveKey(input.address, KEY_PROOF_MS);
      if (pr.kind !== "proven" || pr.keyId === this.signer.keyId()) {
        this.journalPeer("peer.identity-unconfirmed", { login: null, displayName: input.displayName }, caller, pr.kind === "absent" ? "absent" : "no-proof");
        throw new IdentityError();
      }
      proven = pr.keyId;
    }
    const ch = this.trust.planInvite(a, { address: input.address, displayName: input.displayName });
    ch.next.owedInviteUntil = this.now() + OUTBOX_TTL_MS;
    if (proven && input.identity) { ch.next.viaTailnet = true; ch.next.tsLogin = input.identity.tsLogin.toLowerCase(); }
    const p = await this.trust.commit(ch);
    // On disk before the invite leaves: the answer may come after a restart of this service.
    if (proven) await this.trust.expectKey(p.peerId, proven);
    this.trust.forgetRemoval({ address: p.address });
    this.journalPeer("peer.invited-out", { login: null, displayName: p.displayName }, caller, proven ? "tailscale" : undefined);
    this.owedNext.delete(`invite:${p.peerId}`);
    const r = await this.sendOnce(`invite:${p.peerId}`, () => this.sendInvite(p));
    if (r === "ok") this.trust.setOwed(p.peerId, { owedInviteUntil: null });
    return { peer: this.trust.byId(p.peerId) ?? p, delivered: r === "ok", hint: r === "ok" ? null : r };
  }

  /** The pair request of an outgoing invite: "ok", "clock-skew" (the other Mac refused our time only), "key-changed"
   *  (it knows this Mac by another key, this Mac was set up again: its person sees "Trust new key" and, once they click
   *  it, answers this same invite) or "unreachable". */
  private async sendInvite(p: PeerRecord): Promise<"ok" | "clock-skew" | "unreachable" | "key-changed"> {
    const r = await this.client.pair(p.address, this.pairBody(p.inviteId!));
    if (r.kind === "ok") return "ok";
    if (r.kind === "refused" && r.error === "clock-skew") return "clock-skew";
    if ((r.kind === "refused" || r.kind === "error") && r.status === 403
      && (r.kind === "refused" ? r.error : (r.json as { error?: unknown } | null)?.error) === "key-changed") return "key-changed";
    return "unreachable";
  }

  async accept(a: HumanApproval, peerId: string, keyId: string, caller?: JournalEvent["caller"]): Promise<{ peer: PeerRecord; delivered: boolean }> {
    const ch = this.trust.planAccept(a, peerId, keyId);
    ch.next.owedAcceptUntil = this.now() + OUTBOX_TTL_MS;
    const p = await this.trust.commit(ch);
    this.trust.forgetRemoval({ login: p.login, keyId: p.keyId });
    this.journalPeer("peer.accepted", p, caller);
    this.owedNext.delete(`accept:${peerId}`);
    const r = await this.sendOnce(`accept:${peerId}`, () => this.sendAccept(peerId));
    if (r === "ok") this.trust.setOwed(peerId, { owedAcceptUntil: null });
    return { peer: this.trust.byId(peerId) ?? p, delivered: r === "ok" };
  }

  private async sendAccept(peerId: string): Promise<"ok" | "clock-skew" | "unreachable"> {
    const p = this.trust.byId(peerId);
    if (!p || !p.key || !p.inviteId || !this.selfAddress) return "unreachable";
    const r = await this.client.pairAccept(p.address, p.key, this.pairBody(p.inviteId));
    // A verified answer of the pinned key tells the pair's protocol (a hint only).
    if ((r.kind === "ok" || r.kind === "error") && typeof r.protocol === "number") this.trust.noteProtocol(p.peerId, r.protocol, r.protocolMin ?? null);
    if (r.kind === "ok") return "ok";
    return r.kind === "refused" && r.error === "clock-skew" ? "clock-skew" : "unreachable";
  }

  /** The inviting side compared the code of the person who accepted (state `unconfirmed`, or a record read without its seal). */
  async confirmPair(a: HumanApproval, peerId: string, keyId: string, caller?: JournalEvent["caller"], identity?: TailscaleIdentityInput): Promise<PeerRecord> {
    if (identity) await this.checkIdentity(peerId, keyId, identity, caller);
    const p = await this.trust.commit(this.trust.planConfirmPair(a, peerId, keyId));
    this.journalPeer("peer.confirmed", p, caller, identity ? "tailscale" : undefined);
    this.runner?.wakePeer(peerId);
    return p;
  }

  /** A new key of a pair: its open requests and answers not yet read are closed first (the new key never reads what
   *  was asked with the old one), then the key is trusted once it is on disk. */
  async confirmKey(a: HumanApproval, peerId: string, keyId: string, caller?: JournalEvent["caller"], identity?: TailscaleIdentityInput): Promise<PeerRecord> {
    if (identity) await this.checkIdentity(peerId, keyId, identity, caller);
    // Etap 5: the Mac set up again invited this one with its new key: once the key is trusted, that invite is answered.
    const invite = this.trust.byId(peerId)?.candidateInviteId;
    const ch = this.trust.planConfirmKey(a, peerId, keyId);
    if (invite) ch.next.owedAcceptUntil = this.now() + OUTBOX_TTL_MS;
    for (const t of this.store.listInbound()) if (t.peerId === peerId) this.closeInbound(t, "key-changed");
    await this.store.persistInbox();
    const p = await this.trust.commit(ch);
    this.journalPeer("peer.key-confirmed", p, caller, identity ? "tailscale" : undefined);
    if (invite) this.acceptSoon(peerId);
    return p;
  }

  /** The owed `pair/accept` of a pair, sent now in the background (a local route never waits on the other Mac for it);
   *  a failure waits for the owed pass. */
  private acceptSoon(peerId: string): void {
    this.owedNext.delete(`accept:${peerId}`);
    if (!this.enabled) return;
    const run = this.owedTry(`accept:${peerId}`, () => this.sendAccept(peerId))
      .then((ok) => { if (ok) this.trust.setOwed(peerId, { owedAcceptUntil: null }); }, () => undefined);
    this.rejoins = Promise.all([this.rejoins, run]);
  }

  // ── etap 5: the key at an address, the list of Macs on the network, the Tailscale identity ──

  /** Which Macs of a list answer as modularOS: `modularos` (its key proven at that address; the key id comes along),
   *  `older` (no key route, but the agent card of modularOS: a build before etap 5), `none` (anything else, this Mac
   *  itself included). All at once, each within NEARBY_PROBE_MS twice at most. Nothing is recorded. */
  async nearby(addresses: string[]): Promise<{ address: string; state: "modularos" | "older" | "none"; keyId?: string }[]> {
    return Promise.all(addresses.map(async (address) => {
      if (address === this.selfAddress) return { address, state: "none" as const };
      const p = await this.client.proveKey(address, NEARBY_PROBE_MS);
      if (p.kind === "proven") return p.keyId === this.signer.keyId() ? { address, state: "none" as const } : { address, state: "modularos" as const, keyId: p.keyId };
      if (p.kind === "absent") return { address, state: (await this.client.probeCard(address, NEARBY_PROBE_MS)) ? "older" as const : "none" as const };
      return { address, state: "none" as const };
    }));
  }

  /** A fresh proof of the key at a pair's address (`peers/identity`): which key answers there now. */
  async proveAt(peerId: string): Promise<{ peer: PeerRecord; proof: KeyProof }> {
    const p = this.trust.byId(peerId);
    if (!p) throw new TrustError("unknown-peer");
    return { peer: p, proof: await this.client.proveKey(p.address, KEY_PROOF_MS) };
  }

  /** Before a trust change by the Tailscale identity: the login the app's `whois` gave is the pair's login, and the
   *  key proven at the pair's address right now is the key about to be trusted. Anything else: `IdentityError`
   *  (nothing changes; the app goes back to the code comparison). */
  private async checkIdentity(peerId: string, keyId: string, identity: TailscaleIdentityInput, caller?: JournalEvent["caller"]): Promise<void> {
    const p = this.trust.byId(peerId);
    if (!p) throw new TrustError("unknown-peer");
    const proof = sameLogin(p.login, identity.tsLogin) ? await this.client.proveKey(p.address, KEY_PROOF_MS) : null;
    if (!proof || proof.kind !== "proven" || proof.keyId !== keyId) {
      this.journalPeer("peer.identity-unconfirmed", p, caller, !proof ? "login" : proof.kind === "proven" ? "key" : proof.kind === "absent" ? "absent" : "no-proof");
      throw new IdentityError();
    }
  }

  async resume(a: HumanApproval, peerId: string, caller?: JournalEvent["caller"]): Promise<PeerRecord> {
    const p = await this.trust.commit(this.trust.planSetState(a, peerId, "active"));
    this.journalPeer("peer.resumed", p, caller);
    return p;
  }

  /** Removing a pair closes its open requests in the same step (pair-removed); both files are on disk before 200.
   *  Etap 1: a person's Remove of a pair with a key also leaves a removal record and tells the other Mac
   *  (`pair/bye`) in the background, after the local removal: the route never waits on the other Mac. */
  async removePair(a: HumanApproval, peerId: string, caller?: JournalEvent["caller"]): Promise<void> {
    const p = this.trust.byId(peerId);
    if (!p) throw new TrustError("unknown-peer");
    const ev = p.state === "invited-in" && a?.action === "decline" ? "peer.declined" : "peer.removed";
    // What the notice needs, taken before the record goes (its address and pinned key).
    const was = { ...p };
    this.trust.remove(a, peerId);
    for (const t of this.store.listInbound()) if (t.peerId === peerId) this.closeInbound(t, "pair-removed");
    this.journalPeer(ev, p, caller);
    await Promise.all([this.store.persistInbox(), this.trust.persist()]);
    const rec = was.login && was.keyId && was.key ? this.trust.removals().find((r) => r.login === was.login && r.keyId === was.keyId) : undefined;
    // A pair read without its seal has an unproven address: nothing goes there.
    if (rec && was.key && !was.untrusted && this.enabled) {
      const key = was.key;
      const run = this.sendOnce(`bye:${rec.keyId}`, () => this.sendBye({ ...rec, key }, true)).catch(() => undefined);
      this.byes = Promise.all([this.byes, run]);
    }
  }

  /** Disconnect notices on the way (tests wait on it; Remove never does). */
  byes: Promise<unknown> = Promise.resolve();

  /** One disconnect notice to the Mac of a removal record. 200 (the other Mac took it), 403 and 404 (it does not know
   *  this Mac, or an older build without the route) end it; anything else is owed until BYE_OWED_MS after the first
   *  try and sent again from the tick. */
  private async sendBye(r: RemovalRecord & { key: JwkP256 }, first: boolean): Promise<"ok" | "unreachable"> {
    const res = await this.client.bye(r.address, r.key);
    const status = res.kind === "network" ? null : res.status;
    const done = res.kind === "ok" || ((res.kind === "error" || res.kind === "refused") && (status === 403 || status === 404));
    const who = { login: r.login, displayName: "" };
    if (done) {
      if (!first) this.trust.setByeOwed(r.keyId, r.login, null);
      this.journalPeer("peer.bye-sent", who, undefined, res.kind === "ok" ? "delivered" : status === 404 ? "unknown-route" : "refused");
      return "ok";
    }
    if (first) {
      this.trust.setByeOwed(r.keyId, r.login, this.now() + BYE_OWED_MS, r.key);
      this.journalPeer("peer.bye-sent", who, undefined, "owed");
    }
    return "unreachable";
  }

  // ── pair lifecycle (etap 1) ──

  /** Gate: the other Mac removed the pair (`pair/bye`): `gone`, its open requests here closed (`pair-removed`), both
   *  files on disk before the answer (PersistError otherwise; the lowering holds in memory). */
  private async peerGone(p: PeerRecord): Promise<PeerRecord | null> {
    const g = this.trust.markGone(p.peerId);
    for (const t of this.store.listInbound()) if (t.peerId === p.peerId) this.closeInbound(t, "pair-removed");
    await Promise.all([this.store.persistInbox(), this.trust.persist()]);
    return g;
  }

  /** Gate: the other Mac said goodbye and its person now invites this Mac again with the same pinned key: the pair
   *  here takes their invite (`gone` cleared, on disk first) and our `pair/accept` goes from the owed pass (kept for
   *  OUTBOX_TTL_MS, so a restart or a closed entrance retries it). */
  private async rejoin(peerId: string, inviteId: string): Promise<PeerRecord | null> {
    const p = await this.trust.rejoin(peerId, inviteId, this.now() + OUTBOX_TTL_MS);
    if (!p) return null;
    // Sent right away in the background (the inviting side has its invite on disk before it sends `pair`); a failure
    // waits for the owed pass.
    this.owedNext.delete(`accept:${peerId}`);
    if (this.enabled) {
      const run = this.owedTry(`accept:${peerId}`, () => this.sendAccept(peerId))
        .then((ok) => { if (ok) this.trust.setOwed(peerId, { owedAcceptUntil: null }); }, () => undefined);
      this.rejoins = Promise.all([this.rejoins, run]);
    }
    return p;
  }
  /** Answers of `rejoin` on the way (tests wait on it). */
  rejoins: Promise<unknown> = Promise.resolve();

  /** A repair exchange ended with the pinned key: requests that wait for the pair go now. */
  private async finishRepair(peerId: string): Promise<PeerRecord | null> {
    const p = await this.trust.finishRepair(peerId);
    if (p) this.runner?.wakePeer(peerId);
    return p;
  }

  /** The automatic repair of a pair the other Mac no longer knows while this Mac keeps its pinned key (the runner
   *  calls it, at most once per hour and six times a day; only for an active pair, never one that is `gone`, paused or
   *  untrusted). The Mac that
   *  accepted the first pairing sends its `pair/accept` again (also long after the owed window); otherwise, or when
   *  that answer is refused, a `pair` request with the repair header and the pinned key as the key expected. The pair
   *  here stays as it is (same id, key and state). */
  async autoRepair(given: PeerRecord): Promise<void> {
    const p = this.trust.byId(given.peerId);
    if (!this.selfAddress || !this.enabled || !p || !p.key || p.gone || p.untrusted || p.state !== "active") return;
    // A person's Reconnect still being delivered goes by the owed pass (without the header).
    if (p.owedInviteUntil) return;
    this.journalPeer("peer.repair-tried", p, undefined, p.inviteId ? "accept" : "pair");
    if (p.inviteId) {
      const r = await this.client.pairAccept(p.address, p.key, this.pairBody(p.inviteId));
      if ((r.kind === "ok" || r.kind === "error") && typeof r.protocol === "number") this.trust.noteProtocol(p.peerId, r.protocol, r.protocolMin ?? null);
      if (r.kind === "ok") { this.runner?.wakePeer(p.peerId); return; }
      // Only a refusal says the other Mac lost our accepted invite too; anything else waits for the next try.
      if (!((r.kind === "refused" || r.kind === "error") && r.status === 403)) return;
    }
    try { await this.sendRepair(p.peerId, { repair: true }); } catch (e) {
      if (!(e instanceof TrustError)) throw e;
    }
  }

  /** One repair request: the exchange (invite id, sealed expected key) is on disk first, then `pair` goes with the
   *  pinned key verifying the answer. `invited` = the other person sees a card; the pinned key already active there =
   *  done at once; a signed `removed` (only to the repair header) = `gone`. */
  private async sendRepair(peerId: string, opts: { repair: boolean; approval?: { a: HumanApproval; action: "reconnect"; subject: string };
    timeoutMs?: number }): Promise<ReconnectState> {
    const p = await this.trust.commitRepair(await this.trust.planRepair(peerId, opts.approval ? { approval: opts.approval } : {}));
    if (!this.selfAddress || !p.repairInviteId || !p.key) return "unreachable";
    if (needsUpdate(p) === "you") return "update-needed";
    const r = await this.client.pair(p.address, this.pairBody(p.repairInviteId), { key: p.key, repair: opts.repair,
      ...(opts.timeoutMs ? { timeoutMs: opts.timeoutMs } : {}) });
    if ((r.kind === "ok" || r.kind === "error") && typeof r.protocol === "number") this.trust.noteProtocol(p.peerId, r.protocol, r.protocolMin ?? null);
    return this.repairAnswer(p, r);
  }

  private async repairAnswer(p: PeerRecord, r: PeerResult): Promise<ReconnectState> {
    const state = r.kind === "ok" ? (r.json as { state?: unknown } | null)?.state : undefined;
    if (r.kind === "ok" && (state === "active" || state === "paused")) {
      // The other Mac already has this key active: nothing to wait for.
      await this.finishRepair(p.peerId).catch(() => undefined);
      return "active";
    }
    // The request reached that Mac (a 2xx; one signed by a key other than the pinned one comes from a Mac set up
    // again, and its person still sees the card).
    if (r.kind === "ok" || (r.kind === "network" && (r.why === "bad-signature" || r.why === "unsigned") && (r.status ?? 0) >= 200 && (r.status ?? 0) < 300)) {
      this.trust.noteRepairSent(p.peerId, this.now());
      return "waiting-for-them";
    }
    if (r.kind === "error" && r.status === 403 && (r.json as { error?: unknown } | null)?.error === "removed") {
      // Its person removed this pair on purpose: no more automatic repairs (a person's Reconnect still may).
      this.trust.markGone(p.peerId);
      this.journalPeer("peer.repair-refused", p, undefined, "removed");
      await this.trust.persist().catch(() => undefined);
      return "waiting-for-them";
    }
    if ((r.kind === "refused" || r.kind === "error") && r.status === 400) return "update-needed";
    return "unreachable";
  }

  /** A person's Reconnect (approval `reconnect`, the app only): the pair is overwritten in place (same id, name,
   *  address, login and key; `gone` cleared; a fresh repair exchange) and the other Mac gets a `pair` request without
   *  the repair header, which shows its person an ordinary card. A pair read without its seal stays untrusted (the code
   *  comparison is still needed here). Not delivered yet = owed for 24 h. */
  async reconnect(a: HumanApproval, peerId: string, caller?: JournalEvent["caller"]): Promise<{ peer: PeerRecord; state: ReconnectState }> {
    const before = this.trust.byId(peerId);
    if (!before) throw new TrustError("unknown-peer");
    const key = `invite:${peerId}`;
    this.owedNext.delete(key);
    const state = await this.sendOnce(key, () => this.sendRepair(peerId, { repair: false, approval: { a, action: "reconnect", subject: peerId }, timeoutMs: OWN_PEER_TIMEOUT_MS }));
    const p = this.trust.byId(peerId) ?? before;
    this.trust.forgetRemoval({ login: p.login, keyId: p.keyId });
    this.trust.setOwed(peerId, { owedInviteUntil: state === "unreachable" ? this.now() + OUTBOX_TTL_MS : null });
    this.journalPeer("peer.reconnect", p, caller, state);
    // Etap 5: the other Mac does not know this one any more (it shows an ordinary card): it may have been set up again.
    // The key at its address is proven in the background; another key there waits as a candidate for a person's
    // "Trust new key" (only a lowering, at this person's Reconnect), so their Connect then completes the repair.
    if (state === "waiting-for-them") this.rejoins = Promise.all([this.rejoins, this.proveNewKey(peerId).catch(() => undefined)]);
    return { peer: this.trust.byId(peerId) ?? p, state };
  }

  private async proveNewKey(peerId: string): Promise<void> {
    const p = this.trust.byId(peerId);
    if (!p || !p.keyId) return;
    const proof = await this.client.proveKey(p.address, KEY_PROOF_MS);
    const now = this.trust.byId(peerId);
    if (proof.kind !== "proven" || !now || now.address !== p.address || proof.keyId === now.keyId || proof.keyId === this.signer.keyId()) return;
    const changed = this.trust.markKeyChanged(peerId, proof.key);
    if (changed) { this.journalPeer("peer.key-changed", changed, undefined, "reconnect"); this.events.onPeer?.("key-changed", changed); }
  }

  /** Gate: an incoming invite, on disk before 202. */
  async recordInvite(input: { login: string; displayName: string; address: string; key: import("./types").JwkP256; inviteId: string; version: string | null }): Promise<PeerRecord> {
    return this.trust.commit(this.trust.planIncomingInvite(input));
  }

  /** Gate: the other Mac accepted our invite, on disk before 200; it waits for the code comparison here (sealed cores:
   *  whatever login it claims). */
  async completeInvite(peerId: string, login: string, key: import("./types").JwkP256, inviteId: string, version: string | null): Promise<PeerRecord> {
    const p = await this.trust.commit(this.trust.planCompleteOutgoing(peerId, login, key, inviteId, { version }));
    this.trust.forgetRemoval({ login: p.login, keyId: p.keyId });
    return p;
  }

  /** After a key-changed answer: offer our current key with a fresh pairing request (their person confirms it). */
  private async offerKey(p: PeerRecord): Promise<void> {
    if (!this.selfAddress || !this.enabled || p.untrusted) return;
    await this.client.pair(p.address, this.pairBody(randomBytes(16).toString("base64url")));
  }

  // ── sender (the flow package adds preview/send on top) ──

  /** A new outgoing task in memory (the write follows in the background). An own-prompt (stage 1c) needs a one-time
   *  `HumanApproval("own-send")` for that pair, a pair of this Mac's own login and no chain: no agent, chain or other
   *  code path can create one. */
  enqueueOutbound(input: NewOutbound, approval?: HumanApproval | null): OutboundTask {
    const t = this.buildOutbound(input, approval);
    this.store.createOutbound(t);
    this.journalOut(t);
    return t;
  }

  /** A new outgoing task from the human's gesture: sealed (sealed cores), written, and only then in the queue. A failed
   *  write throws PersistError and nothing is queued or sent. */
  async createOutbound(input: NewOutbound, approval?: HumanApproval | null): Promise<OutboundTask> {
    const t = this.buildOutbound(input, approval);
    if (this.sealed) t.seal = await sealContent(this.signer, this.outSubject(t), this.now());
    const saved = await this.store.createOutboundDurable(t);
    this.journalOut(saved);
    return saved;
  }

  private journalOut(t: OutboundTask): void {
    const peer = this.trust.byId(t.peerId);
    void this.journal.append({ ev: "out.created", side: "out", taskId: t.id, kind: t.kind, peer: peer ? { login: peer.login, displayName: peer.displayName } : null,
      hashes: { content: t.contentHash }, content: { quote: t.quote, ...(t.attachment ? { attachment: t.attachment.text } : {}) } });
  }

  private buildOutbound(input: NewOutbound, approval?: HumanApproval | null): OutboundTask {
    const now = this.now();
    if (input.kind === "own-prompt") {
      if (!(approval instanceof HumanApproval) || !approval.consume("own-send", input.peerId, now)) throw new OutboundError(403, "no-approval");
      const peer = this.trust.byId(input.peerId);
      if (!peer || !peer.key || !this.selfLogin || peer.login !== this.selfLogin) throw new OutboundError(409, "not-own-mac");
      if ((input.depth ?? 0) > 0 || input.chainParent || input.referenceTaskIds?.length || input.attachment || input.returnTo) throw new OutboundError(409, "own-no-chain");
      if (!input.ownSid) throw new OutboundError(400, "own-sid");
    } else if (input.ownSid) throw new OutboundError(400, "own-sid");
    const t: OutboundTask = {
      id: `mpo_${randomBytes(12).toString("hex")}`, peerId: input.peerId, kind: input.kind, quote: input.quote, attachment: input.attachment,
      contentHash: canonicalHash(outContent({ kind: input.kind, quote: input.quote, attachment: input.attachment, depth: input.depth ?? 0, parentLogin: input.parentLogin ?? null,
        note: input.note === "update" && input.kind === "ask-person" ? "update" : null })),
      returnTo: input.returnTo, depth: input.depth ?? 0, chainParent: input.chainParent ?? null, parentLogin: input.parentLogin ?? null, referenceTaskIds: input.referenceTaskIds ?? [],
      state: "queued", heldReason: null, failReason: null, declineText: null, remoteTaskId: null, messageId: newMessageId(), attempts: 0,
      nextAttemptAt: now, pollDelayMs: 0, createdAt: now, lastContactAt: null, statusAt: { sent: now }, answer: null, delivery: null,
      ...(input.kind === "own-prompt" ? { ownSid: input.ownSid } : {}),
      ...(input.note === "update" && input.kind === "ask-person" ? { note: "update" as const } : {}),
      ...(input.returnTo && input.returnName ? { returnName: input.returnName } : {}),
      ...(typeof input.hidden === "number" && Number.isSafeInteger(input.hidden) && input.hidden > 0 ? { hidden: Math.min(input.hidden, 999) } : {}),
    };
    return t;
  }

  async close(): Promise<void> {
    await this.disable();
    if (this.store) await Promise.all([this.store.flush(), this.trust.flush(), this.nonces.flush(), this.journal.flush()]);
  }

}

export type { TrustStore, PeerChange };

/** What a Reconnect answers: the pair works again, the other person sees a card, the other Mac did not answer (tried
 *  again for 24 h), or one of the two Macs must update first. */
export type ReconnectState = "active" | "waiting-for-them" | "unreachable" | "update-needed";

/** Etap 5: the Tailscale identity did not confirm the pair (another login, another key at the address, no proof). */
export class IdentityError extends Error {
  readonly code = "identity-unconfirmed";
  constructor() { super("identity-unconfirmed"); }
}

/** The content an outgoing task carries, as hashed for `contentHash` and for its seal (`note` only when there is one,
 *  so the hash of every task without it stays what it was). */
export function outContent(t: Pick<OutboundTask, "kind" | "quote" | "attachment" | "depth"> & { parentLogin?: string | null; note?: "update" | null }): object {
  return { attachment: t.attachment ? { filename: t.attachment.filename, mediaType: t.attachment.mediaType, sha256: t.attachment.sha256 } : null,
    chain: (t.depth ?? 0) > 0 ? { depth: t.depth, parentLogin: t.parentLogin ?? null } : null, kind: t.kind, quote: t.quote,
    ...(t.note === "update" ? { note: "update" } : {}) };
}
