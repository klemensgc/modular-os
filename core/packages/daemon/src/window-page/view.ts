/** Wygląd okna: dane i stan strony → drzewo elementów. Nic tu nie pobiera danych i nie decyduje, co schować (`order.ts`).
 *  Ludzie: `people.ts`, panel ustawień: `customize.ts`. */
import { customize } from "./customize";
import { button, cross, h, icon, owl, triangle, type El, type Kid } from "./dom";
import { clock, marks, named, pick, talks, type Ask, type Group, type Person, type Row, type Session, type Settings, type Work } from "./order";
import { man, people, talk, type Talk } from "./people";

export interface File { path: string; title: string; at: string }
/** `GET /api/window` (WP-OKNO.md 3.1, WP-OKNO-2.md 4.2). Bez ciasteczka przychodzi tylko pierwsza część pól. */
export interface Data {
  at: string; in: "window" | "browser" | null; can: { act: boolean; takeOver: boolean; clients: string[] }; engine: { ok: boolean };
  sessions?: Session[]; works?: Work[]; delegate?: { ready: boolean; why: string | null; allow: { name: string; run: string }[] } | null;
  superagent?: { home: string }; base?: { files: File[]; private: number; daily: boolean } | null;
  settings: Settings; people?: { network: "ok" | "no-tailscale" | "signed-out" | "needs-approval"; /** W sieci nie ma Maca innego konta. */ alone?: true; tailscale: boolean; list: Person[] } | null;
}
export interface Note { text: string; sure: boolean; open: string[]; people: { path: string; title: string }[]; related: { path: string; title: string }[] }
/** Odpowiadanie na jedno pytanie: która część, co już wybrano, zaznaczenia przy wielu odpowiedziach, własne słowa. */
export interface Draft { step: number; got: (number | number[] | string)[]; ticks: number[]; own: string | null }
export type Doing = "take" | "finish" | "send";
/** Nowa praca („+”). `target` = `superagent` albo numer projektu; null = foldery jeszcze nie przyszły. */
export interface Plus { target: string | null; client: string; menu: "target" | "client" | null; projects: { id: string; label: string }[] }

export interface State {
  data: Data | null; lost: boolean;
  /** Ustawienia razem ze zmianą, która jeszcze się zapisuje. */
  set: Settings;
  list: Group[];
  files: boolean; file: string | null; notes: Map<string, Note>;
  /** Zdanie pod wierszem; klucz = id wiersza, `p:<osoba>`, `plus`, `ask`, `cz`, `superagent`, `files` albo `why`. */
  said: Map<string, string>;
  /** Czynności w toku, żeby drugie kliknięcie nic nie robiło. */
  busy: Set<string>;
  drafts: Map<string, Draft>;
  /** Prośba dotycząca pracy, której skutku jeszcze nie widać w odpowiedzi usługi. */
  doing: Map<string, Doing>;
  /** Rozwinięta praca z laptopa; praca, przy której pytamy o odesłanie. */
  report: string | null; asking: string | null; why: boolean; copied: string | null;
  /** Szukanie: słowa, trafienia z usługi, odpowiedź superagenta. `owl` = same rozmowy superagenta. */
  q: string; hits: { ready: boolean; list: { id: string; said: string | null }[] } | null; answer: { said: string | null; ids: string[] } | "looking" | null; owl: boolean;
  plus: Plus | null; cz: boolean;
  talk: Talk | null; others: boolean;
  /** Pliki w drodze do usługi, osoba → kolejka: pierwszy właśnie idzie. `stopped` = człowiek go cofnął, czekamy na odpowiedź; `cut` przerywa jego żądanie. */
  going: Map<string, { files: globalThis.File[]; stopped: boolean; cut: AbortController }>;
  /** Komu przed chwilą poszły pliki: ostatni z nich i zdanie o całości. */
  lately: Map<string, { name: string; many: boolean; text: string }>;
  /** Plik niesiony nad stroną: do kogo poszedłby po upuszczeniu i czy rozwinął „Others”. */
  drag: { over: string | null; others: boolean } | null;
  /** „People” rozwinięte na chwilę, choć człowiek je zwinął: dla niesionego pliku i dopóki widać, co się z nim dzieje. */
  unfold: boolean;
}
export interface Does {
  open(id: string): void; fold(g: Group): void; all(g: Group): void; talk(): void; files(): void; file(path: string): void; daily(on: boolean): void;
  permit(s: Session, allow: boolean): void; answer(s: Session, draft: Draft): void; draft(request: string, d: Draft | null): void;
  work(w: Work, what: Doing): void; report(w: Work): void; ask(w: Work | null): void; why(): void; copy(text: string): void;
  find(q: string): void; superagent(): void; clear(): void; owl(): void;
  plus(change: Partial<Plus> | null): void; start(): void; folder(): void;
  customize(open: boolean): void; set(change: Partial<Omit<Settings, "fold">> & { fold?: Partial<Settings["fold"]> }): void; reset(): void;
  person(who: string | null, re?: string): void; others(): void; request(p: Person, id: string): void; again(p: Person, id: string): void;
  wrote(): void; send(): void; draftIt(): void; /** null = zdejmuje wybrane pliki. */ attach(files: globalThis.File[] | null): void; stop(who: string): void; show(id: string): void; origin(session: string): void; forget(): void; base(): void; tailscale(): void;
}

