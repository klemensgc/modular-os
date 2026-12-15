/** Multiplayer flow (approval, execution of requests 2.9 handed to a session, answer, delivery, sending, chain) on two/three in-process instances with real
 *  HTTP, stand-ins for `tailscale serve`, a fake clock and a stand-in host (InputService + transcript). Ports are
 *  chosen by the OS. */
import test from "node:test";
import assert from "node:assert/strict";
import { createServer, request, type Server } from "node:http";
import { PeerGuard, type PeerInfo } from "../core/peer-guard";
import { LocalRoutes } from "./local-routes";
import { DECIDE_MS, EMPTY_ANSWER_TEXT } from "./constants";
import { OutboundError } from "./outbound";
import { SchemaError } from "./schema";
import { Consent } from "./consent";
import { readRemoteTask } from "./a2a-map";
import { PeerClient } from "./peer-client";
import { KeySigner } from "./signer";
import { localApi, peerAt, startPeopleRig } from "./testing/people";
import { listenLocal } from "./testing/harness";
import { delivered, pairNodes, pump, settle, startFlowRig, type FlowNode, type FlowRig } from "./testing/flow-rig";
import { newMarker } from "./prompt-templates";

const SID_A = "aaaaaaaa-1111-4111-8111-111111111111";
const SID_B = "bbbbbbbb-2222-4222-8222-222222222222";
const SID_B2 = "bbbbbbbb-3333-4333-8333-333333333333";
const SECRET = ["ghp_", "A1b2C3d4E5f6G7h8I9j0", "K1l2M3n4O5p6Q7r8S9t0"].join("");

async function send(r: FlowRig, from: FlowNode, to: FlowNode, body: Record<string, unknown>) {
  const peer = from.core.trust.byLogin(to.login)!;
  const pv = await from.flow.outbound.preview({ to: peer.peerId, kind: "ask-agent", quote: "q", attachment: null, returnTo: null, ...body } as never);
  assert.ok(pv.previewToken, "preview not blocked");
  const t = from.flow.outbound.send(pv.previewToken);
  await delivered(from, t.id);
  await settle(...Object.values(r.n));
  return { out: from.core.store.getOutbound(t.id)!, inbound: to.core.store.listInbound().find((x) => x.senderTaskId === t.id)! };
}

/** What the person approves (content + live view line), as the card shows it. */
const hashOf = (n: FlowNode, id: string): string => n.flow.consent.consentHash(n.core.store.getInbound(id)!);

/** A request 2.9 already typed into b's session, found working after an update. Since 2.10 (WP-SUPERAGENT-CC §6.1)
 *  nothing hands a person's request to a session; such a task ends as before (its turn's end, Stop, a restart). */
async function handedOff(r: FlowRig, b: FlowNode, id: string, quote: string, sid = SID_B): Promise<void> {
  const now = r.clock.now(), marker = newMarker();
  b.core.store.updateInbound(id, { state: "allowed", allowedAt: now, agentSid: sid, live: "off", executor: { kind: "claude-session", permissions: "asks" } } as never,
    { expectState: "received" });
  b.core.store.updateInbound(id, { state: "working", workingAt: now, promptMarker: marker, handedOffAt: now } as never, { expectState: "allowed" });
  b.host.push(sid, { type: "user", message: { role: "user", content: `[modularOS Multiplayer MP-${marker}] ${quote}` } });
  const s = b.host.sessions().find((x) => x.sid === sid);
  b.host.addSession({ ...(s ?? { sid }), sid, idle: false });
  await b.flow.exec.recover();
  b.host.addSession({ ...b.host.sessions().find((x) => x.sid === sid)!, idle: true });
  await settle(b);
  assert.equal(b.core.store.getInbound(id)!.state, "working");
}

async function withRig(names: string[], fn: (r: FlowRig) => Promise<void>): Promise<void> {
  const r = await startFlowRig(names);
  try { await fn(r); } finally { await r.close(); }
}

