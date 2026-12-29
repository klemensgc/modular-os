/** Skrypt strony okna, w przeglądarce (WP-OKNO.md i WP-OKNO-2.md): pyta usługę, rysuje, wysyła czynności. */
import { draw, h } from "./dom";
import { order, QUIET_AFTER_MS, type Choice, type Person, type Settings, type Work } from "./order";
import { asked, INVITE, SETTLED, settled, takes, type Item, type Talk } from "./people";
import { view, type Data, type Does, type Doing, type Draft, type Note, type Plus, type State } from "./view";

type Reply = { ok: boolean; status: number; error?: string; [field: string]: any };

/** Panel przy wcięciu na Macu (ROZSTRZYGNIECIA 46): aplikacja ustawia ten znacznik, zanim strona ruszy. Bez niego to zwykłe okno. */
const notch = document.documentElement.dataset.shell === "notch";
/** Dla aplikacji: `field` = człowiek pisze (panel bierze klawiaturę), `close` = panel ma się zamknąć. */
const tell = (message: { field: boolean } | { close: true }): void => { if (notch) (window as any).webkit?.messageHandlers?.notch?.postMessage(message); };

const app = document.getElementById("app")!, live = document.createElement("div");
live.className = "live"; live.setAttribute("role", "status");
document.body.append(live);
/** Elementy strony po selektorze. */
const some = (q: string) => Array.from(app.querySelectorAll(q));
const one = <T extends HTMLElement = HTMLElement>(q: string) => app.querySelector<T>(q);
const field = (id: string) => document.getElementById(id) as HTMLTextAreaElement | HTMLInputElement | null;

/** Czytane za każdym razem: panel przy wcięciu żyje dłużej niż to ustawienie, a aplikacja podaje je przy każdym otwarciu. */
const quietAfter = () => { const ms = (window as any).__moList?.quietAfterMs; return ms === null || ms > 0 ? ms as number | null : QUIET_AFTER_MS; };
const choice: Choice = { pick: new Map(), all: new Set() };
const st: State = { data: null, set: null as unknown as Settings, list: [], lost: false, files: false, file: null, notes: new Map(), said: new Map(), busy: new Set(), drafts: new Map(), doing: new Map(),
  report: null, asking: null, why: false, copied: null, q: "", hits: null, answer: null, owl: false, plus: null, cz: false, talk: null, others: false, going: new Map(), lately: new Map(), drag: null, unfold: false };
/** Pytania, na które odpowiedź już poszła, i kiedy: wiersz zwija się od razu, zanim usługa odda następny stan. */
const answered = new Map<string, number>();
const viewerId = `window-${Array.from(crypto.getRandomValues(new Uint8Array(6)), (b) => b.toString(16).padStart(2, "0")).join("")}`;

// ── Rysowanie. To, co jest pod kursorem albo ma fokus, nie rusza się z miejsca, gdy przychodzi nowy stan.

let pointer: { x: number; y: number; at: number } | null = null, guard = 0, back = 0;
const under = () => (pointer ? document.elementFromPoint(pointer.x, pointer.y) : null);
/** Dwa miejsca, które się przewijają: lista i ludzie. Każde ma w środku jedną kolumnę. */
const panes = () => [".scroll", ".ls"].flatMap((q) => { const box = one(q); return box ? [{ box, col: box.firstElementChild as HTMLElement }] : []; });
/** Od najdokładniejszego: przycisk, wiersz, sekcja. */
const chain = (el: Element | null) => ["button, input", ".row, .man, .tell", ".group"].map((q) => (el?.closest(".up") ? null : el?.closest(q))).filter((x): x is Element => !!x && panes().some((p) => p.col.contains(x)));

/** Dodane miejsce trzyma przycisk pod kursorem tylko przez chwilę, potem lista wraca na miejsce. */
const spare = new WeakMap<Element, { top: number; bottom: number }>();
function room(col: HTMLElement, top: number, bottom: number): void {
  spare.set(col, { top, bottom });
  col.style.marginTop = `${top}px`; col.style.marginBottom = `${bottom}px`;
}
function later(): void {
  clearTimeout(back);
  back = window.setTimeout(() => {
    // Kursor w drodze do przycisku: lista nie ucieka mu spod ręki.
    if (pointer && (st.drag || Date.now() - pointer.at < 700)) { back = window.setTimeout(later, 700); return; }
    release(); guard = Date.now() + 600;
  }, 2500);
}
function release(): void {
  clearTimeout(back);
  for (const { box, col } of panes()) {
    const { top = 0, bottom = 0 } = spare.get(col) ?? {};
    if (!top && !bottom) continue;
    const at = box.scrollTop - top;
    room(col, 0, 0);
    box.scrollTop = at;
  }
  const ppl = one(".ppl");
  if (ppl) ppl.style.height = "";
  fades();
}

const calm = matchMedia("(prefers-reduced-motion: reduce)");
let gliding: Animation[] = [];
/** Panel dopiero się pokazał: lista staje od razu na miejscu, bez przesuwania wierszy. */
let returned = false;

