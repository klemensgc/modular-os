/** Multiplayer as a conversation, service side: the thread with one pair (`GET thread/{peerId}`), "Answer yourself" on
 *  an open `ask-agent` card without a draft (WP-SUPERAGENT-CC §16.5, U-T7: `answered`, no `viaAgent`; `inbox/{id}/draft*`
 *  = 404), the mark `answer.viaAgent` on the wire as an optional field an older reader skips,
 *  and (since 2.10) no way to paste a received answer into a session (`POST outbox/{id}/give` is gone). Nora (N) asks Sam (S); T is a
 *  third person paired with Nora who never wrote. Executors are shell stand-ins, never a real `claude`. */
import test from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { request } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Task } from "@a2a-js/sdk";
import { fromTaskState, remoteMeta, toA2ATask, type RemoteTaskView } from "./a2a-map";
import { ANSWER_MAX, EXT_MP } from "./constants";
import { scrubRemote } from "./schema";
import { delivered, pairNodes, pump, type FlowNode } from "./testing/flow-rig";
import { AGENT, journalOf, localApi, NOT_APP, peerAt, startPeopleRig, UNKNOWN, type Api, type PeopleRig } from "./testing/people";

const REMOTE = { pid: null, kind: "human", remote: { device: "phone" } } as const;
const SID_N = "aaaaaaaa-1111-4111-8111-111111111111";

/** The reader of an answer as build 19 had it (`a2a-map.ts` at that build, verbatim but for names): it takes
 *  `truncated` and `masked` from the artifact's metadata and nothing else. */
function readRemoteTaskB19(json: unknown): RemoteTaskView | null {
  let t: Task;
  try { t = Task.fromJSON(json as never); } catch { return null; }
  if (!t.id || !t.status) return null;
  const meta = remoteMeta(t.metadata?.[EXT_MP]);
  const art = t.artifacts.find((a) => a.name === "answer");
  const part = art?.parts[0]?.content;
  const am = (art?.metadata?.[EXT_MP] ?? {}) as { truncated?: unknown; masked?: unknown };
  const remoteAnswer = (text: string) => {
    const cut = text.length > ANSWER_MAX;
    return { text: scrubRemote(cut ? text.slice(0, ANSWER_MAX) : text), truncated: cut || am.truncated === true,
      masked: typeof am.masked === "number" && Number.isSafeInteger(am.masked) && am.masked >= 0 ? am.masked : 0 };
  };
  return { id: t.id, state: fromTaskState(t.status.state), meta,
    answer: part && part.$case === "text" && typeof part.value === "string" ? remoteAnswer(part.value) : null };
}

function fakeClaude(): { dir: string; bin: string; close(): void } {
  const dir = mkdtempSync(join(tmpdir(), "mp-conv-"));
  const bin = join(dir, "claude");
  writeFileSync(bin, `#!/bin/sh\ncat > /dev/null\nprintf '%s' '{"type":"result","structured_output":{"text":"Sam is on the billing export."}}'\n`);
  chmodSync(bin, 0o755);
  return { dir, bin, close: () => rmSync(dir, { recursive: true, force: true }) };
}

interface Ctx { r: PeopleRig; n: FlowNode; s: FlowNode; t: FlowNode; nApi: Api; sApi: Api; fake: ReturnType<typeof fakeClaude> }

async function setup(): Promise<Ctx> {
  const r = await startPeopleRig(["n", "s", "t"]);
  const { n, s, t } = r.n;
  await pairNodes(r, n, s);
  await pairNodes(r, n, t);
  const fake = fakeClaude();
  s.host.answerer = () => ({ claudeBin: () => fake.bin });
  return { r, n, s, t, nApi: await localApi(r, n), sApi: await localApi(r, s), fake };
}

async function close(c: Ctx): Promise<void> {
  await c.nApi.close();
  await c.sApi.close();
  await c.r.close();
  c.fake.close();
}

/** Nora asks Sam; returns her outgoing id and Sam's incoming id. */
async function ask(c: Ctx, quote: string, kind: "ask-person" | "ask-agent" = "ask-person"): Promise<{ out: string; id: string }> {
  const o = await c.n.core.createOutbound({ peerId: peerAt(c.n, c.s).peerId, kind, quote, attachment: null, returnTo: null });
  await delivered(c.n, o.id);
  const i = c.s.core.store.listInbound().find((x) => x.quote === quote)!;
  return { out: o.id, id: i.id };
}

const hashOf = async (c: Ctx, id: string): Promise<string> => (await c.sApi.call("GET", `inbox/${id}`)).json.card.contentHash;

