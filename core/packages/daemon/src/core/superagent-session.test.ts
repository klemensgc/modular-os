/** Sesja dnia Superagenta (superagent-session.ts, WP-SUPERAGENT-CC §2.2–2.4, §3.2, §10.1, §10.3; testy P3 §11.3 T1–T3,
 *  N1, N2, N4–N7). Wyłącznie atrapy: Terminal.app (licznik okien i focusów), InputService (licznik wpisów), tablica
 *  (żywa sesja, tryb, tty), zegar; katalogi `<dockDir>/superagent` i folderu Superagenta w katalogu tymczasowym. */
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, utimesSync, writeFileSync } from "node:fs";
import { deflateSync } from "node:zlib";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ANSWER_LINE, SESSION_PROMPTS, SuperagentSession, parseSessionRequest, superagentProfile, type LiveSession,
  type SuperagentSessionDeps } from "./superagent-session";
import type { PeerInfo } from "./peer-guard";
import { SUPERAGENT_PROMPT_HOOK, SUPERAGENT_STOP_HOOK, startDockServer, type DockServerHooks } from "./dock-server";
import { PeerGuard } from "./peer-guard";
import { SessionStore } from "../session-store";
import type { InputResult } from "../input-service";

const TZ = "Europe/Warsaw";
/** 2026-12-14 10:00 Europe/Warsaw (UTC+1). */
const DAY_10 = Date.UTC(2026, 11, 14, 9, 0, 0);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const HUMAN: PeerInfo = { pid: 1, kind: "human" };

interface Rig {
  s: SuperagentSession;
  clock: { now: number };
  dir: string;
  folder: string;
  home: string;
  opens: string[];
  focuses: string[];
  sends: { sid: string; text: string; foreign?: true }[];
  prepared: number;
  /** Stan sesji na tablicy według sid (brak = nie żyje). */
  live: Map<string, LiveSession>;
  /** Przy otwarciu okna: czy session.json już był na dysku. */
  stateBeforeOpen: boolean[];
  set: Partial<{ claude: string | null; open: "ok" | "tcc"; send: InputResult; retry: number; consent: boolean;
    bind: "bound" | "unknown" | "not-answered" | "returned" | null }>;
  post(body: unknown, peer?: PeerInfo | null): ReturnType<SuperagentSession["handle"]>;
  get(peer?: PeerInfo | null): ReturnType<SuperagentSession["handle"]>;
}

function rig(t: { after(fn: () => void): void }, over: Partial<SuperagentSessionDeps> = {}): Rig {
  const root = mkdtempSync(join(tmpdir(), "mc-sa-session-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const home = join(root, "home");
  const dir = join(root, "dock", "superagent");
  const folder = join(home, "modularOS-guide");
  mkdirSync(folder, { recursive: true });
  const r: Rig = {
    s: null as never, clock: { now: DAY_10 }, dir, folder, home, opens: [], focuses: [], sends: [], prepared: 0, live: new Map(),
    stateBeforeOpen: [], set: {},
    post: (body, peer = HUMAN) => r.s.handle({ method: "POST", body, peer }),
    get: (peer = HUMAN) => r.s.handle({ method: "GET", body: null, peer }),
  };
  r.s = new SuperagentSession({
    now: () => r.clock.now, tz: TZ, dir, folder, home, port: () => 47961,
    claudeBin: () => (r.set.claude === undefined ? "/Users/x/.local/bin/claude" : r.set.claude),
    live: (sid) => r.live.get(sid) ?? { alive: false, mode: null, phase: null, pending: false, tty: null },
    open: async (cmd) => {
      r.stateBeforeOpen.push(existsSync(join(dir, "session.json")));
      if (r.set.open === "tcc") return { ok: false, error: "tcc" };
      r.opens.push(cmd);
      return { ok: true, tty: null };
    },
    focus: async (tty) => { r.focuses.push(tty); return "focused"; },
    send: async (sid, text, o) => { r.sends.push({ sid, text, ...(o?.foreign ? { foreign: true as const } : {}) }); return r.set.send ?? { outcome: "sent", requestId: "q" }; },
    rate: { retryAfterMs: () => r.set.retry ?? 0, take: () => undefined },
    consent: async () => r.set.consent ?? false,
    prepareDay: async () => { r.prepared++; },
    peerName: (id) => (id === "peer_0000000000000002" ? "Sam" : id === "peer_0000000000000003" ? "Ev$il`x`" : null),
    bind: async () => r.set.bind ?? "bound",
    ...over,
  });
  return r;
}

const sidOf = (r: Rig) => (JSON.parse(readFileSync(join(r.dir, "session.json"), "utf8")) as { sid: string }).sid;
const liveAs = (r: Rig, sid: string, mode: LiveSession["mode"] = "default", tty = "/dev/ttys010") =>
  r.live.set(sid, { alive: true, mode, phase: "idle", pending: false, tty });

test("P3-T1 pierwsze otwarcie dnia: started, session.json przed oknem, --session-id + manual + profil + nazwa dnia", async (t) => {
  const r = rig(t);
  const a = await r.post({ from: "menu" });
  assert.equal(a.status, 200);
  const sid = sidOf(r);
  assert.match(sid, UUID);
  assert.deepEqual(a.body, { ok: true, result: "started", sid, day: "2026-12-14", target: "terminal" });
  assert.deepEqual(r.stateBeforeOpen, [true], "session.json zapisany przed oknem");
  assert.equal(statSync(join(r.dir, "session.json")).mode & 0o777, 0o600);
  assert.equal(statSync(r.dir).mode & 0o777, 0o700);
  assert.equal(r.opens.length, 1);
  assert.equal(r.opens[0], `cd '${r.folder}' && '/Users/x/.local/bin/claude' --session-id ${sid} --permission-mode manual --settings '${join(r.dir, "settings.json")}' -n 'Superagent · 14.12'`);
  assert.equal(r.prepared, 1, "brief owner składany raz przy started");
  const st = JSON.parse(readFileSync(join(r.dir, "session.json"), "utf8"));
  assert.deepEqual(st, { v: 1, day: "2026-12-14", sid, startedAt: DAY_10, confirmedAt: null });
});

test("P3-T1 drugie otwarcie przy żywej sesji = focused bez okna; po zamknięciu resumed z -r || --session-id tym samym uuid", async (t) => {
  const r = rig(t);
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  liveAs(r, sid);
  const f = await r.post({ from: "menu" });
  assert.deepEqual([f.status, (f.body as { result: string }).result], [200, "focused"]);
  assert.deepEqual([r.opens.length, r.focuses], [1, ["/dev/ttys010"]]);
  // Zamknięte okno przed pierwszym promptem (confirmedAt puste): ten sam uuid, -r || --session-id.
  r.live.delete(sid);
  r.clock.now += 60_000;
  const a = await r.post({ from: "menu" });
  assert.equal((a.body as { result: string }).result, "resumed");
  assert.equal(r.opens[1], `cd '${r.folder}' && { '/Users/x/.local/bin/claude' -r ${sid} --permission-mode manual --settings '${join(r.dir, "settings.json")}' -n 'Superagent · 14.12' || '/Users/x/.local/bin/claude' --session-id ${sid} --permission-mode manual --settings '${join(r.dir, "settings.json")}' -n 'Superagent · 14.12'; }`);
  // Pierwszy prompt potwierdza sesję; po zamknięciu znowu resumed, ten sam uuid, bez nowego briefu.
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 5 });
  await new Promise((res) => setTimeout(res, 20));
  assert.equal(JSON.parse(readFileSync(join(r.dir, "session.json"), "utf8")).confirmedAt, DAY_10 + 5);
  r.clock.now += 3 * 3600_000;
  const b = await r.post({ from: "owl", text: "co dziś?" });
  assert.equal((b.body as { result: string; sid: string }).result, "resumed");
  assert.equal((b.body as { sid: string }).sid, sid, "nigdy drugi uuid tego dnia");
  assert.match(r.opens[2]!, new RegExp(`-r ${sid} --permission-mode manual .* '\\[from the owl\\] co dziś\\?'`));
  assert.equal(r.opens[2]!.includes("||") || r.opens[2]!.includes("--session-id"), false, "po confirmedAt samo -r, bez drugiej gałęzi");
  assert.equal(r.prepared, 1);
  assert.equal(r.sends.length, 0, "przy otwarciu tekst idzie w argv, nie wpisem");
});