/** `steady` = nowy stan z usługi, nie czynność człowieka: część z ludźmi trzyma wtedy wysokość, żeby nie zasłonić przycisku. */
function render(steady = false): void {
  const d = st.data;
  if (!st.drag && !st.going.size && !st.lately.size && !Array.from(st.said.keys()).some((k) => k.startsWith("p:"))) st.unfold = false;
  if (d?.in) {
    st.set = { ...d.settings, ...held, fold: { ...d.settings.fold, ...held.fold } };
    st.list = order((d.sessions ?? []).map((s) => (s.ask && "request" in s.ask && Date.now() - (answered.get(s.ask.request) ?? 0) < 10_000 ? { ...s, ask: null, state: "working" as const } : s)), d.works ?? [], st.set, choice, quietAfter(), Date.parse(d.at));
  }
  for (const a of gliding) a.finish();
  gliding = [];
  const here = document.hasFocus(), focused = chain(document.activeElement), before = under(), box = one(".scroll"), chat = one(".chat"), low = !chat || chat.scrollHeight - chat.scrollTop - chat.clientHeight < 40;
  const aimed = before && (here || st.drag || Date.now() - pointer!.at < 5000) ? chain(before) : [];
  const edge = () => { const r = box?.getBoundingClientRect(); return r && box!.scrollTop > 0 ? chain(document.elementsFromPoint(r.x + r.width / 2, r.y + 24).find((el) => !el.closest(".up")) ?? null) : []; };
  // Osoby, która właśnie dostaje plik, nie trzeba trzymać pod kursorem: gest jest skończony, a wiersz idzie na swoje miejsce.
  const got = aimed[0]?.closest(".man")?.getAttribute("data-k")?.slice(2) ?? "", free = !st.drag && (st.going.has(got) || st.lately.has(got));
  const keep = aimed.length ? aimed : here && focused.length ? focused : edge(), tops = keep.map((el) => el.getBoundingClientRect().top);
  const ppl = one(".ppl"), tall = ppl?.offsetHeight, was = calm.matches || returned || asleep() ? null : new Map(some(".row, .man, .name").map((el) => [place(el), el.getBoundingClientRect().top]));
  draw(app, h("div", {}, view(st, does)).kids);

  const now = one(".ppl");
  if (now) now.style.height = "";
  if (now && now === ppl && steady && !free && (aimed.length || focused.length) && now.offsetHeight !== tall) { now.style.height = `${tall}px`; later(); }
  const i = keep.findIndex((el) => el.isConnected), pane = i < 0 ? undefined : panes().find((p) => p.col.contains(keep[i]!));
  const move = pane ? Math.round(keep[i]!.getBoundingClientRect().top - tops[i]!) : 0;
  if (pane && move) {
    // Gdy nie ma dokąd przewinąć, brakujące miejsce dochodzi nad albo pod listą i znika, gdy kursor odejdzie.
    const want = pane.box.scrollTop - (spare.get(pane.col)?.top ?? 0) + move, top = free ? 0 : Math.max(0, -want), at = Math.max(0, want);
    room(pane.col, top, free ? 0 : Math.max(0, at + pane.box.clientHeight - top - pane.col.offsetHeight));
    pane.box.scrollTop = at;
    const { bottom } = spare.get(pane.col)!;
    if (top || bottom) later();
  }
  if (focused.length && !focused[0]!.isConnected) {
    const key = focused.map((el) => el.getAttribute("data-k")).find(Boolean);
    if (key) focus(key);
    if (!key || document.activeElement === document.body) (focused.find((el) => el.isConnected)?.querySelector("button, input") as HTMLElement | null)?.focus({ preventScroll: true });
  }
  const button = (el: Element | null) => el?.closest("button, .row, .man") ?? null;
  if (button(under()) !== button(before) || (focused.length && !focused[0]!.isConnected)) guard = Date.now() + 600;
  const talk = one(".chat");
  if (talk && (low || talk !== chat)) talk.scrollTop = talk.scrollHeight;
  if (was?.size) glide(was);
  if (st.cz) light(under());
  returned = false;
  typing(); fades();
}
/** Ludzie gasną u dołu tylko o tyle, ile jeszcze stoi pod spodem. `--rows` = dwa pierwsze wiersze w całości (albo jeden, gdy ma pytanie z
 *  przyciskiem): tyle ludzi zostaje przy „Customize full view”. */
const fades = (): void => {
  const box = notch && one(".ls");
  if (!box) return;
  // Miejsce w układzie, nie na ekranie: wiersz bywa w ruchu (`glide`).
  const top = (box.firstElementChild as HTMLElement).offsetTop, tall = (some(".ls .man").slice(0, 2) as HTMLElement[]).map((m) => m.offsetTop + m.offsetHeight - top).filter((y, i) => !i || y <= 96).pop();
  if (tall) box.style.setProperty("--rows", `${tall}px`); else box.style.removeProperty("--rows");
  box.style.setProperty("--below", `${Math.min(12, Math.max(0, Math.round(box.firstElementChild!.getBoundingClientRect().bottom - box.getBoundingClientRect().bottom)))}px`);
};
document.addEventListener("scroll", fades, true); addEventListener("resize", fades);
/** Wiersz przechodzi do innej sekcji jako nowy element, więc poznaje się go po numerze. */
const place = (el: Element) => el.getAttribute("data-k") ?? el;
const focus = (key: string) => (some(".row, .man").find((el) => el.getAttribute("data-k") === key)?.querySelector("button") as HTMLElement | null | undefined)?.focus({ preventScroll: true });
/** Wiersz, który zmienił miejsce, przesuwa się na nie; tylko to, co widać. */
function glide(was: Map<Element | string, number>): void {
  for (const el of some(".row, .man, .name")) {
    const top = el.getBoundingClientRect().top, from = was.get(place(el));
    if (from === undefined || Math.abs(top - from) < 2 || Math.min(top, from) > innerHeight || Math.max(top, from) < 0) continue;
    gliding.push(el.animate([{ transform: `translateY(${from - top}px)` }, { transform: "none" }], { duration: 280, easing: "cubic-bezier(.2,.8,.2,1)" }));
  }
}

// Drugie kliknięcie w miejsce, gdzie przed chwilą był inny przycisk, nic nie robi.
app.addEventListener("click", (e) => { if (Date.now() < guard) { e.stopPropagation(); e.preventDefault(); } }, true);
document.addEventListener("pointermove", (e) => {
  if (e.pointerType !== "mouse") return;
  if (!pointer || pointer.x !== e.clientX || pointer.y !== e.clientY) guard = 0;
  putDown(); // mysz rusza się po stronie, więc nikt już niczego nie niesie
  pointer = { x: e.clientX, y: e.clientY, at: Date.now() };
});
document.documentElement.addEventListener("pointerleave", () => { pointer = null; release(); light(null); });
/** Najechane pytanie albo odpowiedź w „Customize full view” podświetla w liście to, czego dotyczy. */
function light(el: Element | null): void {
  const to = el?.closest<HTMLElement>("[data-to]")?.dataset.to ?? "", last = some(".list > .group").pop();
  const below = to === "back" ? !last || last.getBoundingClientRect().top > one(".scroll")!.getBoundingClientRect().bottom - 20 : to === "people" && !one(".ppl");
  document.body.dataset.lit = below ? "end" : to;
}
document.addEventListener("pointerover", (e) => light(e.target as Element));
/** Czy człowiek stoi w polu tekstowym. Pole znika też samo, przy odświeżeniu, więc liczy się stan po wszystkim, nie zdarzenie; przejście z pola do pola
 *  to dalej pisanie. `sure` = powiedz jeszcze raz: klik w pole, które miało fokus, zanim aplikacja oddała klawiaturę, sam nic nie zmienia. */