const TO = { terminal: "Open in Terminal", "claude-app": "Open in Claude", "chatgpt-app": "Open in ChatGPT", "new-terminal": "Open in Terminal" };
const CLAUDE = "M4.709 15.955l4.72-2.647.08-.23-.08-.128H9.2l-.79-.048-2.698-.073-2.339-.097-2.266-.122-.571-.121L0 11.784l.055-.352.48-.321.686.06 1.52.103 2.278.158 1.652.097 2.449.255h.389l.055-.157-.134-.098-.103-.097-2.358-1.596-2.552-1.688-1.336-.972-.724-.491-.364-.462-.158-1.008.656-.722.881.06.225.061.893.686 1.908 1.476 2.491 1.833.365.304.145-.103.019-.073-.164-.274-1.355-2.446-1.446-2.49-.644-1.032-.17-.619a2.97 2.97 0 01-.104-.729L6.283.134 6.696 0l.996.134.42.364.62 1.414 1.002 2.229 1.555 3.03.456.898.243.832.091.255h.158V9.01l.128-1.706.237-2.095.23-2.695.08-.76.376-.91.747-.492.584.28.48.685-.067.444-.286 1.851-.559 2.903-.364 1.942h.212l.243-.242.985-1.306 1.652-2.064.73-.82.85-.904.547-.431h1.033l.76 1.129-.34 1.166-1.064 1.347-.881 1.142-1.264 1.7-.79 1.36.073.11.188-.02 2.856-.606 1.543-.28 1.841-.315.833.388.091.395-.328.807-1.969.486-2.309.462-3.439.813-.042.03.049.061 1.549.146.662.036h1.622l3.02.225.79.522.474.638-.079.485-1.215.62-1.64-.389-3.829-.91-1.312-.329h-.182v.11l1.093 1.068 2.006 1.81 2.509 2.33.127.578-.322.455-.34-.049-2.205-1.657-.851-.747-1.926-1.62h-.128v.17l.444.649 2.345 3.521.122 1.08-.17.353-.608.213-.668-.122-1.374-1.925-1.415-2.167-1.143-1.943-.14.08-.674 7.254-.316.37-.729.28-.607-.461-.322-.747.322-1.476.389-1.924.315-1.53.286-1.9.17-.632-.012-.042-.14.018-1.434 1.967-2.18 2.945-1.726 1.845-.414.164-.717-.37.067-.662.401-.589 2.388-3.036 1.44-1.882.93-1.086-.006-.158h-.055L4.132 18.56l-1.13.146-.487-.456.061-.746.231-.243 1.908-1.312-.006.006z";
const CODEX = "M22.2819 9.8211a5.9847 5.9847 0 0 0-.5157-4.9108 6.0462 6.0462 0 0 0-6.5098-2.9A6.0651 6.0651 0 0 0 4.9807 4.1818a5.9847 5.9847 0 0 0-3.9977 2.9 6.0462 6.0462 0 0 0 .7427 7.0966 5.98 5.98 0 0 0 .511 4.9107 6.051 6.051 0 0 0 6.5146 2.9001A5.9847 5.9847 0 0 0 13.2599 24a6.0557 6.0557 0 0 0 5.7718-4.2058 5.9894 5.9894 0 0 0 3.9977-2.9001 6.0557 6.0557 0 0 0-.7475-7.0729zm-9.022 12.6081a4.4755 4.4755 0 0 1-2.8764-1.0408l.1419-.0804 4.7783-2.7582a.7948.7948 0 0 0 .3927-.6813v-6.7369l2.02 1.1686a.071.071 0 0 1 .038.052v5.5826a4.504 4.504 0 0 1-4.4945 4.4944zm-9.6607-4.1254a4.4708 4.4708 0 0 1-.5346-3.0137l.142.0852 4.783 2.7582a.7712.7712 0 0 0 .7806 0l5.8428-3.3685v2.3324a.0804.0804 0 0 1-.0332.0615L9.74 19.9502a4.4992 4.4992 0 0 1-6.1408-1.6464zM2.3408 7.8956a4.485 4.485 0 0 1 2.3655-1.9728V11.6a.7664.7664 0 0 0 .3879.6765l5.8144 3.3543-2.0201 1.1685a.0757.0757 0 0 1-.071 0l-4.8303-2.7865A4.504 4.504 0 0 1 2.3408 7.872zm16.5963 3.8558L13.1038 8.364 15.1192 7.2a.0757.0757 0 0 1 .071 0l4.8303 2.7913a4.4944 4.4944 0 0 1-.6765 8.1042v-5.6772a.79.79 0 0 0-.407-.667zm2.0107-3.0231l-.142-.0852-4.7735-2.7818a.7759.7759 0 0 0-.7854 0L9.409 9.2297V6.8974a.0662.0662 0 0 1 .0284-.0615l4.8303-2.7866a4.4992 4.4992 0 0 1 6.6802 4.66zM8.3065 12.863l-2.02-1.1638a.0804.0804 0 0 1-.038-.0567V6.0742a4.4992 4.4992 0 0 1 7.3757-3.4537l-.142.0805L8.704 5.459a.7948.7948 0 0 0-.3927.6813zm1.0976-2.3654l2.602-1.4998 2.6069 1.4998v2.9994l-2.5974 1.4997-2.6067-1.4997Z";

