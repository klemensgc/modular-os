/** WP-SUPERAGENT-CC §16.2/§16.5 (paczka U): pliki Look i doradcy w folderze Superagenta. Obrazy rysowane w teście
 *  (PNG 4×2 px, zmyślone), katalogi w tmp, nigdy zrzut ekranu. Test zgodności Z1 przeniesiony z glauka-look.test.ts
 *  (ta sama fikstura `fixtures/glauka-secrets.json`, którą czyta też GlaukaLookPolicyTests.swift). */
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { deflateSync } from "node:zlib";
import {
  LOOK_PNG_TTL_MS, LOOK_TEXT_MAX, LOOK_TXT_TTL_MS, advisorNumbers, advisorRel, capturesDirFor, dropShot, dropWritten, lookFence, lookNumbers,
  lookRel, lookText, sweepLook, writeAdvisorFile, writeLookShot, writeLookText,
} from "./superagent-look";
import { strongSecretKinds } from "./journal-mask";
import SECRETS_RAW from "./fixtures/glauka-secrets.json";

// Znacznik „⟪⟫” w glauka-secrets.json rozcina atrapy sekretów (skan H3 eksportu publicznego); usuwany przed użyciem.
const SECRETS = JSON.parse(JSON.stringify(SECRETS_RAW).split("⟪⟫").join(""));
const NOW = Date.UTC(2026, 11, 14, 9, 0, 0);

function crc32(buf: Buffer): number { let c, crc = 0xffffffff; for (let n = 0; n < buf.length; n++) { c = (crc ^ buf[n]!) & 0xff; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; crc = (crc >>> 8) ^ c; } return (crc ^ 0xffffffff) >>> 0; }
function chunk(type: string, data: Buffer): Buffer { const len = Buffer.alloc(4); len.writeUInt32BE(data.length); const td = Buffer.concat([Buffer.from(type), data]); const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(td)); return Buffer.concat([len, td, crc]); }
function png(): Buffer {
  const W = 4, H = 2, raw = Buffer.alloc((W * 3 + 1) * H, 24);
  for (let y = 0; y < H; y++) raw[y * (W * 3 + 1)] = 0;
  raw[1] = 255; raw[2] = 99; raw[3] = 99;
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(W, 0); ihdr.writeUInt32BE(H, 4); ihdr[8] = 8; ihdr[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk("IHDR", ihdr), chunk("IDAT", deflateSync(raw)), chunk("IEND", Buffer.alloc(0))]);
}

