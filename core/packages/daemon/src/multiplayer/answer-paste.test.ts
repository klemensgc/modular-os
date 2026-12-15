/** Multiplayer, sender side of a request to another person's agent (lines N-2…N-5): the answer is untrusted text from
 *  another Mac. Since 2.10 (WP-SUPERAGENT-CC §4.5) it is never pasted into a session: it stays a card, and the asking
 *  agent reads it through `modularos ask --wait`; the app learns only the kind of executor on Sam's Mac. */
import test from "node:test";
import assert from "node:assert/strict";
import { remoteMeta, taskMeta } from "./a2a-map";
import { settle, type FlowNode } from "./testing/flow-rig";
import { pairNodes } from "./testing/flow-rig";
import { AGENT, localApi, peerAt, startPeopleRig } from "./testing/people";
import type { InboundTask, OutboundTask } from "./types";

const SID_N = "aaaaaaaa-1111-4111-8111-111111111111";
const SID_B = "cccccccc-3333-4333-8333-333333333333";

async function answered(n: FlowNode, s: FlowNode, over: Partial<OutboundTask> = {}): Promise<OutboundTask> {
  const t = await n.core.createOutbound({ peerId: peerAt(n, s).peerId, kind: "ask-agent", quote: "Which port?", attachment: null, returnTo: SID_N,
    returnName: "nora-api" });
  n.core.store.updateOutbound(t.id, { state: "answered", answer: { text: "Port 8080.", truncated: false, masked: 0 }, delivery: "pending",
    statusAt: { ...t.statusAt, answer: n.core.store.getOutbound(t.id)!.createdAt }, ...over });
  return n.core.store.getOutbound(t.id)!;
}

test("N-2 (WP-SUPERAGENT-CC §4.5): an answer is never pasted, also into a session that asks; an attempt an older build left on disk stays a card that says it may also be there", async () => {
  const r = await startPeopleRig(["n", "s"]);
  const { n, s } = r.n;
  try {
    await pairNodes(r, n, s);
    n.host.addSession({ sid: SID_N, name: "nora-api", permissionMode: "default" });
    const t = await answered(n, s);
    n.flow.delivery.consider(n.core.store.getOutbound(t.id)!);
    await settle(n);
    assert.deepEqual([n.core.store.getOutbound(t.id)!.delivery, n.core.store.getOutbound(t.id)!.deliveryNote], ["card-only", "refused"]);
    const old = await answered(n, s, { deliveryTryAt: r.clock.now() - 1 } as Partial<OutboundTask>);
    n.flow.delivery.consider(n.core.store.getOutbound(old.id)!);
    await settle(n);
    assert.deepEqual([n.core.store.getOutbound(old.id)!.delivery, n.core.store.getOutbound(old.id)!.deliveryNote], ["card-only", "unsure"]);
    assert.deepEqual(n.host.sends, [], "zero InputService calls");
  } finally { await r.close(); }
});

test("N-4: Nora's Mac learns only the kind of executor (Codex task or Claude Code session), never a name, project or path", () => {
  const base = { id: "mpt_1", kind: "ask-agent", state: "working", deliveredAt: 1, seenAt: 2, allowedAt: 3, workingAt: 4, answeredAt: null,
    decideBy: 9, reason: null, declineText: null, depth: 0, agentSid: SID_B } as unknown as InboundTask;
  const codex = { ...base, executor: { kind: "codex-task", project: "/Users/nobody/work/billing-api", projectName: "billing-api", mode: "read-only" } } as InboundTask;
  const m = taskMeta(codex) as unknown as Record<string, unknown>;
  assert.equal(m.executor, "codex-task");
  assert.equal(JSON.stringify(m).includes("billing-api"), false, "no project");
  assert.equal(JSON.stringify(m).includes(SID_B), false, "no session id");
  assert.equal((taskMeta(base) as unknown as Record<string, unknown>).executor, "claude-session");
  assert.equal((taskMeta({ ...base, allowedAt: null, state: "received" } as InboundTask) as unknown as Record<string, unknown>).executor, null, "nothing before approval");
  assert.equal((taskMeta({ ...base, kind: "ask-person" } as InboundTask) as unknown as Record<string, unknown>).executor, null);
  // Read on Nora's Mac: only the two kinds pass; anything else (a name, a path, an object) is dropped.
  assert.equal(remoteMeta({ executor: "codex-task" }).executor, "codex-task");
  for (const bad of ["/Users/nobody", "billing-api", "codex", { kind: "codex-task" }, 7]) assert.equal(remoteMeta({ executor: bad }).executor, undefined, String(bad));
});

test("N-4: the executor kind reaches Nora's outbox view after approval; N-5: answer targets are Claude Code and Codex sessions that ask, read by humans only", async () => {
  const r = await startPeopleRig(["n", "s"]);
  const { n, s } = r.n;
  const api = await localApi(r, n);
  try {
    await pairNodes(r, n, s);
    const t = await answered(n, s, { executorKind: "codex-task" });
    const v = (await api.call("GET", `outbox/${t.id}`)).json.task;
    assert.deepEqual([v.executor, v.returnName, v.deliveryNote], ["codex-task", "nora-api", null]);
    n.host.addSession({ sid: SID_N, name: "nora-api", cwd: "/Users/nobody/work/api", permissionMode: "default" });
    n.host.addSession({ sid: SID_B, name: "yolo", permissionMode: "bypassPermissions" });
    n.host.addSession({ sid: "dddddddd-4444-4444-8444-444444444444", name: "fresh", permissionMode: null });
    n.host.addSession({ sid: "eeeeeeee-5555-4555-8555-555555555555", name: "codex-1", agent: "codex" });
    n.host.addSession({ sid: "ffffffff-6666-4666-8666-666666666666", name: "codex-yolo", agent: "codex", permissionMode: "bypassPermissions" });
    const list = await api.call("GET", "outbox/sessions");
    assert.equal(list.status, 200);
    // A Codex session that asks is an answer target too (the answer is pasted there like in Claude Code); one that never asks is not.
    assert.deepEqual(list.json.sessions, [{ sid: SID_N, name: "nora-api", project: "api" }, { sid: "eeeeeeee-5555-4555-8555-555555555555", name: "codex-1", project: null }]);
    assert.equal((await api.call("GET", "outbox/sessions", undefined, AGENT)).status, 403, "an agent cannot list where answers go");
  } finally { await api.close(); await r.close(); }
});
