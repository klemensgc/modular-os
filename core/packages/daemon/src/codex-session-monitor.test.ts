import test from "node:test";
import assert from "node:assert/strict";
import { appendFile, mkdir, mkdtemp, rm, symlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { CodexSessionMonitor } from "./codex-session-monitor";
import { SessionStore } from "./session-store";
import { snapshotForStorage } from "./state";
import { asReport, buildCodexDockAgent } from "./core/dock-model";
import { computeMine } from "./core/mine";

const SID = "019a0000-1111-7222-8333-444455556666";
const NOW = Date.parse("2026-11-15T17:00:00Z");
const lifecycle = (type: string, at: number) => JSON.stringify({ timestamp: new Date(at).toISOString(), type: "event_msg", payload: { type } }) + "\n";

async function rig(t: { after(fn: () => void | Promise<void>): void }) {
  const dir = await mkdtemp(join(tmpdir(), "codex-monitor-"));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const day = join(dir, "sessions", "2026", "11", "15");
  await mkdir(day, { recursive: true });
  const file = join(day, `rollout-test-${SID}.jsonl`);
  await writeFile(file, "");
  const sessions = new SessionStore();
  sessions.dispatch({ kind: "session.start", sid: SID, agent: "codex", at: NOW, cwd: "/project", transcriptPath: file, source: "startup" });
  const monitor = new CodexSessionMonitor({ sessions, codexDir: dir });
  t.after(() => monitor.stop());
  return { dir, file, sessions, monitor };
}

test("Codex: odtworzona otwarta rozmowa dostaje nazwę, model i stan z rzeczywistych zdarzeń", async t => {
  const r = await rig(t);
  await writeFile(join(r.dir, "session_index.jsonl"), JSON.stringify({ id: SID, thread_name: "Przegląd widgetu" }) + "\n");
  const restored = new SessionStore();
  restored.dispatch({ kind: "restore", at: NOW + 100, snapshot: JSON.parse(snapshotForStorage(r.sessions.state)) });
  const monitor = new CodexSessionMonitor({ sessions: restored, codexDir: r.dir });
  t.after(() => monitor.stop());
  await appendFile(r.file, lifecycle("task_started", NOW + 1000));
  await appendFile(r.file, JSON.stringify({ timestamp: new Date(NOW + 1100).toISOString(), type: "turn_context", payload: { model: "gpt-6.1-sol" } }) + "\n");
  await monitor.pollOnce();
  const rec = restored.state.sessions[SID];
  assert.equal(rec.title, "Przegląd widgetu");
  assert.equal(rec.model, "gpt-6.1-sol");
  assert.equal(rec.phase, "working");
  assert.equal(rec.phaseSrc, "rollout");
  assert.equal(rec.lastHookAt, NOW, "odczyt pliku nie udaje otrzymanego hooka");
  const a = buildCodexDockAgent(NOW + 2000, rec)!;
  assert.equal(a.group, "working");
  assert.equal(a.name, "Przegląd widgetu");
  assert.equal(a.provider, "codex");
  const mine = computeMine([a], { now: NOW + 2000, hideAfterMs: 4 * 3600_000, flags: () => ({ pinned: false, bell: false }) });
  assert.deepEqual(mine.visible, [a.id], "własna aktywna sesja Codexa nie znika w Others");
  await appendFile(r.file, lifecycle("task_complete", NOW + 70_000));
  await monitor.pollOnce();
  assert.equal(buildCodexDockAgent(NOW + 71_000, restored.state.sessions[SID])!.group, "done");
  await appendFile(r.file, lifecycle("task_started", NOW + 80_000));
  await appendFile(r.file, lifecycle("turn_aborted", NOW + 81_000));
  await monitor.pollOnce();
  assert.equal(buildCodexDockAgent(NOW + 82_000, restored.state.sessions[SID])!.group, "idle", "przerwanie nie jest ukończonym zadaniem");
  const old = buildCodexDockAgent(NOW + 5 * 3600_000, restored.state.sessions[SID])!;
  const quiet = computeMine([old], { now: NOW + 5 * 3600_000, hideAfterMs: 4 * 3600_000, flags: () => ({ pinned: false, bell: false }) });
  assert.deepEqual(quiet.visible, [], "cicha sesja Codexa nadal podlega zwykłemu ukrywaniu");
});

test("Codex: stary plik nie wypiera nowej zgody, a nieznany format nie udaje pracy", async t => {
  const r = await rig(t);
  r.sessions.dispatch({ kind: "codex.permission", sid: SID, agent: "codex", at: NOW + 5000, toolName: "shell" });
  await appendFile(r.file, lifecycle("task_started", NOW + 1000));
  await appendFile(r.file, lifecycle("unknown_new_format", NOW + 9000));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].phase, "waiting");
  assert.equal(r.sessions.state.sessions[SID].phaseSrc, "hook");
  await appendFile(r.file, lifecycle("task_complete", NOW + 10_000));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].phase, "idle");
});

