/** verified-input: szara podpowiedź Claude (atrybut dim komórek xterm), podpowiedź świeżej sesji na
 *  ekranie Terminal.app (sam tekst) i odczyt tekstu edytora z zawiniętych wierszy (druga faza Entera). */
import test from "node:test";
import assert from "node:assert/strict";
import {
  claudeEditorRowsOnScreen, claudeEditorShowsOnScreen, hasClaudeDimPlaceholder, hasEmptyClaudePromptOnScreen,
  hasCommanderInput, hasSingleLineClaudeInput, isClaudeEditorBorder, isClaudeFreshSessionHint, type TerminalInputBuffer,
  type TerminalInputLine,
} from "./verified-input";
import { dockLastLine } from "./last-line";

type Seg = { text: string; dim?: boolean; inverse?: boolean };

/** Linia jak IBufferLine xterm: komórki z atrybutami (znaki BMP, szerokość 1). */
function cellLine(segs: Seg[], width = 60): TerminalInputLine {
  const cells: { ch: string; dim: boolean; inverse: boolean }[] = [];
  for (const s of segs) for (const ch of s.text) cells.push({ ch, dim: !!s.dim, inverse: !!s.inverse });
  while (cells.length < width) cells.push({ ch: "", dim: false, inverse: false });
  return {
    isWrapped: false,
    length: cells.length,
    translateToString: (trimRight?: boolean) => {
      const t = cells.map((c) => c.ch || " ").join("");
      return trimRight ? t.replace(/\s+$/, "") : t;
    },
    getCell: (x) => (x >= 0 && x < cells.length
      ? { getChars: () => cells[x].ch, isDim: () => (cells[x].dim ? 1 : 0), isInverse: () => (cells[x].inverse ? 1 : 0) }
      : undefined),
  };
}

const plain = (text: string): TerminalInputLine => ({ isWrapped: false, translateToString: () => text });

function buffer(current: TerminalInputLine): TerminalInputBuffer {
  const lines = [plain("─".repeat(20)), current, plain("─".repeat(20)), plain("  ⏵⏵ auto mode on (shift+tab to cycle)")];
  return { baseY: 0, cursorY: 1, getLine: (i) => lines[i] };
}

test("xterm: szara podpowiedź (dim, pierwsza litera w inwersji = kursor) = pusty edytor; wpisany tekst — nie", () => {
  const hint = cellLine([{ text: "❯ " }, { text: "T", inverse: true }, { text: 'ry "fix lint errors"', dim: true }]);
  assert.equal(hasClaudeDimPlaceholder(hint), true);
  assert.equal(hasSingleLineClaudeInput(buffer(hint), ""), true, "podpowiedź świeżej sesji");
  assert.equal(hasSingleLineClaudeInput(buffer(hint), "x"), false, "oczekiwany tekst — tylko dokładna zgodność");
  const unfocused = cellLine([{ text: "❯ " }, { text: 'Try "refactor a.ts"', dim: true }]);
  assert.equal(hasSingleLineClaudeInput(buffer(unfocused), ""), true, "bez kursora: cała podpowiedź dim");
  for (const [name, line] of [
    ["szkic", cellLine([{ text: "❯ szkic roboczy" }])],
    ["jeden znak z kursorem na nim (sama inwersja)", cellLine([{ text: "❯ " }, { text: "x", inverse: true }])],
    ["tekst + szara podpowiedź argumentu", cellLine([{ text: "❯ /model" }, { text: " [model]", dim: true }])],
    ["kursor w środku: inwersja nie na pierwszej komórce", cellLine([{ text: "❯ " }, { text: "a", dim: true }, { text: "b", inverse: true }])],
    ["bez ❯", cellLine([{ text: "> " }, { text: "Try", dim: true }])],
  ] as const) assert.equal(hasSingleLineClaudeInput(buffer(line), ""), false, name);
  // Bez atrybutów komórek (Terminal.app, atrapy) — reguła tekstowa: Try "…" to szkic.
  assert.equal(hasSingleLineClaudeInput(buffer(plain('❯ Try "fix lint errors"')), ""), false);
  assert.equal(hasClaudeDimPlaceholder(plain("❯")), false);
  assert.equal(hasSingleLineClaudeInput(buffer(cellLine([{ text: "❯" }])), ""), true, "pusty edytor jak dotąd");
});