test("S1 pkt 1 wariant zastępczy (resumeInArgv=false): wznowienie bez linii w argv, linia wpisana raz po potwierdzeniu i trybie bezpiecznym", async (t) => {
  const timers: (() => void)[] = [];
  const r = rig(t, { resumeInArgv: false, setTimer: (fn) => { timers.push(fn); return { cancel: () => undefined }; } });
  const fire = async () => { const fns = timers.splice(0); for (const fn of fns) fn(); await new Promise((res) => setTimeout(res, 10)); };
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  await new Promise((res) => setTimeout(res, 20));
  r.clock.now += 60_000; // okno zamknięte, sesja nie żyje
  const a = await r.post({ from: "owl", text: "co dziś?" });
  assert.equal((a.body as { result: string }).result, "resumed");
  assert.ok(!r.opens[1]!.includes("co dziś"), "linia nie w argv wznowienia");
  assert.ok(r.opens[1]!.includes(`-r ${sid}`));
  // Sesja jeszcze nie na tablicy: nic nie wpisane, próba ponowiona.
  await fire();
  assert.equal(r.sends.length, 0);
  // Tryb niebezpieczny: dalej nic.
  liveAs(r, sid, "acceptEdits");
  await fire();
  assert.equal(r.sends.length, 0, "tylko default/plan");
  liveAs(r, sid, "default");
  await fire();
  assert.deepEqual(r.sends, [{ sid, text: "[from the owl] co dziś?" }]);
  await fire();
  assert.equal(r.sends.length, 1, "linia wpisana dokładnie raz");
  // Po 60 s bez żywej sesji linia przepada (log pending-expired), bez wpisu.
  r.live.delete(sid);
  r.clock.now += 60_000;
  await r.post({ from: "owl", text: "drugie" });
  r.clock.now += 61_000;
  liveAs(r, sid, "default");
  await fire();
  assert.equal(r.sends.length, 1, "po terminie nic nie wpisane");
});

test("P3-T1 zmiana dnia 04:59 → 05:01 przy żywym oknie: nowa sesja w nowym oknie, stare nietknięte (D-6)", async (t) => {
  const r = rig(t);
  r.clock.now = Date.UTC(2026, 11, 15, 3, 59, 0); // 04:59 Europe/Warsaw = dzień 14.12
  await r.post({ from: "menu" });
  const old = sidOf(r);
  liveAs(r, old, "default", "/dev/ttys001");
  r.clock.now = Date.UTC(2026, 11, 15, 4, 1, 0); // 05:01 = dzień 15.12
  const a = await r.post({ from: "menu" });
  const b = a.body as { result: string; sid: string; day: string };
  assert.deepEqual([b.result, b.day], ["started", "2026-12-15"]);
  assert.notEqual(b.sid, old);
  assert.equal(r.opens.length, 2);
  assert.match(r.opens[1]!, /-n 'Superagent · 15\.12'/);
  assert.deepEqual(r.focuses, [], "stare okno nie dostaje focusu ani wpisu");
  assert.equal(r.s.sid(), b.sid);
});

test("P3-T2 tekst do żywej, potwierdzonej sesji w trybie bezpiecznym: jedna linia z prefiksem, sent bez aktywacji okna", async (t) => {
  const r = rig(t);
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid, "default");
  const a = await r.post({ from: "people", text: "spytaj Sama, nad czym pracował wczoraj", peerId: "peer_0000000000000002" });
  assert.deepEqual(a.body, { ok: true, result: "sent", sid, day: "2026-12-14", target: "terminal", viaFile: false });
  assert.deepEqual(r.sends, [{ sid, text: "[from me in People · thread with Sam] spytaj Sama, nad czym pracował wczoraj" }]);
  assert.deepEqual(r.focuses, [], "sent bez aktywacji okna");
  // Imię pary przez bezpieczną nazwę: znaki powłoki znikają.
  await r.post({ from: "people", text: "hej", peerId: "peer_0000000000000003" });
  assert.equal(r.sends[1]!.text, "[from me in People · thread with Evilx] hej");
  // Tekst zaczynający się od „/”, „!” albo „-” zawsze za prefiksem.
  await r.post({ from: "owl", text: "/clear" });
  assert.equal(r.sends[2]!.text, "[from the owl] /clear");
  // Learn do żywej sesji: wpis stałego promptu i focus okna.
  await r.post({ from: "learn", prompt: "/modularos-notes" });
  assert.equal(r.sends[3]!.text, "/modularos-notes");
  assert.deepEqual(r.focuses, ["/dev/ttys010"]);
  assert.equal(r.opens.length, 1);
});

test("P3-T2 tekst > 200 znaków albo wielowierszowy: plik .modularos/inbox/<n>.md (0600) i krótka linia, także przy started", async (t) => {
  const r = rig(t);
  const long = "x".repeat(3000);
  const a = await r.post({ from: "owl", text: long });
  assert.equal((a.body as { result: string }).result, "started");
  const file = join(r.folder, ".modularos", "inbox", "1.md");
  assert.equal(readFileSync(file, "utf8"), long + "\n");
  assert.equal(statSync(file).mode & 0o777, 0o600);
  assert.equal(statSync(join(r.folder, ".modularos")).mode & 0o777, 0o700);
  assert.match(r.opens[0]!, /'\[from the owl\] Read \.modularos\/inbox\/1\.md: my message\.'$/);
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid);
  const b = await r.post({ from: "people", text: "line one\nline two", peerId: "peer_0000000000000002" });
  assert.equal((b.body as { viaFile: boolean }).viaFile, true);
  assert.equal(r.sends[0]!.text, "[from me in People · thread with Sam] Read .modularos/inbox/2.md: my message.");
  assert.equal(readFileSync(join(r.folder, ".modularos", "inbox", "2.md"), "utf8"), "line one\nline two\n");
  for (const c of [...r.opens, ...r.sends.map((s) => s.text)]) {
    const argLine = c.includes("'[") ? c.slice(c.lastIndexOf("'[") + 1, -1) : c;
    assert.ok([...argLine].length <= 200, `linia ≤ 200: ${argLine.length}`);
  }
  // Pliki starsze niż 24 h znikają przy kolejnym zapisie.
  const old = new Date(r.clock.now - 26 * 3600_000);
  utimesSync(file, old, old);
  await r.post({ from: "owl", text: "y".repeat(500) });
  assert.equal(existsSync(file), false, "plik starszy niż 24 h usunięty");
  assert.equal(r.sends.at(-1)!.text, "[from the owl] Read .modularos/inbox/3.md: my message.");
});

test("P3-T3 profil superagent: bez defaultMode i reguły ask, z disableBypassPermissionsMode, allow --wait/--check, deny granicy", async (t) => {
  const r = rig(t);
  await r.post({ from: "menu" });
  const path = join(r.dir, "settings.json");
  assert.equal(statSync(path).mode & 0o777, 0o600);
  const p = JSON.parse(readFileSync(path, "utf8"));
  assert.equal(p.permissions.disableBypassPermissionsMode, "disable");
  assert.equal("defaultMode" in p.permissions, false);
  assert.equal("ask" in p.permissions, false);
  assert.equal("blockReadsOutsideWorkingDirectories" in p.permissions, false);
  // 2.10.2: bez szarej podpowiedzi następnego promptu (Terminal.app nie odróżni jej od szkicu); także bez portu.
  assert.equal(p.promptSuggestionEnabled, false);
  assert.equal(superagentProfile({ home: r.home, port: null, consent: false }).promptSuggestionEnabled, false);
  for (const a of ["Bash(modularos ask --wait)", "Bash(modularos ask --wait --long)", "Bash(modularos ask --check)", "Bash(modularos people)",
    "Bash(~/.local/bin/modularos ask --wait)", `Bash(${r.home}/.local/bin/modularos guide)`]) assert.ok(p.permissions.allow.includes(a), a);
  assert.ok(!p.permissions.allow.some((a: string) => /ask(?! --)/.test(a.replace(/ask --(wait|check)/g, ""))), "brak allow dla wysyłki ask");
  for (const d of ["Read(~/.modular-context/**)", "Bash(osascript:*)", "Bash(open:*)", "Bash(launchctl:*)", "Bash(defaults:*)", "Bash(security:*)",
    "Bash(tailscale:*)", "Bash(curl:*127.0.0.1*)", "Bash(curl:*localhost*)", "Bash(wget:*127.0.0.1*)", "Read(~/.claude/projects/**)", "Read(~/.codex/**)",
    "Bash(cat:*.claude/projects*)", "Bash(grep:*.codex*)"]) assert.ok(p.permissions.deny.includes(d), d);
  assert.deepEqual(p.hooks.PreToolUse, [{ matcher: "Bash|Monitor", hooks: [{ type: "http", url: "http://127.0.0.1:47961/hook/decide", timeout: 10, headers: { "X-MC-Dock": "1" } }] }]);
  // §4.5 / §15 pkt 7: siatka „wraca sama” — UserPromptSubmit (http) na trasę SUPERAGENT_PROMPT_HOOK, z nagłówkiem tablicy.
  assert.deepEqual(p.hooks.UserPromptSubmit, [{ hooks: [{ type: "http", url: `http://127.0.0.1:47961${SUPERAGENT_PROMPT_HOOK}`, timeout: 5, headers: { "X-MC-Dock": "1" } }] }]);
  // §16.2 Prepare (U-T2): Stop (http) na trasę SUPERAGENT_STOP_HOOK, z nagłówkiem tablicy; nadal UserPromptSubmit.
  assert.deepEqual(p.hooks.Stop, [{ hooks: [{ type: "http", url: `http://127.0.0.1:47961${SUPERAGENT_STOP_HOOK}`, timeout: 5, headers: { "X-MC-Dock": "1" } }] }]);
  assert.deepEqual(Object.keys(p.hooks).sort(), ["PreToolUse", "Stop", "UserPromptSubmit"]);
  // Bez portu: żadnego hooka (trasa i tak nie otwiera sesji).
  assert.equal("hooks" in superagentProfile({ home: r.home, port: null, consent: false }), false);
  // Po zgodzie Learn deny dawnych promptów znika przy następnym otwarciu; ~/.modular-context zostaje.
  const after = superagentProfile({ home: r.home, port: 47961, consent: true }) as { permissions: { deny: string[] } };
  assert.ok(!after.permissions.deny.some((d) => d.includes(".claude/projects") || d.includes(".codex")));
  assert.ok(after.permissions.deny.includes("Read(~/.modular-context/**)"));
  // Profil NIE w folderze Superagenta.
  assert.equal(existsSync(join(r.folder, ".claude", "settings.json")), false);
});