let wrote = false;
const typing = (sure = false) => void (notch && setTimeout(() => {
  const now = !!document.activeElement?.matches("textarea, input:not([type=file])");
  if (now !== wrote || (now && sure)) tell({ field: now });
  wrote = now;
}));
for (const kind of ["focusin", "focusout", "click"]) document.addEventListener(kind, () => typing(kind === "click"));

// ── Plik niesiony nad stroną (ROZSTRZYGNIECIA 49). Rozmowa z osobą bierze go w całości, na liście bierze go jeden wiersz.

let entered: EventTarget | null = null, spring = 0, lull = 0, wasOpen = false, brink = 0;
/** Tylko pliki: niesiony tekst i link nic tu nie robią. */
const carries = (e: DragEvent) => !!e.dataTransfer && Array.from(e.dataTransfer.types).includes("Files");
/** Do kogo poszedłby plik upuszczony w tym miejscu. */
function aim(el: Element | null): string | null {
  const who = el?.closest(".man")?.getAttribute("data-k")?.slice(2), p = st.talk ? st.talk.person : st.data?.people?.list.find((x) => x.who === who);
  return p && takes(st, p) ? p.who : null;
}
/** Usługa zamilkła albo wróciła, a plik wisi dalej w tym samym miejscu. */
function reaim(): void { if (st.drag) st.drag.over &&= aim(under()); render(true); }
function carry(e: DragEvent): void {
  pointer = { x: e.clientX, y: e.clientY, at: Date.now() };
  // Przeglądarka na Linuksie milczy, gdy ręka stoi, więc cisza dopiero po chwili znaczy koniec.
  clearTimeout(lull); lull = window.setTimeout(() => putDown(), 10_000);
  if (!st.drag) {
    wasOpen = st.unfold; st.drag = { over: null, others: false }; st.unfold = true;
    document.body.toggleAttribute("data-drag", true);
    return render(); // „People” mogło się właśnie rozwinąć: osobę wskazuje dopiero następny ruch
  }
  // Przy brzegu ludzi (i na nagłówku) lista po chwili jedzie sama: w trakcie niesienia nie ma czym jej przewinąć, a WebKit tego nie robi.
  const el = under(), box = one(".ls"), r = box?.getBoundingClientRect(), others = one(".ls + .hd"), end = !!others?.contains(el);
  const way = !r ? 0 : e.clientY > r.bottom - 24 ? 1 : el?.closest(".ppl") && e.clientY < r.top + 24 ? -1 : 0;
  if (!way) brink = 0; else if (!brink) brink = Date.now(); else if (Date.now() - brink > 300) box!.scrollBy(0, way * 10);
  const over = aim(under());
  if (!end) { clearTimeout(spring); spring = 0; }
  else if (!spring) spring = window.setTimeout(() => { if (st.drag) { st.drag.others = true; render(); } }, 300);
  if (over !== st.drag.over) { st.drag.over = over; render(); }
}
/** Koniec niesienia. `take` = upuszczono na osobę; bez tego wszystko wraca tak, jak było. */
function putDown(take?: () => void): void {
  clearTimeout(lull); clearTimeout(spring); spring = brink = 0;
  if (!st.drag) return;
  st.drag = null; if (take) take(); else st.unfold = wasOpen;
  document.body.toggleAttribute("data-drag", false);
  render(); void poll();
}
document.addEventListener("dragenter", (e) => { e.preventDefault(); entered = e.target; });
// Wejście na następny element przychodzi przed zejściem z poprzedniego, więc zejście z ostatniego to wyjście poza okno albo Escape.
document.addEventListener("dragleave", (e) => { if (e.target === entered) putDown(); });
// Plik upuszczony obok osoby nic nie robi i nie zastępuje strony.
document.addEventListener("dragover", (e) => {
  e.preventDefault();
  if (carries(e)) carry(e);
  if (e.dataTransfer) e.dataTransfer.dropEffect = carries(e) && st.drag?.over ? "copy" : "none";
});
document.addEventListener("drop", (e) => {
  e.preventDefault();
  // Liczy się osoba, którą było widać jako wybraną, i tylko, gdy plik puszczono właśnie na niej.
  const who = st.drag?.over, there = !!who && carries(e) && aim(document.elementFromPoint(e.clientX, e.clientY)) === who;
  putDown(there ? () => {
    const files = Array.from(e.dataTransfer!.files), folder = Array.from(e.dataTransfer!.items).map((i) => i.webkitGetAsEntry?.()).find((x) => x?.isDirectory);
    if (folder || !files.length) say(`p:${who}`, folder ? `Zip “${folder.name}” first, then drop it again.` : "Save it as a file first, then drop it again.");
    else if (st.talk) does.attach(files); else void deliver(who, files);
  } : undefined);
  // Pod imieniem doszło zdanie: przy brzegu listy też ma być je widać.
  if (there) reveal(who);
});
const reveal = (who: string) => some(".man").find((el) => el.getAttribute("data-k") === `p:${who}`)?.scrollIntoView({ block: "nearest" });

const timers = new Map<string, number>();
/** `stays` = zdanie zostaje, dopóki człowiek nie spróbuje jeszcze raz. */
function say(key: string, text: string | null, stays = false): void {
  clearTimeout(timers.get(key));
  if (!text) { st.said.delete(key); return; }
  st.said.set(key, text); live.textContent = text;
  if (!stays) timers.set(key, window.setTimeout(() => { st.said.delete(key); render(); }, 8000));
}
/** Osoba, do której właśnie poszedł plik: przez chwilę widać, co się z nim stało, nawet gdy „People” jest zwinięte. */
function stay(who: string, what = st.lately.get(who)): void {
  clearTimeout(timers.get(`lately ${who}`));
  if (!what) return;
  st.lately.set(who, what);
  timers.set(`lately ${who}`, window.setTimeout(() => { st.lately.delete(who); render(); }, 8000));
}

// ── Usługa