test("Codex: przyrostowy odczyt obsługuje niepełną linię i pomija duży payload narzędzia", async t => {
  const r = await rig(t);
  const line = lifecycle("task_started", NOW + 1000);
  await appendFile(r.file, line.slice(0, 40));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].phase, "idle");
  await appendFile(r.file, line.slice(40));
  await appendFile(r.file, JSON.stringify({ type: "response_item", payload: "x".repeat(300_000) }) + "\n");
  await appendFile(r.file, lifecycle("task_complete", NOW + 9000));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].lastStop?.at, NOW + 9000);
});

test("Codex: brak transcript_path odnajduje tylko plik znanej sesji z dnia jej utworzenia", async t => {
  const r = await rig(t);
  const sessions = new SessionStore();
  sessions.dispatch({ kind: "session.start", sid: SID, agent: "codex", at: NOW, cwd: "/project", source: "startup" });
  const monitor = new CodexSessionMonitor({ sessions, codexDir: r.dir });
  t.after(() => monitor.stop());
  await appendFile(r.file, lifecycle("task_started", NOW + 1000));
  await monitor.pollOnce();
  assert.equal(sessions.state.sessions[SID].phase, "working");
});

test("Codex: ścieżka i symlink poza sessions nie są odczytywane", async t => {
  const r = await rig(t);
  const outside = join(r.dir, `rollout-outside-${SID}.jsonl`);
  await writeFile(outside, lifecycle("task_started", NOW + 1000));
  await rm(r.file);
  await symlink(outside, r.file);
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].phase, "idle");
});

test("Codex: stop podczas odczytu nazwy blokuje późniejsze zdarzenie pracy", async t => {
  const r = await rig(t);
  await writeFile(join(r.dir, "session_index.jsonl"), JSON.stringify({ id: SID, thread_name: "Nazwa" }) + "\n");
  await appendFile(r.file, lifecycle("task_started", NOW + 1000));
  const off = r.sessions.onChange(() => r.monitor.stop());
  t.after(off);
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].title, "Nazwa");
  assert.equal(r.sessions.state.sessions[SID].phase, "idle");
});

test("Codex: osierocona tura cichnie, nowe zdarzenie przywraca pracę bez przesuwania początku", async t => {
  const r = await rig(t);
  await appendFile(r.file, lifecycle("task_started", NOW + 1));
  await r.monitor.pollOnce();
  const now = NOW + 4 * 3600_000;
  const row = () => buildCodexDockAgent(now, r.sessions.state.sessions[SID], 0, r.monitor.lastActivity(SID))!;
  assert.equal(row().group, "idle");
  assert.equal(row().elapsedMs, null);
  await appendFile(r.file, lifecycle("item_completed", now - 1000));
  await r.monitor.pollOnce();
  assert.equal(row().group, "working");
  assert.equal(row().lastActive, now - 1000);
  assert.equal(row().elapsedMs, now - NOW - 1);
  await appendFile(r.file, lifecycle("task_complete", now));
  await r.monitor.pollOnce();
  const restored = new SessionStore();
  restored.dispatch({ kind: "restore", at: now + 1, snapshot: JSON.parse(snapshotForStorage(r.sessions.state)) });
  const monitor = new CodexSessionMonitor({ sessions: restored, codexDir: r.dir });
  t.after(() => monitor.stop());
  await monitor.pollOnce();
  assert.equal(buildCodexDockAgent(now + 1, restored.state.sessions[SID])!.group, "done");
});

