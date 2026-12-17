// Pole własnej odpowiedzi w karcie pytania pod wcięciem (decyzja 1, 2.13.0, WP-NOTCH-DOPASOWANIE §3): „Type your own
// answer…” pod kaflami. Czysty stan bez AppKit — kontroler (`WidgetController`) trzyma go w `WidgetInteraction` i sam
// daje panelowi klawiaturę (`WidgetKeyboardNeed`).
//
// Zasady (twarde):
//   · pisanie zaczyna WYŁĄCZNIE kliknięcie w pole (`begin`); pole nigdy nie bierze fokusu samo;
//   · w trakcie pisania żaden klawisz nie daje akcji karty (`route` = `.none`): Enter, ⌘↵, spacja i cyfry trafiają do
//     pola albo nigdzie — nic nie wysyłają i nic nie zatwierdzają;
//   · tekst żyje w buforze części kluczowanym decyzją (`requestId`) i numerem części: nigdy nie przechodzi na inne
//     pytanie; koniec pisania (`end`) oddaje tekst do zapisania w szkicu bez przejścia dalej;
//   · klik w panelu poza polem kończy pisanie tylko wtedy, gdy wciśnięcie zaczęło się w trakcie tego samego pisania
//     (`pointerDown` / `pointerUpEnds`) — klik, który dopiero otwiera pole, go nie zamyka.
import Foundation

public struct WidgetAnswerField: Equatable, Sendable {
  /// Podpowiedź pustego pola.
  public static let placeholder = "Type your own answer…"

  /// Część, w której człowiek pisze: wiersz (agent), decyzja i numer części z karty w chwili kliknięcia.
  public struct Editing: Equatable, Hashable, Sendable {
    public var agentId: String
    public var requestId: String
    public var step: Int
    public init(agentId: String, requestId: String, step: Int) {
      self.agentId = agentId
      self.requestId = requestId
      self.step = step
    }
  }

  /// Klucz bufora: decyzja i część (tekst nie przechodzi na inną decyzję ani część).
  public struct Key: Equatable, Hashable, Sendable {
    public var requestId: String
    public var step: Int
    public init(requestId: String, step: Int) {
      self.requestId = requestId
      self.step = step
    }
  }

  /// Pisanie w toku (nil = pole bez klawiatury).
  public private(set) var editing: Editing?
  /// Teksty pisane, jeszcze niezapisane w szkicu.
  public private(set) var texts: [Key: String] = [:]
  /// Pisanie, w trakcie którego wciśnięto przycisk myszy poza polem (klik obok kończy je przy puszczeniu).
  private var downWhile: Editing?

  public init() {}

  /// Klik w pole części `step` decyzji `requestId` na karcie wiersza `agentId`. Zwraca pisanie, które trzeba wcześniej
  /// zakończyć (inne pole), albo nil.
  @discardableResult
  public mutating func begin(agentId: String, requestId: String, step: Int) -> Editing? {
    let e = Editing(agentId: agentId, requestId: requestId, step: step)
    guard editing != e else { return nil }
    let before = editing
    editing = e
    downWhile = nil
    return before
  }

  /// Tekst pola w trakcie pisania (przycięty do `WidgetAnswerValue.textMax`); bez pisania albo w innym wierszu nic.
  public mutating func type(_ text: String, agentId: String) {
    guard let e = editing, e.agentId == agentId else { return }
    texts[Key(requestId: e.requestId, step: e.step)] = String(text.prefix(WidgetAnswerValue.textMax))
  }

  /// Koniec pisania: część i jej tekst (do zapisania w szkicu); bufor tej części znika. Bez pisania nil.
  public mutating func end() -> (editing: Editing, text: String)? {
    guard let e = editing else { return nil }
    editing = nil
    downWhile = nil
    let text = texts.removeValue(forKey: Key(requestId: e.requestId, step: e.step)) ?? ""
    return (e, text)
  }

  /// Tekst pisany w części (nil = nic nie pisano od ostatniego zapisu).
  public func text(requestId: String, step: Int) -> String? { texts[Key(requestId: requestId, step: step)] }

  /// Pisanie w tej części tej decyzji.
  public func isEditing(agentId: String, requestId: String?, step: Int) -> Bool {
    guard let e = editing, let requestId else { return false }
    return e == Editing(agentId: agentId, requestId: requestId, step: step)
  }

  /// Bufor części znika (klik kafla: ostatnia czynność wygrywa; wysyłka).
  public mutating func clear(requestId: String, step: Int) {
    texts[Key(requestId: requestId, step: step)] = nil
  }

  /// Bufory decyzji, których usługa już nie trzyma, znikają. Zwraca true, gdy znikło pisanie w toku (pytanie się
  /// zmieniło: karta mówi „Question changed — nothing was sent.”).
  @discardableResult
  public mutating func prune(keeping requestIds: Set<String>) -> Bool {
    texts = texts.filter { requestIds.contains($0.key.requestId) }
    guard let e = editing, !requestIds.contains(e.requestId) else { return false }
    editing = nil
    downWhile = nil
    return true
  }

  // MARK: klawisze i mysz

  /// Trasa klawisza karty w trakcie pisania: żaden klawisz (↵, ⌘↵, spacja, cyfry, esc) nie daje akcji karty — klawisze
  /// idą do pola, Esc kończy pisanie przez samo pole (`fieldEnd`). Bez pisania zwykła trasa karty.
  public func route(_ key: String, open: WidgetOpenLine, command: WidgetOpenCard.Command? = nil, picked: Int = 0,
                    isRepeat: Bool = false) -> WidgetOpenCard.Action {
    if editing != nil { return .none }
    return WidgetOpenCard.route(key, open: open, command: command, picked: picked, isRepeat: isRepeat)
  }

  /// Co kończy pisanie.
  public enum Event: Equatable, Sendable {
    /// Klawisz w polu (nazwa jak w `WidgetOpenCard.keyName`, „space” dla spacji).
    case key(String)
    /// Klik w panelu: w polu albo obok.
    case click(inField: Bool)
    /// Panel przestał być oknem kluczowym (klik w inną aplikację).
    case resignKey
    /// Inna karta, część albo decyzja na ekranie; karta zamknięta; skorupa zwinięta.
    case cardChanged, cardClosed, collapsed
    /// Otwarcie „+”, „Next”/„Send”, „Back”.
    case plusOpened, sent, back
  }

  /// Czy zdarzenie kończy pisanie: Esc i wszystko poza pisaniem w polu i kliknięciem w nie.
  public static func ends(on e: Event) -> Bool {
    switch e {
    case let .key(k): return k == "esc"
    case let .click(inField): return !inField
    default: return true
    }
  }

  /// Wciśnięcie przycisku myszy w panelu (przed SwiftUI). `inText` = w polu tekstowym (karty albo „+”).
  public mutating func pointerDown(inText: Bool) {
    downWhile = inText ? nil : editing
  }

  /// Puszczenie przycisku (po SwiftUI): true = klik obok pola w trakcie tego samego pisania, które trwało przy
  /// wciśnięciu — pisanie się kończy. Klik, który otworzył pole (albo przeniósł pisanie do innego), nie kończy go.
  public mutating func pointerUpEnds() -> Bool {
    defer { downWhile = nil }
    guard let d = downWhile else { return false }
    return d == editing
  }
}
