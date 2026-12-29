/** Ludzie na dole okna i rozmowa z jedną osobą (WP-OKNO-2.md, punkty 4.2–4.4). Kolejność ustala `crowd` w `order.ts`.
 *  Teksty pod dymkami są te same co przy wcięciu (`EngineThread.swift`). Cudze słowa wchodzą tylko jako tekst. */
import { button, cross, h, icon, owl, triangle, type El, type Kid } from "./dom";
import { clock, crowd, type Last, type Need, type Person } from "./order";
import { banner, prose, sends, type Data, type Does, type State } from "./view";

/** Wiersz odpowiedzi `POST /api/window/people {do:"read"}` (punkt 4.3). */
export interface Item {
  id: string; kind: "question" | "answer" | "file"; mine: boolean; at: string; text: string; state: string; shownAt: string | null; draft: string | null;
  why: string | null; again: boolean; re: string | null; session: string | null; saved: boolean;
}
export interface Talk {
  person: Person;
  /** null = rozmowa jeszcze nie przyszła. */
  items: Item[] | null;
  /** Na co idzie tekst z pola: pytanie, którego „Answer” kliknięto albo od którego człowiek zaczął pisać; "" = nowe pytanie; null = pole
   *  jest puste, więc rozstrzygnie to, co czeka. Zaczęte słowa nigdy nie zmieniają adresata. */
  to: string | null;
  /** Wybrane, jeszcze niewysłane. */
  files: File[];
  /** Prośba o szkic: pytanie i szkic, który już przy nim był. */
  draft: { id: string; was: string | null } | null;
}

/** Barwa sowy: ta sama osoba ma ją także przy wcięciu (`EngineRows.metal`, `MultiplayerPeopleLook.metals`). */
const TURNS = [140, 250, 190, 90, 330, 30];
const turn = (who: string) => TURNS[new TextEncoder().encode(who).reduce((n, b) => (n * 31 + b) & 0xffff, 0) % TURNS.length]!;
/** Człowiek ma sowę, komputer znak komputera. */
const face = (p: Person): El => (p.mine ? h("i", { class: "pc" }, icon("M3 3.5h10v7H3zM1.5 13h13", 19, 1.3)) : p.computer ? h("i", { class: "pc" }, icon("M2 2.5h12v8.5H2zM8 11v2.5M5 13.5h6", 19, 1.3)) : owl(24, turn(p.who)));
/** Komputer mówi się po nazwie, człowiek po imieniu. */
const first = (p: Person) => (p.mine || p.computer ? p.name : p.name.split(" ")[0]!);

/** Imię; dwie osoby o tym samym imieniu dostają nazwisko, a o tej samej nazwie także komputer. */
function called(p: Person, all: Person[]): string {
  const twin = (f: (x: Person) => string) => all.some((x) => x.who !== p.who && f(x) === f(p));
  return !twin(first) ? first(p) : !twin((x) => x.name) ? p.name : `${p.name} · ${p.device}`;
}

/** Silnik milczy albo usługa zniknęła: lista zostaje, przyciski nie działają. */
const off = (st: State) => st.lost || !st.data!.engine.ok;
/** Czy tej osobie można teraz upuścić plik. Wspólny komputer, który dopiero prosi o zgodę, jeszcze nic nie dostaje. */
export const takes = (st: State, p: Person) => !!st.data?.can.act && !off(st) && !p.needs.some((n) => n.kind === "computer");
const more = (files: File[]) => (files.length > 1 ? `and ${files.length - 1} more` : "");
const link = (label: string, onclick: () => void, at = {}) => h("button", { key: label, class: "link", onclick, ...at }, label);