const response = (payload: object, at: number) => JSON.stringify({ timestamp: new Date(at).toISOString(), type: "response_item", payload }) + "\n";
const download = { type: "function_call", namespace: "mcp__cua_repl", name: "js", call_id: "download_1",
  arguments: JSON.stringify({ code: "await page.waitForEvent('download')" }) };
const result = (id: string, output = "ok") => ({ type: "function_call_output", call_id: id, output });

test("Codex: po restarcie duży rollout pokazuje nierozstrzygnięte pobranie aż do jego własnego wyniku", async t => {
  const r = await rig(t);
  await appendFile(r.file, "x".repeat(5 * 1024 * 1024) + "\n" + lifecycle("task_started", NOW + 1)
    + response(download, NOW + 2) + response(result("other"), NOW + 3));
  await r.monitor.pollOnce();
  const row = (now: number) => buildCodexDockAgent(now, r.sessions.state.sessions[SID], 0, r.monitor.lastActivity(SID), r.monitor.pendingAction(SID, now))!;
  assert.equal(row(NOW + 10_000).group, "working");
  const later = NOW + 4 * 3600_000;
  const waiting = row(later);
  assert.equal(waiting.group, "needs");
  assert.equal(waiting.certainty, "probable");
  assert.equal(waiting.detail.text, "check in Codex · pending download");
  assert.equal(waiting.elapsedMs, null);
  assert.equal(waiting.pendingCodexAction, NOW + 2);
  const mine = computeMine([waiting], { now: later, hideAfterMs: 1000, flags: () => ({ pinned: false, bell: false }) });
  assert.deepEqual(mine.visible, [waiting.id]);
  await appendFile(r.file, response(result("download_1", "x".repeat(350_000)), later));
  for (let i = 0; i < 5; i++) {
    await r.monitor.pollOnce();
    assert.equal(row(later).group, "idle", "nadrabianie historii nie wskrzesza karty");
  }
});

test("Codex: pytanie asynchroniczne czeka na właściwą odpowiedź, nie na wynik dostarczenia", async t => {
  const r = await rig(t);
  const id = "call_1";
  const ask = { type: "function_call", name: "request_user_input_async", call_id: id, arguments: JSON.stringify({ questions: [{ title: "Pierwsze?" }, { title: "Drugie?" }] }) };
  const reply = (call: string, index: number) => ({ type: "message", role: "user", content: [{ type: "input_text",
    text: "<send_user_message_question_reply>\n" + JSON.stringify([{ questionItemId: JSON.stringify(["request_user_input_async", call, index]), answer: "ok" }]) + "\n</send_user_message_question_reply>" }] });
  await appendFile(r.file, lifecycle("task_started", NOW) + response(ask, NOW + 1) + response(result(id), NOW + 2)
    + response(reply("other", 0), NOW + 3));
  await r.monitor.pollOnce();
  const now = NOW + 6 * 3600_000;
  const row = () => buildCodexDockAgent(now, r.sessions.state.sessions[SID], 0, r.monitor.lastActivity(SID), r.monitor.pendingAction(SID, now))!;
  assert.equal(row().detail.text, "Pierwsze?");
  assert.equal(row().certainty, "certain");
  await appendFile(r.file, response(reply(id, 0), now));
  await r.monitor.pollOnce();
  assert.equal(row().detail.text, "Drugie?");
  await appendFile(r.file, response(reply(id, 1), now + 1));
  await r.monitor.pollOnce();
  assert.equal(row().group, "idle");
  await appendFile(r.file, response({ ...ask, name: "request_user_input" }, now) + lifecycle("turn_aborted", now + 1));
  await r.monitor.pollOnce();
  assert.equal(row().pendingCodexAction, undefined);
});

test("Codex: pytanie bez treści mówi „answer in Codex” (Codex nie przyjmuje odpowiedzi z widgetu)", async t => {
  const r = await rig(t);
  const ask = { type: "function_call", name: "request_user_input", call_id: "call_blank", arguments: JSON.stringify({ questions: [{ title: "   " }] }) };
  await appendFile(r.file, lifecycle("task_started", NOW) + response(ask, NOW + 1));
  await r.monitor.pollOnce();
  const now = NOW + 6 * 3600_000;
  const row = buildCodexDockAgent(now, r.sessions.state.sessions[SID], 0, r.monitor.lastActivity(SID), r.monitor.pendingAction(SID, now))!;
  assert.equal(row.detail.text, "answer in Codex");
  assert.ok((row.pendingCodexAction ?? 0) > 0);
});

