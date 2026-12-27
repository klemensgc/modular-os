/** „Customize full view” i szukanie w niewidocznym Chrome (WP-OKNO-2.md, punkty 2 i 3; ROZSTRZYGNIECIA 30, 31, 37–39). */
import { after, before, beforeEach, test as nodeTest } from "node:test";
import assert from "node:assert/strict";
import { chromePath, FLAWS, job, Page, person, sample, Service, sleep, talk, until, win } from "./testing/stage";

let page: Page, on: Service | undefined;
const test = (name: string, run: () => Promise<void>) => nodeTest(name, { skip: chromePath ? false : "bez Chrome" }, run);
before(async () => { if (chromePath) page = await Page.open(); });
after(async () => { on?.stop(); await page?.close(); });
beforeEach(async () => { on?.stop(); on = undefined; if (page) { page.trouble = []; await page.size(1000, 860); await page.at(1, 1); } });

/** 25 grudnia 2026, po południu; `day` = ile dni temu, południe zegarem tego komputera. */
const noon = (day: number) => new Date(2026, 11, 25 - day, 12).toISOString();
const S = (title: string, day: number, key = "done", more = {}) => talk(key, { id: `c:${title}`, session: title, title, wrote: noon(day), at: noon(day), ...more });
const SESSIONS = [S("Today one", 0), S("Today two", 0, "working"), S("Plan", 0, "superagent"), S("Old day", 1, "working"), S("Long ago", 3), S("Very old", 20)];
async function open(more: any = {}, sessions: any[] = SESSIONS): Promise<Service> {
  on = await new Service(win(sessions, [], [person("asks"), person("quiet")], { at: new Date(2026, 11, 25, 14).toISOString(), ...more })).start();
  await page.go(on.url);
  return on;
}
const quiet = () => sleep(650);
const rows = () => page.eval<string[]>(`[...document.querySelectorAll(".row .nm")].map((e) => e.innerText)`);
const saved = (s: Service, body: object) => until(() => s.did("POST /api/window/settings").some((b) => JSON.stringify(b) === JSON.stringify(body)), JSON.stringify(body));
/** Położenie każdego elementu listy i panelu. */
const PLACES = `JSON.stringify([...document.querySelectorAll("#app *")].map((e) => { const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; }))`;
/** Co świeci: klasa i napis każdego podświetlonego elementu. */
const LIT = `[...document.querySelectorAll("#app *")].filter((e) => getComputedStyle(e).boxShadow.includes("235, 103, 15")).map((e) => (e.className.split?.(" ")[0] || e.tagName.toLowerCase()) + ":" + e.innerText.split("\\n")[0])`;
async function point(text: string): Promise<{ x: number; y: number }> {
  const p = await page.eval(`(() => { const e = [...document.querySelectorAll(".qu h3, .cz .op")].find((x) => x.lastChild.data === ${JSON.stringify(text)}); e.scrollIntoView({ block: "nearest" }); const r = e.getBoundingClientRect(); return { x: r.x + 20, y: r.y + 8 }; })()`);
  await page.at(p.x, p.y);
  return p;
}

test("najechanie na pytanie albo odpowiedź podświetla dokładnie to, czego dotyczy, gaśnie od razu i niczego nie przesuwa", async () => {
  await open({}, [...SESSIONS, S("Asks", 2, "permission")]);
  await page.click("Customize full view"); await page.at(1, 1); await sleep(50);
  const logos = ["lg:", "lg:", "lg:", "lg:"], times = ["time:Wed", "time:2h", "time:2h", "time:2h"], projects = ["pj:booking", "pj:launch", "pj:website"], sections = ["h2:Needs you", "name:Today", "name:Yesterday", "name:Earlier"];
  const was = await page.eval(PLACES);
  const lit = async (text: string, want: string[]) => {
    await point(text); await sleep(200); // zapala się przez 150 ms
    assert.deepEqual((await page.eval<string[]>(LIT)).sort(), [...want].sort(), text);
    assert.equal(await page.eval(PLACES), was, `${text} przesuwa układ`);
    await page.at(1, 1);
    assert.deepEqual(await page.eval(LIT), [], `${text} gaśnie`);
  };
  await lit("Which agents?", logos); await lit("Codex", logos);
  await lit("How is the list arranged?", sections); await lit("By folder", sections);
  await lit("What counts as newest?", times); await lit("Any activity", times);
  await lit("What comes first?", ["group:Needs you"]); await lit("Newest", ["group:Needs you"]);
  await lit("How far back?", ["group:Earlier"]); await lit("30 days", ["group:Earlier"]);
  await lit("What does a row show?", [...logos, ...projects, ...times]);
  await lit("Logo", logos); await lit("Project", projects); await lit("Time", times);
  await lit("People", ["ppl:People"]);
  // Nikt nie czeka: „What comes first?” pokazuje pierwszy wiersz.
  on!.data.sessions = SESSIONS; await page.sees("Asks", false); await sleep(400);
  await point("Needs you"); await sleep(200);
  assert.deepEqual(await page.eval(LIT), [`row:${(await rows())[0]}`]);
  assert.deepEqual(page.trouble, []);
});

