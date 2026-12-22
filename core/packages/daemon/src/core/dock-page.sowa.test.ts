/** Sowa na tablicy od 3.0: rysuje się i reaguje, ale nie ma rozmowy (pola, mikrofonu, dymka ani zapytań do superagenta), także w pokazie.
 *  Bez przeglądarki: tekst strony i wycięte funkcje w `vm`. */
import test from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";
import { DOCK_PAGE_HTML } from "./dock-page";

const HTML = DOCK_PAGE_HTML;
function mainScript(): string {
  const found = [...HTML.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)].map((m) => m[2]!).filter((b) => b.includes('var BUILD = "__MC_DOCK_BUILD__"'));
  assert.equal(found.length, 1, "dokładnie jeden skrypt z BUILD");
  return found[0]!;
}
/** Funkcja w zasięgu skryptu strony, do pasującej klamry. */
function fn(name: string): string {
  const src = mainScript(), a = src.indexOf(`  function ${name}(`);
  assert.ok(a > 0, name);
  let depth = 0;
  for (let i = src.indexOf("{", a); i < src.length; i++) {
    if (src[i] === "{") depth++;
    else if (src[i] === "}" && --depth === 0) return src.slice(a, i + 1);
  }
  throw new Error(`niedomknięta ${name}`);
}

test("sowa bez rozmowy: żadnego pola, mikrofonu, dymka ani trasy superagenta, także w pokazie", () => {
  for (const s of ["/api/superagent/session", "owlAsk", "petAsk", "demoOwl", "pet-bub", 'id="pill"', "p-mic", "pw-in", "data-pact", "Your Superagent", "Talk to the pet", "persona", "/api/glauka/did"]) {
    assert.equal(HTML.includes(s), false, s);
  }
  assert.match(HTML, /<div id="pet">\s*<canvas id="pet-c"[^>]*><\/canvas>\s*<\/div>/, "w widoku sowy jest tylko sowa");
  assert.doesNotThrow(() => new vm.Script(mainScript()));
});

test("medalion: z sową nie ma do kogo mówić, z czatem i przy karcie startu tak", () => {
  const mute = (pet: boolean, spawn: unknown) => vm.runInNewContext(`${fn("medMute")}; medMute()`, { petActive: () => pet, spawnCur: spawn });
  assert.deepEqual([mute(true, null), mute(true, {}), mute(false, null)], [true, false, false]);
  assert.match(fn("medDown"), /if \(medMute\(\) && !rec && !dtake\) \{ medTapDown = false; return; \}/);
  assert.match(fn("medHint"), /petActive\(\)/, "bez dymka „Hold to talk”");
});

test("transkrypcja, która przyszła po przejściu na sowę, przepada; karty dostają swoją", () => {
  const got: string[] = [];
  const ctx = { petActive: () => true, askTranscript: (t: string) => got.push(`ask:${t}`), spawnText: (t: string) => got.push(`task:${t}`), $: () => { throw new Error("pole czatu"); } };
  vm.runInNewContext(`${fn("voiceText")}; voiceText("chat", null, "a"); voiceText("ask", "r", "b"); voiceText("task", null, "c")`, ctx);
  assert.deepEqual(got, ["ask:b", "task:c"]);
});
