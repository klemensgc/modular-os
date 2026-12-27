/** Terminal na Linuksie i różnice systemów. Program terminala jest udawany, więc test idzie na każdym systemie i niczego
 *  nie pokazuje na ekranie. Prawdziwy terminal i wyciąganie okna sprawdza próba na niewidocznym ekranie. */
import { test } from "node:test";
import assert from "node:assert/strict";
import { chmod, mkdir, mkdtemp, readFile, realpath, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { LinuxTerminal, linkHandled, openLink } from "./linux-terminal";
import { loginShell } from "./platform";
import { engineAppFile, engineDataDir } from "./core/engine-superagent";
import { codexResumeRun, openTerminal, resumeRun, runCommand, spawnRun, type TerminalAppLike } from "./terminal-app";
import { ProcTable, type ProcInfo } from "./proc-table";

const SID = "3f9c5d3b-9d4e-4c3b-8d88-4a5c6d7e8f90";

async function script(path: string, body: string): Promise<string> {
  await writeFile(path, `#!/bin/sh\n${body}\n`);
  await chmod(path, 0o755);
  return path;
}

/** Komputer z udawanym programem terminala; `rows` = okna X11 („numer proces”), `calls` = wywołania. */
async function machine(o: { terminal?: string | null; env?: NodeJS.ProcessEnv; rows?: () => string[]; raised?: boolean; procs?: ProcInfo[]; systemd?: string; openMs?: number } = {}) {
  const root = await realpath(await mkdtemp(join(tmpdir(), "mo-linux-")));
  const bin = join(root, "bin");
  await mkdir(bin);
  if (o.terminal !== null) await script(join(bin, "x-terminal-emulator"), o.terminal ?? `echo "$0 $1" >> "${root}/opened"; shift; exec "$@"`);
  const table = new ProcTable();
  (table as unknown as { procs: Map<number, ProcInfo> }).procs = new Map((o.procs ?? []).map((p) => [p.pid, p]));
  table.refresh = async () => undefined;
  const calls: string[][] = [];
  const t = new LinuxTerminal({
    procs: () => table, home: root, dirs: [bin], env: o.env ?? { DISPLAY: ":7", XAUTHORITY: "/run/x" }, openMs: o.openMs ?? 5000, path: async () => "/opt/tools:/usr/bin:/bin",
    exec: async (file, args) => {
      calls.push([file, ...args.filter((a) => a.length < 200)]);
      if (file === "systemctl") return o.systemd ?? "";
      if (args.at(-1) === "list") return ["windows", ...(o.rows?.() ?? [])].join("\n") + "\n";
      if (args.includes("raise")) return o.raised === false ? "no\n" : "ok\n";
      return null;
    },
  });
  return { root, bin, t, calls };
}

const proc = (pid: number, ppid: number, tty: string | null, command = "x"): ProcInfo =>
  ({ pid, ppid, pgid: pid, stat: "S", tty, elapsedSec: 5, command, args: command } as unknown as ProcInfo);

test("nowe okno: folder ze spacją, cudzysłowem i polskimi literami, argumenty co do znaku, ~/.local/bin pierwsze w PATH", async () => {
  const m = await machine();
  const cwd = join(m.root, `Zażółć "gęślą" 'jaźń' $HOME`);
  await mkdir(cwd);
  const out = join(m.root, "out");
  const claude = await script(join(m.root, "claude"), `{ pwd; for a in "$@"; do printf '<%s>\\n' "$a"; done; echo "$PATH"; echo "$MO_X"; } > "${out}.tmp"; mv "${out}.tmp" "${out}"`);
  const args = ["-r", SID, `it's "fine" $(touch ${m.root}/hacked)`, "", "a\nb"];
  const r = await m.t.openRun({ cwd, args: [claude, ...args], env: { MO_X: "1 2" } });
  assert.equal(r.ok, true);
  let text = "";
  for (let i = 0; i < 50 && !text; i++) { text = await readFile(out, "utf8").catch(() => ""); if (!text) await new Promise((x) => setTimeout(x, 20)); }
  assert.equal(text, [cwd, ...args.map((a) => `<${a}>`), `${m.root}/.local/bin:/opt/tools:/usr/bin:/bin`, "1 2", ""].join("\n"));
  await assert.rejects(readFile(join(m.root, "hacked")));
  assert.equal((await readFile(join(m.root, "opened"), "utf8")).trim().split("\n").length, 1, "jedno okno");
});

test("okno się nie otworzyło: brak ekranu, brak programu, program kończy się błędem, terminal milczy", async () => {
  const run = { cwd: null, args: ["/bin/echo"] };
  assert.deepEqual(await (await machine({ env: { HOME: "/x" } })).t.openRun(run), { ok: false, error: "not-running" });
  assert.deepEqual(await (await machine({ terminal: null })).t.openRun(run), { ok: false, error: "not-running" });
  assert.deepEqual(await (await machine({ terminal: "exit 3" })).t.openRun(run), { ok: false, error: "error" });
  assert.deepEqual(await (await machine({ terminal: "exit 0", openMs: 200 })).t.openRun(run), { ok: false, error: "timeout" });
  assert.deepEqual(await (await machine()).t.openRun({ cwd: null, args: ["claude"] }), { ok: false, error: "error" }, "program zawsze pełną ścieżką");
});

test("spóźnione okno po rezygnacji usługi nie uruchamia rozmowy", async () => {
  const m = await machine({ terminal: `shift; (sleep 0.6; "$@") & exit 0`, openMs: 200 });
  const mark = join(m.root, "ran");
  assert.equal((await m.t.openRun({ cwd: null, args: [await script(join(m.root, "p"), `touch "${mark}"`)] })).ok, false);
  await new Promise((r) => setTimeout(r, 1000));
  await assert.rejects(readFile(mark));
});

test("ekran pod systemd: tylko ze środowiska użytkownika, nigdy stary z procesu usługi", async () => {
  const m = await machine({ env: { INVOCATION_ID: "1", DISPLAY: ":99", LANG: "pl_PL.UTF-8" }, systemd: "WAYLAND_DISPLAY=wayland-0\nDBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1/bus\nPATH=/x\nGNOME=$'a b'\n" });
  const env = await m.t.desktop();
  assert.equal(env!.WAYLAND_DISPLAY, "wayland-0");
  assert.equal(env!.DISPLAY, undefined);
  assert.equal(env!.DBUS_SESSION_BUS_ADDRESS, "unix:path=/run/user/1/bus");
  assert.equal(env!.LANG, "pl_PL.UTF-8");
  assert.equal(await (await machine({ env: { INVOCATION_ID: "1", DISPLAY: ":99" } })).t.desktop(), null, "nikt nie jest zalogowany do pulpitu");
});

test("okno na wierzch: jedno okno terminala tak; karty, Wayland i brak pewności = hidden; nieznany terminal = notfound", async () => {
  const one = [proc(10, 1, null), proc(20, 10, "pts/3"), proc(21, 20, "pts/3")];
  const row = () => ["777 10", "888 55"];
  const m = await machine({ procs: one, rows: row });
  assert.equal(await m.t.focusTab("/dev/pts/3"), "focused");
  assert.deepEqual(m.calls.at(-1)!.slice(-2), ["raise", "777"]);
  assert.equal(await m.t.focusTab("/dev/pts/9"), "notfound");
  assert.equal(await m.t.focusTab("/dev/ttys003"), "notfound");
  assert.equal(await (await machine({ procs: one, rows: row, raised: false })).t.focusTab("/dev/pts/3"), "hidden");
  assert.equal(await (await machine({ procs: [...one, proc(30, 10, "pts/4")], rows: row })).t.focusTab("/dev/pts/3"), "hidden", "druga karta może być na wierzchu");
  assert.equal(await (await machine({ procs: one, rows: row, env: { WAYLAND_DISPLAY: "wayland-0", DISPLAY: ":0" } })).t.focusTab("/dev/pts/3"), "hidden");
  assert.equal(await (await machine({ procs: one, rows: () => [] })).t.focusTab("/dev/pts/3"), "hidden");
  assert.deepEqual([await m.t.raises(), await (await machine({ env: { WAYLAND_DISPLAY: "wayland-0" } })).t.raises()], [true, false]);
});

test("okno na wierzch: kilka okien jednego programu rozróżnia chwilowy tytuł, także po restarcie usługi; karta za inną kartą = hidden", async () => {
  const procs = [proc(10, 1, null), proc(20, 10, "pts/3"), proc(30, 10, "pts/4"), proc(40, 10, "pts/5")], titles = ["Terminal - Ania", "Terminal - Zakupy"], told: string[] = [];
  // Terminal pts/3 stoi w drugim oknie; pts/5 to karta za inną kartą. `stack` = program sam oddaje poprzedni tytuł.
  const desk = async (stack: boolean) => {
    const before = [...titles], m = await machine({ procs, rows: () => [`777 10 ${titles[0]}`, `888 10 ${titles[1]}`] });
    const at = (tty: string) => ({ "/dev/pts/3": 1, "/dev/pts/4": 0 })[tty];
    (m.t as any).opts.tell = async (tty: string, text: string) => {
      told.push(text);
      const i = at(tty), title = /\x1b\]0;(.*)\x07/.exec(text)?.[1];
      if (i !== undefined && title) titles[i] = `Terminal - ${title}`; else if (i !== undefined && stack && text.includes("[23;0t")) titles[i] = before[i]!;
    };
    const exec = (m.t as any).exec;
    (m.t as any).exec = async (file: string, args: string[], env: unknown) => {
      const [what, mark] = args.slice(-2), i = titles.findIndex((x) => mark && x.includes(mark));
      return what === "find" ? (i < 0 ? "" : `${["777", "888"][i]}\n`) : what === "gone" ? (i < 0 ? "" : `${titles[i]}\n`) : exec(file, args, env);
    };
    return m;
  };
  for (const stack of [true, false]) {
    const m = await desk(stack);
    assert.equal(await m.t.focusTab("/dev/pts/3"), "focused");
    assert.deepEqual(m.calls.at(-1)!.slice(-2), ["raise", "888"]);
    assert.equal(await m.t.focusTab("/dev/pts/4"), "focused");
    assert.deepEqual(m.calls.at(-1)!.slice(-2), ["raise", "777"]);
    assert.equal(await m.t.focusTab("/dev/pts/5"), "hidden");
    assert.deepEqual(titles, ["Terminal - Ania", "Terminal - Zakupy"], "tytuły wracają");
  }
  assert.equal(new Set(told.flatMap((x) => /modularOS \w+/.exec(x) ?? [])).size, 6, "za każdym razem inny znak");
});

