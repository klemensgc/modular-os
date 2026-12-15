/** Etap 4: `dockd ask-link` writes the `/ask` skill and the `PreSkillShellCommand` hook into a temporary Claude folder
 *  only: idempotent, reversible byte for byte, refuses foreign files with no write, keeps what the person changed,
 *  adds the hook only for a Claude Code that knows the event. Never the real ~/.claude. */
import test from "node:test";
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { askLinkPaths, AskLinkRefusal, refreshAskSkill, runAskLink, type AskLinkOptions } from "./link";
import { askLinkMain, refreshAskSkillAtStart } from "./cli";
import { CODEX_SKILL_PREVIOUS, CODEX_SKILL_TEXT, HOOK_EVENT, SKILL_PREVIOUS, SKILL_TEXT, isOurHook } from "./texts";

function sandbox() {
  const root = mkdtempSync(join(tmpdir(), "ask-link-"));
  const home = join(root, "home");
  const claudeDir = join(home, ".claude");
  const clientDir = join(home, ".modular-context", "dock");
  mkdirSync(claudeDir, { recursive: true });
  mkdirSync(clientDir, { recursive: true });
  const o = (command: AskLinkOptions["command"], claudeVersion: string | null = "2.1.341"): AskLinkOptions => ({ command, claudeDir, clientDir, port: 47999, claudeVersion });
  return { root, home, claudeDir, clientDir, o, p: askLinkPaths(claudeDir), done: () => rmSync(root, { recursive: true, force: true }) };
}

const SETTINGS = `{\n    "model": "opus",\n    "hooks": {\n        "Stop": [ { "hooks": [ { "type": "command", "command": "say done" } ] } ]\n    }\n}\n`;

test("install writes the skill and the hook, twice is unchanged, uninstall puts settings.json back byte for byte", async () => {
  const s = sandbox();
  try {
    writeFileSync(s.p.settings, SETTINGS);
    const a = await runAskLink(s.o("install"));
    assert.deepEqual([a.result, a.skill, a.hook], ["installed", "installed", "installed"]);
    assert.equal(readFileSync(s.p.skill, "utf8"), SKILL_TEXT);
    assert.equal(lstatSync(s.p.skill).mode & 0o777, 0o644);
    const set = JSON.parse(readFileSync(s.p.settings, "utf8"));
    assert.equal(set.model, "opus");
    assert.equal(set.hooks.Stop[0].hooks[0].command, "say done", "other hooks stay");
    const ours = set.hooks[HOOK_EVENT][0];
    assert.equal(ours.matcher, "Bash");
    assert.ok(isOurHook(ours.hooks[0]));
    assert.equal(ours.hooks[0].url, "http://127.0.0.1:47999/ask/typed");
    const b = await runAskLink(s.o("install"));
    assert.equal(b.result, "unchanged");
    assert.equal(JSON.parse(readFileSync(s.p.settings, "utf8")).hooks[HOOK_EVENT].length, 1, "one group");
    assert.equal((await runAskLink(s.o("status"))).result, "ok");
    const u = await runAskLink(s.o("uninstall"));
    assert.equal(u.result, "uninstalled");
    assert.equal(readFileSync(s.p.settings, "utf8"), SETTINGS, "the same bytes as before");
    assert.equal(existsSync(s.p.skill), false);
    assert.equal(existsSync(s.p.dir), false, "the folder we created is gone");
    assert.equal(existsSync(join(s.claudeDir, "skills")), false);
    assert.equal((await runAskLink(s.o("uninstall"))).result, "nothing-to-remove");
    assert.equal((await runAskLink(s.o("status"))).result, "not-installed");
  } finally { s.done(); }
});

test("settings.json we created goes away; one changed after install keeps the change and loses only our group", async () => {
  const s = sandbox();
  try {
    await runAskLink(s.o("install"));
    assert.ok(existsSync(s.p.settings));
    await runAskLink(s.o("uninstall"));
    assert.equal(existsSync(s.p.settings), false);
    writeFileSync(s.p.settings, SETTINGS);
    await runAskLink(s.o("install"));
    const d = JSON.parse(readFileSync(s.p.settings, "utf8"));
    d.theme = "dark";
    writeFileSync(s.p.settings, JSON.stringify(d, null, 2));
    const u = await runAskLink(s.o("uninstall"));
    assert.equal(u.warnings[0]?.code, "settings-changed");
    const after = JSON.parse(readFileSync(s.p.settings, "utf8"));
    assert.equal(after.theme, "dark");
    assert.equal(after.hooks[HOOK_EVENT], undefined, "the event we created is gone");
    assert.equal(after.hooks.Stop.length, 1);
  } finally { s.done(); }
});

