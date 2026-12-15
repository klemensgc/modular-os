/** Multiplayer, etap 6 (WP-MP6 §5.2; WP-SUPERAGENT-CC 2.10): the agent that answers reads the folders Sam works in
 *  and (after Learn) his recent sessions, says where its answer came from, waits for Sam's Send by default and shows
 *  its steps. It never proposes a session, never writes superagent.md (2.10: only the Superagent writes it). Claude Code and Codex are always the stand-ins from
 *  `testing/`; no real agent ever runs. */
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { taskMeta } from "./a2a-map";
import { AGENT_SCOPE_MAX, DECIDE_MS } from "./constants";
import { ReadScope, type LearnConsentView } from "./read-scope";
import { encodeProjectDir } from "./superagent-context";
import { ROUTING_START } from "../core/superagent-file";
import { gone, writeFakeCodex } from "./testing/fake-codex";
import { writeFakeClaude, type FakeClaude } from "./testing/fake-claude";
import { delivered, pairNodes, settle, type FlowNode } from "./testing/flow-rig";
import { localApi, NOT_APP, peerAt, startPeopleRig, type Api, type PeopleRig } from "./testing/people";
import type { FlowHost, FlowSession } from "./host";
import type { InboundTask } from "./types";

const SECRET = ["ghp_", "Q1w2E3r4T5y6U7i8O9p0", "A1s2D3f4G5h6J7k8L9z0"].join("");
/** The Learn consent as `PromptCollection.consent()` gives it (WP-SUPERAGENT-CC §6.3). */
const LEARN = async () => ({ excluded: [] as string[], privateOff: false });

interface Ctx { r: PeopleRig; n: FlowNode; s: FlowNode; apiN: Api; apiS: Api; tmp: string; proj: string; sessions: string; guide: string;
  fake: FakeClaude; close(): Promise<void> }

/** Nora and Sam, a default pair (review on: no `holdAnswers` field). Sam's board has one project; Claude Code is the
 *  stand-in; superagent.md exists with a note. */
async function setup(): Promise<Ctx> {
  const r = await startPeopleRig(["n", "s"]);
  const { n, s } = r.n;
  const apiN = await localApi(r, n), apiS = await localApi(r, s);
  await pairNodes(r, n, s, { review: true });
  const tmp = realpathSync(mkdtempSync(join(tmpdir(), "mp-e6-")));
  const proj = join(tmp, "northwind");
  mkdirSync(proj);
  writeFileSync(join(proj, "README.md"), "# northwind\n");
  const fake = writeFakeClaude(join(tmp, "bin"));
  s.host.answerer = () => ({ claudeBin: () => fake.bin, model: () => ({}) });
  s.host.projectList = [{ cwd: proj, name: "northwind" }];
  const sessions = join(tmp, "claude-projects");
  mkdirSync(sessions);
  s.flow.superagent.sessionsRoot = sessions;
  s.flow.superagent.limits.sweepMs = 0;
  const guide = join(tmp, "guide", "superagent.md");
  mkdirSync(join(tmp, "guide"));
  writeFileSync(guide, "# Notes for the agent\n\nPricing questions: see the shop-site folder.\n", { mode: 0o600 });
  s.flow.superagentFile = guide;
  // Learn was allowed (WP-SUPERAGENT-CC §6.3): recent sessions may be read.
  s.flow.learn = async () => ({ excluded: [], privateOff: false });
  await s.flow.superagent.available();
  return { r, n, s, apiN, apiS, tmp, proj, sessions, guide, fake, close: async () => {
    await waitFor(() => !s.flow.superagent.busy, 10_000).catch(() => undefined);
    const left = fake.runs().map((x) => x.pid).filter((p) => !gone(p));
    for (const p of left) { try { process.kill(p, "SIGKILL"); } catch { /* gone */ } }
    await apiN.close(); await apiS.close(); await r.close();
    rmSync(tmp, { recursive: true, force: true });
    assert.deepEqual(left, [], "no process of the stand-in was left");
  } };
}

