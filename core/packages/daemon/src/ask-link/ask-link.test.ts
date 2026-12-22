/** `dockd ask-link uninstall` and the service's start take away the `/ask` command from before 3.0, in a temporary home
 *  only: byte for byte where nothing changed, and never the engine's `/ask`, an edited skill or anyone else's file. */
import test from "node:test";
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { createHash } from "node:crypto";
import { chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { askLinkMain, removeAskLinkAtStart } from "./cli";
import { ASK_STATE_FILE, askLinkPaths, removeAskLink } from "./link";
import { CODEX_SKILL_PREVIOUS, CODEX_SKILL_TEXT, HOOK_EVENT, SKILL_PREVIOUS, SKILL_TEXT } from "./texts";

const SETTINGS = `{\n    "model": "opus",\n    "hooks": {\n        "Stop": [ { "hooks": [ { "type": "command", "command": "say done" } ] } ]\n    }\n}\n`;
const HOOK = { matcher: "Bash", hooks: [{ type: "http", url: "http://127.0.0.1:47999/ask/typed", headers: { "X-MC-Dock": "1", "X-MC-Ask": "1" }, timeout: 5 }] };
const sha = (s: string): string => createHash("sha256").update(s).digest("hex");
const read = (p: string): string => readFileSync(p, "utf8");

function sandbox(t: { after: (fn: () => void) => void }) {
  const root = mkdtempSync(join(tmpdir(), "ask-link-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const home = join(root, "home");
  const claudeDir = join(home, ".claude"), clientDir = join(home, ".modular-context", "dock");
  mkdirSync(claudeDir, { recursive: true });
  mkdirSync(clientDir, { recursive: true });
  const p = { ...askLinkPaths(claudeDir), codex: join(home, ".codex", "skills", "ask", "SKILL.md"), agents: join(home, ".agents", "skills", "ask", "SKILL.md") };
  const put = (path: string, text: string) => { mkdirSync(dirname(path), { recursive: true }); writeFileSync(path, text); };
  /** What 2.14 left: both skills, the hook in settings.json with its backup, and the state file. */
  const installed = (state = true) => {
    put(p.skill, SKILL_TEXT);
    put(p.agents, CODEX_SKILL_TEXT);
    const data = JSON.parse(SETTINGS);
    data.hooks[HOOK_EVENT] = [HOOK];
    const written = `${JSON.stringify(data, null, 2)}\n`;
    writeFileSync(p.settings, written);
    if (!state) return;
    const backup = join(clientDir, "backups", "settings.json");
    put(backup, SETTINGS);
    writeFileSync(join(clientDir, ASK_STATE_FILE), JSON.stringify({ schema: 1, skillSha: sha(SKILL_TEXT), createdSkillDirs: [join(claudeDir, "skills"), dirname(p.skill)],
      settingsCreated: false, settingsBackup: backup, settingsSha: sha(written), createdHooksKey: false, createdEvent: true,
      codexSkillSha: sha(CODEX_SKILL_TEXT), createdCodexDirs: [join(home, ".agents"), join(home, ".agents", "skills"), dirname(p.agents)] }));
  };
  const remove = () => removeAskLink({ claudeDir, clientDir, codexRoots: [join(home, ".codex"), join(home, ".agents")] });
  return { root, home, claudeDir, clientDir, p, put, installed, remove };
}

test("a 2.14 install goes away completely; settings.json comes back byte for byte; twice = nothing to remove", async (t) => {
  const s = sandbox(t);
  s.installed();
  const r = await s.remove();
  assert.deepEqual([r.result, r.warnings], ["uninstalled", []]);
  assert.equal(read(s.p.settings), SETTINGS);
  for (const d of [join(s.claudeDir, "skills"), join(s.home, ".agents"), join(s.clientDir, ASK_STATE_FILE)]) assert.ok(!existsSync(d), d);
  assert.equal((await s.remove()).result, "nothing-to-remove");
});

test("settings.json changed later: only our hook goes, the change and the file's mode stay", async (t) => {
  const s = sandbox(t);
  s.installed();
  const d = JSON.parse(read(s.p.settings));
  d.permissions = { allow: ["Bash(modularos *)"] };
  writeFileSync(s.p.settings, JSON.stringify(d));
  chmodSync(s.p.settings, 0o600);
  const r = await s.remove();
  assert.equal(r.warnings[0]?.code, "settings-changed");
  const after = JSON.parse(read(s.p.settings));
  assert.deepEqual([after.permissions, after.hooks[HOOK_EVENT], after.hooks.Stop.length], [d.permissions, undefined, 1]);
  assert.equal(lstatSync(s.p.settings).mode & 0o777, 0o600);
});

test("without the state file every earlier text of ours is known; folders that may be the person's stay", async (t) => {
  for (const [claude, codex] of [[SKILL_PREVIOUS[0], CODEX_SKILL_PREVIOUS[0]], [SKILL_PREVIOUS[1], CODEX_SKILL_PREVIOUS[1]]]) {
    const s = sandbox(t);
    s.installed(false);
    writeFileSync(s.p.skill, claude);
    s.put(s.p.codex, codex);
    assert.equal((await s.remove()).result, "uninstalled");
    for (const f of [s.p.skill, s.p.codex, s.p.agents]) assert.ok(!existsSync(dirname(f)), f);
    assert.ok(existsSync(join(s.claudeDir, "skills")));
    assert.equal(JSON.parse(read(s.p.settings)).hooks[HOOK_EVENT], undefined);
  }
});

test("the engine's /ask, an edited skill, a link and a broken settings.json stay as they are", async (t) => {
  const s = sandbox(t);
  s.installed();
  const engine = "---\nname: ask\n---\n<!-- modularos-engine -->\nRun `modularos ask send`.\n";
  writeFileSync(s.p.skill, engine);
  const edited = `${CODEX_SKILL_TEXT}My own line.\n`;
  writeFileSync(s.p.agents, edited);
  writeFileSync(s.p.settings, "{ not json");
  const r = await s.remove();
  assert.deepEqual([r.result, r.warnings.map((w) => [w.code, w.path])], ["nothing-to-remove", [["edited", s.p.agents]]]);
  assert.deepEqual([read(s.p.skill), read(s.p.agents), read(s.p.settings)], [engine, edited, "{ not json"]);
  const l = sandbox(t);
  l.installed(false);
  const real = join(l.root, "settings.json");
  writeFileSync(real, read(l.p.settings));
  rmSync(l.p.settings);
  symlinkSync(real, l.p.settings);
  const elsewhere = join(l.root, "SKILL.md");
  writeFileSync(elsewhere, SKILL_TEXT);
  rmSync(l.p.skill);
  symlinkSync(elsewhere, l.p.skill);
  await l.remove();
  assert.ok(read(real).includes("/ask/typed") && read(elsewhere) === SKILL_TEXT);
});

test("CLI: --json, exit codes, CODEX_HOME, and no install or status any more", async (t) => {
  const s = sandbox(t);
  s.installed();
  const codexHome = join(s.home, "codex-home");
  s.put(join(codexHome, "skills", "ask", "SKILL.md"), CODEX_SKILL_TEXT);
  const run = async (...argv: string[]) => {
    let out = "";
    const code = await askLinkMain([...argv, "--json"], { stdout: (x: string) => { out += x; }, stderr: () => {}, env: { HOME: s.home, CODEX_HOME: codexHome }, cwd: s.root, script: "" });
    return { code, doc: JSON.parse(out) };
  };
  for (const argv of [["install"], ["status"], ["refresh"], [], ["uninstall", "--bogus"], ["uninstall", "--codex-dir", "relative"]]) {
    const r = await run(...argv);
    assert.deepEqual([r.code, r.doc.error.kind], [2, "usage"], argv.join(" "));
  }
  assert.ok(existsSync(s.p.skill));
  const r = await run("uninstall");
  assert.deepEqual([r.code, r.doc.schema, r.doc.result, r.doc.paths.skill], [0, 1, "uninstalled", s.p.skill]);
  assert.ok(!existsSync(join(codexHome, "skills", "ask")) && existsSync(s.p.agents), "a custom Codex home stays self-contained");
});

test("the service's start: a sandboxed service never looks, CLAUDE_CONFIG_DIR names the folder, errors never throw", async (t) => {
  const s = sandbox(t);
  s.installed();
  const at = (o: object) => removeAskLinkAtStart({ env: {}, home: s.home, clientDir: s.clientDir, custom: false, ...o });
  assert.equal(await at({ custom: true }), "skipped");
  assert.equal(await at({ clientDir: join(s.root, "no-such-dir", "dock") }), "skipped");
  assert.ok(existsSync(s.p.skill));
  assert.equal(await at({ loginVar: async (n: string) => (n === "CLAUDE_CONFIG_DIR" ? s.claudeDir : null) }), "uninstalled");
  assert.ok(!existsSync(s.p.skill) && !existsSync(s.p.agents));
  assert.equal(await at({}), "nothing-to-remove");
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
