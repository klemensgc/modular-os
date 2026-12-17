// „+” przy kropkach wcięcia: jedno pole nad listą (stan: `WidgetPlus`, MOCore, WP-SUPERAGENT-CC §21). Tekst, pod nim
// pigułka celu (pierwsza pozycja menu „Superagent”, domyślna przy każdym otwarciu; potem foldery i „Choose folder…”),
// narzędzie (tylko przy folderze), „Cancel” i główny przycisk: „Send” (Superagent) albo „Start” (folder: agent rusza
// od razu). Bez sowy, bez paska akcentu z lewej, bez legend klawiszy: Esc = Cancel; Enter w polu wysyła wyłącznie do
// Superagenta (`actions.plusSubmit`). Agent w folderze startuje WYŁĄCZNIE kliknięciem „Start” (`actions.plusStart`):
// przycisk nie bierze fokusu i nie ma skrótu klawiszowego, więc Enter ani spacja go nie naciśną.
// Decyzja z 2.13.0 (WP-SUPERAGENT-CC §23): Enter przy celu Superagent wysyła zawsze, także pierwszy raz (usługa otwiera
// sesję dnia) — świadomy wyjątek właściciela, tylko „+” → Superagent. Pigułka silnika stoi też przy Superagencie:
// „Claude Code”, a jej menu ma Codex wyszarzony z dopiskiem „Soon” (niewybieralny).
// Pole przewodnika (`WidgetPlus.guide`): ten sam układ ze stałą pigułką folderu przewodnika (bez menu), napisem
// „Claude Code” i zdaniami pod polem (okno Terminala i folder; ewentualnie ostrzeżenie).
// Prompt przewodnika nie jest zaznaczony i pole nie bierze fokusu samo, więc pisanie ani Enter go nie kasują.
// Wysokość liczy `PlusAgentLayout.height` tym samym rachunkiem co widok (każdy kawałek ma stałą ramkę), więc kontroler
// zna wysokość skorupy przed narysowaniem.
import AppKit
import MOCore
import SwiftUI

/// Przycisk wiersza pola „+” (napis i rola; ten sam spis rysuje widok i mierzy układ).
enum PlusRowButton: Hashable {
  case cancel
  /// „Start” (folder albo przewodnik), w trakcie „Starting…”.
  case start(starting: Bool)
  /// „Send” (Superagent), w trakcie „Sending…”.
  case send(sending: Bool)

  var title: String {
    switch self {
    case .cancel: return "Cancel"
    case let .start(starting): return starting ? WidgetPlusCopy.starting : WidgetPlusPrimary.start.title
    case let .send(sending): return sending ? WidgetPlusCopy.sending : WidgetPlusPrimary.send.title
    }
  }

  var role: MOButtonRole {
    switch self {
    case .cancel: return .quiet
    case .start, .send: return .primary
    }
  }
}

/// Wymiary i pomiar tekstu (te same kroje co widok).
enum PlusAgentLayout {
  static let edge: CGFloat = SurfaceTokens.rowEdge
  static let top: CGFloat = 6
  static let bottom: CGFloat = 10
  static let gap: CGFloat = 8
  static let row: CGFloat = 28
  static let boxPad: CGFloat = 12
  static let fieldPadV: CGFloat = 8
  static let radius: CGFloat = 12
  static let spacing: CGFloat = 3
  static let fieldSize: CGFloat = 14
  static let textSize: CGFloat = 13

