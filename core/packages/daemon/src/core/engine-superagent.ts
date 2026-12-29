/** Co usługa wie o silniku (WP-3.0 §7, WP-OKNO.md §3.5): czyta wyłącznie `app.json`, a prosi wyłącznie
 *  poleceniem `modularos app …`. Dla `modularos-app start` (agenta w projekcie zaczyna superagent, nie każda sesja)
 *  liczy się tylko otwarta rozmowa superagenta ze świeżego pliku; błąd, brak pliku albo stary zapis = null (odmowa). */
import { execFile } from "node:child_process";
import { open } from "node:fs/promises";
import { join } from "node:path";
import type { TerminalRun } from "../terminal-app";

/** Silnik odświeża `at` co 30 s; starszy plik = silnik nie działa. */
export const ENGINE_FRESH_MS = 90_000;
const FILE_MAX = 1024 * 1024;
const CALL_MS = 10_000;
/** Tyle ma polecenie, które dostało prośbę o koniec, zanim zginie. */
const KILL_MS = 3_000;

/** Katalog danych silnika: ta sama ścieżka co w `engine/src/paths.mjs`. */
export const engineDataDir = (home: string, platform: string = process.platform): string =>
  platform === "linux" ? join(home, ".local", "state", "modularos-engine") : join(home, "Library", "Application Support", "modularos-engine");
export const engineAppFile = (home: string): string => join(engineDataDir(home), "app.json");

type Obj = Record<string, unknown>;
const obj = (v: unknown): Obj | null => (v && typeof v === "object" && !Array.isArray(v) ? v as Obj : null);
const text = (v: unknown): string | null => (typeof v === "string" && v ? v : null);

/** Zawartość `app.json`; null = nie ma go, jest za duży albo uszkodzony. */
async function readApp(home: string): Promise<Obj | null> {
  try {
    const f = await open(engineAppFile(home), "r");
    try {
      const st = await f.stat();
      if (!st.isFile() || st.size > FILE_MAX) return null;
      const o = obj(JSON.parse(await f.readFile("utf8")));
      return o?.v === 1 ? o : null;
    } finally { await f.close(); }
  } catch { return null; }
}

const isFresh = (o: Obj | null, now: number): boolean => typeof o?.at === "string" && Math.abs(now - Date.parse(o.at)) <= ENGINE_FRESH_MS;

export async function engineSuperagentSid(home: string, now: number = Date.now()): Promise<string | null> {
  const o = await readApp(home), s = obj(o?.superagent);
  return isFresh(o, now) && s?.open === true ? text(s.session) : null;
}

/** Praca z `/delegate`, jak podaje ją silnik. */
export interface EngineWork {
  id: string; session: string | null; title: string; from: string | null; state: string; reason: string | null; until: string | null;
  held: "asked" | "ready" | null; open: boolean; at: string; wrote: string; said: string | null; sent: boolean;
}
/** Osoba albo wspólny komputer w pełnym oknie (WP-OKNO-2.md §4.2): `needs` = co czeka na człowieka, `last` = najwyżej jedna rzecz w toku. */
export interface EnginePerson {
  who: string; name: string; device: string; online: boolean; mine: boolean; computer: boolean; met: boolean;
  needs: { id: string; kind: "question" | "file" | "computer"; text: string; at: string }[];
  last: { id: string; kind: string; mine: boolean; state: "new" | "lost" | "accept" | "sending" | "sent" | "shown" | "done"; text: string; at: string; why: string | null; again: boolean } | null;
}
/** `needs-approval` = Tailscale czeka, aż ktoś dopuści ten komputer. Silnik przed 3.5 go nie zna. */
export type EngineNetwork = "ok" | "no-tailscale" | "signed-out" | "needs-approval";
export interface EngineState {
  /** Fałsz = silnik milczy; reszta to ostatni znany stan. */
  engine: { ok: boolean; version: string | null; at: string | null };
  works: EngineWork[];
  /** `allow`: komputery tej osoby bez zgody na wysyłanie tu pracy, z gotowym poleceniem. */
  delegate: { ready: boolean; why: string | null; allow: { name: string; run: string }[] } | null;
  client: "claude" | "codex" | null;
  base: { files: { path: string; title: string; at: string }[]; private: number; daily: boolean } | null;
  /** null = silnik jeszcze nic o ludziach nie powiedział. `alone` tylko przy `ok`: w sieci nie ma Maca innego konta. */
  people: { network: EngineNetwork; alone?: true; list: EnginePerson[] } | null;
}
export type EngineReply = { ok: true } & Obj | { ok: false; error: string; note?: string };

