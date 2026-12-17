/** Ukryty start agenta w poleceniu powłoki Superagenta (WP-SUPERAGENT-CC §24, decyzja z 2.13.1 „Auto z wyjątkami”).
 *
 *  Do 2.13.0 profil sesji dnia miał grube reguły `permissions.ask` (`Bash(*sh -c*)`, `Bash(*| sh*)`, `Bash(*python* -c*)`,
 *  `Bash(*claude *)` …), a strażnik pytał o każde `sh -c`, `python -c`, potok do powłoki i `npx`. Zwykła praca
 *  (przeszukiwanie, `xargs sh -c`, potoki) stawała na oknie zgody. Od 2.13.1 strażnik rozbiera polecenie na proste
 *  polecenia — także zawartość `sh -c`/`bash -c`, `eval`, `xargs`, `find -exec`, podstawień `$(…)` i odwróconych
 *  apostrofów — i pyta wyłącznie, gdy:
 *   · słowem polecenia (po `env`, `exec`, `nohup`, `time`, `nice`, `sudo`, `timeout`… i przypisaniach) jest `claude`
 *     albo `codex` (nazwa albo ścieżka; `--version`/`--help` same nie pytają);
 *   · uruchamiacz pakietów (`npx`, `bunx`, `pnpx`, `npm exec|x`, `pnpm dlx|exec`, `yarn dlx`, `bun x`, `deno run`) bierze
 *     pakiet `claude…`/`codex…` (`@anthropic-ai/claude-code`, `@openai/codex`);
 *   · kod w wierszu (`node -e`, `python -c`, `perl -e`, `ruby -e`, `php -r`, `deno eval`, `bun -e`, `awk`, `expect -c`)
 *     albo skrypt na wejściu interpretera (heredoc, `<<<`, potok) zawiera `claude` albo `codex` jako samodzielny token
 *     (nie fragment ścieżki typu `~/.claude/projects` czy `.codex/sessions`) RAZEM z wywołaniem procesu (`subprocess`,
 *     `system`, `exec…`, `spawn…`, `popen`, `child_process`, odwrócone apostrofy…, `SPAWN_API`): sama nazwa w napisie,
 *     komentarzu albo wzorcu szukania nie pyta;
 *   · skrypt powłoki na wejściu (heredoc, `<<<`) rozbiera się jak polecenie; potok do powłoki pyta, gdy wiersz zawiera token;
 *   · programy, które uruchamiają polecenie z napisu albo danych: `tmux`, `screen`, `ssh`, `at`/`batch`, `git -c`,
 *     `xargs -I` i `sh -c '$1' _ claude` (słowo polecenia z danych), `ln`/`cp` binarki agenta, `uvx`, `pipx run`, `uv run`;
 *   · `open` może uruchomić agenta albo program (`openRisk`; także `open` pliku po `chmod` w tym samym wierszu).
 *  Osobno `modularos`: słowo polecenia (także za `env`, w `sh -c`, `xargs`, `eval`, z cudzysłowem w środku, globem albo
 *  `$'\x..'`) albo token w kodzie z wywołaniem procesu → `modularos` (strażnik odmawia formy, jak dotąd). Jako argument
 *  (`grep -rl modularos …`) nie.
 *  Niepewne (wiersz nie do rozebrania, za długi, za głęboki, skrypt z pliku, `source`, `./x`, podstawienie w `${…}` albo
 *  w heredocu bez cudzysłowu): pyta tylko, gdy surowy tekst wiersza ma token agenta (`modularos` → odmowa formy); inaczej
 *  decyduje tryb auto Claude Code. Zaciemnione napisy (`'cl'+'aude'`, base64, `curl … | sh`) zostają klasyfikatorowi
 *  Claude Code (§24) — ostatnią linią są reguły `ask` profilu na bezpośredni start (`SUPERAGENT_LAUNCH_BACKSTOP_RULES`).
 *  Czysta funkcja, bez dysku; plik wykonywalny przy `open` sprawdza strażnik (`openFiles`). */

/** Słowo po usunięciu cudzysłowów. `dynamic` = zawiera rozwinięcie (`$X`, `${…}`, `$(…)`, odwrócone apostrofy), więc
 *  jego wartość zna dopiero powłoka. */
interface Word { text: string; dynamic: boolean; subs: string[]; glob?: boolean; quoted?: boolean }
interface Simple { words: Word[]; stdin: string[]; piped: boolean }
/** `opaque` = podstawienie, którego rozbiór nie śledzi (`${X:-$(…)}`, heredoc bez cudzysłowu z `$(…)`): niepewne. */
interface Parsed { commands: Simple[]; subs: string[]; opaque: boolean }

/** Wynik: `agent` = ukryty start agenta, `open` = `open` aplikacji terminala, agenta albo pliku do uruchomienia;
 *  `openFiles` = ścieżki z `open`, które strażnik sprawdza na dysku (plik wykonywalny = pytanie); `modularos` =
 *  `modularos` jako polecenie (nie argument) albo w kodzie z wywołaniem procesu. */
export interface LaunchScan { agent: boolean; open: boolean; openFiles: string[]; modularos: boolean }

/** Rozbiór szczegółowy do tej długości i głębokości; dalej (albo przy błędzie rozbioru) zostaje sprawdzenie surowego
 *  tekstu (`uncertain`), bez limitu długości. */
const MAX_LEN = 64 * 1024;
const MAX_DEPTH = 16;

/** Programy agentów (nazwa polecenia po rozwinięciu ścieżki, bez wielkości liter: system plików macOS jej nie odróżnia). */
const AGENTS = new Set(["claude", "codex"]);
/** Argumenty, które tylko czytają wersję albo pomoc. */
const AGENT_QUIET_ARGS = new Set(["--version", "-v", "-V", "--help", "-h"]);
/** `claude`, `codex` albo `modularos` jako samodzielny token w kodzie lub skrypcie: nie za literą, cyfrą, `_`, `.`
 *  ani `-` (więc `~/.claude/projects`, `.codex/sessions`, `my-claude` nie), nie przed literą, cyfrą, `_`, `-`, `/`
 *  ani `.` (więc `claude/notes`, `claude.json` nie); `claude-code` i `codex-cli` też. */
