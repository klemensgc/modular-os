/** Ogon zapisu jednego agenta Claude Code (`agent-<id>.jsonl`): co teraz robi, ile tokenów, czy skończył turę.
 *  Wspólne dla agentów workflowu (`workflows.ts`) i agentów w tle (`subagents.ts`); WP-3.0-OBSERWACJA.
 *
 *  - Zapis ma nawet kilkanaście MB, a pojedyncza linia (treść zapytania) ponad 1 MB. Czytany jest tylko ogon: 48 KB, a gdy nie ma w nim
 *    żadnej pełnej linii `assistant`, 256 KB i najwyżej 2 MB. Wynik zostaje w pamięci po mtime i rozmiarze; gdy plik urósł, a w nowej
 *    części nie ma linii `assistant`, dalej obowiązuje poprzednia (plik tylko rośnie).
 *  - `action` to opis narzędzia podany przez model, inaczej nazwa pliku, inaczej nazwa narzędzia. Nigdy polecenie, wzorzec, adres ani
 *    treść: mogą nieść sekret.
 *  - Dysk czytany jest w tle: wiersz dostaje ostatnią znaną migawkę (`peek`), a świeża jest gotowa na następny odczyt tablicy.
 *  - Format jest wewnętrzny: nieznany kształt = brak pola. */
import { open, stat } from "node:fs/promises";
import { stripHiddenChars } from "./hidden-chars";
import { strongSecretKinds } from "./journal-mask";

/** Kolejne wielkości ogona. */
export const TAIL_STEPS: readonly number[] = [48 * 1024, 256 * 1024, 2 * 1024 * 1024];
export const ACTION_MAX = 60;
const LABEL_MAX = 120;
const CACHE_MAX = 4096;

export interface AgentProbe {
  /** Ostatni zapis pliku. */
  movedAt: number;
  /** Utworzenie pliku (pierwsza linia zapisu bywa starsza niż agent: niesie dziedziczony kontekst); null = nieznane. */
  bornAt: number | null;
  /** Opis, plik albo nazwa ostatniego narzędzia; null = ostatni był tekst albo niczego nie widać. */
  action: string | null;
  /** Zdanie dawnego pola `running[].tool`: „Edit main.ts”, „writing…”, „starting…” (tylko gdy agent naprawdę nic nie napisał), „” = nie wiadomo. */
  tool: string;
  /** Ostatnie `usage`: input + cache_read + cache_creation, bez output, bo tak liczy Claude Code (405 agentów z rekordów: różnica 0,006 %
   *  w medianie, najwyżej 1,4 %; z output 2 % i 24 %). */
  tokens: number | null;
  /** Skrót modelu jak w wierszu („opus 5.6”). */
  model: string | null;
  /** Ostatnia odpowiedź zamknęła turę (`end_turn`) i nic po niej nie przyszło. */
  endTurn: boolean;
  /** Ostatnie narzędzie nie ma jeszcze wyniku: agent na nie czeka. */
  pending: boolean;
  /** Ostatnia odpowiedź to błąd API. */
  apiError: boolean;
}

/** Jedna linia bez znaków sterujących i niewidocznych, najwyżej `max` znaków. */
export function cleanOneLine(v: unknown, max: number): string {
  if (typeof v !== "string" || !v) return "";
  // eslint-disable-next-line no-control-regex
  const s = stripHiddenChars(v.slice(0, 4000)).replace(/[\u0000-\u001f\u007f-\u009f\s]+/g, " ").trim();
  const chars = Array.from(s);
  return chars.length > max ? chars.slice(0, max - 1).join("").trimEnd() + "…" : s;
}

/** Nazwa agenta, fazy albo typu do pokazania; tekst z sekretem = „”. */
export function cleanLabel(v: unknown): string {
  const s = cleanOneLine(v, LABEL_MAX);
  return s && strongSecretKinds(s).length ? "" : s;
}

/** „claude-opus-5-6” → „opus 5.6”, jak `model` wiersza. */
export function shortModel(v: unknown): string {
  if (typeof v !== "string" || !v || v.startsWith("<")) return "";
  return cleanOneLine(v.replace(/^claude-/, "").replace(/-(\d+)-(\d+)(-\d{8})?$/, " $1.$2").replace(/-\d{8}$/, ""), 40);
}

