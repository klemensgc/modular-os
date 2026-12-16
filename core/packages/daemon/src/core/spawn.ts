/** Uruchamianie interaktywnych agentów z tablicy (WP-NOC K.5, K0-62): walidacja wejścia `POST /api/spawn`
 *  i limit przesuwny 3/min, 20/h. Samo uruchomienie (host z caps `spawn` albo Terminal.app) robi DockCore.
 *  Czyste funkcje i klasa bez I/O.
 *
 *  Tryb uprawnień startu (2.11.0, WP-SUPERAGENT-CC §21): tryb wybiera wyłącznie usługa. Pole `permissionMode` w żądaniu
 *  nie ma żadnej dozwolonej wartości (każda wartość poza null = 400 `bad-request` z `field`). Start z „+” niesie
 *  `from: "plus"` (jedyna wartość) i dostaje tryb z `plusLaunchMode`: claude `auto` od `GUIDE_AUTO_MIN_CLAUDE` (starszy
 *  albo nieznany Claude Code = bez flagi), codex preset piaskownicy (`CODEX_AUTO_FLAGS`). Start bez `from` (tablica,
 *  głos, budowniczy) jak dotąd bez flagi. Sesję Superagenta w folderze przewodnika otwiera wyłącznie trasa
 *  `POST /api/superagent/session`; start z „+” i `modularos start` w tym folderze = 409 `superagent-folder`. Trybów,
 *  które pomijają uprawnienia, nie ma na żadnej drodze. */
import {
  ANY_PROJECT_ID_RE, SPAWN_RATE, normalizeProjectName, normalizeSpawnPrompt,
  type SpawnRequest,
} from "@mc/shared";
import { claudeVersionAtLeast } from "./claude-cli";
import type { LaunchMode } from "../terminal-app";

/** Najstarszy Claude Code z trybem `auto` (ta sama wartość co `AgentGuideSkill.autoModeMinClaude` w aplikacji; test
 *  pilnuje zgodności). Starsza albo nieznana wersja = Superagent w `manual`, agent z „+” bez flagi trybu. */
export const GUIDE_AUTO_MIN_CLAUDE = "2.1.329";

/** Czy znany Claude Code ma tryb `auto` (nieznana albo zła wersja = nie). */
export function autoModeSupported(claudeVersion: string | null | undefined): boolean {
  return claudeVersionAtLeast(claudeVersion, GUIDE_AUTO_MIN_CLAUDE) === true;
}

/** Tryb startu agenta z „+” albo `modularos start` (2.11.0): claude `auto` przy wspieranej wersji (inaczej null = bez
 *  flagi, tryb użytkownika), codex zawsze `auto` (preset piaskownicy, nie pominięcie zgód). */
export function plusLaunchMode(provider: "claude" | "codex", claudeVersion: string | null | undefined): LaunchMode | null {
  if (provider === "codex") return "auto";
  return autoModeSupported(claudeVersion) ? "auto" : null;
}

/** hostId jak w host-socket.ts (HOST_ID_RE). */
const HOST_ID_RE = /^[\w:.-]{1,128}$/;

export type SpawnParse =
  | { ok: true; req: SpawnRequest }
  | { ok: false; status: 400; body: { error: "bad-request"; field: string } | { error: "needs-confirm" } };

/** Wejście `POST /api/spawn` (K.5). Kolejność: pola (400 `bad-request` + `field`), potem `confirm: true`
 *  (400 `needs-confirm`). Projekt (404/400 bad-path) sprawdza dopiero DockCore. */
export function parseSpawnRequest(o: Record<string, unknown>): SpawnParse {
  const bad = (field: string): SpawnParse => ({ ok: false, status: 400, body: { error: "bad-request", field } });
  if (typeof o.project !== "string" || !ANY_PROJECT_ID_RE.test(o.project)) return bad("project");
  const prompt = normalizeSpawnPrompt(o.prompt);
  if (!prompt.ok) return bad("prompt");
  const provider = o.provider === undefined ? "claude" : o.provider;
  if (provider !== "claude" && provider !== "codex") return bad("provider");
  const name = normalizeProjectName(o.name);
  if (!name.ok) return bad("name");
  const target = o.target === undefined ? "auto" : o.target;
  if (target !== "auto" && target !== "obsidian" && target !== "terminal") return bad("target");
  if (o.hostId !== undefined && o.hostId !== null && (typeof o.hostId !== "string" || !HOST_ID_RE.test(o.hostId))) return bad("hostId");
  // Żaden tryb uprawnień z żądania (2.10.0, §7.3): klucz tylko pusty albo null.
  if (o.permissionMode !== undefined && o.permissionMode !== null) return bad("permissionMode");
  // 2.11.0: pochodzenie startu (tylko „+”); tryb wybiera z niego usługa.
  if (o.from !== undefined && o.from !== null && o.from !== "plus") return bad("from");
  if (o.confirm !== true) return { ok: false, status: 400, body: { error: "needs-confirm" } };
  return { ok: true, req: { project: o.project, prompt: prompt.value, provider, name: name.value, target, hostId: typeof o.hostId === "string" ? o.hostId : null,
    ...(o.from === "plus" ? { from: "plus" as const } : {}) } };
}

/** Adres hooka strażnika (profil sesji Superagenta, `superagent-session.ts`). */
export const guideHookUrl = (port: number): string => `http://127.0.0.1:${port}/hook/decide`;

/** Matcher hooka strażnika w profilu sesji Superagenta: oba narzędzia uruchamiające powłokę. */
export const GUIDE_HOOK_MATCHER = "Bash|Monitor";

/** Limit przesuwny w pamięci (K.5 pkt 2): `perMinute` w 60 s i `perHour` w 3600 s. */
export class SpawnRateLimiter {
  private stamps: number[] = [];
  constructor(private readonly now: () => number = Date.now, private readonly rate: { perMinute: number; perHour: number } = SPAWN_RATE) {}

  private prune(): void {
    const t = this.now();
    this.stamps = this.stamps.filter((s) => t - s < 3600_000);
  }

  /** Ile uruchomień zostało teraz (minimum z dwóch okien). */
  remaining(): number {
    this.prune();
    const t = this.now();
    const minute = this.stamps.filter((s) => t - s < 60_000).length;
    return Math.max(0, Math.min(this.rate.perMinute - minute, this.rate.perHour - this.stamps.length));
  }

  /** 0 = wolno teraz; inaczej ms do zwolnienia miejsca w przekroczonym oknie. */
  retryAfterMs(): number {
    this.prune();
    const t = this.now();
    const minute = this.stamps.filter((s) => t - s < 60_000);
    let wait = 0;
    if (minute.length >= this.rate.perMinute) wait = Math.max(wait, minute[minute.length - this.rate.perMinute] + 60_000 - t);
    if (this.stamps.length >= this.rate.perHour) wait = Math.max(wait, this.stamps[this.stamps.length - this.rate.perHour] + 3600_000 - t);
    return Math.max(0, wait);
  }

  /** Zapis próby (tuż przed wysłaniem do celu). */
  take(): void {
    this.prune();
    this.stamps.push(this.now());
  }
}
