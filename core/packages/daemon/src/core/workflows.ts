/** Multi-agent workflow runs for the desk screen. Claude Code keeps each run of
 *  the Workflow tool under
 *    ~/.claude/projects/<project>/<sessionId>/subagents/workflows/wf_<id>/
 *  with journal.jsonl (launched / started {agentId,label,phase} / result) and one
 *  agent-<id>.jsonl transcript per subagent; the script itself (with its
 *  `export const meta = { name, phases }`) sits in <sessionId>/workflows/scripts/.
 *  When a run ends Claude Code writes its record next to the scripts,
 *  <sessionId>/workflows/wf_<id>.json, with `status` completed | failed | killed — that record is the
 *  end of the run (FOCUS-WF 14.11): without it a run whose agents are quiet is still running (a
 *  subagent in one long Bash call or waiting on a background task writes nothing for many minutes),
 *  and only the old heuristics (no agent and no journal write for a while; agents silent for half an
 *  hour) end a run the CLI never closed (a killed session, a CLI from before the record).
 *  WP-3.0-OBSERWACJA (22.12): `agents[]` and `tokens` say who works, on what and how much; the record's `workflowProgress` gives the
 *  exact numbers of an ended run. The journal also has `failed`, and a retried agent starts again under the same `key`: only its last
 *  start counts, as in Claude Code (before: the abandoned start stayed "running" and the count never closed).
 *  A resumed run (`resumeFromRunId`) goes on under the SAME id: the record of its previous end stays on disk until the new end replaces
 *  it, and the journal goes on after it. A journal written after the record therefore means "running again", and agents of the previous
 *  attempt that never reported a result are gone (their calls start again).
 *  Internal formats — every read is defensive and cached on mtime. */
import { AgentProbeReader, cleanLabel, earliest, sameProcess, shortModel, type AgentProbe, type SessionLife } from "./agent-probe";
import { transcriptPath } from "./claude-agents";
import { agentOrder, type AgentRunState } from "./subagents";

export interface WorkflowPhase { title: string; total: number; done: number; running: number; }
export interface WorkflowAgent { label: string; phase: string; tool: string; }
/** One launched agent of a run (optional field, an older client ignores it). Times in ms; no data = no field. */
export interface WorkflowAgentRun {
  id: string;
  label: string;
  phase: string;
  /** In an ended run "failed" also means: never reported back. */
  state: AgentRunState;
  startedAt?: number;
  endedAt?: number;
  /** Last write of its transcript; the client counts the silence from it. */
  movedAt?: number;
  /** Running only: the tool's description, else the file's name, else the tool's name — never a command or content. */
  action?: string;
  tokens?: number;
  model?: string;
}
/** How a run ended, from its record (absent while it runs, and for a run the CLI never closed). */
export type WorkflowOutcome = "completed" | "failed" | "killed";
export interface WorkflowRun {
  id: string;
  name: string;
  /** "done": completed (the record) or quiet for a while without one; "stopped": failed or killed (the record), or
   *  agents that never reported back and nothing has moved for half an hour (killed or interrupted). */
  state: "running" | "done" | "stopped";
  startedAt: number;
  updatedAt: number;
  total: number;
  done: number;
  phases: WorkflowPhase[];
  running: WorkflowAgent[];
  /** From the run's record (optional field, an older board ignores it). */
  outcome?: WorkflowOutcome;
  /** When the run ended (the record's timestamp), for the record only. */
  endedAt?: number;
  /** Sum over the agents (the record's total once it ended). */
  tokens?: number;
  /** Launched agents, at most WORKFLOW_AGENTS_MAX: running first, then failed, then done, each in start order. */
  agents?: WorkflowAgentRun[];
}

export const WORKFLOW_AGENTS_MAX = 24;

