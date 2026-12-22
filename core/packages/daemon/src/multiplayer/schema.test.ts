/** Multiplayer: schema of everything that arrives from the network (limits, unknown fields, bidi, chains). */
import test from "node:test";
import { readRemoteTask } from "./a2a-map";
import assert from "node:assert/strict";
import { ANSWER_MAX, ATTACHMENT_MAX, EXT_MP, EXT_OWN, EXT_SIG, MP_PROTOCOL, QUOTE_MAX } from "./constants";
import { compareVersions, needsUpdate, parsePairBody, parseSendMessage, protocolFromHeader, safeText, sanitizeAddress, sanitizeLogin,
  sanitizePeerRecord, SchemaError, scrubRemote } from "./schema";
import { KeySigner } from "./signer";

const meta = (over: Record<string, unknown> = {}) => ({ kind: "ask-person", senderTaskId: "mpo_1", ttlSeconds: 86400, returnContext: { hasReturnTo: false }, sentAt: 1, ...over });
const body = (msg: Record<string, unknown> = {}, extra: Record<string, unknown> = {}) => ({
  message: { messageId: "m1", role: "ROLE_USER", parts: [{ text: "Hello", mediaType: "text/plain" }], extensions: [EXT_MP, EXT_SIG],
    metadata: { [EXT_MP]: meta() }, ...msg },
  ...extra,
});
const bad = (b: unknown, field?: RegExp) => assert.throws(() => parseSendMessage(b), (e: unknown) => e instanceof SchemaError && (!field || field.test(e.field)));

test("valid request", () => {
  const v = parseSendMessage(body());
  assert.equal(v.quote, "Hello");
  assert.equal(v.meta.kind, "ask-person");
  assert.equal(v.attachment, null);
  assert.equal(v.meta.probe, false);
});

test("a probe (ask only for the task this messageId made) is true or absent", () => {
  assert.equal(parseSendMessage(body({ metadata: { [EXT_MP]: meta({ probe: true }) } })).meta.probe, true);
  bad(body({ metadata: { [EXT_MP]: meta({ probe: false }) } }), /probe/);
  bad(body({ metadata: { [EXT_MP]: meta({ probe: "yes" }) } }), /probe/);
});

test("note (protocol 2): only `update`, only on a request between people; any other value or any other new key is refused", () => {
  assert.equal(parseSendMessage(body()).meta.note, null);
  assert.equal(parseSendMessage(body({ metadata: { [EXT_MP]: meta({ note: "update" }) } })).meta.note, "update");
  assert.equal(parseSendMessage(body({ metadata: { [EXT_MP]: meta({ kind: "ask-agent", note: "update" }) } })).meta.note, null, "read but dropped off a question to the person");
  for (const v of ["Update", "upgrade", "", null, true, 1, { v: "update" }, ["update"]]) bad(body({ metadata: { [EXT_MP]: meta({ note: v }) } }), /metadata\.note/);
  bad(body({ metadata: { [EXT_MP]: meta({ notes: "update" }) } }), /^metadata$/);
  bad(body({ metadata: { [EXT_MP]: meta({ protocol: 2 }) } }), /^metadata$/);
  bad(body({ metadata: { [EXT_MP]: meta({ note: "update", hint: "x" }) } }), /^metadata$/);
  // An own-prompt never carries it.
  bad(body({ extensions: [EXT_MP, EXT_SIG, EXT_OWN], metadata: { [EXT_MP]: meta({ kind: "own-prompt", own: { sid: "sess_abcdefgh" }, note: "update" }) } }), /metadata\.note/);
});

test("protocol header: digits 1..999 only, anything else (absent included) reads as 1", () => {
  assert.equal(protocolFromHeader(undefined), 1);
  assert.equal(protocolFromHeader("2"), 2);
  assert.equal(protocolFromHeader("999"), 999);
  for (const v of ["", "0", "1000", "-2", "2.0", "x", " 2", ["2", "3"], 2]) assert.equal(protocolFromHeader(v), 1, JSON.stringify(v));
});

