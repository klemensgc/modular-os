/** Look i doradca do sesji dnia Superagenta (WP-SUPERAGENT-CC §16.2, §16.5; paczka U).
 *
 *  Pliki leżą wyłącznie w folderze Superagenta, w katalogu, który składa usługa (`~/modularOS-guide/.modularos/`, 0700):
 *   - `look/<n>.png` — kopia zrzutu z katalogu zrzutów usługi (`readShot`: nazwa, zwykły plik w katalogu, PNG, ≤ 3,5 MB,
 *     ≤ 15 min), 0600; oryginał kasowany od razu. Żyje 1 h.
 *   - `look/<n>.txt` — tekst ze zrzutu (Vision w aplikacji) po `maskText`, ≤ 6000 znaków, w ogrodzeniu z losowym
 *     znacznikiem: pierwsza linia `<<<LOOK-<8 hex>`, ostatnia `LOOK-<8 hex>>>>`. Żyje 24 h.
 *   - `advisors/<n>.md` — styl doradcy (numer kolejny, nie id): pierwszy prompt z `persona.md` i potwierdzone ścieżki.
 *     Żyje 24 h, jak `inbox/`.
 *  Profil `superagent` odmawia `Read(~/.modular-context/**)`, więc sesja nie przeczytałaby pliku w `<dockDir>`: stąd kopia.
 *  Sprzątanie przy każdym zapisie, przy starcie usługi i w `prepareDay`. Nic tu nie czyta `~/.claude/projects` ani
 *  `~/.codex` i nie otwiera pliku spoza katalogu zrzutów i folderu `.modularos/` (U-N4, U-N7). */
import { randomBytes } from "node:crypto";
import { constants } from "node:fs";
import { lstat, open, readdir, unlink } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { captureFile, readShot, type ShotRejectReason } from "./captures";
import { maskText } from "./journal-mask";
import { BRIEF_DIR, realDir, writePrivate } from "./superagent-brief";

/** Tekst ze zrzutu w pliku `look/<n>.txt`: najwyżej tyle znaków po masce. */
export const LOOK_TEXT_MAX = 6000;
/** Tekst ze zrzutu przyjmowany przez trasę (przed maską i przycięciem). */
export const LOOK_TEXT_IN_MAX = 12_000;
/** `look/<n>.png` starsze niż tyle znikają przy sprzątaniu. */
export const LOOK_PNG_TTL_MS = 60 * 60 * 1000;
/** `look/<n>.txt` i `advisors/<n>.md` starsze niż tyle znikają przy sprzątaniu. */
export const LOOK_TXT_TTL_MS = 24 * 60 * 60 * 1000;
export const LOOK_DIR = "look";
export const ADVISORS_DIR = "advisors";
const NUM_FILE = /^(\d{1,9})\.(png|txt|md)$/;
const WRITE_FLAGS = constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | (constants.O_NOFOLLOW ?? 0);

/** Tekst ze zrzutu: znaki sterujące poza \n i \t → spacja, ≤ 6000 znaków, po `maskText`. */
export function lookText(raw: string): string {
  const flat = raw.replace(/\r\n?/g, "\n").replace(/[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u2028\u2029]/g, " ");
  return maskText(flat.slice(0, LOOK_TEXT_MAX)).slice(0, LOOK_TEXT_MAX);
}

/** Katalog zrzutów usługi (`paths.captures`) z katalogu dziennika: przy MC_DOCK_DIR dziennik to `<dir>/journal`, a zrzuty
 *  `<dir>/captures`; domyślnie dziennik `~/.modular-context/journal`, zrzuty `~/.modular-context/dock/captures`. */
export function capturesDirFor(journalDir: string, home = homedir()): string {
  return journalDir === join(home, ".modular-context", "journal") ? join(home, ".modular-context", "dock", "captures") : join(dirname(journalDir), "captures");
}

/** Kasuje plik zrzutu (tylko poprawna nazwa w katalogu zrzutów; brak pliku = nic). Nigdy nie rzuca. */
export async function dropShot(capturesDir: string | null, shot: string | null | undefined): Promise<void> {
  if (!capturesDir || !shot) return;
  const file = captureFile(capturesDir, shot);
  if (file) await unlink(file).catch(() => undefined);
}

/** Ogrodzenie tekstu ze zrzutu. Znacznik losowany przy każdym zapisie; tekst, który go zawiera, jest odrzucany. */
export function lookFence(text: string, tag: string): string | null {
  if (text.includes(`LOOK-${tag}`)) return null;
  return `<<<LOOK-${tag}\n${text.replace(/\n+$/, "")}\nLOOK-${tag}>>>\n`;
}

/** Ścieżka względna do folderu Superagenta (to, co trafia do linii wpisywanej w okno). */
export const lookRel = (n: number, ext: "png" | "txt") => `${BRIEF_DIR}/${LOOK_DIR}/${n}.${ext}`;
export const advisorRel = (n: number) => `${BRIEF_DIR}/${ADVISORS_DIR}/${n}.md`;

/** Katalog `<folder>/.modularos/<name>` (0700, bez dowiązań). */
async function subDir(folder: string, name: string): Promise<string> {
  await realDir(join(folder, BRIEF_DIR));
  const dir = join(folder, BRIEF_DIR, name);
  await realDir(dir);
  return dir;
}