test("Codex (WP-GLAUKA-ROZMOWA §5.7, rewizja 17.11): approval_policy never (tryb bez pytań) = bypass; zwykła zgoda = default", async t => {
  const r = await rig(t);
  const ctxLine = (at: number, approval_policy: string) => JSON.stringify({ timestamp: new Date(at).toISOString(), type: "turn_context", payload: { model: "gpt-6.1-sol", approval_policy } }) + "\n";
  await appendFile(r.file, ctxLine(NOW + 1000, "never"));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].permissionMode, "bypassPermissions");
  await appendFile(r.file, ctxLine(NOW + 2000, "on-request"));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].permissionMode, "default");
});

test("Codex: nieznany approval_policy czyści poprzedni tryb, brak pola w częściowej aktualizacji go zachowuje", async t => {
  const r = await rig(t);
  let at = NOW;
  const set = async (settings: object, event = false) => {
    const type = event ? "event_msg" : "turn_context";
    const payload = event ? { type: "thread_settings_applied", thread_settings: settings } : settings;
    await appendFile(r.file, JSON.stringify({ timestamp: new Date(++at).toISOString(), type, payload }) + "\n");
    await r.monitor.pollOnce();
    return r.sessions.state.sessions[SID].permissionMode;
  };
  assert.equal(await set({ approval_policy: "untrusted" }), "default");
  assert.equal(await set({ model: "test-model" }, true), "default");
  assert.equal(await set({ approval_policy: "new-policy" }, true), null);
  assert.equal(await set({ approval_policy: "never" }), "bypassPermissions");
  assert.equal(await set({ approval_policy: { granular: { sandbox_approval: false } } }), null);
  assert.equal(await set({ approval_policy: "on-request" }, true), "default");
  assert.equal(await set({ approval_policy: null }), null);
  assert.equal(JSON.parse(snapshotForStorage(r.sessions.state)).sessions[0].permissionMode ?? null, null);
});

test("Codex 0.165: zbyt długi wynik narzędzia z polem ordinal w nagłówku zamyka pytanie", async t => {
  const r = await rig(t);
  const line = (ordinal: number, at: number, type: string, payload: object) =>
    JSON.stringify({ timestamp: new Date(at).toISOString(), ordinal, type, payload }) + "\n";
  const ask = { type: "function_call", name: "request_user_input", call_id: "call_long", arguments: JSON.stringify({ questions: [{ title: "Which port?" }] }) };
  await appendFile(r.file, line(0, NOW, "event_msg", { type: "task_started" }) + line(1, NOW + 1, "response_item", ask));
  await r.monitor.pollOnce();
  const now = NOW + 6 * 3600_000;
  const row = () => buildCodexDockAgent(now, r.sessions.state.sessions[SID], 0, r.monitor.lastActivity(SID), r.monitor.pendingAction(SID, now))!;
  assert.equal(row().detail.text, "Which port?");
  await appendFile(r.file, line(2, NOW + 2, "response_item", result("call_long", "x".repeat(300_000))));
  await r.monitor.pollOnce();
  assert.equal(row().pendingCodexAction, undefined, "nagłówek z ordinal rozpoznany mimo pominiętej linii");
});