async function answer(c: Ctx, id: string, text: string): Promise<void> {
  const r = await c.sApi.call("POST", `inbox/${id}/answer`, { contentHash: await hashOf(c, id), text });
  assert.equal(r.status, 200, JSON.stringify(r.json));
}

test("U-T7: Answer yourself on an open ask-agent card → answered without viaAgent on both Macs; inbox/{id}/draft* = 404; a reader of build 19 still reads the frame", async () => {
  const c = await setup();
  try {
    // 1. An agent request answered by Sam himself before Allow: no draft, no mark.
    const g = await ask(c, "Which port does the API use?", "ask-agent");
    for (const [method, path] of [["POST", "draft"], ["GET", "draft"], ["POST", "draft/stop"], ["POST", "draft/discard"]] as const) {
      const r = await c.sApi.call(method, `inbox/${g.id}/${path}`, method === "POST" ? {} : undefined);
      assert.equal(r.status, 404, `${method} ${path}`);
    }
    const r = await c.sApi.call("POST", `inbox/${g.id}/answer`, { contentHash: await hashOf(c, g.id), text: "8080." });
    assert.deepEqual([r.status, r.json], [200, { ok: true, state: "answered", masked: 0 }]);
    // 2. A question to the person answered by hand: no mark either.
    const b = await ask(c, "Lunch at one?");
    await answer(c, b.id, "Yes.");
    await pump(c.r, c.n);
    const out = (id: string) => c.n.core.store.getOutbound(id)!;
    assert.deepEqual([out(g.out).state, out(g.out).answer?.text, out(g.out).answer?.viaAgent, out(b.out).answer?.viaAgent], ["answered", "8080.", undefined, undefined]);
    assert.equal((await c.nApi.call("GET", `outbox/${g.out}`)).json.task.answer.viaAgent, false);
    assert.equal((await c.sApi.call("GET", `inbox/${g.id}`)).json.card.answer.viaAgent, false);
    assert.equal("draft" in (await c.sApi.call("GET", `inbox/${g.id}`)).json.card, false, "card without draft");
    // The frame as it travels, read by the reader of build 19; an answer with the mark (from review) keeps the field.
    for (const id of [g.id, b.id]) {
      const t = c.s.core.store.getInbound(id)!;
      assert.ok(!JSON.stringify(Task.toJSON(toA2ATask(t))).includes("viaAgent"));
      const marked = { ...t, answer: { ...t.answer!, viaAgent: true } };
      const wire = JSON.parse(JSON.stringify(Task.toJSON(toA2ATask(marked))));
      assert.ok(JSON.stringify(wire).includes("viaAgent"), "the optional field is on the wire");
      const old = readRemoteTaskB19(wire);
      assert.ok(old);
      assert.deepEqual([old.state, old.answer], ["COMPLETED", { text: t.answer!.text, truncated: false, masked: 0 }]);
    }
  } finally { await close(c); }
});

