/** Multiplayer 3.0: before pairs with other people are taken away, everything they left on this Mac is copied to
 *  `archive-2.x/` next to the live files (directories 0700, files 0600). The copy is complete or it does not appear: it
 *  is made in a working folder and renamed at the end. An earlier copy is never overwritten. */
import { randomBytes } from "node:crypto";
import { chmod, copyFile, lstat, mkdir, readdir, rename, rm } from "node:fs/promises";
import { basename, join } from "node:path";
import { FILES, FILES_DIR } from "./constants";

export const ARCHIVE_DIR = "archive-2.x";

const statOf = (p: string) => lstat(p).catch(() => null);

/** Plain files and folders only (a link is left out). */
async function copyInto(from: string, dir: string): Promise<void> {
  const st = await statOf(from);
  const to = join(dir, basename(from));
  if (st?.isFile()) {
    await copyFile(from, to);
    await chmod(to, 0o600);
  } else if (st?.isDirectory()) {
    await mkdir(to, { mode: 0o700 });
    for (const n of await readdir(from)) await copyInto(join(from, n), to);
  }
}

/** Copies the people's files of `dir`; returns the name of the copy. Throws when anything could not be copied. */
export async function archivePeopleFiles(dir: string): Promise<string> {
  const work = join(dir, `.archive-${randomBytes(6).toString("hex")}`);
  try {
    await mkdir(work, { mode: 0o700 });
    for (const n of [FILES.peers, FILES.inbox, FILES.outbox, FILES.links, FILES_DIR]) await copyInto(join(dir, n), work);
    for (let i = 1; ; i++) {
      const name = i === 1 ? ARCHIVE_DIR : `${ARCHIVE_DIR}-${i}`;
      if (await statOf(join(dir, name))) continue;
      await rename(work, join(dir, name));
      return name;
    }
  } catch (e) {
    await rm(work, { recursive: true, force: true });
    throw e;
  }
}