test("Codex: recenzent zgód z pliku sesji (approvals_reviewer w turn_context i thread_settings_applied): user, auto_review, inna wartość = nieznany", async t => {
  const r = await rig(t);
  const ctx = (at: number, payload: Record<string, unknown>) => JSON.stringify({ timestamp: new Date(at).toISOString(), type: "turn_context", payload }) + "\n";
  await appendFile(r.file, ctx(NOW + 100, { model: "gpt-6.1-sol", approval_policy: "on-request", approvals_reviewer: "user" }));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].codexReviewer, "user");
  await appendFile(r.file, JSON.stringify({ timestamp: new Date(NOW + 200).toISOString(), type: "event_msg",
    payload: { type: "thread_settings_applied", thread_settings: { approval_policy: "on-request", approvals_reviewer: "auto_review" } } }) + "\n");
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].codexReviewer, "auto");
  // Wpis bez pola nie zmienia ustalenia; nieznana wartość = nieznany recenzent (karta po karencji, nie cisza).
  await appendFile(r.file, ctx(NOW + 300, { model: "gpt-6.1-sol" }));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].codexReviewer, "auto");
  await appendFile(r.file, ctx(NOW + 400, { model: "gpt-6.1-sol", approvals_reviewer: "someone_else" }));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].codexReviewer, null);
  // Nie trafia na dysk: po odtworzeniu nieznany, dopóki monitor nie przeczyta pliku.
  assert.equal(JSON.parse(snapshotForStorage(r.sessions.state)).sessions[0].codexReviewer, undefined);
});

test("Codex: spóźniony koniec poprzedniej tury nie gasi nowego pytania ani nie odblokowuje terminala", async t => {
  const r = await rig(t);
  const event = (type: string, turn_id: string, offset: number) => JSON.stringify({
    timestamp: new Date(NOW + offset).toISOString(), type: "event_msg", payload: { type, turn_id },
  }) + "\n";
  const ask = { type: "function_call", namespace: "message_user", name: "request_user_input", call_id: "call_ask",
    arguments: JSON.stringify({ questions: [{ question: "Approve work?" }] }) };
  await appendFile(r.file, event("task_started", "one", 1) + event("task_started", "two", 100)
    + response(ask, NOW + 110) + event("task_complete", "one", 120) + event("turn_aborted", "two", 5)
    + event("task_started", "one", 130));
  await r.monitor.pollOnce();
  assert.equal(r.monitor.turnState(SID)?.open, true);
  assert.equal(r.monitor.pendingAction(SID, NOW + 200)?.text, "Approve work?");
  assert.equal(r.sessions.state.sessions[SID].phase, "working");
  assert.equal(r.sessions.state.sessions[SID].turnStartedAt, NOW + 100);
  await appendFile(r.file, event("task_complete", "two", 150) + event("task_started", "two", 145));
  await r.monitor.pollOnce();
  assert.equal(r.monitor.turnState(SID)?.open, false);
  assert.equal(r.monitor.pendingAction(SID, NOW + 200), undefined);
  assert.equal(r.sessions.state.sessions[SID].lastStop?.at, NOW + 150);
});

test("Codex: obrót pliku i utrata źródła odbierają ważność podglądowi, starej aktywności i pytaniu", async t => {
  const r = await rig(t);
  const ask = { type: "function_call", name: "request_user_input", call_id: "ask-secret",
    arguments: JSON.stringify({ questions: [{ question: "sk-" + "Q".repeat(32) }] }) };
  const settings = JSON.stringify({ timestamp: new Date(NOW).toISOString(), type: "turn_context",
    payload: { approvals_reviewer: "auto_review", approval_policy: "never" } });
  await appendFile(r.file, settings + "\n" + lifecycle("task_started", NOW + 1) + response(ask, NOW + 2));
  await r.monitor.pollOnce();
  assert.equal(r.monitor.pendingAction(SID, NOW + 200)?.text, "answer in Codex");
  assert.equal(r.sessions.state.sessions[SID].codexReviewer, "auto");
  const outside = join(r.dir, "other-" + SID + ".jsonl");
  await writeFile(outside, lifecycle("task_complete", NOW + 120));
  await rm(r.file);
  await symlink(outside, r.file);
  await r.monitor.pollOnce();
  assert.equal(r.monitor.rollout(SID), null);
  assert.equal(r.monitor.turnState(SID), null);
  assert.equal(r.monitor.pendingAction(SID, NOW + 200), undefined);
  assert.equal(r.monitor.lastActivity(SID), 0);
  assert.equal(r.sessions.state.sessions[SID].codexReviewer, null);
  assert.equal(r.sessions.state.sessions[SID].permissionMode, null);
  await rm(r.file);
  await writeFile(r.file, lifecycle("task_complete", NOW + 500));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].lastStop?.at, NOW + 500);
  await appendFile(r.file, lifecycle("task_started", NOW + 600).slice(0, -1));
  await r.monitor.pollOnce();
  assert.equal(r.monitor.turnState(SID), null, "niedokończona linia nie wystarcza do zapewnienia bezczynności");
  await appendFile(r.file, "\n");
  await r.monitor.pollOnce();
  assert.equal(r.monitor.turnState(SID)?.open, true);
});

