/** Test stand-in for the `claude` binary of the agent that answers other people (Superagent): a small shell script
 *  that records what it was given (arguments, environment, working directory, stdin, and the data file of past
 *  sessions with its mode) in its own folder and prints a recorded result event (etap 6: `stream-json`; the events of
 *  `stream.jsonl` first, when a test wrote them). It never runs a
 *  model or a real Claude Code. Its behaviour comes from files next to it: `result.json` is printed (or
 *  `result-<n>.json` for the n-th run, counted from 1); `mode` = `replay` (default), `sleep` (a 30 s sleep in the
 *  process group), `big` (400 kB of output) or `fail` (exit code 3, nothing printed on stdout; `stderr.txt` on stderr when
 *  a test wrote one).
 *  2.10.5: the checks before a run (`claude --version`, `claude auth status`) are answered without being recorded as a
 *  run: `version.txt` (default `2.1.341 (Claude Code)`) and `auth.txt` (`in` default, `out`, or `unknown`); each check
 *  appends a line to `checks.log`.
 *  Every sleep is at most 30 s, so nothing outlives a test by more than that. */
import { chmodSync, existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

export interface FakeClaudeRun { pid: number; argv: string[]; env: Record<string, string>; cwd: string; stdin: string; past: string; pastMode: string }

export interface FakeClaude {
  dir: string;
  bin: string;
  mode(m: "replay" | "sleep" | "big" | "fail"): void;
  /** The structured output of every run (or only of run `n`): WP-SUPERAGENT-CC §6.2 `{text, knows, source}` (any
   *  other object is printed as it is, for tests of a malformed answer). */
  answer(out: { text: string; knows: boolean; source?: string | null } | Record<string, unknown>, n?: number): void;
  /** Etap 6: events printed before the result of every run (`stream-json` lines; none by default). */
  stream(events: object[] | string): void;
  runs(): FakeClaudeRun[];
  /** 2.10.5: what `claude --version` prints (any text; the default is the version the flags were checked on). */
  version(v: string): void;
  /** 2.10.5: what `claude auth status` says: signed in, signed out, or an answer that tells nothing. */
  auth(a: "in" | "out" | "unknown"): void;
  /** 2.10.5: what a `fail` run writes on stderr. */
  stderr(text: string): void;
  /** 2.10.5: the checks run so far (`version` or `auth` per line). */
  checks(): string[];
}

export const resultOf = (out: object): string =>
  JSON.stringify({ type: "result", subtype: "success", is_error: false, result: "", structured_output: out, modelUsage: {} });

export function writeFakeClaude(dir: string): FakeClaude {
  mkdirSync(dir, { recursive: true });
  const q = (s: string) => `'${s.replace(/'/g, "'\\''")}'`;
  const bin = join(dir, "claude");
  writeFileSync(bin, [
    "#!/bin/sh",
    `D=${q(dir)}`,
    'if [ "$1" = "--version" ]; then echo version >> "$D/checks.log"; if [ -f "$D/version.txt" ]; then /bin/cat "$D/version.txt"; else echo "2.1.341 (Claude Code)"; fi; exit 0; fi',
    'if [ "$1" = "auth" ] && [ "$2" = "status" ]; then echo auth >> "$D/checks.log"; A=$(/bin/cat "$D/auth.txt" 2>/dev/null)',
    '  case "$A" in',
    '    out) echo \'{"loggedIn":false,"authMethod":"none"}\'; exit 1 ;;',
    '    unknown) echo "error: unknown command auth"; exit 2 ;;',
    '    *) echo \'{"loggedIn":true,"authMethod":"claude.ai"}\'; exit 0 ;;',
    '  esac',
    'fi',
    'R="$D/run-$$"',
    'mkdir -p "$R"',
    `printf '%s\\n' "$@" > "$R/argv"`,
    '/usr/bin/env > "$R/env"',
    'pwd -P > "$R/cwd"',
    '/bin/cat > "$R/stdin"',
    'if [ -f past-sessions.txt ]; then /bin/cat past-sessions.txt > "$R/past"; /usr/bin/stat -f %Lp past-sessions.txt > "$R/pastmode"; fi',
    'N=$(/bin/ls -d "$D"/run-* | /usr/bin/wc -l | /usr/bin/tr -d " ")',
    'MODE=$(/bin/cat "$D/mode" 2>/dev/null)',
    'case "$MODE" in',
    "  sleep) /bin/sleep 30 ;;",
    "  big) /usr/bin/yes xxxxxxxxxxxxxxx | /usr/bin/head -c 400000 ;;",
    '  fail) if [ -f "$D/stderr.txt" ]; then /bin/cat "$D/stderr.txt" >&2; fi; exit 3 ;;',
    '  *) if [ -f "$D/stream.jsonl" ]; then /bin/cat "$D/stream.jsonl"; fi',
    '     if [ -f "$D/result-$N.json" ]; then /bin/cat "$D/result-$N.json"; else /bin/cat "$D/result.json"; fi ;;',
    "esac",
    "",
  ].join("\n"));
  chmodSync(bin, 0o755);
  writeFileSync(join(dir, "result.json"), resultOf({ text: "It is a small README.", knows: true, source: null }));
  return {
    dir, bin,
    mode: (m) => writeFileSync(join(dir, "mode"), m),
    answer: (out, n) => writeFileSync(join(dir, n ? `result-${n}.json` : "result.json"), resultOf(out)),
    version: (v) => writeFileSync(join(dir, "version.txt"), v),
    auth: (a) => writeFileSync(join(dir, "auth.txt"), a),
    stderr: (text) => writeFileSync(join(dir, "stderr.txt"), text),
    checks: () => (existsSync(join(dir, "checks.log")) ? readFileSync(join(dir, "checks.log"), "utf8").split("\n").filter(Boolean) : []),
    stream: (events) => writeFileSync(join(dir, "stream.jsonl"), typeof events === "string" ? events : events.map((e) => `${JSON.stringify(e)}\n`).join("")),
    runs: () => readdirSync(dir).filter((f) => f.startsWith("run-")).map((f) => {
      const r = join(dir, f);
      const read = (n: string) => (existsSync(join(r, n)) ? readFileSync(join(r, n), "utf8") : "");
      const env: Record<string, string> = {};
      for (const line of read("env").split("\n")) { const i = line.indexOf("="); if (i > 0) env[line.slice(0, i)] = line.slice(i + 1); }
      return { pid: Number(f.slice(4)), argv: read("argv").split("\n").slice(0, -1), env, cwd: read("cwd").trim(), stdin: read("stdin"),
        past: read("past"), pastMode: read("pastmode").trim() };
    }).sort((a, b) => a.pid - b.pid),
  };
}
