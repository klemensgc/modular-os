/** Multiplayer: the answer to a request to another person's agent, at the sender (lines Z-51, Z-52) and the approval
 *  routes outside the beta (Z-30). Nora asked Sam's agent; since 2.10 (WP-SUPERAGENT-CC §4.5) the answer is never
 *  typed into her session: it stays a card, read by `modularos ask --wait` or in People. */
import test from "node:test";
import assert from "node:assert/strict";
import { delivered, pairNodes, settle, type FlowNode } from "./testing/flow-rig";
import { localApi, NOT_APP, peerAt, startPeopleRig, type PeopleRig } from "./testing/people";
import type { OutboundTask } from "./types";

const SID_N = "aaaaaaaa-1111-4111-8111-111111111111";
const SID_S = "bbbbbbbb-2222-4222-8222-222222222222";

/** Nora's outgoing task as if Sam's answer had just been read (`answered`, delivery pending), sealed like a real one. */
async function answered(n: FlowNode, s: FlowNode, over: Partial<OutboundTask> = {}, kind: OutboundTask["kind"] = "ask-agent"): Promise<OutboundTask> {
  const t = await n.core.createOutbound({ peerId: peerAt(n, s).peerId, kind, quote: "Which port?", attachment: null, returnTo: SID_N });
  n.core.store.updateOutbound(t.id, { state: "answered", answer: { text: "Port 8080.", truncated: false, masked: 0 }, delivery: "pending",
    statusAt: { ...t.statusAt, answer: n.core.store.getOutbound(t.id)!.createdAt }, ...over });
  return n.core.store.getOutbound(t.id)!;
}

async function deliver(n: FlowNode, t: OutboundTask): Promise<string> {
  n.flow.delivery.consider(n.core.store.getOutbound(t.id)!);
  await settle(n);
  return n.core.store.getOutbound(t.id)!.delivery!;
}

/** Sam's task as an older build or the agent left it: walked through the allowed states on the store. */
function toState(s: FlowNode, id: string, state: "answered" | "answer-ready", text: string): void {
  s.core.store.updateInbound(id, { state: "allowed", allowedAt: 1, executor: { kind: "superagent", auto: false } } as never, { expectState: "received" });
  s.core.store.updateInbound(id, { state: "working", workingAt: 1 } as never, { expectState: "allowed" });
  s.core.store.updateInbound(id, { state, answeredAt: state === "answered" ? 2 : null, answer: { text, truncated: false, masked: 0 } } as never, { expectState: "working" });
}

test("Z-51 (WP-SUPERAGENT-CC §4.5): an agent's answer is never typed into Nora's session, whatever holds; it stays a card", async () => {
  const r = await startPeopleRig(["n", "s"]);
  const { n, s } = r.n;
  try {
    await pairNodes(r, n, s);
    for (const [agent, mode] of [["claude", "default"], ["claude", "plan"], ["codex", "default"], ["claude", "bypassPermissions"], ["claude", null]] as const) {
      n.host.addSession({ sid: SID_N, name: "nora-api", agent, permissionMode: mode });
      const t = await answered(n, s);
      assert.equal(await deliver(n, t), "card-only", `${agent} ${mode}`);
      n.host.removeSession(SID_N);
    }
    const person = await answered(n, s, {}, "ask-person");
    assert.equal(await deliver(n, person), "card-only");
    assert.deepEqual(n.host.sends, [], "zero InputService calls, with any caller");
  } finally { await r.close(); }
});

test("Z-52: control characters in an answer from the other Mac never reach Nora, even when that Mac sends them; nothing is typed", async () => {
  const r = await startPeopleRig(["n", "s"]);
  const { n, s } = r.n;
  const apiN = await localApi(r, n);
  try {
    await pairNodes(r, n, s);
    n.host.addSession({ sid: SID_N, name: "nora-api", permissionMode: "default" });
    const pv = await apiN.call("POST", "outbox/preview", { to: peerAt(n, s).peerId, kind: "ask-agent", quote: "Which port?", returnTo: SID_N });
    const sent = await apiN.call("POST", "outbox/send", { previewToken: pv.json.preview.previewToken });
    await delivered(n, sent.json.task.id);
    const inS = s.core.store.listInbound()[0];
    // A changed or older service on Sam's Mac hands out raw characters.
    toState(s, inS.id, "answered", "Port \u001b]0;x\u0007 8080.\r\u2028done");
    for (let i = 0; i < 10 && n.core.store.getOutbound(sent.json.task.id)!.state !== "answered"; i++) { r.clock.advance(15_000); await n.core.tick(); }
    await settle(n);
    const out = n.core.store.getOutbound(sent.json.task.id)!;
    assert.equal(out.state, "answered");
    assert.ok(!/[\u001b\r\u2028\u0007]/.test(out.answer!.text), "no ESC, CR, BEL or line separator");
    assert.ok(out.answer!.text.includes("\ufffd"));
    assert.equal(out.delivery, "card-only");
    assert.deepEqual(n.host.sends, []);
  } finally { await apiN.close(); await r.close(); }
});

test("Z-30: outside the beta answer review sends only from the app (403 app-only before anything changes)", async () => {
  const r = await startPeopleRig(["n", "s"], { beta: false });
  const { n, s } = r.n;
  const apiN = await localApi(r, n), apiS = await localApi(r, s);
  try {
    // Etap 6: review is per pair and on by default; the retired setting is accepted and changes nothing.
    await pairNodes(r, n, s, { review: true });
    assert.equal((await apiS.call("POST", "settings", { reviewAnswers: false })).status, 200);
    const pv = await apiN.call("POST", "outbox/preview", { to: peerAt(n, s).peerId, kind: "ask-agent", quote: "Which port?" });
    const sent = await apiN.call("POST", "outbox/send", { previewToken: pv.json.preview.previewToken });
    await delivered(n, sent.json.task.id);
    const inS = s.core.store.listInbound()[0];
    const hash = (await apiS.call("GET", `inbox/${inS.id}`)).json.card.contentHash;
    const out = await apiS.call("POST", `inbox/${inS.id}/allow`, { contentHash: hash, executor: { kind: "superagent" } }, NOT_APP);
    assert.deepEqual([out.status, out.json.error], [403, "app-only"], "allow from outside the app");
    assert.equal(s.core.store.getInbound(inS.id)!.state, "received");
    assert.equal(s.host.sends.length, 0);
    toState(s, inS.id, "answer-ready", "Port 8080.");
    const res = await apiS.call("POST", `inbox/${inS.id}/send`, {}, NOT_APP);
    assert.deepEqual([res.status, res.json.error], [403, "app-only"], "send from outside the app");
    assert.equal(s.core.store.getInbound(inS.id)!.state, "answer-ready");
    assert.equal((await apiS.call("POST", `inbox/${inS.id}/send`, {})).status, 200);
  } finally { await apiN.close(); await apiS.close(); await r.close(); }
});
