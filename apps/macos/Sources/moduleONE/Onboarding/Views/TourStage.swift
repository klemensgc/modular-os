// Wspólne części obrazków oprowadzenia (WP-ONBOARDING-WCIECIE §3): zegar, który gra obrazek raz i staje na klatce
// końcowej, pas przy wcięciu, okno rozmowy, kursor i arkusz sowy z paczki aplikacji. Obrazek jest czystą funkcją czasu,
// więc klatka końcowa, Reduce Motion i kadry testów to ten sam rysunek.
import AppKit
import MOCore
import SwiftUI

/// Kadry testów: stała chwila obrazka zamiast zegara.
private struct TourClockKey: EnvironmentKey { static let defaultValue: Double? = nil }
extension EnvironmentValues {
  var tourClock: Double? {
    get { self[TourClockKey.self] }
    set { self[TourClockKey.self] = newValue }
  }
}

/// Czy na tym ekranie jest kamera (albo czarne pole w jej miejscu): bez niej obrazek też jej nie pokazuje.
private struct TourCameraKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
  var tourCamera: Bool {
    get { self[TourCameraKey.self] }
    set { self[TourCameraKey.self] = newValue }
  }
}

enum TourMotion {
  /// Część drogi 0…1 w chwili `t`: start w `from`, trwa `length`, miękkie zatrzymanie.
  static func ramp(_ t: Double, _ from: Double, _ length: Double = 0.4) -> Double {
    let x = 1 - min(1, max(0, (t - from) / length))
    return 1 - x * x * x
  }

  /// Raz w górę i z powrotem (0 → 1 → 0).
  static func bump(_ t: Double, _ from: Double, _ length: Double) -> Double {
    let x = (t - from) / length
    return x > 0 && x < 1 ? sin(x * .pi) : 0
  }

  static func mix(_ a: CGPoint, _ b: CGPoint, _ k: Double) -> CGPoint {
    CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
  }
}

/// Gra `picture` od zera do `length` sekund i zatrzymuje się na dobre; `still` = od razu klatka końcowa.
struct TourStage<Picture: View>: View {
  let length: Double
  let still: Bool
  @ViewBuilder let picture: (Double) -> Picture

  @Environment(\.tourClock) private var clock
  @State private var start: Date?
  @State private var over = false

  var body: some View {
    if let clock {
      picture(clock)
    } else if still || over {
      picture(.infinity)
    } else {
      TimelineView(.animation) { c in picture(start.map { c.date.timeIntervalSince($0) } ?? 0) }
        .onAppear { start = Date() }
        .task {
          try? await Task.sleep(for: .seconds(length))
          if !Task.isCancelled { over = true }
        }
    }
  }
}

/// Góra ekranu z pasem przy wcięciu: agenci po lewej, ludzie po prawej, pod spodem to, co się rozwija. Światło ekranu
/// gaśnie w dół, więc obrazek nie ma ramki.
struct TourScreen<Left: View, Right: View, Below: View>: View {
  /// Połowy skorupy od środka kamery i jej wysokość.
  var left: CGFloat, right: CGFloat
  var height: CGFloat = TourBandLayout.band
  @ViewBuilder var leftWing: Left
  @ViewBuilder var rightWing: Right
  /// Treść pod pasem, w szerokości skorupy.
  @ViewBuilder var below: Below
  @Environment(\.tourCamera) private var camera

  /// Bez kamery pas bez treści znika, zamiast udawać wcięcie.
  private var shell: Double { camera ? 1 : min(1, max(0, Double(left + right - 2 * TourBandLayout.bare) / 20)) }