  static func nsFont(_ size: CGFloat, bold: Bool = false) -> NSFont {
    if WidgetUI.hasInterTight, let f = NSFont(name: "Inter Tight", size: size) {
      return bold ? NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) : f
    }
    return .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
  }

  static func lineHeight(_ size: CGFloat) -> CGFloat {
    ceil(NSLayoutManager().defaultLineHeight(for: nsFont(size))) + spacing
  }

  /// Liczba linii tekstu w szerokości (najmniej 1).
  static func lines(_ s: String, size: CGFloat, width: CGFloat) -> Int {
    guard !s.isEmpty else { return 1 }
    let f = nsFont(size)
    let r = (s as NSString).boundingRect(with: CGSize(width: max(1, width), height: 100_000),
                                         options: [.usesLineFragmentOrigin], attributes: [.font: f])
    return max(1, Int((r.height / NSLayoutManager().defaultLineHeight(for: f)).rounded()))
  }

  static func inner(_ width: CGFloat) -> CGFloat { max(120, width - 2 * edge) }

  static func fieldLines(_ p: WidgetPlus, width: CGFloat) -> Int {
    min(WidgetPlusLayout.fieldLines, lines(p.draft, size: fieldSize, width: inner(width) - 2 * boxPad - 4))
  }
  static func fieldHeight(_ p: WidgetPlus, width: CGFloat) -> CGFloat {
    CGFloat(fieldLines(p, width: width)) * lineHeight(fieldSize) + 2 * fieldPadV
  }

  static func noteHeight(_ s: String?, width: CGFloat, inset: CGFloat) -> CGFloat {
    guard let s, !s.isEmpty else { return 0 }
    return CGFloat(min(3, lines(s, size: textSize, width: width - inset))) * lineHeight(textSize) + gap / 2
  }

  // MARK: wiersz przycisków pola

  /// Przyciski wiersza pola w kolejności: „Cancel” i główny („Send” albo „Start”).
  static func composeButtons(_ p: WidgetPlus) -> [PlusRowButton] {
    let busy = p.phase == .starting
    return [.cancel, p.primary == .send ? .send(sending: busy) : .start(starting: busy)]
  }

  /// Pomiar napisu krojem widoku (Inter Tight albo systemowy; maszynowy dla ścieżek), w górę do pełnego punktu.
  static func textWidth(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, mono: Bool = false) -> CGFloat {
    let f: NSFont
    if mono {
      f = (WidgetUI.hasJetBrains ? NSFontManager.shared.font(withFamily: "JetBrains Mono", traits: [], weight: 5, size: size) : nil)
        ?? .monospacedSystemFont(ofSize: size, weight: weight)
    } else {
      let w = weight == .semibold ? 8 : weight == .medium ? 6 : 5
      f = (WidgetUI.hasInterTight ? NSFontManager.shared.font(withFamily: "Inter Tight", traits: [], weight: w, size: size) : nil)
        ?? .systemFont(ofSize: size, weight: weight)
    }
    return ceil((s as NSString).size(withAttributes: [.font: f]).width)
  }

  /// Zapas na każdy element wiersza (zaokrąglenia pomiaru tekstu w SwiftUI).
  static let slack: CGFloat = 2
  /// Pigułka wyboru: odstęp i daszek po napisie, wcięcia boczne.
  static let pillChrome: CGFloat = 5 + 8 + 2 * 10
  /// Logo silnika przed napisem pigułki silnika (11 pt) i odstęp 5 pt.
  static let pillLogo: CGFloat = WidgetRowFaceLayout.pillLogo + 5

  static func buttonWidth(_ b: PlusRowButton) -> CGFloat {
    switch b.role {
    case .primary: return textWidth(b.title, size: 14, weight: .semibold) + 2 * 14 + slack
    case .secondary: return textWidth(b.title, size: 14, weight: .semibold) + 2 * 12 + slack
    case .quiet: return textWidth(b.title, size: 14, weight: .medium) + slack
    }
  }

  static func pillWidth(_ text: String, mono: Bool) -> CGFloat {
    textWidth(text, size: mono ? 12 : 13, mono: mono) + pillChrome + slack
  }

  /// Napis pigułki celu i czy krojem maszynowym (ścieżka z „~”).
  static func folderText(_ p: WidgetPlus) -> (text: String, mono: Bool) {
    let t = p.targetLabel
    return (t, p.guide == nil && !p.toSuperagent && p.folder?.label.hasPrefix("~") == true)
  }

  /// Nazwa skrócona w środku do `WidgetPlusRow.folderMinChars` znaków (miara najwęższej pigułki folderu).
  static func middle(_ s: String, chars: Int) -> String {
    guard s.count > chars else { return s }
    let head = (chars - 1) / 2 + (chars - 1) % 2, tail = chars - 1 - head
    return String(s.prefix(head)) + "…" + String(s.suffix(tail))
  }

  /// Przy wyborze narzędzia rezerwujemy najszerszą pigułkę (także przy Superagencie: pigułka „Claude Code” z menu
  /// silników, decyzja 5). Jedyny dostawca bez menu to stały napis.
  static func toolWidth(_ p: WidgetPlus) -> CGFloat {
    guard p.showsProvider else { return 0 }
    return p.showsProviderMenu ? (WidgetPlusProvider.allCases.map { pillWidth($0.title, mono: false) }.max() ?? 0) + pillLogo
      : textWidth(p.shownProvider.title, size: 13) + slack
  }

  /// Wszystkie zestawy przycisków, które pole może pokazać: Send, Start, „Sending…” i „Starting…”. Układ liczy
  /// najszerszy z nich, więc nie zmienia się w trakcie wysyłki ani uruchamiania.
  static let buttonSets: [[PlusRowButton]] = [
    [.cancel, .send(sending: false)], [.cancel, .start(starting: false)],
    [.cancel, .send(sending: true)], [.cancel, .start(starting: true)],
  ]

  /// Pole przewodnika pokazuje tylko „Start”: jego układ liczą te zestawy.
  static let guideButtonSets: [[PlusRowButton]] = [[.cancel, .start(starting: false)], [.cancel, .start(starting: true)]]

  /// Układ wiersza przycisków pola w szerokości wcięcia (`WidgetPlusRow.layout`), stały dla pola i celu.
  static func composeRow(_ p: WidgetPlus, width: CGFloat) -> WidgetPlusRow {
    let f = folderText(p)
    let sets = p.guide == nil ? buttonSets : guideButtonSets
    return WidgetPlusRow.layout(width: inner(width), folder: pillWidth(f.text, mono: f.mono),
                                folderMin: pillWidth(middle(f.text, chars: WidgetPlusRow.folderMinChars), mono: f.mono),
                                tool: toolWidth(p), buttonSets: sets.map { $0.map(buttonWidth) })
  }

  /// Napis pigułki celu w szerokości `width` z modelu: pełna nazwa albo najdłuższy skrót w środku, który się mieści.
  /// Pigułka ma szerokość napisu, więc daszek przylega do napisu jak w pigułce narzędzia.
  static func folderShown(_ p: WidgetPlus, width: CGFloat) -> String {
    let f = folderText(p)
    if pillWidth(f.text, mono: f.mono) <= width + 0.5 { return f.text }
    var lo = 2, hi = f.text.count - 1
    while lo < hi {
      let mid = (lo + hi + 1) / 2
      if pillWidth(middle(f.text, chars: mid), mono: f.mono) <= width + 0.5 { lo = mid } else { hi = mid - 1 }
    }
    return middle(f.text, chars: lo)
  }

  /// Pole: tekst, wiersz przycisków (jeden albo dwa, `composeRow`), zdanie pod polem i — gdy głównym przyciskiem jest
  /// „Start” przy folderze, a agent otworzy się w oknie Terminala — zdanie o oknie przed kliknięciem.
  static func composeHeight(_ p: WidgetPlus, width: CGFloat) -> CGFloat {
    let w = inner(width)
    var h = top + fieldHeight(p, width: width) + gap + row
    if composeRow(p, width: width).twoRows { h += WidgetPlusRow.rowGap + row }
    h += noteHeight(p.providerNotice ?? p.notice, width: w, inset: 0)
    if let g = p.guide {
      h += noteHeight(g.note, width: w, inset: 0) + noteHeight(g.warning, width: w, inset: 0)
    } else if terminalInField(p) { h += noteHeight(WidgetPlusCopy.terminal, width: w, inset: 0) }
    return h + bottom
  }

  /// Zdanie „Opens in a new Terminal window.” pod wierszem przycisków pola (przed kliknięciem „Start” przy folderze).
  static func terminalInField(_ p: WidgetPlus) -> Bool { p.opensTerminal && p.guide == nil && p.primary == .start }

  /// Wysokość pola (0 = zamknięte). `room` zostaje dla zgodności wywołań (pole nie przewija treści).
  static func height(_ p: WidgetPlus?, width: CGFloat, room: CGFloat = .greatestFiniteMagnitude) -> CGFloat {
    guard let p, p.open else { return 0 }
    return composeHeight(p, width: width)
  }
}

