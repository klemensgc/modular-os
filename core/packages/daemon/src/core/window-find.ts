/** Wiadomości człowieka w zapisach rozmów i szukanie w nich bez modelu (WP-OKNO-2.md, punkty 1 i 2).
 *
 *  Zapis bywa ogromny, a pojedynczy wiersz ma dziesiątki MB (wklejone obrazy), więc nie czytamy go wierszami: w bajtach
 *  szukany jest znacznik człowieka, a dopiero wokół niego granice wiersza. Parsowany jest tylko taki wiersz, raz i bez
 *  obrazów. Znacznik przepisany do wyniku narzędzia stoi tam w cudzysłowie z ukośnikami, więc nie pasuje. */
import type { FileHandle } from "node:fs/promises";
import { codexUserTexts } from "./codex-transcript";
import { strongSecretKinds } from "./journal-mask";

/** Tyle zostaje z jednej wiadomości. */
const KEEP = 2000;
const PIECE = 1024 * 1024;
const NL = 0x0a, QUOTE = 0x22;
const HUMAN = Buffer.from('"origin":{"kind":"human"');
/** Claude Code przed 2.1.219 nie zaznacza człowieka. */
const USER = Buffer.from('"type":"user"');
const CODEX = Buffer.from('"user.text"');
const TOOL = Buffer.from('"toolUseResult"');
const CODEX_ITEM = Buffer.from('"type":"response_item"');
/** Za tymi napisami stoi obraz aż do cudzysłowu. */
const IMAGES = [Buffer.from('"data":"'), Buffer.from(";base64,")];
const LONG = 64 * 1024;

/** Jedna wiadomość człowieka; `norm` = słowa do porównywania, `secret` = wygląda na hasło, więc nigdy jej nie pokazujemy. */
export interface Said { at: number; text: string; norm: string; secret: boolean }
/** Czyj to zapis: `old` = wiersze Claude Code bez znacznika, `own` = folder superagenta. */
export interface Speaker { client: "claude" | "codex"; old: boolean; own: boolean }

/** Claude Code sprzed znacznika człowieka. */
export function beforeMark(version: unknown): boolean {
  const [a = 0, b = 0, c = 0] = typeof version === "string" ? version.split(".").map(Number) : [Infinity];
  return a < 2 || (a === 2 && (b < 1 || (b === 1 && c < 219)));
}

async function fill(file: FileHandle, buf: Buffer, from: number, bytes: number): Promise<Buffer> {
  let n = 0;
  while (n < bytes) { const { bytesRead } = await file.read(buf, n, bytes - n, from + n); if (!bytesRead) break; n += bytesRead; }
  return buf.subarray(0, n);
}

/** Wiersz wokół bajtu `hit` kawałka `part`, który stoi w pliku od `at`. `whole` = kończy się znakiem nowego wiersza. */
async function lineAt(file: FileHandle, size: number, part: Buffer, at: number, hit: number): Promise<{ start: number; end: number; whole: boolean; bytes: Buffer }> {
  const from = part.lastIndexOf(NL, hit) + 1, nl = part.indexOf(NL, hit);
  let start = at + from, end = at + (nl < 0 ? part.length : nl + 1), whole = nl >= 0;
  const here = (from > 0 || !at) && (whole || end >= size);
  if (here && end - start <= LONG) return { start, end, whole, bytes: part.subarray(from, end - at) };
  const pad = Buffer.allocUnsafe(PIECE);
  while (!from && start > 0) {
    const n = Math.min(PIECE, start), k = (await fill(file, pad, start - n, n)).lastIndexOf(NL);
    start -= n - k - 1;
    if (k >= 0) break;
  }
  while (!whole && end < size) {
    const b = await fill(file, pad, end, Math.min(PIECE, size - end)), k = b.indexOf(NL);
    if (!b.length) break;
    end += k < 0 ? b.length : k + 1;
    whole = k >= 0;
  }
  return { start, end, whole, bytes: await lean(file, start, end, pad) };
}

/** Bajty od `start` do `end` bez obrazów: wiersz długi na 40 MB nie zatrzymuje usługi i nie staje w pamięci. */
async function lean(file: FileHandle, start: number, end: number, pad: Buffer): Promise<Buffer> {
  const out: Buffer[] = [];
  let inside = false;
  for (let p = start; p < end;) {
    const b = await fill(file, pad, p, Math.min(pad.length, end - p)), next = IMAGES.map(() => -2);
    if (!b.length) break;
    const quote = inside ? b.indexOf(QUOTE) : 0;
    if (quote < 0) { p += b.length; continue; }
    inside = false;
    for (let at = quote, done = quote; ;) {
      IMAGES.forEach((m, i) => { if (next[i] !== -1 && next[i]! < at) next[i] = b.indexOf(m, at); });
      const hit = Math.min(...next.map((n, i) => (n < 0 ? Infinity : n + IMAGES[i]!.length))), close = hit < b.length ? b.indexOf(QUOTE, hit) : -1;
      // Znacznik obrazu mógł się urwać na końcu kawałka: ostatnie bajty czyta następny.
      const to = hit < Infinity ? hit : p + b.length >= end ? b.length : Math.max(done, b.length - 8);
      if (close >= 0 && close - hit <= 1024) { at = close; continue; }
      out.push(Buffer.from(b.subarray(done, to)));
      if (close < 0) { inside = hit < Infinity; p += inside ? b.length : to; break; }
      at = done = close;
    }
  }
  return Buffer.concat(out);
}