test("podświetlenie, gdy tego, czego dotyczy, nie widać: świeci dolny brzeg listy; długa nazwa projektu dalej się skraca", async () => {
  const many = Array.from({ length: 50 }, (_, i) => S(`Today ${i}`, 0, "done", { project: "a-very-long-project-name-that-never-ends" }));
  const s = await open({}, [...many, S("Long ago", 3)]), lit = async (text: string) => { await point(text); await sleep(200); return page.eval<string[]>(LIT); };
  for (const width of [1000, 440]) {
    await page.size(width, 800); await page.go(s.url); await page.click("Customize full view"); await page.at(1, 1); await sleep(400);
    const places = `[...document.querySelectorAll(".win *")].map((e) => { const r = e.getBoundingClientRect(); return [e.tagName, e.className, r.x, r.y, r.width, r.height].join(" "); })`, was = await page.eval<string[]>(places), at = await page.eval(`document.querySelector(".scroll").scrollTop`);
    for (const text of ["How far back?", "30 days"]) assert.deepEqual((await lit(text)).map((x) => x.split(":")[0]), ["scroll"], `${text} ${width}`);
    await lit("Project"); const cut = await page.eval(`[...document.querySelectorAll(".pj")].map((e) => [getComputedStyle(e).overflow, e.scrollWidth > e.clientWidth])`);
    assert.equal(cut.length, 50); assert.ok(cut.every(([over, long]: any) => over === "hidden" && long), JSON.stringify(cut[0]));
    assert.deepEqual((await page.eval<string[]>(places)).filter((x, i) => x !== was[i]), [], "nic się nie przesuwa"); assert.equal(await page.eval(`document.querySelector(".scroll").scrollTop`), at);
    // Po wyłączeniu ludzi, pod tym samym kursorem, świeci miejsce, w którym się pojawią, a po włączeniu znów oni.
    assert.deepEqual(await lit("People"), ["ppl:People"]);
    const p = await point("People"); await page.press(p.x, p.y); await saved(s, { people: false }); await sleep(250); assert.deepEqual((await page.eval<string[]>(LIT)).map((x) => x.split(":")[0]), ["scroll"]);
    await page.press(p.x, p.y); await saved(s, { people: true }); await sleep(250); assert.deepEqual(await page.eval(LIT), ["ppl:People"]);
    await page.at(1, 1); assert.deepEqual(await page.eval(LIT), []); await page.key("Escape");
  }
});

test("każde ustawienie działa od razu, zapisuje samo swoje pole i zostaje po odświeżeniu; „Reset” nie rusza zwinięć", async () => {
  const s = await open({}, [...SESSIONS, S("Codex one", 0, "codexOver", { project: "numbers" })]);
  await page.click("Customize full view");
  await page.click("Codex"); await saved(s, { agents: "codex" }); assert.deepEqual(await rows(), ["Codex one"]);
  await page.click("Both"); await saved(s, { agents: "both" });
  await page.click("Project"); await saved(s, { project: false }); assert.equal(await page.eval(`document.querySelectorAll(".pj").length`), 0);
  await page.click("Time"); await saved(s, { time: false }); assert.equal(await page.eval(`document.querySelectorAll(".row time").length`), 0);
  await page.click("Logo"); await saved(s, { logo: false }); assert.equal(await page.eval(`document.querySelectorAll(".lg > *").length`), 0);
  await page.click("30 days"); await saved(s, { back: 30 }); await page.sees("That's as far as the list and search go.");
  await page.click("Newest"); await saved(s, { first: "newest" });
  await page.click("Any activity"); await saved(s, { newest: "moved" });
  await page.eval(`document.querySelector(".cz header .op").click()`); await saved(s, { people: false }); assert.equal(await page.eval(`document.querySelectorAll(".ppl").length`), 0);
  await page.click("Yesterday"); await saved(s, { fold: { yesterday: false } });
  await page.click("By folder"); await saved(s, { by: "folder" }); await page.sees("numbers");
  await page.click("Done"); assert.equal(await page.eval("document.activeElement.id"), "cz");
  await page.go(s.url);
  assert.equal(await page.eval(`document.querySelectorAll(".pj, .row time, .lg > *, .ppl").length`), 0); await page.sees("numbers");
  await page.click("Customize full view"); await page.click("Reset"); await saved(s, { reset: true });
  await page.sees("Peter"); assert.deepEqual(await rows(), ["Codex one", "Plan", "Today one", "Today two", "Old day"]);
});

