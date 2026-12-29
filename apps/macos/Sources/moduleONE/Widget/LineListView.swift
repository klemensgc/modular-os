// Lista agentów w skorupie (gęstość kart R2): do pięciu wierszy po 34 pt (kropka stanu, nazwa 14 pt półgruba, zdanie
// 13 pt w `value`, licznik krojem maszynowym po prawej), resztę zwija wiersz „› Others · N”. Bez wiersza tytułu. Pod
// kursorem przed licznikiem stoi pinezka (przypnij / odepnij, ta sama akcja co dawne Follow); przypięty agent ma
// pomarańczową pinezkę przy nazwie zawsze. Workflow z fazą jako tekstem i przebiegami po 17 pt pod wierszem. Widok
// wszystkich agentów: słowa filtrów projektów w wierszu tytułu, drugi wiersz tytułu `recent`, linia klawiszy tylko
// przy fokusie. Linia samoczynna (alarm, koniec workflowu, powrót, notka) to ten sam
// wiersz bez tytułu. Agent, który wykonuje prompt z innego Twojego Maca, ma pod sobą wiersz pochodzenia 22 pt
// (`From <Mac>` i zegar tury; klik otwiera kartę sterowania po prawej). Wysokości liczy MOCore (`WidgetLinesBody.height`); widok rysuje w stałych ramkach i zgłasza ramki
// wierszy (najechanie i prawy klik liczy kontroler z ruchu myszy panelu). Bez obrysów, pigułek i pasków; jedyne
// wypełnienie to podświetlony wiersz. Etykiety po angielsku.
import AppKit
import MOCore
import SwiftUI

/// Ramki linii w układzie `widget` (host panelu, y w dół) — najechanie i prawy klik liczy kontroler.
struct WidgetRowFramesKey: PreferenceKey {
  static let defaultValue: [String: CGRect] = [:]
  static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
    value.merge(nextValue(), uniquingKeysWith: { $1 })
  }
}

/// Ramki całych kart pytania albo zgody (id wiersza → ramka) w układzie `widget`: tylko prawy klik w tło karty. Osobny
/// klucz, żeby ramki wierszy (najechanie, wybór wiersza pod kursorem) nigdy nie dostawały ramki całej karty.
struct WidgetCardFramesKey: PreferenceKey {
  static let defaultValue: [String: CGRect] = [:]
  static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
    value.merge(nextValue(), uniquingKeysWith: { $1 })
  }
}

/// Ramki chipów projektów (prawy klik = Follow projektu) w układzie `widget`.
struct WidgetChipFramesKey: PreferenceKey {
  static let defaultValue: [String: CGRect] = [:]
  static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
    value.merge(nextValue(), uniquingKeysWith: { $1 })
  }
}

enum WidgetMotion {
  /// Ease-in-out sine (`cubic-bezier(0.37, 0, 0.63, 1)`).
  static func sine(_ d: Double) -> Animation { .timingCurve(0.37, 0, 0.63, 1, duration: d) }
  /// Krzywa z MOCore (`WidgetCurve`).
  static func curve(_ c: WidgetCurve) -> Animation { .timingCurve(c.x1, c.y1, c.x2, c.y2, duration: c.duration) }
}

private typealias L = WidgetLineLayout
private typealias F = WidgetRowFaceLayout

/// Treść skorupy (wszystkie tryby).
struct WidgetLinesView: View {
  let body_: WidgetLinesBody
  var voiceTarget: String?
  var voiceLine: String?
  var animate = true
  let actions: WidgetActions
  /// Okna przewijanych list w układzie `widget`: ramki wierszy w nich przycina `WidgetRowClip`.
  @State private var drawerWindow: CGRect?
  @State private var moreWindow: CGRect?
  @State private var linesWindow: CGRect?
  @State private var cardPick = OpenCardPick()

  var body: some View {
    VStack(spacing: 0) {
      switch body_.mode {
      case .lines: lines
      case .more: more
      case .open: if let o = body_.open { OpenLineView(open: o, recording: voiceTarget == o.row.id, voiceLine: voiceLine,
                                                       hints: body_.hints, dictation: body_.dictation, animate: animate,
                                                       actions: actions, kept: $cardPick) }
      case .auto: auto
      }
    }
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .frame(height: body_.height, alignment: .top)
    .onPreferenceChange(WidgetRowFramesKey.self) { actions.rowFrames($0) }
    .onPreferenceChange(WidgetCardFramesKey.self) { actions.cardFrames($0) }
    .onPreferenceChange(WidgetChipFramesKey.self) { actions.chipFrames($0) }
    .animation(animate ? WidgetMotion.curve(.listChange) : nil, value: body_.lines.map(\.id))
  }

  // MARK: tryby

  private var lines: some View {
    VStack(spacing: 0) {
      if body_.personOnTop, let o = body_.open { OpenLineView(open: o, inList: true, animate: animate, actions: actions) }
      ForEach(body_.people) { r in
        EngineRowView(row: r, more: r.id == body_.people.last?.id ? body_.peopleMore : 0, actions: actions)
      }
      if let s = body_.setup { NotchSetupRow(setup: s, open: actions.setup, close: actions.setupClose) }
      if body_.linesScrolls { scrolledRows } else { rows }
      if let n = body_.looseNote { noteRow(n) }
      if body_.title == nil, let m = body_.more {
        OthersRow(more: m, actions: actions).customizeListRow("others", others: true)
          .overlay(alignment: .trailing) { if body_.window { FullViewButton(action: actions.window) } }
      }
      if body_.ownWindowRow {
        FullViewButton(action: actions.window).frame(maxWidth: .infinity, alignment: .trailing)
      }
      if !body_.drawer.isEmpty { drawer }
    }
    .padding(.top, L.listPadTop)
    .padding(.bottom, L.listPadBottom)
  }

  /// Wiersze listy głównej (karta najpilniejszego w swoim miejscu kolejności).
  private func rowViews(scrolled: Bool) -> some View {
    ForEach(body_.lines) { l in
      if l.id == body_.inlineCardId, let o = body_.open {
        OpenLineView(open: o, recording: voiceTarget == o.row.id, voiceLine: voiceLine, dictation: body_.dictation,
                     inList: true, animate: animate, actions: actions, kept: $cardPick)
      } else {
        LineRowView(line: l, hovered: body_.hoverId == l.id, animate: animate, actions: actions,
                    scrolled: scrolled, window: linesWindow)
          .customizeListRow(l.id)
      }
    }
  }

