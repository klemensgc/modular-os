/** Strona jako rozszerzenie panelu przy wcięciu na Macu (ROZSTRZYGNIECIA 46), w niewidocznym Chrome: siatka i pismo listy ze skorupy,
 *  umowa z aplikacją (`field`, `close`) i cisza, gdy panel jest schowany. */
import { after, before, beforeEach, test as nodeTest } from "node:test";
import assert from "node:assert/strict";
import { chromePath, FLAWS, Page, person, sample, Service, sleep, talk, until, win } from "./testing/stage";

let page: Page, on: Service | undefined;
const test = (name: string, run: () => Promise<void>) => nodeTest(name, { skip: chromePath ? false : "bez Chrome" }, run);
/** To, co aplikacja robi przed startem strony: znacznik i odbiorca wiadomości. `document.hidden` udaje schowany panel. */
const SHELL = `(() => { new MutationObserver((_, o) => { if (document.documentElement) { document.documentElement.dataset.shell = "notch"; o.disconnect(); } }).observe(document, { childList: true });
  window.told = []; window.webkit = { messageHandlers: { notch: { postMessage: (m) => window.told.push(JSON.stringify(m)) } } };
  let away = false; Object.defineProperty(document, "hidden", { get: () => away }); window.hide = (v) => { away = v; document.dispatchEvent(new Event("visibilitychange")); }; })()`;
let shell = "";
before(async () => { if (chromePath) { page = await Page.open(); shell = (await page.send("Page.addScriptToEvaluateOnNewDocument", { source: SHELL })).identifier; } });
after(async () => { on?.stop(); await page?.close(); });
beforeEach(async () => { on?.stop(); on = undefined; if (page) { page.trouble = []; await page.size(620, 820); await page.at(1, 1); } });

const NOW = Date.parse("2026-12-25T13:20:01.000Z"), ago = (min: number) => new Date(NOW - min * 60_000).toISOString();
const S = (title: string, min: number, key = "done", more = {}) => talk(key, { id: `c:${title}`, session: title, title, wrote: ago(min), at: ago(min), ...more });
const many = (n: number) => Array.from({ length: n }, (_, i) => S(`Agent ${i}`, i + 1));
async function open(sessions: any[], people: any[] = [person("asks"), person("answered")], more: any = {}): Promise<Service> {
  on = await new Service(win(sessions, [], people, more)).start();
  on.talks.ann = sample("person").ann.items;
  await page.go(on.url);
  return on;
}
const quiet = () => sleep(650);
const told = () => page.eval<string[]>("window.told.splice(0)");
const hears = (want: string[]) => until(async () => { await sleep(60); return JSON.stringify(await page.eval("window.told")) === JSON.stringify(want); }, JSON.stringify(want), 4000).then(told, async (e) => { throw new Error(`${e.message}, jest ${JSON.stringify(await told())}`); });
const FIELD = `{"field":true}`, LEFT = `{"field":false}`, CLOSE = `{"close":true}`;

test("wiersz stoi na siatce listy ze skorupy: 34 punkty, kropka 14 od brzegu, nazwa 48 od brzegu pismem 13, wszystko na czerni", async () => {
  await open([S("Website copy", 1, "working"), S("Launch captions", 5)]);
  const at = await page.eval(`(() => { const box = (q) => { const r = document.querySelector(".row " + q).getBoundingClientRect(); return [r.x, r.width]; }, css = (q) => getComputedStyle(document.querySelector(q)), rows = [...document.querySelectorAll(".row")].map((r) => r.getBoundingClientRect());
    return { dot: box(".dot"), logo: box("svg"), name: box(".nm")[0], end: 620 - box("time")[0] - box("time")[1], row: rows.map((r) => r.height), step: rows[1].y - rows[0].y, size: css(".row .nm").fontSize, time: css(".row time").fontSize }; })()`);
  assert.deepEqual(at, { dot: [14, 6], logo: [28, 12], name: 48, end: 14, row: [34, 34], step: 34, size: "13px", time: "11.5px" });
  await page.click("Customize full view"); await page.at(1, 1); await sleep(200);
  assert.deepEqual(await page.eval(`["html", "body", ".ppl", ".cz"].map((q) => getComputedStyle(document.querySelector(q)).backgroundColor)`), Array(4).fill("rgb(0, 0, 0)"));
  // Przeciągnięcie poza koniec niczego nie odsłania.
  assert.deepEqual(await page.eval(`["html", "body", ".scroll", ".ls", ".cz"].map((q) => getComputedStyle(document.querySelector(q)).overscrollBehaviorY)`), Array(5).fill("none"));
});

