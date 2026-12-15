/** WP-SUPERAGENT-CC §16.3 (2.10.0): trasy dawnej rozmowy i szkicu Glauki znikają — warstwy persony
 *  (`/api/glauka/prompt`), szkic (`/api/glauka/draft*`), `/api/glauka/sent`, `/did`, `/read`, opinia i kontekst doradcy.
 *  Każda = ogólne 404 serwera dla człowieka, agenta i klienta nieustalonego; model i deliver nie wołane, nic nie powstaje
 *  w folderze autopilota poza tym, co zakłada sama galeria. Serwer w procesie na porcie 0, zero `claude -p`. */
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Commander } from "./commander";
import { startDockServer, type DockServerHooks } from "./dock-server";
import { PeerGuard } from "./peer-guard";
import { rmTemp } from "../testing/rm-temp";

const RETIRED = ["/api/glauka/prompt", "/api/glauka/draft", "/api/glauka/draft/target", "/api/glauka/draft/undo", "/api/glauka/draft/send",
  "/api/glauka/draft/close", "/api/glauka/draft/get", "/api/glauka/sent", "/api/glauka/did", "/api/glauka/read",
  "/api/glauka/advisor/ask", "/api/glauka/advisors/context"];

async function setup(guard: PeerGuard) {
  const root = mkdtempSync(join(tmpdir(), "mo-glauka-routes-"));
  let calls = 0;
  const delivered: string[] = [];
  const commander = new Commander({ bin: null, listAgents: () => [], deliver: async (_id, _sid, p) => { delivered.push(p); return { ok: true, message: "synthetic" }; },
    planner: async () => { calls++; return { reply: "x", deliveries: [] }; },
    glauka: { readDay: async () => ({ entries: [], state: "empty" }), journalOn: () => true, journalDir: join(root, "journal") } });
  const hooks: DockServerHooks = { listAgents: () => [], focusAgent: () => "gone", master: () => ({ judge: false, nudges: false }),
    setMaster: async () => ({ judge: false, nudges: false }), nudgeAction: () => false, commander: () => commander };
  const server = await startDockServer(0, hooks, { peerGuard: guard });
  const base = `http://127.0.0.1:${server.port}`;
  const headers = { "Content-Type": "application/json", "X-MC-Dock": "1", Origin: base };
  const post = (path: string, body: unknown) => fetch(base + path, { method: "POST", headers, body: JSON.stringify(body) });
  return { root, base, post, calls: () => calls, delivered, close: () => { commander.close(); server.close(); rmTemp(root); } };
}

test("§16.3: usunięte trasy Glauki = 404 dla człowieka, agenta i klienta nieustalonego; model i deliver nie wołane", async () => {
  for (const guard of [PeerGuard.fixed("human"), PeerGuard.fixed("agent"), PeerGuard.fixed({ pid: null, kind: "unknown", reason: "timeout" } as never)]) {
    const s = await setup(guard);
    try {
      for (const path of RETIRED) {
        const r = await s.post(path, { op: "get", layer: "character", message: "Tell Invoices to fix it", draftId: "d_000000000000", rev: 1, advisorId: "leverage", id: "leverage", kind: "open", ok: true });
        assert.equal(r.status, 404, path);
        assert.equal(await r.text(), "Not found", path);
      }
      assert.equal(s.calls(), 0);
      assert.deepEqual(s.delivered, []);
      assert.equal(existsSync(join(s.root, "autopilot", "drafts.json")), false);
    } finally { s.close(); }
  }
});

test("§16.3: capabilities.commander.glauka bez prompt, draft, thread, suggestions, did, look", async () => {
  const s = await setup(PeerGuard.fixed("human"));
  try {
    const g = (await (await fetch(s.base + "/api/capabilities")).json() as any).commander.glauka;
    for (const k of ["prompt", "draft", "thread", "suggestions", "did", "look", "read"]) assert.equal(k in g, false, k);
    assert.equal(g.v, 1);
  } finally { s.close(); }
});
