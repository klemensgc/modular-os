/** Strona okna w niewidocznym Chrome na przykładach z `testing/window/`: prawdziwe kliknięcia i klawisze, podstawiona usługa. */
import { after, before, beforeEach, test as nodeTest } from "node:test";
import assert from "node:assert/strict";
import { chromePath, job, Page, person, sample, Service, sleep, talk, until, win } from "./testing/stage";

const NOW = Date.parse("2026-12-25T13:20:01.000Z");
let page: Page, on: Service | undefined;
const test = (name: string, run: () => Promise<void>) => nodeTest(name, { skip: chromePath ? false : "bez Chrome" }, run);
before(async () => { if (chromePath) page = await Page.open(); });
after(async () => { on?.stop(); await page?.close(); });
beforeEach(async () => { on?.stop(); on = undefined; if (page) { page.trouble = []; await page.size(760, 860); await page.at(1, 1); } });

/** Okno z podanymi rozmowami i pracami. */
async function open(sessions: any[], works: any[] = [], more: any = {}): Promise<Service> {
  const { people, ...rest } = more;
  on = await new Service(win(sessions, works, people, rest)).start();
  const read = sample("read");
  on.notes = { "people/ann.md": read.note, "lately.md": read.lately, "people/tom.md": { ...read.note, path: "people/tom.md", title: "Tom", text: "Tom builds the website.", open: [], sure: true, people: [], related: [] } };
  await page.go(on.url);
  return on;
}
/** Bez osobnego `wrote` człowiek napisał wtedy, kiedy agent ruszył się ostatnio. */
const S = (key: string, more: any = {}) => talk(key, { ...(more.at ? { wrote: more.at } : {}), ...more });
const W = (key: string, more: any = {}) => job(key, { ...(more.at ? { wrote: more.at } : {}), ...more });
/** Układ z pierwszego etapu. */
const FOLDERS = { settings: { by: "folder", newest: "moved", back: 30 } };
const row = (title: string) => page.eval<string>(`[...document.querySelectorAll(".row")].find((r) => r.querySelector(".nm").innerText.trim() === ${JSON.stringify(title)})?.innerText.replace(/\\s+/g, " ") ?? ""`);
const sent = (service: Service, key: string) => { const p = sample("posts")[key]; return until(() => service.did(p.route).some((b) => JSON.stringify(b) === JSON.stringify(p.body)), `wysłane ${key}`); };
const quiet = () => sleep(650); // drugi klik w miejsce, które się właśnie zmieniło, jest celowo pomijany

const { sessions: _s, works: _w, ...EMPTY } = sample("window").empty;

/** Napis ucięty, poza oknem albo na innym napisie. */
const CUT = `[...document.querySelectorAll(".col *")].filter((e) => { const r = e.getBoundingClientRect(), own = [...e.childNodes].some((n) => n.nodeType === 3 && n.data.trim());
  return own && r.width && (r.right > innerWidth + 1 || r.left < 0 || (e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).textOverflow !== "ellipsis" && getComputedStyle(e).display !== "inline")); }).map((e) => e.innerText.slice(0, 40))`;

test("każdy przykład rozmowy i pracy rysuje się po ludzku, w 760 i 420 punktach, bez uciętych napisów", async () => {
  const want: Record<string, string> = { checking: "Getting ready", needs: "Waiting for files from MacBook Air", starting: "Getting ready", waiting: "Waiting for the Claude limit, until", asked: "Stopping the agent…",
    ready: "You took over. It's open in a terminal.", readyBusy: "You took over. It's open in a terminal.", readyClosed: "You took over. The terminal is closed.", done: "On its way back to MacBook Pro.", sent: "MacBook Air has it.",
    failed: "It was cut off too many times.", stopped: "Stopped from MacBook Pro.", untitled: "Work from a laptop", working: "working 10m MacBook Pro" };
  const works = Object.keys(sample("works")), sessions = Object.keys(sample("sessions"));
  assert.deepEqual(Object.keys(want).sort(), [...works].sort());
  const service = await open(sessions.filter((k) => k !== "superagent").map((k) => S(k, { id: `c:${k}-0000000`, title: `S ${k}`, at: "2026-12-25T13:10:00.000Z" })), works.map((k) => W(k, { id: k, title: k === "untitled" ? null : k, at: "2026-12-25T13:10:00.000Z" })));
  for (const width of [760, 420]) {
    await page.size(width, 1400);
    for (const k of works) assert.ok((await row(k === "untitled" ? "Work from a laptop" : k)).includes(want[k]!), `${k}: ${await row(k)}`);
    for (const k of sessions.filter((x) => x !== "superagent")) assert.ok(await row(`S ${k}`), k);
    assert.deepEqual(await page.eval(CUT), []);
  }
  assert.match(await row("S failed"), /The Claude limit is used up/);
  assert.match(await row("S elsewhere"), /Which sheet is the right one\? Open/);
  assert.match(await row("S permission"), /npm install Install the packages for Node 22 Allow Deny/);
  assert.equal(service.did("POST /api/focus").length, 0);
  assert.deepEqual(page.trouble, []);
});

