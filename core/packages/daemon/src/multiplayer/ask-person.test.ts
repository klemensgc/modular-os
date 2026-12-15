/** WP-MP6 §8 p. 5, end to end on stand-ins: `/ask` finds the person loosely. Nora's Mac is paired with three Macs: one
 *  called „MacBook Air (Grzegorz)” and two of people called Tomasz. `modularos ask grzesiek` reaches Grzegorz; a typed
 *  `/ask grzesiu, …` is sent at once; a name found only by its start waits for "Send"; `tomek` fits both of them and
 *  the command lists their names (never a login or an address); an unknown name lists who one may ask; the address
 *  label of the Mac still picks one when typed. No real Claude, no real HOME. */
import test from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import { askRoute, AGENT_ASK_ROUTES, type AgentAskRouteDeps } from "../core/agent-ask-routes";
import { cmdAsk, type AskIo } from "../agent-cli/ask";
import { send } from "../agent-cli/client";
import { ASK_TYPED_COMMAND, TypedAsks } from "./ask-typed";
import type { FlowHost } from "./host";
import { APP, pairNodes, type FlowNode } from "./testing/flow-rig";
import { localApi, peerAt, startPeopleRig, type Api, type PeopleRig } from "./testing/people";

const SID = "aaaaaaaa-1111-4111-8111-111111111111";

interface Ctx { r: PeopleRig; n: FlowNode; api: Api; typed: TypedAsks; server: Server; port: number; ids: Record<string, string> }

async function rig(): Promise<Ctx> {
  const r = await startPeopleRig(["n", "air-7", "tomasz-air", "ak-mbp"]);
  const n = r.n.n;
  const ids: Record<string, string> = {};
  const names: Record<string, string> = { "air-7": "MacBook Air (Grzegorz)", "tomasz-air": "Tomasz Nowak", "ak-mbp": "MacBook Pro (Tomasz)" };
  for (const [node, name] of Object.entries(names)) {
    await pairNodes(r, n, r.n[node]);
    const p = peerAt(n, r.n[node]);
    // The name the other Mac said at pairing (the rig uses the node name).
    n.core.trust.byId(p.peerId)!.displayName = name;
    ids[node] = p.peerId;
  }
  n.host.addSession({ sid: SID, name: "nora-api", permissionMode: "default" });
  (n.host as FlowHost).sessionOfChain = () => null;
  const api = await localApi(r, n);
  assert.equal((await api.call("POST", "agent/settings", { agentAsks: true }, APP)).status, 200);
  const typed = new TypedAsks(r.clock.now, "/Users/you");
  const bridge = n.flow.askBridge();
  const server = createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on("data", (c: Buffer) => chunks.push(c));
    req.on("end", () => {
      const url = new URL(req.url ?? "/", "http://127.0.0.1");
      const kind = (Object.entries(AGENT_ASK_ROUTES).find(([, p]) => p === url.pathname)?.[0] ?? null) as keyof typeof AGENT_ASK_ROUTES | null;
      if (!kind) { res.writeHead(404); res.end("{}"); return; }
      let body: Record<string, unknown> = {};
      try { body = chunks.length ? JSON.parse(Buffer.concat(chunks).toString("utf8")) : {}; } catch { body = {}; }
      const deps: AgentAskRouteDeps = { bridge, take: (x) => typed.take(x), outside: () => false };
      void askRoute(req, res, url, kind, body, SID, deps);
    });
  });
  await new Promise<void>((ok) => server.listen(0, "127.0.0.1", ok));
  return { r, n, api, typed, server, port: (server.address() as { port: number }).port, ids };
}

const close = async (c: Ctx) => { await new Promise<void>((ok) => c.server.close(() => ok())); await c.api.close(); await c.r.close(); };

function askIo(c: Ctx, o: Partial<AskIo> = {}) {
  const out: string[] = [];
  const err: string[] = [];
  const io: AskIo = {
    out: (s) => out.push(s), err: (s) => err.push(s), stdin: async () => "",
    call: async (method, path, body, timeoutMs) => (await send(c.port, method, path, body, timeoutMs)).body,
    stop: (code, say) => { err.push(`${say.sentence} | ${say.next}`); throw Object.assign(new Error("stop"), { code }); },
    ...o,
  };
  return { io, out, err };
}

function typeAsk(c: Ctx, text: string) {
  c.typed.noteSubmit(SID, "prompt-1", `/ask ${text}`, true);
  return c.typed.grant({ sid: SID, promptId: "prompt-1", toolName: "Bash", command: ASK_TYPED_COMMAND, invokedBy: "user", commandName: "ask", commandSource: "userSettings" }, true);
}

