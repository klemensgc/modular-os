/** Terminal systemowy na Linuksie: ta sama umowa co `terminal-app.ts` (WP-OKNO.md, punkt 4.3).
 *
 *  Nowe okno: pierwszy program terminala, jaki jest. Polecenie idzie osobnymi argumentami; jedyny tekst dla powłoki to
 *  stały `START`, który melduje usłudze numer procesu i terminal, a potem zamienia się w program rozmowy, więc po wyjściu
 *  z niego okno się zamyka. Brak meldunku = okna nie ma.
 *  Usługa działa poza pulpitem: adres ekranu bierze ze środowiska użytkownika systemd, a terminal uruchamia poza swoją
 *  grupą procesów, żeby przeżył jej restart.
 *  Okno na wierzch: tylko X11 i tylko wtedy, gdy wiadomo na pewno, które to okno; inaczej `hidden`. Gdy jeden program trzyma
 *  kilka okien albo kart, terminal rozmowy dostaje na chwilę niepowtarzalny tytuł: okno, które go pokaże, jest tym właściwym. */
import { execFile, spawn } from "node:child_process";
import { constants } from "node:fs";
import { randomBytes } from "node:crypto";
import { access, mkdtemp, open, readFile, rm } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import type { ProcInfo, ProcTable } from "./proc-table";
import type { FocusTabResult, OpenWindowResult, TerminalAppLike, TerminalRun } from "./terminal-app";
import WINDOWS_PY from "./linux-windows.py";

/** Kolejność z planu; przełącznik mówi programowi, że reszta to polecenie. */
export const LINUX_TERMINALS: readonly (readonly [string, readonly string[]])[] = [
  ["x-terminal-emulator", ["-e"]], ["gnome-terminal", ["--window", "--"]], ["kgx", ["--"]], ["ptyxis", ["--new-window", "--"]],
  ["konsole", ["-e"]], ["xfce4-terminal", ["-x"]], ["xterm", ["-e"]]];
const BIN_DIRS = ["/usr/local/bin", "/usr/bin", "/bin"];
/** $1 katalog meldunku, $2 folder rozmowy, potem `NAZWA=wartość`, `--` i program z argumentami. Usługa, która przestała
 *  czekać, usuwa katalog: spóźnione okno zamyka się wtedy samo i nic nie rusza drugi raz. */
const START = `printf '%s %s\\n' "$$" "$(tty)" > "$1/new" && mv "$1/new" "$1/at" || exit 1
cd -- "$2" || exit 1
shift 2
while [ "$1" != -- ]; do export "$1"; shift; done
shift
exec "$@"`;
const OPEN_MS = 10_000;
const PTS_RE = /^\/dev\/(pts\/\d{1,6})$/;

type Env = Record<string, string>;
type Exec = (file: string, args: string[], env?: Env) => Promise<string | null>;

export interface LinuxTerminalOptions {
  procs: () => Pick<ProcTable, "refresh" | "ancestors" | "onTty" | "childTtys"> | undefined;
  /** PATH z powłoki logowania; `~/.local/bin` stoi zawsze przed resztą. */
  path?: () => Promise<string | null>;
  env?: NodeJS.ProcessEnv;
  home?: string;
  dirs?: readonly string[];
  exec?: Exec;
  /** Dopisuje sekwencję do terminala. */
  tell?: (tty: string, text: string) => Promise<void>;
  openMs?: number;
  log?: (event: string, fields?: Record<string, string | number | boolean | null>) => void;
}

const defaultExec: Exec = (file, args, env) => new Promise((resolve) => {
  execFile(file, args, { timeout: 3000, killSignal: "SIGKILL", encoding: "utf8", ...(env ? { env } : {}) }, (err, out) => resolve(err ? null : String(out)));
});

/** Bez czekania: terminal wstrzymany przez Ctrl+S nie zatrzyma usługi. */
async function defaultTell(tty: string, text: string): Promise<void> {
  const f = await open(tty, constants.O_WRONLY | constants.O_NOCTTY | constants.O_NONBLOCK);
  try { await f.write(text); } finally { await f.close(); }
}

export class LinuxTerminal implements TerminalAppLike {
  readonly lastTcc = "ok" as const;
  private readonly env: NodeJS.ProcessEnv;
  private readonly home: string;
  private readonly exec: Exec;

  constructor(private readonly opts: LinuxTerminalOptions) {
    this.env = opts.env ?? process.env;
    this.home = opts.home ?? homedir();
    this.exec = opts.exec ?? defaultExec;
  }