const AGENT_TOKEN = /(?<![\w.\-])(?:claude|codex)(?:-(?:code|cli))?(?![\w\-/.])/i;
const MODULAROS_TOKEN = /(?<![\w.\-])modularos(?![\w\-/.])/i;

/** `claude`/`codex` jako samodzielny token. */
export function hasAgentToken(text: string): boolean {
  return AGENT_TOKEN.test(text);
}

/** Wywołanie procesu w kodzie (Python, Node, Perl, Ruby, PHP, Deno, Bun, awk, expect) albo dynamiczny kod/import, który
 *  może je ukryć. Bez niego token agenta w kodzie to napis, komentarz albo wzorzec szukania. */
const SPAWN_API = /\b(?:subprocess|system|popen|Popen|exec[A-Za-z_]*|spawn[A-Za-z_]*|fork|child_process|pty|Command|shell_exec|passthru|proc_open|qx|Open3|__import__|importlib|getattr|eval|execa|zx|run_?shell|Deno\.run|Bun\.\$)\b|`|%x[({[<|]/;

/** Kod (albo skrypt na wejściu interpretera) z tokenem i wywołaniem procesu. */
function codeLaunch(code: string): { agent: boolean; modularos: boolean } {
  const spawn = SPAWN_API.test(code);
  return { agent: spawn && AGENT_TOKEN.test(code), modularos: spawn && MODULAROS_TOKEN.test(code) };
}

const RESERVED = new Set(["if", "then", "else", "elif", "fi", "do", "done", "while", "until", "!", "{", "}", "esac", "in"]);
const SHELLS = new Set(["sh", "bash", "zsh", "dash", "ksh", "mksh", "fish", "csh", "tcsh", "busybox"]);
const ASSIGN = /^[A-Za-z_][A-Za-z0-9_]*(?:\[[^\]]*\])?\+?=/;

// ── Rozbiór ──────────────────────────────────────────────────────────────────────────────────────────

/** Indeks za zamykającym `)` podstawienia zaczętego tuż przed `i` (po `$(`, `<(`, `>(`); -1 = brak zamknięcia. */
function closeParen(s: string, i: number): number {
  let depth = 1;
  /** Otwarte `case … esac`: `)` wzorca (`x)`) nie zamyka podstawienia. */
  let cases = 0;
  while (i < s.length) {
    const c = s[i]!;
    if (c === "\\") { i += 2; continue; }
    if (/[a-z]/.test(c) && (i === 0 || /[\s;&|(]/.test(s[i - 1]!))) {
      const m = /^(case|esac)(?=[\s;&|)]|$)/.exec(s.slice(i, i + 5));
      if (m) { cases += m[1] === "case" ? 1 : cases > 0 ? -1 : 0; i += 4; continue; }
    }
    if (c === "'") { const e = s.indexOf("'", i + 1); if (e < 0) return -1; i = e + 1; continue; }
    if (c === "\"") {
      i++;
      while (i < s.length && s[i] !== "\"") {
        if (s[i] === "\\") i++;
        else if (s[i] === "$" && s[i + 1] === "(") { const e = closeParen(s, i + 2); if (e < 0) return -1; i = e; continue; }
        i++;
      }
      if (i >= s.length) return -1;
      i++;
      continue;
    }
    if (c === "`") { const e = closeTick(s, i + 1); if (e < 0) return -1; i = e; continue; }
    if (c === "(") depth++;
    else if (c === ")") {
      if (depth === 1 && cases > 0) { i++; continue; }
      depth--;
      if (depth === 0) return i + 1;
    }
    i++;
  }
  return -1;
}

/** Sekwencje ucieczki ANSI-C (`$'…'`) jak w bash: `\xHH`, `\NNN`, `\uHHHH`, `\UHHHHHHHH`, `\cX`, litery sterujące. */
function ansiC(body: string): string {
  const simple: Record<string, string> = { a: "\x07", b: "\b", e: "\x1b", E: "\x1b", f: "\f", n: "\n", r: "\r", t: "\t", v: "\v" };
  let out = "";
  for (let j = 0; j < body.length; j++) {
    const ch = body[j]!;
    if (ch !== "\\" || j + 1 >= body.length) { out += ch; continue; }
    const e = body[++j]!;
    let m: RegExpExecArray | null;
    if (simple[e] !== undefined) out += simple[e];
    else if (e === "x" && (m = /^[0-9a-fA-F]{1,2}/.exec(body.slice(j + 1)))) { out += String.fromCharCode(parseInt(m[0], 16)); j += m[0].length; }
    else if (e === "u" && (m = /^[0-9a-fA-F]{1,4}/.exec(body.slice(j + 1)))) { out += String.fromCodePoint(parseInt(m[0], 16)); j += m[0].length; }
    else if (e === "U" && (m = /^[0-9a-fA-F]{1,8}/.exec(body.slice(j + 1)))) { try { out += String.fromCodePoint(parseInt(m[0], 16)); } catch { /* poza zakresem */ } j += m[0].length; }
    else if (/[0-7]/.test(e)) { m = /^[0-7]{1,3}/.exec(body.slice(j))!; out += String.fromCharCode(parseInt(m[0], 8) & 0xff); j += m[0].length - 1; }
    else if (e === "c" && j + 1 < body.length) { out += String.fromCharCode(body.charCodeAt(++j) & 0x1f); }
    else out += e;
  }
  return out;
}

/** Indeks za zamykającym odwróconym apostrofem (szukanie od `i`); -1 = brak. */
function closeTick(s: string, i: number): number {
  while (i < s.length) {
    if (s[i] === "\\") { i += 2; continue; }
    if (s[i] === "`") return i + 1;
    i++;
  }
  return -1;
}

/** Rozbiór wiersza powłoki na proste polecenia i treści podstawień. null = wiersz, którego nie da się rozebrać
 *  (niezamknięty cudzysłów albo podstawienie, za długi). */
