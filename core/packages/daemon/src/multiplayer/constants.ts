/** Multiplayer (experimental, off by default): the one source of limits, timings, extension URIs and file names.
 *
 *  Extension URIs are URNs on purpose: the project does not yet control a stable domain for them, and a URN is a
 *  valid URI under A2A (it is only an identifier, never fetched). */

export const EXT_MP = "urn:modularos:a2a:ext:multiplayer:v1";
export const EXT_SIG = "urn:modularos:a2a:ext:request-signature:v1";
/** Stage 1c: a prompt from another Mac of the same person (role `own`); required, as a third extension, on such a message. */
export const EXT_OWN = "urn:modularos:a2a:ext:own-control:v1";

export const A2A_VERSION = "1.0";
/** Protocol number of this build (etap 1: 2; 2.10, WP-SUPERAGENT-CC §5.1: 3 = its agent answers questions of agents
 *  of another Mac). Everything up to 2.6.1 is protocol 1 and sends no header. It travels in an UNSIGNED header on every
 *  request and answer (never in `REQUEST_COMPONENTS`, so the signature base stays as it was): a hint for wording, for
 *  the form of a refusal and for the frame of a question of an agent (§5.2), never for trust. */
export const MP_PROTOCOL = 3;
/** The lowest protocol of the other Mac this build still talks to. */
export const MP_PROTOCOL_MIN = 1;
/** Highest protocol number read from a header (anything else, or no header, reads as 1). */
export const MP_PROTOCOL_MAX = 999;
export const PROTOCOL_HEADER = "modularos-protocol";
export const PROTOCOL_MIN_HEADER = "modularos-protocol-min";
/** Last release before the wire format of 1.1.0-beta.2 (pairing by link): a Mac whose protocol is not known yet and
 *  whose version is older than this (or unreadable) needs an update. */
export const WIRE_FORMAT_SINCE = "1.1.0-beta.2";
export const A2A_BASE_PATH = "/a2a/v1";
export const CARD_PATH = "/.well-known/agent-card.json";
export const PAIR_PATH = "/multiplayer/v1/pair";
export const PAIR_ACCEPT_PATH = "/multiplayer/v1/pair/accept";
/** Etap 1: the signed notice "this Mac removed the pair" (body `{ v: 1 }`). An older build answers 404 `{}` from its
 *  allow-list, which the sender takes as done. */
export const PAIR_BYE_PATH = "/multiplayer/v1/pair/bye";
/** Unsigned header of a `pair` request sent by the service itself to repair a pair whose pinned key is unchanged
 *  (value `repair`). A Mac that removed that pair on purpose refuses it (`removed`); without it (a person's Reconnect,
 *  an invite) the request is an ordinary invite. An older build ignores it. */
export const PAIR_INTENT_HEADER = "modularos-pair-intent";
export const PAIR_INTENT_REPAIR = "repair";
/** Stage 1c (role `own`): agents of the target Mac without content, and dropping the role from the controlling Mac. */
export const OWN_AGENTS_PATH = "/multiplayer/v1/own/agents";
export const OWN_REVOKE_PATH = "/multiplayer/v1/own/revoke";
/** Etap 5: the key of this Mac at its own address, signed with that key and bound to the nonce of the request (`GET`,
 *  no body): the proof that whoever answers at a Tailscale name holds this key. An older build answers 404 `{}`. */
export const KEY_PATH = "/multiplayer/v1/key";

