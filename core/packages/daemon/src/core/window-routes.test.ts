/** Trasy okna (WP-OKNO.md, punkt 3) na prawdziwym rdzeniu tablicy: dokąd prowadzi klik, przejęcie pracy
 *  z udawanym `modularos`, stan silnika i zgodność z przykładami z `testing/window/`. Bez okien, `open` i osascript. */
import { DAEMON_ROOT } from "../testing/daemon-root";
import test from "node:test";
import assert from "node:assert/strict";
import { chmodSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { request } from "node:http";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { SessionStore } from "../session-store";
import type { TerminalRun } from "../terminal-app";
import { agent, baseFixture, coreFromFixture, transcript } from "../testing/fixtures";
import { FakeHost } from "../testing/fake-host";
import type { DockFixture } from "../testing/legacy-collect";
import { EngineApp, engineAppFile, ENGINE_FRESH_MS } from "./engine-superagent";
import { startDockServer, type DockServerHooks } from "./dock-server";
import { PeerGuard } from "./peer-guard";
import { composeSessions, SessionHistory } from "./window-sessions";
import { WindowRoutes, type WindowRoutesOptions } from "./window-routes";
import { WindowSettings } from "./window-settings";

const NOW = Date.parse("2026-12-25T13:20:00.000Z");
/** Prawdziwe foldery spoza folderów tymczasowych: rozmowa ma skąd wznowić. */
const ROOT = DAEMON_ROOT, SITE = join(ROOT, "src"), HOME = dirname(ROOT);
const example = (name: string) => JSON.parse(readFileSync(join(ROOT, "testing/window", `${name}.json`), "utf8")) as Record<string, any>;
const id = (n: number) => `${n.toString(16).padStart(8, "0")}-1111-4222-8333-000000000000`;
const WORK = "3f9a1c77b2e0";
const iso = (at: number) => new Date(at).toISOString();
/** macOS sprawdza każdy świeżo zapisany skrypt przy pierwszym starcie: przy pełnym zestawie naraz to 1,6 s i więcej. */
const settle = async (done: () => boolean) => { for (let i = 0; i < 1500 && !done(); i++) await new Promise((r) => setTimeout(r, 10)); };

interface RigOptions { fx?: Partial<DockFixture>; sessions?: SessionStore; routes?: Partial<WindowRoutesOptions>; terminal?: "ok" | "fails" | null; chatgpt?: boolean; claudeApp?: string[] }

async function rig(t: { after(fn: () => void | Promise<void>): void }, o: RigOptions = {}) {
  const logged: string[] = [];
  const now = { t: NOW };
  const home = mkdtempSync(join(tmpdir(), "okno-trasy-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const put = (file: string, text: string, at = NOW) => { mkdirSync(dirname(file), { recursive: true }); writeFileSync(file, text); utimesSync(file, at / 1000, at / 1000); };
  const lines = (...x: unknown[]) => x.map((l) => JSON.stringify(l)).join("\n") + "\n";
  const disk = {
    claude: (sid: string, cwd: string, at = NOW - 3600_000) => put(join(home, ".claude/projects", cwd.replace(/[^a-zA-Z0-9]/g, "-"), `${sid}.jsonl`), lines(
      { type: "user", sessionId: sid, cwd, entrypoint: "cli", timestamp: iso(at), message: { role: "user", content: "Secret title of mine" } },
      { type: "assistant", sessionId: sid, cwd, timestamp: iso(at), message: { role: "assistant", stop_reason: "end_turn", content: [{ type: "text", text: "All good." }] } }), at),
    codex: (sid: string, cwd: string, app: boolean, at = NOW - 3600_000) => put(join(home, ".codex/sessions/2026/12/24", `rollout-2026-12-24T10-00-00-${sid}.jsonl`), lines(
      { type: "session_meta", payload: { id: sid, cwd, ...(app ? { source: "vscode", originator: "Codex Desktop" } : { source: "cli" }) } },
      { type: "event_msg", timestamp: iso(at), payload: { type: "user_message", message: "Rename the columns" } }), at),
  };
  // Udawany `modularos`: zapisuje wywołanie, wejście i dany plik, odpowiada z pliku o nazwie polecenia.
  const calls = join(home, "calls"), replies = join(home, "replies"), tool = join(home, ".local/bin/modularos");
  mkdirSync(replies); mkdirSync(join(home, "tmp"));
  put(tool, `#!/bin/sh\nname=$(printf '%s' "$*" | tr ' /' '__')\nprintf '%s|%s\\n' "$*" "$(cat)" >> '${calls}'\n[ "$2" = file ] && cp "$5" '${home}/got'\ncat '${replies}'/"$name" 2>/dev/null || cat '${replies}'/"app_$2" 2>/dev/null || echo '{"ok":true}'\n`);
  chmodSync(tool, 0o755);
  const engine = {
    calls: () => { try { return readFileSync(calls, "utf8").trim().split("\n"); } catch { return []; } },
    reply: (cmd: string, r: unknown) => writeFileSync(join(replies, `app ${cmd}`.replace(/[ /]/g, "_")), typeof r === "string" ? r : JSON.stringify(r) + "\n"),
    app: (over: Record<string, unknown> = {}) => put(engineAppFile(home), JSON.stringify({ ...example("app").app ?? example("app"), at: iso(now.t), ...over })),
  };
  const did: string[] = [];
  const opens = o.terminal === null ? null : {
    lastTcc: "not-checked" as const, listTabs: async () => ({ ok: true as const, tabs: [] }), readTab: async () => ({ ok: false as const, error: "notfound" as const }),
    sendToTab: async () => "notfound" as const, probeTcc: async () => "ok" as const,
    focusTab: async (tty: string) => { did.push(`focus ${tty}`); return "focused" as const; },
    openInNewWindow: async () => { throw new Error("okno ma iść osobnymi argumentami"); },
    openRun: async (run: TerminalRun) => { did.push(`open ${run.args.join(" ")} @ ${run.cwd}`); await new Promise((r) => setTimeout(r, 20));
      return o.terminal === "fails" ? { ok: false as const, error: "error" as const } : { ok: true as const, tty: "/dev/ttys009", pid: 777 }; },
  };
  const holders = new Map<string, number>();
  let core: Awaited<ReturnType<typeof coreFromFixture>>["core"] | null = null;
  const routes = new WindowRoutes({ home: HOME, codexDir: join(home, ".codex"), version: "3.4.0", core: () => core, terminal: opens, clients: () => ["claude", "codex"],
    linux: true, host: "spark", now: () => now.t, history: new SessionHistory({ home, codexDir: join(home, ".codex"), now: () => now.t }), engine: new EngineApp({ home, now: () => now.t }),
    settings: new WindowSettings(join(home, "window.json")), open: async (args) => { did.push(`show ${args.join(" ")}`); return true; }, tailscale: async () => true, tmp: join(home, "tmp"),
    log: (event, fields) => { logged.push(`${event} ${JSON.stringify(fields ?? {})}`); },
    threads: async () => new Set(o.claudeApp ?? []), chatgpt: async () => o.chatgpt !== false,
    holders: async (files) => new Map([...files].flatMap((f) => { const pid = [...holders].find(([sid]) => f.includes(sid))?.[1]; return pid ? [[f, pid] as const] : []; })), ...o.routes });
  t.after(() => routes.stop());
  const fx = baseFixture("okno", { now: NOW, lastSuccessAt: NOW - 1000, ...o.fx });
  // Usługa okna nie ma wtyczki Obsidiana: terminale otwiera tylko system.
  const host = new FakeHost([], null);
  host.resumeResult = host.attachResult = { ok: false, status: 404, error: "no view" };
  const c = await coreFromFixture(fx, { host, window: routes, terminalApp: opens, claudeBin: "/bin/claude", codexBin: () => "/bin/codex", ...(o.sessions ? { sessions: o.sessions } : {}),
    openUrl: async (u) => { did.push(`url ${u}`); return true; }, openBundle: async (b) => { did.push(`app ${b}`); return true; },
    claudeThreadUrl: async (sid) => ((o.claudeApp ?? []).includes(sid) ? `claude://thread/${sid}` : null),
    fs: { exists: async () => true, isDir: async (p) => p.startsWith(ROOT) }, now: () => now.t });
  core = c.core;
  t.after(() => c.core.stop());
  const state = (kind: "window" | "browser" = "window") => routes.state(kind, () => c.core.collect() as never) as Promise<Record<string, any>>;
  const row = async (sid: string) => (await state()).sessions.find((r: any) => r.session === sid);
  const click = async (rowId: string) => {
    let app: string | null = null, reason: string | null = null;
    const result = await c.core.focusAgent(rowId, { window: true, resume: true, mayOpen: async () => true, onApp: (a) => { app = a; }, onReason: (r) => { reason = r; } });
    return { result, app, reason };
  };
  /** Prośba do trasy jak w przykładzie z `testing/window/`: ten sam adres, treść, kod i odpowiedź. */
  const play = async (x: { route: string; body: any; status: number; reply: any }, why = x.route) => {
    const r = await routes.post(x.route.split(" ")[1]!, x.body);
    assert.deepEqual([r!.status, r!.body], [x.status, x.reply], why);
  };
  return { home, disk, engine, did, now, holders, routes, fx, state, row, click, put, lines, play, logged };
}

/** Te same trasy przez prawdziwy serwer i ciasteczko okna. */
async function web(t: { after(fn: () => void): void }, routes: WindowRoutes) {
  const errors: string[] = [];
  const server = await startDockServer(0, {} as DockServerHooks, { peerGuard: new PeerGuard({ identify: async () => ({ pid: 1, kind: "human" }) }), windowOnly: true, window: routes,
    windowPage: { html: "", csp: "default-src 'none'" }, telemetry: { routeError: (...a: unknown[]) => { errors.push(JSON.stringify(a)); } } as never });
  t.after(() => server.close());
  let cookie = "";
  const send = (path: string, body: Buffer | string, o: { cut?: number; when?: () => boolean; origin?: boolean; closes?: (yes: boolean) => void } = {}) => new Promise<{ status: number; body: any; cookie: string }>((resolve, reject) => {
    const req = request(`http://127.0.0.1:${server.port}${path}`, { method: "POST", headers: { ...(o.origin === false ? {} : { Origin: `http://127.0.0.1:${server.port}` }), Cookie: cookie, "Content-Length": Buffer.byteLength(body),
      ...(typeof body === "string" ? { "Content-Type": "application/json", "X-MC-Dock": "1" } : { "Content-Type": "application/octet-stream" }) } }, (res) => {
      let text = ""; res.setEncoding("utf8"); o.closes?.(res.headers.connection === "close"); res.on("data", (d) => { text += d; });
      res.on("end", () => resolve({ status: res.statusCode!, body: JSON.parse(text), cookie: String(res.headers["set-cookie"] ?? "").split(";")[0]! }));
    });
    req.on("error", reject);
    if (o.cut === undefined) req.end(body); else { req.write(body.slice(0, o.cut)); void settle(o.when ?? (() => false)).then(() => req.destroy(new Error("strona zamknięta"))); }
  });
  cookie = (await send("/api/window/enter", JSON.stringify({ code: (await send("/api/window/code", '{"for":"window"}', { origin: false })).body.code }))).cookie;
  return { send, errors };
}

test("opens: każda wartość mówi dokładnie to, co robi klik", async (t) => {
  const sessions = new SessionStore();
  const codexLive = (sid: string, terminal?: Record<string, string>) => {
    sessions.dispatch({ kind: "session.start", sid, agent: "codex", at: NOW, cwd: SITE, source: "startup", ...(terminal ? { terminal } : {}) } as never);
    sessions.dispatch({ kind: "prompt", sid, agent: "codex", at: NOW });
  };
  const s = await rig(t, { sessions, claudeApp: [id(5)], fx: {
    claude: [agent({ sessionId: id(1), pid: 1001, cwd: SITE, status: "busy", state: "working" }), agent({ sessionId: id(2), pid: 1002, cwd: SITE }),
      agent({ sessionId: id(3), pid: 1003, cwd: SITE, kind: "background", shortId: "ab12cd34", status: "busy", state: "working" } as never)],
    transcripts: { [id(1)]: transcript({ mtime: NOW }), [id(2)]: transcript({ mtime: NOW }), [id(3)]: transcript({ mtime: NOW }) },
    hosts: { 1001: { app: "Terminal", appPath: null, tty: "/dev/ttys001", chain: [1001] }, 1002: { app: "Claude", appPath: "/Applications/Claude.app", tty: null, chain: [1002] },
      1003: { app: null, appPath: null, tty: null, chain: [1003] }, 1011: { app: "Terminal", appPath: null, tty: "/dev/ttys011", chain: [1011] } } as never } });
  s.disk.claude(id(4), SITE); s.disk.claude(id(5), SITE); s.disk.claude(id(6), "/Users/nobody/gone");
  s.disk.codex(id(7), SITE, true); s.disk.codex(id(8), SITE, false); s.disk.codex(id(9), "/Users/nobody/gone", false);
  codexLive(id(10)); s.disk.codex(id(10), SITE, true, NOW);
  codexLive(id(11), { termProgram: "Apple_Terminal", termSessionId: "w0t0p0:X" }); s.disk.codex(id(11), SITE, false, NOW); s.holders.set(id(11), 1011);
  await s.state();
  await settle(() => s.routes.holder(id(11)) !== undefined);
  const table: [number, string | null, { result: string; app: string | null; reason: string | null }, string[]][] = [
    [1, "terminal", { result: "focused", app: "terminal", reason: "terminal" }, ["focus /dev/ttys001"]],
    [2, "claude-app", { result: "elsewhere", app: "claude", reason: "claude-app" }, ["app com.anthropic.claudefordesktop"]],
    [3, "new-terminal", { result: "opened", app: "terminal", reason: null }, ["open /bin/claude attach ab12cd34 @"]],
    [4, "new-terminal", { result: "opened", app: "terminal", reason: "resumed" }, [`open /bin/claude -r ${id(4)} @ ${SITE}`]],
    [5, "claude-app", { result: "opened", app: "claude", reason: "claude-thread" }, [`url claude://thread/${id(5)}`]],
    [6, null, { result: "gone", app: null, reason: "transcript-gone" }, []],
    [7, "chatgpt-app", { result: "opened", app: "codex", reason: "codex-thread" }, [`url codex://threads/${id(7)}`]],
    [8, "new-terminal", { result: "opened", app: "terminal", reason: "resumed" }, [`open /bin/codex resume ${id(8)} @ ${SITE}`]],
    [9, null, { result: "gone", app: null, reason: "transcript-gone" }, []],
    [10, "chatgpt-app", { result: "opened", app: "codex", reason: "codex-thread" }, [`url codex://threads/${id(10)}`]],
    [11, "terminal", { result: "focused", app: "terminal", reason: "terminal" }, ["focus /dev/ttys011"]],
  ];
  for (const [n, opens, reply, did] of table) {
    const row = await s.row(id(n));
    assert.equal(row?.opens, opens, `opens ${n}`);
    s.did.length = 0;
    const r = await s.click(row.id);
    assert.deepEqual({ ...r, reason: n === 3 ? null : r.reason }, reply, `klik ${n}`);
    assert.deepEqual(s.did.map((x: string, i: number) => (did[i]?.endsWith("@") ? x.slice(0, did[i].length) : x)), did, `droga ${n}`);
  }
  assert.ok((await s.state("browser")).sessions.every((r: any) => r.opens === null), "przeglądarka niczego nie otwiera");
});

test("Codex żyje w terminalu, a haki nie są podłączone: otwarta rozmowa, klik do jej terminala", async (t) => {
  const s = await rig(t, { fx: { hosts: { 1011: { app: "Terminal", appPath: null, tty: "/dev/ttys011", chain: [1011] } } as never } });
  s.disk.codex(id(8), SITE, false);
  s.holders.set(id(8), 1011);
  await s.state();
  await settle(() => s.routes.holder(id(8)) !== undefined);
  const row = await s.row(id(8));
  assert.deepEqual([row.state, row.opens, row.ask], ["idle", "terminal", null]);
  assert.deepEqual(await s.click(row.id), { result: "focused", app: "terminal", reason: "terminal" });
  assert.deepEqual(s.did, ["focus /dev/ttys011"]);
});

test("klik przed pierwszą listą (usługa wstała od nowa): zapisy są czytane, zanim padnie odpowiedź", async (t) => {
  const s = await rig(t, { claudeApp: [id(5)] });
  s.disk.claude(id(4), SITE); s.disk.claude(id(5), SITE);
  assert.equal((await s.click(`c:${id(5)}`)).reason, "claude-thread");
  assert.equal((await s.click(`c:${id(4)}`)).reason, "resumed");
});

test("dwa kliknięcia = jedno okno; żywa rozmowa nigdy nie otwiera się drugi raz", async (t) => {
  const s = await rig(t);
  s.disk.claude(id(4), SITE); s.disk.codex(id(8), SITE, false);
  await s.state();
  for (const n of [4, 8]) {
    s.did.length = 0;
    const both = await Promise.all([s.click(`c:${id(n)}`), s.click(`c:${id(n)}`)]);
    assert.deepEqual(both.map((r) => r.result), ["opened", "opened"]);
    s.now.t += 3000;
    assert.equal((await s.click(`c:${id(n)}`)).result, "focused", "chwilę później: to samo okno na wierzch");
    assert.equal(s.did.filter((x) => x.startsWith("open ")).length, 1, `jedno okno (${n})`);
  }
  // Codex żyje poza tablicą (ktoś trzyma jego plik): sprawdzane tuż przed otwarciem.
  s.disk.codex(id(12), SITE, false, NOW); s.now.t += 10_000; await s.state(); await s.state();
  await settle(() => s.routes.past(id(12)) !== null);
  s.holders.set(id(12), 4242); s.did.length = 0;
  await s.click(`c:${id(12)}`);
  assert.deepEqual(s.did.filter((x) => x.startsWith("open ")), []);
  // `claude agents` milczy, a zapis właśnie się zmienił: może żyć.
  s.fx.feedOk = false; s.disk.claude(id(13), SITE, s.now.t); s.now.t += 10_000; await s.state();
  await settle(() => s.routes.past(id(13)) !== null);
  s.did.length = 0;
  assert.equal((await s.row(id(13))).opens, null);
  await s.click(`c:${id(13)}`);
  assert.deepEqual(s.did, []);
});

test("nieudane okno terminala: `elsewhere` z powodem, nie `opened`; `began` tylko dla rozmów otwartych z okna, raz", async (t) => {
  const bad = await rig(t, { terminal: "fails" });
  bad.disk.claude(id(4), SITE); bad.disk.codex(id(8), SITE, false);
  await bad.state();
  for (const n of [4, 8]) assert.deepEqual(await bad.click(`c:${id(n)}`), { result: "elsewhere", app: null, reason: "no-terminal" });
  assert.deepEqual(bad.engine.calls().filter((c) => c.includes("began")), []);
  const s = await rig(t);
  s.disk.codex(id(8), SITE, false); s.disk.codex(id(7), SITE, true);
  await s.state();
  await s.click(`c:${id(7)}`); await s.click(`c:${id(8)}`); s.now.t += 60_000; await s.click(`c:${id(8)}`);
  await settle(() => s.engine.calls().length > 0);
  assert.deepEqual(s.engine.calls().filter(Boolean), [`app began|${JSON.stringify({ session: id(8), client: "codex", cwd: SITE })}`]);
});

test("przejęcie: prośba, potem okno terminala z gotowym uruchomieniem; drugi klik wyciąga to samo okno", async (t) => {
  const s = await rig(t, { fx: { claude: [agent({ sessionId: id(1), pid: 1001, cwd: SITE })], hosts: { 1001: { app: "Terminal", appPath: null, tty: "/dev/ttys001", chain: [1001] } } as never } });
  const work = (over: Record<string, unknown>) => { s.engine.app({ works: [{ ...example("works").working, id: WORK, session: id(1), ...over }] }); delete (over as any).busy; };
  const take = () => s.routes.post("/api/window/work", { id: WORK, do: "take" });
  work({}); s.engine.reply(`work take ${WORK}`, example("commands").take.output);
  assert.deepEqual(await take(), { status: 200, body: example("posts").take.reply });
  work({ held: "asked" }); s.now.t += 1500; await s.routes.tick();
  assert.deepEqual(s.did.slice(), [], "jeszcze nie gotowa");
  s.engine.reply(`work run ${WORK}`, example("commands").runNotReady.output);
  work({ held: "ready" }); s.now.t += 1500; await s.routes.tick();
  assert.deepEqual(s.did.slice(), [], "`not-ready`: czekamy dalej");
  s.engine.reply(`work run ${WORK}`, example("commands").run.output);
  s.now.t += 1500; await s.routes.tick(); await s.routes.tick();
  const run = example("commands").run.output.run;
  assert.deepEqual(s.did, [`open ${run.args.join(" ")} @ ${run.cwd}`], "jedno okno, argumenty bez zmian");
  assert.equal(s.routes.busy, false);
  work({ held: "ready", open: true }); s.now.t += 1500;
  const before = s.engine.calls().length;
  assert.deepEqual(await take(), { status: 200, body: example("posts").takeOpen.reply });
  assert.equal(s.engine.calls().length, before, "bez nowej prośby");
  assert.equal(s.did.filter((x: string) => x.startsWith("open ")).length, 1);
  for (const act of ["finish", "send"]) assert.deepEqual(await s.routes.post("/api/window/work", { id: WORK, do: act }), { status: 200, body: { ok: true } });
  assert.deepEqual(s.engine.calls().slice(-2), [`app work finish ${WORK}|`, `app work send ${WORK}|`]);
});

test("przejęcie: okno się nie otworzyło → od razu `finish`; cudze `ready` nie otwiera niczego; Mac 501; odmowy z kodami z umowy", async (t) => {
  const s = await rig(t, { terminal: "fails" });
  const work = (over: Record<string, unknown>) => s.engine.app({ works: [{ ...example("works").working, id: WORK, session: null, ...over }] });
  work({ held: "ready" }); await s.routes.tick();
  assert.deepEqual(s.engine.calls(), [], "nie prosiliśmy o tę pracę");
  s.engine.reply(`work take ${WORK}`, { ok: true, held: "asked" }); s.engine.reply(`work run ${WORK}`, example("commands").run.output);
  s.now.t += 1500; work({});
  await s.routes.post("/api/window/work", { id: WORK, do: "take" });
  work({ held: "ready" }); s.now.t += 1500; await s.routes.tick();
  assert.deepEqual(s.engine.calls().slice(-2), [`app work run ${WORK}|`, `app work finish ${WORK}|`]);
  const post = (body: Record<string, unknown>) => s.routes.post("/api/window/work", body);
  const errors = example("errors");
  assert.deepEqual(await post({ id: "../x", do: "take" }), { status: 400, body: errors.badId.reply });
  assert.equal((await post({ id: WORK, do: "rm" }))!.status, 400);
  assert.deepEqual(await post({ id: "000000000000", do: "take" }), { status: 404, body: { ok: false, error: "gone" } });
  for (const [e, k] of [["over", "over"], ["not-yet", "notYet"], ["not-held", "notHeld"]] as const) {
    s.engine.reply(`work send ${WORK}`, { ok: false, error: e });
    assert.deepEqual(await post({ id: WORK, do: "send" }), { status: errors[k].status, body: errors[k].reply });
  }
  s.engine.reply(`work send ${WORK}`, "Traceback: /Users/anna/secret\n");
  assert.deepEqual(await post({ id: WORK, do: "send" }), { status: errors.engine.status, body: errors.engine.reply }, "śmieci zamiast odpowiedzi");
  s.engine.reply(`work send ${WORK}`, example("commands").agent.output);
  assert.equal((await post({ id: WORK, do: "send" }))!.status, 502);
  const slow = Promise.all([post({ id: WORK, do: "finish" }), post({ id: WORK, do: "finish" })]);
  assert.deepEqual((await slow).map((r) => r!.status).sort(), [200, 409], "ta sama praca nie dwa razy naraz");
  const mac = await rig(t, { routes: { linux: false } });
  assert.deepEqual(await mac.routes.post("/api/window/work", { id: WORK, do: "take" }), { status: errors.noTakeOver.status, body: errors.noTakeOver.reply });
});

test("przejęcie: restart usługi przed otwarciem okna nie zostawia pracy bez terminala; okna zamkniętego przez człowieka nie otwiera drugi raz", async (t) => {
  const s = await rig(t), other = "4a9a1c77b2e1", run = example("commands").run.output, opened = `open ${run.run.args.join(" ")} @ ${run.run.cwd}`;
  const works = (held: string) => s.engine.app({ works: [{ ...example("works").working, id: WORK, held }, { ...example("works").working, id: other, held: "ready", open: false }] });
  works("ready"); s.engine.reply(`work run ${WORK}`, run); s.engine.reply(`work run ${other}`, example("commands").runNotReady.output);
  await s.routes.adopt();
  assert.deepEqual([s.did.slice(), s.routes.busy], [[opened], false]);
  // Restart w chwili, gdy silnik dopiero zatrzymywał agenta.
  works("asked"); await s.routes.adopt(); assert.equal(s.did.length, 1);
  works("ready"); s.now.t += 1500; await s.routes.tick();
  assert.deepEqual(s.did, [opened, opened]);
});

test("Wayland: system nie daje wyciągnąć okna terminala, więc wiersz tego nie obiecuje", async (t) => {
  const s = await rig(t, { terminal: null, routes: { terminal: { raises: async () => false } as never }, fx: { claude: [agent({ sessionId: id(1), pid: 1001, cwd: SITE, status: "busy", state: "working" })],
    hosts: { 1001: { app: "Terminal", appPath: null, tty: "/dev/pts/1", chain: [1001] } } as never } });
  assert.equal((await s.row(id(1))).opens, null);
});

test("superagent: Linux otwiera nowe okno z poleceniem silnika, Mac oddaje sprawę silnikowi; rozmowa z okna zgłoszona raz; limit startów", async (t) => {
  const s = await rig(t);
  s.engine.reply("open --from window", example("commands").superagentLinux.output);
  assert.deepEqual(await s.routes.post("/api/window/superagent", {}), { status: 200, body: { ok: true } });
  assert.deepEqual(s.did, ["open /home/ann/.local/bin/claude /superagent @ /home/ann/modularos-superagent"]);
  await s.routes.tick();
  assert.ok(!s.engine.calls().some((c) => c.startsWith("app began")), "numer rozmowy jeszcze nieznany");
  s.fx.claude.push(agent({ sessionId: id(21), pid: 777, cwd: "/home/ann/modularos-superagent" }));
  await s.routes.tick(); await s.routes.tick();
  await settle(() => s.engine.calls().some((c) => c.startsWith("app began")));
  assert.deepEqual(s.engine.calls().filter((c) => c.startsWith("app began")), [`app began|${JSON.stringify({ session: id(21), client: "claude", cwd: "/home/ann/modularos-superagent" })}`]);
  s.engine.reply("open --from window", example("commands").superagentMac.output);
  s.did.length = 0;
  assert.equal((await s.routes.post("/api/window/superagent", {}))!.status, 200);
  assert.deepEqual(s.did, []);
  await s.routes.post("/api/window/superagent", {});
  const over = await s.routes.post("/api/window/superagent", {});
  assert.deepEqual([over!.status, over!.body.error, typeof over!.body.retryAfterMs], [429, "rate-limit", "number"]);
  const bad = await rig(t, { terminal: "fails" });
  bad.engine.reply("open --from window", example("commands").superagentLinux.output);
  assert.deepEqual(await bad.routes.post("/api/window/superagent", {}), { status: 502, body: example("errors").noTerminal.reply });
});

test("notatki i podsumowania: prywatne nigdy, zła ścieżka 400, reszta z silnika bez zmian", async (t) => {
  const s = await rig(t);
  s.engine.reply("note people/ann.md", example("commands").note.output);
  s.engine.reply("note people/nobody.md", { ok: false, error: "gone" });
  s.engine.reply("daily off", example("commands").daily.output);
  assert.deepEqual(await s.routes.note("people/ann.md"), { status: 200, body: example("read").note });
  assert.deepEqual(await s.routes.note("people/nobody.md"), { status: 404, body: example("errors").gone.reply });
  const calls = s.engine.calls().length;
  for (const p of ["private/pay.md", "Private/pay.md"]) assert.deepEqual(await s.routes.note(p), { status: 404, body: { ok: false, error: "gone" } });
  for (const p of [null, "", "../secrets.md", "/etc/passwd.md", "people/../private/pay.md", "people//x.md", "~/x.md", "--help.md", "people/x.txt", "a\\b.md", ".hidden/x.md"]) {
    assert.deepEqual(await s.routes.note(p), { status: 400, body: example("errors").badPath.reply }, String(p));
  }
  assert.equal(s.engine.calls().length, calls, "silnik nie dostał żadnej z tych ścieżek");
  assert.deepEqual(await s.routes.post("/api/window/daily", { on: false }), { status: 200, body: example("posts").daily.reply });
  assert.equal((await s.routes.post("/api/window/daily", { on: "yes" }))!.status, 400);
  assert.equal(await s.routes.post("/api/window/other", {}), null);
});

test("app.json: świeży, stary, sprzed 90 s, uszkodzony, od silnika sprzed 3.4 i brak pliku", async (t) => {
  const s = await rig(t);
  const next = async () => { s.now.t += 1500; return s.state(); };
  const none = await s.state();
  assert.deepEqual([none.engine, none.works, none.delegate, none.base], [{ ok: false, version: null, at: null }, [], null, null]);
  s.engine.app();
  const good = await next();
  assert.equal(good.engine.ok, true);
  assert.ok(good.works.length && good.base && good.delegate);
  assert.deepEqual(good.delegate, { ready: false, why: "ubuntu-userns", allow: [] });
  const at = good.engine.at;
  s.engine.app({ at }); writeFileSync(engineAppFile(s.home), '{"v":1,"works":[');
  const broken = await next();
  assert.deepEqual([broken.engine.at, broken.works, broken.base], [at, good.works, good.base], "uszkodzony: zostaje ostatni znany stan");
  s.now.t = Date.parse(at) + ENGINE_FRESH_MS;
  assert.equal((await next()).engine.ok, false, "sprzed 90 s: silnik milczy");
  assert.deepEqual((await next()).works, good.works, "a jego prace zostają na liście");
  s.now.t += 5000;
  writeFileSync(engineAppFile(s.home), JSON.stringify({ v: 1, engine: "3.3.0", at: iso(s.now.t), superagent: { open: true, client: "claude", session: id(1) }, base: { nodes: 12 } }));
  const old = await next();
  assert.deepEqual([old.engine.ok, old.engine.version, old.works, old.delegate, old.base], [true, "3.3.0", [], null, null]);
});

test("odłożony restart: stoi, gdy pytanie czeka na odpowiedź albo ktoś patrzy na okno", async (t) => {
  let pending = 1, watching = false;
  const { core } = await coreFromFixture(baseFixture("restart"), { startServer: async () => ({ port: 1, close: () => undefined, hasPending: () => false, pending: () => pending, viewerActive: () => watching }) });
  t.after(() => core.stop());
  assert.equal(core.quiet, false, "pytanie czeka");
  pending = 0; watching = true;
  assert.equal(core.quiet, false, "ktoś patrzy");
  watching = false;
  assert.equal(core.quiet, true);
});

/** Kształt wartości: nazwy pól i typy; `null` pasuje do każdego typu, tablica do kształtu pierwszego elementu. */
function same(got: any, want: any, path: string): void {
  if (got === null || want === null) return;
  assert.equal(Array.isArray(got) ? "array" : typeof got, Array.isArray(want) ? "array" : typeof want, path);
  if (Array.isArray(want)) { if (want.length) got.forEach((g: any, i: number) => same(g, want[0], `${path}[${i}]`)); return; }
  if (typeof want !== "object") return;
  assert.deepEqual(Object.keys(got).sort(), Object.keys(want).sort(), path);
  for (const k of Object.keys(want)) same(got[k], want[k], `${path}.${k}`);
}

test("kształt: stan okna i każdy przykład rozmowy, pracy i stanu z `testing/window/` ma te same pola i typy", async (t) => {
  const sessions = new SessionStore();
  const s = await rig(t, { sessions, fx: { claude: [agent({ sessionId: id(1), pid: 1001, cwd: SITE, status: "busy", state: "working" })], transcripts: { [id(1)]: transcript({ mtime: NOW }) },
    hosts: { 1001: { app: "Terminal", appPath: null, tty: "/dev/ttys001", chain: [1001] } } as never } });
  s.disk.claude(id(4), SITE);
  s.disk.claude(id(5), join(HOME, "modularos-superagent"));
  s.engine.app({ ...example("team").app, works: Object.values(example("works")).map(({ busy: _busy, ...w }) => w) });
  // Drugi etap dokłada pola do przykładów pierwszego (WP-OKNO-2.md, punkt 7).
  const more = example("more"), win = Object.fromEntries(Object.entries(example("window")).map(([k, v]: [string, any]) => [k, k === "noCode" ? v
    : { ...v, ...(k === "browser" ? more.browser : more.window), sessions: v.sessions.map((r: any) => ({ ...r, ...more.row })), works: v.works.map((w: any) => ({ ...w, ...more.work })) }]));
  const { brief, ...states } = { brief: await s.routes.brief(), window: await s.state(), browser: await s.state("browser") };
  same(brief, win.noCode, "noCode");
  for (const name of Object.keys(win)) if (name !== "noCode") same(states.window, win[name], `window ← ${name}`);
  same(states.browser, win.browser, "browser");
  assert.deepEqual([states.browser.can, states.browser.sessions.every((r: any) => r.opens === null)], [win.browser.can, true]);
  assert.deepEqual(states.window.can, win.window.can);
  for (const [name, want] of Object.entries(example("sessions"))) for (const r of states.window.sessions) same({ ...r, ask: null }, { ...want, ...more.row, ask: null }, `sessions.${name}`);
  assert.equal(states.window.works.length, Object.keys(example("works")).length);
  Object.entries(example("works")).forEach(([name, want]: [string, any], i) => {
    same(states.window.works[i], { ...want, ...more.work }, `works.${name}`);
    if (!want.held) assert.equal(states.window.works[i].busy, want.busy, `busy ${name}`);
  });
  // Bez ciasteczka: ani jednego tytułu, sprawozdania i nazwy pliku.
  assert.deepEqual(Object.keys(brief).sort(), Object.keys(win.noCode).sort());
  const text = JSON.stringify(brief);
  for (const w of states.window.works) assert.ok(!text.includes(w.title) && !(w.said && text.includes(w.said)));
  for (const f of states.window.base.files) assert.ok(!text.includes(f.path));
  assert.ok(!text.includes("Secret title"));
});

test("pytania: zgoda, pytanie z częściami i pytanie tylko do otwarcia mają kształt z przykładów", async () => {
  const want = example("sessions");
  const base = { cwd: SITE, provider: "claude", group: "needs", closed: false, lastActive: NOW, name: "x", detail: { kind: "question", text: "Which sheet is the right one?" } };
  const ask = (more: Record<string, unknown>) => (composeSessions({ rows: [{ ...base, id: `c:${id(1)}`, sessionId: id(1), ...more }] as never, past: [], home: HOME, now: NOW, skip: [],
    way: () => ({ opens: "terminal", over: false }), project: () => null })[0] as any).ask;
  assert.deepEqual(ask({ permission: { requestId: want.permission.ask.request, tool: "Bash", command: "npm install", description: "Install the packages for Node 22", truncated: false } }), want.permission.ask);
  const q = want.question.ask.parts[0];
  assert.deepEqual(ask({ question: { requestId: want.question.ask.request, steps: 1, text: q.text, multi: false, options: [{ label: "14 January", description: "The day of the event" }, { label: "7 January" }] } }), want.question.ask);
  assert.deepEqual(ask({}), want.elsewhere.ask);
});

// ── Drugi etap: szukanie, ludzie, ustawienia i pliki (WP-OKNO-2.md) ─────────

const DAY = 24 * 3600_000;
/** Zapis z wieloma wiadomościami człowieka, w kształcie z Claude Code. */
const human = (sid: string, cwd: string, ...said: [number, string][]) => said.map(([at, content]) => ({ type: "user", sessionId: sid, cwd, entrypoint: "cli", version: "2.1.332", timestamp: iso(at), origin: { kind: "human" }, message: { role: "user", content } }));

test("wrote: każdy wiersz go ma; praca z laptopa stoi w chwili późniejszej wiadomości człowieka, starszy silnik daje samo `at`", async (t) => {
  const s = await rig(t), works = Object.values(example("works")).map(({ busy: _busy, ...w }) => w);
  const cwd = join(s.home, "modularos-work/3f9a1c77b2e0/files"), [a, b] = [id(31), id(32)];
  for (const [sid, at] of [[a, NOW - 60_000], [b, NOW - DAY]] as const) s.disk.claude(sid, cwd), s.put(join(s.home, ".claude/projects", cwd.replace(/[^a-zA-Z0-9]/g, "-"), `${sid}.jsonl`),
    s.lines({ type: "user", sessionId: sid, cwd, entrypoint: "sdk-cli", version: "2.1.332", timestamp: iso(NOW - 2 * DAY), message: { role: "user", content: "Task" } }, ...human(sid, cwd, [at, "Make it shorter"])));
  s.disk.claude(id(4), SITE);
  const sent = iso(NOW - 3600_000);
  s.engine.app({ works: [{ ...works[0], id: "aaaaaaaaaaa1", session: a, wrote: sent }, { ...works[0], id: "aaaaaaaaaaa2", session: b, wrote: sent }, { ...works[0], id: "aaaaaaaaaaa3", session: null, at: iso(NOW - 5000) }] });
  const r = await s.state();
  assert.deepEqual(r.works.map((w: any) => w.wrote), [iso(NOW - 60_000), sent, iso(NOW - 5000)]);
  assert.deepEqual(r.works.map((w: any) => w.unwritten), [null, "started", "moved"]);
  assert.ok(r.sessions.length && r.sessions.every((x: any) => Date.parse(x.wrote) > 0 && Date.parse(x.wrote) <= Date.parse(x.at)));
});

test("całe zapisy czyta dopiero strona okna: nie start usługi, nie program okna z `?monitor=1` i nie przeglądarka", async (t) => {
  const s = await rig(t), sid = id(4);
  s.put(join(s.home, ".claude/projects", SITE.replace(/[^a-zA-Z0-9]/g, "-"), `${sid}.jsonl`), s.lines(...human(sid, SITE, [NOW - DAY, "The unicorn invoice"]),
    { type: "assistant", sessionId: sid, timestamp: iso(NOW - DAY), message: { role: "assistant", content: [{ type: "text", text: "x".repeat(3e6) }] } }, ...human(sid, SITE, [NOW - 1000, "Thanks"])));
  const history = (s.routes as any).history as SessionHistory;
  await s.routes.brief(); await s.routes.state("window", () => [], true); await s.state("browser");
  await new Promise((r) => setTimeout(r, 60));
  assert.ok(!history.ready && history.bytes < 2e6, String(history.bytes));
  await s.state();
  await settle(() => history.ready);
  assert.ok(history.ready && history.bytes >= 3e6);
  assert.deepEqual((await s.routes.post("/api/window/find", { q: "unicorn" }))!.body, { ok: true, ready: true, hits: [{ id: `c:${sid}`, said: "The unicorn invoice" }] });
});

test("szukanie: `ready` mówi, czy wszystko przeczytane; kształt z przykładów; złe pytanie 400", async (t) => {
  const s = await rig(t);
  s.disk.claude(id(4), SITE);
  assert.deepEqual((await s.routes.post("/api/window/find", { q: "price" }))!.body, { ok: true, ready: false, hits: [] }, "lista jeszcze nieznana");
  await s.state(); await settle(() => (s.routes as any).history.ready);
  const got = await s.routes.post("/api/window/find", { q: "secret" });
  same(got!.body, example("find").hits.reply, "find");
  assert.equal((got!.body as any).hits.length, 1);
  await s.play(example("find").nothing);
  for (const q of [undefined, 7, "", "  ", "x".repeat(501)]) for (const path of ["find", "ask"]) assert.equal((await s.routes.post(`/api/window/${path}`, { q }))!.status, 400, String(q));
});

test("superagent szuka: dostaje rozmowy ze słowami człowieka, a z odpowiedzi zostaje jedno zdanie i tylko wysłane numery; błędy z kodami z umowy", async (t) => {
  const s = await rig(t), x = example("orders").find, sid = "1d7a3b1f-7b2c-4a1f-8b66-2e3a4b5c6d7e";
  s.put(join(s.home, ".claude/projects", SITE.replace(/[^a-zA-Z0-9]/g, "-"), `${sid}.jsonl`), s.lines(...human(sid, SITE, [NOW - 9000, "Put the date on the page."], [NOW - 8000, "14 January, the day of the event."])));
  await s.state();
  s.engine.reply("find", { ...x.output, said: `${x.output.said}\nMore.`, ids: ["c:unknown", ...x.output.ids, ...x.output.ids] });
  await s.play(example("find").ask);
  const [args, input] = s.engine.calls().at(-1)!.split(/\|(.*)/s);
  const sent = JSON.parse(input!);
  assert.equal(args, "app find", "słowa nie idą w argumentach");
  assert.deepEqual(sent, { q: x.input.q, talks: [{ ...x.input.talks[0], cwd: SITE, title: "Put the date on the page.", project: sent.talks[0].project }] });
  for (const [code, name] of [["no-client", "noClient"], ["sign-in", "signIn"], ["limit", "limit"], ["no-answer", "noAnswer"], ["old-client", "oldClient"], ["not-the-app", "noAnswer"]] as const) {
    s.engine.reply("find", { ok: false, error: code });
    await s.play(example("fails")[name], code);
  }
  s.engine.reply("find", "cokolwiek"); await s.play(example("fails").noAnswer, "nie JSON");
  s.engine.reply("find", { ok: true, ids: [] }); await s.play(example("fails").noAnswer, "bez zdania");
  assert.ok(!s.logged.some((l) => /date|price|January/.test(l)), s.logged.join());
});

test("superagent szuka: nowe pytanie kończy stare, a zamknięta strona kończy proces polecenia", async (t) => {
  const s = await rig(t), pids = join(s.home, "pids"), tool = join(s.home, ".local/bin/modularos");
  writeFileSync(tool, `#!/bin/sh\ncat > /dev/null\necho $$ >> '${pids}'\n[ -f '${s.home}/fast' ] && echo '{"ok":true,"said":"Here.","ids":[]}' && exit\nexec sleep 30\n`);
  const running = () => { try { return readFileSync(pids, "utf8").trim().split("\n").map(Number); } catch { return []; } };
  const alive = (pid: number) => { try { process.kill(pid, 0); return true; } catch { return false; } };
  const w = await web(t, s.routes);
  const first = w.send("/api/window/ask", '{"q":"unicorn one"}');
  await settle(() => running().length === 1);
  const second = w.send("/api/window/ask", '{"q":"unicorn two"}', { cut: 99, when: () => running().length === 2 }).catch((e) => e.message);
  assert.deepEqual((await first).body, { ok: false, error: "no-answer" });
  assert.equal(alive(running()[0]!), false, "stare polecenie skończone, zanim ruszy nowe");
  assert.equal(await second, "strona zamknięta");
  await settle(() => running().length === 2 && !alive(running()[1]!));
  assert.deepEqual([running().length, alive(running()[1]!)], [2, false], "zamknięta strona");
  writeFileSync(join(s.home, "fast"), "");
  assert.deepEqual((await w.send("/api/window/ask", '{"q":"unicorn three"}')).body, { ok: true, said: "Here.", ids: [] });
  assert.ok(![...s.logged, ...w.errors].some((l) => l.includes("unicorn")), [...s.logged, ...w.errors].join());
});

test("ustawienia: zapis z okna widać w stanie okna i przeglądarki, a bez ciasteczka nie", async (t) => {
  const s = await rig(t);
  await s.play(example("settings").save);
  assert.deepEqual((await s.state()).settings, example("settings").save.reply.settings);
  assert.deepEqual((await s.state("browser")).settings, example("settings").save.reply.settings);
  assert.ok(!("settings" in await s.routes.brief()));
  assert.deepEqual(await s.routes.post("/api/window/settings", { by: "color" }), { status: 400, body: { ok: false, error: "bad-request" } });
});

test("ludzie: jeden wiersz na osobę; co czeka, co w toku i skąd powód", async (t) => {
  const s = await rig(t);
  const list = async (over: object) => { s.engine.app({ team: [], waiting: [], sent: [], recent: [], ...over }); s.now.t += 5000; return (await s.state()).people; };
  const team = example("team").app, want = example("people");
  const all = await list(team);
  assert.deepEqual([all.network, all.tailscale, all.list.map((p: any) => p.who)], ["ok", false, ["ann", "studio-box", "macbook-air", "tom"]]);
  const by = (p: any, who: string) => p.list.find((x: any) => x.who === who);
  assert.deepEqual(by(all, "studio-box"), want.computer);
  assert.deepEqual(by(all, "tom"), { ...want.asks, online: false }, "osoba spoza `team` nie znika");
  assert.deepEqual(by(all, "macbook-air"), { ...want.yours, online: false });
  // Nieprzeczytana odpowiedź jest ważniejsza niż to, co jeszcze idzie.
  assert.deepEqual(by(all, "ann").last, { ...want.answered.last, id: "ann" });
  const answered = { ...team.sent[0], state: "answered" };
  assert.deepEqual(by(await list({ ...team, sent: [answered] }), "ann"), want.answered);
  const ann = team.team[0], q = { ...team.sent[0], hold: null, why: null };
  const last = async (...sent: object[]) => by(await list({ team: [ann], sent }), "ann").last;
  assert.deepEqual(by(await list({ team: [ann], sent: team.sent }), "ann"), want.old);
  assert.deepEqual(await last({ ...q, state: "opened" }), want.asked.last);
  assert.equal((await last({ ...q, state: "delivered" })).state, "sent");
  assert.equal((await last({ ...q, state: "answered" })).state, "done");
  assert.equal((await last({ ...q, kind: "answer", state: "delivered" })).state, "done", "odpowiedź jest skończona, gdy dojdzie");
  const lost = { ...q, id: "6b7c8d9e0112", kind: "file", text: "offer.pdf", at: "2026-12-22T09:30:00.000Z", state: "undelivered", note: want.lost.last.why, canResend: true };
  assert.deepEqual(await last({ ...q, state: "opened" }, lost, { ...q, state: "approved" }), want.lost.last, "niedostarczone przed resztą");
  const asks = want.asksTwice.needs.map((n: any) => ({ ...n, state: "waiting", from: { slug: "julia", name: "Julia Stone", device: "MacBook Pro" } })).reverse();
  assert.deepEqual(by(await list({ waiting: asks }), "julia").needs, want.asksTwice.needs, "najstarsze najpierw");
  assert.deepEqual(by(await list({ waiting: [{ ...want.file.needs[0], from: { slug: "martin", name: "Martin Lane", device: "MacBook Air" } }] }), "martin"), { ...want.file, online: false });
  assert.equal(by(await list({ waiting: [{ ...asks[0], text: "x".repeat(900) }] }), "julia").needs[0].text.length, 200);
  // Pytanie jeszcze u superagenta i takie, którego nie wysłał: silnik nie ma ich wśród wysłanych.
  const recent = (asked: object) => ({ team: [ann], recent: [{ ...ann, at: q.at, unread: false, last: q.text, asked: { id: q.id, ...asked } }] });
  assert.deepEqual(by(await list(recent({ state: "sending" })), "ann").last, { ...want.asked.last, state: "sending" });
  // Plik czeka na zgodę osoby inaczej niż na sieć.
  const film = (hold: string) => ({ team: [ann], sent: [{ id: "7e8f90a1b2c3", kind: "file", name: "film.mp4", from: ann, to: ann, at: q.at, state: "approved", hold, why: "x" }] });
  assert.deepEqual([by(await list(film("accept")), "ann").last.state, by(await list(film("offline")), "ann").last.state], ["accept", "sending"]);
  const why = "Not sent: your superagent didn't get to it in 3 days.", never = by(await list(recent({ state: "withdrawn", why })), "ann").last;
  assert.deepEqual([never.state, never.why, never.again], ["lost", why, false]);
  // Wspólny komputer po „Stop”: listy z nim zostają, a z listy ludzi znika, dopóki znów nie poprosi.
  const box = { slug: "studio-box", name: "studio-box", device: "studio-box", computer: true };
  assert.deepEqual((await list({ sent: [{ ...q, to: box }], recent: [{ ...box, at: q.at, online: true, unread: false, last: "Hi" }] })).list, []);
  // Bez sieci widać przycisk Tailscale tylko na Macu, który go ma.
  assert.deepEqual(await list({ network: "signed-out" }), { network: "signed-out", tailscale: false, list: [] });
  assert.equal((await list({ network: "no-tailscale" })).network, "no-tailscale", "brak programu to co innego niż wyłączony");
  assert.deepEqual(await list({ network: "needs-approval", alone: true }), { network: "needs-approval", tailscale: false, list: [] }, "`alone` liczy się tylko przy działającej sieci");
  assert.deepEqual(await list({ network: "ok", alone: true }), { network: "ok", alone: true, tailscale: false, list: [] });
  assert.ok(!("alone" in await list({ network: "ok" })), "silnik przed 3.5 nic o tym nie mówi");
  assert.equal((await list({ network: "przyszly" })).network, "signed-out");
  const mac = await rig(t, { routes: { linux: false } });
  mac.engine.app({ network: "signed-out", team: [] });
  assert.equal((await mac.state()).people.tailscale, true);
  assert.equal((await s.state("browser")).people, null);
});

test("ludzie: app.json silnika 3.3 bez `team` i `why` daje listę, a przed pierwszym zapisem silnika jest null", async (t) => {
  const s = await rig(t);
  assert.equal((await s.state()).people, null);
  const { team: _team, network: _network, ...old } = example("team").app;
  s.engine.app({ ...old, sent: old.sent.map(({ why: _why, hold: _hold, ...x }: any) => x), recent: old.recent.map(({ last: _last, ...x }: any) => x) });
  s.now.t += 5000;
  const p = (await s.state()).people;
  assert.deepEqual(p.list.map((x: any) => [x.who, x.needs.length, x.last?.state ?? null]), [["studio-box", 1, null], ["tom", 1, null], ["ann", 0, "new"]]);
  same(p, example("more").window.people, "ludzie z 3.3");
  s.engine.app({ team: undefined, waiting: "x", sent: [null, 7, {}], recent: {} }); s.now.t += 5000;
  assert.deepEqual((await s.state()).people.list, []);
});

test("ludzie: każda prośba to jedno polecenie silnika, a słowa idą wejściem, nie argumentem", async (t) => {
  const s = await rig(t), sends = example("sends");
  for (const [name, call] of [["ask", "app say --from person --to ann|Which price list is current?"], ["answer", "app answer 0a1b2c3d4e5f|Done, all five are paid."],
    ["draft", "app say --from person --to tom --re 0a1b2c3d4e5f|"], ["again", "app resend 6b7c8d9e0112|"], ["forget", "app forget studio-box|"]] as const) {
    await s.play(sends[name]);
    assert.equal(s.engine.calls().at(-1), call, name);
  }
  assert.deepEqual(s.did, []);
  // Bez superagenta w tle silnik oddaje uruchomienie: terminal otwiera usługa.
  s.engine.reply("say --from person --to ann", example("orders").sayStart.output);
  await s.play(sends.ask);
  assert.deepEqual(s.did, ["open /home/ann/.local/bin/claude /superagent app @ /home/ann/modularos-superagent"]);
  const fails = example("fails"), say = "say --from person --to", answer = "answer 0a1b2c3d4e5f";
  for (const [name, cmd, error, note] of [["unknown", `${say} nobody`, "unknown-person"], ["settled", answer, "unknown-id"], ["notSent", answer, "not-sent", fails.notSent.reply.note],
    ["tooLong", `${say} ann`, "too-long"], ["tooMany", `${say} ann`, "rate-limited"]] as [string, string, string, string?][]) {
    s.engine.reply(cmd, { ok: false, error, ...(note ? { note } : {}) });
    await s.play(fails[name], name);
  }
  const calls = s.engine.calls().length;
  for (const body of [{}, { do: "read" }, { do: "wave", who: "ann" }, { do: "ask", who: "--from", text: "x" }, { do: "ask", who: "ann" }, { do: "ask", who: "ann", text: " " }, { do: "ask", who: "Ann Miller", text: "x" }, { do: "answer", id: "0a1b2c3d4e5f" },
    { do: "answer", id: "../x", text: "x" }, { do: "draft", who: "ann", id: "--re" }, { do: "again" }, { do: "forget", who: "a b" }]) assert.equal((await s.routes.post("/api/window/people", body))!.status, 400, JSON.stringify(body));
  assert.equal(s.engine.calls().length, calls, "silnik nie dostał żadnej z nich");
  assert.ok(!s.logged.some((l) => /ann|price|Done/.test(l)), s.logged.join());
});

test("rozmowa z osobą: pola z przykładu, pliki przy odpowiedzi jako osobne wiersze, nigdy ścieżka", async (t) => {
  const s = await rig(t), want = example("person");
  const raw = want.ann.items.map(({ saved, ...i }: any) => ({ ...i, path: saved ? "/home/ann/modularos-received/prices-december.pdf" : null, files: [] }));
  s.engine.reply("thread ann --read", { ok: true, person: { slug: "ann", ...want.ann.person }, items: raw });
  assert.deepEqual((await s.routes.post("/api/window/people", { do: "read", who: "ann" }))!.body, want.ann);
  s.engine.reply("thread peter --read", { ok: true, person: { slug: "peter", ...want.nothingYet.person }, items: [] });
  assert.deepEqual((await s.routes.post("/api/window/people", { do: "read", who: "peter" }))!.body, want.nothingYet);
  raw[1].files = ["/home/ann/modularos-received/plan.pdf"];
  Object.assign(raw[0], { note: "Not delivered.", canResend: true });
  s.engine.reply("thread ann --read", { ok: true, person: { slug: "ann", ...want.ann.person }, items: raw });
  const got = (await s.routes.post("/api/window/people", { do: "read", who: "ann" }))!.body as any;
  assert.deepEqual(got.items.map((i: any) => [i.kind, i.text]).slice(1, 3), [["answer", raw[1].text], ["file", "plan.pdf"]]);
  assert.deepEqual([got.items[0].why, got.items[0].again], ["Not delivered.", true]);
  assert.ok(!JSON.stringify(got).includes("modularos-received"), "strona nie zna ścieżek");
  same(got.items[2], want.ann.items[0], "wiersz pliku");
  s.engine.reply("thread nobody --read", { ok: false, error: "unknown-person" });
  assert.equal((await s.routes.post("/api/window/people", { do: "read", who: "nobody" }))!.status, 404);
});

test("superagent z okna: prośba po numerze i pierwsze słowa trafiają do polecenia silnika", async (t) => {
  const s = await rig(t), o = example("orders"), sends = example("sends");
  s.engine.reply("open --from window 3d4e5f607182", o.openRequest.output);
  s.engine.reply("open --from window", o.openWithText.output);
  await s.play(sends.openRequest); await s.play(sends.openWithText);
  assert.deepEqual(s.engine.calls(), ["app open --from window 3d4e5f607182|", `app open --from window|${JSON.stringify(o.openWithText.input)}`]);
  assert.deepEqual(s.did.map((d) => d.split(" @ ")[0]), [o.openRequest, o.openWithText].map((x) => `open ${x.output.run.args.join(" ")}`));
  for (const [body, error] of [[{ id: "x" }, "bad-id"], [{ id: "--mine" }, "bad-id"], [{ text: " " }, "bad-request"], [{ text: 7 }, "bad-request"], [{ id: "3d4e5f607182", text: "x" }, "bad-request"], [{ text: "x".repeat(4001) }, "too-long"]] as const) {
    assert.deepEqual(await s.routes.post("/api/window/superagent", body), { status: 400, body: { ok: false, error } }, JSON.stringify(body));
  }
});

test("„Show”: plik od osoby tylko z folderu otrzymanych, folder superagenta i Tailscale; nic poza tym", async (t) => {
  const home = mkdtempSync(join(tmpdir(), "okno-pokaz-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const got = join(home, "modularos-received"), sends = example("sends");
  mkdirSync(got); writeFileSync(join(got, "prices.pdf"), "x"); writeFileSync(join(home, "secret.txt"), "x"); symlinkSync(join(home, "secret.txt"), join(got, "link.pdf"));
  const { realpathSync } = await import("node:fs"), real = realpathSync(got);
  for (const linux of [true, false]) {
    const s = await rig(t, { routes: { home, linux } });
    const file = (path: string | null, more = {}) => s.engine.reply("thread ann", { ok: true, person: {}, items: [{ id: "7c8d9e011223", kind: "file", mine: false, path, ...more }] });
    file(join(got, "prices.pdf"));
    await s.play(sends.showFile);
    assert.deepEqual(s.did, [linux ? `show ${real}` : `show -R ${real}/prices.pdf`]);
    for (const [path, more] of [[join(home, "secret.txt"), {}], [join(got, "../secret.txt"), {}], [join(got, "link.pdf"), {}], [join(got, "gone.pdf"), {}], [null, {}], [got, {}], [join(got, "prices.pdf"), { mine: true }]] as const) {
      file(path, more);
      assert.equal((await s.routes.post("/api/window/show", sends.showFile.body))!.status, 404, String(path));
    }
    if (linux) assert.equal((await s.routes.post("/api/window/show", { what: "files" }))!.status, 404, "folderu jeszcze nie ma");
    mkdirSync(join(home, "modularos-superagent/base"), { recursive: true });
    s.did.length = 0;
    await s.play(sends.showFiles);
    if (linux) assert.equal((await s.routes.post("/api/window/show", { what: "tailscale" }))!.status, 400); else await s.play(sends.showTailscale);
    assert.deepEqual(s.did, [`show ${join(home, "modularos-superagent/base")}`, ...(linux ? [] : ["show -a Tailscale"])]);
    for (const body of [{}, { what: "/etc" }, { who: "ann" }, { who: "ann", id: "../x" }, { who: "--x", id: "7c8d9e011223" }, { path: "/etc/passwd" }]) assert.equal((await s.routes.post("/api/window/show", body))!.status, 400, JSON.stringify(body));
    assert.equal(s.did.length, linux ? 1 : 2);
  }
});

test("plik z okna: przez prawdziwy serwer, większy niż zwykłe żądanie; kopia znika, a nazwy i osoby nie ma w dzienniku", async (t) => {
  let free = Infinity;
  const s = await rig(t, { routes: { freeBytes: async () => free } }), w = await web(t, s.routes), tmp = join(s.home, "tmp");
  const bytes = Buffer.alloc(3 * 1024 * 1024, "modular"), url = (who: string, name: string) => `/api/window/file?who=${encodeURIComponent(who)}&name=${encodeURIComponent(name)}`;
  const send = (who: string, name: string, body = bytes) => w.send(url(who, name), body);
  assert.deepEqual(await send("ann", "prices.pdf"), { status: 200, body: { ok: true }, cookie: "" });
  assert.ok(readFileSync(join(s.home, "got")).equals(bytes), "silnik dostał te same bajty");
  assert.match(s.engine.calls().at(-1)!, /^app file --to ann \S*\/modularos-window-\w{6}\/prices\.pdf\|$/);
  const sent = () => /modularos-window-\w{6}\/([^|]*)\|/s.exec(s.engine.calls().join("\n").split("app file").at(-1)!)![1];
  for (const [name, want] of [["../../etc/passwd", "passwd"], ["/tmp/x/a b.txt", "a b.txt"], ["za\u202ełó\u0000ć\u200b.pdf", "załóć.pdf"], ["-rf", "-rf"], [`${"ż".repeat(300)}.pdf`, `${"ż".repeat(118)}.pdf`]]) {
    assert.equal((await send("ann", name!)).status, 200, name); assert.equal(sent(), want);
  }
  assert.equal((await send("ann", "empty.txt", Buffer.alloc(0))).status, 200, "pusty plik też jest plikiem");
  const calls = s.engine.calls().length;
  for (const [who, name] of [["ann", ""], ["ann", ".."], ["ann", "."], ["ann", "x/"], ["ann", "\u0000"], ["--to", "x.pdf"], ["", "x.pdf"], ["../ann", "x.pdf"]]) assert.deepEqual(await send(who!, name!), { status: 400, body: { ok: false, error: "bad-request" }, cookie: "" }, `${who} ${name}`);
  assert.equal((await w.send("/api/window/file", bytes)).status, 400);
  free = 2 * 1024 ** 3;
  const noRoom = await send("ann", "film.mov");
  assert.deepEqual([noRoom.status, noRoom.body], [507, example("fails").noRoom.reply]);
  free = Infinity;
  await assert.rejects(w.send(url("ann", "half-of-it.pdf"), bytes, { cut: 1_000_000, when: () => readdirSync(tmp).length > 0 }));
  await settle(() => !readdirSync(tmp).length);
  assert.equal(s.engine.calls().length, calls, "żaden z nich nie poszedł do osoby");
  s.engine.reply("file", example("orders").fileRefused.output);
  const secret = await send("ann", ".env");
  assert.deepEqual([secret.status, secret.body], [409, example("fails").secretFile.reply]);
  s.engine.reply("file", { ok: false, error: "unknown-person" });
  assert.equal((await send("nobody", "x.pdf")).status, 404);
  assert.deepEqual(readdirSync(tmp), [], "na dysku nie zostało nic");
  assert.equal(s.routes.busy, false);
  assert.ok(![...s.logged, ...w.errors].some((l) => /ann|nobody|\.pdf|\.env|passwd|half/.test(l)), [...s.logged, ...w.errors].join("\n"));
});

test("cofnięty plik: krzyżyk i zamknięte żądanie zatrzymują silnik, a gdy ten już przyjął, odpowiedź mówi, że poszedł", async (t) => {
  const home = mkdtempSync(join(tmpdir(), "okno-cofnij-")), log = join(home, "log"), tool = join(home, "tool"), tmp = join(home, "tmp");
  t.after(() => rmSync(home, { recursive: true, force: true }));
  mkdirSync(tmp);
  // `queued` = silnik przyjął plik i kończy odpowiedź mimo prośby o koniec, jak prawdziwy.
  const slow = (queued: boolean) => { writeFileSync(log, ""); writeFileSync(tool, `#!/bin/sh\ntrap '${queued ? "" : "exit 143"}' TERM\necho start >> '${log}'\ni=0; while [ $i -lt 30 ]; do sleep 0.05; i=$((i+1)); done\necho sent >> '${log}'\necho '{"ok":true}'\n`); chmodSync(tool, 0o755); };
  slow(false);
  const s = await rig(t, { routes: { engine: new EngineApp({ home, tool }), tmp } }), w = await web(t, s.routes), did = () => readFileSync(log, "utf8"), url = "/api/window/file?who=ann&name=wrong.pdf";
  const stop = (who = "ann") => w.send("/api/window/people", JSON.stringify({ do: "stop", who })), started = async () => { await settle(() => did().includes("start")); assert.ok(did().includes("start"), "udawany silnik nie wystartował"); }, ended = async () => { await settle(() => !readdirSync(tmp).length && !s.routes.busy); assert.deepEqual(readdirSync(tmp), []); };
  let sent = w.send(url, Buffer.from("hello"));
  await started();
  assert.equal((await stop("tom")).status, 200); await new Promise((r) => setTimeout(r, 200)); assert.equal(s.routes.busy, true, "cudzy krzyżyk nie rusza tego pliku");
  assert.deepEqual((await stop()).body, { ok: true });
  assert.deepEqual((await sent).body, { ok: false, error: "no-answer" });
  await ended(); assert.equal(did(), "start\n");
  slow(false);
  await assert.rejects(w.send(url, Buffer.from("hello"), { cut: 5, when: () => did().includes("start") }));
  await ended(); assert.equal(did(), "start\n", "zamknięte okno");
  slow(true);
  sent = w.send(url, Buffer.from("hello")); await started(); await stop();
  assert.deepEqual((await sent).body, { ok: true }); assert.equal(did(), "start\nsent\n");
  // W połowie bajtów: do silnika nie idzie nic.
  slow(false);
  let closes = false; // inaczej przeglądarka wysyła resztę w pustkę i nigdy nie czyta odpowiedzi
  const half = w.send(url, Buffer.alloc(3_000_000), { cut: 1_000_000, closes: (yes) => { closes = yes; } });
  await settle(() => readdirSync(tmp).length > 0); await stop(); assert.equal((await half).body.error, "no-answer"); assert.equal(closes, true); await ended(); assert.equal(did(), "");
  assert.deepEqual((await w.send("/api/window/people", '{"do":"stop"}')).status, 400);
});