test("klik w wiersz otwiera rozmowę raz, także przy dwóch szybkich, a powód odmowy stoi pod wierszem", async () => {
  const s = await open([S("working"), S("claudeApp"), S("codexOver", { at: "2026-12-25T13:00:00.000Z" }), S("done", { id: sample("posts").openBehind.body.id }), S("gone", { at: "2026-12-25T13:00:00.000Z" })]);
  const p = await page.hover("Website copy");
  assert.match(await row("Website copy"), /Open in Terminal/);
  await page.press(p.x, p.y); await sent(s, "open"); await page.press(p.x, p.y); // drugi klik już po odpowiedzi usługi
  await sleep(200);
  assert.equal(s.did("POST /api/focus").length, 1);
  await page.click("Image sizes"); await sent(s, "openClaude");
  await page.click("Monday totals"); await sent(s, "openChatGPT");
  await page.click("Launch captions"); await page.sees("It's open in another window on this computer.");
  const before = s.did("POST /api/focus").length;
  await page.click("Old banner"); await sleep(150); // nie ma czego otworzyć
  assert.equal(s.did("POST /api/focus").length, before);
});

test("zgoda i odpowiedzi idą z listy, wiersz zwija się dopiero po odpowiedzi i nie otwiera rozmowy", async () => {
  const s = await open([S("permission"), S("question")]);
  await page.click("Allow"); await sent(s, "allow");
  await page.sees("npm install", false);
  await quiet();
  await page.click("14 January"); await sent(s, "answer");
  await page.sees("Which date goes on the page?", false);
  assert.equal(s.did("POST /api/focus").length, 0);
  // Odmowa usługi: pytanie zostaje na miejscu.
  s.data.sessions = [S("permission", { ask: { ...S("permission").ask, request: "drugie-pytanie" } })];
  s.reply = (p) => (p.route === "POST /api/permission" ? { status: 409, reply: { ok: false, error: "changed" } } : undefined);
  await page.sees("npm install"); await quiet();
  await page.click("Deny"); await page.sees("That didn't work. Try again.");
  assert.equal(s.did("POST /api/permission").at(-1).allow, false);
  assert.match(await row("Node 22 upgrade"), /Allow Deny/);
});

test("własne słowa, wiele odpowiedzi i kilka części po kolei; komplet idzie raz", async () => {
  const option = (label: string) => ({ label, about: "" });
  const ask = { kind: "question", request: sample("posts").answerParts.body.requestId, parts: [
    { text: "Which page first?", multi: false, options: [option("Home"), option("Pricing")] },
    { text: "Which languages?", multi: true, options: [option("English"), option("Polish"), option("Czech")] },
    { text: "Who signs it off?", multi: false, options: [option("Ann")] }] };
  const s = await open([S("question", { ask })]);
  await page.sees("1 of 3"); await page.click("Home"); await page.sees("2 of 3"); await quiet();
  await page.click("English"); await page.click("Czech"); await quiet(); await page.click("Next"); await page.sees("3 of 3"); await quiet();
  await page.click("Back"); await page.sees("2 of 3"); await quiet();
  await page.click("English"); await page.click("Czech"); await quiet(); await page.click("Next"); await page.sees("3 of 3"); await quiet();
  assert.deepEqual(await page.eval(`[...document.querySelectorAll(".btn")].filter((b) => { const s = getComputedStyle(b); return s.paddingTop !== s.paddingBottom; }).map((b) => b.innerText)`), [], "napis w połowie wysokości przycisku");
  await page.click("Something else…"); await page.type("Something else"); await page.enter();
  await sent(s, "answerParts");
  assert.equal(s.did("POST /api/answer").length, 1);
  s.data.sessions = [S("question", { ask: { ...ask, request: "jedna-czesc-wiele", parts: [ask.parts[1]] } })];
  await page.sees("Which languages?"); await quiet();
  await page.click("Polish"); await quiet(); await page.click("Send");
  await until(() => JSON.stringify(s.did("POST /api/answer").at(-1).answers) === "[[1]]", "lista numerów");
  s.data.sessions = [S("question", { ask: { ...ask, request: "wlasne-slowa", parts: [ask.parts[0]] } })];
  await page.sees("Which page first?"); await quiet();
  await page.click("Something else…"); await page.type("Neither"); await page.click("Send");
  await until(() => s.did("POST /api/answer").at(-1).text === "Neither", "własne słowa");
});

