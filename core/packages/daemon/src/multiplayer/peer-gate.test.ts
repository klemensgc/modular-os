/** Multiplayer entrance: filter order and refusals (OS-chosen ports), A2A version and extensions, the card,
 *  ownership of tasks, cancel, and serialization through the SDK. */
import test from "node:test";
import assert from "node:assert/strict";
import { request } from "node:http";
import { Task } from "@a2a-js/sdk";
import type { PeerInfo } from "../core/peer-guard";
import { A2A_VERSION, EXT_MP, EXT_OWN, EXT_SIG, HELD_RETRY_MS, MP_PROTOCOL, MP_PROTOCOL_MIN, PAIR_ACCEPT_PATH, PAIR_BYE_PATH, PAIR_PATH, PEER_BODY_MAX, REQUEST_COMPONENTS } from "./constants";
import { EXTENSIONS_HEADER_VALUE, PeerClient } from "./peer-client";
import { matchRoute } from "./peer-gate";
import { parseSignatureHeaders, signRequest, verifyRequest, verifyResponse } from "./signature";
import { KeySigner } from "./signer";
import { mintHumanApproval } from "./trust-store";
import { writeJsonAtomic } from "./fsx";
import { startRig, type Rig } from "./testing/harness";
import { delivered, giveOwn, ownPrompt, pairNodes, startFlowRig } from "./testing/flow-rig";
import { journalOf, localApi, peerAt, restartCore, startPeopleRig } from "./testing/people";
import { MultiplayerCore } from "./core";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

const HUMAN: PeerInfo = { pid: 1, kind: "human" };
const HOST = "b.example.ts.net:8443";

function raw(port: number, method: string, path: string, headers: Record<string, string>, body: string | Buffer = ""): Promise<{ status: number; body: string; headers: Record<string, unknown> }> {
  return new Promise((resolve, reject) => {
    const b = typeof body === "string" ? Buffer.from(body) : body;
    const req = request({ host: "127.0.0.1", port, method, path, headers: { "content-length": String(b.length), ...headers }, agent: false }, (res) => {
      // An open stream never ends: its status and headers are the answer (an assertion fails instead of a hang).
      if (String(res.headers["content-type"] ?? "").startsWith("text/event-stream")) {
        resolve({ status: res.statusCode ?? 0, body: "", headers: res.headers });
        res.destroy();
        return;
      }
      const c: Buffer[] = [];
      res.on("data", (d: Buffer) => c.push(d));
      res.on("end", () => resolve({ status: res.statusCode ?? 0, body: Buffer.concat(c).toString("utf8"), headers: res.headers }));
    });
    req.on("error", reject);
    req.end(b);
  });
}

/** Two Macs of one person; b lets a send prompts. */
async function paired(): Promise<Rig> {
  const rig = await startRig(["a", "b"]);
  await pairNodes(rig, rig.nodes.a, rig.nodes.b);
  await giveOwn(rig, rig.nodes.b, rig.nodes.a);
  return rig;
}

/** Signed request from A straight to B's entrance, with the login header the stand-in would add. */
async function signedFromA(rig: Rig, method: "GET" | "POST", path: string, body: string, over: { version?: string; ext?: string; nonce?: string; headers?: Record<string, string>; at?: number } = {}) {
  const a = rig.nodes.a;
  const buf = Buffer.from(body);
  const qi = path.indexOf("?");
  const h = await signRequest(a.core.signer, { method, authority: HOST, path: qi < 0 ? path : path.slice(0, qi), query: qi < 0 ? "?" : path.slice(qi), body: buf,
    a2aVersion: over.version ?? A2A_VERSION, extensions: over.ext ?? (path.includes("message:send") ? OWN_EXT : EXTENSIONS_HEADER_VALUE) },
    { now: over.at ?? rig.clock.now(), nonce: over.nonce ?? `n${Math.random().toString(36).slice(2).padEnd(21, "x")}`.slice(0, 22) });
  return raw(rig.nodes.b.port, method, path, { host: HOST, "tailscale-user-login": a.login, ...(method === "POST" ? { "content-type": "application/a2a+json" } : {}), ...h, ...(over.headers ?? {}) }, buf);
}

const SID = "dddddddd-4444-4444-8444-444444444444";
const OWN_EXT = `${EXTENSIONS_HEADER_VALUE}, ${EXT_OWN}`;
/** An own-prompt as another Mac sends it (sent with `SEND`); the rig's clock starts at `sentAt`. */
const msg = (over: Record<string, unknown> = {}) => JSON.stringify({ message: { messageId: `m${Math.random().toString(36).slice(2, 10)}`, role: "ROLE_USER",
  parts: [{ text: "hello" }], extensions: [EXT_MP, EXT_SIG, EXT_OWN],
  metadata: { [EXT_MP]: { kind: "own-prompt", own: { sid: SID }, senderTaskId: "mpo_x", ttlSeconds: 86400, returnContext: { hasReturnTo: false }, sentAt: Date.UTC(2026, 10, 18, 10, 0, 0) } }, ...over } });
/** A question between people, as 2.x sends it. */
const question = () => JSON.stringify({ message: { messageId: `m${Math.random().toString(36).slice(2, 10)}`, role: "ROLE_USER", parts: [{ text: "hello" }], extensions: [EXT_MP, EXT_SIG],
  metadata: { [EXT_MP]: { kind: "ask-person", senderTaskId: "mpo_x", ttlSeconds: 86400, returnContext: { hasReturnTo: false }, sentAt: 1 } } } });

