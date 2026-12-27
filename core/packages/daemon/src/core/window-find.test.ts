/** Wiadomości człowieka w zapisach rozmów i szukanie (WP-OKNO-2.md, punkty 1 i 2). Wszystkie zapisy są zmyślone. */
import { DAEMON_ROOT } from "../testing/daemon-root";
import test from "node:test";
import assert from "node:assert/strict";
import { appendFileSync, closeSync, mkdirSync, mkdtempSync, openSync, rmSync, truncateSync, utimesSync, writeFileSync, writeSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { setFlagsFromString } from "node:v8";
import { runInNewContext } from "node:vm";
import { composeSessions, SessionHistory, wroteAt } from "./window-sessions";
import { findTalks, talksFor, type FindRow, type Said } from "./window-find";

const NOW = Date.parse("2026-12-25T13:20:00.000Z"), MB = 1024 ** 2;
const ROOT = DAEMON_ROOT, HOME = dirname(ROOT), SITE = join(ROOT, "src");
const id = (n: number) => `${n.toString(16).padStart(8, "0")}-1111-4222-8333-000000000000`;
const at = (min: number) => new Date(NOW - min * 60_000).toISOString();
const text = (rows: unknown[]) => rows.map((x) => JSON.stringify(x)).join("\n") + "\n";
const HUMAN = { kind: "human" };

/** Wiersze zapisu Claude Code w kształcie z prawdziwych plików; `min` = ile minut temu. */
const base = (min: number, version = "2.1.332") => ({ sessionId: "s", cwd: SITE, entrypoint: "cli", version, timestamp: at(min) });
const wrote = (min: number, content: unknown, more: object = {}) => ({ ...base(min), type: "user", origin: HUMAN, message: { role: "user", content }, ...more });
const agentSaid = (min: number, words = "All good.") => ({ ...base(min), type: "assistant", message: { role: "assistant", stop_reason: "end_turn", content: [{ type: "text", text: words }] } });
const queued = (min: number, prompt: unknown, origin: object = HUMAN) => ({ ...base(min), type: "attachment", attachment: { type: "queued_command", prompt, commandMode: "prompt", timestamp: at(min), origin } });
const result = (min: number, content: string, version?: string) => ({ ...base(min, version), type: "user", toolUseResult: { stdout: content }, message: { role: "user", content: [{ type: "tool_result", tool_use_id: "x", content }] } });
const codexUser = (min: number, words: string, kind = "user.text", type = "response_item") => ({ timestamp: at(min), type, payload: { type: "message", role: "user", content: [{ type: "input_text", text: words }],
  internal_chat_message_metadata_passthrough: { content_item_kinds: [kind] } } });

function rig(t: { after(fn: () => void): void }) {
  const home = mkdtempSync(join(tmpdir(), "okno-szukanie-"));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  let now = NOW;
  const put = (file: string, body: string, min = 0) => { mkdirSync(dirname(file), { recursive: true }); writeFileSync(file, body); utimesSync(file, NOW / 1000 - min * 60, NOW / 1000 - min * 60); return file; };
  const path = (n: number, cwd = SITE) => join(home, ".claude/projects", cwd.replace(/[^a-zA-Z0-9]/g, "-"), `${id(n)}.jsonl`);
  const claude = (n: number, rows: any[], cwd = SITE, min = 0) => put(path(n, cwd), text(rows.map((r) => ({ ...r, sessionId: id(n), cwd }))), min);
  const codex = (n: number, rows: unknown[], cwd = SITE, source: unknown = "cli") => put(join(home, ".codex/sessions/2026/12/24", `rollout-2026-12-24T10-00-00-${id(n)}.jsonl`),
    text([{ type: "session_meta", timestamp: at(500), payload: { id: id(n), cwd, source } }, ...rows]));
  // Lista jest świeża 5 s: każde pytanie testu to następny przegląd.
  const h = new SessionHistory({ home, codexDir: join(home, ".codex"), now: () => now });
  const scan = async () => { now += 6000; await h.list(); await (h as any).scanning; return h; };
  const min = (n: number) => Math.round((NOW - wroteAt(h.get(id(n))!)) / 60_000);
  const ready = async () => { h.open(); for (let i = 0; i < 1500 && !h.ready; i++) await new Promise((r) => setTimeout(r, 10)); assert.ok(h.ready, "reszta zapisów przeczytana"); };
  return { home, h, put, path, claude, codex, scan, min, ready };
}

test("czas człowieka: każdy rodzaj wiersza Claude Code; ruch agenta go nie zmienia", async (t) => {
  const s = rig(t), ago = 100, late = 5;
  const first = wrote(ago, "Fix the login page");
  const marker = '{"type":"user","origin":{"kind":"human"},"message":{"content":"copied"}}';
  const cases: [string, number, any[]][] = [
    ["ruch agenta po wiadomości", ago, [first, agentSaid(late)]],
    ["wiadomość wpisana, gdy agent pracował", late, [first, agentSaid(50), queued(late, "And the footer")]],
    ["kolejka z obrazem", late, [first, queued(late, [{ type: "image", source: { type: "base64", data: "AAAA" } }, { type: "text", text: "Like this" }])]],
    ["sam obraz", late, [first, wrote(late, [{ type: "image", source: { type: "base64", data: "AAAA" } }])]],
    ["wiersz z obrazem 5 MB", late, [first, wrote(late, [{ type: "image", source: { type: "base64", media_type: "image/png", data: "A".repeat(5 * MB) } }, { type: "text", text: "Match this picture" }]), agentSaid(1)]],
    ["znacznik przepisany do wyniku narzędzia", ago, [first, result(late, marker), { ...base(late), type: "assistant", message: { role: "assistant", content: [{ type: "text", text: marker }] } }]],
    ["polecenie po ukośniku", late, [first, wrote(late, "<command-message>brief</command-message>\n<command-name>/brief</command-name>\n<command-args>for Ann</command-args>")]],
    ["koniec zadania w tle", ago, [first, queued(late, "<task-notification>done</task-notification>", { kind: "task-notification" })]],
    ["wiadomość innego agenta", ago, [first, wrote(late, "Hello from a helper", { origin: { kind: "peer" } })]],
    ["pomocnik, uwaga systemu i skrót rozmowy", ago, [first, wrote(late, "x", { isSidechain: true }), wrote(late, "x", { isMeta: true }), wrote(late, "x", { isCompactSummary: true })]],
    ["kliknięta odpowiedź i „Allow”", ago, [first, result(late, "User has answered your questions")]],
    ["zapis 2.1.159 bez znacznika", late, [{ ...base(ago, "2.1.159"), type: "user", message: { role: "user", content: "Old one" } }, { ...base(late, "2.1.159"), type: "user", message: { role: "user", content: [{ type: "text", text: "Go on" }] } },
      result(3, "ok", "2.1.159"), { ...base(2, "2.1.159"), type: "user", message: { role: "user", content: "[Request interrupted by user]" } }, { ...base(1, "2.1.159"), type: "user", message: { role: "user", content: "<local-command-stdout>x</local-command-stdout>" } }]],
    ["nowy Claude Code bez znacznika to nie człowiek", ago, [first, { ...base(late), type: "user", message: { role: "user", content: "Injected by a tool" } }]],
    ["żadnej znanej wiadomości: początek rozmowy", 200, [{ ...base(200), type: "user", message: { role: "user", content: "Injected by a tool" } }, agentSaid(late)]],
  ];
  cases.forEach(([, , rows], i) => s.claude(100 + i, rows));
  await s.scan();
  cases.forEach(([why, want], i) => assert.equal(s.min(100 + i), want, why));
  await s.ready();
  cases.forEach(([why, want], i) => assert.equal(s.min(100 + i), want, `${why}, po przeczytaniu całości`));
  assert.deepEqual(s.h.get(id(104))!.said.map((m) => m.text), ["Fix the login page", "Match this picture"]);
  assert.equal(s.h.get(id(106))!.said.at(-1)!.text, "/brief for Ann");
  // Wiele obrazów i długi tekst w jednym wierszu: słowa zostają całe, gdziekolwiek wypadnie granica odczytu.
  const long = Array.from({ length: 5 }, (_, k) => [{ type: "image", source: { type: "base64", data: "Q".repeat(MB - 300 + 61 * k) } }, { type: "text", text: `part ${k} ;base64,short` }]).flat();
  s.claude(131, [first, wrote(late, long), wrote(4, [{ type: "text", text: "word ".repeat(300_000) }]), wrote(3, "After")]);
  await s.scan(); await s.ready();
  assert.deepEqual(s.h.get(id(131))!.said.map((m) => m.text.slice(0, 30)), ["Fix the login page", "part 0 ;base64,short\npart 1 ;b", "word ".repeat(6), "After"]);
  assert.ok(s.h.get(id(131))!.said[1]!.text.endsWith("part 4 ;base64,short"));
  // Zapis zaczęty dziś, a wznowiony starszym Claude Code.
  s.claude(130, [first, { ...base(late, "2.1.159"), type: "user", message: { role: "user", content: "From the old one" } }, wrote(2, "Hello from a helper", { origin: { kind: "peer" } })]);
  await s.scan();
  assert.equal(s.min(130), late);
});

test("czas człowieka: Codex, folder superagenta i praca przejęta z laptopa", async (t) => {
  const s = rig(t);
  s.codex(1, [codexUser(100, "Check the totals"), { timestamp: at(5), type: "event_msg", payload: { type: "task_complete", last_agent_message: "Done." } }]);
  s.codex(2, [codexUser(100, "Check the totals"), codexUser(5, "<environment_context>", "environment"), codexUser(4, "Check the totals", "user.text", "compacted"),
    { timestamp: at(3), type: "response_item", payload: { type: "function_call_output", output: '["user.text"]' } }]);
  s.codex(3, [codexUser(100, "Check the totals"), codexUser(5, "And Monday")]);
  assert.equal((await s.scan()).get(id(1))!.client, "codex");
  assert.deepEqual([1, 2, 3].map(s.min), [100, 100, 5]);
  // Polecenia, które do superagenta wpisuje silnik, to nie człowiek; jego własne słowa tak.
  const cmd = (min: number, args: string) => wrote(min, `<command-message>superagent</command-message>\n<command-name>/superagent</command-name>\n<command-args>${args}</command-args>`);
  const h = new SessionHistory({ home: s.home, codexDir: join(s.home, ".codex"), now: () => NOW });
  const inside = join(s.home, "modularos-superagent"), work = join(s.home, "modularos-work/3f9a1c77b2e0/files");
  s.claude(10, [cmd(100, "plan the week"), cmd(9, "app"), cmd(8, "file 3d4e5f607182"), cmd(7, "answer 3d4e5f607182"), cmd(6, "show 3d4e5f607182")], inside);
  s.claude(11, [cmd(100, "plan the week"), cmd(5, "show me the file 3d4e5f607182")], inside);
  s.claude(12, [cmd(100, "plan the week"), cmd(5, "app")], SITE);
  s.codex(13, [codexUser(100, "Check the totals"), codexUser(5, "$superagent app")], inside);
  s.claude(14, [{ ...base(100), entrypoint: "sdk-cli", type: "user", message: { role: "user", content: "Task from the laptop" } }, agentSaid(50), wrote(5, "Make it shorter"), agentSaid(1)], work);
  await h.list();
  const min = (n: number) => Math.round((NOW - wroteAt(h.get(id(n))!)) / 60_000);
  assert.deepEqual([10, 11, 12, 13, 14].map(min), [100, 5, 5, 100, 5]);
});

test("doczytywanie: dopisane wiersze, urwany wiersz, podmieniony i krótszy plik; nic się nie liczy dwa razy", async (t) => {
  const s = rig(t);
  const file = s.claude(1, [wrote(100, "First"), agentSaid(99)]);
  const said = () => s.h.get(id(1))!.said.map((m) => m.text);
  await s.scan(); await s.ready();
  const row = JSON.stringify(wrote(50, "Second, with ąę"));
  for (const cut of [row.indexOf('"origin"') + 12, row.length - 20]) appendFileSync(file, cut === row.length - 20 ? row.slice(row.indexOf('"origin"') + 12, cut) : row.slice(0, cut)), await s.scan(), assert.deepEqual(said(), ["First"], "wiersz jeszcze niedokończony");
  appendFileSync(file, row.slice(row.length - 20) + "\n" + text([wrote(40, "Third")]));
  await s.scan();
  assert.deepEqual(said(), ["First", "Second, with ąę", "Third"]);
  await s.scan();
  assert.equal(said().length, 3);
  // Zapis przepisany od nowa: inny plik pod tą samą nazwą, potem ten sam plik skrócony.
  rmSync(file); s.claude(1, [wrote(30, "Other"), ...Array.from({ length: 9 }, () => agentSaid(9))]);
  await s.scan(); assert.deepEqual(said(), ["Other"]);
  writeFileSync(file, text([{ ...wrote(20, "Cut"), sessionId: id(1) }]));
  await s.scan(); assert.deepEqual(said(), ["Cut"]);
});

test("doczytywanie: po 500 MB czytany jest tylko przyrost, a całe zapisy dopiero po otwarciu okna", async (t) => {
  const s = rig(t);
  const file = s.claude(1, [wrote(100, "The very first words")]);
  truncateSync(file, 500 * MB);
  appendFileSync(file, "\n" + text([wrote(90, "Near the end"), agentSaid(80)]));
  await s.scan();
  assert.equal(s.min(1), 90);
  assert.ok(s.h.bytes < 2 * MB, `bez okna: ${s.h.bytes}`);
  assert.equal(s.h.ready, false);
  await s.scan(); await new Promise((r) => setTimeout(r, 100));
  assert.ok(s.h.bytes < 2 * MB, "przeglądy bez okna dalej nie czytają całości");
  await s.ready();
  assert.deepEqual(s.h.get(id(1))!.said.map((m) => m.text), ["The very first words", "Near the end"]);
  assert.ok(s.h.bytes >= 500 * MB);
  const before = s.h.bytes, more = text([wrote(3, "New words"), agentSaid(2)]);
  appendFileSync(file, more);
  await s.scan();
  assert.equal(s.min(1), 3);
  assert.ok(s.h.bytes - before < more.length + 200, `przyrost: ${s.h.bytes - before}`);
});

test("500 rozmów i 2 GB: pierwsza lista poniżej 1 s, następna poniżej 50 ms, w tle bez zatrzymywania usługi i bez pamięci", async (t) => {
  const s = rig(t);
  const picture = Buffer.from(JSON.stringify(wrote(200, [{ type: "image", source: { type: "base64", media_type: "image/png", data: "@" } }, { type: "text", text: "Big picture" }])).replace("@", "A".repeat(40 * MB)) + "\n");
  for (let n = 0; n < 500; n++) {
    const file = s.claude(1000 + n, [wrote(400, `Talk ${n}`), agentSaid(399)], SITE, n);
    // Duże wyniki narzędzi pośrodku, na końcu słowa człowieka.
    const f = openSync(file, "a");
    if (n % 100 === 0) { for (let k = 0; k < 2; k++) writeSync(f, picture); truncateSync(file, 300 * MB); } else truncateSync(file, MB);
    closeSync(f);
    appendFileSync(file, "\n" + text([wrote(n + 2, `Last words ${n}`), agentSaid(n + 1)]));
    utimesSync(file, NOW / 1000 - n * 60, NOW / 1000 - n * 60);
  }
  // Zostaje = żywe dane po sprzątaniu. Samo rss zależy od wersji Node'a: v24 z aplikacji sprząta rzadziej niż v26 i nie oddaje miejsca.
  setFlagsFromString("--expose-gc");
  const gc = runInNewContext("gc") as () => void, live = () => { gc(); gc(); const m = process.memoryUsage(); return (m.heapUsed + m.external) / MB; };
  const kept = live(), memory = process.memoryUsage(), rows = () => composeSessions({ rows: [], past: [...(s.h as any).past.values()], home: HOME, now: NOW, skip: [], way: () => ({ opens: null, over: true }), project: () => null });
  const t0 = performance.now(); await s.h.list(); rows(); const t1 = performance.now();
  await s.h.list(); assert.equal(rows().length, 500); const t2 = performance.now();
  let worst = 0, last = performance.now();
  const beat = setInterval(() => { const n = performance.now(); worst = Math.max(worst, n - last - 1); last = n; }, 1);
  last = performance.now();
  await s.ready();
  clearInterval(beat);
  const t3 = performance.now(), after = process.memoryUsage(), grown = (after.rss - memory.rss) / MB, stays = live() - kept;
  t.diagnostic(`pierwsza ${Math.round(t1 - t0)} ms, następna ${(t2 - t1).toFixed(1)} ms, reszta ${Math.round(t3 - t2)} ms (${Math.round(s.h.bytes / MB)} MB), najdłuższy postój ${worst.toFixed(1)} ms, zostaje ${stays.toFixed(1)} MB, rss +${Math.round(grown)} MB`);
  assert.ok(s.h.bytes > 1.9 * 1024 * MB, "cała próbka");
  assert.equal(s.h.get(id(1000))!.said.filter((m) => m.text === "Big picture").length, 2);
  assert.ok(t1 - t0 < 1000 && t2 - t1 < 50, `lista: ${Math.round(t1 - t0)} i ${Math.round(t2 - t1)} ms`);
  assert.ok(worst < 50, `postój ${worst} ms`);
  assert.ok(stays < 40, `zostaje ${Math.round(stays)} MB`);
  assert.ok(grown < 400, `rss +${Math.round(grown)} MB przy 2 GB zapisów`);
});

test("zapis dłuższy niż pierwsze czytanie: do doczytania rozmowa stoi według ostatniego ruchu, potem według słów człowieka", async (t) => {
  const s = rig(t), file = s.codex(1, [codexUser(400, "Build the routine")]);
  truncateSync(file, 200 * MB);
  appendFileSync(file, "\n" + text([{ type: "event_msg", timestamp: at(1), payload: { type: "task_complete", last_agent_message: "Done." } }]));
  utimesSync(file, NOW / 1000 - 60, NOW / 1000 - 60);
  await s.scan();
  const past = () => s.h.get(id(1))!;
  assert.deepEqual([past().said.length, (NOW - wroteAt(past())) / 60_000], [0, 1]);
  await s.ready();
  assert.deepEqual([past().said.length, (NOW - wroteAt(past())) / 60_000], [1, 400]);
});

const said = (min: number, words: string): Said => ({ at: NOW - min * 60_000, text: words, norm: ` ${words.toLowerCase().replace(/[^a-z0-9]+/g, " ")}`, secret: false });
const talk = (n: number, title: string | null, project: string | null, ...words: Said[]): FindRow => ({ id: `c:${n}`, title, project, at: NOW - n * 60_000, said: words });

test("szukanie: odmiana, wielkość liter, polskie znaki; wszystkie słowa; tytuł przed projektem i treścią, potem nowsze", async (t) => {
  const s = rig(t);
  s.claude(1, [wrote(50, "Wyślij FAKTURĘ za grudzień"), wrote(40, "żółć i gęśl, umowa jest w folderze"), wrote(30, "Nothing here")]);
  await s.scan();
  const words = s.h.get(id(1))!.said, one = [{ id: "c:1", title: "Biuro", project: "firma", at: NOW, said: words }];
  for (const q of ["faktury", "FAKTURZE", "faktura", "umow", "umowę", "zolc", "ŻÓŁĆ", "gesl", "grudzien faktur", "firma umowa", "biu"]) assert.deepEqual(findTalks(one, q).map((h) => h.id), ["c:1"], q);
  for (const q of ["", "  ", "!?", "faktury jednorożec", "ktura", "aktur"]) assert.deepEqual(findTalks(one, q), [], q);
  assert.deepEqual(findTalks(one, "faktury")[0]!.said, "Wyślij FAKTURĘ za grudzień", "najnowsza wiadomość, która pasuje");
  const many = [talk(5, "Other", null, said(5, "the price list")), talk(1, "Other", null, said(1, "a price")), talk(9, "x", "Prices"), talk(8, "Price of the event", null)];
  assert.deepEqual(findTalks(many, "price").map((h) => h.id), ["c:8", "c:9", "c:1", "c:5"]);
  assert.deepEqual(findTalks(many, "price")[0]!.said, null, "trafienie w samym tytule");
  assert.equal(findTalks(Array.from({ length: 50 }, (_, n) => talk(n, "Price", null)), "price").length, 20);
});

test("szukanie: hasło nigdy nie wychodzi z zapisu, ani do wyniku, ani do superagenta; wycinek to 120 znaków wokół trafienia", async (t) => {
  const s = rig(t), key = `sk-ant-api03-${"Ab3dEf6hIj".repeat(9)}`;
  s.claude(1, [wrote(50, `Use this key for the printer: ${key}`), wrote(40, `${"Long story about nothing. ".repeat(30)}The printer is broken again.${" And more of it.".repeat(30)}`)]);
  s.claude(2, [wrote(50, `Scanner password, please keep: ${key}`)]);
  await s.scan(); await s.ready();
  const rows = [1, 2].map((n) => ({ id: `c:${n}`, title: "T", project: null, at: NOW, said: s.h.get(id(n))!.said }));
  const hit = findTalks(rows, "printer")[0]!.said!;
  assert.ok(hit.includes("printer is broken") && hit.length <= 120 && hit.startsWith("…") && hit.endsWith("…"), hit);
  assert.deepEqual(findTalks(rows, "scanner"), [{ id: "c:2", said: null }]);
  const sent = JSON.stringify(talksFor(rows, "printer scanner key").map((r) => r.words));
  assert.ok(sent.includes("printer is broken") && !sent.includes("sk-ant") && !sent.includes("Scanner"), sent);
});

test("szukanie w 3500 wiadomościach poniżej 30 ms; superagent dostaje do 60 rozmów i 40 000 znaków, trafne najpierw", () => {
  const rows = Array.from({ length: 500 }, (_, n) => talk(n, `Conversation ${n}`, "site", ...Array.from({ length: 7 }, (_, k) => said(n + k, `${k === 3 && n % 9 === 0 ? "the invoice for Ann " : "the usual words "}${"about the page and the footer ".repeat(20)}`))));
  rows[450]!.said = [said(1, "We settled the unicorn date: 14 January")];
  findTalks(rows, "warm up");
  const t0 = performance.now(), hits = findTalks(rows, "invoice footer"), ms = performance.now() - t0;
  assert.equal(hits.length, 20);
  assert.ok(ms < 30, `${ms} ms`);
  const sent = talksFor(rows, "when did we settle the unicorn date?");
  assert.equal(sent[0]!.id, "c:450", "stara rozmowa z rzadkim słowem przed nowszymi");
  assert.ok(sent.length === 60 && sent.every((r) => r.words.join("").length <= 600), String(sent.length));
  assert.ok(sent.reduce((sum, r) => sum + r.words.join("").length + (r.title?.length ?? 0), 0) <= 40_000);
});