test("older Claude Code or an unknown version: the skill without the hook (every /ask waits for Send)", async () => {
  const s = sandbox();
  try {
    writeFileSync(s.p.settings, SETTINGS);
    for (const v of ["2.1.331", null]) {
      const r = await runAskLink(s.o("install", v));
      assert.equal(r.hook, "not-supported");
      assert.equal(readFileSync(s.p.settings, "utf8"), SETTINGS, "settings.json untouched");
      assert.equal((await runAskLink(s.o("status", v))).result, "ok");
    }
    // Claude Code updated: install again adds the hook.
    assert.equal((await runAskLink(s.o("install", "2.1.332"))).hook, "installed");
  } finally { s.done(); }
});

test("refusals write nothing: a foreign SKILL.md, a linked skills/ask, a linked or broken settings.json", async () => {
  const s = sandbox();
  try {
    mkdirSync(s.p.dir, { recursive: true });
    writeFileSync(s.p.skill, "---\nname: ask\n---\nmine\n");
    await assert.rejects(runAskLink(s.o("install")), (e: unknown) => e instanceof AskLinkRefusal && e.code === "foreign-file");
    assert.equal(readFileSync(s.p.skill, "utf8"), "---\nname: ask\n---\nmine\n");
    assert.equal(existsSync(s.p.settings), false);
    rmSync(s.p.dir, { recursive: true });
    const elsewhere = join(s.root, "elsewhere");
    mkdirSync(elsewhere);
    symlinkSync(elsewhere, s.p.dir);
    await assert.rejects(runAskLink(s.o("install")), (e: unknown) => e instanceof AskLinkRefusal && e.code === "symlink");
    rmSync(s.p.dir);
    writeFileSync(s.p.settings, "{ not json");
    await assert.rejects(runAskLink(s.o("install")), (e: unknown) => e instanceof AskLinkRefusal && e.code === "bad-settings");
    assert.equal(existsSync(s.p.skill), false, "no skill either");
    rmSync(s.p.settings);
    const real = join(s.root, "real-settings.json");
    writeFileSync(real, SETTINGS);
    symlinkSync(real, s.p.settings);
    await assert.rejects(runAskLink(s.o("install")), (e: unknown) => e instanceof AskLinkRefusal && e.code === "symlink");
    assert.equal(readFileSync(real, "utf8"), SETTINGS);
  } finally { s.done(); }
});

test("a skill the person edited stays on uninstall, with a warning", async () => {
  const s = sandbox();
  try {
    await runAskLink(s.o("install"));
    writeFileSync(s.p.skill, `${SKILL_TEXT}\nMy own line.\n`);
    assert.equal((await runAskLink(s.o("status"))).skill, "edited");
    const u = await runAskLink(s.o("uninstall"));
    assert.equal(u.warnings[0]?.code, "edited");
    assert.ok(readFileSync(s.p.skill, "utf8").includes("My own line."));
  } finally { s.done(); }
});