// ── Content limits (A14: every field from the network is bounded) ──
export const QUOTE_MAX = 4000;
export const ATTACHMENT_MAX = 256 * 1024;
export const PEER_BODY_MAX = 480 * 1024;
export const DISPLAY_NAME_MAX = 60;
export const LOGIN_MAX = 128;
export const DECLINE_TEXT_MAX = 80;
/** The line a stop by the recipient carries until (and unless) the end of what ran is confirmed; then "Stopped by <name>". */
export const STOP_UNCONFIRMED_TEXT = "Stop not confirmed";
export const ANSWER_MAX = 16_000;
export const FILENAME_MAX = 128;
export const ID_MAX = 64;
export const ADDRESS_MAX = 300;
export const LIST_PAGE_MAX = 50;
export const CHAIN_DEPTH_MAX = 3;
/** Text media types accepted for the single attachment (stage 1: text only; binary cannot be masked or previewed). */
export const ATTACHMENT_MEDIA_TYPES: ReadonlySet<string> = new Set([
  "text/plain", "text/markdown", "text/x-diff", "text/x-patch", "text/csv", "application/json", "text/x-typescript",
  "text/javascript", "text/x-python", "text/x-swift", "text/html", "text/css", "application/yaml", "text/yaml", "application/toml",
]);

// ── Timing ──
/** How long a request waits for the person at the recipient (etap 1: 24 h; an older recipient still says 10 minutes in
 *  its own `decideBy`, which the sender shows instead of this constant). */
export const DECIDE_MS = 24 * 60 * 60 * 1000;
export const OUTBOX_TTL_MS = 24 * 60 * 60 * 1000;
export const LOST_CONTACT_MS = 24 * 60 * 60 * 1000;
export const SIG_MAX_LIFETIME_S = 300;
export const CLOCK_SKEW_S = 60;
export const BODY_READ_TIMEOUT_MS = 10_000;
export const CLIENT_TIMEOUT_MS = 15_000;
export const RETRY_FIRST_MS = 5_000;
export const RETRY_MAX_MS = 5 * 60 * 1000;
export const RETRY_JITTER = 0.2;
export const HELD_RETRY_MS = 5 * 60 * 1000;
export const POLL_FIRST_MS = 5_000;
export const POLL_FACTOR = 1.5;
export const POLL_MAX_MS = 60_000;
export const POLL_WORKING_MS = 10_000;
/** After a cancel of a working task the sender reads the recipient's interrupt outcome every STOP_POLL_MS; without an
 *  answer within STOP_CONFIRM_MS the stop is shown as not confirmed. */
export const STOP_POLL_MS = 2_000;
export const STOP_CONFIRM_MS = 60_000;
export const HUMAN_APPROVAL_TTL_MS = 30_000;
export const RUNNER_TICK_MS = 1_000;
/** First pause before an owed pairing message that failed is sent again; it doubles with each failure, up to
 *  RETRY_MAX_MS. */
export const OWED_RETRY_FIRST_MS = 2_000;
/** Longest wait on another Mac of ours for its agents list or for giving up a role: short enough that the local route
 *  answers (502 `unreachable`, the screen says the Mac is asleep) well inside the app's usual limit for a local call. */
export const OWN_PEER_TIMEOUT_MS = 3_000;
/** Local routes whose answer waits on the other Mac, with the longest time the service may wait on it there. The app's
 *  client gives each of these routes more time than that plus PEER_WAIT_MARGIN_MS (`peer-wait.test.ts` reads the app's
 *  limits), so a silent other Mac never reads as "modularOS didn't answer". Every other local route answers from this
 *  Mac alone (sending a question or an answer queues it; the sender queue talks to the other Mac in the background). */
export const PEER_WAIT_ROUTES: Readonly<Record<string, number>> = Object.freeze({
  // Etap 5: an invite with the Tailscale identity first proves the key at the address (KEY_PROOF_MS = 3 s).
  "POST peers/invite": CLIENT_TIMEOUT_MS + 3_000,
  "POST peers/accept": CLIENT_TIMEOUT_MS,
  "GET own/{id}/agents": OWN_PEER_TIMEOUT_MS,
  "POST own/{id}/revoke": OWN_PEER_TIMEOUT_MS,
  "POST peers/reconnect": OWN_PEER_TIMEOUT_MS,
  // Etap 5. Every Mac on the list at once: the key route, then (404) the agent card, each within NEARBY_PROBE_MS
  // (2.5 s); a trust change by the Tailscale identity proves the key first (KEY_PROOF_MS, 3 s).
  "POST peers/nearby": 2 * 2_500,
  "POST peers/identity": 3_000,
  "POST peers/confirm": 3_000,
  "POST peers/confirm-key": 3_000,
});
/** What a local route spends besides its wait on the other Mac (writes to disk, signing). */
export const PEER_WAIT_MARGIN_MS = 2_000;

