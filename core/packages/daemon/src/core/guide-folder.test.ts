import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { GUIDE_FOLDER, removeOldLookFiles } from "./guide-folder";

test("stare zrzuty Look znikają, inne pliki zostają, dowiązany folder nietknięty", async (t) => {
  const home = mkdtempSync(join(tmpdir(), "guide-look-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  await removeOldLookFiles(home);
  const state = join(home, GUIDE_FOLDER, ".modularos"), look = join(state, "look");
  mkdirSync(look, { recursive: true });
  for (const n of ["1.png", "1.txt", "mine.png"]) writeFileSync(join(look, n), "x");
  await removeOldLookFiles(home);
  assert.deepEqual(readdirSync(look), ["mine.png"]);

  const other = join(home, "other");
  mkdirSync(other);
  writeFileSync(join(other, "2.png"), "x");
  rmSync(look, { recursive: true });
  symlinkSync(other, look);
  await removeOldLookFiles(home);
  assert.deepEqual(readdirSync(other), ["2.png"]);
});