const waitingTo = (c: Ctx) => [...c.n.core.trust.list()].map((p) => p.peerId)
  .flatMap((id) => c.n.flow.thread(id, 50).items.filter((x) => x.state === "needs-send").map((x) => ({ to: id, quote: x.quote })));

test("modularos ask grzesiek reaches the Mac called after Grzegorz; the question comes from stdin", async () => {
  const c = await rig();
  try {
    const a = askIo(c, { stdin: async () => "Czy deploy już poszedł?" });
    assert.equal(await cmdAsk(a.io, ["grzesiek"]), 0);
    assert.equal(a.out.join(""), "waiting: click Send in modularOS People to send it to MacBook Air Grzegorz. Then run ask --wait.\n");
    assert.deepEqual(waitingTo(c), [{ to: c.ids["air-7"], quote: "Czy deploy już poszedł?" }]);
  } finally { await close(c); }
});

test("typed /ask: a short form in another case is sent at once; only the start of a name waits for Send", async () => {
  const c = await rig();
  try {
    assert.equal(typeAsk(c, "grzesiu, który port na stagingu?"), null);
    const t = askIo(c);
    assert.equal(await cmdAsk(t.io, ["--typed"]), 0);
    assert.equal(t.out.join(""), "sent: Sent to MacBook Air Grzegorz\n");
    const out = c.n.core.store.listOutbound();
    assert.deepEqual(out.map((x) => [x.peerId, x.quote]), [[c.ids["air-7"], "który port na stagingu?"]]);

    // `grz` is only the start of a name: the service's consent does not send it, it waits for Send in the app.
    c.r.clock.advance(60_000);
    assert.equal(typeAsk(c, "grz a branch?"), null);
    const w = askIo(c);
    assert.equal(await cmdAsk(w.io, ["--typed"]), 0);
    assert.equal(w.out.join(""), "waiting: Waiting for you · click Send in modularOS (to MacBook Air Grzegorz)\n");
    assert.equal(c.n.core.store.listOutbound().length, 1, "nothing more sent");
    assert.deepEqual(waitingTo(c), [{ to: c.ids["air-7"], quote: "a branch?" }]);
  } finally { await close(c); }
});

test("two people called Tomasz: tomek lists both names, nothing is recorded; the Mac's address label or the full name picks one", async () => {
  const c = await rig();
  try {
    const a = askIo(c, { stdin: async () => "Masz chwilę?" });
    await assert.rejects(cmdAsk(a.io, ["tomek"]), (e: { code?: number }) => e.code === 2);
    assert.equal(a.err.join(""), "more than one person has that name: Tomasz Nowak, MacBook Pro Tomasz. | ask again with one of these names; if two are the same, ask the person which one.");
    assert.deepEqual(waitingTo(c), []);

    assert.equal(typeAsk(c, "Tomkowi: masz chwilę?"), null);
    const t = askIo(c);
    assert.equal(await cmdAsk(t.io, ["--typed"]), 0);
    assert.match(t.out.join(""), /^stopped: more than one person has that name: Tomasz Nowak, MacBook Pro Tomasz\. ask again/);
    assert.equal(/tomasz-air|ak-mbp|example/.test(t.out.join("") + a.err.join("")), false, "no address, no login");
    assert.equal(c.n.core.store.listOutbound().length, 0);

    const b = askIo(c, { stdin: async () => "Masz chwilę?" });
    assert.equal(await cmdAsk(b.io, ["ak-mbp"]), 0);
    const full = askIo(c, { stdin: async () => "A Ty?" });
    c.r.clock.advance(60_000);
    await assert.rejects(cmdAsk(full.io, ["Tomasz Nowak"]), (e: { code?: number }) => e.code === 3, "found (not 2), then the one waiting per session");
    assert.deepEqual(waitingTo(c), [{ to: c.ids["ak-mbp"], quote: "Masz chwilę?" }]);
  } finally { await close(c); }
});

test("an unknown or too short name: unknown-person with the people one may ask", async () => {
  const c = await rig();
  try {
    for (const name of ["zenek", "x"]) {
      const a = askIo(c, { stdin: async () => "Hej?" });
      await assert.rejects(cmdAsk(a.io, [name]), (e: { code?: number }) => e.code === 2, name);
      assert.equal(a.err.join(""), "nobody paired with this Mac has that name. | you can ask: MacBook Air Grzegorz, Tomasz Nowak, MacBook Pro Tomasz. Pick the closest name.", name);
    }
    // The name is the whole PERSON argument: a question word in it is not a name.
    const q = askIo(c, { stdin: async () => "Hej?" });
    await assert.rejects(cmdAsk(q.io, ["grzesiek który"]), (e: { code?: number }) => e.code === 2);
    assert.deepEqual(waitingTo(c), []);
  } finally { await close(c); }
});
