import { execFile, spawn, type ChildProcess, type ExecFileException } from "node:child_process";
import { randomUUID } from "node:crypto";
import { rmSync } from "node:fs";
import { mkdtemp } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { DockAgent } from "./dock-server";
import type { MineView } from "./mine";
import { CommanderVoice } from "./commander-voice";
import { commanderLanguage, commanderSystemPrompt } from "./commander-prompt";
import { COMMANDER_MAX_MESSAGE, SPAWN_PROMPT_MAX, normalizeSpawnPrompt, validCommanderPrompt, type SpawnProvider } from "@mc/shared";
import { DISABLE_ALL_HOOKS } from "./judge";
import type { PeerInfo } from "./peer-guard";
import { defaultDockProfile, isVoiceBackend, type DockProfile, type Language, type VoiceBackend } from "../settings-store";
import { GlaukaFiles, GlaukaFilesError, autopilotDirFor, type CallCategory } from "./glauka-files";
import { AdvisorStore } from "./glauka-advisors";
import { glaukaGalleryRoute, isGlaukaGalleryPath, glaukaPromptsRoute, isGlaukaPromptsPath, type GlaukaRouteResult } from "./glauka-routes";
import { PromptCollection } from "./glauka-prompts";
import { RecentPrompts, type RecentN, type LivePrompt } from "./glauka-recent";
import { Vault } from "./glauka-vault";
import { OnboardingLearn } from "./onboarding-learn";
import { onboardingRoute, type OnboardingRouteResult } from "./onboarding-routes";
import { dummyVaultModel, type VaultModelRequest } from "./glauka-vault-model";
import { homedir } from "node:os";
import { workDay, type JournalEntry } from "./journal";
import type { JournalDayState } from "./journal-backfill";
import { GlaukaModels, modelArgs, childEnv, runWithModel, type ClaudeRun, type ModelChoice, type ModelGroup } from "./glauka-model";
import { workArchiveFor, type WorkEntry } from "./work-archive";
import { CodexEngine, CodexEngineError } from "./codex-engine";

// Reguły tekstu żyją w @mc/shared; re-eksport utrzymuje dotychczasowe importy z "./commander".
export { COMMANDER_MAX_MESSAGE, validCommanderPrompt };
const MAX_TARGETS = 8;
const PLAN_TTL = 5 * 60_000;
const MAX_PLANS = 32;
/** Akcje planu (K0-58): najwyżej tyle akcji i tyle identyfikatorów w jednym zamknięciu. */
const MAX_ACTIONS = 8;
/** Komunikat wyłączenia na ścieżce Glauki (Learn, vault; bez nazwy planera). */
const GLAUKA_OFF = "Glauka is turned off.";
const MAX_CLOSE_IDS = 64;
/** Akcja superagenta wykonywana od razu po planie (K0-58): zamknięcie sesji (wiele id) albo obserwacja (id, on/off).
 *  Wysyłka tekstu do agentów (deliveries) zostaje osobnym krokiem z kliknięciem. */
export type CommanderAction = { kind: "close"; ids: string[] } | { kind: "watch"; id: string; on: boolean };

/** Propozycja uruchomienia agenta (WP-NOC K.7, K0-62): serwer NIGDY jej nie wykonuje; strona otwiera kartę
 *  uruchomienia z tymi polami, a dopiero „Start” woła `POST /api/spawn` (z potwierdzeniem i limitem). */
export interface CommanderSpawn { project: string; projectLabel: string; prompt: string; provider: SpawnProvider }

export interface CommanderPlan {
  id: string;
  source: "model" | "direct";
  reply: string;
  deliveries: { agentId: string; agentName: string; prompt: string }[];
  /** Akcje close/watch (tylko tryb modelu); serwer wykonuje je od razu i zwraca uchwyt cofnięcia. */
  actions: CommanderAction[];
  /** Propozycja uruchomienia (tylko tryb modelu, nigdy razem z deliveries ani actions); null = brak. */
  spawn: CommanderSpawn | null;
  expiresAt: number;
}

/** Projekt widziany przez planera (K.7): najwyżej 20, kolejność `projects[]` demona. */
export interface CommanderProject { id: string; label: string; state: string; open: number }
/** Projekt z listy demona (wejście `listProjects`): `canSpawn` decyduje, czy propozycja jest ważna. */
export type CommanderProjectSource = CommanderProject & { canSpawn: boolean };
const MAX_PROJECTS = 20;
export interface CommanderResult { agentId: string; agentName: string; ok: boolean; message: string }
export interface CommanderCapabilities {
  name: "Glauka";
  plannerAvailable: boolean;
  directAvailable: boolean;
  /** Demon sam transkrybuje nagranie strony (ffmpeg + whisper-cli + model; `voice.backend` auto|whisper). */
  transcription: boolean;
  /** Wystarczy WAV PCM 16 kHz mono 16 bit z aplikacji: whisper-cli + model, bez ffmpeg (spec D1 v2 §3.5, §7.1). */
  transcriptionWav: boolean;
  maxMessageChars: number;
  maxTargets: number;
  /** Profil głosu z `deps.profile()` (spec D5 v2 §8.5b, K0-13): `voice.backend` (kolejność silników wybiera
   *  aplikacja, K0-22) i język (`-l` whispera, język planera). Czytany przy każdym wywołaniu. */
  voice: { backend: VoiceBackend; language: Language };
  /** Silnik modelu (planer, vault): Claude Code (`claude -p`) albo, bez niego, Codex (`codex exec`); brak pola = żaden. */
  engine?: "claude" | "codex";
  /** Galeria i Learn (dziennik, doradcy, zbiór promptów, okno Recent, vault). WP-SUPERAGENT-CC §16.3 (2.10.0): rozmowa,
   *  wątki, sugestie, `did`, warstwy persony, szkic i Look sowy przeszły do sesji dnia Superagenta, więc ich pól nie ma.
   *  Brak = stary demon. */
  glauka?: { v: 1; journal: "on" | "off"; gallery?: 1; advisors?: 1; prompts?: 1; recent?: 1; vault?: 1 };
}
/** Zdolności, gdy planera nie ma (tryb embedded bez commandera); typowany odpowiednik domyślnych z dock-server.ts
 *  (`voice.backend: "off"` — bez planera nikt nie transkrybuje; spec D5 v2 §8.5b). */