/** Opis albo nazwa pliku narzędzia; „” = zostaje sama nazwa narzędzia. */
function toolTarget(input: unknown): string {
  const i = (input && typeof input === "object" ? input : {}) as Record<string, unknown>;
  const file = [i.file_path, i.notebook_path].find((x): x is string => typeof x === "string" && x !== "");
  for (const raw of [i.description, file?.split("/").filter(Boolean).pop()]) {
    // sekret szukany w całym tekście, przed przycięciem: ucięty klucz nie pasowałby już do wzorca
    if (typeof raw !== "string" || strongSecretKinds(raw.slice(0, 4000)).length) continue;
    const s = cleanOneLine(raw, ACTION_MAX);
    if (s) return s;
  }
  return "";
}

export function tokensOf(usage: unknown): number | null {
  if (!usage || typeof usage !== "object") return null;
  const u = usage as Record<string, unknown>;
  let sum = 0;
  for (const k of ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]) {
    const n = u[k];
    if (typeof n === "number" && Number.isFinite(n) && n > 0) sum += n;
  }
  return sum > 0 ? sum : null;
}

interface Scan extends Omit<AgentProbe, "movedAt" | "bornAt" | "pending"> {
  /** Identyfikatory narzędzi ostatniej odpowiedzi bez wyniku. */
  open: string[];
}
interface Tail {
  scan: Scan | null;
  /** Wyniki narzędzi i zwykłe wpisy użytkownika po ostatniej linii `assistant` (albo w całym ogonie, gdy jej nie ma). */
  results: Set<string>;
  userAfter: boolean;
}

const ASSISTANT = /"type"\s*:\s*"assistant"/;
const USER = /"type"\s*:\s*"user"/;
const RESULT_ID = /"tool_use_id"\s*:\s*"([^"]{1,200})"/g;

function parse(line: string): any {
  try { return JSON.parse(line); } catch { return null; }
}

/** Pełne linie ogona od końca do ostatniej odpowiedzi agenta (odpowiedź to kilka linii o tym samym `message.id`). */
function scanLines(lines: string[]): Tail {
  const results = new Set<string>();
  let userAfter = false;
  let scan: Scan | null = null;
  let msgId: unknown = null;
  let said = false;
  const uses: string[] = [];
  for (let i = lines.length - 1; i >= 0; i--) {
    const line = lines[i];
    if (!line) continue;
    if (!ASSISTANT.test(line)) {
      if (!USER.test(line)) continue;
      const ids = [...line.matchAll(RESULT_ID)].map((m) => m[1]);
      for (const id of ids) results.add(id);
      if (!scan && !ids.length && parse(line)?.type === "user") userAfter = true;
      continue;
    }
    const o = parse(line);
    const msg = o?.type === "assistant" && o.message && typeof o.message === "object" ? o.message : null;
    if (!msg) continue;
    if (!scan) {
      scan = { action: null, tool: "", tokens: null, model: null, endTurn: msg.stop_reason === "end_turn", apiError: o.isApiErrorMessage === true, open: [] };
      msgId = msg.id ?? null;
    }
    const same = msgId !== null && msg.id === msgId;
    const blocks: any[] = Array.isArray(msg.content) ? msg.content : [];
    for (let b = blocks.length - 1; b >= 0; b--) {
      const blk = blocks[b];
      if (blk?.type === "tool_use" && typeof blk.name === "string") {
        if ((same || !said) && typeof blk.id === "string") uses.push(blk.id);
        if (said) continue;
        said = true;
        const name = cleanOneLine(blk.name, ACTION_MAX), target = toolTarget(blk.input);
        scan.action = target || name || null;
        scan.tool = target ? `${name} ${target}`.trim() : name;
      } else if (!said && blk?.type === "text" && typeof blk.text === "string" && blk.text.trim()) {
        said = true;
        scan.tool = "writing…";
      }
    }
    if (scan.tokens === null && msg.model !== "<synthetic>") {
      scan.tokens = tokensOf(msg.usage);
      if (scan.tokens !== null) scan.model = shortModel(msg.model) || null;
    }
    if (said && scan.tokens !== null && !same) break;
  }
  if (scan) scan.open = uses.filter((id) => !results.has(id));
  return { scan, results, userAfter };
}

interface Entry { size: number; mtime: number; lineEnd: number; scan: Scan | null; probe: AgentProbe }

export class AgentProbeReader {
  private cache = new Map<string, Entry>();
  private inFlight = new Map<string, Promise<AgentProbe | null>>();
  /** Ile bajtów przeczytano z dysku (testy: sprawdzenie, że ogon nie rośnie bez potrzeby). */
  bytesRead = 0;

  /** Ostatnia znana migawka (null = jeszcze żadnej); przy okazji zleca świeży odczyt w tle. */
  peek(file: string): AgentProbe | null {
    void this.load(file);
    return this.cache.get(file)?.probe ?? null;
  }

