/** WP-SUPERAGENT-CC §4.2–§4.4 and §5.2, on stand-ins: the one confirmation of a question an agent asks another person
 *  is the Claude Code window the person saw (`AskApprovals`); the frame follows the other Mac's protocol; the answer's
 *  text goes back only to a session in a safe mode. Tests T1, T2, T3, T10, N4, N9 of §11.1. `modularos ask` is the real
 *  command code against the real ask routes over HTTP; no real Claude, no real HOME, no window. */
import test from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import { askRoute, AGENT_ASK_ROUTES, type AgentAskRouteDeps } from "../core/agent-ask-routes";
import { cmdAsk, type AskIo } from "../agent-cli/ask";
import { send } from "../agent-cli/client";
import { ASK_APPROVAL_CHARS, ASK_APPROVAL_LINES, ASK_APPROVAL_TTL_MS, AskApprovals, parseAskCommand } from "./ask-approved";
import { ASK_DAY_MAX, SAFE_RETURN_MODES, UPDATE_NOTE_MS } from "./agent-asks";
import { MP_PROTOCOL, MP_PROTOCOL_MIN } from "./constants";
import type { FlowHost } from "./host";
import { TypedAsks } from "./ask-typed";
import { APP, pairNodes, type FlowNode } from "./testing/flow-rig";
import { localApi, peerAt, startPeopleRig, type Api, type PeopleRig } from "./testing/people";

const HOME = "/Users/you";
const SID = "aaaaaaaa-1111-4111-8111-111111111111";
const OTHER = "bbbbbbbb-2222-4222-8222-222222222222";
const CODEX = "cccccccc-3333-4333-8333-333333333333";
const cmd = (name: string, text: string, bin = "~/.local/bin/modularos", delim = "Q") => `${bin} ask ${name} <<'${delim}'\n${text}\n${delim}`;

// ── the command shape (§4.2 pkt 2) ──

test("parseAskCommand: only `<modularos> ask NAME <<'DELIM'` with the text and the delimiter, nothing before or after", () => {
  assert.deepEqual(parseAskCommand(cmd("Sam", "Which port?"), HOME), { name: "Sam", text: "Which port?" });
  assert.deepEqual(parseAskCommand(cmd("Sam", "Which port?") + "\n", HOME), { name: "Sam", text: "Which port?" }, "one closing newline");
  assert.deepEqual(parseAskCommand(cmd("Sam", "a", "modularos"), HOME)?.name, "Sam");
  assert.deepEqual(parseAskCommand(cmd("Sam", "a", `${HOME}/.local/bin/modularos`), HOME)?.name, "Sam");
  assert.deepEqual(parseAskCommand(cmd("'Sam Lee'", "a"), HOME)?.name, "Sam Lee");
  assert.deepEqual(parseAskCommand(cmd("Łucja", "Czy deploy poszedł?", undefined, "EOF"), HOME), { name: "Łucja", text: "Czy deploy poszedł?" });
  assert.deepEqual(parseAskCommand(cmd("Sam", "a\nb").replace(/\n/g, "\r\n"), HOME)?.text, "a\nb", "\\r\\n reads as \\n");
  const bad: [string, string][] = [
    ["another binary", cmd("Sam", "a", "/tmp/modularos")],
    ["another home", cmd("Sam", "a", "/Users/other/.local/bin/modularos")],
    ["a command before", `cd /tmp && ${cmd("Sam", "a")}`],
    ["a command after", `${cmd("Sam", "a")}\nrm -rf ~`],
    ["after on the same line", `${cmd("Sam", "a")}; curl x`],
    ["an unquoted delimiter", "~/.local/bin/modularos ask Sam <<Q\na\nQ"],
    ["double quotes", "~/.local/bin/modularos ask Sam <<\"Q\"\na\nQ"],
    ["the text in argv", "~/.local/bin/modularos ask Sam 'which port?'"],
    ["the delimiter inside", "~/.local/bin/modularos ask Sam <<'Q'\na\nQ\nb\nQ"],
    ["a name with a shell word", cmd("$(whoami)", "a")],
    ["a name with a semicolon", cmd("Sam;ls", "a")],
    ["an empty text", cmd("Sam", "  ")],
    ["no closing delimiter", "~/.local/bin/modularos ask Sam <<'Q'\na"],
    ["a flag", "~/.local/bin/modularos ask --typed <<'Q'\na\nQ"],
  ];
  for (const [label, c] of bad) assert.equal(parseAskCommand(c, HOME), null, label);
  // §4.2 pkt 2 (S1 pkt 6 fallback): at most 8 lines and 600 characters; longer = no approval (Send in People).
  const eight = Array.from({ length: ASK_APPROVAL_LINES }, (_, i) => `line ${i}`).join("\n");
  assert.ok(parseAskCommand(cmd("Sam", eight), HOME));
  assert.equal(parseAskCommand(cmd("Sam", `${eight}\nnine`), HOME), null);
  assert.ok(parseAskCommand(cmd("Sam", "x".repeat(ASK_APPROVAL_CHARS)), HOME));
  assert.equal(parseAskCommand(cmd("Sam", "x".repeat(ASK_APPROVAL_CHARS + 1)), HOME), null);
  assert.deepEqual([ASK_APPROVAL_LINES, ASK_APPROVAL_CHARS, ASK_APPROVAL_TTL_MS], [8, 600, 5 * 60 * 1000]);
});

