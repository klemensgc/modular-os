/** Model i wysiłek Glauki: argv tylko z zamkniętej listy, środowisko dziecka bez zmiennych wysiłku, prawdziwy model z
 *  `result.modelUsage`, ponowienie bez flagi, której CLI nie przyjął (odpowiedzi jak w sondzie Claude Code 2.1.329),
 *  rozpoznanie prośby o model w rozmowie. Bez procesu `claude`: `run` to funkcja z nagranym wynikiem. */
import test from "node:test";
import assert from "node:assert/strict";
import { GlaukaModels, childEnv, glaukaModelsRoute, modelArgs, modelUsed, resultObject, runWithModel, type ClaudeRun, type GlaukaModelSettings } from "./glauka-model";
import type { ExecFileException } from "node:child_process";

const ok = (model = "claude-sonnet-5-5"): ClaudeRun => ({ error: null, stderr: "",
  stdout: JSON.stringify({ type: "result", subtype: "success", is_error: false, result: "OK", structured_output: { say: "OK" },
    modelUsage: { [model]: { inputTokens: 10, outputTokens: 4 } } }) });
const exit1 = (stderr: string, result = ""): ClaudeRun => ({ error: Object.assign(new Error("exit 1"), { code: 1 }) as ExecFileException, stderr,
  stdout: result ? JSON.stringify({ type: "result", is_error: true, result }) : "" });

test("argv: model i wysiłek tylko z zamkniętej listy; wszystko inne zostaje poza argv", () => {
  assert.deepEqual(modelArgs({ model: "opus", effort: "high" }), ["--model", "opus", "--effort", "high"]);
  assert.deepEqual(modelArgs({ model: "haiku", effort: "max" }), ["--model", "haiku", "--effort", "max"], "max jest na liście CLI");
  for (const bad of ["turbo", "--dangerously-skip-permissions", "high --tools Bash", "", null, 3, ["high"]]) {
    const a = modelArgs({ model: "sonnet", effort: bad });
    assert.deepEqual(a, ["--model", "sonnet"], `wysiłek ${JSON.stringify(bad)} nie trafia do argv`);
  }
  for (const bad of ["claude-opus-5-5 --permission-mode bypassPermissions", "gpt-6", "", "OPUS", null]) {
    assert.deepEqual(modelArgs({ model: bad, effort: "low" }), ["--model", "sonnet", "--effort", "low"], `model ${JSON.stringify(bad)} = sonnet`);
  }
  assert.deepEqual(modelArgs({ model: "opus", effort: "high" }, { effort: true }), ["--model", "opus"]);
  assert.deepEqual(modelArgs({ model: "opus", effort: "high" }, { model: true }), ["--effort", "high"]);
});

test("środowisko dziecka bez CLAUDE_CODE_EFFORT_LEVEL, CLAUDECODE i CLAUDE_EFFORT; reszta zostaje", () => {
  const env = childEnv({ PATH: "/bin", HOME: "/h", CLAUDE_CODE_EFFORT_LEVEL: "max", CLAUDECODE: "1", CLAUDE_EFFORT: "xhigh", CLAUDE_CODE_OTHER: "x" });
  assert.deepEqual(env, { PATH: "/bin", HOME: "/h", CLAUDE_CODE_OTHER: "x" });
});

test("prawdziwy model z result.modelUsage (stream-json i json); zły klucz pomijany", () => {
  assert.equal(modelUsed(resultObject(ok("claude-opus-5-5").stdout)), "claude-opus-5-5");
  const stream = [JSON.stringify({ type: "system", subtype: "init", model: "claude-haiku-5-5" }),
    JSON.stringify({ type: "result", modelUsage: { "claude-sonnet-5-5": { outputTokens: 9 }, "claude-haiku-5-5": { outputTokens: 1 } } })].join("\n");
  assert.equal(modelUsed(resultObject(stream)), "claude-sonnet-5-5", "nie system/init.model");
  assert.equal(modelUsed({ modelUsage: { "Bad Key; rm -rf": { outputTokens: 99 } } }), null);
  assert.equal(modelUsed(null), null);
});