  /** Środowisko pulpitu. Pod systemd (`INVOCATION_ID`) to z własnego procesu bywa sprzed logowania, więc liczy się
   *  środowisko użytkownika. null = nie ma ekranu. */
  async desktop(): Promise<Env | null> {
    let from: Env = this.env as Env;
    if (this.env.INVOCATION_ID || (!this.env.DISPLAY && !this.env.WAYLAND_DISPLAY)) {
      const text = await this.exec("systemctl", ["--user", "show-environment"]);
      from = Object.fromEntries((text ?? "").split("\n").map((l) => /^(\w+)=(?:\$'(.*)'|(.*))$/.exec(l)).filter((m) => m !== null).map((m) => [m[1]!, m[2] ?? m[3] ?? ""]));
    }
    if (!from.DISPLAY && !from.WAYLAND_DISPLAY) return null;
    const out: Env = { HOME: this.home, PATH: BIN_DIRS.join(":") };
    for (const src of [this.env as Env, from]) for (const [k, v] of Object.entries(src)) {
      if (v && (/^(?:DISPLAY|WAYLAND_DISPLAY|XAUTHORITY|DBUS_SESSION_BUS_ADDRESS|LANG|USER|LOGNAME|SHELL)$/.test(k) || /^XDG_\w+$/.test(k))) out[k] = v;
    }
    // Ekran wyłącznie z jednego źródła: stary adres z procesu usługi nie może zostać obok nowego.
    for (const k of ["DISPLAY", "WAYLAND_DISPLAY"]) if (!from[k]) delete out[k];
    return out;
  }

  private async program(): Promise<string[] | null> {
    for (const [name, flags] of LINUX_TERMINALS) for (const dir of this.opts.dirs ?? BIN_DIRS) {
      const file = join(dir, name);
      if (await access(file, constants.X_OK).then(() => true, () => false)) return [file, ...flags];
    }
    return null;
  }

  async openRun(run: TerminalRun): Promise<OpenWindowResult & { pid?: number }> {
    const fail = (error: "error" | "not-running" | "timeout", why: string) => { this.opts.log?.("linux-terminal.failure", { op: "open", error: why }); return { ok: false as const, error }; };
    const env = await this.desktop();
    const program = await this.program();
    if (!env || !program) return fail("not-running", env ? "no-program" : "no-desktop");
    if (!run.args[0]?.startsWith("/") || run.args.some((a) => a.includes("\0"))) return fail("error", "bad-run");
    const path = [join(this.home, ".local", "bin"), ...((await this.opts.path?.().catch(() => null)) ?? env.PATH!).split(":")].filter((d, i, all) => d && all.indexOf(d) === i).join(":");
    const pairs = Object.entries({ PATH: path, ...(run.env ?? {}) }).map(([k, v]) => `${k}=${v}`);
    const dir = await mkdtemp(join(tmpdir(), "mo-terminal-"));
    // Usługa pod systemd: osobny zakres, bo zwykłe dziecko zginęłoby razem z nią.
    const scope = this.env.INVOCATION_ID ? ["systemd-run", "--user", "--scope", "--quiet", "--collect", "--"] : [];
    const [file, ...args] = [...scope, ...program, "/bin/sh", "-c", START, "modularos", dir, run.cwd ?? this.home, ...pairs, "--", ...run.args];
    let failed = false;
    const child = spawn(file!, args, { env, cwd: this.home, detached: true, stdio: "ignore" });
    child.on("error", () => { failed = true; });
    child.on("exit", (code) => { if (code !== 0) failed = true; });
    child.unref();
    try {
      const until = Date.now() + (this.opts.openMs ?? OPEN_MS);
      for (;;) {
        const at = /^(\d+) (.*)$/m.exec(await readFile(join(dir, "at"), "utf8").catch(() => ""));
        if (at) {
          const tty = PTS_RE.test(at[2]!) ? at[2]! : null;
          return { ok: true, tty, pid: Number(at[1]) };
        }
        if (failed) return fail("error", "exit");
        if (Date.now() > until) return fail("timeout", "timeout");
        await new Promise((r) => setTimeout(r, 50));
      }
    } finally { await rm(dir, { recursive: true, force: true }).catch(() => undefined); }
  }

  openInNewWindow(shellCommand: string): Promise<OpenWindowResult> {
    return this.openRun({ cwd: null, args: ["/bin/sh", "-c", shellCommand] });
  }

