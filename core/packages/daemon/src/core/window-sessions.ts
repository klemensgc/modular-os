/** Jedna lista rozmów dla pełnego okna (WP-OKNO.md, punkt 3.2): Claude Code i Codex, żywe i zakończone.
 *
 *  Żywe wiersze daje tablica, zakończone zapisy rozmów na dysku (`~/.claude/projects`, `$CODEX_HOME/sessions`). Z każdego
 *  pliku czytany jest tylko początek i koniec (do ostatniej wiadomości człowieka, bo ona wyznacza kolejność), a wynik
 *  zostaje w pamięci do następnej zmiany pliku; pełny przegląd idzie w tle, więc odpowiedź na niego nie czeka (poza
 *  pierwszą). Resztę zapisów, potrzebną do szukania, czyta jeden czytelnik dopiero, gdy ktoś otworzy okno. Dokąd prowadzi klik, rozstrzyga `DockCore.windowWay`:
 *  ta sama decyzja, którą wykonuje `focusAgent`. */
import { open, readdir, stat, type FileHandle } from "node:fs/promises";
import { basename, join } from "node:path";
import { codexSource, openCodexFile } from "../codex-session-discovery";
import { parseTranscriptTail, transcriptPath } from "./claude-agents";
import { codexUserTexts } from "./codex-transcript";
import { isFallbackDockName, isTempDir, sessionTitle, stripLeadingPaths } from "./dock-model";
import type { DockAgent } from "./dock-server";
import { SUPERAGENT_FOLDERS } from "./guide-folder";
import { strongSecretKinds } from "./journal-mask";
import { beforeMark, humanIn, type Said } from "./window-find";
import { PERMISSION_COMMAND_MAX, type MinePermission, type MineQuestion, type MineQuestionPart, type MineTerminalQuestion } from "./mine";

export const WINDOW_HISTORY_MS = 30 * 24 * 3600_000;
export const WINDOW_SESSIONS_MAX = 500;
/** Przegląd plików nie częściej; żywe rozmowy i tak idą z tablicy. */
const SCAN_MS = 5_000;
const READERS = 24;
const HEAD = 64 * 1024;
const HEAD_MAX = 256 * 1024;
const TAIL_MAX = 1024 * 1024;
/** Tyle od końca wolno przeczytać bez otwartego okna, szukając ostatniej wiadomości człowieka (najdalsza zmierzona: 38 MB). */
const BACK_MAX = 64 * 1024 * 1024;
/** Kawałek czytelnika w tle. */
const REST = 4 * 1024 * 1024;
const UUID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
const CLAUDE_FILE = new RegExp(`^(${UUID})\\.jsonl$`, "i");
const CODEX_FILE = new RegExp(`^rollout-.*-(${UUID})\\.jsonl$`, "i");

export type WindowOpens = "terminal" | "claude-app" | "chatgpt-app" | "new-terminal";

/** Rozmowa z zapisu na dysku. */
export interface PastSession {
  sid: string; client: "claude" | "codex"; file: string; cwd: string; title: string | null; line: string | null;
  /** Ostatni ruch w rozmowie i ostatni zapis pliku. */
  at: number; mtime: number;
  /** Pierwszy wiersz zapisu i wiadomości człowieka, które już znamy. */
  start: number | null; said: readonly Said[];
  /** Dokąd od końca pliku doszło czytanie wiadomości; 0 = znamy wszystkie. */
  talk?: { readonly from: number };
  /** Zaczęta w aplikacji (Codex). */
  app: boolean;
  /** Przebieg bez człowieka (`claude -p`, `codex exec`) albo agent pomocniczy. */
  headless: boolean;
  /** Folder rozmowy istnieje, a Claude Code znajdzie z niego ten zapis. */
  resumable: boolean;
  /** Ostatnie narzędzie bez wyniku: o nie agent pyta w terminalu, gdy czeka na zgodę. */
  tool?: { name: string; input: Record<string, unknown> } | null;
}

