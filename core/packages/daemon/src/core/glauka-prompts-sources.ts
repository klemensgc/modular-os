/** Nazwa projektu z katalogu pracy i rozpoznanie projektu prywatnego (karty agentów, dziennik, historia pracy). */
/** Nazwa projektu: ostatni człon katalogu (worktree `.wt/<x>` → nazwa repo/x). */
export function projectName(cwd: string | null): string {
  if (!cwd) return "unknown";
  const parts = cwd.replace(/\/+$/, "").split("/").filter(Boolean);
  const wt = parts.lastIndexOf(".wt");
  if (wt > 0 && parts[wt + 1]) return `${parts[wt - 1]}/${parts[wt + 1]}`.slice(0, 80);
  return (parts[parts.length - 1] ?? "unknown").slice(0, 80);
}

export const PRIVATE_WORDS = ["private", "personal", "prywatne", "finance", "finanse", "secret"];
/** Szlif 13: systemowy korzeń macOS `/private/tmp`, `/private/var`, `/private/etc` (realpath katalogów tymczasowych) nie jest
 *  „prywatnym projektem” — bez tego każdy projekt w katalogu tymczasowym wypadał ze zbioru po cichu. */
export function looksPrivate(path: string): boolean {
  const p = path.toLowerCase().replace(/^\/private(?=\/(?:tmp|var|etc)(?:\/|$))/, "");
  return PRIVATE_WORDS.some((w) => p.includes(w));
}