/** `ms` = ile czekać; 0 = dopóki ktoś nie przerwie. Usługa sama czeka na silnik do 75 s (SAY_MS). */
async function call(path: string, body?: object, stop = new AbortController(), ms = body ? 90_000 : 10_000): Promise<Reply> {
  const timer = ms ? window.setTimeout(() => stop.abort(), ms) : 0, file = body instanceof File;
  try {
    const res = await fetch(path, { signal: stop.signal, cache: "no-store",
      ...(body ? { method: "POST", headers: { "Content-Type": file ? "application/octet-stream" : "application/json", "X-MC-Dock": "1" }, body: file ? body : JSON.stringify(body) } : {}) });
    const reply = await res.json();
    return { ...reply, ok: res.ok && reply.ok !== false, status: res.status };
  } catch { return { ok: false, status: 0, error: "silent" }; } finally { clearTimeout(timer); }
}

const HERE = "Open modularOS to do this.", GONE = "It isn't here any more.", TERMINAL = "Couldn't open a terminal window here.";
const ERRORS: Record<string, string> = {
  silent: "modularOS isn't answering.", "window-token": HERE, origin: HERE, "agent-caller": HERE, "peer-unknown": HERE, over: "It has just finished.", "rate-limit": "Try again in a minute.",
  "no-terminal": TERMINAL, "no-host": TERMINAL, "host-error": TERMINAL, engine: "The part that keeps your work isn't answering.", gone: GONE, unknown: GONE, "unknown-project": GONE,
  "too-long": "That's too long. Keep it under 4000 characters.", "no-room": "There isn't enough free space on this computer.", "provider-unavailable": "That agent isn't installed on this computer.",
  "no-client": "Install Claude Code or Codex to ask your superagent.", moved: "The file changed or moved. Drop it again.",
};
/** Szukanie superagenta mówi swoimi słowami; reszta jak wszędzie. */
const ASKING: Record<string, string> = { "old-client": "Update Claude Code or Codex to ask your superagent.", "sign-in": "Your superagent isn't signed in.", limit: "Your limit is used up.",
  "no-answer": "Your superagent didn't answer. Try again." };
/** Bez zdania: stan i tak zaraz się odświeży. */
const SILENT = new Set(["busy", "not-held", "not-yet"]);
const trouble = (r: Reply) => (r.error === "not-sent" && typeof r.note === "string" ? `Not sent: ${r.note}` : SILENT.has(r.error ?? "") ? null : ERRORS[r.error ?? ""] ?? "That didn't work. Try again.");

/** Jedna czynność naraz na `key`; błąd staje pod tym wierszem, a lista odświeża się od razu. */
async function act(key: string, path: string, body: object, then?: (r: Reply) => void, stays = false): Promise<void> {
  if (st.busy.has(key)) return;
  st.busy.add(key); say(key, null); render();
  const r = await call(path, body);
  st.busy.delete(key);
  if (r.ok) then?.(r); else say(key, trouble(r), stays);
  render();
  void poll();
}

const session = (name: string, value?: string | null) => {
  try { if (value === null) sessionStorage.removeItem(name); else if (value !== undefined) sessionStorage.setItem(name, value); return sessionStorage.getItem(name); } catch { return null; }
};
/** Co człowiek ma zaczęte; strona ładuje się od nowa i oddaje to w `recall`. */
function keepAll(): void {
  if (st.talk) keep(st.talk);
  session("mo-kept", JSON.stringify({ said: Array.from(st.said).filter(([k]) => k.startsWith("p:")), who: st.talk?.person.who, words: Array.from(words), plus: st.plus && { target: st.plus.target, client: st.plus.client, text: field("task")?.value }, q: st.q, owl: st.owl, wrote }));
}
let leaving = false;
// Między prośbą o nowy kod a nową stroną mija chwila i człowiek dalej pisze.
addEventListener("pagehide", () => { if (leaving) keepAll(); });
/** Po nowy kod: program okna przechwytuje ten adres i ładuje stronę jeszcze raz. Najwyżej raz na 10 s. */
function renew(): boolean {
  if (Date.now() - Number(session("mo-asked") ?? 0) < 10_000) return false;
  session("mo-asked", String(Date.now())); session("mo-in", null);
  leaving = true; keepAll();
  location.assign("/window/enter");
  return true;
}

/** Usługa ruszyła od nowa: zaczęte słowa i otwarta rozmowa wracają na miejsce. */
function recall(): void {
  const kept = session("mo-kept");
  if (!kept) return;
  session("mo-kept", null);
  const { who, words: all, plus, q, owl, wrote: was, said = [] } = JSON.parse(kept), find = field("find");
  for (const [key, w] of all) words.set(key, w);
  if (find && (q || owl)) { find.value = q; st.owl = owl; typed(q); find.focus(); }
  if (plus) { does.plus({ target: plus.target, client: plus.client }); field("task")!.value = plus.text ?? ""; }
  if (who) does.person(who);
  // Plik, który nie poszedł, bo usługa ruszała od nowa: zdanie o nim zostaje.
  for (const [key, text] of said) say(key, text, true);
  if (said.length) render();
  // Panel nie zabiera klawiatury sam z siebie: wraca tylko do pola, w którym człowiek właśnie pisał.
  if (notch && !(was && document.hasFocus())) (document.activeElement as HTMLElement | null)?.blur();
}

const asleep = () => notch && document.hidden;
let timer = 0, polling = false, again = false, misses = 0, shape = "";
async function poll(): Promise<void> {
  if (polling) { again = true; return; }
  clearTimeout(timer);
  if (asleep() && st.data) return; // schowany panel nie pyta; po pokazaniu rusza od razu
  polling = true;
  const began = ++asks, r = await call(document.hidden ? "/api/window?monitor=1" : "/api/window");
  polling = false;
  const out = r.ok && !r.in && !!session("mo-in"); // miała ciasteczko, a usługa go nie zna: ruszyła od nowa
  if (out && !st.drag && !st.going.size && renew()) return;
  if (r.ok && !out) { misses = 0; session("mo-in", r.in ? "1" : null); receive(r as unknown as Data, began); if (r.can.act) recall(); } else if (++misses >= 2 && !st.lost) { st.lost = true; reaim(); }
  if (again) { again = false; return poll(); }
  if (asleep() && st.data) return;
  const taking = st.doing.size || st.data?.works?.some((w) => w.held === "asked");
  timer = window.setTimeout(poll, document.hidden ? 15_000 : taking ? 1000 : 2000);
}

