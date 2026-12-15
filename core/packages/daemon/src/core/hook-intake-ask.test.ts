/** WP-SUPERAGENT-CC §4.2 (N3, N9) and §10.8 at the hook intake: a `PermissionRequest` Bash of Claude Code is reported to
 *  the approvals (`noteRequest`), the window evidence too (`Notification permission_prompt`, a viewer of the board),
 *  and every end that is not a yes drops it (Esc, Stop); the hook's own answer never changes because of it. The answer
 *  for a guard verdict `ask` is exact. No network, no real Claude. */
import test from "node:test";
import assert from "node:assert/strict";
import { SessionStore } from "../session-store";
import { ControlBridge, HOOK_TIMEOUT_MS } from "./control-bridge";
import { guardAskOutput, guardPreToolOutput, HookIntake, type AskApprovalSink } from "./hook-intake";

const SID = "abcdef12-3456-7890-abcd-ef1234567890";
const NO_TERMINAL = { mcTerminalId: null, termSessionId: null, termProgram: null };
const CMD = "~/.local/bin/modularos ask Sam <<'Q'\nWhich port?\nQ";

function rig(t: { after(fn: () => void): void }, o: { sink?: boolean; viewer?: boolean } = {}) {
  const clock = { now: 1_800_000_000_000 };
  const calls: string[] = [];
  const sink: AskApprovalSink = {
    noteRequest: (sid, command, requestId) => { calls.push(`request ${sid} ${requestId} ${command === CMD ? "cmd" : "other"}`); },
    noteWindow: (sid, requestId) => { calls.push(`window ${sid} ${requestId}`); },
    dropRequest: (sid, requestId, why) => { calls.push(`drop ${sid} ${requestId} ${why}`); },
  };
  const sessions = new SessionStore({ now: () => clock.now });
  const bridge = new ControlBridge(HOOK_TIMEOUT_MS, () => clock.now);
  const intake = new HookIntake(bridge, sessions, () => clock.now, { ...(o.sink === false ? {} : { askApprovals: () => sink }), viewerActive: () => o.viewer === true });
  t.after(() => { bridge.close(); intake.close(); });
  const observe = (name: string, extra: Record<string, unknown> = {}) =>
    intake.observe(JSON.stringify({ session_id: SID, hook_event_name: name, cwd: "/w", transcript_path: "/t.jsonl", ...extra }), NO_TERMINAL, false, clock.now);
  const decide = (command: string) => {
    const outs: object[] = [];
    const detach = intake.decide({ session_id: SID, hook_event_name: "PermissionRequest", cwd: "/w", permission_mode: "default", tool_name: "Bash",
      tool_input: { command }, transcript_path: "/t.jsonl" }, NO_TERMINAL, (x) => outs.push(x));
    const open = bridge.openFor(SID);
    return { outs, detach, requestId: open[open.length - 1]?.requestId };
  };
  return { clock, calls, bridge, intake, observe, decide };
}

test("N3: the approvals see the request and the window; the hook's answer is the same with and without them", (t) => {
  const answers: object[][] = [];
  for (const sink of [true, false]) {
    const r = rig(t, { sink });
    r.observe("UserPromptSubmit");
    const d = r.decide(CMD);
    assert.ok(d.requestId);
    if (sink) assert.deepEqual(r.calls, [`request ${SID} ${d.requestId} cmd`], "a candidate, no window yet");
    r.observe("Notification", { notification_type: "permission_prompt", message: "Claude needs your permission" });
    if (sink) assert.deepEqual(r.calls.slice(1), [`window ${SID} ${d.requestId}`]);
    assert.deepEqual(d.outs, [], "the service answers nothing by itself");
    r.bridge.respond({ id: `c:${SID}`, requestId: d.requestId, action: "allow" }, []);
    answers.push(d.outs);
    if (sink) assert.equal(r.calls.some((c) => c.startsWith("drop")), false, "a yes keeps it");
  }
  assert.deepEqual(answers[0], answers[1], "byte for byte the same answer");
});

test("N9: Esc (the hook dropped) and Stop drop what the session holds; a board viewer counts as the window", (t) => {
  const r = rig(t, { viewer: true });
  r.observe("UserPromptSubmit");
  const d = r.decide(CMD);
  assert.deepEqual(r.calls, [`request ${SID} ${d.requestId} cmd`, `window ${SID} ${d.requestId}`], "the card on the notch is the evidence");
  d.detach?.();
  assert.deepEqual(r.calls.slice(2), [`drop ${SID} ${d.requestId} disconnect`]);
  r.clock.now += 2_000;
  r.observe("Stop");
  assert.ok(r.calls.includes(`drop ${SID} null stop`), JSON.stringify(r.calls));
  // Any other command is reported too (the approvals parse it and keep nothing).
  r.observe("UserPromptSubmit");
  const other = r.decide("npm test");
  assert.ok(r.calls.includes(`request ${SID} ${other.requestId} other`));
});

test("§10.8: the guard's `ask` answer is exact and never `allow`; `none` is `{}`", () => {
  assert.deepEqual(guardAskOutput(), { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "ask",
    permissionDecisionReason: "modularOS: sending a question to another person" } });
  assert.deepEqual(guardPreToolOutput({ kind: "ask" } as never), guardAskOutput());
  assert.deepEqual(guardPreToolOutput(null), {});
  assert.deepEqual(guardPreToolOutput({ kind: "none" } as never), {});
  assert.equal(JSON.stringify(guardPreToolOutput({ kind: "deny" } as never)).includes("\"allow\""), false);
});