test("route table: allow-list only", () => {
  assert.deepEqual(matchRoute("GET", "/.well-known/agent-card.json"), { r: "card" });
  assert.deepEqual(matchRoute("GET", "/a2a/v1/tasks/mpt_1"), { r: "get", id: "mpt_1" });
  assert.deepEqual(matchRoute("POST", "/a2a/v1/tasks/mpt_1:cancel"), { r: "cancel", id: "mpt_1" });
  assert.equal(matchRoute("DELETE", "/a2a/v1/tasks/mpt_1"), null);
  assert.equal(matchRoute("GET", "/a2a/v1/tasks/../x"), null);
  // Undeclared operations of the binding are routed (after authentication they answer with the matching A2A error).
  // Live view (stage 1b): the streaming operations are routed; a gate without a hub answers UnsupportedOperation.
  assert.deepEqual(matchRoute("POST", "/a2a/v1/message:stream"), { r: "send-stream" });
  assert.deepEqual(matchRoute("GET", "/a2a/v1/tasks/mpt_1:subscribe"), { r: "subscribe", id: "mpt_1" });
  assert.deepEqual(matchRoute("POST", "/a2a/v1/tasks/mpt_1:subscribe"), { r: "unsupported", why: "stream" });
  assert.deepEqual(matchRoute("POST", "/a2a/v1/tasks/mpt_1/pushNotificationConfigs"), { r: "unsupported", why: "push" });
  assert.deepEqual(matchRoute("DELETE", "/a2a/v1/tasks/mpt_1/pushNotificationConfigs/c1"), { r: "unsupported", why: "push" });
  assert.deepEqual(matchRoute("GET", "/a2a/v1/extendedAgentCard"), { r: "unsupported", why: "extended-card" });
  assert.equal(matchRoute("DELETE", "/a2a/v1/tasks/mpt_1/pushNotificationConfigs"), null);
  assert.equal(matchRoute("PUT", "/a2a/v1/message:stream"), null);
  assert.equal(matchRoute("GET", "/api/agents"), null);
  assert.deepEqual(matchRoute("POST", PAIR_BYE_PATH), { r: "pair-bye" });
  assert.equal(matchRoute("GET", PAIR_BYE_PATH), null);
});

test("filter order: 404 before Host, Host before tailnet, browser headers 403, 415, 413 without reading the body", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    const port = rig.nodes.b.port;
    assert.equal((await raw(port, "GET", "/api/agents", { host: "evil" })).status, 404);
    assert.equal((await raw(port, "OPTIONS", "/a2a/v1/tasks", { host: HOST })).status, 403);
    const wh = await raw(port, "GET", "/a2a/v1/tasks", { host: "127.0.0.1:1" });
    assert.equal(wh.status, 403); assert.match(wh.body, /wrong-host/);
    const nt = await raw(port, "GET", "/a2a/v1/tasks", { host: HOST });
    assert.equal(nt.status, 403); assert.match(nt.body, /not-tailnet/);
    const br = await raw(port, "GET", "/a2a/v1/tasks", { host: HOST, "tailscale-user-login": "a@example.test", origin: "https://x" });
    assert.equal(br.status, 403); assert.match(br.body, /browser/);
    assert.equal((await raw(port, "POST", "/a2a/v1/message:send", { host: HOST, "tailscale-user-login": "a@example.test", "content-type": "text/plain" }, "x")).status, 415);
    const big = await raw(port, "POST", "/a2a/v1/message:send", { host: HOST, "tailscale-user-login": "a@example.test", "content-type": "application/json",
      "content-length": String(PEER_BODY_MAX + 1) }, "").catch((e) => ({ status: -1, body: String(e), headers: {} }));
    assert.ok(big.status === 413 || big.status === -1, `413 expected, got ${big.status}`);
    const card = await raw(port, "GET", "/.well-known/agent-card.json", { host: HOST, "tailscale-user-login": "a@example.test" });
    assert.equal(card.status, 200);
    const c = JSON.parse(card.body);
    assert.equal(c.supportedInterfaces[0].url, "https://b.example.ts.net:8443/a2a/v1");
    assert.equal(c.supportedInterfaces[0].protocolVersion, "1.0");
    assert.equal(c.capabilities.streaming, false);
    assert.deepEqual(c.capabilities.extensions.map((e: { uri: string; required: boolean }) => [e.uri, e.required]), [[EXT_MP, true], [EXT_SIG, true], [EXT_OWN, false]]);
    // Authentication is the signature extension, not an A2A security scheme: no mislabeled (e.g. mTLS) scheme.
    assert.equal(JSON.stringify(c.securitySchemes ?? {}).includes("mtls"), false);
    assert.deepEqual(c.securityRequirements ?? [], []);
    // Unsigned request from a known-shape client: 401 with no body (nobody is paired yet either).
    const uns = await raw(port, "GET", "/a2a/v1/tasks", { host: HOST, "tailscale-user-login": "a@example.test" });
    assert.equal(uns.status, 401); assert.equal(uns.body, "");
  } finally { await rig.close(); }
});

