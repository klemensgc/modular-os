/** WP-MP6 §8 p. 5: who a person means by the name in `/ask` (`modularos ask NAME`, a typed `/ask NAME question`).
 *  Only the local choice before a send: the protocol between Macs does not change.
 *
 *  A pair is known by three names: the name of the other Mac (`displayName`, e.g. „MacBook Air (Cezary)”), the login
 *  (the part before `@`) and the Mac's Tailscale address (`cezary-mbp.tail….ts.net` → `cezary-mbp`). Every name is
 *  folded: lower case, no Polish letters (NFD without marks, ł → l), only letters and digits. Three tiers, the first
 *  that finds anyone wins, so an exact name is never beaten by a loose one (`ola` does not reach Olaf while Ola is
 *  there):
 *
 *    0 exact  the whole name of the Mac, its first word, or one word of any of the three names, equal to the word typed;
 *    1 form   the same name in another form: Polish endings and colloquial suffixes cut off („adamosa”, „adamowi”,
 *             „kubie”, „czarka”), short forms mapped to the full name („czarek” → cezary, „kuba” → jakub). A short
 *             common stem (under 4 letters) counts only when both words lose a case ending, so „maria” is not Marek,
 *             „ola” not Olek, „jana” not Janek (`formOf`);
 *    2 near   the word typed is the start of a name (≥ 3 letters, „cez” → cezary), or one edit away for words of
 *             at least 5 letters („micahl” → michal).
 *
 *  A word of 1–2 letters counts only exactly (a Mac called „S” is still asked as „S”). Generic Mac words („MacBook”,
 *  „Pro”, „Air”, „mini”) never name a pair alone (2.7.3), only with a word of the person or as the whole Mac name. One person in the best tier = that person; several =
 *  ambiguous (the caller lists them); nobody = unknown. `flow.ts` (`askBridge`) sends a typed `/ask` without a click only up to
 *  tier 1. Pure functions: tested without a service. */

export interface PersonKeys {
  id: string;
  /** Name of the other Mac as it said it at pairing. */
  displayName: string;
  login: string | null;
  /** The Mac's address (`https://host.tailnet.ts.net:8443`) or a bare host. */
  address: string | null;
}

/** 0 exact, 1 another form or a short form, 2 a start of the name or one typo. */
export type MatchTier = 0 | 1 | 2;

export type NameMatch =
  | { result: "one"; id: string; tier: MatchTier }
  | { result: "many"; ids: string[]; tier: MatchTier }
  | { result: "none" };

/** Short forms → the full name (folded). A short form may also stand as a name of its own (`kamil`, `marcin`). */
const SHORT: Record<string, string> = {
  czarek: "cezary", czareczek: "cezary",
  kuba: "jakub", kubus: "jakub",
  wojtek: "wojciech", wojtus: "wojciech",
  kasia: "katarzyna", kaska: "katarzyna",
  ola: "aleksandra", oleczka: "aleksandra",
  olek: "aleksander", alek: "aleksander",
  magda: "magdalena", madzia: "magdalena",
  gosia: "malgorzata", malgosia: "malgorzata",
  basia: "barbara",
  tomek: "tomasz", tomus: "tomasz",
  bartek: "bartlomiej", bartus: "bartlomiej",
  maciek: "maciej", macius: "maciej",
  staszek: "stanislaw", stas: "stanislaw",
  krzys: "krzysztof", krzysiek: "krzysztof", krzysio: "krzysztof",
  piotrek: "piotr", piotrus: "piotr",
  pawelek: "pawel",
  michas: "michal", michalek: "michal",
  kamilek: "kamil",
  marcinek: "marcin",
  ania: "anna", anka: "anna", anusia: "anna",
  zosia: "zofia",
  jas: "jan", jasiek: "jan", janek: "jan", jasio: "jan",
  grzes: "grzegorz", grzesiek: "grzegorz",
  jedrek: "jedrzej",
  adas: "adam", adasiek: "adam",
  lukaszek: "lukasz",
  ewka: "ewa", ewunia: "ewa",
  aga: "agnieszka",
  mati: "mateusz", mateuszek: "mateusz",
  szymek: "szymon",
};

