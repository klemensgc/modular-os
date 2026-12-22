/** WP-3.0-OBSERWACJA: styk usługa → aplikacja na prawdziwej odpowiedzi. Bundel usługi rusza jako osobny proces w piaskownicy (HOME i
 *  MC_DOCK_DIR w katalogu tymczasowym, port 47960–47999, atrapa `claude`, bez sieci) i czyta układ plików Claude Code ze zmyśloną treścią:
 *  skończony plan 2/2, biegnąca budowa 0/3 w trzech fazach naraz i agent w tle. Wzorzec `core/fixtures/api-agents-observe.json` to jej
 *  odpowiedź z czasami przesuniętymi do stałej chwili; ten sam plik dekoduje aplikacja (`ObserwacjaStykTests`).
 *  Nowy wzorzec: `MC_WRITE_OBSERVE_FIXTURE=1`. */
import test from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { dirname, join } from "node:path";

const BUNDLE = process.env.MC_DOCKD_BUNDLE, ROOT = process.env.MC_DAEMON_ROOT;
const skip = !BUNDLE || !existsSync(BUNDLE) || !ROOT ? "brak MC_DOCKD_BUNDLE albo MC_DAEMON_ROOT (uruchom przez npm run test)" : false;
const SID = "aaaaaaaa-1111-4222-8333-0000000000f3";
const T0 = Date.UTC(2026, 0, 1);
const SEC = 1000, MIN = 60_000;
const COMMAND = "deploy --password hunter2-fake";
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

function free(port: number): Promise<boolean> {
  return new Promise((resolve) => {
    const s = createServer();
    s.on("error", () => resolve(false));
    s.listen(port, "127.0.0.1", () => s.close(() => resolve(true)));
  });
}
async function sandboxPort(): Promise<number> {
  for (let p = 47999; p >= 47960; p--) if (await free(p)) return p;
  return assert.fail("brak wolnego portu 47960–47999");
}

function writeSession(home: string, cwd: string, T: number): void {
  const put = (file: string, lines: unknown[], start: number, moved: number) => {
    mkdirSync(dirname(file), { recursive: true });
    writeFileSync(file, lines.map((l) => JSON.stringify(l) + "\n").join(""));
    for (const at of [start, moved]) utimesSync(file, new Date(at), new Date(at));
  };
  const tool = (name: string, input: object, tokens: number) => ({ type: "assistant", message: { id: `m${tokens}`, model: "claude-opus-5-6", stop_reason: "tool_use",
    content: [{ type: "tool_use", id: `t${tokens}`, name, input }], usage: { input_tokens: 2, cache_read_input_tokens: tokens - 2, output_tokens: 90 } } });
  const proj = join(home, ".claude", "projects", cwd.replace(/[^a-zA-Z0-9]/g, "-")), sess = join(proj, SID), sub = join(sess, "subagents");
  const agent = (dir: string, id: string, line: unknown, start: number, moved: number, meta: object = {}) => {
    put(join(dir, `agent-${id}.jsonl`), [line], start, moved);
    put(join(dir, `agent-${id}.meta.json`), [{ agentType: "general-purpose", ...meta }], start, start);
  };
  const run = (id: string, name: string, phases: string[], journal: unknown[], at: number) => {
    put(join(sub, "workflows", id, "journal.jsonl"), [{ type: "launched" }, ...journal], at, at);
    mkdirSync(join(sess, "workflows", "scripts"), { recursive: true });
    writeFileSync(join(sess, "workflows", "scripts", `${name}-${id}.js`),
      `export const meta = {\n  name: '${name}',\n  phases: [\n${phases.map((p) => `    { title: '${p}' },\n`).join("")}  ],\n}\n`);
    return join(sub, "workflows", id);
  };
  const started = (id: string, label: string, phase: string) => ({ type: "started", key: `v2:${id}`, agentId: id, label, phase });
  put(join(proj, `${SID}.jsonl`), [
    { type: "user", timestamp: new Date(T - 30 * MIN).toISOString(), sessionId: SID, cwd, message: { role: "user", content: "Prepare the demo release" } },
    { ...tool("Agent", { description: "Rename the pages" }, 5000), timestamp: new Date(T - 5 * SEC).toISOString(), sessionId: SID, cwd },
  ], T - 30 * MIN, T - 5 * SEC);
  run("wf_plan-1", "demo-plan", ["Plan", "Review"], [started("p1", "plan", "Plan"), { type: "result", agentId: "p1" }, started("p2", "review", "Review"), { type: "result", agentId: "p2" }], T - 6 * MIN);
  const done = (agentId: string, phaseTitle: string, startedAt: number, tokens: number) =>
    ({ type: "workflow_agent", agentId, label: phaseTitle.toLowerCase(), phaseTitle, state: "done", model: "claude-opus-5-6", startedAt, durationMs: 9 * MIN, tokens });
  put(join(sess, "workflows", "wf_plan-1.json"), [{ status: "completed", workflowName: "demo-plan", timestamp: new Date(T - 6 * MIN).toISOString(), startTime: T - 25 * MIN,
    totalTokens: 583_000, workflowProgress: [done("p1", "Plan", T - 25 * MIN, 221_000), done("p2", "Review", T - 15 * MIN, 362_000)] }], T - 6 * MIN, T - 6 * MIN);
  const b = run("wf_build-1", "demo-build", ["Engine", "App", "Service", "Check"], [started("e1", "engine", "Engine"), started("a1", "app", "App"), started("s1", "service", "Service")], T - 4 * MIN);
  agent(b, "e1", tool("Bash", { command: COMMAND, description: "Build the engine" }, 251_000), T - 4 * MIN, T);
  agent(b, "a1", tool("Edit", { file_path: join(cwd, "Card.swift"), new_string: COMMAND }, 263_000), T - 4 * MIN, T - 3 * SEC);
  agent(b, "s1", tool("Bash", { command: COMMAND }, 263_100), T - 4 * MIN, T - 2 * SEC);
  // ostatni ruch teraz: „procesem rozmowy” jest ten test, a agent, który ucichł przed startem procesu, jest martwy
  agent(sub, "bg1", tool("Read", { file_path: join(cwd, "plan.md") }, 289_100), T - 21 * MIN, T, { description: "Rename the pages", model: "opus" });
}

