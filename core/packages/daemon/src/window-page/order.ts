/** Kolejność, sekcje i zwijanie okna (WP-OKNO-2.md, punkty 1.2, 2.1, 3 i 4.2). Jedyne miejsce, które decyduje, co widać
 *  i w jakiej kolejności: rysowanie bierze gotowy wynik i nie porównuje czasu ani stanu. */

/** Rozmowa na liście (WP-OKNO.md, punkt 3.2). `wrote` = ostatnia wiadomość człowieka, a gdy jej nie ma, to, co mówi `unwritten`;
 *  `at` = ostatni ruch agenta. */
export interface Session {
  id: string; session: string; project: string | null; folder: string; title: string | null; client: "claude" | "codex"; superagent: boolean;
  state: "needs" | "failed" | "working" | "done" | "idle" | "over"; line: string | null; at: string; wrote: string; unwritten: "started" | "moved" | null;
  opens: "terminal" | "claude-app" | "chatgpt-app" | "new-terminal" | null; ask: Ask | null;
}
export type Ask =
  | { kind: "permission"; request: string; tool: string; text: string; about: string | null; cut: boolean }
  | { kind: "question"; request: string; parts: AskPart[] }
  | { kind: "open"; text: string | null };
export interface AskPart { text: string; multi: boolean; options: { label: string; about: string }[] }

/** Praca z `/delegate` (WP-OKNO.md, punkt 3.3). */
export interface Work {
  id: string; session: string | null; title: string | null; from: string | null;
  state: "checking" | "needs" | "starting" | "working" | "waiting" | "done" | "failed" | "stopped"; reason: string | null; until: string | null;
  held: null | "asked" | "ready"; open: boolean; busy: boolean; at: string; wrote: string; unwritten: "started" | "moved" | null; said: string | null; sent: boolean;
}

export type Fold = "today" | "yesterday" | "earlier" | "people";
/** „Customize full view”. `fold`: null = człowiek nie wybierał, true = zwinął, false = rozwinął. */
export interface Settings {
  agents: "claude" | "codex" | "both"; by: "time" | "folder"; newest: "wrote" | "moved"; first: "needs" | "newest"; back: 1 | 7 | 30;
  logo: boolean; project: boolean; time: boolean; people: boolean; fold: Record<Fold, boolean | null>;
}

/** `at` = czas, który ustawia kolejność; `moved` = ostatni ruch; `time` = to, co stoi po prawej, a `about` = co ten czas znaczy. */
export type Row = { id: string; at: number; moved: number; time: string; about: string } & ({ session: Session; work?: undefined } | { work: Work; session?: undefined });
export interface Group {
  key: string; name: string; path: string; owl: boolean; rows: Row[]; hidden: number; open: boolean;
  /** Sekcja dnia albo „Needs you”; bez tego folder. */
  day: boolean;
  /** Coś tu czeka na człowieka: nie da się zwinąć. */
  must: boolean;
  /** Ile zwiniętych właśnie pracuje. */
  working: number;
  /** Wiek zwiniętego folderu i co on znaczy. */
  time: string; about: string;
  /** Zmienia się, gdy w folderze wydarzyło się coś nowego. Sam postęp pracującego agenta nim nie jest. */
  sign: string;
}
/** Foldery: wybór człowieka trzyma się, dopóki `sign` się nie zmieni; `all` = pokazane także starsze. Żyje tyle co okno. */
export interface Choice { pick: Map<string, { open: boolean; sign: string }>; all: Set<string> }

export const QUIET_AFTER_MS = 4 * 3_600_000;
const OWL = "superagent", MINUTE = 60_000, HOUR = 60 * MINUTE, DAY = 24 * HOUR;

const waits = (r: Row) => r.session?.state === "needs";
const live = (r: Row) => (r.session ? r.session.state !== "over" : !["done", "failed", "stopped"].includes(r.work.state));
const busy = (r: Row) => (r.session ? ["needs", "failed", "working"].includes(r.session.state) : live(r));
const atWork = (r: Row) => (r.session ?? r.work).state === "working";

// ── Czas