// ── Safety valves (loop and flood protection; not a usage limit) ──
export const GATE_REQUESTS_PER_MIN = 600;
export const PEER_REQUESTS_PER_MIN = 120;
export const PENDING_INVITES_MAX = 20;
/** Waiting incoming invites of one login at most (one login never takes the whole pool from other people). */
export const PENDING_INVITES_PER_LOGIN_MAX = 2;
/** An incoming invite nobody answered is dropped after this long (the waiting list cannot be held forever). */
export const INVITE_TTL_MS = 24 * 60 * 60 * 1000;
export const INVITES_PER_HOUR_PER_LOGIN = 5;

// ── Etap 5: proof of a key at an address (the list of Macs on the same network, the Tailscale identity) ──
/** Key route answers per login per minute (beside the entrance's own valves). */
export const KEYS_PER_MIN_PER_LOGIN = 30;
/** One proof of a key for the list of Macs, and one look at the agent card of an older build. */
export const NEARBY_PROBE_MS = 2_500;
/** Addresses checked by one `peers/nearby` at most. */
export const NEARBY_MAX = 16;
/** A fresh proof of a key before a trust change by the Tailscale identity. */
export const KEY_PROOF_MS = 3_000;

// ── Pair lifecycle (etap 1): removal records, the disconnect notice, the automatic repair ──
/** Removal records kept at most (the oldest go first) and how long one is kept. */
export const REMOVED_MAX = 200;
export const REMOVED_KEEP_MS = 90 * 24 * 60 * 60 * 1000;
/** The disconnect notice waits on the other Mac at most this long (Remove answers at once; the notice goes in the
 *  background) and is tried again from the tick for this long after a network failure. */
export const BYE_TIMEOUT_MS = OWN_PEER_TIMEOUT_MS;
export const BYE_OWED_MS = 24 * 60 * 60 * 1000;
/** The automatic repair of one pair: at most once per hour and six times per day. */
export const REPAIR_EVERY_MS = 60 * 60 * 1000;
export const REPAIR_PER_DAY = 6;

/** Error of the entrance for a pair request with an invite link of a build before 3.0 it could not read. */
export const LINK_BAD_REQUEST = "link-bad-request";
export const NONCES_PER_KEY_MAX = 20_000;
/** Key ids remembered at once (each with its live nonces). The entrance's rate limits keep the real count far below;
 *  past it a new key is refused until old nonces expire. */
export const NONCE_KEYS_MAX = 10_000;

// ── Signatures (RFC 9421) ──
export const SIG_LABEL = "mo";
export const SIG_ALG = "ecdsa-p256-sha256";
export const SIG_TAG_REQUEST = "modularos-peer-v1";
export const SIG_TAG_RESPONSE = "modularos-peer-v1-resp";
export const REQUEST_COMPONENTS: readonly string[] = Object.freeze([
  "@method", "@authority", "@path", "@query", "content-digest", "a2a-version", "a2a-extensions",
]);
export const RESPONSE_COMPONENTS: readonly string[] = Object.freeze(["@status", "content-digest"]);
/** Live view: every SSE event is signed on its own (a streamed body cannot be bound by one content-digest). */
export const SIG_TAG_STREAM = "modularos-peer-v1-stream";

// ── Files in <dockDir>/multiplayer (0700; files 0600) ──
export const FILES = Object.freeze({
  identity: "identity.json",
  peers: "peers.json",
  config: "config.json",
  inbox: "inbox.json",
  outbox: "outbox.json",
  nonces: "nonces.json",
  links: "links.json",
});

