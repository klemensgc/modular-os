/** Agenci w tle jednej rozmowy Claude Code (narzędzie Agent, poza workflowami); WP-3.0-OBSERWACJA, pole `subagents[]` wiersza.
 *
 *  Claude Code trzyma ich w `~/.claude/projects/<projekt>/<sesja>/subagents/agent-<id>.jsonl` z `agent-<id>.meta.json` obok
 *  (`description`, `agentType`, `model`, `finished`). Agenci workflowu leżą niżej, w `subagents/workflows/`: czyta ich `workflows.ts`.
 *
 *  - Koniec: `finished: true` w meta. Bez tego pola (starsze wersje i chwila przed zapisem) dopiero zamknięta tura (`end_turn`) i 60 s ciszy.
 *  - Bez ruchu od 30 minut agent nie jest „running”, chyba że proces rozmowy nadal czeka na wynik jego narzędzia. Końca takiego
 *    agenta nie znamy, więc znika, zamiast udawać skończonego.
 *  - Dowiązania (rozmowa wznowiona albo rozwidlona) należą do rozmowy, która agenta uruchomiła: pomijane.
 *  - Skończeni są widoczni 5 minut.
 *  - Dysk czytany jest w tle: `runsFor` liczy stan z ostatnich znanych faktów i zleca świeży odczyt na następny raz. */
import { lstat, readFile, readdir, stat } from "node:fs/promises";
import { basename, dirname, join } from "node:path";
import { AgentProbeReader, cleanLabel, earliest, sameProcess, shortModel, type AgentProbe, type SessionLife } from "./agent-probe";
import { transcriptPath } from "./claude-agents";

export type AgentRunState = "running" | "done" | "failed";
export interface SubagentRun {
  id: string;
  label: string;
  type: string;
  state: AgentRunState;
  startedAt?: number;
  endedAt?: number;
  movedAt?: number;
  action?: string;
  tokens?: number;
  model?: string;
}

export const SUBAGENTS_MAX = 12;
const SHOW_ENDED_MS = 5 * 60_000;
const END_TURN_QUIET_MS = 60_000;
const QUIET_MAX_MS = 30 * 60_000;
/** Jak przebiegi workflowu: zapis nietknięty od 12 godzin nikogo już nie obchodzi. */
const MAX_AGE_MS = 12 * 3_600_000;
/** Tyle zapis może wyprzedzić `finished` w meta; późniejszy ruch = agent wznowiony. */
const FINISH_SLACK_MS = 5000;
const META_RE = /^agent-([A-Za-z0-9_-]{1,80})\.meta\.json$/;

interface Meta { mtime: number; label: string; type: string; model: string; ended: boolean; born: number }
/** Co wiadomo o jednym agencie z ostatniego odczytu dysku; stan liczy się z tego przy każdym `runsFor`. */
interface Fact { id: string; meta: Meta; ended: boolean; probe: AgentProbe; startedAt: number | null }

/** Pracujący pierwsi, potem nieudani, na końcu skończeni; w każdej grupie w kolejności startu. */
export function agentOrder(a: { state: AgentRunState; startedAt?: number }, b: { state: AgentRunState; startedAt?: number }): number {
  const rank = { running: 0, failed: 1, done: 2 };
  return rank[a.state] - rank[b.state] || (a.startedAt ?? Infinity) - (b.startedAt ?? Infinity) || 0;
}

export interface SubagentReaderOptions { now?: () => number; /** Katalog domowy z ~/.claude (testy). */ home?: string; probes?: AgentProbeReader }

export class SubagentReader {
  private readonly now: () => number;
  private readonly probes: AgentProbeReader;
  private metas = new Map<string, Meta>();
  private lists = new Map<string, { mtime: number; ids: string[] }>();
  private facts = new Map<string, Fact[]>();
  private inFlight = new Map<string, Promise<void>>();

  constructor(private readonly opts: SubagentReaderOptions = {}) {
    this.now = opts.now ?? Date.now;
    this.probes = opts.probes ?? new AgentProbeReader();
  }

