/** Ludzie i rozmowa z osobą w niewidocznym Chrome (WP-OKNO-2.md, punkty 4.2–4.4; ROZSTRZYGNIECIA 32, 33, 38, 40–42). */
import { after, before, beforeEach, test as nodeTest } from "node:test";
import assert from "node:assert/strict";
import { chromePath, FLAWS, Page, person, sample, Service, sleep, talk, until, win } from "./testing/stage";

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
const man = (name: string) => page.eval<string>(`[...document.querySelectorAll(".man")].find((r) => r.querySelector(".nm").innerText.trim() === ${JSON.stringify(name)})?.innerText.replace(/\\s+/g, " ") ?? ""`);
const names = () => page.eval<string[]>(`[...document.querySelectorAll(".man .nm")].map((e) => e.innerText)`);
const did = (s: Service, what: string) => s.did("POST /api/window/people").filter((b) => b.do === what);
const sent = (s: Service, key: string) => { const p = sample("sends")[key]; return until(() => s.posts.some((x) => x.route === p.route && (p.body === null || JSON.stringify(x.body) === JSON.stringify(p.body))), `wysłane ${key}`); };
/** Wiersz rozmowy w pełnym kształcie z punktu 4.3. */
const item = (more: any) => ({ ...sample("person").ann.items[3], draft: null, ...more });
const question = (id: string, text: string, more = {}) => item({ id, text, ...more });
const box = () => page.eval<string | null>(`document.getElementById("words")?.value ?? null`);
const attach = (name: string, size = 3) => page.eval(`(() => { const e = document.getElementById("file"), d = new DataTransfer(); d.items.add(new File(["x".repeat(${size})], ${JSON.stringify(name)})); e.files = d.files; e.dispatchEvent(new Event("change", { bubbles: true })); })()`);
test("każdy stan osoby mówi swoje zdanie, w 760 i 420 punktach, bez uciętych napisów i słabego kontrastu", async () => {
  const P = sample("people"), long = "We are signing with the supplier this afternoon and I still have two versions of the price list. ".repeat(4);
  const list = Object.keys(P).map((k) => person(k, { who: k, name: k, device: "Mac" }));
  list.push(person("asks", { who: "long", name: "Bernadetta Wiśniewska-Kowalczyk", needs: [{ ...P.asks.needs[0], text: long }] }), person("lost", { who: "longfile", name: "Longfile", last: { ...P.lost.last, why: null, text: "final-presentation-with-notes-for-the-board-and-the-partners-v12-really-final.key" } }));
  await open(list);
  const want: Record<string, RegExp> = { asks: /online Can you check the last five orders\? Answer$/, asksTwice: /ten or eleven\? Answer Where is the contract with the printer\? Answer$/, file: /Wants to send you photos\.zip Open$/, computer: /wants to write to you\. Anyone who uses it could\. Open$/,
    answered: /Answered your question$/, asked: /You asked: Which price list is current\?$/, sending: /^sending You asked: Which price list is current\?$/, old: /Ann Miller needs modularOS 3\.4\.0 to get this\./, accept: /^accept Waiting for accept to accept film\.mp4$/, lost: /could not be reached for 3 days\. Send again$/, yours: /^yours yours$/, shared: /^shared online$/, quiet: /^quiet online$/, away: /^away$/, Longfile: /^Longfile Not delivered: final-/ };
  assert.deepEqual(Object.keys(P).filter((k) => !want[k]), []);
  for (const width of [760, 420]) {
    await page.size(width, 1400);
    for (const [k, re] of Object.entries(want)) assert.match(await man(k), re);
    assert.deepEqual(await page.eval(FLAWS), []);
  }
  const tall = await page.eval(`Math.round([...document.querySelectorAll(".man")].find((m) => m.innerText.startsWith("Bernadetta")).querySelector(".q").getBoundingClientRect().height)`);
  assert.equal(tall, 63); // trzy linie, całość w rozmowie
  // Komputer nigdy nie ma sowy, człowiek zawsze.
  assert.deepEqual(await page.eval(`["computer", "shared", "yours", "asks"].map((k) => !!document.querySelector('[data-k="p:' + k + '"] .owl'))`), [false, false, false, true]);
  assert.deepEqual(page.trouble, []);
});

