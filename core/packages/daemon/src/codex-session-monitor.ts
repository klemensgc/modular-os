/** Metadane lokalnych sesji Codexa. Bez uruchamiania agenta, API i kopiowania treści rozmów.
 *  Czyta indeks nazw, zdarzenia tury oraz cykl życia lokalnych pytań i pobrań.
 *  Odczyt przyrostowy: 2 MiB na plik i 8 MiB na przebieg; nadmiarowa linia jest pomijana.
 *  Brak rozpoznanego zdarzenia nie jest dowodem pracy. Hook nowszy od zdarzenia ma pierwszeństwo. */
import { realpath, readdir, stat } from "node:fs/promises";
import type { FileHandle } from "node:fs/promises";
import { CodexActionTracker } from "./codex-action-attention";
import { codexCreated, codexDays, codexSource, codexTrackingInstalled, discoverCodexThreads, openCodexFile,
  type CodexProbeCache, type CodexSource, type ObservedThread } from "./codex-session-discovery";
import { codexUserTexts } from "./core/codex-transcript";
import { strongSecretKinds } from "./core/journal-mask";
import { basename, isAbsolute, join, relative, resolve } from "node:path";
import type { SessionStore } from "./session-store";
import type { CodexReviewer, PermissionMode, SessionRec } from "./state";

const CHUNK = 64 * 1024;
const FILE_BUDGET = 2 * 1024 * 1024;
const TICK_BUDGET = 8 * 1024 * 1024;
const LINE_MAX = 256 * 1024;
const INDEX_MAX = 1024 * 1024;
interface Stream {
  offset: number;
  partial: Buffer;
  dropping: boolean;
  actions: CodexActionTracker;
  started: Set<string>;
  /** Last turn seen in this stream: `task_started` opens it, `task_complete` or `turn_aborted` closes it (file clock, ms). */
  turn: { open: boolean; startedAt: number; endedAt: number; id?: string; completed?: boolean };
  /** The current turn was started by Codex's own schedule and nobody has written in it. */
  byClock: boolean;
  metadata: { at: number; model?: string; reviewer?: CodexReviewer | null; permissionMode?: PermissionMode | null };
  source?: CodexSource;
}
interface Cursor { path: string; ino: number; size: number; mtimeMs: number; history: Stream; tail?: Stream; ready: boolean; observed?: boolean }
/** Kto rozstrzyga prośby o zgodę (`approvals_reviewer` z `turn_context` albo `thread_settings`): `user` = człowiek,
 *  `auto_review` = automatyczny recenzent Codexa; inna wartość = nieznane (null); brak pola = bez zmiany (undefined). */
export function codexReviewerOf(settings: unknown): CodexReviewer | null | undefined {
  if (!settings || typeof settings !== "object" || !("approvals_reviewer" in settings)) return undefined;
  const v = (settings as { approvals_reviewer?: unknown }).approvals_reviewer;
  return v === "user" ? "user" : v === "auto_review" ? "auto" : null;
}
/** AskForApproval (CLI i Desktop): brak pola w częściowej aktualizacji niczego nie zmienia.
 *  Trybu granular ani nowego formatu nie da się sprowadzić do jednego ustawienia tablicy. */
function codexPermissionModeOf(settings: unknown): PermissionMode | null | undefined {
  if (!settings || typeof settings !== "object" || !("approval_policy" in settings)) return undefined;
  const v = settings.approval_policy;
  if (v === "never") return "bypassPermissions";
  if (v === "on-request" || v === "untrusted") return "default";
  return null;
}
const stream = (offset: number): Stream => ({ offset, partial: Buffer.alloc(0), dropping: offset > 0, actions: new CodexActionTracker(), started: new Set(),
  turn: { open: false, startedAt: 0, endedAt: 0 }, byClock: false, metadata: { at: 0 } });
/** Raport zadania z harmonogramu kończy się tym blokiem. Zastępuje znacznik startu, gdy ten leży przed ogonem pliku. */
const CLOCK_REPORT = /<heartbeat>\s*<automation_id>[^<]{1,200}<\/automation_id>[\s\S]*<\/heartbeat>\s*$/;
/** Turn state of a session file read to its end: whether a turn is open and when the last one started and ended. */
export interface CodexTurnState { open: boolean; startedAt: number; endedAt: number; mtimeMs: number }
export interface CodexMonitorOptions {
  sessions: SessionStore;
  codexDir: string;
  intervalMs?: number;
  now?: () => number;
  /** Odkrywanie dodatkowych wątków tylko z kompletem hooków Connect na tym porcie. */
  discoveryPort?: number;
}

