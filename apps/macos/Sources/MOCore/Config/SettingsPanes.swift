// Panele okna Ustawień jako dane (DT-19; K0-85, K0-86; artboard `Onb-Ustawienia-modul`): boczna lista sekcji
// i wiersze panelu „moduleONE” (moduł opcjonalny — tu żyje dawny krok 4 kreatora: sterownik ekranu jako osobny
// przycisk, Monitorowanie wejścia, test dotyku; każdy kolejny wiersz wygaszony do spełnienia poprzedniego) oraz panelu „Claude Code” (stan hooków). Okno (`Sources/moduleONE/Settings/`) rysuje wiersze
// tym samym komponentem co onboarding (`OnbRow`). Teksty po angielsku (K0-87). Bez AppKit.
import Foundation

/// Polecenie z panelu Ustawień (wykonawca: `SettingsWindow`).
public enum SettingsCommand: String, Equatable, Sendable {
  case installDriver
  case allowInputMonitoring
  case openInputMonitoringSettings
  case touchTest
  case disconnectModule
  case updateHooks
  /// „Restart to apply” po zmianie trybu aplikacji (UX1 P2).
  case restartForMode
  // WP-REMOTE PLAN §11: Settings › Remote access. Polecenia dotyczące konkretnego urządzenia albo oczekującego
  // (Revoke, Allow, Deny) niosą cel w `RemoteRow.target`; wykonawca: `RemoteSettingsView` → `RemoteWiring`.
  case remoteToggle, remoteSetPassword, remoteDetect, remoteRevoke, remoteAllow, remoteDeny, remoteUnlock
  case remotePush, remoteReset
}

/// Sekcje bocznej listy (kolejność z artboardu; WP-ONBOARDING2 §4.2: „Notifications” zaraz po „General”).
public enum SettingsSection: String, CaseIterable, Sendable, Identifiable {
  // „Superagent” (tryb auto i kronika Glauki, R3) usunięty w 2.10.0 (WP-SUPERAGENT-CC §16.3–16.4).
  // FOLLOW §5: „Customize” zaraz po „General”.
  // F4-APP: „Glauka” (postać, skrót Look, obrazy, nasłuch, komentarze) zaraz po „General”.
  // WP-REMOTE §11: „Remote access” zaraz po „Claude Code”, tylko przy fladze `experimental.remote`.
  // „Other Macs” (własne Maki): zaraz po „Remote access”; przełącznik żyje w pęku kluczy i zapisuje go gest w panelu.
  // Pamięć Glauki: „Models” (model i wysiłek rozmowy i czytania, licznik wywołań) zaraz po „Glauka”.
  // „Plugins” (rejestr dodatków) zaraz przed „About”.
  case general, thisMac, glauka, models, customize, notifications, voice, claude, remote, otherMacs, module, plugins, about
  public var id: String { rawValue }

  /// Dodatek, od którego zależy sekcja; nil = sekcja bez dodatku.
  public var plugin: PluginID? {
    switch self {
    case .glauka, .models: return .glauka
    case .voice: return .voice
    case .remote: return .phone
    case .otherMacs: return .otherMacs
    default: return nil
    }
  }

  /// Boczna lista (D12): „Remote access” tylko przy `Flags.remote` (WP-REMOTE Z3):
  /// sama flaga niczego nie włącza, odsłania tylko sekcję. `plugins` = stan dodatków (`Plugins.states`): sekcja
  /// dodatku znika, gdy dodatek jest wyłączony; nil = bez filtra dodatków.
  public static func visible(remote: Bool = false,
                             plugins: [PluginID: Bool]? = nil) -> [SettingsSection] {
    allCases.filter {
      ($0 != .remote || remote)
        && (plugins == nil || $0.plugin.map { plugins?[$0] ?? false } ?? true)
    }
  }

