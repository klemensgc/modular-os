// Jeden wiersz „co jeszcze zrobić” w karcie przy wcięciu (WP-3.0 §8, §10): zastępuje kreator i okna, które otwierały
// się same. Najwyżej jeden naraz; klik otwiera właściwe miejsce, sam niczego nie zmienia.
import Foundation

public enum NotchSetup: String, Equatable, Sendable, CaseIterable {
  /// Na tym Macu agentów prowadzi budowa ze źródeł.
  case useThisApp
  /// Claude Code i Codex nie są podłączone.
  case connect
  /// Nowa wersja przygotowana w tle (budowa ze źródeł) czeka na restart.
  case restart
  /// Z tą wersją zmieniła się wtyczka Obsidiana.
  case plugin
  /// Mac z wersji 2 bez silnika: pytania do ludzi i /ask zniknęły z aplikacji, wracają z silnikiem.
  case askTeam
  /// Raporty użycia: nic nie wychodzi, dopóki człowiek nie zobaczy, co byłoby wysyłane.
  case reports

  public var title: String {
    switch self {
    case .useThisApp: return "Use this app"
    case .restart: return "Update ready"
    case .connect: return "Connect Claude Code and Codex"
    case .plugin: return "Update the Obsidian plugin"
    case .askTeam: return "Ask your team from Claude"
    case .reports: return TelemetryCopy.noticeTitle
    }
  }

  public var text: String {
    switch self {
    case .useThisApp: return "Another build runs your agents."
    case .restart: return "Restart modularOS to finish."
    case .connect: return "So every session shows up here."
    case .plugin: return "It changed with this version."
    case .askTeam: return "Set up"
    case .reports: return TelemetryCopy.noticeText
    }
  }

  /// Propozycja, której można nie chcieć: krzyżyk zamyka ją na zawsze.
  public var closable: Bool { self == .askTeam }

  public static func pick(chooseFirst: Bool, hooks: HooksState?, restart: Bool = false, plugin: Bool = false, askTeam: Bool = false,
                          reports: Bool) -> NotchSetup? {
    if chooseFirst { return .useThisApp }
    if hooks == .missing { return .connect }
    if restart { return .restart }
    if plugin { return .plugin }
    if askTeam { return .askTeam }
    return reports ? .reports : nil
  }

  // MARK: „Ask your team from Claude”

  /// true = wersja 2 działała na tym Macu (zapisuje raz `Plugins.mergeMultiplayerOnce`), false = zamknięte krzyżykiem.
  static let askTeamKey = "notch.askTeam"
  public static func askTeamPending(_ s: FlagStorage) -> Bool { s.object(forKey: askTeamKey) as? Bool ?? false }
  public static func closeAskTeam(_ s: FlagStorage) { s.set(false, forKey: askTeamKey) }
}