export class CodexSessionMonitor {
  private timer: ReturnType<typeof setInterval> | null = null;
  private generation = 0;
  private stopped = false;
  private busy = false;
  private cursors = new Map<string, Cursor>();
  private nextScan = 0;
  private observed = new Map<string, ObservedThread>();
  private readonly probes: CodexProbeCache = new Map();
  private firstUnread: string | null = null;
  private recent: string[] = [];

  source(sid: string): CodexSource | null {
    return this.cursors.get(sid)?.history.source ?? this.observed.get(sid)?.source ?? null;
  }
  // Czas zdarzenia zapisany przez klienta (samo dotknięcie lub skopiowanie pliku nie oznacza pracy).
  private activity = new Map<string, number>();
  lastActivity(sid: string): number { return this.activity.get(sid) ?? 0; }

  pendingAction(sid: string, now: number) {
    const c = this.cursors.get(sid);
    if (!c?.ready || this.source(sid) === "subagent") return;
    const action = (c.tail ?? c.history).actions.pending(now);
    if (action?.kind === "question" && this.o.sessions.state.sessions[sid]?.codexObserved) return { ...action, text: "answer in Codex" };
    return action;
  }

  /** Ostatnią turę uruchomił harmonogram Codexa i nikt w niej nie pisał: jej koniec to raport, a nie pytanie do człowieka. */
  byClock(sid: string): boolean {
    const c = this.cursors.get(sid);
    return !!c?.ready && (c.tail ?? c.history).byClock;
  }

  /** Plik sesji ostatnio przeczytany do końca: ścieżka po sprawdzeniu (pod `sessions/`, nazwa z identyfikatorem),
   *  rozmiar i czas zmiany. Karta agenta czyta z niego przyrost; `mtimeMs` jest stanem, dla którego powstaje karta. */
  rollout(sid: string): { path: string; size: number; mtimeMs: number } | null {
    const c = this.cursors.get(sid);
    return c?.ready ? { path: c.path, size: c.size, mtimeMs: c.mtimeMs } : null;
  }

  /** Turn state for sending text into the session: only for a file read from its start to its end. While a long history
   *  is still caught up from its tail, the start of the current turn may lie before the tail: null (not known). */
  turnState(sid: string): CodexTurnState | null {
    const c = this.cursors.get(sid);
    const rec = this.o.sessions.state.sessions[sid];
    if (!c?.ready || c.tail || c.history.partial.length || c.history.dropping || this.source(sid) === "subagent"
        || !rec || rec.codexObserved || rec.phase === "ended") return null;
    const t = c.history.turn;
    return { open: t.open, startedAt: t.startedAt, endedAt: t.endedAt, mtimeMs: c.mtimeMs };
  }

  private titles = new Map<string, string>();
  private indexStamp = "";

  constructor(private readonly o: CodexMonitorOptions) {}

  start(): void {
    if (this.timer) return;
    this.stopped = false;
    void this.pollOnce();
    this.timer = setInterval(() => { void this.pollOnce(); }, this.o.intervalMs ?? 1000);
    this.timer.unref?.();
  }

  stop(): void {
    this.stopped = true;
    this.generation++;
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
    this.nextScan = 0;
    this.cursors.clear();
    this.probes.clear();
    this.activity.clear();
    if (this.observed.size) this.replaceObserved([], (this.o.now ?? Date.now)());
  }

  private replaceObserved(threads: ObservedThread[], at: number): void {
    this.observed = new Map(threads.map(t => [t.sid, t]));
    this.o.sessions.dispatch({ kind: "codex.scan", at, sessions: threads.map(({ sid, startedAt }) => ({ sid, startedAt })) });
  }