/** Endings of Polish cases (folded), cut off one at a time when at least 2 letters stay. */
const CASE_ENDINGS = ["a", "e", "i", "o", "u", "y", "em", "om", "ie", "ia", "ii", "iu", "io", "ow", "owi", "owie", "ami", "ach", "iem", "iowi"];
/** Colloquial and diminutive suffixes (folded), cut off the same way. Cutting one changes the name („olek” → „ol”), so a
 *  stem it leaves counts at tier 1 only when it is long (`formOf`). */
const SUFFIXES = ["ek", "iek", "ka", "ki", "ku", "ce", "kowi", "kiem", "os", "osa", "osowi", "osem", "osie", "osiu", "osku", "zie", "us",
  "usia", "usiu"];

/** Words of a Mac's name that say nothing about the person. */
const STOP = new Set(["macbook", "macbookair", "macbookpro", "air", "pro", "max", "mini", "imac", "mac", "macmini", "macpro", "studio",
  "macstudio", "mbp", "mba", "laptop", "komputer", "computer", "uzytkownika", "user", "the", "de", "von", "van", "home", "work", "office",
  "desktop", "local", "localhost"]);

/** Folded: lower case, no marks (Polish letters too), only letters and digits. */
export function fold(s: string): string {
  return s.toLowerCase().replace(/ł/g, "l").replace(/ø/g, "o").replace(/ß/g, "ss").replace(/æ/g, "ae")
    .normalize("NFD").replace(/\p{M}/gu, "").replace(/[^\p{L}\p{N}]/gu, "");
}

const words = (s: string): string[] => s.split(/[^\p{L}\p{N}]+/u).map(fold).filter((w) => w.length >= 2);

/** `cezary-mbp` from `https://cezary-mbp.tail1234.ts.net:8443`; an IP address gives nothing. */
export function macLabel(address: string | null): string {
  if (!address) return "";
  let host = address;
  try { host = new URL(address.includes("://") ? address : `https://${address}`).hostname; } catch { /* a bare host */ }
  if (/^[\d.]+$/.test(host) || host.includes(":")) return "";
  const first = host.split(".")[0] ?? "";
  return /^[a-z0-9][a-z0-9-]{0,62}$/i.test(first) ? first.toLowerCase() : "";
}

/** How a stem was made: the word itself, a case ending (or a fleeting `e`) cut off, a colloquial suffix cut off. */
type Cut = "self" | "case" | "suffix";

/** The word with each ending cut off (at least 2 letters stay) and with a fleeting `e` dropped (pawel → pawl,
 *  czarek → czark), each with how it was cut. */
function cutStems(w: string): { s: string; cut: Cut }[] {
  const out: { s: string; cut: Cut }[] = [{ s: w, cut: "self" }];
  for (const e of CASE_ENDINGS) if (w.length - e.length >= 2 && w.endsWith(e)) out.push({ s: w.slice(0, -e.length), cut: "case" });
  for (const e of SUFFIXES) if (w.length - e.length >= 2 && w.endsWith(e)) out.push({ s: w.slice(0, -e.length), cut: "suffix" });
  const m = /^(.*[^aeiouy])e([^aeiouy])$/.exec(w);
  if (m && m[1].length >= 2) out.push({ s: m[1] + m[2], cut: "case" });
  return out;
}

function stems(w: string): string[] {
  return cutStems(w).map((x) => x.s);
}

/** `x` is another form of the name `c` (tier 1): both share a stem of at least 4 letters („czarka”, „czarek” → czark;
 *  „adamosa” → adam); or `x` is `c` with an ending (`loose` only: „jana” → jan, „janek” → jan); or both lose only a case
 *  ending („kubie”, „kuba” → kub; „oli”, „ola” → ol). A short stem left by a suffix on one side and a case ending on the
 *  other is a different name („maria”/„marek” → mar, „ola”/„olek” → ol, „jana”/„janek” → jan): tier 1 does not join them. */
function formOf(x: string, c: string, loose: boolean): boolean {
  if (x === c) return true;
  const cs = cutStems(c);
  for (const a of cutStems(x)) for (const b of cs) {
    if (a.s !== b.s) continue;
    if (a.s.length >= 4) return true;
    if (b.cut === "self") { if (loose && a.cut !== "self") return true; continue; }
    if (a.cut === "case" && b.cut === "case") return true;
  }
  return false;
}

