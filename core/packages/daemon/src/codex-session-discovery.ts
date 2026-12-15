/** Wątki, które pracowały już w chwili włączenia monitora. Wyłącznie lokalny, ulotny widok.
 *  Nie czytamy archiwum, bazy aplikacji, konfiguracji zaufania ani historii poleceń. */
import { constants } from "node:fs";
import { lstat, open, opendir, realpath, type FileHandle } from "node:fs/promises";
import { join } from "node:path";
import { checkCodexEntries } from "./hooks-check";

export type CodexSource = "desktop" | "cli" | "subagent";
export interface ObservedThread { sid: string; path: string; startedAt: number; source: CodexSource; activeAt: number }
export type CodexProbeCache = Map<string, { ino: number; size: number; mtime: number; thread: ObservedThread | null }>;

const FRESH_MS = 2 * 3600_000;
const LIMIT = 16;
const HEAD = 128 * 1024;
const TAIL = 64 * 1024;
const FILE = /^rollout-\d{4}-\d\d-\d\dT\d\d-\d\d-\d\d(?:\.\d+)?-([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})\.jsonl$/i;

/** Nazwy źródeł z SessionSource (schemat app-server) i ich odpowiedniki w pliku sesji. */
export function codexSource(meta: any): CodexSource | null {
  const src = meta?.source;
  if (src?.subAgent || src?.subagent || src?.sub_agent || src === "subagent" || meta?.parent_thread_id
      || meta?.agent_role || meta?.agent_nickname || meta?.thread_source === "subagent") return "subagent";
  if (src === "cli") return "cli";
  if (src === "appServer" || src === "app_server" || src === "app-server") {
    return meta?.originator === "codex_cli_rs" ? "cli" : "desktop";
  }
  if (src === "vscode" && /^codex[ _-]desktop$/i.test(meta?.originator ?? "")) return "desktop";
  return null; // exec, automatyzacje i integracje o nieznanym pochodzeniu
}

export async function openCodexFile(path: string): Promise<FileHandle> {
  const f = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    if (!(await f.stat()).isFile()) throw new Error("not a file");
    return f;
  } catch (e) { await f.close(); throw e; }
}

/** Sam katalog Codexa nie oznacza wyboru monitorowania. Wymagamy kompletu wpisów Connect tej usługi.
 *  Obecność wpisów nie poświadcza zaufania do hooków, zgody na działanie ani tożsamości procesu. */
export async function codexTrackingInstalled(dir: string, port: number): Promise<boolean> {
  const path = join(dir, "hooks.json");
  try {
    const f = await openCodexFile(path);
    try {
      const size = (await f.stat()).size;
      if (size > 512 * 1024) return false;
      const { buffer, bytesRead } = await f.read(Buffer.alloc(size), 0, size, 0);
      return bytesRead === size && checkCodexEntries({ path, text: buffer.toString("utf8") }, port, true).level === "ok";
    } finally { await f.close(); }
  } catch { return false; }
}

/** Data w nazwie katalogu jest lokalna. Starsze klienty i przeniesione sesje mogą mieć dzień UTC. */
export function codexDays(root: string, at: number): string[] {
  const d = new Date(at);
  if (!Number.isFinite(d.getTime())) return [];
  const day = (year: number, month: number, date: number) => join(root, String(year), String(month + 1).padStart(2, "0"), String(date).padStart(2, "0"));
  return [...new Set([day(d.getFullYear(), d.getMonth(), d.getDate()), day(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate())])];
}

/** UUIDv7 niesie czas utworzenia. Przy resume hook zna czas wznowienia, plik leży pod datą pierwszej tury. */
export function codexCreated(sid: string): number | null {
  if (!/^[a-f0-9]{8}-[a-f0-9]{4}-7[a-f0-9]{3}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(sid)) return null;
  return Number.parseInt(sid.slice(0, 13).replace("-", ""), 16);
}