const mark = (client: string) => h("svg", { width: 14, height: 14, viewBox: "0 0 24 24", fill: client === "codex" ? "#b9b1a8" : "#d97757", role: "img", "aria-label": client === "codex" ? "Codex" : "Claude Code" },
  h("path", { d: client === "codex" ? CODEX : CLAUDE }));
const sheet = () => icon("M3.5 1.5h5.8l3.2 3.2v9.8h-9z M9 1.8v3.2h3.3", 15, 1.3);
const shelf = () => icon("M1.5 4.5v8h13V5.8H8L6.3 3.6H1.5z", 15, 1.3);

const DAY = 86_400_000;
/** Pliki mają sam dzień, bez godziny. */
function day(at: string, now: string): string {
  const days = Math.round((Date.parse(new Date(now).toLocaleDateString("sv")) - Date.parse(at.slice(0, 10))) / DAY);
  return days > 0 ? `${days}d` : "today";
}

const who = (w: Work) => w.from ?? "the laptop";
const WAITS: Record<string, string> = { offline: "Waiting for the internet", busy: "Claude is too busy. Trying again soon.", disk: "Waiting for free space on this computer" };
const FAILED: Record<string, string> = {
  "sign-in": "Claude Code is signed out on this computer.", "old-client": "Claude Code on this computer is missing or too old.", lock: "This computer can't close the room this work runs in.",
  disk: "There wasn't enough free space.", time: "It ran out of time.", "cut-off": "It was cut off too many times.", "no-reply": "Nobody sent what it needed within a day.",
};
const DOING: Record<Doing, string> = { take: "Stopping the agent…", finish: "Giving it back to the agent…", send: "Sending it back…" };

function workLine(w: Work, now: string): string | null {
  switch (w.state) {
    case "checking": case "starting": return "Getting ready";
    case "needs": return `Waiting for files from ${who(w)}`;
    case "waiting": {
      if (w.reason !== "limit") return WAITS[w.reason ?? ""] ?? "Waiting";
      if (!w.until) return "Waiting for the Claude limit";
      const far = Date.parse(w.until) - Date.parse(now) > DAY;
      return `Waiting for the Claude limit, until ${far ? `${new Date(w.until).toLocaleDateString("en-GB", { weekday: "long" })} ` : ""}${clock(w.until)}`;
    }
    case "done": return w.sent ? `${w.from ?? "The laptop"} has it.` : `On its way back to ${who(w)}.`;
    case "failed": return FAILED[w.reason ?? ""] ?? "It broke off there.";
    case "stopped": return `Stopped from ${who(w)}.`;
    default: return w.from;
  }
}

function sessionDot(s: Session): string {
  if (s.state === "needs") return "wait";
  if (s.state === "failed") return "bad";
  return { working: "work", done: "done", idle: "", over: "" }[s.state];
}
function workDot(w: Work): string {
  if (w.held === "ready") return w.busy ? "work" : "";
  return { working: "work", done: "done", failed: "bad", checking: "", needs: "", starting: "", waiting: w.held ? "work" : "", stopped: "" }[w.state];
}

function question(s: Session, ask: Extract<Ask, { kind: "question" }>, st: State, does: Does): Kid[] {
  const d = st.drafts.get(ask.request) ?? { step: 0, got: [], ticks: [], own: null };
  const part = ask.parts[d.step] ?? ask.parts[0];
  if (!part) return [];
  const many = ask.parts.length > 1, own = d.own ?? (part.options.length ? null : "");
  const set = (change: Partial<Draft>) => does.draft(ask.request, { ...d, ...change });
  const give = (value: number | number[] | string) => {
    const next = { step: d.step + 1, got: [...d.got.slice(0, d.step), value], ticks: [], own: null };
    if (next.step < ask.parts.length) does.draft(ask.request, next); else does.answer(s, next);
  };
  const tick = (i: number) => set({ ticks: d.ticks.includes(i) ? d.ticks.filter((x) => x !== i) : [...d.ticks, i].sort((a, b) => a - b) });
  const write = () => { const text = (st.drafts.get(ask.request)?.own ?? "").trim(); if (text) give(text); };
  const back = many && d.step > 0 ? button("Back", () => does.draft(ask.request, { step: d.step - 1, got: d.got, ticks: [], own: null }), "quiet") : null;
  const says = h("p", {}, many ? h("span", { class: "step" }, `${d.step + 1} of ${ask.parts.length}`) : null, part.text);
  if (!st.data?.can.act || st.lost) return [says];
  if (own !== null) return [says, h("div", { key: `own ${d.step}`, class: "acts" },
    h("input", { key: "own", id: ask.request, class: "own", type: "text", value: own, maxlength: 8000, "aria-label": part.text, placeholder: "Your answer", autocomplete: "off",
      oninput: (e: InputEvent) => st.drafts.set(ask.request, { ...d, own: (e.target as HTMLInputElement).value }),
      onkeydown: (e: KeyboardEvent) => { if (e.key === "Enter" && !e.isComposing) write(); else if (e.key === "Escape" && part.options.length) { e.preventDefault(); set({ own: null }); } } }),
    button("Send", write), part.options.length ? button("Cancel", () => set({ own: null }), "quiet") : back)];
  return [says, h("div", { key: `part ${d.step}`, class: "acts" },
    part.options.map((o, i) => h("button", { key: `${i} ${o.label}`, class: `btn line${part.multi && d.ticks.includes(i) ? " on" : ""}`, title: o.about || null,
      "aria-pressed": part.multi ? String(d.ticks.includes(i)) : null, onclick: () => (part.multi ? tick(i) : give(i)) }, o.label)),
    button("Something else…", () => set({ own: "" }), "quiet"),
    part.multi && d.ticks.length ? button(d.step + 1 < ask.parts.length ? "Next" : "Send", () => give(d.ticks)) : null, back)];
}

