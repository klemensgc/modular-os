/** Skok do terminala agenta (KLIK: klik w agenta otwiera jego terminal).
 *  Czyste pomocniki dla `DockCore.focusAgent`, żeby sama ścieżka skoku w dock-core.ts została krótka:
 *
 *  - **Powód** (`JumpReason`): klasa wyniku dla widgetu, tablicy i menu paska — jedno zdanie przy odmowie, a nie
 *    jedno „No terminal” na wszystko. Trafia do odpowiedzi `POST /api/focus` jako `reason` i do dziennika demona.
 *  - **Karencja hosta** (`waitSteps`): host Obsidiana zrywa się i wraca w ~2 s (HOST-IDLE); skok w tym oknie nie
 *    kończy się od razu „gone”, tylko ponawia co `stepMs`, najwyżej `budgetMs` (domyślnie 3 s).
 *  - **Codex** (`codexThreadUrl`, `isCodexDesktop`): rozmowa aplikacji Codex (ChatGPT.app rejestruje schemat `codex`)
 *    otwiera się linkiem `codex://threads/<uuid>`; uuid = id sesji z hooków Codexa (= id wątku, nazwa pliku rollout).
 *    Format potwierdzony w kodzie aplikacji (trasa `localConversation`, walidacja uuid) i jednym otwarciem na żywo. Sesja Codexa z terminala (CLI) idzie zwykłą drogą terminala.
 *
 *  Dziennik demona (K0-32): `focus.jump kind=p|c|codex result=<wynik> reason=<powód> app=<klasa> waits=N ms=N` —
 *  bez id wiersza, nazwy sesji i ścieżek. */
import { execFile } from "node:child_process";
import { readdir, readFile, stat } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import type { SessionRec } from "../state";

/** Klasa wyniku skoku (pole `reason` odpowiedzi `/api/focus`). */
export type JumpReason =
  /** Terminal na wierzchu (wtyczka Obsidiana, Terminal.app, inna aplikacja-gospodarz). */
  | "terminal"
  /** Zamknięta sesja wznowiona w nowym terminalu Obsidiana (`claude -r`). */
  | "resumed"
  /** Rozmowa Codexa otwarta linkiem `codex://threads/<id>`. */
  | "codex-thread"
  /** Link nie zadziałał: aplikacja Codex tylko na wierzchu. */
  | "codex-app"
  /** Rozmowa aplikacji Claude otwarta linkiem `claude://code/continue?session=local_<id>`. */
  | "claude-thread"
  /** Nie ma zapisu tej rozmowy albo link nie zadziałał: aplikacja Claude tylko na wierzchu. */
  | "claude-app"
  /** Przebieg w tle, którego nie da się otworzyć (bez krótkiego id do `claude attach`). */
  | "background"
  /** Proces żyje w Obsidianie, ale jego terminala już nie ma (np. po przeładowaniu wtyczki). */
  | "terminal-closed"
  /** Brak zgody Automatyzacji na sterowanie Terminalem (osascript -1743). */
  | "automation"
  /** Host Obsidiana nie wrócił z karencji w czasie skoku. */
  | "reconnecting"
  /** Wznowienie niemożliwe: transkryptu albo folderu sesji już nie ma. */
  | "transcript-gone"
  /** Linux: rozmowa żyje w oknie, którego nie da się pewnie wyciągnąć na wierzch. */
  | "other-window"
  /** Peer guard odmówił otwarcia (klient rozpoznany jako agent — także aplikacja uruchomiona z powłoki agenta). */
  | "agent-caller"
  /** Nic do pokazania (nieznany wiersz, zamknięty terminal, sesja skończona). */
  | "no-terminal";

export const JUMP_REASONS: readonly JumpReason[] = [
  "terminal", "resumed", "codex-thread", "codex-app", "claude-thread", "claude-app", "background", "terminal-closed", "automation", "reconnecting",
  "transcript-gone", "other-window", "agent-caller", "no-terminal",
];

/** Ponawianie skoku w karencji hosta: `steps` prób co `stepMs` (razem ≈ budgetMs). */
export interface JumpWait {
  budgetMs: number;
  stepMs: number;
  sleep: (ms: number) => Promise<void>;
}

export const JUMP_WAIT_DEFAULT: JumpWait = {
  budgetMs: 3_000,
  stepMs: 250,
  sleep: (ms) => new Promise<void>((r) => { const t = setTimeout(r, ms); t.unref?.(); }),
};