/** `old` = zapis ma wiersze Claude Code, które nie zaznaczają człowieka. */
type Head = Pick<PastSession, "sid" | "client" | "cwd" | "app" | "headless" | "start"> & { first: string; old: boolean };
/** Wiadomości człowieka z bajtów od `from` do `to`; `from` = 0: znamy wszystkie. */
interface Talk { from: number; to: number; said: Said[] }
interface Cached { ino: number; size: number; mtime: number; head: Head | null; past: PastSession | null; talk: Talk | null }

const list = (dir: string): Promise<string[]> => readdir(dir).catch(() => []);
/** Ostatnia wiadomość człowieka, a bez niej początek rozmowy. Póki duży zapis nie jest doczytany, nie wiadomo, kiedy człowiek
 *  pisał: wtedy ostatni ruch, żeby pracujący agent nie spadł na chwilę do dnia, w którym rozmowa się zaczęła. */
export const wroteAt = (p: PastSession): number => lastSaid(p) || (began(p) ? p.start! : p.at);
const lastSaid = (p: PastSession): number => p.said.reduce((max, m) => Math.max(max, m.at), 0);
const began = (p: PastSession): boolean => !p.talk?.from && !!p.start;
/** `unwritten` = człowiek tu nie pisał (albo tego nie wiadomo) i `wrote` to początek rozmowy albo jej ostatni ruch; null = to jego wiadomość. */
export interface Wrote { wrote: string; unwritten: "started" | "moved" | null }
const wrote = (p: PastSession | null, at: number): Wrote => ({ wrote: new Date(p ? wroteAt(p) : at).toISOString(), unwritten: p && lastSaid(p) ? null : p && began(p) ? "started" : "moved" });
const records = (text: string): any[] => text.split("\n").flatMap((l) => { try { const o = JSON.parse(l); return o && typeof o === "object" ? [o] : []; } catch { return []; } });

async function pooled<T>(items: T[], run: (x: T) => Promise<void>): Promise<void> {
  let i = 0;
  await Promise.all(Array.from({ length: READERS }, async () => { while (i < items.length) await run(items[i++]!); }));
}

export class SessionHistory {
  private readonly files = new Map<string, Cached>();
  private past = new Map<string, PastSession>();
  private titles = new Map<string, string>();
  private scanning: Promise<void> | null = null;
  private scannedAt = 0;
  private opened = false;
  private resting = false;
  /** Bajty przeczytane w poszukiwaniu wiadomości człowieka (testy). */
  bytes = 0;

  constructor(private readonly o: { home: string; codexDir: string; now?: () => number }) {}

  get(sid: string): PastSession | null { return this.past.get(sid) ?? null; }

  /** Człowiek patrzy na okno: od teraz znamy też starsze wiadomości. */
  open(): void { this.opened = true; void this.rest(); }
  /** Wszystkie wiadomości są już w pamięci. */
  get ready(): boolean { return this.opened && this.scannedAt > 0 && ![...this.files.values()].some((c) => c.talk?.from); }

  /** Pierwsze pytanie czeka na przegląd; następne dostają ostatni wynik, a przegląd idzie w tle. */
  async list(): Promise<PastSession[]> {
    const now = (this.o.now ?? Date.now)();
    if (!this.scanning && now - this.scannedAt >= SCAN_MS) {
      this.scanning = this.scan(now).catch(() => undefined).finally(() => { this.scannedAt = (this.o.now ?? Date.now)(); this.scanning = null; });
    }
    if (!this.scannedAt) await this.scanning;
    return [...this.past.values()];
  }