export function defaultCommanderCapabilities(): CommanderCapabilities {
  return { name: "Glauka", plannerAvailable: false, directAvailable: false, transcription: false, transcriptionWav: false, maxMessageChars: COMMANDER_MAX_MESSAGE, maxTargets: MAX_TARGETS,
    voice: { backend: "off", language: "pl" } };
}
export class CommanderError extends Error {
  /** `reason` = krótki kod przyczyny dla aplikacji (np. `no-claude`); trasa oddaje go obok zdania w `error`.
   *  `limitS` = limit w sekundach przy `model-timeout` (aplikacja mówi, ile czekała). */
  constructor(public readonly status: number, message: string, public readonly reason?: string, public readonly limitS?: number) { super(message); }
}
/** Brak Claude Code i Codexa na tym Macu: jedno zdanie dla każdej trasy Glauki i przyczyna, po której aplikacja pokazuje stan. */
export const NO_CLAUDE_TEXT = "Glauka needs Claude Code or Codex. Nothing was sent.";
/** Z6: twardy limit wywołań modelu (429). `message` = zdanie dla właściciela (trasa planu oddaje je w `error`). */
export class CommanderLimitError extends CommanderError {
  readonly code = "calls-limit";
  constructor(message: string, readonly text: string, readonly until: number) { super(429, message); }
}
/** Wiersz kontekstu planera. Pola `list`, `age`, `unseen` tylko przy zbiorze „moich” (`CommanderOptions.mine`). */
export interface CommanderPlannerAgent {
  id: string; name: string; group: string; detail: string;
  /** The supervisor's own sentence about what the agent does now (≤ 120 chars), present only after a judge verdict (main list only). */
  report?: string;
  canPrompt: boolean;
  /** `main` = lista główna widgetu (`mine.visible`), `recent` = „Recent” (`mine.others` bez `stale`). */
  list?: "main" | "recent";
  /** Czas w obecnym stanie: pracuje od (tura), czeka od, skończył / bezczynny od — „12 min”, „3 h”, „2 d”. */
  age?: string;
  /** Koniec tury, którego właściciel jeszcze nie obejrzał (`mine.unseen`). */
  unseen?: true;
}
export interface CommanderPlannerInput {
  message: string;
  agents: CommanderPlannerAgent[];
  history: { message: string; reply: string }[];
  /** Runda nocna (K.7): projekty do propozycji `spawn`; brak pola = demon bez projektów. */
  projects?: CommanderProject[];
}
export interface CommanderSendContext { peer?: PeerInfo | null }
/** Kontekst planu z serwera: dekoracja wierszy decyzjami mostka (`request`), żeby Glauka widziała pytania agentów. */
export interface CommanderPlanContext {
  decorate?(rows: DockAgent[]): DockAgent[];
  /** Klient zamknął połączenie: wywołanie modelu jest przerywane. */
  signal?: AbortSignal;
}
/** Dziennik pracy dla Learn i vaultu (demon; brak = bez dziennika). */
export interface CommanderGlaukaDeps {
  /** Wpisy dnia (okno Recent bierze z nich prompty z ostatnich 24 h). */
  readDay(day: string): Promise<{ entries: JournalEntry[]; state: JournalDayState }>;
  journalOn(): boolean;
  /** Strefa dnia roboczego (testy); brak = strefa Maca. */
  timeZone?: string;
  /** Log klas. */
  log?(event: string, fields?: Record<string, string | number | boolean | null>): void;
  /** GLAUKA-AUTOPILOT §7: katalog dziennika; obok niego `autopilot/` (galeria, zbiór promptów, vault, licznik wywołań).
   *  Brak = bez galerii, Learn i licznika. */
  journalDir?: string;
}
interface StoredPlan { plan: CommanderPlan; sessions: Map<string, string | null> }
export interface CommanderOptions {
  bin: string | null;
  listAgents(): DockAgent[];
  /** ctx.peer: klient HTTP /api/commander/send z peer guard (krok 11) — do audytu wysyłki. */
  deliver(agentId: string, sessionId: string, prompt: string, ctx?: CommanderSendContext): Promise<{ ok: boolean; message: string }>;
  /** Runda nocna (K.7): projekty demona (kolejność K.1); brak = planer bez `spawn`. */
  listProjects?(): CommanderProjectSource[];
  /** Zbiór „moich” (model sprzątania, `computeMine` demona) z tej samej migawki co `listAgents()`. Gdy jest, planer
   *  (bez jawnych `agentIds`) widzi i może celować wyłącznie w `mine.visible` + „Recent” bez `stale` — jak widget.
   *  Brak albo wyjątek = dawny kontekst (wszystkie wiersze, najwyżej 64). */
  mine?(rows: readonly DockAgent[]): MineView | null;
  /** Synthetic tests inject a planner and never start Claude or real terminals. */
  planner?: (input: CommanderPlannerInput) => Promise<unknown>;
  /** Dziennik pracy i katalog galerii (Learn, vault, doradcy). */
  glauka?: CommanderGlaukaDeps;
  now?: () => number;
  voice?: CommanderVoice;
  /** Profil właściciela (`deps.profile()` demona, K0-14): imię i język promptu planera, `capabilities.voice`.
   *  Wołany przy każdym `plan()` w trybie modelu i przy każdym `capabilities()` — zmiana z ustawień działa
   *  bez restartu. Brak (tryb embedded) = `defaultDockProfile()`: bez imienia, `pl`, `auto`. */
  profile?: () => DockProfile;
  /** Agent Gallery 1B: katalog domowy dla reguł kontekstu doradcy (testy); brak = `os.homedir()`. */
  galleryHome?: string;
  /** Agent Gallery 2B: katalogi źródeł promptów (testy, piaskownica); brak = `<home>/.claude` i `$CODEX_HOME` albo `<home>/.codex`. */
  promptSources?: { claudeDir: string; codexDir: string };
  /** Agent Gallery 2B: model budowy vaultu (atrapa w testach; `"dummy"` = wbudowana atrapa bez sieci); pierwszeństwo przed `bin`. */
  glaukaVaultModel?: ((req: VaultModelRequest) => Promise<unknown>) | "dummy";
  /** Model i wysiłek grup (ustawienia; czytanie kart, odpowiadający Multiplayera); brak = wartości domyślne w pamięci procesu. */
  models?: GlaukaModels;
  /** Binarka Codexa (getter; usługa rozwiązuje ją w tle). Bez Claude Code (`bin`) model Glauki idzie przez `codex exec`. */
  codexBin?(): string | null;
  /** Silnik `codex exec` (testy: katalog, `ps`, limity); brak = domyślny. */
  codexEngine?: CodexEngine;
}

/** argv `claude -p` planera planera: tylko lokalne ustawienia i zero hooków (krok 10 instaluje
 *  hooki http na każde zdarzenie — planer nie może ich wyzwalać). */
