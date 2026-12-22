/** Sowa na telefonie: `brief.get` na PRAWDZIWEJ furtce i prawdziwym serwerze tablicy: limity, brief z kart bez modelu
 *  po masce, i znikłe rodzaje (`glauka.ask`, szkic). Dane zmyślone i neutralne; atrapy sekretów składane w czasie testu. */
import test, { type TestContext } from "node:test";
import assert from "node:assert/strict";
import { request } from "node:http";
import { startDockServer, type DockAgent } from "../core/dock-server";
import { PeerGuard } from "../core/peer-guard";
import type { RemoteCoreApi } from "../dock-core";
import type { InputStatus } from "../input-service";
import { installRemoteApi } from "./api";
import { installGlaukaPhone } from "./glauka-phone";
import { RemoteAuthority } from "./authority";
import { RemoteGate } from "./gate";
import { phoneGlauka } from "../core/glauka-phone-core";
import { envelope, enrollProof, freePort, makeDeviceKeys, makeState, TEST_PASSWORD } from "./testing/fixtures";

interface Res { status: number; json: any }
function http(port: number, method: string, path: string, headers: Record<string, string> = {}, body?: string): Promise<Res> {
  return new Promise((resolve, reject) => {
    const r = request({ host: "127.0.0.1", port, method, path, agent: false, headers: { Host: `localhost:${port}`, ...headers } }, (res) => {
      const parts: Buffer[] = [];
      res.on("data", (c) => parts.push(c));
      res.on("end", () => { let json: any = null; try { json = JSON.parse(Buffer.concat(parts).toString("utf8")); } catch { /* tekst */ } resolve({ status: res.statusCode ?? 0, json }); });
    });
    r.on("error", reject);
    if (body !== undefined) r.write(body);
    r.end();
  });
}
const err = (r: Res) => [r.status, r.json?.error];

const DECK = "c:11112222-3333-4444-8555-666677778888";
const DOCS = "c:99998888-7777-4666-8555-444433332222";
/** Atrapa sekretu składana w czasie testu (nie leży w pliku jako całość). */
const FAKE_KEY = ["sk", "ant", "api03", "Q".repeat(12) + "w".repeat(12)].join("-");

function row(id: string, name: string, group: string): DockAgent {
  return { id, sessionId: id.slice(2), name, glyphSvg: "", group, kind: "interactive", detail: { kind: group === "done" ? "done" : "idle", text: group === "done" ? "Wrote the guide" : "Waiting" },
    meta: "", certainty: null, ageMs: 1000, elapsedMs: null, inPlugin: false, active: false, workflows: [], where: "Terminal · ttys004", verdict: null,
    judging: false, empty: false, nudge: null, lastNudge: null, lastActive: Date.now() - 60_000, canPrompt: true, provider: "claude" } as unknown as DockAgent;
}

interface Rig {
  env(kind: string, body?: unknown): Promise<Res>;
  raw(over: Record<string, unknown>, kind: string, body: unknown, headers?: Record<string, string>): Promise<Res>;
  login(): Promise<(kind: string, body?: unknown) => Promise<Res>>;
  base: string;
}

async function rig(t: TestContext): Promise<Rig> {
  const rows = [row(DECK, "Deck", "idle"), row(DOCS, "Docs", "done")];
  const hooks = { listAgents: () => rows.map((r) => ({ ...r })), focusAgent: () => "gone" as const, master: () => ({ judge: false, nudges: false }),
    setMaster: async () => ({ judge: false, nudges: false }), nudgeAction: () => false };
  const server = await startDockServer(0, hooks as never, { peerGuard: PeerGuard.fixed("human") });
  t.after(() => server.close());
  const local = server.local!;
  const core: RemoteCoreApi = {
    agents: () => local.agents(), widget: (p, b, peer) => local.widget(p, b, peer), viewerLease: (v, r) => local.viewerLease(v, r),
    inputStatus: (id): InputStatus | null => ({ ok: true, id, sid: id.slice(2), agent: "claude", phase: null, phaseSrc: null, ready: true, reason: null, target: "obsidian", rev: null, screen: "verified" }),
    send: async () => { throw new Error("prompt nie jest drogą sowy"); },
    interrupt: async () => ({ ok: true, key: "esc" }), ownerIdleMs: () => null, onSessionChange: () => () => undefined,
    glauka: () => phoneGlauka({ lang: () => "en", work: async () => [],
      card: async (id) => ({ status: 200, body: { ok: true, card: { id: "w_00000001", state: "fresh", behind: 0, resumesAt: null, limit: null,
        card: { topic: id === DECK ? "Slide 7 charts" : "Install guide", goal: "Make slide 7 readable", done: ["Fixed the axis labels"], now: "Waiting", wants: "", at: Date.now() - 300_000 } } } }) }),
  };
  const gatePort = await freePort();
  const origin = `http://localhost:${gatePort}`;
  const authority = new RemoteAuthority();
  const gate = new RemoteGate({ authority, port: gatePort, failDelayMs: 0 });
  const api = installRemoteApi({ gate, authority, core: () => core, feedTickMs: 20 });
  t.after(async () => { api.close(); await gate.close(); });
  const mac = await makeDeviceKeys();
  authority.hello(Buffer.alloc(32, 9));
  authority.setState(makeState({ origin, macEcdh: mac.ecdhPub }));
  await gate.settled();
  const enroll = async (name: string) => {
    const keys = await makeDeviceKeys();
    const hello = await http(gatePort, "GET", "/r/api/hello");
    const login = await http(gatePort, "POST", "/r/api/login/password", { Origin: origin, "Content-Type": "application/json" },
      JSON.stringify({ nonce: hello.json.nonce, password: TEST_PASSWORD, proof: await enrollProof(keys, hello.json.nonce), device: { name, kind: "iphone", signPub: keys.signPub, ecdhPub: keys.ecdhPub } }));
    assert.equal(login.status, 200);
    let seq = 0;
    const dev = login.json.device.id as string, sess = login.json.session.token as string;
    const raw = async (over: Record<string, unknown>, kind: string, body: unknown, headers: Record<string, string> = {}) => http(gatePort, "POST", "/r/api/call",
      { Origin: origin, "Content-Type": "application/json", ...headers }, JSON.stringify(await envelope(keys, { dev, sess, seq: ++seq, ts: Date.now(), kind, body, ...over })));
    return { raw, env: (kind: string, body: unknown = {}) => raw({}, kind, body) };
  };
  const first = await enroll("Test Phone");
  return { base: `http://127.0.0.1:${server.port}`, env: first.env, raw: first.raw,
    login: async () => (await enroll("Second Phone")).env };
}

