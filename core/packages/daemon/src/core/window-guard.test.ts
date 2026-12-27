/** Ochrona okna (WP-OKNO.md, punkt 3.6): każda trasa usługi przy `MC_DOCK_WINDOW=1`. Spis tras bierze się
 *  z kodu serwera, więc nowa trasa bez wiersza w tabeli wywraca test. */
import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { request } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { startDockServer, ROUTINE_OPS, type DockServerHooks, type DockServerOptions } from "./dock-server";
import { AGENT_ROUTE_PREFIX } from "./agent-routes";
import { FOLLOW_ROUTES } from "./follow-routes";
import { GUARDED_ROUTES, MULTIPLAYER_ROUTE_PREFIX, PeerGuard, type PeerInfo, type PeerKind } from "./peer-guard";
import { R3_C1_ROUTES } from "./r3-c1-routes";
import { TIDY_ROUTES } from "./tidy-routes";
import { isWindowProgram, WINDOW_CODE_MS, WindowAccess } from "./window-guard";
import type { WindowApi } from "./window-routes";
import { SECRETS_ROUTE_SET } from "../secrets/routes";

const SECRET_TITLE = "Tajny tytuł rozmowy";
/** Otwarte bez ciasteczka. */
const OPEN = ["GET /window", "GET /window/enter", "GET /api/health", "GET /api/capabilities", "GET /api/window",
  "POST /api/window/code", "POST /api/window/enter"];
/** Własna ochrona, bez zmian przy oknie. */
const OWN = ["/hook/observe", "/hook/observe-lite", "/hook/decide", "/hook/superagent-prompt", "/hook/superagent-stop", "/api/hooks/request"];
/** Odczyty tylko dla okna. */
const CLOSED_GET = ["/api/agents", "/api/projects", "/api/sessions", "/api/settings", "/api/config", "/api/pets", "/api/remote/sync",
  "/api/input/c:12345678", "/assets/pet/x/sheet", "/assets/inter-tight.ttf", "/nieznana"];
/** Wszystko, co coś robi. */
const CLOSED_POST = [
  "/api/window/work", "/api/window/superagent", "/api/window/daily", "/api/window/settings", "/api/window/find", "/api/window/ask",
  "/api/window/people", "/api/window/show", "/api/window/file",
  "/api/commander/plan", "/api/commander/send", "/api/commander/transcribe", "/api/glauka/models", "/api/glauka/card",
  "/api/viewer", "/api/terminal/send", "/api/respond", "/api/retry", "/api/focus", "/api/nudge", "/api/master",
  "/api/archive", "/api/unarchive", "/api/preview", "/api/resume", "/api/close", "/api/close/undo", "/api/watch",
  "/api/agents/mute", "/api/alarm/ack", "/api/pin", "/api/answer", "/api/permission", "/api/focus-tab",
  "/api/focus-mode", "/api/workflow-ends/seen", "/api/away/ack", "/api/follow", "/api/follow/clear", "/api/focus-group",
  "/api/dismiss", "/api/tidy", "/api/spawn", "/api/interrupt", "/api/projects/add", "/api/projects/remove",
  "/api/projects/rename", "/api/projects/group", "/api/projects/group/update", "/api/projects/assign",
  "/api/config", "/api/settings",
  "/api/routines/list", "/api/routines/detect", "/api/routines/approve", "/api/routines/create", "/api/routines/dismiss",
  "/api/routines/update", "/api/routines/delete", "/api/routines/run", "/api/routines/snooze", "/api/routines/import",
  "/api/routines/forget", "/api/routines/exclude",
];

const peer = (kind: PeerKind): PeerInfo => ({ pid: kind === "unknown" ? null : 4242, kind, ...(kind === "unknown" ? { reason: "no-match" as const } : {}) });

function hooks(did: string[]): DockServerHooks {
  const act = (name: string) => async () => { did.push(name); return undefined as never; };
  return { listAgents: () => [], focusAgent: (_id, o) => { did.push(o?.window ? "focus z okna" : "focus"); return "focused"; }, master: () => ({ judge: false, nudges: false }),
    setMaster: async () => { did.push("master"); return { judge: false, nudges: false }; }, nudgeAction: () => { did.push("nudge"); return true; },
    spawnAgent: act("spawn"), resumeAgent: act("resume"), interruptAgent: act("interrupt"), closeAgents: act("close"), terminalSend: act("send"),
  } as DockServerHooks;
}

