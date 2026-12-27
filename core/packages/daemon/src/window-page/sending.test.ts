/** Dokąd idzie to, co człowiek pisze i wysyła w rozmowie z osobą, gdy w tym czasie coś się zmienia: pytanie załatwione gdzie indziej, wyjście
 *  i powrót, krzyżyk przy pliku, ponowny start usługi. Prawdziwe klawisze i kliknięcia w niewidocznym Chrome. */
import { after, before, beforeEach, test as nodeTest } from "node:test";
import assert from "node:assert/strict";
import { chromePath, Page, person, sample, Service, sleep, talk, until, win } from "./testing/stage";

let page: Page, on: Service | undefined;
const test = (name: string, run: () => Promise<void>) => nodeTest(name, { skip: chromePath ? false : "bez Chrome" }, run);
before(async () => { if (chromePath) page = await Page.open(); });
after(async () => { on?.stop(); await page?.close(); });
beforeEach(async () => { on?.stop(); on = undefined; if (page) { page.trouble = []; await page.size(760, 1400); await page.at(1, 1); } });

async function open(people: any[], more: any = {}): Promise<Service> {
  on = await new Service(win([talk("working")], [], people, more)).start();
  await page.go(on.url);
  return on;
}
const quiet = () => sleep(650);
const did = (s: Service, what: string) => s.did("POST /api/window/people").filter((b) => b.do === what);
const sent = (s: Service, key: string) => { const p = sample("sends")[key]; return until(() => s.posts.some((x) => x.route === p.route && (p.body === null || JSON.stringify(x.body) === JSON.stringify(p.body))), `wysłane ${key}`); };
const item = (more: any) => ({ ...sample("person").ann.items[3], draft: null, ...more });
const question = (id: string, text: string, more = {}) => item({ id, text, ...more });
const box = () => page.eval<string | null>(`document.getElementById("words")?.value ?? null`);
const attach = (name: string, size = 3) => page.eval(`(() => { const e = document.getElementById("file"), d = new DataTransfer(); d.items.add(new File(["x".repeat(${size})], ${JSON.stringify(name)})); e.files = d.files; e.dispatchEvent(new Event("change", { bubbles: true })); })()`);
/** Odpowiedź usługi, na którą test każe czekać. */
const hold = () => { let go!: (r: any) => void; const wait = new Promise<any>((r) => { go = r; }); return { wait, go }; };
const FILM = "POST /api/window/file?who=ann&name=film.mp4", OK = { status: 200, reply: { ok: true } }, NO = { status: 502, reply: { ok: false, error: "no-answer" } };

test("zaczęta odpowiedź idzie tylko na swoje pytanie: załatwione gdzie indziej nie wychodzi jako odpowiedź na inne ani jako nowe", async () => {
  const logo = "Which logo goes on the invoice?", Q = (id: string, text: string, state = "waiting") => question(id, text, { state });
  const asking = (needs: any[]) => ({ people: { network: "ok", tailscale: false, list: [person("asks", { needs }), person("quiet")] } }), need = (id: string, text: string) => ({ id, kind: "question", text, at: "2026-12-25T13:11:00.000Z" });
  const s = await open([]), wrong = () => [...did(s, "answer"), ...did(s, "ask")];
  for (const next of ["Can I delete the whole archive folder?", null]) {
    s.data = { ...s.data, ...asking([need("0a1b2c3d4e5f", logo)]) }; s.talks.tom = [Q("0a1b2c3d4e5f", logo)];
    await quiet(); await page.click("Answer"); await page.sees(logo); await page.type("The black one, always.");
    s.talks.tom = [Q("0a1b2c3d4e5f", logo, "answered"), ...(next ? [Q("1b2c3d4e5f60", next)] : [])];
    s.data = { ...s.data, ...asking(next ? [need("1b2c3d4e5f60", next)] : []) };
    await page.sees(`Already settled: “${logo}”`);
    await page.enter(); await page.sees("Not sent. That one is already settled."); await quiet(); await page.click("Send"); await sleep(200);
    assert.deepEqual(wrong(), []); assert.equal(await box(), "The black one, always.");
    // Wyjście i powrót niczego nie zmieniają, a „Answer” przy innym pytaniu daje puste pole.
    await quiet(); await page.click("Back"); await quiet();
    if (next) { await page.click("Answer"); await page.sees(next); assert.equal(await box(), ""); await quiet(); await page.click("Back"); await quiet(); }
    await page.click("Tom"); await page.sees("Already settled"); assert.equal(await box(), "The black one, always.");
    // Puste pole jest znów wolne.
    await page.eval(`document.getElementById("words").select()`); await page.key("Backspace", "Backspace", 8); await page.sees("Already settled", false);
    await page.type(next ? "No, keep it." : "Is the hall booked?"); await page.enter(); await until(() => wrong().length === 1, "nowe słowa");
    assert.deepEqual(wrong()[0], next ? { do: "answer", id: "1b2c3d4e5f60", text: "No, keep it." } : { do: "ask", who: "tom", text: "Is the hall booked?" });
    s.posts = []; await until(async () => await box() === "", "wysłane"); await quiet(); await page.click("Back"); await page.sees("Peter");
  }
});