const FRAME = "─".repeat(40);
const FOOTER = "  ⏵⏵ auto mode on (shift+tab to cycle)";

test("Terminal.app: podpowiedź `❯ Try \"…\"` = pusty edytor wyłącznie z flagą świeżej sesji; warianty", () => {
  const screen = (row: string) => ["Witaj", "", FRAME, row, FRAME, FOOTER];
  const e2e = '❯ Try "how does notes-summary.md" work?"';
  assert.equal(hasEmptyClaudePromptOnScreen(screen(e2e)), false, "bez dowodu świeżej sesji — szkic");
  assert.equal(hasEmptyClaudePromptOnScreen(screen(e2e), { freshSessionHint: true }), true, "ekran jak w E2E (przykład)");
  for (const row of ['❯ Try "fix lint errors"', '❯ Try "write a test for a.ts"  ', '❯ Try "how do I log an error?"', '❯ Try "how does very/long/path/fi…']) {
    assert.equal(isClaudeFreshSessionHint(row), true, row);
    assert.equal(hasEmptyClaudePromptOnScreen(screen(row), { freshSessionHint: true }), true, row);
  }
  for (const row of ["❯ Try fix lint errors", '❯ try "x"', '❯ Try "x" i jeszcze coś', '❯ Napisz: Try "x"', '  ❯ Try "x"', "❯ szkic"]) {
    assert.equal(hasEmptyClaudePromptOnScreen(screen(row), { freshSessionHint: true }), false, row);
  }
  // Podpowiedź zawinięta w dwa wiersze / bez ramki / dialog — dalej nie.
  assert.equal(hasEmptyClaudePromptOnScreen([FRAME, '❯ Try "how does a', '  b work?"', FRAME], { freshSessionHint: true }), false);
  assert.equal(hasEmptyClaudePromptOnScreen(["Czy zezwolić?", '❯ Try "x"', "  2. No"], { freshSessionHint: true }), false);
});

test("edytor na ekranie: wiersze między ramkami; dokładnie nasz tekst po złączeniu zawinięć", () => {
  const text = "Przeczytaj plik README.md i odpowiedz jednym zdaniem, o czym jest ten projekt oraz jakie ma główne moduły, a potem wypisz trzy najważniejsze ryzyka wdrożenia, każde w jednym krótkim punkcie.";
  assert.equal(text.length > 150, true);
  // Zawinięcie na spacji (Terminal: spacja na końcu wiersza albo na początku następnego, wcięcie 2).
  const cut = text.lastIndexOf(" ", 98);
  const wrapped = [FRAME, "❯ " + text.slice(0, cut + 1), "  " + text.slice(cut + 1), FRAME, FOOTER];
  assert.deepEqual(claudeEditorRowsOnScreen(wrapped), [" " + text.slice(0, cut + 1), "  " + text.slice(cut + 1)]);
  assert.equal(claudeEditorShowsOnScreen(wrapped, text), true);
  // Zawinięcie w środku słowa (bez spacji na złączeniu).
  const at = [...text].findIndex((ch, i) => i > 90 && ch !== " " && text[i - 1] !== " ");
  const mid = [FRAME, "❯ " + text.slice(0, at), "  " + text.slice(at), FRAME];
  assert.equal(claudeEditorShowsOnScreen(mid, text), true);
  // Jeden wiersz.
  assert.equal(claudeEditorShowsOnScreen([FRAME, "❯ krótki tekst", FRAME], "krótki tekst"), true);
  for (const [name, lines, expected] of [
    ["cudzy tekst", [FRAME, "❯ coś innego", FRAME], "krótki tekst"],
    ["nadmiar na końcu", [FRAME, "❯ krótki tekst!", FRAME], "krótki tekst"],
    ["brak końca", [FRAME, "❯ krótki", FRAME], "krótki tekst"],
    ["inna spacja wewnątrz wiersza", [FRAME, "❯ krótki  tekst", FRAME], "krótki tekst"],
    ["pusty wiersz w środku = nowa linia", [FRAME, "❯ krótki", "", "  tekst", FRAME], "krótki tekst"],
    ["zwinięta wklejka", [FRAME, "❯ [Pasted text #1 +3 lines]", FRAME], "krótki tekst"],
    ["brak dolnej ramki", [FRAME, "❯ krótki tekst"], "krótki tekst"],
    ["brak górnej ramki", ["x", "❯ krótki tekst", FRAME], "krótki tekst"],
    ["dialog niżej", [FRAME, "❯ krótki tekst", FRAME, "Czy zezwolić?", "❯ 1. Yes", "  2. No"], "krótki tekst"],
    ["pusty edytor", [FRAME, "❯", FRAME], "krótki tekst"],
    ["pusty oczekiwany", [FRAME, "❯", FRAME], ""],
  ] as const) assert.equal(claudeEditorShowsOnScreen(lines, expected), false, name);
  // Pusty wiersz na końcu = nasz Enter połknięty jako nowa linia wklejki (E2E 19.10, Claude Code 2.1.303).
  assert.equal(claudeEditorShowsOnScreen([FRAME, "❯ krótki tekst", "  ", FRAME], "krótki tekst"), true);
  assert.equal(claudeEditorShowsOnScreen([FRAME, "❯ " + text.slice(0, cut + 1), "  " + text.slice(cut + 1), "  ", FRAME, FOOTER], text), true);
  // Białe znaki na złączeniu w oczekiwanym tekście (dowolna liczba) się normalizują.
  assert.equal(claudeEditorShowsOnScreen([FRAME, "❯ ala ma", "  kota", FRAME], "ala ma   kota"), true);
});