/// Znak „+” w pasie: przygaszony, bez ramki; przy otwartym polu jaśniejszy.
struct PlusBandMark: View {
  var open = false
  @State private var hover = false

  var body: some View {
    ZStack {
      Rectangle().fill(WidgetUI.dim).frame(width: 1.5, height: WidgetPlusLayout.glyph)
      Rectangle().fill(WidgetUI.dim).frame(width: WidgetPlusLayout.glyph, height: 1.5)
    }
    .opacity(open || hover ? 1 : 0.7)
    .onHover { hover = $0 }
  }
}

struct PlusAgentView: View {
  let plus: WidgetPlus
  let width: CGFloat
  /// Miejsce w treści wcięcia (`WidgetPlusStack.room`).
  var room: CGFloat = .greatestFiniteMagnitude
  var animate = true
  let actions: WidgetActions

  private typealias L = PlusAgentLayout

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Color.clear.frame(height: L.top)
      compose
      Color.clear.frame(height: L.bottom)
    }
    .padding(.horizontal, L.edge)
    .frame(width: width, height: L.height(plus, width: width, room: room), alignment: .topLeading)
    .clipped()
  }

  // MARK: pole

  @ViewBuilder private var compose: some View {
    let starting = plus.phase == .starting
    let empty = !plus.providerAvailable || plus.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    PlusField(text: plus.draft, lines: L.fieldLines(plus, width: width), placeholder: plus.placeholder, actions: actions,
              selectAll: plus.example)
      .frame(height: L.fieldHeight(plus, width: width))
      .disabled(starting)
    Color.clear.frame(height: L.gap)
    // Układ z modelu (`PlusAgentLayout.composeRow`): przyciski nigdy nie są skracane, pigułka celu oddaje miejsce
    // pierwsza, a gdy i tak się nie mieści — wybory wyżej, przyciski niżej, wyrównane do prawej.
    let layout = L.composeRow(plus, width: width)
    if layout.twoRows {
      HStack(spacing: WidgetPlusRow.spacing) {
        folderMenu(layout.folderWidth).disabled(starting)
        providerMenu.disabled(starting)
        Spacer(minLength: WidgetPlusRow.minGap)
      }
      .frame(height: L.row)
      Color.clear.frame(height: WidgetPlusRow.rowGap)
      HStack(spacing: WidgetPlusRow.spacing) {
        Spacer(minLength: WidgetPlusRow.minGap)
        buttons(starting: starting, empty: empty)
      }
      .frame(height: L.row)
    } else {
      HStack(spacing: WidgetPlusRow.spacing) {
        folderMenu(layout.folderWidth).disabled(starting)
        providerMenu.disabled(starting)
        Spacer(minLength: WidgetPlusRow.minGap)
        buttons(starting: starting, empty: empty)
      }
      .frame(height: L.row)
    }
    if let n = plus.providerNotice ?? plus.notice { note(n, inset: 0) }
    if let g = plus.guide {
      note(g.note, inset: 0)
      if let w = g.warning { note(w, inset: 0) }
    } else if L.terminalInField(plus) { note(WidgetPlusCopy.terminal, inset: 0) }
  }

  /// „Cancel” i przycisk główny (`PlusAgentLayout.composeButtons`), każdy w pełnym napisie.
  @ViewBuilder private func buttons(starting: Bool, empty: Bool) -> some View {
    ForEach(L.composeButtons(plus), id: \.self) { b in
      switch b {
      case .cancel:
        Button(b.title) { actions.plusCancel() }.moButton(.quiet, size: .small).disabled(starting)
      case .send:
        // Wysyłka do Superagenta: to samo co Enter w polu. Przycisk nie bierze fokusu (spacja go nie naciśnie).
        Button(b.title) { actions.plusSend() }.moButton(.primary, size: .small, arrow: false)
          .focusable(false)
          .disabled(empty || starting)
      case .start:
        // Agent rusza wyłącznie kliknięciem: przycisk nie bierze fokusu i nie ma skrótu (Enter ani spacja go nie
        // naciśnie).
        Button(b.title) { actions.plusStart() }.moButton(.primary, size: .small, arrow: false)
          .focusable(false)
          .disabled(empty || starting)
      }
    }
  }

  /// Pigułka celu najwyżej w szerokości z modelu: nazwa skrócona w środku (`folderShown`), pełna w podpowiedzi,
  /// w menu i w etykiecie dostępności.
  @ViewBuilder private func folderMenu(_ w: CGFloat) -> some View {
    let f = L.folderText(plus)
    if plus.guide != nil {
      // Folder przewodnika jest stały: pigułka bez daszka i bez menu.
      Text(verbatim: L.folderShown(plus, width: w)).font(WidgetUI.sans(13)).foregroundStyle(WidgetUI.tx)
        .lineLimit(1).truncationMode(.middle)
        .padding(.horizontal, 10).frame(width: w, height: 24)
        .overlay(Capsule().strokeBorder(WidgetUI.cardLine, lineWidth: 1))
        .fullOutline()
        .help(f.text)
        .accessibilityLabel("Folder: \(f.text)")
    } else {
      folderButton(w)
    }
  }

  private func folderButton(_ w: CGFloat) -> some View {
    let f = L.folderText(plus)
    return Button { actions.plusMenu(true) } label: { pill(L.folderShown(plus, width: w), mono: f.mono) }
      .buttonStyle(.plain)
      .focusable(false)
      .fixedSize()
      .help(f.text)
      .accessibilityLabel(plus.toSuperagent ? "Send to: \(f.text)" : "Folder: \(plus.folder?.label ?? "none")")
  }

  @ViewBuilder private var providerMenu: some View {
    if !plus.showsProvider {
      EmptyView()
    } else if plus.showsProviderMenu {
      // Przy Superagencie: „Claude Code”, menu z Codexem „Soon” (decyzja 5).
      Button { actions.plusMenu(false) } label: {
        pill(plus.shownProvider.title, mono: false, logo: plus.shownProvider == .codex ? .codex : .claude)
      }
        .buttonStyle(.plain)
        .focusable(false)
        .fixedSize()
        .accessibilityLabel("Agent: \(plus.shownProvider.title)")
    } else {
      Text(verbatim: plus.shownProvider.title).font(WidgetUI.sans(13)).foregroundStyle(WidgetUI.dim)
        .lineLimit(1).fixedSize()
    }
  }

  /// Pigułka wyboru w szerokości napisu: daszek zawsze tuż za napisem.
  private func pill(_ text: String, mono: Bool, logo: WidgetEngine? = nil) -> some View {
    HStack(spacing: 5) {
      if let e = logo { EngineLogo(engine: e, size: WidgetRowFaceLayout.pillLogo) }
      Text(verbatim: text).font(mono ? WidgetUI.mono(12) : WidgetUI.sans(13)).foregroundStyle(WidgetUI.tx)
        .lineLimit(1).truncationMode(.middle)
      ChevronDown().stroke(WidgetUI.dim, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
        .frame(width: 8, height: 5)
    }
    .padding(.horizontal, 10)
    .frame(height: 24)
    .overlay(Capsule().strokeBorder(WidgetUI.cardLine, lineWidth: 1))
    .contentShape(Capsule())
  }

  private func note(_ s: String, inset: CGFloat, tone: Color = WidgetUI.dim) -> some View {
    let w = L.inner(width)
    let n = min(3, L.lines(s, size: L.textSize, width: w - inset))
    return Text(verbatim: s).font(WidgetUI.sans(L.textSize)).foregroundStyle(tone)
      .lineSpacing(L.spacing).lineLimit(3)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .frame(height: CGFloat(n) * L.lineHeight(L.textSize) + L.gap / 2, alignment: .topLeading)
  }
}