export function commanderArgs(schema: string, system: string, model: string[] = modelArgs(null)): string[] {
  return ["-p", ...model, "--safe-mode", "--no-session-persistence", "--tools", "", "--disable-slash-commands",
    "--strict-mcp-config", "--mcp-config", '{"mcpServers":{}}', "--setting-sources", "local", "--settings", DISABLE_ALL_HOOKS,
    "--output-format", "json", "--json-schema", schema, "--system-prompt", system];
}

function object(value: unknown): value is Record<string, unknown> {
  return !!value && typeof value === "object" && !Array.isArray(value);
}

/** Schemat odpowiedzi planera (`--json-schema`): reply, deliveries i — od rundy focus — opcjonalne actions
 *  (close: ids, watch: id + on). Identyfikatory ograniczone do agentów z wejścia. */
export function commanderSchema(agentIds: string[], projectIds?: string[], codexOnly = false): object {
  const idSchema = { type: "string", ...(agentIds.length ? { enum: agentIds } : {}) };
  // Runda nocna (K.7): propozycja uruchomienia — tylko gdy demon podał projekty.
  const spawn = projectIds ? { spawn: { anyOf: [{ type: "null" }, { type: "object", additionalProperties: false,
    properties: { project: { type: "string", ...(projectIds.length ? { enum: projectIds } : {}) }, prompt: { type: "string", maxLength: SPAWN_PROMPT_MAX },
      provider: { type: "string", enum: codexOnly ? ["codex"] : ["claude", "codex"] } }, required: ["project", "prompt"] }] } } : {};
  return { type: "object", additionalProperties: false,
    properties: {
      ...spawn,
      reply: { type: "string", maxLength: 600 },
      deliveries: { type: "array", maxItems: MAX_TARGETS, items: { type: "object", additionalProperties: false,
        properties: { agentId: idSchema, prompt: { type: "string", maxLength: COMMANDER_MAX_MESSAGE } }, required: ["agentId", "prompt"] } },
      actions: { type: "array", maxItems: MAX_ACTIONS, items: { type: "object", additionalProperties: false,
        properties: { kind: { type: "string", enum: ["close", "watch"] }, ids: { type: "array", maxItems: MAX_CLOSE_IDS, items: idSchema }, id: idSchema, on: { type: "boolean" } },
        required: ["kind"] } },
    }, required: ["reply", "deliveries"] };
}

/** Walidacja akcji z odpowiedzi modelu: brak = []; każda akcja tylko do znanych agentów z wejścia; zła = 502 (nic nie wykonano). */
export function parseCommanderActions(raw: unknown, known: string[]): CommanderAction[] {
  if (raw === undefined || raw === null) return [];
  const bad = () => new CommanderError(502, "The assistant proposed an invalid action. Nothing was done.");
  if (!Array.isArray(raw) || raw.length > MAX_ACTIONS) throw bad();
  const out: CommanderAction[] = [];
  for (const a of raw) {
    if (!object(a)) throw bad();
    if (a.kind === "close") {
      if (!Array.isArray(a.ids) || !a.ids.length || a.ids.length > MAX_CLOSE_IDS || a.ids.some((id) => typeof id !== "string" || !known.includes(id))) throw bad();
      out.push({ kind: "close", ids: [...new Set(a.ids as string[])] });
    } else if (a.kind === "watch") {
      if (typeof a.id !== "string" || !known.includes(a.id) || typeof a.on !== "boolean") throw bad();
      out.push({ kind: "watch", id: a.id, on: a.on });
    } else throw bad();
  }
  return out;
}

/** Walidacja propozycji `spawn` z odpowiedzi modelu (K.7): projekt z listy z `canSpawn`, prompt wg reguł K.5
 *  (`normalizeSpawnPrompt`; pusty dopuszczalny — kartę uzupełnia człowiek), provider claude|codex (domyślnie claude).
 *  Cokolwiek złego → null (bez błędu: plan z odpowiedzią zostaje, tylko bez karty). */
export function parseCommanderSpawn(raw: unknown, projects: readonly CommanderProjectSource[], codexOnly = false): CommanderSpawn | null {
  if (!object(raw)) return null;
  const p = typeof raw.project === "string" ? projects.find((x) => x.id === raw.project) : undefined;
  if (!p || !p.canSpawn) return null;
  const prompt = normalizeSpawnPrompt(raw.prompt ?? "");
  if (!prompt.ok) return null;
  const provider = raw.provider === undefined || raw.provider === null ? (codexOnly ? "codex" : "claude") : raw.provider;
  if (codexOnly && provider !== "codex") return null;
  if (provider !== "claude" && provider !== "codex") return null;
  return { project: p.id, projectLabel: p.label, prompt: prompt.value ?? "", provider };
}

/** Najwięcej wierszy w kontekście planera (dawny limit `all.slice(0, 64)`). */
const MAX_INPUT_AGENTS = 64;

/** Wiersz zbioru „moich” dla planera: z której listy i czy koniec nieobejrzany. */
export interface CommanderScoped { agent: DockAgent; list?: "main" | "recent"; unseen?: boolean }

/** Wiek do kontekstu: „<1 min”, „12 min”, „3 h” (do 48 h), „2 d”. */
export function commanderAge(ms: number | null | undefined): string | null {
  if (typeof ms !== "number" || !Number.isFinite(ms) || ms < 0) return null;
  const min = Math.floor(ms / 60_000);
  if (min < 1) return "<1 min";
  if (min < 60) return `${min} min`;
  const h = Math.floor(min / 60);
  return h < 48 ? `${h} h` : `${Math.floor(h / 24)} d`;
}

/** Czas w obecnym stanie: pracujący — od początku tury (`elapsedMs`), reszta — od ostatniego znaku życia (`ageMs`,
 *  dla czekającego to czas czekania). */
function stateAgeMs(a: DockAgent, now: number): number | null {
  if (a.group === "working" && typeof a.elapsedMs === "number") return a.elapsedMs;
  if (typeof a.ageMs === "number") return a.ageMs;
  return typeof a.lastActive === "number" ? now - a.lastActive : null;
}

/** Kolejność przeglądu „co teraz”: pracuje, czeka na właściciela, skończył i nieobejrzany, reszta listy głównej. */
function nowRank(a: DockAgent, unseen: boolean): number {
  if (a.group === "working") return 0;
  if (a.group === "needs") return 1;
  if (a.group === "done" && unseen) return 2;
  return 3;
}

