/** Jedna kolejność wykrywania dla usługi, ustawień i doctor. Własne bins.codex obsługuje
 *  wywołujący. Dopiero po PATH i po pierwszym uruchomieniu Codexa sprawdzamy pakiety macOS. */
import { execFile } from "node:child_process";
import { constants } from "node:fs";
import { access, lstat, realpath, stat } from "node:fs/promises";
import { join } from "node:path";
import { plistPathDirs } from "./launchd";

export async function isExecutableFile(path: string): Promise<boolean> {
  try {
    await access(path, constants.X_OK);
    return (await stat(path)).isFile();
  } catch { return false; }
}

const DESKTOP = [
  "/Applications/Codex.app/Contents/Resources/codex",
  "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
] as const;

async function signedCodex(path: string): Promise<boolean> {
  if (await realpath(path) !== path) return false;
  return new Promise<boolean>((resolve) => {
    const requirement = 'anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2" and identifier "codex"';
    execFile("/usr/bin/codesign", ["--verify", "--strict", "-R=" + requirement, path],
      { timeout: 5000, maxBuffer: 4096 }, (err) => resolve(!err));
  });
}

export async function codexDefaultBin(home: string, probes: {
  executable?: typeof isExecutableFile; desktop?: boolean; signed?: typeof signedCodex; initialized?: () => Promise<boolean>;
} = {}): Promise<string | null> {
  const executable = probes.executable ?? isExecutableFile;
  for (const dir of plistPathDirs(home)) {
    const path = join(dir, "codex");
    if (await executable(path)) return path;
  }
  if (!(probes.desktop ?? process.platform === "darwin")) return null;
  const initialized = probes.initialized ?? (async () => (await lstat(join(home, ".codex"))).isDirectory());
  if (!await initialized().catch(() => false)) return null;
  for (const path of DESKTOP) {
    if (!await executable(path)) continue;
    if (await (probes.signed ?? signedCodex)(path).catch(() => false)) return path;
  }
  return null;
}