test("ask-agent: the card refuses a session (executor-retired, N2); a request 2.9 handed to a session ends at Stop and its answer stays a card at the sender", () => withRig(["a", "b"], async (r) => {
  const { a, b } = r.n;
  await pairNodes(r, a, b);
  a.host.addSession({ sid: SID_A });
  b.host.addSession({ sid: SID_B, name: "api" });
  const { out, inbound } = await send(r, a, b, { quote: "Which port does the board use?", returnTo: SID_A });
  assert.equal(out.state, "delivered");
  const card = b.flow.consent.card(inbound.id) as Record<string, unknown>;
  assert.equal((card.from as { verified: boolean }).verified, true);
  assert.ok((card.remainingMs as number) > 0 && (card.remainingMs as number) <= DECIDE_MS);
  await b.flow.consent.seen(inbound.id);
  await assert.rejects(b.flow.consent.allow(inbound.id, { contentHash: hashOf(b, inbound.id), executor: { kind: "claude-session", sid: SID_B } }),
    (e: unknown) => e instanceof OutboundError && e.status === 409 && e.code === "executor-retired");
  await assert.rejects(b.flow.consent.allow(inbound.id, { contentHash: hashOf(b, inbound.id), agent: SID_B }), SchemaError, "the 2.9 body is malformed now");
  assert.equal(b.host.sends.length, 0, "nothing typed");
  await handedOff(r, b, inbound.id, "Which port does the board use?");
  assert.deepEqual(b.flow.originOf(SID_B), { mpTaskId: inbound.id, fromDisplayName: "A" });
  b.host.reply(SID_B, "Port 47823.", { noise: true });
  b.host.humanPrompt(SID_B, "something else");
  b.host.reply(SID_B, "not part of the answer");
  b.host.stop(SID_B);
  await settle(b);
  assert.equal(b.core.store.getInbound(inbound.id)!.state, "answered");
  assert.equal(b.core.store.getInbound(inbound.id)!.answer!.text, "Port 47823.");
  await pump(r, a);
  const o = a.core.store.getOutbound(out.id)!;
  assert.equal(o.state, "answered");
  assert.ok(o.statusAt.seen && o.statusAt.answer, "ladder has Seen and Answer");
  await settle(a);
  assert.equal(a.host.sends.length, 0, "the answer is never typed into the waiting session (§4.5)");
  assert.equal(a.core.store.getOutbound(out.id)!.delivery, "card-only");
  const board = a.flow.board() as { outbox: { label: string; ladder: { label: string; at: number | null }[] }[] };
  assert.equal(board.outbox[0].label, "Answer");
  assert.equal(board.outbox[0].ladder.length, 6);
}));

test("decline with reason, 80-character limit; expiry after 10 minutes; ask-person with alwaysOpenQuestions answers without running anything", () => withRig(["a", "b"], async (r) => {
  const { a, b } = r.n;
  await pairNodes(r, a, b);
  b.host.addSession({ sid: SID_B });
  const d = await send(r, a, b, { quote: "Please run the migration" });
  assert.throws(() => Consent.declineReason({ reason: "x".repeat(81) }), SchemaError);
  await assert.rejects(b.flow.consent.decline(d.inbound.id, { reason: "x".repeat(81) }), SchemaError);
  await b.flow.consent.decline(d.inbound.id, { reason: "Not today" });
  await pump(r, a);
  assert.equal(a.core.store.getOutbound(d.out.id)!.state, "declined");
  assert.equal(a.core.store.getOutbound(d.out.id)!.declineText, "Not today");

  const e = await send(r, a, b, { quote: "Late one" });
  r.clock.advance(DECIDE_MS + 1);
  await assert.rejects(b.flow.consent.allow(e.inbound.id, { contentHash: hashOf(b, e.inbound.id), executor: { kind: "superagent" } }), (x: unknown) => x instanceof OutboundError && x.code === "expired");
  await pump(r, a, 1000);
  assert.equal(a.core.store.getOutbound(e.out.id)!.state, "expired");

  const peerA = b.core.trust.byLogin(a.login)!;
  const { mintHumanApproval } = await import("./trust-store");
  b.core.trust.setAlwaysOpen(mintHumanApproval({ pid: 1, kind: "human" }, "always-open", peerA.peerId, r.clock.now())!, peerA.peerId, true);
  const q = await send(r, a, b, { kind: "ask-person", quote: "Lunch at 1?" });
  // Etap 2: "Always allow" hands questions to this Mac's agent that answers; with no agent here it stays a card.
  assert.equal(q.inbound.state, "received");
  await assert.rejects(b.flow.consent.allow(q.inbound.id, { contentHash: hashOf(b, q.inbound.id), executor: { kind: "claude-session", sid: SID_B } }), (x: unknown) => x instanceof OutboundError && x.code === "answer-instead");
  await b.flow.consent.answer(q.inbound.id, { contentHash: hashOf(b, q.inbound.id), text: "Yes" });
  assert.equal(b.host.sends.length, 0, "nothing ran on the recipient's Mac");
  await pump(r, a);
  const o = a.core.store.getOutbound(q.out.id)!;
  assert.equal(o.state, "answered");
  assert.equal(o.answer!.text, "Yes");
  assert.equal(o.delivery, "card-only");
}));