test("A2A: version and extensions required; malformed message; foreign tasks not visible; cancel; list", async () => {
  const rig = await paired();
  try {
    const v0 = await signedFromA(rig, "POST", "/a2a/v1/message:send", msg(), { version: "0.3" });
    assert.equal(v0.status, 400); assert.match(v0.body, /VERSION_NOT_SUPPORTED/);
    const vNone = await signedFromA(rig, "POST", "/a2a/v1/message:send", msg(), { version: "" });
    assert.equal(vNone.status, 400);
    const ext = await signedFromA(rig, "POST", "/a2a/v1/message:send", msg(), { ext: `${EXT_MP}, ${EXT_OWN}` });
    assert.equal(ext.status, 400); assert.match(ext.body, /EXTENSION_SUPPORT_REQUIRED/);
    const bad = await signedFromA(rig, "POST", "/a2a/v1/message:send", msg({ contextId: "x" }));
    assert.equal(bad.status, 400); assert.match(bad.body, /invalid field: message.contextId/);
    assert.ok(bad.headers["signature"], "errors after verification are signed");
    const sent = await signedFromA(rig, "POST", "/a2a/v1/message:send", msg());
    assert.equal(sent.status, 200);
    const task = Task.fromJSON(JSON.parse(sent.body).task);
    assert.equal(JSON.parse(sent.body).task.status.state, "TASK_STATE_SUBMITTED");
    const got = await signedFromA(rig, "GET", `/a2a/v1/tasks/${task.id}`, "");
    assert.equal(got.status, 200);
    const nf = await signedFromA(rig, "GET", "/a2a/v1/tasks/mpt_nope", "");
    assert.equal(nf.status, 404); assert.match(nf.body, /TASK_NOT_FOUND/);
    const list = await signedFromA(rig, "GET", "/a2a/v1/tasks?pageSize=10", "");
    assert.equal(JSON.parse(list.body).tasks.length, 1);
    const cancel = await signedFromA(rig, "POST", `/a2a/v1/tasks/${task.id}:cancel`, "{}");
    assert.equal(JSON.parse(cancel.body).status.state, "TASK_STATE_CANCELED");
    const again = await signedFromA(rig, "POST", `/a2a/v1/tasks/${task.id}:cancel`, "{}");
    assert.equal(again.status, 400); assert.match(again.body, /TASK_NOT_CANCELABLE/);
    // Another login with A's valid signature: header and key disagree → 403 with empty body.
    const spoof = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { headers: { "tailscale-user-login": "c@example.test" } });
    assert.equal(spoof.status, 403); assert.equal(spoof.body, "");
    // Replay of the same nonce.
    const r1 = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { nonce: "replayreplayreplayrepl" });
    const r2 = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { nonce: "replayreplayreplayrepl" });
    assert.equal(r1.status, 200); assert.equal(r2.status, 401);
  } finally { await rig.close(); }
});

test("valve: more than 120 requests a minute from one login → 429", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    let last = 0;
    for (let i = 0; i < 121; i++) last = (await raw(rig.nodes.b.port, "GET", "/.well-known/agent-card.json", { host: HOST, "tailscale-user-login": "a@example.test" })).status;
    assert.equal(last, 429);
  } finally { await rig.close(); }
});

// ── nothing between people any more, a wrong clock ──

test("3.0 takes nothing between people: a question or a request to the agent of a paired Mac gets a signed 403 not-accepting, creates nothing; the card announces own prompts only", async () => {
  const rig = await paired();
  try {
    const b = rig.nodes.b;
    for (const path of ["/a2a/v1/message:send", "/a2a/v1/message:stream"]) {
      const res = await signedFromA(rig, "POST", path, question(), { ext: EXTENSIONS_HEADER_VALUE });
      assert.deepEqual([res.status, JSON.parse(res.body)], [403, { error: "not-accepting" }], path);
      assert.ok(res.headers["signature"], "signed: a 2.x sender reads it as a refusal it knows");
    }
    assert.equal(b.core.store.listInbound().length, 0, "nothing was created");
    const card = JSON.parse((await raw(b.port, "GET", "/.well-known/agent-card.json", { host: HOST, "tailscale-user-login": "a@example.test" })).body);
    assert.deepEqual(card.skills.map((x: { id: string }) => x.id), ["own-prompt"]);
  } finally { await rig.close(); }
});

test("3.0 pairs only Macs of one account: an invite of another account and an invite made with a link of 2.x are refused before anything is recorded", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    const { a, b } = rig.nodes;
    const body = (invite: string, over: object = {}) => ({ ...(a.core as unknown as { pairBody(id: string): object }).pairBody(invite), ...over }) as never;
    const link = await a.core.client.pair(b.address, body("L".repeat(22), { link: "t".repeat(43) }), { key: b.core.signer.publicJwk() });
    assert.deepEqual([link.kind === "error" ? link.status : link.kind, link.kind === "error" ? link.json : null], [403, { error: "link-invalid" }]);
    rig.serve("a", "b").login = "tom@example.test";
    const other = await a.core.client.pair(b.address, body("P".repeat(22)), { key: b.core.signer.publicJwk() });
    assert.deepEqual([other.kind === "error" ? other.status : other.kind, other.kind === "error" ? other.json : null], [403, { error: "not-accepting" }]);
    assert.equal(b.core.trust.list().length, 0, "no invite recorded");
    rig.serve("a", "b").login = b.login;
    assert.equal((await a.core.client.pair(b.address, body("Q".repeat(22)), { key: b.core.signer.publicJwk() })).kind, "ok");
  } finally { await rig.close(); }
});