function receive(next: Data, began: number): void {
  // Pod niesionym plikiem lista stoi; od razu widać tylko, czy ma kto go wziąć.
  if (st.drag && st.data?.in && next.in) {
    const same = !st.lost && st.data.engine.ok === next.engine.ok;
    st.lost = false; st.data = { ...st.data, engine: next.engine };
    return same ? undefined : reaim();
  }
  // Pytanie o stan wyszło, zanim zapisały się ustawienia: ich w tej odpowiedzi jeszcze nie ma.
  if (began < saved && st.data?.in && next.in) next.settings = st.data.settings;
  // Chwila po wysłaniu liczy się od dojścia pliku, nie od przyjęcia go tutaj.
  for (const p of next.people?.list ?? []) if (p.last?.kind === "file" && p.last.state === "sending" && !p.last.why) stay(p.who);
  const now = JSON.stringify({ ...next, at: next.at.slice(0, 16), engine: next.engine.ok, quiet: quietAfter() }), t = st.talk;
  if (t) {
    const person = next.people?.list.find((p) => p.who === t.person.who), news = JSON.stringify(person) !== JSON.stringify(t.person);
    if (person) t.person = person;
    // Odczyt oznacza rozmowę jako przeczytaną, więc nie w oknie, którego nie widać.
    if (!document.hidden && (person && news || Date.now() - heard > 10_000)) void hear();
  }
  if (now === shape && !st.lost && !st.doing.size && !answered.size) { st.data = next; return; }
  shape = now; st.lost = false;
  const before = new Map((st.data?.works ?? []).map((w) => [w.id, w]));
  for (const w of next.works ?? []) settle(w, before.get(w.id));
  st.data = next;
  const asked = new Set((next.sessions ?? []).flatMap((s) => (s.ask && "request" in s.ask ? [s.ask.request] : [])));
  for (const id of Array.from(answered.keys())) if (!asked.has(id)) answered.delete(id);
  for (const id of Array.from(st.drafts.keys())) if (!asked.has(id)) st.drafts.delete(id);
  render(true);
}

const since = new Map<string, number>();
/** Co stało się z pracą od poprzedniego stanu: prośba się spełniła, minął jej czas albo przejęcie się nie udało. */
function settle(w: Work, was: Work | undefined): void {
  const doing = st.doing.get(w.id), final = ["done", "failed", "stopped"].includes(w.state);
  if (st.asking === w.id && w.held !== "ready") st.asking = null;
  if (doing) {
    const done = final || (doing === "take" ? w.held === "asked" || (w.held === "ready" && w.open) : w.held === null);
    const late = Date.now() - since.get(w.id)! > 75_000;
    if (done || late) st.doing.delete(w.id);
    if (doing === "take" && (final || (late && !done))) say(w.id, final ? ERRORS.over! : "Couldn't take over. The agent goes on.");
  } else if (was?.held === "asked" && w.held === null) say(w.id, final ? ERRORS.over! : "Couldn't take over. The agent goes on.");
}

// ── Ustawienia: widać je od razu, zapisują się po kolei, a do czasu zapisu wygrywają ze stanem z usługi

type Change = Parameters<Does["set"]>[0];
let held: Change = {}, saves: Promise<void> = Promise.resolve(), changes = 0, asks = 0, saved = 0;
function save(body: Change | { reset: true }): void {
  const mine = ++changes;
  say("cz", null); render();
  if (!st.data!.can.act) return; // w zwykłej przeglądarce wybór żyje tylko ze stroną
  saves = saves.then(async () => {
    const r = await call("/api/window/settings", body);
    if (r.ok) st.data!.settings = r.settings; else say("cz", "That didn't save. Try again.");
    if (mine === changes) held = {};
    saved = asks + 1;
    render();
  });
}

// ── Szukanie

let seek = 0, looking = new AbortController(), thinking = new AbortController();
/** Trafienia od razu, z usługi, bez modelu. Dopóki usługa czyta zapisy, pytanie wraca po sekundzie. */
async function find(): Promise<void> {
  const q = st.q.trim();
  if (!q || asleep()) return;
  clearTimeout(seek);
  looking.abort(); looking = new AbortController();
  const r = await call("/api/window/find", { q }, looking);
  if (st.q.trim() !== q) return;
  if (r.ok) { st.hits = { ready: r.ready, list: r.hits }; say("ask", null); } else say("ask", trouble(r), true);
  render();
  if (!r.ok || !r.ready) seek = window.setTimeout(find, 1000);
}
function typed(q: string): void {
  clearTimeout(seek); looking.abort(); thinking.abort();
  st.q = q; st.answer = null; say("ask", null);
  if (q.trim()) seek = window.setTimeout(find, 100); else st.hits = null;
  render();
  one(".scroll")!.scrollTop = 0;
}

// ── Rozmowa z osobą