async function probe(path: string, sid: string, now: number, prev?: ObservedThread | null): Promise<ObservedThread | null> {
  const f = await openCodexFile(path);
  try {
    const { size } = await f.stat();
    const head = await f.read(Buffer.alloc(Math.min(size, HEAD)), 0, Math.min(size, HEAD), 0);
    const nl = head.buffer.subarray(0, head.bytesRead).indexOf(10);
    if (nl < 0) return null;
    const first = JSON.parse(head.buffer.toString("utf8", 0, nl));
    const p = first?.payload;
    const source = codexSource(p);
    if (first?.type !== "session_meta" || (p?.id ?? p?.session_id) !== sid || (p.session_id && p.session_id !== sid)
        || !source || source === "subagent" || (p.thread_source && p.thread_source !== "user")) return null;
    const startedAt = Date.parse(first.timestamp);
    if (!Number.isFinite(startedAt) || startedAt > now + 60_000) return null;
    const from = Math.max(0, size - TAIL);
    const tail = head.bytesRead === size ? head : await f.read(Buffer.alloc(TAIL), 0, TAIL, from);
    const lines = tail.buffer.toString("utf8", 0, tail.bytesRead).split("\n");
    lines.pop(); // niedokończona linia
    if (tail !== head && from > 0) lines.shift();
    // Duży wynik narzędzia może na chwilę zakryć cały ogon. Nie usuwaj działającego wątku przy każdym takim zapisie.
    let activeAt = prev && prev.startedAt === startedAt && prev.source === source ? prev.activeAt : 0;
    for (const line of lines) {
      if (!/"type"\s*:\s*"event_msg"/.test(line.slice(0, 180))) continue;
      try {
        const v = JSON.parse(line);
        if (v.type !== "event_msg" || !["task_started", "task_complete", "turn_aborted", "item_completed", "token_count"].includes(v.payload?.type)) continue;
        const at = Date.parse(v.timestamp);
        if (at >= now - FRESH_MS && at <= now + 60_000) activeAt = Math.max(activeAt, at);
      } catch { /* nieznana linia */ }
    }
    return activeAt ? { path, sid, startedAt, source, activeAt } : null;
  } finally { await f.close(); }
}

/** Najnowsze nazwy z dzisiejszego i wczorajszego katalogu. Z pozostałych dni tylko konkretne SID
 *  z ostatnich wpisów indeksu. Koszt jednego przeglądu jest ograniczony niezależnie od długości sesji. */
export async function discoverCodexThreads(dir: string, now: number, known: Set<string>, recent: string[], cache: CodexProbeCache): Promise<ObservedThread[]> {
  if (!(await lstat(join(dir, "sessions"))).isDirectory()) return [];
  const root = await realpath(join(dir, "sessions"));
  const days = new Set([...codexDays(root, now), ...codexDays(root, now - 86_400_000)]);
  const resumed = new Map<string, Set<string>>();
  for (const sid of recent.slice(-LIMIT)) {
    const date = codexCreated(sid);
    if (date === null) continue;
    for (const day of codexDays(root, date)) {
      if (days.has(day)) continue;
      if (!resumed.has(day)) resumed.set(day, new Set());
      resumed.get(day)!.add(sid);
    }
  }
  const candidates: { path: string; sid: string }[] = [];
  for (const day of [...days, ...resumed.keys()]) {
    try {
      if (await realpath(day) !== day) continue;
      const folder = await opendir(day);
      let count = 0;
      for await (const entry of folder) {
        if (++count > 2000) break;
        if (!entry.isFile()) continue;
        const sid = FILE.exec(entry.name)?.[1];
        if (!sid || known.has(sid) || (!days.has(day) && !resumed.get(day)?.has(sid))) continue;
        candidates.push({ path: join(day, entry.name), sid });
      }
    } catch { /* dzień bez sesji */ }
  }
  const indexed = new Map(recent.map((sid, i) => [sid, i + 1]));
  candidates.sort((a, b) => (indexed.get(b.sid) ?? 0) - (indexed.get(a.sid) ?? 0) || b.path.localeCompare(a.path));
  const found = new Map<string, ObservedThread>();
  const previous = new Map(cache);
  cache.clear();
  let probes = 0;
  for (const { path, sid } of candidates.slice(0, 100)) {
    try {
      const st = await lstat(path);
      if (!st.isFile() || st.mtimeMs < now - FRESH_MS) continue;
      const old = previous.get(path);
      let thread: ObservedThread | null;
      if (old && old.ino === st.ino && old.size === st.size && old.mtime === st.mtimeMs) {
        thread = old.thread;
      } else {
        if (++probes > 24) continue;
        thread = await probe(path, sid, now, old?.ino === st.ino && old.size < st.size ? old.thread : null);
      }
      cache.set(path, { ino: st.ino, size: st.size, mtime: st.mtimeMs, thread });
      if (thread && thread.activeAt >= now - FRESH_MS && thread.activeAt > (found.get(sid)?.activeAt ?? 0)) found.set(sid, thread);
    } catch { /* niepełny zapis, rotacja albo plik zniknął */ }
  }
  return [...found.values()].sort((a, b) => b.activeAt - a.activeAt).slice(0, LIMIT);
}
