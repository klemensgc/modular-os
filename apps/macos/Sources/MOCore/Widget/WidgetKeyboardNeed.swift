// Klawiatura panelu wcięcia (`NotchPanel.acceptsKeys`): jedno miejsce liczące, kiedy panel ją przyjmuje.
// Kontroler woła to przy każdej zmianie „+” i pola karty (`applyKeyboardNeed`), nigdy nie przypisuje wprost.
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
}
