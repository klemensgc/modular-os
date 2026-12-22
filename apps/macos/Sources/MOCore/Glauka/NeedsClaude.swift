// Stan „Needs Claude or Codex” poza oknem Set Up: sowa i karta agenta. Superagent to rozmowa w Claude
// Code albo Codexie, a karty agentów myślą przez `claude -p` albo `codex exec`; bez obu na Macu każda z tych powierzchni pokazuje spokojny stan z jednym zdaniem i (tam, gdzie jest miejsce) „Install Claude Code”,
// zamiast błędu albo pustego ekranu. Źródło faktu: `claude.engine` w `/api/onboarding` (`HubFacts.needsClaude`) — usługa
// ma czym myśleć albo nie; w `GET /api/capabilities` to `commander.plannerAvailable`, które widget i galeria już czytają.
// Usługa oddaje ten sam kształt `plannerAvailable:false` także wtedy, gdy komendanta jeszcze nie ma (start usługi przed
// zbudowaniem komendanta) albo gdy jest zatrzymany; wtedy `directAvailable` też jest false. Brak Claude Code to wyłącznie
// działający komendant (`directAvailable == true`) bez planera — każdy inny kształt nie rozstrzyga i daje nil.
// Bez AppKit; teksty dosłownie z projektu tekstów ścieżki „tylko Codex” (testy przypinają je w `CodexStanyTests`).
import Foundation

public enum NeedsClaude {
  /// `plannerAvailable == true` → Claude Code jest (false). `plannerAvailable == false` przy `directAvailable == true`
  /// (komendant działa, planera brak) → brak Claude Code (true). Każdy inny kształt — komendant jeszcze nie wstał,
  /// zatrzymany, pole nieobecne, stara usługa, odpowiedź nieczytelna — → nil: wywołujący zostawia poprzedni stan.
  public static func fromCapabilities(_ data: Data) -> Bool? {
    guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let c = o["commander"] as? [String: Any], let p = c["plannerAvailable"] as? Bool else { return nil }
    if p { return false }
    return (c["directAvailable"] as? Bool) == true ? true : nil
  }

  /// Kod błędu usługi, gdy żądanie mimo wszystko wyszło bez Claude Code (503 `{error:"no-claude"}`).
  public static let errorCode = "no-claude"

  // MARK: krótkie etykiety (małe litery, bez kropki)

  /// Pigułka przy sowie.
  public static let label = "needs Claude or Codex"
  // MARK: zdania

  /// Dymek po kliknięciu postaci albo po ⌥V; zrzut ekranu nie powstaje, nic nie wychodzi do usługi.
  public static let bubble = "Your superagent needs Claude Code or Codex. Your agents still show at the notch."
  public static let install = "Install Claude Code"
  /// Settings › Owl, zdanie na górze strony.
  public static let settings = "Your superagent needs Claude Code or Codex. These settings apply once one is installed."
  /// Karta agenta Codexa, gdy usługa nie ma ani Claude Code, ani Codexa: nie czyta i nie ma `⌘R`.
  public static let codexCard = "This card needs Claude Code or Codex to read Codex sessions."
}
