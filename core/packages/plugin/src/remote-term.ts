/** External tab: agents on another Mac of the same person, for viewing only. The terminal view gets a stand-in process
 *  (`RemotePty`) that shows the agent's name and state. The list comes from the read routes `/api/multiplayer/own*`;
 *  prompts are sent only from the modularOS app.
 *
 *  Kept free of `obsidian` imports so it can be tested with `node --test` and driven from the two-instance trial. */
import { EventEmitter } from "events";

export interface MpResult { status: number; json: any }
/** Local routes for the other Macs, paths relative to `/api/multiplayer/`. `null` = the service did not answer. */
export interface MpHttp {
  get(path: string, timeoutMs?: number): Promise<MpResult | null>;
}

export interface RemoteAgent {
  macId: string;
  macName: string;
  sid: string;
  name: string;
  project: string | null;
  agent: "claude" | "codex";
  state: "idle" | "working";
  pending: boolean;
  canTake: boolean;
  /** One sentence about the agent, when the other Mac sends it (optional field). */
  line: string | null;
}
/** `gone`: the pair is not active any more or the other Mac took the role back (open terminals of it get closed). */
export interface RemoteMac { peerId: string; name: string; agents: RemoteAgent[]; note: string | null; gone?: boolean }
export interface ExternalList { enabled: boolean; macs: RemoteMac[] }

const PREFIX = "/api/multiplayer/";

/** Adapter over the plugin's `dockHttp` (X-MC-Dock: 1, no Origin). */
export function mpHttpOver(dock: { get(port: number, path: string, timeoutMs?: number): Promise<MpResult | null> }, port: () => number): MpHttp {
  return {
    get: (path, timeoutMs = 3000) => dock.get(port(), PREFIX + path, timeoutMs),
  };
}

// ── text from the network → xterm ──

/** Control characters (C0 except tab/newline, DEL, C1, ESC) and bidi overrides are dropped; newlines become CRLF. */
export function cleanRemote(text: unknown, max = 20_000): string {
  if (typeof text !== "string") return "";
  return text.slice(0, max)
    .replace(/\r\n?/g, "\n")
    .replace(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f‎‏‪-‮⁦-⁩]/g, "")
    .replace(/\n/g, "\r\n");
}
const oneLine = (t: unknown, max: number) => cleanRemote(t, max).replace(/\r\n/g, " ").trim();

const dim = (s: string) => `\x1b[2m${s}\x1b[22m`;
const NL = "\r\n";

export function headerLine(a: RemoteAgent): string {
  const where = [a.macName, a.project ?? a.name, a.pending ? "needs approval" : a.state].map((x) => oneLine(x, 80)).filter(Boolean).join(" · ");
  const head = dim(where) + NL;
  return a.line ? head + oneLine(a.line, 120) + NL : head;
}

/** Status lines for refusals and errors of the local routes. */
export function errorLine(r: MpResult | null, mac: string): string {
  if (!r) return "the modularOS service is not answering";
  const code = String(r.json?.error ?? "");
  if (r.status === 404 && (code === "not found" || !code)) return "Other Macs are off on this Mac";
  if (code === "agent-caller") return "this Obsidian was started from an agent shell; reopen it from the Dock";
  if (code === "peer-unknown") return "the service could not tell who is asking; reopen Obsidian from the Dock";
  if (r.status === 502 || code === "unreachable") return `${mac} is offline (asleep?)`;
  if (code === "own-off" || code === "not-own-mac" || r.status === 403) return `${mac} no longer takes prompts from here`;
  if (code === "not-active" || code === "unknown-peer") return `${mac} is not paired any more`;
  return `refused (${oneLine(code || String(r.status), 40)})`;
}

/** Refusals after which the agents of that Mac are no longer shown (role taken back, pair removed, key changed, off). */
export function isRevoked(r: MpResult | null): boolean {
  if (!r) return false;
  const code = String(r.json?.error ?? "");
  if (r.status === 404 && (code === "not found" || !code)) return true;
  return ["own-off", "not-own-mac", "not-active", "unknown-peer", "own-needs-stage-2"].includes(code);
}

/** Keys of open remote terminals that must be closed after a fresh list (other Macs off, Mac gone or revoked). */
export function staleRemoteKeys(list: ExternalList, keys: Iterable<string>): string[] {
  const live = new Map(list.macs.map((m) => [m.peerId, m]));
  return [...keys].filter((k) => {
    if (!list.enabled) return true;
    const m = live.get(k.slice(0, k.indexOf("/")));
    return !m || m.gone === true;
  });
}

// ── how the External tab shows the list (same sections and chip as a local tab) ──