  /** Czy na tym pulpicie da się wyciągnąć okno (na Wayland nie). */
  async raises(): Promise<boolean> {
    const env = await this.desktop();
    return !!env && !!(await this.windows(env));
  }

  /** Okna X11: numer, proces i tytuł. null = nie ma X11 albo menedżera okien, który prowadzi listę. */
  private async windows(env: Env): Promise<{ id: string; pid: number; name: string }[] | null> {
    if (!env.DISPLAY || env.WAYLAND_DISPLAY) return null;
    const out = await this.exec("python3", ["-I", "-c", WINDOWS_PY, "list"], env);
    if (!out?.startsWith("windows")) return null;
    return [...out.matchAll(/^(\d+) (\d+)(?: (.*))?$/gm)].map((m) => ({ id: m[1]!, pid: Number(m[2]), name: m[3] ?? "" }));
  }

  private async onTty(tty: string): Promise<{ procs: ProcInfo[]; chain: Set<number>; ttys: number }> {
    const table = this.opts.procs(), name = PTS_RE.exec(tty)?.[1];
    await table?.refresh({ fresh: true });
    const procs = name && table ? table.onTty(name) : [];
    const chain = new Set(procs.flatMap((p) => table!.ancestors(p.pid).map((a) => a.pid)));
    return { procs, chain, ttys: Math.max(0, ...[...chain].filter((p) => p > 1).map((p) => table!.childTtys(p))) };
  }

  async focusTab(tty: string): Promise<FocusTabResult> {
    const { procs, chain, ttys } = await this.onTty(tty);
    if (!procs.length) return "notfound";
    const env = await this.desktop();
    const own = ((env && await this.windows(env)) ?? []).filter((w) => chain.has(w.pid));
    const id = own.length === 1 && ttys === 1 ? own[0]!.id : own.length ? await this.byTitle(tty, own, env!) : null;
    if (!id) return "hidden";
    return (await this.exec("python3", ["-I", "-c", WINDOWS_PY, "raise", id], env!))?.trim() === "ok" ? "focused" : "hidden";
  }

  /** Okno, które ma tę kartę na wierzchu; null = karta jest schowana za inną. Poprzedni tytuł oddaje stos tytułów terminala,
   *  a w programie, który go nie prowadzi, tytuł zapamiętany z listy okien. */
  private async byTitle(tty: string, own: { id: string; name: string }[], env: Env): Promise<string | null> {
    const mark = `modularOS ${randomBytes(4).toString("hex")}`, tell = this.opts.tell ?? defaultTell;
    try {
      await tell(tty, `\x1b[22;0t\x1b]0;${mark}\x07`);
      const id = (await this.exec("python3", ["-I", "-c", WINDOWS_PY, "find", mark], env))?.trim() || null;
      await tell(tty, "\x1b[23;0t");
      const was = own.find((w) => w.id === id), left = was && (await this.exec("python3", ["-I", "-c", WINDOWS_PY, "gone", mark], env))?.trimEnd();
      if (left) { const [before, after] = left.split(mark) as [string, string]; await tell(tty, `\x1b]0;${was.name.slice(before.length, was.name.length - after.length)}\x07`); }
      return was ? id : null;
    } catch { return null; }
  }

  async listTabs() { return { ok: true as const, tabs: [] }; }
  async readTab() { return { ok: false as const, error: "notfound" as const }; }
  async sendToTab() { return "notfound" as const; }
  async probeTcc() { return "ok" as const; }
}

/** `xdg-open <adres>`: aplikacja, która obsługuje ten rodzaj linku. Sam `xdg-open` udaje powodzenie także wtedy, gdy nikt
 *  linku nie zna, dlatego najpierw pytanie o program (`linkHandled`). */
export async function openLink(terminal: LinuxTerminal, url: string, exec: Exec = defaultExec): Promise<boolean> {
  const env = await terminal.desktop();
  return !!env && await linkHandled(new URL(url).protocol.slice(0, -1), exec) && (await exec("xdg-open", [url], env)) !== null;
}

/** Folder w menedżerze plików. */
export async function openFolder(terminal: LinuxTerminal, args: string[], exec: Exec = defaultExec): Promise<boolean> {
  const env = await terminal.desktop();
  return !!env && (await exec("xdg-open", args, env)) !== null;
}

export async function linkHandled(scheme: string, exec: Exec = defaultExec): Promise<boolean> {
  return !!(await exec("xdg-mime", ["query", "default", `x-scheme-handler/${scheme}`]))?.trim();
}