test("bez znacznika strona wygląda jak okno i niczego nie wysyła", async () => {
  await page.send("Page.removeScriptToEvaluateOnNewDocument", { identifier: shell });
  await page.send("Page.addScriptToEvaluateOnNewDocument", { source: SHELL.replace(`dataset.shell = "notch"`, "dataset.x = ''") }).then((r) => { shell = r.identifier; });
  try {
    await open([S("Website copy", 1)]);
    assert.deepEqual(await page.eval(`(() => { const css = getComputedStyle(document.body), row = document.querySelector(".row"); return [css.fontSize, getComputedStyle(row).minHeight, row.getBoundingClientRect().x, getComputedStyle(document.querySelector(".scroll")).maskImage]; })()`), ["16px", "38px", 0, "none"]);
    await page.click("Find or ask"); await page.key("Escape"); await sleep(150);
    assert.deepEqual(await told(), []);
  } finally {
    await page.send("Page.removeScriptToEvaluateOnNewDocument", { identifier: shell });
    shell = (await page.send("Page.addScriptToEvaluateOnNewDocument", { source: SHELL })).identifier;
  }
});

test("klawiatura: strona nie bierze pola sama, a wejście i wyjście mówi aplikacji", async () => {
  await open([S("Website copy", 1)]);
  await sleep(150); assert.equal(await page.eval("document.activeElement === document.body"), true); assert.deepEqual(await told(), []);
  await page.click("Find or ask"); await hears([FIELD, FIELD]); // fokus i klik
  await page.type("web"); await sleep(400); assert.deepEqual(await told(), []);
  // Aplikacja oddała klawiaturę, a pole dalej ma fokus: klik mówi o tym jeszcze raz.
  await page.click("Find or ask"); await hears([FIELD]);
  await page.eval("document.activeElement.blur()"); await hears([LEFT]);
  // Przejście z pola do pola to dalej pisanie, a pole, które zniknęło, to koniec pisania.
  await page.key("Escape"); await sleep(100); await page.eval("document.activeElement.blur()"); await sleep(100); await told();
  await page.click("New agent"); await hears([FIELD, FIELD]);
  await page.eval(`document.getElementById("find").focus()`); await sleep(150); assert.deepEqual(await told(), []);
  await page.eval(`document.getElementById("task").focus()`); await page.key("Escape"); await hears([LEFT]);
  assert.deepEqual(page.trouble, []);
});

test("Escape najpierw zamyka to, co otwarte na stronie, potem panel", async () => {
  await open([S("Website copy", 1), S("Launch page", 2, "question")]);
  const back = async (go: () => Promise<void>, closed: string) => { await go(); await quiet(); await told(); await page.key("Escape"); await until(() => page.eval(closed), closed); await sleep(80); assert.ok(!(await told()).includes(CLOSE), closed); };
  await back(() => page.click("Customize full view"), `!document.querySelector(".cz")`);
  await back(() => page.click("Ann"), `!document.querySelector(".chat")`);
  await back(async () => { await page.click("Find or ask"); await page.type("web"); }, `document.getElementById("find").value === ""`);
  await back(() => page.click("Superagent"), `document.querySelector("[aria-pressed]").getAttribute("aria-pressed") === "false"`);
  await back(async () => { await page.click("New agent"); await page.sees("booking"); await page.click("booking"); }, `!document.querySelector(".menu")`);
  await back(async () => {}, `!document.getElementById("task")`);
  await back(async () => { await page.click("Something else…"); }, `!document.querySelector(".own")`);
  await told(); await page.key("Escape"); await sleep(100); assert.deepEqual((await told()).filter((m) => m === CLOSE), [CLOSE]);
  // Bez odbiorcy nic się nie dzieje.
  await page.eval("delete window.webkit"); await page.key("Escape"); await page.click("Find or ask"); await sleep(100);
  assert.deepEqual(page.trouble, []);
});

