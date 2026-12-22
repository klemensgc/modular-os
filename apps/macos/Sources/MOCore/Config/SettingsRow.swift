// Wiersz Ustawień jako dane: ikona, tytuł, zdanie i prawa strona (stan albo przycisk). Rysuje go okno Ustawień,
// a `OnbAction` wykonuje jego kontroler. Bez AppKit.
import Foundation

/// Ikona wiersza.
public enum OnbIcon: String, Sendable, CaseIterable {
  case mic, speech, accessibility, keyboard, terminal, sessions, module, touch, driver, check, warn
}

/// Kolor stanu (tokeny `--green`, `--amber`, `--red`, `--dim`).
public enum OnbTone: String, Sendable {
  case neutral, ok, waiting, bad
}

public enum OnbButtonStyle: String, Sendable {
  case primary, secondary
}

/// Co robi przycisk wiersza.
public enum OnbAction: Equatable, Sendable {
  case settings(SettingsCommand)
  /// Tekst do schowka.
  case copy(String)
}

public struct OnbButton: Equatable, Sendable {
  public var label: String
  public var style: OnbButtonStyle
  public var enabled: Bool
  public var action: OnbAction

  public init(_ label: String, style: OnbButtonStyle = .primary, enabled: Bool = true, action: OnbAction) {
    self.label = label
    self.style = style
    self.enabled = enabled
    self.action = action
  }
}

/// Prawa strona wiersza: stan („● Allowed”, „Skipped”), przycisk albo nic.
public enum OnbTrailing: Equatable, Sendable {
  case none
  case status(String, OnbTone, dot: Bool)
  case button(OnbButton)
}

/// Wygląd wiersza: zwykły, wygaszony do nadania poprzedniego (`.lock`, 40%), pominięty (`.skip`, 55%).
public enum OnbRowLook: String, Sendable {
  case normal, locked, skipped
}

public struct OnbRow: Equatable, Sendable, Identifiable {
  public var id: String
  public var icon: OnbIcon
  public var title: String
  /// Szary znacznik obok tytułu (wersja `claude`).
  public var chip: String?
  public var subtitle: String
  /// Podpowiedź do zrobienia (jaśniejszy tekst, `.s.hint`).
  public var hint: Bool
  public var trailing: OnbTrailing
  public var look: OnbRowLook

  public init(id: String, icon: OnbIcon, title: String, chip: String? = nil, subtitle: String, hint: Bool = false,
              trailing: OnbTrailing = .none, look: OnbRowLook = .normal) {
    self.id = id
    self.icon = icon
    self.title = title
    self.chip = chip
    self.subtitle = subtitle
    self.hint = hint
    self.trailing = trailing
    self.look = look
  }
}

/// Stan zgody z `Permissions.status` (cel aplikacji mapuje swój `PermissionStatus`).
public enum PermissionReading: String, Equatable, Sendable {
  case allowed
  case denied
  case notDetermined
  case restricted
  /// API mówi tylko tak/nie (Dostępność) — o odmowie przesądza to, czy już pytaliśmy.
  case notAllowed
}