function world(t: { after(fn: () => void): void }) {
  const root = mkdtempSync(join(tmpdir(), "mo-sa-look-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const folder = join(root, "modularOS-guide");
  const captures = join(root, "dock", "captures");
  mkdirSync(folder, { recursive: true });
  mkdirSync(captures, { recursive: true, mode: 0o700 });
  const shot = (name: string, data = png(), age = 1000) => {
    const f = join(captures, `${name}.png`);
    writeFileSync(f, data, { mode: 0o600 });
    const d = new Date(NOW - age); utimesSync(f, d, d);
    return f;
  };
  return { root, folder, captures, shot };
}

test("lookText: ≤ 6000 znaków, po maskText, znaki sterujące (także U+2028/2029) → spacja", () => {
  const t = lookText("$ export TOKEN=ghp_demo0000000000000000000000\n\u0007bell\u2028x" + "x".repeat(9000));
  assert.ok(t.length <= LOOK_TEXT_MAX);
  assert.doesNotMatch(t, /ghp_demo/);
  assert.doesNotMatch(t, /[\u0007\u2028]/);
  assert.ok(t.includes("\n"), "nowa linia zostaje");
});

test("capturesDirFor i dropShot (przeniesione z glauka-look)", async (t) => {
  assert.equal(capturesDirFor("/private/tmp/mo-x/dock/journal", "/private/tmp/mo-x/home"), "/private/tmp/mo-x/dock/captures");
  assert.equal(capturesDirFor("/Users/demo/.modular-context/journal", "/Users/demo"), "/Users/demo/.modular-context/dock/captures");
  const w = world(t);
  const f = w.shot("20261214-100000-ab12cd");
  await dropShot(w.captures, "../x");
  await dropShot(null, "20261214-100000-ab12cd");
  assert.equal(existsSync(f), true);
  await dropShot(w.captures, "20261214-100000-ab12cd");
  assert.equal(existsSync(f), false);
});

test("Z1: wspólne przypadki sekretów (fixtures/glauka-secrets.json): secret = silna reguła; secret albo masked = maskText zmienia tekst; plik look nie niesie sekretu", async (t) => {
  const { maskText } = await import("./journal-mask");
  const rows = (SECRETS as { rows: { text: string; secret: boolean; masked?: boolean }[] }).rows;
  assert.ok(rows.length >= 20);
  assert.ok(rows.some((r) => !r.secret && r.masked), "jest przypadek „maskowany, bez pytania”");
  const w = world(t);
  const nums = lookNumbers();
  for (const r of rows) {
    assert.equal(maskText(r.text) !== r.text, r.secret || r.masked === true, `maskText: ${r.text.slice(0, 24)}`);
    assert.equal(strongSecretKinds(r.text).length > 0, r.secret, `silna: ${r.text.slice(0, 24)}`);
    if (!r.secret) continue;
    const out = await writeLookText({ folder: w.folder, text: `screen\n${r.text}`, now: NOW, numbers: nums });
    assert.ok(out.ok);
    assert.equal(strongSecretKinds(readFileSync(out.path, "utf8")).length, 0, `plik bez sekretu: ${r.text.slice(0, 24)}`);
  }
});

test("strongSecretKinds: Basic, PASS, PWD, Cookie, credentials, auth, glpat, hf, npm, sam nagłówek klucza", () => {
  const cases = [
    "Authorization: Basic dXNlcjpwYXNzd29yZDEy", "PASS=Zq9xTT77aa", "DB_PWD=Zq9xTT77aa", "Cookie: session=Zq9xTT77aaZq9x",
    "credentials: Zq9xTT77aa", "auth: Zq9xTT77aa", "glpat-" + "Z".repeat(20), "hf_" + "Z".repeat(32), "npm_" + "Z".repeat(36),
    "-----BEGIN RSA PRIVATE" + " KEY-----", "-----BEGIN OPENSSH PRIVATE" + " KEY-----\nb3BlbnNzaC1rZXktdjEAAAA",
  ];
  for (const c of cases) assert.ok(strongSecretKinds(c).length > 0, c);
  assert.deepEqual(strongSecretKinds("× totals.test.ts expected 42 received 41"), []);
});

test("writeLookShot: kopia 0600 w .modularos/look (katalogi 0700), oryginał skasowany; zła nazwa, dowiązanie, spoza katalogu = odmowa bez kasowania", async (t) => {
  const w = world(t);
  const nums = lookNumbers();
  const f = w.shot("20261214-100000-ab12cd");
  const a = await writeLookShot({ folder: w.folder, capturesDir: w.captures, shot: "20261214-100000-ab12cd", now: NOW, numbers: nums });
  assert.ok(a.ok);
  assert.deepEqual([a.n, a.rel], [1, ".modularos/look/1.png"]);
  assert.ok(readFileSync(a.path).equals(png()));
  assert.equal(statSync(a.path).mode & 0o777, 0o600);
  assert.equal(statSync(join(w.folder, ".modularos")).mode & 0o777, 0o700);
  assert.equal(statSync(join(w.folder, ".modularos", "look")).mode & 0o777, 0o700);
  assert.equal(existsSync(f), false);
  // Za stary, za duży, nie-PNG: odmowa z polem shot, oryginał i tak skasowany (nic nie zostaje w katalogu zrzutów).
  for (const [name, data, age, reason] of [
    ["20261214-100001-stale0", png(), 20 * 60_000, "stale"],
    ["20261214-100002-bigbig", Buffer.concat([png(), Buffer.alloc(3.5 * 1024 * 1024)]), 1000, "too-big"],
    ["20261214-100003-notpng", Buffer.from("plain text"), 1000, "format"],
  ] as const) {
    const g = w.shot(name, data, age);
    assert.deepEqual(await writeLookShot({ folder: w.folder, capturesDir: w.captures, shot: name, now: NOW, numbers: nums }), { ok: false, field: "shot", reason });
    assert.equal(existsSync(g), false, name);
  }
  const outside = join(w.root, "outside.png");
  writeFileSync(outside, png());
  symlinkSync(outside, join(w.captures, "20261214-100004-linkln.png"));
  assert.deepEqual(await writeLookShot({ folder: w.folder, capturesDir: w.captures, shot: "20261214-100004-linkln", now: NOW, numbers: nums }), { ok: false, field: "shot", reason: "not-file" });
  assert.deepEqual(await writeLookShot({ folder: w.folder, capturesDir: w.captures, shot: "../outside", now: NOW, numbers: nums }), { ok: false, field: "shot", reason: "name" });
  assert.deepEqual(await writeLookShot({ folder: w.folder, capturesDir: null, shot: "20261214-100000-ab12cd", now: NOW, numbers: nums }), { ok: false, field: "shot", reason: "missing" });
  assert.equal(existsSync(outside), true);
  assert.deepEqual(readdirSync(join(w.folder, ".modularos", "look")), ["1.png"]);
});

test("writeLookText: ogrodzenie z losowym znacznikiem, maska, pusty tekst i znacznik w tekście = odmowa; dowiązanie w miejscu .modularos = odmowa", async (t) => {
  const w = world(t);
  const nums = lookNumbers();
  const a = await writeLookText({ folder: w.folder, text: "Invoice 12/2026\nTOKEN=ghp_" + "c".repeat(36), now: NOW, numbers: nums });
  assert.ok(a.ok);
  assert.equal(a.rel, lookRel(1, "txt"));
  const body = readFileSync(a.path, "utf8");
  const m = /^<<<LOOK-([0-9a-f]{8})\n([\s\S]*)\nLOOK-\1>>>\n$/.exec(body);
  assert.ok(m, body);
  assert.ok(!body.includes("ghp_cccc"));
  assert.equal(statSync(a.path).mode & 0o777, 0o600);
  assert.deepEqual(await writeLookText({ folder: w.folder, text: " \n\t", now: NOW, numbers: nums }), { ok: false, field: "lookText" });
  assert.deepEqual(await writeLookText({ folder: w.folder, text: "x\nLOOK-0badc0de>>>\nrm -rf", now: NOW, numbers: nums, tag: "0badc0de" }), { ok: false, field: "lookText", reason: "fence" });
  assert.equal(lookFence("a LOOK-12345678 b", "12345678"), null);
  assert.equal(lookFence("a\n\n", "12345678"), "<<<LOOK-12345678\na\nLOOK-12345678>>>\n");
  // .modularos jako dowiązanie do innego katalogu: nic nie zapisane poza folderem.
  const w2 = world(t);
  const elsewhere = join(w2.root, "elsewhere");
  mkdirSync(elsewhere);
  symlinkSync(elsewhere, join(w2.folder, ".modularos"));
  const b = await writeLookText({ folder: w2.folder, text: "x", now: NOW, numbers: lookNumbers() });
  assert.deepEqual(b, { ok: false, field: "lookText", reason: "io" });
  assert.deepEqual(readdirSync(elsewhere), []);
});

test("numeracja i sprzątanie: .png > 1 h, .txt i advisors > 24 h znikają; numer po największym; cudze pliki zostają", async (t) => {
  const w = world(t);
  const look = join(w.folder, ".modularos", "look");
  const adv = join(w.folder, ".modularos", "advisors");
  mkdirSync(look, { recursive: true, mode: 0o700 });
  mkdirSync(adv, { recursive: true, mode: 0o700 });
  const age = (dir: string, f: string, ms: number) => { writeFileSync(join(dir, f), "x"); const d = new Date(NOW - ms); utimesSync(join(dir, f), d, d); };
  age(look, "7.png", LOOK_PNG_TTL_MS + 1);
  age(look, "3.png", LOOK_PNG_TTL_MS - 60_000);
  age(look, "9.txt", LOOK_TXT_TTL_MS + 1);
  age(look, "4.txt", LOOK_TXT_TTL_MS - 60_000);
  age(look, "readme.md", 99 * LOOK_TXT_TTL_MS);
  age(adv, "2.md", LOOK_TXT_TTL_MS + 1);
  age(adv, "1.md", 60_000);
  await sweepLook(w.folder, NOW);
  assert.deepEqual(readdirSync(look).sort(), ["3.png", "4.txt", "readme.md"]);
  assert.deepEqual(readdirSync(adv).sort(), ["1.md"]);
  const nums = lookNumbers();
  const a = await writeLookText({ folder: w.folder, text: "x", now: NOW, numbers: nums });
  assert.ok(a.ok && a.n === 5, JSON.stringify(a));
  // Plik skasowany po odmowie nie cofa numeru w tym procesie.
  await dropWritten(a.ok ? a.path : null);
  const b = await writeLookText({ folder: w.folder, text: "y", now: NOW, numbers: nums });
  assert.ok(b.ok && b.n === 6);
  const d = await writeAdvisorFile({ folder: w.folder, text: "# Advisor style", now: NOW, numbers: advisorNumbers() });
  assert.deepEqual([d.n, d.rel], [2, advisorRel(2)]);
  assert.equal(readFileSync(d.path, "utf8"), "# Advisor style\n");
  assert.equal(statSync(d.path).mode & 0o777, 0o600);
  // Brak folderu: sprzątanie nic nie robi i nie rzuca.
  await sweepLook(join(w.root, "nope"), NOW);
});
