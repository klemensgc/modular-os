/** Trasy pełnego okna `/api/window*` (WP-OKNO.md, punkt 3; WP-OKNO-2.md, punkty 2–4). Prawa żądania sprawdził już serwer
 *  (`window-guard.ts`); tu jest treść odpowiedzi, prośby do silnika i to, co wiadomo o rozmowach poza tablicą. Słów
 *  szukania, wiadomości, imion ani nazw plików nie ma w dzienniku ani w telemetrii. */
import { execFile } from "node:child_process";
import { createWriteStream } from "node:fs";
import { mkdtemp, readFile, realpath, rm, stat, statfs } from "node:fs/promises";
import { hostname, tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import type { Readable } from "node:stream";
import { finished, pipeline } from "node:stream/promises";
import { linkHandled } from "../linux-terminal";
import { LINUX, openFiles } from "../platform";
import { openTerminal, type TerminalAppLike } from "../terminal-app";
import { claudeThreads } from "./agent-jump";
import type { DockAgent } from "./dock-server";
import { EngineApp, engineRun, type EngineReply, type EngineWork } from "./engine-superagent";
import { SpawnRateLimiter } from "./spawn";
import { stripHiddenChars } from "./hidden-chars";
import { localDay } from "./work-archive";
import { findTalks, talksFor } from "./window-find";
import { composeSessions, plain, SessionHistory, wroteAt, type PastSession, type WindowRow, type WindowWay, type Wrote } from "./window-sessions";
import type { WindowIn } from "./window-guard";
import type { WindowSettings } from "./window-settings";

export interface WindowReply { status: number; body: Record<string, unknown> }

/** To, czego serwer tablicy chce od okna; wykonuje demon (wtyczka Obsidiana nie ma okna). */
export interface WindowApi {
  /** Stan bez ciasteczka: żadnego tytułu, sprawozdania ani nazwy pliku. */
  brief(): Promise<Record<string, unknown>>;
  /** `monitor` = pyta program okna, a nie strona: nikt teraz nie patrzy. */
  state(kind: WindowIn, rows: () => DockAgent[], monitor?: boolean): Promise<Record<string, unknown>>;
  note(path: string | null): Promise<WindowReply>;
  /** null = nieznana trasa. `gone` = strona zamknęła żądanie. */
  post(path: string, body: Record<string, unknown>, gone?: AbortSignal): Promise<WindowReply | null>;
  /** Plik do osoby: bajty prosto z żądania, długie na `size`. */
  file(bytes: Readable, size: number, who: string | null, name: string | null, gone?: AbortSignal): Promise<WindowReply>;
}

export interface BeganSession { session: string; client: "claude" | "codex"; cwd: string }

/** To, co rdzeń chce wiedzieć o rozmowach przy kliknięciu z okna. */
export interface WindowFacts {
  past(sid: string): PastSession | null;
  /** Aplikacja Claude zna tę rozmowę. */
  claudeApp(sid: string): boolean;
  /** Aplikacja ChatGPT jest i otwiera linki do rozmów Codexa. */
  chatgpt(): boolean;
  /** Okno terminala da się wyciągnąć na wierzch (na Wayland nie). */
  raises(): boolean;
  /** Proces, który trzyma plik rozmowy Codexa; null = na pewno nikt, undefined = nie wiadomo. */
  holder(sid: string): number | null | undefined;
  /** Świeże sprawdzenie przed otwarciem. */
  check(sid: string): Promise<void>;
  /** Okno zaczęło albo wznowiło rozmowę: tylko takie silnik może podsumować. */
  began(r: BeganSession): void;
}

/** Rdzeń tablicy widziany z okna. */
export interface WindowCore {
  windowWay(id: string, past: PastSession | null): WindowWay;
  windowProjects(rows: { id: string; sessionId: string | null; cwd: string }[]): Promise<Map<string, { label: string; root: string }>>;
  neutralDirs(): (string | null | undefined)[];
  sessionOfPid(pid: number): BeganSession | null;
  terminalOf(sid: string): string | null;
}

export interface WindowRoutesOptions {
  home: string; codexDir: string; version: string;
  core: () => WindowCore | null;
  terminal: TerminalAppLike | null;
  clients: () => ("claude" | "codex")[];
  settings: WindowSettings;
  engine?: EngineApp; history?: SessionHistory;
  /** Systemowe „otwórz” z argumentami (`open` na Macu, `xdg-open` na Linuksie). */
  open?: (args: string[]) => Promise<boolean>;
  tailscale?: () => Promise<boolean>; tmp?: string; freeBytes?: (dir: string) => Promise<number>;
  linux?: boolean; host?: string; now?: () => number;
  threads?: () => Promise<Set<string>>; chatgpt?: () => Promise<boolean>; holders?: typeof openFiles;
  log?: (event: string, fields?: Record<string, string | number | boolean | null>) => void;
}

const APPS_MS = 30_000;
const HOLDERS_MS = 10_000;
/** Dłużej nie czekamy na oddanie pracy: silnik sam cofa nieodebraną prośbę. */
const TAKE_MS = 5 * 60_000;
const START_MS = 10 * 60_000;
/** Szukanie superagenta: silnik daje sobie 45 s. */
const ASK_MS = 50_000;
/** Start superagenta to środowisko powłoki i dwa kroki po najwyżej 20 s, razem do 60 s. Pytanie jest zapisane na początku,
 *  więc przerwanie wcześniej pokazałoby błąd przy pytaniu, które i tak wyjdzie, a drugie wysłanie zdublowałoby je. */
const SAY_MS = 75_000;
/** Suma i kopia dużego pliku w silniku. */
const FILE_MS = 120_000;
const SPARE_BYTES = 2 * 1024 ** 3;
const ERROR_STATUS: Record<string, number> = { "bad-id": 400, "bad-path": 400, "bad-request": 400, "too-long": 400, gone: 404, over: 409, "not-yet": 409, "not-held": 409, "not-sent": 409, busy: 409,
  "rate-limit": 429, "no-take-over": 501, "no-terminal": 502, "no-client": 502, "old-client": 502, "sign-in": 502, limit: 502, "no-answer": 502, engine: 502, "no-room": 507 };
/** Kody silnika, które okno nazywa inaczej. */
const ENGINE_ERROR: Record<string, string> = { "unknown-person": "gone", "unknown-id": "gone", "not-resendable": "over", "rate-limited": "rate-limit", "bad-text": "bad-request" };
const FIND_ERRORS = ["no-client", "old-client", "sign-in", "limit"];

function refuse(code: string, note?: string): WindowReply {
  const error = ENGINE_ERROR[code] ?? code;
  return { status: ERROR_STATUS[error] ?? 502, body: { ok: false, error: error in ERROR_STATUS ? error : "engine", ...(error === "not-sent" && note ? { note } : {}) } };
}
const ok = (body: Record<string, unknown> = {}): WindowReply => ({ status: 200, body: { ok: true, ...body } });

/** Ścieżka pliku superagenta: względna, bez wychodzenia z bazy. */
function notePath(path: string | null): string | null {
  return path && path.length <= 300 && /^[^/~.-][^\\\u0000-\u001f]*\.md$/.test(path) && !path.split("/").some((s) => !s || s.startsWith(".")) ? path : null;
}

const ITEM_ID = /^[0-9a-f]{12}$/;
/** Nazwa osoby w silniku; trafia do polecenia jako argument, więc nigdy nie zaczyna się od `-`. */
const slug = (v: unknown): string | null => (typeof v === "string" && /^[a-z0-9][a-z0-9-]{0,99}$/.test(v) ? v : null);
const str = (v: unknown): string | null => (typeof v === "string" && v ? v : null);

/** Ostatni człon nazwy pliku bez znaków, których nie widać; null = nic z niej nie zostało. */
function fileName(raw: string | null): string | null {
  let name = stripHiddenChars(raw ?? "").replace(/[\n\t]/g, " ").split("/").at(-1)!.trim();
  const dot = name.lastIndexOf("."), end = dot > 0 && name.length - dot <= 16 ? name.slice(dot) : "";
  while (Buffer.byteLength(name) > 240) name = [...name.slice(0, name.length - end.length)].slice(0, -1).join("") + end;
  return !name || name === "." || name === ".." ? null : name;
}

/** Rozmowa z osobą dla strony: te same pola co w `person.json`, bez żadnej ścieżki. */
function threadOf(r: Record<string, unknown>, who: string): Record<string, unknown> {
  const p = (r.person ?? {}) as Record<string, unknown>;
  const items = (Array.isArray(r.items) ? r.items as Record<string, unknown>[] : []).flatMap((i) => {
    const item = { id: String(i.id), kind: String(i.kind), mine: i.mine === true, at: str(i.at) ?? "", text: str(i.text) ?? "", state: str(i.state) ?? "", shownAt: str(i.shownAt), draft: str(i.draft),
      why: str(i.why) ?? str(i.note), again: i.canResend === true, re: str(i.re), session: str(i.session), saved: i.kind === "file" && i.mine !== true && str(i.path) !== null };
    // Pliki przy odpowiedzi: osobne wiersze, inaczej nie byłoby widać, że przyszły.
    return [item, ...(Array.isArray(i.files) ? i.files : []).filter((f) => typeof f === "string").map((f, n) => ({ ...item, id: `${item.id}-${n + 1}`, kind: "file", text: basename(f), draft: null, why: null, again: false, saved: false }))];
  });
  return { ok: true, person: { who, name: str(p.name) ?? who, device: str(p.device) ?? "", online: p.online === true, mine: p.mine === true, computer: p.computer === true }, items };
}

const macOpen = (args: string[]): Promise<boolean> => new Promise((resolve) => { execFile("/usr/bin/open", args, { timeout: 5000 }, (err) => resolve(!err)); });

/** Aplikacja, która obsługuje `codex://`: ChatGPT albo dawny Codex. */
async function chatgptInstalled(): Promise<boolean> {
  if (LINUX) return linkHandled("codex");
  for (const app of ["ChatGPT", "Codex"]) if ((await readFile(`/Applications/${app}.app/Contents/Info.plist`, "latin1").catch(() => "")).includes("codex")) return true;
  return false;
}

export class WindowRoutes implements WindowApi, WindowFacts {
  readonly engine: EngineApp;
  private readonly history: SessionHistory;
  private readonly linux: boolean;
  private readonly now: () => number;
  private readonly rate: SpawnRateLimiter;
  private apps = { at: -Infinity, claude: new Set<string>(), chatgpt: false, raises: true, tailscale: false };
  private appsLoading: Promise<void> | null = null;
  private held = new Map<string, number | null>();
  private heldAt = -Infinity;
  private heldLoading: Promise<void> | null = null;
  /** Prace, o które poprosiło to okno: id → kiedy. Tylko dla nich usługa otwiera terminal. */
  private readonly asked = new Map<string, number>();
  /** Okna otwarte bez znanego numeru rozmowy: proces → kiedy. */
  private readonly starting = new Map<number, number>();
  private readonly told = new Set<string>();
  private readonly doing = new Set<string>();
  /** Pliki w drodze do silnika; `stop` je cofa, dopóki silnik ich nie przyjął. */
  private readonly files = new Set<{ to: string; stop: AbortController }>();
  /** Ostatnia lista rozmów: w niej szukamy. */
  private rows: Record<string, unknown>[] | null = null;
  private asking: { stop: AbortController; done: Promise<unknown> } | null = null;
  private timer: ReturnType<typeof setInterval> | null = null;
  private ticking = false;

  constructor(private readonly o: WindowRoutesOptions) {
    this.now = o.now ?? Date.now;
    this.linux = o.linux ?? LINUX;
    this.engine = o.engine ?? new EngineApp({ home: o.home, now: this.now });
    this.history = o.history ?? new SessionHistory({ home: o.home, codexDir: o.codexDir, now: this.now });
    this.rate = new SpawnRateLimiter(this.now);
  }

  stop(): void { if (this.timer) clearInterval(this.timer); this.timer = null; }
  /** Okno czeka na swój terminal, właśnie go otwiera albo nie zna jeszcze nowej rozmowy (odłożony restart). */
  get busy(): boolean { return this.asked.size > 0 || this.doing.size > 0 || this.starting.size > 0; }

  // ── Odczyty ──

  private can(kind: WindowIn | null) { return { act: kind === "window", takeOver: kind === "window" && this.linux, clients: this.o.clients() }; }

  async brief(): Promise<Record<string, unknown>> {
    const { engine } = await this.engine.state();
    return { ok: true, at: new Date(this.now()).toISOString(), version: this.o.version, in: null, can: this.can(null), engine };
  }

  async state(kind: WindowIn, rows: () => DockAgent[], monitor = false): Promise<Record<string, unknown>> {
    const core = this.o.core();
    if (kind === "window" && !monitor) this.history.open();
    const [s, past, settings] = await Promise.all([this.engine.state(), this.history.list(), this.o.settings.get(), this.loadApps()]);
    const live: WindowRow[] = core ? rows() : [];
    // Codex bez podłączonych haków nie mówi, że żyje: rozstrzyga to, kto trzyma plik rozmowy.
    this.loadHolders(past.filter((p) => p.client === "codex" && !p.headless).map((p) => p.sid));
    const projects = await core?.windowProjects([...live.flatMap((a) => (a.sessionId ? [{ id: a.closed ? `c:${a.sessionId}` : a.id, sessionId: a.sessionId, cwd: a.cwd ?? "" }] : [])),
      ...past.filter((p) => !p.headless).map((p) => ({ id: `c:${p.sid}`, sessionId: p.sid, cwd: p.cwd }))]);
    const sessions = composeSessions({ rows: live, past, home: this.o.home, now: this.now(), skip: core?.neutralDirs() ?? [],
      way: (id, p) => core?.windowWay(id, p) ?? { opens: null, over: true }, project: (id) => projects?.get(id) ?? null });
    this.rows = sessions;
    const working = new Set(live.filter((a) => a.group === "working").map((a) => a.sessionId));
    return {
      ok: true, at: new Date(this.now()).toISOString(), version: this.o.version, in: kind, host: this.o.host ?? hostname().replace(/\.local$/, "").replace(/-/g, " "),
      can: this.can(kind), engine: s.engine, settings,
      // Przeglądarka tylko czyta: nie otwiera rozmów i nie widzi ludzi.
      sessions: kind === "browser" ? sessions.map((r) => ({ ...r, opens: null })) : sessions,
      people: kind === "browser" || !s.people ? null : { ...s.people, tailscale: !this.linux && s.people.network !== "ok" && this.apps.tailscale },
      works: s.works.map((w) => ({ ...w, ...this.workWrote(w), busy: w.state === "working" && (w.held !== "ready" || working.has(w.session)) })),
      delegate: s.delegate,
      superagent: { home: "~/modularos-superagent", client: s.client ?? this.o.clients()[0] ?? "claude", running: sessions.some((r) => r.superagent && r.state !== "over") },
      base: s.base,
    };
  }

  /** Praca stoi w chwili przysłania albo późniejszej wiadomości człowieka, który ją przejął. */
  private workWrote(w: EngineWork): Wrote {
    const p = w.session ? this.history.get(w.session) : null, at = p?.said.length ? wroteAt(p) : 0;
    // Stara praca nie ma czasu przysłania i dostaje w jego miejsce `at`.
    return at > Date.parse(w.wrote) ? { wrote: new Date(at).toISOString(), unwritten: null } : { wrote: w.wrote, unwritten: w.wrote === w.at ? "moved" : "started" };
  }

  async note(path: string | null): Promise<WindowReply> {
    const p = notePath(path);
    if (!p) return refuse("bad-path");
    if (p.split("/")[0]!.toLowerCase() === "private") return refuse("gone");
    const r = await this.engine.call(["note", p]);
    return r.ok ? { status: 200, body: r } : refuse(r.error);
  }

  // ── Czynności ──

  async post(path: string, body: Record<string, unknown>, gone?: AbortSignal): Promise<WindowReply | null> {
    if (path === "/api/window/work") return this.work(body.id, body.do);
    if (path === "/api/window/superagent") return this.once("superagent", () => this.superagent(body));
    if (path === "/api/window/find" || path === "/api/window/ask") {
      if (typeof body.q !== "string" || !body.q.trim() || body.q.length > 500) return refuse("bad-request");
      return path === "/api/window/find" ? this.find(body.q) : this.ask(body.q, gone);
    }
    if (path === "/api/window/people") return body.do === "read" ? this.people(body) : this.once(`people:${JSON.stringify(body)}`, () => this.people(body));
    if (path === "/api/window/show") return this.show(body);
    if (path === "/api/window/settings") {
      const settings = await this.o.settings.change(body);
      return settings ? ok({ settings }) : refuse("bad-request");
    }
    if (path === "/api/window/daily") {
      if (typeof body.on !== "boolean") return refuse("bad-request");
      const r = await this.engine.call(["daily", body.on ? "on" : "off"]);
      return r.ok ? ok({ daily: r.daily === true }) : refuse(r.error);
    }
    return null;
  }

  /** Ta sama czynność nie idzie dwa razy naraz. */
  private async once(key: string, run: () => Promise<WindowReply>): Promise<WindowReply> {
    if (this.doing.has(key)) return refuse("busy");
    this.doing.add(key);
    try { return await run(); } finally { this.doing.delete(key); }
  }

  private async work(id: unknown, act: unknown): Promise<WindowReply> {
    if (typeof id !== "string" || !ITEM_ID.test(id)) return refuse("bad-id");
    if (act !== "take" && act !== "finish" && act !== "send") return refuse("bad-request");
    if (!this.linux) return refuse("no-take-over");
    return this.once(`work:${id}`, async () => {
      const s = await this.engine.state(true), w = s.works.find((x) => x.id === id);
      if (!s.engine.ok) return refuse("engine");
      if (!w) return refuse("gone");
      if (act === "take" && w.held === "ready" && w.open) {
        // Okno już jest: na wierzch, nigdy drugie.
        const tty = w.session ? this.o.core()?.terminalOf(w.session) : null;
        if (tty) await this.o.terminal?.focusTab(tty);
        return ok({ held: "ready" });
      }
      const at = this.now();
      const r = await this.engine.call(["work", act, id]);
      if (!r.ok) return refuse(r.error);
      if (act !== "take") { this.asked.delete(id); return ok(); }
      this.asked.set(id, at);
      this.watch();
      return ok({ held: r.held === "ready" ? "ready" : "asked" });
    });
  }

  // ── Szukanie ──

  private talks() {
    return (this.rows ?? []).map((r) => {
      const p = this.history.get(String(r.session));
      return { id: String(r.id), title: str(r.title), project: str(r.project), at: Date.parse(String(r.wrote)), said: p?.said ?? [], cwd: p?.cwd ?? null };
    });
  }

  private find(q: string): WindowReply {
    this.history.open();
    return ok({ ready: this.rows !== null && this.history.ready, hits: findTalks(this.talks(), q).map((h) => ({ id: h.id, said: plain(h.said) })) });
  }

  /** Superagent szuka po sensie: jedno polecenie naraz, nowe przerywa stare, a zamknięte żądanie kończy proces. */
  private async ask(q: string, gone?: AbortSignal): Promise<WindowReply> {
    const before = this.asking, stop = new AbortController(), halt = () => stop.abort();
    before?.stop.abort();
    gone?.addEventListener("abort", halt, { once: true });
    if (gone?.aborted) halt();
    const timer = setTimeout(halt, ASK_MS);
    const run = async (): Promise<WindowReply> => {
      await before?.done.catch(() => undefined);
      if (stop.signal.aborted) return refuse("no-answer");
      // Bez folderu rozmowy silnik nie wie, czy człowiek go nie wykluczył.
      const talks = talksFor(this.talks().filter((t) => t.cwd), q).map((t) => ({ id: t.id, cwd: t.cwd, title: t.title ?? "", project: t.project ?? "", at: localDay(t.at), words: t.words }));
      const r = await this.engine.call(["find"], { q, talks }, { halt: stop.signal });
      if (!r.ok) return refuse(FIND_ERRORS.includes(r.error) ? r.error : "no-answer");
      const said = typeof r.said === "string" ? plain(r.said) : null, sent = new Set(talks.map((t) => t.id));
      return said ? ok({ said, ids: [...new Set(Array.isArray(r.ids) ? r.ids as string[] : [])].filter((x) => sent.has(x)).slice(0, 3) }) : refuse("no-answer");
    };
    const mine = this.asking = { stop, done: run() };
    try { return await mine.done; } finally {
      clearTimeout(timer);
      gone?.removeEventListener("abort", halt);
      if (this.asking === mine) this.asking = null;
    }
  }

  // ── Ludzie ──

  private async people(b: Record<string, unknown>): Promise<WindowReply> {
    const who = slug(b.who), id = typeof b.id === "string" && ITEM_ID.test(b.id) ? b.id : null, words = typeof b.text === "string" ? b.text : null;
    if (["ask", "draft", "read", "forget", "stop"].includes(String(b.do)) && !who) return refuse("bad-request");
    if (["answer", "draft", "again"].includes(String(b.do)) && !id) return refuse("bad-id");
    if (["ask", "answer"].includes(String(b.do)) && !words?.trim()) return refuse("bad-request");
    /** Pytanie, na które już odpowiedziano gdzie indziej, jest załatwione, a nie nieznane. */
    const settled = (r: EngineReply): WindowReply => r.ok ? ok() : r.error === "unknown-id" ? refuse("over") : refuse(r.error, r.note);
    switch (b.do) {
      case "read": {
        const r = await this.engine.call(["thread", who!, "--read"]);
        return r.ok ? { status: 200, body: threadOf(r, who!) } : refuse(r.error);
      }
      case "ask": case "draft": {
        const r = await this.engine.call(["say", "--from", "person", "--to", who!, ...(b.do === "draft" ? ["--re", id!] : [])], words ?? "", { ms: SAY_MS });
        // Pytanie jest już zapisane, więc nieudany terminal go nie gubi: weźmie je następna rozmowa superagenta.
        if (r.ok && r.to === "start") await this.openRun(r, true);
        return settled(r);
      }
      case "answer": return settled(await this.engine.call(["answer", id!], words));
      case "again": { const r = await this.engine.call(["resend", id!]); return r.ok ? ok() : refuse(r.error, r.note); }
      // Co się stało z plikiem, mówi odpowiedź na jego własne żądanie: silnik mógł go już przyjąć.
      case "stop": for (const f of this.files) if (f.to === who) f.stop.abort(); return ok();
      case "forget": return settled(await this.engine.call(["forget", who!]));
      default: return refuse("bad-request");
    }
  }

  async file(bytes: Readable, size: number, who: string | null, raw: string | null, gone?: AbortSignal): Promise<WindowReply> {
    const to = slug(who), name = fileName(raw), root = this.o.tmp ?? tmpdir();
    const free = this.o.freeBytes ?? (async (dir: string) => { const d = await statfs(dir); return d.bavail * d.bsize; });
    const no = !to || !name ? "bad-request" : await free(root) < size + SPARE_BYTES ? "no-room" : null;
    // Przeglądarka słucha odpowiedzi dopiero, gdy wyśle całość.
    if (no) { bytes.resume(); await finished(bytes).catch(() => undefined); return refuse(no); }
    const mine = { to: to!, stop: new AbortController() }, { signal } = mine.stop, halt = () => mine.stop.abort();
    return this.once(`file:${Math.random()}`, async () => {
      const dir = await mkdtemp(join(root, "modularos-window-"));
      this.files.add(mine);
      gone?.addEventListener("abort", halt, { once: true });
      if (gone?.aborted) halt();
      try {
        const path = join(dir, name!);
        try { await pipeline(bytes, createWriteStream(path, { flags: "wx", mode: 0o600 }), { signal }); }
        catch (e) { return refuse(signal.aborted ? "no-answer" : (e as { code?: string }).code === "ENOSPC" ? "no-room" : "bad-request"); }
        const r = signal.aborted ? null : await this.engine.call(["file", "--to", to!, path], undefined, { halt: AbortSignal.any([signal, AbortSignal.timeout(FILE_MS)]) });
        return r?.ok ? ok() : !r || signal.aborted ? refuse("no-answer") : refuse(r.error, r.note);
      } finally {
        this.files.delete(mine);
        gone?.removeEventListener("abort", halt);
        await rm(dir, { recursive: true, force: true });
      }
    });
  }

  /** Pokazuje w systemie plik od osoby, folder superagenta albo Tailscale. Ścieżkę zna silnik, nigdy strona. */
  private async show(b: Record<string, unknown>): Promise<WindowReply> {
    const open = this.o.open ?? macOpen, shown = async (args: string[]) => ((await open(args)) ? ok() : refuse("gone"));
    if (b.what === "files") {
      const base = join(this.o.home, "modularos-superagent", "base");
      return (await stat(base).catch(() => null))?.isDirectory() ? shown([base]) : refuse("gone");
    }
    if (b.what === "tailscale") return this.linux ? refuse("bad-request") : shown(["-a", "Tailscale"]);
    const who = slug(b.who);
    if (b.what !== undefined || !who || typeof b.id !== "string") return refuse("bad-request");
    if (!ITEM_ID.test(b.id)) return refuse("bad-id");
    const r = await this.engine.call(["thread", who]);
    if (!r.ok) return refuse(r.error);
    const item = (Array.isArray(r.items) ? r.items as Record<string, unknown>[] : []).find((i) => i.id === b.id && i.kind === "file" && i.mine !== true);
    const real = (p: string | null) => (p ? realpath(p).catch(() => null) : null);
    const [path, received] = await Promise.all([real(str(item?.path)), real(join(this.o.home, "modularos-received"))]);
    if (!path || !received || !path.startsWith(received + "/")) return refuse("gone");
    return shown(this.linux ? [dirname(path)] : ["-R", path]);
  }

  private async superagent(b: Record<string, unknown>): Promise<WindowReply> {
    if (b.id !== undefined && (typeof b.id !== "string" || !ITEM_ID.test(b.id))) return refuse("bad-id");
    if (b.text !== undefined && (typeof b.text !== "string" || !b.text.trim() || b.id !== undefined)) return refuse("bad-request");
    if (typeof b.text === "string" && b.text.length > 4000) return refuse("too-long");
    const wait = this.rate.retryAfterMs();
    if (wait > 0) return { status: 429, body: { ok: false, error: "rate-limit", retryAfterMs: wait } };
    this.rate.take();
    const r = await this.engine.call(["open", "--from", "window", ...(typeof b.id === "string" ? [b.id] : [])], b.text === undefined ? undefined : { text: b.text });
    if (!r.ok) return refuse(r.error);
    if (r.to !== "start") return ok();
    return (await this.openRun(r, true)) ? ok() : refuse("no-terminal");
  }

  /** Okno terminala z gotowym uruchomieniem od silnika. */
  private async openRun(r: EngineReply & { ok: true }, fresh: boolean): Promise<boolean> {
    const run = engineRun(r.run);
    const o = run && this.o.terminal ? await openTerminal(this.o.terminal, run) : null;
    this.o.log?.("window.open-run", { ok: o?.ok === true, fresh, why: !run ? "bad-run" : !this.o.terminal ? "no-terminal" : o?.ok ? null : o?.error ?? null });
    if (o?.ok && fresh && o.pid) { this.starting.set(o.pid, this.now()); this.watch(); }
    return o?.ok === true;
  }

  /** Raz, po starcie usługi: przejęcia, o które okno poprosiło przed jej restartem. Uruchomienie da się odebrać tylko raz,
   *  więc praca, której terminal człowiek zamknął sam, nie otwiera się drugi raz. */
  async adopt(): Promise<void> {
    if (!this.linux) return;
    for (const w of (await this.engine.state(true)).works) {
      if (w.held === "asked") this.asked.set(w.id, this.now());
      else if (w.held === "ready" && !w.open) await this.fetch(w.id);
    }
    if (this.asked.size) this.watch();
  }

  /** Odbiera gotowe uruchomienie i otwiera z nim terminal. */
  private fetch(id: string): Promise<WindowReply> {
    return this.once(`work:${id}`, async () => {
      const r = await this.engine.call(["work", "run", id]);
      // „Gotowa” mogło zostać po poprzednim przejęciu: czekamy na następny stan.
      if (!r.ok && r.error === "not-ready") return refuse("not-yet");
      this.asked.delete(id);
      if (r.ok && !(await this.openRun(r, false))) await this.engine.call(["work", "finish", id]);
      return ok();
    });
  }

  private watch(): void {
    if (this.timer) return;
    this.timer = setInterval(() => { void this.tick(); }, 1000);
    this.timer.unref?.();
  }

  /** Raz na sekundę, tylko gdy na coś czekamy: praca gotowa do odebrania i numer nowej rozmowy. */
  async tick(): Promise<void> {
    if (this.ticking) return;
    this.ticking = true;
    try {
      const now = this.now();
      for (const [pid, at] of this.starting) {
        const s = this.o.core()?.sessionOfPid(pid);
        if (s) this.began(s);
        if (s || now - at > START_MS) this.starting.delete(pid);
      }
      if (this.asked.size) {
        const { works } = await this.engine.state();
        for (const [id, at] of this.asked) {
          const w = works.find((x) => x.id === id);
          if (!w || ["done", "failed", "stopped"].includes(w.state) || now - at > TAKE_MS) { this.asked.delete(id); continue; }
          if (w.held !== "ready" || w.open || this.doing.has(`work:${id}`)) continue;
          await this.fetch(id);
        }
      }
    } finally {
      this.ticking = false;
      if (!this.asked.size && !this.starting.size) this.stop();
    }
  }

  // ── Fakty dla rdzenia ──

  past(sid: string): PastSession | null { return this.history.get(sid); }
  claudeApp(sid: string): boolean { return this.apps.claude.has(sid); }
  chatgpt(): boolean { return this.apps.chatgpt; }
  raises(): boolean { return this.apps.raises; }
  holder(sid: string): number | null | undefined { return this.held.get(sid); }

  async check(sid: string): Promise<void> {
    // Klik może przyjść przed pierwszą listą: usługa wstała od nowa, a strona pokazuje jeszcze starą.
    await Promise.all([this.history.list(), this.loadApps()]);
    if (this.history.get(sid)?.client === "codex") await this.readHolders([sid]);
  }

  began(r: BeganSession): void {
    if (this.told.has(r.session)) return;
    this.told.add(r.session);
    void this.engine.call(["began"], r).then((x) => { if (!x.ok) { this.told.delete(r.session); this.o.log?.("window.began-failed", { why: x.error }); } });
  }

  private async loadApps(): Promise<void> {
    if (!this.appsLoading && this.now() - this.apps.at >= APPS_MS) {
      this.appsLoading = Promise.all([(this.o.threads ?? claudeThreads)().catch(() => new Set<string>()), (this.o.chatgpt ?? chatgptInstalled)().catch(() => false), this.o.terminal?.raises?.().catch(() => false) ?? true,
        (this.o.tailscale ?? (() => stat("/Applications/Tailscale.app").then(() => true, () => false)))()])
        .then(([claude, chatgpt, raises, tailscale]) => { this.apps = { at: this.now(), claude, chatgpt, raises, tailscale }; }).finally(() => { this.appsLoading = null; });
    }
    if (this.apps.at === -Infinity) await this.appsLoading;
  }

  private loadHolders(sids: string[]): void {
    if (this.heldLoading || this.now() - this.heldAt < HOLDERS_MS) return;
    this.heldLoading = this.readHolders(sids, true).finally(() => { this.heldAt = this.now(); this.heldLoading = null; });
  }

  private async readHolders(sids: string[], all = false): Promise<void> {
    const files = new Map(sids.flatMap((s) => { const p = this.history.get(s); return p?.client === "codex" ? [[s, p.file] as const] : []; }));
    const got = await (this.o.holders ?? openFiles)([...files.values()]);
    const next = all ? new Map<string, number | null>() : this.held;
    for (const [sid, file] of files) { if (got) next.set(sid, got.get(file) ?? null); else next.delete(sid); }
    this.held = next;
  }
}