function last(p: Person, l: Last): Kid {
  const file = l.kind === "file";
  switch (l.state) {
    case "new": return h("p", { class: "new" }, h("i", { class: "dot done" }), file ? `Sent you ${l.text}` : "Answered your question");
    case "lost": return h("p", { class: "lost" }, l.why ?? `Not delivered: ${l.text}`);
    case "accept": return h("p", {}, `Waiting for ${first(p)} to accept ${l.text}`);
    // Dlaczego stoi, choć osoba jest dostępna, trzeba powiedzieć: starsza wersja, zgoda, za dużo pytań.
    case "sending": case "sent": case "shown": case "done": return h("p", {}, file ? (l.why ? `Waiting to send ${l.text}` : `${l.state === "sending" ? "Sending" : "Sent"} ${l.text}${l.state === "sending" ? "…" : ""}`) : `You ${l.kind === "answer" ? "answered" : "asked"}: ${l.text}`);
  }
}

const wants = (n: Need) => (n.kind === "file" ? `Wants to send you ${n.text}` : n.text);
/** `short` = w wynikach szukania: jedna linia, bez przycisków. */
export function man(p: Person, st: State, does: Does, short = false): El {
  const key = `p:${p.who}`, said = st.said.get(key), l = p.last, going = st.going.get(p.who), dead = { disabled: off(st) || st.busy.has(key) || !!going }, all = st.data!.people?.list ?? [p], over = !st.talk && st.drag?.over === p.who;
  const asks = (short ? p.needs.slice(0, 1) : p.needs).map((n) => [h("p", { key: `text ${n.id}`, class: short ? "q one" : "q" }, wants(n)), short ? null : h("div", { key: n.id, class: "acts" },
    n.kind === "question" ? button("Answer", () => does.person(p.who, n.id), "", dead) : button("Open", () => does.request(p, n.id), "", dead))]);
  // To, co skończone, znika z wiersza; plik, który właśnie doszedł, jeszcze przez chwilę widać.
  const late = going ? undefined : st.lately.get(p.who), file = !!l?.mine && l.kind === "file", news = l && (l.state !== "done" || (file && !late?.many && l.text === late?.name)) ? l : null;
  const quiet = !p.online && !p.needs.length && !going && !late && !news;
  const sends = going ? h("p", { key: "go", class: "go" }, h("span", {}, going.stopped ? "Stopping…" : `Sending ${going.files[0]!.name}${going.files.length > 1 ? "" : "…"}`), !going.stopped && going.files.length > 1 ? h("span", { key: "more", class: "and" }, `${more(going.files)}…`) : null, going.stopped ? null : link("Stop", () => does.stop(p.who))) : null;
  // Pod pytaniem stoi też mój plik: człowiek chce wiedzieć, czy poszedł.
  const tail = sends ?? (news && (file || !asks.length) ? [news.state !== "sending" || !p.online || !news.why ? last(p, news) : h("p", { class: "two" }, news.why),
    news.state === "lost" && news.again && !short ? link("Send again", () => does.again(p, news.id), dead) : null] : null);
  const note = [late && (late.many || !(file && news?.text === late.name)) ? late.text : null, said].filter(Boolean).join("\n");
  return h("div", { key, "data-k": key, class: `man${quiet ? " off" : ""}${p.online ? "" : " away"}${over ? " over" : ""}`, title: `${p.name === p.device ? p.name : `${p.name}, ${p.device}`}. ${p.online ? "Online." : "Offline. What you send goes out when it's back."}`, onclick: (e: MouseEvent) => { if (!(e.target as Element).closest(".btn, .link")) does.person(p.who); } },
    face(p), h("button", { key: "name", class: "nm" }, called(p, all)), p.mine ? h("span", { class: "net" }, "yours") : p.online ? h("span", { class: "net on" }, "online") : h("span", {}),
    // Zdanie staje na miejscu tego, co pod imieniem, a wiersz zachowuje wysokość: pod niesionym plikiem nic się nie rusza.
    over ? h("p", { key: "drop", class: "drop" }, `Drop to send to ${called(p, all)}`) : null,
    asks.length || tail ? h("div", { key: "under", class: "under" }, asks, tail) : null,
    note ? h("p", { key: "said", class: "note" }, note) : null);
}