test("executor (a request 2.9 handed to a session): StopFailure → failed, review waits for Send, empty answer text", () => withRig(["a", "b"], async (r) => {
  const { a, b } = r.n;
  await pairNodes(r, a, b);
  b.host.addSession({ sid: SID_B });
  const f = await send(r, a, b, { quote: "fails" });
  await handedOff(r, b, f.inbound.id, "fails");
  b.host.stop(SID_B, true);
  await settle(b);
  assert.equal(b.core.store.getInbound(f.inbound.id)!.reason, "error");

  b.core.store.setConfig({ reviewAnswers: true });
  const rv = await send(r, a, b, { quote: "review me" });
  await handedOff(r, b, rv.inbound.id, "review me");
  b.host.stop(SID_B);
  await settle(b);
  const t = b.core.store.getInbound(rv.inbound.id)!;
  assert.equal(t.state, "answer-ready");
  assert.equal(t.answer!.text, EMPTY_ANSWER_TEXT);
  await pump(r, a);
  assert.equal(a.core.store.getOutbound(rv.out.id)!.state, "working", "sender sees Working until the person sends");
  await b.flow.consent.send(rv.inbound.id, { text: "Short version" });
  await pump(r, a);
  assert.equal(a.core.store.getOutbound(rv.out.id)!.answer!.text, "Short version");
  assert.equal(b.host.sends.length, 0, "nothing typed by 2.10");
}));

test("sending: preview equals what leaves, strong secret blocks, token is one-time, answer of a gone session stays a card, cancel", () => withRig(["a", "b"], async (r) => {
  const { a, b } = r.n;
  await pairNodes(r, a, b);
  const peer = a.core.trust.byLogin(b.login)!;
  const blocked = await a.flow.outbound.preview({ to: peer.peerId, kind: "ask-person", quote: `use ${SECRET}`, attachment: null, returnTo: null });
  assert.equal(blocked.blocked, "strong-secret");
  assert.equal(blocked.previewToken, null);
  assert.throws(() => a.flow.outbound.send(null), (e: unknown) => e instanceof OutboundError && e.status === 409);
  const blockedDiff = await a.flow.outbound.preview({ to: peer.peerId, kind: "review-attachment", quote: "look", attachment: { diff: `+key=${SECRET}\n` }, returnTo: null });
  assert.equal(blockedDiff.blocked, "strong-secret");

  a.host.addSession({ sid: SID_A });
  const pv = await a.flow.outbound.preview({ to: peer.peerId, kind: "review-attachment", quote: "Review this", attachment: { diff: "--- a\n+++ b\n+x\n" }, returnTo: SID_A });
  const t = a.flow.outbound.send(pv.previewToken);
  assert.throws(() => a.flow.outbound.send(pv.previewToken), (e: unknown) => e instanceof OutboundError && e.code === "preview-expired");
  await delivered(a, t.id);
  const sentBody = JSON.parse(r.rig.serve("a", "b").last!.body.toString("utf8"));
  assert.equal(sentBody.message.parts[0].text, pv.exact.quote);
  assert.equal(sentBody.message.parts[1].text, pv.exact.attachment!.text);
  const inbound = b.core.store.listInbound().find((x) => x.senderTaskId === t.id)!;
  assert.equal(inbound.attachment!.sha256, pv.exact.attachment!.sha256);
  // The waiting session disappears before the answer.
  a.host.removeSession(SID_A);
  b.host.addSession({ sid: SID_B });
  await handedOff(r, b, inbound.id, "Review this");
  b.host.reply(SID_B, "Looks fine");
  b.host.stop(SID_B);
  await settle(b);
  await pump(r, a);
  await settle(a);
  assert.equal(a.core.store.getOutbound(t.id)!.delivery, "card-only");
  assert.equal(a.host.sends.length, 0);

  // Cancel in SUBMITTED.
  const pv2 = await a.flow.outbound.preview({ to: peer.peerId, kind: "ask-person", quote: "never mind", attachment: null, returnTo: null });
  const t2 = a.flow.outbound.send(pv2.previewToken);
  await delivered(a, t2.id);
  a.core.store.updateOutbound(t2.id, { state: "canceling", nextAttemptAt: r.clock.now() }, { expectState: ["delivered", "seen"] });
  await a.core.tick();
  assert.equal(a.core.store.getOutbound(t2.id)!.state, "canceled");
  assert.equal(b.core.store.listInbound().find((x) => x.senderTaskId === t2.id)!.state, "canceled");
}));

