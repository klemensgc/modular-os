/** Agent Gallery 2B przez HTTP: `/api/glauka/prompts`, `/recent`, `/vault`; strażnik (agent = 403), capabilities.
 *  WP-SUPERAGENT-CC §16.3 (2.10.0): szkic Glauki, rozmowa z personą i opinia doradcy zniknęły, więc bloki „NOW” i
 *  „OWNER VAULT” w ich wejściu nie są już tu sprawdzane. Serwer w procesie na porcie 0, zmyślone sesje i zmyślony dom
 *  w tmp — zero `claude -p`. */
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, realpathSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { generate } from "../../scripts/gen-galeria-sesje.mjs";
import { Commander } from "./commander";
import { startDockServer, type DockServerHooks } from "./dock-server";
import { PeerGuard } from "./peer-guard";
import { rmTemp } from "../testing/rm-temp";

async function setup(guard: PeerGuard = PeerGuard.fixed("human")) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "mo-galeria-2b-http-")));
  const g = generate(root);
  const commander = new Commander({ bin: null, listAgents: () => [], deliver: async () => ({ ok: false, message: "never" }),
    planner: async () => ({ reply: "x", deliveries: [] }), galleryHome: g.home, promptSources: { claudeDir: g.claude, codexDir: g.codex }, glaukaVaultModel: "dummy",
    glauka: { readDay: async () => ({ entries: [], state: "empty" }), journalOn: () => true, journalDir: join(root, "journal") } });
  const hooks: DockServerHooks = { listAgents: () => [], focusAgent: () => "gone", master: () => ({ judge: false, nudges: false }),
    setMaster: async () => ({ judge: false, nudges: false }), nudgeAction: () => false, commander: () => commander };
  const server = await startDockServer(0, hooks, { peerGuard: guard });
  const base = `http://127.0.0.1:${server.port}`;
  const headers = { "Content-Type": "application/json", "X-MC-Dock": "1", Origin: base };
  const post = async (path: string, body: unknown) => { const r = await fetch(base + path, { method: "POST", headers, body: JSON.stringify(body) }); return { status: r.status, j: await r.json() as any }; };
  const poll = async (path: string) => { for (let i = 0; i < 200; i++) { const r = await post(path, { op: "progress" }); if (r.j.job.state !== "running") return r; await new Promise((x) => setTimeout(x, 20)); } throw new Error("timeout"); };
  return { root, g, dir: join(root, "autopilot"), base, post, poll, close: () => { commander.close(); server.close(); rmTemp(root); } };
}

test("zgoda → zbiór → szukanie → Recent → plan → budowa (atrapa) → apply → usunięcie", async () => {
  const s = await setup();
  try {
    const caps = await (await fetch(s.base + "/api/capabilities")).json() as any;
    assert.equal(caps.commander.glauka.prompts, 1); assert.equal(caps.commander.glauka.recent, 1); assert.equal(caps.commander.glauka.vault, 1);
    const st = await s.post("/api/glauka/prompts", { op: "status" });
    assert.equal(st.status, 200); assert.equal(st.j.consent, null);
    assert.deepEqual(st.j.sources.map((x: any) => x.id), ["claude", "codex"]);
    assert.equal((await s.post("/api/glauka/prompts", { op: "start" })).status, 403);
    assert.equal((await s.post("/api/glauka/recent", { op: "get" })).j.error, "no-consent");
    assert.equal((await s.post("/api/glauka/vault", { op: "build" })).j.error, "no-collection");
    assert.ok(!existsSync(join(s.dir, "prompts")));

    const c = await s.post("/api/glauka/prompts", { op: "consent", sources: { claude: true, codex: true }, excluded: [s.g.expected.privatePath] });
    assert.equal(c.status, 200);
    assert.equal((await s.post("/api/glauka/prompts", { op: "start" })).status, 200);
    const done = await s.poll("/api/glauka/prompts");
    assert.equal(done.j.job.state, "done"); assert.equal(done.j.kept, s.g.expected.prompts + s.g.expected.commands);
    const found = await s.post("/api/glauka/prompts", { op: "search", q: "rate limiter", src: "codex" });
    assert.equal(found.j.total, 2);
    const rec = await s.post("/api/glauka/recent", { op: "get", n: 10 });
    assert.equal(rec.status, 200); assert.equal(rec.j.window.entries.length, 10);
    assert.equal((await s.post("/api/glauka/recent", { op: "set", n: 7 })).status, 400);
    const plan = await s.post("/api/glauka/vault", { op: "plan", scope: "30d" });
    assert.equal(plan.j.batches, 1);
    assert.equal((await s.post("/api/glauka/vault", { op: "build", scope: "30d" })).status, 200);
    assert.equal((await s.poll("/api/glauka/vault")).j.job.state, "done");
    const ap = await s.post("/api/glauka/vault", { op: "apply" });
    assert.ok(ap.j.applied >= 5);
    const vs = await s.post("/api/glauka/vault", { op: "status" });
    assert.ok(vs.j.exists && vs.j.counts.preferences >= 3);

    // usunięcie: Recent Off, zbiór znika, vault zostaje
    assert.equal((await s.post("/api/glauka/prompts", { op: "delete", confirm: true })).status, 200);
    assert.ok(!existsSync(join(s.dir, "prompts")) && existsSync(join(s.dir, "vault", "START.md")));
    assert.equal((await s.post("/api/glauka/recent", { op: "get" })).status, 403);
  } finally { s.close(); }
});

