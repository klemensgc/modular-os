/** Multiplayer, etap 6: the visible steps of the agent that answers other people (`GET inbox/{id}/agent-log`, the app
 *  only, and `now` of the board's row). Lines are built by the service from the names of the tools the agent called and
 *  the paths or patterns it gave them: never the content of a file, a tool's output or the agent's text.
 *
 *  - Memory only, at most AGENT_TRACE_LINES lines per request (the oldest go); a restart of the service forgets them.
 *  - Paths are shown as `<folder label>/<path inside it>`; the data file of past sessions as `recent sessions`; anything
 *    else by its last part only. Each line is one line, cut to AGENT_TRACE_LINE_MAX characters. */
import { basename, relative, sep } from "node:path";
import { AGENT_TRACE_LINE_MAX, AGENT_TRACE_LINES } from "./constants";

export interface TraceLine { n: number; at: number; text: string }

interface Trace { lines: TraceLine[]; next: number; done: boolean }

const oneLine = (s: string) => s.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, " ").replace(/\s{2,}/g, " ").trim();
const clip = (s: string, n: number) => (s.length <= n ? s : `${s.slice(0, n - 1)}…`);

/** Where a path is, as the person reads it: a folder of the scope with the path inside it, the data file, or a name. */
export interface TraceWhere { folders: readonly { path: string; label: string }[]; workDir: string | null }

export function showPath(p: string, w: TraceWhere): string {
  if (typeof p !== "string" || !p) return "";
  if (w.workDir && (p === "past-sessions.txt" || p === `./past-sessions.txt` || p === `${w.workDir}${sep}past-sessions.txt`)) return "recent sessions";
  const hit = [...w.folders].sort((a, b) => b.path.length - a.path.length).find((f) => p === f.path || p.startsWith(f.path + sep));
  if (hit) { const rel = relative(hit.path, p); return rel ? `${hit.label}/${rel}` : hit.label; }
  if (w.workDir && (p === w.workDir || p === ".")) return "its working folder";
  return basename(p);
}

/** One step line from a `tool_use` block of the stream (null = nothing to show). */
export function stepOf(name: unknown, input: unknown, w: TraceWhere): string | null {
  if (typeof name !== "string" || name === "StructuredOutput") return null;
  const i = input && typeof input === "object" && !Array.isArray(input) ? input as Record<string, unknown> : {};
  const str = (v: unknown) => (typeof v === "string" ? v : "");
  let text: string;
  if (name === "Read") {
    const shown = showPath(str(i.file_path), w);
    text = shown === "recent sessions" ? "Read recent sessions" : `Read ${shown || "a file"}`;
  } else if (name === "Grep") {
    const where = str(i.path) ? showPath(str(i.path), w) : "its folders";
    text = `Search “${clip(oneLine(str(i.pattern)), 60)}” in ${where}`;
  } else if (name === "Glob") {
    const dir = str(i.path) ? showPath(str(i.path), w) : "";
    text = `List ${dir ? `${dir}/` : ""}${oneLine(str(i.pattern)) || "*"}`;
  } else {
    text = `Use ${name}`;
  }
  return clip(oneLine(text), AGENT_TRACE_LINE_MAX);
}

/** The board's short form of a step: `reading shop-site/pricing.md` (null = none). */
export function nowOf(text: string | null | undefined, max = 80): string | null {
  if (!text) return null;
  const m = /^(Read|Search|List|Use|Started|Done)\b ?(.*)$/.exec(text);
  if (!m) return clip(text, max);
  const verb: Record<string, string> = { Read: "reading", Search: "searching", List: "listing", Use: "using", Started: "starting", Done: "done" };
  return clip(`${verb[m[1]]}${m[2] ? ` ${m[2]}` : ""}`, max);
}

export class AgentTrace {
  private readonly traces = new Map<string, Trace>();
  constructor(private readonly now: () => number, private readonly max = AGENT_TRACE_LINES) {}

  /** A run starts: the request's earlier lines stay (a second run adds to them), `done` goes back to false. */
  begin(id: string): void {
    const t = this.traces.get(id) ?? { lines: [], next: 1, done: false };
    t.done = false;
    this.traces.delete(id);
    this.traces.set(id, t);
    // Requests long over are forgotten first (memory only, a bounded number of requests).
    while (this.traces.size > 100) this.traces.delete(this.traces.keys().next().value!);
    this.add(id, "Started");
  }

  add(id: string, text: string): void {
    const t = this.traces.get(id);
    if (!t) return;
    t.lines.push({ n: t.next++, at: this.now(), text: clip(oneLine(text), AGENT_TRACE_LINE_MAX) });
    if (t.lines.length > this.max) t.lines.splice(0, t.lines.length - this.max);
  }

  end(id: string): void {
    const t = this.traces.get(id);
    if (!t || t.done) return;
    this.add(id, "Done");
    t.done = true;
  }

  /** Lines after `after` (a restart or an unknown request: none, done). */
  read(id: string, after: number): { lines: TraceLine[]; next: number; done: boolean } {
    const t = this.traces.get(id);
    if (!t) return { lines: [], next: Math.max(1, after + 1), done: true };
    return { lines: t.lines.filter((l) => l.n > after), next: t.next, done: t.done };
  }

  /** The last line of a running request (the board's `now`); null when none or over. */
  last(id: string): string | null {
    const t = this.traces.get(id);
    if (!t || t.done || !t.lines.length) return null;
    return t.lines[t.lines.length - 1].text;
  }

  forget(id: string): void { this.traces.delete(id); }
}