test("te same imiona dostają nazwisko, a ta sama nazwa także komputer", async () => {
  const same = (who: string, name: string, device: string) => person("quiet", { who, name, device });
  await open([same("a", "Ann Miller", "MacBook Pro"), same("b", "Ann Baker", "Mac mini"), same("c", "Tom Hall", "MacBook Air"), same("d", "Eva Lind", "iMac"), same("e", "Eva Lind", "Mac Studio")]);
  assert.deepEqual(await names(), ["Ann Baker", "Ann Miller", "Eva Lind · iMac", "Eva Lind · Mac Studio", "Tom"]);
});

test("„Others” przypięte na dole, lista przewija się w środku i nie zabiera okna; zwinięty nagłówek mówi, co czeka", async () => {
  await page.size(760, 860);
  const many = Array.from({ length: 40 }, (_, i) => person("quiet", { who: `w${i}`, name: `Person${String(i).padStart(2, "0")} X`, online: i % 3 === 0 }));
  const s = await open(many);
  const box = () => page.eval(`(() => { const r = (q) => document.querySelector(q)?.getBoundingClientRect(), all = [...document.querySelectorAll(".ppl > .hd")].pop().getBoundingClientRect(); return { share: r(".ppl").height / innerHeight, bottom: Math.round(all.bottom), scrolls: document.querySelector(".ls").scrollHeight > document.querySelector(".ls").clientHeight }; })()`);
  await page.sees("Others · 26"); assert.equal((await names()).length, 14);
  let b = await box(); assert.deepEqual([b.bottom, b.scrolls, b.share <= .461], [860, true, true]);
  await page.click("Others · 26"); await page.sees("Fewer"); assert.equal((await names()).length, 40);
  b = await box(); assert.deepEqual([b.bottom, b.scrolls, b.share <= .661 && b.share > .5], [860, true, true]);
  await quiet(); await page.click("Fewer"); await page.sees("Others · 26"); await quiet();
  await page.click("People"); await page.sees("Others", false);
  const head = async (people: any[], text: string) => { s.data = { ...s.data, people: { ...s.data.people, list: people } }; await until(async () => (await page.text(".ppl")).replace(/\s+/g, " ").trim() === text, `${text} zamiast ${await page.text(".ppl")}`); };
  await head([person("asks"), person("asksTwice"), person("answered")], "People · 2 need you"); await head([person("asks"), person("answered")], "People · 1 needs you");
  await head([person("answered"), person("lost")], "People · new answer"); await head([person("lost"), person("quiet")], "People · not delivered"); await head([person("quiet")], "People");
});

