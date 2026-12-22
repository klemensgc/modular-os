import { lstat, readdir, unlink } from "node:fs/promises";
import { join } from "node:path";

/** Folder dawnego przewodnika i sesji dnia Superagenta (`~/modularOS-guide`, do 2.14.x). Dziś nic go nie zakłada, ale
 *  rozmowy z niego zostały na dysku: usługa dalej poznaje je po nazwie i nie zaczyna w nim agentów. */
export const GUIDE_FOLDER = "modularOS-guide";

/** Kopie zrzutów ekranu, które do 2.14.x czytała w tym folderze sesja dnia (`.modularos/look/<n>.png|txt`). Sprzątała
 *  je tamta sesja; dziś robi to raz start usługi, żeby zrzut nie został na dysku na zawsze. Nigdy przez dowiązanie. */
export async function removeOldLookFiles(home: string): Promise<void> {
  let dir = join(home, GUIDE_FOLDER);
  try {
    for (const part of ["", ".modularos", "look"]) {
      dir = join(dir, part);
      if (!(await lstat(dir)).isDirectory()) return;
    }
    for (const n of await readdir(dir)) if (/^\d{1,9}\.(png|txt)$/.test(n)) await unlink(join(dir, n)).catch(() => undefined);
  } catch { /* brak folderu = nic do sprzątnięcia */ }
}