test("linki: xdg-open tylko, gdy ktoś obsługuje ten rodzaj linku", async () => {
  const m = await machine();
  const seen: string[] = [];
  const exec = (handler: string) => async (file: string, args: string[]) => { seen.push([file, ...args].join(" ")); return file === "xdg-mime" ? handler : ""; };
  assert.equal(await openLink(m.t, `codex://threads/${SID}`, exec("\n")), false);
  assert.ok(!seen.some((s) => s.startsWith("xdg-open")));
  assert.equal(await openLink(m.t, `codex://threads/${SID}`, exec("codex.desktop\n")), true);
  assert.equal(seen.at(-1), `xdg-open codex://threads/${SID}`);
  assert.equal(await linkHandled("codex", exec("codex.desktop\n")), true);
});

test("Terminal.app dostaje to samo uruchomienie jako polecenie powłoki; Linux osobne argumenty", async () => {
  assert.equal(runCommand(resumeRun("/u/My Proj's", "/opt/c/claude", SID)!), `cd '/u/My Proj'\\''s' && '/opt/c/claude' -r ${SID}`);
  assert.equal(runCommand(codexResumeRun("/u/p", "/opt/c/codex", SID)!), `cd '/u/p' && '/opt/c/codex' resume ${SID}`);
  assert.equal(codexResumeRun("/u/p", "/opt/c/codex", "x; rm"), null);
  assert.equal(codexResumeRun("p", "/opt/c/codex", SID), null);
  assert.deepEqual(spawnRun("/u/p", "/b/claude", "claude", SID, "go; ls", null, "auto"), { cwd: "/u/p", args: ["/b/claude", "--session-id", SID, "--permission-mode", "auto", "go; ls"] });
  const got: unknown[] = [];
  const mac = { openInNewWindow: async (c: string) => { got.push(c); return { ok: true, tty: null }; } } as unknown as TerminalAppLike;
  const linux = { ...mac, openRun: async (r: unknown) => { got.push(r); return { ok: true, tty: null }; } } as unknown as TerminalAppLike;
  const run = resumeRun("/u/p", "/b/claude", SID)!;
  await openTerminal(mac, run);
  await openTerminal(linux, run);
  assert.deepEqual(got, [runCommand(run), run]);
});