test("nikogo: zaproszenie do schowka; Tailscale wyłączony, wylogowany albo go nie ma: jedna linia, która mówi to samo, co system", async () => {
  const s = await open([]);
  await page.eval(`Object.defineProperty(navigator, "clipboard", { value: { writeText: (t) => { window.copied = t; return Promise.resolve(); } } })`);
  // Silnik widzi, że w sieci nie ma Maca nikogo innego.
  s.data = { ...s.data, people: { ...s.data.people, alone: true } }; await page.sees("No teammate's Mac in your network yet. Copy an invite"); await page.sees("No people yet.", false);
  s.data = { ...s.data, people: { ...s.data.people, alone: undefined } };
  await page.sees("No people yet."); await page.click("Copy an invite"); await page.sees("Copied");
  const invite = "Install https://github.com/klemensgc/modular-os and join my Tailscale network, so that we can ask each other through modularOS.";
  assert.equal(await page.eval("window.copied"), invite);
  // Schowek odmówił: zdanie do skopiowania ręcznie, od razu zaznaczone.
  await page.sees("Copy an invite"); await quiet();
  await page.eval(`navigator.clipboard.writeText = () => Promise.reject(new Error("nie"))`); await page.click("Copy an invite"); await page.sees(invite);
  assert.equal(await page.eval("getSelection().toString()"), invite);
  s.data = { ...s.data, people: sample("more").offline.people }; await page.sees("Tailscale is off. What you send goes out when it's back on.");
  await quiet(); await page.click("Open Tailscale"); await sent(s, "showTailscale");
  s.data = { ...s.data, people: { ...s.data.people, tailscale: false } }; await page.sees("Open Tailscale", false); await page.sees("Tailscale is off.");
  // Nikogo jeszcze nie ma: zainstalowany otwiera się jednym kliknięciem, a bez niego jest zdanie, po co on i skąd.
  s.data = { ...s.data, people: { network: "no-tailscale", tailscale: true, list: [] } }; await page.sees("goes out", false); await page.sees("Tailscale is off. Open Tailscale");
  s.data = { ...s.data, people: { network: "no-tailscale", tailscale: false, list: [] } }; await page.sees("To ask teammates, you both need Tailscale. Get Tailscale");
  assert.equal(await page.eval(`document.querySelector(".ppl a").href`), "https://tailscale.com/download"); assert.ok(!(await page.text(".ppl")).includes("offline"));
  // Tailscale działa, ale ktoś musi dopuścić ten komputer: przycisk by nie pomógł. Usługa mówi to samo na Linuksie.
  const waits = (what: string) => `Tailscale is waiting for approval. Ask whoever runs your team's network to approve this ${what}.`;
  s.data = { ...s.data, can: { ...s.data.can, takeOver: false }, people: { network: "needs-approval", tailscale: true, list: [] } }; await page.sees(waits("Mac")); await page.sees("Open Tailscale", false); await page.sees("Copy an invite", false);
  s.data = { ...s.data, can: { ...s.data.can, takeOver: true } }; await page.sees(waits("computer")); await page.sees("goes out", false);
  s.data = { ...s.data, people: { network: "needs-approval", tailscale: true, list: sample("more").offline.people.list } }; await page.sees(`${waits("computer")} What you send goes out after that.`);
  s.data = { ...s.data, people: null }; await page.sees("Tailscale", false); assert.equal(await page.eval(`document.querySelectorAll(".ppl").length`), 0);
});

test("„Open” oddaje prośbę superagentowi, „Send again” wysyła raz, a milczący silnik zostawia listę bez działających przycisków", async () => {
  const s = await open([person("file"), person("lost"), person("asks")]);
  await page.click("Open", "Martin"); await sent(s, "openRequest");
  await page.click("Send again"); await sent(s, "again"); assert.equal(did(s, "again").length, 1);
  s.reply = (p) => (p.body.do === "again" ? sample("fails").tooMany : undefined);
  await quiet(); await page.click("Send again"); await page.sees("Try again in a minute.");
  s.data = { ...s.data, engine: { ...s.data.engine, ok: false } }; await page.sees("The part that keeps your work isn't answering.");
  assert.deepEqual(await page.eval(`[...document.querySelectorAll(".ppl .btn, .ppl .link")].map((b) => b.disabled)`), [true, true, true]);
  assert.deepEqual(await names(), ["Martin", "Tom", "Kate"]);
});