  /** Świeży odczyt; null = pliku nie ma. Jeden odczyt pliku naraz, bez wyjątków. */
  load(file: string): Promise<AgentProbe | null> {
    const busy = this.inFlight.get(file);
    if (busy) return busy;
    const p = this.read(file).catch(() => null).finally(() => { this.inFlight.delete(file); });
    this.inFlight.set(file, p);
    return p;
  }

  /** Koniec odczytów w tle (testy). */
  async settled(): Promise<void> {
    while (this.inFlight.size) await Promise.all(this.inFlight.values());
  }

  private async read(file: string): Promise<AgentProbe | null> {
    const st = await stat(file).catch(() => null);
    if (!st?.isFile()) { this.cache.delete(file); return null; }
    const hit = this.cache.get(file);
    if (hit && hit.size === st.size && hit.mtime === st.mtimeMs) return hit.probe;
    const prev = hit && hit.size <= st.size ? hit : null;
    let scan: Scan | null = null;
    let lineEnd = prev?.lineEnd ?? 0;
    let known = false;
    const fh = await open(file, "r").catch(() => null);
    if (!fh) return hit?.probe ?? null;
    try {
      for (const step of TAIL_STEPS) {
        const len = Math.min(st.size, step), start = st.size - len;
        const buf = Buffer.alloc(len);
        const got = len ? (await fh.read(buf, 0, len, start)).bytesRead : 0;
        this.bytesRead += got;
        const last = got ? buf.lastIndexOf(10, got - 1) : -1;
        // pierwsza linia ogona jest ucięta, ostatnia bez znaku końca może być właśnie zapisywana (wtedy się nie sparsuje)
        const from = start > 0 ? buf.indexOf(10) + 1 : 0;
        const whole = start === 0, cut = start > 0 && from === 0;
        const tail = cut ? { scan: null, results: new Set<string>(), userAfter: false } : scanLines(buf.toString("utf8", from, got).split("\n"));
        if (last >= 0) lineEnd = Math.max(lineEnd, start + last + 1);
        if (tail.scan) {
          scan = { ...tail.scan, endTurn: tail.scan.endTurn && !tail.userAfter };
          break;
        }
        // nic nowego od agenta: obowiązuje poprzednia odpowiedź, o ile ogon sięga do miejsca, w którym skończył się poprzedni odczyt
        if (prev?.scan && !cut && start + from <= prev.lineEnd) {
          scan = { ...prev.scan, open: prev.scan.open.filter((id) => !tail.results.has(id)), endTurn: prev.scan.endTurn && !tail.userAfter };
          break;
        }
        if (whole) { known = true; break; }
      }
    } finally { await fh.close().catch(() => undefined); }
    const probe: AgentProbe = {
      movedAt: st.mtimeMs,
      bornAt: st.birthtimeMs > 0 ? st.birthtimeMs : null,
      action: scan?.action ?? null,
      // „starting…” tylko wtedy, gdy przeczytany cały plik nie ma żadnej odpowiedzi
      tool: scan ? scan.tool : known ? "starting…" : "",
      tokens: scan?.tokens ?? null,
      model: scan?.model ?? null,
      endTurn: scan?.endTurn ?? false,
      pending: !!scan?.open.length,
      apiError: scan?.apiError ?? false,
    };
    this.cache.delete(file);
    this.cache.set(file, { size: st.size, mtime: st.mtimeMs, lineEnd, scan, probe });
    if (this.cache.size > CACHE_MAX) this.cache.delete(this.cache.keys().next().value!);
    return probe;
  }
}

/** Żywy proces rozmowy: od kiedy biegnie (null = żyje, ale start nieznany). Brak wartości = nie wiadomo, czy proces żyje. */
export interface SessionLife { since: number | null }

/** Ten sam proces rozmowy biegł już przy ostatnim ruchu agenta, więc może nadal czekać na wynik jego narzędzia. Proces młodszy to
 *  wznowiona rozmowa, a agent zginął z poprzednim. Nieznany start niczego nie dowodzi. */
export function sameProcess(life: SessionLife | null | undefined, movedAt: number): boolean {
  return typeof life?.since === "number" && life.since <= movedAt + 2000;
}

/** Start agenta: najwcześniejsza znana chwila z zapisu i `.meta.json` (meta bywa zapisywana od nowa na końcu). */
export function earliest(...at: (number | null | undefined)[]): number | null {
  const known = at.filter((x): x is number => typeof x === "number" && x > 0);
  return known.length ? Math.min(...known) : null;
}
