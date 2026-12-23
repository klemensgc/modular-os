// Karta 1 (WP-ONBOARDING-WCIECIE §3): kropki po lewej stronie kamery zapalają się po kolei, kursor na nie najeżdża i pod
// pasem rozwija się lista z tymi samymi kropkami. Wcięcie wyłączone: kropki gasną i zostaje sama kamera.
import MOCore
import SwiftUI

struct DotsPicture: View {
  static let length = 4.2, offLength = 0.8
  let on: Bool
  let engine: WidgetEngine
  let t: Double

  private static let rows: [(project: String, name: String, state: String)] =
    [("website", "Pricing page", "working"), ("budget", "Sign-off", "needs you"), ("docs", "Release notes", "done")]
  private static let half: CGFloat = 172, row: CGFloat = 27

  var body: some View {
    typealias L = TourBandLayout
    let open = on ? TourMotion.ramp(t, 2.7, 0.5) : 0, off = on ? 0 : TourMotion.ramp(t, 0.1, 0.5)
    let rest = L.half(TourDots.width)
    let left = rest + (Self.half - rest) * open - (rest - L.bare) * off
    let right = L.bare + (Self.half - L.bare) * open
    return GeometryReader { g in
      let mid = g.size.width / 2
      let dots = CGPoint(x: mid - L.camera / 2 - L.gap - TourDots.width + 4, y: L.band / 2 + 5)
      let start = CGPoint(x: mid + 120, y: 128)
      TourScreen(left: left, right: right, height: L.band + (3 * Self.row + 18) * open) {
        TourDots(lit: { on ? TourMotion.ramp(t, 0.5 + 0.25 * Double($0), 0.3) : 1 - off },
                 scale: { on && $0 == 1 ? 1 + 0.3 * TourMotion.bump(t, 1.35, 0.7) : 1 })
          .opacity(1 - min(1, 3 * off))
      } rightWing: {
        EmptyView()
      } below: {
        list.padding(.top, 8).opacity(TourMotion.ramp(t, 2.95, 0.4))
      }
      if on {
        TourCursor(tip: TourMotion.mix(start, dots, TourMotion.ramp(t, 2, 0.7))).opacity(TourMotion.ramp(t, 1.9, 0.2))
      }
    }
  }

  private var list: some View {
    VStack(spacing: 0) {
      ForEach(0..<3, id: \.self) { i in
        let r = Self.rows[i]
        HStack(spacing: 8) {
          Circle().fill(TourDots.hues[i].color).frame(width: 7, height: 7)
          EngineLogo(engine: engine, size: 12)
          Text(verbatim: "\(r.project) · \(r.name)").fontWeight(.semibold).foregroundStyle(WidgetUI.tx)
          Spacer(minLength: 8)
          Text(verbatim: r.state).foregroundStyle(WidgetUI.dim)
        }
        .font(WidgetUI.sans(13))
        .lineLimit(1)
        .frame(height: Self.row)
      }
    }
    .padding(.horizontal, 18)
    .frame(width: 2 * Self.half)
  }
}