test("otwarta rozmowa agenta zamyka panel; gdy stoi gdzie indziej, panel zostaje i mówi dlaczego", async () => {
  const s = await open([S("Website copy", 1), S("Launch captions", 2)]);
  await page.click("Website copy"); await hears([CLOSE]);
  s.reply = (p) => (p.route === "POST /api/focus" ? { status: 200, reply: { ok: true, result: "elsewhere", reason: "other-window" } } : undefined);
  await quiet(); await page.click("Launch captions"); await page.sees("It's open in another window on this computer."); await sleep(80); assert.deepEqual(await told(), []);
});

test("schowany panel nie pyta usługi, a po powrocie odświeża się od razu i niczego nie gubi", async () => {
  const s = await open(many(60), [person("asks"), person("answered")]);
  await page.eval(`document.querySelector(".scroll").scrollTop = 700`); await sleep(100);
  const top = () => page.eval<number>(`document.querySelector(".scroll").scrollTop`), was = await top();
  const away = async (change: () => void) => {
    await page.eval("hide(true)"); await sleep(150);
    const n = s.asked.length; change(); await sleep(900);
    assert.equal(s.asked.length, n, "schowany panel pyta");
    // Powrót: lista staje na miejscu bez przesuwania wierszy.
    await page.eval(`(window.moved = 0, Element.prototype.animate = ((was) => function (...a) { window.moved++; return was.apply(this, a); })(Element.prototype.animate), hide(false))`);
    await until(() => s.asked.length > n, "pytanie po powrocie", 150);
  };
  await away(() => { s.data = { ...s.data, sessions: s.data.sessions.map((x: any) => (x.title === "Agent 40" ? { ...x, wrote: ago(0) } : x)) }; });
  await until(() => page.eval(`document.querySelector(".row .nm").innerText === "Agent 40"`), "nowa kolejność");
  assert.equal(await page.eval("window.moved"), 0);
  assert.ok(Math.abs(await top() - was) <= 34, `${was} → ${await top()}`); // ten sam wiersz na górze
  await page.click("Ann"); await page.sees("prices-december.pdf"); await page.eval(`document.getElementById("words").select()`); await page.type("Not yet, tomorrow"); await sleep(100); await told();
  await away(() => { s.data = { ...s.data, sessions: many(3) }; });
  assert.equal(await page.eval(`document.getElementById("words").value`), "Not yet, tomorrow"); await page.sees("Ann Miller");
  // Klawiatura wraca dopiero po kliknięciu w pole.
  await sleep(100); assert.equal(await page.eval("document.activeElement === document.body"), true); assert.deepEqual(await told(), [LEFT]);
  await page.key("Escape"); await page.click("Find or ask"); await page.type("agent");
  await until(() => s.did("POST /api/window/find").length > 0, "szukanie"); await away(() => {});
  assert.equal(await page.eval(`document.getElementById("find").value`), "agent");
  assert.deepEqual(page.trouble, []);
});

test("„Quiet after” podane przy ponownym otwarciu działa od razu, choć strona się nie ładuje", async () => {
  await open([S("Website copy", 120)], [], { settings: { by: "folder" } });
  await page.sees("Website copy");
  await page.eval("hide(true)"); await page.eval("window.__moList = { quietAfterMs: 3600000 }"); await page.eval("hide(false)");
  await page.sees("Website copy", false);
  await page.eval("hide(true)"); await page.eval("window.__moList = { quietAfterMs: null }"); await page.eval("hide(false)");
  await page.sees("Website copy");
  assert.deepEqual(page.trouble, []);
});

test("usługa ruszyła od nowa: słowa wracają, a klawiatura tylko temu, kto właśnie pisał", async () => {
  const s = await open([S("Website copy", 1)]);
  await page.click("Ann"); await page.sees("prices-december.pdf"); await page.eval(`document.getElementById("words").select()`); await page.type("Later"); await page.eval("document.activeElement.blur()"); await sleep(80);
  s.forget(); await until(() => s.asked.includes("GET /window/enter"), "nowy kod"); await page.sees("prices-december.pdf");
  await sleep(150); assert.equal(await page.eval(`document.getElementById("words").value`), "Later");
  assert.equal(await page.eval("document.activeElement === document.body"), true); assert.deepEqual(await told(), []);
});