test("chain: agent proposal sends nothing, human approval sends with depth and referenceTaskIds; depth above 3 refused", () => withRig(["a", "b", "c"], async (r) => {
  const { a, b, c } = r.n;
  await pairNodes(r, a, b);
  await pairNodes(r, b, c);
  b.host.addSession({ sid: SID_B });
  const { inbound } = await send(r, a, b, { quote: "Ask C for the numbers" });
  await handedOff(r, b, inbound.id, "Ask C for the numbers");
  const toC = b.core.trust.byLogin(c.login)!;
  await assert.rejects(b.flow.chains.propose({ parentTaskId: inbound.id, to: toC.peerId, kind: "ask-person", quote: "Numbers?" }, { kind: "agent", agentSid: SID_B2 }),
    (e: unknown) => e instanceof OutboundError && e.code === "not-your-task");
  const p = await b.flow.chains.propose({ parentTaskId: inbound.id, to: toC.peerId, kind: "ask-person", quote: "Numbers?" }, { kind: "agent", agentSid: SID_B });
  assert.equal(p.state, "pending-human");
  assert.equal(b.core.store.listOutbound().length, 0, "nothing leaves before the person approves");
  const out = await b.flow.chains.approve(p.id);
  await delivered(b, out.id);
  const atC = c.core.store.listInbound()[0];
  assert.equal(atC.depth, 1);
  assert.equal(atC.parentLogin, a.login);
  assert.deepEqual(atC.referenceTaskIds, [inbound.id]);
  assert.equal(b.core.store.getOutbound(out.id)!.state, "delivered");
  // Depth limit: a parent at depth 3 cannot have a child.
  b.core.store.updateInbound(inbound.id, { depth: 3 });
  await assert.rejects(b.flow.chains.propose({ parentTaskId: inbound.id, to: toC.peerId, kind: "ask-person", quote: "deeper" }, { kind: "human", agentSid: null }),
    (e: unknown) => e instanceof OutboundError && e.code === "chain-too-deep");
}));

