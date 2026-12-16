/** Tryb uprawnień startu (spawn.ts `guideSpawnMode`, DockCore.spawnNow) od 2.10.0 (WP-SUPERAGENT-CC §7.3, P3-N4):
 *  `POST /api/spawn` nie daje żadnej sesji flagi trybu, także w folderze przewodnika (dawne `--permission-mode auto`
 *  zniknęło); pole `permissionMode` z jakąkolwiek wartością = 400. Sesję Superagenta otwiera wyłącznie trasa sesji
 *  (`superagent-session.ts`, zawsze `--permission-mode manual`). Wyłącznie atrapy: host z caps, atrapa Terminal.app,
 *  ścieżki binarek nieuruchamiane, dom w katalogu tymczasowym. */
import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, readFileSync, symlinkSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { GUIDE_AUTO_MIN_CLAUDE, GUIDE_HOOK_MATCHER, guideHookUrl, parseSpawnRequest } from "./spawn";
import { GUIDE_SHELL_TOOLS } from "./guide-bash-guard";
import { CODEX_AUTO_FLAGS, spawnCommand } from "../terminal-app";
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

test("spawnCommand: tylko --permission-mode manual albo auto (§21), nigdy pomijanie uprawnień; Codex auto = preset piaskownicy", () => {
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", "Superagent · 14.12", "manual", "/d/superagent/settings.json"),
    `cd '/u/p' && '/opt/c/claude' --session-id ${SID} --permission-mode manual --settings '/d/superagent/settings.json' -n 'Superagent · 14.12' 'Hi'`);
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", "Superagent · 14.12", "auto", "/d/superagent/settings.json"),
    `cd '/u/p' && '/opt/c/claude' --session-id ${SID} --permission-mode auto --settings '/d/superagent/settings.json' -n 'Superagent · 14.12' 'Hi'`);
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", null, "auto"), `cd '/u/p' && '/opt/c/claude' --session-id ${SID} --permission-mode auto 'Hi'`);
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", "Guide"), `cd '/u/p' && '/opt/c/claude' --session-id ${SID} -n 'Guide' 'Hi'`);
  assert.equal(spawnCommand("/u/p", "/opt/c/codex", "codex", null, "Hi", null, "manual"), null, "Codex bez trybu manual");
  assert.equal(spawnCommand("/u/p", "/opt/c/codex", "codex", null, "Hi", null, "auto"),
    `cd '/u/p' && '/opt/c/codex' --sandbox workspace-write --ask-for-approval on-request 'Hi'`);
  assert.deepEqual([...CODEX_AUTO_FLAGS], ["--sandbox", "workspace-write", "--ask-for-approval", "on-request"]);
  assert.ok(!/danger|bypass|yolo|full-auto|never/.test(CODEX_AUTO_FLAGS.join(" ")));
  assert.equal(spawnCommand("/u/p", "/opt/c/codex", "codex", null, "Hi", null, "auto", "/d/s.json"), null, "Codex bez profilu");
  for (const m of ["bypassPermissions", "dontAsk", "acceptEdits", "AUTO", "plan"]) {
    assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", null, m as "manual"), null, m);
  }
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", null, "manual", "rel/settings.json"), null, "profil tylko po ścieżce absolutnej");
  assert.equal(spawnCommand("/u/p", "/opt/c/claude", "claude", SID, "Hi", null, "manual", "/a\nb"), null, "profil bez znaków sterujących");
});

test("§21 GUIDE_AUTO_MIN_CLAUDE usługi = AgentGuideSkill.autoModeMinClaude aplikacji", () => {
  const root = process.env.MC_DAEMON_ROOT ?? resolve(__dirname, "..", "..");
  const swift = readFileSync(resolve(root, "../../../apps/macos/Sources/MOCore/Hub/AgentGuideSkill.swift"), "utf8");
  const m = /static let autoModeMinClaude = "([^"]+)"/.exec(swift);
  assert.ok(m, "stała w pliku aplikacji");
  assert.equal(m![1], GUIDE_AUTO_MIN_CLAUDE);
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

// ── WP-SUPERAGENT-CC §21 (2.11.0): start z „+” i `modularos start` w trybie auto ─────────────────────────────────────