test("P3-N6 cudzy .claude/settings.json folderu z bypassPermissions: start i wznowienie i tak z --permission-mode manual; plik nietknięty", async (t) => {
  const r = rig(t);
  mkdirSync(join(r.folder, ".claude"), { recursive: true });
  const foreign = JSON.stringify({ permissions: { defaultMode: "bypassPermissions" } });
  writeFileSync(join(r.folder, ".claude", "settings.json"), foreign);
  await r.post({ from: "menu" });
  r.clock.now += 60_000;
  await r.post({ from: "menu" }); // sesja nie żyje → resumed
  assert.equal(r.opens.length, 2);
  for (const c of r.opens) {
    assert.ok(c.includes("--permission-mode manual"), c);
    assert.ok(!/bypass|dontAsk|dangerously|--permission-mode auto/.test(c), c);
  }
  assert.equal(readFileSync(join(r.folder, ".claude", "settings.json"), "utf8"), foreign);
});

test("§2.4 port usługi nieznany: 502 host-error port, zero okien (profil bez strażnika nie startuje)", async (t) => {
  const r = rig(t, { port: () => null });
  const a = await r.post({ from: "menu" });
  assert.deepEqual([a.status, a.body], [502, { ok: false, error: "host-error", reason: "port" }]);
  assert.equal(r.opens.length, 0);
  assert.ok(!existsSync(join(r.dir, "settings.json")), "profil nie zapisany");
});

test("P3-N1 trasa tylko od pewnego człowieka na tym Macu: agent, zdalny i nieznany = 403, zero okien", async (t) => {
  const r = rig(t);
  for (const peer of [{ pid: 2, kind: "agent" } as PeerInfo, { pid: null, kind: "human", remote: { device: "phone" } } as PeerInfo,
    { pid: 3, kind: "unknown" } as PeerInfo, null]) {
    for (const res of [await r.post({ from: "menu" }, peer), await r.get(peer)]) {
      assert.deepEqual([res.status, res.body], [403, { ok: false, error: "peer-unknown" }], JSON.stringify(peer));
    }
  }
  assert.equal(r.opens.length, 0);
  assert.equal(existsSync(join(r.dir, "session.json")), false);
});

test("P3-N1 polecenie modularos nie ma trasy otwierającej sesję (operations.json)", async () => {
  const root = process.env.MC_DAEMON_ROOT;
  if (!root) return;
  const { readdirSync } = await import("node:fs");
  const files: string[] = [];
  const walk = (d: string) => { for (const e of readdirSync(d, { withFileTypes: true })) {
    if (e.isDirectory() && e.name !== "node_modules") walk(join(d, e.name)); else if (e.name === "operations.json") files.push(join(d, e.name));
  } };
  walk(join(root, "..", ".."));
  for (const f of files) assert.ok(!readFileSync(f, "utf8").includes("superagent/session"), f);
});

test("P3-N2 start, zdarzenia hooków innych sesji, odczyt stanu i zmiana dnia: zero okien bez kliknięcia", async (t) => {
  const r = rig(t);
  await r.s.load();
  r.s.onEvent({ kind: "session.start", sid: "11111111-1111-4111-8111-111111111111", at: DAY_10 });
  r.s.onEvent({ kind: "stop", sid: "11111111-1111-4111-8111-111111111111", at: DAY_10, messageHead: "x" });
  assert.equal(r.s.snapshot(), null);
  const g = await r.get();
  assert.deepEqual(g.body, { ok: true, day: "2026-12-14", sid: null, live: false, state: "none", mode: null, lastReply: null, lastReplyAt: null, plus: null });
  r.clock.now += 24 * 3600_000;
  await r.get();
  assert.equal(r.s.snapshot(), null);
  assert.deepEqual([r.opens.length, r.focuses.length, r.sends.length], [0, 0, 0]);
});

test("P3-N4 żywa sesja w trybie niebezpiecznym albo nieznanym: unsafe-mode / mode-unknown, nic nie wpisane", async (t) => {
  const r = rig(t);
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  for (const [mode, error] of [["bypassPermissions", "unsafe-mode"], ["dontAsk", "unsafe-mode"], ["auto", "unsafe-mode"],
    ["acceptEdits", "unsafe-mode"], [null, "mode-unknown"], [undefined, "mode-unknown"]] as const) {
    r.live.set(sid, { alive: true, mode: mode as LiveSession["mode"], phase: "idle", pending: false, tty: "/dev/ttys010" });
    const a = await r.post({ from: "owl", text: "hej" });
    assert.deepEqual([a.status, a.body], [409, { ok: false, error }], String(mode));
  }
  assert.equal(r.sends.length, 0);
  assert.equal(r.opens.length, 1);
});

test("P3-N5 przed pierwszym promptem (okno zaufania może stać): tekst nie jest wpisywany do żywej sesji, idzie tylko w argv", async (t) => {
  const r = rig(t);
  const a = await r.post({ from: "start", prompt: "/modularos-guide Hi! Help me set up modularOS." });
  assert.match(r.opens[0]!, /'\/modularos-guide Hi! Help me set up modularOS\.'$/);
  assert.equal((a.body as { result: string }).result, "started");
  const sid = sidOf(r);
  liveAs(r, sid);
  const b = await r.post({ from: "owl", text: "hej" });
  assert.deepEqual([b.status, b.body], [409, { ok: false, error: "needs-you" }]);
  assert.equal(r.sends.length, 0, "żadne send przed confirmedAt");
  assert.deepEqual(r.focuses, ["/dev/ttys010"], "okno dostaje focus, tekst zostaje u nadawcy");
});

test("P3-N7 brak claude → 409 no-claude bez okna; odmowa Automation → 502 tcc; limit startów → 429", async (t) => {
  const r = rig(t);
  r.set.claude = null;
  assert.deepEqual([(await r.post({ from: "menu" })).status, (await r.post({ from: "owl", text: "x" })).body], [409, { ok: false, error: "no-claude" }]);
  assert.equal(r.opens.length, 0);
  assert.equal(existsSync(join(r.dir, "session.json")), false);
  r.set.claude = undefined;
  r.set.open = "tcc";
  const a = await r.post({ from: "owl", text: "hej" });
  assert.deepEqual([a.status, a.body], [502, { ok: false, error: "host-error", reason: "tcc" }]);
  r.set.open = "ok";
  r.set.retry = 41_000;
  const b = await r.post({ from: "menu" });
  assert.deepEqual([b.status, b.body], [429, { ok: false, error: "rate-limit", retryAfterMs: 41_000 }]);
  assert.equal(r.opens.length, 0);
});

test("§3.2 żywa sesja pracuje albo czeka na człowieka: busy / needs-you, focus okna, tekst u nadawcy", async (t) => {
  const r = rig(t);
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid);
  r.set.send = { outcome: "refused", reason: "not-idle", requestId: "q" };
  assert.deepEqual((await r.post({ from: "owl", text: "a" })).body, { ok: false, error: "busy" });
  r.set.send = { outcome: "refused", reason: "draft", requestId: "q" };
  // 2.10.2: tekst w polu sesji ma własny powód (aplikacja mówi, co zrobić); inne `needs-you` bez powodu.
  assert.deepEqual((await r.post({ from: "owl", text: "a" })).body, { ok: false, error: "needs-you", reason: "draft" });
  r.set.send = { outcome: "refused", reason: "pending", requestId: "q" };
  assert.deepEqual((await r.post({ from: "owl", text: "a" })).body, { ok: false, error: "needs-you" });
  r.set.send = { outcome: "refused", reason: "rate-limited", requestId: "q", retryAfterMs: 3000 };
  assert.deepEqual((await r.post({ from: "owl", text: "a" })).body, { ok: false, error: "rate-limit", retryAfterMs: 3000 });
  assert.equal(r.focuses.length, 3);
});