test("restart (WP-SUPERAGENT-CC §7.4): working finished from the transcript; allowed by 2.9 for a session without hand-off fails recipient-restarted", () => withRig(["a", "b"], async (r) => {
  const { a, b } = r.n;
  await pairNodes(r, a, b);
  b.host.addSession({ sid: SID_B });
  const w = await send(r, a, b, { quote: "long job" });
  await handedOff(r, b, w.inbound.id, "long job");
  b.host.reply(SID_B, "Done while the service was down.");
  const { Executor } = await import("./executor");
  const ex = new Executor({ store: b.core.store, trust: b.core.trust, journal: b.core.journal, grants: b.flow.grants, host: b.host, files: b.flow.files,
    now: r.clock.now, review: () => false });
  await ex.recover();
  assert.equal(b.core.store.getInbound(w.inbound.id)!.state, "answered");
  assert.equal(b.core.store.getInbound(w.inbound.id)!.answer!.text, "Done while the service was down.");
  const n = await send(r, a, b, { quote: "never typed" });
  b.core.store.updateInbound(n.inbound.id, { state: "allowed", allowedAt: r.clock.now(), agentSid: SID_B, executor: { kind: "claude-session", permissions: "asks" } } as never,
    { expectState: "received" });
  assert.equal(await b.flow.migrate(), 1);
  assert.deepEqual([b.core.store.getInbound(n.inbound.id)!.state, b.core.store.getInbound(n.inbound.id)!.reason], ["failed", "recipient-restarted"]);
  assert.equal(b.host.sends.length, 0, "nothing typed");
}));

function call(port: number, method: string, path: string, body?: unknown): Promise<{ status: number; json: any }> {
  return new Promise((resolve, reject) => {
    const b = body === undefined ? "" : JSON.stringify(body);
    const req = request({ host: "127.0.0.1", port, method, path, agent: false,
      headers: { "content-length": String(Buffer.byteLength(b)), ...(method === "POST" ? { "x-mc-dock": "1", "content-type": "application/json" } : {}) } }, (res) => {
      const c: Buffer[] = [];
      res.on("data", (d: Buffer) => c.push(d));
      res.on("end", () => { const t = Buffer.concat(c).toString("utf8"); let json: any = null; try { json = JSON.parse(t); } catch { json = t; } resolve({ status: res.statusCode ?? 0, json }); });
    });
    req.on("error", reject);
    req.end(b);
  });
}

test("routes: flow routes are human only (agent 403, chain/propose too); preview/send/board/allow through HTTP; 404 when off", () => withRig(["a", "b"], async (r) => {
  const { a, b } = r.n;
  await pairNodes(r, a, b);
  const who = { peer: { pid: 7, kind: "human" } as PeerInfo };
  const routes = new LocalRoutes(b.core, r.clock.now);
  b.flow.install(routes);
  const guard = new PeerGuard({ identify: async () => ({ ...who.peer }) });
  const srv: Server = createServer((req, res) => { void routes.handle(req, res, new URL(req.url ?? "/", "http://127.0.0.1"), (q) => guard.identify(q)); });
  const P = await listenLocal(srv);
  try {
    b.host.addSession({ sid: SID_B });
    const { inbound } = await send(r, a, b, { quote: "via routes" });
    const card = await call(P, "GET", `/api/multiplayer/inbox/${inbound.id}`);
    assert.equal(card.status, 200);
    assert.equal(card.json.card.contentHash, hashOf(b, inbound.id));
    assert.equal((await call(P, "GET", `/api/multiplayer/inbox/${inbound.id}/agents`)).status, 404);
    assert.equal((await call(P, "POST", `/api/multiplayer/inbox/${inbound.id}/allow`, { contentHash: "y".repeat(43), executor: { kind: "claude-session", sid: SID_B } })).json.error, "executor-retired");
    assert.equal((await call(P, "POST", `/api/multiplayer/inbox/${inbound.id}/decline`, { reason: "z".repeat(81) })).status, 400);
    who.peer = { pid: 8, kind: "agent", agent: "claude", agentSid: SID_B } as PeerInfo;
    for (const [m, path] of [["GET", "board"], ["GET", "inbox"], ["POST", `inbox/${inbound.id}/allow`], ["POST", "outbox/preview"], ["POST", "outbox/send"], ["POST", "chain/x_1/approve"]] as const) {
      assert.equal((await call(P, m, `/api/multiplayer/${path}`, m === "POST" ? {} : undefined)).status, 403, path);
    }
    const toA = b.core.trust.byLogin(a.login)!;
    const prop = await call(P, "POST", "/api/multiplayer/chain/propose", { parentTaskId: inbound.id, to: toA.peerId, kind: "ask-person", quote: "back to you" });
    assert.equal(prop.status, 403, "agent of another session");
    who.peer = { pid: 7, kind: "human" };
    await handedOff(r, b, inbound.id, "via routes");
    who.peer = { pid: 8, kind: "agent", agent: "claude", agentSid: SID_B } as PeerInfo;
    const prop2 = await call(P, "POST", "/api/multiplayer/chain/propose", { parentTaskId: inbound.id, to: toA.peerId, kind: "ask-person", quote: "back to you" });
    assert.deepEqual([prop2.status, prop2.json.error], [403, "agent-caller"], "no agent may propose a request to another person");
    assert.equal(b.core.store.listOutbound().length, 0);
    who.peer = { pid: 7, kind: "human" };
    assert.equal((await call(P, "POST", "/api/multiplayer/chain/propose", { parentTaskId: inbound.id, to: toA.peerId, kind: "ask-person", quote: "back to you" })).status, 200);
    who.peer = { pid: 7, kind: "human" };
    const pv = await call(P, "POST", "/api/multiplayer/outbox/preview", { to: toA.peerId, kind: "ask-person", quote: `token ${SECRET}` });
    assert.equal(pv.json.preview.blocked, "strong-secret");
    assert.equal((await call(P, "POST", "/api/multiplayer/outbox/send", { previewToken: null })).status, 409);
    const board = await call(P, "GET", "/api/multiplayer/board");
    assert.equal(board.json.inbox[0].label, "Working");
    assert.equal(board.json.proposals, 1);
    await b.core.acceptFrame({ t: "multiplayer.state", v: 1, n: 2, enabled: false, selfAddress: b.address, displayName: "B" });
    assert.equal((await call(P, "GET", "/api/multiplayer/board")).status, 404);
  } finally { await new Promise<void>((x) => { srv.closeAllConnections?.(); srv.close(() => x()); }); }
}));