test("zwinięcia człowieka zostają, a samo nic się nie rozwija, choć dzieje się coś nowego", async () => {
  const s = await open();
  assert.deepEqual(await rows(), ["Plan", "Today one", "Today two"]);
  await page.sees("1 working");
  await page.click("Today"); await saved(s, { fold: { today: true } });
  await page.click("People"); await saved(s, { fold: { people: true } });
  assert.deepEqual(await rows(), []); await page.sees("1 needs you");
  s.data = { ...s.data, sessions: [S("Fresh", 0, "working"), ...SESSIONS], people: { ...s.data.people, list: [person("asks"), person("asksTwice"), person("quiet")] } };
  await page.sees("2 need you");
  assert.deepEqual(await rows(), []); assert.ok(!(await page.text()).includes("Julia"));
  await page.go(s.url);
  assert.deepEqual(await rows(), []); await page.sees("2 need you"); assert.ok(!(await page.text()).includes("Julia"));
  await page.click("People"); await saved(s, { fold: { people: false } }); await page.sees("Julia");
});

test("stan zapytany przed zapisem nie cofa ustawienia, a nieudany zapis mówi o tym i wraca", async () => {
  const s = await open();
  await page.click("Customize full view");
  s.reply = (p) => (p.route === "POST /api/window/settings" ? { status: 500, reply: { ok: false, error: "disk" } } : undefined);
  await page.click("By folder"); await page.sees("That didn't save. Try again."); await page.sees("Yesterday");
  s.reply = () => undefined;
  await quiet(); await page.click("By folder"); await page.sees("Yesterday", false);
  await page.sees("Changes apply right away.");
  // Stan policzony przed zapisem przychodzi dopiero po nim.
  s.lag = 500; await sleep(600); const before = s.asked.length; s.data = { ...s.data, sessions: [...SESSIONS, S("Fresh", 0)] }; await until(() => s.asked.length > before, "pytanie w drodze");
  await page.eval(`[...document.querySelectorAll(".cz .op")].find((b) => b.innerText === "By time").click()`); await page.sees("Yesterday");
  for (let i = 0; i < 20; i++) { assert.ok((await page.text()).includes("Yesterday"), `po ${i * 40} ms`); await sleep(40); }
  await page.sees("Fresh");
});

test("szukanie sięga do zwiniętych i starszych, pogrubia trafienie, znajduje osoby i pyta usługę o ostatnie słowa", async () => {
  const s = await open();
  s.reply = (p) => (p.route === "POST /api/window/find" ? { status: 200, reply: { ok: true, ready: true, hits: p.body.q === "price" ? [{ id: "c:Very old", said: "Use the prices <b>now</b>." }, { id: "c:Old day", said: null }, { id: "c:gone", said: null }] : [] } } : undefined);
  await page.click("Find or ask"); await page.type("pri"); await page.type("ce");
  await page.sees("You wrote: Use the prices <b>now</b>.");
  assert.deepEqual(await rows(), ["Very old", "Old day"]);
  assert.deepEqual(await page.eval(`[...document.querySelectorAll("mark")].map((e) => e.innerText)`), ["prices"]);
  assert.equal(s.did("POST /api/window/find").at(-1).q, "price");
  assert.equal(await page.eval(`document.querySelectorAll(".ppl").length`), 0);
  assert.ok(!s.asked.some((x) => x.includes("price"))); // słowa nie idą w adresie
  await page.click("Clear"); assert.equal(await page.eval("document.activeElement.id"), "find"); await page.sees("Yesterday");
  await page.type("bak"); await page.sees("Tom"); assert.ok(!(await page.text()).includes("No exact match"));
  await page.key("Escape"); await page.sees("Yesterday"); assert.equal(await page.eval(`document.getElementById("find").value`), "");
  await page.type("zzz"); await page.sees("No exact match.");
  assert.equal(s.did("POST /api/window/ask").length, 0);
});

