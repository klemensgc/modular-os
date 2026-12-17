/** Folder Superagenta (guide-bash-guard.ts, WP-SUPERAGENT-CC §2.4, §10.8): od 2.10.0 Superagent pracuje jak zwykła
 *  sesja (tryb `manual`), więc polecenia inne niż `modularos` idą zwykłą drogą do człowieka; odmowę dostaje tylko
 *  `modularos` w kształcie innym niż prosty (także w poleceniu złożonym, za zmienną i przez program pośredni), cudzy albo
 *  podmieniony pomocnik notatek i Monitor z `modularos` albo adresem usługi. `modularos ask NAME <<'Q'` w `PreToolUse`
 *  dostaje `ask` (okno Claude Code), nigdy `allow`. Folder i dom tylko w katalogu tymczasowym. */
import test from "node:test";
import assert from "node:assert/strict";
import { mkdir, mkdtemp, rm, symlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ControlBridge } from "./control-bridge";
import { HookIntake } from "./hook-intake";
import { scanLaunch } from "./agent-launch";
import { GUIDE_DENY_MESSAGE, GUIDE_LAUNCH_DENY_MESSAGE, agentLaunch, askHeredocFirst, guideBashVerdict, guideCommandAllowed, guideGuardVerdict, startHeredocFirst } from "./guide-bash-guard";
import { SessionStore } from "../session-store";

const SID = "abcdef12-3456-4890-abcd-ef1234567890";
const NO_TERM = { mcTerminalId: null, termSessionId: null, termProgram: null };

async function home() {
  const h = await mkdtemp(join(tmpdir(), "mc-guide-home-"));
  await mkdir(join(h, "modularOS-guide", "sub"), { recursive: true });
  await mkdir(join(h, "work"), { recursive: true });
  // Pomocnik notatek w folderze przewodnika (zwykły plik, jak po instalacji skilla notatek).
  await mkdir(join(h, "modularOS-guide", ".claude/skills/modularos-notes/scripts"), { recursive: true });
  await writeFile(join(h, "modularOS-guide", NOTES), "#!/bin/bash\n", { mode: 0o700 });
  return h;
}

const NOTES = ".claude/skills/modularos-notes/scripts/notes";
/** Proste z wyglądu polecenia `modularos`, w których zsh (powłoka narzędzia Bash na macOS) uruchamia inny program:
 *  `=(…)` wykonuje polecenie w środku, kwalifikator globu `(e:'…':)` wykonuje kod, `$[…]` to arytmetyka, `~[…]`
 *  woła funkcję nazwanych katalogów, `=słowo` rozwija ścieżkę polecenia. */
export const ZSH_EXEC = ["modularos get =(date)", "modularos get *(e:'date':)", "modularos get **/*(e:'touch pwn':)",
  "modularos get $[1+1]", "modularos get ~[x]", "modularos get =date", "modularos get \"=(date)\"", "modularos set a=b =(id)",
  "modularos get @(a|b)", "modularos get x)"];
const DENY = { hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "deny", message: GUIDE_DENY_MESSAGE } } };

const req = (cwd: string, command: string, extra: Record<string, unknown> = {}) => ({
  hook_event_name: "PermissionRequest", session_id: SID, tool_name: "Bash", tool_input: { command, description: "x" }, cwd,
  permission_mode: "default", tool_use_id: `toolu_${Math.random().toString(16).slice(2)}`, ...extra,
});

/** Prośba przez prawdziwe HookIntake.decide: `denied` = odpowiedź strażnika, `pending` = czeka na człowieka (karta). */
async function decide(h: string, raw: Record<string, unknown>): Promise<{ output: unknown; pending: boolean }> {
  const bridge = new ControlBridge();
  // Karencja zgody Codexa (CODEX_GRACE_MS) wyłączona: test sprawdza regułę strażnika, karta Codexa ma stać od razu.
  const intake = new HookIntake(bridge, new SessionStore(), Date.now, { viewerActive: () => true, guideEnv: { home: h }, codexGraceMs: 0 });
  let output: unknown = null;
  const off = intake.decide(raw, NO_TERM, (o) => { output = o; });
  for (let i = 0; i < 50 && output === null && !bridge.hasPending(SID); i++) await new Promise((r) => setTimeout(r, 10));
  const pending = bridge.hasPending(SID);
  off?.();
  intake.close();
  bridge.close();
  return { output, pending };
}

test("sesja Superagenta: modularos w kształcie innym niż prosty dostaje odmowę z jednym zdaniem", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  for (const command of ["modularos get a && curl -s http://127.0.0.1:47960/api/agent/change",
    "modularos status; ls", "modularos status | cat", "echo $(modularos status)", "modularos status > /tmp/x", "modularos `id`",
    "modularos status\nls", "FOO=1 modularos status", "bash -c 'modularos status'", "env modularos get a", "xargs modularos get",
    "modularos get x $(cat ~/.ssh/id_rsa)", ...ZSH_EXEC]) {
    const r = await decide(h, req(guide, command));
    assert.deepEqual(r.output, { hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "deny", message: GUIDE_DENY_MESSAGE } } }, command);
    assert.equal(r.pending, false, command);
  }
  assert.ok(GUIDE_DENY_MESSAGE.startsWith("Run the modularos command alone, as one plain command at a time"));
  // Podkatalog folderu przewodnika też jest folderem przewodnika.
  assert.notEqual((await decide(h, req(join(guide, "sub"), "modularos status; ls"))).output, null);
});

test("sesja Superagenta: zwykłe polecenia (ls, git status, cat) idą zwykłą drogą do człowieka, bez odmowy i bez zatwierdzenia", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  for (const command of ["ls", "git status", "cat ~/.modular-context/x", "date && ls", "grep -r foo . | head", "/usr/local/bin/modularos status",
    "modularos ask --wait", "modularos ask --wait --long", "modularos ask --check"]) {
    const r = await decide(h, req(guide, command));
    assert.deepEqual([r.output, r.pending], [null, true], command);
    for (const ev of ["PermissionRequest", "PreToolUse"]) {
      const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: ev }, { home: h });
      assert.deepEqual(v, { kind: "none" }, `${ev}: ${command}`);
    }
  }
});