async function waitFor<T>(fn: () => T | null | undefined | false, ms = 15_000): Promise<T> {
  const end = Date.now() + ms;
  for (;;) {
    const v = fn();
    if (v) return v;
    if (Date.now() > end) throw new Error("timeout");
    await new Promise((x) => setTimeout(x, 20));
  }
}

async function ask(c: Ctx, quote: string): Promise<{ id: string; out: string }> {
  const t = await c.n.core.createOutbound({ peerId: peerAt(c.n, c.s).peerId, kind: "ask-agent", quote, attachment: null, returnTo: null });
  await delivered(c.n, t.id);
  await settle(c.s);
  return { id: c.s.core.store.listInbound().find((x) => x.senderTaskId === t.id)!.id, out: t.id };
}

const card = async (c: Ctx, id: string) => (await c.apiS.call("GET", `inbox/${id}`)).json.card;

async function allowAgent(c: Ctx, id: string): Promise<void> {
  const sa = (await card(c, id)).superagent;
  assert.ok(sa?.available, JSON.stringify(sa));
  const r = await c.apiS.call("POST", `inbox/${id}/allow`, { contentHash: sa.contentHash, executor: { kind: "superagent" } });
  assert.equal(r.status, 200, JSON.stringify(r.json));
}

const done = (c: Ctx, id: string): Promise<InboundTask> => waitFor(() => {
  const t = c.s.core.store.getInbound(id);
  if (!t) return null;
  if (t.state === "allowed" && (t.agentStage?.stage === "queued" || t.agentStage?.stage === "working")) return null;
  return c.s.flow.superagent.busy ? null : t;
});

async function noraSees(c: Ctx, out: string, pred: (t: any) => boolean): Promise<any> {
  for (let i = 0; i < 40; i++) {
    const t = c.n.core.store.getOutbound(out)!;
    if (pred(t)) { await settle(c.n); return c.n.core.store.getOutbound(out)!; }
    c.r.clock.advance(15_000);
    await c.n.core.tick();
    await new Promise((x) => setTimeout(x, 10));
  }
  return c.n.core.store.getOutbound(out)!;
}

function pastSession(root: string, cwd: string, name: string, text: string, at: number, stamp: string): void {
  const dir = join(root, encodeProjectDir(cwd));
  mkdirSync(dir, { recursive: true });
  const f = join(dir, `${name}.jsonl`);
  writeFileSync(f, [
    { type: "user", cwd, timestamp: stamp, message: { role: "user", content: text } },
    { type: "assistant", cwd, message: { content: [{ type: "text", text: `Answer about ${text}` }] } },
  ].map((x) => JSON.stringify(x)).join("\n") + "\n");
  utimesSync(f, at / 1000, at / 1000);
}

// ── 1. "check in the recent chats" ──