const KINDS: [string, unknown][] = [["brief.get", {}]];

test("furtka: rodzaje sowy tylko dla zalogowanego telefonu — obcy klient dostaje 403/401 bez treści, sesja nietknięta", async (t) => {
  const r = await rig(t);
  for (const [kind, body] of KINDS) {
    assert.deepEqual(err(await r.raw({}, kind, body, { Origin: "http://evil.example" })), [403, "bad-origin"], kind);
    assert.deepEqual(err(await r.raw({}, kind, body, { Host: "evil.example" })), [403, "wrong-host"], kind);
    const forged = await r.raw({ sess: "not-a-session" }, kind, body);
    assert.deepEqual([forged.status, forged.json?.body], [401, undefined], `${kind}: bez sesji`);
    const stranger = await r.raw({ dev: "dev_00000000000000ff" }, kind, body);
    assert.deepEqual([stranger.status, stranger.json?.error, stranger.json?.body], [401, "unknown-device", undefined], `${kind}: obce urządzenie`);
  }
});

test("z telefonu nie pisze się do Superagenta: glauka.ask i dawny szkic = odpowiedź nieznanego rodzaju (404 unknown-kind)", async (t) => {
  const r = await rig(t);
  for (const kind of ["glauka.ask", "glauka.draft", "glauka.send", "glauka.discard"]) {
    assert.deepEqual(err(await r.env(kind, { draftId: "d_000000000000", rev: 1, sig: "0".repeat(32) })), [404, "unknown-kind"], kind);
  }
});

test("limit na urządzenie: brief 6 na minutę → 429; drugi telefon ma własne okno", async (t) => {
  const r = await rig(t);
  for (let i = 0; i < 6; i++) assert.equal((await r.env("brief.get", {})).status, 200, `brief ${i + 1}`);
  const b7 = await r.env("brief.get", {});
  assert.deepEqual(err(b7), [429, "rate-limited"]);
  assert.ok(b7.json.retryAfterMs > 0);
  const second = await r.login();
  assert.equal((await second("brief.get", {})).status, 200, "okno drugiego urządzenia osobne");
});

test("installGlaukaPhone rejestruje tylko brief.get; brief z kart, briefCalls() === 0", async () => {
  const kinds = new Map<string, (ctx: unknown) => unknown>();
  const gate = { registerKind: (k: string, h: (ctx: unknown) => unknown) => { kinds.set(k, h); } };
  const rows = [row(DECK, "Deck", "needs"), row(DOCS, "Docs", "done")];
  const g = phoneGlauka({ lang: () => "en", work: async () => [],
    card: async () => ({ status: 200, body: { ok: true, card: { id: "w_00000001", state: "fresh", behind: 0, card: { topic: "Install guide", goal: "", done: [], now: "", wants: "Pick a colour", at: 1 } } } }) });
  const core = { agents: () => ({ now: Date.now(), agents: rows }), glauka: () => g } as unknown as RemoteCoreApi;
  const phone = installGlaukaPhone({ gate: gate as never, core: () => core });
  assert.deepEqual([...kinds.keys()].sort(), ["brief.get"]);
  const out = await kinds.get("brief.get")!({ device: { id: "dev_1" }, body: {} }) as { brief: { source: string; text: string } };
  assert.equal(out.brief.source, "cards");
  assert.match(out.brief.text, /Deck is waiting for you: Pick a colour\./);
  assert.equal(phone.briefCalls(), 0);
  phone.close();
});