  async pollOnce(): Promise<void> {
    if (this.busy || this.stopped) return;
    this.busy = true;
    const generation = this.generation;
    const active = () => !this.stopped && generation === this.generation;
    try {
      const now = (this.o.now ?? Date.now)();
      const known = Object.values(this.o.sessions.state.sessions).filter(s => s.agent === "codex" && !s.codexObserved);
      const scan = this.o.discoveryPort !== undefined && now >= this.nextScan;
      const discover = scan && await codexTrackingInstalled(this.o.codexDir, this.o.discoveryPort!);
      if (!active()) return;
      if (known.length || discover) await this.readTitles();
      if (!active()) return;
      if (scan) {
        this.nextScan = now + 5_000;
        const found = discover ? await discoverCodexThreads(this.o.codexDir, now,
          new Set(known.map(s => s.sid)), this.recent, this.probes).catch(() => []) : [];
        if (!discover || !active()) this.probes.clear();
        if (!active()) return;
        this.replaceObserved(found, now);
      }
      const records = Object.values(this.o.sessions.state.sessions).filter(s => s.agent === "codex")
        .sort((a, b) => Math.max(b.lastEventAt, this.observed.get(b.sid)?.activeAt ?? 0)
          - Math.max(a.lastEventAt, this.observed.get(a.sid)?.activeAt ?? 0)).slice(0, 100);

      const keep = new Set(records.map(s => s.sid));
      for (const sid of this.activity.keys()) if (!keep.has(sid)) this.activity.delete(sid);
      for (const sid of this.cursors.keys()) if (!keep.has(sid)) this.cursors.delete(sid);
      if (!records.length) return;
      // Długa historia kilku sesji nie może zużyć budżetu przed każdym odczytem kolejnych.
      const first = records.findIndex(r => r.sid === this.firstUnread);
      if (first > 0) records.push(...records.splice(0, first));
      this.firstUnread = null;
      let budget = TICK_BUDGET;
      for (const record of records) {
        if (!active()) break;
        if (budget <= 0) { this.firstUnread = record.sid; break; }
        const title = this.titles.get(record.sid);
        if (title && title !== record.title) {
          this.o.sessions.dispatch({ kind: "codex.metadata", sid: record.sid, at: record.lastEventAt, title });
        }
        if (!active()) break;
        budget -= await this.readSession(record, Math.min(FILE_BUDGET, budget), active);
      }
    } catch { /* Brak pliku, zablokowany dostęp lub zmiana formatu nie zatrzymują tablicy. */ }
    finally { this.busy = false; }
  }