// ── Flow (approval, execution, answer, sending) ──
/** Directory under `multiplayer/` with request, attachment and answer files handed to agents (0700/0600). */
export const FILES_DIR = "files";
/** How long the executor keeps trying to hand an approved request to a busy session. */
export const EXEC_WAIT_MS = 10 * 60 * 1000;
/** Pause between hand-off attempts while the chosen session is busy. */
export const EXEC_RETRY_MS = 2_000;
/** A send whose prompt the session did not confirm in the input window (a busy Mac, a sleeping display, a slow hook)
 *  gets one more look: after this pause the transcript is read once for the marked prompt. Found = typed (working);
 *  not found = not confirmed (it may still be in the terminal). Nothing is ever sent again. */
export const EXEC_CONFIRM_GRACE_MS = 20_000;
/** After a restart, how long terminals have to show their sessions again once the board is up: until then a session
 *  missing from the list is not taken as gone (a working request and an answer to hand over wait). */
export const BOARD_GRACE_MS = 30_000;
/** One-time consent grant lifetime (InputService caller `peer`). Minted right before each send and
 *  spent on it, so it stays short: the 24-hour decision window lives in DECIDE_MS, not here. */
export const GRANT_TTL_MS = 10 * 60 * 1000;
/** Preview token lifetime ("what will leave"). */
export const PREVIEW_TTL_MS = 24 * 60 * 60 * 1000;
/** Prompt limits of the targets: the host terminals take a multi-line prompt, Terminal.app one short line. */
export const PROMPT_MAX_HOST = 4000;
export const PROMPT_MAX_TERMINAL_APP = 200;
/** Text of the artifact when the agent's turn had no text. */
export const EMPTY_ANSWER_TEXT = "The agent finished without a text reply.";

/** After Esc reached a session's terminal, how long its return to the prompt (idle) is awaited before a stop of
 *  another person's request counts as confirmed; past it the stop reads "Stop not confirmed". */
export const ESC_CONFIRM_MS = 5000;
// ── Live view (stage 1b): the sender watches the recipient's agent work on the request ──
/** Heartbeat comment on an open stream. */
export const LIVE_HB_MS = 15_000;
/** The sender reconnects after this long without any byte (heartbeats included). */
export const LIVE_SILENCE_MS = 45_000;
/** One stream connection lives at most this long; the sender reconnects with `after`. */
export const LIVE_CONN_MAX_MS = 15 * 60 * 1000;
export const LIVE_CONN_PER_TASK = 2;
export const LIVE_CONN_PER_PEER = 8;
export const LIVE_CONN_TOTAL = 32;
/** Per task: events and bytes of event text; past either the stream says `limit` and stops (the work goes on). */
export const LIVE_EVENTS_MAX = 400;
export const LIVE_BYTES_MAX = 256 * 1024;
/** Events per second leaving the recipient (adjacent agent text is merged while over the rate). */
export const LIVE_RATE_PER_S = 4;
/** Agent text per event (after masking). */
export const LIVE_SAY_MAX = 2000;
/** The transcript tap reads forward this often. */
export const LIVE_TAP_MS = 1000;
/** Longest wait of `GET outbox/{id}/live?wait=S` (seconds). */
export const LIVE_WAIT_MAX_S = 25;
/** One SSE event (line) read by the sender at most. */
export const LIVE_EVENT_BYTES_MAX = 64 * 1024;
/** Pause before the sender reconnects a stream that closed without a terminal state. */
export const LIVE_RECONNECT_MS = 2_000;
/** Sender: a finished task keeps its live view in memory this long (for the person to read), then it is freed. */
export const LIVE_KEEP_MS = 10 * 60_000;

// ── Your Macs (stage 1c): prompts from another Mac of the same login with the role `own` ──
/** Prompt text from the controlling Mac. */
export const OWN_TEXT_MAX = 4000;
/** An own-prompt lives this long at the sender, and the target refuses one whose `sentAt` is older. */
export const OWN_TTL_MS = 10 * 60 * 1000;
/** `sentAt` may be ahead of the target's clock by this much. */
export const OWN_SENT_SKEW_MS = 60_000;
/** Own-prompts per pair per minute (target side). */
export const OWN_PER_MIN = 30;