let heard = 0, listTop = 0;
/** Zaczęte słowa, każde przy osobie i przy pytaniu, na które idą; ostatnio pisane na końcu. */
const words = new Map<string, { who: string; to: string | null; text: string }>();
const slot = (who: string, to: string | null) => `${who} ${to ?? ""}`;
/** Słowa wracają do pola i odtąd są tylko w nim. */
function take(key: string): string { const text = words.get(key)?.text ?? ""; words.delete(key); return text; }
function keep(t: Talk): void {
  const box = field("words"), key = slot(t.person.who, t.to);
  if (!box) return; // przy wybranym pliku pola nie ma, a słowa już tu są
  words.delete(key);
  if (box.value.trim()) words.set(key, { who: t.person.who, to: t.to, text: box.value });
}
/** Rozmowa z tą osobą, jeśli jest teraz otwarta: od czasu wysłania człowiek mógł z niej wyjść i do niej wrócić. */
const talking = (who: string) => (st.talk?.person.who === who ? st.talk : null);
/** Pole wraca po pliku razem z zaczętymi słowami. */
function refill(t: Talk): void {
  const box = field("words");
  if (box && !box.value) box.value = take(slot(t.person.who, t.to));
  if (!asleep()) box?.focus();
}
/** Stan policzony już po tej chwili. */
async function fresh(): Promise<void> {
  while (polling || st.drag) await new Promise((r) => setTimeout(r, 50));
  await poll();
}
const ALREADY = "Already sent.";
/** Zdanie o plikach z kolejki, które nie poszły. */
const unsent = (names: string[], why: string) => (why === ALREADY ? `${names.join(", ")} was already sent.` : `${names.join(", ")} ${names.length > 1 ? "weren't" : "wasn't"} sent${why.startsWith("Not sent: ") ? why.slice(8) : `. ${why}`}`);
/** Jedyna droga pliku do osoby: z „Send” i z upuszczenia. Pliki do jednej osoby idą po kolei; następne dołączają na koniec. */
async function deliver(who: string, files: File[]): Promise<void> {
  const key = `p:${who}`, queue = st.going.get(who), g = queue ?? { files: [], stopped: false, cut: new AbortController() }, told = new Map<string, string[]>();
  g.files.push(...files);
  if (!queue) { st.going.set(who, g); st.lately.delete(who); say(key, null); }
  render();
  if (queue) return;
  for (let all = 0, went = 0, lost = false; g.files.length;) {
    const file = g.files[0]!, cut = g.cut = new AbortController();
    // Pliku zmienionego albo przeniesionego po upuszczeniu WebKit nie wysyła i nie mówi o tym: żądanie czekałoby bez końca.
    const there = await file.slice(0, 1).arrayBuffer().then(() => true, () => false);
    const r: Reply = there && !g.stopped ? await call(`/api/window/file?who=${encodeURIComponent(who)}&name=${encodeURIComponent(file.name)}`, file, cut, 0) : { ok: false, status: 0, error: "moved" };
    // „Sending…” ustępuje od razu temu, co o pliku mówi lista.
    if (r.ok && g.files.length === 1) await fresh();
    all++; if (r.ok) went++;
    const many = all + g.files.length > 2, text = g.stopped ? (r.ok ? ALREADY : null) : r.ok ? null : trouble(r) ?? "That didn't work. Try again.";
    // Cofnięty plik mógł już pójść: co się stało, mówi odpowiedź. Niewysłany zostaje w otwartej rozmowie, jeśli jest jeszcze co wysłać.
    if (!r.ok && !g.stopped) { lost = true; if (there) talking(who)?.files.push(file); }
    g.files.shift();
    if (g.stopped) all = went = 0; // co przyszło po „Stop”, liczy się od nowa
    g.stopped = false;
    if (!g.files.length) st.going.delete(who);
    if (!g.files.length && went) {
      // Tylko to, co wiadomo: silnik przyjął plik. Czy doszedł, mówi lista.
      const sum = all === 1 ? `${file.name} is on its way` : `${went < all ? `${went} of ` : ""}${all} files ${went === 1 ? "is on its" : "are on their"} way`;
      stay(who, { name: file.name, many: all > 1, text: sum }); live.textContent = sum;
    }
    if (text) {
      told.set(text, [...(told.get(text) ?? []), file.name]);
      say(key, many ? Array.from(told, ([why, names]) => unsent(names, why)).join("\n") : text, lost);
    }
    render(true);
  }
  // Wiersz mógł zmienić miejsce; pod kursorem człowieka lista stoi.
  if (!under()?.closest(".ppl")) reveal(who);
  void poll();
  const t = talking(who);
  if (t) { refill(t); await hear(); }
}
/** Odczyt rozmowy; usługa oznacza ją przy tym jako przeczytaną. */
async function hear(): Promise<void> {
  const t = st.talk;
  if (!t) return;
  heard = Date.now();
  const r = await call("/api/window/people", { do: "read", who: t.person.who });
  if (st.talk !== t) return;
  if (r.ok) {
    t.items = r.items as Item[];
    // Szkic od superagenta wchodzi do pola tylko na miejsce tego, co tam było, gdy człowiek o niego prosił.
    const to = asked(t), box = field("words"), fresh = to?.draft && (t.draft ? t.draft.id === to.id && t.draft.was !== to.draft : !drafted.has(`${to.id} ${to.draft}`));
    if (to?.draft && fresh && box && (!box.value.trim() || box.value === hint)) { box.value = to.draft; t.to = to.id; drafted.add(`${to.id} ${to.draft}`); }
    if (fresh || t.draft?.id !== to?.id) t.draft = null;
    // Pytanie załatwiono gdzie indziej, a człowiek nic od siebie nie napisał: pole jest znów wolne.
    if (settled(t) && box && !st.busy.has(mark(t)) && (!box.value.trim() || box.value === t.items.find((i) => i.id === t.to)?.draft)) { box.value = ""; t.to = null; say(mark(t), SETTLED); }
    t.to ??= asked(t)?.id ?? null;
  } else if (!t.items) say(mark(t), trouble(r));
  render(true);
}
/** Zdanie i czynność w toku mają ten sam klucz w rozmowie i w wierszu osoby. */
const mark = (t: Talk) => `p:${t.person.who}`;
const drafted = new Set<string>();
let hint = "";

/** Jedna wysyłka z rozmowy; pole czyści się dopiero, gdy usługa ją przyjmie. */
async function give(t: Talk, send: Promise<Reply>, then: (r: Reply) => void): Promise<void> {
  const key = mark(t), { who } = t.person;
  st.busy.add(key); say(key, null); render();
  const r = await send;
  st.busy.delete(key);
  if (r.ok) then(r); else say(key, r.error === "over" ? SETTLED : trouble(r), !!talking(who));
  render();
  if (talking(who)) { if (!asleep()) field("words")?.focus(); await hear(); }
  void poll();
}

// ── Czynności

async function folders(): Promise<void> {
  const r = await call("/api/projects");
  if (!st.plus) return;
  const all = ((r.ok && r.projects) || []) as { id: string; label: string; canSpawn: boolean; lastActive: number | null }[], can = all.filter((p) => p.canSpawn);
  st.plus.projects = can;
  // Domyślnie projekt, w którym coś się ostatnio działo.
  st.plus.target ??= can.reduce<(typeof can)[0] | null>((a, b) => (!a || (b.lastActive ?? 0) > (a.lastActive ?? 0) ? b : a), null)?.id ?? "superagent";
  render();
}
/** Program okna oddaje tu numer folderu wybranego w oknie systemu (WP-OKNO-2.md, punkt 4.5). */
(window as any).__moFolder = (id: unknown) => {
  if (typeof id !== "string" || !st.data?.can.act) return;
  st.plus = { target: null, client: st.data.can.clients[0] ?? "claude", projects: [], ...st.plus, menu: null };
  st.plus.target = id;
  void folders().then(() => { field("task")?.focus(); typing(true); });
};