const api: WindowApi = {
  brief: async () => ({ ok: true, in: null }),
  state: async (kind) => ({ ok: true, in: kind, title: SECRET_TITLE }),
  note: async () => ({ status: 200, body: { ok: true, text: SECRET_TITLE } }),
  post: async (path) => (path === "/api/window/daily" ? { status: 200, body: { ok: true, daily: false } } : null),
  file: async () => { throw new Error("plik przeszedł przez bramkę"); },
};

interface Reply { status: number; text: string; body: any; headers: Record<string, string | string[] | undefined> }
interface Ask { method?: string; body?: unknown; cookie?: string; origin?: string | null; headers?: Record<string, string> }

async function serve(t: { after(fn: () => void): void }, options: Partial<DockServerOptions> = {}) {
  const did: string[] = [];
  let kind: PeerKind = "human";
  const guard = new PeerGuard({ identify: async () => peer(kind) });
  const server = await startDockServer(0, hooks(did), { peerGuard: guard, windowOnly: true, window: api,
    windowPage: { html: "<title>modularOS</title>", csp: "default-src 'none'" }, ...options });
  t.after(() => server.close());
  const own = `http://127.0.0.1:${server.port}`;
  // `node:http`, nie `fetch`: `fetch` nie pozwala samemu decydować o `Origin`, `Cookie` i `Sec-Fetch-Site`.
  const ask = (path: string, a: Ask = {}) => new Promise<Reply>((resolve, reject) => {
    const method = a.method ?? (a.body === undefined ? "GET" : "POST");
    const req = request(own + path, { method, headers: {
      ...(method === "GET" ? {} : { "Content-Type": "application/json", "X-MC-Dock": "1" }),
      ...(a.origin === null || (a.origin === undefined && method === "GET") ? {} : { Origin: a.origin ?? own }),
      ...(a.cookie ? { Cookie: a.cookie } : {}), ...(a.headers ?? {}) } }, (res) => {
      let text = "";
      res.setEncoding("utf8");
      res.on("data", (d) => { text += d; });
      res.on("end", () => { let body: any = null; try { body = JSON.parse(text); } catch { /* nie JSON */ } resolve({ status: res.statusCode ?? 0, text, body, headers: res.headers }); });
    });
    req.on("error", reject);
    req.end(method === "POST" ? JSON.stringify(a.body ?? {}) : undefined);
  });
  const cookie = async (kindIn: "window" | "browser") => {
    const c = await ask("/api/window/code", { body: { for: kindIn }, origin: null });
    assert.equal(c.status, 200);
    const e = await ask("/api/window/enter", { body: { code: c.body.code } });
    assert.deepEqual(e.body, { ok: true, in: kindIn });
    return String(e.headers["set-cookie"]).split(";")[0]!;
  };
  return { ask, cookie, did, own, as: (k: PeerKind) => { kind = k; } };
}

test("spis tras okna = trasy z kodu serwera", () => {
  const src = ["dock-server.ts", "window-routes.ts"].map((f) => readFileSync(join(process.env.MC_DAEMON_ROOT!, "src/core", f), "utf8")).join("\n");
  const code = new Set([...src.matchAll(/"(\/(?:api|hook|window|assets)(?:\/[A-Za-z0-9/_-]*)?)"/g)].map((m) => m[1]!));
  for (const r of [...GUARDED_ROUTES, ...FOLLOW_ROUTES, ...TIDY_ROUTES, ...R3_C1_ROUTES]) code.add(r);
  for (const op of ROUTINE_OPS) code.add(`/api/routines/${op}`);
  const dynamic = ["/api/input/", "/api/routines/", "/api/"]; // przedrostki w kodzie; ich trasy są w tabeli
  const table = new Set([...OPEN.map((r) => r.split(" ")[1]!), "/api/window/note", ...OWN, ...CLOSED_GET, ...CLOSED_POST]);
  const missing = [...code].filter((r) => !table.has(r) && !dynamic.includes(r));
  assert.deepEqual(missing, [], "trasa w kodzie bez wiersza w tabeli ochrony");
  const known = (r: string) => code.has(r) || r.startsWith("/api/input/") || r.startsWith("/assets/") || r === "/nieznana";
  assert.deepEqual([...table].filter((r) => !known(r)), [], "wiersz bez trasy w kodzie");
  for (const r of table) assert.ok(!SECRETS_ROUTE_SET.has(r) && !r.startsWith(AGENT_ROUTE_PREFIX) && !r.startsWith(MULTIPLAYER_ROUTE_PREFIX), r);
});

