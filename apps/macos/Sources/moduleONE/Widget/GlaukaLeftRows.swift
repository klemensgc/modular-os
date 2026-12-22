// Lewa powierzchnia sowy: wiersz Look, linia klawiszy i stan bez Claude Code, na tej samej czarnej powierzchni co rozmowa. Bez ramek w środku, bez dymków i bez obrysów.
// Linia klawiszy: lewa część i pozycja poboczna dosunięta do prawej; każda pozycja jest też przyciskiem
// (odrzucenie i usuwanie zostają klikalne, skrót stoi obok). Logika i teksty: `GlaukaLeftRows.swift` w MOCore.
import MOCore
import SwiftUI

/// Jedna linia klawiszy lewej powierzchni.
struct GlaukaKeyLineView: View {
  let line: GlaukaKeyLine
  var width: CGFloat = GlaukaSurface.maxWidth
  /// Powierzchnia niesie szkic do agenta na innym Macu: linia przycięta jedną regułą (`SurfaceYield.keyLine`),
  /// najpierw pozycje poboczne, potem `⌘C`, `⇥`, na końcu nazwa przy `↵`. Bez szkicu linia jak przedtem.
  var yields = false
  let run: (GlaukaSurface.Key) -> Void

  /// Wspólna linia klawiszy (`SurfaceKeyLine`); klawisze, których nie widać, działają dalej.
  var body: some View {
    let s = line.shown(width: width, yields: yields)
    // Linia przycięta jedną regułą (`yields`, tylko przy szkicu do innego Maca) liczy jeden odstęp przed częścią
    // poboczną.
    SurfaceKeyLine(line: s.line, showsRight: s.showsRight, singleGap: yields, run: run)
  }
}

/// Miniatura zrzutu 24 × 15 pt, bez obrysu.
struct GlaukaSmallThumb: View {
  var image: CGImage?
  var body: some View {
    Group {
      if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) } else { WidgetUI.card }
    }
    .frame(width: 24, height: 15)
    .clipShape(RoundedRectangle(cornerRadius: 2))
  }
}

// MARK: - Look w miejscu wiersza pytania (WP-SUPERAGENT-CC §16.2)

/// Wiersze Look, które zastępują wiersz pytania i linię klawiszy rozmowy: zrzut w toku („Looking…”) albo pytanie
/// o sekret na zrzucie. Odpowiedzi na pytanie wyłącznie kursorem: przyciski bez fokusu klawiatury i bez skrótów,
/// pozycja domyślna („Send text only”) wyróżniona samym kolorem, bez znaku `↵` (§16.6). `esc` anuluje.
struct GlaukaLoopRows: View {
  @ObservedObject var store: GlaukaLookStore
  let actions: GlaukaLookActions
  var width: CGFloat = GlaukaSurface.maxWidth

  static func active(_ s: GlaukaLookStore) -> Bool { s.look.active }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if case .askingSecret = store.look.phase {
        thumbRow(nil)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: GlaukaLookPolicy.secretQuestion).foregroundStyle(WidgetUI.tx)
          Text(verbatim: GlaukaLookPolicy.secretNote).foregroundStyle(WidgetUI.tx2)
        }
        .font(WidgetUI.mono(12)).fixedSize(horizontal: false, vertical: true)
        .padding(.leading, GlaukaSurfaceStyle.column).padding(.top, 6)
        HStack(spacing: 12) {
          choice("Send text only", primary: true) { actions.secret(.textOnly) }
          choice("Send anyway", primary: false) { actions.secret(.anyway) }
          choice("Cancel", primary: false) { actions.secret(.cancel) }
          Spacer(minLength: 0)
        }
        .padding(.leading, GlaukaSurfaceStyle.column).padding(.top, 3)
      } else {
        thumbRow(GlaukaLookRow.looking)
      }
    }
  }

  /// Miniatura zrzutu i zdanie stanu (nil = sama miniatura).
  @ViewBuilder private func thumbRow(_ line: String?) -> some View {
    HStack(alignment: .center, spacing: 6) {
      Text(verbatim: "›").font(WidgetUI.mono(12)).foregroundStyle(WidgetUI.dim)
        .frame(width: GlaukaSurfaceStyle.column, alignment: .leading)
      if store.thumb != nil { GlaukaSmallThumb(image: store.thumb) }
      if let line { Text(verbatim: line).font(WidgetUI.mono(12)).foregroundStyle(WidgetUI.dim) }
      Spacer(minLength: 0)
      Button(action: actions.cancel) {
        Text(verbatim: "×").font(WidgetUI.mono(12)).foregroundStyle(WidgetUI.dim)
      }
      .buttonStyle(.plain).focusable(false).help("Cancel").accessibilityLabel("Cancel Look")
    }
  }

  /// Przycisk odpowiedzi na pytanie o sekret: tylko kursor (bez fokusu, bez `keyboardShortcut`).
  private func choice(_ title: String, primary: Bool, run: @escaping () -> Void) -> some View {
    Button(action: run) {
      Text(verbatim: title).font(WidgetUI.mono(12)).foregroundStyle(primary ? WidgetUI.tx : WidgetUI.tx2)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable(false)
    .accessibilityLabel(title)
  }
}

// MARK: - bez Claude Code i Codexa

/// Klik w sowę na Macu bez Claude Code i Codexa: jedno zdanie i droga do instalacji.
struct OwlNeedsClaude: View {
  var width: CGFloat = GlaukaSurface.maxWidth
  let install: () -> Void
  let close: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: SurfaceTokens.partGap) {
      Text(verbatim: NeedsClaude.bubble).font(WidgetUI.mono(12)).foregroundStyle(WidgetUI.tx)
        .fixedSize(horizontal: false, vertical: true)
      GlaukaKeyLineView(line: GlaukaKeyLine([.init("↵", NeedsClaude.install), .init("esc", "")]), width: width) { k in
        if KeyGesture.isRepeat { return }
        if k.key == "esc" { close() } else { install() }
      }
      .padding(.top, SurfaceTokens.keyLineLift)
    }
    .padding(GlaukaSurfaceStyle.pad)
    .frame(width: width, alignment: .leading)
    .background(GlaukaSurfaceStyle.shape().fill(GlaukaSurfaceStyle.fill))
    .background(Button("") { close() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true))
    .accessibilityElement(children: .contain)
  }
}