  /** Agenci rozmowy z ostatniego odczytu. `life` = jej żywy proces; brak = nie wiadomo. */
  runsFor(cwd: string, sessionId: string, life?: SessionLife | null): SubagentRun[] {
    let projectDir = dirname(transcriptPath(cwd, sessionId));
    if (this.opts.home) projectDir = join(this.opts.home, ".claude", "projects", basename(projectDir));
    const dir = join(projectDir, sessionId, "subagents");
    if (!this.inFlight.has(dir)) {
      this.inFlight.set(dir, this.refresh(dir, life).catch(() => undefined).finally(() => { this.inFlight.delete(dir); }));
    }
    const now = this.now();
    const out: SubagentRun[] = [];
    for (const { id, meta, ended, probe: p, startedAt } of this.facts.get(dir) ?? []) {
      const quiet = now - p.movedAt;
      const state = this.state(p, ended, quiet, life);
      if (!state || (state !== "running" && quiet > SHOW_ENDED_MS)) continue;
      const model = p.model ?? meta.model;
      out.push({
        id, label: meta.label || meta.type, type: meta.type, state,
        ...(startedAt !== null ? { startedAt: Math.round(startedAt) } : {}),
        ...(state !== "running" ? { endedAt: Math.round(p.movedAt) } : {}),
        movedAt: Math.round(p.movedAt),
        ...(state === "running" && p.action ? { action: p.action } : {}),
        ...(p.tokens !== null ? { tokens: p.tokens } : {}),
        ...(model ? { model } : {}),
      });
    }
    return out.sort(agentOrder).slice(0, SUBAGENTS_MAX);
  }

  /** Koniec odczytów w tle (testy). */
  async settled(): Promise<void> {
    while (this.inFlight.size) await Promise.all(this.inFlight.values());
  }

  private async refresh(dir: string, life: SessionLife | null | undefined): Promise<void> {
    const now = this.now();
    const facts = await Promise.all((await this.ids(dir)).map(async (id): Promise<Fact | null> => {
      const file = join(dir, `agent-${id}.jsonl`), metaFile = join(dir, `agent-${id}.meta.json`);
      const st = await lstat(file).catch(() => null);
      if (!st?.isFile()) return null;
      const quiet = now - st.mtimeMs;
      // dawno cichy: czytamy go tylko wtedy, gdy może jeszcze czekać na swoje narzędzie
      if (quiet >= QUIET_MAX_MS && (quiet > MAX_AGE_MS || !sameProcess(life, st.mtimeMs))) return null;
      const meta = await this.meta(metaFile);
      if (!meta) return null;
      const ended = meta.ended && st.mtimeMs <= meta.mtime + FINISH_SLACK_MS;
      if (ended && quiet > SHOW_ENDED_MS) return null;
      const probe = await this.probes.load(file);
      return probe && { id, meta, ended, probe, startedAt: earliest(probe.bornAt, meta.born, meta.mtime) };
    }));
    const known = facts.filter((f): f is Fact => f !== null);
    if (known.length) this.facts.set(dir, known); else this.facts.delete(dir);
  }

  private state(p: AgentProbe, ended: boolean, quiet: number, life: SessionLife | null | undefined): AgentRunState | null {
    if (ended) return p.apiError ? "failed" : "done";
    if (p.endTurn && quiet >= END_TURN_QUIET_MS) return "done";
    // proces młodszy niż ostatni ruch agenta: agent zginął z poprzednim procesem, końca nie znamy
    if (typeof life?.since === "number" && !sameProcess(life, p.movedAt)) return null;
    if (quiet >= QUIET_MAX_MS) return p.pending && sameProcess(life, p.movedAt) ? "running" : null;
    return "running";
  }

  /** Identyfikatory z plików meta; katalog czytany od nowa po zmianie jego mtime. */
  private async ids(dir: string): Promise<string[]> {
    const st = await stat(dir).catch(() => null);
    if (!st) { this.lists.delete(dir); return []; }
    const hit = this.lists.get(dir);
    if (hit && hit.mtime === st.mtimeMs) return hit.ids;
    const ids = (await readdir(dir)).map((f) => META_RE.exec(f)?.[1]).filter((x): x is string => !!x);
    this.lists.set(dir, { mtime: st.mtimeMs, ids });
    return ids;
  }

  private async meta(file: string): Promise<Meta | null> {
    const st = await stat(file).catch(() => null);
    if (!st) return null;
    const hit = this.metas.get(file);
    if (hit && hit.mtime === st.mtimeMs) return hit;
    try {
      const o = JSON.parse(await readFile(file, "utf8"));
      if (!o || typeof o !== "object") return null;
      const type = cleanLabel(o.agentType);
      const label = cleanLabel(o.description) || cleanLabel(o.name);
      if (!label && !type) return null;
      const m: Meta = { mtime: st.mtimeMs, born: st.birthtimeMs, label, type, model: shortModel(o.model), ended: o.finished === true || o.stoppedByUser === true };
      this.metas.set(file, m);
      return m;
    } catch { return hit ?? null; }  // meta właśnie zapisywana: następny odczyt
  }
}