  private async scan(now: number): Promise<void> {
    const claude = join(this.o.home, ".claude", "projects"), codex = join(this.o.codexDir, "sessions");
    const paths: string[] = [];
    const add = async (dir: string, name: RegExp) => { for (const n of await list(dir)) if (name.test(n)) paths.push(join(dir, n)); };
    await pooled(await list(claude), (d) => add(join(claude, d), CLAUDE_FILE));
    // Plik Codexa leży pod dniem pierwszej tury, więc rozmowa wznowiona wczoraj może być w starym folderze.
    for (const y of await list(codex)) for (const m of await list(join(codex, y))) for (const d of await list(join(codex, y, m))) await add(join(codex, y, m, d), CODEX_FILE);
    const found: { file: string; ino: number; size: number; mtime: number }[] = [];
    await pooled(paths, async (file) => {
      const st = await stat(file).catch(() => null);
      if (st?.isFile() && st.size && st.mtimeMs >= now - WINDOW_HISTORY_MS) found.push({ file, ino: st.ino, size: st.size, mtime: st.mtimeMs });
    });
    found.sort((a, b) => b.mtime - a.mtime);
    for (const o of records(await slice(join(this.o.codexDir, "session_index.jsonl"), 0, TAIL_MAX, true).catch(() => ""))) {
      if (typeof o.id === "string" && typeof o.thread_name === "string") this.titles.set(o.id, o.thread_name);
    }
    const folders = new Map<string, Promise<boolean>>();
    const isDir = (p: string) => { let r = folders.get(p); if (!r) folders.set(p, r = stat(p).then((s) => s.isDirectory(), () => false)); return r; };
    const next = new Map<string, PastSession>();
    let human = 0;
    const bufs: Buffer[] = [], work = join(this.o.home, "modularos-work");
    await pooled(found, async (f) => {
      if (human >= WINDOW_SESSIONS_MAX) return;
      const old = this.files.get(f.file);
      let c = old;
      if (!old || old.ino !== f.ino || old.size !== f.size || old.mtime !== f.mtime) {
        const head = old?.ino === f.ino && old.size <= f.size && old.head?.first ? old.head : await readHead(f.file, f.size).catch(() => null);
        const past = head && await this.read(f, head, now).catch(() => null);
        // Przejęta praca z laptopa zaczęła się bez człowieka, a potem pisze w niej człowiek.
        const buf = bufs.pop() ?? Buffer.allocUnsafe(TAIL_MAX);
        const talk = !head || (head.headless && !within(head.cwd, work)) ? null : await this.heard(f, head, old?.ino === f.ino && old.size <= f.size ? old.talk : null, buf).catch(() => null);
        bufs.push(buf);
        if (past && talk) { past.said = talk.said; past.talk = talk; }
        c = { ino: f.ino, size: f.size, mtime: f.mtime, head, past, talk };
        this.files.set(f.file, c);
      }
      const p = c!.past;
      if (!p) return;
      p.resumable = (p.client === "codex" || transcriptPath(p.cwd, p.sid).endsWith(join(basename(join(f.file, "..")), basename(f.file)))) && await isDir(p.cwd);
      const title = p.client === "codex" ? this.titles.get(p.sid) : null;
      if (title) p.title = title;
      if ((next.get(p.sid)?.mtime ?? 0) < p.mtime) next.set(p.sid, p);
      if (!p.headless) human++;
    });
    for (const file of this.files.keys()) if (!found.some((f) => f.file === file)) this.files.delete(file);
    this.past = next;
    if (this.opened) void this.rest();
  }

  private speaker(head: Head) { return { client: head.client, old: head.old, own: superagentFolder(this.o.home, head.cwd) !== null }; }

  /** Od końca pliku do ostatniej wiadomości człowieka; gdy plik urósł, tylko to, co doszło. */
  private async heard(f: { file: string; size: number }, head: Head, known: Talk | null, buf: Buffer): Promise<Talk> {
    const h = await open(f.file, "r");
    try {
      if (known) {
        const r = await humanIn(h, known.to, f.size, f.size, buf, this.speaker(head));
        this.bytes += f.size - known.to;
        known.said.push(...r.said);
        known.to = r.to;
        return known;
      }
      const talk: Talk = { from: f.size, to: f.size, said: [] };
      for (let bytes = HEAD; talk.from > 0 && !talk.said.length && f.size - talk.from < BACK_MAX; bytes = Math.min(bytes * 4, TAIL_MAX)) {
        await this.back(h, f.size, head, talk, bytes, buf);
      }
      return talk;
    } finally { await h.close(); }
  }

  /** Następny kawałek w stronę początku pliku. */
  private async back(h: FileHandle, size: number, head: Head, talk: Talk, bytes: number, buf: Buffer): Promise<void> {
    const last = talk.from === size, from = Math.max(0, talk.from - bytes);
    const r = await humanIn(h, from, talk.from, size, buf, this.speaker(head));
    this.bytes += talk.from - from;
    if (last) talk.to = r.to;
    talk.said.unshift(...r.said);
    talk.from = r.from;
  }