  private var rows: some View { rowViews(scrolled: false) }

  /// Lista główna dłuższa niż miejsce pod sufitem (bez limitu wierszy, prototyp B): przewija się w miejscu, dół
  /// wygaszony na 34 pt; wysokość z MOCore (`linesHeight`).
  private var scrolledRows: some View {
    ScrollView(.vertical) {
      VStack(spacing: 0) {
        rowViews(scrolled: true)
        Color.clear.frame(height: F.fade)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollIndicators(.visible)
    .mask(MoreFade(on: true, height: F.fade))
    .frame(height: body_.linesHeight)
    .modifier(ScrollWindowReader(window: $linesWindow))
  }

  /// Szuflada „Others” pod listą: pozostali agenci tymi samymi wierszami; gdy nie mieszczą się pod sufitem, przewijają
  /// się w środku (wysokość z MOCore), a dół jest wygaszony.
  private var drawer: some View {
    ScrollView(.vertical) {
      VStack(spacing: 0) {
        ForEach(body_.drawer) { l in
          LineRowView(line: l, hovered: body_.hoverId == l.id, animate: animate, actions: actions,
                      scrolled: true, window: drawerWindow)
            .customizeListRow(l.id)
        }
        if body_.drawerScrolls { Color.clear.frame(height: MoreFade.height) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .scrollIndicators(body_.drawerScrolls ? .visible : .never)
    .scrollDisabled(!body_.drawerScrolls)
    .mask(MoreFade(on: body_.drawerScrolls))
    .frame(height: body_.drawerHeight)
    .modifier(ScrollWindowReader(window: $drawerWindow))
    .transition(.opacity)
  }

  private var auto: some View {
    VStack(spacing: 0) {
      if let l = body_.auto {
        LineRowView(line: l, hovered: body_.hoverId == l.id, animate: animate, actions: actions)
      }
    }
    .padding(.top, L.listPadTop)
    .padding(.bottom, L.listPadBottom)
  }

  @ViewBuilder private var more: some View {
    if let mv = body_.moreView {
      VStack(spacing: 0) {
        ListFilterTitleRow(name: body_.title?.name ?? WidgetListTitle.allAgents, chips: mv.chips,
                           count: body_.title?.counter ?? "", clear: !body_.keys && mv.tidyable > 0, actions: actions)
        ScrollView(.vertical) {
          VStack(spacing: 0) {
            ForEach(mv.rows) { l in
              LineRowView(line: l, hovered: body_.hoverId == l.id, animate: animate, actions: actions,
                          scrolled: true, window: moreWindow)
            }
            if !mv.recent.isEmpty {
              SurfaceTitleRow {
                Text(verbatim: mv.recentTitle).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.value)
              } trailing: {
                Text(verbatim: "\(mv.recent.count)").font(SurfaceUI.body()).foregroundStyle(SurfaceUI.muted)
                  .monospacedDigit()
              }
              .padding(.horizontal, L.rowEdge)
              .padding(.bottom, L.titleGap)
              ForEach(mv.recent) { l in
                LineRowView(line: l, hovered: body_.hoverId == l.id, animate: animate, actions: actions,
                            scrolled: true, window: moreWindow)
              }
            }
            if mv.scrolls { Color.clear.frame(height: MoreFade.height) }
          }
          // Wiersze zawsze od lewej krawędzi treści: nic, co szersze od skorupy, nie centruje listy.
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(mv.scrolls ? .visible : .never)
        .scrollDisabled(!mv.scrolls)
        // Lista ucięta sufitem: dół wygaszony (12 pt), żeby urwany wiersz nie wyglądał jak błąd renderu.
        .mask(MoreFade(on: mv.scrolls))
        .modifier(ScrollWindowReader(window: $moreWindow))
        if body_.keys {
          SurfaceKeyLine(line: WidgetLines.listKeys(tidyable: mv.tidyable)) { k in
            if k == WidgetLines.clearFinished { actions.tidy() } else if k == WidgetLines.backKey { actions.back() }
          }
          .padding(.top, SurfaceTokens.keyLineTop)
          .padding(.horizontal, L.rowEdge)
          .help(mv.tidyable > 0 ? "Hide finished and idle agents until they do something new" : "Back")
        }
      }
      .padding(.top, L.listPadTop)
      .padding(.bottom, L.listPadBottom)
    }
  }

  private func noteRow(_ text: String) -> some View {
    HStack(spacing: 0) {
      Text(verbatim: text).font(R2UI.text(13)).foregroundStyle(SurfaceUI.muted).lineLimit(1).truncationMode(.tail)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, L.rowEdge)
    .frame(height: L.row)
    .transition(.opacity)
  }
}

/// „› Others · N” pod listą (zamiast licznika w wierszu tytułu): klik rozwija pozostałych agentów w miejscu, pod
/// wierszem (szewron obraca się w dół), drugi klik ich zwija; bursztynowa kropka, gdy wśród nich ktoś czeka.
struct OthersRow: View {
  let more: WidgetMoreLine
  let actions: WidgetActions

  var body: some View {
    Button(action: actions.more) {
      HStack(spacing: 6) {
        Text(verbatim: "›").font(R2UI.text(13, .medium)).foregroundStyle(SurfaceUI.muted)
          .rotationEffect(.degrees(more.open ? 90 : 0))
        Text(verbatim: more.others).font(R2UI.text(13, .medium)).foregroundStyle(SurfaceUI.muted)
        if more.waiting { SurfaceDot(color: SurfaceUI.waiting) }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, L.rowEdge)
      .frame(height: L.othersRow)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(more.open ? "Hide other agents" : "Show other agents")
    .accessibilityLabel("\(more.others), \(more.open ? "hide" : "show")\(more.waiting ? ", someone is waiting" : "")")
  }
}

/// Pełny widok: strzałki na zewnątrz w prawym dolnym rogu listy, kończą się tam, gdzie wiek agenta. W pełnym widoku w tym
/// samym rogu strzałki do środka wracają do listy.
struct FullViewButton: View {
  static let title = "Full view", back = "Back to list"
  /// Pełny widok jest otwarty.
  var open = false
  let action: () -> Void
  @State private var hover = false
  private var title: String { open ? Self.back : Self.title }

  var body: some View {
    Button(action: action) {
      ExpandGlyph(inward: open).stroke(hover ? SurfaceUI.text : SurfaceUI.muted, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        .frame(width: 13, height: 13)
        .frame(width: L.windowRow, height: L.windowRow)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .help(title)
    .accessibilityLabel(title)
    .padding(.trailing, L.rowEdge - (L.windowRow - 13) / 2)
  }
}

/// Zdanie aplikacji w wierszu pod pełnym widokiem: notka po kliknięciu albo karta, która czeka nad listą („Show”).
struct FullViewNote: Equatable {
  var text: String
  var asks = false
}

struct FullViewNoteView: View {
  static let button = "Show"
  let note: FullViewNote
  let show: () -> Void
  @State private var hover = false

  var body: some View {
    HStack(spacing: 8) {
      if note.asks { Circle().fill(SurfaceUI.waiting).frame(width: 6, height: 6) }
      Text(note.text).font(WidgetUI.sans(12)).foregroundStyle(note.asks ? SurfaceUI.text : SurfaceUI.value)
        .lineLimit(2).lineSpacing(-1).multilineTextAlignment(.leading).help(note.text)
      if note.asks {
        // Wysokość przycisków strony (26): większy nie mieści się między nią a brzegiem skorupy.
        Button(action: show) {
          Text(Self.button).font(WidgetUI.sans(13, .semibold)).foregroundStyle(SurfaceUI.text)
            .padding(.horizontal, 12).frame(height: 26)
            .overlay(RoundedRectangle(cornerRadius: 13, style: .circular).strokeBorder((hover ? ButtonTokens.borderHover : ButtonTokens.border).buttonColor, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }.fixedSize()
      }
    }
    .padding(.leading, L.rowEdge)
  }
}

/// Dwie strzałki na zewnątrz albo do środka (pole 13).
struct ExpandGlyph: Shape {
  var inward = false

  func path(in r: CGRect) -> Path {
    let s = r.width / 13
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
    var p = Path()
    if inward {
      p.addLines([pt(7.75, 1.25), pt(7.75, 5.25), pt(11.75, 5.25)])
      p.move(to: pt(7.75, 5.25)); p.addLine(to: pt(12, 1))
      p.addLines([pt(5.25, 11.75), pt(5.25, 7.75), pt(1.25, 7.75)])
      p.move(to: pt(5.25, 7.75)); p.addLine(to: pt(1, 12))
      return p
    }
    p.addLines([pt(8, 1), pt(12, 1), pt(12, 5)])
    p.move(to: pt(12, 1)); p.addLine(to: pt(7.75, 5.25))
    p.addLines([pt(5, 12), pt(1, 12), pt(1, 8)])
    p.move(to: pt(1, 12)); p.addLine(to: pt(5.25, 7.75))
    return p
  }
}

// MARK: - wiersz tytułu

/// Wiersz tytułu widoku wszystkich agentów: „this Mac”, słowa filtrów (wybrany 600 `text`, reszta `value`, `+N`
/// otwiera menu z resztą projektów), po prawej liczba agentów — klik wraca do trzech wierszy.
struct ListFilterTitleRow: View {
  var name = WidgetListTitle.allAgents
  let chips: WidgetChipRow?
  let count: String
  /// Bez linii klawiszy „clear finished” stoi tu jako słowo-przycisk.
  var clear = false
  let actions: WidgetActions

  var body: some View {
    SurfaceTitleRow(spacing: SurfaceTokens.dotToName) {
      Text(verbatim: name).font(R2UI.text(13, .semibold)).foregroundStyle(SurfaceUI.text).lineLimit(1).fixedSize()
      if let row = chips {
        HStack(spacing: SurfaceTokens.dotToName) {
          word(row.all, on: row.active == nil)
          ForEach(row.chips) { c in word(c, on: c.id == row.active) }
          if !row.more.isEmpty {
            Button(action: actions.moreChips) {
              Text(verbatim: WidgetChips.overflowTitle(row.more.count)).font(SurfaceUI.body())
                .foregroundStyle(SurfaceUI.value).fixedSize()
            }
            .buttonStyle(.plain)
            .help("More projects")
            .accessibilityLabel("More projects")
            .background(frame("more"))
          }
        }
        .padding(.leading, 4)
      }
    } trailing: {
      if clear {
        Button(action: actions.tidy) {
          Text("clear finished").font(R2UI.text(13)).foregroundStyle(SurfaceUI.value).fixedSize()
            .frame(height: L.title).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Hide finished and idle agents until they do something new")
        .padding(.trailing, SurfaceTokens.dotToName)
      }
      Button(action: actions.back) {
        Text(verbatim: count).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.value).monospacedDigit().fixedSize()
          .frame(height: L.title)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Back")
      .accessibilityLabel("\(count), back")
    }
    .padding(.horizontal, L.rowEdge)
    .padding(.bottom, L.titleGap)
  }

  private func word(_ c: WidgetChip, on: Bool) -> some View {
    Button { actions.selectChip(on && !c.isAll ? nil : c.id) } label: {
      Text(verbatim: c.isAll ? "all" : c.name).font(SurfaceUI.body(on ? .semibold : .regular))
        .foregroundStyle(on ? SurfaceUI.text : (c.hue == .amber ? SurfaceUI.waiting : SurfaceUI.value))
        .lineLimit(1).fixedSize()
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(c.isAll ? "Show all projects" : (on ? "Show all projects" : "Show only \(c.name)"))
    .accessibilityLabel(c.isAll ? "All projects" : c.name)
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    .background(frame(c.id))
  }

  private func frame(_ id: String) -> some View {
    GeometryReader { g in
      Color.clear.preference(key: WidgetChipFramesKey.self, value: [id: g.frame(in: .named(WidgetView.space))])
    }
  }
}

// MARK: - wiersz

/// Kropka wiersza 6 pt, 8 pt do nazwy; agent, który skończył, ma ją zieloną także po obejrzeniu (przygasa tylko
/// bezczynny i zniknięty). Pusta kropka: obwódka w barwie `ring` (agent, który odpowiada innym: paleta wcięcia).
struct LineDot: View {
  let hue: WidgetHue
  var dimmed = false
  var hollow = false
  var ring: Color?

  var body: some View {
    ZStack {
      if hollow {
        Circle().strokeBorder(ring ?? WidgetUI.dim, lineWidth: 1.2).frame(width: L.dot + 2, height: L.dot + 2)
      } else {
        Circle().fill(hue.color).frame(width: L.dot, height: L.dot).opacity(dimmed ? 0.4 : 1)
      }
    }
    .frame(width: L.dot + 5, height: L.dot + 5)
  }
}

/// Mierzy okno przewijanej listy w układzie `widget` (po przewinięciu okno stoi, przesuwa się treść).
private struct ScrollWindowReader: ViewModifier {
  @Binding var window: CGRect?

  func body(content: Content) -> some View {
    content.background(GeometryReader { g in
      let f = g.frame(in: .named(WidgetView.space))
      Color.clear
        .onAppear { window = f }
        .onChange(of: f) { _, n in window = n }
    })
  }
}

struct LineRowView: View {
  let line: WidgetLine
  let hovered: Bool
  var animate = true
  let actions: WidgetActions
  /// Wiersz w przewijanym oknie (`window` = ramka okna w układzie `widget`, nil = jeszcze niezmierzona): zgłasza tylko
  /// część widoczną w oknie, a poza nim żadnej ramki.
  var scrolled = false
  var window: CGRect?
  @State private var flash = false
  /// Część pod kursorem, którą wiersz objaśnia zdaniem (`RowHint`).
  @State private var over: RowPart?
  /// Tryb dopasowania (sesje przykładowe): bez ołówka — przykładowej nazwy nie ma czego zapisać.
  @Environment(\.customizeMark) private var customizeContext

  var body: some View {
    // Wiersz ze stosem = wiersz agenta (22 pt) + przebiegi po 17 pt pod nim; klik w przebieg = klik w wiersz.
    VStack(alignment: .leading, spacing: 0) {
      head
        .frame(height: headHeight, alignment: .top)
      if let o = line.origin { LineOriginRow(origin: o) { actions.trail(o.taskId) } }
      if line.stackRows > 0 { stack.help(help) }
    }
    .padding(.horizontal, L.rowEdge)
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: line.height, alignment: .top)
    // Podpowiedź wiersza stoi pod treścią: na całym wierszu zasłoniłaby podpowiedzi czasu, pinezki, ołówka i logo, a pod tłem zniknęłaby.
    .background(Color.clear.contentShape(Rectangle()).help(help))
    // Wiersz pochodzenia ma własne podświetlenie i własny klik: wiersz agenta świeci i liczy kursor tylko nad sobą.
    .background(
      RoundedRectangle(cornerRadius: L.rowHighlightRadius, style: .continuous)
        .fill(hovered ? SurfaceUI.highlight : Color.clear)
        .padding(.horizontal, L.rowEdge - L.rowHighlightOutset)
        .padding(.bottom, originRoom)
    )
    .background(
      RoundedRectangle(cornerRadius: L.rowHighlightRadius, style: .continuous)
        .fill(WidgetUI.tx.opacity(0.10)).opacity(flash ? 1 : 0)
        .padding(.horizontal, L.rowEdge - L.rowHighlightOutset)
        .padding(.bottom, originRoom)
    )
    .opacity(line.faded ? 0.5 : 1)
    .contentShape(Rectangle())
    .onTapGesture {
      blink()
      actions.lineTap(line)
    }
    .background(GeometryReader { g in
      Color.clear.preference(key: WidgetRowFramesKey.self, value: reported(rowFrame(g.frame(in: .named(WidgetView.space)))))
    })
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(line.name), \(line.sentence)")
    .accessibilityHint(help)
    .accessibilityAddTraits(.isButton)
    .onAppear { if line.blink { blink() } }
  }

  private var headHeight: CGFloat { line.headHeight }

  private func point(_ part: RowPart, _ on: Bool) {
    if on { over = part } else if over == part { over = nil }
  }

  /// W trybie dopasowania i przy zmianie nazwy milczy.
  private func hint(_ f: WidgetRowFace) -> String? {
    customizeContext.active || line.rename != nil ? nil : over?.hint(f, line.pin)
  }

  /// Część wiersza pod wierszem agenta, której nie obejmuje jego podświetlenie (wiersz pochodzenia i przebiegi pod nim).
  private var originRoom: CGFloat { line.origin != nil ? line.height - headHeight : 0 }

  /// Ramka zgłaszana kontrolerowi: w przewijanym oknie tylko część widoczna (`WidgetRowClip`), poza nim nic.
  private func reported(_ f: CGRect) -> [String: CGRect] {
    guard scrolled else { return [line.id: f] }
    return WidgetRowClip.visible(f, window: window).map { [line.id: $0] } ?? [:]
  }

  /// Ramka do kursora i prawego kliku: bez wiersza pochodzenia (ma własny przycisk).
  private func rowFrame(_ f: CGRect) -> CGRect {
    guard line.origin != nil else { return f }
    return CGRect(x: f.minX, y: f.minY, width: f.width, height: headHeight)
  }

  /// Pod rozmową: agent w tle (`●` podpis, co robi, od jak dawna), przebieg (`●` miedź biegnie, `✓` koniec, `✗` porażka,
  /// nazwa, `0/3 agents · 4m · 777k tokens`) i jego agenci bez znaku, wcięci pod nazwę przebiegu; `+N`.
  private var stack: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(line.stackFit.rows.enumerated()), id: \.offset) { _, r in
        stackRow(r).frame(height: L.stackRow)
      }
    }
    .padding(.leading, stackLead)
  }

  /// Znaki stosu stoją w kolumnie logo wiersza, a bez logo pod nazwą.
  private var stackLead: CGFloat { L.dot + L.gap }

  @ViewBuilder private func stackRow(_ r: WidgetStackRow) -> some View {
    switch r {
    case let .agent(a):
      HStack(spacing: 0) {
        stackMark { SurfaceDot(color: a.tone == .failed ? SurfaceUI.failed : SurfaceUI.working) }
        agentText(a)
      }
    case let .run(x):
      HStack(spacing: 0) {
        stackMark {
          if x.isRunning {
            SurfaceDot(color: SurfaceUI.working)
          } else {
            Text(verbatim: x.failed ? "✗" : "✓").font(SurfaceUI.body())
              .foregroundStyle(x.failed ? SurfaceUI.failed : SurfaceUI.value)
          }
        }
        // Nazwa przebiegu cała; gdy brak miejsca, odpadają całe liczby od końca (tokeny, czas), bez wielokropka.
        Text(verbatim: x.shortName).foregroundStyle(SurfaceUI.text).font(R2UI.text(13)).lineLimit(1).fixedSize()
        ViewThatFits(in: .horizontal) {
          ForEach(Array((0...x.facts.count).reversed()), id: \.self) { n in
            Text(verbatim: x.facts.prefix(n).map { " · " + $0 }.joined())
              .foregroundStyle(SurfaceUI.value).font(R2UI.text(13)).monospacedDigit().lineLimit(1)
          }
        }
        Spacer(minLength: 0)
      }
      .opacity(!x.isRunning && x.seen ? 0.55 : 1)
    case let .step(a):
      agentText(a).padding(.leading, L.stackIndent)
    case let .more(n):
      Text(verbatim: "+\(n)").font(SurfaceUI.body()).foregroundStyle(SurfaceUI.muted)
        .padding(.leading, L.stackIndent)
    case .blank:
      Color.clear
    }
  }

  private func stackMark<V: View>(@ViewBuilder _ mark: () -> V) -> some View {
    Group(content: mark).frame(width: L.stackIndent, alignment: .leading)
  }

  /// Podpis agenta, co teraz robi (cisza bursztynem, porażka czerwienią), po prawej od jak dawna. Czynność skraca się
  /// pierwsza, a gdy zostałby z niej strzęp, znika; cisza i porażka zostają zawsze.
  private func agentText(_ a: WidgetAgentRow) -> some View {
    HStack(spacing: 0) {
      if let n = a.note, a.tone == .action {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: L.gap) {
            agentLabel(a).fixedSize()
            Text(verbatim: n).font(R2UI.text(13)).foregroundStyle(SurfaceUI.muted).lineLimit(1).truncationMode(.tail)
              .frame(minWidth: 0, idealWidth: 56, maxWidth: .infinity, alignment: .leading)
          }
          agentLabel(a)
        }
      } else {
        agentLabel(a)
        if let n = a.note {
          Text(verbatim: n).font(R2UI.text(13)).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(a.tone == .quiet ? SurfaceUI.waiting : SurfaceUI.failed)
            .padding(.leading, L.gap)
        }
      }
      Spacer(minLength: L.gap)
      if let c = a.clock {
        Text(verbatim: c).font(WidgetUI.mono(F.ageSize)).foregroundStyle(SurfaceUI.muted).monospacedDigit().lineLimit(1)
          .fixedSize()
      }
    }
  }

  private func agentLabel(_ a: WidgetAgentRow) -> some View {
    Text(verbatim: a.label).foregroundStyle(SurfaceUI.value).font(R2UI.text(13)).lineLimit(1).truncationMode(.tail)
  }

  @ViewBuilder private var head: some View {
    if let f = line.face, line.kind == .agent, line.listRow, !line.tall { faceHead(f) } else { plainHead }
  }

  /// Wiersz listy z prototypu B: `[kropka 6] [logo 12] [projekt · zadanie] [status] [pinezka] [wiek 28]`, a czekająca
  /// sesja ma pod spodem linię pytania (12.5 pt, `tx2`). Projekt nigdy się nie ucina: najpierw ustępuje status, potem
  /// zadanie (wielokropek). Wysokości z MOCore (`listRow` 34, `askRow` 50). `customizeMark` = znaczniki trybu dopasowania
  /// „Customize your notch” (poza trybem nic nie robią).
  private func faceHead(_ f: WidgetRowFace) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: F.gap) {
        LineDot(hue: line.hue, dimmed: line.dimDot)
          .frame(width: F.dot)
          .help(help)
          .customizeMark(.dot, hoverSize: CGSize(width: 16, height: 28))
        if f.logo { EngineLogo(engine: f.engine).customizeMark(.logo) }
        if let t = line.rename, let id = line.agentId {
          RowNameField(text: t, id: id, actions: actions)
        } else {
          HStack(spacing: F.gap) {
            faceText(f).help(help)
            Spacer(minLength: 0)
          }
          .overlay(alignment: .trailing) { if hovered, let t = hint(f) { RowHint(text: t, animate: animate).id(over) } }
        }
        if showsRename, let id = line.agentId {
          RowRenameButton { actions.renameBegin(id) }
            .transition(.opacity)
        }
        if showsPin, let id = line.agentId {
          RowPinToggle(pin: line.pin, animate: animate) { actions.pin(id) }
            .background(HoverSpot { point(.pin, $0) })
            .transition(.opacity)
        }
        if let a = f.age {
          Text(verbatim: a).font(WidgetUI.mono(F.ageSize)).foregroundStyle(SurfaceUI.muted)
            .lineLimit(1).fixedSize()
            .frame(minWidth: F.age, alignment: .trailing)
            .frame(height: L.listRow)
            .contentShape(Rectangle())
            .background(HoverSpot { point(.age, $0) })
            .customizeMark(.age)
        }
      }
      .animation(animate ? WidgetMotion.sine(0.18) : nil, value: showsPin)
      .animation(animate ? WidgetMotion.sine(0.18) : nil, value: line.rename != nil)
      .onChange(of: hovered) { _, on in if !on { over = nil } }
      .frame(height: f.ask != nil ? F.askHead : L.listRow)
      if let q = f.ask {
        Text(verbatim: q).font(R2UI.text(F.askSize)).foregroundStyle(WidgetUI.tx2)
          .lineLimit(1).truncationMode(.tail)
          .help(help)
          .customizeMark(.ask)
          .padding(.leading, F.askLead(withLogo: f.logo))
          .frame(maxWidth: .infinity, alignment: .leading)
          .frame(height: F.askLine, alignment: .top)
      }
    }
  }

  /// Projekt (600, cały) · zadanie (wielokropek, min 30 pt) · status (`muted`, ustępuje pierwszy, min 46 pt). Nazwa
  /// (projekt · zadanie albo własna nazwa) to jeden element trybu dopasowania (pytanie 6).
  private func faceText(_ f: WidgetRowFace) -> some View {
    HStack(spacing: 0) {
      HStack(spacing: 0) {
        if let p = f.project {
          Text(verbatim: p).font(R2UI.text(F.nameSize, .semibold)).foregroundStyle(SurfaceUI.text)
            .lineLimit(1).fixedSize()
        }
        if f.separator {
          Text(verbatim: " · ").font(R2UI.text(F.nameSize)).foregroundStyle(SurfaceUI.text).fixedSize()
        }
        if let t = f.task {
          Text(verbatim: t).font(R2UI.text(F.nameSize, f.taskLeads ? .semibold : .regular)).foregroundStyle(SurfaceUI.text)
            .lineLimit(1).truncationMode(.tail)
            .frame(minWidth: F.taskMin, alignment: .leading)
            .layoutPriority(1)
        }
      }
      .customizeMark(.name)
      .layoutPriority(1)
      if line.pin == .on { PinMark(animate: animate).customizeMark(nil).padding(.leading, 6) }
      if let st = f.status {
        Text(verbatim: st).font(R2UI.text(F.nameSize)).foregroundStyle(SurfaceUI.muted)
          .lineLimit(1).truncationMode(.tail)
          .frame(minWidth: F.statusMin, alignment: .leading)
          .customizeMark(.status)
          .padding(.leading, F.gap)
      }
    }
  }

  private var plainHead: some View {
    HStack(alignment: line.tall ? .top : .center, spacing: L.gap) {
      // Linia powrotu nie ma własnej kropki: kropki niosą jej liczniki.
      if line.kind != .back {
        LineDot(hue: line.hue, dimmed: line.dimDot)
          .frame(width: L.dot)
          .padding(.top, line.tall ? LineRowView.tallDotTop : 0)
      }
      if line.kind == .back {
        if !line.name.isEmpty {
          Text(verbatim: line.name).font(R2UI.text(13, .semibold)).foregroundStyle(SurfaceUI.text).lineLimit(1)
        }
        counts.help(help)
      } else if line.listRow && !line.tall {
        listFlow.help(help)
      } else {
        flow.help(help)
      }
      Spacer(minLength: 0)
      // Pod kursorem pinezka przed licznikiem; zdanie ustępuje (ucina się wielokropkiem), licznik stoi.
      if showsPin, let id = line.agentId {
        RowPinToggle(pin: line.pin, animate: animate) { actions.pin(id) }
          .help(RowPinToggle.hint(line.pin))
          .transition(.opacity)
      }
      corner.help(help)
        .frame(minWidth: L.cornerSlot, alignment: .trailing)
        .frame(height: line.tall ? SurfaceTokens.bodyLeading : nil, alignment: .trailing)
    }
    .animation(animate ? WidgetMotion.sine(0.18) : nil, value: showsPin)
    .padding(.vertical, line.tall ? (L.rowTall - 2 * SurfaceTokens.bodyLeading) / 2 : 0)
    // Wiersz listy: treść na środku wiersza 34 pt (kropka, nazwa, pinezka i licznik w jednej linii).
    .frame(height: line.listRow && !line.tall ? L.listRow : nil)
  }

  /// Przesunięcie kropki do środka pierwszego wiersza w wierszu dwuwierszowym.
  static let tallDotTop: CGFloat = (SurfaceTokens.bodyLeading - (L.dot + 5)) / 2

  /// Nazwa i zdanie jednym akapitem (zawija się do dwóch wierszy w wierszu 39 pt). Znak końca (`✓`, `✗`) jest
  /// znakiem kroju przed zdaniem.
  private var flow: some View {
    var t = Text(verbatim: line.name).font(R2UI.text(13, .semibold)).foregroundColor(SurfaceUI.text)
    if !line.name.isEmpty { t = t + Text(verbatim: " ") }
    if let g = line.glyph, line.progress == nil {
      t = t + Text(verbatim: g == .check ? "✓ " : "✗ ")
        .foregroundColor(g == .check ? SurfaceUI.value : SurfaceUI.failed)
    }
    t = t + Text(verbatim: line.sentence)
      .foregroundColor(line.dimSentence ? SurfaceUI.muted : (line.strong ? SurfaceUI.text : SurfaceUI.value))
    if let c = line.command { t = t + Text(verbatim: "  " + c).font(R2UI.counter()).foregroundColor(SurfaceUI.muted) }
    return t.font(R2UI.text(13))
      .lineLimit(line.tall ? 2 : 1).truncationMode(.tail)
      .lineSpacing(SurfaceUI.bodyLineSpacing)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// Wiersz listy: nazwa 14 pt półgruba, przy przypiętym pomarańczowa pinezka, zdanie 13 pt w `value` ucinane na końcu.
  private var listFlow: some View {
    HStack(spacing: 6) {
      if !line.name.isEmpty {
        Text(verbatim: line.name).font(R2UI.text(14, .semibold)).foregroundStyle(SurfaceUI.text)
          .lineLimit(1).fixedSize()
      }
      if line.pin == .on { PinMark(animate: animate) }
      sentenceText
        .lineLimit(1).truncationMode(.tail)
        .padding(.leading, 2)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// Zdanie wiersza listy (znak końca przed zdaniem, polecenie zgody na końcu krojem maszynowym).
  private var sentenceText: Text {
    var t = Text(verbatim: "")
    if let g = line.glyph, line.progress == nil {
      t = t + Text(verbatim: g == .check ? "✓ " : "✗ ").foregroundColor(g == .check ? SurfaceUI.value : SurfaceUI.failed)
    }
    t = t + Text(verbatim: line.sentence)
      .foregroundColor(line.dimSentence ? SurfaceUI.muted : (line.strong ? SurfaceUI.text : SurfaceUI.value))
    if let c = line.command { t = t + Text(verbatim: "  " + c).font(R2UI.counter()).foregroundColor(SurfaceUI.muted) }
    return t.font(R2UI.text(13))
  }

  /// Podpowiedź po najechaniu: pełna nazwa agenta, gdy reguła ją skróciła, potem akcja kliknięcia.
  private var help: String {
    let action: String
    switch line.action {
    case .terminal: action = "Open terminal"
    case .open: action = "Answer here"
    case .lines: action = "Show agents"
    case .none: action = ""
    }
    guard let full = line.fullName else { return action }
    return action.isEmpty ? full : "\(full)\n\(action)"
  }

  private var counts: some View {
    HStack(spacing: 10) {
      ForEach(Array(line.counts.enumerated()), id: \.offset) { _, c in
        HStack(spacing: 5) {
          Circle().fill(c.hue.color).frame(width: L.dot, height: L.dot)
          Text(verbatim: c.text).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.value).lineLimit(1).fixedSize()
        }
      }
    }
  }

  /// Pinezka pod kursorem: tylko wiersz żywego agenta.
  private var showsPin: Bool { hovered && line.kind == .agent && !line.gone && line.agentId != nil }

  /// Ołówek pod kursorem obok pinezki: wiersz żywego agenta przy prawdziwym wcięciu, nie w trakcie zmiany nazwy i nie
  /// w trybie dopasowania (sesje przykładowe niczego nie zapisują).
  private var showsRename: Bool { showsPin && line.rename == nil && !customizeContext.active }

  /// Róg czasu; zawsze w układzie (pusty róg = spacja), żeby wysokość pola nie zależała od kursora.
  private var corner: some View {
    Text(verbatim: line.corner ?? " ").font(line.listRow ? R2UI.text(13).monospaced() : SurfaceUI.body())
      .foregroundStyle(SurfaceUI.muted).monospacedDigit()
      .lineLimit(1).fixedSize()
      .opacity(line.corner == nil ? 0 : 1)
  }

  private func blink() {
    guard animate else { return }
    flash = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
      withAnimation(.easeOut(duration: 0.28)) { flash = false }
    }
  }
}

/// Ołówek pod kursorem w wierszu (2.14.1): klik zamienia nazwę wiersza w pole. Tylko klik — bez skrótu i bez fokusu
/// klawiatury (Enter ani spacja go nie naciskają).
struct RowRenameButton: View {
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: action) {
      RenameGlyph().stroke(hover ? WidgetUI.tx : WidgetUI.tx2, style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
        .frame(width: 11, height: 11)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusable(false)
    .onHover { hover = $0 }
    .help(WidgetSessionName.rename)
    .accessibilityLabel(WidgetSessionName.rename)
  }
}

/// Ołówek (pole 11): trzon po skosie i grot.
struct RenameGlyph: Shape {
  func path(in r: CGRect) -> Path {
    let s = r.width / 11
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
    var p = Path()
    p.move(to: pt(7.6, 1.6))
    p.addLine(to: pt(9.4, 3.4))
    p.addLine(to: pt(3.6, 9.2))
    p.addLine(to: pt(1.4, 9.6))
    p.addLine(to: pt(1.8, 7.4))
    p.closeSubpath()
    p.move(to: pt(6.4, 2.8))
    p.addLine(to: pt(8.2, 4.6))
    return p
  }
}

/// Pole nazwy w miejscu nazwy wiersza (2.14.1): bieżąca nazwa zaznaczona, Enter zapisuje, Esc anuluje, klik obok
/// zapisuje (liczy kontroler z myszy panelu). Fokus bierze dopiero po kliknięciu ołówka, gdy panel ma już klawiaturę;
/// utrata fokusu po pisaniu też zapisuje. Pusta nazwa = nazwa automatyczna. Tekst pola żyje we własnym stanie widoku
/// (kontroler dostaje kopię przy każdej zmianie, ale nie odpisuje do pola): odświeżenie listy w trakcie pisania nie
/// podmienia tekstu pod kursorem, więc nie zrywa kompozycji IME ani znaku z martwego klawisza.
struct RowNameField: View {
  let id: String
  let actions: WidgetActions
  @State private var draft: String
  @FocusState private var focused: Bool
  @State private var hadFocus = false

  init(text: String, id: String, actions: WidgetActions) {
    self.id = id
    self.actions = actions
    _draft = State(initialValue: text)
  }

  var body: some View {
    TextField("", text: Binding(get: { draft }, set: { v in
      // Przycięcie tylko powyżej limitu (jak w kontrolerze), żeby pole nie pokazywało więcej, niż się zapisze.
      draft = v.count > WidgetSessionName.max ? String(v.prefix(WidgetSessionName.max)) : v
      actions.renameText(id, draft)
    }),
              prompt: Text(verbatim: WidgetSessionName.placeholder).foregroundColor(WidgetUI.dim))
      .textFieldStyle(.plain)
      .font(R2UI.text(F.nameSize, .semibold))
      .foregroundStyle(SurfaceUI.text)
      .lineLimit(1)
      .focused($focused)
      .onSubmit { actions.renameCommit(id) }
      .onExitCommand { actions.renameCancel(id) }
      .padding(.horizontal, 6)
      .frame(height: 22)
      .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(WidgetUI.command))
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityLabel(WidgetSessionName.placeholder)
      .onAppear {
        // Klawiaturę panel dostał w tym samym kliknięciu; fokus i zaznaczenie bieżącej nazwy dopiero po nim.
        DispatchQueue.main.async {
          focused = true
          DispatchQueue.main.async { (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil) }
        }
      }
      .onChange(of: focused) { _, f in
        if f {
          hadFocus = true
        } else if hadFocus {
          hadFocus = false
          actions.renameCommit(id)
        }
      }
  }
}

/// Pomarańczowa pinezka przy nazwie przypiętego agenta: mówi, kto jest lewymi kropkami. Przy pojawieniu „wbija się”.
struct PinMark: View {
  var animate = true
  @State private var landed = false

  var body: some View {
    PinGlyph().fill(WidgetUI.cu).frame(width: 11, height: 11)
      .rotationEffect(.degrees(landed || !animate ? 0 : -35), anchor: .bottomLeading)
      .offset(y: landed || !animate ? 0 : -6)
      .scaleEffect(landed || !animate ? 1 : 1.5)
      .onAppear {
        guard animate else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) { landed = true }
      }
      .accessibilityLabel(WidgetFollowCopy.following)
  }
}

enum RowPart: Hashable {
  case pin, age

  func hint(_ f: WidgetRowFace, _ pin: WidgetLinePin) -> String? { self == .pin ? RowPinToggle.hint(pin) : f.ageHelp }
}

/// Co znaczy liczba albo pinezka pod kursorem: zdanie w samym wierszu, na końcu nazwy, po chwili postoju. Nie `.help`:
/// lista odświeża się co chwilę, a wtedy okienko systemowe raz się nie pokazuje, a raz zostaje na ekranie i blokuje następne.
struct RowHint: View {
  let text: String
  var animate = true
  static let wait: Duration = .milliseconds(350)
  @State private var shown = false

  var body: some View {
    Text(verbatim: text).font(R2UI.text(12)).foregroundStyle(WidgetUI.tx2).lineLimit(1).fixedSize()
      .padding(.leading, 28)
      .frame(height: L.listRow - 4)
      .background(ZStack { Color.black; SurfaceUI.highlight }.mask(HStack(spacing: 0) {
        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 24)
        Color.black
      }))
      .opacity(shown ? 1 : 0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .task {
        try? await Task.sleep(for: RowHint.wait)
        guard !Task.isCancelled else { return }
        withAnimation(animate ? WidgetMotion.sine(0.12) : nil) { shown = true }
      }
  }
}

/// Obszar wiersza, który wie o kursorze z tego samego źródła co podświetlenie wiersza (`WidgetController.pointerMoved`).
/// Nie `onHover` ani własny obszar śledzenia: gdy pracuje inna aplikacja albo stoi Mission Control, system nie dowozi im
/// zjazdu, a czasem i wjazdu (próby na żywo, 28.12.2026). Myszy nie przyjmuje.
struct HoverSpot: NSViewRepresentable {
  let on: (Bool) -> Void

  /// Kursor w układzie ekranu; nil = poza listą.
  static var pointer: CGPoint? { didSet { if pointer != oldValue { for s in spots.allObjects { s.check() } } } }
  private static let spots = NSHashTable<Spot>.weakObjects()

  final class Spot: NSView {
    var on: ((Bool) -> Void)?
    private(set) var inside = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      HoverSpot.spots.add(self)
      later()
    }

    /// Pinezka staje w wierszu dopiero pod kursorem, który mógł się już zatrzymać.
    override func layout() {
      super.layout()
      later()
    }

    private func later() { DispatchQueue.main.async { [weak self] in self?.check() } }

    func check() {
      let now = window.flatMap { w in HoverSpot.pointer.map { bounds.contains(convert(w.convertPoint(fromScreen: $0), from: nil)) } } ?? false
      guard now != inside else { return }
      inside = now
      on?(now)
    }
  }

  func makeNSView(context: Context) -> Spot { let v = Spot(); v.on = on; return v }
  func updateNSView(_ v: Spot, context: Context) { v.on = on }
}

/// Pinezka-przycisk (pod kursorem w wierszu i w nagłówku karty): obrys = nieprzypięty (klik przypina), pełna
/// pomarańczowa = przypięty (klik odpina), przygaszona pełna = śledzony przez grupę (klik przypina wprost).
struct RowPinToggle: View {
  let pin: WidgetLinePin
  var animate = true
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      // Oba rysunki zawsze w drzewie (krycie zamiast `if`): przełączenie nie podmienia widoku.
      ZStack {
        PinGlyph().fill(WidgetUI.cu).opacity(filled ? 1 : 0)
        PinGlyph().stroke(WidgetUI.tx2, style: StrokeStyle(lineWidth: 1, lineJoin: .round)).opacity(filled ? 0 : 1)
      }
      .frame(width: 12, height: 12)
      .opacity(via ? 0.6 : 1)
      .frame(width: 24, height: 24)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(RowPinToggle.words(pin))
  }

