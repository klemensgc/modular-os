import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { cleanRemote, errorLine, externalBuckets, externalCardName, externalHasWaiting, externalNote, isRevoked, staleRemoteKeys, headerLine, loadExternal, RemotePty, type MpHttp, type MpResult, type RemoteAgent } from "./remote-term";

const AG: RemoteAgent = { macId: "peer-d", macName: "mini-1", sid: "dddddddd-4444-4444-8444-444444444444", name: "api", project: "northwind-api",
  agent: "claude", state: "idle", pending: false, canTake: true, line: null };
const row = (o: Partial<RemoteAgent> = {}) => ({ sid: AG.sid, name: "api", project: "northwind-api", agent: "claude", state: "idle", pending: false, canTake: true, ...o });
const ok = (json: object): MpResult => ({ status: 200, json: { ok: true, ...json } });
const strip = (s: string) => s.replace(/\x1b\[[0-9;]*m/g, "");

/** Fake service: handler per "METHOD path"; records calls. */
function fake(h: Record<string, (body?: any) => MpResult | null>): MpHttp & { calls: string[] } {
  const calls: string[] = [];
  const pick = (k: string) => { calls.push(k); const e = Object.entries(h).find(([p]) => k.startsWith(p)); return e ? e[1] : () => ({ status: 404, json: { ok: false, error: "not found" } }); };
  return { calls, get: async (p) => pick(`GET ${p}`)() };
}

test("cleanRemote drops ANSI/C0/C1/bidi and turns newlines into CRLF", () => {
  assert.equal(cleanRemote("a\x1b[31mred\x1b]0;x\x07‮b\u0085\nc\r\nd"), "a[31mred]0;xb\r\nc\r\nd");
  assert.equal(cleanRemote(42), "");
});

test("header: Mac · project · state, and the optional one-line description", () => {
  assert.equal(strip(headerLine(AG)), "mini-1 · northwind-api · idle\r\n");
  assert.equal(strip(headerLine({ ...AG, pending: true, line: "Fixing\nthe login" })), "mini-1 · northwind-api · needs approval\r\nFixing the login\r\n");
});

test("loadExternal: no entry when other Macs are off, the service is down or there is no own Mac", async () => {
  assert.equal((await loadExternal(fake({}))).enabled, false, "404 = off");
  assert.equal((await loadExternal(fake({ "GET status": () => null }))).enabled, false, "service down");
  assert.equal((await loadExternal(fake({ "GET status": () => ok({ enabled: true }), "GET own": () => ok({ macs: [] }) }))).enabled, false);
  const offButMacs = fake({ "GET status": () => ok({ enabled: false }), "GET own": () => ok({ macs: [{ peerId: "peer-d", displayName: "mini-1", state: "active" }] }),
    "GET own/peer-d/agents": () => ok({ agents: [row()] }) });
  const l = await loadExternal(offButMacs);
  assert.deepEqual(l, { enabled: false, macs: [] }, "status enabled:false wins even when own Macs answer");
  assert.deepEqual(offButMacs.calls, ["GET status"], "nothing else is asked when off");
});

test("staleRemoteKeys: off closes all, a revoked or missing Mac closes its terminals, offline keeps them", () => {
  const k = ["peer-d/s1", "peer-e/s2", "peer-f/s3", "peer-g/s4"];
  assert.deepEqual(staleRemoteKeys({ enabled: false, macs: [] }, k), k);
  const list = { enabled: true, macs: [
    { peerId: "peer-d", name: "mini-1", agents: [], note: null },
    { peerId: "peer-e", name: "mini-2", agents: [], note: "mini-2 is offline (asleep?)", gone: false },
    { peerId: "peer-f", name: "studio", agents: [], note: "studio no longer takes prompts from here", gone: true },
  ] };
  assert.deepEqual(staleRemoteKeys(list, k), ["peer-f/s3", "peer-g/s4"]);
  assert.equal(isRevoked({ status: 502, json: { error: "unreachable" } }), false);
  assert.equal(isRevoked({ status: 409, json: { error: "not-active" } }), true);
});

test("externalBuckets / externalHasWaiting: approval → Waiting, working → Working, rest → Standby; off = empty", () => {
  const a = (o: Partial<RemoteAgent>): RemoteAgent => ({ ...AG, ...o });
  const list = { enabled: true, macs: [
    { peerId: "peer-d", name: "mini-1", agents: [a({ sid: "s1" }), a({ sid: "s2", state: "working" }), a({ sid: "s3", state: "working", pending: true })], note: null },
    { peerId: "peer-e", name: "mini-2", agents: [a({ sid: "s4", macId: "peer-e", macName: "mini-2" })], note: null },
  ] };
  const b = externalBuckets(list);
  assert.deepEqual([b.standby.map((x) => x.sid), b.working.map((x) => x.sid), b.waiting.map((x) => x.sid)], [["s1", "s4"], ["s2"], ["s3"]]);
  assert.equal(externalHasWaiting(list), true);
  list.macs[0].agents[2].pending = false;
  assert.equal(externalHasWaiting(list), false);
  assert.deepEqual(externalBuckets({ enabled: false, macs: list.macs }), { standby: [], working: [], waiting: [] });
});

test("externalCardName: agent · Mac", () => {
  assert.equal(externalCardName(AG), "api · mini-1");
});

test("externalNote: asleep, role taken back, no agents; nothing when every Mac has cards", () => {
  const list = { enabled: true, macs: [
    { peerId: "peer-d", name: "mini-1", agents: [AG], note: null },
    { peerId: "peer-e", name: "mini-2", agents: [], note: "mini-2 is offline (asleep?)", gone: false },
    { peerId: "peer-f", name: "studio", agents: [], note: "studio no longer takes prompts from here", gone: true },
    { peerId: "peer-g", name: "air", agents: [], note: "no agents" },
  ] };
  assert.equal(externalNote(list), "mini-2 is offline (asleep?)\nstudio no longer takes prompts from here\nair: no agents");
  assert.equal(externalNote({ enabled: true, macs: [list.macs[0]] }), null);
  assert.equal(externalNote({ enabled: false, macs: list.macs }), null);
});

test("loadExternal: agents grouped by Mac; offline and refused Macs get a status line", async () => {
  const http = fake({
    "GET status": () => ok({ enabled: true }),
    "GET own/peer-d/agents": () => ok({ agents: [row(), row({ sid: "eeeeeeee-5555-4555-8555-555555555555", name: "web\x1b[31m", state: "working" })] }),
    "GET own/peer-e/agents": () => ({ status: 502, json: { ok: false, error: "unreachable" } }),
    "GET own/peer-f/agents": () => ({ status: 403, json: { ok: false, error: "own-off" } }),
    "GET own": () => ok({ macs: [{ peerId: "peer-d", displayName: "mini-1", state: "active" }, { peerId: "peer-e", displayName: "mini-2", state: "active" },
      { peerId: "peer-f", displayName: "studio", state: "active" }] }),
  });
  const l = await loadExternal(http);
  assert.equal(l.enabled, true);
  assert.deepEqual(l.macs.map((m) => [m.name, m.agents.length, m.note, m.gone === true]), [["mini-1", 2, null, false], ["mini-2", 0, "mini-2 is offline (asleep?)", false], ["studio", 0, "studio no longer takes prompts from here", true]]);
  assert.equal(l.macs[0].agents[1].name, "web[31m");
  assert.equal(l.macs[0].agents[1].state, "working");
});

test("errorLine: agent shell, unknown caller, service down, off", () => {
  assert.match(errorLine({ status: 403, json: { error: "agent-caller" } }, "mini-1"), /agent shell/);
  assert.match(errorLine(null, "mini-1"), /not answering/);
  assert.match(errorLine({ status: 404, json: { error: "not found" } }, "mini-1"), /Other Macs are off/);
});

test("RemotePty shows the agent and one sentence, and ignores what is typed", async () => {
  const pty = new RemotePty(AG);
  let out = "";
  pty.stdout.on("data", (b: Buffer) => { out += b.toString("utf8"); });
  await new Promise((r) => setTimeout(r, 5));
  assert.equal(strip(out), "mini-1 · northwind-api · idle\r\nSend from modularOS on this Mac.\r\n");
  const before = out;
  pty.stdin.write("deploy\r");
  await new Promise((r) => setTimeout(r, 5));
  assert.equal(out, before);
  assert.equal(pty.kill(), true);
  assert.equal(pty.kill(), false);
});

test("the plugin has no way to send a prompt to another Mac", () => {
  for (const f of ["src/remote-term.ts", "main.ts"]) assert.doesNotMatch(readFileSync(join(process.cwd(), f), "utf8"), /own\/(send|preview)/, f);
});
