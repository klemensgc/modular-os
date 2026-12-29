import { test } from "node:test";
import assert from "node:assert/strict";
import { age, crowd, marks, named, order, pick, QUIET_AFTER_MS, talks, type Choice, type Group, type Person, type Row, type Session, type Settings, type Work } from "./order";
import { sample } from "./testing/stage";

const NOW = Date.parse("2026-12-25T13:20:01.000Z"), MIN = 60_000, HOUR = 60 * MIN;
const ago = (ms: number) => new Date(NOW - ms).toISOString();
let n = 0;
const talk = (folder: string, state: Session["state"], ms: number, more: Partial<Session> = {}): Session => ({ id: `c:${++n}`, session: `${n}`, project: folder, folder: `~/work/${folder}`, title: `${folder} ${n}`,
  client: "claude", superagent: false, state, line: null, at: ago(ms), wrote: ago(ms), unwritten: null, opens: "terminal", ask: state === "needs" ? { kind: "open", text: "?" } : null, ...more });
const owl = (state: Session["state"], ms: number) => talk("owl", state, ms, { superagent: true, project: null, folder: "~/modularos-superagent" });
const work = (state: Work["state"], ms: number, more: Partial<Work> = {}): Work => ({ ...sample("works").working, id: `w${++n}`, state, at: ago(ms), wrote: ago(ms), unwritten: null, ...more });
const none = (): Choice => ({ pick: new Map(), all: new Set() });
const SET: Settings = sample("settings").default;
/** Foldery jak w pierwszym etapie: kolejność ruchu, 30 dni. */
const BY: Settings = { ...SET, by: "folder", newest: "moved", back: 30 };
const list = (s: Session[], w: Work[] = [], c = none(), quiet: number | null = QUIET_AFTER_MS, now = NOW, set = BY) => order(s, w, set, c, quiet, now);
const names = (f: Group[]) => f.map((x) => x.name), find = (f: Group[], name: string) => f.find((x) => x.name === name)!;

// ── Lista po czasie (punkty 27, 28, 35 i 39)

/** Godzina zegarem tego komputera; `day` = ile dni temu. */
const at = (day: number, hour: number, minute = 0) => { const d = new Date(2026, 11, 25 - day, hour, minute); return d.getTime(); };
const T = at(0, 16, 5), fold = (f: Partial<Settings["fold"]>): Partial<Settings> => ({ fold: { ...SET.fold, ...f } });
/** Człowiek napisał o `wrote`, agent ruszył się o `moved`. */
const said = (title: string, wrote: number, state: Session["state"] = "done", moved = wrote, more: Partial<Session> = {}) => talk("x", state, 0, { id: `c:${title}`, title, wrote: new Date(wrote).toISOString(), at: new Date(moved).toISOString(), ...more });
const days = (s: Session[], set: Partial<Settings> = {}, w: Work[] = [], now = T) => order(s, w, { ...SET, ...set }, none(), QUIET_AFTER_MS, now);
const title = (r: Row) => (r.session ?? r.work).title!;
const show = (g: Group[]) => Object.fromEntries(g.map((x) => [x.name, x.rows.map(title)]));

test("kolejność i godzina to ostatnia wiadomość człowieka; praca agenta niczego nie przesuwa", () => {
  const a = said("a", at(0, 9)), b = said("b", at(0, 12)), was = days([a, b])[0]!;
  assert.deepEqual([was.rows.map(title), was.rows.map((r) => r.time)], [["b", "a"], ["4h", "7h"]]);
  const busy = days([{ ...a, state: "working", at: new Date(T).toISOString() }, b])[0]!;
  assert.deepEqual([busy.rows.map(title), busy.rows.map((r) => r.time)], [["b", "a"], ["4h", "7h"]]);
  assert.deepEqual(show(days([{ ...a, wrote: new Date(T).toISOString() }, b])), { Today: ["a", "b"] });
  // „Any activity”: liczy się ruch agenta, także w godzinie i w podziale na dni.
  const old = said("old", at(1, 9), "done", at(0, 15)), any = days([old, b], { newest: "moved" })[0]!;
  assert.deepEqual([any.rows.map(title), any.rows.map((r) => r.time)], [["old", "b"], ["1h", "4h"]]);
});

