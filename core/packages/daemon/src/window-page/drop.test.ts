/** Plik upuszczony na osobę (ROZSTRZYGNIECIA 49) w niewidocznym Chrome: prawdziwe zdarzenia przeciągania z plikami z dysku, podstawiona usługa. */
import { after, before, beforeEach, test as nodeTest } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromePath, FLAWS, Page, person, sample, Service, sleep, talk, until, win } from "./testing/stage";

let page: Page, on: Service | undefined, dir = "";
const test = (name: string, run: () => Promise<void>) => nodeTest(name, { skip: chromePath ? false : "bez Chrome" }, run);
before(async () => {
  dir = mkdtempSync(join(tmpdir(), "okno-upusc-")); mkdirSync(join(dir, "Photos"));
  for (const [name, text] of [["plan.pdf", "PLAN"], ["b.txt", "BB"], ["c.txt", "CCC"], ["empty.txt", ""], [".env", "KEY"]] as const) writeFileSync(join(dir, name), text);
  if (chromePath) page = await Page.open();
});
after(async () => { on?.stop(); await page?.close(); rmSync(dir, { recursive: true, force: true }); });
beforeEach(async () => { on?.stop(); on = undefined; if (page) { page.trouble = []; await page.size(760, 1000); await page.at(1, 1); } });