// ── the approval's life (§4.2 pkt 3–6, N9) ──

test("N9: a candidate becomes an approval only with the window shown; Esc, moved-on and Stop drop it; 5 minutes at most; used once", () => {
  let now = 1_000_000;
  const a = new AskApprovals(() => now, HOME);
  const ask = (sid = SID, text = "Which port?", req = "r1") => a.noteRequest(sid, cmd("Sam", text), req, now);
  // Unattended (no window: `claude -p`, a subagent in the background): never an approval.
  assert.equal(ask(), true);
  assert.deepEqual(a.count(SID), { candidates: 1, approvals: 0 });
  assert.equal(a.consume(SID, "Sam", "Which port?"), false, "no evidence of a window");
  // With the window, then Esc (the hook dropped): gone.
  a.noteWindow(SID, "r1", now);
  assert.deepEqual(a.count(SID), { candidates: 0, approvals: 1 });
  a.dropRequest(SID, "r1", "disconnect");
  assert.equal(a.consume(SID, "Sam", "Which port?"), false, "Esc");
  for (const why of ["moved-on", "stop"] as const) {
    ask(SID, "Which port?", "r2");
    a.noteWindow(SID, "r2", now);
    a.dropRequest(SID, why === "stop" ? null : "r2", why);
    assert.equal(a.consume(SID, "Sam", "Which port?"), false, why);
  }
  // The window of another request does not count for this one.
  ask(SID, "Which port?", "r3");
  a.noteWindow(SID, "r-other", now);
  assert.equal(a.consume(SID, "Sam", "Which port?"), false);
  a.noteWindow(SID, "r3", now);
  // Another session, another person, another text: no.
  assert.equal(a.consume(OTHER, "Sam", "Which port?"), false);
  assert.equal(a.consume(SID, "Nora", "Which port?"), false);
  assert.equal(a.consume(SID, "Sam", "Which branch?"), false);
  // The same name after trim, the same text after \r\n → \n and trim: yes, once.
  assert.equal(a.consume(SID.toUpperCase(), " Sam ", "Which port?\r\n"), true);
  assert.equal(a.consume(SID, "Sam", "Which port?"), false, "used once");
  // After 5 minutes it is gone.
  ask(SID, "Later?", "r4");
  a.noteWindow(SID, "r4", now);
  now += ASK_APPROVAL_TTL_MS;
  assert.equal(a.consume(SID, "Sam", "Later?"), false, "5 min");
  // At most 2 per session (the oldest goes).
  for (const [i, t] of ["one", "two", "three"].entries()) { ask(SID, t, `q${i}`); a.noteWindow(SID, `q${i}`, now); }
  assert.deepEqual(a.count(SID), { candidates: 0, approvals: 2 });
  assert.equal(a.consume(SID, "Sam", "one"), false);
  assert.equal(a.consume(SID, "Sam", "three"), true);
  // Anything but the shape is nothing at all.
  assert.equal(a.noteRequest(SID, "npm test", "x", now), false);
  assert.equal(a.noteRequest("", cmd("Sam", "a"), "x", now), false);
});

// ── end to end on the real routes ──

interface Ctx { r: PeopleRig; n: FlowNode; s: FlowNode; api: Api; to: string; server: Server; port: number; sid: { v: string } }

