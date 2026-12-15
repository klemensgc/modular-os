/** Sowa na telefonie: rodzaje koperty furtki. WP-SUPERAGENT-CC §16.2 (2.10.0, jeden mózg).
 *
 *  - `brief.get {since?}` → jeden akapit: co się stało od ostatniego otwarcia strony, złożony z kart agentów i archiwum pracy
 *    (te same, z których korzysta Mac). Zawsze `source:"cards"`, bez modelu. Skrót wejścia równy poprzedniemu = odpowiedź
 *    z pamięci.
 *  - `glauka.ask {text}` → wpis `[from the phone] …` do sesji dnia Superagenta na Macu (`SuperagentSession.fromPhone`):
 *    tylko do żywej, potwierdzonej sesji w trybie `default`/`plan`, wołający `superagent` z `foreign` (obca tura R5).
 *    Telefon nie otwiera okna, nie wznawia sesji i niczego nie wysuwa na Macu. Odpowiedź sesji wraca w `state.get`
 *    (`glauka.session.lastReply` z hooka `Stop`, po masce). Błędy: 409 `no-session` | `needs-you` | `busy` |
 *    `unsafe-mode` | `mode-unknown`, 429 `rate-limited`, 400 `bad-text`, 503 `unavailable`.
 *  - `glauka.draft`, `glauka.send`, `glauka.discard` nie istnieją (kolejka szkiców zniknęła): furtka odpowiada jak na
 *    nieznany rodzaj.
 *
 *  Każdy tekst wracający na telefon idzie przez maskę sekretów. Furtka (sesja konta + podpis urządzenia) i limity na
 *  urządzenie przed wszystkim. */
import { createHash } from "node:crypto";
import { validCommanderPrompt } from "@mc/shared";
import type { CardView } from "../core/agent-card";
import type { PhoneSessionView, RemoteGlauka } from "../core/glauka-phone-core";
import { hasHiddenChars } from "../core/hidden-chars";
import type { WorkEntry } from "../core/work-archive";
import type { RemoteCoreApi } from "../dock-core";
import type { RemoteAudit } from "./audit";
import { RemoteCallError, type CallContext, type RemoteGate } from "./gate";
import { BRIEF_PER_MIN, BRIEF_SINCE_MAX_MS, GLAUKA_ASK_PER_MIN, KeyedWindows } from "./limits";
import { maskLine, slimRow, visibleRow } from "./slim";

const BRIEF_ROWS = 12;
const BRIEF_WORK = 5;
/** Kody odmowy trasy sesji, które telefon dostaje bez zmian (§16.5). */
const ASK_REFUSALS = new Set(["no-session", "needs-you", "busy", "unsafe-mode", "mode-unknown"]);

/** Karta agenta Glauki na telefonie: pola karty po masce, stan czytania i chwila „as of”. */
export interface PhoneCard { state: string; behind: number; at: number | null; topic: string; goal: string; now: string; done: string[]; asks: string }

export function phoneCardView(v: CardView | null): PhoneCard | null {
  if (!v) return null;
  const c = v.card;
  return { state: v.state, behind: Math.max(0, Math.floor(v.behind || 0)), at: c && typeof c.at === "number" && c.at > 0 ? c.at : null,
    topic: maskLine(c?.topic ?? "", 55), goal: maskLine(c?.goal ?? "", 160), now: maskLine(c?.now ?? "", 160),
    done: (c?.done ?? []).slice(0, 5).map((x) => maskLine(x, 120)).filter(Boolean), asks: maskLine(c?.wants ?? "", 200) };
}

interface BriefItem { id: string; name: string; group: string; line: string; card: PhoneCard | null }
/** Brief telefonu: zawsze z kart, bez modelu (§16.2). */
export interface PhoneBrief { text: string; at: number; source: "cards" }

