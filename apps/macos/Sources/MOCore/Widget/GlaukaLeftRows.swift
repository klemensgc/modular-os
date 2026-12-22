// Lewa powierzchnia sowy: Look, linia klawiszy i klawisze szkicu do agenta na innym Twoim Macu. Wiersze
// stoją jako wiersze rozmowy po lewej stronie postaci, a nie w okienku pod wcięciem ani w dymku pod widgetem.
// Czysta logika: co stoi w wierszu i jaka linia klawiszy (lewa część i pozycja poboczna dosunięta do prawej). Rysuje aplikacja (`GlaukaLeftRows`).
import Foundation

/// Linia klawiszy lewej powierzchni: lewa część i pozycje poboczne po prawej (decyzja D3 = B).
public struct GlaukaKeyLine: Equatable, Sendable {
  public var left: [GlaukaSurface.Key]
  public var right: [GlaukaSurface.Key]
  public init(_ left: [GlaukaSurface.Key], _ right: [GlaukaSurface.Key] = []) {
    self.left = left
    self.right = right
  }

  public var text: String { (left + right).map { $0.word.isEmpty ? $0.key : ($0.key.isEmpty ? $0.word : "\($0.key) \($0.word)") }.joined(separator: "|") }

  /// Co z linii widać przy szerokości `width`. Na powierzchni ze szkicem do agenta na innym Macu (`yields`) jedna
  /// reguła ustępowania (`SurfaceYield.keyLine`); bez niego linia jak przedtem: cała, prawa część od
  /// `GlaukaSurface.rightKeysMinWidth`.
  public func shown(width: CGFloat, yields: Bool) -> (line: GlaukaKeyLine, showsRight: Bool) {
    yields ? (SurfaceYield.keyLine(self, width: width), true) : (self, GlaukaSurface.showsRightKeys(width: width))
  }
}

// MARK: - Look (W8)

public enum GlaukaLookRow {
  /// Linia przy Look. Pytanie o sekret: pozycje bez klawisza (odpowiada tylko kursor, WP-SUPERAGENT-CC §16.6),
  /// jedyny klawisz to `esc` (anuluje, niczego nie wysyła).
  public static func keys(phase: GlaukaLookPhase) -> GlaukaKeyLine {
    switch phase {
    case .askingSecret:
      return GlaukaKeyLine([.init("", "send text only"), .init("", "send anyway"), .init("esc", "cancel")])
    default:
      return GlaukaKeyLine([.init("esc", "cancel")])
    }
  }

  /// W trakcie zrzutu i po wysłaniu.
  public static let looking = "Looking…"
}

// MARK: - szkic do agenta na innym Twoim Macu

/// Gest szkicu do agenta na innym Macu (wykonuje `OwnDesk`).
public enum OwnDraftKey: Equatable, Sendable { case enter, sendAsShown, copy, speak, owl, escape }

/// Cel klawisza na powierzchni samego szkicu do agenta na innym Macu (`OwnDraftKeys.ownSurfaceRoute`).
public enum GlaukaOwnSurfaceRoute: Equatable, Sendable {
  case own(OwnDraftKey)
  /// Bez szkicu: `esc` zamyka powierzchnię z liniami po `↵`.
  case dismiss
  case none
}

public enum OwnDraftKeys {
  /// Klawisz albo klik w pozycję linii klawiszy szkicu do agenta na innym Macu (wykonuje `OwnDesk`). Zdanie stanu
  /// w miejscu klawisza nie jest przyciskiem.
  /// Wysyłka szkicu (`send`, `try again`, `send as shown`) to wyłącznie klik w pozycję bez klawisza (D10 z 14.12:
  /// żadnych `↵`/`⌘↵` na kartach zgody i wysyłki), więc `↵` i `⌘↵` przy szkicu nic nie robią.
  public static func ownAction(_ k: GlaukaSurface.Key) -> OwnDraftKey? {
    switch k.key {
    case "":
      guard k.tone == nil else { return nil }
      if k.word == OwnDraft.sendAsShownWord { return .sendAsShown }
      if k.word == OwnDraft.tryAgainWord || k.word.hasSuffix(OwnDraft.enterWordTail) { return .enter }
      return nil
    case "↵", "⌘↵": return nil
    case "⌘C": return .copy
    case "⌘D": return .speak
    case "⇥": return .owl
    case "esc": return .escape
    default: return nil
    }
  }

  /// Klawisz albo klik na powierzchni samego szkicu do agenta na innym Macu (bez odpowiedzi Glauki obok). Powtórzenie
  /// przytrzymanego klawisza nic nie robi, jak w panelu (`MPKeyRoute`): ani `esc`, ani `⌘C` i `⌘D`.
  /// Bez szkicu (zostały same linie po `↵`) `esc` zamyka powierzchnię, a `⌘D` mówi.
  public static func ownSurfaceRoute(_ k: GlaukaSurface.Key, hasDraft: Bool, isRepeat: Bool) -> GlaukaOwnSurfaceRoute {
    if isRepeat { return .none }
    guard hasDraft else {
      switch k.key {
      case "esc": return .dismiss
      case "⌘D": return .own(.speak)
      default: return .none
      }
    }
    return ownAction(k).map { .own($0) } ?? .none
  }
}