/** Full name → the full name and its short forms (from `SHORT`). */
const FAMILY: Map<string, string[]> = (() => {
  const fam = new Map<string, string[]>();
  for (const [short, full] of Object.entries(SHORT)) {
    const f = fam.get(full) ?? [full];
    f.push(short);
    fam.set(full, f);
  }
  return fam;
})();

/** Full names whose family has exactly this word („ola” → aleksandra, „janek” → jan). */
function ownFamilies(w: string): Set<string> {
  const out = new Set<string>();
  for (const [full, names] of FAMILY) if (names.includes(w)) out.add(full);
  return out;
}

/** Full names a word is a form of. A word that is itself a name of `SHORT` stands only for its own family, so
 *  „aleksander” is never Aleksandra through their common stem „aleksandr”. Otherwise strictly through a form
 *  (`formOf` without `loose`), never through a short stem the word only shares, so „jana” is not Jan → Janek. */
function fullsOf(w: string): Set<string> {
  const own = ownFamilies(w);
  if (own.size) return own;
  const out = new Set<string>();
  for (const [full, names] of FAMILY) if (names.some((c) => formOf(w, c, false))) out.add(full);
  return out;
}

/** Stems (≥ 3 letters) of every short form and full name → the full name. */
const SHORT_INDEX: Map<string, Set<string>> = (() => {
  const idx = new Map<string, Set<string>>();
  const add = (k: string, full: string) => { if (k.length < 3) return; const s = idx.get(k) ?? new Set<string>(); s.add(full); idx.set(k, s); };
  for (const [short, full] of Object.entries(SHORT)) {
    for (const k of stems(short)) add(k, full);
    for (const k of stems(full)) add(k, full);
  }
  return idx;
})();

/** Every form a word can stand for: itself, its stems, the full names its stems are short forms of. Loose on purpose:
 *  only the typo check of tier 2 uses it (tier 1 is `formOf` / `fullsOf`). */
export function forms(w: string): Set<string> {
  const out = new Set<string>(stems(w));
  for (const s of [...out]) for (const full of SHORT_INDEX.get(s) ?? []) { out.add(full); for (const f of stems(full)) out.add(f); }
  return out;
}

/** Optimal string alignment distance, stopped above 1. */
function within1(a: string, b: string): boolean {
  if (a === b) return true;
  if (Math.abs(a.length - b.length) > 1) return false;
  let i = 0;
  while (i < a.length && i < b.length && a[i] === b[i]) i++;
  if (a.length === b.length) {
    if (a.slice(i + 1) === b.slice(i + 1)) return true; // one substitution
    return a[i] === b[i + 1] && a[i + 1] === b[i] && a.slice(i + 2) === b.slice(i + 2); // one transposition
  }
  const [s, l] = a.length < b.length ? [a, b] : [b, a];
  return s.slice(i) === l.slice(i + 1); // one insertion
}

interface Known { id: string; full: Set<string>; exact: Set<string>; names: string[]; fulls: Set<string> }