const WANTS: Record<string, string> = { Write: "It wants to write this file:", Edit: "It wants to change this file:", MultiEdit: "It wants to change this file:", Read: "It wants to read this file:",
  WebFetch: "It wants to open this web page:", WebSearch: "It wants to search the web for:" };
function asks(s: Session, st: State, does: Does): Kid[] {
  const ask = s.ask!, can = !!st.data?.can.act && !st.lost;
  const go = can && s.opens ? button("Open", () => does.open(s.id), "line") : null;
  if (ask.kind === "question") return question(s, ask, st, does);
  if (ask.kind === "open") return [ask.text ? h("p", {}, ask.text) : null, go ? h("div", { class: "acts" }, go) : null];
  return [
    ask.tool === "Bash" ? null : h("p", { key: "tool" }, WANTS[ask.tool] ?? `It wants to use ${ask.tool.replace(/^mcp__(.+?)__/, "$1: ")}:`),
    // Całe polecenie: długie przewija się w swoim polu, a ucięty wiersz i pasek mówią, że jest dalej.
    h("code", { key: "code", tabindex: ask.text.length > 400 || ask.text.split("\n").length > 10 ? 0 : null }, ask.text),
    ask.about ? h("p", { class: "about" }, ask.about) : null, ask.cut ? h("p", {}, "This is not all of it.") : null,
    !can ? null : ask.cut ? (go ? h("div", { class: "acts" }, go) : null)
      : h("div", { class: "acts" }, button("Allow", () => does.permit(s, true)), button("Deny", () => does.permit(s, false), "quiet deny")),
  ];
}

function works(w: Work, st: State, does: Does): Kid[] {
  const can = acts(w, st), doing = st.doing.get(w.id);
  if (doing) return [DOING[doing]];
  if (w.held === "asked") return [DOING.take];
  if (w.held === "ready") {
    if (can && st.asking === w.id) return [
      h("p", { class: "head" }, `Send back to ${who(w)}?`),
      h("p", {}, w.busy ? "The agent is still working. Sending back stops it now." : "The files and a short report go to the conversation that asked. Nothing changes there until you say yes."),
      h("div", { key: "sure", class: "acts" }, button("Send back", () => does.work(w, "send"), "", { key: "sure" }), button("Cancel", () => does.ask(null), "quiet"))];
    const quiet = w.open ? "line" : "quiet";
    return [w.open ? "You took over. It's open in a terminal." : "You took over. The terminal is closed.", can ? h("div", { key: "held", class: "acts" },
      w.open ? null : button("Open again", () => does.work(w, "take")), button("Let it finish", () => does.work(w, "finish"), quiet), button("Send back", () => does.ask(w), quiet)) : null];
  }
  return [w.state === "working" && st.set.by === "folder" ? null : workLine(w, st.data!.at), st.report !== w.id ? null : w.said && !going(w) ? h("p", { class: "said" }, w.said) : can && going(w) ? h("div", { key: "take", class: "acts" }, button("Take over", () => does.work(w, "take"))) : null];
}
const going = (w: Work) => !w.held && ["working", "waiting"].includes(w.state);
/** Przejąć, oddać i odesłać można tylko w oknie na Linuksie, przy silniku, który odpowiada. */
const acts = (w: Work, st: State) => !!st.data?.can.act && st.data.can.takeOver && st.data.engine.ok && !st.lost && !!w.session;

