// Pole nazwy wiersza przy wcięciu (2.14.1, WP-NOTCH-DOPASOWANIE §15): ołówek po najechaniu zamienia
// nazwę wiersza w pole z bieżącą nazwą (zaznaczoną). Czysty stan bez AppKit — kontroler trzyma go w `WidgetInteraction`
// i sam daje panelowi klawiaturę (`WidgetKeyboardNeed`), tą samą drogą co pole „Other” z 2.13.0.
//
// Zasady (twarde):
//   · pisanie zaczyna WYŁĄCZNIE kliknięcie ołówka (`begin`); pole nigdy nie bierze fokusu samo;
//   · Enter i klik obok zapisują, Esc anuluje (świadome odstępstwo od zasady o Enter: zmiana nazwy nie jest zgodą ani
//     wysyłką do agenta, nazwa zostaje na tym Macu);
//   · pusty tekst = powrót do nazwy automatycznej;
//   · zapis bez zmiany tekstu (ołówek, potem Enter / klik obok bez pisania) nic nie zapisuje — pole startuje od tego,
//     co wiersz pokazuje (np. „projekt · zadanie”), a to nie jest własna nazwa;
//   · klik w panelu poza polem kończy pisanie tylko wtedy, gdy wciśnięcie zaczęło się w trakcie tego samego pisania
//     (`pointerDown` / `pointerUpEnds`) — klik w ołówek, który dopiero otwiera pole, go nie zamyka.
import Foundation

public struct WidgetRenameField: Equatable, Sendable {
  /// Wiersz, którego nazwę człowiek zmienia (nil = pole bez klawiatury).
  public private(set) var editing: String?
  /// Tekst pola (na starcie bieżąca nazwa wiersza).
  public private(set) var text = ""
  /// Tekst, od którego pole wystartowało (zapis bez zmiany = nic do zapisania).
  private var initial = ""
  /// Pisanie, w trakcie którego wciśnięto przycisk myszy poza polem (klik obok kończy je przy puszczeniu).
  private var downWhile: String?

  public init() {}

  /// Klik ołówka wiersza `rowId` z bieżącą nazwą `current`. Zwraca wiersz, którego pisanie trzeba wcześniej zakończyć
  /// (inny wiersz), albo nil.
  @discardableResult
  public mutating func begin(rowId: String, current: String) -> String? {
    guard editing != rowId else { return nil }
    let before = editing
    editing = rowId
    text = String(current.prefix(WidgetSessionName.max))
    initial = text
    downWhile = nil
    return before
  }

  /// Tekst pola w trakcie pisania (przycięty do `WidgetSessionName.max`; znaki sterujące odpadają przy zapisie).
  public mutating func type(_ t: String, rowId: String) {
    guard editing == rowId else { return }
    text = String(t.prefix(WidgetSessionName.max))
  }

  /// Zapis (Enter, klik obok, utrata klawiatury): wiersz i nazwa do zapisu (nil = pusta, nazwa automatyczna).
  /// `edited` = false, gdy tekst po oczyszczeniu jest taki sam jak na starcie — wtedy nic się nie zapisuje.
  /// `shown` = tekst, od którego pole wystartowało (etykieta wiersza; `WidgetSessionNamesStore.set(shown:)`).
  public mutating func commit() -> (rowId: String, name: String?, edited: Bool, shown: String)? {
    guard let id = editing else { return nil }
    let n = WidgetSessionName.clean(text)
    let edited = n != WidgetSessionName.clean(initial)
    let shown = initial
    reset()
    return (id, n, edited, shown)
  }

  /// Esc (i zniknięcie wiersza): bez zapisu. Zwraca wiersz, którego pisanie się skończyło.
  @discardableResult
  public mutating func cancel() -> String? {
    let id = editing
    reset()
    return id
  }

  public func isEditing(_ rowId: String) -> Bool { editing == rowId }

  private mutating func reset() {
    editing = nil
    text = ""
    initial = ""
    downWhile = nil
  }

  // MARK: mysz

  /// Wciśnięcie przycisku myszy w panelu (przed SwiftUI). `inText` = w polu tekstowym.
  public mutating func pointerDown(inText: Bool) {
    downWhile = inText ? nil : editing
  }

  /// Puszczenie przycisku (po SwiftUI): true = klik obok pola w trakcie tego samego pisania — zapis.
  public mutating func pointerUpEnds() -> Bool {
    defer { downWhile = nil }
    guard let d = downWhile else { return false }
    return d == editing
  }
}