test("klawisze idą gdzie indziej: Escape z aplikacji cofa to samo co klawisz, a osoba z pasa otwiera się na stronie i zamyka drugim kliknięciem", async () => {
  const s = await open([S("Website copy", 1), S("Launch page", 2, "question")]);
  const go = (...a: string[]) => page.eval<boolean>(`window.__moDo(${a.map((x) => JSON.stringify(x)).join()})`);
  await page.click("Customize full view"); assert.equal(await go("escape"), true); await until(() => page.eval(`!document.querySelector(".cz")`), "bez ustawień");
  await quiet(); await page.click("Something else…"); await until(() => page.eval(`!!document.querySelector(".own")`), "pole"); await go("escape"); await until(() => page.eval(`!document.querySelector(".own")`), "bez pola");
  assert.equal(await go("person", "ann"), true); await page.sees("prices-december.pdf");
  assert.equal(await go("person", "tom"), true); await page.sees("Tom Baker"); await page.sees("prices-december.pdf", false);
  assert.equal(await go("person", "tom"), true); await page.sees("Website copy");
  assert.deepEqual([await go("person", "nobody"), await go("plus")], [false, false], "czego strona nie zna, robi aplikacja");
  await told(); await go("escape"); await sleep(80); assert.ok((await told()).includes(CLOSE));
  s.data = { ...s.data, people: null }; await page.sees("People", false); assert.equal(await go("person", "ann"), false);
  assert.deepEqual(page.trouble, []);
});

test("słowa dopisane, zanim wstanie nowa strona, i szukanie też wracają", async () => {
  const s = await open([S("Website copy", 1)]);
  s.slow = 700;
  await page.click("Ann"); await page.sees("prices-december.pdf"); await page.eval(`document.getElementById("words").select()`); await page.type("Later");
  s.forget(); await until(() => s.asked.includes("GET /window/enter"), "nowy kod"); await page.type(" today");
  await until(() => s.asked.filter((x) => x === "GET /window").length > 1, "nowa strona"); await page.sees("prices-december.pdf");
  assert.equal(await page.eval(`document.getElementById("words").value`), "Later today");
  s.stop(); await open([S("Website copy", 1)]); on!.slow = 700;
  await page.click("Find or ask"); await page.type("web"); on!.forget(); await until(() => on!.asked.includes("GET /window/enter"), "nowy kod"); await page.type("site");
  await until(() => on!.asked.filter((x) => x === "GET /window").length > 1, "nowa strona"); await page.sees("Ask superagent");
  assert.equal(await page.eval(`document.getElementById("find").value`), "website");
  await until(() => on!.did("POST /api/window/find").at(-1)?.q === "website", "szuka dalej");
  assert.deepEqual(page.trouble, []);
});

test("ludzie w panelu: przy „Customize” dwa całe wiersze, „Others” zaraz pod ostatnim, a zanik nie dotyka przycisków", async () => {
  const quiets = ["Tom", "Kate", "Nora", "Eva", "Jan"].map((n, i) => person("quiet", { who: `x${i}`, name: `${n} Frost`, online: i > 2 }));
  await open([S("Website copy", 1)], quiets);
  const rows = () => page.eval<{ ls: number; man: number[]; gap: number; below: string }>(`(() => { const ls = document.querySelector(".ls"), r = ls.getBoundingClientRect(), hd = document.querySelector(".ls + .hd"), all = [...document.querySelectorAll(".man")].map((m) => m.getBoundingClientRect());
    return { ls: r.height, man: all.filter((m) => m.bottom <= r.bottom + .5).map((m) => m.height), gap: hd ? Math.round(hd.getBoundingClientRect().y - all.at(-1).bottom) : 0, below: ls.style.getPropertyValue("--below") }; })()`);
  let at = await rows(); assert.ok(at.man.length > 0 && at.gap === 0 && at.below === "0px", JSON.stringify(at)); await page.sees("Others · 3");
  await page.click("Customize full view"); await quiet();
  at = await rows(); assert.deepEqual(at, { ls: 68, man: [34, 34], gap: 0, below: "0px" });
  await page.key("Escape"); await quiet();
  // Dużo ludzi z pytaniami: jest co przewinąć, więc dół gaśnie, a na końcu już nie.
  on!.data = { ...on!.data, people: { ...on!.data.people, list: Array.from({ length: 12 }, (_, i) => person("asks", { who: `p${i}`, name: `Person${i} Long` })) } }; await page.sees("Person0");
  await until(async () => (await rows()).below === "12px", "zanik"); await quiet(); await page.click("Customize full view"); await until(() => page.eval(`!!document.querySelector(".cz")`), "ustawienia"); await quiet();
  at = await rows(); assert.ok(at.man.length === 1 && Math.abs(at.ls - at.man[0]!) < 1, `pierwszy z pytaniem i przyciskiem w całości, sam: ${JSON.stringify(at)}`);
  await page.key("Escape"); await until(() => page.eval(`!document.querySelector(".cz")`), "zamknięte ustawienia");
  await page.eval(`document.querySelector(".ls").scrollTop = 1e6`); await until(async () => (await rows()).below === "0px", "bez zaniku na końcu");
  assert.deepEqual(page.trouble, []);
});

