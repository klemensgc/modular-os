/** Pole `permissionMode` w poleceniu `spawn` (host-protocol, 2.11.0): `auto` od usługi (start z „+” i `modularos start`)
 *  = claude `--permission-mode auto`, codex preset piaskownicy; inna wartość = tryb zwykły. Nigdy pominięcie uprawnień. */
import test from "node:test";
import assert from "node:assert/strict";
import { PluginDockHost, type HostSessionLike, type HostTrackerLike, type HostViewLike } from "./dock-host";
import { buildSpawnCommand, type SpawnCommandOptions } from "./projects-model";

const SID = "8c1e0000-1111-4222-8333-000000000001";

class Session implements HostSessionLike {
  name: string;
  destroyed = false;
  cwd: string | null = "/v";
  skillName: string | null = null;
  glyph = "circle";
  _lastStdoutAt = 5;
  _dockInputRevision = 0;
  claudeSessionId: string | null = null;
  _claudeLaunchAt: number | null = null;
  projectId?: string | null;
  writes: string[] = [];
  draft = "";
  process: { pid?: number; stdin: { writable: boolean; write(d: string, cb?: (e?: Error | null) => void): boolean } | null };
  terminal = { buffer: { active: {
    baseY: 0, cursorY: 2,
    getLine: (i: number) => {
      const text = ["output", "─────", `❯${this.draft ? " " + this.draft : ""}`, "─────"][i];
      return text === undefined ? undefined : { isWrapped: false, translateToString: () => text };
    },
  } } };
  constructor(public id: number) {
    this.name = `zsh ${id}`;
    const self = this;
    this.process = { pid: 100 + id, stdin: { writable: true, write(d: string, cb?: (e?: Error | null) => void) {
      self.writes.push(d);
      if (d !== "\r") self.draft = d.replace(/^\x1b\[200~|\x1b\[201~$/g, "");
      cb?.(null);
      return true;
    } } };
  }
}

class View implements HostViewLike<Session> {
  sessions: Session[] = [];
  activeSession: Session | null = null;
  aiProvider: "claude" | "codex" = "claude";
  tracker = { track: () => undefined };
  spawnOpts: SpawnCommandOptions[] = [];
  constructor(public viewNo: number) {}
  createSession(name?: string) { const s = new Session(50 + this.sessions.length); if (name) s.name = name; this.sessions.push(s); return s; }
  buildAgentCmd(sid?: string) { return `claude -r ${sid}`; }
  buildSpawnCmd(o: SpawnCommandOptions) { this.spawnOpts.push(o); return buildSpawnCommand(o); }
  switchTo(s: Session) { this.activeSession = s; }
}

function makeHost(v: View) {
  const tracker: HostTrackerLike<Session> = { getTracked: () => undefined, getStatus: () => undefined, dismiss: () => undefined, readRecentLines: () => [] };
  return new PluginDockHost<Session, View, string>({
    vaultPath: "/v", leaves: () => [{ leaf: "leaf0", view: v }], ensureLeaf: async () => undefined, revealLeaf: () => undefined,
    tracker: () => tracker, glyph: () => "", bringAppToFront: () => undefined, echoMs: 5, resumeDelayMs: 5, attachDelayMs: 5,
    spawnDelayMs: 5, pid: 42, instanceId: "i1", now: () => 1,
  });
}

async function spawnWith(provider: "claude" | "codex", permissionMode: unknown): Promise<string> {
  const v = new View(1);
  const host = makeHost(v);
  const req = { spawnId: "s_0123abcd", cwd: "/Users/u/acme", provider, sessionId: provider === "claude" ? SID : null,
    prompt: "fix the totals", name: "Acme", projectId: "p_1a2b3c4d", ...(permissionMode !== undefined ? { permissionMode } : {}) };
  const r = await host.openSpawn(req as never);
  assert.equal(r.ok, true);
  await new Promise((done) => setTimeout(done, 20));
  return v.sessions[0]!.writes[0]!;
}

test("openSpawn z permissionMode: auto od usługi (start z „+”) = claude --permission-mode auto, bez pomijania uprawnień", async () => {
  const cmd = await spawnWith("claude", "auto");
  assert.equal(cmd, `claude --permission-mode auto --session-id ${SID} -n 'Acme' 'fix the totals'\r`);
  assert.doesNotMatch(cmd, /--dangerously-skip-permissions|bypassPermissions|dontAsk/);
});

test("openSpawn codex z permissionMode: auto = preset piaskownicy, nigdy bypass", async () => {
  const cmd = await spawnWith("codex", "auto");
  assert.equal(cmd, `codex --sandbox workspace-write --ask-for-approval on-request 'fix the totals'\r`);
  assert.doesNotMatch(cmd, /dangerously|--yolo|danger-full-access|--full-auto/);
});

test("openSpawn bez pola albo z inną wartością = tryb zwykły (jak dotąd)", async () => {
  for (const m of [undefined, "bypassPermissions", "manual", "dontAsk", true]) {
    const cmd = await spawnWith("claude", m);
    assert.equal(cmd, `claude --session-id ${SID} -n 'Acme' 'fix the totals'\r`, String(m));
  }
  assert.equal(await spawnWith("codex", "yolo"), `codex 'fix the totals'\r`);
});
