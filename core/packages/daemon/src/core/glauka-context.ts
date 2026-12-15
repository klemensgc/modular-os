/** Pytanie wiersza tablicy z decyzji mostka (karta pytania w aplikacji i na telefonie). WP-SUPERAGENT-CC §16.3 (2.10.0):
 *  kontekst modelu rozmowy Glauki (skrót dnia, „teraz”, log agenta, wątek) zniknął razem z rozmową; zostaje tylko
 *  `rowQuestionOf`, którego używa `dock-core.ts`. */
import type { DockAgent } from "./dock-server";

/** Pytanie wiersza z decyzji mostka (`request.type === "question"`), pierwsze pytanie i etykiety opcji. */
export function rowQuestionOf(a: DockAgent): { requestId: string; text: string; options: string[] } | null {
  const r = a.request;
  if (r && r.type === "question" && Array.isArray(r.questions) && r.questions.length) {
    const first = r.questions[0];
    return { requestId: r.id, text: String(first.question ?? ""), options: (first.options ?? []).map((o: { label?: string } | string) => (typeof o === "string" ? o : String(o?.label ?? ""))).filter(Boolean) };
  }
  if (a.question && typeof a.question.requestId === "string") return { requestId: a.question.requestId, text: a.question.text, options: a.question.options.map((o) => o.label) };
  return null;
}