const blocks = (content: unknown): string => typeof content === "string" ? content
  : Array.isArray(content) ? content.flatMap((b) => (b?.type === "text" && typeof b.text === "string" && !/^\s*<system-reminder>/.test(b.text) ? [b.text] : [])).join("\n") : "";

/** Co napisał człowiek; null = ten wiersz nie jest jego wiadomością. */
function humanText(o: any, who: Speaker): string | null {
  if (who.client === "codex") {
    const texts = o.type === "response_item" ? codexUserTexts(o.payload) : [];
    return texts.length ? texts.join("\n") : null;
  }
  if (o.isSidechain || o.isMeta || o.isCompactSummary) return null;
  const queued = o.type === "attachment" && o.attachment?.type === "queued_command" ? o.attachment : null, origin = queued?.origin ?? o.origin;
  if (origin) return origin.kind === "human" && (queued || o.type === "user") ? blocks(queued ? queued.prompt : o.message?.content) : null;
  if (o.type !== "user" || o.toolUseResult !== undefined || !beforeMark(o.version) || /^sdk-/.test(o.entrypoint ?? "")) return null;
  const text = blocks(o.message?.content).trim();
  return !text || /^(<|\[Request interrupted)/.test(text) ? null : text;
}

/** Polecenia, które w folderze superagenta wpisuje sam silnik. */
const ENGINE_WORDS = /^[/$](?:[\w-]+:)?superagent\s+(?:app|(?:file|answer|show)\s+[0-9a-f]{12})$/;

function said(o: any, who: Speaker): Said | null {
  const raw = humanText(o, who), at = Date.parse(o.timestamp);
  if (raw === null || !Number.isFinite(at)) return null;
  const cmd = /^\s*<command-(?:message|name)>/.test(raw) ? /<command-name>\/?([^<]+)<\/command-name>(?:[\s\S]*?<command-args>([\s\S]*?)<\/command-args>)?/.exec(raw) : null;
  const text = (cmd ? `/${cmd[1]!.trim()} ${cmd[2] ?? ""}` : raw.replace(/<\/?pasted_content[^>]*>/g, "")).trim();
  if (who.own && ENGINE_WORDS.test(text)) return null;
  // Kopia, nie wycinek: wycinek trzymałby w pamięci cały sparsowany wiersz.
  const kept = Buffer.from(text.slice(0, KEEP)).toString();
  return { at, text: kept, norm: ` ${fold(kept)}`, secret: strongSecretKinds(text.slice(0, 2 * KEEP)).length > 0 };
}

/** Wiadomości człowieka, których znacznik zaczyna się w bajtach od `from` do `to` pliku długiego na `size`.
 *  `from` w odpowiedzi: początek pierwszego przejrzanego wiersza, `to`: skąd czytać, gdy plik urośnie. */
export async function humanIn(file: FileHandle, from: number, to: number, size: number, buf: Buffer, who: Speaker): Promise<{ said: Said[]; from: number; to: number }> {
  const marks = who.client === "codex" ? [CODEX] : who.old ? [HUMAN, USER] : [HUMAN];
  const over = Math.max(...marks.map((m) => m.length)) - 1;
  const out: Said[] = [];
  let first = from, done = from;
  for (let p = from; p < to; p += buf.length - over) {
    const part = await fill(file, buf, p, Math.min(buf.length, to - p + over, size - p)), next = marks.map(() => -2);
    for (let at = Math.max(0, done - p); at < part.length;) {
      marks.forEach((m, i) => { if (next[i] !== -1 && next[i]! < at) next[i] = part.indexOf(m, at); });
      const hit = Math.min(...next.map((n) => (n < 0 ? Infinity : n)));
      if (p + hit >= to) break;
      const line = await lineAt(file, size, part, p, hit), skip = line.bytes.includes(TOOL) || (who.client === "codex" && line.bytes.subarray(0, 200).indexOf(CODEX_ITEM) < 0);
      let o: any = null;
      if (!skip) try { o = JSON.parse(line.bytes.toString()); } catch { /* ucięty albo uszkodzony */ }
      first = Math.min(first, line.start);
      // Niedokończony wiersz: następnym razem od jego początku.
      if (!line.whole && !o) return { said: out, from: first, to: line.start };
      const s = o && typeof o === "object" ? said(o, who) : null;
      if (s) out.push(s);
      done = line.end;
      at = done - p;
    }
  }
  return { said: out, from: first, to: Math.max(done, to - over) };
}

// ── Szukanie ────────────────────────────────────────────────────────────────

/** Małe litery bez znaków diakrytycznych, `ł` = `l`, między wyrazami jedna spacja. */
const fold = (s: string): string => s.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "").replace(/ł/g, "l").replace(/[^\p{L}\p{N}]+/gu, " ");
/** Początki wyrazów, których szukamy; od 5 liter sam rdzeń („faktury” znajduje „fakturze”). */
const roots = (q: string): string[] => [...new Set(fold(q).split(" ").filter(Boolean).map((w) => ` ${w.length >= 5 ? w.slice(0, Math.max(4, w.length - 2)) : w}`))];

