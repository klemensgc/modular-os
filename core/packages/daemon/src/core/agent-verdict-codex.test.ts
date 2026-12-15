/** Współbieżne wątki Codexa. Atrapy ps, środowiska i lsof. Żadnego odczytu procesów użytkownika. */
import assert from "node:assert/strict";
import { test, type TestContext } from "node:test";
import { ProcTable } from "../proc-table";
import { SessionStore } from "../session-store";
import { baseFixture, coreFromFixture, NOW } from "../testing/fixtures";
import { AgentTurns, agentVerdict, gatherCallerFacts, HookPids, promptFromSessionHook, type GatherDeps } from "./agent-verdict";
import { ControlBridge } from "./control-bridge";
import { HookIntake } from "./hook-intake";
import { identifyPeer } from "./peer-guard";

const A = "019a3333-1111-7222-8333-000000000001";
const B = "019a3333-1111-7222-8333-000000000002";
const C = "019a3333-1111-7222-8333-000000000003";
const pkg = "/Applications/modularOS.app";
const cli = pkg + "/Contents/Helpers/node " + pkg + "/Contents/Resources/daemon/modularos.cjs ask Sam";
const launcher = "/bin/sh /mock/dock-hook.sh --observe --agent codex --port 47960";
const shim = pkg + "/Contents/Helpers/node " + pkg + "/Contents/Resources/daemon/dock-hook.cjs --observe --agent codex --port 47960";
const shell = "/bin/zsh -lc modularos ask Sam";

const desktopBin = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex";
async function setup(t: TestContext, cmd = desktopBin + " app-server --analytics-default-enabled", elapsed = "01:00") {
  const table = new ProcTable({ now: () => NOW, run: async () => [
    "1 0 ?? Ss 30:00 /sbin/launchd",
    "501 1 ?? S " + elapsed + " " + cmd,
    "502 501 ?? S 00:01 " + shell,
    "503 502 ?? S 00:01 " + cli,
    "504 501 ?? S 00:01 " + cli,
    "505 501 ?? S 00:01 " + launcher,
    "506 505 ?? S 00:01 " + shim,
    "507 501 ?? S 00:01 /bin/zsh -lc CODEX_THREAD_ID=" + B + " modularos ask Sam",
    "508 507 ?? S 00:01 " + cli,
    "509 502 ?? S 00:01 curl",
  ].join("\n") });
  await table.refresh();
  const hooks = new HookPids();
  const turns = new AgentTurns(() => NOW);
  const sessions = new SessionStore({ now: () => NOW });
  const intake = new HookIntake(new ControlBridge(), sessions, () => NOW, { hookPids: hooks });
  const note = (sid: string, age: number, event = "SessionStart", extra = {}) => intake.observe(JSON.stringify({
    session_id: sid, hook_event_name: event, source: "startup", mc_agent: "codex", mc_pid: 506, mc_ppid: 501, cwd: "/mock", ...extra,
  }), { mcTerminalId: null, termSessionId: null, termProgram: null }, false, NOW - age);
  const { core, registry } = await coreFromFixture(baseFixture("codex-agents"), {
    procTable: table, hookPids: hooks, sessions,
  });
  t.after(() => { intake.close(); core.stop(); registry.stop(); });
  const peer = (pid: number) => identifyPeer({ remotePort: 50_000, localPort: 47_960 }, {
    lsof: async () => ({ code: 0, stdout: "p" + pid + "\nn127.0.0.1:50000->127.0.0.1:47960\n" }),
    procTable: table, envOf: async () => null, selfPid: 4242,
  });
  const reads: number[] = [];
  const ctx = { value: "CODEX_THREAD_ID=" + A, hideSystem: false };
  const deps: GatherDeps = {
    tree: { spawned: async () => false }, turns, switchOn: () => true,
    sessionForPid: pid => core.agentSessionsForPid(pid), realpath: async s => s, ownPackage: async () => pkg,
    procs: () => table, codexHooks: hooks,
    codexEnvOf: async pid => {
      reads.push(pid);
      const p = table.get(pid)!;
      if (ctx.hideSystem && p.exe.startsWith("/bin/")) return p.args + "\n";
      return p.args + " HOME=/mock " + ctx.value + "\n";
    },
  };
  const facts = async (pid = 503) => gatherCallerFacts("log", await peer(pid), deps);
  return { peer, hooks, note, core, ctx, facts, reads, turns, deps, sessions };
}