test("podpowiedź czasu mówi o tym samym czasie, który widać: czekanie, wiadomość człowieka, ruch agenta albo początek", () => {
  const abouts = (s: Session[], set: Partial<Settings> = {}, w: Work[] = []) => Object.fromEntries(days(s, { back: 30, ...fold({ yesterday: false, earlier: false }), ...set }, w).flatMap((g) => g.rows.map((r) => [title(r), r.about])));
  const s = [said("a", at(0, 14, 20), "working", at(0, 15)), said("asks", at(3, 9), "needs", at(0, 14, 55)), said("old", at(1, 16, 40)), said("new", at(0, 14, 20), "done", at(0, 15), { unwritten: "started" }), said("unknown", at(0, 15), "done", at(0, 15), { unwritten: "moved" })];
  assert.deepEqual(abouts(s), { a: "You last wrote at 14:20", asks: "Waiting since 14:55", old: "You last wrote on 24 Dec, 16:40", new: "Started at 14:20", unknown: "Last activity at 15:00" });
  assert.deepEqual(abouts([{ ...s[1]!, at: new Date(at(2, 9)).toISOString() }]), { asks: "Waiting since 23 Dec, 09:00" });
  // „Newest” na górze: czekający stoi w czasie wiadomości człowieka, więc i zdanie jest o niej.
  assert.equal(abouts(s, { first: "newest" }).asks, "You last wrote on 22 Dec, 09:00");
  assert.deepEqual(abouts(s, { newest: "moved" }), { a: "Last activity at 15:00", asks: "Waiting since 14:55", old: "Last activity on 24 Dec, 16:40", new: "Last activity at 15:00", unknown: "Last activity at 15:00" });
  assert.equal(abouts([], {}, [work("working", 0, { title: "w", wrote: new Date(at(0, 11)).toISOString(), at: new Date(T).toISOString(), unwritten: "started" })]).w, "Started at 11:00");
  // Zwinięty folder pokazuje czas swojego najnowszego wiersza.
  const shut = order([said("x", at(1, 9))], [], { ...SET, by: "folder" }, none(), QUIET_AFTER_MS, T).find((g) => !g.owl)!;
  assert.deepEqual([shut.open, shut.time, shut.about], [false, "1d", "You last wrote on 24 Dec, 09:00"]);
});

test("ten sam czas: zawsze ta sama kolejność, niezależnie od tego, jak przyszły", () => {
  const s = ["c", "a", "b"].map((x) => said(x, at(0, 9)));
  assert.deepEqual(show(days(s)), { Today: ["a", "b", "c"] });
  assert.deepEqual(show(days([...s].reverse())), { Today: ["a", "b", "c"] });
});

test("„Needs you” stoi na samej górze, rozwinięte, a po odpowiedzi wiersz wraca na swoje miejsce", () => {
  const s = [said("new", at(0, 15)), said("asks", at(3, 9), "needs", at(0, 16)), said("asks too", at(0, 10), "needs"), said("mid", at(0, 12))];
  const g = days(s, fold({ earlier: true }));
  assert.deepEqual(show(g), { "Needs you": ["asks", "asks too"], Today: ["new", "mid"] });
  assert.equal(g[0]!.rows[0]!.time, "5m", "od kiedy czeka, nie kiedy człowiek ostatnio pisał");
  assert.deepEqual([g[0]!.open, g[0]!.must], [true, true]);
  const back = days(s.map((x) => ({ ...x, state: "done" as const, ask: null })), fold({ earlier: false }));
  assert.deepEqual(show(back), { Today: ["new", "mid", "asks too"], Earlier: ["asks"] });
});

