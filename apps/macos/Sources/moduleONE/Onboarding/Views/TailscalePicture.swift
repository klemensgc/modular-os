// Karta 3 (WP-ONBOARDING-WCIECIE §3): dwa Maki i prywatna linia między nimi. Pytanie płynie w prawo, odpowiedź wraca
// w lewo, raz. Dopóki nie ma z kim rozmawiać (bez Tailscale, wyłączony, czeka na zgodę, nikogo w sieci), linia
// jest przerywana i nic nią nie płynie.
import MOCore
import SwiftUI

struct TailscalePicture: View {
  static let length = 4.0
  let network: TourNetwork
  let t: Double

  private static let lid = CGSize(width: 112, height: 74), apart: CGFloat = 146
  private var open: Bool { network == .on || network == .unknown }

  var body: some View {
    GeometryReader { g in
      let mid = g.size.width / 2, y: CGFloat = 60
      let from = mid - Self.apart + Self.lid.width / 2 + 10, to = mid + Self.apart - Self.lid.width / 2 - 10
      let line = Path { p in p.move(to: CGPoint(x: from, y: y)); p.addLine(to: CGPoint(x: to, y: y)) }
      ZStack(alignment: .topLeading) {
        mac(TourPeople.you, "You").position(x: mid - Self.apart, y: 76)
        mac(TourPeople.ann, "Ann").position(x: mid + Self.apart, y: 76)
        if open {
          line.trim(from: 0, to: TourMotion.ramp(t, 0.5, 0.7)).stroke(WidgetUI.tx2, style: StrokeStyle(lineWidth: 2, lineCap: .round))
          TourQuestion(size: 24)
            .position(x: from + (to - from) * (0.06 + 0.74 * TourMotion.ramp(t, 1.4, 1)), y: y - 22)
            .opacity(TourMotion.ramp(t, 1.3, 0.2))
          TourPaper().frame(width: 20, height: 25)
            .position(x: to - (to - from) * (0.06 + 0.74 * TourMotion.ramp(t, 2.7, 1)), y: y + 24)
            .opacity(TourMotion.ramp(t, 2.6, 0.2))
        } else {
          line.stroke(WidgetUI.faint, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 8]))
        }
      }
    }
  }

  private func mac(_ head: MPHead, _ name: String) -> some View {
    VStack(spacing: 0) {
      RoundedRectangle(cornerRadius: 9, style: .continuous).fill(WidgetUI.desk)
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(WidgetUI.faint, lineWidth: 2))
        .overlay(alignment: .top) {
          UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3).fill(WidgetUI.faint).frame(width: 24, height: 6)
        }
        .overlay(PersonHead(head: head).frame(width: 54, height: 44).offset(y: 4))
        .frame(width: Self.lid.width, height: Self.lid.height)
      UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5).fill(WidgetUI.faint)
        .frame(width: Self.lid.width + 22, height: 6)
      Text(verbatim: name).font(WidgetUI.sans(13)).foregroundStyle(WidgetUI.tx2).padding(.top, 8)
    }
    .fixedSize()
  }
}