/** Północ sprzed `back` dni, zegarem tego komputera. */
function midnight(now: number, back = 0): number { const d = new Date(now); d.setHours(0, 0, 0, 0); d.setDate(d.getDate() - back); return d.getTime(); }
export const age = (ms: number): string => (ms < MINUTE ? "now" : ms < HOUR ? `${Math.floor(ms / MINUTE)}m` : ms < DAY ? `${Math.floor(ms / HOUR)}h` : `${Math.floor(ms / DAY)}d`);
export const clock = (at: string | number): string => new Date(at).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
const dayOf = (at: number, now: number) => (at >= midnight(now) ? "today" : at >= midnight(now, 1) ? "yesterday" : "earlier");
/** Dziś wiek, wczoraj godzina, dawniej dzień. */
function when(at: number, now: number): string {
  const day = dayOf(at, now), d = new Date(at);
  return day === "today" ? age(now - at) : day === "yesterday" ? clock(at) : at >= midnight(now, 6) ? d.toLocaleDateString("en-GB", { weekday: "short" }) : `${d.getDate()} ${d.toLocaleDateString("en-US", { month: "short" })}`;
}

/** Całe zdanie o czasie z `when` albo `age`: godzina, a w innym dniu dzień i godzina. */
function about(what: "Waiting since" | "You last wrote" | "Last activity" | "Started", at: number, now: number): string {
  const d = new Date(at), today = dayOf(at, now) === "today", word = what === "Waiting since" ? "" : today ? "at " : "on ";
  return `${what} ${word}${today ? "" : `${d.getDate()} ${d.toLocaleDateString("en-US", { month: "short" })}, `}${clock(at)}`;
}

/** Od najnowszego. Przy „Any activity” kto pracuje i ruszył się w ostatniej minucie, liczy się jako „teraz”, więc dwaj pracujący
 *  agenci nie zamieniają się miejscami co odświeżenie. Samo mijanie minut niczego nie przestawia. */
function newest(now: number) {
  type Item = { at: number; key: string; moving: boolean };
  const time = (x: Item) => (x.moving && now - x.at < MINUTE ? Infinity : Math.floor(x.at / MINUTE));
  return (a: Item, b: Item) => { const x = time(a), y = time(b); return x !== y ? (x > y ? -1 : 1) : Number(b.moving) - Number(a.moving)
    || (a.moving ? 0 : b.at - a.at) || (a.key < b.key ? -1 : 1); };
}
function sorted(rows: Row[], set: Settings, now: number): Row[] {
  return rows.map((r) => ({ r, at: r.at, key: r.id, moving: set.newest === "moved" && atWork(r) })).sort(newest(now)).map((x) => x.r);
}

// ── Lista

function all(sessions: Session[], works: Work[], set: Settings, now: number): Row[] {
  // Kto czeka i stoi na górze, ma czas od kiedy czeka: ostatnia wiadomość człowieka bywa sprzed wielu godzin pracy agenta.
  const row = (x: Session | Work, how: (at: number, now: number) => string) => {
    const ahead = set.first === "needs" && x.state === "needs", wrote = set.newest === "wrote" && !ahead, at = Date.parse(wrote ? x.wrote : x.at);
    const what = ahead ? "Waiting since" : !wrote || x.unwritten === "moved" ? "Last activity" : x.unwritten === "started" ? "Started" : "You last wrote";
    return { id: x.id, at, moved: Date.parse(x.at), time: how(at, now), about: about(what, at, now) };
  };
  const how = set.by === "folder" ? (at: number) => age(now - at) : when;
  return [...sessions.map((s): Row => ({ ...row(s, how), session: s })), ...works.map((w): Row => ({ ...row(w, how), work: w }))];
}

export function order(sessions: Session[], works: Work[], set: Settings, choice: Choice, quietAfterMs: number | null, now: number): Group[] {
  const since = midnight(now, set.back - 1);
  // Kto czeka na człowieka, zostaje przy każdym ustawieniu.
  const rows = sorted(all(sessions, works, set, now).filter((r) => waits(r) || ((set.agents === "both" || (r.session?.client ?? "claude") === set.agents) && r.at >= since)), set, now);
  return set.by === "folder" ? folders(rows, set, choice, quietAfterMs, now) : days(rows, set, now);
}