test("kto czeka, jest zawsze rozwinięty: trzy naraz, ręcznie zwijany folder, stara rozmowa superagenta, długie polecenie", async () => {
  const long = Array.from({ length: 90 }, (_, i) => `rsync --archive --delete ./build/part-${i}/ /srv/website/part-${i}/${"x".repeat(i === 3 ? 400 : 0)}`).join("\n");
  const old = "2026-12-05T09:00:00.000Z";
  await open([S("permission", { ask: { ...S("permission").ask, text: long } }), S("question"), S("elsewhere"),
    ...[1, 2, 3, 4].map((i) => S("superagent", { id: `c:owl-000000${i}`, title: `Talk ${i}` })), S("superagent", { id: "c:owl-stara0", title: "Old question", state: "needs", at: old, ask: { ...S("question").ask, request: "stare-pytanie" } })], [], FOLDERS);
  for (const name of ["booking", "launch", "numbers", "Superagent"]) await page.click(name, name);
  await quiet();
  for (const title of ["Node 22 upgrade", "Launch page", "Weekly numbers", "Old question"]) assert.match(await row(title), /Allow|14 January|Open/, title);
  await page.size(420, 860);
  assert.deepEqual(await page.eval(CUT), []);
  const code = await page.eval(`(() => { const c = document.querySelector("code"), l = c.getBoundingClientRect(); return { all: c.textContent.length, scrolls: c.scrollHeight > c.clientHeight, inside: l.right <= innerWidth, tall: l.height, tab: c.tabIndex }; })()`);
  assert.deepEqual([code.all, code.scrolls, code.inside, code.tab], [long.length, true, true, 0]);
  assert.ok(code.tall < 300);
});

test("polecenie nie w całości: bez „Allow”, tylko „Open”", async () => {
  const s = await open([S("permission", { ask: { ...S("permission").ask, cut: true } })]);
  assert.match(await row("Node 22 upgrade"), /This is not all of it\. Open$/);
  await page.click("Open");
  await until(() => s.did("POST /api/focus").length === 1, "otwarcie");
});

test("praca z laptopa: przejęcie, oddanie, ponowne otwarcie i odesłanie", async () => {
  const s = await open([], [W("working")]);
  assert.ok(!(await page.text()).includes("Take over")); // jak w makiecie: najpierw kliknięcie w pracę
  await page.click("Finish the pricing page"); await page.click("Take over"); await sent(s, "take"); await page.sees("Stopping the agent…");
  s.data.works = [W("ready")]; await page.sees("It's open in a terminal."); await quiet();
  await page.click("Finish the pricing page"); // otwarte okno wychodzi na wierzch tą samą prośbą
  await until(() => s.did("POST /api/window/work").length === 2, "na wierzch");
  await page.click("Let it finish"); await sent(s, "finish"); await page.sees("Giving it back to the agent…");
  s.data.works = [W("working")]; await page.sees("Giving it back", false); await quiet(); await page.click("Finish the pricing page"); await page.sees("Take over");
  s.data.works = [W("readyClosed")]; await page.sees("The terminal is closed."); await quiet();
  await page.click("Open again"); await page.sees("Stopping the agent…");
  s.data.works = [W("asked")]; await sleep(400);
  s.data.works = [W("readyBusy")]; await page.sees("It's open in a terminal."); await quiet();
  await page.click("Send back"); await page.sees("The agent is still working. Sending back stops it now."); await quiet();
  await page.click("Cancel"); await page.sees("Sending back stops it now.", false);
  s.data.works = [W("ready")]; await sleep(400);
  await page.click("Send back"); await page.sees("Nothing changes there until you say yes."); await quiet();
  assert.ok(!s.did("POST /api/window/work").some((b) => b.do === "send"));
  await page.click("Send back"); await sent(s, "send"); await page.sees("Sending it back…");
  s.data.works = [W("done")]; await page.sees("On its way back to MacBook Pro."); await quiet();
  await page.click("Finish the pricing page"); await page.sees("All 14 page tests pass.");
  assert.deepEqual(page.trouble, []);
});

