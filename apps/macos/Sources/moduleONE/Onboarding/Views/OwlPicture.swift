// Karta 4 (WP-ONBOARDING-WCIECIE §3): głowa osoby wysuwa się po prawej stronie kamery ze znakiem „?”, klik otwiera
// rozmowę z superagentem. Wcięcie wyłączone: powiadomienie macOS, a bez niego sama rozmowa.
import MOCore
import SwiftUI

struct OwlPicture: View {
  static let length = 3.8
  let owl: TourOwl
  let key: String
  let t: Double

  var body: some View {
    typealias L = TourBandLayout
    return GeometryReader { g in
      let mid = g.size.width / 2
      switch owl {
      case .notch:
        let out = TourMotion.ramp(t, 0.5, 0.6), wing = TourAsk.width + 6
        TourScreen(left: L.half(TourDots.width), right: L.bare + (L.half(wing) - L.bare) * out) {
          TourDots()
        } rightWing: {
          TourAsk(asks: TourMotion.ramp(t, 1.1, 0.3)).offset(x: -(wing + L.gap) * (1 - out)).opacity(out)
        } below: {
          EmptyView()
        }
        let ask = CGPoint(x: mid + L.camera / 2 + L.gap + wing / 2 - 7, y: L.band / 2 + 11)
        talk(x: mid + 46, from: 2.6)
        cursor(to: ask, from: CGPoint(x: mid + 190, y: 130))
      case .notification:
        TourScreen(left: L.bare, right: L.bare) { EmptyView() } rightWing: { EmptyView() } below: { EmptyView() }
        let come = TourMotion.ramp(t, 0.5, 0.6)
        banner.offset(x: g.size.width - 286 + 300 * (1 - come), y: 50).opacity(come)
        cursor(to: CGPoint(x: g.size.width - 150, y: 92), from: CGPoint(x: mid - 40, y: 140))
      case .superagentOnly:
        TourTalk(key: key).scaleEffect(1.15).position(x: mid, y: g.size.height / 2).opacity(TourMotion.ramp(t, 0.3, 0.5))
      }
    }
  }

  private func talk(x: CGFloat, from: Double) -> some View {
    let k = TourMotion.ramp(t, from, 0.45)
    return TourTalk(key: key).scaleEffect(0.86 + 0.14 * k, anchor: .top).opacity(k)
      .position(x: x, y: TourBandLayout.band + 12 + TourTalk.size.height / 2)
  }

  private func cursor(to: CGPoint, from: CGPoint) -> some View {
    TourCursor(tip: TourMotion.mix(from, to, TourMotion.ramp(t, 1.6, 0.7)), press: TourMotion.bump(t, 2.35, 0.3))
      .opacity(TourMotion.ramp(t, 1.5, 0.2))
  }

  /// Powiadomienie tak, jak wysyła je silnik: „Question from …” i treść pytania.
  private var banner: some View {
    HStack(spacing: 11) {
      TourGlauka.owl(GlaukaFrame(0, 0, 0)).frame(width: 37, height: 40)
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: "Question from Ann").fontWeight(.semibold).foregroundStyle(WidgetUI.tx)
        Text(verbatim: "When do we launch?").foregroundStyle(WidgetUI.tx2)
      }
      .font(WidgetUI.sans(13))
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 13)
    .frame(width: 270, height: 60)
    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(WidgetUI.line))
    .compositingGroup()
    .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
  }
}
