/** Multiplayer 3.0, the first start after 2.x: pairs with other people go away once, with a copy; the person's own Macs
 *  stay as they were. Files as 2.14 left them, cores like the real service (key as the app's frame). */
import test, { type TestContext } from "node:test";
import assert from "node:assert/strict";
import { generateKeyPairSync } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { MultiplayerCore } from "./core";
import { sealOwnGrant, sealPair } from "./own-seal";
import { KeySigner, signerFromJwk } from "./signer";
import { mintHumanApproval } from "./trust-store";
import type { PeerRecord } from "./types";

const ME = "ann@example.test", TOM = "tom@example.test";
const APP = { pid: 1, kind: "human", supervisor: true } as const;
type Jwk = { kty: string; crv: string; x: string; y: string; d: string };

interface Lab { dir: string; jwk: Jwk; core(o?: { login?: string | null; enabled?: boolean }): Promise<MultiplayerCore>; put(peers: PeerRecord[]): Promise<void>; read(f: string): any }
function lab(t: TestContext, o: { connect?: (a: string) => { protocol: "http:"; host: string; port: number } } = {}): Lab {
  const root = mkdtempSync(join(tmpdir(), "mp-retire-")), dir = join(root, "multiplayer");
  mkdirSync(dir, { mode: 0o700 });
  const k = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ format: "jwk" }) as Jwk;
  const jwk = { kty: k.kty, crv: k.crv, x: k.x, y: k.y, d: k.d };
  const open: MultiplayerCore[] = [];
  t.after(async () => { for (const c of open) await c.close(); rmSync(root, { recursive: true, force: true }); });
  const write = (f: string, v: unknown) => writeFileSync(join(dir, f), JSON.stringify(v), { mode: 0o600 });
  return {
    dir, jwk, read: (f) => JSON.parse(readFileSync(join(dir, f), "utf8")),
    async put(peers) {
      const self = signerFromJwk(jwk)!;
      write("peers.json", { v: 1, peers: await Promise.all(peers.map(async (p) => ({ ...p, pairSeal: await sealPair(self, p, 1), ...(p.role === "own" ? { ownGrant: await sealOwnGrant(self, p, 1) } : {}) }))) });
      write("links.json", { v: 1, links: [] });
    },
    async core(f = {}) {
      const core = new MultiplayerCore({ dir, peerPort: 0, sandbox: true, keyPolicy: "supervisor-only", version: "3.0.0", tickMs: 0,
        connect: o.connect ?? (() => ({ protocol: "http:", host: "127.0.0.1", port: 1 })) });
      open.push(core);
      assert.equal(await core.acceptKey({ t: "multiplayer.key", v: 1, jwk }), "ok");
      await core.acceptFrame({ t: "multiplayer.state", v: 1, n: 1, enabled: f.enabled !== false, selfAddress: "https://mac.example.ts.net:8443", displayName: "MAC",
        ...(f.login === null ? {} : { selfLogin: f.login ?? ME }) });
      return core;
    },
  };
}
let n = 0;
function rec(login: string | null, name: string, extra: Partial<PeerRecord> = {}): PeerRecord {
  const k = KeySigner.generate();
  return { peerId: `peer_${String(++n).padStart(16, "0")}`, login, displayName: name, address: `https://m${n}.example.ts.net:8443`, key: k.publicJwk(), keyId: k.keyId(),
    state: "active", alwaysOpenQuestions: false, inviteId: null, createdAt: 1, updatedAt: 1, createdVia: "human", ...extra };
}
const copies = (dir: string) => readdirSync(dir).filter((f) => f.includes("archive"));

