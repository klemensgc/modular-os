// Znaczniki trybu dopasowania w prawdziwym wcięciu (WP-NOTCH-DOPASOWANIE §8.3, decyzja 6a): część wiersza sesji
// przykładowej (kropka stanu, logo, projekt, zadanie, status, wiek, linia pytania), cały wiersz (pierwszy, ciche),
// „Others · N” i „+” w pasie zgłaszają swoje ramki (`anchorPreference`) do pierścienia, przygasają do 0,45, gdy
// podświetlona jest inna część, i wskazują swoje pytanie w panelu, gdy stoi nad nimi kursor. Kontekst wkłada do
// środowiska `WidgetView` tylko w trybie dopasowania; bez niego (zwykłe wcięcie) modyfikatory niczego nie dokładają.
import MOCore
import SwiftUI

/// Kontekst trybu dopasowania (środowisko): bieżące podświetlenie, pierwszy wiersz i ciche wiersze sesji przykładowych,
/// czy bieżący wiersz jest „trafiony” (pytanie 5 bez części: pierwszy wiersz; pytanie 3: ciche wiersze; ustawia
/// `customizeListRow`) i droga zgłaszania najechania.
struct CustomizeMarkContext {
  var active = false
  var highlight: CustomizeMark?
  var rowHit = false
  var rowId = ""
  /// Pierwszy wiersz listy (pierścień pytania 5 bez części).
  var firstRowId: String?
  /// Ciche wiersze (pierścień i najechanie pytania 3).
  var quietIds: Set<String> = []
  /// Najechanie na część: klucz elementu, wskazanie, głębokość (część wiersza głębiej niż sam wiersz), wejście/wyjście.
  var hover: (String, CustomizeLink, Int, Bool) -> Void = { _, _, _, _ in }
}

private struct CustomizeMarkKey: EnvironmentKey {
  static let defaultValue = CustomizeMarkContext()
}

extension EnvironmentValues {
  var customizeMark: CustomizeMarkContext {
    get { self[CustomizeMarkKey.self] }
    set { self[CustomizeMarkKey.self] = newValue }
  }
}

/// Ramka elementu wcięcia do pierścienia.
struct CustomizeAnchor {
  let mark: CustomizeMark
  let bounds: Anchor<CGRect>
}

struct CustomizeAnchorsKey: PreferenceKey {
  static let defaultValue: [CustomizeAnchor] = []
  static func reduce(value: inout [CustomizeAnchor], nextValue: () -> [CustomizeAnchor]) { value.append(contentsOf: nextValue()) }
}

/// Przygaszenie (0,45 poza podświetleniem), ramka do pierścienia i najechanie → pytanie. `mark` nil = samo
/// przygaszenie (separator, pinezka, kropki nagłówka). `hoverSize` = większe pole najechania (kropka stanu 6 pt).
struct CustomizeMarkModifier: ViewModifier {
  let mark: CustomizeMark?
  var depth = 2
  var hoverSize: CGSize?
  @Environment(\.customizeMark) private var c

  func body(content: Content) -> some View {
    if c.active {
      let hit = c.highlight == nil || c.rowHit || (mark != nil && mark == c.highlight)
      content
        .opacity(hit ? 1 : CustomizeNotchStyle.dimmed)
        .animation(.easeOut(duration: 0.15), value: hit)
        .anchorPreference(key: CustomizeAnchorsKey.self, value: .bounds) { a in
          mark.map { [CustomizeAnchor(mark: $0, bounds: a)] } ?? []
        }
        .overlay {
          if let mark {
            let key = "m:\(c.rowId):\(mark.rawValue)"
            Color.clear
              .frame(width: hoverSize?.width, height: hoverSize?.height)
              .contentShape(Rectangle())
              .onHover { c.hover(key, mark.link, depth, $0) }
          }
        }
    } else {
      content
    }
  }
}

extension View {
  /// Element wcięcia w trybie dopasowania (bez kontekstu w środowisku nic nie robi).
  func customizeMark(_ m: CustomizeMark?, hoverSize: CGSize? = nil) -> some View {
    modifier(CustomizeMarkModifier(mark: m, hoverSize: hoverSize))
  }
}

/// Wiersz sesji przykładowej albo „Others · N” w trybie dopasowania: ramka całego wiersza do pierścienia (pytanie 5
/// bez części: pierwszy wiersz; pytanie 3: „Others” i ciche wiersze), kontekst wiersza dla jego części (`rowId`,
/// `rowHit`) i najechanie na cichy wiersz albo „Others” → pytanie 3. Części wiersza wskazują głębiej. Bez kontekstu
/// nic nie robi.
struct CustomizeListRowModifier: ViewModifier {
  let id: String
  let others: Bool
  @Environment(\.customizeMark) private var c

  func body(content: Content) -> some View {
    if c.active {
      let mark = rowMark
      content
        .environment(\.customizeMark, inner)
        // „Others · N” (bez własnych części) przygasa jak reszta wcięcia, gdy podświetlone jest coś innego.
        .opacity(others && !hit && c.highlight != nil ? CustomizeNotchStyle.dimmed : 1)
        .animation(.easeOut(duration: 0.15), value: hit)
        .background(
          Color.clear
            .padding(.horizontal, others ? 0 : 6)
            .anchorPreference(key: CustomizeAnchorsKey.self, value: .bounds) { a in
              mark.map { [CustomizeAnchor(mark: $0, bounds: a)] } ?? []
            }
        )
        .onHover { inside in
          guard quiet else { return }
          c.hover(others ? "others" : "row:" + id, CustomizeLink(.quiet, from: .notch), 1, inside)
        }
    } else {
      content
    }
  }

