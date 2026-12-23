// Karta 2 (WP-ONBOARDING-WCIECIE §3): trzy polecenia wpisują się po kolei, a przy każdym staje to, do kogo prowadzi:
// pytanie u Ann, plik u Toma, własna sowa. Ten sam obrazek ma karta bez silnika (5e).
import MOCore
import SwiftUI

struct SkillsPicture: View {
  static let length = 4.8
  let key: String
  let t: Double

  private var lines: [(command: String, rest: String)] {
    [("\(key)ask", " Ann When do we launch?"), ("\(key)send-file", " Tom report.pdf"), ("\(key)superagent", "")]
  }

  var body: some View {
    VStack(spacing: 0) {
      ForEach(0..<3, id: \.self) { i in
        let from = 0.4 + 1.45 * Double(i), typed = min(1, max(0, (t - from) / 0.85))
        HStack(spacing: 11) {
          Text(verbatim: "›").foregroundStyle(WidgetUI.dim)
          line(lines[i], typed)
          Spacer(minLength: 12)
          mark(i).frame(width: 58, height: 40).opacity(TourMotion.ramp(t, from + 0.95, 0.3))
            .offset(x: -8 * (1 - TourMotion.ramp(t, from + 0.95, 0.35)))
        }
        .font(WidgetUI.mono(15))
        .frame(height: 50)
        .opacity(t >= from - 0.1 ? 1 : 0)
      }
    }
    .frame(maxHeight: .infinity)
    .padding(.horizontal, 24)
  }

  private func line(_ l: (command: String, rest: String), _ typed: Double) -> some View {
    let n = Int((Double(l.command.count + l.rest.count) * typed).rounded(.down))
    return HStack(spacing: 2) {
      (Text(verbatim: String(l.command.prefix(n))).fontWeight(.semibold).foregroundStyle(WidgetUI.tx)
        + Text(verbatim: String(l.rest.prefix(max(0, n - l.command.count)))).foregroundStyle(WidgetUI.tx2))
        .lineLimit(1).fixedSize()
      if typed < 1 { Rectangle().fill(WidgetUI.tx2).frame(width: 8, height: 17) }
    }
  }

  @ViewBuilder private func mark(_ i: Int) -> some View {
    switch i {
    case 0: TourAsk()
    case 1:
      PersonHead(head: TourPeople.tom).frame(width: TourAsk.width, height: TourAsk.width * 22 / 27)
        .overlay(alignment: .bottomTrailing) { TourPaper().frame(width: 14, height: 17).offset(x: 7, y: 4) }
    default: TourGlauka.owl(GlaukaFrame(0, 0, 0)).frame(width: 40, height: 43)
    }
  }
}

/// Kartka: krem z kilkoma wierszami.
struct TourPaper: View {
  var body: some View {
    GeometryReader { g in
      let w = g.size.width, h = g.size.height
      ZStack(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: w * 0.14, style: .continuous).fill(WidgetUI.tx)
          .overlay(RoundedRectangle(cornerRadius: w * 0.14, style: .continuous).stroke(.black, lineWidth: 2).padding(-1))
        ForEach(0..<3, id: \.self) { i in
          Capsule().fill(WidgetUI.faint).frame(width: w * (i == 2 ? 0.36 : 0.6), height: max(1, h * 0.07))
            .offset(x: w * 0.2, y: h * (0.26 + 0.2 * Double(i)))
        }
      }
    }
  }
}