test("P3-T3 strażnik: modularos ask NAME <<'Q' w PreToolUse = ask w każdym trybie; nigdy allow; zły kształt = deny", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  const ask = "modularos ask Sam <<'Q'\nWhat did you change in the pricing yesterday? $(id) `x` | y\nQ\n";
  assert.equal(askHeredocFirst(ask), "modularos");
  for (const mode of ["default", "auto", "acceptEdits", "plan", "bypassPermissions", "dontAsk"]) {
    for (const command of [ask, "modularos ask 'Sam Lee' <<\"END\"\nhi\nEND", `${h}/.local/bin/modularos ask Sam <<'Q'\nx\nQ`,
      "~/.local/bin/modularos ask Sam <<'Q'\nx\nQ\n\n", "modularos ask Sam pricing"]) {
      const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse", permission_mode: mode }, { home: h });
      assert.deepEqual(v, { kind: "ask", reason: "modularos-ask" }, `${mode}: ${command}`);
      // Przy prośbie o zgodę okno i tak stoi przed człowiekiem: strażnik nie ma zdania.
      assert.deepEqual(await guideGuardVerdict({ ...req(guide, command), permission_mode: mode }, { home: h }), { kind: "none" }, command);
    }
  }
  for (const command of ["modularos ask Sam <<Q\nx $(id)\nQ", "modularos ask Sam <<'Q'\nx\nQ\nls", "modularos ask Sam <<'Q' | cat\nx\nQ",
    "env modularos ask Sam <<'Q'\nx\nQ", "modularos ask Sam <<'Q'; ls\nx\nQ", "modularos ask $NAME pricing", "modularos ask Sam <<'Q'\nx"]) {
    const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse" }, { home: h });
    assert.equal(v.kind, "deny", command);
  }
  // Strażnik nigdy nie zwraca allow (żadna z dróg).
  for (const command of ["ls", "modularos status", ask, "modularos get x $(cat ~/.ssh/id_rsa)"]) {
    for (const ev of ["PermissionRequest", "PreToolUse"]) {
      const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: ev }, { home: h });
      assert.notEqual(v.kind as string, "allow", command);
    }
  }
  // Poza folderem Superagenta pytanie nie dostaje werdyktu (zwykła sesja, osobna ścieżka P1).
  assert.deepEqual(await guideGuardVerdict({ ...req(join(h, "work"), ask), hook_event_name: "PreToolUse" }, { home: h }), { kind: "none" });
});

test("sesja przewodnika: modularos status i modularos set a=b nie są ani odrzucane, ani zatwierdzane przez strażnika", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  for (const command of ["modularos status", "modularos set a=b", `${h}/.local/bin/modularos status`, "  modularos guide",
    ".claude/skills/modularos-notes/scripts/notes add x"]) {
    const r = await decide(h, req(guide, command));
    assert.equal(r.output, null, `${command}: strażnik nie odpowiada`);
    assert.equal(r.pending, true, `${command}: zwykła karta zgody`);
  }
});

test("poza folderem przewodnika strażnik nie ma zdania; inne narzędzia też nie; dom za dowiązaniem liczy się po rozwinięciu", async () => {
  const h = await home();
  const r = await decide(h, req(join(h, "work"), "ls"));
  assert.deepEqual([r.output, r.pending], [null, true]);
  assert.equal(await guideBashVerdict(req(join(h, "work"), "ls", { mc_agent: "codex" }), { home: h }), null);
  assert.equal(await guideBashVerdict({ ...req(join(h, "modularOS-guide"), "ls"), tool_name: "Read", tool_input: { file_path: "/x" } }, { home: h }), null);
  // Dom za dowiązaniem: folder przewodnika liczony po rozwinięciu, tak jak `cwd` od Claude Code.
  const linked = `${h}-link`;
  await symlink(h, linked);
  assert.equal(await guideBashVerdict(req(join(h, "modularOS-guide"), "modularos status; ls"), { home: linked }), "deny");
  assert.equal(await guideBashVerdict(req(join(h, "modularOS-guide-old"), "modularos status; ls"), { home: h }), null, "inny folder o podobnej nazwie");
  // Folder o tej samej nazwie w innym miejscu (założony i nieistniejący): zwykła karta zgody, bez odmowy.
  await mkdir(join(h, "proj", "modularOS-guide"), { recursive: true });
  for (const cwd of [join(h, "proj", "modularOS-guide"), join(h, "gone", "modularOS-guide")]) {
    const o = await decide(h, req(cwd, "modularos status; ls"));
    assert.deepEqual([o.output, o.pending], [null, true], cwd);
  }
});

test("pojedyncze proste polecenie: nazwa albo pełna ścieżka w domu, bez łączenia, przekierowań i podstawień", () => {
  const H = "/Users/x", G = "/Users/x/modularOS-guide";
  for (const ok of ["modularos", "modularos status", "modularos set notch.sound=off", "/Users/x/.local/bin/modularos get a", "~/.local/bin/modularos log",
    ".claude/skills/modularos-notes/scripts/notes list", `${G}/.claude/skills/modularos-notes/scripts/notes list`]) assert.equal(guideCommandAllowed(ok, H, G, true), true, ok);
  for (const no of ["", "ls", "modularos status && ls", "modularos status & ls", "modularos status || ls", "modularos a;b", "modularos <x", "modularos >x",
    "modularos $(x)", "modularos ${x}", "modularos `x`", "modularos a\nb", "modularos a\rb", "/Users/y/.local/bin/modularos status", "modularos-x status",
    "notes list"]) assert.equal(guideCommandAllowed(no, H, G, true), false, no);
});

test("pomocnik notatek tylko w samym folderze przewodnika, względnie albo po pełnej ścieżce; w podkatalogu odmowa", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  const sub = join(guide, "sub");
  for (const command of [`${NOTES} add x`, `./${NOTES} list`, `${guide}/${NOTES} list`]) {
    const atRoot = await decide(h, req(guide, command));
    assert.deepEqual([atRoot.output, atRoot.pending], [null, true], `${command}: folder przewodnika`);
    const inSub = await decide(h, req(sub, command));
    assert.deepEqual(inSub.output, DENY, `${command}: podkatalog`);
  }
  const G = "/Users/x/modularOS-guide";
  for (const c of [`${NOTES} list`, `${G}/${NOTES} list`]) {
    assert.equal(guideCommandAllowed(c, "/Users/x", G, false), false, c);
    assert.equal(guideCommandAllowed(c, "/Users/x", G, true), true, c);
  }
});

