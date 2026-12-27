import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { Script } from "node:vm";
import { WINDOW_CSP, WINDOW_HTML } from "./index";

const scripts = [...WINDOW_HTML.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]!);

test("strona okna: jeden skrypt, zgodny ze skrótem w Content-Security-Policy", () => {
  assert.equal(scripts.length, 1);
  new Script(scripts[0]!);
  const sha = createHash("sha256").update(scripts[0]!).digest("base64");
  assert.ok(WINDOW_CSP.includes(`script-src 'sha256-${sha}'`));
  assert.ok(!/script-src[^;]*unsafe/.test(WINDOW_CSP));
});

test("strona okna: krój w środku, żadnego zasobu spoza dokumentu", () => {
  assert.ok(WINDOW_HTML.includes('@font-face{font-family:"Inter Tight"'));
  assert.ok(!WINDOW_HTML.includes("/*style*/") && !WINDOW_HTML.includes("/*script*/"));
  assert.ok(!/<(?:link|iframe)\b|\ssrc=["']?(?!data:)|url\((?!data:)|@import/i.test(WINDOW_HTML.replace(scripts[0]!, "")));
});
