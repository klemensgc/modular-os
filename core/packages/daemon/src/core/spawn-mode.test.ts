/** Tryb uprawnień startu (spawn.ts `guideSpawnMode`, DockCore.spawnNow) od 2.10.0 (WP-SUPERAGENT-CC §7.3, P3-N4):
 *  `POST /api/spawn` nie daje żadnej sesji flagi trybu, także w folderze przewodnika (dawne `--permission-mode auto`
 *  zniknęło); pole `permissionMode` z jakąkolwiek wartością = 400. Sesję Superagenta otwiera wyłącznie trasa sesji
 *  (`superagent-session.ts`, zawsze `--permission-mode manual`). Wyłącznie atrapy: host z caps, atrapa Terminal.app,
 *  ścieżki binarek nieuruchamiane, dom w katalogu tymczasowym. */
import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { GUIDE_HOOK_MATCHER, guideHookUrl, parseSpawnRequest } from "./spawn";
import { GUIDE_SHELL_TOOLS } from "./guide-bash-guard";
import { spawnCommand } from "../terminal-app";
import { CapsHost, spawnRig } from "../testing/caps-host";

const SID = "8c1e0000-1111-4222-8333-000000000001";

/** Reguły folderu przewodnika tak, jak pisze je aplikacja (AgentGuideSkill.settingsJSON z hookiem strażnika). */
function guideSettings(port: number | null, matcher = "Bash|Monitor"): string {
  const permissions = { defaultMode: "default", blockReadsOutsideWorkingDirectories: true, allow: ["Bash(modularos status)"], deny: ["Bash(curl:*)"] };
  if (port === null) return JSON.stringify({ permissions }, null, 2);
  return JSON.stringify({ permissions, hooks: { PreToolUse: [{ matcher, hooks: [{ type: "http", url: guideHookUrl(port), timeout: 10, headers: { "X-MC-Dock": "1" } }] }] } }, null, 2);
}

/** Rig spawn z folderem przewodnika w domu rigu i projektem na ten folder. */
async function guideRig(t: { after(fn: () => void): void }, o: { port?: number | null; terminal?: boolean; host?: CapsHost; codex?: boolean; matcher?: string } = {}) {
  let home = "";
  const r = await spawnRig(t, { terminal: o.terminal ?? true, codex: o.codex ?? true, ...(o.host ? { host: o.host } : {}),
    deps: { guideHome: () => home } });
  home = r.H;
  const guide = join(r.H, "modularOS-guide");
  mkdirSync(join(guide, ".claude"), { recursive: true });
  writeFileSync(join(guide, ".claude", "settings.json"), guideSettings(o.port === undefined ? r.core.port : o.port, o.matcher));
  const g = await r.projects.group({ name: "Guide", cwd: guide }, () => []);
  return { ...r, guide, guideProject: g.id };
}

test("parseSpawnRequest: permissionMode nie ma żadnej dozwolonej wartości; brak pola = jak dotąd", () => {
  const ok = { project: "g_0123abcd", confirm: true };
  const field = (o: Record<string, unknown>) => { const r = parseSpawnRequest(o); return r.ok ? null : "field" in r.body ? r.body.field : r.body.error; };
  for (const bad of ["auto", "bypassPermissions", "dontAsk", "acceptEdits", "plan", "default", "manual", "AUTO", " auto", "", 1, true, {}, ["auto"]]) {
    assert.equal(field({ ...ok, permissionMode: bad }), "permissionMode", JSON.stringify(bad));
  }
  assert.equal(field({ ...ok, provider: "codex", permissionMode: "auto" }), "permissionMode", "Codex nigdy z trybem");
  const none = parseSpawnRequest({ ...ok, permissionMode: null });
  assert.ok(none.ok && !("permissionMode" in none.req));
  const old = parseSpawnRequest(ok);
  assert.ok(old.ok && !("permissionMode" in old.req), "żądanie bez klucza");
});