/** O to prosi aplikacja przy wcięciu: Escape, gdy klawisze idą gdzie indziej, i osoba kliknięta w pasie nad stroną. Cokolwiek innego niż `true`
 *  znaczy, że strona nie umie, i aplikacja robi to po swojemu. */
(window as any).__moDo = (what: unknown, who?: unknown): boolean => {
  if (what === "escape") { (document.activeElement ?? document.body).dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true, cancelable: true })); return true; }
  if (what !== "person" || !st.data?.can.act || !st.data.people?.list.some((p) => p.who === who)) return false;
  does.person(st.talk?.person.who === who ? null : who as string);
  return true;
};

/** Rozmowa stanęła otworem u siebie: panel ustępuje jej miejsca. */
const opens = () => tell({ close: true });
let opened = { id: "", at: 0 };
const does: Does = {
  open(id) {
    // Podwójny klik to jedno otwarcie, także gdy usługa odpowiedziała między kliknięciami.
    if (opened.id === id && Date.now() - opened.at < 600) return;
    opened = { id, at: Date.now() };
    void act(id, "/api/focus", { id, resume: true }, (r) => {
      if (r.result === "elsewhere") say(id, r.reason === "other-window" ? "It's open in another window on this computer." : "Couldn't open it here."); else opens();
    });
  },
  fold(g) {
    if (g.day) return does.set({ fold: { [g.key]: g.open } });
    if (g.must) return;
    choice.pick.set(g.key, { open: !g.open, sign: g.sign }); choice.all.delete(g.key);
    render();
  },
  all(g) { choice.all.add(g.key); render(); },
  talk: () => void act("superagent", "/api/window/superagent", {}, opens),
  files() { st.files = !st.files; st.file = null; render(); },
  async file(path) {
    if (st.file === path) { st.file = null; return render(); }
    const r = await call(`/api/window/note?path=${encodeURIComponent(path)}`);
    if (r.ok) { st.notes.set(path, r as unknown as Note); st.file = path; } else say("files", trouble(r));
    render();
  },
  daily: (on) => void act("files", "/api/window/daily", { on }, (r) => { if (st.data?.base) st.data.base.daily = r.daily; }),
  permit(s, allow) {
    const request = (s.ask as { request: string }).request;
    void act(s.id, "/api/permission", { id: s.id, requestId: request, allow }, () => answered.set(request, Date.now()));
  },
  answer(s, draft) {
    const ask = s.ask as { request: string; parts: unknown[] }, one = draft.got[0];
    const given = ask.parts.length > 1 || Array.isArray(one) ? { answers: draft.got } : typeof one === "number" ? { option: one } : { text: one };
    void act(s.id, "/api/answer", { id: s.id, requestId: ask.request, ...given }, () => answered.set(ask.request, Date.now()));
  },
  draft(request: string, d: Draft | null) {
    const wrote = st.drafts.get(request)?.own ?? null;
    if (d) st.drafts.set(request, d); else st.drafts.delete(request);
    render();
    if (d?.own != null && wrote === null) document.getElementById(request)?.focus({ preventScroll: true });
  },
  work(w, what: Doing) {
    st.asking = null;
    void act(w.id, "/api/window/work", { id: w.id, do: what }, (r) => {
      if (what === "take" && r.held === "ready") return; // okno już było: tylko wyszło na wierzch
      st.report = null; st.doing.set(w.id, what); since.set(w.id, Date.now());
    });
  },
  report(w) { st.report = st.report === w.id ? null : w.id; render(); },
  ask(w) { st.asking = w?.id ?? null; render(); },
  why() { st.why = !st.why; render(); },
  copy(text) {
    const done = () => { st.copied = text; render(); setTimeout(() => { st.copied = null; render(); }, 2000); };
    navigator.clipboard.writeText(text).then(done, () => {
      // WebKit na Linuksie potrafi odmówić schowka: zaznaczamy tekst, żeby wystarczyło Ctrl+C.
      if (text === INVITE) { say("invite", INVITE, true); render(); }
      const pre = some(".cmd, .only").find((p) => p.textContent === text);
      if (pre) getSelection()?.selectAllChildren(pre);
    });
  },

  find: typed,
  async superagent() {
    const q = st.q.trim();
    if (!q) return;
    thinking.abort(); thinking = new AbortController();
    const mine = thinking;
    st.answer = "looking"; say("ask", null); render();
    const r = await call("/api/window/ask", { q }, mine, 55_000);
    if (mine !== thinking || st.q.trim() !== q) return;
    st.answer = r.ok ? { said: r.said, ids: r.ids } : null;
    if (!r.ok) say("ask", ASKING[r.error ?? ""] ?? trouble(r), true);
    render();
  },
  clear() { const box = field("find"); if (box) box.value = ""; st.owl = false; typed(""); box?.focus(); },
  owl() { const on = !st.owl; does.clear(); st.owl = on; render(); },
  plus(change: Partial<Plus> | null) {
    const was = st.plus;
    st.plus = change && { target: null, client: st.data!.can.clients[0] ?? "claude", menu: null, projects: [], ...was, ...change };
    say("plus", null); render();
    if (!st.plus) document.getElementById("plus")?.focus(); else if (!was) { field("task")!.focus(); void folders(); }
    else if (st.plus.menu) one(".menu button")?.focus();
    else if (was.menu) field("task")?.focus();
  },
  start() {
    const p = st.plus, text = field("task")?.value.trim() ?? "";
    if (!p?.target) return;
    const done = () => { st.plus = null; document.getElementById("plus")?.focus(); };
    if (p.target === "superagent") void act("plus", "/api/window/superagent", text ? { text } : {}, done, true);
    else void act("plus", "/api/spawn", { project: p.target, prompt: text, provider: p.client, from: notch ? "full" : "plus", confirm: true }, done, true);
  },
  folder() { does.plus({ menu: null }); location.assign("/window/folder"); },
  customize(open) { st.cz = open; light(null); render(); if (!open) document.getElementById("cz")?.focus(); },
  set(change) { if (change.fold?.people !== undefined) st.unfold = false; held = { ...held, ...change, fold: { ...held.fold, ...change.fold } }; save(change); },
  reset() { save({ reset: true }); },

  person(who, re) {
    const p = st.data!.people?.list.find((x) => x.who === who), was = st.talk?.person.who;
    if (st.talk) keep(st.talk);
    if (!was) listTop = one(".scroll")?.scrollTop ?? 0;
    const begun = p && (re ? words.get(slot(p.who, re)) : Array.from(words.values()).filter((w) => w.who === p.who).pop());
    st.talk = p ? { person: p, items: null, to: re ?? begun?.to ?? null, files: [], draft: null } : null;
    if (was) say(`p:${was}`, null);
    render();
    if (p) { const next = field("words"); if (next) { next.value = begun ? take(slot(p.who, begun.to)) : ""; next.focus(); } return void hear(); }
    one(".scroll")!.scrollTop = listTop;
    focus(`p:${was}`);
  },
  others() { st.others = !st.others; render(); },
  request: (p: Person, id) => void act(`p:${p.who}`, "/api/window/superagent", { id }, opens),
  again: (p: Person, id) => void act(`p:${p.who}`, "/api/window/people", { do: "again", id }, () => void hear()),
  wrote() {
    const t = st.talk!, was = t.to;
    if (field("words")!.value.trim()) t.to ??= asked(t)?.id ?? ""; else if (!asked(t)) t.to = null;
    if (t.to !== was) render();
  },
  send() {
    const t = st.talk, box = field("words"), text = box?.value.trim() ?? "";
    if (!t || st.busy.has(mark(t))) return;
    const { who } = t.person, to = asked(t);
    if (t.files.length) return void deliver(who, t.files.splice(0));
    if (!text) return;
    if (settled(t)) { say(mark(t), `Not sent. ${SETTLED}`); return render(); }
    void give(t, call("/api/window/people", to ? { do: "answer", id: to.id, text } : { do: "ask", who, text }), () => {
      const here = talking(who), input = here && field("words"), key = slot(who, to?.id ?? null);
      if (input?.value.trim() === text) input.value = "";
      if (words.get(key)?.text.trim() === text) words.delete(key);
      if (here && !input?.value.trim()) { here.to = null; here.draft = null; }
      // Dymek staje od razu, nie dopiero po odczycie: inaczej następne słowa poszłyby jeszcze raz na to samo pytanie.
      if (here) here.items = [...(here.items ?? []), { id: `sent ${Date.now()}`, kind: to ? "answer" : "question", mine: true, at: new Date().toISOString(), text, state: "sending", shownAt: null, draft: null, why: null, again: false, re: to?.id ?? null, session: null, saved: false }];
    });
  },
  draftIt() {
    const t = st.talk!, to = asked(t);
    if (!to) return;
    hint = field("words")?.value ?? "";
    const mine = t.draft = { id: to.id, was: to.draft }, stop = () => { if (t.draft === mine) { t.draft = null; render(); } };
    void act(mark(t), "/api/window/people", { do: "draft", who: t.person.who, id: to.id, text: hint.trim() }).then(() => { if (st.said.has(mark(t))) stop(); });
    setTimeout(stop, 120_000); // superagent nie napisał: można poprosić jeszcze raz
  },
  attach(files) {
    const t = st.talk!;
    if (files) keep(t);
    t.files = files ? [...t.files, ...files] : [];
    say(mark(t), null); render();
    if (!files) refill(t);
  },
  stop(who) {
    const g = st.going.get(who);
    if (!g || g.stopped) return;
    g.stopped = true; g.files.length = 1; // reszta kolejki już nie wychodzi
    render();
    // Odpowiedź o pliku przychodzi zaraz po „Stop”; gdy jej nie ma, żądanie kończy strona, więc następne pliki mają wolną drogę.
    const { cut } = g;
    void call("/api/window/people", { do: "stop", who }, undefined, 10_000).then(() => setTimeout(() => cut.abort(), 3000));
  },
  show: (id) => void act(mark(st.talk!), "/api/window/show", { who: st.talk!.person.who, id }),
  origin: (id) => void act(mark(st.talk!), "/api/focus", { id: st.data!.sessions?.find((s) => s.session === id)?.id ?? `c:${id}`, resume: true }, (r) => { if (r.result !== "elsewhere") opens(); }),
  forget: () => void act(mark(st.talk!), "/api/window/people", { do: "forget", who: st.talk!.person.who }, () => does.person(null)),
  base: () => void act("files", "/api/window/show", { what: "files" }),
  tailscale: () => void act("network", "/api/window/show", { what: "tailscale" }),
};

