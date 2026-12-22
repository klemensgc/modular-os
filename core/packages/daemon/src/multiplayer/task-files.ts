/** Multiplayer: files handed to agents, `multiplayer/files/<taskId>/` (directory 0700, files 0600). The prompt names
 *  them; the agent reads them with its own tools. Names are fixed by code (`request.md`), never taken from the other
 *  side. */
import { join } from "node:path";
import { FILES_DIR } from "./constants";
import { ensurePrivateDir, writeTextAtomic } from "./fsx";

const SAFE_ID = /^mp[a-z]_[0-9a-f]{24}$/;

export class TaskFiles {
  constructor(private readonly root: string) {}

  dirOf(taskId: string): string {
    if (!SAFE_ID.test(taskId)) throw new Error("bad task id");
    return join(this.root, FILES_DIR, taskId);
  }

  async write(taskId: string, name: string, text: string): Promise<string> {
    await ensurePrivateDir(join(this.root, FILES_DIR));
    const dir = this.dirOf(taskId);
    await ensurePrivateDir(dir);
    const path = join(dir, name);
    await writeTextAtomic(path, text);
    return path;
  }
}