test("adresata ustala pierwsza litera: także zanim rozmowa się wczyta i gdy pytanie przyjdzie w trakcie pisania nowego", async () => {
  const s = await open([person("asks"), person("answered")]), late = hold();
  s.talks.tom = [question("0a1b2c3d4e5f", "Can you check the last five orders?")];
  s.reply = (p) => (p.body.do === "read" && p.body.who === "tom" ? late.wait : undefined);
  await page.click("Answer"); await page.type("Done."); await page.enter(); await until(() => did(s, "answer").length === 1, "odpowiedź"); assert.equal(did(s, "answer")[0].id, "0a1b2c3d4e5f"); assert.equal(did(s, "ask").length, 0);
  late.go(undefined); await quiet(); await page.click("Back"); await quiet();
  await page.click("Ann"); await page.sees("Nothing yet"); await page.type("Is the hall");
  s.talks.ann = [question("1b2c3d4e5f60", "Can I delete the folder?")]; s.data = { ...s.data, people: { ...s.data.people, list: [person("answered", { needs: [{ id: "1b2c3d4e5f60", kind: "question", text: "Can I delete the folder?", at: s.data.at }] })] } };
  await page.sees("New question to Ann"); await page.type(" booked?"); await page.enter(); await until(() => did(s, "ask").length === 1, "nowe pytanie");
  assert.deepEqual(did(s, "ask")[0], { do: "ask", who: "ann", text: "Is the hall booked?" }); assert.equal(did(s, "answer").length, 1);
  // Szkic superagenta na załatwione pytanie znika razem z nim.
  await until(async () => await box() === "", "wysłane"); s.talks.ann = [question("2c3d4e5f6071", "Ten or eleven?", { draft: "Ten." })]; s.data = { ...s.data, people: { ...s.data.people, list: [person("answered", { needs: [{ id: "2c3d4e5f6071", kind: "question", text: "Ten or eleven?", at: s.data.at }] })] } }; await until(async () => await box() === "Ten.", "szkic");
  s.talks.ann = [question("2c3d4e5f6071", "Ten or eleven?", { draft: "Ten.", state: "answered" })]; s.data = { ...s.data, people: { ...s.data.people, list: [person("answered")] } };
  await page.sees("That one is already settled."); assert.equal(await box(), "");
});

test("krzyżyk dotyczy tylko pliku tej osoby: wysyłka do innej idzie dalej i widać ją po powrocie", async () => {
  const s = await open([person("answered"), person("quiet")]), film = hold();
  s.reply = (p) => (p.route === FILM ? film.wait : undefined);
  await page.click("Ann"); await page.sees("Nothing yet"); await attach("film.mp4", 9); await quiet(); await page.click("Send"); await page.sees("Sending…"); await until(() => s.did(FILM).length === 1, "film w drodze");
  await quiet(); await page.click("Back"); await quiet(); await page.click("Peter"); await page.sees("Nothing yet"); await attach("wrong.pdf"); await page.sees("wrong.pdf"); await quiet(); await page.click("Remove"); await page.sees("wrong.pdf", false);
  await sleep(200); assert.deepEqual(did(s, "stop"), []);
  await quiet(); await page.click("Back"); await quiet(); await page.click("Ann"); await page.sees("film.mp4"); await page.sees("Sending…");
  film.go({ status: 409, reply: { ok: false, error: "not-sent", note: "keys and passwords are never sent" } }); await page.sees("Not sent: keys and passwords are never sent"); await page.sees("film.mp4");
});