test("clock: a correct signature refused only for its time gets 401 clock-skew; a bad signature gets an empty 401", async () => {
  const rig = await paired();
  try {
    const old = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { at: rig.clock.now() - 120_000 });
    assert.equal(old.status, 401);
    assert.deepEqual(JSON.parse(old.body), { error: "clock-skew" });
    const ahead = await signedFromA(rig, "POST", "/a2a/v1/message:send", msg(), { at: rig.clock.now() + 120_000 });
    assert.equal(ahead.status, 401);
    assert.deepEqual(JSON.parse(ahead.body), { error: "clock-skew" });
    assert.equal(rig.nodes.b.core.store.listInbound().length, 0);
    const bad = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { headers: { signature: "mo=:AAAA:" } });
    assert.equal(bad.status, 401);
    assert.equal(bad.body, "");
    // Old time AND a broken signature: no hint (the hint never helps someone without the key).
    const both = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { at: rig.clock.now() - 120_000, headers: { signature: "mo=:AAAA:" } });
    assert.equal(both.status, 401);
    assert.equal(both.body, "");
  } finally { await rig.close(); }
});

test("clock: an invite with a correct signature refused only for its time gets 401 clock-skew; a bad signature gets an empty 401; nothing is recorded", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    const a = rig.nodes.a, b = rig.nodes.b;
    const body = JSON.stringify((a.core as unknown as { pairBody(id: string): object }).pairBody("I".repeat(22)));
    const old = await signedFromA(rig, "POST", PAIR_PATH, body, { at: rig.clock.now() - 120_000 });
    assert.equal(old.status, 401);
    assert.deepEqual(JSON.parse(old.body), { error: "clock-skew" });
    const bad = await signedFromA(rig, "POST", PAIR_PATH, body, { at: rig.clock.now() - 120_000, headers: { signature: "mo=:AAAA:" } });
    assert.equal(bad.status, 401);
    assert.equal(bad.body, "", "old time and a broken signature: no hint");
    const fresh = await signedFromA(rig, "POST", PAIR_PATH, body, { headers: { signature: "mo=:AAAA:" } });
    assert.equal(fresh.status, 401);
    assert.equal(fresh.body, "");
    assert.equal(b.core.trust.list().length, 0, "no invite recorded");
  } finally { await rig.close(); }
});

test("replay: the same signed request after the recipient restarts is still 401; a repeated message id of an ended prompt returns the same task", async () => {
  const rig = await paired();
  try {
    const { b } = rig.nodes;
    const body = msg();
    const id = JSON.parse(body).message.messageId as string;
    const first = await signedFromA(rig, "POST", "/a2a/v1/message:send", body, { nonce: "restartrestartrestart1" });
    assert.equal(first.status, 200);
    const taskId = JSON.parse(first.body).task.id as string;
    // Restart of B's service: same directory, a new core.
    await b.core.close();
    const again = new MultiplayerCore({ dir: b.dir, peerPort: 0, sandbox: true, version: "0", now: rig.clock.now, tickMs: 0 });
    await again.init();
    await again.acceptFrame({ t: "multiplayer.state", v: 1, n: 1, enabled: true, selfAddress: b.address, displayName: "B", selfLogin: b.login });
    try {
      const port = again.gate.port!;
      const h = await signRequest(rig.nodes.a.core.signer, { method: "POST", authority: HOST, path: "/a2a/v1/message:send", query: "?", body: Buffer.from(body),
        a2aVersion: A2A_VERSION, extensions: OWN_EXT }, { now: rig.clock.now(), nonce: "restartrestartrestart1" });
      const replay = await raw(port, "POST", "/a2a/v1/message:send", { host: HOST, "tailscale-user-login": "a@example.test", "content-type": "application/a2a+json", ...h }, body);
      assert.equal(replay.status, 401, "a used nonce stays used after a restart");
      // The sender repeats the message id with a fresh signature: the same task, no second one.
      assert.equal(again.store.listInbound().find((x) => x.messageId === id)!.state, "failed", "a prompt cut by the restart is not run again");
      const h2 = await signRequest(rig.nodes.a.core.signer, { method: "POST", authority: HOST, path: "/a2a/v1/message:send", query: "?", body: Buffer.from(body),
        a2aVersion: A2A_VERSION, extensions: OWN_EXT }, { now: rig.clock.now(), nonce: "restartrestartrestart2" });
      const dup = await raw(port, "POST", "/a2a/v1/message:send", { host: HOST, "tailscale-user-login": "a@example.test", "content-type": "application/a2a+json", ...h2 }, body);
      assert.equal(dup.status, 200);
      assert.equal(JSON.parse(dup.body).task.id, taskId);
      assert.equal(JSON.parse(dup.body).task.status.state, "TASK_STATE_FAILED");
      assert.equal(again.store.listInbound().length, 1, "one card");
    } finally { await again.close(); }
  } finally { await rig.close(); }
});

test("replay: the same signed invite or answer to an invite sent again is 401 and changes nothing", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    const b = rig.nodes.b;
    const body = JSON.stringify((rig.nodes.a.core as unknown as { pairBody(id: string): object }).pairBody("R".repeat(22)));
    const first = await signedFromA(rig, "POST", PAIR_PATH, body, { nonce: "pairreplaypairreplay01" });
    assert.equal(first.status, 202);
    const replay = await signedFromA(rig, "POST", PAIR_PATH, body, { nonce: "pairreplaypairreplay01" });
    assert.equal(replay.status, 401, "a used nonce is refused before the pair route looks at the body");
    assert.equal(replay.body, "");
    assert.equal(b.core.trust.list().length, 1, "one invite");
  } finally { await rig.close(); }
});

