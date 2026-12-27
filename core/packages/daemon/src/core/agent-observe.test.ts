/** WP-3.0-OBSERWACJA: agenci workflowów i agenci w tle z zapisów Claude Code. Układ katalogów jak na dysku, treści zmyślone,
 *  HOME tymczasowy; bez prawdziwego ~/.claude. Czas: `T` = teraz, wszystko dzieje się przed nim (data utworzenia pliku nie może
 *  być wcześniejsza niż zapisana, a później też nie). */
import test from "node:test";
import assert from "node:assert/strict";
import { appendFileSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { AgentProbeReader, TAIL_STEPS, type SessionLife } from "./agent-probe";
import { SUBAGENTS_MAX, SubagentReader } from "./subagents";
import { WORKFLOW_AGENTS_MAX, WorkflowReader } from "./workflows";
import { finalizeDockAgents } from "./dock-model";
import { agent, baseFixture, coreFromFixture, NOW, transcript } from "../testing/fixtures";
import { buildAgentDetail, buildSlimState } from "../remote/slim";

const T = Math.floor(Date.now() / 1000) * 1000;
const SEC = 1000, MIN = 60_000;
const CWD = "/Users/x/projects/flow";
const SID = "aaaaaaaa-1111-4222-8333-0000000000f2";
const KEY = "s" + "k-ant-api03-FAKEfakeFAKE0000abcdefghijklmnopqrstuvwxyz0123";

const at = (file: string, ms: number) => utimesSync(file, new Date(ms), new Date(ms));
const jsonl = (lines: unknown[]) => lines.map((l) => (typeof l === "string" ? l : JSON.stringify(l)) + "\n").join("");
const usage = (n: number) => ({ input_tokens: 2, cache_read_input_tokens: n - 62, cache_creation_input_tokens: 60, output_tokens: 40 });
let msg = 0;
/** Odpowiedź z narzędziem; `tokens` = `usage` bez output (tak liczy Claude Code). */
const tool = (name: string, input: object, tokens = 1000, id = `toolu_${++msg}`) => ({ type: "assistant",
  message: { id: `msg_${id}`, model: "claude-opus-5-6", stop_reason: "tool_use", content: [{ type: "tool_use", id, name, input }], usage: usage(tokens) } });
const text = (tokens = 1000, stop = "end_turn") => ({ type: "assistant",
  message: { id: `msg_t${++msg}`, model: "claude-opus-5-6", stop_reason: stop, content: [{ type: "text", text: "All parts are ready." }], usage: usage(tokens) } });
const answer = (id: string, size = 10) => ({ type: "user", message: { role: "user", content: [{ type: "tool_result", tool_use_id: id, content: "x".repeat(size) }] } });
const started = (id: string, phase: string, key = `v2:${id}`) => ({ type: "started", key, agentId: id, label: `${id} label`, phase });
const ended = (id: string, type = "result") => ({ type, key: `v2:${id}`, agentId: id });

function rig(t: { after(fn: () => void): void }) {
  const home = mkdtempSync(join(tmpdir(), "mc-observe-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const sess = join(home, ".claude", "projects", CWD.replace(/[^a-zA-Z0-9]/g, "-"), SID);
  const sub = join(sess, "subagents");
  mkdirSync(sub, { recursive: true });
  mkdirSync(join(sess, "workflows", "scripts"), { recursive: true });
  const clock = { now: T };
  const probes = new AgentProbeReader();
  const opts = { home, now: () => clock.now, probes };
  const wr = new WorkflowReader(opts), sr = new SubagentReader(opts);
  /** Zapis agenta z meta: start i ostatni ruch w ms. */
  const put = (dir: string, id: string, lines: unknown[], start: number, moved: number, meta: object = {}, metaAt = start) => {
    const f = join(dir, `agent-${id}.jsonl`), m = join(dir, `agent-${id}.meta.json`);
    writeFileSync(f, jsonl(lines));
    writeFileSync(m, JSON.stringify({ agentType: "general-purpose", spawnDepth: 1, ...meta }));
    at(f, start); at(f, moved); at(m, start); at(m, metaAt);
    return f;
  };
  return {
    home, sess, sub, clock, probes, wr, sr,
    /** Drugi odczyt po skończonym czytaniu dysku w tle = to, co widać na tablicy chwilę później. */
    async runs(life?: SessionLife | null) { await probes.settled(); wr.runsFor(CWD, SID, life); await probes.settled(); return wr.runsFor(CWD, SID, life); },
    async subs(life?: SessionLife | null) { await sr.settled(); sr.runsFor(CWD, SID, life); await sr.settled(); return sr.runsFor(CWD, SID, life); },
    async look(file: string) { await probes.settled(); return (await probes.load(file))!; },
    bg: (id: string, lines: unknown[], start: number, moved: number, meta: object = {}, metaAt?: number) => put(sub, id, lines, start, moved, meta, metaAt),
    wf(id: string, name: string, phases: string[], journal: unknown[], jAt: number) {
      const dir = join(sub, "workflows", id);
      mkdirSync(dir, { recursive: true });
      const j = join(dir, "journal.jsonl");
      writeFileSync(j, jsonl([{ type: "launched" }, ...journal])); at(j, jAt);
      writeFileSync(join(sess, "workflows", "scripts", `${name}-${id}.js`),
        `export const meta = {\n  name: '${name}',\n  phases: [\n${phases.map((p) => `    { title: '${p}' },\n`).join("")}  ],\n}\n`);
      return { dir, journal: j, agent: (a: string, lines: unknown[], start: number, moved: number) => put(dir, a, lines, start, moved) };
    },
    record(id: string, body: object, ms: number) {
      const f = join(sess, "workflows", `${id}.json`);
      writeFileSync(f, JSON.stringify({ runId: id, timestamp: new Date(ms).toISOString(), ...body })); at(f, ms);
    },
  };
}
const wfAgent = (agentId: string, phaseTitle: string, state: string, startedAt: number, durationMs: number, tokens: number) =>
  ({ type: "workflow_agent", agentId, label: `${agentId} label`, phaseTitle, state, model: "claude-opus-5-6", startedAt, durationMs, lastProgressAt: startedAt + durationMs, tokens });

test("układ ze zrzutu: plan skończony 2/2, budowa biegnie 0/3 w trzech fazach naraz, obok agent w tle", async (t) => {
  const r = rig(t);
  r.wf("wf_plan-1", "demo-plan", ["Plan", "Review"], [started("p1", "Plan"), ended("p1"), started("p2", "Review"), ended("p2")], T - 6 * MIN);
  r.record("wf_plan-1", { status: "completed", workflowName: "demo-plan", startTime: T - 25 * MIN, totalTokens: 583_000,
    workflowProgress: [{ type: "workflow_phase", index: 1, title: "Plan" }, wfAgent("p1", "Plan", "done", T - 25 * MIN, 10 * MIN, 221_000), wfAgent("p2", "Review", "done", T - 15 * MIN, 9 * MIN, 362_000)] }, T - 6 * MIN);
  const b = r.wf("wf_build-1", "demo-build", ["Engine", "App", "Service", "Check"], [started("e1", "Engine"), started("a1", "App"), started("s1", "Service")], T - 96 * SEC);
  b.agent("e1", [tool("Bash", { command: "make all", description: "Build the engine" }, 251_000)], T - 96 * SEC, T - 2 * SEC);
  b.agent("a1", [tool("Edit", { file_path: "/Users/x/projects/flow/Sources/Card.swift", new_string: "let a = 1" }, 263_000)], T - 95 * SEC, T - 3 * SEC);
  b.agent("s1", [tool("Bash", { command: "npm test" }, 263_000)], T - 95 * SEC, T - MIN);
  r.bg("bg1", [tool("Read", { file_path: "/Users/x/notes/plan.md" }, 289_100)], T - 21 * MIN, T - 5 * SEC, { description: "Rename the pages", model: "opus" });

  const [build, plan] = await r.runs();
  assert.deepEqual([build.name, build.state, build.done, build.total], ["demo-build", "running", 0, 3]);
  assert.deepEqual(build.phases.map((p) => p.running), [1, 1, 1, 0], "fazy równoległe");
  assert.equal(build.tokens, 777_000);
  assert.ok(Math.abs(build.startedAt - (T - 96 * SEC)) <= 1000);
  assert.deepEqual(build.agents!.map((a) => [a.id, a.state, a.phase, a.action, a.tokens, a.model]), [
    ["e1", "running", "Engine", "Build the engine", 251_000, "opus 5.6"],
    ["a1", "running", "App", "Card.swift", 263_000, "opus 5.6"],
    ["s1", "running", "Service", "Bash", 263_000, "opus 5.6"],
  ]);
  assert.deepEqual(build.running.map((a) => a.tool), ["Bash Build the engine", "Edit Card.swift", "Bash"], "bez polecenia i treści");
  assert.equal(build.agents![2].movedAt, T - MIN);
  assert.deepEqual([plan.name, plan.state, plan.done, plan.total, plan.tokens, plan.startedAt, plan.endedAt], ["demo-plan", "done", 2, 2, 583_000, T - 25 * MIN, T - 6 * MIN]);
  assert.deepEqual(plan.agents!.map((a) => [a.state, a.tokens, a.endedAt]), [["done", 221_000, T - 15 * MIN], ["done", 362_000, T - 6 * MIN]]);

  assert.deepEqual(await r.subs(), [{ id: "bg1", label: "Rename the pages", type: "general-purpose", state: "running", startedAt: T - 21 * MIN,
    movedAt: T - 5 * SEC, action: "plan.md", tokens: 289_100, model: "opus 5.6" }], "agenci workflowu nie są tu powtórzeni");
});

test("wznowiony agent (ten sam klucz) zastępuje porzucony start; nieudany nie wisi jako pracujący", async (t) => {
  const r = rig(t);
  const w = r.wf("wf_retry-1", "retry", ["Work"], [started("x1", "Work", "k1"), started("x2", "Work", "k2"), started("x3", "Work", "k3"),
    ended("x2"), ended("x3", "failed"), started("x4", "Work", "k1")], T - 10 * SEC);
  for (const id of ["x1", "x2", "x3", "x4"]) w.agent(id, [text(1000)], T - 5 * MIN + Number(id[1]) * SEC, T - 20 * SEC);
  let run = (await r.runs())[0];
  assert.deepEqual([run.done, run.total], [1, 3], "porzucony x1 nie zawyża liczby uruchomionych");
  assert.deepEqual(run.phases, [{ title: "Work", total: 3, done: 1, running: 1 }]);
  assert.deepEqual(run.agents!.map((a) => [a.id, a.state]), [["x4", "running"], ["x3", "failed"], ["x2", "done"]], "pracujący, nieudany, skończony");
  assert.ok(run.agents![1].endedAt && !run.agents![0].endedAt);
  assert.deepEqual(run.running.map((a) => a.label), ["x4 label"]);
  // wszyscy padli i nic nie rusza: przerwany, nie „✓”
  r.wf("wf_retry-1", "retry", ["Work"], [started("x3", "Work"), ended("x3", "failed")], T - 4 * MIN);
  run = (await r.runs())[0];
  assert.deepEqual([run.state, run.done, run.total], ["stopped", 0, 1]);
});

test("przebieg wznowiony pod tym samym id: stary rekord końca nie udaje końca, porzuceni agenci znikają, czas od wznowienia", async (t) => {
  const r = rig(t);
  const first = [started("o1", "Work"), ended("o1"), started("o2", "Work", "k2"), started("o3", "Work"), ended("o3", "failed")];
  const w = r.wf("wf_again-1", "again", ["Work", "Check"], first, T - 40 * MIN);
  for (const id of ["o1", "o2", "o3"]) w.agent(id, [text(5000)], T - 60 * MIN, T - 41 * MIN);
  r.record("wf_again-1", { status: "killed", startTime: T - 60 * MIN, totalTokens: 15_000,
    workflowProgress: [wfAgent("o1", "Work", "done", T - 60 * MIN, MIN, 5000), wfAgent("o2", "Work", "progress", T - 60 * MIN, MIN, 5000), wfAgent("o3", "Work", "error", T - 60 * MIN, MIN, 5000)] }, T - 40 * MIN);
  assert.deepEqual(await r.runs(), [], "zabity 40 minut temu: już niewidoczny");
  // wznowienie: dziennik idzie dalej w tym samym katalogu, rekord poprzedniego końca zostaje na dysku
  r.wf("wf_again-1", "again", ["Work", "Check"], [...first, started("n1", "Work", "k9"), started("n2", "Check")], T - 4 * MIN);
  w.agent("n1", [tool("Bash", { command: "x", description: "Build again" }, 3000)], T - 5 * MIN, T - SEC);
  w.agent("n2", [tool("Bash", { command: "x" }, 4000)], T - 4 * MIN, T - SEC);
  const run = (await r.runs())[0];
  assert.deepEqual([run.state, run.outcome, run.endedAt, run.done, run.total, run.startedAt, run.tokens], ["running", undefined, undefined, 1, 3, T - 5 * MIN, 7000]);
  assert.deepEqual(run.agents!.map((a) => [a.id, a.state, a.tokens]), [["n1", "running", 3000], ["n2", "running", 4000], ["o1", "done", undefined]]);
  assert.deepEqual(run.running.map((a) => a.label), ["n1 label", "n2 label"]);
  // nowy koniec zastępuje rekord
  r.record("wf_again-1", { status: "completed", startTime: T - 5 * MIN, totalTokens: 9000, workflowProgress: [wfAgent("n1", "Work", "done", T - 5 * MIN, MIN, 9000)] }, T);
  assert.deepEqual((await r.runs()).map((x) => [x.state, x.done, x.total, x.tokens]), [["done", 1, 1, 9000]]);
});

test("rozmowa zabita bez rekordu i wznowiona nowym procesem: agenci starego procesu nie wiszą jako pracujący", async (t) => {
  const r = rig(t);
  const w = r.wf("wf_crash-1", "crash", ["Work"], [started("c1", "Work"), ended("c1"), started("c2", "Work", "k2"), started("c3", "Work", "k3")], T - 2 * MIN);
  w.agent("c1", [text(5000)], T - 50 * MIN, T - 45 * MIN);
  w.agent("c2", [tool("Bash", { command: "x" }, 5000)], T - 45 * MIN, T - 20 * MIN);
  w.agent("c3", [tool("Bash", { command: "x" }, 6000)], T - 3 * MIN, T - SEC);
  const run = (await r.runs({ since: T - 10 * MIN }))[0];
  assert.deepEqual([run.state, run.done, run.total, run.startedAt, run.tokens], ["running", 1, 2, T - 3 * MIN, 6000]);
  // nowy proces, w którym nikt przebiegu nie wznowił: przerwany od razu, nie dopiero po 30 minutach
  assert.deepEqual((await r.runs({ since: T + 5 * SEC })).map((x) => x.state), ["stopped"]);
  // ten sam proces od początku: nikt nie znika
  assert.deepEqual([(await r.runs({ since: T - 90 * MIN }))[0].total, (await r.runs())[0].total], [3, 3]);
});

test("rekord: agent bez raportu w zabitym przebiegu = failed; rekord bez listy agentów liczy z dziennika", async (t) => {
  const r = rig(t);
  const w = r.wf("wf_kill-1", "kill", ["Work"], [started("k1", "Work"), ended("k1"), started("k2", "Work")], T - 60 * SEC);
  w.agent("k1", [text(5000)], T - 9 * MIN, T - 5 * MIN);
  w.agent("k2", [tool("Bash", { command: "sleep 9" }, 7000)], T - 8 * MIN, T - 50 * SEC);
  r.record("wf_kill-1", { status: "killed" }, T - 40 * SEC);
  const run = (await r.runs())[0];
  assert.deepEqual([run.state, run.outcome, run.done, run.total, run.tokens], ["stopped", "killed", 1, 2, 12_000]);
  assert.deepEqual(run.agents!.map((a) => [a.id, a.state, a.action]), [["k2", "failed", undefined], ["k1", "done", undefined]]);
  r.record("wf_kill-1", { status: "killed", workflowProgress: [wfAgent("k1", "Work", "done", T - 9 * MIN, MIN, 10), wfAgent("k2", "Work", "progress", T - 8 * MIN, MIN, 20)] }, T - 30 * SEC);
  assert.deepEqual((await r.runs())[0].agents!.map((a) => [a.id, a.state, a.tokens]), [["k2", "failed", 20], ["k1", "done", 10]]);
  for (const junk of [null, 7, "x", [null, 3, { type: "workflow_agent" }, { type: "workflow_agent", agentId: "z", tokens: "many", startedAt: null }]]) {
    r.record("wf_kill-1", { status: "killed", workflowProgress: junk, startTime: "soon", totalTokens: -1 }, T - 20 * SEC + Math.random() * 1000);
    assert.equal((await r.runs())[0].state, "stopped", JSON.stringify(junk));
  }
});

test("długie polecenie: po 30 min ciszy przebieg i agent biegną dalej tylko wtedy, gdy ten sam proces rozmowy czeka na narzędzie", async (t) => {
  const r = rig(t);
  const w = r.wf("wf_long-1", "long", ["Work"], [started("l1", "Work")], T - 50 * MIN);
  const call = tool("Bash", { command: "make release", description: "Build the release" }, 9000, "toolu_long");
  w.agent("l1", [call], T - 50 * MIN, T - 40 * MIN);
  r.bg("b1", [call], T - 50 * MIN, T - 40 * MIN, { description: "Long build" });
  const alive = { since: T - 90 * MIN }, restarted = { since: T - 20 * MIN };
  const run = (await r.runs(alive))[0];
  assert.equal(run.state, "running");
  assert.equal(run.agents![0].movedAt, T - 40 * MIN, "cisza widoczna z movedAt");
  assert.deepEqual((await r.subs(alive)).map((a) => [a.state, a.action]), [["running", "Build the release"]]);
  r.clock.now += 16 * SEC;
  for (const life of [undefined, null, { since: null }, restarted]) {
    assert.deepEqual(await r.runs(life), [], "przerwany, ostatni ruch dawniej niż 30 min");
    assert.deepEqual(await r.subs(life), [], "końca nie znamy: znika, nie udaje skończonego");
  }
  // wynik narzędzia przyszedł: na nic już nie czeka
  r.bg("b1", [call, answer("toolu_long")], T - 50 * MIN, T - 40 * MIN, { description: "Long build" });
  assert.deepEqual(await r.subs(alive), []);
  // wznowiona rozmowa: agent z poprzedniego procesu nie wisi nawet przed 30 minutami
  r.bg("b1", [call], T - 50 * MIN, T - 25 * MIN, { description: "Long build" });
  assert.equal((await r.subs(alive)).length, 1);
  assert.deepEqual(await r.subs(restarted), []);
});

test("agent w tle: koniec z meta, koniec po end_turn i 60 s, skończeni przez 5 minut, dowiązania i zepsute meta pomijane", async (t) => {
  const r = rig(t);
  const list = async () => (await r.subs()).map((a) => [a.id, a.state]);
  r.bg("fin", [tool("Bash", { command: "x" })], T - 9 * MIN, T - 4 * MIN, { description: "Finished one", finished: true }, T - 4 * MIN);
  r.bg("old", [text()], T - 20 * MIN, T - 6 * MIN, { description: "Old one", finished: true }, T - 6 * MIN);
  r.bg("fresh", [text()], T - 3 * MIN, T - 30 * SEC, { description: "Closing its turn" });
  r.bg("quiet", [text()], T - 3 * MIN, T - 70 * SEC, { description: "Closed its turn" });
  r.bg("asked", [text(), { type: "user", message: { role: "user", content: "One more thing" } }], T - 3 * MIN, T - 70 * SEC, { description: "Got a new prompt" });
  r.bg("again", [tool("Bash", { command: "x" })], T - 9 * MIN, T - 10 * SEC, { description: "Resumed", finished: true }, T - 4 * MIN);
  r.bg("api", [{ ...text(), isApiErrorMessage: true }], T - 9 * MIN, T - 2 * MIN, { description: "Hit an error", finished: true }, T - 2 * MIN);
  r.bg("bad", [text()], T - 3 * MIN, T - 10 * SEC, {});
  writeFileSync(join(r.sub, "agent-bad.meta.json"), "{\"agentType\":");
  const src = join(r.home, "elsewhere.jsonl"); writeFileSync(src, jsonl([text()]));
  symlinkSync(src, join(r.sub, "agent-link.jsonl"));
  writeFileSync(join(r.sub, "agent-link.meta.json"), JSON.stringify({ agentType: "general-purpose", description: "Linked" }));
  const ids = await list();
  assert.deepEqual(ids.slice(1, 3).map((x) => x[0]).sort(), ["asked", "fresh"], "end_turn przed 60 s albo z nowym poleceniem to jeszcze nie koniec");
  assert.deepEqual([ids[0], ...ids.slice(3)], [["again", "running"], ["api", "failed"], ["fin", "done"], ["quiet", "done"]]);
  const fin = (await r.subs()).find((a) => a.id === "fin")!;
  // Początek to chwila powstania pliku; na Linuksie `utimes` jej nie cofnie.
  const START = process.platform === "darwin" ? T - 9 * MIN : fin.startedAt;
  assert.deepEqual([fin.startedAt, fin.endedAt, fin.action], [START, T - 4 * MIN, undefined]);
  assert.deepEqual(r.sr.runsFor(CWD, "bbbbbbbb-1111-4222-8333-0000000000f2"), []);
  for (let i = 0; i < 20; i++) r.bg(`many${i}`, [tool("Read", { file_path: "/a/b.md" })], T - 60 * MIN + i * SEC, T - SEC, { description: `Many ${i}` });
  const many = await r.subs();
  assert.equal(many.length, SUBAGENTS_MAX);
  assert.deepEqual([many[0].id, many[1].id], ["many0", "many1"], "w kolejności startu");
});

test("czynność nigdy nie niesie polecenia, treści ani sekretu; jedna linia, najwyżej 60 znaków", async (t) => {
  const r = rig(t);
  const act = async (name: string, input: object) => {
    const f = r.bg("act", [tool(name, input)], T - MIN, T - SEC);
    writeFileSync(f, jsonl([tool(name, input)]));
    const p = (await r.look(f));
    return [p.action, p.tool];
  };
  assert.deepEqual(await act("Bash", { command: `curl -H 'x-api-key: ${KEY}' https://example.com` }), ["Bash", "Bash"]);
  assert.deepEqual(await act("Bash", { command: "x", description: `Call with ${KEY}` }), ["Bash", "Bash"], "sekret w opisie: sama nazwa narzędzia");
  assert.deepEqual(await act("Bash", { command: "x", description: `${"a ".repeat(60)}${KEY}` }), ["Bash", "Bash"], "sekret za miejscem przycięcia");
  assert.deepEqual(await act("Grep", { pattern: "password=" }), ["Grep", "Grep"]);
  assert.deepEqual(await act("WebFetch", { url: "https://example.com/?token=1", prompt: "secret plan" }), ["WebFetch", "WebFetch"]);
  assert.deepEqual(await act("NotebookEdit", { notebook_path: "/a/b/lab.ipynb", new_source: "x" }), ["lab.ipynb", "NotebookEdit lab.ipynb"]);
  assert.deepEqual(await act("Bash", { command: "x", description: "Run\n the\u0007 \u202Etests\t now" }), ["Run the tests now", "Bash Run the tests now"]);
  const long = (await act("Bash", { command: "x", description: "word ".repeat(40) }))[0]!;
  assert.ok(Array.from(long).length <= 60 && long.endsWith("…"), long);
  assert.deepEqual(await act("Bash", "junk" as never), ["Bash", "Bash"]);
});

test("ogon: linia dłuższa niż 48 KB i 256 KB nie daje „starting…”; koniec zapisu bez odpowiedzi nie gubi poprzedniej; najwyżej 2 MB", async (t) => {
  const r = rig(t);
  const call = (id: string) => tool("Bash", { command: "x", description: `Step ${id}` }, 5000, id);
  const f = r.bg("big", [call("t1"), { type: "api-request-blob", data: "x".repeat(60_000) }], T - MIN, T - SEC);
  assert.deepEqual([(await r.look(f)).action, (await r.look(f)).tokens], ["Step t1", 5000], "256 KB");
  assert.equal(r.probes.bytesRead <= TAIL_STEPS[0] + TAIL_STEPS[1], true);
  const before = r.probes.bytesRead;
  await r.look(f);
  assert.equal(r.probes.bytesRead, before, "ten sam plik: bez czytania");
  // plik rośnie bez odpowiedzi agenta: poprzednia obowiązuje, czytany tylko mały ogon
  appendFileSync(f, jsonl([answer("t1", 20_000)]));
  const p = (await r.look(f));
  assert.deepEqual([p.action, p.pending, p.tokens], ["Step t1", false, 5000]);
  assert.ok(r.probes.bytesRead - before <= TAIL_STEPS[0]);
  // niepełna ostatnia linia (właśnie zapisywana) nie przeszkadza, a po dopisaniu wchodzi
  const next = JSON.stringify(call("t2"));
  appendFileSync(f, next.slice(0, 50));
  assert.equal((await r.look(f)).action, "Step t1");
  appendFileSync(f, next.slice(50) + "\n");
  assert.deepEqual([(await r.look(f)).action, (await r.look(f)).pending], ["Step t2", true]);
  // odpowiedź dalej niż 2 MB od końca: nic nie zgadujemy
  const g = r.bg("huge", [call("t3"), "x".repeat(3 * 1024 * 1024)], T - MIN, T - SEC);
  const from = r.probes.bytesRead, h = (await r.look(g));
  assert.deepEqual([h.action, h.tool, h.tokens, h.pending], [null, "", null, false]);
  assert.ok(r.probes.bytesRead - from <= TAIL_STEPS.reduce((a, b) => a + b, 0));
  // agent, który jeszcze nic nie napisał
  const e = r.bg("new", [{ type: "user", message: { role: "user", content: "Do it" } }], T - SEC, T);
  assert.deepEqual([(await r.look(e)).tool, (await r.look(e)).action], ["starting…", null]);
  assert.equal(await r.probes.load(join(r.sub, "agent-none.jsonl")), null);
});

test("odczyt w tle: pierwszy raz bez danych z ogona i bez fałszywego końca; skończony przebieg nie zostaje bez tokenów", async (t) => {
  const r = rig(t);
  const w = r.wf("wf_lag-1", "lag", ["Work"], [started("g1", "Work")], T - 45 * MIN);
  w.agent("g1", [tool("Bash", { command: "x", description: "Build" }, 3000)], T - 45 * MIN, T - 40 * MIN);
  const alive = { since: T - 90 * MIN };
  const first = r.wr.runsFor(CWD, SID, alive)[0];
  assert.deepEqual([first.state, first.total, first.tokens, first.agents![0].action, first.running[0].tool], ["running", 1, undefined, undefined, ""]);
  assert.deepEqual(r.sr.runsFor(CWD, SID, alive), []);
  assert.deepEqual([(await r.runs(alive))[0].tokens, (await r.runs(alive))[0].agents![0].action], [3000, "Build"]);
  // rekord bez listy agentów: wynik zapamiętany dopiero z tokenami
  const q = r.wf("wf_lag-2", "lag2", ["Work"], [started("h1", "Work"), ended("h1")], T - MIN);
  q.agent("h1", [text(2000)], T - 3 * MIN, T - MIN);
  r.record("wf_lag-2", { status: "completed" }, T - MIN);
  assert.equal((await r.runs()).find((x) => x.id === "wf_lag-2")!.tokens, 2000);
});

test("tokeny z ostatniej prawdziwej odpowiedzi; kilka narzędzi jednej odpowiedzi czeka, aż przyjdą wszystkie wyniki", async (t) => {
  const r = rig(t);
  const synthetic = { type: "assistant", isApiErrorMessage: true, message: { id: "m0", model: "<synthetic>", stop_reason: "stop_sequence", content: [{ type: "text", text: "API error" }], usage: { input_tokens: 0, output_tokens: 0 } } };
  const f = r.bg("tok", [tool("Bash", { command: "x" }, 4000), synthetic], T - MIN, T);
  assert.deepEqual([(await r.look(f)).tokens, (await r.look(f)).model, (await r.look(f)).apiError], [4000, "opus 5.6", true]);
  const part = (id: string) => ({ type: "assistant", message: { id: "same", model: "claude-opus-5-6", stop_reason: "tool_use", content: [{ type: "tool_use", id, name: "Read", input: { file_path: `/a/${id}.md` } }], usage: usage(6000) } });
  const g = r.bg("par", [part("u1"), part("u2"), answer("u2")], T - MIN, T);
  assert.deepEqual([(await r.look(g)).pending, (await r.look(g)).action], [true, "u2.md"]);
  appendFileSync(g, jsonl([answer("u1")]));
  assert.equal((await r.look(g)).pending, false);
});

test("przebieg z wieloma agentami: najwyżej 24, pracujący pierwsi, liczby z całości", async (t) => {
  const r = rig(t);
  const ids = Array.from({ length: 40 }, (_, i) => `n${i}`);
  const w = r.wf("wf_many-1", "many", ["Work"], [...ids.map((x) => started(x, "Work")), ...ids.slice(0, 30).map((x) => ended(x))], T - SEC);
  ids.forEach((x, i) => w.agent(x, [text(100 * 1000)], T - 30 * MIN + i * SEC, T - SEC));
  const run = (await r.runs())[0];
  assert.deepEqual([run.done, run.total, run.agents!.length, run.tokens], [30, 40, WORKFLOW_AGENTS_MAX, 4_000_000]);
  assert.deepEqual(run.agents!.slice(0, 11).map((a) => a.id), [...ids.slice(30), "n0"]);
});

test("GET /api/agents: subagents tylko przy wierszu z agentami i raz na agenta; czytnik zna żywy proces; telefon bez nowych treści", async (t) => {
  const tr = transcript({ mtime: NOW - 3000, firstUser: "Plan the release", lastTool: "Agent", turns: 1, lastEvent: "tool" });
  const B = "bbbbbbbb-1111-4222-8333-0000000000f2";
  const sub = { id: "bg1", label: "Hidden label 77", type: "general-purpose", state: "running" as const, startedAt: NOW - MIN, movedAt: NOW, action: "Hidden action 77", tokens: 5 };
  const seen: unknown[] = [];
  const f = baseFixture("subagents", { claude: [agent({ sessionId: SID, pid: 77, status: "busy", state: "working" }), agent({ sessionId: B, pid: 78, status: "busy", state: "working" })],
    transcripts: { [SID]: tr, [B]: tr }, views: [] });
  const { core } = await coreFromFixture(f, { subagents: { runsFor: (_c, s, life) => { seen.push([s, life]); return s === SID ? [{ ...sub }] : []; } } });
  t.after(() => core.stop());
  const rows = core.listAgents();
  const a = rows.find((x) => x.sessionId === SID)!, b = rows.find((x) => x.sessionId === B)!;
  assert.deepEqual(a.subagents, [sub]);
  assert.equal("subagents" in b, false, "brak danych = brak pola");
  assert.deepEqual(seen[0], [SID, { since: null }], "proces żyje, start nieznany (atrapa bez ps)");
  assert.equal(a.group, "working");
  const phone = JSON.stringify([buildSlimState({ body: { now: NOW, agents: rows }, mac: { id: "m", name: "Studio Mac" }, queue: [], deviceId: "d1", inputStatus: () => null }), buildAgentDetail(a, NOW, null, [])]);
  assert.ok(!phone.includes("77\"") && !/Hidden|subagents/.test(phone));
  const twin = finalizeDockAgents([{ ...a, id: "p:0:1", ageMs: 1, subagents: [sub] }, { ...a, ageMs: 2, subagents: [sub] }], NOW);
  assert.deepEqual(twin.map((x) => x.subagents?.length), [1, undefined]);
});

test("wydajność: sześć ciepłych odczytów rozmowy z 60 zapisami po 1 MB mieści się w 20 ms i nie czyta plików", async (t) => {
  const r = rig(t);
  const blob = { type: "api-request-blob", data: "x".repeat(1024 * 1024) };
  const ids = Array.from({ length: 50 }, (_, i) => `w${i}`);
  const w = r.wf("wf_perf-1", "perf", ["Work"], ids.map((x) => started(x, "Work")), T - SEC);
  for (const x of ids) w.agent(x, [blob, tool("Read", { file_path: "/a/b.md" })], T - 5 * MIN, T - SEC);
  for (let i = 0; i < 10; i++) r.bg(`p${i}`, [blob, tool("Read", { file_path: "/a/b.md" })], T - 5 * MIN, T - SEC, { description: `P ${i}` });
  const all = () => { for (let i = 0; i < 6; i++) { r.wr.runsFor(CWD, SID); r.sr.runsFor(CWD, SID); } };
  await r.runs(); await r.subs();
  assert.ok(r.probes.bytesRead <= 60 * TAIL_STEPS[0], "z 60 MB przeczytane same ogony");
  const read = r.probes.bytesRead, times: number[] = [];
  for (let i = 0; i < 15; i++) { const s = performance.now(); all(); times.push(performance.now() - s); await r.sr.settled(); await r.probes.settled(); }
  assert.equal(r.probes.bytesRead, read);
  assert.ok(Math.min(...times) <= 20, `najszybszy przebieg ${Math.min(...times).toFixed(1)} ms`);
});
