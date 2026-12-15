/** Trasy galerii doradców i Learn po peer guardzie serwera (tylko pewny człowiek; `GUARDED_ROUTES`). W `dock-server.ts`
 *  jest tylko blok delegujący przez `Commander`. WP-SUPERAGENT-CC §16.3 (2.10.0): trasy warstw persony
 *  (`/api/glauka/prompt`), szkicu (`/api/glauka/draft*`, `/api/glauka/sent`), opinii doradcy (`/api/glauka/advisor/ask`)
 *  i kontekstu doradcy (`/api/glauka/advisors/context`) znikają (404): doradca idzie do sesji dnia Superagenta.
 *  Błędy to klasy (`bad-op`, `too-large`, `no-version`…), nigdy treść ani ścieżka. */
import { AdvisorError, type AdvisorStore } from "./glauka-advisors";
import { PromptsError, type PromptCollection } from "./glauka-prompts";
import { nowBlockFit, type RecentPrompts } from "./glauka-recent";
import { VaultError, type Vault } from "./glauka-vault";
import { WorkError } from "./work-archive";

export interface GlaukaRouteResult { status: number; body: Record<string, unknown> }

// ── Agent Gallery, pakiet 1B (kontrakt §2): doradcy ──────────────────────────────────────────────────────────────

/** Trasa galerii (POST, strzeżona jak reszta: tylko pewny człowiek). */
export const GLAUKA_GALLERY_PATHS = ["/api/glauka/advisors"] as const;
export type GlaukaGalleryPath = typeof GLAUKA_GALLERY_PATHS[number];
export function isGlaukaGalleryPath(p: string): p is GlaukaGalleryPath { return (GLAUKA_GALLERY_PATHS as readonly string[]).includes(p); }

/** Lista i edycja doradców. Błędy: `{ ok:false, error, text? }` (klasy, nigdy treść ani ścieżka). */
export async function glaukaGalleryRoute(store: AdvisorStore, o: Record<string, unknown>): Promise<GlaukaRouteResult> {
  const ok = (body: Record<string, unknown>): GlaukaRouteResult => ({ status: 200, body: { ok: true, ...body } });
  try {
    const op = o.op === undefined ? "list" : o.op;
    const listed = async () => { const l = await store.list(); return { advisors: l.advisors, active: l.active }; };
    switch (op) {
      case "list": { const l = await store.list(); return ok({ advisors: l.advisors, active: l.active, dir: l.dir, limits: l.limits }); }
      case "save": return ok({ advisor: await store.save(o) });
      case "enable": await store.enable(o.id, o.on); return ok(await listed());
      case "order": await store.order(o.ids); return ok({ advisors: (await store.list()).advisors });
      case "select": return ok({ active: await store.select(o.id) });
      case "confirm": return ok({ advisor: await store.confirm(o.id, o.what) });
      case "add-path": return ok({ advisor: await store.addPath(o.id, o.path) });
      case "duplicate": return ok({ advisor: await store.duplicate(o.id) });
      case "delete": await store.remove(o.id); return ok({ advisors: (await store.list()).advisors });
      case "versions": return ok({ versions: await store.versions(o.id) });
      case "restore": return ok({ advisor: await store.restore(o.id, o.version), versions: await store.versions(o.id) });
      default: return { status: 400, body: { ok: false, error: "bad-op" } };
    }
  } catch (e) {
    if (e instanceof AdvisorError) return { status: e.status, body: { ok: false, error: e.code, ...(e.text ? { text: e.text } : {}) } };
    return { status: 500, body: { ok: false, error: "internal" } };
  }
}

// ── Agent Gallery, pakiet 2B (kontrakt §3–§4): zbiór promptów, Recent, vault ──────────────────────────────────────

/** Trasy zbioru promptów, okna Recent, vaultu i archiwum pracy (POST, strzeżone: tylko pewny człowiek). */
export const GLAUKA_PROMPTS_PATHS = ["/api/glauka/prompts", "/api/glauka/recent", "/api/glauka/vault", "/api/glauka/work"] as const;
export type GlaukaPromptsPath = typeof GLAUKA_PROMPTS_PATHS[number];
export function isGlaukaPromptsPath(p: string): p is GlaukaPromptsPath { return (GLAUKA_PROMPTS_PATHS as readonly string[]).includes(p); }

/** Jedna funkcja dla tras 2B. Błędy: `{ ok:false, error, text? }` (klasy, nigdy treść ani ścieżka). */
export async function glaukaPromptsRoute(c: PromptCollection, recent: RecentPrompts, vault: Vault, path: GlaukaPromptsPath, o: Record<string, unknown>): Promise<GlaukaRouteResult> {
  const ok = (body: Record<string, unknown>): GlaukaRouteResult => ({ status: 200, body: { ok: true, ...body } });
  const op = o.op;
  try {
    if (path === "/api/glauka/prompts") {
      switch (op === undefined ? "status" : op) {
        case "status": return ok(await c.status());
        case "preview": return ok({ sample: await c.preview(o) });
        case "consent": return ok({ consent: await c.setConsent(o) });
        case "start": return ok({ job: await c.start(o) });
        case "progress": return ok(c.progress());
        case "cancel": return ok({ job: c.cancel() });
        case "search": return ok(await c.search(o));
        case "delete": await c.remove(o); return ok({});
        default: return { status: 400, body: { ok: false, error: "bad-op" } };
      }
    }
    if (path === "/api/glauka/recent") {
      switch (op === undefined ? "get" : op) {
        case "get": { const window = await recent.get(o); return ok({ window, fit: nowBlockFit(window, Date.now()).fit }); }
        case "set": return ok({ n: await recent.set(o) });
        default: return { status: 400, body: { ok: false, error: "bad-op" } };
      }
    }
    if (path === "/api/glauka/work") {
      // Archiwum pracy (zakładka Work): lista i usuwanie z zakresem (`entry`, `project`, `all`) z liczbą widzianą w pytaniu.
      switch (op === undefined ? "list" : op) {
        case "list": return ok(await vault.work.list());
        case "delete": return ok({ ...(await vault.work.remove(o)), ...(await vault.work.list()) });
        default: return { status: 400, body: { ok: false, error: "bad-op" } };
      }
    }
    switch (op === undefined ? "status" : op) {
      case "status": return ok(await vault.status());
      case "plan": return ok(await vault.plan(o));
      case "build": return ok({ job: await vault.start(o, "build") });
      case "refresh": return ok({ job: await vault.start(o, "refresh") });
      case "progress": return ok({ job: vault.progress() });
      case "cancel": return ok({ job: vault.cancel() });
      case "apply": return ok(await vault.apply());
      case "list": return ok({ files: await vault.list() });
      case "read": return ok(await vault.read(o));
      case "delete": return ok(await vault.remove(o));
      default: return { status: 400, body: { ok: false, error: "bad-op" } };
    }
  } catch (e) {
    if (e instanceof PromptsError || e instanceof VaultError) return { status: e.status, body: { ok: false, error: e.code, ...(e.text ? { text: e.text } : {}) } };
    if (e instanceof WorkError) return { status: e.status, body: { ok: false, error: e.code } };
    return { status: 500, body: { ok: false, error: path === "/api/glauka/vault" || path === "/api/glauka/work" ? "internal" : "read-failed" } };
  }
}