test("etap 6, Codex: installed only with a Codex folder; a foreign file there does not block Claude; uninstall takes both; an older install is partial", async () => {
  const s = sandbox();
  try {
    const codexDir = join(s.home, ".codex");
    const codexSkill = join(codexDir, "skills", "ask", "SKILL.md");
    const oc = (command: AskLinkOptions["command"]): AskLinkOptions => ({ ...s.o(command), codexDir });
    // No Codex folder: not needed, Claude alone is ok.
    const a = await runAskLink(oc("install"));
    assert.deepEqual([a.result, a.skill, a.codex, a.paths.codexSkill], ["installed", "installed", "not-needed", null]);
    assert.equal((await runAskLink(oc("status"))).result, "ok");
    // Codex appears later: the install from before is partial until Install /ask runs again.
    mkdirSync(codexDir);
    const st = await runAskLink(oc("status"));
    assert.deepEqual([st.result, st.codex, st.paths.codexSkill], ["partial", "missing", codexSkill]);
    const b = await runAskLink(oc("install"));
    assert.deepEqual([b.result, b.codex], ["installed", "installed"]);
    assert.equal(readFileSync(codexSkill, "utf8"), CODEX_SKILL_TEXT);
    assert.equal(lstatSync(codexSkill).mode & 0o777, 0o644);
    assert.ok(CODEX_SKILL_TEXT.includes("$ask") && !CODEX_SKILL_TEXT.includes("allowed-tools") && !CODEX_SKILL_TEXT.includes("!`"));
    assert.equal((await runAskLink(oc("status"))).result, "ok");
    assert.equal((await runAskLink(oc("install"))).result, "unchanged");
    // Uninstall takes both; the skills folder Codex had stays only if it was there before.
    const u = await runAskLink(oc("uninstall"));
    assert.equal(u.result, "uninstalled");
    assert.equal(existsSync(codexSkill), false);
    assert.equal(existsSync(join(codexDir, "skills")), false, "we created it");
    assert.equal(existsSync(s.p.skill), false);
    // A foreign skill under Codex: Claude installs, Codex is left alone with a warning.
    mkdirSync(join(codexDir, "skills", "ask"), { recursive: true });
    writeFileSync(codexSkill, "---\nname: ask\n---\nmine\n");
    const f = await runAskLink(oc("install"));
    assert.deepEqual([f.result, f.skill, f.codex], ["installed", "installed", "foreign"]);
    assert.ok(f.warnings.some((w) => w.code === "foreign" && w.path === codexSkill));
    assert.equal(readFileSync(codexSkill, "utf8"), "---\nname: ask\n---\nmine\n", "the foreign file is untouched");
    // Install never changes a foreign Codex skill, so status reads ok (with the warning), not partial forever.
    const fs = await runAskLink(oc("status"));
    assert.deepEqual([fs.result, fs.codex], ["ok", "foreign"]);
    assert.ok(fs.warnings.some((w) => w.code === "foreign" && w.path === codexSkill));
    assert.equal((await runAskLink(oc("install"))).result, "unchanged");
    assert.equal((await runAskLink(oc("uninstall"))).result, "uninstalled");
    assert.equal(readFileSync(codexSkill, "utf8"), "---\nname: ask\n---\nmine\n", "a foreign file stays on uninstall");
  } finally { s.done(); }
});

test("WP-MP6 §8 p. 5: an install with the text before the name rule reads as outdated and Install /ask writes the new one", async () => {
  const s = sandbox();
  try {
    // A previous installation is recognized by its bytes. Formatting of the new instructions is immaterial.
    assert.ok(CODEX_SKILL_PREVIOUS.length >= 2);
    assert.ok(!CODEX_SKILL_PREVIOUS.includes(CODEX_SKILL_TEXT));
    const codexDir = join(s.home, ".codex");
    mkdirSync(codexDir);
    const codexSkill = join(codexDir, "skills", "ask", "SKILL.md");
    const oc = (command: AskLinkOptions["command"]): AskLinkOptions => ({ ...s.o(command), codexDir });
    await runAskLink(oc("install"));
    // A Mac that installed /ask before this change, without our state file.
    writeFileSync(s.p.skill, SKILL_PREVIOUS[0]);
    writeFileSync(codexSkill, CODEX_SKILL_PREVIOUS[0]);
    rmSync(join(s.clientDir, "ask-link-state.json"), { force: true });
    const st = await runAskLink(oc("status"));
    assert.deepEqual([st.result, st.skill, st.codex], ["partial", "outdated", "outdated"]);
    const i = await runAskLink(oc("install"));
    assert.deepEqual([i.result, i.skill, i.codex], ["installed", "installed", "installed"]);
    assert.equal(readFileSync(s.p.skill, "utf8"), SKILL_TEXT);
    assert.equal(readFileSync(codexSkill, "utf8"), CODEX_SKILL_TEXT);
    assert.equal((await runAskLink(oc("status"))).result, "ok");
  } finally { s.done(); }
});