test("dopóki usługa czyta zapisy, strona mówi, że szuka, i pyta znowu", async () => {
  const s = await open();
  let ready = false;
  s.reply = (p) => (p.route === "POST /api/window/find" ? { status: 200, reply: { ok: true, ready, hits: ready ? [{ id: "c:Very old", said: null }] : [] } } : undefined);
  await page.click("Find or ask"); await page.type("old"); await page.sees("Looking…");
  assert.ok(!(await page.text()).includes("No exact match"));
  ready = true; await page.sees("Very old"); await page.sees("Looking…", false);
  const asked = s.did("POST /api/window/find").length; await sleep(300);
  assert.equal(s.did("POST /api/window/find").length, asked);
});

test("superagent szuka dopiero po Enterze: jedno zdanie i rozmowy; każdy błąd ma swoje zdanie, a trafienia zostają", async () => {
  const s = await open(), hits = { status: 200, reply: { ok: true, ready: true, hits: [{ id: "c:Old day", said: null }] } };
  let answer: any = { status: 200, reply: { ok: true, said: "<img src=x onerror=window.bad=1> settled", ids: ["c:Very old"] } };
  s.reply = (p) => (p.route === "POST /api/window/find" ? hits : p.route === "POST /api/window/ask" ? answer : undefined);
  await page.click("Find or ask"); await page.type("price"); await page.sees("Old day"); await sleep(300);
  assert.equal(s.did("POST /api/window/ask").length, 0);
  await page.enter(); await page.sees("<img src=x onerror=window.bad=1> settled"); assert.deepEqual(await rows(), ["Very old"]);
  assert.deepEqual(s.did("POST /api/window/ask"), [{ q: "price" }]); assert.equal(await page.eval("window.bad ?? null"), null);
  await page.type("s"); await page.sees("settled", false); await page.sees("Old day"); // pisanie dalej wraca do trafień
  const fails = sample("fails");
  for (const [key, text] of [["noClient", "Install Claude Code or Codex to ask your superagent."], ["oldClient", "Update Claude Code or Codex to ask your superagent."], ["signIn", "Your superagent isn't signed in."], ["limit", "Your limit is used up."], ["noAnswer", "Your superagent didn't answer. Try again."]] as const) {
    answer = fails[key]; await quiet(); await page.click("Ask superagent: “prices”"); await page.sees(text); assert.deepEqual(await rows(), ["Old day"], key);
  }
  assert.deepEqual(page.trouble, []);
});

test("sowa: tylko rozmowy superagenta i pliki; „×” i Esc wracają do listy", async () => {
  await open({}, [...SESSIONS, S("Older plan", 20, "superagent")]);
  await page.click("Superagent"); await page.sees("Files"); assert.deepEqual(await rows(), ["Plan", "Older plan"]);
  assert.equal(await page.eval(`document.getElementById("find").placeholder`), "Ask your superagent…");
  await quiet(); await page.click("Clear"); await page.sees("Yesterday");
  await quiet(); await page.click("Superagent"); await page.sees("Files"); await page.key("Escape"); await page.sees("Yesterday");
});

test("„+”: folder, agent i pierwsze słowa; superagent; folder wybrany w oknie systemu; błąd zostawia tekst", async () => {
  const s = await open();
  await page.click("New agent"); assert.equal(await page.eval("document.activeElement.id"), "task");
  await page.type("Fix the footer"); await page.sees("booking"); // ostatnio używany, a `old` nie da się uruchomić
  await page.click("booking"); await page.sees("Choose folder…"); assert.ok(!/\bold\b/.test(await page.text(".menu")));
  await quiet(); await page.click("website"); await quiet(); await page.click("Claude Code"); await page.click("Codex"); await quiet();
  s.reply = (p) => (p.route === "POST /api/spawn" ? { status: 503, reply: { ok: false, error: "no-terminal" } } : undefined);
  await page.click("Start"); await page.sees("Couldn't open a terminal window here."); assert.equal(await page.eval(`document.getElementById("task").value`), "Fix the footer");
  s.reply = (p) => (p.route === "POST /api/spawn" ? { status: 200, reply: { ok: true } } : undefined);
  await quiet(); await page.click("Start"); await until(() => page.eval(`!document.getElementById("task")`), "zamknięte");
  assert.deepEqual(s.did("POST /api/spawn").at(-1), { project: "p-website", prompt: "Fix the footer", provider: "codex", from: "plus", confirm: true });
  await quiet(); await page.click("New agent"); await page.sees("booking"); await quiet(); await page.click("booking"); await quiet(); await page.click("Choose folder…");
  await until(() => s.asked.includes("GET /window/folder"), "prośba do programu okna");
  s.projects = [...s.projects, { id: "p-new", label: "fresh-folder", canSpawn: true, lastActive: null as any }];
  await page.eval(`window.__moFolder("p-new")`); await page.sees("fresh-folder"); await page.type("Go"); await page.enter();
  await until(() => s.did("POST /api/spawn").at(-1).project === "p-new", "nowy folder");
  await quiet(); await page.click("New agent"); await page.sees("booking"); await quiet(); await page.click("booking"); await page.key("ArrowDown"); await page.key("ArrowUp"); await page.enter(); await page.sees("Codex", false);
  await page.type(sample("sends").openWithText.body.text); await page.enter();
  await until(() => JSON.stringify(s.did("POST /api/window/superagent").at(-1)) === JSON.stringify(sample("sends").openWithText.body), "superagent ze słowami");
  assert.deepEqual(page.trouble, []);
});