test("przejęcie, które się nie udało, i silnik, który milczy, są powiedziane wprost", async () => {
  const s = await open([], [W("asked")]);
  await page.sees("Stopping the agent…");
  s.data.works = [W("working")]; await page.sees("Couldn't take over. The agent goes on.");
  s.data.works = [W("asked")]; await page.sees("Stopping the agent…");
  s.data.works = [W("done")]; await page.sees("It has just finished.");
  s.data.works = [W("working")]; await page.sees("It has just finished.", false); await quiet(); await page.click("Finish the pricing page"); await quiet();
  s.reply = () => sample("errors").engine; await page.click("Take over"); await page.sees("The part that keeps your work isn't answering.");
  s.data.engine = { ...s.data.engine, ok: false }; await page.sees("Take over", false);
});

test("superagent: nowa rozmowa, pliki do przeczytania, powiązane notatki i przełącznik", async () => {
  const s = await open([S("superagent")]);
  await page.click("Superagent"); await page.click("Files"); await page.sees("Private notes: 3"); await quiet();
  await page.click("lately.md"); await page.sees("An old cookie broke the Safari login."); await quiet();
  await page.click("ann.md"); await page.sees("Does she also sign off the supplier list?"); await quiet();
  assert.ok(!(await page.text()).includes("An old cookie"));
  await page.click("Tom"); await page.sees("Tom builds the website."); await quiet();
  await page.click("how-we-write.md"); await page.sees("It isn't here any more.");
  await page.click("~/modularos-superagent"); await until(() => s.did("POST /api/window/show").some((x) => x.what === "files"), "folder superagenta"); await quiet();
  await page.click("Daily summaries"); await sent(s, "daily");
  await until(() => page.eval(`document.querySelector("[role=switch]").getAttribute("aria-checked") === "false"`), "wyłączone");
  s.data = { ...s.data, base: { files: [], private: 0, daily: true } }; await page.click("Tell me about your work"); await sent(s, "superagent"); await quiet();
  s.reply = () => sample("errors").rate; await page.click("Tell me about your work"); await page.sees("Try again in a minute.");
});

test("sama klawiatura wystarcza, a fokus widać na każdym przycisku", async () => {
  const s = await open([S("superagent"), S("permission"), S("question"), S("working")], [W("working")], { people: [person("asks"), person("lost"), person("quiet")] });
  await page.eval(`[...document.querySelectorAll(".nm")].find((b) => b.innerText === "Finish the pricing page").click()`);
  const seen: string[] = [];
  for (let i = 0; i < 40; i++) {
    await page.tab();
    const f = await page.eval(`(() => { const e = document.activeElement; if (e === document.body) return null; const ring = [e, e.closest(".row, .man")].some((x) => x && getComputedStyle(x).outlineStyle !== "none") || getComputedStyle(e.closest(".find") ?? e).boxShadow.includes("111, 106, 100"), r = e.getBoundingClientRect();
      return { name: e.getAttribute("aria-label") || e.innerText.trim(), ring, inside: r.top >= 0 && r.bottom <= innerHeight }; })()`);
    if (!f || (seen.length > 3 && f.name === seen[0])) break;
    assert.ok(f.ring && f.inside, `fokus na „${f.name}”`);
    seen.push(f.name);
  }
  for (const name of ["Superagent", "Find or ask", "Customize full view", "New agent", "Today", "People", "Tom", "Answer", "Kate", "Send again", "Peter", "Website copy", "Node 22 upgrade", "Allow", "Deny", "14 January", "Something else…", "Take over"]) assert.ok(seen.includes(name), `${name}: ${seen}`);
  const focus = (name: string) => page.eval(`[...document.querySelectorAll("button")].find((b) => b.innerText.trim() === ${JSON.stringify(name)}).focus()`);
  await focus("Website copy"); await page.enter(); await until(() => s.did("POST /api/focus").length === 1, "otwarcie klawiszem");
  await focus("Allow"); await page.enter(); await sent(s, "allow"); await page.sees("npm install", false);
  assert.equal(await page.eval("document.activeElement.innerText.trim()"), "Node 22 upgrade"); // fokus zostaje w tym wierszu
  await quiet(); await focus("Something else…"); await page.enter(); await page.type("Later"); await page.key("Escape"); await page.sees("14 January");
});