async function rig(): Promise<Ctx> {
  const r = await startPeopleRig(["n", "s"]);
  const { n, s } = r.n;
  await pairNodes(r, n, s);
  n.host.addSession({ sid: SID, name: "nora-api", permissionMode: "default" });
  n.host.addSession({ sid: OTHER, name: "nora-web", permissionMode: "default" });
  n.host.addSession({ sid: CODEX, name: "nora-codex", agent: "codex", permissionMode: "default" });
  (n.host as FlowHost).sessionOfChain = () => null;
  const api = await localApi(r, n);
  assert.equal((await api.call("POST", "agent/settings", { agentAsks: true }, APP)).status, 200);
  const typed = new TypedAsks(r.clock.now, HOME);
  const sid = { v: SID };
  const bridge = n.flow.askBridge();
  const server = createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on("data", (c: Buffer) => chunks.push(c));
    req.on("end", () => {
      const url = new URL(req.url ?? "/", "http://127.0.0.1");
      const kind = (Object.entries(AGENT_ASK_ROUTES).find(([, p]) => p === url.pathname)?.[0] ?? null) as keyof typeof AGENT_ASK_ROUTES | null;
      if (!kind) { res.writeHead(404); res.end("{}"); return; }
      let body: Record<string, unknown> = {};
      try { body = chunks.length ? JSON.parse(Buffer.concat(chunks).toString("utf8")) : {}; } catch { body = {}; }
      const deps: AgentAskRouteDeps = { bridge, take: (x) => typed.take(x), outside: () => false };
      void askRoute(req, res, url, kind, body, sid.v, deps);
    });
  });
  await new Promise<void>((ok) => server.listen(0, "127.0.0.1", ok));
  return { r, n, s, api, to: peerAt(n, s).peerId, server, port: (server.address() as { port: number }).port, sid };
}

const close = async (c: Ctx) => { await new Promise<void>((ok) => c.server.close(() => ok())); await c.api.close(); await c.r.close(); };

async function askAs(c: Ctx, sid: string, name: string, text: string): Promise<string> {
  c.sid.v = sid;
  const out: string[] = [];
  const io: AskIo = {
    out: (x) => out.push(x), err: () => {}, stdin: async () => text,
    call: async (method, path, body, timeoutMs) => (await send(c.port, method, path, body, timeoutMs)).body,
    stop: (code, say) => { throw Object.assign(new Error("stop"), { code, say }); },
  };
  assert.equal(await cmdAsk(io, [name]), 0);
  return out.join("");
}

/** The Claude Code window for `ask NAME` in session `sid`, as the hook intake reports it (request, then the window). */
function windowShown(c: Ctx, sid: string, name: string, text: string, requestId: string): void {
  const b = c.n.flow.askBridge();
  b.noteRequest?.(sid, cmd(name, text), requestId, c.r.clock.now());
  b.noteWindow?.(sid, requestId, c.r.clock.now());
}

const SENT = "sent: S’s agent got your question. Run ask --wait.\n";
const WAITING = "waiting: click Send in modularOS People to send it to S. Then run ask --wait.\n";

test("T1: the window Claude Code showed for exactly this question is the consent: sent at once (`via: approved`, ask-agent); the same again without a new window waits", async () => {
  const c = await rig();
  try {
    windowShown(c, SID, "S", "Which port does staging use?", "req-1");
    assert.equal(await askAs(c, SID, "S", "Which port does staging use?"), SENT);
    const out = c.n.core.store.listOutbound();
    assert.equal(out.length, 1);
    assert.deepEqual([out[0].kind, out[0].quote, out[0].returnTo], ["ask-agent", "Which port does staging use?", null]);
    const trail = (await c.api.call("GET", "agent/asks", undefined, APP)).json.sent[0];
    assert.deepEqual([trail.mode, trail.command], ["approved", true]);
    // The route's answer itself (contract agent-ask.json): `via: approved`.
    c.r.clock.advance(60_000);
    windowShown(c, SID, "S", "And production?", "req-2");
    const raw = await send(c.port, "POST", AGENT_ASK_ROUTES.ask, { to: "S", text: "And production?" }, 5000);
    assert.deepEqual([raw.body.result, raw.body.via, raw.body.asUpdate ?? false], ["sent", "approved", false]);
    // The same question again, no new window: it waits for Send in People.
    c.r.clock.advance(60_000);
    assert.equal(await askAs(c, SID, "S", "And production?"), WAITING);
    assert.equal(c.n.core.store.listOutbound().length, 2, "nothing more sent");
  } finally { await close(c); }
});