const DAYS = { today: "Today", yesterday: "Yesterday", earlier: "Earlier" };

/** „Needs you”, a potem dni. Człowiek nie wybierał: „Today” rozwinięte, reszta zwinięta; gdy dziś nic nie ma, rozwinięta
 *  jest najnowsza sekcja. Kto czeka, jest widoczny także w zwiniętej. */
function days(rows: Row[], set: Settings, now: number): Group[] {
  const group = (key: string, name: string, more: Partial<Group>): Group => ({ key, name, path: "", owl: false, rows: [], hidden: 0, open: true, day: true, must: false, working: 0, time: "", about: "", sign: "", ...more });
  const needs = set.first === "needs" ? rows.filter(waits) : [], quiet = !rows.some((r) => dayOf(r.at, now) === "today");
  const parts = (["today", "yesterday", "earlier"] as const).map((key) => ({ key, rows: rows.filter((r) => !needs.includes(r) && dayOf(r.at, now) === key) })).filter((p) => p.rows.length);
  return [...(needs.length ? [group("needs", "Needs you", { rows: needs, must: true })] : []), ...parts.map((p, i) => {
    const shut = set.fold[p.key], open = shut === null ? p.key === "today" || (quiet && i === 0) : !shut, gone = p.rows.filter((r) => !waits(r));
    return group(p.key, DAYS[p.key], open ? { rows: p.rows } : { open, rows: p.rows.filter(waits), hidden: gone.length, working: gone.filter(atWork).length });
  })];
}

function folders(rows: Row[], set: Settings, choice: Choice, quietAfterMs: number | null, now: number): Group[] {
  const groups = new Map<string, { name: string; path: string; rows: Row[] }>([[OWL, { name: "Superagent", path: "", rows: [] }]]);
  const place = ({ session: s, work: w }: Row): [string, string, string] => (w ? [`w:${w.from ?? ""}`, w.from ?? "Laptop", ""] : s!.superagent ? [OWL, "", ""]
    : [`f:${s!.folder}`, s!.project ?? (s!.folder.split("/").filter(Boolean).pop() || s!.folder), s!.folder]);
  for (const r of rows) {
    const [key, name, path] = place(r);
    if (!groups.has(key)) groups.set(key, { name, path, rows: [] });
    groups.get(key)!.rows.push(r);
  }
  const recent = (r: Row) => quietAfterMs !== null && now - r.moved < quietAfterMs, ahead = (r: Row) => set.first === "needs" && waits(r);
  const list = [...groups].map(([key, { name, path, rows }]) => {
    const byWait = [...rows.filter(ahead), ...rows.filter((r) => !ahead(r))];
    const owl = key === OWL, must = rows.some(waits), active = rows.some((r) => busy(r) || recent(r));
    const sign = rows.map((r) => (r.session ? `${r.id} ${r.session.state}` : `${r.id} ${r.work.state} ${r.work.held}`) + (busy(r) && !waits(r) ? "" : ` ${r.moved}`)).sort().join("\n");
    const pick = choice.pick.get(key), picked = pick?.sign === sign ? pick.open : null;
    const open = must || (picked ?? (active || quietAfterMs === null || !rows.length));
    // Cichy folder otwarty ręcznie pokazuje pięć najnowszych; superagent najwyżej trzy rozmowy. Kto czeka, jest widoczny zawsze.
    const first = active && quietAfterMs !== null ? rows.filter((r) => live(r) || recent(r)) : rows.filter((r, i) => i < 5 || busy(r));
    const short = new Set(owl ? first.slice(0, 3) : first), shown = choice.all.has(key) ? byWait : byWait.filter((r) => short.has(r) || waits(r));
    const top = rows[0], group: Group = { key, name, path, owl, rows: open ? shown : [], hidden: open ? byWait.length - shown.length : 0, open, day: false, must, working: 0, time: top ? age(now - top.at) : "", about: top?.about ?? "", sign };
    return { group, top, wait: rows.some(ahead) };
  });
  // Foldery już idą od najnowszego wiersza, bo tak przyszły wiersze: na przód wychodzą tylko te, w których ktoś czeka.
  const [owl, ...rest] = list;
  return [owl!, ...rest.filter((x) => x.wait), ...rest.filter((x) => !x.wait)].map((x) => x.group);
}