/** Claude Code 2.1.347 z `-n` (sesja dnia Superagenta): nazwa sesji w górnej ramce edytora (E2E 16.12). */
const LABELED_TOP = "─".repeat(96) + " Superagent";
const BOTTOM = "─".repeat(107);
const AUTO_FOOTER = "  ⏵⏵ auto mode on (shift+tab to cycle)";

test("isClaudeEditorBorder: gołe „─” i „─” z etykietą na końcu albo pośrodku; sam tekst nigdy", () => {
  for (const line of [
    "───", "─".repeat(120), "  " + "─".repeat(30) + "  ", LABELED_TOP, "─".repeat(40) + " Superagent · 16.12",
    "─".repeat(40) + " moja-sesja_2.1 ", "─".repeat(20) + " Superagent " + "─".repeat(20), "───── Superagent ─────",
    "─".repeat(12) + " A", "─".repeat(30) + " Zażółć gęślą jaźń",
  ]) assert.equal(isClaudeEditorBorder(line), true, JSON.stringify(line));
  for (const line of [
    "", "──", "Superagent", "─ Superagent", "─── previous session tail (read-only) ───", "─── end of tail ───",
    "❯", "❯ " + "─".repeat(20), "─".repeat(20) + " ❯ 1. Yes", "x" + "─".repeat(20),
    "─".repeat(20) + " Superagent x" + "─".repeat(5), "─".repeat(20) + " " + "a".repeat(81), "╭" + "─".repeat(20) + "╮",
    "─".repeat(20) + " a│b", "─".repeat(20) + " Super\tagent", "─".repeat(20) + " ━━━", "━".repeat(20), "-".repeat(20),
    "─".repeat(20) + "Superagent", 42, null, undefined,
  ]) assert.equal(isClaudeEditorBorder(line), false, JSON.stringify(line));
});

