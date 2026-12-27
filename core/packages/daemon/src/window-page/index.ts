/// <reference path="../core/assets.d.ts" />
/** Strona pełnego okna (`GET /window`, WP-OKNO.md): jeden dokument ze wszystkim w środku, bez żądań po
 *  zasoby. Skrypt (`app.ts`) buduje wtyczka `embedWindow` z `esbuild.config.mjs`. Importuje ją wyłącznie `daemon.ts`:
 *  wtyczka Obsidiana bundluje `dock-server.ts` bez tej wtyczki budowy. */
import { createHash } from "node:crypto";
import script from "mc:window-js";
import html from "./page.html.txt";
import css from "./page.css.txt";
import owl18 from "./owl-18.png";
import owl36 from "./owl-36.png";
import interTight from "../core/assets/inter-tight.ttf";

const base64 = (b: Uint8Array) => Buffer.from(b.buffer, b.byteOffset, b.byteLength).toString("base64");
/** Krój i sowa: pierwsza klatka `Pets/glauka/spritesheet.webp` z apps/macos, zmniejszona do 18 × 27 punktów i dwa razy tyle, bo
 *  przeglądarka na Linuksie zmniejsza obraz z postrzępionym brzegiem. */
const assets = `@font-face{font-family:"Inter Tight";font-weight:100 900;src:url(data:font/ttf;base64,${base64(interTight)}) format("truetype")}
:root{--owl:image-set(url(data:image/png;base64,${base64(owl18)}) 1x,url(data:image/png;base64,${base64(owl36)}) 2x)}`;

// Funkcja zamiast tekstu: `$&` w skrypcie albo stylu nie jest wtedy wzorcem podstawienia.
export const WINDOW_HTML: string = html
  .replace("/*style*/", () => `${assets}\n${css}`)
  .replace("/*script*/", () => script);

/** Skrypt wchodzi skrótem treści: dopisany do strony obcy skrypt nie ruszy. Style siedzą w tym samym dokumencie. */
export const WINDOW_CSP: string = [
  "default-src 'none'", `script-src 'sha256-${createHash("sha256").update(script).digest("base64")}'`,
  "style-src 'unsafe-inline'", "font-src data:", "img-src data:", "connect-src 'self'",
  "base-uri 'none'", "form-action 'none'", "frame-ancestors 'none'",
].join("; ");