test("odświeżenie nie gubi fokusu, wpisywanego tekstu ani przewinięcia", async () => {
  const many = Array.from({ length: 30 }, (_, i) => S("working", { id: `c:wiele-${i}-000`, title: `Agent ${i}`, folder: `~/work/p${i}`, project: `p${i}`, at: new Date(NOW - i * 60_000).toISOString() }));
  const s = await open([...many, S("question", { at: "2026-12-25T13:03:30.000Z" })], [], { settings: { first: "newest" } });
  await page.click("Something else…"); await page.type("The 14"); await page.at(1, 1);
  const place = () => page.eval(`(() => { const e = document.activeElement; return { value: e.value, at: e.selectionStart, y: Math.round(e.getBoundingClientRect().top), scroll: document.querySelector(".scroll").scrollTop }; })()`);
  const was = await place();
  assert.ok(was.scroll > 0);
  for (let i = 0; i < 3; i++) {
    s.data.sessions = [S("permission", { id: `c:nowe-${i}-0000`, folder: `~/work/n${i}`, project: `n${i}`, title: `New ${i}` }), ...s.data.sessions.reverse()];
    await page.sees(`New ${i}`);
    await page.type("t");
  }
  const now = await place();
  assert.deepEqual([now.value, now.at, now.y], ["The 14ttt", 9, was.y]);
  assert.ok(now.scroll > was.scroll);
});

test("pod kursor nie wchodzi inny przycisk, a drugie kliknięcie w zmienione miejsce nic nie robi", async () => {
  const s = await open([S("permission")]);
  const ask = (i: number, at: string) => S("permission", { id: `c:kolejne-${i}-00`, folder: `~/work/n${i}`, project: `n${i}`, title: `New ${i}`, at, ask: { ...S("permission").ask, request: `prosba-nr-${i}` } });
  const p = await page.hover("Allow", "Node 22 upgrade");
  const under = () => page.eval(`(() => { const e = document.elementFromPoint(${p.x}, ${p.y}); return e.innerText + " / " + e.closest(".row")?.querySelector(".nm").innerText; })()`);
  for (let i = 0; i < 3; i++) { s.data.sessions = [...s.data.sessions, ask(i, "2026-12-25T13:19:50.000Z")]; await page.sees(`New ${i}`); assert.equal(await under(), "Allow / Node 22 upgrade"); }
  // Znikające wiersze nad kursorem też go nie ruszają, choć lista jest wtedy krótsza niż okno.
  s.data.sessions = [S("permission")]; await page.sees("New 0", false); assert.equal(await under(), "Allow / Node 22 upgrade");
  s.data.sessions = [S("permission"), ...[0, 1, 2].map((i) => ask(i, "2026-12-25T13:10:00.000Z"))]; await page.sees("New 2");
  await page.press(p.x, p.y); await page.sees("Node 22 upgrade"); await until(() => s.did("POST /api/permission").length === 1, "zgoda");
  s.data.sessions = s.data.sessions.slice(1);
  for (let i = 0; i < 6; i++) { await page.press(p.x, p.y); await sleep(30); }
  assert.deepEqual(s.did("POST /api/permission").map((b) => b.id), [S("permission").id]);
  assert.equal(s.did("POST /api/focus").length, 0);
  // Ten sam agent pyta już o co innego: klik wymierzony w poprzednie polecenie nie zgadza się na nowe.
  s.data.sessions = [S("permission", { ask: { ...S("permission").ask, request: "pierwsza" } })]; await page.sees("npm install");
  await quiet(); const q = await page.hover("Allow", "Node 22 upgrade");
  s.data.sessions = [S("permission", { ask: { ...S("permission").ask, request: "druga", text: "npm update" } })];
  await until(() => page.eval(`document.querySelector("code").textContent === "npm update"`), "nowe polecenie");
  await page.press(q.x, q.y); await sleep(150);
  assert.equal(s.did("POST /api/permission").length, 1);
});