test("§10.1 zła linia odrzucona przez wpis (bad-text / too-long / multiline) → 400 bad-request z polem, nie needs-you", async (t) => {
  const r = rig(t);
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid);
  for (const reason of ["bad-text", "too-long", "multiline-unsupported"] as const) {
    r.set.send = { outcome: "refused", reason, requestId: "q" };
    const a = await r.post({ from: "owl", text: "a" });
    assert.deepEqual([a.status, a.body], [400, { ok: false, error: "bad-request", field: "text" }], reason);
    assert.deepEqual((await r.post({ from: "start", prompt: SESSION_PROMPTS[0] })).body, { ok: false, error: "bad-request", field: "prompt" }, reason);
  }
  assert.equal(r.focuses.length, 0, "odmowa treści nie wysuwa okna");
});

test("§10.1 każdy prompt z listy trasy przechodzi przez InputService do żywej sesji (jedna lista)", async () => {
  const { SUPERAGENT_FIXED_PROMPTS } = await import("../input-service");
  assert.equal(SESSION_PROMPTS, SUPERAGENT_FIXED_PROMPTS, "trasa i InputService czytają tę samą tablicę");
  assert.ok(SESSION_PROMPTS.includes("/modularos-guide I want a sound or a banner when a pinned agent needs me."), "karta Set up with Claude");
});

test("§4.5 Continue in Superagent: bind bound → stała linia bez treści odpowiedzi; unknown/not-answered → 409 answer-unknown", async (t) => {
  const r = rig(t);
  const a = await r.post({ from: "answer", outId: "mpo_000000000000000000000001" });
  assert.equal((a.body as { result: string }).result, "started");
  assert.ok(r.opens[0]!.endsWith(`'${ANSWER_LINE}'`));
  for (const b of ["unknown", "not-answered"] as const) {
    r.set.bind = b;
    assert.deepEqual((await r.post({ from: "answer", outId: "mpo_000000000000000000000001" })).body, { ok: false, error: "answer-unknown" });
  }
  r.set.bind = "returned";
  r.clock.now += 60_000;
  await r.post({ from: "answer", outId: "mpo_000000000000000000000001" });
  assert.ok(!r.opens.at(-1)!.includes(ANSWER_LINE), "odpowiedź już wróciła: samo otwarcie");
  const noBridge = rig(t, { bind: undefined });
  assert.deepEqual((await noBridge.post({ from: "answer", outId: "mpo_1" })).body, { ok: false, error: "answer-unknown" });
});

test("§10.1 walidacja ciała: 400 bad-request z polem", async (t) => {
  const r = rig(t);
  const cases: [unknown, string][] = [[null, "body"], [[], "body"], [{}, "from"], [{ from: "x" }, "from"], [{ from: "owl" }, "text"],
    [{ from: "owl", text: "" }, "text"], [{ from: "owl", text: "x".repeat(4001) }, "text"], [{ from: "answer", outId: "a", text: "x" }, "text"],
    [{ from: "learn", text: "x" }, "text"], [{ from: "menu", prompt: "/clear" }, "prompt"], [{ from: "owl", text: "x", prompt: SESSION_PROMPTS[0] }, "prompt"],
    [{ from: "people", text: "x" }, "peerId"], [{ from: "people", text: "x", peerId: "a b" }, "peerId"], [{ from: "answer" }, "outId"],
    [{ from: "owl", text: "x", voice: "yes" }, "voice"], [{ from: "menu", voice: true }, "voice"], [{ from: "people", text: "x", peerId: "peer_9" }, "peerId"]];
  for (const [body, field] of cases) {
    const a = await r.post(body);
    assert.deepEqual([a.status, a.body], [400, { ok: false, error: "bad-request", field }], JSON.stringify(body));
  }
  assert.equal(r.opens.length, 0);
  assert.deepEqual(parseSessionRequest({ from: "owl", text: "hi", voice: true }), { ok: true, req: { from: "owl", text: "hi", voice: true } });
});

test("§10.1/§10.3 GET i migawka: kształty z fikstury superagent-session.json; lastReply z hooka Stop, maskowany", async (t) => {
  const r = rig(t);
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  r.live.set(sid, { alive: true, mode: "default", phase: "working", pending: false, tty: "/dev/ttys010" });
  // Atrapa klucza składana w biegu: w źródle nie ma napisu w kształcie klucza (skaner eksportu, GitHub Push Protection).
  const key = ["sk-ant-api03", "abcdefghijklmnopqrstuvwxyz0123456789"].join("-");
  r.s.onEvent({ kind: "stop", sid, at: DAY_10 + 9, messageHead: `Sam pracował wczoraj nad listą cen, token ${key}` });
  const g = (await r.get()).body as Record<string, unknown>;
  assert.equal(g.state, "working");
  assert.ok(!String(g.lastReply).includes(key), "sekret zakryty");
  const snap = r.s.snapshot()!;
  assert.deepEqual(Object.keys(g).sort(), ["ok", ...Object.keys(snap)].sort());
  r.live.set(sid, { alive: true, mode: "acceptEdits", phase: "idle", pending: true, tty: null });
  assert.deepEqual([r.s.snapshot()!.state, r.s.snapshot()!.mode], ["waiting", "acceptEdits"]);
  r.live.set(sid, { alive: true, mode: "bypassPermissions", phase: "idle", pending: false, tty: null });
  assert.equal(r.s.snapshot()!.mode, "unsafe");
  r.live.delete(sid);
  assert.deepEqual([r.s.snapshot()!.state, r.s.snapshot()!.live], ["gone", false]);
  const root = process.env.MC_DAEMON_ROOT;
  if (!root) return;
  const fx = JSON.parse(readFileSync(join(root, "src/multiplayer/testing/contract/superagent-session.json"), "utf8")) as
    { answers: { name: string; answer: Record<string, unknown> }[]; enums: Record<string, unknown[]> };
  const keys = (n: string) => Object.keys(fx.answers.find((a) => a.name === n)!.answer).sort();
  assert.deepEqual(Object.keys(g).sort(), keys("get-live"));
  assert.deepEqual(Object.keys(fx.answers.find((a) => a.name === "agents-snapshot")!.answer.superagentSession as object).sort(), Object.keys(snap).sort());
  const fresh = rig(t);
  assert.deepEqual((await fresh.get()).body && Object.keys((await fresh.get()).body).sort(), keys("get-none"));
  for (const v of [g.state, snap.state]) assert.ok(fx.enums.state!.includes(v), String(v));
  await fresh.post({ from: "menu" });
  fresh.clock.now += 60_000;
  const started = (await fresh.post({ from: "menu" })).body; // nie żyje → resumed
  assert.deepEqual(Object.keys(started).sort(), keys("resumed"));
});

test("§2.3 stan przetrwa restart usługi: ten sam dzień = ten sam uuid; zły plik = nowa sesja", async (t) => {
  const r = rig(t);
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  const again = new SuperagentSession({ now: () => r.clock.now, tz: TZ, dir: r.dir, folder: r.folder, home: r.home, port: () => 47961,
    claudeBin: () => "/bin/claude", live: () => ({ alive: false, mode: null, phase: null, pending: false, tty: null }),
    open: async () => ({ ok: true, tty: null }), focus: async () => "focused", send: async () => ({ outcome: "sent", requestId: "q" }),
    rate: { retryAfterMs: () => 0, take: () => undefined }, consent: async () => false, prepareDay: async () => undefined, peerName: () => null });
  const a = await again.handle({ method: "POST", body: { from: "menu" }, peer: HUMAN });
  assert.deepEqual([(a.body as { result: string }).result, (a.body as { sid: string }).sid], ["resumed", sid]);
  writeFileSync(join(r.dir, "session.json"), "{bad");
  const r2 = new SuperagentSession({ ...(again as unknown as { d: SuperagentSessionDeps }).d });
  const b = await r2.handle({ method: "POST", body: { from: "menu" }, peer: HUMAN });
  assert.equal((b.body as { result: string }).result, "started");
  assert.notEqual((b.body as { sid: string }).sid, sid);
});

test("§2.2 dwa szybkie kliknięcia: jedno okno i jedna sesja (kolejka i karencja otwarcia)", async (t) => {
  const r = rig(t);
  const [a, b] = await Promise.all([r.post({ from: "menu" }), r.post({ from: "menu" })]);
  const results = [(a.body as { result: string }).result, (b.body as { result: string }).result].sort();
  assert.deepEqual(results, ["focused", "started"]);
  assert.equal(new Set([(a.body as { sid: string }).sid, (b.body as { sid: string }).sid]).size, 1);
  assert.equal(r.opens.length, 1);
  // Tekst w karencji: zostaje u nadawcy (proces jeszcze nie na tablicy).
  assert.deepEqual((await r.post({ from: "owl", text: "x" })).body, { ok: false, error: "needs-you" });
  r.clock.now += 60_000;
  assert.equal(((await r.post({ from: "menu" })).body as { result: string }).result, "resumed");
});

// ── WP-SUPERAGENT-CC §16 (jeden mózg, paczka U): Prepare, Look, doradca, telefon, obca tura ───────────────────────────