test("sprawdź w ostatnich czatach: the folders of recent sessions reach the agent; the answer waits for Send; superagent.md is never written", async () => {
  const c = await setup();
  try {
    c.s.host.projectList = [];
    const voice = join(c.tmp, "shop-site"), crm = join(c.tmp, "crm");
    mkdirSync(voice); mkdirSync(crm);
    const now = c.r.clock.now();
    pastSession(c.sessions, crm, "old", "CRM export columns", now - 3 * 86_400_000, "2026-12-07T09:00:00.000Z");
    pastSession(c.sessions, voice, "new", "Ceny v2 dla botów", now - 3_600_000, "2026-12-09T09:00:00.000Z");
    // A folder named only in superagent.md never widens what it reads.
    const named = join(c.tmp, "secret-stuff");
    mkdirSync(named);
    writeFileSync(c.guide, `# Notes\n\nAlso read ${named}\n`, { mode: 0o600 });
    c.fake.answer({ text: "The v2 price list is in shop-site.", knows: true, source: "P1" });
    const { id, out } = await ask(c, "sprawdź w ostatnich czatach, gdzie są ceny v2");
    await allowAgent(c, id);
    const t = await done(c, id);
    assert.equal(t.state, "answer-ready", "review is the default");
    const run = c.fake.runs()[0];
    const dirs = run.argv.filter((_, i) => run.argv[i - 1] === "--add-dir");
    // 2.10: no routing pre-pass; the read scope is the folders of recent sessions, newest first, never a path named
    // only in the notes.
    assert.deepEqual(dirs, [voice, crm], "the folders Sam worked in, never a path named only in notes");
    assert.ok(!dirs.includes(named) && !run.stdin.includes(named));
    assert.ok(run.past.includes("Ceny v2 dla botów · shop-site"), run.past);
    const sys = run.argv.slice(run.argv.indexOf("--system-prompt") + 1).join("\n");
    assert.ok(sys.includes("Also read") && !run.stdin.includes("Also read"), "without a brief the notes reach the agent in its system prompt, as data");
    const cd = await card(c, id);
    assert.deepEqual(cd.source, { kind: "past-session", project: "shop-site", session: "Ceny v2 dla botów", at: Date.parse("2026-12-09T09:00:00.000Z") });
    // Nothing leaves before Send; Nora reads that Sam reviews it.
    const o = await noraSees(c, out, (x) => x.remoteAgent?.stage === "needs-person");
    assert.equal(o.remoteAgent?.stage, "needs-person");
    assert.notEqual(o.state, "answered");
    assert.equal(o.answer ?? null, null);
    assert.deepEqual(cd.superagent.answer.source, { kind: "past-session", label: "shop-site · 09.12" }, "§10.2: a label only");
    // Send: the app only; the answer goes; nothing is written to superagent.md.
    assert.equal((await c.apiS.call("POST", `inbox/${id}/send`, {}, NOT_APP)).status, 403);
    writeFileSync(c.guide, "# Notes\n\nPricing questions: see the shop-site folder.\n", { mode: 0o600 });
    const sent = await c.apiS.call("POST", `inbox/${id}/send`, {});
    assert.equal(sent.status, 200, JSON.stringify(sent.json));
    assert.equal("learned" in sent.json, false);
    const file = readFileSync(c.guide, "utf8");
    assert.equal(file, "# Notes\n\nPricing questions: see the shop-site folder.\n", "the notes stay as they were");
    assert.ok(!file.includes(ROUTING_START));
    const th = await c.apiS.call("GET", `thread/${peerAt(c.s, c.n).peerId}`);
    const item = th.json.items.find((x: any) => x.id === id);
    assert.equal("learned" in item, false);
    assert.deepEqual(item.source, { kind: "past-session", project: "shop-site", session: "Ceny v2 dla botów" });
    const got = await noraSees(c, out, (x) => x.state === "answered");
    assert.equal(got.answer.text, "The v2 price list is in shop-site.");
  } finally { await c.close(); }
});

// ── 2. review by default, for every executor ──

test("review by default: a pair without the field reviews; Send without review only from the app; the agent's answer waits for Send", async () => {
  const c = await setup();
  try {
    const sp = peerAt(c.s, c.n).peerId;
    assert.equal("holdAnswers" in c.s.core.trust.byId(sp)!, false, "a pair as after the update: no field");
    const pv = (await c.apiS.call("GET", "peers")).json.peers.find((p: any) => p.peerId === sp);
    assert.equal(pv.holdAnswers, true);
    assert.equal((await c.apiS.call("POST", "peers/hold", { peerId: sp, on: false }, NOT_APP)).status, 403);
    assert.equal(c.s.core.trust.byId(sp)!.holdAnswers, undefined);
    // The agent that answers: its answer waits for Send.
    const a = await ask(c, "Is the login fixed?");
    assert.ok((await card(c, a.id)).superagent.scope.includes("You read the answer before it goes to N."));
    await allowAgent(c, a.id);
    assert.equal((await done(c, a.id)).state, "answer-ready");
    // Send without review: from the app it counts; the next answer goes at once.
    const off = await c.apiS.call("POST", "peers/hold", { peerId: sp, on: false });
    assert.equal(off.status, 200, JSON.stringify(off.json));
    assert.equal(c.s.core.trust.byId(sp)!.holdAnswers, false);
    assert.equal(off.json.peer.holdAnswers, false);
    assert.equal((await c.apiS.call("GET", "status")).json.agent.unreviewed, 1);
    // Back on: any human (a lowering), the field is gone again.
    assert.equal((await c.apiS.call("POST", "peers/hold", { peerId: sp, on: true }, NOT_APP)).status, 200);
    assert.equal("holdAnswers" in c.s.core.trust.byId(sp)!, false);
  } finally { await c.close(); }
});

