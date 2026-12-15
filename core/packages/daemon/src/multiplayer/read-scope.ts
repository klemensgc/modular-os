/** Multiplayer, etap 6: what the agent that answers other people (Superagent) may read. The list "What my agent may
 *  read for others" and its seal are gone (WP-MP6 §2.3); the scope is the folders this person works in with agents:
 *
 *  1. folders of open sessions (`host.sessions()`),
 *  2. projects of the board (`host.projects()`),
 *  3. working folders of Claude Code and Codex sessions of the last AGENT_CONTEXT_DAYS days (`cwd` of their records), newest first.
 *
 *  Each one as its real path (`projectReal`: an existing directory, never the root, the home folder or above, `~/.ssh`
 *  and similar, the service's own folder; never `~/Desktop`, `~/Documents` and the like themselves, only folders in
 *  them), without duplicates, at most AGENT_SCOPE_MAX. Folders named in superagent.md
 *  never widen it: any process of the user can edit that file. The scope is computed right before each run.
 *
 *  WP-SUPERAGENT-CC §6.3: (1) before the person allowed Learn (`learn()` null) only 1 and 2, and no session file
 *  (`.jsonl`) is opened, not even to find folders; (2) after it, every folder Learn excludes (`excluded`, and with
 *  `privateOff` every path that looks private) is out; (3) the Superagent's folder (`~/modularOS-guide`) and the
 *  service's own folders are never in the scope. */
import { basename, dirname, join } from "node:path";
import { looksPrivate } from "../core/glauka-prompts-sources";
import { GUIDE_FOLDER } from "../core/guide-bash-guard";
import { caseBlind, projectName, projectReal, storedPath } from "./codex-exec";
import { projectLabels, shownPath } from "./consent";
import { AGENT_SCOPE_MAX } from "./constants";
import type { FlowHost } from "./host";
import { recentCodexSessionFolders, recentSessionFolders } from "./superagent-context";

/** Folders right in the home folder that are never a scope entry by themselves (lower case). */
const BROAD = new Set(["desktop", "documents", "downloads", "movies", "pictures", "music", "public", "applications"]);

/** What the person allowed in Learn (`PromptCollection.consent()`): the folders it leaves out. null = not allowed. */
export interface LearnConsentView { excluded: string[]; privateOff: boolean }

export class ReadScope {
  constructor(private readonly host: FlowHost, private readonly where: () => { home: string; dockDir: string },
    private readonly sessionsRoot: () => string, private readonly now: () => number, private readonly codexRoot?: string,
    private readonly learn: () => Promise<LearnConsentView | null> = async () => null) {}

  /** The Learn consent as of the last `folders()` (the card reads it without waiting). */
  private consent: LearnConsentView | null = null;

  /** Whether past sessions may be read now (the Learn consent); read again before each run. */
  async pastAllowed(): Promise<LearnConsentView | null> {
    try { this.consent = await this.learn(); } catch { this.consent = null; }
    this.asked = true;
    return this.consent;
  }
  /** The consent was asked at least once (before that the card does not know yet). */
  private asked = false;

  /** Folders whose sessions are never read and that are never in the scope (real paths, as stored). */
  excluded(): string[] {
    const home = storedPath(this.where().home);
    return [join(home, GUIDE_FOLDER), storedPath(this.where().dockDir)];
  }

  /** Whether the last read of recent folders found one in scope (null = not read yet), and when. */
  private recent: { at: number; any: boolean } | null = null;
  private reading: Promise<unknown> | null = null;

  /** The folders of the scope (real paths, in the order above). */
  async folders(): Promise<string[]> {
    const consent = await this.pastAllowed();
    const out = this.liveFolders();
    // §6.3 (1): no session file is opened before the Learn consent.
    if (consent && (out.length < AGENT_SCOPE_MAX || !this.recent)) {
      const now = this.now();
      const [claude, codex] = await Promise.all([
        recentSessionFolders({ root: this.sessionsRoot(), now }).catch(() => [] as string[]),
        this.codexRoot ? recentCodexSessionFolders({ root: this.codexRoot, now }).catch(() => [] as string[]) : [],
      ]);
      // Interleave after live projects so neither provider can fill every remaining slot by itself.
      const recent: string[] = [];
      for (let i = 0; i < Math.max(claude.length, codex.length); i++) {
        if (claude[i]) recent.push(claude[i]);
        if (codex[i]) recent.push(codex[i]);
      }
      this.recent = { at: this.now(), any: this.add([], recent).length > 0 };
      this.add(out, recent);
    }
    return out;
  }