  private async readTitles(): Promise<void> {
    const path = join(this.o.codexDir, "session_index.jsonl");
    try {
      const info = await stat(path);
      const stamp = `${info.ino}:${info.size}:${info.mtimeMs}`;
      if (stamp === this.indexStamp) return;
      const file = await openCodexFile(path);
      try {
        const start = Math.max(0, info.size - INDEX_MAX);
        const buffer = Buffer.alloc(Math.min(INDEX_MAX, info.size));
        const { bytesRead } = await file.read(buffer, 0, buffer.length, start);
        const lines = buffer.subarray(0, bytesRead).toString("utf8").split("\n");
        if (start > 0) lines.shift();
        const titles = new Map<string, string>();
        const updated = new Map<string, number>();
        for (const line of lines) {
          if (!line || line.length > 4096) continue;
          try {
            const v = JSON.parse(line);
            if (typeof v.id !== "string" || typeof v.thread_name !== "string" || !v.thread_name.trim()
                || /[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(v.thread_name)) continue;
            const at = Date.parse(v.updated_at);
            if (Number.isFinite(at) && at < (updated.get(v.id) ?? 0)) continue;
            if (Number.isFinite(at)) updated.set(v.id, at);
            if (strongSecretKinds(v.thread_name).length) titles.delete(v.id);
            else titles.set(v.id, v.thread_name.trim().slice(0, 240));
          } catch { /* ucięty lub nieznany wiersz */ }
        }
        const now = (this.o.now ?? Date.now)();
        this.recent = [...updated].filter(([, at]) => at >= now - 2 * 3600_000 && at <= now + 60_000)
          .sort((a, b) => a[1] - b[1]).map(([sid]) => sid);
        this.titles = titles;
        this.indexStamp = stamp;
      } finally { await file.close(); }
    } catch { /* Indeks jest opcjonalny; nazwa z hooka pozostaje. */ }
  }

  private async sessionPath(rec: SessionRec): Promise<string | null> {
    if (!/^[a-zA-Z0-9_-]{8,128}$/.test(rec.sid)) return null;
    const root = await realpath(join(this.o.codexDir, "sessions"));
    let path = rec.transcriptPath ?? this.observed.get(rec.sid)?.path ?? this.cursors.get(rec.sid)?.path;
    if (!path) {
      const created = codexCreated(rec.sid);
      const days = new Set([...codexDays(root, rec.startedAt), ...(created === null ? [] : codexDays(root, created))]);
      for (const day of days) {
        if (await realpath(day).catch(() => null) !== day) continue;
        const names = await readdir(day);
        const name = names.slice(0, 2000).find(n => n.endsWith(`-${rec.sid}.jsonl`));
        if (name) { path = join(day, name); break; }
      }
      if (!path) return null;
    }
    const actual = await realpath(resolve(path));
    if (basename(path) !== basename(actual)) return null;
    const rel = relative(root, actual);
    if (!rel || rel.startsWith("..") || isAbsolute(rel)) return null;
    const name = basename(actual);
    if (!name.endsWith(`-${rec.sid}.jsonl`) && name !== `${rec.sid}.jsonl`) return null;
    return actual;
  }

  /** Utracony lub zastąpiony plik nie może dalej wyciszać próśb o zgodę na podstawie starego auto_review. */
  private invalidate(sid: string): void {
    const old = this.cursors.get(sid);
    this.cursors.delete(sid);
    this.activity.delete(sid);
    const rec = this.o.sessions.state.sessions[sid];
    if (!old || !rec || rec.codexObserved) return;
    const mode = (old.tail ?? old.history).metadata.permissionMode;
    if (rec.codexReviewer || (mode && mode === rec.permissionMode)) this.o.sessions.dispatch({
      kind: "codex.metadata", sid, at: rec.lastEventAt, reviewer: null,
      ...(mode && mode === rec.permissionMode ? { permissionMode: null } : {}),
    });
  }

  private async readSession(rec: SessionRec, budget: number, active: () => boolean): Promise<number> {
    let bytes = 0;
    try {
      const path = await this.sessionPath(rec);
      if (!active()) return 0;
      if (!path) { this.invalidate(rec.sid); return 0; }
      const file = await openCodexFile(path);
      try {
        const info = await file.stat();
        if (!active()) return 0;
        let cursor = this.cursors.get(rec.sid);
        if (!cursor || cursor.path !== path || cursor.ino !== info.ino || cursor.size > info.size
            || (cursor.size === info.size && cursor.mtimeMs !== info.mtimeMs)) {
          if (cursor) this.invalidate(rec.sid);
          if (!active()) return 0;
          cursor = { path, ino: info.ino, size: info.size, mtimeMs: info.mtimeMs, history: stream(0), ready: false };
          // Wielogigabajtowa historia: najpierw bieżący ogon, równolegle nadrabiany pełny zapis.
          if (info.size > FILE_BUDGET) cursor.tail = stream(info.size - LINE_MAX);
          this.cursors.set(rec.sid, cursor);
        }
        cursor.size = info.size;
        cursor.mtimeMs = info.mtimeMs;
        cursor.ready = false;
        if (cursor.tail) {
          bytes += await this.scan(file, cursor.tail, rec.sid, info.size, Math.ceil(budget / 2), active);
        }
        bytes += await this.scan(file, cursor.history, rec.sid, info.size, budget - bytes, active);
        if (cursor.history.offset === info.size) cursor.tail = undefined;
        const current = this.o.sessions.state.sessions[rec.sid];
        if (active() && (current?.transcriptPath !== rec.transcriptPath || current?.codexObserved !== rec.codexObserved)) {
          this.invalidate(rec.sid);
          return bytes;
        }
        cursor.ready = active() && (cursor.tail ?? cursor.history).offset === info.size;
        if (cursor.ready && (bytes || (cursor.observed && !rec.codexObserved)) && this.source(rec.sid) !== "subagent") {
          this.publish(rec.sid, cursor.tail ?? cursor.history, active);
          cursor.observed = !!rec.codexObserved;
        }
      } finally { await file.close(); }
    } catch { if (active()) this.invalidate(rec.sid); }
    return bytes;
  }

  private async scan(file: FileHandle, c: Stream, sid: string, size: number, budget: number, active: () => boolean): Promise<number> {
    let bytes = 0;
    if (c.offset >= size || budget <= 0) return bytes;
    const buffer = Buffer.alloc(CHUNK);
    while (active() && c.offset < size && bytes < budget) {
      const want = Math.min(CHUNK, size - c.offset, budget - bytes);
      const { bytesRead } = await file.read(buffer, 0, want, c.offset);
      if (!bytesRead || !active()) break;
      c.offset += bytesRead;
      bytes += bytesRead;
      const chunk = buffer.subarray(0, bytesRead);
      let start = 0;
      while (start < bytesRead && active()) {
        const nl = chunk.indexOf(10, start);
        const part = chunk.subarray(start, nl < 0 ? bytesRead : nl);
        if (!c.dropping) {
          const line = Buffer.concat([c.partial, part]);
          if (line.length > LINE_MAX) {
            // Nawet bardzo duży wynik zamyka wywołanie. Czytamy wyłącznie identyfikator z nagłówka.
            const header = line.toString("utf8", 0, 512);
            const output = /^\{\s*"timestamp"\s*:\s*"[^"]+",\s*(?:"ordinal"\s*:\s*\d{1,15}\s*,\s*)?"type"\s*:\s*"response_item",\s*"payload"\s*:\s*\{\s*"type"\s*:\s*"function_call_output",\s*"call_id"\s*:\s*"([\w.-]{1,256})"/.exec(header);
            if (output) c.actions.result(output[1]);
            c.dropping = true;
          } else if (nl >= 0) this.consume(line.toString("utf8"), sid, c, active);
          else c.partial = line;
        }
        if (nl < 0) break;
        c.partial = Buffer.alloc(0);
        c.dropping = false;
        start = nl + 1;
      }
    }
    return bytes;
  }

  /** Podczas nadrabiania historii nie publikujemy po drodze starych tur ani ustawień.
   *  O stanie na końcu pliku mówi ogon, a potem pełny strumień. */
  private publish(sid: string, c: Stream, active: () => boolean): void {
    const { turn, metadata } = c;
    if (metadata.at && active()) this.o.sessions.dispatch({ kind: "codex.metadata", sid, ...metadata });
    const at = turn.open ? turn.startedAt : turn.endedAt;
    if (at && active()) this.o.sessions.dispatch({ kind: "codex.rollout", sid, at,
      phase: turn.open ? "working" : "idle", completed: !!turn.completed, startedAt: turn.startedAt || undefined });
  }

  private consume(line: string, sid: string, c: Stream, active: () => boolean): void {
    if (!line || !active() || !/"type"\s*:\s*"(?:session_meta|event_msg|turn_context|response_item)"/.test(line.slice(0, 180))) return;
    try {
      const v = JSON.parse(line);
      const at = Date.parse(v.timestamp);
      const p = v.payload;
      if (!Number.isFinite(at) || !p || typeof p !== "object") return;
      if (v.type === "session_meta") {
        c.source = codexSource(p) ?? undefined;
        return;
      }
      if (this.source(sid) === "subagent") return;
      const event = v.type === "event_msg" ? p.type : null;
      const turn = c.turn;
      const id = typeof p.turn_id === "string" && p.turn_id.length <= 128 ? p.turn_id : undefined;
      // Opóźniony koniec A (nawet z nowszą datą zapisu) nie zamyka B ani jej pytania.
      if (at < Math.max(turn.startedAt, turn.endedAt) || (event !== "task_started" && id && turn.id && id !== turn.id)) return;
      if (event === "task_started" && id) {
        // Po zamknięciu tury nowszy start jest dowodem pracy także u klienta powtarzającego ID.
        if (turn.open && c.started.has(id)) return;
        c.started.add(id);
        if (c.started.size > 64) c.started.delete(c.started.values().next().value!);
      }
      const settings = v.type === "turn_context" ? p : event === "thread_settings_applied" ? p.thread_settings : null;
      if (settings && at >= c.metadata.at) {
        const { model } = settings;
        if (typeof model === "string" && /^[\w.:-]{1,100}$/.test(model)) c.metadata.model = model;
        const mode = codexPermissionModeOf(settings);
        if (mode !== undefined) c.metadata.permissionMode = mode;
        const reviewer = codexReviewerOf(settings);
        if (reviewer !== undefined) c.metadata.reviewer = reviewer;
        c.metadata.at = at;
        return;
      }
      if (event === "task_started") {
        c.turn = { open: true, id, startedAt: at, endedAt: turn.endedAt };
        c.byClock = String(p.turn_attribution?.turn_trigger ?? "").startsWith("automation");
      } else if (codexUserTexts(p).length) c.byClock = false;
      else if (event === "task_complete" || event === "turn_aborted") {
        if (!turn.startedAt && typeof p.last_agent_message === "string") c.byClock = CLOCK_REPORT.test(p.last_agent_message);
        c.turn = { open: false, id, startedAt: turn.startedAt, endedAt: at, completed: event === "task_complete" };
      }
      if (!c.turn.open && c.turn.endedAt && v.type === "response_item") return;
      c.actions.read(v.type, p, at, !!this.o.sessions.state.sessions[sid]?.codexObserved);
      if (event === "task_started" || ((c.turn.open || !c.turn.endedAt) && (event === "item_completed" || event === "token_count"
          || (v.type === "response_item" && (p.role === "assistant" || p.type === "function_call" || p.type === "custom_tool_call"))))) {
        this.activity.set(sid, Math.max(this.lastActivity(sid), at));
      }
    } catch { /* Nieznany format nie jest dowodem aktywności. */ }
  }
}