const ann = (more: any = {}) => person("quiet", { who: "ann", name: "Ann Miller", met: true, ...more }), ben = (more: any = {}) => person("quiet", { who: "ben", name: "Ben Hall", met: true, ...more });
async function open(people: any[] = [ann(), ben()], more: any = {}): Promise<Service> {
  on = await new Service(win([talk("working")], [], people, more)).start();
  await page.go(on.url);
  return on;
}
type Spot = { x: number; y: number };
const paths = (names: string[]) => names.map((n) => join(dir, n));
const spot = (q: string) => page.eval<Spot>(`(() => { const r = (${q}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
const MAN = (name: string) => `[...document.querySelectorAll(".man")].find((m) => m.querySelector(".nm").innerText.trim() === ${JSON.stringify(name)})`;
/** Na nowym elemencie przeglądarka zgłasza najpierw wejście, a niesienie dopiero przy następnym ruchu. Zdanie pod imieniem to też nowy element. */
async function over(at: Spot, names: string[]): Promise<void> { for (let i = 0; i < 3; i++) await page.drag("dragOver", at, paths(names)); }
async function carry(at: Spot, names = ["plan.pdf"]): Promise<void> { await page.drag("dragEnter", { x: 300, y: 70 }, paths(names)); await over({ x: 300, y: 70 }, names); await over(at, names); }
async function drop(name: string, names = ["plan.pdf"]): Promise<void> { const at = await spot(MAN(name)); await carry(at, names); await page.drag("drop", at, paths(names)); }
/** Wyjście poza okno albo Escape. Sterowanie przeglądarką nie umie go wywołać, więc zdarzenie jest złożone tak, jak wysyła je przeglądarka: na ostatni element pod plikiem. */
const leave = (at: Spot) => page.eval(`document.elementFromPoint(${at.x}, ${at.y}).dispatchEvent(new DragEvent("dragleave", { bubbles: true }))`);
const lit = () => page.eval<string[]>(`[...document.querySelectorAll(".man.over")].map((m) => m.innerText.replace(/\\s+/g, " ").trim())`);
const line = (name: string) => page.eval<string>(`${MAN(name)}?.innerText.replace(/\\s+/g, " ").trim() ?? ""`);
const says = (name: string, text: string) => until(async () => (await line(name)).includes(text), `„${text}” przy ${name}`, 8000).catch(async (e) => { throw new Error(`${e.message}, a jest: ${await line(name)}`); });
/** Pliki, które doszły do usługi: osoba, nazwa, treść. */
const files = (s: Service) => s.posts.filter((p) => p.route.includes("/window/file")).map((p) => { const q = new URLSearchParams(p.route.split("?")[1]); return `${q.get("who")} ${q.get("name")} ${p.body}`; });
const stops = (s: Service) => s.did("POST /api/window/people").filter((b) => b.do === "stop");
const hold = () => { let go!: (r: any) => void; const wait = new Promise<any>((r) => { go = r; }); return { wait, go }; };
const OK = { status: 200, reply: { ok: true } }, NO = { status: 502, reply: { ok: false, error: "no-answer" } }, SECRET = { status: 409, reply: { ok: false, error: "not-sent", note: "keys and passwords are never sent" } };
/** Każdy plik czeka na swoją odpowiedź. */
function held(s: Service): Record<string, ReturnType<typeof hold>> {
  const all: Record<string, ReturnType<typeof hold>> = {};
  s.reply = (p) => { const name = p.route.includes("/window/file") && new URLSearchParams(p.route.split("?")[1]).get("name"); return name ? (all[name] ??= hold()).wait : undefined; };
  return new Proxy(all, { get: (t, k: string) => (t[k] ??= hold()) });
}
const sent = (name: string) => ({ ...sample("people").accept.last, state: "sent", text: name, why: null });
const list = (s: Service, people: any[]) => { s.data = { ...s.data, people: { ...s.data.people, list: people } }; };
const quiet = () => sleep(650);

test("plik nad osobą podświetla ten jeden wiersz i nic się przy tym nie rusza, a upuszczenie wysyła od razu do niej", async () => {
  const s = await open([person("asks"), ann(), ben(), person("lost")]), all = held(s);
  const places = () => page.eval(`[...document.querySelectorAll(".man, .ppl > .hd")].map((m) => { const r = m.getBoundingClientRect(); return [r.y, r.height]; })`);
  // W panelu przy wcięciu i w zwykłym oknie wiersze mają inną wysokość.
  for (const shell of ["notch", ""]) {
    await page.eval(`document.documentElement.dataset.shell = "${shell}"; ${shell ? "" : "delete document.documentElement.dataset.shell"}`); const was = await places();
    for (const name of ["Tom", "Ann", "Ben", "Kate", "Ann"]) {
      await carry(await spot(MAN(name)));
      const now = await lit(); assert.equal(now.length, 1, name); assert.ok(now[0]!.startsWith(name) && now[0]!.includes(`Drop to send to ${name}`), now[0]);
      assert.deepEqual(await places(), was, `${name} ${shell}: wiersze stoją`);
    }
  }
  assert.deepEqual(await page.eval(FLAWS), []); assert.deepEqual(files(s), []);
  await page.drag("drop", await spot(MAN("Ann")), paths(["plan.pdf"]));
  await says("Ann", "Sending plan.pdf… Stop"); assert.deepEqual(await lit(), []); await until(() => files(s).length === 1, "plik"); assert.deepEqual(files(s), ["ann plan.pdf PLAN"]);
  // Stan przychodzi co chwilę, a „Sending…” stoi, dopóki lista nie powie, co z plikiem; starego zdania nie widać ani przez chwilę.
  await page.eval(`(window.seen = [], new MutationObserver(() => window.seen.push(${MAN("Ann")}.innerText.replace(/\\s+/g, " "))).observe(document.getElementById("app"), { subtree: true, childList: true, characterData: true }))`);
  list(s, [person("asks"), ann({ met: false }), ben(), person("lost")]); await sleep(500); await says("Ann", "Sending plan.pdf…");
  s.lag = 200; list(s, [person("asks"), ann({ last: sent("plan.pdf") }), ben(), person("lost")]); s.data.people.list[1].last.state = "sent"; all["plan.pdf"]!.go(OK); await says("Ann", "Sent plan.pdf");
  assert.deepEqual((await page.eval<string[]>("window.seen")).filter((x) => !/Sending plan\.pdf|Sent plan\.pdf/.test(x)), []);
  await until(async () => !(await line("Ann")).includes("Stop"), "koniec wysyłania");
  await until(() => page.eval(`!parseFloat(document.querySelector(".lin").style.marginTop || 0)`), "bez pustego miejsca nad ludźmi", 6000); assert.deepEqual(page.trouble, []);
});

test("obok osoby upuszczenie nic nie robi, tekst i link nic nie robią, a wyjście i Escape zdejmują podświetlenie", async () => {
  const s = await open(), away = { x: 300, y: 70 }, at = await spot(MAN("Ann"));
  await page.eval(`(window.effects = [], document.addEventListener("dragover", (e) => window.effects.push(e.dataTransfer.dropEffect)))`);
  const effect = () => page.eval("window.effects.at(-1)");
  await carry(at); assert.equal(await effect(), "copy");
  await over(away, ["plan.pdf"]); assert.equal(await effect(), "none"); assert.deepEqual(await lit(), []);
  await page.drag("drop", away, paths(["plan.pdf"])); await sleep(150); await leave(away);
  assert.equal(await page.eval(`document.body.hasAttribute("data-drag")`), false);
  // Wyjście poza okno i Escape przychodzą jako to samo zdarzenie.
  await carry(at); assert.equal((await lit()).length, 1); await leave(at); assert.deepEqual(await lit(), []);
  for (const items of [[{ mimeType: "text/plain", data: "hello" }], [{ mimeType: "text/uri-list", data: "https://example.com/" }]]) {
    await page.drag("dragEnter", at, [], items); for (let i = 0; i < 3; i++) await page.drag("dragOver", at, [], items);
    assert.deepEqual(await lit(), []); assert.equal(await effect(), "none"); await page.drag("drop", at, [], items); await leave(at);
  }
  await sleep(200); assert.deepEqual(files(s), []); assert.equal(await page.eval("location.pathname"), "/window"); assert.deepEqual(page.trouble, []);
});

test("kilka plików idzie po kolei; następny do tej samej osoby czeka, do innej idzie równolegle, a pusty jest plikiem jak inne", async () => {
  const s = await open(), all = held(s);
  await drop("Ann", ["plan.pdf", "b.txt"]); await says("Ann", "Sending plan.pdf and 1 more…");
  await drop("Ann", ["empty.txt"]); await says("Ann", "Sending plan.pdf and 2 more…");
  await drop("Ben", ["c.txt"]); await says("Ben", "Sending c.txt…"); await until(() => files(s).length === 2, "oba w drodze");
  assert.deepEqual(files(s), ["ann plan.pdf PLAN", "ben c.txt CCC"]);
  all["plan.pdf"]!.go(OK); await says("Ann", "Sending b.txt and 1 more…"); await until(() => files(s).length === 3, "trzeci");
  all["b.txt"]!.go(OK); await says("Ann", "Sending empty.txt…"); all["empty.txt"]!.go(OK); all["c.txt"]!.go(OK);
  await until(async () => !(await page.text(".ppl")).includes("Sending"), "wszystko poszło");
  assert.deepEqual(files(s), ["ann plan.pdf PLAN", "ben c.txt CCC", "ann b.txt BB", "ann empty.txt "]); assert.deepEqual(stops(s), []);
});

test("„Stop” zatrzymuje bieżący plik i resztę tej kolejki, a inna osoba dostaje swoje; przyjęty już plik ma swoje zdanie", async () => {
  const s = await open(), all = held(s);
  await drop("Ann", ["plan.pdf", "b.txt", "c.txt"]); await drop("Ben", ["empty.txt"]); await quiet();
  await page.click("Stop", "Ann"); await says("Ann", "Stopping…"); await until(() => stops(s).length === 1, "stop"); assert.deepEqual(stops(s), [{ do: "stop", who: "ann" }]);
  // Upuszczony już po „Stop” należy do nowej kolejki.
  await drop("Ann", [".env"]); all["plan.pdf"]!.go(NO); await says("Ann", "Sending .env…"); all[".env"]!.go(OK);
  await until(async () => await line("Ann") === "Ann online", "cisza po cofnięciu"); await says("Ben", "Sending empty.txt…");
  assert.deepEqual(files(s), ["ann plan.pdf PLAN", "ben empty.txt ", "ann .env KEY"]);
  await quiet(); await page.click("Stop", "Ben"); all["empty.txt"]!.go(OK); await says("Ben", "Already sent.");
  assert.equal(await page.eval(`!!document.querySelector(".chat")`), false, "„Stop” nie otwiera rozmowy");
});

test("folder: nic nie idzie, także to, co obok niego, a jedno zdanie mówi, co zrobić", async () => {
  await page.size(760, 620); // ostatni wiersz stoi przy brzegu przewijanej listy
  const s = await open([person("asks"), person("asksTwice"), ann(), ben()]);
  await page.eval(`document.querySelector(".ls").scrollTop = 1e6`); await drop("Ben", ["plan.pdf", "Photos"]); await says("Ben", "Zip “Photos” first, then drop it again.");
  assert.equal(await page.eval(`(() => { const n = ${MAN("Ben")}.querySelector(".note").getBoundingClientRect(), l = document.querySelector(".ls").getBoundingClientRect(); return n.bottom <= l.bottom + 1 && n.top >= l.top; })()`), true, "zdanie widać");
  await sleep(200); assert.deepEqual(files(s), []);
});

test("błąd: te same zdania co po „File…”, zostają przy osobie; przy kilku plikach mówią, który nie poszedł, a reszta idzie", async () => {
  const s = await open(), all = held(s);
  await drop("Ann", [".env"]); all[".env"]!.go(SECRET); await until(async () => await line("Ann") === "Ann online Not sent: keys and passwords are never sent", "zdanie");
  s.reply = (p) => (p.route.includes("name=.env") ? SECRET : p.route.includes("name=b.txt") ? sample("fails").noRoom : p.route.includes("/window/file") ? OK : undefined);
  await drop("Ann", [".env", "plan.pdf", "b.txt"]); await until(() => files(s).length === 4, "wszystkie"); await says("Ann", "1 of 3 files is on its way .env wasn't sent: keys and passwords are never sent b.txt wasn't sent. There isn't enough free space on this computer.");
  assert.ok(!(await line("Ann")).includes("plan.pdf"));
  // Usługa zniknęła w trakcie.
  s.reply = () => undefined; const late = held(s); await drop("Ben"); s.silent = true; late["plan.pdf"]!.go(NO); await page.sees("modularOS isn't answering");
  await carry(await spot(MAN("Ben"))); assert.deepEqual(await lit(), [], "bez usługi nie ma dokąd wysłać");
});

test("usługa ruszyła od nowa w trakcie wysyłania: strona wraca i mówi, że plik nie poszedł", async () => {
  const s = await open(), all = held(s);
  await drop("Ann"); await says("Ann", "Sending"); s.forget(); await sleep(500); assert.ok(!s.asked.includes("GET /window/enter"), "nie w połowie pliku");
  all["plan.pdf"]!.go(SECRET); await until(() => s.asked.includes("GET /window/enter"), "nowa strona"); await says("Ann", "Not sent: keys and passwords are never sent");
});

test("komu wysłać się nie da, ten się nie podświetla: prośba o zgodę, milczący silnik, tylko do odczytu; niedostępny dostaje", async () => {
  const s = await open([person("computer"), ann({ online: false }), ben()]);
  await drop("studio-box"); assert.deepEqual(await lit(), []);
  await carry(await spot(MAN("Ann"))); assert.equal((await lit()).length, 1);
  s.data = { ...s.data, engine: { ok: false } }; await until(async () => !(await lit()).length, "silnik zamilkł pod niesionym plikiem");
  await page.drag("drop", await spot(MAN("Ann")), paths(["plan.pdf"])); await sleep(150); assert.deepEqual(files(s), []);
  s.data = { ...s.data, engine: { ok: true } }; await page.sees("isn't answering", false);
  await drop("Ann"); await until(() => files(s).length === 1, "do niedostępnej"); assert.deepEqual(files(s), ["ann plan.pdf PLAN"]);
  s.data = { ...s.data, in: "browser", can: { ...s.data.can, act: false } }; await page.sees("You can read here");
  await page.drag("dragEnter", { x: 300, y: 600 }, paths(["plan.pdf"])); await over({ x: 300, y: 600 }, ["plan.pdf"]); await page.drag("drop", { x: 300, y: 600 }, paths(["plan.pdf"])); await sleep(150);
  assert.equal(files(s).length, 1); assert.deepEqual(page.trouble, []);
});

test("zwinięte „People” rozwija się na czas niesienia i bez zapisu, „Others” po chwili nad nim; oba wracają, a wysyłany plik widać", async () => {
  const s = await open([ann(), ...["Kim", "Lee", "Max"].map((n) => person("away", { who: n.toLowerCase(), name: `${n} Ray` }))], { settings: { fold: { today: null, yesterday: null, earlier: null, people: true } } }), all = held(s);
  const shown = () => page.eval<string[]>(`[...document.querySelectorAll(".man .nm")].map((e) => e.innerText)`), others = `document.querySelector(".ls + .hd")`;
  assert.deepEqual(await shown(), []);
  await carry(await spot(`document.querySelector(".ppl .hd")`)); assert.deepEqual(await shown(), ["Ann"]);
  await carry(await spot(others)); await until(async () => (await shown()).length === 4, "„Others”");
  await leave(await spot(others)); await until(async () => !(await shown()).length, "zwinięte z powrotem");
  await carry(await spot(`document.querySelector(".ppl .hd")`)); await carry(await spot(others)); await until(async () => (await shown()).length === 4, "„Others”");
  const at = await spot(MAN("Lee")); await over(at, ["plan.pdf"]); await page.drag("drop", at, paths(["plan.pdf"]));
  await says("Lee", "Sending plan.pdf… Stop");
  assert.deepEqual((await shown()).sort(), ["Ann", "Kim", "Lee", "Max"], "dwoje pozostałych już się nie chowa"); await until(() => files(s).length === 1, "plik"); assert.deepEqual(files(s), ["lee plan.pdf PLAN"]);
  all["plan.pdf"]!.go(OK); await says("Lee", "plan.pdf is on its way"); await sleep(1500); await says("Lee", "plan.pdf is on its way");
  await until(async () => !(await shown()).length, "po chwili zwinięte jak przedtem"); assert.deepEqual(s.did("POST /api/window/settings"), []);
});

test("nowy stan w trakcie niesienia: wiersze zostają w swojej kolejności pod plikiem, a po upuszczeniu lista jest aktualna", async () => {
  const s = await open([ann(), ben()]), at = await spot(MAN("Ben")), names = () => page.eval<string[]>(`[...document.querySelectorAll(".man .nm")].map((e) => e.innerText)`);
  await carry(at); const n = s.asked.length;
  list(s, [person("asksTwice"), person("asks"), person("file"), ann(), ben({ last: sent("old.pdf") })]);
  await page.eval(`(window.seen = [], new MutationObserver(() => window.seen.push(document.querySelectorAll(".man.over").length)).observe(document.getElementById("app"), { subtree: true, childList: true, attributes: true }))`);
  await until(() => s.asked.length > n + 3, "kolejne stany"); assert.deepEqual(await names(), ["Ann", "Ben"]); assert.equal((await lit()).length, 1); assert.ok((await page.eval<number[]>("window.seen")).every((x) => x === 1), "bez migania");
  await page.drag("drop", at, paths(["plan.pdf"])); await until(() => files(s).length === 1, "plik"); assert.deepEqual(files(s), ["ben plan.pdf PLAN"]);
  await until(async () => (await names()).length === 5, "nowa lista");
});

test("otwarta rozmowa: upuszczony plik staje w polu, wysyła go „Send”, a następny w trakcie wysyłania czeka pod spodem", async () => {
  const s = await open(), all = held(s), mid = { x: 300, y: 300 }, into = async (names: string[]) => { await carry(mid, names); assert.equal(await page.eval(`!!document.querySelector(".say.over")`), true); await page.drag("drop", mid, paths(names)); };
  const box = () => page.eval<string | null>(`document.getElementById("words")?.value ?? null`);
  await page.click("Ann"); await page.sees("Nothing yet"); await page.type("later");
  await into(["Photos"]); await page.sees("Zip “Photos” first"); assert.equal(await box(), "later");
  await into(["plan.pdf"]); await page.sees("4 B"); assert.equal(await page.eval(`!!document.querySelector(".say.over")`), false); await into(["b.txt"]); await page.sees("and 1 more, 6 B"); await sleep(150); assert.deepEqual(files(s), []);
  await quiet(); await page.click("Send"); await page.sees("Sending…"); await into(["c.txt"]); await page.sees("and 1 more, sending…"); await page.sees("3 B"); await until(() => files(s).length === 1, "pierwszy"); assert.deepEqual(files(s), ["ann plan.pdf PLAN"]);
  all["plan.pdf"]!.go(OK); await until(() => files(s).length === 2, "drugi"); all["b.txt"]!.go(OK); await page.sees("b.txt", false); await sleep(150); assert.equal(files(s).length, 2, "trzeci czeka na „Send”"); assert.equal(await box(), null);
  await quiet(); await page.click("Send"); await until(() => files(s).length === 3, "trzeci"); all["c.txt"]!.go(OK); await until(async () => await box() === "later", "pole ze słowami"); assert.deepEqual(files(s).at(-1), "ann c.txt CCC");
  assert.deepEqual(page.trouble, []);
});

test("w wynikach szukania osoba też bierze plik", async () => {
  const s = await open(); held(s);
  await page.click("Find or ask"); await page.type("Ben"); await page.sees("Ask superagent"); await quiet(); await drop("Ben"); await says("Ben", "Sending plan.pdf…"); await until(() => files(s).length === 1, "plik"); assert.deepEqual(files(s), ["ben plan.pdf PLAN"]);
});

/** Osoby na liście, każda dostępna. */
const team = (...names: string[]) => names.map((n) => person("quiet", { who: n.toLowerCase(), name: `${n} Ray`, met: true }));
const done = (name: string) => ({ ...sent(name), state: "done" });
const notch = () => page.eval(`document.documentElement.dataset.shell = "notch"`);

test("plik zmieniony, zanim przyszła jego kolej: jedno zdanie, a następne idą dalej", async () => {
  // Skasowanego pliku Chrome tak nie poznaje (WebKit, w którym strona chodzi u ludzi, tak), więc tu tylko zmiana.
  const s = await open(), all = held(s), edited = join(dir, "edited.txt"), edit = () => writeFileSync(edited, "longer than before"); writeFileSync(edited, "E");
  await drop("Ann", ["plan.pdf", "edited.txt", "b.txt"]); await until(() => files(s).length === 1, "pierwszy"); edit(); all["plan.pdf"]!.go(OK); all["b.txt"]!.go(OK);
  await says("Ann", "2 of 3 files are on their way edited.txt wasn't sent. The file changed or moved. Drop it again."); assert.deepEqual(files(s), ["ann plan.pdf PLAN", "ann b.txt BB"]);
  // W rozmowie taki plik nie wraca do pola: nie ma już czego wysłać.
  writeFileSync(edited, "E"); s.posts = []; await quiet(); await page.click("Ann"); await page.sees("Nothing yet"); const mid = { x: 300, y: 300 }; await carry(mid, ["edited.txt"]); await page.drag("drop", mid, paths(["edited.txt"])); await page.sees("1 B");
  edit(); await quiet(); await page.click("Send"); await page.sees("The file changed or moved. Drop it again."); assert.equal(await page.eval(`!!document.querySelector(".file")`), false); assert.deepEqual(files(s), []);
});

test("„Stop” zwalnia kolejkę także wtedy, gdy odpowiedź o pliku nie przychodzi", async () => {
  const s = await open(); held(s);
  await drop("Ann", ["plan.pdf", "b.txt"]); await quiet(); await page.click("Stop", "Ann"); await says("Ann", "Stopping…"); await until(() => stops(s).length === 1, "stop");
  await until(async () => await line("Ann") === "Ann online", "koniec bez odpowiedzi", 8000);
  await drop("Ann", ["c.txt"]); await until(() => files(s).length === 2, "następny"); assert.deepEqual(files(s), ["ann plan.pdf PLAN", "ann c.txt CCC"]);
});

test("po wysłaniu widać, co się stało: „Sent” także, gdy lista ma to już za skończone, i ile poszło z kilku", async () => {
  const s = await open(), all = held(s);
  list(s, [ann({ last: done("old.pdf") }), ben()]); await sleep(400); assert.equal(await line("Ann"), "Ann online");
  await drop("Ann"); all["plan.pdf"]!.go(OK); await says("Ann", "plan.pdf is on its way"); assert.ok(!(await line("Ann")).includes("old.pdf"));
  list(s, [ann({ last: done("plan.pdf") }), ben()]); await until(async () => await line("Ann") === "Ann online Sent plan.pdf", "doszedł");
  await until(async () => await line("Ann") === "Ann online", "zdanie znika samo");
  for (const n of ["b.txt", "c.txt", "empty.txt"]) all[n]!.go(OK);
  await drop("Ben", ["b.txt", "c.txt", "empty.txt"]); await says("Ben", "3 files are on their way"); assert.deepEqual(page.trouble, []);
});

test("osoba, która ma pytanie: pod nim widać też, co z plikiem, a niedostarczony można wysłać jeszcze raz", async () => {
  const s = await open([person("asks"), ann()]), all = held(s), tom = (last: any) => list(s, [person("asks", { last }), ann()]);
  const ask = "Tom online Can you check the last five orders? Answer";
  await drop("Tom"); await says("Tom", "Sending plan.pdf… Stop"); tom(sent("plan.pdf")); all["plan.pdf"]!.go(OK);
  await until(async () => await line("Tom") === `${ask} Sent plan.pdf`, "wysłany");
  tom({ ...sample("people").lost.last, id: "aa11bb22cc33", kind: "file", mine: true, state: "lost", text: "plan.pdf", why: null, again: true });
  await until(async () => await line("Tom") === `${ask} Not delivered: plan.pdf Send again`, "niedostarczony");
  await quiet(); await page.click("Send again", "Tom"); await until(() => s.did("POST /api/window/people").some((b) => b.do === "again" && b.id === "aa11bb22cc33"), "jeszcze raz");
  // Moje dawne pytanie nie dokłada się do jej pytania.
  tom({ ...sample("people").asked.last }); await until(async () => await line("Tom") === ask, "samo pytanie");
});

test("przy brzegu ludzi lista jedzie sama, w dół i w górę, także bez „Others”", async () => {
  await page.size(620, 820); await open([person("asks"), person("asksTwice"), ...team("Ann", "Joe", "Kim", "Lee", "Max"), ben({ online: false })]); await notch(); await sleep(100);
  assert.equal(await page.eval(`!!document.querySelector(".ls + .hd")`), false);
  // Zdarzenia złożone: przy prawdziwych Chrome przewija też sam, a WebKit na Macu nie.
  const edge = (where: string) => page.eval<number[]>(`(async () => {
    const l = document.querySelector(".ls"), dt = new DataTransfer(), out = []; dt.items.add(new File(["x"], "x.txt"));
    for (let i = 0; i < 40; i++) { const r = l.getBoundingClientRect(), at = { clientX: 300, clientY: ${where} }; document.elementFromPoint(at.clientX, at.clientY).dispatchEvent(new DragEvent("dragover", { bubbles: true, cancelable: true, dataTransfer: dt, ...at })); out.push(l.scrollTop); await new Promise((r) => setTimeout(r, 25)); }
    return [out[3], out.at(-1), l.scrollHeight - l.clientHeight]; })()`);
  const down = await edge("r.bottom - 6"); assert.equal(down[0], 0, "dopiero po chwili"); assert.ok(down[2]! > 20); assert.ok(down[1]! >= down[2]! - 1, `na dole: ${down}`);
  assert.equal(await page.eval(`getComputedStyle(document.querySelector(".ls")).maskImage`), "none", "ostatni wiersz bez ściemnienia");
  assert.equal((await edge("(r.top + r.bottom) / 2"))[1], down[1], "w środku stoi"); assert.equal((await edge("r.top + 6"))[1], 0, "na górze");
});

test("po upuszczeniu lista nie skacze i nie robi dziury nad ludźmi", async () => {
  await page.size(620, 820);
  for (const online of [false, true]) {
    on?.stop(); const s = await open([...team("Ann", "Kim"), ben({ online, met: false })]), all = held(s); await notch(); await sleep(100);
    await drop("Ben"); await says("Ben", "Sending plan.pdf…");
    await page.eval(`(window.seen = [], (function look() { window.seen.push([Math.round(document.querySelector(".ppl > .hd").getBoundingClientRect().top), Math.round(document.querySelector(".lin").offsetTop - document.querySelector(".ls").offsetTop)]); requestAnimationFrame(look); })())`);
    list(s, [...team("Ann", "Kim"), ben({ online, last: { ...sent("plan.pdf"), state: "sending", why: online ? null : "Ben Hall isn't on the network" } })]); all["plan.pdf"]!.go(OK);
    await says("Ben", online ? "Sending plan.pdf…" : "Waiting to send plan.pdf"); await sleep(3200);
    const seen = await page.eval<number[][]>("window.seen"), tops = seen.map((x) => x[0]!);
    assert.deepEqual([...new Set(seen.map((x) => x[1]))].length, 1, `bez pustego miejsca: ${JSON.stringify(seen.filter((x, i) => !i || `${x}` !== `${seen[i - 1]}`))}`); assert.ok(Math.max(...tops) - Math.min(...tops) <= 2, `nagłówek stoi: ${[...new Set(tops)]}`);
    assert.equal(await page.eval(`document.querySelector(".man .nm").innerText`), "Ben");
  }
});

test("długa nazwa i kilka plików: skraca się nazwa, a „and 2 more…” widać", async () => {
  const long = `${"Quarterly report for the board meeting in Warsaw ".repeat(2)}final.pdf`; writeFileSync(join(dir, long), "L");
  const s = await open(); held(s); await drop("Ann", [long, "b.txt", "c.txt"]); await says("Ann", "and 2 more… Stop");
  assert.equal(await page.eval(`(() => { const m = ${MAN("Ann")}.getBoundingClientRect(), a = ${MAN("Ann")}.querySelector(".and"), r = a.getBoundingClientRect(); return a.scrollWidth <= a.clientWidth + 1 && r.width > 40 && r.right < m.right; })()`), true);
  assert.deepEqual(await page.eval(FLAWS), []);
});