test("zwykła przeglądarka: bez pola, „+”, ustawień i ludzi; zwijanie działa tylko u niej", async () => {
  const s = await open({ in: "browser", can: { act: false, takeOver: false } });
  assert.equal(await page.eval(`document.querySelectorAll("input, textarea, .icon, .ppl, .o").length`), 0);
  await page.click("Yesterday"); await page.sees("Old day"); await quiet(); await page.click("Today"); await page.sees("Today one", false);
  await sleep(300); assert.deepEqual([await rows(), s.posts.map((p) => p.route)], [["Old day"], ["POST /api/window/enter"]]);
});

test("praca z laptopa w liście po czasie stoi z imieniem; ustawienie bez wyników mówi to jednym zdaniem", async () => {
  const s = await open();
  s.data = { ...s.data, works: [job("working", { title: "Pricing", from: "Ann · MacBook Pro", wrote: noon(0) })] };
  await page.sees("Ann · MacBook Pro"); assert.ok((await rows()).includes("Pricing"));
  s.data = { ...s.data, works: [], settings: { ...s.data.settings, agents: "codex" } }; await page.sees("Nothing here with these settings.");
});

test("każdy widok w 760 i 420 punktach: nic nie jest ucięte, poza oknem ani za blade", async () => {
  const eight = Array.from({ length: 30 }, (_, i) => person(i < 8 ? "asks" : "quiet", { who: `p${i}`, name: `Person${i} Longer-Surname`, online: i % 3 !== 0 })), long = "A very long title of a conversation that goes on and on past the end of the row";
  const s = await open({ people: { network: "signed-out", tailscale: true, list: eight } }, [S(long, 0, "permission", { project: "a-project-with-a-long-name" }), ...SESSIONS]);
  s.reply = (p) => (p.route === "POST /api/window/find" ? { status: 200, reply: { ok: true, ready: true, hits: SESSIONS.map((x) => ({ id: x.id, said: `${long} ${"x".repeat(60)}` })) } } : undefined);
  const views: [string, () => Promise<void>, () => Promise<void>][] = [
    ["lista", async () => {}, async () => {}],
    ["ustawienia", () => page.click("Customize full view"), () => page.key("Escape")],
    ["„+”", async () => { await page.click("New agent"); await page.sees("booking"); await page.click("booking"); }, async () => { await page.key("Escape"); await page.key("Escape"); }],
    ["szukanie", async () => { await page.click("Find or ask"); await page.type("long"); await page.sees("You wrote"); }, () => page.key("Escape")],
    ["sowa", async () => { await page.click("Superagent"); await quiet(); await page.click("Files"); await page.sees("Private notes"); }, async () => { await page.click("Files"); await page.key("Escape"); }],
    ["foldery", async () => { s.data = { ...s.data, settings: { ...s.data.settings, by: "folder" } }; await page.sees("Yesterday", false); }, async () => { s.data = { ...s.data, settings: { ...s.data.settings, by: "time" } }; }]];
  for (const width of [760, 420]) {
    await page.size(width, 860);
    for (const [name, go, back] of views) { await go(); await sleep(350); assert.deepEqual(await page.eval(FLAWS), [], `${name} ${width}`); await back(); await page.sees("Yesterday"); await quiet(); }
  }
  assert.deepEqual(page.trouble, []);
});
