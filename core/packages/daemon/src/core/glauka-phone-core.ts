/** Sowa na telefonie: adapter rdzenia dla furtki (`remote/glauka-phone.ts`). Leży w `core/`, bo tryb osadzony
 *  (`dock-core.ts`, wtyczka) nie importuje kodu `src/remote`.
 *
 *  WP-SUPERAGENT-CC §16.2 (2.10.0, jeden mózg): pytanie z telefonu idzie do sesji dnia Superagenta (ten sam wpis co sowa
 *  na Macu, z prefiksem `[from the phone]`, jako obca tura), a odpowiedź wraca jako `lastReply` z hooka `Stop` tej sesji.
 *  Telefon nigdy nie otwiera, nie wznawia i nie wysuwa okna; dawny planer z personą, kolejka szkiców i brief z modelu
 *  zniknęły. Karty i archiwum pracy zostają (brief z kart). */
import type { CardView } from "./agent-card";
import type { WorkEntry } from "./work-archive";

/** Stan sesji dnia widziany przez telefon (`SuperagentSession.phoneView`). `talk` = sesja żyje, potwierdzona, tryb bezpieczny. */
export interface PhoneSessionView { talk: boolean; session: { state: string; lastReply: string | null; lastReplyAt: number | null } | null }

/** Wynik wpisu z telefonu (`SuperagentSession.fromPhone`): odpowiedź trasy sesji. */
export interface PhoneAskAnswer { status: number; body: Record<string, unknown> }

/** Sowa z rdzenia, widziana przez furtkę. */
export interface RemoteGlauka {
  /** Wpis `[from the phone] …` do sesji dnia (bramki sesji; telefon niczego nie otwiera). */
  ask(text: string): Promise<PhoneAskAnswer>;
  /** Stan sesji dnia dla `state.get` i odpowiedzi `glauka.ask`. */
  session(): PhoneSessionView;
  card(id: string): Promise<CardView | null>;
  work(): Promise<WorkEntry[]>;
  lang(): "pl" | "en";
}

/** Adapter rdzenia: sesja dnia Superagenta (wpis i stan) oraz karty i archiwum pracy (brief z kart). */
export function phoneGlauka(deps: {
  session: { fromPhone(text: string): Promise<PhoneAskAnswer>; phoneView(): PhoneSessionView } | null;
  card(id: string): Promise<{ status: number; body: Record<string, unknown> }>;
  work(): Promise<WorkEntry[]>;
  lang(): "pl" | "en";
}): RemoteGlauka {
  return {
    ask: async (text) => deps.session ? deps.session.fromPhone(text) : { status: 409, body: { ok: false, error: "no-session" } },
    session: () => deps.session ? deps.session.phoneView() : { talk: false, session: null },
    card: async (id) => {
      const r = await deps.card(id);
      const c = r.status === 200 ? (r.body.card as CardView | undefined) : undefined;
      return c ?? null;
    },
    work: () => deps.work(),
    lang: () => deps.lang(),
  };
}
