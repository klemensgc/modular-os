// Karta oprowadzenia (WP-ONBOARDING-WCIECIE §3): tytuł, jeden obrazek, najwyżej dwa zdania, przyciski. Zdania przychodzą
// z `TourCopy`; obrazki mają tylko przykładowe nazwy i polecenia. Karty oprowadzenia są równej wysokości, więc „Next”
// nie ucieka spod kursora.
import AppKit
import MOCore
import SwiftUI

struct TourCardView: View {
  let card: TourCard
  let reduceMotion: Bool
  let act: (TourAction) -> Void

  static let side: CGFloat = 24, picture: CGFloat = 156, buttonGap: CGFloat = 14, footerGap: CGFloat = 10
  /// Trzy wiersze tekstu albo dwa i linia `note`.
  static let wordsHeight: CGFloat = 68

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        Text(verbatim: card.title).font(WidgetUI.sans(19, .semibold)).foregroundStyle(WidgetUI.tx)
          .accessibilityAddTraits(.isHeader)
        Spacer(minLength: 12)
        TourClose { act(.close) }
      }
      .padding(.horizontal, Self.side)
      .padding(.top, 12)
      if card.kind == .whereToOpen { choice } else { page }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// Obrazek, zdania, przyciski.
  @ViewBuilder private var page: some View {
    picture
      .frame(height: Self.picture)
      .frame(maxWidth: .infinity)
      .clipped()
      .accessibilityHidden(true)
      .modifier(TourFadeIn(still: reduceMotion)).id(moment)
      .padding(.top, 14)
    VStack(alignment: .leading, spacing: 8) {
      words
      if let note = card.note { Text(verbatim: note).font(WidgetUI.sans(13)).foregroundStyle(WidgetUI.tx2) }
    }
    .fixedSize(horizontal: false, vertical: true)
    .frame(minHeight: Self.wordsHeight, alignment: .top)
    .padding(.horizontal, Self.side)
    .padding(.top, 14)
    footer
      .padding(.horizontal, Self.side)
      .padding(.top, 14)
      .padding(.bottom, 20)
  }

  /// Pytanie z dwoma miejscami: najpierw zdanie, potem każda ikona ze swoim przyciskiem.
  @ViewBuilder private var choice: some View {
    words.padding(.horizontal, Self.side).padding(.top, 4)
    HStack(spacing: 72) {
      ForEach(Array(card.buttons.enumerated()), id: \.offset) { _, b in
        VStack(spacing: 14) {
          if case let .open(place) = b.action { TourPlaceIcon(place: place) { act(b.action) } }
          Button(b.title) { act(b.action) }.moButton(role(b.style), size: .small)
        }
      }
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 24)
    .padding(.bottom, 26)
  }

  private var words: some View {
    Text(verbatim: Self.unbroken(card.text)).font(WidgetUI.sans(14)).lineSpacing(2.5).foregroundStyle(WidgetUI.tx)
      .fixedSize(horizontal: false, vertical: true)
  }

  /// Polecenie nie łamie się między ukośnikiem a nazwą (`/` + łącznik bez szerokości).
  private static func unbroken(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "/\u{2060}") }

  // MARK: przyciski

  /// Ciche po lewej, główny po prawej; dwa równe miejsca w swojej kolejności.
  private var buttons: [TourButton] {
    card.buttons.filter { $0.style == .quiet }.reversed() + card.buttons.filter { $0.style != .quiet }
  }

  private var footer: some View {
    HStack(spacing: 0) {
      if let step = card.step {
        HStack(spacing: 6) {
          ForEach(0..<card.steps, id: \.self) { i in
            Circle().fill(i == step ? WidgetUI.tx : WidgetUI.restTrack).frame(width: 5, height: 5)
          }
        }
        .accessibilityHidden(true)
      }
      Spacer(minLength: Self.footerGap)
      HStack(spacing: Self.buttonGap) {
        ForEach(Array(buttons.enumerated()), id: \.offset) { _, b in
          Button(b.title) { act(b.action) }.moButton(role(b.style), size: .small)
        }
      }
    }
    .frame(height: 30)
  }

  private func role(_ s: TourButtonStyle) -> MOButtonRole {
    switch s {
    case .primary: return .primary
    case .secondary: return .secondary
    case .quiet: return .quiet
    }
  }

  // MARK: obrazek

  private var key: String { card.client == "codex" ? "$" : "/" }
  private var engine: WidgetEngine { card.client == "codex" ? .codex : .claude }

  /// Kiedy obrazek zaczyna od nowa: inna karta albo inny stan, nie kolejna liczba gotowych projektów.
  private var moment: String {
    if case .base(.building) = card.kind { return "building" }
    return "\(card.kind)"
  }

  @ViewBuilder private var picture: some View {
    switch card.kind {
    case let .dots(on):
      TourStage(length: on ? DotsPicture.length : DotsPicture.offLength, still: reduceMotion) { DotsPicture(on: on, engine: engine, t: $0) }
    case .skills, .base(.noEngine):
      TourStage(length: SkillsPicture.length, still: reduceMotion) { SkillsPicture(key: key, t: $0) }
    case let .tailscale(n):
      TourStage(length: TailscalePicture.length, still: reduceMotion) { TailscalePicture(network: n, t: $0) }
    case let .owl(o):
      TourStage(length: OwlPicture.length, still: reduceMotion) { OwlPicture(owl: o, key: key, t: $0) }
    case let .base(b):
      TourStage(length: BasePicture.length(b), still: reduceMotion) { BasePicture(base: b, t: $0) }
    case .whereToOpen: EmptyView()
    }
  }
}

/// Prawdziwa ikona aplikacji; klik w nią to klik w przycisk pod nią.
private struct TourPlaceIcon: View {
  let place: TourPlace
  let open: () -> Void

  /// Bez tego ikona rysuje się z najmniejszej wersji.
  private static func large(_ i: NSImage) -> NSImage {
    i.size = NSSize(width: 256, height: 256)
    return i
  }

  var body: some View {
    let id = place == .terminal ? "com.apple.Terminal" : "com.anthropic.claudefordesktop"
    if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
      Image(nsImage: Self.large(NSWorkspace.shared.icon(forFile: app.path))).resizable().interpolation(.high)
        .frame(width: 96, height: 96)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityHidden(true)
    }
  }
}

private struct TourClose: View {
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: action) {
      Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(hover ? WidgetUI.tx : WidgetUI.dim)
        .frame(width: 28, height: 28).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled()
    .onHover { hover = $0 }
    .padding(.trailing, -8)
    .accessibilityLabel("Close")
  }
}

/// Nowy obrazek wyłania się z czerni w 0,2 s; bez przenikania dwóch naraz karta ma od razu ostateczną wysokość.
private struct TourFadeIn: ViewModifier {
  let still: Bool
  @Environment(\.tourClock) private var clock
  @State private var on = false

  func body(content: Content) -> some View {
    content.opacity(still || on || clock != nil ? 1 : 0)
      .onAppear { withAnimation(still ? nil : .easeOut(duration: 0.2)) { on = true } }
  }
}
