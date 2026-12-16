/** Folder Superagenta (`~/modularOS-guide`, ten sam co przewodnik; WP-SUPERAGENT-CC §2.4, §21). Superagent jest zwykłą
 *  sesją Claude Code (od 2.11.0 w trybie `auto` przy Claude Code ≥ `GUIDE_AUTO_MIN_CLAUDE`, inaczej `manual`), więc
 *  strażnik nie odrzuca poleceń innych niż `modularos`. Pilnuje trzech rzeczy (`guideGuardVerdict`):
 *   (a) `modularos ask NAME <<'Q'` … `Q` w `PreToolUse` dostaje `ask`: okno zgody Claude Code przed wysłaniem pytania do
 *       innej osoby, także gdy człowiek ma regułę allow albo sesja jest w `auto`. Tak samo (§21) każde zmieniające
 *       podpolecenie (`MUTATING_SUBCOMMANDS`: `set`, `do`, `show`, `report`, `start`; `mark` zostaje cichy), w tym
 *       `modularos start PROJEKT [--engine claude|codex] <<'P'` … `P` (prompt na stdin): w trybie auto klasyfikator
 *       Claude Code nie przepuści ich bez człowieka;
 *   (b) polecenie `modularos` przechodzi tylko w kształcie pozytywnym: proste argumenty `[A-Za-z0-9._-]` (`set`, `do`,
 *       `show` z dowolnymi prostymi słowami) albo `report --kind <rodzaj> "<tekst>"` z tekstem bez znaków, które powłoka
 *       rozwija (`modularosArgsAllowed`); `modularos` wewnątrz polecenia złożonego = odmowa;
 *   (c) pomocnik notatek (`.claude/skills/modularos-notes/scripts/notes …`) przechodzi tylko wtedy, gdy katalog sesji po
 *       rozwinięciu dowiązań to dokładnie folder przewodnika, a ścieżka pomocnika po rozwinięciu dowiązań to dokładnie
 *       `<przewodnik po rozwinięciu>/.claude/skills/modularos-notes/scripts/notes` (plik musi istnieć). Zapis notatki
 *       `<pomocnik> write [--replace] <<'ZNACZNIK'` z cytowanym znacznikiem to jedyny inny heredoc, który przechodzi.
 *  Proste = bez `;`, `&`, `|`, `$(`, `${`, odwróconych apostrofów, przekierowań i nowej linii.
 *
 *  Strażnik zwraca `none`, `deny` albo `ask`, nigdy `allow`: niczego sam nie zatwierdza. Dysk (rozwinięcie dowiązań)
 *  wyłącznie asynchronicznie; `realpath` da się wstrzyknąć.
 *
 *  Ten sam predykat działa na dwóch zdarzeniach: `PermissionRequest` (prośba o zgodę) i `PreToolUse` Claude Code
 *  (przed każdym wywołaniem Bash, w każdym trybie uprawnień). `PreToolUse` przychodzi z hooka w profilu `superagent`
 *  (`<dockDir>/superagent/settings.json` podawany przez `--settings`, matcher `Bash|Monitor`, trasa /hook/decide); sesje
 *  poza tym folderem go nie wysyłają. Odpowiedź odmowy ma kształt zdarzenia, które ją wywołało (`guideDenyOutput` /
 *  `guidePreToolDenyOutput`), a odpowiedź `ask` buduje hook-intake (P1, §10.8). */
import { realpath as fsRealpath } from "node:fs/promises";
import { homedir } from "node:os";
import { isAbsolute, join, sep } from "node:path";
import { REPORT_KINDS } from "../agent-ops/wire";
import { AGENT_TURNS } from "./agent-verdict";

export const GUIDE_FOLDER = "modularOS-guide";
export const GUIDE_DENY_MESSAGE = "Run the modularos command alone, as one plain command at a time, and a report text goes on one line in double quotes with only letters, digits, spaces and . , : - _ / % + @, other signs in words.";
const NOTES_HELPER = ".claude/skills/modularos-notes/scripts/notes";
/** Fragment ścieżki pomocnika notatek: jego wystąpienie w poleceniu spoza kształtu pozytywnego = odmowa. */
const NOTES_PATH_PART = "modularos-notes/scripts/notes";

