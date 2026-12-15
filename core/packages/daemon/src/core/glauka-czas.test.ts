/** Okno Recent z terminem odczytu. WP-SUPERAGENT-CC §16.3 (2.10.0): testy czasu odpowiedzi rozmowy Glauki
 *  (persona w `/api/commander/plan`) zniknęły razem z rozmową. */
import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { RecentPrompts } from "./glauka-recent";
import { PromptsError } from "./glauka-prompts";

test("okno Recent po terminie: 503 recent-slow i bez zapisu w pamięci podręcznej; bez terminu to samo okno", async (t) => {
  const root = mkdtempSync(join(tmpdir(), "mo-recent-termin-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const claude = join(root, "claude");
  mkdirSync(join(claude, "projects"), { recursive: true });
  const now = Date.now();
  writeFileSync(join(claude, "history.jsonl"), [1, 2, 3].map((i) =>
    JSON.stringify({ display: `Ask Nora to review step ${i} of the install page`, pastedContents: {}, timestamp: now - i * 60_000, project: "/Users/x/site", sessionId: `s${i}` })).join("\n") + "\n");
  const logs: string[] = [];
  const recent = new RecentPrompts({ collection: { consent: async () => ({ sources: { claude: true, codex: false }, excluded: [] }) } as never,
    claudeDir: claude, codexDir: join(root, "codex"), size: async () => 10, setSize: async () => {}, log: (e) => logs.push(e) });
  await assert.rejects(recent.get({}, { deadline: Date.now() - 1 }), (e) => e instanceof PromptsError && e.code === "recent-slow" && e.status === 503);
  assert.deepEqual(logs, ["glauka.recent-slow"]);
  const w = await recent.get({});
  assert.equal(w.entries.length, 3);
  assert.match(w.entries[0]!.text, /step 1/);
});
