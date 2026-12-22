import test from "node:test";
import assert from "node:assert/strict";
import { looksPrivate, projectName } from "./glauka-prompts-sources";

test("projectName: ostatni człon katalogu, worktree jako repo/nazwa", () => {
  assert.equal(projectName("/w/modularos/.wt/galeria"), "modularos/galeria");
  assert.equal(projectName("/w/shop/"), "shop");
  assert.equal(projectName(null), "unknown");
});

test("szlif 13: looksPrivate nie łapie systemowego /private/tmp i /private/var macOS, łapie słowo w ścieżce projektu", () => {
  assert.equal(looksPrivate("/private/tmp/mo-x/work/landing"), false);
  assert.equal(looksPrivate("/private/var/folders/ab/T/work/docs"), false);
  assert.equal(looksPrivate("/private/tmp/mo-x/work/private-notes"), true);
  assert.equal(looksPrivate("/Users/a/Desktop/private-notes"), true);
  assert.equal(looksPrivate("/Users/a/finance/q3"), true);
  assert.equal(looksPrivate("/private"), true);
});