/** Podpolecenia `modularos`, o które Claude Code w folderze przewodnika zawsze pyta kartą (nie ma ich w `allowed-tools`
 *  skilla przewodnika): człowiek widzi na karcie dosłowne polecenie, więc strażnik ich argumentów nie zawęża. Każde
 *  inne podpolecenie (także nieznane albo zapisane nietypowo) przechodzi tylko w kształcie pozytywnym poniżej. */
const CARD_SUBCOMMANDS = new Set(["set", "do", "show"]);
/** §21: podpolecenia, które coś zmieniają albo wysyłają: w `PreToolUse` zawsze `ask` (okno Claude Code także w trybie
 *  auto). Ta sama lista co reguły `ask` profilu (`SUPERAGENT_ASK_SUBCOMMANDS`, superagent-session.ts; test pilnuje). */
export const MUTATING_SUBCOMMANDS: readonly string[] = Object.freeze(["set", "do", "show", "report", "start"]);
/** Prosty argument: nic, co powłoka rozwija albo interpretuje (bez `$`, globów, tyldy, cudzysłowów i ukośnika wstecz). */
const PLAIN_ARGS = /^(?:[A-Za-z0-9._-]+(?: +[A-Za-z0-9._-]+)*)?$/;
/** Zgłoszenie: dokładnie `report --kind <rodzaj> "<tekst>"`. Tekst w podwójnym cudzysłowie, jeden argument, tylko
 *  litery (także spoza ASCII), znaki łączące, cyfry, spacja i `. , : - _ / % + @`: w podwójnym cudzysłowie żadnego
 *  z nich ani bash, ani zsh nie rozwija. */
const REPORT_ARGS = new RegExp(`^report +--kind +(?:${REPORT_KINDS.join("|")}) +"[\\p{L}\\p{M}\\p{N} .,:_/%+@-]+" *$`, "u");

/** Argumenty po pierwszym słowie polecenia `modularos`. Wiersz dzieli się wyłącznie spacjami; tabulator, znak sterujący
 *  albo inny biały znak = odmowa (strażnik nie rozkłada wiersza inaczej niż powłoka, więc w razie wątpliwości odmawia). */
function modularosArgsAllowed(command: string, first: string): boolean {
  const line = command.replace(/^ +| +$/g, "");
  if (!line.startsWith(first)) return false;
  const args = line.slice(first.length).replace(/^ +/, "");
  if (args && !line.slice(first.length).startsWith(" ")) return false;
  if (/[\p{Cc}\p{Zl}\p{Zp}]|[^\S ]/u.test(args)) return false;
  const sub = args.split(" ")[0]!;
  if (CARD_SUBCOMMANDS.has(sub)) return true;
  if (sub === "report") return REPORT_ARGS.test(args);
  return PLAIN_ARGS.test(args);
}

export interface GuideGuardEnv {
  /** Katalog domowy (testy podają własny, tymczasowy). */
  home?: string;
  realpath?: (p: string) => Promise<string | null>;
  /** §21: czy tura sesji `sid` jest obca (tekst spoza rozmowy: telefon, Look, doradca, odpowiedź osoby). Brak =
   *  wspólne `AGENT_TURNS` procesu. */
  foreign?: (sid: string) => boolean;
}

const isObj = (v: unknown): v is Record<string, unknown> => !!v && typeof v === "object" && !Array.isArray(v);

async function real(p: string, env: GuideGuardEnv): Promise<string | null> {
  try { return await (env.realpath ?? ((x: string) => fsRealpath(x)))(p); } catch { return null; }
}

function within(parent: string, child: string): boolean {
  return child === parent || child.startsWith(parent.endsWith(sep) ? parent : parent + sep);
}