test("„+” w panelu mówi, że to pełny widok; „Deny” ma obwódkę, a ikony kończą się tam, gdzie godziny", async () => {
  const s = await open([S("Website copy", 1, "permission")]);
  s.reply = (p) => (p.route === "POST /api/spawn" ? { status: 200, reply: { ok: true } } : undefined);
  const css = (q: string, k: string) => page.eval<string>(`getComputedStyle(document.querySelector(${JSON.stringify(q)}))[${JSON.stringify(k)}]`);
  assert.notEqual(await css(".deny", "boxShadow"), "none"); assert.equal(await css(".under.q code", "color"), "rgb(242, 236, 229)");
  assert.equal(await page.eval(`Math.round(document.querySelector(".bar > .icon:last-child svg").getBoundingClientRect().right)`), 606);
  await page.click("New agent"); await page.type("Fix the footer"); await page.sees("booking"); await quiet(); await page.click("Start");
  await until(() => s.did("POST /api/spawn").length > 0, "start"); assert.equal(s.did("POST /api/spawn")[0].from, "full");
});

test("każdy widok panelu w 620 i 480 punktach: nic nie jest ucięte, poza panelem ani za blade", async () => {
  const people = [person("asks"), person("asksTwice"), person("file"), person("answered"), person("lost"), ...Array.from({ length: 25 }, (_, i) => person("quiet", { who: `p${i}`, name: `Person${i} Longer-Surname`, online: i % 3 !== 0 }))];
  const long = "A very long title of a conversation that goes on and on past the end of the row and even further than that";
  const s = await open([S(long, 1, "permission", { project: "a-project-with-a-long-name" }), S("Launch page", 2, "question"), S("Plan", 3, "superagent"), S("Press photos", 4, "failed"), ...many(12)], people);
  s.reply = (p) => (p.route === "POST /api/window/find" ? { status: 200, reply: { ok: true, ready: true, hits: [{ id: "c:Press photos", said: `${long} ${"x".repeat(80)}` }] } } : undefined);
  const views: [string, () => Promise<void>, () => Promise<void>][] = [
    ["lista", async () => {}, async () => {}],
    ["dostosowanie", () => page.click("Customize full view"), () => page.key("Escape")],
    ["rozmowa", async () => { await page.click("Ann"); await page.sees("prices-december.pdf"); }, () => page.key("Escape")],
    ["nowy agent", async () => { await page.click("New agent"); await page.sees("booking"); await page.click("booking"); }, async () => { await page.key("Escape"); await page.key("Escape"); }],
    ["szukanie", async () => { await page.click("Find or ask"); await page.type("press"); await page.sees("You wrote"); }, () => page.key("Escape")],
    ["wszyscy", () => page.click("Others · 9"), () => page.click("Fewer")]];
  for (const [w, h] of [[620, 820], [480, 600]] as const) {
    await page.size(w, h);
    for (const [name, go, back] of views) { await go(); await sleep(350); assert.deepEqual(await page.eval(FLAWS), [], `${name} ${w}`); await back(); await page.sees("Launch page"); await quiet(); }
  }
  s.data = { ...s.data, sessions: [], people: { ...s.data.people, list: [] } }; await page.sees("No people yet."); assert.deepEqual(await page.eval(FLAWS), []);
  assert.deepEqual(page.trouble, []);
});