test("needsUpdate: a protocol said wins; without one, a version older than 1.1.0-beta.2 or unreadable needs an update there", () => {
  const k = KeySigner.generate().publicJwk();
  const pair = (over: Record<string, unknown>) => ({ key: k, state: "active" as const, ...over });
  assert.equal(needsUpdate(pair({ peerVersion: "1.1.0-beta.1" })), "they");
  assert.equal(needsUpdate(pair({ peerVersion: "1.0.0-beta.5+123" })), "they");
  assert.equal(needsUpdate(pair({ peerVersion: null })), null, "no version at all: no guess");
  assert.equal(needsUpdate(pair({ peerVersion: "dev-build" })), "they", "unreadable version");
  assert.equal(needsUpdate(pair({ peerVersion: "1.1.0-beta.2" })), null);
  assert.equal(needsUpdate(pair({ peerVersion: "1.1.0-beta.7" })), null);
  assert.equal(needsUpdate(pair({ peerVersion: "2.6.1" })), null);
  assert.equal(needsUpdate(pair({ peerVersion: "2.6.1+4021" })), null);
  // Once the Mac said its protocol (1 = no header, every build up to 2.6.1), the version kept since pairing no longer counts.
  assert.equal(needsUpdate(pair({ peerVersion: "1.1.0-beta.1", peerProtocol: 1 })), null);
  assert.equal(needsUpdate(pair({ peerVersion: "2.6.1", peerProtocol: 2 })), null);
  assert.equal(needsUpdate(pair({ peerVersion: "9.0.0", peerProtocol: 3, peerProtocolMin: MP_PROTOCOL + 1 })), "you");
  assert.equal(needsUpdate(pair({ peerVersion: "9.0.0", peerProtocol: 4, peerProtocolMin: 4 })), "you");
  // 2.10 speaks 3 (WP-SUPERAGENT-CC §5.1); MP_PROTOCOL_MIN stays 1, so a pair on protocol 1 is never held.
  assert.equal(needsUpdate(pair({ peerVersion: "9.0.0", peerProtocol: 3, peerProtocolMin: 3 })), null);
  assert.equal(needsUpdate(pair({ peerVersion: "9.0.0", peerProtocol: 3, peerProtocolMin: MP_PROTOCOL })), null);
  // Not a pair yet: nothing to say.
  assert.equal(needsUpdate({ key: null, state: "invited-out" }), null);
  assert.equal(needsUpdate(pair({ state: "invited-in", peerVersion: "1.1.0-beta.1" })), null);
  // The order the app uses (semantic versioning, build metadata ignored).
  assert.equal(compareVersions("1.1.0-beta.10", "1.1.0-beta.2"), 1);
  assert.equal(compareVersions("1.1.0", "1.1.0-beta.9"), 1);
  assert.equal(compareVersions("1.1.0-beta.2+7", "1.1.0-beta.2"), 0);
  assert.equal(compareVersions("1.1", "1.1.0"), null);
});

test("pair record: protocol numbers and the sealed expectation are optional; out of shape they are dropped", () => {
  const k = KeySigner.generate();
  const base = { peerId: "peer_0000000000000001", login: "a@example.test", displayName: "A", address: "https://a.example.ts.net:8443", key: k.publicJwk(),
    keyId: k.keyId(), state: "active", alwaysOpenQuestions: false, inviteId: null, createdAt: 1, updatedAt: 1, createdVia: "human" };
  const r = sanitizePeerRecord({ ...base, peerProtocol: 2, peerProtocolMin: 1 })!;
  assert.equal(r.peerProtocol, 2);
  assert.equal(r.peerProtocolMin, 1);
  for (const v of [0, 1000, 2.5, "2", null, -1]) {
    const x = sanitizePeerRecord({ ...base, peerProtocol: v, peerProtocolMin: v })!;
    assert.equal("peerProtocol" in x, false, String(v));
    assert.equal("peerProtocolMin" in x, false, String(v));
  }
  const seal = { v: 1, sealedAt: 5, sig: "A".repeat(86) };
  const out = { ...base, login: null, key: null, keyId: null, state: "invited-out", inviteId: "I".repeat(22), viaLink: true };
  assert.equal(sanitizePeerRecord({ ...out, expectKeyId: k.keyId(), expectSeal: seal })!.expectKeyId, k.keyId());
  assert.equal(sanitizePeerRecord({ ...out, expectKeyId: k.keyId() })!.expectKeyId, undefined, "no seal, no expectation");
  assert.equal(sanitizePeerRecord({ ...out, expectKeyId: "short", expectSeal: seal })!.expectKeyId, undefined);
  assert.equal(sanitizePeerRecord({ ...base, expectKeyId: k.keyId(), expectSeal: seal })!.expectKeyId, undefined, "only on an invite out");
});

test("unknown fields, server-owned ids and roles are refused", () => {
  bad(body({ extra: 1 }), /message/);
  bad(body({}, { metadata: {} }), /request/);
  bad(body({ contextId: "c" }), /contextId/);
  bad(body({ taskId: "t" }), /taskId/);
  bad(body({ role: "ROLE_AGENT" }), /role/);
  bad(body({ extensions: [EXT_MP] }), /extensions/);
  bad(body({ metadata: { [EXT_MP]: meta(), other: {} } }), /metadata/);
  bad(body({ metadata: { [EXT_MP]: meta({ extra: true }) } }), /metadata/);
  bad(body({ metadata: { [EXT_MP]: meta({ kind: "run-shell" }) } }), /kind/);
  bad(body({ parts: [{ text: "a", url: "https://x" }] }), /parts/);
});