test("WP-SUPERAGENT-CC §4.1: the service's start brings only an own older skill (byte for byte) to the current text; an edited, foreign, linked or missing one and everything else stay", async () => {
  const s = sandbox();
  try {
    const codexDir = join(s.home, ".codex");
    mkdirSync(codexDir);
    const codexSkill = join(codexDir, "skills", "ask", "SKILL.md");
    const oc = (command: AskLinkOptions["command"]): AskLinkOptions => ({ ...s.o(command), codexDir });
    // Missing: never written at start (the person did not install /ask, or removed it).
    assert.equal(await refreshAskSkill({ claudeDir: s.claudeDir, clientDir: s.clientDir }), "unchanged");
    assert.equal(existsSync(s.p.dir), false);
    await runAskLink(oc("install"));
    const settings = readFileSync(s.p.settings, "utf8");
    // Each earlier own text (2.8–2.9, with disable-model-invocation) becomes the current one; settings.json and the
    // Codex skill are not touched; uninstall afterwards still takes it.
    for (const old of SKILL_PREVIOUS) {
      writeFileSync(s.p.skill, old);
      writeFileSync(codexSkill, CODEX_SKILL_PREVIOUS[0]);
      assert.equal(await refreshAskSkill({ claudeDir: s.claudeDir, clientDir: s.clientDir }), "updated");
      assert.equal(readFileSync(s.p.skill, "utf8"), SKILL_TEXT);
      assert.ok(!readFileSync(s.p.skill, "utf8").includes("disable-model-invocation"));
      assert.equal(readFileSync(s.p.settings, "utf8"), settings, "settings.json untouched");
      assert.equal(readFileSync(codexSkill, "utf8"), CODEX_SKILL_PREVIOUS[0], "the Codex skill stays (§4.1: Codex without change)");
      assert.equal(await refreshAskSkill({ claudeDir: s.claudeDir, clientDir: s.clientDir }), "unchanged", "twice = nothing more");
    }
    assert.ok(readdirSync(join(s.clientDir, "backups")).length >= SKILL_PREVIOUS.length, "the old bytes are kept");
    assert.equal((await runAskLink(s.o("status"))).skill, "installed");
    // Edited by the person (even our marker and one changed line): stays byte for byte.
    const edited = SKILL_PREVIOUS[0].replace("Ask a person you work with", "Ask a colleague");
    writeFileSync(s.p.skill, edited);
    assert.equal(await refreshAskSkill({ claudeDir: s.claudeDir, clientDir: s.clientDir }), "unchanged");
    assert.equal(readFileSync(s.p.skill, "utf8"), edited);
    // A foreign file stays.
    writeFileSync(s.p.skill, "---\nname: ask\n---\nmine\n");
    assert.equal(await refreshAskSkill({ claudeDir: s.claudeDir, clientDir: s.clientDir }), "unchanged");
    assert.equal(readFileSync(s.p.skill, "utf8"), "---\nname: ask\n---\nmine\n");
    // A linked SKILL.md (even to an old own text) is never written through.
    const elsewhere = join(s.root, "elsewhere.md");
    writeFileSync(elsewhere, SKILL_PREVIOUS[0]);
    rmSync(s.p.skill);
    symlinkSync(elsewhere, s.p.skill);
    assert.equal(await refreshAskSkill({ claudeDir: s.claudeDir, clientDir: s.clientDir }), "unchanged");
    assert.equal(readFileSync(elsewhere, "utf8"), SKILL_PREVIOUS[0]);
    assert.ok(lstatSync(s.p.skill).isSymbolicLink());
    // At start: a sandboxed service (MC_DOCK_DIR) never looks; CLAUDE_CONFIG_DIR names the folder; errors never throw.
    rmSync(s.p.skill);
    writeFileSync(s.p.skill, SKILL_PREVIOUS[0]);
    assert.equal(await refreshAskSkillAtStart({ env: {}, home: s.home, clientDir: s.clientDir, custom: true }), "skipped");
    assert.equal(readFileSync(s.p.skill, "utf8"), SKILL_PREVIOUS[0]);
    assert.equal(await refreshAskSkillAtStart({ env: { CLAUDE_CONFIG_DIR: join(s.root, "nowhere") }, home: s.home, clientDir: s.clientDir, custom: false }), "unchanged");
    assert.equal(readFileSync(s.p.skill, "utf8"), SKILL_PREVIOUS[0]);
    assert.equal(await refreshAskSkillAtStart({ env: {}, home: s.home, clientDir: s.clientDir, custom: false }), "updated");
    assert.equal(readFileSync(s.p.skill, "utf8"), SKILL_TEXT);
    assert.equal(await refreshAskSkillAtStart({ env: {}, home: s.home, clientDir: join(s.root, "no-such-dir", "dock"), custom: false }), "skipped");
  } finally { s.done(); }
});