test("app-server: opóźniony SessionStart A nie kończy jej tury ani nie czyni B jedynym aktywnym wątkiem", async t => {
  const r = await setup(t);
  r.ctx.hideSystem = true;
  r.ctx.value = "CODEX_THREAD_ID=" + B;
  r.note(A, 1_000, "UserPromptSubmit");
  r.note(B, 900);
  r.note(B, 800, "UserPromptSubmit");
  r.note(A, 700, "SessionStart", { model: "fixture-model", transcript_path: "/mock/rollout.jsonl" });
  const rec = r.sessions.state.sessions[A];
  assert.equal(rec.phase, "working");
  assert.equal(rec.turnStartedAt, NOW - 1_000);
  assert.equal(rec.model, "fixture-model");
  assert.equal(rec.transcriptPath, "/mock/rollout.jsonl");
  assert.equal(agentVerdict(await r.facts()), "unknown-caller");
  r.note(A, 500, "Stop");
  assert.equal((await r.facts()).sid, B);
});

test("app-server: spóźniony start zachowuje zgodę w toku, inny PID rozpoczyna nową sesję", async t => {
  const r = await setup(t);
  r.note(A, 1_000, "UserPromptSubmit");
  r.sessions.dispatch({ kind: "decision.requested", sid: A, agent: "codex", at: NOW - 900, requestId: "approval", toolName: "shell" });
  r.note(A, 700, "SessionStart");
  assert.deepEqual(r.sessions.state.sessions[A].pending, ["approval"]);
  assert.equal(r.sessions.state.sessions[A].phase, "blocked");
  r.note(A, 500, "SessionStart", { mc_ppid: 599, lateCodexStart: true });
  assert.deepEqual(r.sessions.state.sessions[A].pending, []);
  assert.equal(r.sessions.state.sessions[A].phase, "idle");
});

test("app-server: dwie sesje pod jednym PID, spóźniony hook, ponowne użycie PID i wznowienie po SessionEnd", async t => {
  const r = await setup(t);
  r.note(C, 120_000); // poprzedni proces o tym PID
  r.note(B, 500);
  r.note(A, 1_000);
  assert.equal(r.hooks.sidOf(501), null);
  assert.deepEqual(r.core.agentSessionsForPid(501), [B, A]);
  const a = await r.facts();
  assert.deepEqual([agentVerdict(a), a.sid, a.sids], [null, A, [A, B]]);
  assert.deepEqual(r.reads, [502], "tylko powłoka bezpośrednio pod Codexem");
  r.ctx.value = "CODEX_THREAD_ID=" + B;
  assert.equal((await r.facts()).sid, B);
  r.note(B, 200, "SessionEnd");
  r.note(B, 300);
  assert.deepEqual(r.core.agentSessionsForPid(501), [A]);
  assert.equal(agentVerdict(await r.facts()), "unknown-caller", "nie wolno użyć jedynego pozostałego wątku");
  r.note(B, 100);
  assert.equal((await r.facts()).sid, B);
  r.turns.markInput(A);
  assert.equal(agentVerdict(await r.facts()), "foreign-turn", "R5 wciąż sprawdza każdą sesję");
});