/** Kontekst superagenta = ten sam model co widget (stare sesje nie zasłaniają bieżących):
 *  najpierw `mine.visible` (pracujący, czekający, skończeni nieobejrzani, reszta listy głównej), potem czekający z
 *  „Recent”, potem reszta „Recent”. Wiersze `stale` (stare pytanie w sesji bez żywego terminala), schowane gestem,
 *  zamknięte, puste terminale i sesje spoza „Recent” nie trafiają w ogóle — widget też ich nie liczy jako czekających
 *  ani aktywnych. `null` = brak widoku (dawny kontekst). */
export function commanderScope(rows: readonly DockAgent[], view: MineView | null): CommanderScoped[] | null {
  if (!view || !Array.isArray(view.visible) || !Array.isArray(view.others)) return null;
  const byId = new Map(rows.map((a) => [a.id, a]));
  const stale = new Set(view.stale ?? []);
  const unseen = new Set(view.unseen ?? []);
  const pick = (ids: readonly string[], list: "main" | "recent") => ids.flatMap((id, i) => {
    const a = byId.get(id);
    return a && !a.closed && !a.empty && !stale.has(id) ? [{ s: { agent: a, list, unseen: unseen.has(id) } as CommanderScoped, i }] : [];
  });
  const rank = (x: { s: CommanderScoped; i: number }) => nowRank(x.s.agent, x.s.unseen === true);
  const main = pick(view.visible, "main").sort((x, y) => rank(x) - rank(y) || x.i - y.i);
  const recent = pick(view.others, "recent");
  const waiting = recent.filter((x) => x.s.agent.group === "needs");
  const rest = recent.filter((x) => x.s.agent.group !== "needs");
  return [...main, ...waiting, ...rest].slice(0, MAX_INPUT_AGENTS).map((x) => x.s);
}

/** Wiersz wejścia planera. Bez `list` (dawny kontekst) kształt jak przed modelem sprzątania; „Recent” zwięźle:
 *  `detail` ≤ 80 znaków, bez zdania nadzorcy. */
function plannerRow(s: CommanderScoped, now: number): CommanderPlannerAgent {
  const a = s.agent;
  const brief = s.list === "recent";
  const report = !brief && a.report?.now?.trim() ? a.report.now.trim().slice(0, 120) : null;
  const age = s.list ? commanderAge(stateAgeMs(a, now)) : null;
  return { id: a.id, name: a.name.slice(0, 120), group: a.group, detail: a.detail.text.slice(0, brief ? 80 : 300),
    ...(report ? { report } : {}), canPrompt: a.canPrompt === true,
    ...(s.list ? { list: s.list } : {}), ...(age ? { age } : {}), ...(s.list && s.unseen ? { unseen: true as const } : {}) };
}

/** planer proposes only. Sending is a separate, one-use user action, and every
 * destination is checked again by both this service and the terminal adapter. */
export class Commander {
  private plans = new Map<string, StoredPlan>();
  private planning = false;
  private stopped = false;
  private child: ChildProcess | null = null;
  /** Wywołania `codex exec` (silnik bez Claude Code); `close()` kończy całe drzewo każdego. */
  private readonly codex: CodexEngine;
  private history: { message: string; reply: string }[] = [];
  private tempDir: string | null = null;
  private readonly now: () => number;
  private readonly voice: CommanderVoice;
  /** Model i wysiłek grup (ustawienia + znacznik poziomu nieprzyjętego). */
  readonly models: GlaukaModels;

  /** Folder autopilota (GLAUKA-AUTOPILOT §7: licznik wywołań, galeria); null = bez plików. Katalog powstaje przy pierwszym użyciu. */
  private readonly files: GlaukaFiles | null;
  /** Agent Gallery 1B: doradcy w plikach; null bez folderu autopilota. Doradca idzie do sesji dnia (§16.2). */
  private readonly advisors: AdvisorStore | null;
  /** Agent Gallery 2B: zbiór promptów, okno Recent, vault; null bez folderu autopilota. */
  private readonly prompts: PromptCollection | null;
  private readonly recent: RecentPrompts | null;
  private readonly vault: Vault | null;
  /** Onboarding 2 (plan §1, §3): krok Learn okna Set Up nad zbiorem i vaultem galerii; null bez folderu autopilota. */
  private readonly onboarding: OnboardingLearn | null;