export const INVITE = "Install https://github.com/klemensgc/modular-os and join my Tailscale network, so that we can ask each other through modularOS.";

export function people(st: State, d: NonNullable<Data["people"]>, does: Does): El {
  const wide = st.others || !!st.drag?.others, { shown, hidden } = crowd(d.list, wide, (p) => st.going.has(p.who) || st.lately.has(p.who) || st.said.has(`p:${p.who}`)), open = st.set.fold.people !== true || st.unfold, n = d.list.filter((p) => p.needs.length).length, has = (state: string) => d.list.some((p) => !p.needs.length && p.last?.state === state);
  // Bez Tailscale nie ma drogi do ludzi; kto nikogo jeszcze nie ma, dowiaduje się, po co mu ono.
  const offline = d.network === "ok" ? null : h("p", { key: "offline", class: `line${d.list.length ? "" : " only"}` }, d.network === "needs-approval"
    ? `Tailscale is waiting for approval. Ask whoever runs your team's network to approve this ${st.data!.can.takeOver ? "computer" : "Mac"}.${d.list.length ? " What you send goes out after that." : ""}` : d.network === "no-tailscale" && !d.tailscale && !d.list.length
    ? ["To ask teammates, you both need Tailscale. ", h("a", { class: "link", href: "https://tailscale.com/download", target: "_blank", rel: "noreferrer" }, "Get Tailscale")]
    : [`Tailscale is off. ${d.list.length ? "What you send goes out when it's back on. " : ""}`, d.tailscale ? link("Open Tailscale", does.tailscale) : null, st.said.get("network") ?? null]);
  if (!d.list.length) return h("div", { key: "people", class: "ppl" }, offline ?? h("p", { class: "line only" }, st.said.has("invite") ? st.said.get("invite")! : [d.alone ? "No teammate's Mac in your network yet. " : "No people yet. ", link(st.copied === INVITE ? "Copied" : "Copy an invite", () => does.copy(INVITE), { key: "invite" })]));
  const sum = n > 1 || (n && !open) ? h("span", { class: "of q" }, `· ${n} need${n > 1 ? "" : "s"} you`) : open ? null : has("new") ? h("span", { class: "of" }, "· new answer") : has("lost") ? h("span", { class: "of" }, "· not delivered") : null;
  return h("div", { key: "people", class: wide && open ? "ppl big" : "ppl" },
    h("button", { key: "head", class: "hd", "aria-expanded": String(open), onclick: () => does.set({ fold: { people: open } }) }, triangle(open), h("b", {}, "People"), sum),
    open ? h("div", { key: "list", class: "ls" }, h("div", { key: "in", class: "lin" }, offline, shown.map((p) => man(p, st, does)))) : null,
    open && hidden ? h("button", { key: "others", class: "hd", "aria-expanded": String(wide), onclick: does.others }, triangle(wide), h("b", {}, wide ? "Fewer" : `Others · ${hidden}`)) : null);
}

// ── Rozmowa

const OPEN = ["waiting", "later", "opened"];
type Question = Pick<Item, "id" | "text" | "draft">;
/** Pytania tej osoby bez odpowiedzi, od najstarszego; te, których rozmowa jeszcze nie ma, zna lista. */
export function open(t: Talk): Question[] {
  const items = t.items ?? [], known = new Set(items.map((i) => i.id)), answered = new Set(items.filter((i) => i.mine && i.state !== "withdrawn").map((i) => i.re));
  return [...t.person.needs.filter((n) => n.kind === "question" && !known.has(n.id)).map((n): Question => ({ id: n.id, text: n.text, draft: null })),
    ...items.filter((i) => !i.mine && i.kind === "question" && OPEN.includes(i.state))].filter((q) => !answered.has(q.id));
}
/** Na to pytanie pójdzie tekst z pola; null = tekst jest nowym pytaniem albo jego pytanie już nie czeka (`settled`). */
export const asked = (t: Talk): Question | null => { const all = open(t); return t.to === null ? all[0] ?? null : all.find((q) => q.id === t.to) ?? null; };
export const settled = (t: Talk): boolean => !!t.to && !asked(t);