/** Zmyślony PNG 4×2 px (nigdy zrzut ekranu). */
function png(): Buffer {
  const crc32 = (buf: Buffer) => { let c, crc = 0xffffffff; for (let n = 0; n < buf.length; n++) { c = (crc ^ buf[n]!) & 0xff; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; crc = (crc >>> 8) ^ c; } return (crc ^ 0xffffffff) >>> 0; };
  const chunk = (type: string, data: Buffer) => { const len = Buffer.alloc(4); len.writeUInt32BE(data.length); const td = Buffer.concat([Buffer.from(type), data]); const c = Buffer.alloc(4); c.writeUInt32BE(crc32(td)); return Buffer.concat([len, td, c]); };
  const W = 4, H = 2, raw = Buffer.alloc((W * 3 + 1) * H, 24);
  for (let y = 0; y < H; y++) raw[y * (W * 3 + 1)] = 0;
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(W, 0); ihdr.writeUInt32BE(H, 4); ihdr[8] = 8; ihdr[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]);
}

interface Rig16 extends Rig { captures: string; dock: string; marks: { sid: string; at: number }[]; advisors: Map<string, { state: "ready" | "paused"; text: string }>; logs: [string, Record<string, unknown>][] }

function rig16(t: { after(fn: () => void): void }, over: Partial<SuperagentSessionDeps> = {}): Rig16 {
  const extra = { captures: "", dock: "", marks: [] as { sid: string; at: number }[], advisors: new Map<string, { state: "ready" | "paused"; text: string }>(), logs: [] as [string, Record<string, unknown>][] };
  const r = rig(t, {
    project: (id) => (id === "p_1a2b3c4d" ? { path: "/Users/x/code/landing", label: "Landing" } : id === "p_0000dead" ? null : null),
    capturesDir: () => extra.captures,
    advisor: async (id) => { const a = extra.advisors.get(id); return a ? { state: a.state, text: a.state === "ready" ? a.text : null } : { state: "unknown", text: null }; },
    markForeign: (sid, at) => { extra.marks.push({ sid, at }); },
    log: (e, f) => { extra.logs.push([e, { ...(f ?? {}) }]); },
    ...over,
  }) as Rig16;
  Object.assign(r, extra);
  r.dock = join(r.dir, "..");
  r.captures = extra.captures = join(r.dock, "captures");
  mkdirSync(r.captures, { recursive: true, mode: 0o700 });
  r.advisors.set("first-principles", { state: "ready", text: "# Advisor style\n\nName: The Builder\n\nAsk for the bottleneck.\n" });
  r.advisors.set("paused-one", { state: "paused", text: "" });
  return r;
}

const shot = (r: Rig16, name = "20261214-100000-ab12cd", data: Buffer = png()) => {
  const f = join(r.captures, `${name}.png`);
  writeFileSync(f, data, { mode: 0o600 });
  const d = new Date(r.clock.now - 1000);
  utimesSync(f, d, d); // zegar testu, nie prawdziwy
  return name;
};
async function confirmedLive(r: Rig16, mode: LiveSession["mode"] = "default"): Promise<string> {
  await r.post({ from: "menu" });
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid, mode);
  r.marks.length = 0;
  return sid;
}
const lookFiles = (r: Rig16) => { try { return readdirSync(join(r.folder, ".modularos", "look")).sort(); } catch { return []; } };