  /** Reszta zapisów do początku: jeden plik naraz, najnowsze najpierw. */
  private async rest(): Promise<void> {
    if (this.resting) return;
    this.resting = true;
    const buf = Buffer.allocUnsafe(REST);
    try {
      for (;;) {
        const next = [...this.files].filter(([, c]) => c.talk?.from).sort((a, b) => b[1].mtime - a[1].mtime)[0];
        if (!next) return;
        const [file, { head, talk, size }] = next;
        const h = await open(file, "r").catch(() => null);
        // Plik zniknął albo zmienił się pod ręką: zostaje to, co znamy.
        try { while (h && talk!.from > 0) await this.back(h, size, head!, talk!, REST, buf); } catch { /* jak wyżej */ } finally { talk!.from = 0; await h?.close(); }
      }
    } finally { this.resting = false; }
  }

  private async read(f: { file: string; size: number; mtime: number }, head: Head, now: number): Promise<PastSession> {
    const { first, old: _, ...facts } = head;
    const out: PastSession = { ...facts, file: f.file, mtime: f.mtime, title: first || null, line: null, at: f.mtime, said: [], resumable: false };
    if (head.headless) return out;
    for (let bytes = HEAD; ; bytes *= 4) {
      const text = await slice(f.file, Math.max(0, f.size - bytes), bytes, f.size > bytes);
      const got = head.client === "claude" ? claudeTail(text, f.mtime, now) : codexTail(text);
      if (got.title) out.title = got.title;
      if (got.at) out.at = got.at;
      out.line = got.line; out.tool = got.tool ?? null;
      // Nową rozmowę mógł wznowić starszy Claude Code.
      if (head.client === "claude") for (const [, v] of text.matchAll(/"version":"([\d.]+)"/g)) head.old ||= beforeMark(v);
      if ((got.at && got.line) || bytes >= Math.min(TAIL_MAX, f.size)) return out;
    }
  }
}

/** Kawałek pliku od `from`; `cut` = pierwszy wiersz jest ucięty. */
async function slice(file: string, from: number, bytes: number, cut: boolean): Promise<string> {
  const f = await open(file, "r");
  try {
    const { buffer, bytesRead } = await f.read(Buffer.alloc(bytes), 0, bytes, from);
    const text = buffer.toString("utf8", 0, bytesRead);
    return cut && from > 0 ? text.slice(text.indexOf("\n") + 1) : text;
  } finally { await f.close(); }
}

async function readHead(file: string, size: number): Promise<Head | null> {
  const codex = CODEX_FILE.exec(basename(file)), sid = (codex ?? CLAUDE_FILE.exec(basename(file)))![1]!.toLowerCase();
  if (codex) await (await openCodexFile(file)).close(); // tylko zwykły plik, bez dowiązań
  for (let bytes = HEAD; ; bytes *= 4) {
    const text = await slice(file, 0, bytes, false);
    const all = records(text), last = bytes >= Math.min(HEAD_MAX, size);
    const meta = codex ? (all[0]?.type === "session_meta" ? all[0].payload : null) : all.find((o) => typeof o.cwd === "string" && o.sessionId);
    if (typeof meta?.cwd === "string" && meta.cwd) {
      const from = codex ? codexSource(meta) : null;
      const headless = codex ? !from || from === "subagent" : meta.isSidechain === true || /^sdk-/.test(meta.entrypoint ?? "");
      const first = codex ? codexFirst(all) : parseTranscriptTail(text, 0).firstUser || (last ? commandWords(all) : "");
      if (first || headless || last) return { sid, client: codex ? "codex" : "claude", cwd: meta.cwd, app: from === "desktop", headless, start: Date.parse(all.find((o) => typeof o.timestamp === "string")?.timestamp) || null,
        old: !codex && beforeMark(all.find((o) => typeof o.version === "string")?.version), first: plain(stripLeadingPaths(first)) ?? "" };
    }
    if (last) return null;
  }
}

function codexFirst(all: any[]): string {
  for (const { type, payload: p } of all) {
    const text = type === "response_item" ? codexUserTexts(p).join(" ") : type === "event_msg" && p?.type === "user_message" && typeof p.message === "string" ? p.message : "";
    if (text.trim()) return text;
  }
  return "";
}