  constructor(private readonly options: CommanderOptions) {
    this.now = options.now ?? Date.now; this.voice = options.voice ?? new CommanderVoice();
    this.codex = options.codexEngine ?? new CodexEngine();
    this.models = options.models ?? new GlaukaModels();
    const jd = options.glauka?.journalDir;
    this.files = jd ? new GlaukaFiles({ dir: autopilotDirFor(jd), rules: () => GLAUKA_RULES_RETIRED, now: () => this.now() }) : null;
    this.advisors = this.files ? new AdvisorStore({ dir: this.files.dir, now: () => this.now(), ...(options.galleryHome ? { home: options.galleryHome } : {}) }) : null;
    if (this.files && this.advisors) {
      const home = options.galleryHome ?? homedir();
      const src = options.promptSources ?? { claudeDir: join(home, ".claude"), codexDir: process.env.CODEX_HOME || join(home, ".codex") };
      const store = this.advisors;
      const log = options.glauka?.log;
      this.prompts = new PromptCollection({ autopilotDir: this.files.dir, ...src, now: () => this.now(), ...(log ? { log } : {}),
        // Domyślne po zgodzie: Glauka z oknem 50; usunięcie zbioru = Off.
        onConsent: async (on) => { await store.list(); if (!on || (await store.readGallery()).recent === 0) await store.setRecent(on ? 50 : 0); } });
      this.recent = new RecentPrompts({ collection: this.prompts, ...src, size: async () => (await store.readGallery()).recent as RecentN,
        setSize: async (n) => { await store.setRecent(n); },
        agentName: (sid) => { try { return this.options.listAgents().find((a) => a.sessionId === sid)?.name ?? null; } catch { return null; } },
        live: () => this.livePrompts(), now: () => this.now(), ...(log ? { log } : {}) });
      this.vault = new Vault({ autopilotDir: this.files.dir, collection: this.prompts, model: (req) => this.runVaultModel(req), now: () => this.now(), ...(log ? { log } : {}) });
    } else { this.prompts = null; this.recent = null; this.vault = null; }
    const files = this.files, advisors = this.advisors;
    this.onboarding = files && advisors && this.prompts && this.vault ? new OnboardingLearn({ autopilotDir: files.dir, prompts: this.prompts, vault: this.vault,
      advisors: async () => { const l = (await advisors.list()).advisors.filter((a) => a.id !== "glauka"); return { enabled: l.filter((a) => a.enabled).length, total: l.length }; },
      claudeAvailable: () => !this.stopped && !!(options.glaukaVaultModel || options.bin),
      engine: () => this.stopped ? null : options.glaukaVaultModel ? "claude" : this.engine(),
      notesPaths: () => ({ vault: this.vault!.dir, prompts: this.prompts!.dir }),
      now: () => this.now(), ...(options.glauka?.log ? { log: options.glauka.log } : {}) }) : null;
    // Po starcie usługi: niedokończony odczyt albo budowa z onboardingu rusza dalej (bez zamiaru = nic).
    if (this.onboarding) { const ob = this.onboarding; void Promise.resolve().then(() => this.stopped ? "none" : ob.resume()).catch(() => "none"); }
  }
  /** Magazyn doradców galerii (§16.2: plik doradcy dla sesji dnia) albo null bez folderu autopilota. */
  advisorStore(): AdvisorStore | null { return this.advisors; }
  /** Agent Gallery 1B: `/api/glauka/advisors` po peer guardzie serwera (§16.3: bez `/advisors/context` i `/advisor/ask`). */
  async glaukaGallery(path: string, o: Record<string, unknown>): Promise<GlaukaRouteResult> {
    if (!isGlaukaGalleryPath(path)) return { status: 404, body: { ok: false, error: "not-found" } };
    if (!this.advisors) return { status: 501, body: { ok: false, error: "glauka-gallery-unavailable" } };
    return glaukaGalleryRoute(this.advisors, o);
  }
  /** Agent Gallery 2B: `/api/glauka/prompts`, `/recent`, `/vault` po peer guardzie serwera. */
  async glaukaPrompts(path: string, o: Record<string, unknown>): Promise<GlaukaRouteResult> {
    if (!isGlaukaPromptsPath(path)) return { status: 404, body: { ok: false, error: "not-found" } };
    if (!this.prompts || !this.recent || !this.vault) return { status: 501, body: { ok: false, error: "glauka-prompts-unavailable" } };
    return glaukaPromptsRoute(this.prompts, this.recent, this.vault, path, o);
  }
  /** Onboarding 2: czy usługa obsługuje `POST /api/onboarding` (pole `onboarding: 1` w /api/capabilities). */
  onboardingAvailable(): boolean { return !!this.onboarding; }
  /** Onboarding 2: `POST /api/onboarding` po peer guardzie serwera (plan §1). */
  async onboardingRoute(o: Record<string, unknown>): Promise<OnboardingRouteResult> {
    if (!this.onboarding) return { status: 501, body: { ok: false, error: "onboarding-unavailable" } };
    return onboardingRoute(this.onboarding, o);
  }
  /** Prompty z żywego dziennika (dziś i wczoraj) z nazwami agentów — dla okna Recent. */
  private async livePrompts(): Promise<LivePrompt[]> {
    const g = this.options.glauka;
    if (!g) return [];
    const now = this.now();
    const out: LivePrompt[] = [];
    for (const at of [now, now - 24 * 3600_000]) {
      try {
        const day = await g.readDay(workDay(at, g.timeZone));
        for (const e of day.entries) if (e.kind === "prompt" && e.sid && now - e.at <= 24 * 3600_000) out.push({ at: e.at, sid: e.sid, agent: e.agent, project: e.project, text: e.text });
      } catch { /* dziennik jest dodatkiem */ }
    }
    return out;
  }
  /** Model budowy vaultu: atrapa albo `claude -p` (limit 90 s) na wspólnym liczniku; limit = `{status:429}` (pauza budowy). */
  private async runVaultModel(req: VaultModelRequest): Promise<unknown> {
    const m = this.options.glaukaVaultModel;
    if (m) {
      try { await this.reserveCall(true, "vault"); } catch (e) { throw e instanceof CommanderLimitError ? { status: 429, text: e.text } : e; }
      return m === "dummy" ? dummyVaultModel(req) : m(req);
    }
    return this.runClaudeJson(JSON.stringify(req.schema), req.system, req.input, 90_000, "The vault batch did not finish.", "glauka", "vault")
      .catch((e) => { throw e instanceof CommanderLimitError ? { status: 429, text: e.text } : e; });
  }
  /** Folder autopilota albo null (stara usługa / tryb embedded). */
  glaukaFiles(): GlaukaFiles | null { return this.files; }

  /** Wpisy archiwum pracy (`/api/glauka/work`; brief telefonu z kart ich nie używa). */
  async workEntries(): Promise<WorkEntry[]> {
    if (!this.files) return [];
    return workArchiveFor(join(this.files.dir, "vault")).entries().catch(() => []);
  }
  get cwd(): string | null { return this.tempDir; }
  capabilities(): CommanderCapabilities {
    const profile = this.profile();
    const engine = this.stopped ? null : this.engine();
    return { name: "Glauka", plannerAvailable: !this.stopped && !!(engine || this.options.planner),
      ...(engine ? { engine } : {}),
      directAvailable: !this.stopped, transcription: this.voice.available(), transcriptionWav: this.voice.availableWav(),
      maxMessageChars: COMMANDER_MAX_MESSAGE, maxTargets: MAX_TARGETS,
      voice: { backend: isVoiceBackend(profile.voice?.backend) ? profile.voice.backend : "auto", language: commanderLanguage(profile.language) },
      ...(this.options.glauka ? { glauka: { v: 1 as const, journal: this.glaukaJournalOn() ? "on" as const : "off" as const,
        ...(this.advisors ? { gallery: 1 as const, advisors: 1 as const } : {}),
        ...(this.prompts ? { prompts: 1 as const, recent: 1 as const, vault: 1 as const } : {}) } } : {}) };
  }
  private glaukaJournalOn(): boolean { try { return this.options.glauka?.journalOn() === true; } catch { return false; } }
  /** Zbiór „moich” z gettera; wyjątek albo brak = null (dawny kontekst — plan nie pada przez model sprzątania). */
  private mineOf(rows: readonly DockAgent[]): MineView | null {
    if (!this.options.mine) return null;
    try { return this.options.mine(rows) ?? null; } catch { return null; }
  }
  /** Profil z gettera (wyjątek gettera albo brak = domyślny: `/api/agents` i plan nie padają przez ustawienia). */
  private profile(): DockProfile {
    try { return this.options.profile?.() ?? defaultDockProfile(); } catch { return defaultDockProfile(); }
  }
  transcribe(raw: unknown, signal?: AbortSignal): Promise<string> { return this.voice.transcribe(raw, signal); }
  /** Prace, które zatrzymanie usługi przerwie: odpowiedź planera, transkrypcja. */
  activeWork(): number {
    if (this.stopped) return 0;
    return (this.planning ? 1 : 0) + (this.voice.busy ? 1 : 0);
  }
  close() {
    this.stopped = true;
    this.voice.close();
    this.plans.clear();
    this.history = [];
    this.child?.kill("SIGKILL");
    this.child = null;
    void this.codex.stop();
    if (this.tempDir) { try { rmSync(this.tempDir, { recursive: true, force: true }); } catch {} }
    this.tempDir = null;
  }

