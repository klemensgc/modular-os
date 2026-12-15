// Pigułka pod wiadomością w rozmowie z sową (WP-SUPERAGENT-CC §16.2): po 2.10.0 jedyna to „Open” pod wiadomością
// do Superagenta (`GlaukaConversation.superagentOpen`) — klik otwiera sesję dnia. Plan z personą Glauki, który
// dawniej składał tu akcje (open/follow/answer/send/stop/ask), zniknął razem ze swoją trasą.
import Foundation

/// Pigułka pod odpowiedzią w dymku sowy. Wykonuje się wyłącznie kliknięciem (`run: .tap`); dziś składa ją tylko
/// aplikacja (`GlaukaConversation.superagentOpen`), nic nie przychodzi z usługi.
public struct GlaukaSuggestion: Equatable, Sendable, Identifiable {
  public enum Kind: String, Equatable, Sendable, CaseIterable { case open, follow, answer, send, stop, ask }
  public enum Run: String, Equatable, Sendable { case now, confirm, tap }

  public var id: String
  public var kind: Kind
  public var agentId: String?
  public var agentName: String?
  /// EN, ≤ 28 („Open Docs”, „Keep v1”, „Send to Invoices”, „Open Invoices · api”).
  public var label: String
  /// send/answer/stop: zdanie odliczania („Sending to Invoices”), ≤ 60.
  public var confirmText: String?
  public var requestId: String?
  public var option: Int?
  public var planId: String?
  /// ask: gotowe pytanie.
  public var text: String?
  public var run: Run

  public init(id: String, kind: Kind, agentId: String? = nil, agentName: String? = nil, label: String,
              confirmText: String? = nil, requestId: String? = nil, option: Int? = nil, planId: String? = nil,
              text: String? = nil, run: Run) {
    self.id = id
    self.kind = kind
    self.agentId = agentId
    self.agentName = agentName
    self.label = label
    self.confirmText = confirmText
    self.requestId = requestId
    self.option = option
    self.planId = planId
    self.text = text
    self.run = run
  }

  /// Wymaga kliknięcia albo zgody słowem z odliczaniem.
  public var needsConfirm: Bool { run == .confirm }

  /// Pełna etykieta: usługa skraca ją do 28 znaków na końcu („Open Uruchomić sleep 40 &&…”), więc przy akcji z agentem
  /// składamy ją od nowa z czasownika i pełnej nazwy.
  public var fullLabel: String {
    guard label.hasSuffix("…"), let n = agentName, !n.isEmpty,
          let verb = ["Send to", "Open", "Follow", "Stop"].first(where: { label.hasPrefix($0 + " ") }) else { return label }
    return "\(verb) \(n)"
  }
}
