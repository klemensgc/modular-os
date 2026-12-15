/** Multiplayer consent, pure conditions without a rig, a network or a Codex process: a retired executor is refused
 *  (409 `executor-retired`, nothing written), and an answer with a strong secret never leaves (409 `strong-secret`,
 *  nothing written). A fast check, so a regression here is never
 *  mistaken for a slow or busy machine. */
import test from "node:test";
import assert from "node:assert/strict";
import { Consent } from "./consent";
import type { MultiplayerCore } from "./core";
import type { Executor } from "./executor";
import { GrantBook } from "./grants";
import type { FlowHost, FlowSession } from "./host";
import { OutboundError } from "./outbound";
import { SchemaError } from "./schema";
import type { InboundTask, PeerRecord } from "./types";

const NOW = 1_700_000_000_000;
const SECRET = ["ghp_", "A1b2C3d4E5f6G7h8I9j0", "K1l2M3n4O5p6Q7r8S9t0"].join("");
const S1: FlowSession = { sid: "11111111-aaaa-4aaa-8aaa-111111111111", name: "api", cwd: "/Users/nobody/work/api", agent: "claude", idle: true, terminalApp: false, permissionMode: "default" };
const S2: FlowSession = { sid: "22222222-bbbb-4bbb-8bbb-222222222222", name: "web", cwd: "/Users/nobody/work/web", agent: "claude", idle: true, terminalApp: false, permissionMode: "default" };

function task(kind: InboundTask["kind"]): InboundTask {
  return { id: "in_0001", owner: "nora@example.test", peerId: "peer_0123456789abcdef", senderTaskId: "out_1", contextId: "ctx_1", messageId: "msg_1",
    kind, quote: "What changed in the build?", attachment: null, contentHash: "C".repeat(43), depth: 0, parentLogin: null, referenceTaskIds: [],
    hasReturnTo: false, state: "received", reason: null, declineText: null, decideBy: NOW + 600_000, deliveredAt: NOW, seenAt: null, allowedAt: null,
    workingAt: null, answeredAt: null, updatedAt: NOW, agentSid: null, promptMarker: null, answer: null };
}

/** A consent over stand-ins: the task, its pair and two sessions; every write is recorded (none is expected). */
function consentOf(t: InboundTask): { c: Consent; writes: string[] } {
  const writes: string[] = [];
  const peer = { peerId: t.peerId, login: t.owner, displayName: "Nora", state: "active", key: null } as unknown as PeerRecord;
  const core = {
    beta: true, agentRequests: true, enabled: true, hub: null, displayName: "Sam",
    store: {
      config: () => ({ acceptRequests: true, reviewAnswers: false }),
      getInbound: (id: string) => (id === t.id ? t : null),
      commitInbound: async () => { writes.push("commitInbound"); return t; },
      updateInbound: () => { writes.push("updateInbound"); return t; },
    },
    handler: { expireIfDue: (x: InboundTask) => x },
    trust: { byId: (id: string) => (id === t.peerId ? peer : null) },
    journal: { append: async () => undefined },
    sealText: async () => { writes.push("sealText"); return null; },
  } as unknown as MultiplayerCore;
  const host = { sessions: () => [S1, S2] } as unknown as FlowHost;
  const exec = { start: () => { writes.push("exec.start"); } } as unknown as Executor;
  return { c: new Consent(core, exec, new GrantBook(() => NOW), host, () => NOW, null), writes };
}

const refused = (status: number, code: string) => (e: unknown) => e instanceof OutboundError && e.status === status && e.code === code;

test("allow (WP-SUPERAGENT-CC §10.2): a session or a Codex task is never the executor of a person's request any more (409 executor-retired, nothing written); a plain message answers answer-instead", async () => {
  const t = task("ask-agent");
  const { c, writes } = consentOf(t);
  await assert.rejects(c.allow(t.id, { contentHash: "A".repeat(43), executor: { kind: "claude-session", sid: S1.sid } }), refused(409, "executor-retired"));
  await assert.rejects(c.allow(t.id, { contentHash: "A".repeat(43), executor: { kind: "codex-task", project: "prj_" + "a".repeat(22) } }), refused(409, "executor-retired"));
  await assert.rejects(c.allow(t.id, { contentHash: "A".repeat(43), agent: S2.sid }), (e: unknown) => e instanceof SchemaError, "the older body is malformed (400)");
  const m = task("ask-person");
  const mc = consentOf(m);
  await assert.rejects(mc.c.allow(m.id, { contentHash: "A".repeat(43), executor: { kind: "claude-session", sid: S1.sid } }), refused(409, "answer-instead"));
  assert.deepEqual([...writes, ...mc.writes], []);
});

test("superagentKind (§6.1): only a request to the agent; a plain message, a request to update, a chain or a file never go to the agent", () => {
  const t = task("ask-agent");
  assert.equal(Consent.superagentKind(t), true);
  assert.equal(Consent.superagentKind(task("ask-person")), false);
  assert.equal(Consent.superagentKind({ ...t, note: "update" }), false);
  assert.equal(Consent.superagentKind({ ...t, depth: 1 }), false);
});

test("answer: a strong secret never leaves (409 strong-secret, nothing sealed or written), also with confirm", async () => {
  const t = task("ask-person");
  const { c, writes } = consentOf(t);
  const hash = c.consentHash(t);
  await assert.rejects(c.answer(t.id, { contentHash: hash, text: `use ${SECRET} for the build` }), refused(409, "strong-secret"));
  await assert.rejects(c.answer(t.id, { contentHash: hash, text: SECRET, confirm: "x".repeat(43) }), refused(409, "strong-secret"));
  assert.deepEqual(writes, []);
  // Control: a plain answer is sealed and written.
  await c.answer(t.id, { contentHash: hash, text: "The cache key changed." });
  assert.deepEqual(writes, ["sealText", "commitInbound"]);
});