/** Rozmowa z samego polecenia: „/brief oferta dla Marka” → „brief: oferta dla Marka”. Ustawienia (`/model`) odpowiadają
 *  same i nie są tytułem. */
function commandWords(all: any[]): string {
  const words = all.flatMap((o) => { const c = o.message?.content ?? o.content; const t = Array.isArray(c) ? c.map((b: any) => b?.text ?? "").join(" ") : c; return typeof t === "string" ? [t] : []; });
  for (const [i, text] of words.entries()) {
    const m = /<command-name>\/?(?:[\w-]+:)?([^<]+)<\/command-name>(?:[\s\S]*?<command-args>([^<]*)<\/command-args>)?/.exec(text);
    if (m && !/^\s*<local-command-/.test(words[i + 1] ?? "")) return [m[1]!.trim(), m[2]?.trim()].filter(Boolean).join(": ");
  }
  return "";
}

interface Tail { title: string | null; line: string | null; at: number | null; tool?: PastSession["tool"] }

function claudeTail(text: string, mtime: number, now: number): Tail {
  const t = parseTranscriptTail(text, mtime, { now, taskTools: false });
  const named = (type: string, key: string) => {
    const at = text.lastIndexOf(`{"type":"${type}"`);
    const v = at < 0 ? null : records(text.slice(at, text.indexOf("\n", at) + 1 || undefined))[0]?.[key];
    return typeof v === "string" ? plain(v) : null;
  };
  const parts = records(text).flatMap((o) => (Array.isArray(o.message?.content) ? o.message.content as any[] : [])), last = parts.filter((b: any) => b?.type === "tool_use" || b?.type === "tool_result").pop();
  return { title: named("custom-title", "customTitle") ?? named("agent-name", "agentName") ?? named("ai-title", "aiTitle"),
    tool: last?.type === "tool_use" && typeof last.name === "string" ? { name: last.name, input: last.input ?? {} } : null,
    line: plain(t.lastEvent === "error" ? t.error : t.lastAssistant), at: t.lastMoveAt ?? null };
}

function codexTail(text: string): Tail {
  let line: string | null = null, at: number | null = null;
  for (const { type, timestamp, payload: p } of records(text)) {
    const ms = Date.parse(timestamp);
    if ((type === "response_item" || type === "event_msg") && ms > (at ?? 0)) at = ms;
    const said = type === "event_msg" && p?.type === "task_complete" ? p.last_agent_message
      : type === "response_item" && p?.type === "message" && p.role === "assistant" && Array.isArray(p.content) ? p.content.map((c: any) => c?.text ?? "").join(" ") : null;
    if (typeof said === "string") line = plain(said) ?? line;
  }
  return { title: null, line, at };
}