test("strażnik: agent = 403 agent-caller, nieustalony = 403 peer-unknown — prompts, recent, vault", async () => {
  for (const [guard, err] of [[PeerGuard.fixed("agent"), "agent-caller"], [PeerGuard.fixed({ pid: null, kind: "unknown", reason: "lsof-error" } as never), "peer-unknown"]] as const) {
    const s = await setup(guard);
    try {
      for (const p of ["/api/glauka/prompts", "/api/glauka/recent", "/api/glauka/vault"]) {
        const r = await s.post(p, { op: "status" });
        assert.equal(r.status, 403, p); assert.equal(r.j.error, err, p);
      }
      assert.ok(!existsSync(join(s.dir, "prompts")));
    } finally { s.close(); }
  }
});

test("HTTP vault: apply pomija notatkę, której nie da się przeczytać (pole unreadable), Delete przy nieczytelnym katalogu = 500 delete-failed i notatki zostają", async () => {
  const { chmodSync, mkdirSync, readFileSync, writeFileSync } = await import("node:fs");
  const s = await setup();
  const vault = join(s.dir, "vault");
  try {
    mkdirSync(join(vault, ".build", "next", "topics"), { recursive: true });
    writeFileSync(join(vault, ".build", "next", "topics", "a.md"), "GENERATED\n");
    writeFileSync(join(vault, ".build", "next", "START.md"), "# START\n");
    mkdirSync(join(vault, "topics"), { recursive: true });
    writeFileSync(join(vault, "topics", "a.md"), "OWNER\n");
    chmodSync(join(vault, "topics", "a.md"), 0o000);
    let ap;
    try { ap = await s.post("/api/glauka/vault", { op: "apply" }); } finally { chmodSync(join(vault, "topics", "a.md"), 0o600); }
    assert.equal(ap.status, 200);
    assert.deepEqual([ap.j.applied, ap.j.unreadable], [1, ["topics/a.md"]]);
    assert.equal(readFileSync(join(vault, "topics", "a.md"), "utf8"), "OWNER\n");
    chmodSync(vault, 0o300);
    let del;
    try { del = await s.post("/api/glauka/vault", { op: "delete", confirm: true, notes: true }); } finally { chmodSync(vault, 0o700); }
    assert.deepEqual([del.status, del.j.ok, del.j.error], [500, false, "delete-failed"]);
    assert.equal(typeof del.j.text, "string");
    assert.equal(readFileSync(join(vault, "topics", "a.md"), "utf8"), "OWNER\n");
    const ok = await s.post("/api/glauka/vault", { op: "delete", confirm: true, notes: true });
    assert.deepEqual([ok.status, ok.j.notes], [200, true]);
    assert.ok(!existsSync(join(vault, "topics")));
  } finally { s.close(); }
});