test("Codex: odczyt ogona i nadrabianie długiej historii nie cofają ustawień wątku ani stanu tury", async t => {
  const r = await rig(t);
  const settings = { model: "model-current", approvals_reviewer: "user", approval_policy: "on-request" };
  const ctx = JSON.stringify({ timestamp: new Date(NOW + 1).toISOString(), type: "turn_context",
    payload: { model: "old", approvals_reviewer: "auto_review", approval_policy: "never" } });
  const changed = JSON.stringify({ timestamp: new Date(NOW + 50).toISOString(), type: "event_msg",
    payload: { type: "thread_settings_applied", thread_settings: settings } });
  await appendFile(r.file, ctx + "\n" + lifecycle("task_started", NOW + 2) + "x".repeat(6 * 1024 * 1024) + "\n"
    + changed + "\n" + lifecycle("task_complete", NOW + 100));
  for (let i = 0; i < 5; i++) {
    await r.monitor.pollOnce();
    const rec = r.sessions.state.sessions[SID];
    assert.equal(rec.model, settings.model);
    assert.equal(rec.codexReviewer, "user");
    assert.equal(rec.permissionMode, "default");
    assert.equal(rec.lastStop?.at, NOW + 100);
    assert.equal(rec.phase, "idle");
  }
  assert.equal(r.monitor.turnState(SID)?.startedAt, NOW + 2);
  assert.equal(JSON.parse(snapshotForStorage(r.sessions.state)).sessions[0].codexReviewer, undefined);
});

test("Codex: cztery wielkie historie nie blokują odczytu piątej sesji", async t => {
  const r = await rig(t);
  for (let i = 0; i < 4; i++) {
    const sid = SID.slice(0, -1) + String(i);
    const file = r.file.replace(SID, sid);
    await writeFile(file, "x".repeat(5 * 1024 * 1024) + "\n" + lifecycle("task_started", NOW + 30));
    r.sessions.dispatch({ kind: "session.start", sid, agent: "codex", at: NOW + 10, cwd: "/tmp", source: "startup", transcriptPath: file });
  }
  await appendFile(r.file, lifecycle("task_started", NOW + 50));
  await r.monitor.pollOnce();
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].phase, "working");
});

test("Codex: SessionEnd pozostaje końcem mimo spóźnionego zapisu, resume czyta nową ścieżkę", async t => {
  const r = await rig(t);
  await appendFile(r.file, lifecycle("task_started", NOW + 1));
  await r.monitor.pollOnce();
  r.sessions.dispatch({ kind: "session.end", sid: SID, agent: "codex", at: NOW + 20, reason: "exit" });
  await appendFile(r.file, lifecycle("task_complete", NOW + 25));
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].phase, "ended");
  assert.equal(r.monitor.turnState(SID), null);
  const file = r.file.replace("rollout-test-", "rollout-resumed-");
  await writeFile(file, lifecycle("task_started", NOW + 40));
  r.sessions.dispatch({ kind: "session.start", sid: SID, agent: "codex", at: NOW + 30, source: "resume", cwd: null, transcriptPath: file });
  await r.monitor.pollOnce();
  assert.equal(r.sessions.state.sessions[SID].phase, "working");
  assert.equal(r.monitor.turnState(SID)?.startedAt, NOW + 40);
});

test("Codex (K0-135): samo otwarcie dawnej rozmowy nie odmładza wiersza; nowa tura tak; bez danych o turach liczy się ostatnie zdarzenie", () => {
  const H = 3600_000, sessions = new SessionStore();
  const ev = { sid: SID, agent: "codex" as const };
  const row = (now: number) => buildCodexDockAgent(now, sessions.state.sessions[SID])!;
  sessions.dispatch({ ...ev, kind: "session.start", at: NOW, cwd: "/project", source: "startup" });
  assert.equal(row(NOW + 1000).lastActive, NOW, "jeszcze żadnej tury");
  sessions.dispatch({ ...ev, kind: "prompt", at: NOW + 1000 });
  assert.equal(row(NOW + 2000).lastActive, NOW + 1000);
  sessions.dispatch({ ...ev, kind: "stop", at: NOW + 60_000 });
  sessions.dispatch({ ...ev, kind: "session.start", at: NOW + 8 * H, cwd: "/project", source: "resume" });
  const a = row(NOW + 8 * H + 120_000);
  assert.deepEqual([a.group, a.lastActive, a.ageMs], ["done", NOW + 60_000, 8 * H + 60_000]);
  assert.ok(row(NOW + 50 * H), "bramka 48 h liczy się jak dotąd: od ostatniego zdarzenia");
});