/** Jedno krótkie zdanie do pokazania: pierwszy wiersz bez znaczników; tekst z hasłem = null. */
export function plain(text: string | null | undefined, max = 200): string | null {
  if (!text || strongSecretKinds(text).length) return null;
  const s = (text.split("\n").find((l) => /[\p{L}\p{N}]/u.test(l)) ?? "").replace(/^[\s#>*-]+/, "").replace(/\*\*|`/g, "").replace(/\s+/g, " ").trim();
  return !s ? null : s.length > max ? s.slice(0, max - 1) + "…" : s;
}

/** Co agent robi, zwykłymi słowami, nigdy surowe polecenie (opisy z `toolLabel`). */
export function doing(text: string): string {
  const w = /^(\$|\/|Read\b|Edit\b|Write\b|NotebookEdit\b|Grep\b|Glob\b|Fetch\b|Search\b|Agent\b)/.exec(text)?.[1];
  if (w === "$") return "Running a command";
  if (w === "/") return "Using a skill";
  if (w === "Read") return "Reading files";
  if (w === "Edit" || w === "Write" || w === "NotebookEdit") return "Editing files";
  if (w === "Grep" || w === "Glob") return "Searching files";
  if (w === "Fetch" || w === "Search") return "Searching the web";
  if (w === "Agent") return "Working with helpers";
  return / · |^[A-Z][A-Za-z]+$/.test(text) ? "Using a tool" : "Thinking";
}

// ── Składanie listy ─────────────────────────────────────────────────────────

export type WindowRow = DockAgent & { question?: MineQuestion; permission?: MinePermission; terminalQuestion?: MineTerminalQuestion };
export type WindowState = "needs" | "failed" | "working" | "done" | "idle" | "over";
/** Dokąd prowadzi klik i czy rozmowa już się skończyła. */
export interface WindowWay { opens: WindowOpens | null; over: boolean }

export interface ComposeInput {
  rows: readonly WindowRow[]; past: readonly PastSession[]; home: string; now: number;
  way: (id: string, past: PastSession | null) => WindowWay;
  /** Projekt wiersza (nazwa i korzeń); null = folder nie jest projektem. */
  project: (id: string) => { label: string; root: string } | null;
  /** Foldery robocze samej usługi. */
  skip: readonly (string | null | undefined)[];
}

const within = (p: string, root: string): boolean => p === root || p.startsWith(root + "/");
export const superagentFolder = (home: string, cwd: string): string | null => SUPERAGENT_FOLDERS.map((f) => join(home, f)).find((f) => within(cwd, f)) ?? null;

const changed = (o: any) => [...String(o.old_string ?? "").split("\n").map((l) => `-${l}`), ...String(o.new_string ?? "").split("\n").map((l) => `+${l}`)].join("\n");
/** Zgoda zwykłymi wierszami: plik i jego treść albo zmiana, przy stronie sam adres. null = nieznane narzędzie albo pole,
 *  którego tu nie widać: wtedy zostają pełne dane. */
function toolText(tool: string, input: Record<string, unknown>): string | null {
  const path = String(input.file_path ?? input.notebook_path ?? ""), only = (...keys: string[]) => Object.keys(input).every((k) => keys.includes(k));
  if (tool === "Write" && only("file_path", "content")) return `${path}\n\n${input.content}`;
  if (tool === "Edit" && only("file_path", "old_string", "new_string", "replace_all")) return `${path}${input.replace_all ? "\nEvery place it appears:" : ""}\n\n${changed(input)}`;
  if (tool === "MultiEdit" && only("file_path", "edits") && Array.isArray(input.edits)) return `${path}\n\n${input.edits.map(changed).join("\n\n")}`;
  if (tool === "WebFetch" && only("url", "prompt")) return String(input.url);
  if (tool === "WebSearch" && only("query")) return String(input.query);
  if (tool === "Read" && only("file_path", "offset", "limit")) return path;
  return null;
}
function permissionText(a: WindowRow, p: MinePermission): { text: string; cut: boolean } {
  const { tool, summary = "", diff } = a.request ?? {};
  let text: string | null = null;
  if (diff) text = `${diff.file}${/wszystkie wystąpienia/.test(summary) ? "\nEvery place it appears:" : ""}\n\n${diff.preview}`;
  else if (tool && summary.startsWith(`${tool}\n`)) try { text = toolText(tool, JSON.parse(summary.slice(tool.length + 1))); } catch { /* zostają pełne dane */ }
  const full = text ?? p.command, cut = text === null ? p.truncated === true : full.length > PERMISSION_COMMAND_MAX;
  // Znaki, których nie widać albo odwracają kierunek pisma: zgoda na to, co widać, byłaby zgodą na co innego (K0-143).
  return { text: cut ? full.slice(0, PERMISSION_COMMAND_MAX) : full, cut: cut || /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f\u200b\u200e\u200f\u2028-\u202e\u2060-\u2069\ufeff]/.test(full) };
}

function askOf(a: WindowRow, past: PastSession | null, opens: WindowOpens | null): Record<string, unknown> {
  const p = a.permission, q = a.question;
  if (p) return { kind: "permission", request: p.requestId, tool: p.tool, ...permissionText(a, p), about: p.description ?? null };
  // Pytanie z powtórzoną treścią części mostek odsyła do terminala.
  if (q && (q.steps === 1 || q.parts)) {
    const part = (x: MineQuestionPart) => ({ text: x.text, multi: x.multi, options: x.options.map((o) => ({ label: o.label, about: o.description ?? "" })) });
    return { kind: "question", request: q.requestId, parts: (q.parts ?? [q]).map(part) };
  }
  const said = a.terminalQuestion?.text ?? q?.text, detail = a.detail?.text ?? "", tool = past?.tool;
  // Zgoda, którą trzyma już sam terminal (np. po restarcie usługi): o co pyta, mówi zapis rozmowy.
  if (!said && (a.detail?.kind === "confirm" || /^(permission prompt|dialog open)$/i.test(detail) || (a.detail?.kind === "asked" && tool && tool.name !== "AskUserQuestion"))) {
    const i = tool?.input ?? {}, about = plain([i.description, i.command, i.file_path, i.notebook_path, i.url, i.query].find((x): x is string => typeof x === "string" && !!x.trim()), 300);
    return { kind: "open", text: `It's waiting for your yes${opens === "terminal" || opens === null ? " in its terminal" : ""}${about ? `: ${about}` : "."}` };
  }
  return { kind: "open", text: plain(said ?? detail, 400) ?? "It needs your answer." };
}

export function composeSessions(i: ComposeInput): Record<string, unknown>[] {
  const past = new Map(i.past.map((p) => [p.sid, p]));
  const tilde = (p: string) => (within(p, i.home) ? "~" + p.slice(i.home.length) : p);
  const out: { at: number; row: Record<string, unknown> }[] = [];
  const seen = new Set<string>();
  const add = (id: string, sid: string, a: WindowRow | null) => {
    const p = past.get(sid) ?? null, cwd = a?.cwd || p?.cwd || "";
    if (seen.has(sid)) return;
    seen.add(sid);
    if (!cwd || within(cwd, join(i.home, "modularos-work")) || i.skip.some((d) => d && within(cwd, d))) return;
    const way = i.way(id, p);
    // Rozmowa żyje, a tablica jej nie zna: otwarta, ale nie wiadomo, co robi.
    const state: WindowState = way.over ? "over" : !a || a.closed ? "idle" : a.group === "needs" ? (a.detail?.kind === "error" ? "failed" : a.detail?.kind === "start" ? "idle" : "needs")
      : a.group === "working" || a.group === "done" ? a.group : "idle";
    if (state !== "needs" && (p?.headless || isTempDir(cwd))) return;
    const at = (state === "over" ? p?.at : null) ?? a?.lastActive ?? p?.at ?? 0;
    if (!at || at < i.now - WINDOW_HISTORY_MS) return;
    const own = superagentFolder(i.home, cwd), project = own ? null : i.project(id);
    const name = sessionTitle(a && !isFallbackDockName(a.name) && a.name !== "Codex" ? a.name : p?.title, cwd).title;
    // Zamknięta, bez nazwy i bez zapisu na dysku: jednorazowe uruchomienie w tle. Nie ma czego otworzyć ani przeczytać.
    if (a?.closed && !p && isFallbackDockName(name)) return;
    const said = a?.detail?.kind === "start" || a?.detail?.text === "finished" ? null : a?.detail?.text;
    out.push({ at, row: {
      id, session: sid, project: own ? null : project?.label ?? (basename(cwd) || cwd), folder: tilde(own ?? project?.root ?? cwd),
      title: isFallbackDockName(name) ? null : plain(name, 120), client: a ? (a.provider === "codex" ? "codex" : "claude") : p!.client, superagent: !!own, state,
      line: state === "needs" ? null : state === "working" ? doing(said ?? "") : state === "over" ? p?.line ?? plain(a?.report?.now) : plain(said),
      at: new Date(at).toISOString(), ...wrote(p, at), opens: way.opens, ask: a && state === "needs" ? askOf(a, p, way.opens) : null,
    } });
  };
  // Wiersz terminala (`p:`) przed wierszem samej sesji: to ta sama rozmowa.
  for (const a of [...i.rows].sort((x, y) => Number(!!x.closed) - Number(!!y.closed) || Number(y.id.startsWith("p:")) - Number(x.id.startsWith("p:")))) {
    if (a.sessionId) add(a.closed ? `c:${a.sessionId}` : a.id, a.sessionId, a);
  }
  for (const p of i.past) if (!p.headless) add(`c:${p.sid}`, p.sid, null);
  return out.sort((x, y) => y.at - x.at).slice(0, WINDOW_SESSIONS_MAX).map((x) => x.row);
}
