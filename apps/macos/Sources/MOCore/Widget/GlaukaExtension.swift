// Karta szkicu i rozmowa jako jedna powierzchnia — czysta logika dwóch
// kształtów w jednym oknie pod wcięciem — lista agentów w skorupie (szerokość rozłożonego widgetu, środkiem na wcięciu)
// i powierzchnia ZAWSZE po lewej. Obok postaci (między nimi stoi postać 52 pt, 8 pt od skorupy i 12 pt od powierzchni),
// a przy braku miejsca węższa (do 300 pt), potem pod postacią. Po prawej nigdy; linii i wypustki do adresata nie ma.
// Tu: ramki obu kształtów w układzie okna (y w dół), ruch wysunięcia, widoczność okien Glauki na zrzutach
// i wybór okna dla Look. Widoki tylko to rysują.
import CoreGraphics
import Foundation

public struct GlaukaExtensionLayout: Equatable, Sendable {
  /// Forma wspólna U2: 360 pt, najmniej 300 pt; wysokość z treści, najwyżej 320 pt.
  public static let maxWidth: CGFloat = SurfaceTokens.width
  public static let minWidth: CGFloat = SurfaceTokens.minWidth
  public static let maxExtensionHeight: CGFloat = 320
  /// Powierzchnia ↔ postać.
  public static let gap: CGFloat = 12
  /// Postać 52 pt + 8 pt do skorupy.
  public static let figureSlot: CGFloat = 52 + 8
  /// Pod postacią: 56 pt postaci + 6 pt.
  public static let belowDrop: CGFloat = 56 + 6
  public static let radius: CGFloat = SurfaceTokens.radius
  /// Szerokość listy, gdy W1 nie podał geometrii rozłożonego widgetu.
  public static let defaultListWidth: CGFloat = 400
  /// Margines od krawędzi ekranu.
  public static let screenMargin: CGFloat = 8
  /// Kropka wiersza listy: środek 14 pt od krawędzi czerni (forma wspólna).
  public static let dotInset: CGFloat = 14

  public var listWidth: CGFloat
  /// Szerokość powierzchni (300…360).
  public var width: CGFloat
  /// Powierzchnia pod postacią zamiast obok niej.
  public var below: Bool

  public init(listWidth: CGFloat = defaultListWidth, width: CGFloat = maxWidth, below: Bool = false) {
    self.listWidth = listWidth
    self.width = width
    self.below = below
  }

  /// Lista ma szerokość rozłożonego widgetu, a gdy skorupa jest szersza — szerokość skorupy.
  public static func listWidth(expandedWidth: CGFloat, shellWidth: CGFloat?) -> CGFloat {
    max(expandedWidth, shellWidth ?? 0)
  }

  /// `room` = lewa krawędź skorupy − lewa krawędź ekranu − 8. Obok postaci, gdy `room − 72 ≥ 300`; inaczej pod postacią
  /// (`room − 12`); przy bardzo ciasnym ekranie pod postacią w tym, co zostało (najmniej 300 pt).
  public static func fit(room: CGFloat) -> (width: CGFloat, below: Bool) {
    let beside = room - gap - figureSlot
    if beside >= minWidth { return (min(maxWidth, beside), false) }
    return (min(maxWidth, max(minWidth, room - gap)), true)
  }

  /// Układ z tego, co wie W1. Bez skorupy albo poza kartą: nil.
  public static func make(shell: CGRect?, cardScene: Bool, expandedWidth: CGFloat?, visible: CGRect) -> GlaukaExtensionLayout? {
    guard let s = shell, cardScene else { return nil }
    let w = listWidth(expandedWidth: expandedWidth ?? defaultListWidth, shellWidth: s.width)
    let room = (s.midX - w / 2) - visible.minX - screenMargin
    let f = fit(room: room)
    return GlaukaExtensionLayout(listWidth: w, width: f.width, below: f.below)
  }

  public var windowWidth: CGFloat { listX + listWidth }
  public var listX: CGFloat { width + Self.gap + (below ? 0 : Self.figureSlot) }
  public var extensionX: CGFloat { 0 }
  public var extensionTop: CGFloat { below ? Self.belowDrop : 0 }

  /// Lewa krawędź okna (punkty ekranu), tak żeby środek listy stał na środku wcięcia.
  public func windowX(notchMidX: CGFloat) -> CGFloat { notchMidX - listWidth / 2 - listX }

  /// Ramki w układzie okna (y w dół).
  public func listFrame(height: CGFloat) -> CGRect { CGRect(x: listX, y: 0, width: listWidth, height: height) }
  public func extensionFrame(height: CGFloat) -> CGRect {
    CGRect(x: extensionX, y: extensionTop, width: width, height: min(height, Self.maxExtensionHeight))
  }

  /// Okno ma wysokość wyższego z kształtów; lista nie zależy od wysokości powierzchni.
  public func windowHeight(list: CGFloat, extension ext: CGFloat) -> CGFloat {
    max(list, extensionTop + min(ext, Self.maxExtensionHeight))
  }