export function waitSteps(w: JumpWait): number {
  return Math.max(0, Math.ceil(w.budgetMs / Math.max(1, w.stepMs)));
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** `codex://threads/<uuid>` — ta sama postać, którą aplikacja Codex sama buduje dla rozmowy lokalnej; null = id nie
 *  jest uuid (aplikacja i tak by go odrzuciła). */
export function codexThreadUrl(sessionId: string): string | null {
  return UUID_RE.test(sessionId) ? `codex://threads/${sessionId.toLowerCase()}` : null;
}

/** Sesja z aplikacji Codex (nie z CLI w terminalu): hook bez śladu terminala (MC_TERMINAL_ID, TERM_SESSION_ID,
 *  TERM_PROGRAM, tty) i bez pid z listy procesów. Codex CLI uruchomiony w terminalu zawsze niesie TERM_PROGRAM albo
 *  MC_TERMINAL_ID. */
export function isCodexDesktop(rec: Pick<SessionRec, "agent" | "pid" | "terminal"> | null | undefined): boolean {
  if (!rec || rec.agent !== "codex" || rec.pid) return false;
  const t = rec.terminal;
  return !t || (!t.mcTerminalId && !t.termSessionId && !t.termProgram && !t.tty);
}

/** Identyfikator pakietu aplikacji Codex (ChatGPT.app, `CFBundleIdentifier` = com.openai.codex). */
export const CODEX_BUNDLE_ID = "com.openai.codex";

/** Identyfikator pakietu aplikacji Claude (`/Applications/Claude.app`, `CFBundleIdentifier` sprawdzony 16.11). */
export const CLAUDE_BUNDLE_ID = "com.anthropic.claudefordesktop";

/** Link do rozmowy aplikacji Claude (C-7, sprawdzony na żywo na wersji 19.39161: otwiera wskazaną rozmowę). Aplikacja ma
 *  własny numer rozmowy (`local_…`), a sesję Claude Code zapisuje obok, w `claude-code-sessions/<konto>/<organizacja>/`.
 *  Czytane tylko przy kliknięciu. null = nie ma takiego zapisu: wtedy sama aplikacja na wierzch, bez zgadywania. */
export async function claudeThreadUrl(sessionId: string,
  root = join(homedir(), "Library/Application Support/Claude/claude-code-sessions")): Promise<string | null> {
  if (!UUID_RE.test(sessionId)) return null;
  const list = (dir: string) => readdir(dir).catch(() => [] as string[]);
  let best: { id: string; at: number } | null = null;
  for (const account of await list(root)) for (const org of await list(join(root, account))) {
    const dir = join(root, account, org);
    await Promise.all((await list(dir)).filter((n) => /^local_[\w-]+\.json$/.test(n)).map(async (n) => {
      try {
        const text = await readFile(join(dir, n), "utf8");
        if (!text.includes(sessionId)) return;
        const o = JSON.parse(text) as { sessionId?: unknown; cliSessionId?: unknown; lastActivityAt?: unknown };
        if (o.cliSessionId !== sessionId || typeof o.sessionId !== "string" || !/^local_[A-Za-z0-9-]{1,64}$/.test(o.sessionId)) return;
        const at = Number(o.lastActivityAt) || 0;
        if (!best || at > best.at) best = { id: o.sessionId, at };
      } catch {}
    }));
  }
  const found = best as { id: string } | null;
  return found && `claude://code/continue?session=${found.id}`;
}

/** Numery sesji Claude Code, które zna aplikacja Claude (te same zapisy co `claudeThreadUrl`, z pamięcią na plik). */
const threadFiles = new Map<string, { stamp: string; sid: string | null }>();
export async function claudeThreads(root = join(homedir(), "Library/Application Support/Claude/claude-code-sessions")): Promise<Set<string>> {
  const list = (dir: string) => readdir(dir).catch(() => [] as string[]);
  const out = new Set<string>();
  for (const account of await list(root)) for (const org of await list(join(root, account))) {
    const dir = join(root, account, org);
    await Promise.all((await list(dir)).filter((n) => /^local_[\w-]+\.json$/.test(n)).map(async (n) => {
      const file = join(dir, n);
      try {
        const st = await stat(file), stamp = `${st.size}:${st.mtimeMs}`;
        let hit = threadFiles.get(file);
        if (hit?.stamp !== stamp) {
          const sid = (JSON.parse(await readFile(file, "utf8")) as { cliSessionId?: unknown }).cliSessionId;
          threadFiles.set(file, hit = { stamp, sid: typeof sid === "string" ? sid : null });
        }
        if (hit.sid) out.add(hit.sid);
      } catch { /* zapis w toku albo inny kształt */ }
    }));
  }
  return out;
}

/** `open <url>` (LaunchServices: aplikacja-właściciel schematu na wierzch). */
export function openUrl(url: string): Promise<boolean> {
  return new Promise((resolve) => {
    try {
      execFile("/usr/bin/open", [url], { timeout: 5_000 }, (err) => resolve(!err));
    } catch { resolve(false); }
  });
}

/** `open -b <bundle>` — aplikacja na wierzch bez linku (fallback Codexa). */
export function openBundle(bundleId: string): Promise<boolean> {
  return new Promise((resolve) => {
    try {
      execFile("/usr/bin/open", ["-b", bundleId], { timeout: 5_000 }, (err) => resolve(!err));
    } catch { resolve(false); }
  });
}

/** Klasa aplikacji do dziennika (bez nazw spoza listy). */
export function appClass(app: string | null | undefined): string {
  return app === "obsidian" || app === "terminal" || app === "other" || app === "app" || app === "codex" || app === "claude" ? app : "-";
}