/** Ścieżka pola → typy; elementy list razem. */
function shape(v: unknown, path = "", out = new Map<string, Set<string>>()): Map<string, Set<string>> {
  out.set(path, (out.get(path) ?? new Set()).add(v === null ? "null" : Array.isArray(v) ? "array" : typeof v));
  if (Array.isArray(v)) for (const x of v) shape(x, `${path}[]`, out);
  else if (v && typeof v === "object") for (const [k, x] of Object.entries(v)) shape(x, `${path}.${k}`, out);
  return out;
}

test("GET /api/agents prawdziwej usługi: układ ze zrzutu, bez poleceń, zgodny ze wzorcem, który dekoduje aplikacja", { skip, timeout: 60_000 }, async () => {
  const home = realpathSync(mkdtempSync("/private/tmp/mo-obs-"));
  const dock = join(home, "dock"), cwd = join(home, "demo-app"), claude = join(home, "claude");
  mkdirSync(dock, { recursive: true });
  mkdirSync(cwd);
  const T = Date.now();
  writeSession(home, cwd, T);
  const feed = JSON.stringify([{ sessionId: SID, name: "Demo release", kind: "interactive", cwd, pid: process.pid, status: "busy", state: "working", startedAt: T - 30 * MIN }]);
  writeFileSync(claude, `#!/bin/sh\ncase "$1" in\n  --version) echo "2.1.354 (Claude Code)" ;;\n  agents) echo '${feed}' ;;\n  *) exit 1 ;;\nesac\n`);
  chmodSync(claude, 0o755);
  writeFileSync(join(dock, "settings.json"), JSON.stringify({ version: 1, seeded: false, bins: { claude } }), { mode: 0o600 });
  const port = await sandboxPort();
  const child = spawn(process.execPath, [BUNDLE!, "run"], { stdio: ["ignore", "pipe", "pipe"],
    env: { PATH: "/usr/bin:/bin", HOME: home, MC_DOCK_DIR: dock, MC_DOCK_PORT: String(port), MC_DOCK_NOTIFY: "0", MC_DOCK_OFFLINE: "1", LANG: "en_US.UTF-8" } });
  let log = "";
  child.stdout.on("data", (x) => { log += x; });
  child.stderr.on("data", (x) => { log += x; });
  try {
    let text = "", body: any = null;
    for (const end = Date.now() + 30_000; Date.now() < end; await sleep(200)) {
      text = await fetch(`http://127.0.0.1:${port}/api/agents`).then((r) => r.text()).catch(() => "");
      body = text ? JSON.parse(text) : null;
      if (body?.agents?.[0]?.subagents && body.agents[0].workflows?.[0]?.agents?.every((a: any) => a.tokens)) break;
    }
    const row = body?.agents?.find((a: any) => a.sessionId === SID);
    assert.ok(row?.subagents, `brak wiersza z agentami: ${text.slice(0, 4000)}\n${log.slice(-2000)}`);
    assert.deepEqual(row.workflows.map((w: any) => [w.name, w.state, w.done, w.total, w.tokens]), [["demo-build", "running", 0, 3, 777_100], ["demo-plan", "done", 2, 2, 583_000]]);
    assert.deepEqual(row.workflows[0].agents.map((a: any) => a.action), ["Build the engine", "Card.swift", "Bash"]);
    assert.deepEqual(row.subagents.map((a: any) => [a.label, a.type, a.state, a.action, a.tokens]), [["Rename the pages", "general-purpose", "running", "plan.md", 289_100]]);
    assert.ok(!/hunter2|deploy --/.test(text), "polecenie nie wychodzi w żadnym polu odpowiedzi");

    // czasy w odległości od `now` jak w żywej odpowiedzi, bez ścieżek i numerów tego przebiegu
    const shift = body.now - T0;
    const fixed = (v: any): any => Array.isArray(v) ? v.map(fixed) : v && typeof v === "object" ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, k === "pid" ? 4242 : fixed(x)]))
      : typeof v === "number" && v > 1e12 ? v - shift : typeof v === "string" ? v.split(home).join("/HOME") : v;
    const live = fixed({ now: body.now, agents: [row], mine: body.mine, follow: body.follow, workflowEnds: body.workflowEnds });
    const file = join(ROOT!, "src/core/fixtures/api-agents-observe.json");
    if (process.env.MC_WRITE_OBSERVE_FIXTURE === "1") writeFileSync(file, JSON.stringify(live, null, 1) + "\n");
    const fixture = JSON.parse(readFileSync(file, "utf8"));
    for (const key of ["workflows", "subagents"]) {
      assert.deepEqual(shape(fixture.agents[0][key]), shape(live.agents[0][key]), `${key}: kształt inny niż we wzorcu`);
    }
    assert.ok(!/\/Users\/|\/private\//.test(JSON.stringify(fixture)));
  } finally {
    const gone = new Promise((r) => child.once("exit", r));
    child.kill("SIGTERM");
    await Promise.race([gone, sleep(5000)]);
    if (child.exitCode === null) child.kill("SIGKILL");
    rmSync(home, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
  }
});
