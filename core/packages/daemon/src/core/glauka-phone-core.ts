/** Sowa na telefonie: adapter rdzenia dla furtki (`remote/glauka-phone.ts`). Leży w `core/`, bo tryb osadzony
 *  (`dock-core.ts`, wtyczka) nie importuje kodu `src/remote`. Karty i archiwum pracy (brief z kart); do Superagenta
 *  z telefonu się nie pisze. */
import type { CardView } from "./agent-card";
import type { WorkEntry } from "./work-archive";

/** Sowa z rdzenia, widziana przez furtkę. */
export interface RemoteGlauka {
  card(id: string): Promise<CardView | null>;
  work(): Promise<WorkEntry[]>;
  lang(): "pl" | "en";
}

export function phoneGlauka(deps: {
  card(id: string): Promise<{ status: number; body: Record<string, unknown> }>;
  work(): Promise<WorkEntry[]>;
  lang(): "pl" | "en";
}): RemoteGlauka {
  return {
    card: async (id) => {
      const r = await deps.card(id);
      const c = r.status === 200 ? (r.body.card as CardView | undefined) : undefined;
      return c ?? null;
    },
    work: () => deps.work(),
    lang: () => deps.lang(),
  };
}