  /** WP-SUPERAGENT-CC §16.3: rozmowa z personą (`persona`) i przygotowanie nowego agenta (`spawnFor`) przeszły do sesji
   *  dnia Superagenta; plan z takim polem = 410 `retired` bez wywołania modelu (trasa w `dock-server.ts` oddaje
   *  `{ok:false, error:"retired", field}`). Plan bez tych pól działa jak dotąd (czat strony tablicy poza trybem sowy). */
  async plan(raw: unknown, ctx: CommanderPlanContext = {}): Promise<CommanderPlan> {
    const retired = retiredPlanField(raw);
    if (retired) throw new CommanderError(410, "retired", retired);
    if (this.stopped) throw new CommanderError(503, "The assistant is off.");
    if (!object(raw) || typeof raw.message !== "string") throw new CommanderError(400, "Type a message for the assistant.");
    const message = raw.message.trim().replace(/\r\n?/g, "\n");
    if (!validCommanderPrompt(message)) throw new CommanderError(400, "Wiadomość może mieć do 4000 znaków; wpisz zwykły tekst, bez komend / lub ! na początku.");
    const mode = raw.mode ?? "model";
    if (mode !== "model" && mode !== "direct") throw new CommanderError(400, "Unknown assistant mode.");
    const all = this.options.listAgents();
    let ids: string[] | undefined;
    if (raw.agentIds !== undefined) {
      if (!Array.isArray(raw.agentIds) || raw.agentIds.length > MAX_TARGETS
        || raw.agentIds.some((id) => typeof id !== "string" || !all.some((a) => a.id === id))) throw new CommanderError(400, "Wybierz dostępnych agentów (maksymalnie 8).");
      ids = [...new Set(raw.agentIds as string[])];
    }
    // Bez jawnych odbiorców planer widzi tylko „moich” (widget), nie ogon historii: stare pytania, schowane, puste
    // terminale i sesje spoza „Recent” nie trafiają ani do kontekstu, ani do schematu (deliveries, actions).
    const scoped = ids?.length ? null : commanderScope(all, this.mineOf(all));
    const agents = ids?.length ? all.filter((a) => ids!.includes(a.id)) : scoped ? scoped.map((s) => s.agent) : all.slice(0, MAX_INPUT_AGENTS);
    let reply: string;
    let proposed: unknown;
    let proposedActions: unknown = undefined;
    let proposedSpawn: unknown = undefined;
    let projects: CommanderProjectSource[] = [];
    if (mode === "direct") {
      if (!ids?.length) throw new CommanderError(400, "Tryb bezpośredni wymaga wskazania agentów.");
      reply = "Przygotowano Twój tekst bez zmian. To tryb bezpośredni, bez odpowiedzi modelu. Sprawdź odbiorców i wyślij.";
      proposed = ids.map((agentId) => ({ agentId, prompt: message }));
    } else {
      if (!this.capabilities().plannerAvailable) throw new CommanderError(503, NO_CLAUDE_TEXT, "no-claude");
      if (this.planning) throw new CommanderError(409, "A reply is already being prepared. Wait for it to finish.");
      this.planning = true;
      try {
        if (this.options.listProjects) {
          try { projects = this.options.listProjects().slice(0, MAX_PROJECTS); } catch { projects = []; }
        }
        const input: CommanderPlannerInput = { message,
          agents: scoped ? scoped.map((s) => plannerRow(s, this.now())) : agents.map((a) => plannerRow({ agent: a }, this.now())),
          history: this.history.slice(-4),
          ...(this.options.listProjects ? { projects: projects.map((p) => ({ id: p.id, label: p.label.slice(0, 120), state: p.state, open: p.open })) } : {}),
        };
        const output = await (this.options.planner ? this.options.planner(input) : this.runPlanner(input, ctx.signal));
        if (!object(output) || typeof output.reply !== "string" || !output.reply.trim() || output.reply.length > 2000) throw new CommanderError(502, "The model returned an invalid reply. Nothing was sent.");
        reply = output.reply.trim();
        proposed = output.deliveries;
        proposedActions = output.actions;
        proposedSpawn = output.spawn;
      } catch (error) {
        if (error instanceof CommanderError) throw error;
        throw new CommanderError(503, "The model did not answer. Nothing was sent. You can use direct mode.");
      } finally { this.planning = false; }
    }
    if (this.stopped) throw new CommanderError(503, "The assistant was turned off. Nothing was sent.");
    if (!Array.isArray(proposed) || proposed.length > MAX_TARGETS) throw new CommanderError(502, "Nieprawidłowa lista odbiorców. Nic nie wysłano.");
    const seen = new Set<string>();
    const deliveries = proposed.map((d) => {
      if (!object(d) || typeof d.agentId !== "string" || seen.has(d.agentId) || !validCommanderPrompt(d.prompt)) throw new CommanderError(502, "Nieprawidłowy prompt lub odbiorca. Nic nie wysłano.");
      const agent = agents.find((a) => a.id === d.agentId);
      if (!agent) throw new CommanderError(502, "The reply named an unknown agent. Nothing was sent.");
      seen.add(d.agentId);
      return { agentId: agent.id, agentName: agent.name, prompt: d.prompt };
    });
    const actions = parseCommanderActions(proposedActions, agents.map((a) => a.id));
    // K.7: spawn nigdy razem z deliveries ani actions (wtedy odrzucony), tylko projekt z listy z canSpawn.
    const spawn = deliveries.length || actions.length ? null : parseCommanderSpawn(proposedSpawn, projects, this.engine() === "codex");
    const plan: CommanderPlan = { id: randomUUID(), source: mode, reply, deliveries, actions, spawn, expiresAt: this.now() + PLAN_TTL };
    for (const [id, p] of this.plans) if (p.plan.expiresAt <= this.now()) this.plans.delete(id);
    while (this.plans.size >= MAX_PLANS) this.plans.delete(this.plans.keys().next().value!);
    this.plans.set(plan.id, { plan, sessions: new Map(deliveries.map((d) => [d.agentId, all.find((a) => a.id === d.agentId)?.sessionId ?? null])) });
    if (mode === "model") this.history = [...this.history, { message, reply }].slice(-4);
    return structuredClone(plan);
  }