test("limits: quote 4000 / 4001, attachment 256 KB / +1, two attachments", () => {
  assert.equal(parseSendMessage(body({ parts: [{ text: "a".repeat(QUOTE_MAX) }] })).quote.length, QUOTE_MAX);
  bad(body({ parts: [{ text: "a".repeat(QUOTE_MAX + 1) }] }), /parts\[0\]/);
  const raw = (n: number) => Buffer.alloc(n, 0x61).toString("base64");
  const okAtt = parseSendMessage(body({ parts: [{ text: "q" }, { raw: raw(ATTACHMENT_MAX), filename: "a.txt", mediaType: "text/plain" }] }));
  assert.equal(okAtt.attachment!.bytes, ATTACHMENT_MAX);
  bad(body({ parts: [{ text: "q" }, { raw: raw(ATTACHMENT_MAX + 1), filename: "a.txt", mediaType: "text/plain" }] }), /raw/);
  bad(body({ parts: [{ text: "q" }, { text: "d", mediaType: "text/x-diff" }, { text: "e", mediaType: "text/x-diff" }] }), /parts/);
  bad(body({ parts: [{ text: "q" }, { raw: Buffer.from([0xff, 0xfe, 0x00]).toString("base64"), filename: "b.bin", mediaType: "text/plain" }] }), /raw/);
  bad(body({ parts: [{ text: "q" }, { raw: raw(4), filename: "../x", mediaType: "text/plain" }] }), /filename/);
  bad(body({ parts: [{ text: "q" }, { raw: raw(4), filename: "x.png", mediaType: "image/png" }] }), /mediaType/);
  const diff = parseSendMessage(body({ parts: [{ text: "q" }, { text: "--- a\n+++ b\n", mediaType: "text/x-diff" }] }));
  assert.equal(diff.attachment!.filename, "changes.diff");
});

test("text: bidi overrides and control characters refused, NFC required", () => {
  bad(body({ parts: [{ text: "pay ‮redli" }] }), /parts\[0\]/);
  bad(body({ parts: [{ text: "a\u0007b" }] }), /parts\[0\]/);
  bad(body({ parts: [{ text: "é" }] }), /parts\[0\]/);
  assert.equal(parseSendMessage(body({ parts: [{ text: "line\n\tnext" }] })).quote, "line\n\tnext");
});

test("kinds and chains: review needs an attachment, depth 1..3 with one reference", () => {
  bad(body({ metadata: { [EXT_MP]: meta({ kind: "review-attachment" }) } }), /attachment-required/);
  const chain = (depth: number) => body({ referenceTaskIds: ["mpt_1"], metadata: { [EXT_MP]: meta({ chain: { depth } }) } });
  assert.equal(parseSendMessage(chain(3)).meta.chain!.depth, 3);
  bad(chain(4), /depth/);
  bad(body({ referenceTaskIds: ["mpt_1"] }), /chain/);
  bad(body({ referenceTaskIds: ["a", "b"], metadata: { [EXT_MP]: meta({ chain: { depth: 1 } }) } }), /referenceTaskIds/);
});

test("addresses, logins and pairing bodies", () => {
  assert.equal(sanitizeAddress("https://mac-b.tail1.ts.net:8443"), "https://mac-b.tail1.ts.net:8443");
  assert.equal(sanitizeAddress("https://mac-b.tail1.ts.net:8443/x"), null);
  assert.equal(sanitizeAddress("https://example.com:8443"), null);
  assert.equal(sanitizeAddress("http://mac-b.tail1.ts.net:8443"), null);
  assert.equal(sanitizeAddress("http://127.0.0.1:47970"), null);
  assert.equal(sanitizeAddress("http://127.0.0.1:47970", { sandbox: true }), "http://127.0.0.1:47970");
  assert.equal(sanitizeAddress("http://127.0.0.1:47823", { sandbox: true }), null);
  assert.equal(sanitizeLogin("someone@example.test"), "someone@example.test");
  assert.equal(sanitizeLogin("x".repeat(129)), null);
  assert.equal(sanitizeLogin("a b"), null);
  const key = KeySigner.generate().publicJwk();
  const p = parsePairBody({ v: 1, displayName: "B", address: "https://b.example.ts.net:8443", key, invite: "A".repeat(22) });
  assert.equal(p.displayName, "B");
  assert.throws(() => parsePairBody({ v: 1, displayName: "B", address: "https://b.example.ts.net:8443", key, invite: "A".repeat(22), admin: true }));
  assert.throws(() => parsePairBody({ v: 1, displayName: "B", address: "https://b.example.ts.net:8443", key: { ...key, x: "AA" }, invite: "A".repeat(22) }));
});

// ── one list of unsafe characters for every text from another person ──