test("rozmowa: co przyszło i co się stało z tym, co wyszło; otwarcie oznacza ją jako przeczytaną", async () => {
  const s = await open([person("answered"), person("quiet"), person("yours")]);
  s.talks.ann = sample("person").ann.items;
  await page.click("Ann"); await page.sees("Can I send it to the client today?");
  assert.deepEqual(did(s, "read")[0], { do: "read", who: "ann" });
  const text = (await page.text()).replace(/\s+/g, " ");
  assert.ok(text.includes("Which price list is current? The one from December. I'm sending the file too. Asked by your agent Open prices-december.pdf Show Can I send it to the client today?"), text);
  assert.equal(await box(), "Yes, please do."); // gotowy szkic stoi w pustym polu
  await page.click("Show"); await sent(s, "showFile"); await quiet();
  await page.click("Open"); await until(() => s.did("POST /api/focus").length === 1, "rozmowa agenta");
  assert.deepEqual(s.did("POST /api/focus")[0], { id: "c:1d7a3b1f-7b2c-4a1f-8b66-2e3a4b5c6d7e", resume: true });
  const mine = (state: string, more = {}) => item({ id: "m1", mine: true, text: "Is it ready?", state, ...more }), now = new Date(s.data.at);
  const line = async (items: any[], want: string) => { s.talks.ann = items; s.data = { ...s.data, people: { ...s.data.people, list: s.data.people.list.map((p: any) => (p.who === "ann" ? { ...p, last: { ...sample("people").asked.last, id: want } } : p)) } }; await until(async () => (await page.text(".chat .st")).trim() === want, `${want}, a jest: ${await page.text(".chat .st")}`); };
  now.setHours(9, 5);
  await line([mine("delivered", { shownAt: now.toISOString() })], "Shown in Ann's conversation, 09:05");
  await line([mine("delivered", { shownAt: "2026-12-20T10:00:00.000Z" })], "Shown in Ann's conversation, 20 Dec");
  await line([mine("delivered")], "On Ann's Mac"); await line([mine("approved")], "On its way"); await line([mine("closed")], "Ann closed it without an answer");
  await line([mine("sending", { why: "Ann Miller needs modularOS 3.4.0 to get this." })], "Ann Miller needs modularOS 3.4.0 to get this.");
  await line([mine("delivered", { kind: "file", text: "a.pdf" })], "In Ann's modularos-received"); await line([mine("undelivered", { why: "Not delivered: Ann's disk is full." })], "Not delivered: Ann's disk is full.");
  // Wiersz stoi pod ostatnią własną rzeczą, a pod starszą tylko, gdy nie doszła.
  await line([mine("delivered", { id: "m0" }), mine("undelivered", { id: "mx" }), mine("approved")], "Not delivered"); assert.deepEqual(await page.eval(`[...document.querySelectorAll(".chat .st")].map((e) => e.innerText.trim())`), ["Not delivered", "On its way"]);
  await quiet(); await page.click("Back"); await page.sees("Peter"); assert.equal(await page.eval("document.activeElement.innerText"), "Ann");
  await quiet(); await page.click("Peter"); await page.sees("Nothing yet. Ask Peter something or send a file."); await quiet(); await page.key("Escape");
  await page.sees("MacBook Air"); await quiet(); await page.click("MacBook Air"); await page.sees("Your other Mac. Send a file and it lands in modularos-received.");
  assert.equal(await page.eval(`document.getElementById("words").placeholder`), "Ask the superagent there…");
  assert.deepEqual(page.trouble, []);
});

test("pytanie i odpowiedź: jedno wysłanie, Shift+Enter to nowy wiersz, tekst zostaje, gdy się nie udało", async () => {
  const s = await open([person("asks"), person("answered")]);
  s.talks.tom = [question("0a1b2c3d4e5f", "Can you check the last five orders?")];
  await page.click("Ann"); await page.sees("Nothing yet"); await page.type("Which price list"); await page.send("Input.dispatchKeyEvent", { type: "keyDown", key: "Enter", code: "Enter", windowsVirtualKeyCode: 13, modifiers: 8, text: "\r" });
  assert.equal(await box(), "Which price list\n"); assert.equal(did(s, "ask").length, 0);
  await page.key("Backspace", "Backspace", 8); await page.type(" is current?"); await page.enter(); await page.enter(); await sent(s, "ask");
  await until(async () => await box() === "", "puste pole"); assert.equal(did(s, "ask").length, 1);
  await quiet(); await page.click("Back"); await quiet(); await page.click("Answer"); await page.sees("Can you check the last five orders?");
  assert.equal(await page.eval(`document.getElementById("words").placeholder`), "Answer Tom…");
  const fails = sample("fails"), said: [string, string][] = [["notSent", "Not sent: the text looks like it contains a password"], ["settled", "That one is already settled."], ["tooLong", "That's too long. Keep it under 4000 characters."], ["tooMany", "Try again in a minute."], ["unknown", "It isn't here any more."]];
  await page.type("Done, all five are paid.");
  for (const [key, text] of said) { s.reply = (p) => (p.body.do === "answer" ? fails[key] : undefined); await quiet(); await page.click("Send"); await page.sees(text); assert.equal(await box(), "Done, all five are paid.", key); }
  s.reply = (p) => { if (p.body.do === "answer") s.talks.tom!.push(item({ id: "r1", mine: true, re: p.body.id, text: p.body.text, state: "delivered" })); return undefined; };
  await quiet(); await page.click("Send"); await until(async () => await box() === "", "wysłane");
  // Następne słowa zaraz po odpowiedzi to nowe pytanie, a nie druga odpowiedź na to samo.
  await page.type("And the invoices?"); await page.enter(); await until(() => did(s, "ask").length === 2, "nowe pytanie"); await sent(s, "answer");
});