/** Rig spawn z sondą wersji Claude Code (null = nieznana). */
async function plusRig(t: { after(fn: () => void): void }, version: string | null, o: { host?: CapsHost; terminal?: boolean } = {}) {
  const r = await guideRig(t, o);
  (r.core as unknown as { deps: { claudeVersion: unknown } }).deps.claudeVersion = { info: () => (version === null ? null : { version }) };
  return r;
}

test("§21 start z „+” (from: plus): claude --permission-mode auto przy Claude Code z trybem auto, bez flagi przy starszym; codex = preset piaskownicy", async (t) => {
  const r = await plusRig(t, "2.1.347");
  await r.spawn({ from: "plus", prompt: "fix the totals" });
  assert.match(r.term.opened[0]!, /^cd '[^']+' && '\/opt\/fake\/claude' --session-id [0-9a-f-]{36} --permission-mode auto 'fix the totals'$/);
  await r.spawn({ from: "plus", provider: "codex", prompt: "fix the totals" });
  assert.equal(r.term.opened[1], `cd '${join(r.H, "proj/x")}' && '/opt/fake/codex' --sandbox workspace-write --ask-for-approval on-request 'fix the totals'`);
  const logs = r.logs.filter(([e]) => e === "spawn.start").map(([, f]) => [f!.mode, f!.origin]);
  assert.deepEqual(logs, [["auto", "plus"], ["auto", "plus"]]);
  // Zwykły spawn (bez `from`) jak dotąd: bez trybu i bez wpisu trybu w dzienniku.
  await r.spawn({ prompt: "fix the totals" });
  assert.doesNotMatch(r.term.opened[2]!, /--permission-mode|--sandbox/);
  for (const c of r.term.opened) assert.doesNotMatch(c, /bypass|dontAsk|dangerously|--full-auto|--yolo|danger-full-access/, c);
  // Starszy albo nieznany Claude Code: claude bez flagi (auto nie istnieje); codex dalej z presetem.
  for (const v of ["2.1.300", null]) {
    const o = await plusRig(t, v);
    await o.spawn({ from: "plus", prompt: "x" });
    assert.doesNotMatch(o.term.opened[0]!, /--permission-mode/, String(v));
  }
});

test("§21 start z „+” w folderze Superagenta = 409 superagent-folder, nic nie startuje; zwykły spawn przewodnika bez zmian", async (t) => {
  const r = await plusRig(t, "2.1.347");
  await r.fail(r.spawn({ project: r.guideProject, from: "plus", prompt: "x" }), 409, "superagent-folder");
  assert.equal(r.term.opened.length, 0);
  await r.spawn({ project: r.guideProject, prompt: "/modularos-guide Hi! Help me set up modularOS.", name: "Guide" });
  assert.doesNotMatch(r.term.opened[0]!, /--permission-mode/);
});

test("§21 start z „+” przez host wtyczki: host dostaje permissionMode: auto (także dla codex); zwykły spawn bez pola", async (t) => {
  const host = new CapsHost("obsidian:1:aaa", ["spawn"]);
  const r = await plusRig(t, "2.1.347", { host, terminal: false });
  await r.spawn({ from: "plus" });
  await r.spawn({ from: "plus", provider: "codex" });
  await r.spawn({});
  assert.deepEqual(host.spawns.map((s) => (s as { permissionMode?: string }).permissionMode ?? null), ["auto", "auto", null]);
});

test("§21 parseSpawnRequest: from tylko \"plus\"; permissionMode nadal odrzucane także z from", () => {
  const ok = { project: "g_0123abcd", confirm: true };
  const r = parseSpawnRequest({ ...ok, from: "plus" });
  assert.ok(r.ok && r.req.from === "plus");
  for (const bad of ["agent", "PLUS", "", 1, true, {}]) {
    const x = parseSpawnRequest({ ...ok, from: bad });
    assert.ok(!x.ok && "field" in x.body && x.body.field === "from", JSON.stringify(bad));
  }
  const none = parseSpawnRequest({ ...ok, from: null });
  assert.ok(none.ok && !("from" in none.req), "null = brak pola");
  const both = parseSpawnRequest({ ...ok, from: "plus", permissionMode: "auto" });
  assert.ok(!both.ok && "field" in both.body && both.body.field === "permissionMode");
});