test("okno: każda trasa, która coś robi, bez ciasteczka, z `browser`, bez Origin, od agenta i nieustalonego klienta = 403", async (t) => {
  const s = await serve(t);
  const win = await s.cookie("window"), browser = await s.cookie("browser");
  for (const path of CLOSED_POST) {
    const no = async (a: Ask, error: string, why: string) => {
      const r = await s.ask(path, { body: { id: "c:12345678", resume: true, nudges: true, action: "now" }, ...a });
      assert.deepEqual([r.status, r.body], [403, { ok: false, error }], `${path}: ${why}`);
    };
    await no({}, "window-token", "bez ciasteczka");
    await no({ cookie: "mo_window=zmyslone" }, "window-token", "zmyślone ciasteczko");
    await no({ cookie: browser }, "window-token", "ciasteczko browser");
    await no({ cookie: win, origin: null }, "origin", "bez Origin");
    const foreign = await s.ask(path, { body: {}, cookie: win, origin: "http://127.0.0.1:1" });
    assert.equal(foreign.status, 403, `${path}: obcy Origin`);
    s.as("agent"); await no({ cookie: win }, "agent-caller", "z procesu agenta");
    s.as("unknown"); await no({ cookie: win }, "peer-unknown", "nieustalony klient");
    s.as("human");
  }
  assert.deepEqual(s.did, [], "nic nie zostało wykonane");
  const ok = await s.ask("/api/focus", { body: { id: "c:12345678" }, cookie: win });
  assert.equal(ok.body.result, "focused", "pełne prawa przechodzą");
  assert.deepEqual(s.did, ["focus z okna"]);
});

test("okno: odczyty zamknięte bez ciasteczka i z `browser`, a `/` prowadzi na stronę okna", async (t) => {
  const s = await serve(t);
  const win = await s.cookie("window"), browser = await s.cookie("browser");
  for (const path of CLOSED_GET) for (const cookie of [undefined, browser]) {
    const r = await s.ask(path, cookie ? { cookie } : {});
    assert.deepEqual([r.status, r.body], [403, { ok: false, error: "window-token" }], path);
  }
  for (const method of ["HEAD", "PUT", "DELETE", "OPTIONS"]) assert.equal((await s.ask("/api/agents", { method, origin: null })).status, 403, method);
  assert.equal((await s.ask("/api/agents?monitor=1", { cookie: win })).status, 200);
  const home = await s.ask("/");
  assert.deepEqual([home.status, home.headers.location, home.text], [302, "/window", ""]);
  const enter = await s.ask("/window/enter");
  assert.deepEqual([enter.status, enter.headers.location], [302, "/window"]);
});

test("okno: bez ciasteczka skrócony stan bez żadnego tytułu, z `browser` odczyt, z `window` wszystko", async (t) => {
  const s = await serve(t);
  for (const route of OPEN.filter((r) => r.startsWith("GET"))) {
    const r = await s.ask(route.split(" ")[1]!);
    assert.ok(r.status === 200 || r.status === 302, `${route}: ${r.status}`);
    assert.ok(!r.text.includes(SECRET_TITLE), route);
  }
  assert.deepEqual((await s.ask("/api/window")).body, { ok: true, in: null });
  assert.equal((await s.ask("/api/window/note?path=a.md")).body.error, "window-token");
  const browser = await s.cookie("browser"), win = await s.cookie("window");
  assert.equal((await s.ask("/api/window", { cookie: browser })).body.in, "browser");
  assert.equal((await s.ask("/api/window/note?path=a.md", { cookie: browser })).status, 200);
  assert.equal((await s.ask("/api/window", { cookie: win })).body.in, "window");
  assert.equal((await s.ask("/api/window", { cookie: `inne=1; ${browser}; ${win}` })).body.in, "window", "obok ciasteczka przeglądarki");
});