test("zły tekst nic nie uruchamia i nic nie wychodzi poza usługę", async () => {
  const evil = `<img src=x onerror="window.bad=1"><script>window.bad=1</script>javascript:alert(1)`;
  const s = await open([S("permission", { title: evil, project: evil, folder: `~/work/${evil}`, ask: { kind: "permission", request: "r", tool: evil, text: evil, about: evil, cut: false } }), S("failed", { line: evil }),
    S("question", { ask: { kind: "question", request: "q", parts: [{ text: evil, multi: false, options: [{ label: evil, about: evil }] }] } })],
    [W("done", { title: evil, from: evil, said: evil })], { base: { files: [{ path: `people/${evil}.md`, title: evil, at: "2026-12-25" }], private: 0, daily: true } });
  s.notes[`people/${evil}.md`] = { ok: true, text: `# ${evil}\n\n${evil}`, sure: false, open: [evil], people: [{ path: evil, title: evil }], related: [] };
  await page.click("Superagent"); await page.click("Files");
  await page.eval(`[...document.querySelectorAll(".fi.in")][0].click()`); await page.sees("Not sure yet");
  await sleep(300);
  assert.equal(await page.eval("window.bad ?? null"), null);
  assert.equal(await page.eval(`document.querySelectorAll(".col img, .col script, .col a, .col iframe").length`), 0);
  assert.ok((await page.text()).includes(evil));
  assert.deepEqual(page.trouble, []);
});

test("milcząca usługa: lista gaśnie i sama wraca, także po restarcie i ze zużytym kodem", async () => {
  const s = await open([S("working"), S("permission")]);
  s.silent = true; await page.sees("modularOS isn't answering");
  assert.match(await page.text(), /The list is from \d\d:\d\d\./);
  assert.ok((await page.text()).includes("Website copy") && !(await page.text()).includes("Allow"));
  s.silent = false; await page.sees("modularOS isn't answering", false); await page.sees("Allow");
  s.forget(); s.data.sessions = [S("working", { title: "After the restart" })];
  await page.sees("After the restart");
  assert.ok(s.asked.includes("GET /window/enter"));
  assert.equal(await page.eval("location.href"), `http://127.0.0.1:${s.port}/window`); // kod nie zostaje w adresie
  await page.eval("sessionStorage.clear()");
  await page.send("Page.navigate", { url: "about:blank" });
  await page.send("Page.navigate", { url: `http://127.0.0.1:${s.port}/window#zuzyty` });
  await page.sees("After the restart");
});

test("milczenie widać też po przewinięciu w dół, a „Why?” zwija się drugim kliknięciem", async () => {
  const many = Array.from({ length: 40 }, (_, i) => S("working", { id: `c:wiele-${i}-000`, title: `Agent ${i}`, folder: `~/work/p${i}`, project: `p${i}` }));
  const s = await open(many, [], { delegate: { ready: false, why: "sign-in", allow: [] } });
  const bottom = () => page.eval(`document.querySelector(".scroll").scrollTop = 1e6`);
  const seen = (text: string) => page.eval(`(() => { const e = [...document.querySelectorAll(".tell")].find((x) => x.innerText.includes(${JSON.stringify(text)})); if (!e) return false; const r = e.getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; })()`);
  await page.click("Why?"); await page.sees("Open a terminal and sign in:"); await quiet();
  await page.click("Why?"); await page.sees("Open a terminal and sign in:", false);
  await bottom();
  s.data.engine = { ...s.data.engine, ok: false }; await page.sees("The part that keeps your work isn't answering."); await bottom();
  assert.equal(await seen("The part that keeps your work isn't answering."), true);
  s.silent = true; await page.sees("modularOS isn't answering"); await bottom();
  assert.equal(await seen("modularOS isn't answering"), true);
});