test("ramka z nazwą sesji (Terminal.app): pusty edytor = pusty; szkic, dialog, wieloliniowy szkic i powłoka — nie", () => {
  // Dokładnie ekran z błędu 2.11.0 (sesja dnia w trybie auto).
  const empty = ["● Gotowe.", "", LABELED_TOP, "❯", BOTTOM, AUTO_FOOTER];
  assert.equal(hasEmptyClaudePromptOnScreen(empty), true);
  assert.equal(hasEmptyClaudePromptOnScreen(["x", LABELED_TOP, "❯ ", BOTTOM]), true, "spacja po ❯");
  assert.equal(hasEmptyClaudePromptOnScreen(["x", LABELED_TOP, "❯", "─".repeat(90) + " Superagent", AUTO_FOOTER]), true,
    "etykieta także w dolnej ramce");
  assert.equal(hasEmptyClaudePromptOnScreen(["x", "─".repeat(30) + " Superagent " + "─".repeat(30), "❯", BOTTOM]), true,
    "etykieta pośrodku");
  assert.deepEqual(claudeEditorRowsOnScreen(empty), [""]);
  for (const [name, lines] of [
    ["szkic", ["x", LABELED_TOP, "❯ coś wpisałem", BOTTOM, AUTO_FOOTER]],
    ["szkic wieloliniowy", ["x", LABELED_TOP, "❯ linia 1", "  linia 2", BOTTOM, AUTO_FOOTER]],
    ["pusty pierwszy wiersz wieloliniowego", ["x", LABELED_TOP, "❯", "", BOTTOM]],
    ["dialog uprawnień", ["x", LABELED_TOP, "Do you want to proceed?", "❯ 1. Yes", "  2. No", BOTTOM]],
    ["dialog bezpośrednio pod ramką", [LABELED_TOP, "❯ 1. Yes", "  2. No", BOTTOM]],
    ["prompt powłoki", ["Last login: Mon", "you@mac ~ % claude", "❯"]],
    ["prompt powłoki pod tekstem", ["Superagent", "❯", "Superagent"]],
    ["sam tekst zamiast ramki", ["x", "Superagent · 16.12", "❯", "Superagent"]],
    ["krótki ozdobnik z tekstem", ["─── previous session tail ───", "❯", "─── end of tail ───"]],
    ["brak dolnej ramki", ["x", LABELED_TOP, "❯"]],
  ] as const) assert.equal(hasEmptyClaudePromptOnScreen(lines), false, name);
  // Edytor pokazuje DOKŁADNIE nasz tekst (druga faza Entera) — także pod ramką z nazwą.
  assert.equal(claudeEditorShowsOnScreen(["x", LABELED_TOP, "❯ krótki tekst", BOTTOM, AUTO_FOOTER], "krótki tekst"), true);
  assert.equal(claudeEditorShowsOnScreen(["x", LABELED_TOP, "❯ krótki tekst!", BOTTOM], "krótki tekst"), false);
  assert.equal(claudeEditorShowsOnScreen(["x", LABELED_TOP, "Do you want to proceed?", "❯ 1. Yes", BOTTOM], "1. Yes"), false,
    "dialog nie jest edytorem");
});

test("ramka z nazwą sesji (bufor xterm): pusty edytor, nasz tekst i commander; szkic i dialog — nie", () => {
  const xterm = (rows: string[], cursorY: number): TerminalInputBuffer =>
    ({ baseY: 0, cursorY, getLine: (i) => (i >= 0 && i < rows.length ? plain(rows[i]) : undefined) });
  assert.equal(hasSingleLineClaudeInput(xterm([LABELED_TOP, "❯", BOTTOM, AUTO_FOOTER], 1)), true);
  assert.equal(hasSingleLineClaudeInput(xterm([LABELED_TOP, "❯ krótki tekst", BOTTOM], 1), "krótki tekst"), true);
  assert.equal(hasSingleLineClaudeInput(xterm([LABELED_TOP, "❯ szkic", BOTTOM], 1)), false, "szkic");
  assert.equal(hasSingleLineClaudeInput(xterm(["Do you want to proceed?", "❯ 1. Yes", "  2. No"], 1)), false, "dialog");
  assert.equal(hasSingleLineClaudeInput(xterm([LABELED_TOP, "❯ 1. Yes", "  2. No"], 1)), false, "dialog pod ramką");
  assert.equal(hasCommanderInput(xterm([LABELED_TOP, "❯ ala ma", "  kota", BOTTOM], 1), "ala ma kota"), true);
  assert.equal(hasCommanderInput(xterm([LABELED_TOP, "❯ ala ma", "  psa", BOTTOM], 1), "ala ma kota"), false);
  // Wiersz tablicy: etykieta ramki to nie ostatnia linia rozmowy.
  assert.equal(dockLastLine([AUTO_FOOTER, BOTTOM, "❯", LABELED_TOP, "● Gotowe."]), "● Gotowe.");
});
