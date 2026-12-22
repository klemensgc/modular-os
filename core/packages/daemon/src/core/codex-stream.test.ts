import test from "node:test";
import assert from "node:assert/strict";
import { CodexStream, codexEnv } from "./codex-stream";

test("CodexStream: junk is skipped, the last agent message before turn.completed counts, limits cut the stream", () => {
  const s = new CodexStream(1024, 4096);
  assert.ok(s.feed(Buffer.from('{"type":"thread.started"}\nnot json\n[1]\n{"type":"item.completed","item":{"type":"agent_message","text":"a"}}\n{"type":"item.comp')));
  assert.ok(s.feed(Buffer.from('leted","item":{"type":"agent_message","text":"b"}}\n{"type":"turn.completed"}\n{"type":"item.completed","item":{"type":"agent_message","text":"c"}}')));
  assert.deepEqual(s.close(), { threadStarted: true, end: "completed", lastMessage: "b", overflow: false, junk: 2 });
  const long = new CodexStream(16, 4096);
  assert.equal(long.feed(Buffer.from("x".repeat(17))), false);
  assert.equal(long.close().overflow, true);
  const total = new CodexStream(1024, 32);
  assert.equal(total.feed(Buffer.from("{}\n".repeat(11))), false);
});

test("codexEnv: only the short list passes, with a fixed PATH and the marker of a service process", () => {
  const env = codexEnv({ HOME: "/h", LC_ALL: "C", OPENAI_API_KEY: "secret", DYLD_INSERT_LIBRARIES: "/x", PATH: "/evil" }, "/opt/codex/bin/codex");
  assert.deepEqual(env, { HOME: "/h", LC_ALL: "C", PATH: "/opt/codex/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin", MC_MP_CODEX_TASK: "1" });
});