/** Every code point of the list (C0 except \n and \t, which only multi-line fields allow). */
function unsafeCodePoints(): number[] {
  const out: number[] = [];
  const range = (a: number, b: number) => { for (let c = a; c <= b; c++) out.push(c); };
  range(0x00, 0x08); range(0x0b, 0x1f); range(0x7f, 0x9f); out.push(0x061c); range(0x200b, 0x200f); range(0x2028, 0x202e);
  range(0x2060, 0x2069); out.push(0xfeff); range(0xe0000, 0xe007f);
  return out;
}

const SEND_META = { [EXT_MP]: { kind: "ask-person", senderTaskId: "mpo_x", ttlSeconds: 86400, returnContext: { hasReturnTo: false }, sentAt: 1 } };
const question = (text: string) => parseSendMessage({ message: { messageId: "m1", role: "ROLE_USER", parts: [{ text }], extensions: [EXT_MP, EXT_SIG], metadata: SEND_META } });
const pairKey = KeySigner.generate().publicJwk();
const name = (displayName: string) => parsePairBody({ v: 1, displayName, address: "https://nora.example.ts.net:8443", key: pairKey, invite: "I".repeat(22) });
const answerIn = (text: string) => safeText(text, ANSWER_MAX, "text");

test("unsafe characters: every code point of the list is refused on the way in, in all three fields (prompt, name, answer)", () => {
  const fields: [string, (t: string) => unknown][] = [["question", question], ["name", name], ["answer", answerIn]];
  let checked = 0;
  for (const cp of unsafeCodePoints()) {
    const ch = String.fromCodePoint(cp);
    for (const [label, f] of fields) {
      assert.throws(() => f(`ok${ch}ok`), (e: unknown) => e instanceof SchemaError, `${label}: U+${cp.toString(16).toUpperCase().padStart(4, "0")} must be refused`);
      checked++;
    }
  }
  assert.equal(checked, unsafeCodePoints().length * 3);
  // An escape sequence (colour change in a terminal) is refused too.
  for (const [label, f] of fields) assert.throws(() => f("before \u001b[31m red"), SchemaError, `${label}: ESC [ 31 m`);
  // Multi-line fields keep \n and \t; single-line ones do not.
  assert.doesNotThrow(() => question("line one\nline\ttwo"));
  assert.doesNotThrow(() => answerIn("line one\nline\ttwo"));
  assert.throws(() => name("Nora\nSam"), SchemaError);
  // Plain text in other scripts passes.
  for (const [, f] of fields) assert.doesNotThrow(() => f("Zażółć gęślą jaźń · مرحبا · 你好"));
});

// The sender reads two texts of the other person back from the network: the answer (below, through readRemoteTask) and
// the decline reason (flow-units.test.ts, through the sender queue). A question and a name only ever arrive through
// parseSendMessage and parsePairBody, which refuse every character of the list (the test above).
test("unsafe characters: the answer the sender reads back from the other Mac has every one of them replaced by U+FFFD", () => {
  for (const cp of unsafeCodePoints()) {
    const ch = String.fromCodePoint(cp);
    const view = readRemoteTask({ id: "mpt_1", contextId: "c", status: { state: "TASK_STATE_COMPLETED" }, artifacts: [{ artifactId: "a", name: "answer",
      parts: [{ text: `ok${ch}ok` }] }] });
    assert.equal(view?.answer?.text, "ok\ufffdok", `answer U+${cp.toString(16).toUpperCase()}`);
  }
  const esc = readRemoteTask({ id: "mpt_1", contextId: "c", status: { state: "TASK_STATE_COMPLETED" }, artifacts: [{ artifactId: "a", name: "answer",
    parts: [{ text: "a\u001b[31mb\nc\td" }] }] });
  assert.equal(esc?.answer?.text, "a\ufffd[31mb\nc\td", "ESC [ 31 m neutralised; a multi-line answer keeps \\n and \\t");
  assert.equal(scrubRemote("a\nb", { singleLine: true }), "a\ufffdb");
});

test("pair body: the link secret is taken only on `pair` and only in its one shape; a version without links refuses the field", () => {
  const key = KeySigner.generate().publicJwk();
  const base = { v: 1, displayName: "Sam", address: "https://sam.example.ts.net:8443", key, invite: "I".repeat(22), version: "1.1.0" };
  assert.equal(parsePairBody({ ...base, link: "t".repeat(43) }, { link: true }).link, "t".repeat(43));
  assert.equal(parsePairBody(base, { link: true }).link, undefined);
  assert.throws(() => parsePairBody({ ...base, link: "t".repeat(43) }), SchemaError, "without the link option (pair/accept, an older version) the field is refused");
  for (const v of ["t".repeat(42), "t".repeat(44), 42, null, "t".repeat(42) + "\u0000"]) assert.throws(() => parsePairBody({ ...base, link: v }, { link: true }), SchemaError);
});
