/** Różnice między macOS a Linuksem, których potrzebuje więcej niż jeden plik usługi. */
import { execFile } from "node:child_process";
import { userInfo } from "node:os";
import { basename } from "node:path";

export const LINUX = process.platform === "linux";

export const LSOF = LINUX ? "/usr/bin/lsof" : "/usr/sbin/lsof";

/** Kto trzyma te pliki otwarte: plik → proces. null = nie udało się sprawdzić (to nie znaczy „nikt”). */
export function openFiles(files: readonly string[]): Promise<Map<string, number> | null> {
  if (!files.length) return Promise.resolve(new Map());
  return new Promise((resolve) => {
    execFile(LSOF, ["-w", "-nP", "-F", "pn", "--", ...files], { timeout: 5000, killSignal: "SIGKILL", encoding: "utf8", maxBuffer: 4 * 1024 * 1024 }, (err, out) => {
      // Kod 1 = któregoś pliku nikt nie trzyma; reszta wyniku jest dobra.
      if (err && (err as { code?: unknown }).code !== 1) return resolve(null);
      const held = new Map<string, number>();
      let pid = 0;
      for (const l of String(out).split("\n")) {
        if (l[0] === "p") pid = Number(l.slice(1));
        else if (l[0] === "n" && !held.has(l.slice(1))) held.set(l.slice(1), pid);
      }
      resolve(held);
    });
  });
}

/** Powłoki, które rozumieją skrypty usługi (fish i podobne nie). */
const POSIX_SHELLS = new Set(["bash", "zsh", "sh", "dash", "ksh"]);

/** Powłoka logowania i jej przełączniki. macOS: zawsze zsh. Linux: powłoka konta, zapas bash; `-i`, bo narzędzia
 *  dopisują tam PATH do `.bashrc`, a on bez trybu interaktywnego kończy się w pierwszych wierszach. */
export function loginShell(platform: string = process.platform, account: () => string | null = () => userInfo().shell): { path: string; flags: string } {
  if (platform !== "linux") return { path: "/bin/zsh", flags: "-lc" };
  let own: string | null = null;
  try { own = account(); } catch { /* konto bez wpisu */ }
  const ok = !!own && own.startsWith("/") && POSIX_SHELLS.has(basename(own));
  return { path: ok ? own! : "/bin/bash", flags: "-ilc" };
}