  /// Środek kropki wiersza listy.
  public var dotX: CGFloat { listX + Self.dotInset }
}

/// Ruch wysunięcia: 24 pt → 0 i przezroczystość 0 → 1 w 0,18 s (easeInEaseOut); przy „Reduce Motion” samo przenikanie.
public enum GlaukaExtensionMotion {
  public static let distance: CGFloat = 12
  public static let seconds: Double = 0.18

  /// Przesunięcie w osi x przy postępie `p` (0 = schowane pod krawędzią listy, 1 = na miejscu).
  public static func offset(progress p: Double, reduceMotion: Bool) -> CGFloat {
    guard !reduceMotion else { return 0 }
    return CGFloat(1 - min(max(p, 0), 1)) * distance
  }

  public static func opacity(progress p: Double) -> Double { min(max(p, 0), 1) }
}

// MARK: - zrzuty ekranu

/// Okna Glauki na zrzutach i w udostępnianiu ekranu. Sejf zawsze poza (pokazuje sekrety).
public enum GlaukaShareVisibility: Equatable, Sendable {
  case visible, hidden

  public enum Window: Equatable, Sendable { case owl, desk, vault }

  public static func of(_ w: Window, hideGlauka: Bool) -> GlaukaShareVisibility {
    switch w {
    case .vault: return .hidden
    case .owl, .desk: return hideGlauka ? .hidden : .visible
    }
  }

  public static let settingTitle = "Hide Glauka from screenshots and screen sharing"
  public static let settingSub = "Her drafts and the owl stay out of screenshots, recordings and shared screens. Secrets are always hidden."
}

/// Look: okno do zrzutu — pierwsze od przodu, warstwa 0, NIE z procesu modularOS, widoczne, nie drobne.
/// Dzięki temu (i filtrowi `excludingApplications` w zapasowym zrzucie całego ekranu) okna Glauki nie trafiają do
/// jej własnego zrzutu, nawet gdy są widoczne dla innych programów do zrzutów.
public enum GlaukaLookFront {
  public struct Window: Equatable, Sendable {
    public var id: UInt32
    public var pid: Int32
    public var layer: Int
    public var alpha: Double
    public var bounds: CGRect
    public init(id: UInt32, pid: Int32, layer: Int, alpha: Double, bounds: CGRect) {
      self.id = id; self.pid = pid; self.layer = layer; self.alpha = alpha; self.bounds = bounds
    }
  }

  /// `windows` w kolejności od przodu (jak `CGWindowListCopyWindowInfo`).
  public static func pick(_ windows: [Window], ownPID: Int32) -> Window? {
    windows.first { w in
      w.layer == 0 && w.pid != ownPID && w.alpha > 0.05 && w.bounds.width >= 120 && w.bounds.height >= 80
    }
  }

  /// Ramka okna z `CGWindow` (globalnie, y w dół od górnej krawędzi ekranu głównego) w punktach ekranu AppKit
  /// (y w górę od dolnej krawędzi ekranu głównego). Oba układy mają początek na ekranie głównym, więc wystarcza jego
  /// wysokość także dla okien na innych monitorach (ujemne współrzędne, ekran nad albo pod głównym).
  public static func screenRect(cgBounds b: CGRect, primaryHeight h: CGFloat) -> CGRect {
    CGRect(x: b.minX, y: h - b.maxY, width: b.width, height: b.height)
  }
}

// MARK: - kontrast listy

/// Kontrast tekstu w liście karty (WCAG 2): przygaszony wiersz nieosiągalnego agenta zostaje czytelny (≥ 4,5:1 na tle
/// karty); „nieosiągalny” znaczy szara kropka, nie blady tekst.
public enum GlaukaContrast {
  /// Tło karty (skorupa) i tekst przygaszonego wiersza (token `dim`).
  public static let cardBackground: UInt32 = 0x000000
  public static let dimmedText: UInt32 = 0x948E86
  public static let minimum = 4.5
  /// Krycie przygaszonego wiersza: tekst się nie blaknie.
  public static let dimmedRowOpacity = 1.0

  public static func luminance(_ rgb: UInt32) -> Double {
    func ch(_ v: UInt32) -> Double {
      let c = Double(v & 0xFF) / 255
      return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * ch(rgb >> 16) + 0.7152 * ch(rgb >> 8) + 0.0722 * ch(rgb)
  }

  /// Kontrast koloru `fg` z kryciem `alpha` na tle `bg`.
  public static func ratio(_ fg: UInt32, on bg: UInt32, alpha: Double = 1) -> Double {
    func mix(_ shift: UInt32) -> UInt32 {
      let f = Double((fg >> shift) & 0xFF), b = Double((bg >> shift) & 0xFF)
      return UInt32((f * alpha + b * (1 - alpha)).rounded()) << shift
    }
    let c = mix(16) | mix(8) | mix(0)
    let a = luminance(c), b = luminance(bg)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }
}
