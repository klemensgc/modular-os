/** Krok 9: log demona — same klasy zdarzeń, pola bez nowych linii i cudzysłowów, rotacja. */
import test from "node:test";
import assert from "node:assert/strict";
import { chmod, mkdir, mkdtemp, readFile, readdir, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { DockLogger, errorClass, formatLogLine, hardenLogFiles, logValue, routeConsole } from "./logger";

test("sanityzacja pól: nowa linia i cudzysłów → ?, długie przycięte, zły klucz i zdarzenie odrzucone", () => {
  assert.equal(logValue('a\nb"c'), "a?b?c");
  assert.equal(logValue("x".repeat(500)).length, 200);
  const line = formatLogLine(new Date(0), "host.hello", { hostId: 'h"\n', "bad key": "x", pid: 7, ok: true, none: null });
  assert.equal(line, "1970-01-01T00:00:00.000Z host.hello hostId=h?? pid=7 ok=true none=-\n");
  assert.match(formatLogLine(new Date(0), "evil\nevent"), / event\.invalid\n$/);
  assert.equal(errorClass(Object.assign(new Error("secret argv"), { code: "EADDRINUSE" })), "EADDRINUSE");
  assert.equal(errorClass(new TypeError("secret")), "TypeError");
});

test("rotacja przy progu 1 KB → dockd.log.1, zapis asynchroniczny w kolejności", async () => {
  const d = await mkdtemp(join(tmpdir(), "mc-log-"));
  const file = join(d, "dockd.log");
  const log = new DockLogger(file, { maxBytes: 1024, now: () => new Date(0) });
  for (let i = 0; i < 40; i++) log.log("tick", { i });
  await log.flush();
  const files = (await readdir(d)).sort();
  assert.deepEqual(files, ["dockd.log", "dockd.log.1"]);
  const cur = await readFile(file, "utf8");
  assert.ok(Buffer.byteLength(cur) <= 1024);
  assert.match(cur.trim().split("\n").at(-1)!, /tick i=39$/);
});

test("regresja review: routeConsole → tylko znacznik i klasa błędu, bez treści; przywracanie", () => {
  const events: string[] = [];
  const target = { log: () => undefined, info: () => undefined, warn: () => undefined, error: () => undefined } as unknown as Console;
  const origWarn = target.warn;
  const restore = routeConsole((e, f) => events.push(`${e} ${JSON.stringify(f)}`), target);
  target.warn("[mc dock] judge failed for", "abcd1234", "SEKRETNY prompt użytkownika");
  const e = Object.assign(new Error("ścieżka /Users/x/prywatne"), { code: "ETIMEDOUT" });
  target.error("cokolwiek z treścią", e);
  assert.deepEqual(events, ['console.warn {"tag":"mc dock"}', 'console.error {"tag":null,"err":"ETIMEDOUT"}']);
  assert.ok(!events.join("").includes("SEKRETNY") && !events.join("").includes("prywatne"));
  restore();
  assert.equal(target.warn, origWarn);
});

test("regresja review: hardenLogFiles — katalog logów 0700, pliki launchd 0600, przycięcie > maxBytes do .1", async () => {
  const dir = await mkdtemp(join(tmpdir(), "mc-hl-"));
  const logs = join(dir, "Logs");
  await mkdir(logs, { mode: 0o755 });
  await chmod(logs, 0o755);
  const out = join(logs, "dockd.stdout.log");
  await writeFile(out, "x".repeat(300), { mode: 0o644 });
  await chmod(out, 0o644);
  await hardenLogFiles({ logDir: logs, files: [out, join(logs, "brak.log")], maxBytes: 100 });
  assert.equal((await stat(logs)).mode & 0o777, 0o700);
  assert.equal((await stat(out)).mode & 0o777, 0o600);
  assert.equal((await stat(out)).size, 0);
  assert.equal((await readFile(`${out}.1`, "utf8")).length, 300);
  assert.equal((await stat(`${out}.1`)).mode & 0o777, 0o600);
  // ownDir:false (MC_DOCK_DIR — utwardza ensureDir) nie rusza katalogu.
  await chmod(logs, 0o755);
  await hardenLogFiles({ logDir: logs, files: [], ownDir: false });
  assert.equal((await stat(logs)).mode & 0o777, 0o755);
});

test("17.12: każda nazwa zdarzenia wpisana w kodzie usługi przechodzi wzór linii (inaczej cała linia = event.invalid)", async (t) => {
  // `glauka.work filed` (spacja) dawało w dzienniku `event.invalid facts=… bytes=…` przy archiwum pracy zamkniętej sesji.
  const root = process.env.MC_DAEMON_ROOT;
  if (!root) return t.skip("brak MC_DAEMON_ROOT (uruchom przez npm run test)");
  const files: string[] = [];
  const walk = async (d: string) => {
    for (const e of await readdir(d, { withFileTypes: true })) {
      const p = join(d, e.name);
      if (e.isDirectory()) await walk(p);
      else if (e.name.endsWith(".ts") && !e.name.endsWith(".test.ts")) files.push(p);
    }
  };
  await walk(join(root, "src"));
  assert.ok(files.length > 50);
  const bad: string[] = [];
  for (const f of files) {
    const src = await readFile(f, "utf8");
    for (const m of src.matchAll(/(?<![\w.])(?:this\.o\.|this\.deps\.|o\.|deps\.)?log\??\.?\(\s*"([^"\n]*)"/g)) {
      if (!/^[a-z][\w.-]{0,60}$/i.test(m[1]!)) bad.push(`${f.slice(root.length)}: ${m[1]}`);
    }
  }
  assert.deepEqual(bad, []);
  assert.doesNotMatch(formatLogLine(new Date(0), "glauka.work.filed", { facts: "secret", bytes: 631 }), /event\.invalid/);
});