test("spawnCommand: tylko --permission-mode manual (sesja Superagenta), nigdy auto ani pomijanie uprawnień", () => {
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", "Superagent · 14.12", "manual", "/d/superagent/settings.json"),
    `cd '/u/p' && '/opt/c/claude' --session-id ${SID} --permission-mode manual --settings '/d/superagent/settings.json' -n 'Superagent · 14.12' 'Hi'`);
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", "Guide"), `cd '/u/p' && '/opt/c/claude' --session-id ${SID} -n 'Guide' 'Hi'`);
  assert.equal(spawnCommand("/u/p", "/opt/c/codex", "codex", null, "Hi", null, "manual"), null, "Codex bez trybu");
  for (const m of ["auto", "bypassPermissions", "dontAsk", "acceptEdits", "AUTO"]) {
    assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", null, m as "manual"), null, m);
  }
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", null, "manual", "rel/settings.json"), null, "profil tylko po ścieżce absolutnej");
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", null, "manual", "/a\nb"), null, "profil bez znaków sterujących");
});

test("matcher hooka strażnika usługi = AgentGuideSkill.hookMatcher aplikacji (Bash i Monitor)", () => {
  const root = process.env.MC_DAEMON_ROOT ?? resolve(__dirname, "..", "..");
  const swift = readFileSync(resolve(root, "../../../apps/macos/Sources/MOCore/Hub/AgentGuideSkill.swift"), "utf8");
  const m = /static let hookMatcher = "([^"]+)"/.exec(swift);
  assert.ok(m, "stała w pliku aplikacji");
  assert.equal(m![1], GUIDE_HOOK_MATCHER);
  assert.deepEqual(GUIDE_HOOK_MATCHER.split("|"), [...GUIDE_SHELL_TOOLS]);
});

test("P3-N4: spawn w folderze przewodnika przez Terminal.app = bez flagi trybu, także z dawnymi regułami folderu (hook, port)", async (t) => {
  for (const port of [undefined, null, 47961] as const) {
    const version = String(port);
    const r = await guideRig(t, { port });
    const out = await r.spawn({ project: r.guideProject, prompt: "/modularos-guide Hi! Help me set up modularOS.", name: "Guide" });
    assert.equal(out.target, "terminal", String(version));
    const cmd = r.term.opened[0]!;
    assert.doesNotMatch(cmd, /--permission-mode|bypassPermissions|dontAsk|dangerously-skip-permissions|acceptEdits/, `${version}: ${cmd}`);
    const start = r.logs.find(([e]) => e === "spawn.start")![1]!;
    assert.ok(!("mode" in start), "audyt bez trybu");
  }
});

test("P3-N4: permissionMode w POST /api/spawn = 400 w folderze przewodnika i poza nim; nic nie startuje", async (t) => {
  const r = await guideRig(t);
  await r.fail(r.spawn({ project: r.guideProject, permissionMode: "auto" } as never), 400, "bad-request");
  await r.fail(r.spawn({ permissionMode: "auto" } as never), 400, "bad-request");
  await r.fail(r.spawn({ project: r.guideProject, provider: "codex", permissionMode: "auto" } as never), 400, "bad-request");
  assert.equal(r.term.opened.length, 0, "odmowa niczego nie otwiera");
  await r.spawn({ project: r.guideProject, provider: "codex" });
  assert.equal(r.term.opened[0], `cd '${r.guide}' && '/opt/fake/codex' 'Fix the README'`);
});

test("spawn przewodnika przez host wtyczki: host nigdy nie dostaje pola permissionMode", async (t) => {
  const host = new CapsHost("obsidian:1:aaa", ["spawn"]);
  const r = await guideRig(t, { host, terminal: false });
  await r.spawn({ project: r.guideProject, name: "Guide" });
  assert.ok(!("permissionMode" in host.spawns[0]!));
  assert.deepEqual(Object.keys(host.spawns[0]!).sort(), ["cwd", "name", "projectId", "prompt", "provider", "sessionId", "spawnId"]);
});
