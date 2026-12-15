/** WP-SUPERAGENT-CC §4.2: the one confirmation of a question an agent asks another person is the Claude Code window
 *  the person saw (`AskApprovals`). The service only watches; it never answers a `PermissionRequest`.
 *
 *  1. A `PermissionRequest` of Claude Code with `tool_name: "Bash"` whose command is exactly
 *     `<modularos> ask <NAME> <<'<DELIM>'\n<text>\n<DELIM>` (`<modularos>` = `modularos`, `~/.local/bin/modularos` or
 *     the full path under the home folder; NAME a plain argument `[\p{L}\p{N}._-]+` or in single quotes; nothing before
 *     or after) with a text of at most ASK_APPROVAL_LINES lines and ASK_APPROVAL_CHARS characters is a candidate:
 *     `{sid, name, sha256(text), requestId, at}`. Anything else is nothing.
 *  2. A candidate becomes an approval only with evidence that a person saw the window for that request: the session's
 *     `Notification permission_prompt` while the request is open, or the card shown on the notch (a viewer of the board
 *     when the request came). Without it (an agent without a window, `claude -p`, a subagent in the background) it
 *     never counts.
 *  3. Both go at the first sign the person refused or moved on: the hook dropped (Esc), `moved-on`, a decision that is
 *     not `allow`, `unattended`, the session's `Stop`/`StopFailure`/`SessionEnd`, and after ASK_APPROVAL_TTL_MS at the
 *     latest. At most ASK_APPROVALS_PER_SESSION per session (the oldest goes).
 *  4. `consume(sid, name, text)` takes one matching approval (the same session, the same name after trim, the same
 *     hash); it is used once. Nothing else reads them. */
import { createHash } from "node:crypto";
import { homedir } from "node:os";

/** Lines and characters of a question the Claude Code window shows whole (S1 pkt 6 not checked: the fallback
 *  threshold of §13 Q4; a longer question has no approval and waits for Send in People). */
export const ASK_APPROVAL_LINES = 8;
export const ASK_APPROVAL_CHARS = 600;
/** An approval not used within this time is gone (§4.2 pkt 4). */
export const ASK_APPROVAL_TTL_MS = 5 * 60 * 1000;
/** Candidates and approvals one session may hold at once. */
export const ASK_APPROVALS_PER_SESSION = 2;

export type ApprovalDrop = "disconnect" | "moved-on" | "stop";

interface Entry { sid: string; name: string; hash: string; requestId: string | null; at: number; window: boolean }

/** The question as the command and the route both see it: `\r\n` → `\n`, trimmed. */
export const normalizeAskText = (s: string): string => s.replace(/\r\n?/g, "\n").trim();
const hashOf = (s: string): string => createHash("sha256").update(normalizeAskText(s), "utf8").digest("hex");
const nameKey = (s: string): string => s.normalize("NFC").trim();

/** A plain name never starts with `-` (that would be a flag of the command, `--typed`, `--wait`). */
const NAME_RE = /^(?:([\p{L}\p{N}._][\p{L}\p{N}._-]*)|'([^'\n\r-][^'\n\r]{0,63})')$/u;
const DELIM_RE = /^[A-Za-z_][A-Za-z0-9_]{0,31}$/;

/** The parts of an approvable command, or null. `home` = the home folder (tests). */
export function parseAskCommand(command: string, home: string = homedir()): { name: string; text: string } | null {
  if (typeof command !== "string" || command.length > 8192) return null;
  const cmd = command.replace(/\r\n?/g, "\n");
  const nl = cmd.indexOf("\n");
  if (nl < 0) return null;
  const head = cmd.slice(0, nl);
  const m = /^(\S+) ask (\S+|'[^'\n]*') <<'([^'\n]+)'$/u.exec(head);
  if (!m) return null;
  const bins = new Set(["modularos", "~/.local/bin/modularos", `${home.replace(/\/+$/, "")}/.local/bin/modularos`]);
  if (!bins.has(m[1])) return null;
  const nm = NAME_RE.exec(m[2]);
  if (!nm) return null;
  const name = (nm[1] ?? nm[2] ?? "").trim();
  if (!name) return null;
  const delim = m[3];
  if (!DELIM_RE.test(delim)) return null;
  let rest = cmd.slice(nl + 1);
  // One newline after the closing delimiter is the end of the command; anything else is "after".
  if (rest.endsWith("\n")) rest = rest.slice(0, -1);
  const lines = rest.split("\n");
  if (lines.length < 2 || lines[lines.length - 1] !== delim) return null;
  const body = lines.slice(0, -1);
  // The delimiter inside the text would end the here-document early: the rest would be commands.
  if (body.some((l) => l === delim)) return null;
  const text = normalizeAskText(body.join("\n"));
  if (!text || text.split("\n").length > ASK_APPROVAL_LINES || [...text].length > ASK_APPROVAL_CHARS) return null;
  return { name, text };
}

export class AskApprovals {
  private readonly entries: Entry[] = [];

  constructor(private readonly now: () => number = Date.now, private readonly home: string = homedir()) {}

  /** §4.2 pkt 1–2: a `PermissionRequest` Bash of a Claude Code session. True = it is a candidate now. */
  noteRequest(sid: string, command: string, requestId: string | null, at: number): boolean {
    this.sweep();
    if (typeof sid !== "string" || !sid) return false;
    const p = parseAskCommand(command, this.home);
    if (!p) return false;
    const k = sid.toLowerCase();
    this.entries.push({ sid: k, name: nameKey(p.name), hash: hashOf(p.text), requestId, at, window: false });
    const mine = this.entries.filter((e) => e.sid === k);
    for (const old of mine.slice(0, Math.max(0, mine.length - ASK_APPROVALS_PER_SESSION))) this.remove(old);
    return true;
  }

  /** §4.2 pkt 3: the window for this request was shown (Notification permission_prompt, or the card on the notch). */
  noteWindow(sid: string, requestId: string, _at: number): void {
    this.sweep();
    const k = sid.toLowerCase();
    for (const e of this.entries) if (e.sid === k && e.requestId !== null && e.requestId === requestId) e.window = true;
  }

  /** §4.2 pkt 4: the person refused or moved on. `requestId` null = every entry of the session. */
  dropRequest(sid: string, requestId: string | null, _why: ApprovalDrop): void {
    const k = sid.toLowerCase();
    for (const e of [...this.entries]) if (e.sid === k && (requestId === null || e.requestId === requestId)) this.remove(e);
  }

  /** §4.2 pkt 5–6: one approval of this session for exactly this person and text, used once. */
  consume(sid: string, name: string, text: string): boolean {
    this.sweep();
    const k = sid.toLowerCase(), n = nameKey(name), h = hashOf(text);
    const e = this.entries.find((x) => x.sid === k && x.window && x.name === n && x.hash === h);
    if (!e) return false;
    this.remove(e);
    return true;
  }

  /** Entries held (tests, diagnostics): counts only. */
  count(sid?: string): { candidates: number; approvals: number } {
    this.sweep();
    const list = sid ? this.entries.filter((e) => e.sid === sid.toLowerCase()) : this.entries;
    return { candidates: list.filter((e) => !e.window).length, approvals: list.filter((e) => e.window).length };
  }

  private sweep(): void {
    const now = this.now();
    for (const e of [...this.entries]) if (now - e.at >= ASK_APPROVAL_TTL_MS || e.at > now + ASK_APPROVAL_TTL_MS) this.remove(e);
  }

  private remove(e: Entry): void {
    const i = this.entries.indexOf(e);
    if (i >= 0) this.entries.splice(i, 1);
  }
}