test("Codex-only: native discovery, status and removal need neither Claude nor a running service", async () => {
  const s = sandbox();
  const invoke = async (command: string) => {
    let out = "";
    const io = { stdout: (t: string) => { out += t; }, stderr: () => {}, env: { HOME: s.home }, cwd: s.root, script: "" };
    const code = await askLinkMain([command, "--codex-only", "--json", "--port", "47999"], io);
    return { code, ...JSON.parse(out) };
  };
  try {
    rmSync(s.claudeDir, { recursive: true });
    const path = join(s.home, ".agents", "skills", "ask", "SKILL.md");
    assert.equal((await invoke("status")).result, "not-installed");
    const a = await invoke("install");
    assert.deepEqual([a.code, a.result, a.codex, a.hook, a.paths.codexSkill], [0, "installed", "installed", "not-supported", path]);
    assert.equal(readFileSync(path, "utf8"), CODEX_SKILL_TEXT);
    assert.equal((await invoke("install")).result, "unchanged");
    assert.equal((await invoke("status")).result, "ok");
    assert.equal(existsSync(s.claudeDir), false);
    assert.equal((await invoke("uninstall")).result, "uninstalled");
    assert.equal(existsSync(path), false);
    assert.equal(existsSync(s.claudeDir), false);
  } finally { s.done(); }
});

test("Codex-only: a foreign skill, an edited skill and a linked root are never installed over or removed", async () => {
  const s = sandbox();
  try {
    const root = join(s.home, ".agents"), dir = join(root, "skills", "ask"), path = join(dir, "SKILL.md");
    const run = (command: AskLinkOptions["command"]) => runAskLink({ ...s.o(command), codexOnly: true, codexSkillRoot: root });
    writeFileSync(s.p.settings, "broken");
    mkdirSync(dir, { recursive: true });
    for (const [kind, text] of [["foreign", "someone else's"], ["edited", CODEX_SKILL_TEXT + "my notes"]] as const) {
      writeFileSync(path, text);
      assert.equal((await run("status")).result, "partial");
      await assert.rejects(run("install"), (e: unknown) => e instanceof AskLinkRefusal);
      assert.equal((await run("uninstall")).codex, kind);
      assert.equal(readFileSync(path, "utf8"), text);
    }
    assert.equal(readFileSync(s.p.settings, "utf8"), "broken");
    rmSync(root, { recursive: true });
    symlinkSync(s.claudeDir, root);
    await assert.rejects(run("install"), (e: unknown) => e instanceof AskLinkRefusal);
    assert.equal(existsSync(s.p.skill), false);
  } finally { s.done(); }
});

test("native user skills on a fresh install, one copy on upgrade, Codex-only removal preserves Claude's backup", async () => {
  const s = sandbox();
  try {
    const codexDir = join(s.home, ".codex"), codexSkillRoot = join(s.home, ".agents");
    const path = join(codexSkillRoot, "skills", "ask", "SKILL.md"), legacy = join(codexDir, "skills", "ask", "SKILL.md");
    mkdirSync(codexDir);
    writeFileSync(s.p.settings, SETTINGS);
    const run = (command: AskLinkOptions["command"], codexOnly = false) => runAskLink({ ...s.o(command), codexDir, codexSkillRoot, codexOnly });
    assert.equal((await run("install")).paths.codexSkill, path);
    assert.ok(existsSync(path) && !existsSync(legacy));
    const settings = readFileSync(s.p.settings, "utf8");
    await run("uninstall", true);
    assert.ok(!existsSync(path) && existsSync(s.p.skill));
    assert.equal(readFileSync(s.p.settings, "utf8"), settings);
    mkdirSync(join(codexDir, "skills", "ask"), { recursive: true });
    writeFileSync(legacy, CODEX_SKILL_PREVIOUS[0]);
    assert.equal((await run("install")).paths.codexSkill, legacy);
    assert.equal(readFileSync(legacy, "utf8"), CODEX_SKILL_TEXT);
    assert.equal(existsSync(path), false);
    mkdirSync(join(codexSkillRoot, "skills", "ask"), { recursive: true });
    writeFileSync(path, "another ask skill");
    await run("uninstall");
    assert.equal(readFileSync(path, "utf8"), "another ask skill");
    assert.equal(readFileSync(s.p.settings, "utf8"), SETTINGS);
    assert.equal(existsSync(legacy), false);
  } finally { s.done(); }
});