/** Brief złożony z kart, bez modelu: czekający, skończeni, pracujący, zamknięte wpisy archiwum. */
export function cardsBrief(items: readonly BriefItem[], work: readonly WorkEntry[], lang: "pl" | "en"): string {
  const pl = lang === "pl";
  const out: string[] = [];
  const tail = (s: string) => (s ? `: ${s.replace(/[.\s]+$/, "")}` : "");
  for (const a of items.filter((x) => x.group === "needs").slice(0, 2)) out.push(pl ? `${a.name} czeka na Ciebie${tail(a.card?.asks || a.line)}.` : `${a.name} is waiting for you${tail(a.card?.asks || a.line)}.`);
  for (const a of items.filter((x) => x.group === "done").slice(0, 2)) out.push(pl ? `${a.name}: gotowe${tail(a.card?.topic || a.line)}.` : `${a.name} finished${tail(a.card?.topic || a.line)}.`);
  const working = items.filter((x) => x.group === "working");
  if (working.length === 1) out.push(pl ? `${working[0].name} pracuje${tail(working[0].card?.now || working[0].line)}.` : `${working[0].name} is working${tail(working[0].card?.now || working[0].line)}.`);
  else if (working.length > 1) out.push(pl ? `Pracuje ${working.length} agentów.` : `${working.length} agents are working.`);
  const closed = work[0];
  if (closed) out.push(pl ? `Zamknięta sesja: ${maskLine(closed.title, 80)}.` : `Closed session: ${maskLine(closed.title, 80)}.`);
  if (!out.length) return pl ? "Od ostatniego razu nic się nie zmieniło." : "Nothing changed since you last looked.";
  return maskLine(out.join(" "), 400);
}

type LogFn = (event: string, fields?: Record<string, string | number | boolean | null>) => void;

export interface GlaukaPhoneOptions {
  gate: RemoteGate;
  core: () => RemoteCoreApi | null;
  /** Przelicz stan telefonu po wpisie (długie odpytywanie budzi się od razu). */
  poke: () => void;
  audit?: RemoteAudit | null;
  log?: LogFn;
  now?: () => number;
}

/** Sesja dnia na telefonie: stan i ostatnia odpowiedź po masce (`maskLine(…, 200)`). */
export function phoneSessionView(v: PhoneSessionView | null): { talk: boolean; session: { state: string; lastReply: string | null; lastReplyAt: number | null } | null } {
  if (!v) return { talk: false, session: null };
  const s = v.session;
  return { talk: v.talk === true, session: s ? { state: String(s.state), lastReply: s.lastReply ? maskLine(s.lastReply, 200) || null : null,
    lastReplyAt: typeof s.lastReplyAt === "number" ? s.lastReplyAt : null } : null };
}

/** Stan sowy w `state.get`: czy pytanie dojdzie do sesji dnia i ostatnia odpowiedź (zmiana budzi długie odpytywanie). */
export function glaukaState(c: RemoteCoreApi | null): ReturnType<typeof phoneSessionView> | null {
  const g = safe(() => c?.glauka?.() ?? null, null);
  if (!g) return null;
  return phoneSessionView(safe(() => g.session(), null));
}

function safe<T>(fn: () => T, fallback: T): T { try { return fn(); } catch { return fallback; } }