/** Rozmowy superagenta, wszystkie, które zna usługa. */
export const talks = (sessions: Session[], set: Settings, now: number): Row[] => sorted(all(sessions.filter((s) => s.superagent), [], { ...set, by: "time" }, now), set, now);
/** Wiersze o tych numerach, w tej kolejności: szukanie zagląda też do zwiniętych i starszych niż „How far back?”. */
export function pick(ids: string[], sessions: Session[], works: Work[], set: Settings, now: number): Row[] {
  const rows = new Map(all(sessions, works, { ...set, by: "folder" }, now).map((r) => [r.id, r]));
  return ids.flatMap((id) => rows.get(id) ?? []);
}

// ── Ludzie

export interface Need { id: string; kind: "question" | "file" | "computer"; text: string; at: string }
export interface Last { id: string; kind: "question" | "answer" | "file"; mine: boolean; state: "new" | "lost" | "accept" | "sending" | "sent" | "shown" | "done"; text: string; at: string; why: string | null; again: boolean }
export interface Person { who: string; name: string; device: string; online: boolean; mine: boolean; computer: boolean; met: boolean; needs: Need[]; last: Last | null }

const RANK: Record<Last["state"], number> = { new: 1, lost: 2, accept: 3, sending: 3, sent: 3, shown: 3, done: 9 };
const rank = (p: Person) => (p.needs.length ? 0 : Math.min(p.last ? RANK[p.last.state] : 9, p.mine ? 4 : !p.online ? 7 : p.met ? 5 : 6));
/** Czeka na Ciebie → nowa odpowiedź → niedostarczone → w toku → Twój Mac → dostępni, z którymi już coś było → dostępni →
 *  niedostępni. Niedostępni bez spraw w toku stoją pod „Others”, chyba że jest ich najwyżej dwoje. `stays` = ma swój wiersz mimo to. */
export function crowd(list: Person[], everyone: boolean, stays: (p: Person) => boolean = () => false): { shown: Person[]; hidden: number } {
  // Kto dłużej czeka, stoi wyżej: nowe pytanie nikogo nie spycha.
  const time = (p: Person) => (p.needs.length ? Date.parse(p.needs[0]!.at) : rank(p) < 4 ? -Date.parse(p.last!.at) : 0);
  const all = [...list].sort((a, b) => rank(a) - rank(b) || time(a) - time(b) || a.name.localeCompare(b.name) || (a.who < b.who ? -1 : 1));
  const off = (p: Person) => rank(p) === 7 && !stays(p), away = all.filter(off).length, hidden = away > 2 ? away : 0;
  return { shown: hidden && !everyone ? all.filter((p) => !off(p)) : all, hidden };
}

const plain = (s: string) => s.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "").replace(/ł/g, "l");
/** Słowa szukania, każde od początku wyrazu. Od 5 liter wystarczy rdzeń bez dwóch ostatnich, jak w usłudze. */
const stems = (q: string) => (plain(q).match(/[\p{L}\p{N}]+/gu) ?? []).map((w) => (w.length < 5 ? w : w.slice(0, Math.max(4, w.length - 2))));
export function named(list: Person[], q: string): Person[] {
  const want = stems(q), has = (p: Person) => plain(`${p.name} ${p.device}`).match(/[\p{L}\p{N}]+/gu) ?? [];
  return want.length ? crowd(list.filter((p) => { const own = has(p); return want.every((w) => own.some((x) => x.startsWith(w))); }), true).shown.slice(0, 6) : [];
}
/** Tekst pocięty na kawałki, trafione wyrazy z `hit`. */
export function marks(text: string, q: string): { text: string; hit: boolean }[] {
  const want = stems(q);
  return text.split(/([\p{L}\p{N}\p{M}]+)/u).filter(Boolean).map((part) => ({ text: part, hit: want.some((w) => plain(part).startsWith(w)) }));
}