test("„Newest”: czekający stoi na swoim miejscu w czasie i widać go nawet w zwiniętej sekcji", () => {
  const s = [said("new", at(0, 15)), said("asks", at(0, 10), "needs"), said("last", at(0, 9)), said("old asks", at(1, 9), "needs"), said("old", at(1, 8))];
  const g = days(s, { first: "newest" });
  assert.deepEqual(show(g), { Today: ["new", "asks", "last"], Yesterday: ["old asks"] });
  assert.deepEqual([g[1]!.open, g[1]!.hidden], [false, 1]);
});

test("„Today” rozwinięte, „Yesterday” i „Earlier” zwinięte; starsze dni to jedna sekcja z dniem zamiast godziny", () => {
  const s = [said("t", at(0, 0, 1)), said("y", at(1, 23, 59)), said("w", at(2, 12)), said("s", at(6, 8)), said("old", at(7, 23))];
  const g = days(s, { back: 30 });
  assert.deepEqual(g.map((x) => [x.name, x.open, x.hidden, x.working]), [["Today", true, 0, 0], ["Yesterday", false, 1, 0], ["Earlier", false, 3, 0]]);
  const open = days(s, { back: 30, ...fold({ yesterday: false, earlier: false }) });
  assert.deepEqual(open.map((x) => x.rows.map((r) => r.time)), [["16h"], ["23:59"], ["Wed", "Sat", "18 Dec"]]);
});

test("zwinięta sekcja mówi, ile jest w środku i ile z tego pracuje", () => {
  const w = (id: string, state: Work["state"]) => work(state, 0, { id, title: id, wrote: new Date(at(1, 9)).toISOString(), at: new Date(T).toISOString() });
  const g = days([said("t", at(0, 9)), said("a", at(1, 10), "working"), said("b", at(1, 11))], {}, [w("w1", "working"), w("w2", "done")]);
  assert.deepEqual([g[1]!.name, g[1]!.hidden, g[1]!.working, g[1]!.rows.length], ["Yesterday", 4, 2, 0]);
});

test("rano, gdy dziś nic nie ma, rozwinięta jest najnowsza sekcja; wybór człowieka i tak wygrywa", () => {
  const s = [said("a", at(1, 10)), said("b", at(4, 11))], open = (set = {}, x = s) => days(x, set).map((g) => [g.name, g.open]);
  assert.deepEqual(open(), [["Yesterday", true], ["Earlier", false]]);
  assert.deepEqual(open(fold({ yesterday: true })), [["Yesterday", false], ["Earlier", false]]);
  assert.deepEqual(open(fold({ earlier: false })), [["Yesterday", true], ["Earlier", true]]);
  assert.deepEqual(open({}, [s[1]!]), [["Earlier", true]]);
  // Pierwsza dzisiejsza rozmowa znów zwija wczoraj, a dziś, które ktoś tylko czeka, też jest „dziś”.
  assert.deepEqual(open({}, [...s, said("now", at(0, 8))]), [["Today", true], ["Yesterday", false], ["Earlier", false]]);
  assert.deepEqual(open({}, [...s, said("ask", at(0, 8), "needs")]), [["Needs you", true], ["Yesterday", false], ["Earlier", false]]);
  assert.deepEqual(open(fold({ today: true }), [...s, said("now", at(0, 8))]), [["Today", false], ["Yesterday", false], ["Earlier", false]]);
});

test("o północy wszystko schodzi o dzień niżej, a przestawienie zegara nie gubi dnia", () => {
  const s = [said("late", at(0, 23, 50)), said("noon", at(0, 12))];
  assert.deepEqual(days(s, {}, [], at(0, 23, 59)).map((g) => g.name), ["Today"]);
  const after = days(s, {}, [], at(-1, 0, 1));
  assert.deepEqual([after.map((g) => g.name), after[0]!.rows.map((r) => r.time)], [["Yesterday"], ["23:50", "12:00"]]);
  // 25 października 2026 doba ma w Polsce 25 godzin; „wczoraj” to dalej poprzedni dzień kalendarza.
  const now = new Date(2026, 9, 26, 0, 30).getTime();
  assert.deepEqual(days([said("dst", new Date(2026, 9, 25, 0, 10).getTime())], {}, [], now).map((g) => g.name), ["Yesterday"]);
});