test("ponowienie: błąd o wysiłku → raz bez --effort (poziom nieprzyjęty); model_not_found → raz bez --model; ostrzeżenie → bez ponowienia", async () => {
  const calls: string[][] = [];
  const build = (f: string[]) => ["-p", ...f];
  let r = await runWithModel({ model: "opus", effort: "high" }, build, async (a) => { calls.push(a); return calls.length === 1 ? exit1("", "API Error: 400 Invalid effort level") : ok("claude-opus-5-5"); });
  assert.deepEqual(calls, [["-p", "--model", "opus", "--effort", "high"], ["-p", "--model", "opus"]]);
  assert.equal(r.dropped, "effort"); assert.equal(r.effortRejected, true); assert.equal(r.used, "claude-opus-5-5"); assert.equal(r.error, null);
  calls.length = 0;
  r = await runWithModel({ model: "haiku", effort: "low" }, build, async (a) => { calls.push(a); return calls.length === 1 ? exit1("error: model_not_found") : ok(); });
  assert.deepEqual(calls[1], ["-p", "--effort", "low"]);
  assert.equal(r.dropped, "model"); assert.equal(r.effortRejected, false);
  calls.length = 0;
  r = await runWithModel({ model: "sonnet", effort: "low" }, build, async (a) => { calls.push(a);
    return { ...ok(), stderr: "Warning: Unknown --effort value 'low' — ignoring it and using the default effort. Valid values: low, medium, high, xhigh, max." }; });
  assert.equal(calls.length, 1, "wywołanie się udało: bez ponowienia");
  assert.equal(r.effortRejected, true);
  // Inny błąd i proces zabity po limicie: bez ponowienia.
  calls.length = 0;
  r = await runWithModel({ model: "sonnet", effort: "low" }, build, async (a) => { calls.push(a); return exit1("network down"); });
  assert.equal(calls.length, 1); assert.ok(r.error);
  calls.length = 0;
  const killed = Object.assign(new Error("killed"), { killed: true, signal: "SIGKILL" }) as ExecFileException;
  r = await runWithModel({ model: "sonnet", effort: "high" }, build, async (a) => { calls.push(a); return { error: killed, stdout: "", stderr: "effort" }; });
  assert.equal(calls.length, 1, "limit czasu nie jest ponawiany");
});

test("znacznik poziomu nieprzyjętego dotyczy pary model+wysiłek i znika po zmianie ustawień", async () => {
  const m = new GlaukaModels();
  m.noteResult("conversation", { model: "sonnet", effort: "medium" }, true);
  assert.equal(m.rejected("conversation"), true);
  assert.equal(m.rejected("reading"), false);
  await m.set({ conversation: { effort: "low" } });
  assert.equal(m.rejected("conversation"), false);
  await m.set({ conversation: { effort: "medium" } });
  assert.equal(m.rejected("conversation"), true, "ta sama para wraca z tym samym znacznikiem");
  m.noteResult("conversation", { model: "sonnet", effort: "medium" }, false);
  assert.equal(m.rejected("conversation"), false);
});

test("trasa models: zły kształt albo wartość spoza listy = 400 i nic nie zmienione; błąd zapisu = 500 z poprzednimi wartościami", async () => {
  let fail = false;
  let saved: GlaukaModelSettings = { conversation: { model: "sonnet", effort: "medium" }, reading: { model: "sonnet", effort: "low" } };
  const m = new GlaukaModels({ store: { get: () => saved, set: async (p) => { if (fail) throw new Error("EACCES"); saved = { ...saved, conversation: { ...saved.conversation, ...p.conversation } }; } } });
  const extra = async () => ({ claude: true });
  for (const body of [{ op: "set", conversation: { model: "opus --tools Bash" } }, { op: "set", conversation: { effort: "max" } }, { op: "set", agents: { model: "opus" } },
    { op: "set", conversation: { model: "opus", extra: 1 } }, { op: "set" }, { op: "drop" }]) {
    const r = await glaukaModelsRoute(m, body, extra);
    assert.equal(r.status, 400, JSON.stringify(body));
  }
  assert.equal(saved.conversation.model, "sonnet");
  fail = true;
  const r = await glaukaModelsRoute(m, { op: "set", conversation: { model: "opus" } }, extra);
  assert.equal(r.status, 500);
  assert.deepEqual((r.body.models as any).conversation, { model: "sonnet", effort: "medium" });
  fail = false;
  const r2 = await glaukaModelsRoute(m, { op: "set", conversation: { model: "opus" } }, extra);
  assert.equal(r2.status, 200);
  assert.deepEqual((r2.body.models as any).conversation, { model: "opus", effort: "medium" });
  assert.equal(r2.body.claude, true);
});