  private var quiet: Bool { others || c.quietIds.contains(id) }
  private var first: Bool { !others && c.firstRowId == id }
  private var hit: Bool { (c.highlight == .row && first) || (c.highlight == .others && quiet) }
  private var rowMark: CustomizeMark? { first ? .row : quiet ? .others : nil }

  private var inner: CustomizeMarkContext {
    var x = c
    x.rowId = id
    x.rowHit = hit
    return x
  }
}

extension View {
  /// Wiersz listy (albo „Others · N”) w trybie dopasowania (bez kontekstu w środowisku nic nie robi).
  func customizeListRow(_ id: String, others: Bool = false) -> some View {
    modifier(CustomizeListRowModifier(id: id, others: others))
  }
}

/// Wspólne wartości wyglądu trybu dopasowania (prototyp B, §8.2–8.3).
enum CustomizeNotchStyle {
  /// Reszta wcięcia przy podświetleniu.
  static let dimmed: Double = 0.45
  /// Pierścień: 1 pt w akcencie, promień 7, wejście 0,14 s.
  static let ringRadius: CGFloat = 7
  static let ringIn: Double = 0.14
  /// Przestawienie wierszy sesji przykładowych.
  static let rows: Double = 0.24
}

/// Pierścienie nad wcięciem: wokół każdego elementu osobno (zadanie, status, linia pytania) albo jeden wokół wszystkich
/// elementów podświetlonej części naraz.
struct CustomizeRings: View {
  let mark: CustomizeMark?
  let anchors: [CustomizeAnchor]

  var body: some View {
    GeometryReader { g in
      ForEach(Array(rects(g).enumerated()), id: \.offset) { _, r in
        RoundedRectangle(cornerRadius: CustomizeNotchStyle.ringRadius, style: .continuous)
          .strokeBorder(WidgetUI.cu, lineWidth: 1)
          .frame(width: r.width, height: r.height)
          .position(x: r.midX, y: r.midY)
      }
    }
    .id(mark)
    .transition(.opacity.animation(.easeOut(duration: CustomizeNotchStyle.ringIn)))
    .allowsHitTesting(false)
  }

  private func rects(_ g: GeometryProxy) -> [CGRect] {
    guard let mark else { return [] }
    let own = anchors.filter { $0.mark == mark }.map { g[$0.bounds] }
    guard !own.isEmpty else { return [] }
    let pad = mark.ringInset
    let list = mark.ringEach ? own : [own.dropFirst().reduce(own[0]) { $0.union($1) }]
    return list.map { $0.insetBy(dx: -CGFloat(pad.x), dy: -CGFloat(pad.y)) }
  }
}

// MARK: - znaki panelu

/// „+” (prototyp: `M6.5 1.5v10M1.5 6.5h10`, pole 13).
struct CustomizePlusGlyph: Shape {
  func path(in r: CGRect) -> Path {
    let s = r.width / 13
    var p = Path()
    p.move(to: CGPoint(x: r.minX + 6.5 * s, y: r.minY + 1.5 * s))
    p.addLine(to: CGPoint(x: r.minX + 6.5 * s, y: r.minY + 11.5 * s))
    p.move(to: CGPoint(x: r.minX + 1.5 * s, y: r.minY + 6.5 * s))
    p.addLine(to: CGPoint(x: r.minX + 11.5 * s, y: r.minY + 6.5 * s))
    return p
  }
}

/// „×” panelu: ten sam znak co „+”, obrócony o 45°.
struct CustomizeCloseGlyph: Shape {
  func path(in r: CGRect) -> Path {
    let s = r.width / 10
    var p = Path()
    p.move(to: CGPoint(x: r.minX + 1.5 * s, y: r.minY + 1.5 * s))
    p.addLine(to: CGPoint(x: r.minX + 8.5 * s, y: r.minY + 8.5 * s))
    p.move(to: CGPoint(x: r.minX + 8.5 * s, y: r.minY + 1.5 * s))
    p.addLine(to: CGPoint(x: r.minX + 1.5 * s, y: r.minY + 8.5 * s))
    return p
  }
}

/// Strzałka w dół (prototyp: `M1.5 3l2.5 2.5L6.5 3`, pole 8).
struct CustomizeChevronGlyph: Shape {
  func path(in r: CGRect) -> Path {
    let s = r.width / 8
    var p = Path()
    p.move(to: CGPoint(x: r.minX + 1.5 * s, y: r.minY + 3 * s))
    p.addLine(to: CGPoint(x: r.minX + 4 * s, y: r.minY + 5.5 * s))
    p.addLine(to: CGPoint(x: r.minX + 6.5 * s, y: r.minY + 3 * s))
    return p
  }
}

/// Ptaszek (prototyp: `M2 5.8l2.4 2.4L9 3`, pole 11).
struct CustomizeCheckGlyph: Shape {
  func path(in r: CGRect) -> Path {
    let s = r.width / 11
    var p = Path()
    p.move(to: CGPoint(x: r.minX + 2 * s, y: r.minY + 5.8 * s))
    p.addLine(to: CGPoint(x: r.minX + 4.4 * s, y: r.minY + 8.2 * s))
    p.addLine(to: CGPoint(x: r.minX + 9 * s, y: r.minY + 3 * s))
    return p
  }
}