test("kilka pytań: odpowiedź idzie na kliknięte, a bez kliknięcia na najstarsze, i stoi nad polem, na które", async () => {
  const s = await open([person("asksTwice"), person("quiet")]);
  s.talks.julia = [question("1b2c3d4e5f60", "Is the demo at ten or eleven?"), question("2c3d4e5f6071", "Where is the contract with the printer?")];
  await page.eval(`[...document.querySelectorAll(".man .btn")][1].click()`); await page.sees("Answering: “Where is the contract with the printer?”");
  await page.type("In the blue folder."); await page.click("Send"); await until(() => did(s, "answer").length === 1, "odpowiedź"); assert.equal(did(s, "answer")[0].id, "2c3d4e5f6071");
  await quiet(); await page.click("Back"); await quiet(); await page.click("Julia"); await page.sees("Answering: “Is the demo at ten or eleven?”");
  // Zaczęta odpowiedź czeka na powrót, każda przy swojej osobie.
  await page.type("At ten"); await quiet(); await page.click("Back"); await quiet(); await page.click("Peter"); assert.equal(await box(), ""); await quiet(); await page.click("Back"); await quiet(); await page.click("Julia"); assert.equal(await box(), "At ten");
});

test("„Draft it” prosi o szkic i wstawia go, ale nigdy na miejsce tego, co człowiek wpisał w międzyczasie", async () => {
  const s = await open([person("asks")]), ask = (draft: string | null) => { s.talks.tom = [question("0a1b2c3d4e5f", "Can you check the last five orders?", { draft })]; s.data = { ...s.data, people: { ...s.data.people, list: [person("asks", { needs: [{ ...sample("people").asks.needs[0], text: `${draft}` }] })] } }; };
  s.talks.tom = [question("0a1b2c3d4e5f", "Can you check the last five orders?")];
  await page.click("Answer"); await page.sees("Draft it"); await quiet(); await page.click("Draft it"); await sent(s, "draft"); await page.sees("Drafting…");
  ask("All five are paid."); await until(async () => await box() === "All five are paid.", "szkic"); await page.sees("Draft it");
  s.reply = (r) => (r.body.do === "draft" ? sample("fails").tooMany : undefined); await page.click("Draft it"); await page.sees("Try again in a minute."); await page.sees("Draft it"); s.reply = () => undefined; await quiet();
  await page.click("Draft it"); await page.sees("Drafting…"); await until(() => did(s, "draft").at(-1).text === "All five are paid.", "prośba z tekstem z pola");
  await page.eval(`document.getElementById("words").focus()`); await page.type(" Me"); ask("Second draft."); await page.sees("Draft it"); await sleep(200);
  assert.equal(await box(), "All five are paid. Me");
});