test("„How far back?” liczy dni kalendarza i ten sam czas co kolejność; kto czeka, zostaje", () => {
  const s = [said("t", at(0, 0, 1)), said("y", at(1, 23, 59)), said("d6", at(6, 0, 1)), said("d7", at(7, 23, 59), "done", T), said("ask", at(20, 9), "needs")];
  const all = (back: Settings["back"]) => Object.values(show(days(s, { back, ...fold({ yesterday: false, earlier: false }) }))).flat();
  assert.deepEqual(all(1), ["ask", "t"]);
  assert.deepEqual(all(7), ["ask", "t", "y", "d6"]);
  assert.deepEqual(all(30), ["ask", "t", "y", "d6", "d7"]);
});

test("„Which agents?” i rozmowy superagenta na tej samej osi; praca z laptopa stoi, gdzie ją przysłano, także po zakończeniu", () => {
  const w = work("working", 0, { id: "w", title: "w", wrote: new Date(at(0, 11)).toISOString(), at: new Date(at(0, 11)).toISOString() });
  const s = [said("claude", at(0, 12)), said("codex", at(0, 10), "done", at(0, 10), { client: "codex" }), said("owl", at(0, 11, 30), "done", T, { superagent: true, project: null })];
  assert.deepEqual(show(days(s, {}, [w])), { Today: ["claude", "owl", "w", "codex"] });
  assert.deepEqual(show(days(s, {}, [{ ...w, state: "done", at: new Date(T).toISOString() }])), { Today: ["claude", "owl", "w", "codex"] });
  assert.deepEqual(show(days(s, { agents: "codex" }, [w])), { Today: ["codex"] });
  assert.deepEqual(show(days(s, { agents: "claude" }, [w])), { Today: ["claude", "owl", "w"] });
});

test("kto czeka na człowieka, zostaje na liście, choć wybrano drugiego agenta: w każdym układzie i przy każdej kolejności", () => {
  const s = [said("claude", at(0, 12)), said("claude asks", at(20, 9), "needs"), said("codex", at(0, 10), "done", at(0, 10), { client: "codex" }), said("codex asks", at(20, 8), "needs", at(20, 8), { client: "codex" })];
  assert.deepEqual(show(days(s, { agents: "codex" })), { "Needs you": ["claude asks", "codex asks"], Today: ["codex"] });
  assert.deepEqual(show(days(s, { agents: "claude", back: 1 })), { "Needs you": ["claude asks", "codex asks"], Today: ["claude"] });
  assert.deepEqual(show(days(s, { agents: "codex", first: "newest" })), { Today: ["codex"], Earlier: ["claude asks", "codex asks"] });
  const names = order(s, [], { ...SET, by: "folder", agents: "codex" }, none(), null, T).flatMap((g) => g.rows.map(title)).sort();
  assert.deepEqual(names, ["claude asks", "codex", "codex asks"]);
});

test("sowa pokazuje wszystkie rozmowy superagenta, a szukanie sięga do zwiniętych i starszych", () => {
  const s = [said("owl old", at(25, 9), "done", at(25, 9), { superagent: true }), said("owl", at(1, 9), "done", at(1, 9), { superagent: true }), said("a", at(20, 9)), said("b", at(1, 9))];
  assert.deepEqual(talks(s, { ...SET, by: "folder", agents: "codex" }, T).map((r) => [title(r), r.time]), [["owl", "09:00"], ["owl old", "30 Nov"]]);
  assert.deepEqual(pick(["c:a", "c:gone", "c:b"], s, [], SET, T).map((r) => [title(r), r.time]), [["a", "20d"], ["b", "1d"]]);
  assert.deepEqual([0, 59_999, 60_000, HOUR, 24 * HOUR].map(age), ["now", "now", "1m", "1h", "1d"]);
});