test("pomocnik notatek po rozwinięciu dowiązań: dowiązanie, brak pliku albo cudzy pomocnik = odmowa", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  // Pomocnik w innym folderze o tej samej budowie ścieżki: nie jest pomocnikiem przewodnika.
  await mkdir(join(h, "work", ".claude/skills/modularos-notes/scripts"), { recursive: true });
  await writeFile(join(h, "work", NOTES), "#!/bin/bash\n", { mode: 0o700 });
  assert.equal(await guideBashVerdict(req(guide, `${h}/work/${NOTES} list`), { home: h }), "deny", "cudzy pomocnik");
  assert.equal(await guideBashVerdict(req(guide, `${guide}/sub/../${NOTES} list`), { home: h }), "deny", "ścieżka z ..");
  // Plik pomocnika podmieniony na dowiązanie (nawet do pliku o tej samej treści): odmowa w każdej postaci.
  await rm(join(guide, NOTES));
  assert.equal(await guideBashVerdict(req(guide, `${NOTES} list`), { home: h }), "deny", "brak pliku");
  await symlink(join(h, "work", NOTES), join(guide, NOTES));
  for (const c of [`${NOTES} list`, `./${NOTES} list`, `${guide}/${NOTES} list`]) {
    assert.equal(await guideBashVerdict(req(guide, c), { home: h }), "deny", `dowiązanie: ${c}`);
  }
  // Katalog skilla notatek jako dowiązanie: też odmowa.
  const h2 = await home();
  const g2 = join(h2, "modularOS-guide");
  await rm(join(g2, ".claude/skills/modularos-notes"), { recursive: true });
  await symlink(join(h, "work", ".claude/skills/modularos-notes"), join(g2, ".claude/skills/modularos-notes"));
  assert.equal(await guideBashVerdict(req(g2, `${NOTES} list`), { home: h2 }), "deny", "katalog za dowiązaniem");
  // Katalog domowy w katalogu tymczasowym za dowiązaniem systemowym: sesja i pomocnik liczone po rozwinięciu.
  const h3 = await home();
  assert.equal(await guideBashVerdict(req(join(h3, "modularOS-guide"), `${NOTES} list`), { home: h3 }), null);
  // Prawdziwy pomocnik w folderze przewodnika: strażnik nie ma zdania (zwykła karta).
  assert.equal(await guideBashVerdict(req(join(h3, "modularOS-guide"), `${join(h3, "modularOS-guide")}/${NOTES} list`), { home: h3 }), null);
});

test("prośby Codexa w folderze przewodnika: ta sama reguła co dla Claude Code", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  const codex = { mc_agent: "codex" };
  for (const command of ["modularos status; ls", "modularos status && ls", "FOO=1 modularos status"]) {
    const r = await decide(h, req(guide, command, codex));
    assert.deepEqual(r.output, { hookSpecificOutput: { hookEventName: "PermissionRequest", decision: { behavior: "deny", message: GUIDE_DENY_MESSAGE } } }, command);
    assert.equal(r.pending, false, command);
  }
  for (const command of ["modularos status", ".claude/skills/modularos-notes/scripts/notes add x", "ls"]) {
    const r = await decide(h, req(guide, command, codex));
    assert.deepEqual([r.output, r.pending], [null, true], `${command}: zwykła karta zgody`);
  }
  assert.equal(await guideBashVerdict(req(join(guide, "sub"), ".claude/skills/modularos-notes/scripts/notes add x", codex), { home: h }), "deny");
});

test("zapis notatki heredoc z cytowanym znacznikiem przechodzi tylko dla pomocnika notatek w folderze przewodnika", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  const body = "type: topic\nslug: harbor-api\ntitle: Harbor API\nstate: The owner's main backend: tests first; no $(pushes) | `ever` > main & {x}.\n";
  const note = (head: string, tail = "NOTE\n") => `${head}\n${body}${tail}`;
  const ok = [note(`${NOTES} write <<'NOTE'`), note(`${NOTES} write --replace <<'NOTE'`), note(`./${NOTES} write <<'NOTE'`),
    note(`${guide}/${NOTES} write <<'NOTE'`), note(`${NOTES} write << 'NOTE'`), note(`${NOTES} write <<"NOTE"`), note(`${NOTES} write <<'NOTE'`, "NOTE"),
    note(`  ${NOTES} write <<'EOF_1'`, "EOF_1\n\n")];
  for (const command of ok) {
    const r = await decide(h, req(guide, command));
    assert.deepEqual([r.output, r.pending], [null, true], `${command}: zwykła karta zgody`);
    assert.equal(guideCommandAllowed(command, h, guide, true), true, command);
    assert.equal(guideCommandAllowed(command, h, guide, false), false, `${command}: poza samym folderem przewodnika`);
  }
  const no = [
    note(`${NOTES} write <<NOTE`), // znacznik bez cudzysłowu: treść byłaby rozwijana
    note(`${NOTES} write <<-'NOTE'`),
    note(`${NOTES} write <<'NOTE' | cat`), // potok
    note(`${NOTES} write <<'NOTE' > /tmp/x`), // inne przekierowanie
    note(`${NOTES} write <<'NOTE' 2>&1`),
    note(`${NOTES} write <<'NOTE'; ls`), // drugie polecenie
    note(`${NOTES} write <<'NOTE' && ls`),
    note(`${NOTES} write $(id) <<'NOTE'`), // podstawienie w linii polecenia
    note(`${NOTES} write \`id\` <<'NOTE'`),
    note(`${NOTES} write --replace --x <<'NOTE'`),
    note(`${NOTES} lint <<'NOTE'`), // tylko write
    note(`FOO=1 ${NOTES} write <<'NOTE'`),
    note(`${NOTES} write <<'NOTE'`, "NOTE\nls\n"), // polecenie po końcu heredoc
    `${NOTES} write <<'NOTE'\ntype: topic\nNOTE\nrm -rf x\nNOTE\n`, // znacznik w środku: reszta byłaby poleceniem
    `${NOTES} write <<'NOTE'\n${body}`, // brak końca
    note(`${NOTES} write <<'NOTE'`, "NOTE \n"),
    note(`${NOTES} write <<'NOTE'\r`),
    note(`modularos set a=b <<'NOTE'`), // heredoc nie dla polecenia modularos
    note(`modularos write <<'NOTE'`),
    note(`${h}/work/${NOTES} write <<'NOTE'`), // cudzy pomocnik
    note(`bash -c '${NOTES} write' <<'NOTE'`),
  ];
  await mkdir(join(h, "work", ".claude/skills/modularos-notes/scripts"), { recursive: true });
  await writeFile(join(h, "work", NOTES), "#!/bin/bash\n", { mode: 0o700 });
  for (const command of no) {
    const r = await decide(h, req(guide, command));
    assert.deepEqual(r.output, DENY, command);
    assert.equal(r.pending, false, command);
  }
  // Heredoc innego programu (nie pomocnik notatek, nie modularos): zwykła droga do człowieka.
  const other = await decide(h, req(guide, note(`/usr/bin/notes write <<'NOTE'`)));
  assert.deepEqual([other.output, other.pending], [null, true]);
  // Folder przewodnika o ścieżce ze znakami powłoki: pełna ścieżka pomocnika w heredoc nie przechodzi (jak w prostym).
  for (const odd of ["/Users/a$(id)", "/Users/a`id`", "/Users/a;b"]) {
    const g = `${odd}/modularOS-guide`;
    assert.equal(guideCommandAllowed(note(`${g}/${NOTES} write <<'NOTE'`), odd, g, true), false, odd);
  }
  // W podkatalogu folderu przewodnika heredoc też dostaje odmowę.
  assert.deepEqual((await decide(h, req(join(guide, "sub"), ok[0]!))).output, DENY);
  // Pomocnik podmieniony na dowiązanie: odmowa także w postaci heredoc.
  await rm(join(guide, NOTES));
  await symlink(join(h, "work", NOTES), join(guide, NOTES));
  assert.equal(await guideBashVerdict(req(guide, ok[0]!), { home: h }), "deny");
});

