// Klawiatura panelu wcięcia (`NotchPanel.acceptsKeys`): jedno miejsce liczące, kiedy panel ją przyjmuje.
// Kontroler woła to przy każdej zmianie „+” i pola karty (`applyKeyboardNeed`), nigdy nie przypisuje wprost.
import CoreGraphics
import Foundation

/// Kiedy panel wcięcia przyjmuje klawiaturę: jedno miejsce dla pola „+”, pola własnej odpowiedzi w karcie
/// (WP-NOTCH-DOPASOWANIE §3.3–§3.4) i pola nazwy wiersza (§15, 2.14.1). Zamknięcie jednego nie zabiera klawiatury
/// drugiemu.
public enum WidgetKeyboardNeed {
  public static func accepts(plusCompose: Bool, answerFieldEditing: Bool, renaming: Bool = false) -> Bool {
    plusCompose || answerFieldEditing || renaming
  }

  /// Return połykany przez panel: tylko w trakcie pisania w polu karty (tam Enter niczego nie wysyła). W polu nazwy
  /// Enter zapisuje nazwę (świadome odstępstwo, §15), więc idzie do pola.
  public static func swallowsReturn(answerFieldEditing: Bool, renaming: Bool) -> Bool {
    answerFieldEditing && !renaming
  }

  /// Pełny widok (ROZSTRZYGNIECIA 46): liczy się tylko pole strony, bo pól listy wtedy nie widać. Strona dostaje każdy
  /// klawisz, więc Return i przytrzymane klawisze nie są połykane.
  public static func acceptsInFullView(pageField: Bool) -> Bool { pageField }
}

/// Czy pole tekstowe strony może wziąć klawiaturę panelu. Strona sama prosi o nią także wtedy, gdy człowiek pisze już gdzie
/// indziej (odświeżenie, odpowiedź usługi, powrót do pola po wysyłce), więc zgodą jest wyłącznie jego własny klik w stronę
/// sprzed chwili.
public struct PageKeyboard: Equatable, Sendable {
  /// Tyle od kliknięcia strona ma na wejście w pole (klik w osobę otwiera pole, do którego się pisze).
  public static let clickMs = 1_500
  /// Tyle po wyjściu z pola klawiatura jeszcze czeka: przejście z pola do pola i Escape, po którym przychodzi drugi.
  public static let graceMs = 800
  /// Tyle, gdy strona ładuje się od nowa w trakcie pisania (usługa ruszyła jeszcze raz).
  public static let reloadGraceMs = 2_500

  /// Panel trzyma klawiaturę dla strony.
  public private(set) var holds = false
  /// Koniec czekania po wyjściu z pola; nil = pole ma fokus albo klawiatury i tak nie ma.
  public private(set) var releaseAt: Int?
  private var pressedAt: Int?

  public init() {}

  /// Człowiek nacisnął przycisk myszy na stronie.
  public mutating func press(now: Int) { pressedAt = now }

  public mutating func field(_ on: Bool, now: Int) {
    if on {
      guard holds || pressedAt.map({ now - $0 <= Self.clickMs }) == true else { return }
      holds = true
      releaseAt = nil
    } else if holds, releaseAt == nil {
      releaseAt = now + Self.graceMs
    }
  }

  /// Strona ładuje się od nowa: pole wróci samo albo wcale.
  public mutating func reloading(now: Int) {
    if holds { releaseAt = now + Self.reloadGraceMs }
  }

  public mutating func tick(now: Int) {
    guard let at = releaseAt, now >= at else { return }
    holds = false
    releaseAt = nil
  }

  /// Klik poza panelem, inna aplikacja, utrata okna kluczowego, zamknięcie: od razu, bez czekania.
  public mutating func drop() { self = PageKeyboard() }
}

/// Klik poza panelem zamyka pełny widok, przeciągnięcie nie: plik wciągany z Findera zaczyna się poza panelem, a ma
/// trafić na stronę.
public struct OutsideClick: Equatable, Sendable {
  public static let slop: CGFloat = 4
  private var start: CGPoint?

  public init() {}

  /// `inShell`: punkt leży na panelu (okienko klawiatury albo słownika systemu nad stroną), to nie jest klik poza nim.
  public mutating func down(_ p: CGPoint, inShell: Bool) { start = inShell ? nil : p }

  /// Puszczenie przycisku; true = klik poza panelem.
  public mutating func up(_ p: CGPoint) -> Bool {
    guard let s = start else { return false }
    start = nil
    return abs(p.x - s.x) <= Self.slop && abs(p.y - s.y) <= Self.slop
  }
}

/// Plik niesiony nad panelem (ROZSTRZYGNIECIA 49): kiedy otworzyć dla niego pełny widok i czy zamknąć go na końcu.
public struct FileCarry: Equatable, Sendable {
  /// Plik był już nad panelem, a przeciąganie trwa.
  public private(set) var active = false
  private var over = false
  private var opened = false
  private var gate = WidgetEntryGate()

  public init() {}

  /// Plik nad panelem w punkcie `p`; true = zwolnił, więc nie jest w drodze gdzie indziej. Najwyżej raz na wejście.
  public mutating func over(_ p: CGPoint, now: Int) -> Bool {
    let moved = gate.sample(p, now: now)
    guard over else {
      (over, active) = (true, true)
      gate.enterCarrying()
      return false
    }
    return moved && gate.reconsider(inside: true, shell: .zero, strip: 0, expanded: false, now: now)
  }

  /// Chwila, w której plik niesiony bez ruchu też się zatrzymał (nil = nic nie czeka).
  public var standsAt: Int? { gate.dwellDeadline }
  public mutating func stood(now: Int) -> Bool { gate.dwell(now: now) }

  public mutating func left() { (over, gate) = (false, WidgetEntryGate()) }

  /// Pełny widok otworzył się dla tego pliku.
  public mutating func openedView() { opened = true }

  /// Koniec przeciągania; true = zamknij widok, który otworzył ten plik.
  public mutating func ended(stays: Bool) -> Bool {
    defer { self = FileCarry() }
    return opened && !stays
  }
}
