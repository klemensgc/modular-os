/** WP-SUPERAGENT-CC §16.3 (U-T6) · sowa strony tablicy pisze do sesji dnia Superagenta (`POST /api/superagent/session {from:"owl"}`)
 *  i czeka na `lastReply` (`GET` co 2 s, najwyżej 5 min, do `lastReplyAt` > chwili wysłania). Bez przeglądarki: tekst strony i wycięte
 *  funkcje sowy uruchomione w `vm` z atrapą zegara, `postJ` i `fetch`. */
import test from "node:test";
import assert from "node:assert/strict";
import vm from "node:vm";
import { DOCK_PAGE_HTML } from "./dock-page";

const HTML = DOCK_PAGE_HTML;

function mainScript(): string {
  const found = [...HTML.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)].map((m) => m[2]).filter((b) => b.includes('var BUILD = "__MC_DOCK_BUILD__"'));
  assert.equal(found.length, 1, "dokładnie jeden skrypt z BUILD");
  return found[0];
}
/** Blok sowy: od `var OWL_POLL_MS` do końca `owlSeen`. */
function owlBlock(): string {
  const src = mainScript();
  const a = src.indexOf("  var OWL_POLL_MS = "), b = src.indexOf("  function owlSeen(", a);
  assert.ok(a > 0 && b > a, "blok sowy");
  let depth = 0;
  for (let i = src.indexOf("{", b); i < src.length; i++) {
    if (src[i] === "{") depth++;
    else if (src[i] === "}" && --depth === 0) return src.slice(a, i + 1);
  }
  throw new Error("niedomknięty owlSeen");
}

type Said = { kind: string; text: string };
function harness() {
  let now = 1_000_000;
  const timers: { at: number; fn: () => void; id: number }[] = [];
  let seq = 0;
  const posts: { path: string; body: unknown }[] = [];
  const gets: string[] = [];
  const said: Said[] = [];
  const errs: string[] = [];
  let postReply: [number, unknown] = [200, { ok: true, result: "sent" }];
  let session: Record<string, unknown> = { ok: true, lastReply: null, lastReplyAt: null };
  let postDone: ((st: number, j: unknown) => void) | null = null;
  const ctx: Record<string, unknown> = {
    Date: { now: () => now },
    isFinite,
    setTimeout: (fn: () => void, ms: number) => { const id = ++seq; timers.push({ at: now + ms, fn, id }); return id; },
    clearTimeout: (id: number) => { const i = timers.findIndex((t) => t.id === id); if (i >= 0) timers.splice(i, 1); },
    postJ: (path: string, body: unknown, done: (st: number, j: unknown) => void) => { posts.push({ path, body }); postDone = done; },
    fetch: (path: string, init: { headers?: Record<string, string> }) => {
      gets.push(path + "|" + (init && init.headers ? init.headers["X-MC-Dock"] : ""));
      const body = JSON.parse(JSON.stringify(session));
      return Promise.resolve({ json: () => Promise.resolve(body) });
    },
    petSay: (m: Said) => { said.push({ kind: m.kind, text: m.text }); },
    petErr: (t: string) => { errs.push(t); },
    petHold: () => undefined,
    petFadeLater: () => undefined,
    pwSendState: () => undefined,
    mbusy: false,
    pex: { you: "x", msg: null },
  };
  vm.createContext(ctx);
  vm.runInContext(owlBlock(), ctx);
  const flush = () => new Promise<void>((r) => setImmediate(r));
  return {
    ctx, posts, gets, said, errs,
    setPost(st: number, j: unknown) { postReply = [st, j]; },
    setSession(s: Record<string, unknown>) { session = s; },
    answerPost() { const d = postDone; postDone = null; d?.(postReply[0], postReply[1]); },
    async advance(ms: number) {
      const end = now + ms;
      for (;;) {
        timers.sort((a, b) => a.at - b.at);
        const t = timers[0];
        if (!t || t.at > end) break;
        timers.shift();
        now = t.at;
        t.fn();
        await flush(); await flush();
      }
      now = end;
    },
    now: () => now,
    pending: () => timers.length,
  };
}