  /// Strona paska bocznego, na której sekcja się pokazuje.
  public var page: SettingsPage {
    switch self {
    case .customize: return .notch
    case .general, .thisMac, .module: return .general
    case .notifications: return .notifications
    case .models, .claude: return .agents
    case .glauka, .voice, .remote, .otherMacs, .plugins: return .plugins
    case .about: return .about
    }
  }

  public var title: String {
    switch self {
    case .general: return "General"
    case .thisMac: return "This Mac"
    case .glauka: return "Owl"
    case .models: return "Models"
    case .customize: return "Customize"
    case .notifications: return "Notifications"
    case .voice: return "Voice"
    case .claude: return "Agents"
    case .remote: return "Remote access"
    case .otherMacs: return "Other Macs"
    case .module: return "Mode & device"
    case .plugins: return "Plugins"
    case .about: return "About"
    }
  }
}

/// Widoczne strony ustawień w kolejności paska bocznego.
public enum SettingsPage: String, CaseIterable, Sendable, Identifiable {
  case notch, notifications, agents, plugins, general, about
  public var id: String { rawValue }

  public static let sidebar: [SettingsPage] = allCases

  public var title: String {
    switch self {
    case .notch: return "Notch"
    case .general: return "General"
    case .notifications: return "Notifications"
    case .agents: return "Agents"
    case .plugins: return "Plugins"
    case .about: return "About"
    }
  }

  /// Sekcje strony w kolejności `SettingsSection.allCases`; na Agents podłączenie stoi przed modelami.
  public var sections: [SettingsSection] {
    self == .agents ? [.claude, .models] : SettingsSection.allCases.filter { $0.page == self }
  }

  /// Strony z co najmniej jedną widoczną sekcją (te same warunki co `SettingsSection.visible`).
  public static func visible(remote: Bool = false,
                             plugins: [PluginID: Bool]? = nil) -> [SettingsPage] {
    let shown = Set(SettingsSection.visible(remote: remote, plugins: plugins))
    return allCases.filter { p in p == .plugins || p.sections.contains(where: shown.contains) }
  }
}

/// Sterownik ekranu modułu (z `UsbDisplayDriverState` + instalacja w toku).
public enum ModuleDriverRow: Equatable, Sendable {
  case installed
  case needsInstall(update: Bool)
  case installing
  /// Instalacja nie wyszła (anulowanie monitu hasła to nie błąd — wraca `needsInstall`).
  case failed
}

public struct ModulePaneInput: Equatable, Sendable {
  public var present: Bool
  public var driver: ModuleDriverRow
  public var inputMonitoring: PermissionReading
  /// Pytaliśmy już o Monitorowanie wejścia (po odmowie: „Open Settings”).
  public var inputMonitoringAsked: Bool

  public init(present: Bool, driver: ModuleDriverRow, inputMonitoring: PermissionReading,
              inputMonitoringAsked: Bool = false) {
    self.present = present
    self.driver = driver
    self.inputMonitoring = inputMonitoring
    self.inputMonitoringAsked = inputMonitoringAsked
  }
}

public enum ModulePane {
  public static let title = "Connect moduleONE"
  public static let optional = "optional"
  public static let lead = "modularOS works fully without it. With moduleONE the board also sits on your desk and answers to touch."
  public static let note = "macOS may ask to quit and reopen modularOS. You land back here."

  public static func driverRow(from state: UsbDisplayDriverState, installing: Bool) -> ModuleDriverRow {
    if installing { return .installing }
    switch state {
    case .installed, .running: return .installed
    case .notInstalled: return .needsInstall(update: false)
    case .outdated: return .needsInstall(update: true)
    }
  }