export const SETTLED = "That one is already settled.";

/** Co się stało z tym, co człowiek wysłał. Nigdy więcej, niż wie silnik. */
function fate(i: Item, p: Person, now: string): string | null {
  const own = p.mine || p.computer, today = new Date(i.shownAt ?? 0).toDateString() === new Date(now).toDateString();
  switch (i.state) {
    case "sending": return i.why ?? "Sending…";
    case "approved": return i.why ?? "On its way";
    case "undelivered": return i.why ?? "Not delivered";
    case "withdrawn": return i.why ?? "Not sent";
    case "closed": return `${first(p)} closed it without an answer`;
    case "delivered": case "opened": case "answered":
      if (i.kind === "file") return own ? `In modularos-received on ${p.name}` : `In ${first(p)}'s modularos-received`;
      return i.shownAt ? `Shown in ${own ? "the" : `${first(p)}'s`} conversation, ${today ? clock(i.shownAt) : new Date(i.shownAt).toLocaleDateString("en-GB", { day: "numeric", month: "short" })}` : own ? `On ${p.name}` : `On ${first(p)}'s Mac`;
    default: return null;
  }
}

function bubbles(st: State, t: Talk, does: Does): Kid[] {
  // Prośba wspólnego komputera o zgodę stoi już pod rozmową, z przyciskiem.
  const p = t.person, items = (t.items ?? []).filter((i) => !p.needs.some((n) => n.kind === "computer" && n.id === i.id)), dead = { disabled: off(st) || st.busy.has(`p:${p.who}`) || st.going.has(p.who) };
  // Pytanie z odpowiedzią nie potrzebuje wiersza: odpowiedź stoi tuż pod nim.
  const newest = (f: (i: Item) => boolean) => items.filter(f).pop();
  const latest = newest((i) => i.mine && !(i.kind === "question" && i.state === "answered"))?.id, answer = newest((i) => !i.mine && i.kind === "answer")?.id;
  return items.map((i) => {
    const file = i.kind === "file", waits = file && !i.mine && OPEN.includes(i.state), session = i.session ?? items.find((x) => x.id === i.re)?.session;
    const line = i.mine ? (file || i.id === latest || ["sending", "undelivered", "withdrawn"].includes(i.state) ? [fate(i, p, st.data!.at), i.again && " ", i.again ? link("Send again", () => does.again(p, i.id), dead) : null] : null)
      : waits ? ["Waiting for your OK ", link("Open", () => does.request(p, i.id), dead)]
      : i.id === answer && session ? ["Asked by your agent ", link("Open", () => does.origin(session), dead)] : null;
    return [h("div", { key: i.id, class: `b${i.mine ? " me" : ""}${file ? " f" : ""}` }, file ? [h("b", {}, i.text), i.saved ? link("Show", () => does.show(i.id)) : null] : i.mine ? i.text : prose(i.text)),
      line?.some(Boolean) ? h("div", { key: `line ${i.id}`, class: i.mine ? "st me" : "st" }, line) : null];
  });
}

const size = (n: number) => (n < 1000 ? `${n} B` : n < 1e6 ? `${Math.round(n / 1e3)} KB` : n < 1e9 ? `${(n / 1e6).toFixed(1)} MB` : `${(n / 1e9).toFixed(1)} GB`);

function say(st: State, t: Talk, does: Does): Kid {
  const p = t.person, to = asked(t), going = st.going.get(p.who), busy = st.busy.has(`p:${p.who}`), dead = { disabled: off(st) || busy }, others = open(t).length - (to ? 1 : 0), writing = !!to && t.draft?.id === to.id;
  // Wspólny komputer, który dopiero prosi o zgodę: tę daje się w rozmowie superagenta.
  const wish = p.needs.find((n) => n.kind === "computer");
  if (wish) return h("div", { key: "wish", class: "say wish" }, h("p", {}, wish.text), button("Open", () => does.request(p, wish.id), "", dead));
  // Nad polem stoi, dokąd idą słowa, gdy to nie jest oczywiste.
  const gone = settled(t) && !busy, old = gone ? t.items?.find((i) => i.id === t.to)?.text : null;
  const where = gone ? (old ? `Already settled: “${prose(old)}”` : SETTLED) : !others ? null : to ? `Answering: “${prose(to.text)}”` : t.to === "" ? `New question to ${first(p)}` : null;
  const words = p.mine ? "Ask the superagent there…" : `${to || t.to ? "Answer" : "Ask"} ${first(p)}…`;
  const card = (key: string, files: File[], drop: () => void, how = size(files.reduce((n, f) => n + f.size, 0))) => h("div", { key, class: "file" }, h("b", {}, files[0]!.name), h("span", {}, [more(files), how].filter(Boolean).join(", ")), h("button", { key: "x", class: "icon", "aria-label": "Remove", onclick: drop }, cross()));
  // Plik w drodze i pod nim ten, który dopiero czeka na „Send”.
  const files = [going && card("going", going.files, () => does.stop(p.who), t.files.length ? "sending…" : undefined), t.files.length ? card("file", t.files, () => does.attach(null)) : null].filter(Boolean) as El[];
  return h("div", { key: "say", class: st.drag?.over === p.who ? "say over" : "say" },
    where && !files.length ? h("p", { key: "to", class: "to" }, where) : null,
    files.length ? files : h("textarea", { key: `box ${p.who}`, id: "words", class: "box", rows: 2, maxlength: 4000, value: "", "aria-label": words, placeholder: words, oninput: does.wrote, onkeydown: (e: KeyboardEvent) => sends(e, does.send) }),
    st.said.has(`p:${p.who}`) ? h("p", { key: "said", class: "note" }, st.said.get(`p:${p.who}`)!) : null,
    h("div", { key: "do", class: "do" },
      files.length ? null : [h("input", { key: "input", id: "file", type: "file", hidden: true, onchange: (e: Event) => { const el = e.target as HTMLInputElement; if (el.files?.length) does.attach(Array.from(el.files)); el.value = ""; } }),
        button("File…", () => document.getElementById("file")?.click(), "quiet", dead), to ? button(writing ? "Drafting…" : "Draft it", does.draftIt, "quiet", { key: "draft", disabled: dead.disabled || writing }) : null],
      h("span", { class: "end" }, button(going && !t.files.length ? "Sending…" : "Send", does.send, "", { key: "send", disabled: dead.disabled || (!!going && !t.files.length) }))));
}

export function talk(st: State, t: Talk, does: Does): Kid[] {
  const p = t.person, all = st.data!.people?.list ?? [];
  const empty = p.mine ? "Your other Mac. Send a file and it lands in modularos-received." : `Nothing yet. Ask ${first(p)} something or send a file.`;
  return [h("div", { key: "head", class: "head" }, h("button", { key: "back", class: "icon", "aria-label": "Back", onclick: () => does.person(null) }, icon("M10 3L5 8l5 5", 15, 1.5)),
    h("b", {}, all.some((x) => x.who !== p.who && x.name === p.name) ? `${p.name} · ${p.device}` : p.name), p.mine ? h("span", { class: "net" }, "yours") : p.online ? h("span", { class: "net on" }, "online") : null),
    banner(st),
    p.computer && !p.needs.some((n) => n.kind === "computer") ? h("p", { key: "shared", class: "shared" }, "Shared computer. Anyone who uses it can write to you. ", link("Stop", does.forget, { disabled: off(st) || st.busy.has(`p:${p.who}`) })) : null,
    h("div", { key: "chat", class: "chat", tabindex: 0, role: "log", "aria-label": p.name }, !t.items ? null : t.items.length || p.needs.length ? bubbles(st, t, does) : h("div", { class: "empty" }, empty)),
    say(st, t, does)];
}