test("an answer to an invite nobody here sent leaves no nonce in memory or in nonces.json; a genuine answer still pairs", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    const b = rig.nodes.b;
    await b.core.nonces.flush();
    const keysBefore = b.core.nonces.keys;
    const strangers: string[] = [];
    for (let i = 0; i < 40; i++) {
      // A fresh key each time, signed by that key (proof of possession passes), for an invite that does not exist.
      const k = KeySigner.generate();
      strangers.push(k.keyId());
      const body = Buffer.from(JSON.stringify({ v: 1, displayName: "X", address: rig.nodes.a.address, key: k.publicJwk(), invite: "S".repeat(22), version: "1.0.0" }));
      const h = await signRequest(k, { method: "POST", authority: HOST, path: PAIR_ACCEPT_PATH, query: "?", body, a2aVersion: A2A_VERSION, extensions: EXTENSIONS_HEADER_VALUE },
        { now: rig.clock.now(), nonce: `s${i}`.padEnd(22, "x") });
      const r = await raw(b.port, "POST", PAIR_ACCEPT_PATH, { host: HOST, "tailscale-user-login": rig.nodes.a.login, "content-type": "application/a2a+json", ...h }, body);
      assert.equal(r.status, 403);
    }
    await b.core.nonces.flush();
    assert.equal(b.core.nonces.keys, keysBefore, "no key of a refused answer is remembered");
    const file = existsSync(join(b.dir, "nonces.json")) ? readFileSync(join(b.dir, "nonces.json"), "utf8") : "";
    assert.ok(strangers.every((k) => !file.includes(k)), "no key of a refused answer reaches nonces.json");
    // Control: a genuine invite and its answer still pair, and the same answer sent again is a replay.
    await pairNodes(rig, rig.nodes.a, b);
    assert.ok(b.core.nonces.keys > keysBefore, "a genuine answer's nonce is remembered");
  } finally { await rig.close(); }
});

// ── the pair is checked again in the write queue of a request ──

/** Holds every later write of one file until `release` (a slow disk, or another write of that file). */
function holdQueue(store: unknown, file: "inboxFile"): () => void {
  const f = (store as Record<string, { queue: Promise<void> }>)[file];
  let release!: () => void;
  const gate = new Promise<void>((res) => { release = res; });
  f.queue = f.queue.then(() => gate);
  return release;
}
async function writingAtSam(core: MultiplayerCore): Promise<void> {
  const writing = (core.handler as unknown as { writing: Map<string, unknown> }).writing;
  for (let i = 0; i < 400 && writing.size === 0; i++) await new Promise((res) => setTimeout(res, 5));
  assert.equal(writing.size, 1, "Sam's entrance holds the write of the question");
}

test("a pair removed or paused while its question is being written: nothing is created, the sender is refused as after the change", async () => {
  const r = await startPeopleRig(["n", "s"]);
  try {
    const { n, s } = r.n;
    await pairNodes(r, n, s);
    await giveOwn(r, s, n);
    s.host.addSession({ sid: SID, name: "api" });
    const pn = peerAt(n, s);
    // Paused during the write: a signed 403 paused, the question waits at Nora.
    let release = holdQueue(s.core.store, "inboxFile");
    const q1 = ownPrompt(r, n, s, SID, "Paused meanwhile?");
    let pass = n.core.tick();
    await writingAtSam(s.core);
    const ps = peerAt(s, n);
    s.core.trust.apply(s.core.trust.planSetState(mintHumanApproval(HUMAN, "pause", ps.peerId, r.clock.now())!, ps.peerId, "paused"));
    release();
    await pass;
    assert.equal(s.core.store.listInbound().length, 0, "nothing created while paused");
    assert.deepEqual([n.core.store.getOutbound(q1.id)!.state, n.core.store.getOutbound(q1.id)!.heldReason], ["held", "paused"]);
    // Removed during the write: refused like an unknown pair, so the question waits not-paired (for a repair).
    await s.core.trust.commit(s.core.trust.planSetState(mintHumanApproval({ ...HUMAN, supervisor: true }, "resume", ps.peerId, r.clock.now(), { sealed: true })!, ps.peerId, "active"));
    release = holdQueue(s.core.store, "inboxFile");
    const q2 = ownPrompt(r, n, s, SID, "Still there?");
    pass = n.core.tick();
    await writingAtSam(s.core);
    const removed = s.core.removePair(mintHumanApproval(HUMAN, "remove", ps.peerId, r.clock.now())!, ps.peerId);
    release();
    await removed;
    await pass;
    assert.deepEqual(s.core.store.listInbound().map((t) => [t.quote, t.state]), [], "no open question of a removed pair");
    assert.deepEqual([n.core.store.getOutbound(q2.id)!.state, n.core.store.getOutbound(q2.id)!.heldReason], ["held", "not-paired"]);
  } finally { await r.close(); }
});

test("ownControl turned off while a prompt is being written: nothing is created, the sender is refused as after the change", async () => {
  const own = await startFlowRig(["a", "d"], undefined, { logins: { d: "a@example.test" } });
  try {
    const { a, d } = own.n;
    await pairNodes(own, a, d);
    const pa = peerAt(d, a);
    await d.core.grantOwn(mintHumanApproval({ ...HUMAN, supervisor: true }, "own", pa.peerId, own.clock.now())!, pa.peerId, pa.keyId!);
    await d.core.setConfig({ ownControl: true });
    d.host.addSession({ sid: SID, name: "api", cwd: "/Users/nobody/work/northwind-api" });
    const pd = peerAt(a, d);
    const release = holdQueue(d.core.store, "inboxFile");
    const t = a.core.enqueueOutbound({ peerId: pd.peerId, kind: "own-prompt", quote: "run the tests", attachment: null, returnTo: null, ownSid: SID },
      mintHumanApproval(HUMAN, "own-send", pd.peerId, own.clock.now()));
    const pass = a.core.tick();
    await writingAtSam(d.core);
    await d.core.setConfig({ ownControl: false });
    release();
    await pass;
    assert.equal(d.core.store.listInbound().length, 0, "nothing created after own control went off");
    const o = a.core.store.getOutbound(t.id)!;
    assert.deepEqual([o.state, o.failReason], ["failed", "own-off"]);
  } finally { await own.close(); }
});