function known(p: PersonKeys): Known {
  const display = p.displayName.replace(/['’]s(?=[^\p{L}\p{N}]|$)/giu, "");
  const local = (p.login ?? "").split("@")[0] ?? "";
  const label = macLabel(p.address);
  const full = new Set([fold(p.displayName), fold(display)].filter((x) => x.length >= 1));
  const displayWords = words(display);
  const first = fold(p.displayName.trim().split(/\s+/)[0] ?? "");
  const hostWords = label.split("-").map(fold).filter((w) => w.length >= 2);
  // `cezarys-macbook-pro`: an English possessive glued to a host word.
  const hostNoS = hostWords.filter((w) => w.length >= 5 && w.endsWith("s")).map((w) => w.slice(0, -1));
  const loginWords = local.split(/[^\p{L}]+/u).map(fold).filter((w) => w.length >= 2);
  const exact = new Set<string>([...full, ...displayWords, ...loginWords, ...hostWords, fold(local), fold(label)].filter((x) => x.length >= 2));
  if (first.length >= 1) exact.add(first);
  const names = [...new Set([...displayWords, ...loginWords, ...hostWords, ...hostNoS])].filter((w) => !STOP.has(w));
  const f = new Set<string>();
  for (const n of names) for (const x of fullsOf(n)) f.add(x);
  return { id: p.id, full, exact, names, fulls: f };
}

/** Tier of one typed word for one person; null = no match. */
function wordTier(w: string, k: Known): MatchTier | null {
  if (!w) return null;
  if (k.exact.has(w)) return 0;
  // One or two letters name someone only exactly.
  if (w.length < 3) return null;
  // A name of `SHORT` typed as it is reaches only its own family at tier 1 (Aleksander is not Aleksandra).
  if (!ownFamilies(w).size && k.names.some((n) => formOf(w, n, true))) return 1;
  for (const x of fullsOf(w)) if (k.fulls.has(x)) return 1;
  const fw = forms(w);
  if (k.names.some((n) => n.length > w.length && n.startsWith(w))) return 2;
  if (w.length >= 5) for (const x of fw) if (x.length >= 5 && k.names.some((n) => n.length >= 5 && within1(x, n))) return 2;
  return null;
}

/** Tier of a name of one or more words for one person: the whole Mac name at once (exact), or every word on its own
 *  (the worst word counts); a name made only of generic Mac words (`STOP`) counts only as the whole Mac name. */
function nameTier(ws: string[], k: Known): MatchTier | null {
  if (!ws.length) return null;
  if (ws.length > 1 && k.full.has(ws.join(""))) return 0;
  // Generic Mac words („MacBook”, „Pro”, „Air”, „mini”) never name a pair alone, only inside its whole name.
  if (ws.every((w) => STOP.has(w))) return k.full.has(ws.join("")) ? 0 : null;
  let worst: MatchTier = 0;
  for (const w of ws) {
    const t = wordTier(w, k);
    if (t === null) return null;
    if (t > worst) worst = t;
  }
  return worst;
}

function best(ws: string[], ks: Known[]): NameMatch {
  let tier: MatchTier | null = null;
  let ids: string[] = [];
  for (const k of ks) {
    const t = nameTier(ws, k);
    if (t === null) continue;
    if (tier === null || t < tier) { tier = t; ids = [k.id]; } else if (t === tier && !ids.includes(k.id)) ids.push(k.id);
  }
  if (tier === null) return { result: "none" };
  return ids.length === 1 ? { result: "one", id: ids[0], tier } : { result: "many", ids, tier };
}

const NAME_WORD_RE = /[^\s,:;!?]+/gu;
/** A name has at most this many words. */
const NAME_WORDS_MAX = 4;

/** The whole `name` (e.g. the PERSON argument of `modularos ask`) names one of `people`. */
export function matchName(name: string, people: readonly PersonKeys[]): NameMatch {
  const ws = (name.match(NAME_WORD_RE) ?? []).slice(0, NAME_WORDS_MAX + 1).map(fold);
  if (!ws.length || ws.length > NAME_WORDS_MAX || ws.some((w) => !w)) return { result: "none" };
  return best(ws, people.map(known));
}

/** The name at the start of `text` (a typed `/ask NAME question`, first line only) and the text after it. The best tier
 *  wins; in the same tier the longer name (more words) wins, so „Adam Nowak” beats „Adam”. */
export function matchLeading(text: string, people: readonly PersonKeys[]): { match: NameMatch; rest: string } {
  const line = text.split("\n")[0];
  const found: { w: string; end: number }[] = [];
  for (const m of line.matchAll(NAME_WORD_RE)) {
    found.push({ w: fold(m[0]), end: (m.index ?? 0) + m[0].length });
    if (found.length >= NAME_WORDS_MAX) break;
  }
  const ks = people.map(known);
  let pick: { match: NameMatch; end: number } | null = null;
  for (let n = 1; n <= found.length; n++) {
    const ws = found.slice(0, n).map((f) => f.w);
    if (ws.some((w) => !w)) break;
    const m = best(ws, ks);
    if (m.result === "none") continue;
    if (!pick || pick.match.result === "none" || m.tier <= (pick.match as { tier: MatchTier }).tier) pick = { match: m, end: found[n - 1].end };
  }
  if (!pick) return { match: { result: "none" }, rest: text };
  return { match: pick.match, rest: text.slice(pick.end) };
}