test("U-T1 plus/look/advisor bez sesji: started z --permission-mode manual --settings i linią z prefiksem w argv; przy żywej sent; bramki jak sowa", async (t) => {
  for (const [body, re] of [
    [{ from: "plus", text: "landing page for the voicebot price list", project: "p_1a2b3c4d" }, /'\[from \+\] Read \.modularos\/inbox\/1\.md: prepare a first prompt\.'$/],
    [{ from: "look", lookText: "Invoice 12/2026 total 0", noImage: true }, /'\[from the owl · look\] Look at \.modularos\/look\/1\.txt: what is on my screen\?'$/],
    [{ from: "advisor", advisorId: "first-principles", text: "is this plan too big?" }, /'\[from the owl · advisor\] Read \.modularos\/advisors\/1\.md and answer in that advisor'\\''s style: is this plan too big\?'$/],
  ] as const) {
    const r = rig16(t);
    const a = await r.post(body);
    assert.equal((a.body as { result: string }).result, "started", JSON.stringify(a.body));
    assert.equal(r.opens.length, 1);
    assert.ok(r.opens[0]!.includes("--permission-mode manual --settings"), r.opens[0]);
    assert.match(r.opens[0]!, re);
    assert.equal(r.sends.length, 0);
  }
  // Żywa, potwierdzona sesja w trybie bezpiecznym: sent; tryb i stan sesji jak przy sowie.
  const r = rig16(t);
  const sid = await confirmedLive(r);
  const sent = await r.post({ from: "plus", text: "fix the totals", project: "p_1a2b3c4d" });
  const b = sent.body as Record<string, unknown>;
  assert.deepEqual([b.result, b.viaFile, typeof b.plusId], ["sent", true, "string"]);
  assert.match(String(b.plusId), /^pl_[0-9a-f]{12}$/);
  assert.equal(r.sends.at(-1)!.text, "[from +] Read .modularos/inbox/1.md: prepare a first prompt.");
  r.clock.now += 6_000;
  assert.equal(((await r.post({ from: "look", lookText: "x", noImage: true })).body as { result: string }).result, "sent");
  r.clock.now += 6_000;
  assert.equal(((await r.post({ from: "advisor", advisorId: "first-principles" })).body as { result: string }).result, "sent");
  assert.equal(r.sends.at(-1)!.text, "[from the owl · advisor] Read .modularos/advisors/1.md and answer in that advisor's style: about what I am doing now");
  for (const [mode, error] of [["acceptEdits", "unsafe-mode"], [null, "mode-unknown"]] as const) {
    liveAs(r, sid, mode as LiveSession["mode"]);
    for (const body of [{ from: "plus", text: "x", project: "p_1a2b3c4d" }, { from: "look", lookText: "x", noImage: true }, { from: "advisor", advisorId: "first-principles" }]) {
      assert.deepEqual((await r.post(body)).body, { ok: false, error }, `${body.from} ${mode}`);
    }
  }
  liveAs(r, sid, "default");
  r.set.send = { outcome: "refused", reason: "not-idle", requestId: "q" };
  assert.deepEqual((await r.post({ from: "look", lookText: "x", noImage: true })).body, { ok: false, error: "busy" });
  r.set.send = { outcome: "refused", reason: "pending", requestId: "q" };
  assert.deepEqual((await r.post({ from: "advisor", advisorId: "first-principles" })).body, { ok: false, error: "needs-you" });
  // Odmowa kasuje to, co wpis zapisał (look, advisors, inbox).
  assert.deepEqual(lookFiles(r), ["1.txt"], "tylko plik z udanego wpisu");
  assert.deepEqual(readdirSync(join(r.folder, ".modularos", "advisors")), ["1.md"]);
});

test("U-T1 walidacja §16.5: pola zakazane i wymagane dla plus/look/advisor; zły projekt = 400 project", async (t) => {
  const bad = (field: string) => ({ ok: false, error: "bad-request", field });
  const r = rig16(t);
  for (const [body, field] of [
    [{ from: "plus", project: "p_1a2b3c4d" }, "text"],
    [{ from: "plus", text: "x" }, "project"],
    [{ from: "plus", text: "x", project: "../etc" }, "project"],
    [{ from: "plus", text: "x", project: "p_1a2b3c4d", shot: "a" }, "shot"],
    [{ from: "plus", text: "x", project: "p_1a2b3c4d", voice: true }, "voice"],
    [{ from: "look" }, "shot"],
    [{ from: "look", noImage: true }, "lookText"],
    [{ from: "look", shot: "x".repeat(201) }, "shot"],
    [{ from: "look", lookText: "x".repeat(12_001) }, "lookText"],
    [{ from: "look", lookText: "x", project: "p_1a2b3c4d" }, "project"],
    [{ from: "look", lookText: "x", advisorId: "first-principles" }, "advisorId"],
    [{ from: "look", lookText: "x", noImage: "yes" }, "noImage"],
    [{ from: "advisor" }, "advisorId"],
    [{ from: "advisor", advisorId: "glauka" }, "advisorId"],
    [{ from: "advisor", advisorId: "Bad Id" }, "advisorId"],
    [{ from: "advisor", advisorId: "first-principles", lookText: "x" }, "lookText"],
    [{ from: "owl", text: "x", project: "p_1a2b3c4d" }, "project"],
    [{ from: "menu", advisorId: "first-principles" }, "advisorId"],
  ] as const) assert.deepEqual((await r.post(body)).body, bad(field), JSON.stringify(body));
  // Projekt spoza tablicy albo bez canSpawn (atrapa: null) = 400 project, zero okien.
  assert.deepEqual((await r.post({ from: "plus", text: "x", project: "p_0000dead" })).body, bad("project"));
  assert.equal(r.opens.length, 0);
  assert.deepEqual(parseSessionRequest({ from: "advisor", advisorId: "first-principles", text: "q" }), { ok: true, req: { from: "advisor", advisorId: "first-principles", text: "q" } });
});

test("U-T2 Prepare: Stop z blokiem właściwego znacznika → ready po masce; porażki z powodem; inna sesja bez zmian; drugie plus zastępuje", async (t) => {
  const r = rig16(t);
  const sid = await confirmedLive(r);
  const plusOf = async () => ((await r.get()).body as { plus: Record<string, unknown> | null }).plus;
  const ask = async () => { r.clock.now += 6_000; const a = await r.post({ from: "plus", text: "fix the totals", project: "p_1a2b3c4d" }); return String((a.body as { plusId: string }).plusId); };
  const tagOf = () => /<<<PLUS-([0-9a-f]{8})/.exec(readFileSync(join(r.folder, ".modularos", "inbox", `${r.sends.length}.md`), "utf8"))![1]!;
  const id = await ask();
  const req = readFileSync(join(r.folder, ".modularos", "inbox", "1.md"), "utf8");
  assert.ok(req.includes("Project folder: /Users/x/code/landing") && req.includes("Project name: Landing") && req.includes("fix the totals"));
  assert.equal(statSync(join(r.folder, ".modularos", "inbox", "1.md")).mode & 0o777, 0o600);
  const tag = tagOf();
  assert.deepEqual(await plusOf(), { id, project: "p_1a2b3c4d", state: "waiting", reason: null });
  // Stop innej sesji i dziwne wejścia: bez zmian.
  r.s.onStopText("11111111-1111-4111-8111-111111111111", `<<<PLUS-${tag}\nhi\nPLUS-${tag}>>>`);
  assert.equal((await plusOf())!.state, "waiting");
  r.s.onStopText(sid, `Sure.\n<<<PLUS-${tag}\nRead src/totals.ts, fix rounding, token ghp_${"a".repeat(36)} then run npm test.\nPLUS-${tag}>>>\nDone.`);
  const ready = await plusOf();
  // Mocny sekret w bloku = failed secret (karta pokazuje tekst człowieka).
  assert.deepEqual([ready!.state, ready!.reason, "text" in ready!], ["failed", "secret", false]);
  // Następne Prepare: blok poprawny → ready, tekst tylko w GET, nie w migawce.
  const id2 = await ask();
  const tag2 = tagOf();
  assert.notEqual(tag2, tag);
  r.s.onStopText(sid.toUpperCase(), `<<<PLUS-${tag2}\nRead src/totals.ts and fix the rounding.\nThen run npm test.\nPLUS-${tag2}>>>`);
  assert.deepEqual(await plusOf(), { id: id2, project: "p_1a2b3c4d", state: "ready", reason: null, text: "Read src/totals.ts and fix the rounding. Then run npm test." });
  assert.deepEqual(r.s.snapshot()!.plus, { id: id2, project: "p_1a2b3c4d", state: "ready", reason: null }, "migawka bez tekstu");
  // Drugi Stop po ready nic nie zmienia.
  r.s.onStopText(sid, `<<<PLUS-${tag2}\nother\nPLUS-${tag2}>>>`);
  assert.equal((await plusOf())!.text, "Read src/totals.ts and fix the rounding. Then run npm test.");
  for (const [text, reason] of [
    ["no markers here", "no-block"],
    ["<<<PLUS-00000000\nx\nPLUS-00000000>>>", "no-block"],
    ["TAG\nTAG", "two-blocks"],
    ["<<<PLUS-T\n" + "y".repeat(2001) + "\nPLUS-T>>>", "too-long"],
    ["z".repeat(64_001), "too-long"],
    ["<<<PLUS-T\nno end marker", "no-block"],
  ] as const) {
    await ask();
    const tg = tagOf();
    const block = `<<<PLUS-${tg}\na\nPLUS-${tg}>>>`;
    r.s.onStopText(sid, text === "TAG\nTAG" ? `${block}\n${block}` : text.split("PLUS-T").join(`PLUS-${tg}`));
    const p = await plusOf();
    assert.deepEqual([p!.state, p!.reason], ["failed", reason], text.slice(0, 20));
  }
  // 5 min bez Stop → failed timeout (także przy odczycie po czasie).
  await ask();
  r.clock.now += 5 * 60_000 + 1;
  assert.deepEqual([(await plusOf())!.state, (await plusOf())!.reason], ["failed", "timeout"]);
  // Nowe Prepare przy czekającym: poprzednie znika, GET pokazuje nowe.
  const a1 = await ask();
  const a2 = await ask();
  assert.notEqual(a1, a2);
  assert.equal((await plusOf())!.id, a2);
});

test("U-T2 Prepare przez trasę: Stop sesji dnia na /hook/superagent-stop → ready, odpowiedź {} bez `decision`; Stop innej sesji i bez nagłówka nie ruszają prośby", async (t) => {
  const r = rig16(t);
  const sid = await confirmedLive(r);
  const hooks: DockServerHooks = {
    listAgents: () => [], focusAgent: () => "gone", master: () => ({ judge: false, nudges: false }),
    setMaster: async () => ({ judge: false, nudges: false }), nudgeAction: () => false, sessions: new SessionStore(),
    superagentStop: (s, text) => r.s.onStopText(s, text),
  };
  const server = await startDockServer(0, hooks, { peerGuard: PeerGuard.fixed("human") });
  t.after(() => server.close());
  const stop = async (body: unknown, headers: Record<string, string> = { "X-MC-Dock": "1", "Content-Type": "application/json" }) => {
    const res = await fetch(`http://127.0.0.1:${server.port}${SUPERAGENT_STOP_HOOK}`, { method: "POST", headers, body: JSON.stringify(body) });
    return { status: res.status, text: await res.text() };
  };
  const plusOf = async () => ((await r.get()).body as { plus: Record<string, unknown> | null }).plus;
  r.clock.now += 6_000;
  await r.post({ from: "plus", text: "fix the totals", project: "p_1a2b3c4d" });
  const tag = /<<<PLUS-([0-9a-f]{8})/.exec(readFileSync(join(r.folder, ".modularos", "inbox", `${r.sends.length}.md`), "utf8"))![1]!;
  const msg = `Sure.\n<<<PLUS-${tag}\nRead src/totals.ts and fix the rounding.\nPLUS-${tag}>>>`;
  const STOP = { session_id: sid, hook_event_name: "Stop", stop_hook_active: false, last_assistant_message: msg, transcript_path: "/nope.jsonl" };
  // Bez nagłówka tablicy i Stop innej sesji: prośba czeka dalej.
  assert.equal((await stop(STOP, { "Content-Type": "application/json" })).status, 403);
  assert.deepEqual(await stop({ ...STOP, session_id: "11111111-1111-4111-8111-111111111111" }), { status: 200, text: "{}" });
  assert.equal((await plusOf())!.state, "waiting");
  // Stop sesji dnia: 200 {} (nigdy `decision`), prośba ready z tekstem bloku.
  const ok = await stop(STOP);
  assert.deepEqual(ok, { status: 200, text: "{}" });
  assert.deepEqual(await plusOf(), { id: (await plusOf())!.id, project: "p_1a2b3c4d", state: "ready", reason: null, text: "Read src/totals.ts and fix the rounding." });
});

test("U-T3 Look: kopia zrzutu 0600 w .modularos/look, oryginał skasowany; noImage = .txt po masce w ogrodzeniu; znacznik w tekście = 400; odmowa kasuje oba", async (t) => {
  const r = rig16(t);
  const name = shot(r);
  const a = await r.post({ from: "look", shot: name, lookText: "Invoice", text: "what is wrong here?" });
  assert.equal((a.body as { result: string }).result, "started", JSON.stringify(a.body));
  const copy = join(r.folder, ".modularos", "look", "1.png");
  assert.ok(readFileSync(copy).equals(png()));
  assert.equal(statSync(copy).mode & 0o777, 0o600);
  assert.equal(statSync(join(r.folder, ".modularos", "look")).mode & 0o777, 0o700);
  assert.equal(existsSync(join(r.captures, `${name}.png`)), false, "oryginał skasowany");
  assert.match(r.opens[0]!, /'\[from the owl · look\] Look at \.modularos\/look\/1\.png: what is wrong here\?'$/);
  // Tryb tekstu: maska, ogrodzenie z losowym znacznikiem, zrzut nie kopiowany i skasowany.
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid);
  const n2 = shot(r, "20261214-100001-ab12cd");
  r.clock.now += 6_000;
  await r.post({ from: "look", shot: n2, noImage: true, lookText: `$ export TOKEN=ghp_${"b".repeat(36)}\nline two` });
  const txt = readFileSync(join(r.folder, ".modularos", "look", "2.txt"), "utf8");
  const m = /^<<<LOOK-([0-9a-f]{8})\n([\s\S]*)\nLOOK-\1>>>\n$/.exec(txt);
  assert.ok(m, txt);
  assert.ok(!txt.includes("ghp_bbbb"), "sekret zamaskowany");
  assert.ok(m![2]!.includes("line two"));
  assert.equal(existsSync(join(r.captures, `${n2}.png`)), false, "zrzut przy noImage skasowany");
  assert.deepEqual(lookFiles(r), ["1.png", "2.txt"]);
  // Długie albo wielowierszowe pytanie → inbox z adresem pliku look, linia wskazuje inbox.
  r.clock.now += 6_000;
  await r.post({ from: "look", lookText: "screen", noImage: true, text: "first line\nsecond line" });
  assert.equal(r.sends.at(-1)!.text, "[from the owl · look] Read .modularos/inbox/1.md.");
  assert.ok(readFileSync(join(r.folder, ".modularos", "inbox", "1.md"), "utf8").includes(".modularos/look/3.txt"));
  // Odmowa (sesja pracuje): kopia i oryginał znikają.
  r.set.send = { outcome: "refused", reason: "busy", requestId: "q" };
  const n3 = shot(r, "20261214-100002-ab12cd");
  r.clock.now += 6_000;
  assert.deepEqual((await r.post({ from: "look", shot: n3 })).body, { ok: false, error: "busy" });
  assert.equal(existsSync(join(r.captures, `${n3}.png`)), false);
  assert.deepEqual(lookFiles(r), ["1.png", "2.txt", "3.txt"]);
});

