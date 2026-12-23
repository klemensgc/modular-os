// Karta 5 (WP-ONBOARDING-WCIECIE §3): Glauka obok folderu na tym Macu. Zaproszenie i budowa wsuwają do niego kartki
// z notatkami; gotowa baza i baza, która czeka na człowieka, stoją bez ruchu.
import MOCore
import SwiftUI

struct BasePicture: View {
  static func length(_ b: TourBase) -> Double { if case .building = b { return 3.4 }; return 2.6 }
  let base: TourBase
  let t: Double

  private static let papers = ["projects", "people", "me"]

  /// Ile kartki `i` jest już w folderze.
  private func inside(_ i: Int) -> Double {
    switch base {
    case .idle, .legacy, .noEngine: return TourMotion.ramp(t, 0.6 + 0.4 * Double(i), 0.6)
    // Tyle kartek, ile gotowych projektów; ta, która właśnie powstaje, wystaje z folderu. Trzy pełne ma dopiero gotowa baza.
    case let .building(done, total):
      let full = total > 0 ? min(2, 3 * done / total) : 0
      return (i < full ? 1 : i == full ? 0.6 : 0) * TourMotion.ramp(t, 0.6 + 0.8 * Double(i), 0.9)
    case .ready: return 1
    // To, co zrobione, zostaje; tam, gdzie nic jeszcze nie powstało, folder jest pusty.
    case let .paused(done, total): return i < max(1, min(2, 3 * done / max(1, total))) ? 1 : 0
    case let .needs(_, saved): return saved && i == 0 ? 1 : 0
    }
  }

  private var frame: GlaukaFrame {
    switch base {
    case .building: return TourGlauka.frame(.working, t, from: 1.2)
    case .idle, .legacy: return TourGlauka.frame(.calm, t, from: 1.4)
    default: return GlaukaFrame(0, 0, 0)
    }
  }

  var body: some View {
    HStack(alignment: .bottom, spacing: 34) {
      TourGlauka.owl(frame).frame(width: 1.2 * TourGlauka.size.width, height: 1.2 * TourGlauka.size.height)
      folder.padding(.bottom, 4)
    }
    .padding(.bottom, 6)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
  }

  private var folder: some View {
    ZStack(alignment: .bottom) {
      TourFolderBack().fill(WidgetUI.restTrack).frame(width: 212, height: 92)
      ForEach(0..<3, id: \.self) { i in
        let k = inside(i), side = CGFloat(i - 1)
        sheet(Self.papers[i])
          .rotationEffect(.degrees(4 * Double(side)), anchor: .bottom)
          .offset(x: 63 * side, y: -44 - (i == 1 ? 5 : 0) - 34 * (1 - k))
          .opacity(min(1, k * 2.5))
      }
      RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(.sRGB, red: 0.3, green: 0.275, blue: 0.25))
        .frame(width: 220, height: 62)
        .overlay(Text(verbatim: "modularos-superagent").font(WidgetUI.mono(12)).foregroundStyle(WidgetUI.tx))
    }
    .frame(width: 220, height: 140, alignment: .bottom)
  }

  private func sheet(_ name: String) -> some View {
    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(WidgetUI.tx)
      .frame(width: 68, height: 72)
      .overlay(alignment: .top) {
        VStack(spacing: 5) {
          Text(verbatim: name).font(WidgetUI.mono(11, .semibold)).tracking(-0.3).foregroundStyle(WidgetUI.stage).fixedSize()
          Capsule().fill(WidgetUI.faint.opacity(0.5)).frame(width: 46, height: 2)
          Capsule().fill(WidgetUI.faint.opacity(0.5)).frame(width: 46, height: 2)
        }
        .padding(.top, 6)
      }
      .compositingGroup()
      .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
  }
}

/// Tył folderu z zakładką po lewej.
private struct TourFolderBack: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path(roundedRect: CGRect(x: r.minX, y: r.minY + 10, width: r.width, height: r.height - 10), cornerRadius: 10, style: .continuous)
    p.addPath(Path(roundedRect: CGRect(x: r.minX, y: r.minY, width: r.width * 0.36, height: 30), cornerRadius: 8, style: .continuous))
    return p
  }
}
