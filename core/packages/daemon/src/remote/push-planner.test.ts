/** WP-REMOTE fala 3 (plan §10, §8.2): planista powiadomień (zegar i bezczynność wstrzykiwane) oraz rodzaje koperty
 *  push.* przez prawdziwą furtkę; wysyłki idą na lokalną atrapę usługi push i są odszyfrowywane jak w przeglądarce. */
import test from "node:test";
import assert from "node:assert/strict";
import { request } from "node:http";
import { RemoteAuthority } from "./authority";
import { RemoteGate } from "./gate";
import { installPush, PushPlanner, IDLE_THRESHOLD_MS } from "./push-planner";
import type { SlimAgent } from "./slim";
import type { RemoteState } from "./state-schema";
import { generateVapid, sendPush } from "./webpush";
import { checkVapid, makeSubscription, startPushMock, type PushMock, type TestSubscription } from "./testing/push-mock";
import { deviceRecord, envelope, enrollProof, freePort, makeDeviceKeys, makeState, TEST_PASSWORD } from "./testing/fixtures";

const SECRET = "Delete the staging database now?";

function agent(over: Partial<SlimAgent>): SlimAgent {
  return { id: "p:1:1", name: "Docs", group: "needs", provider: "claude", where: "Obsidian", project: null, line: SECRET, at: 1000, elapsedMs: null,
    progress: null, ask: "question", requestId: "req-00000001", prompt: "no", promptReason: "pending", canInterrupt: false, queued: 0, followed: false, ...over };
}

interface PRig {
  clock: { now: number }; idle: { ms: number | null }; agents: SlimAgent[]; polls: Map<string, number>;
  planner: PushPlanner; mock: PushMock; sub: TestSubscription; unsubs: string[]; state: RemoteState;
  messages(): any[];
}

async function prig(t: { after(fn: () => unknown): void }): Promise<PRig> {
  const mock = await startPushMock();
  t.after(() => mock.close());
  const sub = makeSubscription();
  const keys = await makeDeviceKeys();
  const state = makeState({ origin: "http://localhost:4000", macEcdh: keys.ecdhPub, devices: [deviceRecord("dev_00000000000000a1", keys)] });
  state.push = { enabled: true, vapid: generateVapid(), subs: [{ deviceId: "dev_00000000000000a1", endpoint: `${mock.url}/p/1`, p256dh: sub.p256dh, auth: sub.auth, createdAt: 1 }] };
  const r = { clock: { now: 10_000_000 }, idle: { ms: 300_000 as number | null }, agents: [] as SlimAgent[], polls: new Map<string, number>(),
    mock, sub, unsubs: [] as string[], state } as PRig;
  r.planner = new PushPlanner({
    view: () => ({ agents: r.agents }), idleMs: () => r.idle.ms, state: () => state, lastPollAt: (id) => r.polls.get(id) ?? null,
    send: (s, payload) => sendPush(s, payload, { vapid: state.push.vapid!, origin: state.origin!, now: r.clock.now }),
    unsub: (id) => r.unsubs.push(id), now: () => r.clock.now,
  });
  r.messages = () => mock.requests.map((q) => JSON.parse(sub.decrypt(q.body).toString()));
  return r;
}

test("pytanie przy bezczynności 300 s → 1 wysyłka; ten sam requestId przy kolejnych tykach → nadal 1; treść bez pytania", async (t) => {
  const r = await prig(t);
  r.agents = [agent({})];
  assert.equal(await r.planner.tick(), 1);
  r.clock.now += 120_000;
  assert.equal(await r.planner.tick(), 0);
  assert.equal(r.mock.requests.length, 1);
  const [m] = r.messages();
  assert.deepEqual(m, { v: 1, agentId: "p:1:1", kind: "question", title: "Docs needs you", body: "A question is waiting." });
  assert.ok(!JSON.stringify(r.messages()).includes("staging"), "tekst pytania nie wychodzi z Maca");
  assert.ok(checkVapid(r.mock.requests[0].headers.authorization as string));
});

