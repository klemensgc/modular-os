/** `modularos-app sessions` (WP-KARTA-PYTANIA §5) na prawdziwym rdzeniu: na liście są dokładnie te sesje, do których
 *  `POST /api/terminal/send` (`DockCore.terminalSend`) umie wpisać tekst. Atrapy: host terminali, Terminal.app, tabela
 *  procesów, magazyn sesji z hookami. */
import test from "node:test";
import assert from "node:assert/strict";
import { DockCore } from "./dock-core";
import { INPUT_LASTING } from "./input-service";
import { ProcTable } from "./proc-table";
import { SessionStore } from "./session-store";
import { NOW, agent, baseFixture, coreFromFixture, transcript } from "./testing/fixtures";

const sid = (n: number) => `${String(n).repeat(8)}-1111-4222-8333-444444444444`;
const [FREE, WORKS, DRAFT, TERMINAL, ITERM, BACK, SUPER, FOLDER, CODEX] = [1, 2, 3, 4, 5, 6, 7, 8, 9].map(sid);
const HOME = "/Users/x";
/** Sesje w terminalach hosta: numer, pid powłoki terminala, pid agenta. */
const HOSTED = [[FREE, 101, 1001], [WORKS, 102, 1002], [DRAFT, 103, 1003], [SUPER, 104, 1004], [FOLDER, 105, 1005]] as const;
const PS = [
  "    1     0 ??       Ss   10:00 /sbin/launchd",
  ...HOSTED.flatMap(([s, pty, pid], i) => [`${pty} 1 ?? S 10:00 python3 pty-helper.py`, `${pid} ${pty} ttys00${i} S+ 09:00 claude --session-id ${s}`]),
  "  106     1 ??       S    10:00 python3 pty-helper.py",
  `  1006   106 ttys006  S+   09:00 codex resume ${CODEX}`,
  "  500     1 ??       S    10:00 /System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
  `  512   500 ttys010  S+   09:00 claude --session-id ${TERMINAL}`,
  "  600     1 ??       S    10:00 /Applications/iTerm.app/Contents/MacOS/iTerm2",
  `  612   600 ttys011  S+   09:00 claude --session-id ${ITERM}`,
  `  700     1 ??       S    09:00 claude --bg --session-id ${BACK}`,
].join("\n");

async function rig(t: { after(fn: () => void): void }) {
  const project = `${HOME}/projects/app`;
  const cwdOf: Record<string, string> = { [SUPER]: `${HOME}/elsewhere`, [FOLDER]: `${HOME}/modularos-superagent/drafts` };
  const names: Record<string, string> = { [FREE]: "Fix /Users/x/projects/app/secret.ts\nand \u202eship", [WORKS]: "app · API pages", [DRAFT]: "Long " + "x".repeat(200) };
  const info = (s: string, pid: number, over = {}) => agent({ sessionId: s, pid, name: names[s] ?? `Session ${s[0]}`, cwd: cwdOf[s] ?? project, ...over });
  const all = [...HOSTED.map(([s, , pid]) => info(s, pid)), info(TERMINAL, 512), info(ITERM, 612), info(BACK, 700, { kind: "background", shortId: "1a2b3c4d" })];
  const fx = baseFixture("sessions", {
    claude: all,
    // Najświeższa: WORKS (pracuje od 30 s), potem FREE, DRAFT, …
    transcripts: Object.fromEntries(all.map((a, i) => [a.sessionId, transcript({ mtime: NOW - 60_000 - i * 1000, firstUser: "PRIVATE PROMPT", lastAssistant: "PRIVATE ANSWER", turns: 2 })])),
    descendants: Object.fromEntries([...HOSTED.map(([, pty, pid]) => [`${pid}>${pty}`, true]), ["1006>106", true]]),
    hosts: Object.fromEntries(HOSTED.map(([, pty, pid]) => [pid, { app: "Obsidian", appPath: null, tty: null, chain: [pid, pty] }])),
    views: [{ viewNo: 1, active: 1, sessions: [
      ...HOSTED.map(([s, pty], i) => ({ id: i + 1, pid: pty, cwd: project, name: `zsh ${i + 1}`, editorEmpty: s !== DRAFT, claudeSessionId: s })),
      { id: 6, pid: 106, cwd: project, name: "codex", editorEmpty: true },
    ] }],
  });
  const sessions = new SessionStore();
  const procTable = new ProcTable({ run: async () => PS, now: () => NOW });
  const screen = ["──────────", "❯ ", "──────────"];
  const terminalApp = { lastTcc: "ok", listTabs: async () => ({ ok: true, tabs: [] }), focusTab: async () => "focused", openInNewWindow: async () => ({ ok: true, tty: null }), probeTcc: async () => "ok",
    readTab: async () => ({ ok: true, raw: screen.join("\n"), lines: screen, nonEmpty: screen, windowId: 1 }), sendToTab: async () => "sent" };
  const { core, host, registry } = await coreFromFixture(fx, { sessions, procTable, terminalApp: terminalApp as never, guideHome: () => HOME });
  t.after(() => { core.stop(); registry.stop(); });
  await procTable.refresh();
  for (const a of all) sessions.dispatch({ kind: "session.start", sid: a.sessionId, agent: "claude", at: NOW - 60_000, cwd: a.cwd, source: "startup" });
  sessions.dispatch({ kind: "session.start", sid: CODEX, agent: "codex", at: NOW - 60_000, cwd: project, source: "startup", terminal: { mcTerminalId: "obsidian:1:6" } });
  sessions.dispatch({ kind: "proc.sync", at: NOW, sessions: all.map((a) => ({ sid: a.sessionId, pid: a.pid!, tty: null })) } as never);
  sessions.dispatch({ kind: "prompt", sid: WORKS, agent: "claude", at: NOW - 30_000 });
  const terminalOn = (on: boolean) => { (core as unknown as { settingsState: { terminalAppSend: boolean } }).settingsState.terminalAppSend = on; };
  const send = (id: string) => core.terminalSend({ id, text: "hello", mode: "line" }, null);
  return { core, host, sessions, terminalOn, send, all };
}