test("confirming a new key of a pair closes its open requests and unread answers (key-changed): the new key never reads what the old one asked", async () => {
  const r = await startPeopleRig(["n", "s"]);
  const { n, s } = r.n;
  const api = await localApi(r, n);
  try {
    await pairNodes(r, n, s);
    const ask = async (quote: string) => {
      const pv = await s.flow.outbound.preview({ to: peerAt(s, n).peerId, kind: "ask-person", quote, attachment: null, returnTo: null });
      const t = await s.flow.outbound.sendDurable(pv.previewToken);
      await delivered(s, t.id);
      return { out: t.id, inbound: n.core.store.listInbound().find((x) => x.senderTaskId === t.id)! };
    };
    const open = await ask("Open question");
    const answered = await ask("Answered question");
    const card = (await api.call("GET", `inbox/${answered.inbound.id}`)).json.card;
    assert.equal((await api.call("POST", `inbox/${answered.inbound.id}/answer`, { contentHash: card.contentHash, text: "The answer." })).status, 200);
    // Sam's Mac offers a new key; Nora's human confirms it.
    const fresh = KeySigner.generate();
    const atN = peerAt(n, s);
    n.core.trust.markKeyChanged(atN.peerId, fresh.publicJwk());
    assert.equal((await api.call("POST", "peers/confirm-key", { peerId: atN.peerId, keyId: fresh.keyId() })).status, 200);
    const client = new PeerClient({ signer: fresh, now: r.clock.now, connect: () => ({ protocol: "http:", host: "127.0.0.1", port: r.rig.serve("s", "n").port }) });
    for (const t of [open, answered]) {
      const res = await client.get(n.address, n.core.signer.publicJwk(), t.inbound.id);
      assert.equal(res.kind, "ok", JSON.stringify(res));
      const view = readRemoteTask((res as { json: unknown }).json)!;
      assert.equal(view.state, "REJECTED", t.inbound.quote);
      assert.equal(view.meta.reason, "key-changed");
      assert.equal(view.answer, null, "no artifact");
    }
    const late = await api.call("POST", `inbox/${open.inbound.id}/answer`, { contentHash: (await api.call("GET", `inbox/${open.inbound.id}`)).json.card.contentHash, text: "late" });
    assert.equal(late.status, 409);
  } finally { await api.close(); await r.close(); }
});