test("bezczynność 10 s → 0; po przekroczeniu 120 s (pytanie wciąż aktualne) → 1; idle nieznane (null) → wysyłka", async (t) => {
  const r = await prig(t);
  r.agents = [agent({})];
  r.idle.ms = 10_000;
  assert.equal(await r.planner.tick(), 0);
  r.idle.ms = IDLE_THRESHOLD_MS - 1;
  assert.equal(await r.planner.tick(), 0);
  r.idle.ms = IDLE_THRESHOLD_MS;
  assert.equal(await r.planner.tick(), 1);
  r.agents = [agent({ id: "p:1:2", name: "Deck", requestId: "req-00000002", ask: "permission" })];
  r.idle.ms = null;
  assert.equal(await r.planner.tick(), 1);
  assert.equal(r.messages()[1].body, "A permission request is waiting.");
});

test("pytanie rozstrzygnięte przed progiem → 0 wysyłek", async (t) => {
  const r = await prig(t);
  r.idle.ms = 5_000;
  r.agents = [agent({})];
  assert.equal(await r.planner.tick(), 0);
  r.agents = [agent({ group: "working", ask: null, requestId: null })];
  r.idle.ms = 500_000;
  assert.equal(await r.planner.tick(), 0);
  assert.equal(r.mock.requests.length, 0);
});

test("done u śledzonego → 1; done u nieśledzonego → 0", async (t) => {
  const r = await prig(t);
  r.agents = [agent({ group: "done", ask: null, requestId: null, followed: false, at: 5 })];
  assert.equal(await r.planner.tick(), 0);
  r.agents = [agent({ id: "p:1:3", name: "Landing", group: "done", ask: null, requestId: null, followed: true, at: 6 })];
  assert.equal(await r.planner.tick(), 1);
  assert.equal(await r.planner.tick(), 0);
  assert.deepEqual(r.messages()[0], { v: 1, agentId: "p:1:3", kind: "done", title: "Landing finished", body: "Open to see how it went." });
});

test("urządzenie odpytujące 10 s temu pominięte (zdarzenie zużyte), po 30 s następne zdarzenie wychodzi", async (t) => {
  const r = await prig(t);
  r.polls.set("dev_00000000000000a1", r.clock.now - 10_000);
  r.agents = [agent({})];
  assert.equal(await r.planner.tick(), 0);
  assert.equal(r.mock.requests.length, 0);
  r.clock.now += 30_000;
  assert.equal(await r.planner.tick(), 0, "to samo pytanie nie wraca — telefon je widział");
  r.agents = [agent({ requestId: "req-00000009" })];
  assert.equal(await r.planner.tick(), 1);
});

test("limity: 1 na agenta na 60 s (następne czeka, jeśli aktualne) i 30 na godzinę", async (t) => {
  const r = await prig(t);
  r.agents = [agent({})];
  assert.equal(await r.planner.tick(), 1);
  r.agents = [agent({ requestId: "req-00000002" })];
  r.clock.now += 59_000;
  assert.equal(await r.planner.tick(), 0);
  r.clock.now += 1_000;
  assert.equal(await r.planner.tick(), 1);
  // 40 różnych agentów naraz → najwyżej 30 w godzinie (2 już poszły).
  r.agents = Array.from({ length: 40 }, (_, i) => agent({ id: `p:2:${i}`, requestId: `req-1000${String(i).padStart(4, "0")}` }));
  r.clock.now += 61_000;
  assert.equal(await r.planner.tick(), 28);
  r.clock.now += 3600_000;
  assert.equal(await r.planner.tick(), 12);
});

test("410 z końcówki → operacja push.unsub dla urządzenia", async (t) => {
  const r = await prig(t);
  r.mock.status = 410;
  r.agents = [agent({})];
  assert.equal(await r.planner.tick(), 0);
  assert.deepEqual(r.unsubs, ["dev_00000000000000a1"]);
  assert.equal(r.planner.stats.lastError, "gone");
});

// ── Przez furtkę ──

function http(port: number, path: string, origin: string, body?: unknown): Promise<{ status: number; json: any }> {
  return new Promise((resolve, reject) => {
    const r = request({ host: "127.0.0.1", port, method: body === undefined ? "GET" : "POST", path, agent: false,
      headers: { Host: `localhost:${port}`, Origin: origin, "Content-Type": "application/json" } }, (res) => {
      const parts: Buffer[] = [];
      res.on("data", (c) => parts.push(c));
      res.on("end", () => resolve({ status: res.statusCode ?? 0, json: JSON.parse(Buffer.concat(parts).toString() || "null") }));
    });
    r.on("error", reject);
    if (body !== undefined) r.write(JSON.stringify(body));
    r.end();
  });
}