test("sessions: tylko sesje, do których da się wpisać; superagent i jego folder, tło, iTerm, Terminal.app i Codex spoza terminala hosta poza listą", async (t) => {
  const s = await rig(t);
  const list = await s.core.sessionsForAgent(SUPER);
  assert.deepEqual(list.map((x) => [x.id, x.engine, x.state]), [[WORKS, "claude", "working"], [FREE, "claude", "free"], [DRAFT, "claude", "working"]]);
  s.terminalOn(true);
  assert.deepEqual((await s.core.sessionsForAgent(SUPER)).map((x) => [x.id, x.state]), [[WORKS, "working"], [FREE, "free"], [DRAFT, "working"]], "Terminal.app nie, także z włączonym pisaniem");
  // Superagent nie widzi siebie, choć ktoś inny by go zobaczył (sam folder ma tu zwykły).
  assert.ok((await s.core.sessionsForAgent(FREE)).some((x) => x.id === SUPER));
});

test("sessions: lista i wysyłka mówią to samo — `free` wchodzi, `working` dostaje odmowę, która minie, nieobecne odmowę na stałe", async (t) => {
  const s = await rig(t);
  const state = new Map((await s.core.sessionsForAgent(SUPER)).map((x) => [x.id, x.state]));
  for (const id of [FREE, WORKS, DRAFT, TERMINAL, ITERM, CODEX]) {
    const r = await s.send(id);
    const want = state.get(id);
    if (want === "free") assert.equal(r.outcome, "sent", id);
    else {
      assert.equal(r.outcome, "refused", id);
      assert.equal(INPUT_LASTING.has(r.reason!), want === undefined, `${id}: ${r.reason}`);
    }
  }
  assert.equal((await s.send(WORKS)).reason, "not-idle");
  assert.equal((await s.send(DRAFT)).reason, "draft");
  assert.equal((await s.send(CODEX)).reason, "unsupported");
});

test("sessions: zakończona sesja znika; tytuł w jednym wierszu, bez ścieżek, znaków niewidocznych i treści rozmowy", async (t) => {
  const s = await rig(t);
  const [works, free, draft] = await s.core.sessionsForAgent(SUPER);
  assert.deepEqual([free.project, free.title], ["app", "Fix … and ship"]);
  assert.deepEqual([works.project, works.title], ["app", "API pages"], "projekt nie powtarza się w tytule");
  assert.equal(Array.from(draft.title).length, 80);
  assert.deepEqual(Object.keys(free).sort(), ["engine", "id", "project", "state", "title"]);
  assert.doesNotMatch(JSON.stringify([free, works, draft]), /Users|\/|PRIVATE/);
  s.sessions.dispatch({ kind: "session.end", sid: FREE, agent: "claude", at: NOW, reason: "clear" });
  // Proces z tym numerem w poleceniu żyje dalej (/clear), a sesji już nie ma.
  assert.ok(!(await s.core.sessionsForAgent(SUPER)).some((x) => x.id === FREE));
});

test("sessions: najwyżej 30, najświeższe pierwsze", async (t) => {
  const s = await rig(t);
  const core = s.core as unknown as { listAgents: DockCore["listAgents"]; input: { status: unknown } };
  const row = core.listAgents().find((a) => a.sessionId === FREE)!;
  const id = (i: number) => `${String(i).padStart(8, "0")}-1111-4222-8333-444444444444`;
  core.listAgents = () => Array.from({ length: 40 }, (_, i) => ({ ...row, sessionId: id(i), lastActive: i }));
  core.input.status = () => ({ ready: true, reason: null });
  const list = await s.core.sessionsForAgent(SUPER);
  assert.deepEqual([list.length, list[0].id, list[29].id], [30, id(39), id(10)]);
});