// ── Ludzie (punkty 32 i 40)

const man = (who: string, more: Partial<Person> = {}): Person => ({ ...sample("people").quiet, who, name: who, device: "Mac", ...more });
const last = (state: string, when: string, more = {}) => ({ met: true, last: { ...sample("people").asked.last, state, at: when, ...more } });
const need = (...times: string[]) => ({ met: true, needs: times.map((at, i) => ({ id: `${i}`, kind: "question" as const, text: "?", at })) });

test("ludzie: czeka na Ciebie, nowa odpowiedź, niedostarczone, w toku, Twój Mac, dostępni z historią, dostępni, niedostępni", () => {
  const people = [man("away", { online: false }), man("zoe"), man("amy"), man("met", { met: true }), man("mine", { mine: true }), man("shown", last("shown", "2026-12-25T10:00:00Z")), man("sending", { online: false, ...last("sending", "2026-12-25T12:00:00Z") }),
    man("sent", last("sent", "2026-12-25T11:00:00Z")), man("lost", { online: false, ...last("lost", "2026-12-22T10:00:00Z") }), man("new", last("new", "2026-12-24T10:00:00Z")), man("asks", need("2026-12-25T12:00:00Z")), man("asks first", { online: false, ...need("2026-12-25T09:00:00Z", "2026-12-25T13:00:00Z") })];
  assert.deepEqual(crowd(people, false).shown.map((p) => p.who), ["asks first", "asks", "new", "lost", "sending", "sent", "shown", "mine", "met", "amy", "zoe", "away"]);
  assert.deepEqual(crowd([man("done", last("done", "2026-12-25T10:00:00Z")), man("b")], false).shown.map((p) => p.who), ["done", "b"]);
});

test("„Others”: niedostępni bez spraw, od trzech w górę; dostępni, własny Mac i sprawy w toku nigdy tam nie idą", () => {
  const away = (n: number) => Array.from({ length: n }, (_, i) => man(`away${i}`, { online: false, met: i % 2 === 0, ...(i === 1 ? last("done", "2026-12-25T10:00:00Z") : {}) }));
  const here = [...Array.from({ length: 30 }, (_, i) => man(`on${i}`)), man("mac", { mine: true, online: false }), man("old", { online: false, ...last("sending", "2026-12-20T10:00:00Z") }), man("ask", { online: false, ...need("2026-12-20T10:00:00Z") })];
  assert.deepEqual([crowd([...here, ...away(2)], false).shown.length, crowd([...here, ...away(2)], false).hidden], [35, 0]);
  const three = crowd([...here, ...away(3)], false);
  assert.deepEqual([three.shown.length, three.hidden], [33, 3]);
  assert.ok(three.shown.every((p) => !p.who.startsWith("away")));
  assert.deepEqual([crowd([...here, ...away(3)], true).shown.length, crowd([...here, ...away(3)], true).hidden], [36, 3]);
});

test("osoby po początku imienia, nazwiska i komputera, bez znaków diakrytycznych; trafienia pogrubione tak, jak szuka usługa", () => {
  const people = [man("p1", { name: "Łucja Wiśniewska", device: "MacBook Air" }), man("p2", { name: "Ann Miller", device: "studio" })], who = (q: string) => named(people, q).map((p) => p.who);
  assert.deepEqual([who("lucja"), who("WISN"), who("mil"), who("ann stu"), who("iller"), who("  "), who("ann tom")], [["p1"], ["p1"], ["p2"], ["p2"], [], [], []]);
  const hit = (text: string, q: string) => marks(text, q).filter((m) => m.hit).map((m) => m.text);
  assert.deepEqual([hit("Popraw fakturze numer", "faktury"), hit("Stara umów kopia", "umowa"), hit("Żółć i <b>żółw</b>", "zolc"), hit("no", "nothing")], [["fakturze"], ["umów"], ["Żółć"], []]);
  assert.equal(marks("a  b,c", "b").map((m) => m.text).join(""), "a  b,c");
});