/** Zgłoszenie bez karty: poprawne w jednej linii przechodzi, a każdy znak, który powłoka rozwija albo interpretuje,
 *  i każda sztuczka z rozkładem wiersza to osobny przypadek odmowy. */
const REPORT = "modularos report --kind problem";
const REPORT_OK = [`${REPORT} "The sound did not turn off after two tries."`,
  `${REPORT} "Zmiana dźwięku nie zadziałała: 2 próby, 100% porażek, a + c / d, x_y, user@host."`,
  `modularos report --kind setup-note "Setup went fine, Tailscale step was unclear."`, `modularos report --kind idea "Ünïcödé 東京 ok"`,
  `  ${REPORT}   "two  spaces inside"  `, `~/.local/bin/${REPORT} "full path, same rule"`];
const REPORT_NO: [string, string][] = [
  ["$VAR w tekście", `${REPORT} "a $HOME b"`], ["$VAR na końcu", `${REPORT} "a $MY_SECRET_ENV"`], ["$ samo", `${REPORT} "cost 5$"`],
  ["${VAR}", `${REPORT} "a \${HOME}"`], ["$(cmd)", `${REPORT} "a $(id)"`], ["$'…'", `${REPORT} $'a\\x41'`], ["$\"…\"", `${REPORT} $"a"`],
  ["$[…]", `${REPORT} "a $[1+1]"`], ["backtick", `${REPORT} "a \`id\`"`], ["ukośnik wstecz", `${REPORT} "a \\ b"`],
  ["gwiazdka w cudzysłowie", `${REPORT} "a * b"`], ["gwiazdka bez cudzysłowu", `${REPORT} *`], ["znak zapytania", `${REPORT} "why?"`],
  ["nawiasy kwadratowe", `${REPORT} "a [x] b"`], ["klamry", `${REPORT} "a {x,y} b"`], ["tylda w cudzysłowie", `${REPORT} "a ~ b"`],
  ["tylda bez cudzysłowu", `${REPORT} ~/.ssh/id_rsa`], ["wykrzyknik", `${REPORT} "a !! b"`], ["krzyżyk", `${REPORT} "a #1"`], ["znak równości", `${REPORT} "a = b"`],
  ["cudzysłów w środku", `${REPORT} "a \\"b\\" c"`], ["apostrof", `${REPORT} "it's broken"`], ["tekst w apostrofach", `${REPORT} 'a b'`],
  ["nowa linia", `${REPORT} "a\nb"`], ["tabulator w tekście", `${REPORT} "a\tb"`], ["tabulator między słowami", `modularos report\t--kind problem "a"`],
  ["znak sterujący", `${REPORT} "a\u0007b"`], ["escape", `${REPORT} "a\u001b[0m"`], ["NBSP poza cudzysłowem", `${REPORT} "a" $HOME`],
  ["separator wiersza", `${REPORT} "a b"`], ["sklejenie z $VAR", `${REPORT} "a"$HOME`], ["sklejenie ze słowem", `${REPORT} "a"b`],
  ["sklejenie z przodu", `${REPORT} b"a"`], ["tekst bez cudzysłowu", `${REPORT} broken`], ["$VAR bez cudzysłowu", `${REPORT} $HOME`],
  ["dwa argumenty tekstu", `${REPORT} "a" "b"`], ["argument po tekście", `${REPORT} "a" b`], ["pusty tekst", `${REPORT} ""`],
  ["bez --kind", `modularos report "a"`], ["rodzaj spoza listy", `modularos report --kind bug "a"`], ["--kind=", `modularos report --kind=problem "a"`],
  ["rodzaj w cudzysłowie", `modularos report --kind "problem" "a"`], ["rodzaj z $VAR", `modularos report --kind $K "a"`],
  ["bez tekstu (stdin)", REPORT], ["przekierowanie", `${REPORT} "a" > /tmp/x`], ["stdin z pliku", `${REPORT} < ~/.ssh/id_rsa`],
  ["łączenie", `${REPORT} "a" && ls`], ["średnik", `${REPORT} "a"; ls`], ["potok", `${REPORT} "a" | cat`],
  ["podpolecenie w cudzysłowie", `modularos "report" --kind problem "a"`], ["podpolecenie sklejone", `modularos report"" --kind problem "a"`],
  ["zmienna przed poleceniem", `X=1 ${REPORT} "a"`], ["env", `env ${REPORT} "a $HOME"`], ["command", `command ${REPORT} "a"`],
  ["exec", `exec ${REPORT} "a"`], ["sh -c", `sh -c '${REPORT} "a"'`], ["inna ścieżka", `/usr/local/bin/${REPORT} "a"`],
  ["pełna ścieżka z $VAR", `~/.local/bin/${REPORT} "a $HOME"`],
];
/** Inne podpolecenia bez karty (`mark`, `get`, `list`, `log`, `guide`, `status` i nieznane): tylko proste argumenty. */
const PLAIN_OK = ["modularos mark report-sent", "modularos get agents.hooks", "modularos get session.place", "modularos list this-mac",
  "modularos log", "modularos guide", "modularos status", "modularos", "~/.local/bin/modularos mark setup-done"];