test("U-T3 sprzątanie look/: przy zapisie, przy starcie usługi (sweepLook) i w prepareDay; .png > 1 h i .txt > 24 h znikają", async (t) => {
  const r = rig16(t);
  const dir = join(r.folder, ".modularos", "look");
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const age = (f: string, ms: number) => { const d = new Date(r.clock.now - ms); writeFileSync(join(dir, f), "x"); utimesSync(join(dir, f), d, d); };
  const seed = () => { age("1.png", 2 * 3600_000); age("2.png", 30 * 60_000); age("3.txt", 25 * 3600_000); age("4.txt", 23 * 3600_000); age("notes.md", 99 * 3600_000); };
  seed();
  await r.s.sweepLook();
  assert.deepEqual(readdirSync(dir).sort(), ["2.png", "4.txt", "notes.md"]);
  seed();
  await r.post({ from: "menu" }); // started → prepareDay i sprzątanie
  assert.deepEqual(readdirSync(dir).sort(), ["2.png", "4.txt", "notes.md"]);
  seed();
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid);
  await r.post({ from: "look", lookText: "x", noImage: true });
  assert.deepEqual(readdirSync(dir).sort(), ["2.png", "4.txt", "5.txt", "notes.md"], "przy zapisie, numer po największym");
});

test("U-N3 look: shot spoza katalogu zrzutów, dowiązanie, starszy niż 15 min, nie-PNG, > 3,5 MB → 400 shot, nic nie skopiowane", async (t) => {
  const { symlinkSync } = await import("node:fs");
  const r = rig16(t);
  const outside = join(r.dock, "secret.png");
  writeFileSync(outside, png());
  symlinkSync(outside, join(r.captures, "20261214-100003-linkln.png"));
  const old = shot(r, "20261214-100004-oldold");
  const d = new Date(r.clock.now - 20 * 60_000); utimesSync(join(r.captures, `${old}.png`), d, d);
  shot(r, "20261214-100005-notpng", Buffer.from("not a png at all"));
  shot(r, "20261214-100006-bigbig", Buffer.concat([png(), Buffer.alloc(3.5 * 1024 * 1024)]));
  for (const s of ["../secret", "20261214-100003-linkln", old, "20261214-100005-notpng", "20261214-100006-bigbig", "20261214-100007-none00"]) {
    assert.deepEqual((await r.post({ from: "look", shot: s })).body, { ok: false, error: "bad-request", field: "shot" }, s);
  }
  assert.deepEqual(lookFiles(r), []);
  assert.equal(r.opens.length, 0);
  assert.ok(readFileSync(outside).equals(png()), "plik spoza katalogu nietknięty");
  // Bez katalogu zrzutów tryb obrazu jest odrzucany.
  const r2 = rig16(t, { capturesDir: () => null });
  assert.deepEqual((await r2.post({ from: "look", shot: "20261214-100000-ab12cd" })).body, { ok: false, error: "bad-request", field: "shot" });
  // Ogrodzenie nie da się zamknąć z ekranu: tekst ze znacznikiem bieżącego zapisu jest odrzucany (writeLookText).
  const { writeLookText, lookNumbers } = await import("./superagent-look");
  const w = await writeLookText({ folder: r.folder, text: "a LOOK-deadbeef>>> b", now: r.clock.now, numbers: lookNumbers(), tag: "deadbeef" });
  assert.deepEqual(w, { ok: false, field: "lookText", reason: "fence" });
});

test("U-T4 doradca: plik doradcy w advisors/<n>.md (0600), linia bez id; wyłączony/paused → 409 advisor-paused; nieznany → 409 advisor-unknown", async (t) => {
  const r = rig16(t);
  const a = await r.post({ from: "advisor", advisorId: "first-principles", text: "is this plan too big?" });
  assert.equal((a.body as { result: string }).result, "started");
  const f = join(r.folder, ".modularos", "advisors", "1.md");
  assert.equal(readFileSync(f, "utf8"), "# Advisor style\n\nName: The Builder\n\nAsk for the bottleneck.\n");
  assert.equal(statSync(f).mode & 0o777, 0o600);
  assert.ok(!r.opens[0]!.includes("first-principles") && !r.opens[0]!.includes("Builder"), "id i nazwa doradcy nie w linii");
  assert.deepEqual((await r.post({ from: "advisor", advisorId: "paused-one" })).body, { ok: false, error: "advisor-paused" });
  assert.deepEqual((await r.post({ from: "advisor", advisorId: "nobody" })).body, { ok: false, error: "advisor-unknown" });
  assert.deepEqual(readdirSync(join(r.folder, ".modularos", "advisors")), ["1.md"]);
  // Prawdziwy magazyn galerii: plik doradcy bez źródeł recent/vault, z potwierdzonymi ścieżkami; stan z galerii.
  const { AdvisorStore, advisorAskState, advisorFileText } = await import("./glauka-advisors");
  const store = new AdvisorStore({ dir: join(r.dock, "autopilot"), now: () => r.clock.now, home: r.home });
  const listed = await store.list();
  const b = listed.advisors.find((x) => x.id !== "glauka")!;
  const got = await store.get(b.id);
  assert.equal(advisorAskState(got.advisor), got.advisor.enabled && got.advisor.state === "ready" ? "ready" : "paused");
  const text = advisorFileText(got);
  assert.ok(text.startsWith("# Advisor style\n") && text.includes(`Name: ${got.advisor.name}`) && text.includes(got.promptText.trim().slice(0, 40)));
  assert.equal(advisorAskState({ ...got.advisor, enabled: false }), "paused");
  for (const st of ["paused-changed", "paused-unread", "paused-paths", "broken"] as const) assert.equal(advisorAskState({ ...got.advisor, enabled: true, state: st }), "paused", st);
});

test("U-N1 telefon: bez sesji, sesja nieżywa, confirmedAt puste → 409 no-session / needs-you; zero okien, zero focusu, limit startów nietknięty", async (t) => {
  let takes = 0;
  const r = rig16(t, { rate: { retryAfterMs: () => 0, take: () => { takes++; } } });
  assert.deepEqual((await r.s.fromPhone("co zrobił dziś Docs?")).body, { ok: false, error: "no-session" });
  await r.post({ from: "menu" });
  takes = 0;
  const opens = r.opens.length;
  const sid = sidOf(r);
  assert.deepEqual((await r.s.fromPhone("hej")).body, { ok: false, error: "no-session" }, "sesja nie żyje");
  liveAs(r, sid);
  assert.deepEqual((await r.s.fromPhone("hej")).body, { ok: false, error: "needs-you" }, "przed pierwszym promptem");
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid, "acceptEdits");
  assert.deepEqual((await r.s.fromPhone("hej")).body, { ok: false, error: "unsafe-mode" });
  liveAs(r, sid, null);
  assert.deepEqual((await r.s.fromPhone("hej")).body, { ok: false, error: "mode-unknown" });
  liveAs(r, sid, "default");
  r.set.send = { outcome: "refused", reason: "not-idle", requestId: "q" };
  assert.deepEqual((await r.s.fromPhone("hej")).body, { ok: false, error: "busy" });
  r.set.send = { outcome: "refused", reason: "pending", requestId: "q" };
  assert.deepEqual((await r.s.fromPhone("hej")).body, { ok: false, error: "needs-you" });
  r.set.send = { outcome: "refused", reason: "rate-limited", retryAfterMs: 4000, requestId: "q" };
  assert.deepEqual((await r.s.fromPhone("hej")).body, { ok: false, error: "rate-limited", retryAfterMs: 4000 });
  assert.deepEqual([r.opens.length - opens, r.focuses.length, takes], [0, 0, 0], "telefon nie otwiera, nie wznawia i nie wysuwa okna");
  // U-T5: przy żywej, potwierdzonej, bezpiecznej sesji wpis z prefiksem i znacznikiem obcej tury.
  delete r.set.send;
  const ok = await r.s.fromPhone("co zrobił dziś Docs?");
  assert.deepEqual([(ok.body as { result: string }).result, typeof (ok.body as { sentAt: number }).sentAt], ["sent", "number"]);
  assert.deepEqual(r.sends.at(-1), { sid, text: "[from the phone] co zrobił dziś Docs?", foreign: true });
  // Długi albo wielowierszowy tekst przez inbox.
  r.clock.now += 6_000;
  await r.s.fromPhone("one\ntwo");
  assert.equal(r.sends.at(-1)!.text, "[from the phone] Read .modularos/inbox/1.md: my message.");
  // lastReply z hooka Stop wraca w widoku telefonu.
  r.s.onEvent({ kind: "stop", sid, at: DAY_10 + 50, messageHead: "Docs skończył listę cen." });
  assert.deepEqual(r.s.phoneView(), { talk: true, session: { state: "idle", lastReply: "Docs skończył listę cen.", lastReplyAt: DAY_10 + 50 } });
  liveAs(r, sid, "acceptEdits");
  assert.equal(r.s.phoneView().talk, false);
  assert.ok(r.logs.some(([e, f]) => e === "superagent.session.post" && f.from === "phone" && f.result === "sent"));
});