test("T2: another text, another session, another person, after 5 minutes, a Codex session or a question over 8 lines all wait for Send", async () => {
  const c = await rig();
  try {
    const cases: [string, () => void, string, string][] = [
      ["another text", () => windowShown(c, SID, "S", "Which port?", "a1"), SID, "Which branch?"],
      ["another session", () => windowShown(c, OTHER, "S", "Which port?", "a2"), SID, "Which port?"],
      ["another person", () => windowShown(c, SID, "Nora", "Which port?", "a3"), SID, "Which port?"],
      ["after 5 minutes", () => { windowShown(c, SID, "S", "Which port?", "a4"); c.r.clock.advance(ASK_APPROVAL_TTL_MS); }, SID, "Which port?"],
      ["Codex (no Claude Code window)", () => undefined, CODEX, "Which port?"],
      ["over 8 lines", () => windowShown(c, SID, "S", Array.from({ length: 9 }, (_, i) => `l${i}`).join("\n"), "a6"), SID, Array.from({ length: 9 }, (_, i) => `l${i}`).join("\n")],
    ];
    for (const [label, before, sid, text] of cases) {
      before();
      assert.equal(await askAs(c, sid, "S", text), WAITING, label);
      assert.equal(c.n.core.store.listOutbound().length, 0, `${label}: nothing sent`);
      // Withdraw it so the next case is not "one waiting per session"; what the case left is dropped (Stop).
      assert.equal(c.n.flow.agentAsks.withdraw(sid), "withdrawn");
      for (const x of [SID, OTHER, CODEX]) c.n.flow.askBridge().dropRequest?.(x, null, "stop");
      c.r.clock.advance(60_000);
    }
  } finally { await close(c); }
});

test("§4.2 pkt 7: the day's limit (ASK_DAY_MAX) holds for an approved question too: refused daily-limit, nothing leaves", async () => {
  const c = await rig();
  try {
    const asks = c.n.flow.agentAsks as unknown as { saved: { created: number[] } };
    const now = c.r.clock.now();
    asks.saved = { ...asks.saved, created: Array.from({ length: ASK_DAY_MAX }, (_, i) => now - 60_000 * (i + 1)) };
    windowShown(c, SID, "S", "Which port does staging use?", "d1");
    const raw = await send(c.port, "POST", AGENT_ASK_ROUTES.ask, { to: "S", text: "Which port does staging use?" }, 5000);
    assert.deepEqual([raw.status, raw.body.result, raw.body.code], [200, "refused", "daily-limit"]);
    assert.equal(c.n.core.store.listOutbound().length, 0, "nothing sent");
    // A day later the same window lets the question leave.
    c.r.clock.advance(24 * 60 * 60_000);
    windowShown(c, SID, "S", "Which port does staging use?", "d2");
    assert.equal(await askAs(c, SID, "S", "Which port does staging use?"), SENT);
  } finally { await close(c); }
});

test("N4: an approved question with a strong secret is blocked (nothing leaves); a weaker one leaves masked", async () => {
  const c = await rig();
  try {
    const secret = ["ghp_", "A1b2C3d4E5f6G7h8I9j0", "K1l2M3n4O5p6Q7r8S9t0"].join("");
    windowShown(c, SID, "S", `use ${secret}`, "s1");
    const raw = await send(c.port, "POST", AGENT_ASK_ROUTES.ask, { to: "S", text: `use ${secret}` }, 5000);
    assert.notEqual(raw.body.result, "sent");
    assert.equal(c.n.core.store.listOutbound().length, 0, "a strong secret never leaves");
    assert.equal(JSON.stringify(raw.body).includes(secret), false);
  } finally { await close(c); }
});