// Esc cofa ostatnią rzecz, którą otwarto; strzałki chodzą po menu.
document.addEventListener("keydown", (e) => {
  const el = document.activeElement as HTMLElement | null, menu = el?.closest(".menu");
  if (menu && ["ArrowDown", "ArrowUp"].includes(e.key)) { e.preventDefault(); return ((e.key === "ArrowDown" ? el!.nextElementSibling : el!.previousElementSibling) as HTMLElement | null)?.focus(); }
  if (e.key !== "Escape" || e.defaultPrevented) return;
  if (st.plus?.menu) does.plus({ menu: null }); else if (st.cz) does.customize(false); else if (st.talk) does.person(null); else if (st.q || st.owl) does.clear(); else if (st.plus) does.plus(null); else tell({ close: true });
});
document.addEventListener("click", (e) => { if (st.plus?.menu && !(e.target as Element).closest(".pick")) does.plus({ menu: null }); });

// ── Start

document.addEventListener("visibilitychange", () => {
  if (document.hidden) putDown();
  if (notch && document.hidden) { pointer = null; release(); light(null); (document.activeElement as HTMLElement | null)?.blur(); return; }
  if (notch) { returned = true; if (!st.hits?.ready) void find(); }
  void poll();
});
/** Dopóki okno widać i coś czeka, usługa trzyma pytanie dla listy. Bez tego oddaje je do terminala. */
setInterval(() => {
  if (!document.hidden && !st.lost && st.data?.can.act && st.data.sessions?.some((s) => s.state === "needs")) void call("/api/viewer", { viewerId, ready: true });
}, 5000);

void (async () => {
  const code = location.hash.slice(1);
  if (code) {
    history.replaceState(null, "", location.pathname);
    const r = await call("/api/window/enter", { code });
    if (!r.ok) session("mo-in", "1"); // zły albo zużyty kod: `poll` pójdzie po nowy
  }
  await poll();
})();