test("furtka: push-off przy wyłączniku; VAPID przy włączeniu; subscribe (bad-endpoint), test → atrapa; 410 → push.unsub; adres końcówki nie w logu", async (t) => {
  const mock = await startPushMock();
  t.after(() => mock.close());
  const port = await freePort();
  const origin = `http://localhost:${port}`;
  const clock = { now: 1_795_000_000_000 };
  const logs: string[] = [];
  const log = (ev: string, f?: Record<string, unknown>) => { logs.push(JSON.stringify([ev, f ?? null])); };
  const a = new RemoteAuthority({ now: () => clock.now });
  const gate = new RemoteGate({ authority: a, port, now: () => clock.now, failDelayMs: 0, log });
  const push = installPush({ gate, authority: a, view: () => ({ agents: [] }), idleMs: () => null, now: () => clock.now, log, tickMs: 60_000 });
  t.after(async () => { push.close(); await gate.close(); });
  a.hello(Buffer.alloc(32, 3));
  const keys = await makeDeviceKeys();
  const state = makeState({ origin, macEcdh: keys.ecdhPub });
  a.setState(state);
  await gate.settled();
  const h = await http(port, "/r/api/hello", origin);
  assert.deepEqual(h.json.push, { available: false });
  const login = await http(port, "/r/api/login/password", origin, { nonce: h.json.nonce, password: TEST_PASSWORD, proof: await enrollProof(keys, h.json.nonce),
    device: { name: "Test Phone", kind: "iphone", signPub: keys.signPub, ecdhPub: keys.ecdhPub } });
  const dev = login.json.device.id, sess = login.json.session.token;
  let seq = 0;
  const env = async (kind: string, body: unknown = {}) => http(port, "/r/api/call", origin, await envelope(keys, { dev, sess, seq: ++seq, ts: clock.now, kind, body }));
  const sub = makeSubscription();
  const endpoint = `${mock.url}/push/very-secret-subscription-id`;
  assert.deepEqual([(await env("push.subscribe", { endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } })).json.error], ["push-off"]);
  assert.equal((await env("push.test")).json.error, "push-off");

  // Właściciel włącza powiadomienia na Macu → usługa generuje VAPID (operacja push.vapid).
  const on = structuredClone(state);
  on.rev = 2;
  on.push.enabled = true;
  on.devices = [deviceRecord(dev, keys)];
  a.setState(on);
  await gate.settled();
  const vop = a.pendingOps.find((o) => o.op === "push.vapid");
  assert.ok(vop && vop.op === "push.vapid");
  const h2 = await http(port, "/r/api/hello", origin);
  assert.deepEqual(h2.json.push, { available: true, vapidPub: vop.vapid.pub });

  const bad = await env("push.subscribe", { endpoint: "http://obcy-host/x", keys: { p256dh: sub.p256dh, auth: sub.auth } });
  assert.deepEqual([bad.status, bad.json.error], [400, "bad-endpoint"]);
  assert.equal((await env("push.test")).json.error, "no-subscription");
  const ok = await env("push.subscribe", { endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } });
  assert.deepEqual(ok.json.body, { subscribed: true });
  assert.ok(a.pendingOps.some((o) => o.op === "push.sub" && o.sub.deviceId === dev));
  const me = await env("device.me");
  assert.deepEqual(me.json.body.push, { enabled: true, subscribed: true });
  const tst = await env("push.test");
  assert.deepEqual(tst.json.body, { sent: true });
  assert.equal(JSON.parse(sub.decrypt(mock.requests[0].body).toString()).title, "modularOS");
  mock.status = 410;
  const gone = await env("push.test");
  assert.deepEqual([gone.status, gone.json.error, gone.json.status], [502, "push-failed", 410]);
  assert.ok(a.pendingOps.some((o) => o.op === "push.unsub" && o.deviceId === dev));
  assert.equal((await env("device.me")).json.body.push.subscribed, false);
  assert.ok(!logs.join("\n").includes("very-secret-subscription-id"), "adres końcówki nie trafia do logu");
  assert.ok(!logs.join("\n").includes(mock.url));
  assert.deepEqual(gate.syncStatus().push, { sent: 1, failed: 1, lastError: "gone" });
});