// ── Foldery

test("superagent pierwszy, reszta od najnowszego ruchu, w folderze tak samo", () => {
  const f = list([talk("a", "done", 50 * MIN), talk("b", "done", 9 * MIN), talk("a", "done", 5 * MIN), owl("done", 3 * HOUR)], [work("working", 20 * MIN)]);
  assert.deepEqual(names(f), ["Superagent", "a", "b", "MacBook Pro"]);
  assert.deepEqual(find(f, "a").rows.map((r) => r.at), [NOW - 5 * MIN, NOW - 50 * MIN]);
  assert.deepEqual(names(list([])), ["Superagent"]);
  assert.equal(list([])[0]!.open, true);
});

test("foldery o tej samej nazwie i różnych ścieżkach są osobne, a praca bez nazwy laptopa ma swój", () => {
  const f = list([talk("site", "done", MIN), talk("site", "done", 2 * MIN, { folder: "~/old/site" }), talk("x", "done", 3 * MIN, { project: null, folder: "~/notes/plan" })], [work("working", 4 * MIN, { from: null })]);
  assert.deepEqual(names(f), ["Superagent", "site", "site", "plan", "Laptop"]);
});

test("cichy folder zwija się sam, a taki, w którym coś się dzieje, nie", () => {
  const open = (s: Session[], w: Work[] = []) => list(s, w)[1]!.open;
  assert.equal(open([talk("a", "over", 5 * HOUR)]), false);
  assert.equal(open([talk("a", "idle", 5 * HOUR)]), false);
  assert.equal(open([talk("a", "over", 3 * HOUR)]), true);
  for (const state of ["needs", "failed", "working"] as const) assert.equal(open([talk("a", state, 90 * HOUR)]), true, state);
  assert.equal(open([], [work("needs", 90 * HOUR)]), true);
  assert.equal(open([], [work("working", 90 * HOUR, { held: "ready" })]), true);
  assert.equal(open([], [work("failed", 5 * HOUR)]), false); // skończona praca to historia, choć się nie udała
});

test("folder z czekającym pytaniem jest zawsze otwarty, a czekający wiersz nigdy się nie chowa", () => {
  const s = [owl("over", MIN), owl("over", 2 * MIN), owl("over", 3 * MIN), owl("needs", 90 * HOUR), owl("needs", 95 * HOUR)];
  const c = none();
  const before = list(s, [], c)[0]!;
  c.pick.set(before.key, { open: false, sign: before.sign });
  const f = list(s, [], c)[0]!;
  assert.deepEqual([f.open, f.must, f.rows.length, f.hidden], [true, true, 5, 0]);
  assert.equal(f.rows.filter((r) => r.session!.state === "needs").length, 2);
});

test("wybór człowieka trzyma się mimo pracy agenta i znika, gdy wydarzy się coś nowego", () => {
  const a = talk("a", "working", 0), b = talk("a", "over", 2 * HOUR), c = none();
  const first = find(list([a, b], [], c), "a");
  c.pick.set(first.key, { open: false, sign: first.sign });
  const shut = (s: Session[]) => !find(list(s, [], c, QUIET_AFTER_MS, NOW + MIN), "a").open;
  assert.equal(shut([{ ...a, at: ago(-30_000), line: "Editing files" }, b]), true);
  assert.equal(shut([{ ...a, state: "done", at: ago(-30_000) }, b]), false);
  assert.equal(shut([a, b, talk("a", "working", 0)]), false);
  // To samo w drugą stronę: otwarty ręcznie cichy folder zostaje otwarty.
  const old = talk("b", "over", 50 * HOUR), q = find(list([old], [], c), "b");
  c.pick.set(q.key, { open: true, sign: q.sign });
  assert.equal(find(list([old], [], c, QUIET_AFTER_MS, NOW + HOUR), "b").open, true);
});

