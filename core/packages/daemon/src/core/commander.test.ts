import test from "node:test";
import assert from "node:assert/strict";
import { Commander, CommanderError, commanderSchema, parseCommanderSpawn, type CommanderPlannerInput, type CommanderProjectSource } from "./commander";
import { commanderSystemPrompt } from "./commander-prompt";
import type { DockAgent } from "./dock-server";
import { existsSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { LEARNED_END, LEARNED_START, SEND_MAX_BYTES, TEMPLATE_INSTRUCTION, superagentFilePath } from "./superagent-file";

function agent(id = "p:0:1", sid = "session-one", ready = true): DockAgent {
  return { id, sessionId: sid, canPrompt: ready, name: `Agent ${id}`, group: "idle", kind: "interactive", detail: { kind: "done", text: "Ready" },
    glyphSvg: "", meta: "", certainty: null, ageMs: 0, elapsedMs: null, inPlugin: true, active: false, workflows: [], where: "Obsidian", verdict: null, judging: false, empty: false, nudge: null, lastNudge: null };
}
function fixture(extra: Partial<ConstructorParameters<typeof Commander>[0]> = {}) {
  const agents = [agent(), agent("p:0:2", "session-two")];
  const sent: { id: string; sid: string; prompt: string }[] = [];
  const commander = new Commander({ bin: null, listAgents: () => agents, deliver: async (id, sid, prompt) => { sent.push({ id, sid, prompt }); return { ok: true, message: "sent" }; }, ...extra });
  return { commander, agents, sent };
}
const errorStatus = (status: number) => (error: unknown) => error instanceof CommanderError && error.status === status;

test("direct mode produces an explicit reviewed plan, never sends during planning, and consumes it once", async () => {
  const { commander, sent } = fixture();
  const plan = await commander.plan({ message: "Sprawdź aktualne testy", mode: "direct", agentIds: ["p:0:1"] });
  assert.equal(plan.source, "direct");
  assert.match(plan.reply, /bez odpowiedzi modelu/);
  assert.equal(plan.deliveries[0].prompt, "Sprawdź aktualne testy");
  assert.deepEqual(sent, []);
  const results = await commander.send({ planId: plan.id });
  assert.equal(results.ok, true);
  assert.equal(sent.length, 1);
  await assert.rejects(commander.send({ planId: plan.id }), errorStatus(409));
  commander.close();
});

test("planner input carries the supervisor's report sentence capped at 120 chars and omits it when absent", async () => {
  let seen: CommanderPlannerInput | null = null;
  const { commander, agents } = fixture({ planner: async (input) => { seen = input; return { reply: "ok", deliveries: [] }; } });
  agents[0].report = { topic: "Testy", now: "  " + "n".repeat(200) + "  ", question: "" };
  agents[1].report = null;
  await commander.plan({ message: "Co się dzieje?" });
  // Przypisanie w domknięciu — TS nie widzi zawężenia, stąd jawny odczyt.
  const input = seen as CommanderPlannerInput | null;
  assert.ok(input);
  assert.equal(input.agents[0].report, "n".repeat(120));
  assert.equal("report" in input.agents[1], false);
  assert.equal(input.agents[0].detail, "Ready");
  commander.close();
});

test("model absence is a visible error and never silently falls back to direct", async () => {
  const { commander, sent } = fixture();
  await assert.rejects(commander.plan({ message: "Sprawdź testy" }), errorStatus(503));
  await assert.rejects(commander.plan({ message: "Sprawdź testy", mode: "direct" }), errorStatus(400));
  assert.deepEqual(sent, []);
});

test("planner failure reports a visible failure without leaking output or caching a success", async () => {
  const { commander, sent } = fixture({ planner: async () => { throw new Error("private CLI output"); } });
  await assert.rejects(commander.plan({ message: "Sprawdź testy" }), (error: unknown) => error instanceof CommanderError && error.status === 503 && !error.message.includes("private"));
  assert.deepEqual(sent, []);
});

test("model only selects known, selected IDs and cannot spoof names or inject control commands", async () => {
  for (const delivery of [
    { agentId: "p:0:99", prompt: "Zrób test" },
    { agentId: "p:0:2", prompt: "Zrób test" },
    { agentId: "p:0:1", prompt: "!rm file" },
    { agentId: "p:0:1", prompt: "tekst\u001b[201~" },
    { agentId: "p:0:1", prompt: "x".repeat(4001) },
  ]) {
    const { commander, sent } = fixture({ planner: async () => ({ reply: "Propozycja", deliveries: [delivery] }) });
    await assert.rejects(commander.plan({ message: "Sprawdź testy", agentIds: ["p:0:1"] }), errorStatus(502));
    assert.deepEqual(sent, []);
  }
  const { commander } = fixture({ planner: async () => ({ reply: "Propozycja", deliveries: [{ agentId: "p:0:1", agentName: "Spoofed", prompt: "Sprawdź testy" }] }) });
  assert.equal((await commander.plan({ message: "Sprawdź testy" })).deliveries[0].agentName, "Agent p:0:1");
});

test("a session replacement, busy terminal or pending hook fails visibly at send time", async () => {
  for (const change of ["session", "busy", "hook"] as const) {
    const { commander, agents, sent } = fixture();
    const plan = await commander.plan({ message: "Sprawdź testy", mode: "direct", agentIds: ["p:0:1"] });
    if (change === "session") agents[0].sessionId = "different-session";
    if (change === "busy") agents[0].canPrompt = false;
    if (change === "hook") agents[0].request = { id: "hook", type: "permission", via: "hook", tool: "Bash", summary: "decision" };
    const result = await commander.send({ planId: plan.id });
    assert.equal(result.ok, false, change);
    assert.equal(result.results[0].ok, false);
    assert.deepEqual(sent, []);
  }
});

test("plans expire, returned plan mutation cannot alter stored prompts, and concurrent sends cannot replay", async () => {
  let now = 1000;
  const { commander, sent } = fixture({ now: () => now });
  const plan = await commander.plan({ message: "Sprawdź testy", mode: "direct", agentIds: ["p:0:1"] });
  plan.deliveries[0].prompt = "Injected";
  const requests = await Promise.allSettled([commander.send({ planId: plan.id }), commander.send({ planId: plan.id })]);
  assert.equal(requests.filter((r) => r.status === "fulfilled").length, 1);
  assert.equal(sent[0].prompt, "Sprawdź testy");
  const expired = await commander.plan({ message: "Sprawdź testy", mode: "direct", agentIds: ["p:0:1"] });
  now += 5 * 60_000;
  await assert.rejects(commander.send({ planId: expired.id }), errorStatus(409));
});

test("one planner at a time, and shutdown discards a late model response", async () => {
  let resolve!: (result: unknown) => void;
  const { commander } = fixture({ planner: () => new Promise((done) => { resolve = done; }) });
  const pending = commander.plan({ message: "Sprawdź testy" });
  await assert.rejects(commander.plan({ message: "Drugie pytanie" }), errorStatus(409));
  commander.close();
  resolve({ reply: "Gotowe", deliveries: [] });
  await assert.rejects(pending, errorStatus(503));
});

test("partial delivery reports each result and never claims all targets succeeded", async () => {
  const { commander } = fixture({ deliver: async (id) => ({ ok: id === "p:0:1", message: id === "p:0:1" ? "sent" : "changed state" }) });
  const plan = await commander.plan({ message: "Sprawdź testy", mode: "direct", agentIds: ["p:0:1", "p:0:2"] });
  const result = await commander.send({ planId: plan.id });
  assert.equal(result.ok, false);
  assert.deepEqual(result.results.map((r) => r.ok), [true, false]);
});

test("a conversational model reply can have no deliveries and causes no terminal activity", async () => {
  const { commander, sent } = fixture({ planner: async () => ({ reply: "Którego agenta masz na myśli?", deliveries: [] }) });
  const plan = await commander.plan({ message: "Zleć mu poprawki" });
  assert.deepEqual(plan.deliveries, []);
  assert.equal((await commander.send({ planId: plan.id })).ok, false);
  assert.deepEqual(sent, []);
});

// ── Runda nocna (WP-NOC K.7, K0-62): komendant tylko PROPONUJE uruchomienie ──

const PROJECTS: CommanderProjectSource[] = [
  { id: "p_0123abcd", label: "repo", state: "working", open: 2, canSpawn: true },
  { id: "g_89abcdef", label: "Quarterly", state: "needs", open: 1, canSpawn: true },
  { id: "p_ffff0000", label: "gone", state: "empty", open: 0, canSpawn: false },
];

test("plan ze spawn: poprawny → {project, projectLabel, prompt, provider}; planer widzi projekty (≤ 20, bez canSpawn)", async () => {
  const seen: CommanderPlannerInput[] = [];
  const many = [...PROJECTS, ...Array.from({ length: 30 }, (_, i) => ({ id: `p_${String(i).padStart(8, "0")}`, label: `x${i}`, state: "idle", open: 0, canSpawn: true }))];
  const { commander, sent } = fixture({ listProjects: () => many, planner: async (input) => { seen.push(input); return { reply: "Proponuję agenta w Quarterly.", deliveries: [],
    spawn: { project: "g_89abcdef", prompt: "  Przygotuj\nslajd 3 ", provider: "codex" } }; } });
  const plan = await commander.plan({ message: "uruchom agenta w Quarterly: przygotuj slajd 3" });
  assert.deepEqual(plan.spawn, { project: "g_89abcdef", projectLabel: "Quarterly", prompt: "Przygotuj slajd 3", provider: "codex" });
  assert.equal(seen[0].projects!.length, 20);
  assert.deepEqual(seen[0].projects![0], { id: "p_0123abcd", label: "repo", state: "working", open: 2 });
  assert.deepEqual(sent, [], "serwer niczego nie wykonuje");
  commander.close();
});

test("plan ze spawn: nieznany projekt, projekt bez canSpawn, zły prompt → spawn null; spawn razem z deliveries albo actions → odrzucony", async () => {
  assert.equal(parseCommanderSpawn({ project: "p_99999999", prompt: "x" }, PROJECTS), null);
  assert.equal(parseCommanderSpawn({ project: "p_ffff0000", prompt: "x" }, PROJECTS), null);
  assert.equal(parseCommanderSpawn({ project: "p_0123abcd", prompt: "-rf /" }, PROJECTS), null);
  assert.equal(parseCommanderSpawn({ project: "p_0123abcd", prompt: "x", provider: "gpt" }, PROJECTS), null);
  assert.equal(parseCommanderSpawn(null, PROJECTS), null);
  assert.deepEqual(parseCommanderSpawn({ project: "p_0123abcd" }, PROJECTS), { project: "p_0123abcd", projectLabel: "repo", prompt: "", provider: "claude" });
  for (const extra of [{ deliveries: [{ agentId: "p:0:1", prompt: "go" }] }, { actions: [{ kind: "watch", id: "p:0:1", on: true }] }]) {
    const { commander } = fixture({ listProjects: () => PROJECTS, planner: async () => ({ reply: "ok", deliveries: [], ...extra, spawn: { project: "p_0123abcd", prompt: "x" } }) });
    const plan = await commander.plan({ message: "zrób coś" });
    assert.equal(plan.spawn, null, JSON.stringify(extra));
    commander.close();
  }
  const { commander } = fixture({ planner: async () => ({ reply: "ok", deliveries: [], spawn: { project: "p_0123abcd", prompt: "x" } }) });
  assert.equal((await commander.plan({ message: "x" })).spawn, null, "bez listy projektów nie ma spawn");
  const direct = await commander.plan({ message: "x", mode: "direct", agentIds: ["p:0:1"] });
  assert.equal(direct.spawn, null);
  commander.close();
});

test("schemat planera: pole spawn tylko z listą projektów (enum id, prompt ≤ 2000, provider claude|codex)", () => {
  const without = commanderSchema(["p:0:1"]) as any;
  assert.equal("spawn" in without.properties, false);
  const withP = commanderSchema(["p:0:1"], ["p_0123abcd"]) as any;
  const obj = withP.properties.spawn.anyOf.find((x: any) => x.type === "object");
  assert.deepEqual(obj.properties.project.enum, ["p_0123abcd"]);
  assert.equal(obj.properties.prompt.maxLength, 2000);
  assert.deepEqual(obj.properties.provider.enum, ["claude", "codex"]);
  assert.deepEqual(withP.properties.spawn.anyOf[0], { type: "null" });
});

test("prompt: zdania o uruchamianiu po akcjach, w PL i EN (dopytaj → spawn:null, nigdy z deliveries/actions)", () => {
  const pl = commanderSystemPrompt({ language: "pl" });
  const en = commanderSystemPrompt({ language: "en" });
  assert.ok(pl.indexOf(" AKCJE: ") < pl.indexOf(" URUCHAMIANIE: "));
  assert.ok(en.indexOf(" ACTIONS: ") < en.indexOf(" STARTING AGENTS: "));
  for (const p of [/zwróć spawn z project równym id projektu/, /zwróć spawn:null/, /Nigdy nie zwracasz spawn razem z deliveries ani z actions/, /Niczego nie uruchamiasz/]) assert.match(pl, p);
  for (const p of [/return spawn with project set to the id/, /return spawn:null/, /You never return spawn together with deliveries or actions/, /You start nothing/]) assert.match(en, p);
  assert.doesNotMatch(en, /[ąćęłńóśźżĄĆĘŁŃÓŚŹŻ]/);
});

test("send with agentId delivers one draft and keeps the rest of the plan for its own send", async () => {
  const { commander, sent } = fixture();
  const plan = await commander.plan({ message: "Sprawdź testy", mode: "direct", agentIds: ["p:0:1", "p:0:2"] });
  assert.equal(plan.deliveries.length, 2);
  const first = await commander.send({ planId: plan.id, agentId: "p:0:1" });
  assert.deepEqual(first.results.map((r) => r.agentId), ["p:0:1"]);
  assert.deepEqual(sent.map((s) => s.id), ["p:0:1"]);
  await assert.rejects(commander.send({ planId: plan.id, agentId: "p:0:1" }), errorStatus(409));
  const second = await commander.send({ planId: plan.id, agentId: "p:0:2" });
  assert.equal(second.ok, true);
  assert.deepEqual(sent.map((s) => s.id), ["p:0:1", "p:0:2"]);
  await assert.rejects(commander.send({ planId: plan.id }), errorStatus(409));
  commander.close();
});

// ── „+” we wcięciu: przygotowanie nowego agenta (pole `spawnFor`) ──

test("§16.3: spawnFor i persona = 410 retired bez wywołania planera; plan bez tych pól jak dotąd", async () => {
  let calls = 0;
  const { commander, sent } = fixture({ listProjects: () => PROJECTS, planner: async () => { calls++; return { reply: "Ok.", deliveries: [] }; } });
  try {
    for (const [raw, field] of [[{ message: "Write the changelog", mode: "model", spawnFor: PROJECTS[0].id }, "spawnFor"],
      [{ message: "Co słychać?", persona: "glauka" }, "persona"], [{ message: "x", persona: "glauka", mode: "direct", agentIds: ["p:0:1"] }, "persona"]] as const) {
      await assert.rejects(commander.plan(raw), (e: unknown) => e instanceof CommanderError && e.status === 410 && e.message === "retired" && e.reason === field);
    }
    assert.equal(calls, 0, "planer nie wołany");
    assert.equal((await commander.plan({ message: "Co słychać?" })).reply, "Ok.");
    assert.equal(calls, 1);
    assert.deepEqual(sent, []);
  } finally { commander.close(); }
});

test("Codex-only: plan proponuje dostępnego agenta, sprzeczna propozycja nie startuje", async () => {
  let provider: string | undefined;
  const { commander, sent } = fixture({ bin: null, codexBin: () => "/test/codex", listProjects: () => PROJECTS,
    planner: async () => ({ reply: "Review", deliveries: [], spawn: { project: PROJECTS[0].id, prompt: "Check tests", provider } }) });
  try {
    assert.equal((await commander.plan({ message: "Check tests" })).spawn?.provider, "codex");
    provider = "claude";
    assert.equal((await commander.plan({ message: "Use Claude" })).spawn, null);
    assert.deepEqual(sent, []);
  } finally { commander.close(); }
});