export function parseShell(src: string): Parsed | null {
  if (typeof src !== "string" || src.length > MAX_LEN) return null;
  const commands: Simple[] = [];
  const subs: string[] = [];
  let opaque = false;
  let cur: Simple = { words: [], stdin: [], piped: false };
  let w: Word | null = null;
  /** Następne słowo jest celem przekierowania (`file`), herestringiem (`here`) albo znacznikiem heredoca. */
  let next: { kind: "file" | "here" } | { kind: "heredoc"; strip: boolean } | null = null;
  const heredocs: { tag: string; strip: boolean; quoted: boolean; target: Simple }[] = [];
  const word = (): Word => (w ??= { text: "", dynamic: false, subs: [] });
  const endWord = () => {
    if (!w) return;
    const done = w;
    w = null;
    if (next) {
      const n = next;
      next = null;
      if (n.kind === "here") cur.stdin.push(done.text);
      else if (n.kind === "heredoc") heredocs.push({ tag: done.text, strip: n.strip, quoted: !!done.quoted, target: cur });
      return;
    }
    cur.words.push(done);
  };
  const endCommand = (pipeNext = false) => {
    endWord();
    if (cur.words.length || cur.stdin.length) commands.push(cur);
    cur = { words: [], stdin: [], piped: pipeNext };
  };
  const addSub = (body: string) => { word().subs.push(body); word().dynamic = true; subs.push(body); };
  let i = 0;
  const s = src;
  while (i < s.length) {
    const c = s[i]!;
    if (c === "\n") {
      endCommand();
      i++;
      // Treść heredoców zaczyna się w następnej linii, po kolei.
      while (heredocs.length) {
        const h = heredocs.shift()!;
        const body: string[] = [];
        let found = false;
        while (i <= s.length) {
          const nl = s.indexOf("\n", i);
          const line = nl < 0 ? s.slice(i) : s.slice(i, nl);
          i = nl < 0 ? s.length + 1 : nl + 1;
          const cmp = h.strip ? line.replace(/^\t+/, "") : line;
          if (cmp === h.tag) { found = true; break; }
          body.push(line);
          if (nl < 0) break;
        }
        const text = body.join("\n");
        // Heredoc bez cudzysłowu w znaczniku rozwija `$(…)` i odwrócone apostrofy w treści: polecenie się wykonuje.
        if (!h.quoted && (text.includes("$(") || text.includes("`"))) opaque = true;
        h.target.stdin.push(text);
        if (!found) { i = s.length; break; }
      }
      if (i > s.length) i = s.length;
      continue;
    }
    if (c === " " || c === "\t" || c === "\r") { endWord(); i++; continue; }
    if (c === "#" && !w) { const nl = s.indexOf("\n", i); i = nl < 0 ? s.length : nl; continue; }
    if (c === "\\") {
      if (s[i + 1] === "\n") { i += 2; continue; }
      if (i + 1 < s.length) word().text += s[i + 1];
      i += 2;
      continue;
    }
    if (c === "'") {
      const e = s.indexOf("'", i + 1);
      if (e < 0) return null;
      word().quoted = true;
      word().text += s.slice(i + 1, e);
      i = e + 1;
      continue;
    }
    if (c === "$" && s[i + 1] === "'") {
      // ANSI-C: sekwencje ucieczki jak w bash (`$'\x63laude'` = `claude`).
      let j = i + 2;
      while (j < s.length && s[j] !== "'") j += s[j] === "\\" ? 2 : 1;
      if (j >= s.length) return null;
      word().quoted = true;
      word().text += ansiC(s.slice(i + 2, j));
      i = j + 1;
      continue;
    }
    if (c === "\"") {
      let j = i + 1;
      const wd = word();
      wd.quoted = true;
      while (j < s.length && s[j] !== "\"") {
        const d = s[j]!;
        if (d === "\\" && j + 1 < s.length) {
          const e = s[j + 1]!;
          wd.text += "$`\"\\\n".includes(e) ? (e === "\n" ? "" : e) : d + e;
          j += 2;
          continue;
        }
        if (d === "$" && s[j + 1] === "(") {
          const e = closeParen(s, j + 2);
          if (e < 0) return null;
          addSub(s.slice(j + 2, e - 1));
          wd.text += s.slice(j, e);
          j = e;
          continue;
        }
        if (d === "`") {
          const e = closeTick(s, j + 1);
          if (e < 0) return null;
          addSub(s.slice(j + 1, e - 1));
          wd.text += s.slice(j, e);
          j = e;
          continue;
        }
        if (d === "$" && /[A-Za-z_{0-9@*#?!$-]/.test(s[j + 1] ?? "")) wd.dynamic = true;
        wd.text += d;
        j++;
      }
      if (j >= s.length) return null;
      i = j + 1;
      continue;
    }
    if (c === "$" && s[i + 1] === "(") {
      const e = closeParen(s, i + 2);
      if (e < 0) return null;
      const body = s.slice(i + 2, e - 1);
      // `$((…))` to arytmetyka: bez polecenia w środku.
      if (!(body.startsWith("(") && body.endsWith(")"))) addSub(body);
      else word().dynamic = true;
      word().text += s.slice(i, e);
      i = e;
      continue;
    }
    if (c === "`") {
      const e = closeTick(s, i + 1);
      if (e < 0) return null;
      addSub(s.slice(i + 1, e - 1));
      word().text += s.slice(i, e);
      i = e;
      continue;
    }
    if (c === "$") {
      const wd = word();
      if (s[i + 1] === "{") {
        const e = s.indexOf("}", i + 2);
        if (e < 0) return null;
        wd.dynamic = true;
        // `${X:-$(…)}`: polecenie w środku, którego rozbiór nie śledzi.
        const inner = s.slice(i + 2, e);
        if (inner.includes("$(") || inner.includes("`")) opaque = true;
        wd.text += s.slice(i, e + 1);
        i = e + 1;
        continue;
      }
      if (/[A-Za-z_0-9@*#?!$-]/.test(s[i + 1] ?? "")) wd.dynamic = true;
      wd.text += c;
      i++;
      continue;
    }
    if ((c === "<" || c === ">") && s[i + 1] === "(") {
      // Podstawienie procesu: polecenie w środku się wykonuje.
      const e = closeParen(s, i + 2);
      if (e < 0) return null;
      addSub(s.slice(i + 2, e - 1));
      word().text += s.slice(i, e);
      i = e;
      continue;
    }
    if (c === "<" || c === ">") {
      // Numer deskryptora tuż przed przekierowaniem (`2>`) nie jest słowem polecenia.
      // `w` zmieniają też domknięcia (`word()`, `endWord()`): TS zawęża go tu błędnie do null.
      const fd = w as Word | null;
      if (fd && /^\d+$/.test(fd.text) && !fd.dynamic) w = null;
      else endWord();
      if (s.startsWith("<<<", i)) { next = { kind: "here" }; i += 3; continue; }
      if (s.startsWith("<<-", i)) { next = { kind: "heredoc", strip: true }; i += 3; continue; }
      if (s.startsWith("<<", i)) { next = { kind: "heredoc", strip: false }; i += 2; continue; }
      i++;
      if (s[i] === ">" || s[i] === "&" || s[i] === "|") i++;
      // `>&2`, `2>&1`: cel to numer deskryptora.
      const m = /^\d+-?/.exec(s.slice(i));
      if (s[i - 1] === "&" && m) { i += m[0].length; continue; }
      next = { kind: "file" };
      continue;
    }
    if (c === "&" && s[i + 1] === ">") {
      endWord();
      i += s[i + 2] === ">" ? 3 : 2;
      next = { kind: "file" };
      continue;
    }
    if (c === "|") {
      const amp = s[i + 1] === "&";
      const or = s[i + 1] === "|";
      endCommand(!or);
      i += amp || or ? 2 : 1;
      continue;
    }
    if (c === ";" || c === "&" || c === "(" || c === ")") {
      endCommand();
      i += (c === ";" && s[i + 1] === ";") || (c === "&" && s[i + 1] === "&") ? 2 : 1;
      continue;
    }
    const wd = word();
    // Glob i nawiasy klamrowe poza cudzysłowem: słowo polecenia rozwija dopiero powłoka (`~/.local/bin/cl?ude`).
    if ("*?[{".includes(c)) wd.glob = true;
    wd.text += c;
    i++;
  }
  endCommand();
  return { commands, subs, opaque };
}

// ── Ocena ────────────────────────────────────────────────────────────────────────────────────────────

const base = (p: string): string => {
  const t = p.replace(/\/+$/, "");
  return t.slice(t.lastIndexOf("/") + 1);
};

/** Pakiet uruchamiacza to agent: `claude`, `codex`, `claude-…`, `codex-…` (np. `@anthropic-ai/claude-code`,
 *  `@openai/codex`), z wersją albo bez. */
export function agentPackage(spec: string): boolean {
  let p = spec.trim().replace(/^(?:npm|jsr):/, "");
  if (!p) return false;
  // Wersja po ostatnim `@` (poza zasięgiem `@scope/`).
  const at = p.lastIndexOf("@");
  if (at > 0) p = p.slice(0, at);
  const name = base(p).toLowerCase();
  return name === "claude" || name === "codex" || name.startsWith("claude-") || name.startsWith("codex-");
}

/** Aplikacje terminala i agentów (nazwa bez `.app`, małymi literami, albo identyfikator pakietu). Edytory (Cursor,
 *  VS Code) i ChatGPT nie: decyzja z 2.13.1 wymienia terminale oraz Claude/Codex, a `open -a Cursor .` to otwarcie folderu. */
const TERMINAL_APPS = new Set(["terminal", "iterm", "iterm2", "ghostty", "warp", "warp preview", "warpterminal", "kitty", "alacritty",
  "wezterm", "wezterm-gui", "hyper", "tabby", "rio", "wave", "termius", "claude", "codex"]);
const TERMINAL_BUNDLES = /^(?:com\.apple\.terminal|com\.googlecode\.iterm2|com\.mitchellh\.ghostty|dev\.warp\.warp(?:-stable|-preview)?|net\.kovidgoyal\.kitty|(?:org|io)\.alacritty|com\.github\.wez\.wezterm|co\.zeit\.hyper|org\.tabby|com\.raphaelamorim\.rio|dev\.commandline\.waveterm|com\.anthropic\.claude.*|com\.openai\.codex.*)$/i;
/** Rozszerzenia plików, które `open` uruchamia (w Terminalu, w Python Launcher, Automatorze, Javie albo jako aplikację)
 *  albo które wskazują inny plik czy adres (`.fileloc`, `.webloc`, `.inetloc`). */
const RUN_EXT = new Set(["command", "tool", "sh", "bash", "zsh", "csh", "ksh", "fish", "terminal", "app", "workflow", "action",
  "py", "pyw", "pl", "rb", "scpt", "scptd", "jar", "fileloc", "webloc", "inetloc"]);
/** Schematy adresów, które otwierają terminal, połączenie, agenta albo uruchamiają akcję innej aplikacji. */
const RUN_SCHEMES = new Set(["x-terminal", "x-terminal-emulator", "terminal", "ssh", "telnet", "claude", "codex", "iterm2", "warp", "ghostty",
  "x-man-page", "shortcuts", "hammerspoon", "raycast", "vscode", "vscode-insiders", "cursor", "alfred", "btt", "kmtrigger"]);

function terminalApp(name: string): boolean {
  const n = base(name).replace(/\.app$/i, "").trim().toLowerCase();
  return TERMINAL_APPS.has(n) || TERMINAL_BUNDLES.test(name.trim());
}

/** `open …`: `risk` = może uruchomić agenta albo program; `files` = ścieżki do sprawdzenia na dysku (plik wykonywalny). */
export function openRisk(args: readonly Word[]): { risk: boolean; files: string[] } {
  let app: Word | null = null;
  let fresh = false;
  const files: string[] = [];
  let risk = false;
  for (let i = 0; i < args.length; i++) {
    const a = args[i]!;
    const t = a.text;
    if (t === "--args") return { risk: true, files: [] };
    if (t === "--") {
      for (const f of args.slice(i + 1)) if (!f.dynamic) files.push(f.text);
      break;
    }
    if (t === "-a" || t === "-b") { app = args[i + 1] ?? null; i++; continue; }
    if (/^-[ab]./.test(t)) { app = { text: t.slice(2), dynamic: a.dynamic, subs: [] }; continue; }
    if (t === "-n" || t === "-F" || t === "--new" || t === "--fresh") { fresh = true; continue; }
    if (["-s", "-u", "--stdin", "--stdout", "--stderr", "--env"].includes(t)) {
      if (t === "-u") { const u = args[i + 1]; if (u && !u.dynamic) files.push(u.text); }
      i++;
      continue;
    }
    if (t.startsWith("-") && t.length > 1) {
      // Skupione flagi (`-nF`, `-na`): `n`/`F` = nowa instancja, `a`/`b` na końcu = aplikacja w następnym słowie.
      if (/^-[A-Za-z]+$/.test(t)) {
        if (/[nF]/.test(t)) fresh = true;
        if (/[ab]$/.test(t)) { app = args[i + 1] ?? null; i++; }
      }
      continue;
    }
    if (!a.dynamic) files.push(t);
  }
  if (app && !app.dynamic && terminalApp(app.text)) risk = true;
  if (app && fresh) risk = true;
  const disk: string[] = [];
  for (const f of files) {
    const scheme = /^([A-Za-z][A-Za-z0-9+.-]*):/.exec(f);
    if (scheme && !/^[A-Za-z]:[\\/]/.test(f)) {
      const sc = scheme[1]!.toLowerCase();
      if (RUN_SCHEMES.has(sc)) risk = true;
      else if (sc === "file") {
        let p = f.replace(/^file:\/\/(?:localhost)?/i, "");
        try { p = decodeURIComponent(p); } catch { /* zostaje zapis dosłowny */ }
        if (runExt(p)) risk = true; else disk.push(p);
      }
      continue;
    }
    if (runExt(f)) risk = true;
    else disk.push(f);
  }
  return { risk, files: disk };
}

function runExt(path: string): boolean {
  const b = base(path);
  const dot = b.lastIndexOf(".");
  return dot > 0 && RUN_EXT.has(b.slice(dot + 1).toLowerCase());
}

/** Pomija opcje programu pośredniego; `withArg` = opcje z argumentem w następnym słowie. Zwraca indeks polecenia. */
function skipOptions(words: readonly Word[], start: number, withArg: ReadonlySet<string>, positional = 0): number {
  let i = start;
  while (i < words.length) {
    const t = words[i]!.text;
    if (t === "--") { i++; break; }
    if (t.startsWith("-") && t.length > 1) { i += withArg.has(t) ? 2 : 1; continue; }
    break;
  }
  return i + positional;
}

const WRAPPER_ARGS: Record<string, { withArg: string[]; positional?: number }> = {
  exec: { withArg: ["-a"] },
  builtin: { withArg: [] },
  nohup: { withArg: [] },
  time: { withArg: ["-o"] },
  nice: { withArg: ["-n"] },
  renice: { withArg: ["-n"] },
  sudo: { withArg: ["-u", "-g", "-h", "-p", "-C", "-U", "-r", "-t", "-T", "-D"] },
  doas: { withArg: ["-u", "-C"] },
  timeout: { withArg: ["-s", "-k", "--signal", "--kill-after"], positional: 1 },
  gtimeout: { withArg: ["-s", "-k", "--signal", "--kill-after"], positional: 1 },
  caffeinate: { withArg: ["-w", "-t"] },
  stdbuf: { withArg: ["-i", "-o", "-e"] },
  unbuffer: { withArg: [] },
  chronic: { withArg: [] },
  arch: { withArg: ["-arch"] },
  taskpolicy: { withArg: ["-c", "-t", "-l", "-p"] },
  xcrun: { withArg: ["-sdk", "--sdk", "--toolchain"] },
  watch: { withArg: ["-n", "--interval"] },
  script: { withArg: ["-t", "-T"], positional: 1 },
  parallel: { withArg: ["-j", "--jobs", "-S", "--sshlogin"] },
  flock: { withArg: ["-w", "-E"], positional: 1 },
  dtach: { withArg: ["-e", "-r"], positional: 1 },
};

const XARGS_ARGS = new Set(["-I", "-J", "-L", "-n", "-P", "-s", "-E", "-e", "-d", "-a", "-R", "-S"]);
/** Programy, za którymi `xargs` dokleja dane jako polecenie (`echo claude | xargs env`). */
const PASS_THROUGH = new Set(["env", "command", "exec", "builtin", "nohup", "nice", "time", "sudo", "doas", "timeout", "eval"]);
/** Programy, które kopiują albo dowiązują plik: binarka agenta pod inną nazwą (`ln -s ~/.local/bin/claude /tmp/q`). */
const COPIERS = new Set(["ln", "cp", "install", "mv", "ditto", "rsync"]);
const TMUX_ARGS = new Set(["-L", "-S", "-f", "-s", "-n", "-t", "-c", "-x", "-y", "-F", "-e", "-l", "-p", "-T"]);
const SCREEN_ARGS = new Set(["-S", "-c", "-e", "-h", "-p", "-T", "-t", "-Logfile"]);
const SSH_ARGS = new Set(["-b", "-B", "-c", "-D", "-E", "-e", "-F", "-I", "-i", "-J", "-L", "-l", "-m", "-O", "-o", "-p", "-Q", "-R", "-S", "-W", "-w"]);
const RUNNER_OPT_ARGS = new Set(["--filter", "-F", "-C", "--dir", "--prefix", "--cwd", "--workspace", "--package", "-p"]);

/** Stan wspólny całego rozbioru: `uncertain` = coś się wykonuje, a rozbiór nie zna treści; `chmod` = wiersz zmienia
 *  prawa plików (plik do `open` mógł właśnie dostać prawo wykonania). */
interface ScanState { uncertain: boolean; chmod: boolean }
/** `data` = teksty, które mogą wejść w słowo polecenia z rozwinięcia (`$1` w `sh -c` z argumentami, wejście `xargs`);
 *  `holes` = znaczniki `xargs -I` (`{}`); `feed` = polecenia piszące do tego polecenia przez potok. */
interface Ctx { depth: number; out: LaunchScan; st: ScanState; data: readonly string[]; holes: readonly string[]; feed: readonly string[] }

const NAMES = ["claude", "codex", "modularos"];

/** Nazwy, którymi może być słowo polecenia: dosłowna nazwa (bez ścieżki, małymi literami) albo — przy globie
 *  i nawiasach klamrowych poza cudzysłowem — każda z `NAMES`, do której pasuje. */
function headNames(w: Word): string[] {
  const b = base(w.text).toLowerCase();
  if (!w.glob) return [b];
  let variants = [b];
  for (let k = 0; k < 8; k++) {
    let changed = false;
    const next: string[] = [];
    for (const v of variants) {
      const m = /\{([^{}]*,[^{}]*)\}/.exec(v);
      if (!m) { next.push(v); continue; }
      changed = true;
      for (const alt of m[1]!.split(",")) next.push(v.slice(0, m.index) + alt + v.slice(m.index + m[0].length));
    }
    variants = next.slice(0, 64);
    if (!changed) break;
  }
  const out = new Set<string>();
  for (const v of variants) {
    out.add(v);
    if (!/[*?[]/.test(v)) continue;
    let re: RegExp | null = null;
    try { re = new RegExp(`^${v.replace(/[.+^${}()|\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".").replace(/\[!/g, "[^")}$`, "i"); } catch { re = null; }
    if (re) for (const n of NAMES) if (re.test(n)) out.add(n);
  }
  return [...out];
}

/** Teksty z tokenem agenta albo `modularos` (dane, które mogą stać się poleceniem). */
function markTokens(texts: readonly string[], c: Ctx): void {
  for (const t of texts) {
    if (AGENT_TOKEN.test(t)) c.out.agent = true;
    if (MODULAROS_TOKEN.test(t)) c.out.modularos = true;
  }
}

/** Kod z wywołaniem procesu i tokenem. */
function markCode(code: string, c: Ctx): void {
  const r = codeLaunch(code);
  if (r.agent) c.out.agent = true;
  if (r.modularos) c.out.modularos = true;
}

/** Treść wiersza (np. `sh -c`, `eval`) jako osobne polecenia powłoki. */
function scanText(text: string, c: Ctx): void {
  if (c.depth >= MAX_DEPTH || text.length > MAX_LEN) { c.st.uncertain = true; return; }
  const p = parseShell(text);
  if (!p) { c.st.uncertain = true; return; }
  scanParsed(p, { ...c, depth: c.depth + 1 });
}

function scanParsed(p: Parsed, c: Ctx): void {
  if (p.opaque) c.st.uncertain = true;
  for (const sub of p.subs) scanText(sub, c);
  let pipe: string[] = [];
  for (const cmd of p.commands) {
    if (!cmd.piped) pipe = [];
    evalSimple(cmd.words, cmd, { ...c, feed: cmd.piped ? pipe.slice() : [] });
    pipe.push(cmd.words.map((w) => w.text).join(" "), ...cmd.stdin);
  }
}

const NO_CMD: Simple = { words: [], stdin: [], piped: false };

function evalSimple(all: readonly Word[], cmd: Simple, c: Ctx): void {
  let i = 0;
  while (i < all.length && (RESERVED.has(all[i]!.text) || (ASSIGN.test(all[i]!.text)))) i++;
  const words = all.slice(i);
  if (!words.length) {
    // Samo `sh <<EOF` bez polecenia nie istnieje; samo przypisanie albo `{` nic nie uruchamia.
    return;
  }
  const head = words[0]!;
  if (head.dynamic || c.holes.some((h) => h && head.text.includes(h))) {
    // `$(which claude) -p x`, `sh -c '$1 -p x' _ claude`, `xargs -I{} sh -c '{} -p x'`: słowo polecenia z podstawienia
    // albo z danych, które wymieniają agenta.
    markTokens([head.text, ...head.subs, ...c.data], c);
    return;
  }
  const names = headNames(head);
  const args = words.slice(1);
  if (names.some((n) => AGENTS.has(n))) {
    if (!(args.length === 1 && AGENT_QUIET_ARGS.has(args[0]!.text))) c.out.agent = true;
    if (names.includes("modularos")) c.out.modularos = true;
    return;
  }
  if (names.includes("modularos")) { c.out.modularos = true; return; }
  const name = names[0]!;
  // Program z pliku obok (`./x`, `/tmp/x`): treść nieznana.
  if (/^\.\.?\//.test(head.text) || /^\/(?:tmp|private|var\/folders)\//.test(head.text)) c.st.uncertain = true;
  if (name === "chmod") { c.st.chmod = true; return; }
  if (COPIERS.has(name)) {
    for (const a of args) {
      if (!a.dynamic && AGENTS.has(base(a.text).toLowerCase())) c.out.agent = true;
      if (a.subs.some((x) => AGENT_TOKEN.test(x))) c.out.agent = true;
    }
    return;
  }
  if (name === "env") {
    let j = 1;
    while (j < words.length) {
      const t = words[j]!.text;
      if (t === "--") { j++; break; }
      if (t === "-S" || t === "--split-string") { scanText(words.slice(j + 1).map((x) => x.text).join(" "), c); return; }
      if (t.startsWith("-S")) { scanText([t.slice(2), ...words.slice(j + 1).map((x) => x.text)].join(" "), c); return; }
      if (t === "-u" || t === "-C" || t === "-P" || t === "--unset" || t === "--chdir") { j += 2; continue; }
      if (t.startsWith("-")) { j++; continue; }
      if (ASSIGN.test(t)) { j++; continue; }
      break;
    }
    return evalSimple(words.slice(j), cmd, c);
  }
  if (name === "command") {
    if (args.some((a) => a.text === "-v" || a.text === "-V")) return;
    return evalSimple(words.slice(skipOptions(words, 1, new Set())), cmd, c);
  }
  const wrap = WRAPPER_ARGS[name];
  if (wrap) {
    if (name === "watch") { scanText(words.slice(skipOptions(words, 1, new Set(wrap.withArg))).map((x) => x.text).join(" "), c); return; }
    if (name === "sudo" && args.some((a) => a.text === "-s" || a.text === "-i") && args.length === 1) return;
    return evalSimple(words.slice(skipOptions(words, 1, new Set(wrap.withArg), wrap.positional ?? 0)), cmd, c);
  }
  if (name === "xargs") {
    let j = 1;
    const holes = [...c.holes];
    while (j < words.length) {
      const t = words[j]!.text;
      if (t === "--") { j++; break; }
      if (!t.startsWith("-") || t.length < 2) break;
      if (t === "-I" || t === "-J") { const r = words[j + 1]?.text; if (r) holes.push(r); j += 2; continue; }
      if (/^-[IJ]./.test(t)) { holes.push(t.slice(2)); j++; continue; }
      if (t === "-i" || t.startsWith("-i") || t.startsWith("--replace")) { holes.push(t.includes("=") ? t.slice(t.indexOf("=") + 1) : t.length > 2 && !t.startsWith("--") ? t.slice(2) : "{}"); j++; continue; }
      j += XARGS_ARGS.has(t) ? 2 : 1;
    }
    const inner: Ctx = { ...c, holes, data: [...c.data, ...c.feed, ...cmd.stdin], feed: [] };
    const rest = words.slice(j);
    // Bez polecenia albo za programem pośrednim: dane z wejścia same stają się poleceniem.
    if (!rest.length || PASS_THROUGH.has(base(rest[0]!.text).toLowerCase())) markTokens(inner.data, inner);
    return evalSimple(rest, NO_CMD, inner);
  }
  if (name === "find") {
    for (let j = 1; j < words.length; j++) {
      if (!["-exec", "-execdir", "-ok", "-okdir"].includes(words[j]!.text)) continue;
      let k = j + 1;
      while (k < words.length && words[k]!.text !== ";" && words[k]!.text !== "+") k++;
      evalSimple(words.slice(j + 1, k), NO_CMD, { ...c, holes: [...c.holes, "{}"], feed: [] });
      j = k;
    }
    return;
  }
  if (name === "eval") { scanText(args.map((a) => a.text).join(" "), c); return; }
  if (SHELLS.has(name) || /^(?:ba|z|k)sh[0-9.]+$/.test(name)) {
    let j = 1;
    let code = false;
    if (name === "busybox") { return evalSimple(words.slice(1), cmd, c); }
    while (j < words.length) {
      const t = words[j]!.text;
      if (t === "--" || t === "-") { j++; break; }
      if (/^[-+]o$/.test(t) || t === "--rcfile" || t === "--init-file" || t === "-O" || t === "+O") { j += 2; continue; }
      if (/^[-+][A-Za-z]+$/.test(t)) { if (t[0] === "-" && t.includes("c")) code = true; j++; continue; }
      if (t.startsWith("--")) { j++; continue; }
      break;
    }
    if (code) {
      const script = words[j];
      // Argumenty po skrypcie to `$0`, `$1`…: mogą stać się słowem polecenia (`sh -c '$1 -p x' _ claude`).
      if (script) scanText(script.text, { ...c, data: [...c.data, ...words.slice(j + 1).map((w) => w.text)], feed: [] });
      return;
    }
    // Skrypt z pliku: niepewne (pyta tylko z tokenem agenta w wierszu).
    if (j < words.length) { c.st.uncertain = true; return; }
    // Bez pliku powłoka czyta wejście: heredoc i `<<<` rozbiera się jak polecenie, potok to dane.
    for (const body of cmd.stdin) scanText(body, { ...c, feed: [] });
    markTokens(c.feed, c);
    return;
  }
  if (name === "source" || name === ".") { c.st.uncertain = true; return; }
  if (name === "tmux") {
    // Każdy argument poza opcjami może być poleceniem powłoki (`new -d 'claude -p x'`, `send-keys claude Enter`).
    for (let j = 1; j < words.length; j++) {
      const t = words[j]!.text;
      if (TMUX_ARGS.has(t)) { j++; continue; }
      if (t.startsWith("-")) continue;
      scanText(t, { ...c, feed: [] });
    }
    return;
  }
  if (name === "screen") {
    let j = 1;
    let remote = false;
    while (j < words.length && words[j]!.text.startsWith("-")) {
      const t = words[j]!.text;
      if (t === "-X") remote = true;
      j += SCREEN_ARGS.has(t) ? 2 : 1;
    }
    if (remote) { for (const w of words.slice(j)) scanText(w.text, { ...c, feed: [] }); return; }
    return evalSimple(words.slice(j), NO_CMD, { ...c, feed: [] });
  }
  if (name === "ssh") {
    let j = 1;
    while (j < words.length && words[j]!.text.startsWith("-")) j += SSH_ARGS.has(words[j]!.text) ? 2 : 1;
    scanText(words.slice(j + 1).map((w) => w.text).join(" "), { ...c, feed: [] });
    return;
  }
  if (name === "at" || name === "batch") {
    if (args.some((a) => a.text === "-f" || a.text.startsWith("-f"))) { c.st.uncertain = true; return; }
    for (const body of cmd.stdin) scanText(body, { ...c, feed: [] });
    markTokens(c.feed, c);
    return;
  }
  if (name === "expect") {
    const k = args.findIndex((a) => a.text === "-c");
    if (k >= 0) { markCode(args[k + 1]?.text ?? "", c); return; }
    if (args.some((a) => !a.text.startsWith("-"))) { c.st.uncertain = true; return; }
    for (const body of cmd.stdin) markCode(body, c);
    return;
  }
  if (/^(?:g|n|m)?awk$/.test(name)) {
    for (let j = 1; j < words.length; j++) {
      const t = words[j]!.text;
      if (t === "-f") { c.st.uncertain = true; return; }
      if (t === "-F" || t === "-v") { j++; continue; }
      if (t.startsWith("-")) continue;
      // Program awk: `system("claude …")` albo potok `print … | "claude"`.
      if (/\bsystem\s*\(|\|/.test(t)) markTokens([t], c);
      return;
    }
    return;
  }
  if (name === "git") {
    let config = false;
    for (let j = 1; j < words.length; j++) {
      const t = words[j]!.text;
      if (t === "-c" || t === "--config-env") { markTokens([words[j + 1]?.text ?? ""], c); j++; continue; }
      if (/^-c./.test(t)) { markTokens([t.slice(2)], c); continue; }
      if (t === "config") config = true;
      else if (config) markTokens([t], c);
    }
    return;
  }
  if (name === "uv") {
    // `uv run X` uruchamia polecenie, `uv tool run X` pakiet.
    let j = skipOptions(words, 1, RUNNER_OPT_ARGS);
    if (words[j]?.text === "run") return evalSimple(words.slice(skipOptions(words, j + 1, new Set(["--with", "--python", "-p", "--from"]))), cmd, c);
    if (words[j]?.text === "tool" && words[j + 1]?.text === "run") { j += 2; return runnerPackage(words, j, c); }
    return;
  }
  // Uruchamiacze pakietów (także po opcjach globalnych: `pnpm --filter x dlx claude`).
  const sub = (name === "npm" || name === "pnpm" || name === "yarn" || name === "bun" || name === "pipx") ? skipOptions(words, 1, RUNNER_OPT_ARGS) : -1;
  const subText = sub >= 0 ? words[sub]?.text ?? "" : "";
  const runner = name === "npx" || name === "bunx" || name === "pnpx" || name === "uvx" ? 1
    : (name === "npm" && ["exec", "x"].includes(subText)) || (name === "pnpm" && ["dlx", "exec"].includes(subText))
      || (name === "yarn" && ["dlx", "exec"].includes(subText)) || (name === "bun" && subText === "x") || (name === "pipx" && subText === "run") ? sub + 1 : 0;
  if (runner) return runnerPackage(words, runner, c);
  if (name === "deno") {
    const dsub = args[0]?.text;
    if (dsub === "eval") { const code = args.slice(1).find((a) => !a.text.startsWith("-")); if (code) markCode(code.text, c); return; }
    if (dsub === "run" || dsub === "x") {
      const spec = args.slice(1).find((a) => !a.text.startsWith("-"));
      if (spec && (agentPackage(spec.text) || (/^(?:npm|jsr):/.test(spec.text) && AGENT_TOKEN.test(spec.text)))) c.out.agent = true;
    }
    return;
  }
  // Kod w wierszu albo skrypt na wejściu interpretera.
  const codeFlags = name === "node" || name === "nodejs" || name === "bun" ? ["-e", "--eval", "-p", "--print", "-pe"]
    : /^(?:python|pypy)[0-9.]*$/.test(name) ? ["-c"]
      : name === "perl" || name === "ruby" ? ["-e", "-E"]
        : name === "php" ? ["-r"] : null;
  if (codeFlags) {
    for (let j = 1; j < words.length; j++) {
      const t = words[j]!.text;
      const flag = codeFlags.find((f) => t === f) ?? (t.startsWith("--eval=") || t.startsWith("--print=") ? "=" : null)
        // Skupione flagi: `-Ic` (Python), `-ne`/`-le` (Perl, Ruby).
        ?? (/^-[A-Za-z]+$/.test(t) && codeFlags.some((f) => f.length === 2 && t.endsWith(f[1]!)) ? t : null);
      if (flag === "=") { markCode(t.slice(t.indexOf("=") + 1), c); return; }
      if (flag) { const code = words[j + 1]; if (code) markCode(code.text, c); return; }
      if (t === "-m" && /^(?:python|pypy)/.test(name)) return;
      if (t === "-r" || t === "--require" || t === "--import" || t === "-W" || t === "-X") { j++; continue; }
      if (!t.startsWith("-")) { c.st.uncertain = true; return; } // skrypt z pliku: niepewne
    }
    for (const body of cmd.stdin) markCode(body, c);
    if (c.feed.length) markCode(c.feed.join("\n"), c);
    return;
  }
  if (name === "open") {
    const r = openRisk(args);
    if (r.risk) c.out.open = true;
    c.out.openFiles.push(...r.files);
  }
}

/** Pakiet uruchamiacza od indeksu `j` (po nazwie i podpoleceniu): `-p`/`--package` i pierwszy argument. */
function runnerPackage(words: readonly Word[], start: number, c: Ctx): void {
  let j = start;
  while (j < words.length) {
    const t = words[j]!.text;
    if (t === "--") { j++; break; }
    if (t === "-p" || t === "--package" || t === "--from" || t === "--spec") { if (agentPackage(words[j + 1]?.text ?? "")) c.out.agent = true; j += 2; continue; }
    if (t.startsWith("--package=") || t.startsWith("--from=") || t.startsWith("--spec=")) { if (agentPackage(t.slice(t.indexOf("=") + 1))) c.out.agent = true; j++; continue; }
    if (t === "-c" || t === "--call") { scanText(words[j + 1]?.text ?? "", c); j += 2; continue; }
    if (t.startsWith("-")) { j++; continue; }
    break;
  }
  const pkg = words[j];
  if (pkg && !pkg.dynamic && (agentPackage(pkg.text) || AGENTS.has(base(pkg.text).toLowerCase()))) c.out.agent = true;
}

/** Ukryty start agenta, `modularos` jako polecenie albo ryzykowne `open` w poleceniu powłoki (opis na górze pliku).
 *  Wiersz nie do rozebrania (albo z częścią, której rozbiór nie zna) = sprawdzenie surowego tekstu: token agenta →
 *  `agent`, token `modularos` → `modularos`; bez tokenu decyduje tryb auto Claude Code. */
export function scanLaunch(command: string): LaunchScan {
  const out: LaunchScan = { agent: false, open: false, openFiles: [], modularos: false };
  if (typeof command !== "string") return out;
  const st: ScanState = { uncertain: false, chmod: false };
  const p = command.length > MAX_LEN ? null : parseShell(command);
  if (!p) st.uncertain = true;
  else scanParsed(p, { depth: 0, out, st, data: [], holes: [], feed: [] });
  if (st.uncertain) {
    if (AGENT_TOKEN.test(command)) out.agent = true;
    if (MODULAROS_TOKEN.test(command)) out.modularos = true;
  }
  // `chmod +x x && open x`: przy haku plik nie ma jeszcze prawa wykonania, więc dysk go nie zdradzi.
  if (st.chmod && out.openFiles.length) out.open = true;
  return out;
}