const SHOW_DONE_FOR_MS = 30 * 60 * 1000;   // finished runs stay visible 30 min
const MAX_AGE_MS = 12 * 60 * 60 * 1000;    // ignore runs untouched for 12 h
// Without a record only (see the header): the record ends a run at once.
const IDLE_DONE_MS = 3 * 60 * 1000;        // no running agent and no journal write for 3 min → done
const STALL_MS = 30 * 60 * 1000;           // running agents silent for 30 min → stopped
/** A run without a record is read again at least this often even when its journal stands still (its agents' transcripts move). */
const RECHECK_MS = 15 * 1000;
/** The record is the last thing a run writes: a journal younger than it by more than this = the run was resumed. */
const RESUME_SLACK_MS = 2000;
const OUTCOMES: readonly string[] = ["completed", "failed", "killed"];

interface Cached { mtime: number; recMtime: number | null; at: number; run: WorkflowRun | null; }
interface RunRecord {
  mtime: number; outcome: WorkflowOutcome; at: number;
  name: string; startedAt: number | null; tokens: number | null;
  /** From `workflowProgress`, in launch order; empty = the record has none (the journal counts then). */
  agents: WorkflowAgentRun[];
}
/** A launched agent in the journal; `end` null = not reported back. */
interface JournalAgent { id: string; label: string; phase: string; end: "done" | "failed" | null; }

const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) && v > 0 ? v : null);
/** Tokens over the agents that have them; null = none has. */
const sumTokens = (agents: readonly WorkflowAgentRun[]): number | null => {
  const known = agents.filter((a) => a.tokens !== undefined);
  return known.length ? known.reduce((n, a) => n + a.tokens!, 0) : null;
};

export interface WorkflowReaderOptions {
  now?: () => number;
  /** Home folder of ~/.claude (tests); default: the user's home. */
  home?: string;
  /** Shared transcript reader (with subagents.ts). */
  probes?: AgentProbeReader;
}

export class WorkflowReader {
  private cache = new Map<string, Cached>();
  private metaCache = new Map<string, { name: string; phases: string[] }>();
  private recCache = new Map<string, RunRecord>();
  private journalCache = new Map<string, { mtime: number; size: number; agents: JournalAgent[] }>();
  private readonly now: () => number;
  private readonly probes: AgentProbeReader;

  constructor(private readonly opts: WorkflowReaderOptions = {}) {
    this.now = opts.now ?? Date.now;
    this.probes = opts.probes ?? new AgentProbeReader();
  }

  /** Recent workflow runs started from a Claude session. `life` = its live process (see sameProcess); absent = unknown. */
  runsFor(cwd: string, sessionId: string, life?: SessionLife | null): WorkflowRun[] {
    const fs = require("fs");
    const path = require("path");
    let projectDir = path.dirname(transcriptPath(cwd, sessionId));
    if (this.opts.home) projectDir = path.join(this.opts.home, ".claude", "projects", path.basename(projectDir));
    const root = path.join(projectDir, sessionId, "subagents", "workflows");
    const recDir = path.join(projectDir, sessionId, "workflows");
    let dirs: string[] = [];
    try { dirs = fs.readdirSync(root).filter((d: string) => d.startsWith("wf_")); } catch { return []; }
    const now = this.now();
    const out: WorkflowRun[] = [];
    for (const d of dirs) {
      // Forked/resumed sessions link to the run of the session that launched it — that one owns it.
      try {
        if (fs.lstatSync(path.join(root, d)).isSymbolicLink()) continue;
      } catch { continue; }
      const journal = path.join(root, d, "journal.jsonl");
      let st: any;
      try { st = fs.statSync(journal); } catch { continue; }
      if (now - st.mtimeMs > MAX_AGE_MS) continue;
      const last = this.record(path.join(recDir, `${d}.json`));
      const resumedAfter = last && st.mtimeMs > last.mtime + RESUME_SLACK_MS ? last.mtime : null;
      const rec = resumedAfter === null ? last : null;
      if (rec && now - Math.max(rec.at, st.mtimeMs) > SHOW_DONE_FOR_MS) continue;
      const hit = this.cache.get(journal);
      let run: WorkflowRun | null;
      // A run with its record is final: cached until the journal or the record changes. One without a record is read
      // again on every journal write and every RECHECK_MS (its agents' transcripts move while the journal stands still —
      // a stall read once must not stick, as it did before 14.11).
      const fresh = !!hit && hit.mtime === st.mtimeMs && hit.recMtime === (rec?.mtime ?? null)
        && (rec !== null || (hit.run?.state !== "running" && now - hit.at < RECHECK_MS));
      if (fresh) run = hit!.run;
      else {
        const got = this.readRun(path.join(root, d), d, journal, st, path.join(recDir, "scripts"), rec, life, resumedAfter);
        run = got.run;
        // an ended run whose agents are still being read (AgentProbeReader works in the background) is not final yet: read again next time
        if (got.whole || !rec) this.cache.set(journal, { mtime: st.mtimeMs, recMtime: rec?.mtime ?? null, at: now, run });
        else this.cache.delete(journal);
      }
      if (!run) continue;
      if (run.state !== "running" && now - run.updatedAt > SHOW_DONE_FOR_MS) continue;
      out.push(run);
    }
    return out.sort((a, b) => b.startedAt - a.startedAt);
  }