/** Slow disk: the next write of inbox.json takes its snapshot, then waits on the gate before it reaches the disk. */
function slowNextWrite(store: unknown): { release: () => void; inWrite: Promise<void> } {
  type File = { path: string; queue: Promise<void>; commit(s: () => unknown, w?: () => void): Promise<void> };
  const f = (store as Record<string, File>).inboxFile;
  const real = f.commit.bind(f);
  let release!: () => void;
  const gate = new Promise<void>((res) => { release = res; });
  let entered!: () => void;
  const inWrite = new Promise<void>((res) => { entered = res; });
  let used = false;
  // The same step as AtomicJsonFile.commit, with a wait between the snapshot and the write.
  f.commit = (snapshot, written) => {
    if (used) return real(snapshot, written);
    used = true;
    const p = f.queue.then(async () => {
      const data = snapshot();
      entered();
      await gate;
      await writeJsonAtomic(f.path, data);
      written?.();
    });
    f.queue = p.catch(() => undefined);
    return p;
  };
  return { release, inWrite };
}

test("a pair removed while its question is on the way to the disk: no open question is left and nobody is told about it", async () => {
  const r = await startPeopleRig(["n", "s"]);
  const apiS = await localApi(r, r.n.s);
  try {
    const { n, s } = r.n;
    await pairNodes(r, n, s);
    await giveOwn(r, s, n);
    s.host.addSession({ sid: SID, name: "api" });
    const pn = peerAt(n, s), ps = peerAt(s, n);
    let told = 0;
    const events = (s.core as unknown as { events: { onOwnPrompt: ((t: unknown) => void) | null } }).events;
    const prev = events.onOwnPrompt;
    events.onOwnPrompt = (t) => { told++; prev?.(t); };
    const slow = slowNextWrite(s.core.store);
    const q = ownPrompt(r, n, s, SID, "Still there?");
    const pass = n.core.tick();
    await writingAtSam(s.core);
    await slow.inWrite;
    const removed = s.core.removePair(mintHumanApproval(HUMAN, "remove", ps.peerId, r.clock.now())!, ps.peerId);
    slow.release();
    await removed;
    await pass;
    assert.deepEqual(s.core.store.listInbound().filter((t) => t.state === "received").map((t) => t.quote), [], "no open question of a removed pair");
    assert.equal(told, 0, "no notification for it");
    await s.core.store.flush();
    const disk = JSON.parse(readFileSync(join(s.dir, "inbox.json"), "utf8")) as { tasks: { state: string }[] };
    assert.deepEqual(disk.tasks.filter((t) => t.state === "received"), [], "nor on disk");
    assert.deepEqual([n.core.store.getOutbound(q.id)!.state, n.core.store.getOutbound(q.id)!.heldReason], ["held", "not-paired"]);
  } finally { await apiS.close(); await r.close(); }
});

test("a pair paused while its question is on the way to the disk: Nora reads paused, and neither the disk nor a restart leaves an open question", async () => {
  const r = await startPeopleRig(["n", "s"]);
  let back: MultiplayerCore | null = null;
  try {
    const { n, s } = r.n;
    await pairNodes(r, n, s);
    await giveOwn(r, s, n);
    s.host.addSession({ sid: SID, name: "api" });
    const pn = peerAt(n, s), ps = peerAt(s, n);
    let told = 0;
    const events = (s.core as unknown as { events: { onOwnPrompt: ((t: unknown) => void) | null } }).events;
    const prev = events.onOwnPrompt;
    events.onOwnPrompt = (t) => { told++; prev?.(t); };
    const slow = slowNextWrite(s.core.store);
    const q = ownPrompt(r, n, s, SID, "Paused meanwhile?");
    const pass = n.core.tick();
    await writingAtSam(s.core);
    await slow.inWrite;
    // Nothing else writes inbox.json after the pause: only the entrance can take the question off the disk again.
    await s.core.trust.commit(s.core.trust.planSetState(mintHumanApproval(HUMAN, "pause", ps.peerId, r.clock.now())!, ps.peerId, "paused"));
    slow.release();
    await pass;
    const o = n.core.store.getOutbound(q.id)!;
    assert.deepEqual([o.state, o.heldReason], ["held", "paused"], "Nora was told paused");
    assert.equal(told, 0, "no notification for it");
    await s.core.store.flush();
    const disk = JSON.parse(readFileSync(join(s.dir, "inbox.json"), "utf8")) as { tasks: { state: string }[] };
    assert.deepEqual(disk.tasks.filter((t) => t.state === "received"), [], "not on disk");
    s.flow.stop();
    await s.core.close();
    back = await restartCore(r, s);
    assert.deepEqual(back.store.listInbound().filter((t) => t.state === "received").map((t) => t.quote), [], "nor after a restart");
  } finally { await back?.close(); await r.close(); }
});

