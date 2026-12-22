/** What the service's Codex processes share (`codex-engine.ts`): the limits, the short environment and the reader of the
 *  JSONL event stream of `codex exec --json`. */
import { dirname } from "node:path";

/** One line of the JSONL event stream at most, and the whole stream at most; past either: `too-much-output`. */
export const CODEX_LINE_MAX = 1024 * 1024;
export const CODEX_OUTPUT_MAX = 8 * 1024 * 1024;
/** After TERM to every process of the tree, KILL follows this long later. */
export const CODEX_STOP_GRACE_MS = 1500;
/** How long a stop waits for every recorded process to be gone before it says "not confirmed". */
export const CODEX_STOP_VERIFY_MS = 3000;
/** Environment marker of a Codex process the service started: the peer guard reads it as an agent. The variable keeps
 *  its old name, because processes of an older service may still carry it. */
export const CODEX_TASK_ENV = "MC_MP_CODEX_TASK";

/** Variables a Codex process may inherit (by name); `LC_*` by prefix. Everything else is left out. */
export const CODEX_ENV_KEEP: readonly string[] = Object.freeze(["HOME", "LANG", "USER", "LOGNAME", "TMPDIR", "SHELL",
  "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "no_proxy"]);
const FIXED_PATH = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"];

/** The environment of a Codex process, built from nothing: the short list above, `LC_*`, a fixed PATH with the binary's
 *  directory first, and the marker. */
export function codexEnv(src: NodeJS.ProcessEnv, bin: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(src)) {
    if (typeof v !== "string") continue;
    if (CODEX_ENV_KEEP.includes(k) || /^LC_[A-Z]+$/.test(k)) out[k] = v;
  }
  out.PATH = [...new Set([dirname(bin), ...FIXED_PATH])].join(":");
  out[CODEX_TASK_ENV] = "1";
  return out;
}

/** What a stream said, as far as the service cares (never kept: commands, their output, ids). */
export interface StreamResult { threadStarted: boolean; end: "completed" | "failed" | null; lastMessage: string | null; overflow: boolean; junk: number }

/** Reads the JSONL event stream of `codex exec --json` under limits. Junk (a broken line, not an object, an unknown
 *  type) is counted and skipped; a line over `lineMax` or a stream over `outputMax` sets `overflow` and stops reading. */
export class CodexStream {
  private parts: Buffer[] = [];
  private partBytes = 0;
  private total = 0;
  readonly r: StreamResult = { threadStarted: false, end: null, lastMessage: null, overflow: false, junk: 0 };
  constructor(private readonly lineMax: number, private readonly outputMax: number) {}

  /** false = a limit was crossed (the caller stops the process). */
  feed(chunk: Buffer): boolean {
    if (this.r.overflow) return false;
    this.total += chunk.length;
    if (this.total > this.outputMax) { this.over(); return false; }
    let start = 0;
    for (;;) {
      const nl = chunk.indexOf(10, start);
      const piece = chunk.subarray(start, nl === -1 ? chunk.length : nl);
      if (this.partBytes + piece.length > this.lineMax) { this.over(); return false; }
      if (piece.length) { this.parts.push(piece); this.partBytes += piece.length; }
      if (nl === -1) return true;
      this.line(Buffer.concat(this.parts).toString("utf8"));
      this.parts = [];
      this.partBytes = 0;
      start = nl + 1;
    }
  }

  /** End of the stream: a last line without a newline still counts. */
  close(): StreamResult {
    if (!this.r.overflow && this.partBytes) this.line(Buffer.concat(this.parts).toString("utf8"));
    this.parts = [];
    this.partBytes = 0;
    return this.r;
  }

  private over(): void { this.r.overflow = true; this.parts = []; this.partBytes = 0; this.r.lastMessage = null; }

  private line(text: string): void {
    if (!text.trim() || this.r.end) return;
    let o: unknown;
    try { o = JSON.parse(text); } catch { this.r.junk++; return; }
    if (!o || typeof o !== "object" || Array.isArray(o)) { this.r.junk++; return; }
    const ev = o as { type?: unknown; item?: { type?: unknown; text?: unknown } };
    switch (ev.type) {
      case "thread.started": this.r.threadStarted = true; return;
      case "item.completed":
        if (ev.item && ev.item.type === "agent_message" && typeof ev.item.text === "string") this.r.lastMessage = ev.item.text;
        return;
      case "turn.completed": this.r.end = "completed"; return;
      case "turn.failed": this.r.end = "failed"; return;
      case "turn.started": case "item.started": case "item.updated": case "error": return;
      default: this.r.junk++;
    }
  }
}