/** Remote agents split like local cards: needs approval → Waiting, working → Working, the rest → Standby. */
export function externalBuckets(list: ExternalList): { standby: RemoteAgent[]; working: RemoteAgent[]; waiting: RemoteAgent[] } {
  const out = { standby: [] as RemoteAgent[], working: [] as RemoteAgent[], waiting: [] as RemoteAgent[] };
  if (!list.enabled) return out;
  for (const m of list.macs) for (const a of m.agents) {
    if (a.pending) out.waiting.push(a);
    else if (a.state === "working") out.working.push(a);
    else out.standby.push(a);
  }
  return out;
}

/** Dot on the External chip: some remote agent waits for approval (same rule as a local tab with a waiting session). */
export function externalHasWaiting(list: ExternalList): boolean {
  return externalBuckets(list).waiting.length > 0;
}

/** Card and terminal name: agent and its Mac (there are no per-Mac headers in the list). */
export function externalCardName(a: RemoteAgent): string {
  return `${a.name} · ${a.macName}`;
}

/** Reasons of Macs without cards (asleep, role taken back, no agents) for the External chip's tooltip; null = none. */
export function externalNote(list: ExternalList): string | null {
  if (!list.enabled) return null;
  const lines = list.macs.filter((m) => m.note && !m.agents.length)
    .map((m) => (m.note!.startsWith(m.name) ? m.note! : `${m.name}: ${m.note}`));
  return lines.length ? lines.join("\n") : null;
}

// ── list of remote agents (on opening External and on Refresh) ──

function agentOf(mac: { peerId: string; name: string }, v: any): RemoteAgent | null {
  if (!v || typeof v.sid !== "string") return null;
  return { macId: mac.peerId, macName: mac.name, sid: v.sid, name: oneLine(v.name, 80) || "agent", project: typeof v.project === "string" ? oneLine(v.project, 80) : null,
    agent: v.agent === "codex" ? "codex" : "claude", state: v.state === "working" ? "working" : "idle", pending: v.pending === true, canTake: v.canTake === true,
    line: typeof v.line === "string" && v.line.trim() ? oneLine(v.line, 120) : null };
}

/** `enabled: false` = no External entry at all (other Macs off, built-in board mode, no service, no own Mac). */
export async function loadExternal(http: MpHttp): Promise<ExternalList> {
  const st = await http.get("status");
  if (!st || st.status !== 200 || st.json?.enabled !== true) return { enabled: false, macs: [] };
  const own = await http.get("own");
  const rows: any[] = own?.status === 200 && Array.isArray(own.json?.macs) ? own.json.macs : [];
  if (!rows.length) return { enabled: false, macs: [] };
  const macs: RemoteMac[] = [];
  for (const m of rows.slice(0, 16)) {
    if (!m || typeof m.peerId !== "string") continue;
    const mac = { peerId: m.peerId, name: oneLine(m.displayName, 40) || "Mac" };
    if (m.state !== "active") { macs.push({ ...mac, agents: [], note: `${mac.name} is not paired any more`, gone: true }); continue; }
    const r = await http.get(`own/${encodeURIComponent(m.peerId)}/agents`, 8000);
    if (r?.status === 200 && Array.isArray(r.json?.agents)) {
      const agents = r.json.agents.map((v: unknown) => agentOf(mac, v)).filter((x: RemoteAgent | null): x is RemoteAgent => x !== null);
      macs.push({ ...mac, agents, note: agents.length ? null : "no agents" });
    } else macs.push({ ...mac, agents: [], note: errorLine(r, mac.name), gone: isRevoked(r) || (r?.status === 403 && !["agent-caller", "peer-unknown"].includes(String(r.json?.error ?? ""))) });
  }
  return { enabled: true, macs };
}

// ── one remote agent in the terminal view ──

/** The view never sends: a prompt to another Mac leaves only from the modularOS app. */
export const VIEW_ONLY = "Send from modularOS on this Mac.";

/** Stand-in for the PTY child process of `TerminalSession`: prints who the agent is and takes no input. */
export class RemotePty extends EventEmitter {
  readonly stdout = new EventEmitter();
  readonly stderr = new EventEmitter();
  readonly stdin = { write: (_d: string | Buffer): boolean => true };
  readonly pid = undefined;
  private killed = false;

  constructor(agent: RemoteAgent) {
    super();
    setTimeout(() => { if (!this.killed) this.stdout.emit("data", Buffer.from(headerLine(agent) + dim(VIEW_ONLY) + NL, "utf8")); }, 0);
  }

  kill(): boolean {
    if (this.killed) return false;
    this.killed = true;
    return true;
  }
}

/** Key of a remote session (one terminal per agent). */
export const remoteKey = (a: { macId: string; sid: string }) => `${a.macId}/${a.sid}`;