test("miejsce dodane pod kursorem znika samo, a lista wraca na górę", async () => {
  const s = await open([0, 1, 2].map((i) => S("permission", { id: `c:pusto-${i}-0000`, folder: `~/work/n${i}`, project: `n${i}`, title: `New ${i}`, at: `2026-12-25T13:1${i}:00.000Z`, ask: { ...S("permission").ask, request: `pusto-${i}` } })));
  const top = () => page.eval(`Math.round(document.querySelector(".group").getBoundingClientRect().top)`), room = () => page.eval(`parseFloat(document.querySelector(".col").style.marginTop || 0)`);
  const was = await top();
  await page.hover("Allow", "New 0");
  s.data.sessions = s.data.sessions.slice(0, 1); await page.sees("New 2", false);
  assert.ok(await room() > 0);
  await until(async () => await room() === 0 && await top() === was, "lista na miejscu", 5000);
});

test("notatka bez znaków Markdowna; niesprawdzona bez pytań mówi to jednym zdaniem", async () => {
  const s = await open([]);
  await page.click("Superagent");
  s.data.base = { ...s.data.base, files: [{ path: "tom.md", title: "Tom", at: "2026-12-25" }] };
  s.notes["tom.md"] = { ok: true, text: "# Tom\n\n**Tom** builds the [website](https://example.com/x), see [[people/ann|Ann]] and [[projects/shop]]. *Fast* snake_case_name 2 * 3 * 4\n\n| Day | Who |\n|---|:---:|\n| Monday | Ann |", sure: false, open: [], people: [], related: [] };
  await page.click("Files"); await page.sees("tom.md"); await quiet(); await page.click("tom.md"); await page.sees("I haven't checked this with you yet.");
  const text = await page.text(".doc");
  assert.ok(text.includes("Tom builds the website, see Ann and shop. Fast snake_case_name 2 * 3 * 4") && text.includes("Day · Who\nMonday · Ann"), text);
  assert.ok(!/Not sure yet|\*\*|\[\[|---/.test(text), text);
});

test("nikt nie ma zgody: własne komputery po nazwie z gotowym poleceniem; Tailscale wyłączony powiedziany wprost", async () => {
  const run = "~/.local/bin/modularos delegate allow nAbCdEf2CNTRL", s = await open([], [], { ...EMPTY, delegate: { ready: false, why: "nobody", allow: [{ name: "MacBook Pro", run }] } });
  await page.click("Superagent"); await page.click("Tell me about your work"); await sent(s, "superagent"); await page.click("Clear");
  await page.click("Why?"); await page.sees("MacBook Pro"); await page.sees(run);
  s.data = { ...s.data, delegate: { ready: false, why: "nobody", allow: [] } }; await page.sees("signed in as you");
  s.data = { ...s.data, delegate: { ready: false, why: "no-tailscale", allow: [] } }; await page.sees("Tailscale is off on this computer.");
  // Tailscale działa i czeka na zgodę: silnik podaje ten sam powód, ale „off” byłoby nieprawdą obok zdania w People.
  s.data = { ...s.data, people: { network: "needs-approval", tailscale: true, list: [] } }; await page.sees("Laptops can send work here once Tailscale is approved."); await page.sees("Tailscale is off", false);
  assert.ok(!(await page.text()).includes("Why?"));
});

test("bez ciasteczka i bez kodu: jedno zdanie i ani jednego przycisku", async () => {
  const s = await open([S("working")]);
  s.forget(); await page.eval("sessionStorage.clear()");
  await page.go(`http://127.0.0.1:${s.port}/window`);
  assert.equal((await page.text()).trim(), "Open modularOS to see your work.");
  assert.equal(await page.eval(`document.querySelectorAll("button").length`), 0);
});

test("zwykła przeglądarka tylko czyta, Mac nie przejmuje pracy z laptopa", async () => {
  const w = sample("window").browser, acting = /^(Allow|Deny|Open|Take over|Let it finish|Send back|Open again|Daily summaries|14 January|Something else…)$/;
  const s = await open([...w.sessions.map((x: any) => ({ ...x, wrote: x.at })), S("permission", { opens: null }), S("question", { opens: null })], [...w.works.map((x: any) => ({ ...x, wrote: x.at })), W("ready", { id: "aaaaaaaaaaaa" })], { in: "browser", can: { act: false, takeOver: false }, ...FOLDERS });
  await page.click("Files"); await page.sees("Private notes: 3"); await page.sees("sudo apt-get install -y gir1.2-webkit2-4.1");
  const labels = () => page.eval<string[]>(`[...document.querySelectorAll("button")].map((b) => b.getAttribute("aria-label") || b.innerText.trim())`);
  assert.deepEqual((await labels()).filter((l) => acting.test(l) || l.startsWith("New conversation")), []);
  assert.equal(await page.eval(`document.querySelectorAll("button.nm").length`), 0);
  await page.click("Website copy"); await sleep(150);
  assert.deepEqual(s.posts.map((p) => p.route), ["POST /api/window/enter"]);
  s.data = { ...structuredClone(sample("window").mac), settings: s.data.settings, people: null }; s.data.sessions.forEach((x: any) => { x.wrote = x.at; }); s.data.works.forEach((x: any) => { x.wrote = x.at; }); s.data.works.push(W("ready", { id: "bbbbbbbbbbbb" }));
  await page.sees("Allow");
  assert.deepEqual((await labels()).filter((l) => /Take over|Send back|Let it finish/.test(l)), []);
});

test("pusty komputer, brak programów, starszy silnik i laptopy, które nie mogą wysyłać", async () => {
  const s = await open([], [], EMPTY);
  await page.sees("Your agents show up here"); await page.click("Superagent"); await page.sees("No files yet. Tell me about your work."); await quiet(); await page.click("Clear");
  await page.click("Why?"); await page.sees("sudo apparmor_parser -r /etc/apparmor.d/bwrap");
  await page.click("Copy"); await until(async () => (await page.text()).includes("Copied") || (await page.eval("getSelection().toString()")).includes("bwrap"), "skopiowane albo zaznaczone");
  s.data = { ...s.data, delegate: { ready: false, why: null, allow: [] } }; await page.sees("Checking whether laptops can send work here.");
  s.data = { ...s.data, delegate: { ready: true, why: null, allow: [] }, can: { ...s.data.can, clients: [] } };
  await page.sees("Install Claude Code or Codex to see your agents here."); await page.sees("Laptops can't send", false);
  s.data = { ...sample("window").engineOld, settings: s.data.settings, people: null }; s.data.sessions = s.data.sessions.map((x: any) => ({ ...x, wrote: x.at })); await page.sees("Website copy");
  assert.ok(!/Files|No files/.test(await page.text()));
});

test("dopóki okno widać i ktoś czeka, usługa słyszy o tym co 5 s", async () => {
  const s = await open([S("permission")]);
  await until(() => s.did("POST /api/viewer").length === 2, "dwa odnowienia");
  const [first, second] = s.did("POST /api/viewer");
  assert.match(first.viewerId, /^window-[0-9a-f]{12}$/); assert.deepEqual(first, second); assert.equal(first.ready, true);
  s.data.sessions = [S("working")]; await page.sees("npm install", false);
  await sleep(100);
  const before = s.did("POST /api/viewer").length;
  await sleep(1300);
  assert.equal(s.did("POST /api/viewer").length, before);
});

test("500 rozmów w 60 folderach: pierwsza lista poniżej sekundy, odświeżenie bez zacięcia", async () => {
  const at = (i: number, shift = 0) => new Date(NOW - i * 20 * 60_000 - shift).toISOString();
  const all = (shift = 0) => Array.from({ length: 500 }, (_, i) => S(i % 40 ? "over" : "working", { id: `c:duzo-${i}-0000`, title: `Talk ${i}`, folder: `~/work/p${i % 60}`, project: `p${i % 60}`, at: at(i, shift) }));
  const s = await open(all(), [], FOLDERS);
  const first = await page.eval(`performance.getEntriesByName("first-contentful-paint")[0]?.startTime ?? 0`);
  assert.ok(first < 1000, `${first} ms`);
  assert.equal(await page.eval(`document.querySelectorAll(".group").length`), 61);
  await page.eval(`new PerformanceObserver((l) => (window.long ??= []).push(...l.getEntries().map((e) => e.duration))).observe({ entryTypes: ["longtask"] })`);
  for (let i = 1; i <= 3; i++) { s.data.sessions = all(i * 61_000); await sleep(500); }
  assert.deepEqual(await page.eval("(window.long ?? []).filter((ms) => ms > 100)"), []);
});