  private var filled: Bool { pin != .off }
  private var via: Bool { if case .via = pin { return true }; return false }

  static func hint(_ pin: WidgetLinePin) -> String { pin == .off ? WidgetFollowCopy.followHelp : words(pin) }

  /// Słowa z Follow dla czytnika ekranu (w wierszu żadnego słowa, tylko pinezka).
  private static func words(_ pin: WidgetLinePin) -> String {
    switch pin {
    case .on: return WidgetFollowCopy.unfollow
    case let .via(g): return WidgetFollowCopy.via(g)
    case .off: return WidgetFollowCopy.follow
    }
  }
}

/// Wiersz pochodzenia pod agentem (Mac docelowy): wcięty do nazwy agenta, znak sterującego Maca 22 × 18 pt, 8 pt,
/// `From <Mac>` w `value` (nazwa cięta na końcu), po prawej zegar tury albo `waiting` w `muted` (zegar zostaje cały).
/// Jest przyciskiem: klik otwiera kartę sterowania po prawej, tak jak klik w znak w pasie. Pod kursorem własne tło.
struct LineOriginRow: View {
  let origin: WidgetLineOrigin
  let run: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: run) {
      HStack(spacing: SurfaceTokens.dotToName) {
        RightSurfaceMacSign(label: origin.label, kind: origin.kind)
        Text(verbatim: origin.text).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.value).lineLimit(1)
          .truncationMode(.tail)
        Spacer(minLength: SurfaceTokens.dotToName)
        Text(verbatim: origin.value).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.muted).monospacedDigit()
          .lineLimit(1).fixedSize()
      }
      .padding(.leading, L.dot + L.gap)
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: L.row)
      .background(
        RoundedRectangle(cornerRadius: L.rowHighlightRadius, style: .continuous)
          .fill(hover ? SurfaceUI.highlight : Color.clear)
          .padding(.horizontal, -L.rowHighlightOutset))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .help("Show the turn from \(origin.mac)")
    .accessibilityLabel("\(origin.text), \(origin.value)")
  }
}

/// Maska listy „More” ponad sufit: pełna treść, dolne 12 pt wygaszone do zera.
struct MoreFade: View {
  static let height: CGFloat = 12
  let on: Bool
  /// Wysokość zaniku (lista główna przy wcięciu: 34 pt).
  var height: CGFloat = MoreFade.height

  var body: some View {
    VStack(spacing: 0) {
      Rectangle()
      if on {
        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: height)
      }
    }
  }
}