test("protocol headers: every answer says this build's protocol; a request with or without them verifies the same (they are not signed)", async () => {
  const rig = await paired();
  try {
    const plain = await signedFromA(rig, "GET", "/a2a/v1/tasks", "");
    assert.equal(plain.status, 200, "a request as protocol 1 sends it (no header) still verifies");
    assert.deepEqual([plain.headers["modularos-protocol"], plain.headers["modularos-protocol-min"]], [String(MP_PROTOCOL), String(MP_PROTOCOL_MIN)]);
    const withHeader = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { headers: { "modularos-protocol": "2", "modularos-protocol-min": "1" } });
    assert.equal(withHeader.status, 200);
    // Refusals before any verification carry them too.
    const nt = await raw(rig.nodes.b.port, "GET", "/a2a/v1/tasks", { host: HOST });
    assert.equal(nt.headers["modularos-protocol"], String(MP_PROTOCOL));
    // The client's signature base: exactly the components of protocol 1; the headers ride beside it.
    const client = new PeerClient({ signer: rig.nodes.a.core.signer, now: rig.clock.now });
    const p = await client.prepare("https://b.example.ts.net:8443", "GET", "/a2a/v1/tasks", "", undefined);
    assert.equal(p.headers["modularos-protocol"], String(MP_PROTOCOL));
    const input = String(p.headers["signature-input"]);
    assert.ok(input.startsWith(`mo=(${REQUEST_COMPONENTS.map((c) => `"${c}"`).join(" ")});`), input);
    assert.ok(!input.includes("modularos-protocol"));
    // A prepared request verifies at an entrance that ignores the headers (as an older one does).
    const parsed = parseSignatureHeaders(p.headers["signature-input"], p.headers["signature"]);
    const v = verifyRequest(parsed, { method: "GET", authority: HOST, path: "/a2a/v1/tasks", query: "?", body: Buffer.alloc(0), a2aVersion: A2A_VERSION,
      extensions: EXTENSIONS_HEADER_VALUE }, { contentDigest: p.headers["content-digest"] }, rig.nodes.a.core.signer.publicJwk(), rig.clock.now());
    assert.equal(v.ok, true);
  } finally { await rig.close(); }
});

test("readable refusal: an unknown key without the header gets the empty 403 of protocol 1; with protocol 2 a 403 not-paired signed by this Mac", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    const nonce = "r".repeat(22);
    const old = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { nonce });
    assert.deepEqual([old.status, old.body, old.headers["signature"], old.headers["signature-input"]], [403, "", undefined, undefined], "byte for byte the refusal of protocol 1");
    const nonce2 = "s".repeat(22);
    const now = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { nonce: nonce2, headers: { "modularos-protocol": "2" } });
    assert.equal(now.status, 403);
    assert.deepEqual(JSON.parse(now.body), { error: "not-paired" });
    assert.equal(verifyResponse({ signatureInput: now.headers["signature-input"], signature: now.headers["signature"], contentDigest: now.headers["content-digest"] },
      403, Buffer.from(now.body), rig.nodes.b.core.signer.publicJwk(), nonce2, rig.clock.now()), true, "signed by B, bound to the request's nonce");
    // A higher number is read the same way; nothing is recorded for an unknown key.
    const later = await signedFromA(rig, "GET", "/a2a/v1/tasks", "", { headers: { "modularos-protocol": "7" } });
    assert.deepEqual(JSON.parse(later.body), { error: "not-paired" });
    assert.equal(rig.nodes.b.core.trust.list().length, 0);
    // The valve stays in front: an unsigned request gets 401 whatever it says.
    const uns = await raw(rig.nodes.b.port, "GET", "/a2a/v1/tasks", { host: HOST, "tailscale-user-login": "a@example.test", "modularos-protocol": "2" });
    assert.deepEqual([uns.status, uns.body], [401, ""]);
  } finally { await rig.close(); }
});

test("protocol of a pair: learned from verified requests and answers on both sides; GET peers shows it and who needs an update", async () => {
  const r = await startPeopleRig(["n", "s"]);
  const apiN = await localApi(r, r.n.n);
  try {
    const { n, s } = r.n;
    await pairNodes(r, n, s);
    await giveOwn(r, s, n);
    s.host.addSession({ sid: SID, name: "api" });
    // Pairing alone tells both sides (the pair requests carry the header, the accept's answer too).
    assert.deepEqual([peerAt(n, s).peerProtocol, peerAt(s, n).peerProtocol], [MP_PROTOCOL, MP_PROTOCOL]);
    const view = (await apiN.call("GET", "peers")).json.peers[0];
    assert.deepEqual([view.protocol, view.needsUpdate], [MP_PROTOCOL, null]);
    const st = (await apiN.call("GET", "status")).json;
    assert.deepEqual([st.protocol, st.protocolMin], [MP_PROTOCOL, MP_PROTOCOL_MIN]);
    // Sam's Mac answers as protocol 1 from now on (an older build): the next verified answer says so.
    r.rig.serve("n", "s").mutateResponse = (status, headers, body) => {
      const h = { ...headers };
      delete h["modularos-protocol"]; delete h["modularos-protocol-min"];
      return { status, headers: h, body };
    };
    const q = ownPrompt(r, n, s, SID, "Lunch?");
    await delivered(n, q.id);
    assert.equal(peerAt(n, s).peerProtocol, 1);
    assert.equal((await apiN.call("GET", "peers")).json.peers[0].needsUpdate, null, "protocol 1 is still spoken here");
  } finally { await apiN.close(); await r.close(); }
});

