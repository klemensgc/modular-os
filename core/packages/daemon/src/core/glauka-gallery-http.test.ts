/** Agent Gallery przez HTTP: `/api/glauka/advisors` (lista, zapis, włączenie, wybór, potwierdzenie ścieżek). Strażnik
 *  (agent = 403 `agent-caller`, klient nieustalony = 403 `peer-unknown`), capabilities. WP-SUPERAGENT-CC §16.3
 *  (2.10.0): `/api/glauka/advisors/context` i `/api/glauka/advisor/ask` = 404 — pytanie doradcy idzie do sesji dnia
 *  Superagenta. Serwer w procesie na porcie 0, zmyślony dom w tmp, zero `claude -p`. */
import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Commander } from "./commander";
import { startDockServer, type DockServerHooks } from "./dock-server";
import { PeerGuard } from "./peer-guard";
import { rmTemp } from "../testing/rm-temp";

async function setup(guard: PeerGuard = PeerGuard.fixed("human")) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "mo-galeria-http-")));
  const home = join(root, "home"); mkdirSync(home);
  const commander = new Commander({ bin: null, listAgents: () => [], deliver: async () => ({ ok: false, message: "never" }),
    planner: async () => ({ reply: "x", deliveries: [] }), galleryHome: home,
    glauka: { readDay: async () => ({ entries: [], state: "empty" }), journalOn: () => true, journalDir: join(root, "journal") } });
  const hooks: DockServerHooks = { listAgents: () => [], focusAgent: () => "gone", master: () => ({ judge: false, nudges: false }),
    setMaster: async () => ({ judge: false, nudges: false }), nudgeAction: () => false, commander: () => commander };
  const server = await startDockServer(0, hooks, { peerGuard: guard });
  const base = `http://127.0.0.1:${server.port}`;
  const headers = { "Content-Type": "application/json", "X-MC-Dock": "1", Origin: base };
  const post = async (path: string, body: unknown) => { const r = await fetch(base + path, { method: "POST", headers, body: JSON.stringify(body) }); return { status: r.status, j: await r.json() as any }; };
  return { root, home, dir: join(root, "autopilot"), base, post, close: () => { commander.close(); server.close(); rmTemp(root); } };
}

test("capabilities + list + save + enable + select; context, ask i szkic z rady = 404", async () => {
  const s = await setup();
  try {
    const caps = await (await fetch(s.base + "/api/capabilities")).json() as any;
    assert.equal(caps.commander.glauka.gallery, 1); assert.equal(caps.commander.glauka.advisors, 1);
    const l = await s.post("/api/glauka/advisors", { op: "list" });
    assert.equal(l.status, 200);
    assert.deepEqual(l.j.advisors.map((a: any) => [a.id, a.enabled]), [["glauka", true], ["first-principles", true], ["understanding", true], ["offer", true], ["leverage", true]]);
    assert.equal(l.j.dir, s.dir);
    writeFileSync(join(s.home, "brief.md"), "Landing has two forms.");
    mkdirSync(join(s.home, ".ssh")); writeFileSync(join(s.home, "app.env"), "x"); writeFileSync(join(s.home, ".env"), "x");
    symlinkSync("/etc/hosts", join(s.home, "hosts.md"));
    const saved = await s.post("/api/glauka/advisors", { op: "save", name: "Landing critic", perspective: "Reads the page as a stranger.", color: "clay",
      prompt: "You read pages as a stranger.", vault: false, recent: false, paths: ["~/brief.md", "~/.ssh", "~/.env", "~/hosts.md"] });
    assert.equal(saved.status, 200); assert.equal(saved.j.advisor.id, "landing-critic");
    // ścieżka dopisana w pliku poza trasą: nieczytana, doradca wstrzymany
    const f = join(s.dir, "characters", "landing-critic", "persona.md");
    writeFileSync(f, readFileSync(f, "utf8").replace("context:\n", "context:\n  - ~/later.md\n"));
    writeFileSync(join(s.home, "later.md"), "later");
    assert.equal((await s.post("/api/glauka/advisors", { op: "enable", id: "landing-critic", on: true })).j.error, "advisor-paused");
    assert.equal((await s.post("/api/glauka/advisors", { op: "confirm", id: "landing-critic", what: "paths" })).j.advisor.state, "ready");
    const en = await s.post("/api/glauka/advisors", { op: "enable", id: "landing-critic", on: true });
    assert.equal(en.status, 200); assert.equal(en.j.advisors[5].id, "landing-critic"); assert.equal(en.j.advisors[5].order, 5);
    assert.equal((await s.post("/api/glauka/advisors", { op: "select", id: "landing-critic" })).j.active, "landing-critic");
    // §16.3: trasy kontekstu, opinii i szkicu z rady zniknęły (ogólne 404 serwera).
    for (const p of ["/api/glauka/advisors/context", "/api/glauka/advisor/ask", "/api/glauka/draft"]) {
      const r = await fetch(s.base + p, { method: "POST", headers: { "Content-Type": "application/json", "X-MC-Dock": "1", Origin: s.base }, body: JSON.stringify({ advisorId: "landing-critic", id: "landing-critic" }) });
      assert.equal(r.status, 404, p);
    }
  } finally { s.close(); }
});

test("błędy tras jako klasy: bad-op, bad-id, protected; bez treści", async () => {
  const s = await setup();
  try {
    assert.deepEqual(await s.post("/api/glauka/advisors", { op: "nuke" }), { status: 400, j: { ok: false, error: "bad-op" } });
    assert.deepEqual(await s.post("/api/glauka/advisors", { op: "delete", id: "leverage" }), { status: 400, j: { ok: false, error: "protected" } });
    assert.deepEqual(await s.post("/api/glauka/advisors", { op: "enable", id: "../x", on: true }), { status: 400, j: { ok: false, error: "bad-id" } });
  } finally { s.close(); }
});

test("strażnik: proces agenta = 403 agent-caller, klient nieustalony = 403 peer-unknown — trasa galerii", async () => {
  for (const [guard, err] of [[PeerGuard.fixed("agent"), "agent-caller"], [PeerGuard.fixed({ pid: null, kind: "unknown", reason: "lsof-error" } as never), "peer-unknown"]] as const) {
    const s = await setup(guard);
    try {
      for (const p of ["/api/glauka/advisors"]) {
        const r = await s.post(p, { op: "list", id: "leverage", advisorId: "leverage" });
        assert.equal(r.status, 403, p); assert.equal(r.j.error, err, p);
      }
    } finally { s.close(); }
  }
});
