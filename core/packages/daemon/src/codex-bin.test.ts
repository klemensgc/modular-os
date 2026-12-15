import test from "node:test";
import assert from "node:assert/strict";
import { codexDefaultBin } from "./codex-bin";

test("Desktop: pierwszeństwo PATH, potem zainicjalizowany Codex w podpisanym pakiecie macOS", async () => {
  const home = "/synthetic", local = home + "/.local/bin/codex";
  const available = new Set([local]);
  const checked: string[] = [];
  const probe = { desktop: true, executable: async (p: string) => available.has(p) || p.startsWith("/Applications/"),
    initialized: async () => true, signed: async (p: string) => { checked.push(p); return p.includes("ChatGPT.app/"); } };
  assert.equal(await codexDefaultBin(home, probe), local);
  assert.deepEqual(checked, []);
  available.clear();
  assert.equal(await codexDefaultBin(home, { ...probe, initialized: async () => false }), null);
  assert.equal(await codexDefaultBin(home, { ...probe, desktop: false }), null);
  assert.deepEqual(checked, []);
  assert.match((await codexDefaultBin(home, probe))!, /ChatGPT[.]app.*CodexCLI[.]app.*codex$/);
  assert.equal(checked.length, 2);
  assert.equal(await codexDefaultBin(home, { ...probe, signed: async () => false }), null);
  assert.equal(await codexDefaultBin(home, { ...probe, signed: async () => { throw new Error("unavailable"); } }), null);
});