test("plik: nazwa i rozmiar przed wysłaniem, bajty bez zmian, odmowa zostawia plik, „×” go zdejmuje", async () => {
  const s = await open([person("answered")]);
  await page.click("Ann"); await page.sees("Nothing yet"); await page.type("later");
  await attach("prices.pdf", 2400); await page.sees("2 KB"); assert.equal(await box(), null); await quiet();
  await page.click("Remove"); await page.sees("prices.pdf", false); assert.equal(await box(), "later");
  await attach("prices.pdf", 7); await page.sees("7 B"); await quiet(); await page.click("Send"); await until(() => s.did("POST /api/window/file?who=ann&name=prices.pdf").length === 1, "plik");
  assert.equal(s.did("POST /api/window/file?who=ann&name=prices.pdf")[0], "x".repeat(7)); await page.sees("prices.pdf", false); assert.equal(await box(), "later");
  s.reply = (p) => (p.route.includes("/file") ? sample("fails").secretFile : undefined);
  await attach(".env", 4); await page.sees(".env"); await quiet(); await page.click("Send"); await page.sees("Not sent: keys and passwords are never sent"); await page.sees(".env");
  s.reply = (p) => (p.route.includes("/file") ? sample("fails").noRoom : undefined); await quiet(); await page.click("Send"); await page.sees("There isn't enough free space on this computer.");
  // Nazwa ze znakami adresu dochodzi cała, a plik upuszczony na okno nie zastępuje strony.
  s.reply = () => undefined; await quiet(); await page.click("Remove"); await attach("a&b=ć?#.pdf"); await page.sees("a&b=ć?#.pdf"); await quiet(); await page.click("Send");
  await until(() => s.posts.some((p) => p.route === `POST /api/window/file?who=ann&name=${encodeURIComponent("a&b=ć?#.pdf")}`), "nazwa");
  assert.equal(await page.eval(`(() => { const e = new DragEvent("drop", { bubbles: true, cancelable: true }); document.body.dispatchEvent(e); return e.defaultPrevented; })()`), true);
});

test("wspólny komputer: prośba idzie do superagenta bez pola do pisania, a zgodę cofa „Stop”", async () => {
  const s = await open([person("computer", { who: "new-box", name: "new-box" }), person("shared")]);
  await page.click("new-box"); await page.sees("wants to write to you"); assert.equal(await box(), null); await quiet();
  assert.equal(await page.eval(`document.querySelectorAll(".chat .b").length`), 0, "prośba stoi raz, przy przycisku");
  await page.click("Open"); await until(() => s.did("POST /api/window/superagent").length === 1, "prośba"); assert.deepEqual(s.did("POST /api/window/superagent")[0], { id: "4e5f60718293" });
  await quiet(); await page.click("Back"); await quiet(); await page.click("studio-box"); await page.sees("Shared computer. Anyone who uses it can write to you.");
  await quiet(); await page.click("Stop"); await sent(s, "forget"); await page.sees("new-box");
});

test("odświeżenie nie gubi tekstu, fokusu ani miejsca w rozmowie i nie podsuwa innego „Answer” pod kursor", async () => {
  await page.size(760, 860);
  const s = await open([person("asks"), person("answered")]);
  s.talks.ann = Array.from({ length: 40 }, (_, i) => item({ id: `i${i}`, kind: i % 2 ? "question" : "answer", mine: i % 2 === 1, state: "answered", text: `Line ${i}` }));
  await page.click("Ann"); await page.sees("Line 39"); await page.type("Half a");
  const at = () => page.eval(`(() => { const c = document.querySelector(".chat"); return { top: Math.round(c.scrollTop), end: c.scrollHeight - c.scrollTop - c.clientHeight < 2, focus: document.activeElement.id, text: document.activeElement.value }; })()`);
  assert.equal((await at()).end, true);
  await page.eval(`document.querySelector(".chat").scrollTop = 200`);
  s.talks.ann = [...s.talks.ann, item({ id: "new", kind: "answer", text: "Fresh one" })]; s.data = { ...s.data, people: { ...s.data.people, list: [person("asks"), person("answered", { met: false })] } };
  await page.sees("Fresh one"); await page.type(" sentence");
  assert.deepEqual(await at(), { top: 200, end: false, focus: "words", text: "Half a sentence" });
  await quiet(); await page.click("Back"); await quiet();
  const p = await page.hover("Answer", "Tom"), under = () => page.eval(`(() => { const e = document.elementFromPoint(${p.x}, ${p.y}); return e.innerText + " / " + e.closest(".man")?.querySelector(".nm").innerText; })()`);
  const early = person("asksTwice", { needs: sample("people").asksTwice.needs.map((n: any) => ({ ...n, at: "2026-12-25T08:00:00.000Z" })) });
  s.data = { ...s.data, people: { ...s.data.people, list: [early, person("file", { needs: [{ ...sample("people").file.needs[0], at: "2026-12-25T07:00:00.000Z" }] }), person("asks"), person("answered")] } };
  await page.sees("Julia"); assert.equal(await under(), "Answer / Tom");
  s.data = { ...s.data, people: { ...s.data.people, list: [person("asks")] } }; await page.sees("Julia", false); assert.equal(await under(), "Answer / Tom");
  await quiet(); await page.press(p.x, p.y); await page.sees("Tom Baker");
});