test("krzyżyk w trakcie wysyłania: plik znika dopiero, gdy usługa powie, co się stało; przyjęty już przez silnik ma swoje zdanie", async () => {
  const s = await open([person("answered")]);
  await page.click("Ann"); await page.sees("Nothing yet");
  for (const [end, said] of [[NO, false], [OK, true]] as const) {
    const film = hold(); s.posts = [];
    s.reply = (p) => (p.route === FILM ? film.wait : undefined);
    await quiet(); await attach("film.mp4", 9); await quiet(); await page.click("Send"); await until(() => s.did(FILM).length === 1, "film w drodze");
    await page.click("Remove"); await sent(s, "stopFile"); await sleep(150); await page.sees("film.mp4");
    film.go(end); await page.sees("film.mp4", false); await sleep(100);
    assert.equal((await page.text(".say")).includes("Already sent."), said); assert.equal(await box(), "");
  }
});

test("wyjście z rozmowy i powrót w trakcie wysyłania: wysłane pytanie nie czeka w polu na drugi Enter", async () => {
  const s = await open([person("answered")]), slow = hold();
  s.reply = (p) => (p.body.do === "ask" ? slow.wait : undefined);
  await page.click("Ann"); await page.sees("Nothing yet"); await page.type("Is the hall booked?"); await page.enter(); await until(() => did(s, "ask").length === 1, "w drodze");
  await quiet(); await page.click("Back"); await quiet(); await page.click("Ann"); await page.sees("Nothing yet"); assert.equal(await box(), "Is the hall booked?");
  slow.go(OK); await until(async () => await box() === "", "puste pole"); await page.enter(); await sleep(200); assert.equal(did(s, "ask").length, 1);
  // Bez powrotu przed odpowiedzią też nie wraca.
  const again = hold(); s.reply = (p) => (p.body.do === "ask" ? again.wait : undefined);
  await page.type("And the lights?"); await page.enter(); await until(() => did(s, "ask").length === 2, "w drodze"); await quiet(); await page.click("Back"); again.go(OK); await sleep(200); await quiet(); await page.click("Ann"); await sleep(150); assert.equal(await box(), "");
});

test("ponowny start usługi: rozmowa i zaczęte słowa wracają, i zapis po nich znika", async () => {
  const s = await open([person("asksTwice"), person("quiet")]);
  s.talks.julia = [question("1b2c3d4e5f60", "Is the demo at ten or eleven?"), question("2c3d4e5f6071", "Where is the contract with the printer?")];
  await page.click("Peter"); await page.sees("Nothing yet"); await page.type("For Peter"); await quiet(); await page.click("Back"); await quiet();
  await page.eval(`[...document.querySelectorAll(".man .btn")][1].click()`); await page.sees("Answering: “Where is the contract"); await page.type("In the blue");
  await page.eval("window.old = 1"); s.forget(); await until(() => page.eval("!window.old && !!document.querySelector('.chat')"), "strona od nowa");
  await page.sees("Answering: “Where is the contract with the printer?”"); assert.equal(await box(), "In the blue"); assert.equal(await page.eval(`sessionStorage.getItem("mo-kept")`), null);
  await page.type(" folder."); await page.enter(); await until(() => did(s, "answer").length === 1, "odpowiedź"); assert.deepEqual(did(s, "answer")[0], { do: "answer", id: "2c3d4e5f6071", text: "In the blue folder." });
  await quiet(); await page.click("Back"); await quiet(); await page.click("Peter"); assert.equal(await box(), "For Peter");
  // „+” też nie gubi zadania.
  await quiet(); await page.click("Back"); await quiet(); await page.click("New agent"); await page.sees("booking"); await quiet(); await page.click("booking"); await quiet(); await page.click("website"); await page.type("Fix the footer");
  await page.eval(`window.old = 1, sessionStorage.removeItem("mo-asked")`); s.forget(); await until(() => page.eval("!window.old && !!document.getElementById('task')"), "strona od nowa");
  await page.sees("website"); assert.equal(await page.eval(`document.getElementById("task").value`), "Fix the footer"); assert.deepEqual(page.trouble, []);
});
