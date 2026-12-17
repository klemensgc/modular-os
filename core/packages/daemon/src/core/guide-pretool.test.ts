/** Strażnik folderu Superagenta na PreToolUse (guide-bash-guard.ts, HookIntake.decide) przez prawdziwą trasę
 *  POST /hook/decide (WP-SUPERAGENT-CC §2.4): `modularos` w kształcie innym niż prosty dostaje odmowę Claude Code w
 *  każdym trybie uprawnień (`permission_mode` z payloadu nic nie zmienia), a zwykłe polecenia i proste `modularos`
 *  dostają `{}`. Sesje poza folderem i inne narzędzia: `{}` od razu, bez odmowy i bez czekania. Dom tylko w katalogu
 *  tymczasowym (HOME tego procesu testów). */
import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { startDockServer, type DockServerHooks } from "./dock-server";
import { PeerGuard } from "./peer-guard";
import { SessionStore } from "../session-store";
import { GUIDE_DENY_MESSAGE } from "./guide-bash-guard";

const HOME = mkdtempSync(join(tmpdir(), "mc-guide-pre-"));
process.env.HOME = HOME;
mkdirSync(join(HOME, "modularOS-guide", "sub"), { recursive: true });
mkdirSync(join(HOME, "work"), { recursive: true });
// Folder o tej samej nazwie w innym miejscu: przechodzi wstępny filtr nazwy, ale to nie jest folder przewodnika.
mkdirSync(join(HOME, "proj", "modularOS-guide"), { recursive: true });
process.on("exit", () => rmSync(HOME, { recursive: true, force: true }));

const SID = "abcdef12-3456-4890-abcd-ef1234567890";
const GUIDE = join(HOME, "modularOS-guide");
const DENY = { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: GUIDE_DENY_MESSAGE } };
/** Ten sam próg co w dock-server-hooks.test.ts: łapie czekanie na wolną ścieżkę, nie mierzy szybkości. */
const REPLY_MAX_MS = 1000;

function hooks(sessions: SessionStore): DockServerHooks {
  return { listAgents: () => [], focusAgent: () => "gone", master: () => ({ judge: false, nudges: false }),
    setMaster: async () => ({ judge: false, nudges: false }), nudgeAction: () => false, sessions };
}

async function server(t: { after(fn: () => void): void }) {
  const s = await startDockServer(0, hooks(new SessionStore()), { peerGuard: PeerGuard.fixed("human") });
  t.after(() => s.close());
  return async (body: unknown) => {
    const started = Date.now();
    const r = await fetch(`http://127.0.0.1:${s.port}/hook/decide`, { method: "POST",
      headers: { "Content-Type": "application/json", "X-MC-Dock": "1" }, body: JSON.stringify(body) });
    return { status: r.status, output: await r.json() as unknown, ms: Date.now() - started };
  };
}

const pre = (cwd: string, command: string, mode = "auto", tool = "Bash") => ({
  session_id: SID, hook_event_name: "PreToolUse", cwd, permission_mode: mode, tool_name: tool,
  tool_input: tool === "Bash" || tool === "Monitor" ? { command, description: "x" } : { file_path: join(cwd, "a.txt") },
  tool_use_id: `toolu_${Math.random().toString(16).slice(2)}`, transcript_path: "/t.jsonl",
});