  /// Wiersze: moduł → sterownik → Monitorowanie wejścia → test dotyku; pierwszy niespełniony aktywny, dalsze wygaszone.
  public static func rows(_ i: ModulePaneInput) -> [OnbRow] {
    var out: [OnbRow] = []
    var blocked = false

    // 1. moduł na USB
    if i.present {
      out.append(OnbRow(id: "module", icon: .module, title: "moduleONE", subtitle: "Connected over USB-C.",
                        trailing: .status("Connected", .ok, dot: true)))
    } else {
      out.append(OnbRow(id: "module", icon: .module, title: "moduleONE",
                        subtitle: "Plug moduleONE into a USB-C port on this Mac.",
                        trailing: .status("Not connected", .neutral, dot: false)))
      blocked = true
    }

    // 2. sterownik ekranu (osobny przycisk, DT-19)
    let dTitle = "Display driver"
    let dPurpose = "Lets macOS draw the board on moduleONE."
    switch i.driver {
    case .installed:
      out.append(OnbRow(id: "driver", icon: .driver, title: dTitle, subtitle: dPurpose,
                        trailing: .status("Installed", .ok, dot: true), look: blocked ? .locked : .normal))
    case .installing:
      out.append(OnbRow(id: "driver", icon: .driver, title: dTitle, subtitle: "macOS asks for your password once.",
                        trailing: .status("Installing…", .neutral, dot: false)))
      blocked = true
    case let .needsInstall(update):
      out.append(OnbRow(id: "driver", icon: .driver, title: dTitle,
                        subtitle: update ? "A newer driver ships with modularOS." : dPurpose,
                        trailing: .button(OnbButton(update ? "Update" : "Install", style: blocked ? .secondary : .primary,
                                                    enabled: !blocked, action: .settings(.installDriver))),
                        look: blocked ? .locked : .normal))
      blocked = true
    case .failed:
      out.append(OnbRow(id: "driver", icon: .driver, title: dTitle,
                        subtitle: "The driver did not install. Try again.", hint: true,
                        trailing: .button(OnbButton("Try again", style: .secondary, enabled: !blocked,
                                                    action: .settings(.installDriver))),
                        look: blocked ? .locked : .normal))
      blocked = true
    }

    // 3. Monitorowanie wejścia
    let imTitle = "Input Monitoring"
    let imPurpose = "So a tap on the module acts as a touch, not a cursor jump."
    let imAllowed = i.inputMonitoring == .allowed
    if imAllowed {
      out.append(OnbRow(id: "inputMonitoring", icon: .keyboard, title: imTitle, subtitle: imPurpose,
                        trailing: .status("Allowed", .ok, dot: true), look: blocked ? .locked : .normal))
    } else {
      let refused = i.inputMonitoring == .denied || i.inputMonitoring == .restricted
        || (i.inputMonitoring == .notAllowed && i.inputMonitoringAsked)
      if refused && !blocked {
        out.append(OnbRow(id: "inputMonitoring", icon: .keyboard, title: imTitle,
                          subtitle: "Turned off for modularOS. In System Settings open Privacy & Security › Input Monitoring and switch modularOS on.",
                          hint: true,
                          trailing: .button(OnbButton("Open Settings", style: .secondary,
                                                      action: .settings(.openInputMonitoringSettings)))))
      } else {
        out.append(OnbRow(id: "inputMonitoring", icon: .keyboard, title: imTitle, subtitle: imPurpose,
                          trailing: .button(OnbButton("Allow", style: blocked ? .secondary : .primary, enabled: !blocked,
                                                      action: .settings(.allowInputMonitoring))),
                          look: blocked ? .locked : .normal))
      }
      blocked = true
    }

    // 4. test dotyku
    out.append(OnbRow(id: "touchTest", icon: .touch, title: "Touch test", subtitle: "Tap three dots on the module.",
                      trailing: .button(OnbButton("Start", style: .secondary, enabled: !blocked,
                                                  action: .settings(.touchTest))),
                      look: blocked ? .locked : .normal))
    return out
  }

  /// „Disconnect moduleONE” tylko przy podłączonym module.
  public static func showsDisconnect(_ i: ModulePaneInput) -> Bool { i.present }
}