const NETWORKS: EngineNetwork[] = ["ok", "no-tailscale", "needs-approval"];
function parseState(o: Obj): Omit<EngineState, "engine"> {
  const works = (Array.isArray(o.works) ? o.works : []).flatMap((raw): EngineWork[] => {
    const w = obj(raw), id = text(w?.id), state = text(w?.state), at = text(w?.at);
    if (!w || !id || !state || !at) return [];
    return [{ id, session: text(w.session), title: text(w.title) ?? "Work from a laptop", from: text(w.from), state, reason: text(w.reason), until: text(w.until),
      held: w.held === "asked" || w.held === "ready" ? w.held : null, open: w.open === true, at, wrote: text(w.wrote) ?? at, said: text(w.said), sent: w.sent === true }];
  }).slice(0, 50);
  const d = obj(o.delegate), b = obj(o.base), client = obj(o.superagent)?.client;
  const files = Array.isArray(b?.files) ? b.files.flatMap((raw) => {
    const f = obj(raw), path = text(f?.path);
    return path ? [{ path, title: text(f!.title) ?? path, at: text(f!.at) ?? "" }] : [];
  }) : null;
  return { works, delegate: typeof d?.ready === "boolean" ? { ready: d.ready, why: text(d.why),
    allow: (Array.isArray(d.allow) ? d.allow : []).flatMap((x: unknown) => { const a = obj(x), name = text(a?.name), run = text(a?.run); return name && run ? [{ name, run }] : []; }) } : null,
    client: client === "claude" || client === "codex" ? client : null,
    base: files ? { files, private: Number(b!.private) || 0, daily: b!.daily === true } : null,
    people: { network: NETWORKS.find((n) => n === o.network) ?? "signed-out", ...(o.network === "ok" && o.alone === true ? { alone: true as const } : {}), list: peopleOf(o) } };
}

const all = (v: unknown): Obj[] => (Array.isArray(v) ? v.flatMap((x) => { const y = obj(x); return y ? [y] : []; }) : []);
const cut = (v: unknown): string => { const t = text(v) ?? ""; return t.length >= 200 ? `${t.slice(0, 199)}…` : t; };
/** Rzecz wysłana przez człowieka: co z nią teraz, od najpilniejszego. Odpowiedź i plik są skończone, gdy dojdą; `accept` = plik
 *  czeka, aż osoba zgodzi się na pliki stąd. */
const STAGES = ["lost", "accept", "sending", "sent", "shown", "done"] as const;
function stage(i: Obj): typeof STAGES[number] | null {
  if (i.state === "undelivered" || i.state === "withdrawn") return "lost";
  if (i.state === "approved" && i.kind === "file" && i.hold === "accept") return "accept";
  if (i.state === "approved" || i.state === "sending") return "sending";
  if (i.kind === "question" && i.state === "delivered") return "sent";
  if (i.kind === "question" && i.state === "opened") return "shown";
  return ["delivered", "opened", "answered", "closed"].includes(String(i.state)) ? "done" : null;
}

/** Jedna osoba, jeden wiersz, ze wszystkiego, co silnik o niej mówi. Silnik przed 3.4 nie zna `team` ani `why`. */
function peopleOf(o: Obj): EnginePerson[] {
  const list = new Map<string, EnginePerson>();
  const person = (raw: unknown, online?: unknown): EnginePerson | null => {
    const p = obj(raw), who = text(p?.slug);
    if (!who) return null;
    let e = list.get(who);
    if (!e) list.set(who, e = { who, name: text(p!.name) ?? who, device: text(p!.device) ?? "", online: false, mine: p!.mine === true, computer: p!.computer === true, met: p!.met === true, needs: [], last: null });
    if (online === true) e.online = true;
    return e;
  };
  const team = new Set(all(o.team).map((t) => person(t, t.online)?.who));
  for (const w of all(o.waiting).sort((a, b) => String(a.at).localeCompare(String(b.at)))) {
    const e = person(w.from), id = text(w.id);
    if (!e || !id) continue;
    const kind = w.computer === true ? "computer" as const : w.kind === "file" ? "file" as const : "question" as const;
    if (kind === "computer") e.computer = true;
    if (kind === "question") e.met = true;
    e.needs.push({ id, kind, text: cut(w.text), at: text(w.at) ?? "" });
  }
  const sent = all(o.sent), recent = all(o.recent);
  for (const s of sent) { const e = person(s.to, s.online); if (e) e.met = true; }
  for (const x of recent) {
    const e = person(x, x.online);
    // Sama prośba o zgodę to jeszcze nie znajomość.
    if (e && !e.needs.some((n) => n.at === x.at && n.kind !== "question")) e.met = true;
  }
  for (const e of list.values()) {
    const mine = sent.filter((s) => obj(s.to)?.slug === e.who && text(s.id)), news = recent.find((x) => x.slug === e.who && x.unread === true);
    if (news) {
      const re = mine.filter((s) => s.state === "answered").at(-1);
      e.last = { id: text(re?.id) ?? e.who, kind: "answer", mine: false, state: "new", text: cut(news.last), at: text(news.at) ?? "", why: null, again: false };
      continue;
    }
    // Pytanie, które jest jeszcze u superagenta albo którego nie mógł wysłać: silnik nie ma go wśród wysłanych.
    const talk = recent.find((x) => x.slug === e.who), asked = obj(talk?.asked);
    if (asked && text(asked.id)) mine.push({ ...asked, kind: "question", text: talk!.last, at: talk!.at });
    for (const state of STAGES) {
      const i = mine.filter((s) => stage(s) === state).sort((a, b) => String(a.at).localeCompare(String(b.at))).at(-1);
      if (!i) continue;
      const open = state === "lost" || state === "accept" || state === "sending";
      e.last = { id: String(i.id), kind: text(i.kind) ?? "question", mine: true, state, text: cut(i.text), at: text(i.at) ?? "", why: open ? text(i.why) ?? text(i.note) : null, again: state === "lost" && i.canResend === true };
      break;
    }
  }
  // Wspólny komputer bez zgody (po „Stop”) nie jest nikim z listy, dopóki sam znów o nią nie poprosi.
  return [...list.values()].filter((e) => !e.computer || e.needs.length || team.has(e.who));
}