test("dwaj pracujący naraz agenci nie zamieniają się miejscami co odświeżenie", () => {
  const a = talk("a", "working", 0), b = talk("b", "working", 0);
  const at = (x: number, y: number) => names(list([{ ...a, at: ago(x) }, { ...b, at: ago(y) }]));
  assert.deepEqual(at(1000, 9000), at(9000, 1000));
  assert.deepEqual(at(1000, 3 * MIN), ["Superagent", "a", "b"]);
  assert.deepEqual(at(3 * MIN, 1000), ["Superagent", "b", "a"]);
});

test("samo mijanie czasu nie zamienia miejscami tych, którzy czekają, ani tego, kto pracuje w ciszy", () => {
  const s = [talk("a", "needs", 40_000), talk("b", "needs", 55_000), talk("a", "needs", 58_000), talk("b", "failed", 20_000), talk("c", "working", 70_000)];
  const at = (later: number) => { const f = list(s, [], none(), QUIET_AFTER_MS, NOW + later); return [names(f), f.map((x) => x.rows.map((r) => r.id))]; };
  for (let later = 0; later <= 5 * MIN; later += 1000) assert.deepEqual(at(later), at(0), `po ${later / 1000} s`);
});

test("starsze rozmowy są pod „Show more”, w cichym folderze widać pięć najnowszych, u superagenta trzy", () => {
  const old = Array.from({ length: 9 }, (_, i) => talk("a", "over", (10 + i) * HOUR));
  const busy = find(list([talk("a", "done", MIN), talk("a", "idle", 90 * HOUR), ...old]), "a");
  assert.deepEqual([busy.rows.length, busy.hidden], [2, 9]);
  const c = none(), shut = find(list(old, [], c), "a");
  assert.deepEqual([shut.open, shut.rows.length, shut.hidden], [false, 0, 0]);
  c.pick.set(shut.key, { open: true, sign: shut.sign });
  assert.deepEqual([find(list(old, [], c), "a").rows.length, find(list(old, [], c), "a").hidden], [5, 4]);
  c.all.add(shut.key);
  assert.deepEqual([find(list(old, [], c), "a").rows.length, find(list(old, [], c), "a").hidden], [9, 0]);
  const talks = list(Array.from({ length: 5 }, (_, i) => owl("over", i * MIN)))[0]!;
  assert.deepEqual([talks.rows.length, talks.hidden], [3, 2]);
});

test("„Quiet after: Never”: nic samo się nie zwija, a stare rozmowy nadal nie zasypują listy", () => {
  const f = find(list(Array.from({ length: 40 }, (_, i) => talk("a", "over", (10 + i) * HOUR)), [], none(), null), "a");
  assert.deepEqual([f.open, f.rows.length, f.hidden], [true, 5, 35]);
});

test("foldery idą za ostatnią wiadomością człowieka, a czekający wchodzą na przód tylko przy „Needs you”", () => {
  const s = [talk("a", "done", HOUR), talk("b", "working", 2 * HOUR, { at: ago(0) }), talk("c", "needs", 3 * HOUR), talk("c", "done", 150 * MIN)];
  const by = (more: Partial<Settings>) => list(s, [], none(), QUIET_AFTER_MS, NOW, { ...SET, by: "folder", ...more });
  assert.deepEqual(names(by({})), ["Superagent", "c", "a", "b"]);
  assert.deepEqual(find(by({}), "c").rows.map((r) => r.session!.state), ["needs", "done"]);
  assert.deepEqual(names(by({ first: "newest" })), ["Superagent", "a", "b", "c"]);
  assert.deepEqual(find(by({ first: "newest" }), "c").rows.map((r) => r.session!.state), ["done", "needs"]);
  assert.deepEqual(find(by({}), "b").rows[0]!.time, "2h");
});