/** Rozmowa z listy okna i słowa człowieka w niej. */
export interface FindRow { id: string; title: string | null; project: string | null; at: number; said: readonly Said[] }

/** Jeden wiersz, najwyżej `max` znaków wokół pierwszego trafienia. */
function around(text: string, words: string[], max: number): string {
  const s = text.replace(/\s+/g, " ").trim();
  if (s.length <= max) return s;
  let hit = 0;
  for (const m of s.matchAll(/[\p{L}\p{M}\p{N}]+/gu)) if (words.some((w) => ` ${fold(m[0])}`.startsWith(w))) { hit = m.index; break; }
  const lead = hit - Math.floor(max / 3), space = s.indexOf(" ", Math.max(0, lead)), from = lead <= 0 ? 0 : space >= 0 && space < hit ? space + 1 : hit;
  const rest = s.slice(from), dots = from ? "…" : "", room = max - dots.length;
  if (rest.length <= room) return dots + rest;
  const cut = rest.slice(0, room - 1), end = cut.lastIndexOf(" ");
  return `${dots}${end > room / 2 ? cut.slice(0, end) : cut}…`;
}

/** Ile z tych wyrazów ma wiadomość. */
const has = (m: Said, words: string[]): number => words.filter((w) => m.norm.includes(w)).length;

/** Trafienia w trakcie pisania: muszą pasować wszystkie słowa, każde gdziekolwiek. `said` = najnowsza pasująca wiadomość. */
export function findTalks(rows: readonly FindRow[], q: string, max = 20): { id: string; said: string | null }[] {
  const words = roots(q);
  if (!words.length) return [];
  const hits = rows.flatMap((r) => {
    const title = ` ${fold(r.title ?? "")}`, project = ` ${fold(r.project ?? "")}`;
    const score = words.map((w) => (title.includes(w) ? 3 : project.includes(w) ? 2 : r.said.some((m) => m.norm.includes(w)) ? 1 : 0));
    return score.includes(0) ? [] : [{ r, score: score.reduce<number>((a, b) => a + b, 0) }];
  });
  return hits.sort((a, b) => b.score - a.score || b.r.at - a.r.at).slice(0, max).map(({ r }) => {
    const m = r.said.filter((x) => has(x, words)).sort((a, b) => has(b, words) - has(a, words) || b.at - a.at)[0];
    return { id: r.id, said: m && !m.secret ? around(m.text, words, 120) : null };
  });
}

/** Do 60 rozmów dla superagenta: najpierw te z rzadkimi słowami pytania (częste, jak „the”, nic nie ważą), potem najnowsze.
 *  Z każdej do 600 znaków człowieka, razem do 40 000; tekst z hasłem nie wychodzi. */
export function talksFor<R extends FindRow>(rows: readonly R[], q: string): (R & { words: string[] })[] {
  const words = roots(q), names = rows.map((r) => ` ${fold(`${r.title ?? ""} ${r.project ?? ""}`)}`);
  const found = words.map((w) => rows.map((r, i) => names[i]!.includes(w) || r.said.some((m) => m.norm.includes(w))));
  const weight = found.map((f) => Math.log((rows.length + 1) / (f.filter(Boolean).length + 1)));
  const score = rows.map((_, i) => found.reduce((sum, f, k) => sum + (f[i] ? weight[k]! : 0), 0));
  let left = 40_000;
  return rows.map((r, i) => ({ r, score: score[i]! })).sort((a, b) => b.score - a.score || b.r.at - a.r.at).slice(0, 60).flatMap(({ r }) => {
    let room = Math.min(600, left - (r.title?.length ?? 0) - (r.project?.length ?? 0) - 60);
    if (room <= 0) return [];
    const some: { at: number; text: string }[] = [];
    for (const m of r.said.filter((x) => !x.secret && x.text).sort((a, b) => has(b, words) - has(a, words) || b.at - a.at)) {
      if (room < 20) break;
      const text = around(m.text, words, Math.min(240, room));
      some.push({ at: m.at, text });
      room -= text.length;
    }
    left -= 60 + (r.title?.length ?? 0) + (r.project?.length ?? 0) + some.reduce((n, x) => n + x.text.length, 0);
    return [{ ...r, words: some.sort((a, b) => a.at - b.at).map((x) => x.text) }];
  });
}