/** `why` = zdanie pod tytułem w wynikach szukania. */
function row(r: Row, st: State, does: Does, why: Kid = null): El {
  const { session: s, work: w } = r, said = st.said.get(r.id), mine = !!st.data?.can.act && !st.lost, set = st.set;
  let to: string | null = null, go: (() => void) | null = null;
  if (s && mine && s.opens) { to = st.busy.has(r.id) ? "Opening…" : TO[s.opens]; go = () => does.open(s.id); }
  if (w && !st.doing.has(w.id)) {
    if (acts(w, st) && w.held === "ready" && w.open) { to = TO.terminal; go = () => does.work(w, "take"); }
    else if (going(w) ? acts(w, st) : w.said && !w.held) go = () => does.report(w);
  }
  const title = (s ? s.title : w!.title) ?? (s ? "New conversation" : "Work from a laptop"), opens = !!w && !!go && !to;
  const under = [...(s?.ask ? asks(s, st, does) : w ? works(w, st, does) : s?.state === "failed" && s.line ? [s.line] : []), s?.ask ? null : why, said ? h("p", { key: "said" }, said) : null].filter(Boolean);
  return h("div", { key: r.id, "data-k": r.id, class: `row${go ? "" : " flat"}${st.busy.has(r.id) ? " busy" : ""}`, title: [title, s?.line].filter(Boolean).join("\n"), onclick: go && ((e: MouseEvent) => { if (!(e.target as Element).closest(".acts, code, .btn")) go!(); }) },
    h("i", { class: `dot ${s ? sessionDot(s) : workDot(w!)}` }), h("span", { class: "lg" }, !set.logo ? null : s?.superagent ? owl(17) : mark(s?.client ?? "claude")),
    h("span", { class: "n" }, h(go ? "button" : "span", { key: "title", class: "nm", "aria-expanded": opens ? String(st.report === w!.id) : null }, title),
      set.project && set.by === "time" && s?.project && !s.superagent ? h("span", { class: "pj" }, s.project) : null),
    // Pod kursorem na miejscu czasu staje „Open in…”, więc zdanie o czasie ma całe to miejsce.
    h("span", { class: "right", title: set.time ? r.about : null }, to ? h("span", { class: "to" }, to) : null, set.time ? h("time", {}, r.time) : null),
    // Inne pytanie w tym samym wierszu to nowe przyciski: „Allow” pod kursorem nigdy nie zmienia po cichu swojego polecenia.
    under.length ? h("div", { key: `under ${s?.ask && "request" in s.ask ? s.ask.request : ""}`, class: s?.state === "needs" ? "under q" : "under" }, under) : null);
}