/** Gotowe uruchomienie od silnika; null = zły kształt (nic nie poprawiamy i nic nie dopisujemy). */
export function engineRun(v: unknown): TerminalRun | null {
  const r = obj(v), env = obj(r?.env) ?? {};
  if (typeof r?.cwd !== "string" || !r.cwd.startsWith("/") || !Array.isArray(r.args) || typeof r.args[0] !== "string" || !r.args[0].startsWith("/")) return null;
  if (!r.args.every((a) => typeof a === "string" && !a.includes("\0")) || !Object.values(env).every((x) => typeof x === "string")) return null;
  return { cwd: r.cwd, args: r.args as string[], env: env as Record<string, string> };
}

export class EngineApp {
  private known: Omit<EngineState, "engine"> = { works: [], delegate: null, client: null, base: null, people: null };
  private head: { version: string | null; at: string | null } = { version: null, at: null };
  private readAt = -Infinity;
  private reading: Promise<void> | null = null;

  constructor(private readonly o: { home: string; now?: () => number; tool?: string }) {}

  /** Stan z `app.json`, najwyżej sekundę stary (`fresh` = prosto z pliku); po uszkodzonym albo brakującym pliku zostaje ostatni znany. */
  async state(fresh = false): Promise<EngineState> {
    const now = (this.o.now ?? Date.now)();
    if (fresh || now - this.readAt >= 1000) {
      this.reading ??= readApp(this.o.home).then((o) => {
        if (o) { this.known = parseState(o); this.head = { version: text(o.engine), at: text(o.at) }; }
        this.readAt = now;
      }).finally(() => { this.reading = null; });
      await this.reading;
    }
    return { engine: { ok: isFresh(this.head, now), ...this.head }, ...this.known };
  }

  /** `modularos app …`: jeden wiersz JSON, zwykle do 10 s. Brak odpowiedzi w tym kształcie = `engine`. `halt` prosi
   *  polecenie o koniec (`SIGTERM`, żeby zabrało ze sobą to, co uruchomiło); obietnica kończy się razem z procesem. */
  call(args: readonly string[], input?: unknown, o: { ms?: number; halt?: AbortSignal } = {}): Promise<EngineReply> {
    this.readAt = -Infinity; // prośba zmienia stan: następne pytanie czyta plik od nowa
    return new Promise((resolve) => {
      let late: ReturnType<typeof setTimeout> | undefined;
      const child = execFile(this.o.tool ?? join(this.o.home, ".local", "bin", "modularos"), ["app", ...args],
        { ...(o.halt ? {} : { timeout: o.ms ?? CALL_MS }), killSignal: "SIGKILL", encoding: "utf8", maxBuffer: FILE_MAX, cwd: this.o.home }, (_err, out) => {
          clearTimeout(late);
          o.halt?.removeEventListener("abort", stop);
          try {
            const r = obj(JSON.parse(String(out).trim().split("\n").at(-1)!));
            const note = text(r?.note);
            resolve(r?.ok === true ? r as EngineReply : { ok: false, error: text(r?.error) ?? "engine", ...(note ? { note } : {}) });
          } catch { resolve({ ok: false, error: "engine" }); }
        });
      const stop = () => { child.kill("SIGTERM"); late = setTimeout(() => child.kill("SIGKILL"), KILL_MS); };
      if (o.halt?.aborted) stop(); else o.halt?.addEventListener("abort", stop, { once: true });
      child.stdin?.on("error", () => undefined);
      child.stdin?.end(input === undefined ? "" : typeof input === "string" ? input : JSON.stringify(input));
    });
  }
}