test("U-T6: strona bez persony, wątku rozmowy, /api/glauka/did i bloku CONV; skrypt się parsuje", () => {
  const src = mainScript();
  for (const s of ["persona", "conversationId", "/api/glauka/did", "convAsk", "__moSay", "CONFIRM_WORDS", 'id="cv"']) {
    assert.equal(HTML.includes(s), false, s);
  }
  // CONV: the conversation's state object (the threads ambient has its own Float32Array CONV, outside the board's script)
  assert.equal(/\bCONV\b/.test(src), false, "CONV");
  assert.doesNotThrow(() => new vm.Script(src));
  // the owl's message goes to the session of the day, never to the planner
  assert.match(src, /postJ\("\/api\/superagent\/session", \{ from: "owl", text: text \}/);
  assert.match(src, /var OWL_POLL_MS = 2000, OWL_WAIT_MS = 300000/);
  assert.match(src, /function petAsk\(text\) \{[\s\S]*?owlAsk\(text\);\n  \}/);
  assert.ok(!/function petAsk\(text\) \{[^]*?requestPlan\(text[^]*?\n  \}\n/.test(src.slice(src.indexOf("function petAsk("), src.indexOf("function owlStop("))), "sowa nie woła planera");
});

test("U-T6: wysyłka → odpytywanie GET co 2 s → lastReply w dymku dopiero po lastReplyAt > chwili wysłania", async () => {
  const h = harness();
  vm.runInContext('owlAsk("What did we do today?")', h.ctx);
  assert.deepEqual(JSON.parse(JSON.stringify(h.posts)), [{ path: "/api/superagent/session", body: { from: "owl", text: "What did we do today?" } }]);
  assert.equal(h.ctx.mbusy, true);
  const sentAt = h.now();
  h.answerPost();
  assert.equal(h.ctx.mbusy, false);
  assert.equal(h.said.at(-1)!.text, "Sent to your Superagent.");
  // an older reply (before the send) is not the answer
  h.setSession({ ok: true, lastReply: "old line", lastReplyAt: sentAt - 1 });
  await h.advance(1999);
  assert.equal(h.gets.length, 0, "pierwsze odpytanie po 2 s");
  await h.advance(1);
  assert.deepEqual(h.gets, ["/api/superagent/session|1"]);
  await h.advance(2000);
  assert.equal(h.gets.length, 2);
  assert.ok(!h.said.some((s) => s.text === "old line"), "stara odpowiedź nie trafia do dymku");
  h.setSession({ ok: true, lastReply: "We shipped the brief.", lastReplyAt: h.now() + 1 });
  await h.advance(2000);
  assert.deepEqual(h.said.at(-1), { kind: "text", text: "We shipped the brief." });
  assert.equal(h.pending(), 0, "po odpowiedzi koniec odpytywania");
  await h.advance(10_000);
  assert.equal(h.gets.length, 3);
});

test("U-T6: po 5 min bez odpowiedzi sowa przestaje pytać; odmowa usługi = jedno zdanie, bez odpytywania", async () => {
  const h = harness();
  vm.runInContext('owlAsk("hi")', h.ctx);
  h.answerPost();
  await h.advance(300_000);
  const n = h.gets.length;
  assert.ok(n >= 149 && n <= 150, String(n));
  assert.equal(h.pending(), 0, "koniec po 5 min");
  assert.match(h.said.at(-1)!.text, /No answer yet/);
  await h.advance(60_000);
  assert.equal(h.gets.length, n);

  const r = harness();
  r.setPost(409, { ok: false, error: "needs-you" });
  vm.runInContext('owlAsk("hi")', r.ctx);
  r.answerPost();
  assert.deepEqual(r.errs, ["Your Superagent is waiting for you in its window."]);
  await r.advance(10_000);
  assert.equal(r.gets.length, 0);
  const u = harness();
  u.setPost(-1, null);
  vm.runInContext('owlAsk("hi")', u.ctx);
  u.answerPost();
  assert.deepEqual(u.errs, ["modularOS is not reachable. Nothing was sent."]);
});

test("U-T6: zamknięty dymek (petClear) zatrzymuje odpytywanie", async () => {
  const h = harness();
  vm.runInContext('owlAsk("hi")', h.ctx);
  h.answerPost();
  await h.advance(2000);
  assert.equal(h.gets.length, 1);
  vm.runInContext("owlStop()", h.ctx);
  await h.advance(20_000);
  assert.equal(h.gets.length, 1);
  assert.match(mainScript(), /function petClear\(\) \{ clearTimeout\(pexFadeT\); pexFadeT = 0; owlStop\(\);/);
});