/** Sprząta jeden katalog numerowanych plików według rozszerzenia; zwraca największy numer, który został. Nie rzuca. */
async function sweepDir(dir: string, now: number, ttl: (ext: string) => number): Promise<number> {
  let max = 0;
  let names: string[];
  try { names = await readdir(dir); } catch { return 0; }
  for (const n of names) {
    const m = NUM_FILE.exec(n);
    if (!m) continue;
    const st = await lstat(join(dir, n)).catch(() => null);
    if (!st) continue;
    if (!st.isFile() || now - st.mtimeMs > ttl(m[2]!)) { if (st.isFile() || st.isSymbolicLink()) await unlink(join(dir, n)).catch(() => undefined); continue; }
    max = Math.max(max, Number(m[1]));
  }
  return max;
}

/** Sprzątanie `look/` (`.png` > 1 h, `.txt` > 24 h) i `advisors/` (> 24 h). Brak katalogu = nic. Nie rzuca. */
export async function sweepLook(folder: string, now: number): Promise<void> {
  await sweepDir(join(folder, BRIEF_DIR, LOOK_DIR), now, (ext) => (ext === "png" ? LOOK_PNG_TTL_MS : LOOK_TXT_TTL_MS)).catch(() => 0);
  await sweepDir(join(folder, BRIEF_DIR, ADVISORS_DIR), now, () => LOOK_TXT_TTL_MS).catch(() => 0);
}

/** Zapis bajtów do nowego pliku 0600 (bez nadpisywania, bez dowiązań). */
async function writeNew(path: string, data: Buffer): Promise<void> {
  const fh = await open(path, WRITE_FLAGS, 0o600);
  try { await fh.writeFile(data); } finally { await fh.close(); }
}

export type LookWrite = { ok: true; n: number; rel: string; path: string } | { ok: false; field: "shot" | "lookText"; reason?: ShotRejectReason | "fence" | "io" };

/** Numerator plików w jednym katalogu: największy numer na dysku albo w pamięci procesu, plus jeden. */
export class Numbered {
  private last = 0;
  constructor(private readonly name: string, private readonly ttl: (ext: string) => number) {}
  async next(folder: string, now: number): Promise<{ dir: string; n: number }> {
    const dir = await subDir(folder, this.name);
    const max = await sweepDir(dir, now, this.ttl);
    const n = Math.max(max, this.last) + 1;
    this.last = n;
    return { dir, n };
  }
}

export const lookNumbers = () => new Numbered(LOOK_DIR, (ext) => (ext === "png" ? LOOK_PNG_TTL_MS : LOOK_TXT_TTL_MS));
export const advisorNumbers = () => new Numbered(ADVISORS_DIR, () => LOOK_TXT_TTL_MS);

/** Kopia zrzutu do `look/<n>.png` (0600); oryginał w katalogu zrzutów kasowany zawsze (także przy odmowie). */
export async function writeLookShot(o: { folder: string; capturesDir: string | null; shot: string; now: number; numbers: Numbered }): Promise<LookWrite> {
  if (!o.capturesDir) return { ok: false, field: "shot", reason: "missing" };
  const r = await readShot(o.shot, { dir: o.capturesDir, now: () => o.now });
  if (!r.ok) {
    // Zła nazwa albo plik spoza katalogu: nic nie kasujemy (captureFile odrzuca nazwę, której nie zna).
    if (r.reason !== "name" && r.reason !== "outside" && r.reason !== "not-file") await dropShot(o.capturesDir, o.shot);
    return { ok: false, field: "shot", reason: r.reason };
  }
  try {
    const { dir, n } = await o.numbers.next(o.folder, o.now);
    const path = join(dir, `${n}.png`);
    await writeNew(path, Buffer.from(r.data, "base64"));
    return { ok: true, n, rel: lookRel(n, "png"), path };
  } catch { return { ok: false, field: "shot", reason: "io" }; }
  finally { await dropShot(o.capturesDir, o.shot); }
}

/** Tekst ze zrzutu do `look/<n>.txt` po masce, w ogrodzeniu z losowym znacznikiem. */
export async function writeLookText(o: { folder: string; text: string; now: number; numbers: Numbered; tag?: string }): Promise<LookWrite> {
  const text = lookText(o.text).trim();
  if (!text) return { ok: false, field: "lookText" };
  const tag = o.tag ?? randomBytes(4).toString("hex");
  // Znacznik sprawdzany na tekście przed maską i po niej: ogrodzenie nie może dać się zamknąć z ekranu.
  if (o.text.includes(`LOOK-${tag}`)) return { ok: false, field: "lookText", reason: "fence" };
  const fenced = lookFence(text, tag);
  if (!fenced) return { ok: false, field: "lookText", reason: "fence" };
  try {
    const { dir, n } = await o.numbers.next(o.folder, o.now);
    const path = join(dir, `${n}.txt`);
    await writePrivate(path, fenced);
    return { ok: true, n, rel: lookRel(n, "txt"), path };
  } catch { return { ok: false, field: "lookText", reason: "io" }; }
}

/** Plik doradcy do `advisors/<n>.md` (0600): styl i potwierdzone ścieżki; nazwa doradcy tylko w pliku. */
export async function writeAdvisorFile(o: { folder: string; text: string; now: number; numbers: Numbered }): Promise<{ n: number; rel: string; path: string }> {
  const { dir, n } = await o.numbers.next(o.folder, o.now);
  const path = join(dir, `${n}.md`);
  await writePrivate(path, o.text.endsWith("\n") ? o.text : o.text + "\n");
  return { n, rel: advisorRel(n), path };
}

/** Usuwa plik zapisany dla wpisu, który się nie udał (odmowa trasy). Nie rzuca. */
export async function dropWritten(path: string | null | undefined): Promise<void> {
  if (path) await unlink(path).catch(() => undefined);
}