test("Codex: raport zadania z harmonogramu nie czeka na człowieka; zgoda i tura, w której człowiek napisał, tak", async t => {
  const line = (at: number, type: string, payload: object) => JSON.stringify({ timestamp: new Date(at).toISOString(), type, payload }) + "\n";
  const start = (at: number, turn_trigger: string) => line(at, "event_msg", { type: "task_started", turn_attribution: { turn_trigger } });
  const said = (at: number) => line(at, "response_item", { type: "message", role: "user", content: [{ type: "input_text", text: "And the logo?" }],
    internal_chat_message_metadata_passthrough: { content_item_kinds: ["user.text"] } });
  const verdict = (kind: "needs_input" | "needs_decision" | "needs_permission" | "error") => ({ kind, topic: "Weekly links", now: "11 of 20 links; the course needs its accreditation.", question: "Which accreditation?", nudge: "", sig: "1", at: NOW + 60_000 });
  const r = await rig(t);
  const row = (kind: Parameters<typeof verdict>[0]) => {
    const v = verdict(kind);
    return buildCodexDockAgent(NOW + 70_000, r.sessions.state.sessions[SID], 0, 0, undefined, r.monitor.byClock(SID) ? asReport(v) : v)!;
  };
  await appendFile(r.file, start(NOW + 1000, "automation_heartbeat_scheduled") + lifecycle("task_complete", NOW + 50_000));
  await r.monitor.pollOnce();
  assert.equal(r.monitor.byClock(SID), true);
  for (const kind of ["needs_input", "needs_decision"] as const) assert.deepEqual([row(kind).group, row(kind).detail?.text], ["done", verdict(kind).now]);
  for (const kind of ["needs_permission", "error"] as const) assert.equal(row(kind).group, "needs", kind);
  await appendFile(r.file, start(NOW + 51_000, "automation_heartbeat_scheduled") + said(NOW + 52_000) + lifecycle("task_complete", NOW + 53_000));
  await r.monitor.pollOnce();
  assert.equal(r.monitor.byClock(SID), false, "człowiek dopisał się do zadania"); assert.equal(row("needs_input").group, "needs");
  await appendFile(r.file, start(NOW + 54_000, "automation_heartbeat_scheduled") + lifecycle("task_complete", NOW + 55_000) + start(NOW + 56_000, "composer") + said(NOW + 56_100) + lifecycle("task_complete", NOW + 57_000));
  await r.monitor.pollOnce();
  assert.equal(r.monitor.byClock(SID), false, "następna tura należy do człowieka");
});

test("Codex: start zadania z harmonogramu leży daleko przed końcem dużego pliku: mówi o nim blok na końcu raportu", async t => {
  const end = (text: string) => JSON.stringify({ timestamp: new Date(NOW + 60_000).toISOString(), type: "event_msg", payload: { type: "task_complete", last_agent_message: text } }) + "\n";
  const report = "11 of 20.\n\n<heartbeat>\n  <automation_id>weekly</automation_id>\n  <decision>NOTIFY</decision>\n</heartbeat>";
  for (const [text, want] of [[report, true], [`${report}\nWhat does this block mean?`, false], ["Which logo?", false]] as const) {
    const r = await rig(t);
    const pad = JSON.stringify({ timestamp: new Date(NOW + 2000).toISOString(), type: "world_state", payload: { text: "x".repeat(100_000) } }) + "\n";
    await writeFile(r.file, pad.repeat(90) + end(text));
    await r.monitor.pollOnce();
    assert.equal(r.monitor.byClock(SID), want, text.slice(-20));
  }
});
