/** Model i wysiłek przez prawdziwą drogę: trasa `POST /api/glauka/models` (zapis w settings.json) i atrapa binarki `claude`.
 *  WP-SUPERAGENT-CC §16.3 (2.10.0): rozmowa z personą przeszła do sesji dnia (410), więc testy jej modelu i wysiłku zniknęły;
 *  zostają strażnik trasy modeli i okablowanie usługi. Prawdziwy claude nie startuje. */
import test, { type TestContext } from "node:test";
import assert from "node:assert/strict";
import { chmodSync, existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Commander } from "./commander";
import { startDockServer } from "./dock-server";
import { PeerGuard } from "./peer-guard";
import { GlaukaModels, glaukaModelsRoute } from "./glauka-model";
import { SettingsStore } from "../settings-store";
import type { DockAgent } from "./dock-server";
import { CardStore } from "./agent-card";
import { buildDaemonCoreDeps } from "../daemon";
import { HostRegistry } from "../hosts";
import { resolveDockPaths } from "../paths";
import { ProcTable } from "../proc-table";
import { rmTemp } from "../testing/rm-temp";

interface Call { argv: string[]; env: Record<string, string | null> }

async function rig(t: TestContext, peer: Parameters<typeof PeerGuard.fixed>[0] = "human", agents: DockAgent[] = []) {
  const dir = mkdtempSync(join(tmpdir(), "mo-glauka-model-"));
  const js = join(dir, "fake-claude.js");
  writeFileSync(js, [
    'const fs = require("node:fs"), path = require("node:path");',
    `const dir = ${JSON.stringify(dir)};`,
    'const argv = process.argv.slice(2);',
    'const env = {}; for (const k of ["CLAUDE_CODE_EFFORT_LEVEL", "CLAUDECODE", "CLAUDE_EFFORT", "PATH"]) env[k] = process.env[k] ?? null;',
    'process.stdin.on("data", () => {});',
    'process.stdin.on("end", () => {',
    '  fs.appendFileSync(path.join(dir, "calls.jsonl"), JSON.stringify({ argv, env }) + "\\n");',
    '  const mode = fs.existsSync(path.join(dir, "mode")) ? fs.readFileSync(path.join(dir, "mode"), "utf8") : "ok";',
    '  if (mode === "reject-effort" && argv.includes("--effort")) {',
    '    process.stdout.write(JSON.stringify({ type: "result", is_error: true, result: "API Error: 400 This model does not support the effort parameter" }));',
    '    process.exit(1);',
    '  }',
    '  const i = argv.indexOf("--model");',
    '  const used = "claude-" + (i >= 0 ? argv[i + 1] : "sonnet") + "-5-5";',
    '  const open = mode.startsWith("open:") ? [{ kind: "open", agentId: mode.slice(5) }] : [];',
    '  const out = { say: "Two agents are working.", intent: "now", lang: "en", points: [], suggestions: open, refs: [], deliveries: [] };',
    '  process.stdout.write(JSON.stringify({ type: "result", is_error: false, structured_output: out, modelUsage: { [used]: { outputTokens: 12 } } }));',
    '});',
  ].join("\n"));
  const bin = join(dir, "claude");
  writeFileSync(bin, `#!/bin/sh\nexec '${process.execPath}' '${js}' "$@"\n`);
  chmodSync(bin, 0o755);
  const store = new SettingsStore(join(dir, "settings.json"));
  await store.init();
  const models = new GlaukaModels({ store: { get: () => store.glaukaModels, set: (p) => store.setGlaukaModels(p) } });
  const glauka = { readDay: async () => ({ entries: [], state: "empty" as const }), journalOn: () => true, journalDir: join(dir, "journal") };
  const commander = new Commander({ bin, listAgents: () => agents, deliver: async () => ({ ok: false, message: "never" }), glauka, models });
  const server = await startDockServer(0, { listAgents: () => agents, focusAgent: () => "gone", master: () => ({ judge: false, nudges: false }),
    setMaster: async () => ({ judge: false, nudges: false }), nudgeAction: () => false, commander: () => commander,
    glaukaModels: (o) => glaukaModelsRoute(models, o, async () => ({ calls: await commander.glaukaFiles()!.calls(), claude: true })) },
  { peerGuard: PeerGuard.fixed(peer) });
  // Sesja nadrzędna z własnym wysiłkiem: dziecko nie może go dostać.
  const saved = { a: process.env.CLAUDE_CODE_EFFORT_LEVEL, b: process.env.CLAUDECODE, c: process.env.CLAUDE_EFFORT };
  process.env.CLAUDE_CODE_EFFORT_LEVEL = "max"; process.env.CLAUDECODE = "1"; process.env.CLAUDE_EFFORT = "xhigh";
  t.after(() => {
    for (const [k, v] of [["CLAUDE_CODE_EFFORT_LEVEL", saved.a], ["CLAUDECODE", saved.b], ["CLAUDE_EFFORT", saved.c]] as const) {
      if (v === undefined) delete process.env[k]; else process.env[k] = v;
    }
    commander.close(); server.close(); rmTemp(dir);
  });
  const base = `http://127.0.0.1:${server.port}`;
  const post = async (path: string, body: object) => {
    const res = await fetch(base + path, { method: "POST", headers: { "Content-Type": "application/json", "X-MC-Dock": "1" }, body: JSON.stringify(body) });
    return { status: res.status, body: await res.json() as Record<string, any> };
  };
  return {
    dir, store, post,
    mode: (m: string) => writeFileSync(join(dir, "mode"), m),
    calls: (): Call[] => existsSync(join(dir, "calls.jsonl")) ? readFileSync(join(dir, "calls.jsonl"), "utf8").trim().split("\n").map((l) => JSON.parse(l)) : [],
    disk: () => existsSync(join(dir, "settings.json")) ? JSON.parse(readFileSync(join(dir, "settings.json"), "utf8")).glauka?.models ?? null : null,
  };
}