test("§21 startFromAgent (modularos start): projekt po etykiecie albo id, auto jak „+”, ten sam limit; folder Superagenta, nieznany i dwuznaczny = odmowa", async (t) => {
  const r = await plusRig(t, "2.1.347");
  const ok = await r.core.startFromAgent({ project: "g", engine: "claude", prompt: "fix the totals" });
  assert.deepEqual(ok, { ok: true, label: "G" });
  assert.match(r.term.opened[0]!, /--permission-mode auto 'fix the totals'$/);
  assert.equal(r.logs.find(([e]) => e === "spawn.start")![1]!.origin, "agent");
  assert.deepEqual(await r.core.startFromAgent({ project: r.group.id, engine: "codex", prompt: "x" }), { ok: true, label: "G" });
  assert.match(r.term.opened[1]!, /'\/opt\/fake\/codex' --sandbox workspace-write --ask-for-approval on-request 'x'$/);
  assert.deepEqual(await r.core.startFromAgent({ project: "Guide", engine: "claude", prompt: "x" }), { ok: false, error: "superagent-folder" });
  assert.deepEqual(await r.core.startFromAgent({ project: "nope", engine: "claude", prompt: "x" }), { ok: false, error: "unknown-project" });
  assert.deepEqual(await r.core.startFromAgent({ project: "g", engine: "claude", prompt: "   " }), { ok: false, error: "bad-prompt" });
  assert.deepEqual(await r.core.startFromAgent({ project: "g", engine: "claude", prompt: "x".repeat(2001) }), { ok: false, error: "bad-prompt" });
  // Przegląd wersji 2.11.0: prompt od „-” albo ze znakiem sterującym też = bad-prompt (zdanie mówi o obu).
  for (const prompt of ["-rf everything", "fix\u0007 it", "fix\u001b[2J it"])
    assert.deepEqual(await r.core.startFromAgent({ project: "g", engine: "claude", prompt }), { ok: false, error: "bad-prompt" }, JSON.stringify(prompt));
  // Trzeci start w minucie: limit SPAWN_RATE (3/min) wspólny z „+”.
  assert.equal((await r.core.startFromAgent({ project: "g", engine: "claude", prompt: "y" })).ok, true);
  const limited = await r.core.startFromAgent({ project: "g", engine: "claude", prompt: "z" });
  assert.equal(limited.ok ? "ok" : limited.error, "start-limit");
  assert.equal(r.term.opened.length, 3);
  // Dwa projekty o tej samej nazwie = dwuznaczny.
  mkdirSync(join(r.H, "proj/y"), { recursive: true });
  await r.projects.group({ name: "g", cwd: join(r.H, "proj/y") }, () => []);
  r.tick(120_000);
  const amb = await r.core.startFromAgent({ project: "G", engine: "claude", prompt: "x" });
  assert.equal(amb.ok ? "ok" : amb.error, "ambiguous-project");
});

test("§21 przegląd: projekt na dowiązaniu symbolicznym do folderu Superagenta = superagent-folder (z „+” i z modularos start); nic nie startuje", async (t) => {
  const r = await plusRig(t, "2.1.347");
  mkdirSync(join(r.H, "proj"), { recursive: true });
  const link = join(r.H, "proj", "guide-link");
  symlinkSync(r.guide, link);
  mkdirSync(join(r.guide, "inner"), { recursive: true });
  const viaLink = await r.projects.group({ name: "Linked", cwd: link }, () => []);
  const inner = await r.projects.group({ name: "Inner", cwd: join(link, "inner") }, () => []);
  assert.deepEqual(await r.core.startFromAgent({ project: "Linked", engine: "claude", prompt: "x" }), { ok: false, error: "superagent-folder" });
  assert.deepEqual(await r.core.startFromAgent({ project: "Inner", engine: "codex", prompt: "x" }), { ok: false, error: "superagent-folder" });
  await r.fail(r.spawn({ project: viaLink.id, from: "plus", prompt: "x" }), 409, "superagent-folder");
  await r.fail(r.spawn({ project: inner.id, from: "plus", prompt: "x" }), 409, "superagent-folder");
  assert.equal(r.term.opened.length, 0);
});