test("people go once, own Macs stay: a full copy in archive-2.x (0700/0600), the links file gone, a second start does nothing", async (t) => {
  const l = lab(t);
  const own = rec(ME, "Mini"), tom = rec(TOM, "Tom Reed"), waiting = rec(TOM, "Tom's other Mac", { state: "invited-in", createdAt: Date.now(), updatedAt: Date.now() });
  await l.put([own, tom, waiting]);
  mkdirSync(join(l.dir, "files"), { mode: 0o755 });
  writeFileSync(join(l.dir, "files", "a.txt"), "attachment", { mode: 0o644 });
  let core = await l.core();
  assert.deepEqual(core.trust.list().map((p) => p.peerId), [own.peerId]);
  assert.equal(core.trust.byId(own.peerId)!.state, "active");
  assert.equal(core.gateStatus, "listening", "an own Mac is left: the entrance opens");
  assert.equal(core.store.config().peopleRetired, true);
  assert.deepEqual(copies(l.dir), ["archive-2.x"]);
  const arch = join(l.dir, "archive-2.x");
  assert.deepEqual(l.read("archive-2.x/peers.json").peers.map((p: PeerRecord) => p.displayName), ["Mini", "Tom Reed", "Tom's other Mac"]);
  assert.ok(existsSync(join(arch, "links.json")) && !existsSync(join(l.dir, "links.json")));
  assert.equal(readFileSync(join(arch, "files", "a.txt"), "utf8"), "attachment");
  const mode = (p: string) => statSync(p).mode & 0o777;
  assert.deepEqual([mode(arch), mode(join(arch, "files")), mode(join(arch, "peers.json")), mode(join(arch, "files", "a.txt"))], [0o700, 0o700, 0o600, 0o600]);
  await core.close();
  assert.deepEqual(l.read("peers.json").peers.map((p: PeerRecord) => p.peerId), [own.peerId], "on disk too");
  core = await l.core();
  assert.deepEqual([core.trust.list().length, copies(l.dir)], [1, ["archive-2.x"]], "nothing left to do");
});

test("an unknown account of this Mac, or a copy that cannot be made: nothing is taken away; the next start tries again", async (t) => {
  const l = lab(t);
  await l.put([rec(TOM, "Tom Reed")]);
  let core = await l.core({ login: null });
  assert.deepEqual([core.trust.list().length, copies(l.dir)], [1, []], "no account yet: it waits");
  await core.close();
  // A copy that fails: a file of the pairs that cannot be read.
  mkdirSync(join(l.dir, "files"));
  writeFileSync(join(l.dir, "files", "a.txt"), "x", { mode: 0o000 });
  core = await l.core();
  assert.deepEqual([core.trust.list().length, copies(l.dir), core.store.config().peopleRetired], [1, [], undefined], "no copy, no removal, no half copy left");
  assert.ok(existsSync(join(l.dir, "links.json")));
  await core.close();
  rmSync(join(l.dir, "files"), { recursive: true });
  core = await l.core();
  assert.deepEqual([core.trust.list().length, copies(l.dir)], [0, ["archive-2.x"]]);
});

test("a Mac with the role `own` stays also under another account name", async (t) => {
  const l = lab(t);
  await l.put([rec("ann.other@example.test", "Studio", { role: "own" }), rec(TOM, "Tom Reed")]);
  assert.deepEqual((await l.core()).trust.list().map((p) => p.displayName), ["Studio"]);
});

test("no pair left: the entrance stays closed, also after a restart, until the switch goes off and on or a new Mac is invited", async (t) => {
  for (const how of ["switch", "invite"] as const) {
    const l = lab(t);
    await l.put([rec(TOM, "Tom Reed")]);
    let core = await l.core();
    assert.deepEqual([core.enabled, core.gateStatus, core.store.config().entranceHeld], [true, "off", true]);
    await core.close();
    core = await l.core();
    assert.equal(core.gateStatus, "off", "held after a restart");
    if (how === "switch") {
      const frame = (k: number, enabled: boolean) => core.acceptFrame({ t: "multiplayer.state", v: 1, n: k, enabled, selfAddress: "https://mac.example.ts.net:8443", displayName: "MAC", selfLogin: ME });
      await frame(2, false);
      await frame(3, true);
    } else {
      const to = "https://mini.example.ts.net:8443";
      await core.invite(mintHumanApproval(APP, "invite", to, Date.now(), { sealed: true })!, { address: to, displayName: "Mini" });
    }
    assert.deepEqual([core.gateStatus, core.store.config().entranceHeld ?? null], ["listening", null], how);
  }
});

test("the other person's Mac gets the ordinary disconnect notice, sent at the next tick", async (t) => {
  const seen: string[] = [];
  const srv = (await import("node:http")).createServer((q, s) => { seen.push(`${q.method} ${q.url}`); s.writeHead(404).end("{}"); });
  await new Promise<void>((r) => srv.listen(0, "127.0.0.1", () => r()));
  t.after(() => srv.close());
  const l = lab(t, { connect: () => ({ protocol: "http:", host: "127.0.0.1", port: (srv.address() as { port: number }).port }) });
  await l.put([rec(ME, "Mini"), rec(TOM, "Tom Reed")]);
  const core = await l.core();
  assert.equal(core.trust.removals().filter((r) => r.byeOwedUntil).length, 1);
  await core.tick();
  await core.byes;
  assert.deepEqual(seen.filter((x) => x.endsWith("/bye")).length, 1, seen.join(", "));
  assert.equal(core.trust.removals().filter((r) => r.byeOwedUntil).length, 0);
});