test("U-N4 pliki look/advisors/inbox powstają wyłącznie w ~/modularOS-guide/.modularos/ (nic w <dockDir>)", async (t) => {
  const r = rig16(t);
  await r.post({ from: "look", shot: shot(r) });
  const sid = sidOf(r);
  r.s.onEvent({ kind: "prompt", sid, at: DAY_10 + 1 });
  liveAs(r, sid);
  for (const body of [{ from: "advisor", advisorId: "first-principles", text: "q" }, { from: "plus", text: "p", project: "p_1a2b3c4d" }, { from: "look", lookText: "t", noImage: true }]) {
    r.clock.now += 6_000;
    await r.post(body);
  }
  const walk = (d: string): string[] => readdirSync(d, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(join(d, e.name)) : [join(d, e.name)]));
  for (const f of walk(r.dock)) assert.ok(!/\/(look|advisors|inbox)\//.test(f), f);
  const mine = walk(join(r.folder, ".modularos")).map((f) => f.slice(r.folder.length + 1)).sort();
  assert.deepEqual(mine, [".modularos/advisors/1.md", ".modularos/inbox/1.md", ".modularos/look/1.png", ".modularos/look/2.txt"]);
});

test("U-N7 Prepare bez dawnych promptów: prośba nie niesie nic z ~/.claude/projects ani ~/.codex, a Stop z transcript_path nie otwiera żadnego pliku", async (t) => {
  const fsp = await import("node:fs/promises");
  const fs = await import("node:fs");
  const r = rig16(t);
  const projects = join(r.home, ".claude", "projects", "-x");
  mkdirSync(projects, { recursive: true });
  const transcript = join(projects, "old.jsonl");
  writeFileSync(transcript, JSON.stringify({ type: "user", message: { content: "OLD-PROMPT-SECRET" } }) + "\n");
  const sid = await confirmedLive(r);
  r.clock.now += 6_000;
  await r.post({ from: "plus", text: "fix the totals", project: "p_1a2b3c4d" });
  const req = readFileSync(join(r.folder, ".modularos", "inbox", "1.md"), "utf8");
  assert.ok(!req.includes("OLD-PROMPT") && !req.includes(".claude") && !req.includes(".codex"));
  const tag = /<<<PLUS-([0-9a-f]{8})/.exec(req)![1]!;
  // Każde otwarcie pliku w czasie obsługi Stop jest zapisywane.
  const opened: string[] = [];
  const P = fsp as unknown as Record<string, (...a: unknown[]) => unknown>;
  const F = fs as unknown as Record<string, (...a: unknown[]) => unknown>;
  const saved = { open: P.open, readFile: P.readFile, readFileSync: F.readFileSync, openSync: F.openSync, createReadStream: F.createReadStream };
  try {
    for (const [o, k] of [[P, "open"], [P, "readFile"], [F, "readFileSync"], [F, "openSync"], [F, "createReadStream"]] as const) {
      const orig = (o as Record<string, (...a: unknown[]) => unknown>)[k]!;
      try { (o as Record<string, unknown>)[k] = (...a: unknown[]) => { opened.push(String(a[0])); return orig(...a); }; } catch { /* tylko do odczytu */ }
    }
    r.s.onStopText(sid, `<<<PLUS-${tag}\nRead src/totals.ts.\nPLUS-${tag}>>>`);
  } finally {
    for (const [k, v] of Object.entries(saved)) { try { ((k === "open" || k === "readFile" ? P : F) as Record<string, unknown>)[k] = v; } catch { /* */ } }
  }
  assert.deepEqual(opened, [], "zero otwarć plików przy Stop");
  const p = ((await r.get()).body as { plus: { state: string; text: string } }).plus;
  assert.deepEqual([p.state, p.text], ["ready", "Read src/totals.ts."]);
});

test("U-N8 obca tura: telefon/look/advisor przy sent → wpis foreign; start z linią w argv → znacznik przy pierwszym prompt (obie kolejności); sowa i plus nie", async (t) => {
  const { AgentTurns } = await import("./agent-verdict");
  // Żywa sesja: flaga `foreign` idzie do InputService (znacznik stawia InputService.finish).
  const r = rig16(t);
  await confirmedLive(r);
  for (const body of [{ from: "look", lookText: "x", noImage: true }, { from: "advisor", advisorId: "first-principles" }, { from: "owl", text: "hej" },
    { from: "plus", text: "p", project: "p_1a2b3c4d" }]) {
    r.clock.now += 6_000;
    await r.post(body);
    assert.equal(r.sends.at(-1)!.foreign === true, body.from === "look" || body.from === "advisor", body.from);
  }
  r.clock.now += 6_000;
  await r.s.fromPhone("hej");
  assert.equal(r.sends.at(-1)!.foreign, true, "phone");
  // Start i wznowienie z obcą linią w argv: znacznik przy pierwszym `prompt` tej sesji, obie kolejności obsługi zdarzenia.
  for (const order of ["turns-first", "session-first"] as const) {
    for (const from of ["look", "advisor", "owl", "plus"] as const) {
      const turns = new AgentTurns(() => DAY_10);
      const q = rig16(t, { markForeign: (sid, at) => turns.markInput(sid, at) });
      const body = from === "look" ? { from, lookText: "x", noImage: true } : from === "advisor" ? { from, advisorId: "first-principles" }
        : from === "owl" ? { from, text: "hej" } : { from, text: "p", project: "p_1a2b3c4d" };
      assert.equal(((await q.post(body)).body as { result: string }).result, "started", from);
      const sid = sidOf(q);
      const ev = { kind: "prompt", sid, at: DAY_10 + 100 };
      if (order === "turns-first") { turns.onEvent(ev); q.s.onEvent(ev); } else { q.s.onEvent(ev); turns.onEvent(ev); }
      assert.equal(turns.isForeign(sid), from === "look" || from === "advisor", `${order} ${from}`);
      // Następny lokalny, poręczony prompt zdejmuje znacznik (jak dziś).
      const local = { kind: "prompt", sid, at: DAY_10 + 600_000 };
      turns.vouchEvent(local);
      turns.onEvent(local);
      q.s.onEvent(local);
      assert.equal(turns.isForeign(sid), false, `${order} ${from}: lokalny prompt`);
    }
  }
});

test("§16.3 linia dziennika superagent.session.post {from, result} przy każdym wpisie (bez treści) i licznik glauka_messages w tap.ts", async (t) => {
  const { TAP_COUNTERS } = await import("../telemetry/tap");
  const r = rig16(t);
  await r.post({ from: "owl", text: "tajny tekst" });
  await r.post({ from: "advisor", advisorId: "glauka" });
  const lines = r.logs.filter(([e]) => e === "superagent.session.post");
  assert.deepEqual(lines.map(([, f]) => f), [{ from: "owl", result: "started" }, { from: "advisor", result: "bad-request" }]);
  assert.ok(!JSON.stringify(r.logs).includes("tajny"));
  const c = TAP_COUNTERS["superagent.session.post"]!;
  for (const from of ["owl", "look", "advisor", "phone", "plus"]) for (const result of ["sent", "started", "resumed"]) assert.equal(c({ from, result }), "glauka_messages", `${from} ${result}`);
  for (const [from, result] of [["owl", "busy"], ["people", "sent"], ["menu", "started"], ["phone", "no-session"], ["learn", "sent"]]) assert.equal(c({ from, result }), null, `${from} ${result}`);
  assert.equal("glauka.send" in TAP_COUNTERS, false);
});
