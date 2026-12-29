/** Jedna lista rozmów okna (WP-OKNO.md, punkt 3.2) z podstawionych folderów Claude i Codexa. */
import { DAEMON_ROOT } from "../testing/daemon-root";
import test from "node:test";
import assert from "node:assert/strict";
import { appendFileSync, mkdirSync, mkdtempSync, rmSync, truncateSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { makeRequest } from "./control-bridge";
import type { DockAgent } from "./dock-server";
import { rowPermission } from "./mine";
import { composeSessions, doing, plain, SessionHistory, type PastSession, type WindowRow } from "./window-sessions";

const NOW = Date.parse("2026-12-25T13:20:00.000Z");
const DAY = 24 * 3600_000;
/** Prawdziwe foldery spoza folderów tymczasowych (te nie trafiają na listę). */
const ROOT = DAEMON_ROOT, HOME = dirname(ROOT);
const id = (n: number) => `${n.toString(16).padStart(8, "0")}-1111-4222-8333-000000000000`;
const lines = (...o: unknown[]) => o.map((x) => JSON.stringify(x)).join("\n") + "\n";
const iso = (at: number) => new Date(at).toISOString();

function disk(t: { after(fn: () => void): void }) {
  const home = mkdtempSync(join(tmpdir(), "okno-lista-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const put = (file: string, text: string, at: number) => { mkdirSync(dirname(file), { recursive: true }); writeFileSync(file, text); utimesSync(file, at / 1000, at / 1000); return file; };
  const claude = (sid: string, cwd: string, at: number, o: { entry?: string; side?: boolean; title?: string; said?: string } = {}) =>
    put(join(home, ".claude/projects", cwd.replace(/[^a-zA-Z0-9]/g, "-"), `${sid}.jsonl`), lines(
      { type: "user", sessionId: sid, cwd, entrypoint: o.entry ?? "cli", isSidechain: o.side === true, timestamp: iso(at - 60_000), message: { role: "user", content: "Fix the Safari login" } },
      ...(o.title ? [{ type: "ai-title", aiTitle: o.title, sessionId: sid }] : []),
      { type: "assistant", sessionId: sid, cwd, timestamp: iso(at), message: { role: "assistant", stop_reason: "end_turn", content: [{ type: "text", text: o.said ?? "The website now clears the old cookie.\n\nMore." }] } }), at);
  const codex = (sid: string, cwd: string, at: number, meta: Record<string, unknown>, day = "2026/12/24") =>
    put(join(home, ".codex/sessions", day, `rollout-2026-12-24T10-00-00-${sid}.jsonl`), lines(
      { type: "session_meta", timestamp: iso(at - 60_000), payload: { id: sid, cwd, ...meta } },
      { type: "event_msg", timestamp: iso(at - 50_000), payload: { type: "user_message", message: "Check the Monday totals" } },
      { type: "event_msg", timestamp: iso(at), payload: { type: "task_complete", last_agent_message: "Two old formulas counted Monday twice." } }), at);
  return { home, put, claude, codex, history: () => new SessionHistory({ home, codexDir: join(home, ".codex"), now: () => NOW }) };
}

const DESKTOP = { source: "vscode", originator: "Codex Desktop" };
const compose = (past: PastSession[], rows: WindowRow[] = [], skip: string[] = []) => composeSessions({ rows, past, home: HOME, now: NOW, skip,
  way: (rowId) => ({ opens: rowId.startsWith("p:") ? "terminal" : "new-terminal", over: !rows.some((r) => r.id === rowId) }), project: () => null });

test("lista: Claude i Codex, każda rozmowa raz, najnowsze najpierw; bez pomocników, przebiegów bez człowieka, prac z laptopa, starszych niż 30 dni i folderów tymczasowych", async (t) => {
  const d = disk(t);
  const site = join(ROOT, "src"), numbers = join(ROOT, "hooks");
  d.claude(id(1), site, NOW - 3600_000, { title: "Safari login fix" });
  d.claude(id(2), site, NOW - 1000, { entry: "sdk-cli" });
  d.claude(id(3), site, NOW - 1000, { side: true });
  d.claude(id(4), join(HOME, "modularos-work/3f9a1c77b2e0/files"), NOW - 1000);
  d.claude(id(5), site, NOW - 31 * DAY);
  d.claude(id(6), "/private/tmp/x", NOW - 1000);
  d.claude(id(7), join(HOME, "modularos-superagent"), NOW - 7200_000);
  d.put(join(d.home, ".claude/projects", site.replace(/[^a-zA-Z0-9]/g, "-"), id(1), "subagents/agent-a1b2.jsonl"), "{}\n", NOW);
  d.codex(id(17), numbers, NOW - 60_000, DESKTOP);
  // Wznowiona wczoraj, a plik leży pod dniem pierwszej tury sprzed miesięcy.
  d.codex(id(18), numbers, NOW - DAY, { source: "cli" }, "2026/08/01");
  d.codex(id(19), numbers, NOW - 1000, { source: "exec" });
  d.codex(id(20), numbers, NOW - 1000, { source: { subagent: { thread_spawn: {} } } });
  d.put(join(d.home, ".codex/session_index.jsonl"), lines({ id: id(17), thread_name: "Monday totals" }), NOW);
  const got = compose(await d.history().list());
  assert.deepEqual(got.map((r) => r.session), [id(17), id(1), id(7), id(18)]);
  assert.deepEqual(got[0], { id: `c:${id(17)}`, session: id(17), project: "hooks", folder: "~/daemon/hooks", title: "Monday totals", client: "codex", superagent: false,
    state: "over", line: "Two old formulas counted Monday twice.", at: iso(NOW - 60_000), wrote: iso(NOW - 120_000), unwritten: "started", opens: "new-terminal", ask: null });
  assert.equal(got[1]!.title, "Safari login fix");
  assert.equal(got[1]!.line, "The website now clears the old cookie.");
  assert.deepEqual([got[2]!.superagent, got[2]!.project, got[2]!.folder], [true, null, "~/modularos-superagent"]);
});

test("lista: żywy wiersz i zapis tej samej rozmowy to jeden wiersz; terminal ma pierwszeństwo przed `c:`; rozmowa z folderu tymczasowego tylko, gdy czeka", async (t) => {
  const d = disk(t);
  const cwd = join(ROOT, "src");
  d.claude(id(1), cwd, NOW - 60_000, { title: "Launch page" });
  const row = (o: Partial<DockAgent>): WindowRow => ({ id: `c:${id(1)}`, sessionId: id(1), name: "Launch page", cwd, provider: "claude", group: "working", closed: false,
    lastActive: NOW - 1000, detail: { kind: "tool", text: "Read src/a.ts" }, ...o } as unknown as WindowRow);
  const past = await d.history().list();
  const one = compose(past, [row({}), row({ id: "p:0:1" })]);
  assert.deepEqual(one.map((r) => [r.id, r.state, r.line, r.opens]), [["p:0:1", "working", "Reading files", "terminal"]]);
  const temp = { sessionId: id(9), id: `c:${id(9)}`, cwd: "/private/tmp/x" };
  assert.equal(compose([], [row(temp)]).length, 0);
  const asks = compose([], [row({ ...temp, group: "needs", detail: { kind: "question", text: "Which sheet is the right one?" } as never })]);
  assert.deepEqual(asks.map((r) => [r.state, r.line, r.ask]), [["needs", null, { kind: "open", text: "Which sheet is the right one?" }]]);
  assert.equal(compose([], [row({ cwd: join(HOME, "modularos-work/3f9a1c77b2e0/files"), group: "needs" })]).length, 0, "praca z laptopa ma własny wiersz");
  assert.equal(compose([], [row({})], [cwd]).length, 0, "folder roboczy samej usługi");
});

test("zgoda: plik, zmiana i adres zwykłymi wierszami; nieznane narzędzie w całości; niewidoczne znaki i za długa treść bez „Allow”", () => {
  const ask = (tool: string, input: Record<string, unknown>) => {
    const request = makeRequest({ hook_event_name: "PreToolUse", session_id: id(1), tool_name: tool, tool_input: input } as never);
    const row = { id: `c:${id(1)}`, sessionId: id(1), name: "Launch page", cwd: join(ROOT, "src"), provider: "claude", group: "needs", closed: false, lastActive: NOW, detail: { kind: "confirm", text: "allow?" }, request, permission: rowPermission(request) } as unknown as WindowRow;
    const { text, cut } = compose([], [row])[0]!.ask as { text: string; cut: boolean };
    return { text, cut };
  };
  assert.deepEqual(ask("Write", { file_path: "/w/a.md", content: "# Plan\n\n\"One\"\n" }), { text: '/w/a.md\n\n# Plan\n\n"One"\n', cut: false });
  assert.deepEqual(ask("Edit", { file_path: "/w/a.md", old_string: "a\nb", new_string: "c", replace_all: true }), { text: "/w/a.md\nEvery place it appears:\n\n-a\n-b\n+c", cut: false });
  assert.deepEqual(ask("WebFetch", { url: "https://example.com/a?b=1", prompt: "Read it" }), { text: "https://example.com/a?b=1", cut: false });
  assert.equal(ask("Bash", { command: "npm install" }).text, "npm install");
  assert.equal(ask("mcp__mail__send", { to: "ann" }).text, '{\n  "to": "ann"\n}');
  assert.match(ask("Write", { file_path: "/w/a.md", content: "x", mode: "0777" }).text, /"mode": "0777"/, "pole, którego nie umiemy pokazać, zostaje widoczne");
  assert.deepEqual([ask("Write", { file_path: "/w/a.md", content: "x".repeat(9000) }).cut, ask("Bash", { command: "echo \u202e abc" }).cut, ask("Bash", { command: "echo \u200b" }).cut], [true, true, true]);
});

test("zgoda, którą trzyma już terminal: zdanie z zapisu rozmowy, nigdy surowe „permission prompt”", async (t) => {
  const d = disk(t), cwd = join(ROOT, "src");
  const file = d.claude(id(1), cwd, NOW - 60_000);
  appendFileSync(file, lines({ type: "assistant", sessionId: id(1), cwd, timestamp: iso(NOW - 1000), message: { role: "assistant", content: [{ type: "tool_use", id: "t1", name: "Bash", input: { command: "npm install", description: "Install the packages" } }] } }));
  const row = (sid: string, detail: object): WindowRow => ({ id: `p:${sid}`, sessionId: sid, name: "x", cwd, provider: "claude", group: "needs", closed: false, lastActive: NOW, detail } as unknown as WindowRow);
  const past = await d.history().list(), text = (r: WindowRow) => (compose(past, [r]).find((x) => x.session === r.sessionId)!.ask as { text: string }).text;
  assert.equal(text(row(id(1), { kind: "asked", text: "permission prompt" })), "It's waiting for your yes in its terminal: Install the packages");
  assert.equal(text(row(id(1), { kind: "confirm", text: "allow $ npm install?" })), "It's waiting for your yes in its terminal: Install the packages");
  assert.equal(text(row(id(2), { kind: "asked", text: "permission prompt" })), "It's waiting for your yes in its terminal.");
  assert.equal(text(row(id(2), { kind: "asked", text: "Shall I go on" })), "Shall I go on");
});

test("nazwa rozmowy z samego polecenia to jego słowa; ustawienia nie są nazwą", async (t) => {
  const d = disk(t), cwd = join(ROOT, "src");
  const talk = (n: number, ...texts: string[]) => d.put(join(d.home, ".claude/projects", cwd.replace(/[^a-zA-Z0-9]/g, "-"), `${id(n)}.jsonl`),
    lines(...texts.map((content) => ({ type: "user", sessionId: id(n), cwd, entrypoint: "cli", timestamp: iso(NOW - 1000 * n), message: { role: "user", content } }))), NOW - 1000 * n);
  const cmd = (name: string, args = "") => `<command-message>${name}</command-message>\n<command-name>/${name}</command-name>\n<command-args>${args}</command-args>`;
  talk(1, cmd("brief", "oferta dla Marka")); talk(2, cmd("brief")); talk(3, cmd("brief"), "Zrób ofertę");
  talk(4, cmd("model", "opus"), "<local-command-stdout>Set model to opus</local-command-stdout>");
  assert.deepEqual(compose(await d.history().list()).map((r) => r.title), ["brief: oferta dla Marka", "brief", "Zrób ofertę", null]);
});

test("lista: zdanie na wierszu to zwykłe słowa, nigdy polecenie ani hasło", () => {
  assert.deepEqual(["$ npm install", "Edit main.ts", "Grep foo", "/deploy", "mcp · x", "Bash", "thinking"].map(doing),
    ["Running a command", "Editing files", "Searching files", "Using a skill", "Using a tool", "Using a tool", "Thinking"]);
  assert.equal(plain("\n## **Done**: `x` works\nmore"), "Done: x works");
  assert.equal(plain("token " + "ghp_" + "a1B2c3D4e5".repeat(4)), null);
  assert.equal([...plain("a".repeat(500))!].length, 200);
});

test("lista: 500 rozmów i duże zapisy: pierwsza odpowiedź poniżej 1 s, następne poniżej 50 ms, plik czytany tylko na początku i końcu", async (t) => {
  const d = disk(t);
  const cwd = join(ROOT, "src");
  for (let n = 0; n < 400; n++) d.claude(id(1000 + n), cwd, NOW - n * 60_000, { title: `Claude ${n}` });
  for (let n = 0; n < 100; n++) d.codex(id(5000 + n), cwd, NOW - n * 90_000, DESKTOP);
  // Rzadkie pliki po 1 GB: przeczytanie choć jednego w całości nie zmieściłoby się w sekundzie.
  for (let n = 0; n < 5; n++) { const f = d.claude(id(9000 + n), cwd, NOW - 1000, { title: `Big ${n}` }); truncateSync(f, 1024 ** 3); utimesSync(f, NOW / 1000 - 1, NOW / 1000 - 1); }
  let now = NOW;
  const h = new SessionHistory({ home: d.home, codexDir: join(d.home, ".codex"), now: () => now });
  const t0 = performance.now();
  const first = await h.list();
  const t1 = performance.now();
  assert.ok(first.length >= 500, String(first.length));
  assert.ok(t1 - t0 < 1000, `pierwsza: ${Math.round(t1 - t0)} ms`);
  now += 60_000; // przegląd plików jest już stary: idzie w tle, odpowiedź na niego nie czeka
  const t2 = performance.now();
  const rows = compose(await h.list());
  const t3 = performance.now();
  assert.equal(rows.length, 500);
  assert.ok(t3 - t2 < 50, `następna: ${Math.round(t3 - t2)} ms`);
  t.diagnostic(`pierwsza ${Math.round(t1 - t0)} ms, następna ${(t3 - t2).toFixed(1)} ms`);
});

test("lista: zamknięte uruchomienie bez nazwy i bez zapisu na dysku nie ma wiersza; nazwane i żywe zostają", () => {
  const row = (n: number, name: string, closed: boolean): WindowRow => ({ id: `c:${id(n)}`, sessionId: id(n), name, group: "idle", cwd: "/w/shop", closed, lastActive: NOW - 1000 } as never);
  const got = compose([], [row(1, "shop · terminal", true), row(2, "Monday totals", true), row(3, "shop · terminal", false)]);
  assert.deepEqual(got.map((r) => r.session).sort(), [id(2), id(3)].sort());
});