  /** Without waiting (the card): true = nothing to read, no open session, no board project and no recent
   *  folder in scope. The recent folders come from the last read, refreshed in the background once a minute; before
   *  the first read the answer is false (the run itself checks again). */
  emptyNow(): boolean {
    if (this.liveFolders().length) return false;
    if (!this.consent) {
      // Before the consent nothing but open sessions and board projects counts; a background look only asks Learn
      // (never a session file). Not asked yet: not known (false, the run itself checks again).
      if (!this.reading) this.reading = this.pastAllowed().catch(() => undefined).finally(() => { this.reading = null; });
      return this.asked;
    }
    if ((!this.recent || this.now() - this.recent.at > 60_000) && !this.reading) {
      this.reading = this.folders().catch(() => undefined).finally(() => { this.reading = null; });
    }
    return this.recent ? !this.recent.any : false;
  }

  /** Folders of open sessions (most recently active first), then projects of the board. */
  private liveFolders(): string[] {
    let sessions: { cwd: string | null; activeAt?: number }[] = [];
    try { sessions = this.host.sessions(); } catch { sessions = []; }
    let projects: { cwd: string }[] = [];
    try { projects = this.host.projects?.() ?? []; } catch { projects = []; }
    const out = this.add([], [...sessions].sort((a, b) => (b.activeAt ?? 0) - (a.activeAt ?? 0)).map((s) => s.cwd));
    return this.add(out, projects.map((p) => p.cwd));
  }

  /** Adds the paths that pass (`projectReal`, not a broad folder of the home folder, no duplicate), up to the limit. */
  private add(out: string[], paths: readonly (string | null | undefined)[]): string[] {
    for (const p of paths) {
      if (out.length >= AGENT_SCOPE_MAX) break;
      const r = p ? projectReal(p, this.where()) : null;
      if (r && !this.broad(r) && !this.outside(r) && !out.includes(r)) out.push(r);
    }
    return out;
  }

  /** §6.3 (2, 3): the Superagent's folder, the service's folders and what Learn leaves out. */
  private outside(real: string): boolean {
    const home = storedPath(this.where().home);
    const fold = caseBlind(home);
    const f = (x: string) => (fold ? x.normalize("NFC").toLowerCase() : x);
    const inside = (x: string, root: string) => f(x) === f(root) || f(x).startsWith(f(root).replace(/\/+$/, "") + "/");
    if (this.excluded().some((x) => inside(real, x))) return true;
    const c = this.consent;
    if (!c) return false;
    if (c.privateOff && looksPrivate(real)) return true;
    return c.excluded.some((x) => typeof x === "string" && x.startsWith("/") && f(x.replace(/\/+$/, "")) === f(real));
  }

  /** A folder right in the home folder that holds everything of one kind (`~/Desktop`, `~/Documents`…): never a scope
   *  entry by itself, though its subfolders may be (a session opened on the Desktop would open all of it). */
  private broad(real: string): boolean {
    const home = storedPath(this.where().home);
    const fold = caseBlind(home);
    const f = (x: string) => (fold ? x.normalize("NFC").toLowerCase() : x);
    return f(dirname(real)) === f(home) && BROAD.has(f(basename(real)).toLowerCase());
  }

  /** The label of each folder as the person reads it: its folder name, or the end of its shown path when two folders
   *  share a name (`projectLabels`; never the home folder). */
  labels(folders: readonly string[]): Map<string, string> {
    const home = this.where().home;
    const rows = projectLabels(folders.map((real) => ({ real, name: projectName(real), path: shownPath(real, home), label: "" })));
    return new Map(rows.map((r) => [r.real, r.label]));
  }

}