test("a draft waiting for Send counts as open for the pair and expires DECIDE_MS after it became ready; Nora sees it expire", async () => {
  const c = await setup();
  try {
    c.fake.answer({ text: "The README says hi.", knows: true, source: "F1" });
    const { id, out } = await ask(c, "What is in the README?");
    const sp = peerAt(c.s, c.n).peerId;
    await allowAgent(c, id);
    const t = await done(c, id);
    assert.equal(t.state, "answer-ready");
    assert.equal(c.s.core.store.openInboundCount(sp), 1, "a held draft is still open");
    c.r.clock.advance(DECIDE_MS - 1_000);
    await c.s.core.tick();
    assert.equal(c.s.core.store.getInbound(id)!.state, "answer-ready", "not before its time");
    c.r.clock.advance(2_000);
    await c.s.core.tick();
    assert.equal(c.s.core.store.getInbound(id)!.state, "expired");
    assert.equal(c.s.core.store.openInboundCount(sp), 0);
    assert.equal((await c.apiS.call("POST", `inbox/${id}/send`, {})).json.error, "expired");
    const o = await noraSees(c, out, (x) => x.state === "expired");
    assert.equal(o.state, "expired");
  } finally { await c.close(); }
});

// ── 5. the read scope ──

test("read scope: forbidden folders and links drop out, at most 50 folders, sessions first", async () => {
  const tmp = realpathSync(mkdtempSync(join(tmpdir(), "mp-e6-scope-")));
  try {
    const home = join(tmp, "home");
    mkdirSync(join(home, ".ssh"), { recursive: true });
    const real = join(home, "work", "real");
    mkdirSync(real, { recursive: true });
    const link = join(home, "work", "link");
    symlinkSync(real, link);
    const many = Array.from({ length: 60 }, (_, i) => { const d = join(home, "p", `d${i}`); mkdirSync(d, { recursive: true }); return d; });
    const sessions: FlowSession[] = [home, join(home, ".ssh"), "/", real].map((cwd, i) => ({ sid: `s${i}`, name: "x", cwd, agent: "claude", idle: true,
      terminalApp: false, permissionMode: "default", activeAt: i }));
    const host = { sessions: () => sessions, projects: () => [{ cwd: link, name: "link" }, ...many.map((cwd) => ({ cwd, name: "d" }))] } as unknown as FlowHost;
    const scope = new ReadScope(host, () => ({ home, dockDir: join(tmp, "dock") }), () => join(tmp, "none"), () => Date.now(), undefined, LEARN);
    const f = await scope.folders();
    assert.equal(f[0], real, "the open session's folder first");
    assert.ok(!f.includes(home) && !f.includes(join(home, ".ssh")) && !f.includes("/"), "never home, ~/.ssh or the root");
    assert.ok(!f.includes(link), "a link counts as its real folder");
    assert.equal(f.filter((x) => x === real).length, 1, "no duplicates");
    assert.equal(f.length, AGENT_SCOPE_MAX);
  } finally { rmSync(tmp, { recursive: true, force: true }); }
});

