/** „Customize full view” i zwinięcia (WP-OKNO-2.md, punkt 3): `window.json` obok ustawień usługi, osobno od wcięcia. */
import { readFile } from "node:fs/promises";
import { AtomicJsonFile } from "../multiplayer/fsx";

const CHOICES = {
  agents: ["both", "claude", "codex"], by: ["time", "folder"], newest: ["wrote", "moved"], first: ["needs", "newest"], back: [7, 1, 30],
  logo: [true, false], project: [true, false], time: [true, false], people: [true, false],
} as const;
const FOLDS = ["today", "yesterday", "earlier", "people"] as const;
type Choice = keyof typeof CHOICES;
/** Pierwsza wartość jest domyślna; zwinięcie: `null` = człowiek nie wybierał. */
export type WindowPrefs = { [K in Choice]: (typeof CHOICES)[K][number] } & { fold: Record<(typeof FOLDS)[number], boolean | null> };

const obj = (v: unknown): Record<string, unknown> | null => (v && typeof v === "object" && !Array.isArray(v) ? v as Record<string, unknown> : null);
const allowed = (k: string, v: unknown): boolean => Object.keys(CHOICES).includes(k) && (CHOICES[k as Choice] as readonly unknown[]).includes(v);
const defaults = (): WindowPrefs => ({ ...Object.fromEntries(Object.entries(CHOICES).map(([k, v]) => [k, v[0]])), fold: Object.fromEntries(FOLDS.map((f) => [f, null])) }) as WindowPrefs;

export class WindowSettings {
  private readonly file: AtomicJsonFile;
  /** Cały plik, także pola nowszej wersji: zapis ich nie gubi. */
  private raw: Record<string, unknown> | null = null;

  constructor(private readonly path: string) { this.file = new AtomicJsonFile(path); }

  private async load(): Promise<Record<string, unknown>> {
    if (this.raw) return this.raw;
    const read = await readFile(this.path, "utf8").then((t) => obj(JSON.parse(t)) ?? {}).catch(() => ({}));
    return this.raw ??= read;
  }

  private static read(raw: Record<string, unknown>): WindowPrefs {
    const out = defaults(), fold = obj(raw.fold);
    for (const k of Object.keys(CHOICES)) if (allowed(k, raw[k])) Object.assign(out, { [k]: raw[k] });
    for (const f of FOLDS) if (typeof fold?.[f] === "boolean") out.fold[f] = fold[f];
    return out;
  }

  /** Brak pliku, uszkodzony plik i nieznana wartość = domyślne. */
  async get(): Promise<WindowPrefs> { return WindowSettings.read(await this.load()); }

  /** Tylko zmienione pola albo `{reset: true}` (zwinięć nie rusza). null = nieznane pole albo wartość: nic się nie zapisuje. */
  async change(body: Record<string, unknown>): Promise<WindowPrefs | null> {
    const { fold, reset, ...rest } = body, folds = fold === undefined ? {} : obj(fold), keys = Object.keys(rest);
    if (reset !== undefined ? reset !== true || fold !== undefined || keys.length > 0 : fold === undefined && !keys.length) return null;
    if (!folds || !keys.every((k) => allowed(k, rest[k])) || !Object.entries(folds).every(([k, v]) => (FOLDS as readonly string[]).includes(k) && typeof v === "boolean")) return null;
    let next = await this.load();
    const { fold: _, ...first } = defaults();
    // Dwa szybkie kliknięcia: drugie dokłada się do pierwszego, a nieudany zapis niczego nie zmienia.
    await this.file.commit(() => next = { ...this.raw, ...(reset ? first : rest), fold: { ...obj(this.raw!.fold), ...folds } }, () => { this.raw = next; });
    return WindowSettings.read(next);
  }
}