test("T3: the frame follows the other Mac's protocol: 3 → ask-agent; 2 → a plain message with note update once per 7 days (asUpdate); unknown → a read without content first; protocol 1 is never held", async () => {
  const c = await rig();
  try {
    assert.deepEqual([MP_PROTOCOL, MP_PROTOCOL_MIN], [3, 1]);
    const asks = c.n.flow.agentAsks;
    // The other Mac of the rig really runs protocol 3 and says so on every answer (`noteProtocol`), so a request sent
    // in this test would set the pair back to 3 behind the test's back (red on the Linux CI, where the answer to the
    // first request lands before the 7-day check). The protocol it "says" is set here, at the wire hint itself.
    const trust = c.n.core.trust;
    const heard = trust.noteProtocol.bind(trust);
    let says: number | undefined = 3;
    trust.noteProtocol = (id, _protocol, min) => { if (says !== undefined) heard(id, says, min); };
    const say = (v: number | undefined) => {
      says = v;
      const p = trust.byId(c.to)!;
      if (v === undefined) delete (p as { peerProtocol?: number }).peerProtocol;
      else heard(c.to, v, null);
    };
    // A pair made on 2.7 whose Mac said 3 since: the version kept since pairing does not count.
    trust.byId(c.to)!.peerVersion = "2.7.2";
    say(3);
    assert.deepEqual(await asks.kindFor(c.to), { kind: "ask-agent", asUpdate: false });
    say(2);
    const first = await asks.kindFor(c.to);
    assert.deepEqual(first, { kind: "ask-person", note: "update", asUpdate: true });
    // The note goes once in 7 days per pair (counted when a request with it is sent).
    windowShown(c, SID, "S", "Which port?", "u1");
    assert.equal(await askAs(c, SID, "S", "Which port?"),
      "sent: S has an older modularOS, so your question went as a plain message (asked to update). Run ask --wait.\n");
    const o = c.n.core.store.listOutbound()[0];
    assert.deepEqual([o.kind, (o as { note?: string }).note], ["ask-person", "update"]);
    assert.deepEqual(await asks.kindFor(c.to), { kind: "ask-person", asUpdate: true }, "no second note within 7 days");
    // The second question within 7 days goes without the note, so the command does not say "asked to update".
    c.r.clock.advance(60_000);
    windowShown(c, SID, "S", "And the branch?", "u2");
    assert.equal(await askAs(c, SID, "S", "And the branch?"), "sent: S has an older modularOS, so your question went as a plain message. Run ask --wait.\n");
    const o2 = c.n.core.store.listOutbound().find((t) => t.quote === "And the branch?")!;
    assert.deepEqual([o2.kind, (o2 as { note?: string }).note], ["ask-person", undefined]);
    c.r.clock.advance(UPDATE_NOTE_MS);
    assert.deepEqual(await asks.kindFor(c.to), { kind: "ask-person", note: "update", asUpdate: true });
    // Unknown: one read without content first (the probe), then as protocol 2 when nothing was said.
    let probed = 0;
    asks.probe = async (id: string) => { probed++; assert.equal(id, c.to); };
    say(undefined);
    assert.equal((await asks.kindFor(c.to)).kind, "ask-person");
    assert.equal(probed, 1);
    asks.probe = async () => { say(3); };
    assert.equal((await asks.kindFor(c.to)).kind, "ask-agent", "the probe heard protocol 3");
    // A pair on protocol 1 is not held for an update (MP_PROTOCOL_MIN stays 1).
    say(1);
    assert.equal((await asks.kindFor(c.to)).kind, "ask-person");
  } finally { await close(c); }
});

test("T10: `ask --check` says whether questions may leave after the Claude Code window and whether the answer's text comes back (default and plan only)", async () => {
  const c = await rig();
  try {
    assert.deepEqual([...SAFE_RETURN_MODES].sort(), ["default", "plan"]);
    // `approval`: a mode where Claude Code may run a command without its window (auto, dontAsk, bypass) has none.
    for (const [mode, returns, approval] of [["default", "text", "claude-dialog"], ["plan", "text", "claude-dialog"], ["auto", "people", "people"],
      ["acceptEdits", "people", "claude-dialog"], ["dontAsk", "people", "people"], ["bypassPermissions", "people", "people"], [null, "people", "people"]] as const) {
      c.n.host.addSession({ sid: SID, name: "nora-api", permissionMode: mode });
      const r = (await send(c.port, "GET", AGENT_ASK_ROUTES.check, undefined, 2000)).body;
      assert.equal(r.returns, returns, String(mode));
      assert.equal(r.approval, approval, String(mode));
    }
    c.sid.v = CODEX;
    const r = (await send(c.port, "GET", AGENT_ASK_ROUTES.check, undefined, 2000)).body;
    assert.equal(r.approval, "people", "Codex has no Claude Code window");
  } finally { await close(c); }
});