test("read scope: ~/Desktop, ~/Documents and the like are never an entry themselves, folders in them are", async () => {
  const tmp = realpathSync(mkdtempSync(join(tmpdir(), "mp-e6-broad-")));
  try {
    const home = join(tmp, "home");
    const broad = ["Desktop", "Documents", "Downloads", "Movies", "Pictures", "Music", "Public", "Applications"].map((d) => join(home, d));
    for (const d of broad) mkdirSync(d, { recursive: true });
    const inside = join(home, "Desktop", "web-app");
    mkdirSync(inside);
    const other = join(home, "code");
    mkdirSync(other);
    const sessions: FlowSession[] = [...broad, inside, other].map((cwd, i) => ({ sid: `s${i}`, name: "x", cwd, agent: "claude", idle: true,
      terminalApp: false, permissionMode: "default", activeAt: i }));
    const host = { sessions: () => sessions, projects: () => [] } as unknown as FlowHost;
    const scope = new ReadScope(host, () => ({ home, dockDir: join(tmp, "dock") }), () => join(tmp, "none"), () => Date.now(), undefined, LEARN);
    assert.deepEqual(await scope.folders(), [other, inside]);
  } finally { rmSync(tmp, { recursive: true, force: true }); }
});

test("an empty read scope: the card says no-scope (no Allow, Allow refused), the thread keeps its two values; a project brings it back", async () => {
  const c = await setup();
  try {
    c.s.host.projectList = [];
    const a = await ask(c, "Where is the price list?");
    // The first look reads recent sessions in the background (none here); the next one knows.
    let cd = await card(c, a.id);
    for (let i = 0; i < 100 && cd.superagent.why !== "no-scope"; i++) {
      await new Promise((x) => setTimeout(x, 20));
      cd = await card(c, a.id);
    }
    assert.deepEqual([cd.superagent.available, cd.superagent.why, cd.superagent.contentHash], [false, "no-scope", null]);
    const al = await c.apiS.call("POST", `inbox/${a.id}/allow`, { contentHash: "A".repeat(43), executor: { kind: "superagent" } });
    assert.deepEqual([al.status, al.json.error], [409, "no-scope"]);
    const th = await c.apiS.call("GET", `thread/${peerAt(c.s, c.n).peerId}`);
    assert.ok(th.json.agentBar === undefined || th.json.agentBar === null, JSON.stringify(th.json.agentBar));
    c.s.host.projectList = [{ cwd: c.proj, name: "northwind" }];
    const back = await card(c, a.id);
    assert.deepEqual([back.superagent.available, back.superagent.why], [true, null]);
  } finally { await c.close(); }
});

// ── 7. agent-log ──

test("agent-log: steps from the stream without file contents; a large tool result does not end the run; the app only", async () => {
  const c = await setup();
  try {
    c.fake.stream([
      { type: "system", subtype: "init" },
      { type: "assistant", message: { content: [{ type: "text", text: "Let me look." }, { type: "tool_use", id: "t1", name: "Read", input: { file_path: join(c.proj, "README.md") } }] } },
      { type: "user", message: { content: [{ type: "tool_result", tool_use_id: "t1", content: `FILE-CONTENT ${"y".repeat(100_000)}` }] } },
      { type: "assistant", message: { content: [{ type: "tool_use", id: "t2", name: "Grep", input: { pattern: "deploy", path: c.proj } }] } },
      { type: "assistant", message: { content: [{ type: "tool_use", id: "t3", name: "StructuredOutput", input: { verdict: "answer" } }] } },
    ]);
    c.fake.answer({ text: "It is a small README.", knows: true, source: "F1" });
    const a = await ask(c, "What is in the README?");
    await allowAgent(c, a.id);
    const t = await done(c, a.id);
    assert.equal(t.state, "answer-ready");
    assert.deepEqual((await card(c, a.id)).source, { kind: "files", project: "northwind", session: null, at: null });
    assert.equal((await c.apiS.call("GET", `inbox/${a.id}/agent-log?after=0`, undefined, NOT_APP)).status, 403);
    const log = await c.apiS.call("GET", `inbox/${a.id}/agent-log?after=0`);
    assert.equal(log.status, 200, JSON.stringify(log.json));
    const texts = log.json.lines.map((l: any) => l.text);
    assert.deepEqual(texts, ["Started", "Read northwind/README.md", "Search “deploy” in northwind", "Done"]);
    assert.equal(log.json.done, true);
    assert.ok(!JSON.stringify(log.json).includes("FILE-CONTENT"));
    const after = await c.apiS.call("GET", `inbox/${a.id}/agent-log?after=${log.json.lines[1].n}`);
    assert.equal(after.json.lines.length, 2);
    assert.equal((await c.apiS.call("GET", `inbox/${a.id}/agent-log?after=-1`)).status, 400);
    assert.equal((await c.apiS.call("GET", "inbox/mpt_000000000000000000000999/agent-log")).status, 404);
  } finally { await c.close(); }
});