/** Pierwsze słowo prostego polecenia; null = polecenie złożone, puste albo z czymkolwiek, co powłoka (bash albo zsh)
 *  mogłaby wykonać zamiast samego `modularos`: podstawienia `$(…)`, `${…}`, odwrócone apostrofy, nawiasy (w zsh
 *  `=(…)` uruchamia polecenie, a kwalifikator globu `*(e:'…':)` wykonuje kod), arytmetyka `$[…]`, nazwane katalogi
 *  `~[…]` i słowo zaczynające się od `=` (rozwinięcie ścieżki polecenia w zsh). Argumenty `modularos` tego nie
 *  potrzebują, więc odmowa jest szersza niż ściśle konieczna. */
function simpleFirst(command: string): string | null {
  if (typeof command !== "string") return null;
  if (/[;&|<>`()\n\r\u0000]/.test(command) || command.includes("$(") || command.includes("${")) return null;
  if (command.includes("$[") || command.includes("~[")) return null;
  const cmd = command.trim();
  if (!cmd) return null;
  const words = cmd.split(/[ \t]+/);
  if (words.some((w) => w.startsWith("=") || /^["']+=/.test(w))) return null;
  return words[0]!;
}

const HEREDOC_HEAD = /^[ \t]*(\S+)[ \t]+write(?:[ \t]+--replace)?[ \t]+<<[ \t]*(['"])([A-Za-z_][A-Za-z0-9_]*)\2[ \t]*$/;

/** Pierwsze słowo zapisu notatki przez heredoc z cytowanym znacznikiem; null = inna postać. Linia polecenia ma tylko
 *  `<słowo> write [--replace] <<'ZNACZNIK'`; po pierwszej linii równej znacznikowi (koniec heredoc) są co najwyżej
 *  puste linie, więc nic po heredoc nie staje się poleceniem. */
function notesHeredocFirst(command: string): string | null {
  if (typeof command !== "string") return null;
  const lines = command.split("\n");
  const head = HEREDOC_HEAD.exec(lines[0]!);
  if (!head) return null;
  const first = head[1]!;
  if (/[;&|<>`$'"\\(){}*?[\]~!#=]/.test(first)) return null;
  const tag = head[3]!;
  const end = lines.indexOf(tag, 1);
  if (end < 0 || lines.slice(end + 1).some((l) => l !== "")) return null;
  return first;
}

/** Pierwsze słowo polecenia, które strażnik w ogóle rozważa: proste polecenie albo zapis notatki przez heredoc. */
function commandFirst(command: string): { first: string; heredoc: boolean } | null {
  const simple = simpleFirst(command);
  if (simple) return { first: simple, heredoc: false };
  const h = notesHeredocFirst(command);
  return h ? { first: h, heredoc: true } : null;
}

/** Jedno proste polecenie, które przewodnik może uruchomić. `atGuide` = katalog sesji to dokładnie folder przewodnika
 *  (tylko wtedy przechodzi pomocnik notatek; jego plik sprawdza jeszcze `guideBashVerdict` po rozwinięciu dowiązań). */
export function guideCommandAllowed(command: string, home: string, guide: string, atGuide = false): boolean {
  const c = commandFirst(command);
  if (!c) return false;
  const h = home.endsWith(sep) ? home.slice(0, -1) : home;
  const g = guide.endsWith(sep) ? guide.slice(0, -1) : guide;
  const notes = atGuide ? [NOTES_HELPER, `./${NOTES_HELPER}`, `${g}/${NOTES_HELPER}`] : [];
  // Heredoc tylko dla pomocnika notatek; `modularos` zawsze jako proste polecenie.
  const modularos = c.heredoc ? [] : ["modularos", `${h}/.local/bin/modularos`, "~/.local/bin/modularos"];
  if (modularos.includes(c.first)) return modularosArgsAllowed(command, c.first);
  return new Set(notes).has(c.first);
}

/** Pierwsze słowo to pomocnik notatek (względnie albo po pełnej ścieżce), nie polecenie `modularos`. */
function isNotesHelper(first: string): boolean {
  return first === NOTES_HELPER || first === `./${NOTES_HELPER}` || first.endsWith(`/${NOTES_HELPER}`);
}

/** WP-SUPERAGENT-CC §2.4: wywołanie `modularos ask NAME <<'Q'` … `Q` (pytanie na stdin, nic przed ani po). NAME to prosty
 *  argument `[\p{L}\p{N}._-]+` albo jeden argument w pojedynczym cudzysłowie; znacznik końca w cudzysłowie (bez rozwinięć
 *  w treści); po linii końca co najwyżej puste linie. */
const ASK_HEAD = /^[ \t]*(\S+)[ \t]+ask[ \t]+([\p{L}\p{N}._-]+|'[^'\n]{1,64}')[ \t]+<<[ \t]*(['"])([A-Za-z_][A-Za-z0-9_]*)\3[ \t]*$/u;

/** Pierwsze słowo polecenia `ask` z heredoc, gdy to dokładnie ten kształt; null = inna postać. */
export function askHeredocFirst(command: string): string | null {
  if (typeof command !== "string") return null;
  const lines = command.replace(/\r\n/g, "\n").split("\n");
  const head = ASK_HEAD.exec(lines[0]!);
  if (!head) return null;
  const tag = head[4]!;
  const end = lines.indexOf(tag, 1);
  if (end < 1 || lines.slice(end + 1).some((l) => l !== "")) return null;
  return head[1]!;
}

/** §21: `modularos start` z promptem na stdin w dokładnie tych kształtach, które przyjmuje polecenie (`cmdStart`):
 *  `start [--engine X] PROJEKT [--engine X] <<'P'` … `P`, gdzie `--engine X` to `--engine claude|codex` albo
 *  `--engine=claude|codex` (najwyżej raz, przed albo po projekcie). PROJEKT: prosty argument (nie od „-”), jeden
 *  argument w pojedynczym cudzysłowie albo w podwójnym (nazwa z apostrofem) bez `$`, `` ` ``, `\` i `!`, czyli bez
 *  niczego, co powłoka by rozwinęła. Nic przed ani po. */
const START_ENGINE = `--engine(?:[ \\t]+|=)(?:claude|codex)`;
const START_PROJECT = `([\\p{L}\\p{N}._][\\p{L}\\p{N}._-]*|'[^'\\n]{1,64}'|"[^"\\n$\`\\\\!]{1,64}")`;
const START_HEAD = new RegExp(`^[ \\t]*(\\S+)[ \\t]+start(?:[ \\t]+(${START_ENGINE}))?[ \\t]+${START_PROJECT}(?:[ \\t]+(${START_ENGINE}))?`
  + `[ \\t]+<<[ \\t]*(['"])([A-Za-z_][A-Za-z0-9_]*)\\5[ \\t]*$`, "u");

/** Pierwsze słowo polecenia `start` z heredoc, gdy to dokładnie ten kształt; null = inna postać. */
export function startHeredocFirst(command: string): string | null {
  if (typeof command !== "string") return null;
  const lines = command.replace(/\r\n/g, "\n").split("\n");
  const head = START_HEAD.exec(lines[0]!);
  if (!head || (head[2] !== undefined && head[4] !== undefined)) return null;
  const tag = head[6]!;
  const end = lines.indexOf(tag, 1);
  if (end < 1 || lines.slice(end + 1).some((l) => l !== "")) return null;
  return head[1]!;
}

/** Podpolecenia `ask`, które tylko czekają albo sprawdzają (bez wysyłki): idą bez okna (`allow` profilu). */
const ASK_QUIET = new Set(["--wait", "--wait --long", "--check", "--typed"]);

/** Programy, które uruchamiają inne polecenie ze swoich argumentów. */
const WRAPPERS = new Set(["env", "command", "exec", "builtin", "bash", "sh", "zsh", "dash", "ksh", "fish", "xargs", "nohup", "time",
  "sudo", "doas", "nice", "timeout", "caffeinate", "script", "watch", "eval", "source", "."]);

/** Słowo `modularos` jako polecenie gdziekolwiek w wierszu (także po ścieżce): wtedy polecenie złożone dostaje odmowę. */
const MODULAROS_WORD = /(^|[\s;&|(`$'"=/])modularos(?=$|[\s;&|)`'"])/;

/** §21 (przegląd wersji 2.11.0): bezpośredni start agenta albo kodu z wiersza, z pominięciem `modularos start` (sesja dnia w trybie
 *  auto przepuściłaby go bez okna). Słowo jako polecenie gdziekolwiek w wierszu, także po ścieżce absolutnej i za
 *  programem pośrednim (`env`, `bash -c '…'`, `$(…)`): `claude`, `codex` (w tym `claude -p`, `codex exec`), `npx`, `bunx`,
 *  `pnpx` oraz `npm exec|x`, `pnpm dlx|exec`, `yarn dlx`, `bun x`. Odczyt `~/.claude/…` czy `.codex/…` (słowo za kropką)
 *  nie pasuje. */
const LAUNCH_WORD = /(^|[\s;&|(`$'"=/])(?:claude|codex|npx|bunx|pnpx)(?=$|[\s;&|)`'"])/;
const LAUNCH_RUNNER = /(^|[\s;&|(`$'"=/])(?:npm[ \t]+(?:exec|x)|pnpm[ \t]+(?:dlx|exec)|yarn[ \t]+dlx|bun[ \t]+x)(?=$|[\s;&|)`'"])/;
/** Kod podany w wierszu: `node -e|--eval|-p|--print`, `deno eval`, `bun -e`, `python… -c`, `perl|ruby -e`, `sh|bash|zsh… -c`
 *  (także `-lc`), `eval …` oraz potok do powłoki albo interpretera (`… | sh`, `| node`, `| python3`). */
const INLINE_CODE = [
  /(^|[\s;&|(`$'"=/])(?:node|nodejs|bun)[ \t]+(?:[^\s;&|]+[ \t]+)*?(?:-e|--eval|-p|--print)(?=$|[\s=;&|)`'"])/,
  /(^|[\s;&|(`$'"=/])deno[ \t]+eval(?=$|[\s;&|)`'"])/,
  /(^|[\s;&|(`$'"=/])python[0-9.]*[ \t]+(?:-[A-Za-z]+[ \t]+)*-[A-Za-z]*c/,
  /(^|[\s;&|(`$'"=/])(?:perl|ruby)[ \t]+(?:-[A-Za-z]+[ \t]+)*-[A-Za-z]*e/,
  /(^|[\s;&|(`$'"=/])(?:ba|z|da|k|fi)?sh[ \t]+(?:-[A-Za-z]+[ \t]+)*-[A-Za-z]*c/,
  /(^|[\s;&|(`])eval[ \t]/,
  /\|[ \t]*(?:\S*\/)?(?:env[ \t]+(?:\S*\/)?)?(?:(?:ba|z|da|k|fi)?sh|node|nodejs|bun|deno|python[0-9.]*|perl|ruby)(?=$|[\s;&|)])/,
];

/** §21: polecenie zaczyna agenta albo wykonuje kod z wiersza poza `modularos` (`LAUNCH_WORD`, `LAUNCH_RUNNER`,
 *  `INLINE_CODE`). Strażnik daje wtedy `ask` (okno Claude Code także w trybie auto), a w obcej turze `deny`. */
export function agentLaunch(command: string): boolean {
  if (typeof command !== "string") return false;
  return LAUNCH_WORD.test(command) || LAUNCH_RUNNER.test(command) || INLINE_CODE.some((r) => r.test(command));
}

/** Odmowa strażnika dla startu agenta albo kodu z wiersza w obcej turze (po tekście spoza rozmowy z człowiekiem). */
export const GUIDE_LAUNCH_DENY_MESSAGE = "Text from outside this chat came in this turn, so starting an agent or running code from the command line is not allowed now. Tell the person what you wanted to run; they can ask you again themselves.";

/** Werdykt strażnika folderu Superagenta (WP-SUPERAGENT-CC §2.4, §10.8; typ = P0, logika = P3):
 *   · `ask` — `PreToolUse` dla `modularos ask NAME <<'Q'` … `Q` (także pytanie w argv `modularos ask NAME tekst`): okno
 *     zgody Claude Code przed wysłaniem pytania do innej osoby, także przy regule allow człowieka i w trybie `auto`.
 *     Przy `PermissionRequest` to samo polecenie dostaje `none` (okno i tak stoi przed człowiekiem);
 *   · `deny` — polecenie `modularos` (podpolecenie, które może przejść bez okna) w kształcie innym niż prosty
 *     (`modularosArgsAllowed`), `modularos` wewnątrz polecenia złożonego, cudzy albo podmieniony pomocnik notatek oraz
 *     Monitor z `modularos` albo z adresem usługi na tym Macu;
 *     Tak samo (§21) każde podpolecenie z `MUTATING_SUBCOMMANDS` w kształcie pozytywnym i `start` z promptem w heredoc;
 *   · `none` — każde inne polecenie: Superagent pracuje jak zwykła sesja Claude Code (`auto` albo `manual`).
 *  Strażnik nigdy nie zwraca `allow`: niczego nie zatwierdza za człowieka. Poza folderem Superagenta zawsze `none`. */
export async function guideGuardVerdict(raw: unknown, env: GuideGuardEnv = {}): Promise<GuardVerdict> {
  const deny: GuardVerdict = { kind: "deny", reason: GUIDE_DENY_MESSAGE };
  const none: GuardVerdict = { kind: "none" };
  if (!guideBashCandidate(raw)) return none;
  const r = raw as Record<string, unknown>;
  const homeRaw = env.home ?? homedir();
  const home = (await real(homeRaw, env)) ?? homeRaw;
  const guideRaw = `${homeRaw.endsWith(sep) ? homeRaw.slice(0, -1) : homeRaw}${sep}${GUIDE_FOLDER}`;
  const guide = (await real(guideRaw, env)) ?? guideRaw;
  const cwd = r.cwd as string;
  const cwdReal = (await real(cwd, env)) ?? cwd;
  // W folderze przewodnika po rozwinięciu dowiązań albo dosłownie (folder mógł zniknąć w trakcie).
  if (!(within(guide, cwdReal) || within(guideRaw, cwd))) return none;
  const strip = (p: string) => (p.length > 1 && p.endsWith(sep) ? p.slice(0, -1) : p);
  // Dokładnie folder przewodnika po rozwinięciu dowiązań (sam pomocnik notatek tego wymaga).
  const atGuide = strip(cwdReal) === strip(guide);
  const input = r.tool_input as Record<string, unknown>;
  if (r.tool_name !== "Bash") {
    // Monitor uruchamia powłokę albo połączenie: `modularos` tylko przez Bash; adres usługi na tym Macu nigdy.
    const text = JSON.stringify(input);
    return MODULAROS_WORD.test(text) || /\b(127\.0\.0\.1|localhost|\[::1\])\b/i.test(text) ? deny : none;
  }
  const command = input.command;
  if (typeof command !== "string") return deny;
  const preTool = r.hook_event_name === "PreToolUse";
  const homes: [string, string][] = [[home, guide], [homeRaw, guideRaw]];
  const isModularos = (first: string) => homes.some(([h]) => {
    const hh = h.endsWith(sep) ? h.slice(0, -1) : h;
    return ["modularos", `${hh}/.local/bin/modularos`, "~/.local/bin/modularos"].includes(first);
  });
  // (a) Pytanie do innej osoby: okno Claude Code przed wysłaniem.
  const askFirst = askHeredocFirst(command);
  if (askFirst !== null) return isModularos(askFirst) ? (preTool ? { kind: "ask", reason: "modularos-ask" } : none) : deny;
  // §21: start agenta w innym projekcie z promptem na stdin: zawsze okno przed startem.
  const startFirst = startHeredocFirst(command);
  if (startFirst !== null) return isModularos(startFirst) ? (preTool ? { kind: "ask", reason: "modularos-start" } : none) : deny;
  const c = commandFirst(command);
  if (c && !c.heredoc && isModularos(c.first)) {
    const args = command.trim().slice(c.first.length).trim().replace(/ +/g, " ");
    if (args === "ask" || args.startsWith("ask ")) {
      const rest = args.slice(3).trim();
      if (ASK_QUIET.has(rest)) return none;
      // `ask NAME tekst` (pytanie w argv) albo inny kształt `ask`: zawsze okno przed wysłaniem, gdy to jedno proste
      // polecenie; w innym razie odmowa.
      return homes.some(([h, g]) => guideCommandAllowed(command, h, g, atGuide)) ? (preTool ? { kind: "ask", reason: "modularos-ask" } : none) : deny;
    }
    if (!homes.some(([h, g]) => guideCommandAllowed(command, h, g, atGuide))) return deny;
    // §21: zmiana modularOS, zgłoszenie do twórców albo start: okno Claude Code także w trybie auto.
    const sub = args.split(" ")[0]!;
    if (MUTATING_SUBCOMMANDS.includes(sub)) return preTool ? { kind: "ask", reason: sub === "start" ? "modularos-start" : "modularos-change" } : none;
    return none;
  }
  // §21: polecenie o nazwie `modularos` pod inną ścieżką idzie zwykłą drogą do człowieka (jak dotąd); w trybie auto
  // łapią je reguły `ask` profilu z gwiazdką (`*modularos <pod>*`).
  if (c && isNotesHelper(c.first)) {
    if (!homes.some(([h, g]) => guideCommandAllowed(command, h, g, atGuide))) return deny;
    // Pomocnik notatek: plik po rozwinięciu dowiązań musi być dokładnie plikiem w folderze przewodnika.
    const helper = await real(isAbsolute(c.first) ? c.first : join(cwdReal, c.first), env);
    return helper !== null && helper === join(strip(guide), NOTES_HELPER) ? none : deny;
  }
  // Pomocnik notatek w innym kształcie (złożony, heredoc bez cytowanego znacznika, przez `bash -c`…): skill notatek ma
  // go w `allowed-tools` po prefiksie, więc przeszedłby bez okna — odmowa.
  if (command.includes(NOTES_PATH_PART)) return deny;
  if (c && !c.heredoc) {
    // `modularos` za zmienną środowiska albo przez program pośredni (`env`, `bash -c`, `xargs`…): reguły allow
    // człowieka mogłyby go przepuścić bez okna w innym kształcie niż prosty — odmowa.
    const indirect = /^[A-Za-z_][A-Za-z0-9_]*=/.test(c.first) || WRAPPERS.has(c.first.split("/").pop()!);
    if (indirect && MODULAROS_WORD.test(command)) return deny;
  } else if (MODULAROS_WORD.test(command)) {
    // Polecenie złożone albo heredoc innego programu: odmowa, gdy gdzieś w nim stoi `modularos`.
    return deny;
  }
  // §21 (przegląd wersji 2.11.0): agent albo kod z wiersza z pominięciem `modularos start`: okno człowieka w każdym trybie,
  // w obcej turze odmowa (tekst spoza rozmowy nie może niczego uruchomić).
  if (agentLaunch(command)) {
    const sid = typeof r.session_id === "string" ? r.session_id : "";
    const foreign = (() => { try { return !!sid && (env.foreign ?? ((x: string) => AGENT_TURNS.isForeign(x)))(sid); } catch { return true; } })();
    if (foreign) return { kind: "deny", reason: GUIDE_LAUNCH_DENY_MESSAGE };
    return preTool ? { kind: "ask", reason: "agent-launch" } : none;
  }
  return none;
}

/** Wynik strażnika w dawnym kształcie (`deny` albo null) dla dróg, które znają tylko odmowę: `ask` = null (zwykła droga). */
export async function guideBashVerdict(raw: unknown, env: GuideGuardEnv = {}): Promise<"deny" | null> {
  return (await guideGuardVerdict(raw, env)).kind === "deny" ? "deny" : null;
}

/** Werdykt strażnika w kształcie kontraktu (WP-SUPERAGENT-CC §10.8; typ = P0, logika = P3, odpowiedź hooka = P1):
 *  `none` → hook dostaje `{}` (zwykła droga), `deny` → odmowa z powodem, `ask` → `PreToolUse` z
 *  `permissionDecision: "ask"` (okno zgody Claude Code przed wysłaniem pytania do innej osoby). Strażnik nigdy nie
 *  zwraca `allow`: niczego nie zatwierdza za człowieka. */
export type GuardAskReason = "modularos-ask" | "modularos-change" | "modularos-start" | "agent-launch";
export type GuardVerdict =
  | { kind: "none" }
  | { kind: "deny"; reason: string }
  | { kind: "ask"; reason: GuardAskReason };

/** Zdanie okna Claude Code dla werdyktu `ask` (bez nazw, ścieżek i treści). */
export const GUARD_ASK_TEXT: Readonly<Record<GuardAskReason, string>> = Object.freeze({
  "modularos-ask": "modularOS: sending a question to another person",
  "modularos-change": "modularOS: a change to modularOS",
  "modularos-start": "modularOS: starting an agent in another project",
  "agent-launch": "modularOS: starting an agent or running code outside modularOS",
});

/** Odpowiedź hooka `PreToolUse` dla werdyktu `ask` (budowę w `hook-intake.ts` prowadzi P1; tu ten sam kształt dla testów
 *  i jako wzór). */
export function guidePreToolAskOutput(reason: GuardAskReason = "modularos-ask"): object {
  return { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: GUARD_ASK_TEXT[reason] } };
}

/** Zdarzenia hooka, które strażnik ogląda. */
const GUIDE_EVENTS = new Set(["PermissionRequest", "PreToolUse"]);

/** Narzędzia uruchamiające powłokę, które strażnik ogląda: Bash i Monitor Claude Code (polecenie powłoki w tym samym
 *  środowisku co Bash albo połączenie WebSocket). Monitor w folderze przewodnika dostaje odmowę zawsze. */
export const GUIDE_SHELL_TOOLS: readonly string[] = ["Bash", "Monitor"];

/** Prośba, którą strażnik w ogóle ogląda: PermissionRequest Claude Code albo Codexa albo PreToolUse Claude Code,
 *  o narzędzie z `GUIDE_SHELL_TOOLS`, z bezwzględnym `cwd`. */
export function guideBashCandidate(raw: unknown): boolean {
  if (!isObj(raw)) return false;
  if (typeof raw.hook_event_name !== "string" || !GUIDE_EVENTS.has(raw.hook_event_name)) return false;
  if (typeof raw.tool_name !== "string" || !GUIDE_SHELL_TOOLS.includes(raw.tool_name) || !isObj(raw.tool_input)) return false;
  if (typeof raw.cwd !== "string" || !isAbsolute(raw.cwd)) return false;
  // Bez dysku: tylko katalog z członem folderu przewodnika (Claude Code podaje `cwd` po rozwinięciu dowiązań). Reszta
  // próśb idzie od razu zwykłą drogą, bez czekania na dysk.
  return raw.cwd.split(/[\\/]+/).some((seg) => seg.toLowerCase() === GUIDE_FOLDER.toLowerCase());
}

/** Odpowiedź hooka `PermissionRequest` z odmową strażnika. */
export function guideDenyOutput(reason: string = GUIDE_DENY_MESSAGE): object {
  return { hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "deny", message: reason } } };
}

/** Odpowiedź hooka `PreToolUse` z odmową strażnika (Claude Code: `permissionDecision: "deny"` zatrzymuje wywołanie
 *  w każdym trybie uprawnień, a powód trafia do agenta jako wynik narzędzia). */
export function guidePreToolDenyOutput(reason: string = GUIDE_DENY_MESSAGE): object {
  return { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: reason } };
}
