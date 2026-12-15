/** Wątki Desktop i CLI bez hooka startowego. Prawdziwy monitor, reduktor, tablica i skok z atrapą otwierania.
 *  Dane syntetyczne, bez uruchamiania Codexa, serwera i modelu. */
import { test, type TestContext } from "node:test";
import assert from "node:assert/strict";
import { appendFile, mkdir, mkdtemp, rm, symlink, utimes, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { CodexSessionMonitor } from "./codex-session-monitor";
import { codexGroups } from "./hooks/table";
import { SessionStore } from "./session-store";
import { snapshotForStorage } from "./state";
import { baseFixture, coreFromFixture, NOW } from "./testing/fixtures";
import { rmTempWhenQuiet } from "./testing/rm-temp";

const PORT = 47972;
const sid = (n: number) => "019a0000-1111-7222-8333-" + String(n).padStart(12, "0");
const iso = (at: number) => new Date(at).toISOString();
const line = (at: number, type: string, payload: object) => JSON.stringify({ timestamp: iso(at), type, payload }) + "\n";
const turn = (at: number, type: string, turn_id = "one") => line(at, "event_msg", { type, turn_id });

async function rig(t: TestContext) {
  const dir = await mkdtemp(join(tmpdir(), "mc-observed-"));
  const sessions = new SessionStore();
  let now = NOW;
  const monitor = new CodexSessionMonitor({ sessions, codexDir: dir, discoveryPort: PORT, now: () => now });
  t.after(async () => { monitor.stop(); await rmTempWhenQuiet(dir); });
  const hooks = join(dir, "hooks.json");
  const connect = (port = PORT) => writeFile(hooks, JSON.stringify({
    hooks: Object.fromEntries(codexGroups(port, "/mock/dock-hook.sh").map(([event, group]) => [event, [group]])),
  }));
  const poll = async () => { now += 5_000; await monitor.pollOnce(); };
  const path = (id: string, created = NOW) => {
    const day = iso(created).slice(0, 10);
    return join(dir, "sessions", ...day.split("-"), "rollout-" + day + "T12-42-10-" + id + ".jsonl");
  };
  const thread = async (id: string, source: unknown, body: string, meta: object = {}, created = NOW - 120_000) => {
    const file = path(id, created);
    await mkdir(join(file, ".."), { recursive: true });
    await writeFile(file, line(created, "session_meta", {
      id, source, thread_source: "user", creator_user_id: "private-account-marker", cwd: "/tmp/private-path-marker", ...meta,
    }) + body);
    await utimes(file, NOW / 1000, NOW / 1000);
    return file;
  };
  return { dir, monitor, sessions, hooks, connect, poll, path, thread };
}

test("Odkrywanie wymaga Connect na porcie demona. Undo usuwa tylko wpisy bez hooków", async t => {
  const r = await rig(t);
  const started = turn(NOW - 90_000, "task_started");
  await r.thread(sid(1), "appServer", started + line(NOW - 70_000, "turn_context", {
    approvals_reviewer: "auto_review", approval_policy: "never", model: "test-model",
  }));
  await r.thread(sid(2), "cli", started + turn(NOW - 60_000, "task_complete"));
  await r.thread(sid(3), { subAgent: { thread_spawn: { depth: 1, parent_thread_id: sid(1) } } }, started);
  await r.thread(sid(4), "exec", started);
  await r.thread(sid(5), "app_server", turn(NOW - 12 * 3600_000, "task_started"), {}, NOW - 13 * 3600_000);
  await r.thread(sid(6), "appServer", started, { id: sid(1) });
  await r.thread(sid(7), "appServer", started, { thread_source: "automation" });
  await r.thread(sid(8), "appServer", turn(NOW - 60_000, "task_started").trimEnd());
  await symlink(r.path(sid(1)), r.path(sid(9)));
  await r.poll();
  assert.deepEqual(r.sessions.state.sessions, {});
  await r.connect(PORT + 1);
  await r.poll();
  assert.deepEqual(r.sessions.state.sessions, {});
  await r.connect();
  await r.poll();
  assert.deepEqual(Object.keys(r.sessions.state.sessions).sort(), [sid(1), sid(2)]);
  const desktop = r.sessions.state.sessions[sid(1)];
  assert.equal(desktop.lastHookAt, null);
  assert.equal(desktop.phase, "working");
  assert.equal(desktop.cwd, null);
  assert.equal(desktop.pid, null);
  assert.equal(desktop.model, "test-model");
  assert.notEqual(desktop.codexReviewer, "auto");
  assert.notEqual(desktop.permissionMode, "bypassPermissions");
  r.sessions.dispatch({ kind: "proc.sync", at: NOW, sessions: [{ sid: sid(1), pid: 103, tty: "/dev/ttys104" }] });
  assert.equal(r.sessions.state.sessions[sid(1)].pid, null);
  assert.equal(r.monitor.turnState(sid(2)), null, "sam zapis rozmowy nie odblokuje wysyłki do terminala");
  assert.equal(r.sessions.state.sessions[sid(2)].lastStop?.at, NOW - 60_000);
  assert.equal(r.monitor.source(sid(2)), "cli");
  assert.equal(r.monitor.source(sid(1)), "desktop");
  assert.deepEqual(JSON.parse(snapshotForStorage(r.sessions.state)).sessions, []);
  assert.doesNotMatch(JSON.stringify(r.sessions.state), /private-account-marker|private-path-marker/);
  r.sessions.dispatch({ kind: "prompt", sid: sid(1), agent: "codex", at: NOW + 16_000, cwd: "/mock" });
  await rm(r.hooks);
  await r.poll();
  assert.deepEqual(Object.keys(r.sessions.state.sessions), [sid(1)]);
  assert.equal(r.sessions.state.sessions[sid(1)].lastHookAt, NOW + 16_000);
  assert.equal(r.sessions.state.sessions[sid(1)].cwd, "/mock");
  assert.equal(r.sessions.state.sessions[sid(1)].codexReviewer, "auto");
  assert.equal(r.monitor.rollout(sid(2)), null);
});

test("Tablica widzi równoległy Desktop oraz CLI, bez podagenta, powielania wątku, akcji i automatycznego odczytu rozmowy", async t => {
  const r = await rig(t);
  await r.connect();
  const started = turn(NOW - 80_000, "task_started");
  const question = line(NOW - 70_000, "response_item", { type: "function_call", namespace: "message_user", name: "request_user_input",
    call_id: "one", arguments: JSON.stringify({ questions: [{ question: "private-question-marker" }] }) });
  await r.thread(sid(1), "vscode", started + question, { originator: "Codex Desktop" });
  await r.thread(sid(2), "cli", started + turn(NOW - 60_000, "task_complete"));
  const child = await r.thread(sid(3), { subagent: { thread_spawn: { parent_thread_id: sid(1) } } }, started);
  r.sessions.dispatch({ kind: "session.start", sid: sid(3), at: NOW - 100_000, agent: "codex", cwd: null, source: "startup", transcriptPath: child });
  await writeFile(join(r.dir, "session_index.jsonl"), [
    { id: sid(1), thread_name: "New name", updated_at: iso(NOW - 1000) },
    { id: sid(1), thread_name: "Delayed old name", updated_at: iso(NOW - 60_000) },
    { id: sid(2), thread_name: "Project tests" },
  ].map(x => JSON.stringify(x)).join("\n") + "\n");
  const opened: string[] = [];
  const { core, registry, judge } = await coreFromFixture(baseFixture("codex-observed"), {
    sessions: r.sessions, port: PORT, codexDir: r.dir,
    openUrl: async url => { opened.push(url); return true; }, openBundle: async () => false,
  });
  t.after(() => { core.stop(); registry.stop(); });
  const until = Date.now() + 5000;
  while (Date.now() < until && !r.sessions.state.sessions[sid(2)]?.lastStop) await new Promise(resolve => setTimeout(resolve, 10));
  const rows = core.listAgents().filter(a => a.provider === "codex");
  assert.deepEqual(rows.map(a => a.sessionId).sort(), [sid(1), sid(2)]);
  const desktop = rows.find(a => a.sessionId === sid(1))!;
  const cli = rows.find(a => a.sessionId === sid(2))!;
  assert.equal(desktop.client, "codex-app");
  assert.equal(desktop.name, "New name");
  assert.equal(desktop.group, "needs");
  assert.equal(desktop.detail.text, "answer in Codex");
  assert.equal(cli.client, "terminal");
  assert.equal(cli.group, "done");
  assert.equal(cli.canPrompt, false);
  assert.doesNotMatch(JSON.stringify(rows), /private-.*-marker/);
  assert.equal(((await core.agentCard(cli.id, "refresh")).body.card as any).state, "codex");
  assert.equal(judge.wants.length, 0);
  assert.equal(await core.focusAgent(desktop.id), "opened");
  assert.equal(await core.focusAgent(cli.id), "gone");
  assert.deepEqual(opened, ["codex://threads/" + sid(1)]);
});

test("Duży wynik nie usuwa aktywnej karty, a podagenci nie zajmują na stałe całego budżetu odczytu", async t => {
  const r = await rig(t);
  await r.connect();
  const started = turn(NOW - 1_000, "task_started");
  const file = await r.thread(sid(1), "appServer", started);
  for (let i = 2; i <= 28; i++) await r.thread(sid(i), { subAgent: { thread_spawn: { parent_thread_id: sid(1) } } }, started);
  await r.poll();
  await r.poll();
  assert.deepEqual(Object.keys(r.sessions.state.sessions), [sid(1)]);
  await appendFile(file, line(NOW + 11_000, "response_item", { type: "function_call_output", output: "x".repeat(200_000) }));
  await utimes(file, NOW / 1000, NOW / 1000);
  await r.poll();
  assert.equal(r.sessions.state.sessions[sid(1)].phase, "working");
  await appendFile(file, turn(NOW + 16_000, "task_complete"));
  await utimes(file, NOW / 1000, NOW / 1000);
  await r.poll();
  assert.equal(r.sessions.state.sessions[sid(1)].lastStop?.at, NOW + 16_000);
});

test("Wznowienie przez UUIDv7 znajduje plik sprzed kilku dni bez przeglądania archiwum", async t => {
  const r = await rig(t);
  const created = NOW - 4 * 86_400_000;
  const hex = created.toString(16).padStart(12, "0");
  const id = hex.slice(0, 8) + "-" + hex.slice(8) + "-7222-8333-000000000001";
  const file = await r.thread(id, "cli", turn(NOW - 500, "task_started"), {}, created);
  r.sessions.dispatch({ kind: "session.start", at: NOW - 1000, sid: id, agent: "codex", cwd: null, source: "resume" });
  await r.poll();
  assert.ok(r.monitor.rollout(id)?.path.endsWith(file.slice(file.indexOf("/sessions/"))));
  assert.equal(r.sessions.state.sessions[id].phase, "working");
});
