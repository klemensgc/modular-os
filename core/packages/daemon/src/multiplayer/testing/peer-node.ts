/** Two-instance trial: one Multiplayer node as its own process (bundled by `two-instances.mjs`).
 *
 *  Real core and flow (entrance server, signatures, stores, journal, local routes), with stand-ins only where a real
 *  Mac is needed: the host (sessions, InputService that checks and spends grants, transcripts) is a FakeFlowHost whose
 *  state is kept in `<dir>/lab-host.json` so it survives a restart, and the supervisor frame is sent by the node
 *  itself. With `keyPolicy: "supervisor-only"` the node also hands its core the installation key the way the app does
 *  (frame `multiplayer.key` before the state frame, from `appJwk` held only in memory); no key file is used. The clock is `Date.now() + offset`; the trial moves the offset of every node together. Control routes
 *  `/lab/*` and the real local routes `/api/multiplayer/*` share the node's local port (127.0.0.1 only). */
import { readFileSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { join } from "node:path";
import type { PeerInfo } from "../../core/peer-guard";
import { MultiplayerCore } from "../core";
import { MultiplayerFlow } from "../flow";
import { LocalRoutes } from "../local-routes";
import { FakeFlowHost } from "./fake-flow-host";
import { buildSendBody } from "../outbox-runner";
import { EXEC_CONFIRM_GRACE_MS } from "../constants";
import { sanitizeVersion } from "../schema";
import type { OutboundTask } from "../types";

export { startFakeServe } from "./fake-serve";

export interface NodeOptions {
  name: string; dir: string; localPort: number; peerPort: number; serves: Record<string, number>; offset: number;
  /** Tailscale login of this node (two nodes with one login are two Macs of one person). */
  login?: string;
  /** Where the installation key comes from (default: the file, as in every older scenario). */
  keyPolicy?: "supervisor-only" | "file-ok";
  /** Private JWK given like the app gives it (with `keyPolicy: "supervisor-only"`). */
  appJwk?: Record<string, string>;
}

export async function runNode(o: NodeOptions): Promise<void> {
  let offset = o.offset;
  const now = () => Date.now() + offset;
  const address = `https://${o.name}.example.ts.net:8443`;
  // The app version comes the way the app gives it to the real service (`MC_APP_VERSION`, see `multiplayerCoreOptions`).
  const version = sanitizeVersion(process.env.MC_APP_VERSION) ?? "0.0.0-trial";
  const core = new MultiplayerCore({ dir: join(o.dir, "multiplayer"), peerPort: o.peerPort, sandbox: true, keyPolicy: o.keyPolicy ?? "file-ok", version, now, tickMs: 100,
    liveTimings: { hbMs: 500, silenceMs: 4000, reconnectMs: 100 },
    connect: (a) => ({ protocol: "http:", host: "127.0.0.1", port: o.serves[a] ?? 1 }) });
  const host = new FakeFlowHost();
  const hostFile = join(o.dir, "lab-host.json");
  try {
    const saved = JSON.parse(readFileSync(hostFile, "utf8")) as { sessions: FakeFlowHost["sessionList"]; transcripts: [string, unknown[]][] };
    host.sessionList = saved.sessions;
    host.transcripts = new Map(saved.transcripts);
  } catch { /* first start */ }
  const save = () => writeFileSync(hostFile, JSON.stringify({ sessions: host.sessionList, transcripts: [...host.transcripts] }), { mode: 0o600 });
  const realSend = host.send.bind(host);
  host.send = async (r) => { const out = await realSend(r); save(); return out; };
  // `hold` keeps the pause before the second look at an unconfirmed send open (a restart or a stop lands inside it).
  let hold: Promise<void> | null = null, release: () => void = () => {};
  host.sleep = async (ms?: number) => {
    if (hold && (ms ?? 0) >= EXEC_CONFIRM_GRACE_MS) await hold;
    await new Promise<void>((r) => setTimeout(r, Math.min(ms ?? 0, 200)));
  };
  host.onTyped = () => save();
  const flow = new MultiplayerFlow(core, host, { now, tapMs: 100 });
  host.grants = flow.grants;
  const routes = new LocalRoutes(core, now);
  flow.install(routes);
  // The caller of the local routes: the app process by default, as in the real app; a scenario switches it to another
  // human, an agent or an unidentified caller with /lab/who.
  let who: PeerInfo = { pid: 1, kind: "human", supervisor: true };
  let n = 1;
  const frame = (enabled: boolean) => core.acceptFrame({ t: "multiplayer.state", v: 1, n: n++, enabled, selfAddress: address, displayName: o.name.toUpperCase(),
    selfLogin: o.login ?? `${o.name}@example.test` });
  if (o.appJwk) await core.acceptKey({ t: "multiplayer.key", v: 1, jwk: o.appJwk });
  const keyed = core.keyPolicy === "file-ok" || core.keyFromApp;
  if (keyed) await core.init();
  await frame(true);
  if (keyed) await flow.start();

  const srv = createServer((req, res) => {
    const url = new URL(req.url ?? "/", "http://127.0.0.1");
    if (url.pathname.startsWith("/api/multiplayer/")) { void routes.handle(req, res, url, async () => ({ ...who })); return; }
    const chunks: Buffer[] = [];
    req.on("data", (c: Buffer) => chunks.push(c));
    req.on("end", async () => {
      let b: Record<string, any> = {};
      try { b = chunks.length ? JSON.parse(Buffer.concat(chunks).toString("utf8")) : {}; } catch { /* empty */ }
      const out = (status: number, body: unknown) => { res.writeHead(status, { "content-type": "application/json" }); res.end(JSON.stringify(body)); };
      try {
        switch (url.pathname) {
          case "/lab/state": return out(200, { inbox: core.store.listInbound(), outbox: core.store.listOutbound(), peers: core.trust.list(),
            sends: host.sends, keyId: core.signer?.keyId() ?? null, gate: core.gateStatus, now: now(), keyFromApp: core.keyFromApp });
          case "/lab/session": host.addSession(b as never); save(); return out(200, { ok: true });
          case "/lab/remove-session": host.removeSession(String(b.sid)); save(); return out(200, { ok: true });
          case "/lab/refuse": host.refuse = Array.isArray(b.reasons) ? b.reasons.map(String) : []; return out(200, { ok: true });
          // The terminal and its hook: whether the hook confirms a send, when the prompt lands in the transcript, and
          // whether the pause before the second look is held open (`hold: false` lets it go).
          case "/lab/typing": {
            host.confirm = b.confirm === undefined ? true : (b.confirm as boolean | null);
            host.typing = typeof b.typing === "number" ? b.typing : b.typing === "never" ? "never" : null;
            if (b.hold === true && !hold) hold = new Promise<void>((r) => { release = r; });
            if (b.hold === false && hold) { hold = null; release(); }
            return out(200, { ok: true });
          }
          case "/lab/reply": host.reply(String(b.sid), String(b.text)); save(); return out(200, { ok: true });
          case "/lab/tool": {
            const n = Math.min(Number(b.repeat) || 1, 10_000);
            for (let i = 0; i < n; i++) host.tool(String(b.sid), String(b.name), (b.input ?? {}) as Record<string, unknown>, b.result as never);
            save(); return out(200, { ok: true });
          }
          case "/lab/human-prompt": host.humanPrompt(String(b.sid), String(b.text)); save(); return out(200, { ok: true });
          case "/lab/live": return out(200, { view: b.id ? core.watcher?.view(String(b.id), Number(b.after) || 0) ?? null : null,
            streams: core.hub?.openStreams ?? 0, events: b.inId ? core.hub?.events(String(b.inId)) ?? [] : [], epoch: core.hub?.epoch ?? null,
            interrupts: host.interrupts, watcher: core.watcher !== null });
          case "/lab/stop": host.stop(String(b.sid), b.failed === true); return out(200, { ok: true });
          case "/lab/who": who = b as PeerInfo; return out(200, { ok: true });
          // Stage 1c helpers: journal text, the `mpControl` trail, listing our tasks at another node, and an own-prompt
          // built by hand (a node that tries to send one without the role or without being the same person).
          case "/lab/journal": { await core.journal.flush(); const { readdirSync } = await import("node:fs");
            return out(200, { text: readdirSync(join(o.dir, "multiplayer")).filter((f) => f.startsWith("log-")).map((f) => readFileSync(join(o.dir, "multiplayer", f), "utf8")).join("") }); }
          case "/lab/control": return out(200, { control: flow.controlOf(String(b.sid)) });
          case "/lab/raw-own": {
            const p = core.trust.list().find((x) => x.address === String(b.to));
            if (!p?.key) return out(404, { error: "no-pair" });
            const t = { id: "mpo_lab", kind: "own-prompt", quote: String(b.text), messageId: `mpm_${Date.now().toString(16).padStart(24, "0")}`, ownSid: String(b.sid),
              referenceTaskIds: [], depth: 0, returnTo: null, attachment: null } as unknown as OutboundTask;
            return out(200, { result: await core.client.send(p.address, p.key, buildSendBody(t, now() - (Number(b.ageMs) || 0)), { own: true }) });
          }
          // A question between people as 2.x sends it, signed like any other request.
          case "/lab/raw-question": {
            const p = core.trust.list().find((x) => x.address === String(b.to));
            if (!p?.key) return out(404, { error: "no-pair" });
            const t = { id: "mpo_lab_raw", kind: "ask-person", quote: String(b.quote), messageId: `mpm_${Date.now().toString(16).padStart(24, "0")}`,
              referenceTaskIds: [], depth: 0, returnTo: null, attachment: null } as unknown as OutboundTask;
            return out(200, { result: await core.client.send(p.address, p.key, buildSendBody(t, now())) });
          }
          case "/lab/offset": offset = Number(b.offset) || 0; return out(200, { ok: true });
          case "/lab/tick": await core.tick(); return out(200, { ok: true });
          case "/lab/enable": await frame(b.on === true); return out(200, { gate: core.gateStatus });
          default: return out(404, { error: "unknown" });
        }
      } catch (e) { return out(500, { error: String((e as Error).message) }); }
    });
  });
  await new Promise<void>((r) => srv.listen(o.localPort, "127.0.0.1", () => r()));
  process.stdout.write(JSON.stringify({ ready: true, name: o.name, pid: process.pid }) + "\n");
  const stop = async () => {
    srv.closeAllConnections?.();
    srv.close();
    flow.stop();
    await core.close();
    process.exit(0);
  };
  process.on("SIGTERM", () => { void stop(); });
  process.on("SIGINT", () => { void stop(); });
}

if (process.env.MP_TRIAL_NODE) {
  void runNode(JSON.parse(process.env.MP_TRIAL_NODE) as NodeOptions).catch((e) => { process.stderr.write(String(e) + "\n"); process.exit(1); });
}