test("kod okna: tylko dla człowieka i nie dla strony; działa raz i 30 s", async (t) => {
  const s = await serve(t);
  const code = (a: Ask = {}) => s.ask("/api/window/code", { body: { for: "window" }, origin: null, ...a });
  assert.equal((await code({ origin: s.own })).body.error, "origin");
  assert.equal((await code({ headers: { "Sec-Fetch-Site": "same-origin" } })).body.error, "origin");
  assert.equal((await code({ headers: { "Sec-Fetch-Site": "none" } })).body.error, "origin");
  assert.equal((await code({ body: { for: "all" } })).status, 400);
  assert.equal((await code({ headers: { "X-MC-Dock": "0" } })).status, 403);
  s.as("agent"); assert.equal((await code()).body.error, "agent-caller");
  s.as("unknown"); assert.equal((await code()).body.error, "peer-unknown");
  s.as("human");
  const got = await code();
  assert.deepEqual(Object.keys(got.body), ["ok", "code", "ms"]);
  assert.equal(got.body.ms, 30_000);
  const enter = (a: Ask = {}) => s.ask("/api/window/enter", { body: { code: got.body.code }, ...a });
  assert.equal((await enter({ origin: null })).body.error, "origin");
  s.as("agent"); assert.equal((await enter()).body.error, "agent-caller"); s.as("human");
  const first = await enter();
  assert.equal(first.status, 200);
  assert.match(String(first.headers["set-cookie"]), /^mo_window=[A-Za-z0-9_-]{43}; HttpOnly; SameSite=Strict; Path=\/$/);
  assert.deepEqual((await enter()).body, { ok: false, error: "bad-code" }, "drugi raz");
  assert.equal((await s.ask("/api/window/enter", { body: {} })).body.error, "bad-code");

  let now = 1000;
  const a = new WindowAccess(() => now);
  const late = a.code("window"), last = a.code("browser");
  now += WINDOW_CODE_MS - 1; assert.equal(a.enter(last)?.in, "browser");
  now += 1; assert.equal(a.enter(late), null, "po 30 s");
});

test("kod okna na Linuksie: tylko program okna z tej instalacji, nie `curl` odcięty od agenta", async (t) => {
  const dir = mkdtempSync(join(tmpdir(), "okno-kod-")), program = join(dir, "modularos-window");
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  writeFileSync(program, ""); writeFileSync(join(dir, "other"), ""); mkdirSync(join(dir, "4242"));
  const s = await serve(t, { isWindowProgram: (pid) => isWindowProgram(pid, program, dir) });
  const code = async (exe: string, ...args: string[]) => { rmSync(join(dir, "4242/exe"), { force: true }); symlinkSync(exe, join(dir, "4242/exe")); writeFileSync(join(dir, "4242/cmdline"), args.join("\0") + "\0"); return (await s.ask("/api/window/code", { body: { for: "window" }, origin: null })).body; };
  for (const args of [["/usr/bin/curl", "curl", "-s", "http://127.0.0.1"], ["/usr/bin/curl", "python3", program], ["/usr/bin/python3.12", "python3", "-c", program], ["/usr/bin/python3.12", "python3", join(dir, "other")], ["/usr/bin/python3.12", ""]] as [string, ...string[]][]) assert.deepEqual(await code(...args), { ok: false, error: "peer-unknown" }, args.join(" "));
  assert.equal((await code("/usr/bin/python3.12", "/usr/bin/python3", program, "--hidden")).ok, true);
});

test("bez MC_DOCK_WINDOW: stare trasy bez zmian, a `/api/window/*` dalej wymaga ciasteczka", async (t) => {
  const s = await serve(t, { windowOnly: false });
  assert.equal((await s.ask("/")).status, 200);
  assert.equal((await s.ask("/api/agents?monitor=1")).status, 200);
  assert.equal((await s.ask("/api/focus", { body: { id: "c:12345678" }, origin: null })).body.result, "focused");
  for (const path of CLOSED_POST.filter((r) => r.startsWith("/api/window/"))) assert.equal((await s.ask(path, { body: {} })).body.error, "window-token", path);
  assert.equal((await s.ask("/api/window/note?path=a.md")).body.error, "window-token");
  const win = await s.cookie("window");
  assert.deepEqual((await s.ask("/api/window/daily", { body: { on: false }, cookie: win })).body, { ok: true, daily: false });
  const bare = await serve(t, { windowOnly: false, window: undefined, windowPage: undefined });
  for (const path of ["/api/window", "/window", "/window/enter"]) assert.equal((await bare.ask(path)).status, 404, path);
});