  private scriptMeta(scriptsDir: string, id: string): { name: string; phases: string[] } {
    const key = `${scriptsDir}::${id}`;
    const hit = this.metaCache.get(key);
    if (hit) return hit;
    const fs = require("fs");
    const path = require("path");
    let meta = { name: "", phases: [] as string[] };
    try {
      const file = fs.readdirSync(scriptsDir).find((f: string) => f.endsWith(`${id}.js`));
      if (file) {
        const src = String(fs.readFileSync(path.join(scriptsDir, file), "utf8")).slice(0, 8000);
        const block = /export\s+const\s+meta\s*=\s*\{([\s\S]*?)\n\}/.exec(src)?.[1] ?? "";
        const name = /\bname\s*:\s*(['"`])(.*?)\1/.exec(block)?.[2] ?? file.replace(new RegExp(`-?${id}\\.js$`), "");
        const phases: string[] = [];
        const re = /\btitle\s*:\s*(['"`])(.*?)\1/g;
        let m: RegExpExecArray | null;
        while ((m = re.exec(block))) phases.push(m[2]);
        meta = { name, phases };
      }
    } catch {}
    this.metaCache.set(key, meta);
    return meta;
  }

  /** The run's end record (<sessionId>/workflows/wf_<id>.json): its status and when it ended; null = none (yet), unreadable or an
   *  unknown status. Cached on mtime (the record is written once, tens of KB). */
  private record(file: string): RunRecord | null {
    const fs = require("fs");
    let st: any;
    try { st = fs.statSync(file); } catch { return null; }
    const hit = this.recCache.get(file);
    if (hit && hit.mtime === st.mtimeMs) return hit;
    let out: RunRecord | null = null;
    try {
      const o = JSON.parse(String(fs.readFileSync(file, "utf8")));
      const status = typeof o?.status === "string" ? o.status : "";
      if (OUTCOMES.includes(status)) {
        const ts = typeof o.timestamp === "string" ? Date.parse(o.timestamp) : NaN;
        const agents = recordAgents(o.workflowProgress);
        out = {
          mtime: st.mtimeMs, outcome: status as WorkflowOutcome, at: Number.isFinite(ts) ? ts : st.mtimeMs,
          name: cleanLabel(o.workflowName), startedAt: num(o.startTime), tokens: num(o.totalTokens) ?? sumTokens(agents), agents,
        };
      }
    } catch { out = null; }
    // an unreadable record (being written) is tried again on the next read
    if (out) this.recCache.set(file, out);
    return out;
  }

  /** Launched agents from the journal, in launch order. A start repeated under the same `key` replaces the one before it, unless
   *  that one reported a result. Cached on mtime and size: the results in it can be long. */
  private journalAgents(journal: string, st: any): JournalAgent[] | null {
    const hit = this.journalCache.get(journal);
    if (hit && hit.mtime === st.mtimeMs && hit.size === st.size) return hit.agents;
    const fs = require("fs");
    let text = "";
    try { text = String(fs.readFileSync(journal, "utf8")); } catch { return null; }
    const byId = new Map<string, JournalAgent>();
    const byKey = new Map<string, string>();
    for (const line of text.split("\n")) {
      if (!line) continue;
      let o: any;
      try { o = JSON.parse(line); } catch { continue; }
      if (typeof o?.agentId !== "string") continue;
      if (o.type === "started") {
        const prev = typeof o.key === "string" ? byKey.get(o.key) : undefined;
        if (prev !== undefined && prev !== o.agentId && byId.get(prev)?.end !== "done") byId.delete(prev);
        if (typeof o.key === "string") byKey.set(o.key, o.agentId);
        byId.set(o.agentId, { id: o.agentId, label: String(o.label ?? ""), phase: String(o.phase ?? ""), end: null });
      } else if (o.type === "result" || o.type === "failed") {
        const a = byId.get(o.agentId);
        if (a) a.end = o.type === "result" ? "done" : "failed";
      }
    }
    const agents = [...byId.values()];
    this.journalCache.set(journal, { mtime: st.mtimeMs, size: st.size, agents });
    return agents;
  }

  private readRun(dir: string, id: string, journal: string, st: any, scriptsDir: string, rec: RunRecord | null, life?: SessionLife | null, resumedAfter: number | null = null): { run: WorkflowRun | null; whole: boolean } {
    const fs = require("fs");
    const path = require("path");
    const inJournal = this.journalAgents(journal, st);
    if (!inJournal) return { run: null, whole: true };
    const meta = this.scriptMeta(scriptsDir, id);
    const name = meta.name || rec?.name || id;
    /** The last write of each transcript (null = no file) and what its tail says, once read. */
    const facts = new Map<string, { movedAt: number | null; p: AgentProbe | null }>();
    let whole = true;
    const statOf = (f: string) => { try { return fs.statSync(f); } catch { return null; } };
    const files = new Map<string, { own: any; born: number | null }>();
    if (!rec?.agents.length) for (const a of inJournal) {
      const own = statOf(path.join(dir, `agent-${a.id}.jsonl`)), side = statOf(path.join(dir, `agent-${a.id}.meta.json`));
      files.set(a.id, { own, born: earliest(own?.birthtimeMs, own?.mtimeMs, side?.birthtimeMs, side?.mtimeMs) });
    }
    // where this attempt begins: after the previous end's record, or (a session killed before it wrote one) with the process that launched
    // the newest agents; null = the first attempt
    const since = typeof life?.since === "number" ? life.since : null;
    const from = resumedAfter ?? (!rec && since !== null && inJournal.some((a) => (files.get(a.id)?.born ?? 0) > since) ? since : null);
    const inherited = (a: JournalAgent) => from !== null && (files.get(a.id)?.born ?? Infinity) <= from;
    const launched = inJournal.filter((a) => a.end === "done" || !inherited(a));
    const resumed = inJournal.some(inherited);
    let birth = (!resumed && st.birthtimeMs) || st.mtimeMs;
    let lastMove = st.mtimeMs;
    const agents: WorkflowAgentRun[] = rec?.agents.length ? rec.agents : launched.map((a) => {
      const file = path.join(dir, `agent-${a.id}.jsonl`);
      const { own = null, born = null } = files.get(a.id) ?? {};
      const old = inherited(a);
      const movedAt: number | null = own?.mtimeMs ?? null;
      const p = own ? this.probes.peek(file) : null;
      if (own && p?.movedAt !== movedAt) whole = false;
      facts.set(a.id, { movedAt, p });
      if (born !== null && born < birth && !old) birth = born;
      if (!a.end && movedAt !== null) lastMove = Math.max(lastMove, movedAt);
      // ended without a report: a killed run, or an agent the script gave up on
      const state: AgentRunState = a.end ?? (rec ? "failed" : "running");
      return {
        id: a.id, label: cleanLabel(a.label), phase: cleanLabel(a.phase), state,
        ...(born !== null ? { startedAt: Math.round(born) } : {}),
        ...(state !== "running" && movedAt !== null ? { endedAt: Math.round(movedAt) } : {}),
        ...(movedAt !== null ? { movedAt: Math.round(movedAt) } : {}),
        ...(state === "running" && p?.action ? { action: p.action } : {}),
        // a result taken over from the previous attempt costs nothing in this one (Claude Code counts it the same way)
        ...(p?.tokens && !old ? { tokens: p.tokens } : {}),
        ...(p?.model ? { model: p.model } : {}),
      };
    });
    // counts: the record's own list once it ended, else the journal
    const counted: { phase: string; state: AgentRunState }[] = rec?.agents.length ? rec.agents
      : launched.map((a) => ({ phase: a.phase, state: a.end ?? (rec ? "failed" : "running") }));
    const order = meta.phases.slice();
    for (const a of counted) if (a.phase && !order.includes(a.phase)) order.push(a.phase);
    const phases: WorkflowPhase[] = order.map((title) => ({ title, total: 0, done: 0, running: 0 }));
    for (const a of counted) {
      const ph = phases.find((p) => p.title === a.phase);
      if (!ph) continue;
      ph.total++;
      if (a.state === "done") ph.done++;
      else if (a.state === "running") ph.running++;
    }
    const total = counted.length, done = counted.filter((a) => a.state === "done").length;
    const view = (list: WorkflowAgentRun[], tokens: number | null) => ({
      ...(tokens !== null ? { tokens } : {}),
      ...(list.length ? { agents: list.slice().sort(agentOrder).slice(0, WORKFLOW_AGENTS_MAX) } : {}),
    });
    if (rec) {
      // Ended: nothing runs any more (a killed run leaves agents without a result — they are not running either).
      return { whole, run: {
        id, name, state: rec.outcome === "completed" ? "done" : "stopped", startedAt: rec.startedAt ?? birth,
        updatedAt: Math.max(lastMove, rec.at), total, done, phases, running: [],
        outcome: rec.outcome, endedAt: rec.at, ...view(agents, rec.tokens ?? sumTokens(agents)),
      } };
    }
    const now = this.now();
    const active = launched.filter((a) => !a.end);
    // an agent in one very long command writes nothing: the run stands still, but the session's process waits for that tool
    // (a tail not read yet counts as waiting: a false end would stay in the ledger, a late one comes with the next read)
    const waits = () => active.some((a) => {
      const f = facts.get(a.id);
      return !!f && f.movedAt !== null && sameProcess(life, f.movedAt) && (f.p?.movedAt === f.movedAt ? f.p.pending : true);
    });
    const state: WorkflowRun["state"] = active.length === 0
      ? (now - st.mtimeMs <= IDLE_DONE_MS ? "running" : total > 0 && done === 0 ? "stopped" : "done")
      // nothing moved since the session's process started: the agents died with the previous one
      : (since !== null && !sameProcess(life, lastMove)) || (now - lastMove > STALL_MS && !waits()) ? "stopped" : "running";
    const shown = state === "running" ? agents : agents.map((a) => {
      if (a.state !== "running") return a;
      const { action: _a, ...rest } = a;
      return { ...rest, state: "failed" as const };
    });
    return { whole, run: {
      id, name, state, startedAt: birth, updatedAt: lastMove, total, done, phases,
      running: active.slice(0, 6).map((a) => ({ label: a.label, phase: a.phase, tool: facts.get(a.id)?.p?.tool ?? "" })),
      ...view(shown, sumTokens(shown)),
    } };
  }
}

/** Agents of an ended run from its record (`workflowProgress`, one entry per launched agent). */
function recordAgents(progress: unknown): WorkflowAgentRun[] {
  if (!Array.isArray(progress)) return [];
  const out: WorkflowAgentRun[] = [];
  for (const p of progress) {
    if (p?.type !== "workflow_agent" || typeof p.agentId !== "string") continue;
    const startedAt = num(p.startedAt), ran = num(p.durationMs), moved = num(p.lastProgressAt), tokens = num(p.tokens), model = shortModel(p.model);
    const endedAt = startedAt !== null && ran !== null ? startedAt + ran : moved;
    out.push({
      id: p.agentId, label: cleanLabel(p.label), phase: cleanLabel(p.phaseTitle), state: p.state === "done" ? "done" : "failed",
      ...(startedAt !== null ? { startedAt } : {}), ...(endedAt !== null ? { endedAt } : {}), ...(moved !== null ? { movedAt: moved } : {}),
      ...(tokens !== null ? { tokens } : {}), ...(model ? { model } : {}),
    });
  }
  return out;
}