const PLAIN_NO = ["modularos mark $HOME", "modularos mark \"$HOME\"", "modularos mark report-sent$X", "modularos mark *",
  "modularos mark ~", "modularos mark ~/x", "modularos mark 'a'", "modularos get $SECRET", "modularos get \"a\"$HOME", "modularos get a?",
  "modularos get [ab]", "modularos get {a,b}", "modularos get a\\b", "modularos get !!", "modularos get #x", "modularos list $PWD",
  "modularos log $HOME", "modularos getx $HOME", "modularos $HOME", "modularos \"$X\"", "modularos mark\treport-sent",
  "modularos mark report-sent x", "~/.local/bin/modularos mark $HOME"];

test("zgłoszenie bez karty: tylko report --kind <rodzaj> \"<tekst>\" bez znaków, które powłoka rozwija", async () => {
  const H = "/Users/x", G = "/Users/x/modularOS-guide";
  for (const ok of REPORT_OK) assert.equal(guideCommandAllowed(ok, H, G, true), true, ok);
  for (const [why, no] of REPORT_NO) assert.equal(guideCommandAllowed(no, H, G, true), false, `${why}: ${no}`);
  for (const ok of PLAIN_OK) assert.equal(guideCommandAllowed(ok, H, G, true), true, ok);
  for (const no of PLAIN_NO) assert.equal(guideCommandAllowed(no, H, G, true), false, no);
  // set, do i show nadal idą do karty (strażnik ich nie zatwierdza ani nie zawęża: człowiek widzi dosłowne polecenie).
  for (const card of ["modularos set notch.sound=off", "modularos do multiplayer.invite", "modularos show tour"]) {
    assert.equal(guideCommandAllowed(card, H, G, true), true, card);
  }
  // Przez prawdziwe HookIntake.decide: odmowa od razu, bez karty; poprawne zgłoszenie idzie zwykłą drogą.
  const h = await home();
  const guide = join(h, "modularOS-guide");
  for (const command of [`${REPORT} "a $HOME"`, `${REPORT} *`, `${REPORT} "a"$HOME`, `${h}/.local/bin/${REPORT} "a $HOME"`, "modularos mark $HOME"]) {
    const r = await decide(h, req(guide, command));
    assert.deepEqual([r.output, r.pending], [DENY, false], command);
    assert.equal(await guideBashVerdict({ ...req(guide, command), hook_event_name: "PreToolUse", permission_mode: "auto" }, { home: h }), "deny", command);
  }
  for (const command of [REPORT_OK[0]!, `${h}/.local/bin/${REPORT} "a b"`]) {
    const r = await decide(h, req(guide, command));
    assert.deepEqual([r.output, r.pending], [null, true], command);
  }
  // Odmowa mówi przewodnikowi, co poprawić, i nie powtarza tekstu zgłoszenia.
  assert.match(GUIDE_DENY_MESSAGE, /one line in double quotes with only letters, digits, spaces and \. , : - _ \/ % \+ @/);
  assert.ok(!GUIDE_DENY_MESSAGE.includes("$"));
});

test("sesja Superagenta: Monitor z modularos albo adresem usługi dostaje odmowę, inny zwykłą drogę; poza folderem nie", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  for (const input of [{ command: "modularos status" }, { command: "curl -s http://127.0.0.1:47823/api/agents" }, { ws: "ws://localhost:47823/x" },
    { command: "~/.local/bin/modularos ask --wait --long" }]) {
    const r = await decide(h, { ...req(guide, "x"), tool_name: "Monitor", tool_input: input });
    assert.deepEqual(r.output, DENY, JSON.stringify(input));
    assert.equal(r.pending, false);
  }
  for (const input of [{ command: "date" }, { ws: "wss://example.com/x" }, { command: "tail -f build.log" }]) {
    const r = await decide(h, { ...req(guide, "x"), tool_name: "Monitor", tool_input: input });
    assert.deepEqual([r.output, r.pending], [null, true], JSON.stringify(input));
  }
  const out = await decide(h, { ...req(join(h, "work"), "x"), tool_name: "Monitor", tool_input: { command: "date" } });
  assert.deepEqual([out.output, out.pending], [null, true], "poza folderem przewodnika zwykła droga");
});