test("update needed the other way: a Mac whose lowest protocol is above this one holds everything, the request to update too", async () => {
  const r = await startPeopleRig(["n", "s"]);
  try {
    const { n, s } = r.n;
    await pairNodes(r, n, s);
    await giveOwn(r, s, n);
    s.host.addSession({ sid: SID, name: "api" });
    const ps = n.core.trust.byId(peerAt(n, s).peerId)!;
    n.core.trust.noteProtocol(ps.peerId, MP_PROTOCOL + 1, MP_PROTOCOL + 1);
    assert.equal((n.core.peerView(ps) as { needsUpdate: string | null }).needsUpdate, "you");
    const q = ownPrompt(r, n, s, SID, "Hi");
    await n.core.tick();
    assert.deepEqual([n.core.store.getOutbound(q.id)!.state, n.core.store.getOutbound(q.id)!.heldReason], ["held", "update-needed"]);
    assert.equal(s.core.store.listInbound().length, 0);
  } finally { await r.close(); }
});

// ── Etap 1: pair lifecycle at the entrance ──

test("pair/bye: an unknown key gets the refusal of any unknown key; the pinned key in any state marks the pair gone and closes its open requests; a bad body is a signed 400; a replay is 401", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    const bye = JSON.stringify({ v: 1 });
    const unknown = await signedFromA(rig, "POST", PAIR_BYE_PATH, bye);
    assert.deepEqual([unknown.status, unknown.body, unknown.headers["signature"]], [403, "", undefined], "an unknown key: the empty 403 of protocol 1");
    const unknown2 = await signedFromA(rig, "POST", PAIR_BYE_PATH, bye, { headers: { "modularos-protocol": "2" } });
    assert.deepEqual([unknown2.status, JSON.parse(unknown2.body)], [403, { error: "not-paired" }]);
    await pairNodes(rig, rig.nodes.a, rig.nodes.b);
    await giveOwn(rig, rig.nodes.b, rig.nodes.a);
    const b = rig.nodes.b;
    const atB = () => b.core.trust.byLogin(rig.nodes.a.login)!;
    // An open request of A waits at B.
    assert.equal((await signedFromA(rig, "POST", "/a2a/v1/message:send", msg())).status, 200);
    assert.equal(b.core.store.listInbound()[0].state, "allowed");
    for (const body of ["{}", JSON.stringify({ v: 2 }), JSON.stringify({ v: 1, x: 1 }), "nope"]) {
      const bad = await signedFromA(rig, "POST", PAIR_BYE_PATH, body);
      assert.deepEqual([bad.status, JSON.parse(bad.body)], [400, { error: "bad-request" }], body);
    }
    assert.equal(atB().gone, undefined);
    // While a new key waits for B's person (any state counts), the pinned key says goodbye.
    b.core.trust.markKeyChanged(atB().peerId, KeySigner.generate().publicJwk());
    const nonce = "y".repeat(22);
    const ok = await signedFromA(rig, "POST", PAIR_BYE_PATH, bye, { nonce });
    assert.equal(ok.status, 200);
    assert.deepEqual(JSON.parse(ok.body), { state: "gone" });
    assert.equal(verifyResponse({ signatureInput: ok.headers["signature-input"], signature: ok.headers["signature"], contentDigest: ok.headers["content-digest"] },
      200, Buffer.from(ok.body), b.core.signer.publicJwk(), nonce, rig.clock.now()), true, "signed by B and bound to the nonce");
    assert.equal(atB().gone?.by, "peer");
    assert.equal(atB().state, "key-changed", "a lowering only: nothing else changes");
    assert.deepEqual([b.core.store.listInbound()[0].state, b.core.store.listInbound()[0].reason], ["failed", "pair-removed"]);
    const again = await signedFromA(rig, "POST", PAIR_BYE_PATH, bye, { nonce });
    assert.equal(again.status, 401, "the nonce was remembered");
    assert.ok((await journalOf(b as never)).some((l) => l.ev === "peer.bye-received"));
  } finally { await rig.close(); }
});

test("pair with the repair header: refused `removed` (signed) only for a key a person here removed; without the header the same request is an ordinary invite card", async () => {
  const rig = await startRig(["a", "b"]);
  try {
    const { a, b } = rig.nodes;
    await pairNodes(rig, a, b);
    const atB = b.core.trust.byLogin(a.login)!;
    await b.core.removePair(mintHumanApproval(HUMAN, "remove", atB.peerId, rig.clock.now())!, atB.peerId);
    await b.core.byes;
    const body = { v: 1, displayName: "A", address: a.address, key: a.core.signer.publicJwk(), invite: "R".repeat(22), version: "0.0.0-test" };
    const r = await a.core.client.pair(b.address, body, { key: b.core.signer.publicJwk(), repair: true });
    assert.deepEqual([r.kind, r.status, r.kind === "error" ? r.json : null], ["error", 403, { error: "removed" }], "signed by B");
    assert.equal(b.core.trust.byLogin(a.login), null, "no card for an automatic repair");
    const manual = await a.core.client.pair(b.address, { ...body, invite: "S".repeat(22) }, { key: b.core.signer.publicJwk() });
    assert.deepEqual([manual.kind, manual.status], ["ok", 202]);
    assert.equal(b.core.trust.byLogin(a.login)!.state, "invited-in", "a person's request shows the card");
    // A key nobody removed here with the header: an ordinary invite too.
    const c = KeySigner.generate();
    const other = new PeerClient({ signer: c, now: rig.clock.now, connect: () => ({ protocol: "http:", host: "127.0.0.1", port: rig.serve("a", "b").port }) });
    const fresh = await other.pair(b.address, { ...body, address: "https://c.example.ts.net:8443", key: c.publicJwk(), invite: "T".repeat(22) }, { repair: true });
    assert.deepEqual([fresh.kind, fresh.status], ["ok", 202]);
  } finally { await rig.close(); }
});
