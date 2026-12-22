/** WP-3.0 §9: nothing a person reads calls the owl or the superagent "Glauka". The word stays inside: file and type
 *  names, keys, routes, logs. This test reads the string literals of the service and the files of the phone page. */
import test from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";

const src = join(process.env.MC_DAEMON_ROOT ?? join(__dirname, "../.."), "src");

/** Files that still say it, with the reason. An entry that no longer matches must go. */
const ALLOWED: Readonly<Record<string, string>> = {
  "core/judge.ts": "instructions for the reading model, never shown",
  "core/commander.ts": "internal capability name (`name`) and the head of the retired rules file",
  "core/dock-pets.ts": "recognises copies of the owl made before 3.0",
  "core/glauka-files.ts": "README and heads of the old autopilot folder; its recognised first line",
};

/** Lines with a string literal that has the word; comments do not count. */
export function namedLines(text: string): string[] {
  const code = text.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|\s)\/\/.*$/gm, "$1");
  return code.split("\n").filter((l) => /(["'`])(?:(?!\1).)*\bGlauka\b/.test(l) || /^[^=(){}]*\bGlauka\b[^=(){}]*$/.test(l)).map((l) => l.trim());
}

function files(dir: string, out: string[] = []): string[] {
  for (const n of readdirSync(dir)) {
    const p = join(dir, n);
    if (statSync(p).isDirectory()) { if (!["testing", "fixtures", "testdata"].includes(n)) files(p, out); }
    else if (/\.(ts|txt)$/.test(n) && !n.endsWith(".test.ts")) out.push(p);
  }
  return out;
}

test("no text of the service, the board or the phone page says Glauka", () => {
  const hits = new Map<string, string[]>();
  for (const f of files(src)) {
    const lines = namedLines(readFileSync(f, "utf8"));
    if (lines.length) hits.set(relative(src, f), lines);
  }
  assert.deepEqual([...hits].filter(([f]) => !(f in ALLOWED)), []);
  for (const f of Object.keys(ALLOWED)) assert.ok(hits.has(f), `no longer needed in ALLOWED: ${f}`);
});

test("the guard sees a literal and skips comments and internal names", () => {
  assert.equal(namedLines('const a = "Talk to Glauka";').length, 1);
  assert.equal(namedLines("const a = `Glauka spoke`;").length, 1);
  assert.equal(namedLines('// Glauka in a comment\n/* "Glauka" */\nconst b = "glauka.models"; import { GlaukaModels } from "./glauka-model";').length, 0);
});