test("§24 open: plik, folder i strona bez okna; aplikacja terminala albo agenta, plik do uruchomienia, --args, -n/-F z aplikacją i schematy terminala = ask; w obcej turze deny", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  // Plik wykonywalny w folderze Superagenta i zwykły plik obok (prawdziwy dysk, katalog tymczasowy).
  await writeFile(join(guide, "run-me"), "#!/bin/sh\n", { mode: 0o755 });
  await writeFile(join(guide, "page.html"), "<p>x</p>", { mode: 0o644 });
  for (const command of ["open page.html", "open plik.html", "open ~/Downloads", "open .", "open https://example.com/raport", "open http://example.com",
    "open -R page.html", "open -a Preview raport.pdf", "open -a 'Google Chrome' https://example.com", "open -b com.apple.Preview a.png",
    "open -g page.html", "open mailto:x@example.com", "open file:///tmp/a.html", "open \"$OUT/page.html\"", "open -e notes.txt", "open -t notes.md"]) {
    for (const foreign of [true, false]) {
      const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse", permission_mode: "auto" }, { home: h, foreign: () => foreign });
      assert.deepEqual(v, { kind: "none" }, command);
    }
  }
  for (const command of ["open -a Terminal x.command", "open x.command", "open -a iTerm", "open -a iTerm2 .", "open -b com.apple.Terminal",
    "open -b com.googlecode.iterm2", "open -a Ghostty", "open -a /System/Applications/Utilities/Terminal.app ~", "open -a Warp", "open -a kitty",
    "open -a Alacritty", "open -a WezTerm", "open -a Claude", "open -a Codex", "open -a Terminal.app", "open run.sh", "open deploy.tool", "open Foo.app",
    "open /Applications/Calculator.app", "open settings.terminal", "open run-me", "open ./run-me", "open -a Safari --args --incognito",
    "open -n -a Safari", "open -F -a Preview", "open -na Safari", "open x-terminal-emulator://", "open ssh://host", "open claude://open",
    "open 'terminal://x'", "open file:///tmp/x.command", "cd /tmp && open -a Terminal .", "sh -c 'open -a Terminal'"]) {
    for (const mode of ["auto", "default"]) {
      const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse", permission_mode: mode }, { home: h, foreign: () => false });
      assert.deepEqual(v, { kind: "ask", reason: "open-app" }, `${mode}: ${command}`);
    }
    assert.deepEqual(await guideGuardVerdict(req(guide, command), { home: h, foreign: () => false }), { kind: "none" }, command);
    const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse" }, { home: h, foreign: (sid) => sid === SID });
    assert.deepEqual(v, { kind: "deny", reason: GUIDE_LAUNCH_DENY_MESSAGE }, `obca tura: ${command}`);
  }
  // Sprawdzenie pliku wykonywalnego przez env.executable (bez dysku); błąd = nie wykonywalny.
  assert.deepEqual(await guideGuardVerdict({ ...req(guide, "open tool"), hook_event_name: "PreToolUse" }, { home: h, foreign: () => false, executable: async (p) => p === join(guide, "tool") }),
    { kind: "ask", reason: "open-app" });
  assert.deepEqual(await guideGuardVerdict({ ...req(guide, "open ~/bin/x"), hook_event_name: "PreToolUse" }, { home: h, foreign: () => false, executable: async (p) => p === join(h, "bin/x") }),
    { kind: "ask", reason: "open-app" });
  assert.deepEqual(await guideGuardVerdict({ ...req(guide, "open tool"), hook_event_name: "PreToolUse" }, { home: h, foreign: () => false, executable: async () => { throw new Error("x"); } }),
    { kind: "none" });
  await rm(h, { recursive: true, force: true });
});

test("§21 przegląd: modularos start — strażnik przyjmuje dokładnie kształty polecenia (--engine przed albo po projekcie, --engine=X, nazwa w cudzysłowie, apostrof)", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  for (const head of ["modularos start Landing", "modularos start --engine codex Landing", "modularos start Landing --engine codex",
    "modularos start --engine=claude Landing", "modularos start Landing --engine=codex", "modularos start 'Landing page'",
    "modularos start \"Nora's site\"", "modularos start --engine codex \"Nora's site\"", "~/.local/bin/modularos start Landing --engine claude"]) {
    const command = `${head} <<'P'\nfix the totals\nP`;
    assert.equal(startHeredocFirst(command), head.split(" ")[0], head);
    const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse", permission_mode: "auto" }, { home: h });
    assert.deepEqual(v, { kind: "ask", reason: "modularos-start" }, head);
  }
  // Inne kształty (dwa --engine, projekt od „-”, rozwinięcia w cudzysłowie, nieznany silnik, apostrof w apostrofach) = odmowa.
  for (const head of ["modularos start --engine codex Landing --engine claude", "modularos start -x", "modularos start \"a $HOME\"",
    "modularos start \"a `id`\"", "modularos start \"a\\\"b\"", "modularos start \"wow!\"", "modularos start Landing --engine gpt",
    "modularos start 'Nora'\\''s site'", "modularos start Landing --engine", "modularos start --engine= Landing"]) {
    const command = `${head} <<'P'\nx\nP`;
    assert.equal(startHeredocFirst(command), null, head);
    const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse" }, { home: h });
    assert.equal(v.kind, "deny", head);
  }
});

/** §24 (decyzja z 2.13.1): polecenie ze zgłoszenia — przeszukanie historii sesji z `xargs sh -c` — idzie bez okna. */
const REPORTED = `cd ~/.claude/projects && grep -rlis -E "quarterly.{0,20}invoice|invoices" --include='*.jsonl' . 2>/dev/null | xargs -I{} sh -c 'grep -qi "acme" "{}" && echo "$(stat -f "%Sm" -t "%Y-%m-%d %H:%M" "{}") {}"' | sort -r | head -30`;