test("agent nie zmienia modelu Glauki ani go nie czyta: 403, plik bez zmian", async (t) => {
  // Klient nieustalony (awaria lsof) też nie: tylko pewny człowiek.
  const u = await rig(t, { pid: null, kind: "unknown", reason: "lsof-error" });
  assert.equal((await u.post("/api/glauka/models", { op: "set", conversation: { model: "opus" } })).status, 403);
  assert.equal(u.disk(), null);
  const r = await rig(t, "agent");
  const s = await r.post("/api/glauka/models", { op: "set", conversation: { model: "opus", effort: "high" } });
  assert.equal(s.status, 403);
  assert.equal(r.disk(), null);
  assert.deepEqual(r.store.glaukaModels.conversation, { model: "sonnet", effort: "medium" });
  assert.equal((await r.post("/api/glauka/models", { op: "get" })).status, 403);
});

test("usługa: buildDaemonCoreDeps zapisuje wybór modelu w settings.json i podaje sędziemu karty, wspólny licznik i model czytania", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "mo-glauka-model-deps-"));
  const paths = resolveDockPaths({ env: { MC_DOCK_DIR: dir, MC_DOCK_PORT: "47904" }, home: dir });
  const store = new SettingsStore(paths.settings);
  await store.init();
  const prevNotify = process.env.MC_DOCK_NOTIFY;
  process.env.MC_DOCK_NOTIFY = "0";
  const d = buildDaemonCoreDeps({ paths, store, table: new ProcTable({ run: async () => "" }), registry: new HostRegistry(), log: () => undefined });
  if (prevNotify === undefined) delete process.env.MC_DOCK_NOTIFY; else process.env.MC_DOCK_NOTIFY = prevNotify;
  t.after(() => { d.registry?.stop(); rmTemp(dir); });
  // Wybór z Ustawień idzie do settings.json demona i wraca z niego.
  assert.ok(d.glaukaModels, "usługa podaje magazyn modeli Glauki");
  await d.glaukaModels.set({ reading: { model: "haiku", effort: "high" } });
  assert.deepEqual(JSON.parse(readFileSync(paths.settings, "utf8")).glauka?.models?.reading, { model: "haiku", effort: "high" });
  assert.deepEqual(d.glaukaModels.get().reading, { model: "haiku", effort: "high" });
  // Sędzia dostaje opcje rdzenia (karty, licznik, model czytania), a katalog wywołań zostaje neutralny.
  const cards = new CardStore(join(dir, "cards"));
  const calls = { reserve: () => ({ ok: true as const }) } as never;
  const models = new GlaukaModels();
  const judge = d.judgeFactory!(null, join(dir, "judge-cache.json"), { cards, calls, models }) as unknown as { cards: CardStore | null; dir: string; opts: Record<string, unknown> };
  t.after(() => (judge as unknown as { stop(): void }).stop());
  assert.equal(judge.cards, cards);
  assert.equal(judge.opts.calls, calls);
  assert.equal(judge.opts.models, models);
  assert.equal(judge.dir, paths.judgeCwd);
});