  async send(raw: unknown, ctx?: CommanderSendContext): Promise<{ ok: boolean; results: CommanderResult[] }> {
    if (!object(raw) || typeof raw.planId !== "string") throw new CommanderError(400, "Brak identyfikatora planu.");
    const stored = this.plans.get(raw.planId);
    if (this.stopped || !stored || stored.plan.expiresAt <= this.now()) throw new CommanderError(409, "Plan wygasł albo został już wysłany. Przygotuj nowy.");
    // Optional agentId sends one delivery of the plan; the rest stays in the plan for a later send.
    const only = typeof raw.agentId === "string" ? raw.agentId : null;
    const picked = only === null ? stored.plan.deliveries : stored.plan.deliveries.filter((d) => d.agentId === only);
    if (only !== null && picked.length === 0) throw new CommanderError(409, "Ten szkic został już wysłany albo nie należy do planu.");
    // Consume before awaiting: double-taps and concurrent requests cannot resend.
    const rest = stored.plan.deliveries.filter((d) => !picked.includes(d));
    if (rest.length) stored.plan = { ...stored.plan, deliveries: rest };
    else this.plans.delete(raw.planId);
    const results: CommanderResult[] = [];
    for (const d of picked) {
      const agent = this.options.listAgents().find((a) => a.id === d.agentId);
      const sid = stored.sessions.get(d.agentId);
      let result: { ok: boolean; message: string };
      if (this.stopped) result = { ok: false, message: "The assistant was turned off." };
      else if (!agent || !sid || agent.sessionId !== sid) result = { ok: false, message: "Sesja zmieniła się albo nie jest połączona. Otwórz terminal." };
      else if (agent.request || !agent.canPrompt) result = { ok: false, message: "Agent pracuje, czeka na decyzję lub ma szkic. Otwórz terminal." };
      else {
        try { result = await this.options.deliver(d.agentId, sid, d.prompt, ctx); }
        catch { result = { ok: false, message: "Wysyłka nie powiodła się. Sprawdź terminal przed ponowieniem." }; }
      }
      results.push({ agentId: d.agentId, agentName: d.agentName, ...result });
    }
    return { ok: results.length > 0 && results.every((r) => r.ok), results };
  }

  private async runPlanner(input: CommanderPlannerInput, signal?: AbortSignal): Promise<unknown> {
    const codexOnly = this.engine() === "codex";
    const schema = commanderSchema(input.agents.map((a) => a.id), input.projects?.map((p) => p.id), codexOnly);
    // Profil czytany przy każdym planie (K0-14): imię jako dana JSON, język pl/en (spec D5 v2 §8.5a).
    const profile = this.profile();
    const mine = input.agents.some((a) => a.list !== undefined);
    const system = commanderSystemPrompt({ ownerName: profile.ownerName, language: profile.language, codexOnly, ...(mine ? { mine: true } : {}) });
    return this.runClaudeJson(JSON.stringify(schema), system, input, 60_000,
      "Model nie przygotował odpowiedzi (błąd lub limit 60 s). Nic nie wysłano. Możesz wybrać tryb bezpośredni.", "planner", "talk", signal);
  }

  /** Neutralny katalog `mc-dock-mars-*` (jeden na instancję). */
  private async ensureTempDir(glauka = false): Promise<string> {
    if (!this.tempDir) {
      const dir = await mkdtemp(join(tmpdir(), "mc-dock-mars-"));
      // close() w trakcie: nie zostawiaj katalogu i nie startuj planera.
      if (this.stopped) { try { rmSync(dir, { recursive: true, force: true }); } catch {} throw new CommanderError(503, glauka ? GLAUKA_OFF : "The assistant was turned off."); }
      if (!this.tempDir) this.tempDir = dir;
      else { try { rmSync(dir, { recursive: true, force: true }); } catch {} }
    }
    return this.tempDir!;
  }

  /** Z6: twardy limit wywołań. Odmowa = `CommanderLimitError(429)` z gotowym zdaniem; każdy inny błąd licznika jest pomijany. */
  private async reserveCall(glauka: boolean, category: CallCategory = "talk"): Promise<void> {
    // Przegląd po szlifie (17.11) #6: bez plików Glauki nie ma licznika, więc wywołanie Glauki odmawia zamiast iść bez limitu.
    if (!this.files) {
      if (glauka) throw new CommanderError(503, "Glauka cannot count her model calls right now. Nothing was sent.");
      return;
    }
    try { await this.files.reserveCall({ category }); }
    catch (e) {
      if (e instanceof GlaukaFilesError && e.status === 429) {
        throw new CommanderLimitError(glauka ? e.text ?? "Glauka reached her model call limit." : "The model call limit was reached. Try again later.", e.text ?? "", e.until ?? 0);
      }
    }
  }

  /** Jedno wywołanie `claude -p` z `--json-schema` (argv `commanderArgs`: model i wysiłek grupy rozmowy, zero narzędzi,
   *  zero hooków) w katalogu `mc-dock-mars-*`; wejście JSON na stdin, wynik = `structured_output`. Wspólne dla planera i Glauki. */
  private async runClaudeJson(schema: string, system: string, input: unknown, timeoutMs: number, failMessage: string, who: "planner" | "glauka" = "planner", category: CallCategory = "talk", signal?: AbortSignal, choice?: ModelChoice): Promise<unknown> {
    return (await this.runModelJson(schema, system, input, timeoutMs, failMessage, who, category, signal, choice)).value;
  }

  /** Jak `runClaudeJson`, z modelem, który naprawdę odpowiedział (`result.modelUsage`). */
  private async runModelJson(schema: string, system: string, input: unknown, timeoutMs: number, failMessage: string, who: "planner" | "glauka", category: CallCategory, signal: AbortSignal | undefined, choice?: ModelChoice): Promise<{ value: unknown; used: string | null }> {
    const glauka = who === "glauka";
    if (!this.options.bin) {
      const cx = this.codexBinNow();
      if (cx) return { value: await this.runCodexJson(cx, schema, system, input, null, timeoutMs, failMessage, glauka, category, signal), used: null };
    }
    // Dawny planer (bez persony Glauki) zostaje przy sonnet bez wysiłku; Glauka bierze model rozmowy z ustawień.
    const r = await this.runModel((flags) => commanderArgs(schema, system, flags), JSON.stringify(input), timeoutMs, 512 * 1024, failMessage, glauka, category, signal,
      choice ?? (glauka ? this.models.choice("conversation") : null), "conversation");
    if (!r.result || !("structured_output" in r.result)) throw new CommanderError(502, glauka ? "Glauka could not read the model's answer. Nothing was sent." : "The model's answer could not be read. Nothing was sent.");
    return { value: r.result.structured_output, used: r.used };
  }