test("§21, §24: ukryty start agenta poza modularos = ask w każdym trybie (okno także w auto), w obcej turze deny", async () => {
  const h = await home();
  const guide = join(h, "modularOS-guide");
  const launches = ["claude", "claude -p 'fix it'", "codex exec 'fix it'", "/opt/homebrew/bin/claude -p x", "~/.local/bin/claude --resume",
    "env FOO=1 claude", "env FOO=1 claude -p x", "FOO=1 claude -p x", "cd ../web && claude -p x", "bash -c 'claude -p x'", "sh -c 'claude -p x'",
    "sh -c \"codex exec x\"", "bash -lc \"/usr/local/bin/claude\"", "ls | xargs -I{} sh -c 'codex exec {}'", "xargs -n1 claude -p < list.txt",
    "$(which claude) -p x", "npx @anthropic-ai/claude-code", "npx @anthropic-ai/claude-code -p x", "npx -y @anthropic-ai/claude-code@latest",
    "bunx @openai/codex", "pnpm dlx @openai/codex exec x", "npm exec @anthropic-ai/claude-code", "yarn dlx @openai/codex", "bun x @openai/codex",
    "npx --package=@openai/codex codex exec x", "node -e \"require('child_process').spawn('claude')\"", "node --eval \"spawn('codex')\"",
    "python3 -c \"import subprocess;subprocess.run(['codex'])\"", "python -I -c \"import os; os.system('claude -p x')\"",
    "perl -e 'system(\"claude\")'", "ruby -e 'exec \"codex\"'", "deno eval \"new Deno.Command('claude')\"", "eval \"claude -p hi\"",
    "eval 'codex exec x'", "echo 'claude -p x' | bash", "echo \"codex exec x\" | sh", "bash <<'EOF'\nclaude -p x\nEOF", "python3 <<'PY'\nimport os; os.system('codex')\nPY",
    "sh <<< 'claude -p x'", "find . -name '*.md' -exec claude -p {} \\;", "nohup claude -p x &", "exec codex", "timeout 60 claude -p x",
    "nice -n 10 claude -p x", "sudo -u me claude", "command claude -p x", "echo $(claude -p x)", "echo `codex exec x`", "time (cd web && claude -p x)"];
  for (const command of launches) {
    assert.ok(agentLaunch(command), command);
    for (const mode of ["auto", "default", "acceptEdits"]) {
      const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse", permission_mode: mode }, { home: h, foreign: () => false });
      assert.deepEqual(v, { kind: "ask", reason: "agent-launch" }, `${mode}: ${command}`);
    }
    // Prośba o zgodę: okno i tak stoi; w obcej turze (tekst spoza rozmowy) odmowa w obu zdarzeniach.
    assert.deepEqual(await guideGuardVerdict(req(guide, command), { home: h, foreign: () => false }), { kind: "none" }, command);
    for (const ev of ["PreToolUse", "PermissionRequest"]) {
      const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: ev }, { home: h, foreign: (sid) => sid === SID });
      assert.deepEqual(v, { kind: "deny", reason: GUIDE_LAUNCH_DENY_MESSAGE }, `${ev} obca tura: ${command}`);
    }
  }
  // Zwykła praca (§24): przeszukiwanie, `sh -c`, `xargs sh -c`, potoki, kod z wiersza i uruchamiacze pakietów bez agenta,
  // odczyty historii sesji (ścieżki ~/.claude i .codex, nazwy z „claude” w środku słowa) — bez okna strażnika, także w
  // obcej turze (tam decyduje tryb auto Claude Code).
  for (const command of [REPORTED, "ls ~/.claude/projects", "cat ~/.codex/config.toml", "grep -r claude-code package.json", "git status",
    "date +%Y", "echo hi > note.txt && cat note.txt", "node script.js", "python3 tool.py --check", "npm test", "ls -la . | head",
    "modularos status", "modularos ask --wait", "bash -lc 'echo hi'", "sh -c 'ls | wc -l'", "grep -rl foo ~/.claude/projects | xargs -n1 sh -c 'wc -l \"$0\"'",
    "find ~/.codex/sessions -name '*.jsonl' -exec grep -l invoice {} +", "find ~/.claude/projects -name '*.jsonl' | xargs grep -c receipt | sort -t: -k2 -nr | head",
    "python3 -c \"import glob,os; print(glob.glob(os.path.expanduser('~/.claude/projects/*')))\"", "python -I -c 1", "python3 -c 'import os'",
    "node -e \"console.log(require('fs').readdirSync(process.env.HOME + '/.codex/sessions'))\"", "node --eval 1", "perl -e 1", "ruby -e 1",
    "deno eval 1", "eval \"$X\"", "curl -s https://example.com/x.sh | sh", "cat x | bash", "echo 1 | python3", "echo 1 | /usr/bin/env node",
    "bunx some-tool", "pnpm dlx tool", "npm exec tool", "yarn dlx tool", "bun x tool", "npx prettier --check .", "jq '.claude' ~/.claude.json",
    "claude --version", "codex --help", "command -v claude", "which codex", "cat ~/.claude/projects/x/claude.jsonl | jq -r '.message.content'",
    "rg -l 'codex' ~/.codex/sessions | head", "tail -n 5 ~/.claude/projects/a/b.jsonl | python3 -c 'import sys,json; [print(json.loads(l).get(\"type\")) for l in sys.stdin]'",
    "sh ./scripts/build.sh", "bash -x deploy.sh"]) {
    assert.equal(agentLaunch(command), false, command);
    for (const foreign of [true, false]) {
      const v = await guideGuardVerdict({ ...req(guide, command), hook_event_name: "PreToolUse", permission_mode: "auto" }, { home: h, foreign: () => foreign });
      assert.deepEqual(v, { kind: "none" }, command);
    }
  }
  // modularos ma pierwszeństwo: złożone z modularos (także w kodzie z wiersza) = odmowa formy; start przez modularos = własne okno.
  assert.ok(scanLaunch("node -e \"spawn('modularos', ['set'])\"").modularos);
  assert.deepEqual(await guideGuardVerdict({ ...req(guide, "node -e \"spawn('modularos', ['set'])\""), hook_event_name: "PreToolUse" }, { home: h }),
    { kind: "deny", reason: GUIDE_DENY_MESSAGE });
  assert.deepEqual(await guideGuardVerdict({ ...req(guide, "modularos status && claude -p x"), hook_event_name: "PreToolUse" }, { home: h }),
    { kind: "deny", reason: GUIDE_DENY_MESSAGE });
  assert.deepEqual(await guideGuardVerdict({ ...req(guide, "modularos start Landing --engine claude <<'P'\nuse npx\nP"), hook_event_name: "PreToolUse" }, { home: h }),
    { kind: "ask", reason: "modularos-start" });
  // Poza folderem Superagenta strażnik nie ma zdania.
  assert.deepEqual(await guideGuardVerdict({ ...req(join(h, "work"), "claude -p x"), hook_event_name: "PreToolUse" }, { home: h, foreign: () => true }), { kind: "none" });
});

/** Wywołanie strażnika w PreToolUse w trybie auto (bez obcej tury). */
async function pre(h: string, command: string) {
  return guideGuardVerdict({ ...req(join(h, "modularOS-guide"), command), hook_event_name: "PreToolUse", permission_mode: "auto" }, { home: h, foreign: () => false });
}

test("§24 przegląd 2.13.1: wiersz nie do rozebrania, za długi albo za głęboki z tokenem agenta = ask (nie przepuszcza na ślepo); bez tokenu bez okna", async () => {
  const h = await home();
  for (const command of [`echo ${"a".repeat(70_000)}; claude -p x`, `${"eval ".repeat(20)}claude -p x`, "echo $(case x in x) claude -p hi;; esac)",
    "echo 'unclosed; claude -p x", "echo ${X:-$(claude -p x)}", "cat <<EOF\n$(claude -p x)\nEOF"]) {
    assert.ok(agentLaunch(command), command.slice(0, 60));
    assert.deepEqual(await pre(h, command), { kind: "ask", reason: "agent-launch" }, command.slice(0, 60));
  }
  for (const command of [`echo ${"a".repeat(70_000)}`, `${"eval ".repeat(20)}ls`, "echo 'unclosed", "echo $(case x in x) ls;; esac)", "cat <<'EOF'\n$(claude -p x)\nEOF"]) {
    assert.deepEqual(await pre(h, command), { kind: "none" }, command.slice(0, 60));
  }
});

