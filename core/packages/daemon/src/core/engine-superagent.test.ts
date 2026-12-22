import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { ENGINE_FRESH_MS, engineAppFile, engineSuperagentSid } from "./engine-superagent";

const NOW = Date.parse("2026-12-22T21:04:10.000Z");
const good = { v: 1, engine: "3.0.0", at: "2026-12-22T21:04:00.000Z", superagent: { open: true, client: "claude", session: "5f0c-1" } };

test("rozmowa superagenta tylko z otwartego, świeżego app.json; wszystko inne = null", async (t) => {
  const home = mkdtempSync(join(tmpdir(), "engine-sa-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  assert.equal(await engineSuperagentSid(home, NOW), null, "bez silnika");
  mkdirSync(dirname(engineAppFile(home)), { recursive: true });
  const read = (o: unknown) => { writeFileSync(engineAppFile(home), typeof o === "string" ? o : JSON.stringify(o)); return engineSuperagentSid(home, NOW); };
  assert.equal(await read(good), "5f0c-1");
  assert.equal(await read({ ...good, superagent: { ...good.superagent, open: false } }), null, "zamknięta");
  assert.equal(await read({ ...good, superagent: { open: true, client: "codex", session: null } }), null, "Codex nie ma sesji");
  assert.equal(await read({ ...good, superagent: null }), null);
  assert.equal(await read({ ...good, at: new Date(NOW - ENGINE_FRESH_MS - 1).toISOString() }), null, "stary plik");
  assert.equal(await read({ ...good, at: "wczoraj" }), null);
  assert.equal(await read({ ...good, v: 2 }), null, "nieznany kształt");
  assert.equal(await read("{"), null);
  assert.equal(await read("null"), null);
});