  /** Silnik modelu Glauki: Claude Code, gdy jest; inaczej Codex; inaczej żaden. */
  private engine(): "claude" | "codex" | null {
    return this.options.bin ? "claude" : this.codexBinNow() ? "codex" : null;
  }
  private codexBinNow(): string | null {
    try { return this.options.codexBin?.() ?? null; } catch { return null; }
  }

  /** Jedno wywołanie `codex exec` w miejsce `claude -p` (`codex-engine.ts`): ten sam licznik i kategoria, ten sam limit
   *  czasu, przerwanie po rozłączeniu klienta i po `close()` (całe drzewo procesów), te same kody błędów co droga Claude. */
  private async runCodexJson(bin: string, schema: string, system: string, input: unknown, image: { mediaType: string; data: string } | null,
    timeoutMs: number, failMessage: string, glauka: boolean, category: CallCategory, signal?: AbortSignal): Promise<unknown> {
    await this.reserveCall(glauka, category);
    const off = () => new CommanderError(503, glauka ? GLAUKA_OFF : "The assistant was turned off.");
    if (this.stopped) throw off();
    if (signal?.aborted) throw new CommanderError(499, "The client left. Nothing was sent.", "client-gone");
    try {
      return await this.codex.run({ bin, schema: JSON.parse(schema) as object, system, input: JSON.stringify(input), timeoutMs, signal, image });
    } catch (e) {
      if (this.stopped) throw off();
      const cls = e instanceof CodexEngineError ? e.cls : "codex-error";
      if (cls === "client-gone") throw new CommanderError(499, "The client left. Nothing was sent.", "client-gone");
      if (cls === "stopped") throw off();
      if (cls === "timeout" && glauka) {
        const s = Math.round(timeoutMs / 1000);
        throw new CommanderError(504, `Glauka got no answer from the model in ${s} s. Nothing was sent.`, "model-timeout", s);
      }
      if (cls === "bad-output") throw new CommanderError(502, glauka ? "Glauka could not read the model's answer. Nothing was sent." : "The model's answer could not be read. Nothing was sent.");
      throw new CommanderError(503, failMessage);
    }
  }

  /** Wspólna droga procesu `claude`: rezerwacja w liczniku przed startem (limit = 429, proces nie startuje), model i
   *  wysiłek z zamkniętej listy, środowisko bez zmiennych wysiłku sesji nadrzędnej, najwyżej jedno ponowienie bez flagi,
   *  której CLI nie przyjął (bez drugiej rezerwacji: odrzucone wywołanie nie zużyło odpowiedzi). */
  private async runModel(build: (flags: string[]) => string[], stdin: string, timeoutMs: number, maxBuffer: number, failMessage: string, glauka: boolean,
    category: CallCategory, signal: AbortSignal | undefined, choice: ModelChoice | null, group: ModelGroup) {
    if (!this.options.bin) throw new CommanderError(503, glauka ? NO_CLAUDE_TEXT : "Claude Code was not found.", "no-claude");
    // GLAUKA-AUTOPILOT §1.7 + Z6: rezerwacja w liczniku (planer i Glauka) przed startem procesu; limit = 429, `claude` nie startuje.
    await this.reserveCall(glauka, category);
    const cwd = await this.ensureTempDir(glauka);
    if (signal?.aborted) throw new CommanderError(499, "The client left. Nothing was sent.", "client-gone");
    const off = () => new CommanderError(503, glauka ? GLAUKA_OFF : "The assistant was turned off.");
    const gone = () => new CommanderError(499, "The client left. Nothing was sent.", "client-gone");
    const exec = (args: string[]) => new Promise<ClaudeRun>((resolve, reject) => {
      if (this.stopped) return reject(off());
      if (signal?.aborted) return reject(gone());
      const done = (error: ExecFileException | null, stdout: string | Buffer, stderr: string | Buffer) => {
        signal?.removeEventListener("abort", stop);
        if (this.child === child) this.child = null;
        if (this.stopped) return reject(off());
        if (signal?.aborted) return reject(gone());
        resolve({ error, stdout: String(stdout ?? ""), stderr: String(stderr ?? "") });
      };
      const opts = { cwd, timeout: timeoutMs, maxBuffer, env: childEnv() };
      const child = execFile(this.options.bin!, args, { ...opts, killSignal: "SIGKILL" }, done);
      const stop = () => { try { child.kill("SIGKILL"); } catch { /* już zakończony */ } };
      signal?.addEventListener("abort", stop, { once: true });
      this.child = child;
      child.stdin?.on("error", () => {});
      child.stdin?.end(stdin);
    });
    const log = this.options.glauka?.log;
    const r = await runWithModel(choice ?? {}, build, exec, log ? (e, f) => log(e, f) : undefined);
    if (choice) this.models.noteResult(group, choice, r.effortRejected);
    if (r.error) throw modelError(r.error, timeoutMs, failMessage, glauka);
    if (r.result?.is_error === true) throw new CommanderError(503, failMessage);
    return r;
  }
}

/** Błąd procesu `claude`. Glauka: proces zabity po limicie czasu = 504 `model-timeout` z limitem w sekundach;
 *  reszta = 503 ze zdaniem wołającego. Planer bez zmian: 503. */
function modelError(error: ExecFileException, timeoutMs: number, failMessage: string, glauka: boolean): CommanderError {
  if (glauka && error.killed && error.signal === "SIGKILL") {
    const s = Math.round(timeoutMs / 1000);
    return new CommanderError(504, `Glauka got no answer from the model in ${s} s. Nothing was sent.`, "model-timeout", s);
  }
  return new CommanderError(503, failMessage);
}

/** WP-SUPERAGENT-CC §16.3: pole planu, które przeszło do sesji dnia Superagenta (`persona` przed `spawnFor`); null = brak. */
export function retiredPlanField(raw: unknown): "persona" | "spawnFor" | null {
  if (!object(raw)) return null;
  return raw.persona !== undefined ? "persona" : raw.spawnFor !== undefined ? "spawnFor" : null;
}

/** Warstwa 1 w `autopilot/rules/rules.en.md` (kopia do czytania, nadpisywana przy starcie). Od 2.10.0 sowa nie ma
 *  własnego promptu rozmowy: pytania idą do sesji dnia Superagenta, której zasady są w `~/modularOS-guide/CLAUDE.md`. */
const GLAUKA_RULES_RETIRED = ["# Glauka · rules (layer 1)", "",
  "Since modularOS 2.10 the owl has no prompt of its own: questions go to your Superagent session of the day.",
  "Its rules are in ~/modularOS-guide/CLAUDE.md. This file is overwritten on start; editing it changes nothing.", ""].join("\n");