/// Pole na tekst: do 3 linii, potem przewija; Enter = wysyłka do Superagenta (przy folderze nic), Esc = Cancel. Fokus
/// od razu po pokazaniu.
struct PlusField: View {
  let text: String
  let lines: Int
  /// Podpowiedź pustego pola (zależy od celu: `WidgetPlus.placeholder`).
  var placeholder: String = WidgetPlusCopy.placeholderSuperagent
  let actions: WidgetActions
  /// Przykładowe zdanie z „Show me”: fokus od razu i całe zaznaczone, więc pisanie je zastępuje.
  var selectAll = false
  @FocusState private var focused: Bool
  /// Okno, w którym stoi pole: zaznaczenie idzie wyłącznie do edytora tego okna, nigdy do przypadkowego okna aplikacji.
  @State private var host = PlusFieldHost()

  var body: some View {
    TextField("", text: Binding(get: { text }, set: { actions.plusType($0) }),
              prompt: Text(verbatim: placeholder).foregroundColor(WidgetUI.dim), axis: .vertical)
      .textFieldStyle(.plain)
      .font(WidgetUI.sans(PlusAgentLayout.fieldSize))
      .foregroundStyle(WidgetUI.tx)
      .lineSpacing(PlusAgentLayout.spacing)
      .lineLimit(1...WidgetPlusLayout.fieldLines)
      .focused($focused)
      .onSubmit { actions.plusSubmit() }
      .onExitCommand { actions.plusCancel() }
      .padding(.horizontal, PlusAgentLayout.boxPad)
      .padding(.vertical, PlusAgentLayout.fieldPadV)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(RoundedRectangle(cornerRadius: PlusAgentLayout.radius, style: .continuous).fill(WidgetUI.command))
      .overlay(RoundedRectangle(cornerRadius: PlusAgentLayout.radius, style: .continuous)
        .strokeBorder(focused ? WidgetUI.tx2.opacity(0.5) : WidgetUI.cardLine, lineWidth: 1))
      .accessibilityLabel(placeholder)
      .background(PlusFieldWindowReader(host: host))
      // Fokus od razu tylko w pustym polu (albo przy przykładzie): w polu przewodnika klik stawia kursor, a pierwszy
      // klawisz nie zastępuje całej treści.
      .onAppear {
        guard text.isEmpty || selectAll else { return }
        DispatchQueue.main.async {
          focused = true
          if selectAll { DispatchQueue.main.async { host.selectAll() } }
        }
      }
  }
}

/// Okno pola „+” (słabe odwołanie). Zaznaczenie trafia tylko w edytor tekstu, który jest pierwszym odbiorcą tego okna;
/// gdy okna nie ma albo fokus jest gdzie indziej, nic się nie dzieje.
final class PlusFieldHost {
  weak var window: NSWindow?

  @discardableResult
  func selectAll() -> Bool {
    guard let w = window, let editor = w.firstResponder as? NSTextView else { return false }
    editor.selectAll(nil)
    return true
  }
}

/// Pusty widok, który podaje `PlusFieldHost` okno pola.
struct PlusFieldWindowReader: NSViewRepresentable {
  let host: PlusFieldHost

  func makeNSView(context: Context) -> NSView {
    let v = WindowProbeView()
    v.host = host
    return v
  }

  func updateNSView(_ v: NSView, context: Context) {
    (v as? WindowProbeView)?.host = host
    host.window = v.window
  }

  final class WindowProbeView: NSView {
    weak var host: PlusFieldHost?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      host?.window = window
    }
  }
}

/// Mały daszek w dół przy wyborze (folder, narzędzie).
struct ChevronDown: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.minX, y: r.minY))
    p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
    p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
    return p
  }
}