test("thread: both lists by pair, oldest first, full texts, limit and more; an empty pair; an unknown pair 404; a removed pair keeps its rows", async () => {
  const c = await setup();
  try {
    const peerS = peerAt(c.n, c.s).peerId;
    const a = await ask(c, "What is Sam working on?");
    c.r.clock.advance(1_000);
    // Sam asks Nora back: an incoming item on Nora's side.
    const back = await c.s.core.createOutbound({ peerId: peerAt(c.s, c.n).peerId, kind: "ask-person", quote: "And you?", attachment: null, returnTo: null });
    await delivered(c.s, back.id);
    c.r.clock.advance(1_000);
    await answer(c, a.id, "The billing export.");
    await pump(c.r, c.n);
    const th = await c.nApi.call("GET", `thread/${peerS}`);
    assert.equal(th.status, 200, JSON.stringify(th.json));
    assert.equal(th.json.displayName, "S");
    assert.equal(th.json.more, false);
    assert.deepEqual(th.json.items.map((x: any) => [x.dir, x.quote]), [["out", "What is Sam working on?"], ["in", "And you?"]]);
    const [o, i] = th.json.items;
    assert.deepEqual([o.state, o.answer.text, o.answer.viaAgent, typeof o.answer.at, o.ladder.length, o.remainingMs], ["answered", "The billing export.", false, "number", 6, null]);
    assert.deepEqual([i.state, i.ladder, i.answer, typeof i.remainingMs], ["received", null, null, "number"]);
    // Limit: the newest ones, oldest first, with `more`.
    for (const q of ["q1", "q2", "q3"]) { c.r.clock.advance(1_000); await c.n.core.createOutbound({ peerId: peerS, kind: "ask-person", quote: q, attachment: null, returnTo: null }); }
    const lim = await c.nApi.call("GET", `thread/${peerS}?limit=2`);
    assert.deepEqual([lim.json.items.map((x: any) => x.quote), lim.json.more], [["q2", "q3"], true]);
    assert.equal((await c.nApi.call("GET", `thread/${peerS}?limit=101`)).status, 400);
    assert.equal((await c.nApi.call("GET", `thread/${peerS}?limit=0`)).status, 400);
    // A pair without exchanges, an unknown pair, a bad id.
    const empty = await c.nApi.call("GET", `thread/${peerAt(c.n, c.t).peerId}`);
    assert.deepEqual([empty.status, empty.json.items, empty.json.more, empty.json.displayName], [200, [], false, "T"]);
    assert.deepEqual([(await c.nApi.call("GET", "thread/peer_0123456789abcdef")).status, (await c.nApi.call("GET", "thread/peer_0123456789abcdef")).json.error], [404, "unknown-peer"]);
    assert.equal((await c.nApi.call("GET", "thread/not-a-peer")).status, 400);
    // A removed pair keeps its rows (no name any more).
    assert.equal((await c.nApi.call("POST", "peers/remove", { peerId: peerS })).status, 200);
    const gone = await c.nApi.call("GET", `thread/${peerS}`);
    assert.equal(gone.status, 200);
    assert.equal(gone.json.displayName, null);
    assert.equal(gone.json.items.length, 5);
    assert.equal(gone.json.items.find((x: any) => x.dir === "in").state, "declined", "Sam's question closed with the pair");
  } finally { await close(c); }
});

test("thread: agents, remote callers and unknown callers are refused like GET inbox; the command, MCP and the other Mac have no way in", async () => {
  const c = await setup();
  try {
    const peerS = peerAt(c.n, c.s).peerId;
    await ask(c, "Secret plans?");
    for (const [who, code] of [[AGENT, "agent-caller"], [REMOTE, "peer-unknown"], [UNKNOWN, "peer-unknown"]] as const) {
      for (const path of [`thread/${peerS}`, "inbox"]) {
        const r = await c.nApi.call("GET", path, undefined, who as never);
        assert.deepEqual([r.status, r.json?.error], [403, code], `${path} as ${JSON.stringify(who)}`);
      }
    }
    const routes = c.nApi.routes.routes().filter((x) => x.path.startsWith("thread"));
    assert.deepEqual(routes.map((x) => [x.method, x.guard]), [["GET", "human"]]);
    const viaPeer = await new Promise<number>((resolve, reject) => {
      const req = request({ host: "127.0.0.1", port: c.n.port, method: "GET", path: `/api/multiplayer/thread/${peerS}`, agent: false }, (res) => { res.resume(); resolve(res.statusCode ?? 0); });
      req.on("error", reject);
      req.end();
    });
    assert.notEqual(viaPeer, 200);
    const pkg = process.env.MC_DAEMON_ROOT;
    if (pkg) {
      const mcp = readFileSync(join(pkg, "src", "mo", "mcp.ts"), "utf8");
      assert.ok(!/thread|\/give/.test(mcp));
      const ops = JSON.stringify(JSON.parse(readFileSync(join(pkg, "..", "shared", "agent", "operations.json"), "utf8")).operations);
      assert.ok(!/multiplayer\/thread|\/give/.test(ops));
    }
  } finally { await close(c); }
});

test("give (WP-SUPERAGENT-CC §4.5): the route is gone (404 for the app too); a received answer is never pasted into a session", async () => {
  const c = await setup();
  try {
    c.n.host.addSession({ sid: SID_N, name: "nora-api", permissionMode: "default" });
    const a = await ask(c, "Which port?");
    await answer(c, a.id, "Port 8080.");
    await pump(c.r, c.n);
    for (const who of [undefined, AGENT, NOT_APP] as const) {
      const r = await c.nApi.call("POST", `outbox/${a.out}/give`, { sid: SID_N }, who as never);
      assert.notEqual(r.status, 200, JSON.stringify(who));
    }
    assert.equal((await c.nApi.call("POST", `outbox/${a.out}/give`, { sid: SID_N })).status, 404);
    assert.equal(c.n.host.sends.length, 0, "nothing typed");
    assert.equal((await journalOf(c.n)).some((l) => l.ev === "out.give"), false);
  } finally { await close(c); }
});
