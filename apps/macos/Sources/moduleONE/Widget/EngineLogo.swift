// Logo silnika sesji (WP-NOTCH-DOPASOWANIE §6.1): oficjalne znaki Claude i OpenAI (Codex) ze ścieżek prototypu B
// (`EngineLogoPaths`, parser `SVGPathData` w MOCore) — nic z sieci, bez plików zasobów. Claude kolorem znaku marki
// (`WidgetUI.claudeMark`), Codex monochromatycznie (`tx2`). 12 pt w wierszu, 11 pt w pigułce „+”, 12 pt w menu silników
// (tam obraz: Codex jako szablon w kolorze tekstu menu).
import AppKit
import MOCore
import SwiftUI

/// Kształt logo w prostokącie (viewBox 24 × 24 skalowany do mniejszego boku).
struct EngineLogoShape: Shape {
  let engine: WidgetEngine

  func path(in rect: CGRect) -> Path {
    guard let cg = EngineLogo.cgPath(engine) else { return Path() }
    let side = min(rect.width, rect.height)
    let s = side / CGFloat(EngineLogoPaths.viewBox)
    var t = CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2).scaledBy(x: s, y: s)
    return Path(cg.copy(using: &t) ?? cg)
  }
}

struct EngineLogo: View {
  let engine: WidgetEngine
  var size: CGFloat = WidgetRowFaceLayout.logo

  var body: some View {
    EngineLogoShape(engine: engine)
      .fill(EngineLogo.color(engine))
      .frame(width: size, height: size)
      .help(engine.title)
      .accessibilityLabel(engine.title)
  }

  static func color(_ e: WidgetEngine) -> Color { e == .claude ? WidgetUI.claudeMark : WidgetUI.tx2 }

  /// Ścieżki policzone raz (parser w MOCore; zła ścieżka = brak logo, nigdy wyjątek w widoku).
  private static let paths: [WidgetEngine: CGPath] = {
    var out: [WidgetEngine: CGPath] = [:]
    for e in WidgetEngine.allCases { out[e] = try? SVGPathData.path(EngineLogoPaths.d(e)) }
    return out
  }()

  static func cgPath(_ e: WidgetEngine) -> CGPath? { paths[e] }

  /// Obraz do pozycji menu silników (12 pt). Claude w kolorze znaku, Codex jako szablon (kolor tekstu menu, wyszarzony
  /// razem z pozycją).
  static func menuImage(_ e: WidgetEngine, enabled: Bool = true, size: CGFloat = WidgetRowFaceLayout.logo) -> NSImage? {
    guard let cg = cgPath(e) else { return nil }
    let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
      guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
      let s = rect.width / CGFloat(EngineLogoPaths.viewBox)
      var t = CGAffineTransform(scaleX: s, y: s)
      guard let p = cg.copy(using: &t) else { return false }
      ctx.addPath(p)
      ctx.setFillColor(e == .claude ? WidgetTokens.claudeMark.cg(enabled ? 1 : 0.4) : CGColor(gray: 0, alpha: 1))
      ctx.fillPath()
      return true
    }
    img.isTemplate = e == .codex
    img.accessibilityDescription = e.title
    return img
  }
}