/** Rejestruje rodzaje sowy w furtce; zwraca sprzątanie (pamięć briefu). `briefCalls` = wywołania modelu briefu (zawsze 0). */
export function installGlaukaPhone(o: GlaukaPhoneOptions): { close(): void; briefCalls(): number } {
  const now = o.now ?? Date.now;
  const glauka = (): { c: RemoteCoreApi; g: RemoteGlauka } => {
    const c = safe(() => o.core(), null);
    if (!c) throw new RemoteCallError(503, "unavailable");
    const g = safe(() => c.glauka?.() ?? null, null);
    if (!g) throw new RemoteCallError(503, "unavailable");
    return { c, g };
  };
  const windows = { brief: new KeyedWindows(BRIEF_PER_MIN, 60_000), ask: new KeyedWindows(GLAUKA_ASK_PER_MIN, 60_000) };
  const take = (w: KeyedWindows, ctx: CallContext) => {
    const win = w.get(ctx.device.id);
    const wait = win.retryAfter(now());
    if (wait > 0) throw new RemoteCallError(429, "rate-limited", { retryAfterMs: wait });
    win.add(now());
  };
  const audit = (ctx: CallContext, kind: string, outcome: string, reason: string | null, len: number | null = null) =>
    o.audit?.write({ ts: now(), ev: "glauka", device: ctx.device.id, kind, outcome, reason, len });

  // ── pytanie do sesji dnia ──
  o.gate.registerKind("glauka.ask", async (ctx) => {
    take(windows.ask, ctx);
    const b = ctx.body;
    if (typeof b.text !== "string") throw new RemoteCallError(400, "bad-text");
    const text = b.text.trim().replace(/\r\n?/g, "\n");
    if (!text || text.length > 4000 || !validCommanderPrompt(text) || hasHiddenChars(text)) throw new RemoteCallError(400, "bad-text");
    const { g } = glauka();
    let r: { status: number; body: Record<string, unknown> };
    try { r = await g.ask(text); } catch { audit(ctx, "ask", "error", "unavailable", text.length); throw new RemoteCallError(503, "unavailable"); }
    const code = typeof r.body.error === "string" ? r.body.error : "";
    if (r.status !== 200 || r.body.ok !== true) {
      audit(ctx, "ask", "refused", code || String(r.status), text.length);
      if (r.status === 429 || code === "rate-limit" || code === "rate-limited") {
        const wait = typeof r.body.retryAfterMs === "number" ? r.body.retryAfterMs : 1000;
        throw new RemoteCallError(429, "rate-limited", { retryAfterMs: wait });
      }
      if (ASK_REFUSALS.has(code)) throw new RemoteCallError(409, code);
      if (r.status === 400) throw new RemoteCallError(400, "bad-text");
      throw new RemoteCallError(503, "unavailable");
    }
    audit(ctx, "ask", "sent", null, text.length);
    o.poke();
    const lang = safe(() => g.lang(), "en" as const);
    const sentAt = typeof r.body.sentAt === "number" ? r.body.sentAt : now();
    const view = phoneSessionView(safe(() => g.session(), null));
    return { reply: { say: "Sent to your Superagent.", lang }, sentAt, session: view.session };
  });

  // ── brief z kart ──
  let cached: { digest: string; brief: PhoneBrief } | null = null;
  const computeBrief = async (g: RemoteGlauka, c: RemoteCoreApi, since: number): Promise<PhoneBrief | null> => {
    const body = c.agents();
    const rows = body.agents.filter((a) => !a.closed && visibleRow(a)).slice(0, BRIEF_ROWS);
    const cards = await Promise.all(rows.map((a) => g.card(a.id).then(phoneCardView, () => null)));
    const items: BriefItem[] = rows.map((a, i) => { const s = slimRow(a, body.now, null, 0); return { id: a.id, name: s.name, group: s.group, line: s.line, card: cards[i] }; });
    const work = (await g.work().catch(() => [] as WorkEntry[])).filter((e) => e.ended > since).sort((a, b) => b.ended - a.ended).slice(0, BRIEF_WORK);
    if (!items.length && !work.length) return null;
    const digest = createHash("sha256").update(JSON.stringify([items.map((x) => [x.id, x.group, x.line, x.card?.at ?? 0, x.card?.state ?? ""]), work.map((e) => e.id)])).digest("hex");
    if (cached && cached.digest === digest) return cached.brief;
    const lang = safe(() => g.lang(), "en" as const);
    const brief: PhoneBrief = { text: cardsBrief(items, work, lang), at: now(), source: "cards" };
    cached = { digest, brief };
    return brief;
  };

  o.gate.registerKind("brief.get", async (ctx) => {
    take(windows.brief, ctx);
    const b = ctx.body;
    if (b.since !== undefined && (typeof b.since !== "number" || !Number.isFinite(b.since))) throw new RemoteCallError(400, "bad-request");
    const { c, g } = glauka();
    const t = now();
    const since = Math.min(t, Math.max(t - BRIEF_SINCE_MAX_MS, typeof b.since === "number" ? b.since : t - BRIEF_SINCE_MAX_MS));
    const brief = await computeBrief(g, c, since);
    audit(ctx, "brief", "ok", brief?.source ?? "empty");
    return { brief };
  });

  return { close: () => { cached = null; }, briefCalls: () => 0 };
}
