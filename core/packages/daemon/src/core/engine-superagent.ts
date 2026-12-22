/** Rozmowa superagenta silnika (WP-3.0 §7): jedyny odczyt silnika w usłudze. Z `app.json` bierze wyłącznie
 *  `superagent.session`, i tylko gdy rozmowa jest otwarta, a plik świeży. Potrzebna do `modularos-app start`: agenta
 *  w projekcie zaczyna superagent, nie każda sesja. Każdy błąd, brak pliku albo stary zapis = null (odmowa). */
import { open } from "node:fs/promises";
import { join } from "node:path";

/** Silnik odświeża `at` co 30 s; starszy plik = silnik nie działa. */
export const ENGINE_FRESH_MS = 90_000;
const FILE_MAX = 1024 * 1024;

export const engineAppFile = (home: string): string => join(home, "Library", "Application Support", "modularos-engine", "app.json");

export async function engineSuperagentSid(home: string, now: number = Date.now()): Promise<string | null> {
  try {
    const f = await open(engineAppFile(home), "r");
    let text: string;
    try {
      const st = await f.stat();
      if (!st.isFile() || st.size > FILE_MAX) return null;
      text = await f.readFile("utf8");
    } finally { await f.close(); }
    const o = JSON.parse(text) as { v?: unknown; at?: unknown; superagent?: { open?: unknown; session?: unknown } | null } | null;
    const at = typeof o?.at === "string" ? Date.parse(o.at) : NaN;
    if (o?.v !== 1 || !(Math.abs(now - at) <= ENGINE_FRESH_MS) || o.superagent?.open !== true) return null;
    const sid = o.superagent.session;
    return typeof sid === "string" && sid ? sid : null;
  } catch { return null; }
}