/** Notatka to zwykły tekst: znaki Markdowna znikają, wiersz tabeli zostaje jednym wierszem. */
export const prose = (text: string) => text.replace(/^[ \t]*\|?[ \t:-]*-{3}[ \t:|-]*(\n|$)/gm, "").replace(/^[ \t]*\|(.+)\|[ \t]*$/gm, (_, cells: string) => cells.split("|").map((c) => c.trim()).filter(Boolean).join(" · "))
  .replace(/!?\[\[(?:[^\]|\n]*[|/])?([^\]|\n]+)\]\]/g, "$1").replace(/!?\[([^\]\n]+)\]\([^)\n]*\)/g, "$1")
  .replace(/(\*\*|__)(?=\S)([^\n]*?\S)\1/g, "$2").replace(/(^|[^\w*])\*(?=\S)([^*\n]*[^*\s])\*(?![\w*])/gm, "$1$2").replace(/`([^`\n]+)`/g, "$1").replace(/^> ?/gm, "");

function page(path: string, st: State, does: Does, top: boolean): Kid {
  const note = st.notes.get(path);
  if (st.file !== path || !note) return null;
  const links = [...note.people, ...note.related].filter((l, i, all) => all.findIndex((x) => x.path === l.path) === i);
  return h("div", { key: `text ${path}`, class: top ? "doc top" : "doc" },
    prose(note.text).split(/\n\s*\n/).map((block) => {
      const lines = block.split("\n"), head = /^#+\s+|^\d{4}-\d\d-\d\d · /.test(lines[0]!) ? lines.shift()!.replace(/^#+\s+/, "") : null;
      return [head ? h("h4", {}, head) : null, lines.length ? h("p", {}, lines.join("\n")) : null];
    }),
    note.open.length ? [h("h4", {}, "Not sure yet"), note.open.map((q) => h("p", {}, prose(q)))] : note.sure ? null : h("p", {}, "I haven't checked this with you yet."),
    links.length ? [h("h4", {}, "Related"), links.map((l) => h("button", { key: l.path, onclick: () => does.file(l.path) }, l.title))] : null);
}

function files(st: State, does: Does): Kid {
  const base = st.data!.base;
  if (!base) return null;
  if (!base.files.length && !base.private) return h("div", { key: "files", class: "knows none" }, "No files yet. ", st.data!.can.act && !st.lost ? h("button", { key: "tell", onclick: does.talk }, "Tell me about your work") : "Tell me about your work", ".", st.said.has("superagent") ? h("p", {}, st.said.get("superagent")!) : null);
  const file = (f: File, inside: boolean) => [
    h("button", { key: f.path, class: inside ? "fi in" : "fi", title: f.title, "aria-expanded": String(st.file === f.path), onclick: () => does.file(f.path) },
      sheet(), h("span", {}, f.path.split("/").pop()!), h("time", {}, day(f.at, st.data!.at))),
    page(f.path, st, does, !inside)];
  const shelves = [...new Set(base.files.map((f) => f.path.split("/").slice(0, -1).join("/")))].filter(Boolean);
  return [h("button", { key: "files", class: "fi top", "aria-expanded": String(st.files), onclick: does.files }, triangle(st.files), "Files"),
    st.said.has("files") ? h("div", { key: "files said", class: "knows" }, st.said.get("files")!) : null,
    st.files ? h("div", { key: "tree" },
      base.files.filter((f) => !f.path.includes("/")).map((f) => file(f, false)),
      shelves.map((dir) => [h("div", { key: `dir ${dir}`, class: "fi dir" }, shelf(), dir), base.files.filter((f) => f.path.startsWith(`${dir}/`) && !f.path.slice(dir.length + 1).includes("/")).map((f) => file(f, true))]),
      base.private ? h("div", { key: "private", class: "fi dir" }, `Private notes: ${base.private}`) : null,
      h("div", { key: "knows", class: "knows" }, "I know what you tell me here and short summaries of the work on this computer. I leave out money, pay, opinions about people, contacts and passwords.",
        h("div", { class: "quietly" }, st.data!.can.act && !st.lost ? h("button", { key: "home", title: "Open the folder", onclick: does.base }, h("code", {}, st.data!.superagent?.home ?? "")) : h("code", {}, st.data!.superagent?.home ?? ""),
          st.data!.can.act && !st.lost ? h("button", { key: "daily", class: base.daily ? "sw on" : "sw", role: "switch", "aria-checked": String(base.daily), onclick: () => does.daily(!base.daily) }, "Daily summaries", h("i")) : null))) : null];
}

/** Dzień, „Needs you” albo folder. `first` = tu stoi pierwszy wiersz listy (podświetla go pytanie „What comes first?”). */
function group(g: Group, st: State, does: Does, first: boolean): El {
  const count = g.day && g.hidden ? [h("span", { class: "of" }, `· ${g.hidden}`), g.working ? [h("i", { class: "dot work" }), h("span", {}, `${g.working} working`)] : null] : null;
  return h("section", { key: g.key, class: `group${g.key === "needs" ? " need" : first ? " first" : ""}${g.day ? "" : " dir"}` },
    g.key === "needs" ? h("h2", {}, g.name)
      : h("button", { key: "name", class: `name${g.day ? " day" : g.owl ? " sup" : ""}${g.must && !g.day ? " must" : ""}`, title: g.path || null, "aria-expanded": String(g.open), "aria-disabled": g.must && !g.day ? "true" : null, onclick: () => does.fold(g) },
        g.owl ? owl(27) : triangle(g.open), h("b", {}, g.name), count, g.open || g.day || !g.time ? null : h("time", { title: g.about }, g.time)),
    g.rows.map((r) => row(r, st, does)),
    !g.day && g.hidden ? h("button", { key: "more", class: "more", onclick: () => does.all(g) }, `Show ${g.hidden} more`) : null,
    g.owl && g.open ? files(st, does) : null);
}

/** Dlaczego laptopy nie mogą tu wysyłać pracy: zdanie, polecenie do skopiowania i co ono zmienia (punkt 7.6). Ten sam plik
 *  administratora podaje instalator (`engine/src/install.mjs`); zgodności pilnuje `contract.test.ts`. */
const WHY: Record<string, [string, string?, string?]> = {
  "ubuntu-userns": ["Work from a laptop runs in a closed room, and Ubuntu blocks that room. An administrator can allow it once, in a terminal:", `sudo apt-get install -y bubblewrap socat