test("PreToolUse w folderze Superagenta: modularos w kształcie innym niż prosty = odmowa w każdym trybie; reszta = {}", async (t) => {
  const decide = await server(t);
  for (const mode of ["auto", "default", "acceptEdits", "bypassPermissions", "dontAsk", "plan"]) {
    for (const command of ["modularos get notch.sound && modularos set notch.sound=off", "modularos status; ls", "FOO=1 modularos status",
      "modularos get =(date)", "modularos get *(e:'date':)", "modularos get **/*(e:'touch pwn':)", "modularos get $[1+1]",
      "modularos get ~[x]", "modularos get =date", "modularos report --kind problem \"a $HOME\"", "modularos report --kind problem *",
      "modularos report --kind problem ~/.ssh/id_rsa", "modularos report --kind problem \"a\"$HOME", "modularos mark $HOME",
      "modularos get x $(cat ~/.ssh/id_rsa)", "bash -c 'modularos status'"]) {
      const r = await decide(pre(GUIDE, command, mode));
      assert.equal(r.status, 200);
      assert.deepEqual(r.output, DENY, `${mode}: ${command}`);
    }
    // Superagent pracuje jak zwykła sesja: zwykłe polecenia i proste odczyty modularos bez odmowy (okno, jeśli trzeba, daje Claude Code).
    // §24: także `sh -c`, `xargs sh -c`, `python -c`, `npx` bez agenta i `open` pliku albo strony.
    for (const command of ["modularos status", `${HOME}/.local/bin/modularos guide`, "modularos mark report-sent", "date +%Y", "git status",
      "echo hi > note.txt && cat note.txt", "python3 tool.py", "curl -s https://example.com", "modularos ask --wait", "npx some-cli",
      "python3 -c 'print(1)'", "ls | xargs -I{} sh -c 'wc -l \"{}\"'", "open raport.html", "open https://example.com"]) {
      assert.deepEqual((await decide(pre(GUIDE, command, mode))).output, {}, `${mode}: ${command}`);
    }
    // §21: zmiana modularOS, zgłoszenie i start agenta = `ask` w każdym trybie (także auto): okno Claude Code przed poleceniem.
    for (const [command, why] of [["modularos set notch.sound=off", "a change to modularOS"], ["modularos do ask.install", "a change to modularOS"],
      ["modularos show notch", "a change to modularOS"], ["modularos report --kind problem \"The sound did not turn off.\"", "a change to modularOS"],
      [`${HOME}/.local/bin/modularos set notch.sound=on`, "a change to modularOS"], ["~/.local/bin/modularos start Landing <<'P'\nfix the totals\nP", "starting an agent in another project"],
      ["modularos start 'Landing page' --engine codex <<'P'\nfix it\nP", "starting an agent in another project"],
      ["modularos start --engine=codex \"Nora's site\" <<'P'\nfix it\nP", "starting an agent in another project"],
      // Przegląd wersji 2.11.0, §24: ukryty start agenta z pominięciem modularos start; `open` aplikacji terminala.
      ["claude -p 'fix it'", "starting an agent outside modularOS"], ["codex exec x", "starting an agent outside modularOS"],
      ["sh -c 'claude -p x'", "starting an agent outside modularOS"], ["npx @anthropic-ai/claude-code", "starting an agent outside modularOS"],
      ["open -a Terminal x.command", "opening an app or a file that can run commands"]] as const) {
      assert.deepEqual((await decide(pre(GUIDE, command, mode))).output,
        { hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: `modularOS: ${why}` } }, `${mode}: ${command}`);
    }
    // §21: program pośredni, zmienna przed poleceniem i heredoc z doklejonym poleceniem = odmowa.
    for (const command of ["bash -c 'modularos set notch.sound=off'", "FOO=1 modularos set notch.sound=off",
      "modularos start Landing <<'P'\nx\nP\nrm -rf ~", "modularos start Landing <<'P'\nx\nP\nmodularos set notch.sound=off"]) {
      assert.deepEqual((await decide(pre(GUIDE, command, mode))).output, DENY, `${mode}: ${command}`);
    }
    // Pytanie do innej osoby: nigdy odmowa ani zatwierdzenie; okno Claude Code (`ask`) dokłada odpowiedź hooka z P1.
    const ask = (await decide(pre(GUIDE, "modularos ask Sam <<'Q'\nWhat changed?\nQ", mode))).output as Record<string, unknown>;
    const out = ask.hookSpecificOutput as Record<string, unknown> | undefined;
    assert.ok(out === undefined || out.permissionDecision === "ask", `${mode}: ask ${JSON.stringify(ask)}`);
  }
  assert.deepEqual((await decide(pre(join(GUIDE, "sub"), "modularos status; ls"))).output, DENY, "podkatalog folderu przewodnika");
});

test("PreToolUse Monitor w folderze Superagenta: odmowa dla modularos i adresu usługi w każdym trybie; inne i poza folderem {}", async (t) => {
  const decide = await server(t);
  for (const mode of ["auto", "default", "bypassPermissions"]) {
    for (const command of ["modularos status", "curl -s http://127.0.0.1:47823/api/agents"]) {
      assert.deepEqual((await decide(pre(GUIDE, command, mode, "Monitor"))).output, DENY, `${mode}: Monitor ${command}`);
    }
    assert.deepEqual((await decide({ ...pre(GUIDE, "", mode, "Monitor"), tool_input: { ws: "ws://localhost:47823/x" } })).output, DENY, `${mode}: ws`);
    for (const command of ["date", "tail -f /tmp/x"]) {
      assert.deepEqual((await decide(pre(GUIDE, command, mode, "Monitor"))).output, {}, `${mode}: Monitor ${command}`);
    }
    const r = await decide(pre(join(HOME, "work"), "date", mode, "Monitor"));
    assert.deepEqual([r.status, r.output], [200, {}], `${mode}: Monitor poza folderem`);
    assert.ok(r.ms < REPLY_MAX_MS);
  }
});

test("PreToolUse poza folderem przewodnika i inne narzędzia: {} od razu, bez odmowy", async (t) => {
  const decide = await server(t);
  for (const [cwd, command, tool] of [[join(HOME, "work"), "date", "Bash"], [join(HOME, "work"), "curl -s https://example.com", "Bash"],
    [join(HOME, "modularOS-guide-old"), "ls", "Bash"], ["/tmp", "rm -rf x", "Bash"], [GUIDE, "", "Read"], [GUIDE, "", "AskUserQuestion"],
    [join(HOME, "proj", "modularOS-guide"), "date", "Bash"], [join(HOME, "proj", "modularOS-guide"), "ls", "Monitor"],
    [join(HOME, "gone", "modularOS-guide"), "date", "Bash"],
    // Kształt, który w folderze Superagenta dostaje odmowę: poza nim strażnik nie ma zdania.
    [join(HOME, "work"), "modularos status && date", "Bash"], [join(HOME, "proj", "modularOS-guide"), "modularos status && date", "Bash"],
    [join(HOME, "proj", "modularOS-guide"), "modularos status", "Monitor"]] as const) {
    for (const mode of ["auto", "default", "bypassPermissions"]) {
      const r = await decide(pre(cwd, command, mode, tool));
      assert.deepEqual([r.status, r.output], [200, {}], `${mode}: ${tool} ${cwd} ${command}`);
      assert.ok(r.ms < REPLY_MAX_MS, `${tool} ${cwd}: odpowiedź po ${r.ms} ms`);
    }
  }
});