/** Seria powiadomień przez prawdziwą furtkę: dwa telefony zalogowane hasłem i zapisane na powiadomienia kopertą
 *  `push.subscribe`; w trakcie dostawy do pierwszego drugi zostaje odwołany na Macu albo sam się wylogowuje. */
async function series(t: { after(fn: () => unknown): void }) {
  const port = await freePort();
  const origin = `http://localhost:${port}`;
  const clock = { now: 1_795_000_000_000 };
  const a = new RemoteAuthority({ now: () => clock.now });
  const gate = new RemoteGate({ authority: a, port, now: () => clock.now, failDelayMs: 0 });
  const delivered: string[] = [];
  let during: (() => Promise<void>) | null = null;
  const fetch = async (url: string) => {
    delivered.push(new URL(url).pathname.slice(3));
    const f = during; during = null;
    if (f) await f();
    return { status: 201 };
  };
  const agents = [agent({})];
  const push = installPush({ gate, authority: a, view: () => ({ agents }), idleMs: () => null, now: () => clock.now, fetch, tickMs: 60_000 });
  t.after(async () => { push.close(); await gate.close(); });
  a.hello(Buffer.alloc(32, 3));
  const mac = await makeDeviceKeys();
  const state = makeState({ origin, macEcdh: mac.ecdhPub });
  state.push = { enabled: true, vapid: generateVapid(), subs: [] };
  a.setState(state);
  await gate.settled();
  const phone = async (name: string) => {
    const keys = await makeDeviceKeys();
    const h = await http(port, "/r/api/hello", origin);
    const login = await http(port, "/r/api/login/password", origin, { nonce: h.json.nonce, password: TEST_PASSWORD, proof: await enrollProof(keys, h.json.nonce),
      device: { name, kind: "iphone", signPub: keys.signPub, ecdhPub: keys.ecdhPub } });
    const dev = login.json.device.id as string, sess = login.json.session.token as string;
    let seq = 0;
    const env = async (kind: string, body: unknown = {}) => http(port, "/r/api/call", origin, await envelope(keys, { dev, sess, seq: ++seq, ts: clock.now, kind, body }));
    const sub = makeSubscription();
    const r = await env("push.subscribe", { endpoint: `http://127.0.0.1:9/p/${name}`, keys: { p256dh: sub.p256dh, auth: sub.auth } });
    assert.deepEqual(r.json.body, { subscribed: true });
    return { dev, env };
  };
  const revoke = async (id: string) => {
    // Aplikacja przysyła nowy stan: urządzenie odwołane (subskrypcja jeszcze w rekordzie).
    const st = structuredClone(a.state!) as RemoteState;
    st.devices.find((d) => d.id === id)!.revokedAt = clock.now;
    st.ack = Math.max(st.ack, ...a.pendingOps.map((o) => o.n));
    st.rev++;
    a.setState(st);
    await gate.settled();
  };
  return { push, agents, delivered, phone, revoke, setDuring: (f: () => Promise<void>) => { during = f; } };
}

test("seria powiadomień: bez zmian w trakcie oba telefony dostają; odwołanie drugiego w trakcie dostawy do pierwszego → zero dostaw po odwołaniu", async (t) => {
  const s = await series(t);
  await s.phone("nora");
  const sam = await s.phone("sam");
  assert.equal(await s.push.planner.tick(), 1);
  assert.deepEqual(s.delivered, ["nora", "sam"], "kontrola: bez zmian w trakcie seria idzie do obu");

  s.delivered.length = 0;
  s.agents.push(agent({ id: "p:1:2", name: "Deck", requestId: "req-00000002" }), agent({ id: "p:1:3", name: "Mail", requestId: "req-00000003" }));
  s.setDuring(() => s.revoke(sam.dev));
  await s.push.planner.tick();
  assert.deepEqual(s.delivered, ["nora", "nora"], "po odwołaniu odwołany telefon nie dostaje już nic: ani w tej serii, ani przy następnym zdarzeniu");
});

test("seria powiadomień: telefon wylogowany w trakcie dostawy do innego nie dostaje kolejnych powiadomień", async (t) => {
  const s = await series(t);
  await s.phone("nora");
  const sam = await s.phone("sam");
  s.setDuring(async () => { const r = await sam.env("session.signout"); assert.equal(r.status, 200); });
  await s.push.planner.tick();
  assert.deepEqual(s.delivered, ["nora"]);
});