test("app-server: bez korelacji z hookiem tej instancji nie wystarczy środowisko, argv ani lista sesji", async t => {
  const r = await setup(t);
  r.deps.sessionForPid = () => [A, B];
  assert.equal(agentVerdict(await r.facts()), "unknown-caller");
  assert.deepEqual(r.reads, []);
  r.note(A, 1000);
  r.note(B, 500);
  for (const value of ["", "OTHER=CODEX_THREAD_ID=" + A, "CODEX_THREAD_ID=" + A + " CODEX_THREAD_ID=" + B,
    "CODEX_THREAD_ID=" + C, "CODEX_THREAD_ID=" + A + "-extra"]) {
    r.ctx.value = value;
    const f = await r.facts();
    assert.deepEqual([f.sid, agentVerdict(f)], [null, "unknown-caller"]);
  }
  r.ctx.value = "";
  assert.equal(agentVerdict(await r.facts(508)), "unknown-caller", "przypisanie w tekście polecenia");
  r.ctx.value = "CODEX_THREAD_ID=" + A;
  const before = r.reads.length;
  assert.equal(agentVerdict(await r.facts(504)), "unknown-caller", "brak powłoki po exec");
  assert.notEqual(agentVerdict(await r.facts(509)), null, "curl");
  r.deps.tree = { spawned: async () => true };
  assert.equal(agentVerdict(await r.facts()), "service-spawned");
  assert.equal(r.reads.length, before, "bez odczytu środowiska nieuprawnionego procesu");
  r.deps.tree = { spawned: async () => false };
  r.deps.codexEnvOf = async () => { throw new Error("no ps"); };
  assert.equal(agentVerdict(await r.facts()), "unknown-caller");
  r.deps.codexEnvOf = async () => { r.note(A, 10, "SessionEnd"); return shell + " CODEX_THREAD_ID=" + A; };
  assert.equal(agentVerdict(await r.facts()), "unknown-caller", "koniec wątku podczas odczytu");
});

test("app-server: prawidłowy launcher nie poręcza promptu innego wątku", async t => {
  const r = await setup(t);
  r.note(A, 1_000);
  r.note(B, 500);
  const deps = { ...r.deps, turns: r.turns };
  assert.equal(await promptFromSessionHook(await r.peer(506), B, deps), false);
  assert.equal(await promptFromSessionHook(await r.peer(506), A, deps), true);
  r.ctx.value = "";
  assert.equal(await promptFromSessionHook(await r.peer(506), A, deps), false);
});

test("macOS ukrywa środowisko powłoki: Node tego pakietu potwierdza tylko jeden świeży prompt z PID Codexa", async t => {
  for (const cmd of [desktopBin, desktopBin + " -c forced_login_method=chatgpt app-server"]) {
    const r = await setup(t, cmd);
    r.ctx.hideSystem = true;
    r.note(A, 5_000);
    assert.equal(agentVerdict(await r.facts()), "unknown-caller", "sam SessionStart nie wystarcza");
    r.note(A, 4_000, "UserPromptSubmit");
    for (const pid of [503, 504]) {
      const f = await r.facts(pid);
      assert.deepEqual([f.sid, agentVerdict(f)], [A, null], "z powłoką i po exec");
    }
    assert.equal(agentVerdict(await r.facts(508)), "unknown-caller", "nadpisanie środowiska w poleceniu");
    const deps = { ...r.deps, turns: r.turns };
    assert.equal(await promptFromSessionHook(await r.peer(506), A, deps), false, "ten wariant nie zdejmuje R5");
    r.ctx.value = "CODEX_THREAD_ID=" + B;
    assert.equal(agentVerdict(await r.facts()), "unknown-caller");
    r.note(B, 3_000, "UserPromptSubmit");
    assert.equal(agentVerdict(await r.facts()), "unknown-caller", "dwie aktywne tury");
    r.note(A, 2_000, "Stop");
    assert.equal((await r.facts()).sid, B);
    r.note(B, 1_000, "Interrupt");
    assert.equal(agentVerdict(await r.facts()), "unknown-caller");
  }
});

test("macOS bez środowiska powłoki: stary prompt oraz zakończenie tury podczas odczytu nie poręczają klienta", async t => {
  const r = await setup(t, desktopBin, "30:00");
  r.ctx.hideSystem = true;
  r.note(A, 16 * 60_000, "UserPromptSubmit");
  assert.equal(agentVerdict(await r.facts()), "unknown-caller");
  r.note(A, 1_000, "UserPromptSubmit");
  r.deps.codexEnvOf = async pid => {
    if (pid === 502) return shell;
    r.note(A, 0, "Stop");
    return cli + " CODEX_THREAD_ID=" + A;
  };
  assert.equal(agentVerdict(await r.facts()), "unknown-caller");
});

test("Codex CLI z jednym SID nie wymaga środowiska procesu i zachowuje R5", async t => {
  const r = await setup(t, "codex");
  r.ctx.value = "";
  r.note(A, 500);
  const f = await r.facts(504);
  assert.deepEqual([f.sid, agentVerdict(f)], [A, null]);
  r.turns.markInput(A);
  assert.equal(agentVerdict(await r.facts()), "foreign-turn");
  assert.deepEqual(r.reads, []);
});