test("§24 przegląd 2.13.1: pośredni start agenta (dane jako polecenie, tmux, screen, ssh, at, awk, git -c, skrypt z pliku, dowiązanie, uruchamiacze) = ask", async () => {
  const h = await home();
  for (const command of ["echo claude | xargs -I{} sh -c '{} -p x'", "bash -c '$1 -p x' _ claude", "sh -c '\"$@\"' _ codex exec x", "echo claude | xargs env",
    "tmux new -d 'claude -p x'", "tmux send-keys -t w 'codex exec x' Enter", "screen -dm claude", "screen -S w -X stuff 'claude -p x'",
    "ssh host claude -p x", "echo 'claude -p x' | at now", "at now <<'E'\ncodex exec x\nE", "awk 'BEGIN{system(\"claude -p hi\")}'",
    "git -c core.pager=claude log", "git -c alias.x='!codex exec y' x", "echo 'claude -p x' > /tmp/a.sh; sh /tmp/a.sh", "./run.sh claude",
    "ln -s ~/.local/bin/claude /tmp/q && /tmp/q -p x", "cp $(which codex) /tmp/q", "pnpm --filter x dlx claude", "pnpm -C web exec codex",
    "uvx claude-code", "pipx run claude-code", "uv tool run claude-code", "uv run claude -p x", "$'\\x63laude' -p hi", "$'\\143odex' exec x",
    "~/.local/bin/cl?ude -p x", "cl{a,}ude -p x", "/opt/homebrew/bin/c*x exec y"]) {
    assert.deepEqual(await pre(h, command), { kind: "ask", reason: "agent-launch" }, command);
  }
  // Nazwa sesji, wzorzec albo zwykły argument to nie start; zaciemniony napis i dane zakodowane zostają klasyfikatorowi
  // Claude Code (§24), tak jak skrypt z sieci.
  for (const command of ["tmux new -s claude", "screen -S claude", "ssh host grep claude log", "awk '/claude/ {print}' f",
    "git log --grep claude", "cp notes.md ~/claude-notes/", "echo Y2xhdWRl | base64 -d | sh", "curl -s https://example.com/x.sh | sh",
    "python3 -c \"import subprocess;subprocess.run(['cl'+'aude','-p','x'])\"", "sh ./scripts/build.sh"]) {
    assert.deepEqual(await pre(h, command), { kind: "none" }, command);
  }
});

test("§24 przegląd 2.13.1: kod w wierszu pyta tylko o token agenta Z wywołaniem procesu; sama nazwa w napisie, komentarzu albo wzorcu nie", async () => {
  const h = await home();
  for (const command of ["python3 -c \"import re; re.findall(r'claude', open('a').read())\"", "python3 - <<'PY'\n# find claude sessions\nprint(1)\nPY",
    "python3 -c \"print('search claude sessions')\"", "node -e \"console.log('codex'.length)\"", "python3 -c \"print('modularos')\"",
    "bash <<'EOF'\ngrep -rl claude ~/.claude/projects | head\nEOF"]) {
    assert.deepEqual(await pre(h, command), { kind: "none" }, command);
  }
  for (const command of ["python3 -c \"import os; os.system('claude -p x')\"", "python3 - <<'PY'\nimport subprocess\nsubprocess.run(['codex', 'exec', 'x'])\nPY",
    "node -e \"require('child_process').execSync('claude -p x')\"", "ruby -e 'system(\"codex\")'", "bash <<'EOF'\nclaude -p x\nEOF"]) {
    assert.deepEqual(await pre(h, command), { kind: "ask", reason: "agent-launch" }, command);
  }
});

test("§24 przegląd 2.13.1: modularos jako argument (przeszukanie historii) przechodzi; jako polecenie w złożonym, pośrednie albo zaciemnione = odmowa formy", async () => {
  const h = await home();
  for (const command of ["grep -rl modularos ~/.claude/projects | head", "cd ~/.claude/projects && grep -rl modularos . | head",
    "find ~/.claude/projects -name '*.jsonl' | xargs grep -l modularos", "rg -il 'modularos' ~/.codex/sessions | head -20",
    "bash -c 'grep -c modularos ~/.claude/projects/a/b.jsonl'", "env LC_ALL=C grep modularos x", "python3 -c \"print('modularos')\""]) {
    assert.deepEqual(await pre(h, command), { kind: "none" }, command);
  }
  for (const command of ["modular\"\"os do x", "modular\\os set a=b", "~/.local/bin/modularo? set x", "$'\\x6dodularos' set x", "ls && modularos set x",
    "bash -c 'modularos set x'", "env FOO=1 modularos set x", "echo modularos | xargs -I{} sh -c '{} set x'", "node -e \"spawn('modularos', ['set'])\"",
    "MODULAROS set x"]) {
    assert.deepEqual(await pre(h, command), { kind: "deny", reason: GUIDE_DENY_MESSAGE }, command);
  }
  // Dosłowna nazwa pod inną ścieżką jako jedno proste polecenie: zwykła droga (reguły ask profilu z gwiazdką), jak dotąd.
  assert.deepEqual(await pre(h, "~/bin/modularos set x"), { kind: "none" });
});

test("§24 przegląd 2.13.1: open — plik wykonywalny po chmod w tym samym wierszu, Automator, Python, skróty = ask; edytor i zwykłe pliki bez okna", async () => {
  const h = await home();
  for (const command of ["chmod +x /tmp/run && open /tmp/run", "printf '#!/bin/sh\\nclaude -p x' > /tmp/run && chmod +x /tmp/run && open /tmp/run",
    "open x.workflow", "open run.py", "open tool.jar", "open x.scpt", "open 'shortcuts://run-shortcut?name=x'", "open vscode://x/y", "open a.fileloc"]) {
    assert.deepEqual(await pre(h, command), { kind: "ask", reason: "open-app" }, command);
  }
  for (const command of ["open -a Cursor .", "open -a ChatGPT", "open raport.html", "cat > r.html <<'H'\n<p>x</p>\nH\nopen r.html", "open ~/Desktop", "open https://example.com"]) {
    assert.deepEqual(await pre(h, command), { kind: "none" }, command);
  }
});