test("dockd ask-link --json: shape for the app, exit codes, the HOME of the test only", async () => {
  const s = sandbox();
  try {
    let out = "";
    const io = { stdout: (t: string) => { out += t; }, stderr: () => {}, env: { HOME: s.home }, cwd: s.root, script: "" };
    const code = await askLinkMain(["install", "--json", "--claude-version", "2.1.341", "--port", "47999"], io);
    assert.equal(code, 0);
    const doc = JSON.parse(out);
    assert.deepEqual([doc.schema, doc.command, doc.result, doc.skill, doc.hook, doc.codex], [1, "install", "installed", "installed", "installed", "not-needed"]);
    assert.equal(doc.paths.skill, s.p.skill);
    assert.equal(doc.paths.codexSkill, null);
    // CODEX_HOME names the Codex folder; --codex-dir wins over it.
    const codexHome = join(s.home, "codex-home");
    mkdirSync(codexHome);
    out = "";
    await askLinkMain(["install", "--json", "--claude-version", "2.1.341"], { ...io, env: { ...io.env, CODEX_HOME: codexHome } });
    assert.deepEqual([JSON.parse(out).codex, JSON.parse(out).paths.codexSkill], ["installed", join(codexHome, "skills", "ask", "SKILL.md")]);
    out = "";
    await askLinkMain(["status", "--json", "--codex-dir", join(s.home, "nope")], { ...io, env: { ...io.env, CODEX_HOME: codexHome } });
    assert.equal(JSON.parse(out).codex, "not-needed");
    out = "";
    assert.equal(await askLinkMain(["install", "--json", "--codex-dir", "relative"], io), 2);
    out = "";
    await askLinkMain(["uninstall", "--json"], { ...io, env: { ...io.env, CODEX_HOME: codexHome } });
    assert.equal(existsSync(join(codexHome, "skills", "ask", "SKILL.md")), false);
    await askLinkMain(["install", "--json", "--claude-version", "2.1.341", "--port", "47999"], io);
    out = "";
    assert.equal(await askLinkMain(["status", "--json", "--claude-version", "2.1.341"], io), 0);
    assert.equal(JSON.parse(out).result, "ok");
    out = "";
    assert.equal(await askLinkMain(["install", "--bogus", "--json"], io), 2);
    assert.equal(JSON.parse(out).error.kind, "usage");
    out = "";
    assert.equal(await askLinkMain(["uninstall", "--json"], io), 0);
    assert.equal(JSON.parse(out).result, "uninstalled");
  } finally { s.done(); }
});

test("odinstaluj.sh reads the same skill text from texts.ts (uninstall without the service)", async () => {
  const daemonRoot = process.env.MC_DAEMON_ROOT ?? join(__dirname, "../..");
  const script = readFileSync(join(daemonRoot, "../../../scripts/odinstaluj.sh"), "utf8");
  const m = /^szablon_ask\(\) \{[\s\S]*?^\}$/m.exec(script);
  assert.ok(m, "odinstaluj.sh: no szablon_ask");
  const out = await new Promise<string>((ok, fail) => execFile("/bin/bash", ["-c", `${m![0]}\nszablon_ask`], {
    env: { PATH: "/usr/bin:/bin", TEKSTY_ASK: join(daemonRoot, "src/ask-link/texts.ts") },
  }, (e, stdout) => (e ? fail(e) : ok(stdout))));
  assert.equal(out, SKILL_TEXT);
  const codex = await new Promise<string>((ok, fail) => execFile("/bin/bash", ["-c", `${m![0]}\nszablon_ask CODEX_SKILL_TEXT CODEX_SKILL_MARKER`], {
    env: { PATH: "/usr/bin:/bin", TEKSTY_ASK: join(daemonRoot, "src/ask-link/texts.ts") },
  }, (e, stdout) => (e ? fail(e) : ok(stdout))));
  assert.equal(codex, CODEX_SKILL_TEXT);
});