  var body: some View {
    let ear: CGFloat = 8, half = TourBandLayout.camera / 2 + TourBandLayout.gap
    GeometryReader { g in
      let mid = g.size.width / 2
      ZStack(alignment: .topLeading) {
        LinearGradient(stops: [.init(color: TourBandLayout.light, location: 0), .init(color: TourBandLayout.light.opacity(0.55), location: 0.6),
                               .init(color: TourBandLayout.light.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
        NotchShellShape(radius: 14, ear: ear).fill(.black)
          .frame(width: left + right + 2 * ear, height: height)
          .offset(x: mid - left - ear)
          .opacity(shell)
        Circle().fill(WidgetUI.line).frame(width: 7, height: 7)
          .overlay(Circle().fill(.black).frame(width: 3, height: 3))
          .offset(x: mid - 3.5, y: TourBandLayout.band / 2 - 3.5)
          .opacity(camera ? 1 : 0)
        leftWing.frame(width: max(0, mid - half), height: TourBandLayout.band, alignment: .trailing)
        rightWing.frame(width: max(0, mid - half), height: TourBandLayout.band, alignment: .leading).offset(x: mid + half)
        below.frame(width: left + right, height: max(0, height - TourBandLayout.band), alignment: .top).clipped()
          .offset(x: mid - left, y: TourBandLayout.band)
      }
    }
  }
}

enum TourBandLayout {
  static let band: CGFloat = 36, camera: CGFloat = 130, gap: CGFloat = 12, side: CGFloat = 18
  static let dot: CGFloat = 10, dotGap: CGFloat = 9
  /// Światło ekranu za wcięciem (ciepłe, bez błękitu).
  static let light = Color(.sRGB, red: 0.31, green: 0.285, blue: 0.26)
  /// Sama kamera, bez treści po bokach.
  static let bare = camera / 2 + 6
  /// Połowa skorupy z treścią skrzydła o szerokości `wing`.
  static func half(_ wing: CGFloat) -> CGFloat { camera / 2 + gap + wing + side }
}

/// Trzy kropki w barwach stanów: pracuje, czeka na Ciebie, skończył.
struct TourDots: View {
  static let hues: [WidgetHue] = [.cu, .amber, .green]
  static let width = 3 * TourBandLayout.dot + 2 * TourBandLayout.dotGap
  /// Zapalenie (0…1) i powiększenie każdej kropki.
  var lit: (Int) -> Double = { _ in 1 }
  var scale: (Int) -> Double = { _ in 1 }

  var body: some View {
    HStack(spacing: TourBandLayout.dotGap) {
      ForEach(0..<3, id: \.self) { i in
        ZStack {
          Circle().fill(WidgetUI.restTrack)
          Circle().fill(Self.hues[i].color).opacity(lit(i))
        }
        .frame(width: TourBandLayout.dot, height: TourBandLayout.dot)
        .scaleEffect(scale(i))
      }
    }
  }
}

/// Kursor macOS (czarna strzałka z białą krawędzią); `press` = przyciśnięcie 0…1.
struct TourCursor: View {
  let tip: CGPoint
  var press = 0.0

  var body: some View {
    Arrow().fill(.black)
      .overlay(Arrow().stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round)))
      .frame(width: 14, height: 22)
      .scaleEffect(1 - 0.16 * press, anchor: .topLeading)
      .offset(x: tip.x, y: tip.y)
      .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
  }

  private struct Arrow: Shape {
    static let points: [(CGFloat, CGFloat)] = [(0, 0), (0, 16), (3.7, 12.6), (6.1, 18.2), (8.7, 17.1), (6.3, 11.6), (11.3, 11.6)]
    func path(in r: CGRect) -> Path {
      let k = r.width / 11.3
      var p = Path()
      p.addLines(Self.points.map { CGPoint(x: r.minX + $0.0 * k, y: r.minY + $0.1 * k) })
      p.closeSubpath()
      return p
    }
  }
}

/// Okno rozmowy z superagentem: polecenie i to, co superagent pokazuje przy pytaniu.
struct TourTalk: View {
  static let size = CGSize(width: 292, height: 96)
  let key: String

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 5) {
        ForEach(0..<3, id: \.self) { _ in Circle().fill(WidgetUI.restTrack).frame(width: 7, height: 7) }
      }
      .padding(.bottom, 4)
      HStack(spacing: 8) {
        Text(verbatim: "›").foregroundStyle(WidgetUI.dim)
        Text(verbatim: "\(key)superagent").foregroundStyle(WidgetUI.tx).fontWeight(.semibold)
      }
      Text(verbatim: "Ann asks: When do we launch?").foregroundStyle(WidgetUI.tx)
      Text(verbatim: "Send “On Friday”?").foregroundStyle(WidgetUI.tx2)
    }
    .font(WidgetUI.mono(12.5))
    .padding(.horizontal, 14)
    .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(WidgetUI.stage))
    .compositingGroup()
    .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
  }
}

/// Glauka z arkusza w paczce aplikacji. Karty stoją też na Macu, na którym usługa jeszcze nie działa, więc nie czekają
/// na `GlaukaPetController`; bez pliku zostaje medalion (ta sama sowa).
enum TourGlauka {
  /// Bok komórki arkusza przy ekranie 2×: obraz jeden do jednego.
  static let size = CGSize(width: 96, height: 104)
  nonisolated(unsafe) static var file = Bundle.main.resourceURL?.appendingPathComponent("Pets/glauka/spritesheet.webp")
  private(set) static var sheet: GlaukaSheet? = file.flatMap { try? Data(contentsOf: $0) }
    .flatMap { GlaukaSheet.make(from: $0, pixelWidth: Int(size.width) * 2) }

  /// Klatka nastroju w chwili `t` od `from`: jeden przebieg, potem spoczynek.
  static func frame(_ mood: GlaukaMood, _ t: Double, from: Double) -> GlaukaFrame {
    var ms = (t - from) * 1000
    guard ms >= 0, ms.isFinite else { return GlaukaFrame(0, 0, 0) }
    for f in GlaukaAtlas.frames(for: mood) {
      ms -= Double(f.ms)
      if ms < 0 { return f }
    }
    return GlaukaFrame(0, 0, 0)
  }

  @ViewBuilder static func owl(_ f: GlaukaFrame) -> some View {
    if let img = sheet?.image(f) {
      Image(decorative: img, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
    } else {
      medallion
    }
  }

  @ViewBuilder private static var medallion: some View {
    if let img = GlaukaMedallion.calm {
      Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit).clipShape(Circle())
    }
  }
}

/// Demo-aktorzy kart: ta sama osoba ma wszędzie tę samą głowę.
enum TourPeople {
  static let ann = MPHead(metal: "amethyst", outline: false), tom = MPHead(metal: "moss", outline: false)
  static let you = MPHead(metal: "patina", outline: false)
}

/// Głowa osoby, która pyta: ten sam znak co w pasie, większy; `asks` = pojawienie się „?”.
struct TourAsk: View {
  static let width: CGFloat = 34
  var asks = 1.0

  var body: some View {
    PersonHead(head: TourPeople.ann)
      .frame(width: Self.width, height: Self.width * 22 / 27)
      .overlay(alignment: .bottomTrailing) {
        TourQuestion(size: 15).overlay(Circle().stroke(.black, lineWidth: 2.5).padding(-1.25))
          .scaleEffect(0.4 + 0.6 * asks).opacity(asks).offset(x: 7, y: 4)
      }
  }
}

/// Bursztynowe „?”, jak przy głowie w pasie.
struct TourQuestion: View {
  let size: CGFloat
  var body: some View {
    Circle().fill(WidgetUI.amber).frame(width: size, height: size)
      .overlay(Text(verbatim: "?").font(.system(size: size * 0.8, weight: .heavy, design: .rounded)).foregroundStyle(.black))
  }
}