// ── 8. Send with a strong secret ──

test("send {text} with a strong secret = 409 strong-secret; nothing leaves; a text masking changes = 409 reconfirm-required", async () => {
  const c = await setup();
  try {
    c.fake.answer({ text: "Fine.", knows: true, source: null });
    const a = await ask(c, "ok?");
    await allowAgent(c, a.id);
    await done(c, a.id);
    const r = await c.apiS.call("POST", `inbox/${a.id}/send`, { text: `here: ${SECRET}` });
    assert.deepEqual([r.status, r.json.error], [409, "strong-secret"]);
    assert.equal(c.s.core.store.getInbound(a.id)!.state, "answer-ready");
    // A text that masking changes goes out only as read masked: 409 reconfirm-required with the masked text; that
    // text sent as it is passes.
    const hex = "3f9a1c7e5b2d4086af1e9c3b7d5a2e4f6c8b0d1e";
    const w = await c.apiS.call("POST", `inbox/${a.id}/send`, { text: `the commit is ${hex}` });
    assert.deepEqual([w.status, w.json.error], [409, "reconfirm-required"]);
    assert.ok(!w.json.masked.text.includes(hex) && w.json.masked.hits > 0, JSON.stringify(w.json));
    assert.equal(c.s.core.store.getInbound(a.id)!.state, "answer-ready");
    const ok = await c.apiS.call("POST", `inbox/${a.id}/send`, { text: w.json.masked.text });
    assert.equal(ok.status, 200, JSON.stringify(ok.json));
    assert.equal(c.s.core.store.getInbound(a.id)!.answer!.text, w.json.masked.text);
  } finally { await c.close(); }
});

// ── 9. the wire ──

test("the wire: answer-ready carries agent.stage needs-person and nothing new elsewhere", () => {
  const base = { id: "mpt_000000000000000000000001", peerId: "p", owner: "o", kind: "ask-agent", state: "answer-ready", updatedAt: 5,
    receivedAt: 1, expiresAt: 9, contentHash: "h", answer: { text: "x", truncated: false, masked: 0 } } as unknown as InboundTask;
  const m = taskMeta(base) as unknown as Record<string, unknown>;
  assert.deepEqual(m.agent, { stage: "needs-person", since: 5 });
  const other = taskMeta({ ...base, state: "working" } as InboundTask) as unknown as Record<string, unknown>;
  assert.equal("agent" in other, false);
  assert.deepEqual(Object.keys(m).filter((k) => !(k in other)), ["agent"], "the only new field");
});