test("ktoś nowy pyta, gdy kursor celuje w listę: część z ludźmi rośnie dopiero po chwili, nie zasłania przycisku", async () => {
  await page.size(760, 700);
  const ask = (i: number) => talk("permission", { id: `c:ask${i}`, session: `ask${i}`, title: `Ask ${i}`, ask: { ...sample("sessions").permission.ask, request: `r${i}` } });
  const s = await open([person("quiet")]);
  s.data = { ...s.data, sessions: [1, 2, 3, 4, 5].map(ask) }; await page.sees("Ask 5"); await quiet();
  const p = await page.hover("Allow", "Ask 5"), under = () => page.eval(`document.elementFromPoint(${p.x}, ${p.y}).closest(".row")?.querySelector(".nm").innerText ?? "ludzie"`), tall = () => page.eval(`document.querySelector(".ppl").offsetHeight`);
  const was = await tall();
  s.data = { ...s.data, people: { ...s.data.people, list: [person("asksTwice"), person("file"), person("asks"), person("quiet")] } }; await page.sees("Julia");
  assert.deepEqual([await under(), await tall()], ["Ask 5", was]);
  await page.at(1, 1); await until(async () => await tall() > was, "ludzie w pełnej wysokości", 6000);
});

test("zły tekst w imieniu, pytaniu, nazwie pliku i powodzie niczego nie uruchamia", async () => {
  const evil = `<img src=x onerror="window.bad=1"><script>window.bad=1</script>`, bad = (k: string, more: any) => person(k, { who: evil + k, name: evil, device: evil, ...more }), P = sample("people");
  const s = await open([bad("asks", { needs: [{ ...P.asks.needs[0], text: evil }] }), bad("file", { needs: [{ ...P.file.needs[0], text: evil }] }), bad("lost", { last: { ...P.lost.last, why: evil } }), bad("asked", { last: { ...P.asked.last, text: evil } })]);
  s.talks[`${evil}asks`] = [question("0a1b2c3d4e5f", `${evil} [link](javascript:alert(1)) https://example.com`), item({ id: "f", kind: "file", text: evil, state: "received", saved: true }), item({ id: "m", mine: true, text: evil, state: "undelivered", why: evil })];
  s.reply = (p) => (p.body.do === "answer" ? { status: 409, reply: { ok: false, error: "not-sent", note: evil } } : undefined);
  await page.click("Answer"); await page.sees("Show"); await attach(`${evil}.pdf`); await page.sees(`${evil}.pdf`); await quiet(); await page.click("Remove");
  await page.type("x"); await page.click("Send"); await page.sees(`Not sent: ${evil}`); await sleep(200);
  assert.equal(await page.eval("window.bad ?? null"), null);
  assert.equal(await page.eval(`document.querySelectorAll("#app img, #app script, #app a, #app iframe").length`), 0);
  assert.deepEqual(page.trouble, []);
});

test("sama klawiatura: do osoby, odpowiedź, plik i z powrotem", async () => {
  const s = await open([person("asks")]);
  s.talks.tom = [question("0a1b2c3d4e5f", "Can you check the last five orders?")];
  for (let i = 0; i < 15 && await page.eval("document.activeElement.innerText") !== "Answer"; i++) await page.tab();
  await page.enter(); await page.sees("Tom Baker"); assert.equal(await page.eval("document.activeElement.id"), "words"); await page.sees("Draft it");
  const seen: string[] = [];
  await page.type("Yes");
  for (let i = 0; i < 6; i++) { await page.tab(); seen.push(await page.eval(`document.activeElement.getAttribute("aria-label") || document.activeElement.innerText`)); }
  for (const name of ["File…", "Draft it", "Send", "Back"]) assert.ok(seen.includes(name), `${name}: ${seen}`);
  await page.key("Escape"); await page.sees("People"); assert.equal(await page.eval("document.activeElement.innerText"), "Tom");
});
