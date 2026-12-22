// Settings › Plugins › Other Macs: akcje strony (`MultiplayerSettingsActions`), barwy i kroje wspólne z About
// (`MPSurface`) i znak maszyny. Samą stronę rysuje `MultiplayerClassicView`.
import AppKit
import MOCore
import SwiftUI

struct MultiplayerSettingsActions {
  var press: (MPStroke) -> Void = { _ in }
  var perform: (MPAction) -> Void = { _ in }
  var focus: (MPFocus) -> Void = { _ in }
  /// Zdarzenie klawiatury (`MultiplayerPanel.key`); wynik: czy panel je wziął.
  var key: (MPKeyEvent) -> Bool = { _ in false }
  /// `esc` z okna: true, gdy panel coś nim zrobił (zdjął zdanie); false = okno wraca do listy.
  var escape: (MPKeyEvent) -> Bool = { _ in false }
  /// „Pair a Mac” przy Macu z listy sieci (`MultiplayerPanel.inviteNearby`); drugi argument = konto Tailscale albo nil.
  var inviteNearby: (MPNearbyMac, String?) -> Void = { _, _ in }
  /// Przełącznik „Let this Mac send prompts here” przy własnym Macu (`MultiplayerPanel.macPrompts`).
  var macPrompts: (String, Bool) -> Void = { _, _ in }

  /// `esc` z okna do panelu: panel bierze go, gdy coś nim zmienia (zdanie stanu, uzbrojony gest);
  /// bez zmiany false i okno wraca do listy. Wspólne dla kontrolera okna i uprzęży.
  static func escape(_ p: MultiplayerPanel, _ e: MPKeyEvent) -> Bool {
    let before = p.model
    _ = p.key(e)
    return p.model != before
  }
}

/// Barwy tonów Settings i krój maszynowy znaku maszyny.
enum MPSurface {
  static let tx = SurfaceTokens.text.color
  static let tx2 = SurfaceTokens.value.color
  static let dim = SurfaceTokens.muted.color
  static let copper = SurfaceTokens.working.color
  static let amber = SurfaceTokens.waiting.color
  static let red = SurfaceTokens.failed.color
  static let markLine = SurfaceTokens.macSignLine.color

  static func color(_ t: MPTone) -> Color {
    switch t {
    case .tx: return tx
    case .tx2: return tx2
    case .dim: return dim
    case .amber: return amber
    case .red: return red
    case .copper: return copper
    }
  }

  private static let hasJetBrains = NSFontManager.shared.availableFontFamilies.contains("JetBrains Mono")
  /// JetBrains Mono albo SF Mono.
  static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    hasJetBrains ? .custom("JetBrains Mono", size: size).weight(weight) : .system(size: size, weight: weight, design: .monospaced)
  }
}

struct MachineMark: View {
  let label: String
  var dimmed = false

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 3.3, style: .continuous)
        .stroke(MPSurface.markLine, lineWidth: 1.25)
        .frame(width: 18.7, height: 10.6)
      Text(label).font(MPSurface.mono(9, .bold)).foregroundStyle(MPSurface.tx)
    }
    .opacity(dimmed ? 0.45 : 1)
  }
}