sudo tee /etc/apparmor.d/bwrap <<'END'
abi <abi/4.0>,
include <tunables/global>
profile bwrap /usr/bin/bwrap flags=(unconfined) {
  userns,
  include if exists <local/bwrap>
}
END
sudo apparmor_parser -r /etc/apparmor.d/bwrap`, "It adds one file, /etc/apparmor.d/bwrap, and lets any program on this computer use such rooms. Everything else here works without it."],
  "no-bwrap": ["Work from a laptop runs in a closed room, and two programs for it are missing. An administrator can add them once, in a terminal:", "sudo apt-get install -y bubblewrap socat"],
  "old-client": ["Claude Code on this computer is too old. Update it in a terminal:", "claude update"],
  "no-client": ["Work from a laptop needs Claude Code on this computer."],
  "sign-in": ["Claude Code is signed out on this computer. Open a terminal and sign in:", "claude"],
  lock: ["Claude Code can't close the room this work runs in. Update it in a terminal:", "claude update"],
};

const WEBKIT = "sudo apt-get install -y gir1.2-webkit2-4.1";

function below(st: State, does: Does): Kid[] {
  const d = st.data!, none = !d.sessions?.some((s) => !s.superagent) && !d.works?.length, why = d.delegate && !d.delegate.ready ? WHY[d.delegate.why ?? ""] : undefined;
  if (st.lost) return [];
  const say = (key: string, ...kids: Kid[]) => h("div", { key, class: "tell" }, kids);
  const command = (text: string, note?: string) => [h("pre", { class: "cmd" }, text), note ? h("span", {}, note) : null, h("div", {}, h("button", { key: `copy ${text}`, class: "btn line", onclick: () => does.copy(text) }, st.copied === text ? "Copied" : "Copy"))];
  // Nikt nie dostał zgody: własne komputery tej osoby po nazwie, każdy z gotowym poleceniem.
  const reason = () => (d.delegate!.why === "nobody" ? (d.delegate!.allow.length ? ["Allow a laptop once, in a terminal on this computer.", d.delegate!.allow.map((a) => h("div", { key: a.run, class: "laptop" }, h("b", {}, a.name), command(a.run)))]
    : ["Turn on Tailscale on your laptop, signed in as you, and it shows up here."])
    : why && [why[0], why[1] ? [command(why[1], why[2]), h("p", {}, "It checks again by itself within 10 minutes.")] : null]);
  return [
    !none && !st.list.some((g) => g.rows.length || g.hidden) ? say("none", "Nothing here with these settings.") : null,
    none ? say("none", !d.can.clients.length ? "Install Claude Code or Codex to see your agents here."
      : `Your agents show up here: Claude Code and Codex, from every folder.${d.can.takeOver || d.in === "browser" ? " So does what you send from a laptop with /delegate." : ""}`) : null,
    // Bez powodu: silnik dopiero sprawdza, czy umie zamknąć pokój.
    !d.can.takeOver || !d.delegate || d.delegate.ready ? null : !d.delegate.why ? (d.engine.ok ? say("why", "Checking whether laptops can send work here.") : null)
      : d.delegate.why === "no-tailscale" ? say("why", d.people?.network === "needs-approval" ? "Laptops can send work here once Tailscale is approved." : "Tailscale is off on this computer. Laptops can send work here when it's on.")
      : say("why", "Laptops can't send work here yet. ", why || d.delegate.why === "nobody" ? h("button", { key: "why", "aria-expanded": String(st.why), onclick: does.why }, "Why?") : null, st.why ? h("div", { key: "reason", class: "reason" }, reason()) : null),
    // Kod do czytania dostaje tylko przeglądarka otwarta przez program okna, któremu brakuje biblioteki (punkt 7.5).
    d.in === "browser" ? say("browser", "You can read here. To answer or open a conversation, install one package and open modularOS again:", command(WEBKIT)) : null,
  ];
}

// ── Pole „Find or ask…”, szukanie i „+”

const at = (st: State) => Date.parse(st.data!.at);
const works_ = (st: State) => st.data!.works ?? [], talks_ = (st: State) => st.data!.sessions ?? [];

function top(st: State, does: Does): Kid {
  return h("div", { key: "top", class: "top" }, st.plus ? plus(st, st.plus, does) : null, h("div", { key: "bar", class: "bar" },
    h("div", { key: "find", class: "find" },
      h("button", { key: "owl", class: "o", title: "Superagent", "aria-label": "Superagent", "aria-pressed": String(st.owl), onclick: does.owl }, owl(26)),
      h("input", { key: "q", id: "find", type: "text", value: st.q, maxlength: 200, autocomplete: "off", spellcheck: "false", "aria-label": "Find or ask", placeholder: st.owl ? "Ask your superagent…" : "Find or ask…",
        oninput: (e: InputEvent) => does.find((e.target as HTMLInputElement).value),
        onkeydown: (e: KeyboardEvent) => { if (e.key === "Enter" && !e.isComposing) does.superagent(); } }),
      st.q || st.owl ? h("button", { key: "clear", class: "icon", "aria-label": "Clear", onclick: does.clear }, cross()) : null),
    h("button", { key: "cz", id: "cz", class: st.cz ? "icon on" : "icon", title: "Customize full view", "aria-label": "Customize full view", "aria-expanded": String(st.cz), onclick: () => does.customize(!st.cz) }, icon("M2 4h12M4.5 8h7M6.5 12h3", 17, 1.4)),
    st.plus ? null : h("button", { key: "+", id: "plus", class: "icon", title: "New agent", "aria-label": "New agent", onclick: () => does.plus({}) }, icon("M8 2v12M2 8h12", 17, 1.4))));
}

const CLIENTS: Record<string, string> = { claude: "Claude Code", codex: "Codex" };
function plus(st: State, p: Plus, does: Does): Kid {
  const own = p.target === "superagent", label = own ? "Superagent" : p.projects.find((x) => x.id === p.target)?.label ?? "…";
  const menu = (items: Kid[]) => h("div", { key: "menu", class: "menu" }, items);
  const pill = (which: "target" | "client", kids: Kid, items: Kid[]) => h("div", { key: which, class: "pick" },
    h("button", { key: "pill", class: "pill", "aria-expanded": String(p.menu === which), onclick: () => does.plus({ menu: p.menu === which ? null : which }) }, kids, icon("M3 6l5 5 5-5", 10, 2)), p.menu === which ? menu(items) : null);
  const item = (key: string, change: Partial<Plus>, ...kids: Kid[]) => h("button", { key, onclick: () => does.plus({ ...change, menu: null }) }, kids);
  return h("div", { key: "plus", class: "plus" },
    h("textarea", { key: "box", id: "task", class: "box", rows: 2, maxlength: 4000, value: "", "aria-label": "What should the new agent do?", placeholder: "What should the new agent do?", onkeydown: (e: KeyboardEvent) => sends(e, does.start) }),
    h("div", { key: "bar", class: "do" },
      pill("target", h("span", {}, label), [item("superagent", { target: "superagent" }, "Superagent"), p.projects.map((x) => item(x.id, { target: x.id }, h("span", {}, x.label))), h("button", { key: "choose", onclick: does.folder }, "Choose folder…")]),
      own || st.data!.can.clients.length < 2 ? null : pill("client", [mark(p.client), CLIENTS[p.client]], st.data!.can.clients.map((c) => item(c, { client: c }, mark(c), CLIENTS[c]))),
      h("span", { class: "end" }, button("Cancel", () => does.plus(null), "quiet"), button("Start", does.start, "", { disabled: !p.target || st.busy.has("plus") }))),
    st.said.has("plus") ? h("p", { key: "said", class: "note" }, st.said.get("plus")!) : null);
}
/** Enter wysyła, Shift+Enter to nowy wiersz. */
export function sends(e: KeyboardEvent, go: () => void): void { if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); go(); } }

function found(st: State, does: Does): Kid[] {
  const words = new Map(st.hits?.list.map((x) => [x.id, x.said])), given = st.answer && st.answer !== "looking" ? st.answer : null;
  const wrote = (id: string) => { const text = words.get(id); return text ? h("p", { key: "wrote" }, "You wrote: ", marks(text, st.q).map((m) => (m.hit ? h("mark", {}, m.text) : m.text))) : null; };
  const rows = (ids: string[]) => pick(ids, talks_(st), works_(st), st.set, at(st)).map((r) => row(r, st, does, wrote(r.id)));
  const says = h("div", { key: "answer", class: "ans", role: "status" }, st.answer === "looking" ? h("span", { class: "dim" }, "Looking…") : given?.said ?? st.said.get("ask") ?? null);
  if (given) return [says, rows(given.ids)];
  const who = named(st.data!.people?.list ?? [], st.q), hits = rows([...words.keys()]);
  return [st.answer || st.said.has("ask") ? says : null, who.map((p) => man(p, st, does, true)), hits,
    who.length || hits.length || st.answer ? null : h("div", { key: "none", class: "hint" }, !st.hits || !st.hits.ready ? "Looking…" : "No exact match."),
    st.answer ? null : h("button", { key: "ask", class: "askrow", onclick: does.superagent }, owl(22), h("span", {}, `Ask superagent: “${st.q.trim()}”`), h("kbd", { "aria-hidden": "true" }, "↵"))];
}

// ── Całość

export function banner(st: State): Kid {
  const say = (head: string, text = "") => h("div", { key: "head", class: "tell up" }, h("b", {}, head), text);
  if (st.lost) return say("modularOS isn't answering", st.data ? `Trying again. The list is from ${clock(st.data.at)}.` : "Trying again.");
  return !st.data!.engine.ok && st.data!.can.act ? h("div", { key: "engine", class: "tell up" }, "The part that keeps your work isn't answering.") : null;
}

function list(st: State, does: Does): Kid[] {
  if (st.q.trim()) return found(st, does);
  if (st.owl) return [h("section", { key: "owl", class: "group" }, h("h2", { class: "dim" }, "Superagent"), talks(talks_(st), st.set, at(st)).map((r) => row(r, st, does)), files(st, does))];
  const first = st.list.findIndex((g) => g.rows.length);
  return [st.list.map((g, i) => group(g, st, does, i === first)), below(st, does)];
}

export function view(st: State, does: Does): Kid[] {
  const only = (kid: Kid) => [h("div", { key: "win", class: "win" }, h("div", { key: "scroll", class: "scroll" }, h("div", { key: "col", class: "col" }, kid)))];
  if (!st.data) return only(st.lost ? banner(st) : null);
  if (!st.data.in) return only(h("div", { key: "head", class: "tell up" }, h("b", {}, "Open modularOS to see your work.")));
  if (st.talk) return [h("div", { key: "talk", class: "win" }, talk(st, st.talk, does))];
  const act = st.data.can.act;
  return [h("div", { key: "win", class: "win" }, act ? top(st, does) : null,
    h("div", { key: "scroll", class: "scroll" }, h("div", { key: "col", class: "col" }, banner(st), h("div", { key: "list", class: `list${st.lost ? " still" : ""}${st.set.by === "folder" && !st.q && !st.owl ? " by" : ""}`, inert: st.lost }, list(st, does)))),
    act && st.data.people && st.set.people && !st.q.trim() ? people(st, st.data.people, does) : null),
    st.cz && act ? customize(st, does) : null];
}