test("powłoka logowania i katalog silnika na obu systemach", () => {
  assert.deepEqual(loginShell("darwin", () => "/bin/bash"), { path: "/bin/zsh", flags: "-lc" });
  assert.deepEqual(loginShell("linux", () => "/usr/bin/zsh"), { path: "/usr/bin/zsh", flags: "-ilc" });
  assert.deepEqual(loginShell("linux", () => "/usr/bin/fish"), { path: "/bin/bash", flags: "-ilc" }, "fish nie rozumie skryptów usługi");
  assert.deepEqual(loginShell("linux", () => "/usr/sbin/nologin"), { path: "/bin/bash", flags: "-ilc" });
  assert.deepEqual(loginShell("linux", () => { throw new Error(); }), { path: "/bin/bash", flags: "-ilc" });
  assert.equal(engineDataDir("/h", "darwin"), "/h/Library/Application Support/modularos-engine");
  assert.equal(engineDataDir("/h", "linux"), "/h/.local/state/modularos-engine");
  assert.ok(engineAppFile("/h").endsWith("/modularos-engine/app.json"));
});

test("tabela procesów: pts z Linuksa to okno terminala", () => {
  const t = new ProcTable();
  (t as unknown as { procs: Map<number, ProcInfo> }).procs = new Map([proc(10, 1, null, "/usr/bin/gnome-terminal-server"), proc(20, 10, "pts/3", "bash"), proc(21, 20, "pts/3", "claude")].map((p) => [p.pid, p]));
  const h = t.hostApp(21)!;
  assert.equal(h.app, "Terminal");
  assert.equal(h.tty, "/dev/pts/3");
});