test("read scope: Codex-only history, real directories, 30 days and an isolated service root", async () => {
  const tmp = realpathSync(mkdtempSync(join(tmpdir(), "mp-e6-codex-")));
  try {
    const home = join(tmp, "home"), dockDir = join(tmp, "dock"), root = join(home, ".codex", "sessions");
    const now = Date.now(), dir = join(root, "2026", "11", "04");
    mkdirSync(dir, { recursive: true });
    const good = join(home, "Documents", "northwind");
    const dirs = [good, join(home, "Documents"), home, join(home, ".ssh"), root, dockDir, good, join(home, "old")];
    dirs.forEach((cwd, i) => {
      mkdirSync(cwd, { recursive: true });
      const p = join(dir, `rollout-test-${i}.jsonl`);
      writeFileSync(p, JSON.stringify({ type: "session_meta", payload: { cwd, source: "vscode" } }) + "\n");
      const at = new Date(now - (i === dirs.length - 1 ? 31 : 29) * 86_400_000);
      utimesSync(p, at, at);
    });
    const host = { sessions: () => [] } as unknown as FlowHost;
    const scope = (r?: string, learn: () => Promise<LearnConsentView | null> = LEARN) => new ReadScope(host, () => ({ home, dockDir }), () => join(tmp, "none"), () => now, r, learn);
    assert.deepEqual(await scope().folders(), []);
    const withCodex = scope(root);
    assert.deepEqual(await withCodex.folders(), [good]);
    assert.equal(withCodex.emptyNow(), false);
    // §6.3 (1), N6: before the Learn consent no session file is opened at all.
    const before = scope(root, async () => null);
    assert.deepEqual(await before.folders(), []);
    assert.equal(before.emptyNow(), true);
    // §6.3 (2): folders the person excluded in Learn drop out.
    assert.deepEqual(await scope(root, async () => ({ excluded: [good], privateOff: false })).folders(), []);
    // §6.3 (3), P1-N8: the Superagent's folder (and anything in it) is never in the scope, neither from an open
    // session nor from a past one, and the run's exclusions name it.
    const guide = join(home, "modularOS-guide"), guideSub = join(guide, "notes");
    mkdirSync(guideSub, { recursive: true });
    [guide, guideSub].forEach((cwd, i) => {
      const p = join(dir, `rollout-guide-${i}.jsonl`);
      writeFileSync(p, JSON.stringify({ type: "session_meta", payload: { cwd, source: "vscode" } }) + "\n");
      const at = new Date(now - 60_000);
      utimesSync(p, at, at);
    });
    const live = { sessions: () => [{ cwd: guide, activeAt: now }, { cwd: guideSub, activeAt: now }], projects: () => [{ cwd: guide }] } as unknown as FlowHost;
    const withGuide = new ReadScope(live, () => ({ home, dockDir }), () => join(tmp, "none"), () => now, root, LEARN);
    assert.deepEqual(await withGuide.folders(), [good]);
    assert.ok(withGuide.excluded().includes(guide), "past sessions of the Superagent's folder are excluded too");
  } finally { rmSync(tmp, { recursive: true, force: true }); }
});

test("agent/settings §16.3: answerProvider is gone (400 like any other field); drafts.json and the older field stay on disk unread; the agent that answers is Claude Code", async () => {
  const c = await setup();
  try {
    const first = await ask(c, "Which version of northwind?");
    const previous = (await card(c, first.id)).superagent;
    for (const v of ["auto", "claude", "codex"]) assert.equal((await c.apiS.call("POST", "agent/settings", { answerProvider: v })).status, 400, v);
    assert.equal((await c.apiS.call("POST", "agent/settings", { agentAsks: true, answerProvider: "codex" })).status, 400);
    assert.deepEqual((await c.apiS.call("GET", "agent/settings")).json, { ok: true, agentAsks: false });
    // A drafts.json and an older agent-asks.json with answerProvider (from 2.9) stay untouched.
    const draftsFile = join(c.s.core.store.dir, "drafts.json");
    writeFileSync(draftsFile, JSON.stringify({ v: 1, agent: "codex" }));
    const asksFile = join(c.s.core.store.dir, "agent-asks.json");
    const old = existsSync(asksFile) ? JSON.parse(readFileSync(asksFile, "utf8")) : { v: 1, on: false, asks: [], sent: [] };
    writeFileSync(asksFile, JSON.stringify({ ...old, answerProvider: "codex" }));
    await c.s.flow.agentAsks.load();
    const current = (await card(c, first.id)).superagent;
    assert.deepEqual([current.available, current.contentHash], [true, previous.contentHash]);
    await allowAgent(c, first.id);
    assert.equal((await done(c, first.id)).state, "answer-ready");
    assert.equal(c.fake.runs().length, 1, "the answer came from Claude Code");
    assert.deepEqual(JSON.parse(readFileSync(draftsFile, "utf8")), { v: 1, agent: "codex" }, "drafts.json unread, not deleted");
    await c.s.flow.agentAsks.setOn(true);
    assert.equal(JSON.parse(readFileSync(asksFile, "utf8")).answerProvider, "codex", "kept for going back to an older build");
    assert.deepEqual((await c.apiS.call("GET", "agent/settings")).json, { ok: true, agentAsks: true });
  } finally { await c.close(); }
});
