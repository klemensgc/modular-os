// Glauka-pet — widoki (R3 W2, G1; kontrakt R3 §11.2): cała sowa z arkusza peta demona (klatki wycięte
// raz, `GlaukaSheet`), obok niej kapsuła rozmowy (`GlaukaCapsuleView`, MINIMAL-A §8.1), pod sową dymek. Klatki rysuje warstwa Core
// Animation z jednym budzikiem na klatkę (≤ 8 kl./s), tylko gdy sowa jest na wierzchu; schowana = zero budzików.
// Sen: stała klatka z zamkniętymi oczami + oddech warstwy (jak `SleepingGlauka` w skrzydle). Bez arkusza (stary
// demon, brak peta) — medalion Glauki bez animacji. Autopilot etap 1 (F2-APP, projekt §3, makiety 01–02): sowa pływa;
// najechanie = pigułka Talk · Type · Hide (Look ⌥V gotowe, ukryte flagą do fali 3), rozwijana w stronę z miejscem
// (lustro przy krawędzi); pod polem słuchania linia podpowiedzi; dymek pod sową albo nad nią; prawy klik = menu.
// Schowanie: treść gaśnie i maleje ku górze, panel leci do pasa (`GlaukaPetController`).
import AppKit
import MOCore
import SwiftUI

// MARK: - arkusz

/// Klatki Glauki wycięte z arkusza demona i przeskalowane do rozmiaru sowy (@2x), raz na uruchomienie.
final class GlaukaSheet {
  /// Komórka (row*100+col) → obraz 2× rozmiaru sowy.
  let cells: [Int: CGImage]
  let rows: Int

  init(cells: [Int: CGImage], rows: Int) {
    self.cells = cells
    self.rows = rows
  }

  func image(_ f: GlaukaFrame) -> CGImage? { cells[f.row * 100 + f.col] ?? cells[0] }

  /// Arkusz z bajtów (WebP/PNG przez ImageIO); nil = nie obraz albo za mało wierszy.
  static func make(from data: Data, pixelWidth: Int) -> GlaukaSheet? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
          let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let rows = GlaukaAtlas.rows(sheetWidth: sheet.width, sheetHeight: sheet.height)
    guard rows >= 8 else { return nil }
    let pw = pixelWidth
    let ph = Int((Double(pw) * Double(GlaukaAtlas.cellHeight) / Double(GlaukaAtlas.cellWidth)).rounded())
    var cells: [Int: CGImage] = [:]
    for f in GlaukaAtlas.usedCells(rows: rows) where f.row < rows {
      let r = GlaukaAtlas.cell(row: f.row, col: f.col, sheetWidth: sheet.width)
      guard let cut = sheet.cropping(to: r),
            let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
      ctx.interpolationQuality = .high
      ctx.draw(cut, in: CGRect(x: 0, y: 0, width: pw, height: ph))
      if let img = ctx.makeImage() { cells[f.row * 100 + f.col] = img }
    }
    return cells.isEmpty ? nil : GlaukaSheet(cells: cells, rows: rows)
  }
}

// MARK: - sowa

enum GlaukaPetLayout {
  /// Cała sowa (MINIMAL-A D4: 40 × 43 pt; było 64 × 69).
  static let owl = CGSize(width: 52, height: 56)
  /// Odstęp sowy od dolnej krawędzi pasa (sowa schodzi 46 pt pod pas).
  static let top: CGFloat = 3
  /// Kapsuła stoi 6 pt od sowy.
  static let capsuleGap: CGFloat = 6
  /// Margines panelu po stronie sowy.
  static let panelMargin: CGFloat = 4
  /// Szerokość panelu (F2-APP): sowa na środku, po obu stronach odstęp + najszersze pole (360 pt z doradcą),
  /// marginesy — treść rozwija się w stronę z miejscem bez przesuwania sowy.
  static var panelWidth: CGFloat { GlaukaFloatPanelGeometry.width }
  /// Dymek z propozycjami (odbiorcy i treść każdej wiadomości) potrzebuje miejsca pod sową i nad kapsułą.
  static let panelHeight: CGFloat = 580
  /// Runda 3 (poprawka 8): dymek odpowiedzi 348 pt.
  static let bubbleWidth: CGFloat = 348
  /// Zerknięcie (peek): mniejsza sowa bez dymka.
  static let peekScale: CGFloat = 0.72
}

/// Sowa: klatki nastroju z arkusza albo medalion. `running` = wolno odtwarzać klatki (out/peek).
struct GlaukaSpriteView: NSViewRepresentable {
  let sheet: GlaukaSheet?
  let mood: GlaukaMood
  let running: Bool

  func makeNSView(context: Context) -> SpriteView { SpriteView(frame: .zero) }

  func updateNSView(_ v: SpriteView, context: Context) {
    v.update(sheet: sheet, mood: mood, running: running)
  }

  final class SpriteView: NSView {
    private let face = CALayer()
    private var sheet: GlaukaSheet?
    private var mood: GlaukaMood = .calm
    private var running = false
    private var frames: [GlaukaFrame] = []
    private var index = 0
    private var timer: Timer?

    override init(frame: NSRect) {
      super.init(frame: frame)
      wantsLayer = true
      layer?.masksToBounds = false
      face.contentsGravity = .resizeAspect
      face.magnificationFilter = .linear
      layer?.addSublayer(face)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }    // kliknięcia bierze SwiftUI nad warstwą

    override func layout() {
      super.layout()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layoutFace()
      CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
      super.viewDidChangeBackingProperties()
      face.contentsScale = window?.backingScaleFactor ?? 2
    }

    /// Arkusz: cała ramka sowy. Medalion (bez arkusza): kwadrat na środku ramki, przycięty do koła.
    private func layoutFace() {
      if face.masksToBounds {
        let d = min(bounds.width, bounds.height)
        face.frame = CGRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d)
        face.cornerRadius = d / 2
      } else {
        face.frame = bounds
      }
    }

    func update(sheet s: GlaukaSheet?, mood m: GlaukaMood, running r: Bool) {
      // Pierwsze wywołanie zawsze rysuje (spokojna sowa bez arkusza = medalion; wcześniej zostawała pusta warstwa).
      let changed = s !== sheet || m != mood || face.contents == nil
      sheet = s
      mood = m
      if changed {
        frames = GlaukaAtlas.frames(for: m, rows: s?.rows ?? GlaukaAtlas.rowsV2)
        index = 0
        show()
        breathe(m == .sleeping && r)
      }
      if r != running || changed {
        running = r
        schedule()
        if !changed { breathe(m == .sleeping && r) }
      }
    }

    private func show() {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      if let s = sheet, !frames.isEmpty {
        face.contents = s.image(frames[min(index, frames.count - 1)])
        face.masksToBounds = false
        face.cornerRadius = 0
        layoutFace()
      } else {
        // Bez arkusza: medalion (kwadratowy JPEG na białym tle) w kółku, jak medalion w liście — przewodnik i widget
        // nowej osoby pokazują go, zanim arkusz się pobierze.
        face.contents = GlaukaMedallion.calm.flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        face.masksToBounds = true
        layoutFace()
      }
      CATransaction.commit()
    }

    /// Jeden budzik na klatkę; brak arkusza, jedna klatka albo schowana sowa = brak budzika.
    private func schedule() {
      timer?.invalidate()
      timer = nil
      guard running, sheet != nil, frames.count > 1 else { return }
      let f = frames[index % frames.count]
      let t = Timer(timeInterval: Double(f.ms) / 1000, repeats: false) { [weak self] _ in
        guard let self else { return }
        // Nastrój jednorazowy (macha, nastroszona) stoi na ostatniej klatce, aż kontroler zmieni nastrój.
        if GlaukaAtlas.playsOnce(self.mood) && self.index + 1 >= self.frames.count { self.timer = nil; return }
        self.index = (self.index + 1) % self.frames.count
        self.show()
        self.schedule()
      }
      RunLoop.main.add(t, forMode: .common)
      timer = t
    }

    /// Oddech snu: skala 0,95 ↔ 1, okres 4 s, tylko na wierzchu.
    private func breathe(_ on: Bool) {
      guard on else { face.removeAnimation(forKey: "breath"); return }
      let a = CABasicAnimation(keyPath: "transform.scale")
      a.fromValue = 0.95
      a.toValue = 1
      a.duration = 2
      a.autoreverses = true
      a.repeatCount = .infinity
      a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      face.add(a, forKey: "breath")
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window == nil { timer?.invalidate(); timer = nil } else { schedule() }
    }
  }
}

// MARK: - stan widoku i korzeń panelu

/// Wszystko, co rysuje panel peta (pisze `GlaukaPetController`, wątek główny).
final class GlaukaPetStore: ObservableObject {
  @Published var visibility: GlaukaVisibility = .hidden
  @Published var mood: GlaukaMood = .calm
  @Published var sheet: GlaukaSheet?
  @Published var conversation = GlaukaConversation()
  /// Zdanie Glauki bez rozmowy (wynik skrótu, odmowa Look).
  @Published var bubble: String?
  /// Poziomy głosu do fali w trakcie nagrania (0…1).
  @Published var levels: [Double] = []
  /// Środek sowy w układzie panelu (x); `mirrored` = pigułka i pole po lewej od sowy (prawa krawędź ekranu).
  @Published var owlX: CGFloat = GlaukaPetLayout.panelWidth / 2
  @Published var mirrored = false
  /// F2-APP: górna krawędź sowy w panelu (y w dół) i dymek nad sową (dolna krawędź ekranu).
  @Published var owlTop: CGFloat = GlaukaPetLayout.panelMargin
  @Published var bubbleAbove = false
  /// Pas panelu (y w dół), który leży na widocznej części ekranu: powierzchnie po lewej nie wychodzą poza niego.
  @Published var visibleTop: CGFloat = 0
  @Published var visibleBottom: CGFloat = GlaukaPetLayout.panelHeight
  /// Kursor nad sową albo pigułką (pigułka Talk · Type · Hide przy zamkniętej rozmowie).
  @Published var hovering = false
  /// Sowę właśnie przeciągasz (bez pigułki i podpowiedzi).
  @Published var dragging = false
  /// Glauka mówi odpowiedź (głośnik w dymku pokazuje „mówi”).
  @Published var speaking = false
  /// Transkrypcja na żywo w trakcie nagrania („Listening: …ostatnie słowa”).
  @Published var heard: String?
  /// Zegar do odliczania zgody (takt 250 ms przy otwartej rozmowie).
  @Published var now: Double = 0
  /// „Look at my screen” w menu prawego kliku (§16.2: zawsze, kliknięciem).
  @Published var lookAvailable = false
  /// Brak Claude Code na tym Macu (`commander.plannerAvailable == false`): sowa zostaje, pigułka mówi „needs Claude”.
  @Published var needsClaude = false
  /// Skrót Write z ustawień do podpowiedzi („⌃⌥G”); nil = skrót Off (samo „Write”).
  @Published var writeKey: String? = GlaukaHotkey.writeDefault.display
  /// Runda 3 (§5.3): powierzchnia rozmowy po lewej od postaci — szerokość i tryb „pod postacią” (`GlaukaSurface.fit`).
  @Published var surfaceWidth: CGFloat = GlaukaSurface.maxWidth
  @Published var surfaceBelow = false
  /// Miejsce od lewej krawędzi ekranu do postaci (pod postacią powierzchnia nie wychodzi poza ekran).
  @Published var surfaceRoom: CGFloat = .infinity
  /// Włączeni doradcy (stan `ready`) do „Ask an advisor ›” w menu prawego kliku (WP-SUPERAGENT-CC §16.2).
  @Published var advisors: [Advisor] = []
}

struct GlaukaPetActions {
  /// Klik w postać: pole pisania przy postaci (jak „Write”).
  var tapFigure: () -> Void = {}
  var pencil: () -> Void = {}
  var wave: () -> Void = {}
  var submit: () -> Void = {}
  var setDraft: (String) -> Void = { _ in }
  var close: () -> Void = {}
  /// „esc stop” w trakcie „Thinking…”: pytanie przerwane, rozmowa zostaje.
  var stop: () -> Void = {}
  /// WP-GLAUKA-ROZMOWA §9: akcja z rozmowy („Open”), „Cancel” odliczania, głośnik, „New chat”, historia „‹ ›”.
  var tapSuggestion: (String) -> Void = { _ in }
  var cancelCountdown: () -> Void = {}
  var toggleMute: () -> Void = {}
  var newChat: () -> Void = {}
  var previous: () -> Void = {}
  var next: () -> Void = {}
  /// Przełącznik PL/EN w polu słuchania (autopilot etap 1).
  var toggleLang: () -> Void = {}
  /// F2-APP: pigułka najechania i menu prawego kliku.
  var talk: () -> Void = {}
  var type: () -> Void = {}
  /// „Look at my screen” w menu sowy i oko w kapsule (§16.2: jedyne wejścia Look).
  var look: () -> Void = {}
  var eye: () -> Void = {}
  /// „Ask an advisor ›” w menu sowy: id doradcy (§16.2).
  var askAdvisor: (String) -> Void = { _ in }
  var hide: () -> Void = {}
  /// F4-APP: „Agent Gallery…” w menu prawego kliku.
  var openDesk: () -> Void = {}
  /// Przeciąganie sowy: `true` = trwa, `false` = puszczona (miejsce liczy sterownik z położenia kursora).
  var drag: (Bool) -> Void = { _ in }
  /// Ramka treści (sowa + dymek + kapsuła) w układzie panelu (y w dół) — do przepuszczania kliknięć.
  var contentFrame: (CGRect) -> Void = { _ in }
  /// „Install Claude Code” przy stanie „Needs Claude” (Set Up › Connect your agents).
  var installClaude: () -> Void = {}
}

private struct GlaukaContentFrameKey: PreferenceKey {
  static var defaultValue: CGRect = .zero
  static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
    let n = nextValue()
    value = value == .zero ? n : (n == .zero ? value : value.union(n))
  }
}

struct GlaukaPetRoot: View {
  @ObservedObject var store: GlaukaPetStore
  var actions: GlaukaPetActions
  var lookActions = GlaukaLookActions()
  /// Look z kliknięcia stoi na lewej powierzchni (zrzut w toku, pytanie o sekret).
  @ObservedObject var loop: GlaukaLookStore = WidgetR3Bridge.shared.glaukaLook
  @ObservedObject var voice: WidgetVoice = .shared
  /// Szkic do agenta na innym Twoim Macu (tylko przy włączonym Multiplayerze; bez niego `shown` jest nil).
  @ObservedObject var own: OwnDraftStore = .shared
  /// Lista po prawej z fokusem: szkic po lewej go wtedy nie ma (fokus jednej powierzchni naraz).
  @ObservedObject var right: RightSurfaceStore = .shared
  /// Karta agenta (`What Glauka knows`): zastępuje rozmowę na tej samej powierzchni; `esc` wraca do rozmowy, a nowa
  /// rozmowa, pytanie, odpowiedź, szkic albo schowanie Glauki zamyka kartę (`AgentCardSurface.yields`).
  @ObservedObject var agentCard: AgentCardStore = .shared
  var animate = true

  private var shown: Bool { store.visibility != .hidden }
  private var bubbleText: String? {
    store.conversation.isOpen ? nil : store.bubble
  }
  static let hintHeight: CGFloat = 18

  var body: some View {
    let c = store.conversation
    let L = GlaukaPetLayout.self
    let owlLeft = store.owlX - L.owl.width / 2
    let midY = store.owlTop + (L.owl.height - GlaukaCapsuleStyle.height) / 2
    let pill = !c.isOpen && store.hovering && !store.dragging
    ZStack(alignment: .topLeading) {
      owl.offset(x: owlLeft, y: store.owlTop)
      if pill {
        // Runda 3 (K1): pigułka zawsze po lewej stronie postaci, 6 pt od niej, wyśrodkowana w pionie.
        GlaukaFloatPill(items: GlaukaFloatFlags.pill(look: store.lookAvailable, needsClaude: store.needsClaude),
                        writeKey: store.writeKey, actions: actions)
          .background(frameReader)
          .frame(width: L.panelWidth, alignment: .trailing)
          .offset(x: owlLeft - GlaukaFloatPill.gapToOwl - L.panelWidth, y: midY)
          .transition(.opacity)
      }
      let loopUp = GlaukaLoopRows.active(loop)
      let reply = c.isOpen || loopUp ? nil : voice.bubble.state
      // Szkic do innego Maca tylko przy włączonej postaci (bez niej stoi po prawej i tam ma klawiaturę).
      let mine = c.isOpen || loopUp || !OwnDraftStore.drawsLeft ? nil : own.shown
      let ownActions = own.actions(speak: actions.talk, glauka: actions.pencil)
      if agentCard.isOpen || c.isOpen || loopUp || reply != nil || mine != nil || (bubbleText != nil && !pill) {
        // Rozmowa na jednej czarnej powierzchni PO LEWEJ od postaci (przy ciasnym ekranie pod
        // postacią, prawe krawędzie równo); bez kapsuły i dymku przy sowie.
        let w = store.surfaceWidth
        let sx = GlaukaSurface.x(owlLeft: owlLeft, width: w, below: store.surfaceBelow, room: store.surfaceRoom)
        let surface = Group {
          if agentCard.isOpen {
            AgentCardSurfaceView(store: agentCard, width: w)
          } else if c.isOpen || loopUp {
            GlaukaConversationSurface(conversation: c, levels: store.levels, heard: store.heard, speaking: store.speaking,
                                      now: store.now, width: w, actions: actions, loop: loop, loopActions: lookActions)
          } else if let r = reply {
            GlaukaReplySurface(state: r, now: voice.now, width: w,
                               onUndo: { voice.undoClose() }, onConfirm: { id in voice.confirmCard(agentId: id) },
                               onCancel: { if r.card != nil { voice.cancelCard() } else { voice.dismissBubble() } },
                               onPark: { voice.parkCard() }, onOpen: { voice.openCard() },
                               onTell: { t, _ in voice.tellGlauka(t) },
                               onCopy: { t in NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string) },
                               onSpeak: actions.talk, onInstall: actions.installClaude, speaking: store.speaking,
                               muted: c.muted, onMute: actions.toggleMute,
                               own: mine?.draft, ownLines: mine?.lines ?? [], ownActions: ownActions)
          } else if let m = mine {
            GlaukaOwnDraftSurface(draft: m.draft, lines: m.lines, width: w, actions: ownActions)
          } else if let b = bubbleText {
            GlaukaSaysBubble(text: b, width: w)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(frameReader)
        let slot = surfaceSlot
        surface
          .frame(width: w, height: slot.height, alignment: slot.alignBottom ? .bottom : .top)
          .offset(x: sx, y: slot.y)
          .transition(.opacity.combined(with: .offset(x: 12)))
      }
    }
    .frame(width: L.panelWidth, height: L.panelHeight, alignment: .topLeading)
    .opacity(shown ? 1 : 0)
    .scaleEffect(shown ? 1 : 0.6, anchor: UnitPoint(x: store.owlX / L.panelWidth, y: store.owlTop / L.panelHeight))
    .animation(animate ? .easeOut(duration: GlaukaFloatFlags.returnDuration) : nil, value: shown)
    .animation(animate ? .easeOut(duration: 0.18) : nil, value: c.phase)
    .animation(animate ? .easeOut(duration: 0.15) : nil, value: pill)
    .onPreferenceChange(GlaukaContentFrameKey.self) { actions.contentFrame($0) }
    // Schowana postać zostaje w oknie przezroczysta: maska szkicu do innego Maca liczy przerwę od pokazania.
    .onChange(of: shown) { _, s in own.screen(s) }
    .onChange(of: AgentCardMark(conversation: c, loop: GlaukaLoopRows.active(loop), shown: shown)) { old, new in
      if agentCard.isOpen, AgentCardSurface.yields(from: old, to: new) { agentCard.close() }
    }
    .environment(\.surfaceFocusElsewhere, right.surface.focused)
    .environment(\.colorScheme, .dark)
  }

  /// Pionowe miejsce lewej powierzchni (rozmowa, odpowiedź, szkic, karta doradcy) w panelu postaci.
  private var surfaceSlot: (y: CGFloat, height: CGFloat, alignBottom: Bool) {
    let s = GlaukaSurface.slot(owlTop: store.owlTop, owlHeight: GlaukaPetLayout.owl.height,
                               panelHeight: GlaukaPetLayout.panelHeight, below: store.surfaceBelow, above: store.bubbleAbove)
    // Panel bywa wyższy niż miejsce na ekranie (pasek menu, krawędź): miejsce kończy się na widocznym pasie.
    let top = max(s.y, store.visibleTop), bottom = min(s.y + s.height, store.visibleBottom)
    return (top, max(0, bottom - top), s.alignBottom)
  }

  private var frameReaderAt: some View { frameReader }

  /// Linia podpowiedzi 12 pt w `tx2`, 4 pt pod polem, wyrównana do tekstu pola (szlif Z11e).
  private func hintText(_ t: String) -> some View {
    Text(verbatim: t).font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.tx2)
      .lineLimit(1).fixedSize()
      .padding(.leading, GlaukaCapsuleStyle.textInset)
      .frame(width: GlaukaCapsuleStyle.fieldWidth, height: GlaukaPetRoot.hintHeight - 4, alignment: .leading)
  }

  private var owl: some View {
    GlaukaSpriteView(sheet: store.sheet, mood: store.mood, running: shown)
      .frame(width: GlaukaPetLayout.owl.width, height: GlaukaPetLayout.owl.height)
      // Runda 3: obwódka świetlna (dwie warstwy bieli, promień 0,6 pt) — ciemne postacie na czerni pasa.
      .shadow(color: .white.opacity(0.9), radius: 0.6)
      .shadow(color: .white.opacity(0.45), radius: 0.6)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
        .onChanged { _ in actions.drag(true) }
        .onEnded { _ in actions.drag(false) })
      .onTapGesture { actions.tapFigure() }
      .contextMenu {
        ForEach(Array(GlaukaFloatFlags.menu(muted: store.conversation.muted, look: store.lookAvailable).enumerated()),
                id: \.offset) { _, item in
          Button {
            switch item {
            case .talk: actions.talk()
            case .look: actions.look()
            case .openDesk: actions.openDesk()
            case .muteVoice: actions.toggleMute()
            case .hide: actions.hide()
            }
          } label: {
            if case let .muteVoice(on) = item, on { Label(item.title, systemImage: "checkmark") } else { Text(item.title) }
          }
          .disabled(!item.enabled(needsClaude: store.needsClaude))
          // §16.2: „Ask an advisor ›” zaraz po „Look at my screen” (tylko gdy jest włączony doradca).
          if case .look = item, !store.advisors.isEmpty {
            Menu(GlaukaFloatFlags.askAdvisorTitle) {
              ForEach(store.advisors, id: \.id) { a in
                Button(a.name) { actions.askAdvisor(a.id) }
              }
            }
            .disabled(store.needsClaude)
          }
        }
      }
      .background(frameReader)
      .help("Click to write to Glauka · right-click for more · drag to move")
      .accessibilityElement()
      .accessibilityLabel("Glauka")
      .accessibilityHint("Opens the field to write to Glauka")
      .accessibilityAddTraits(.isButton)
  }

  private var frameReader: some View {
    GeometryReader { g in
      Color.clear.preference(key: GlaukaContentFrameKey.self, value: g.frame(in: .named("petRoot")))
    }
  }
}

/// Pigułka najechania (makieta 01, szlif Z4c): ikona + słowo (Talk · Type · Look ⌥V), pionowa kreska i szewron
/// chowania. Pierwszy segment podświetlony; obrys jednym konturem.
struct GlaukaFloatPill: View {
  let items: [GlaukaFloatPillItem]
  /// Skrót Write z ustawień (nil = Off: podpowiedź bez skrótu).
  var writeKey: String? = GlaukaHotkey.writeDefault.display
  let actions: GlaukaPetActions

  /// Runda 3 (poprawka 7): segment 28 pt, wnętrze pigułki 4 pt (36 = 28 + 2 × 4).
  static let segmentHeight: CGFloat = 28
  static let inset: CGFloat = 4

  /// Runda 3 (K1): przycisk 38 × 28 pt, odstęp 2 pt, pigułka 86 × 36 pt; czerń jak skorupa, bez obrysu i kreski.
  static let button = CGSize(width: 38, height: 28)
  static let width: CGFloat = 86
  static let gapToOwl: CGFloat = 6
  @State private var hot: GlaukaFloatPillItem?

  var body: some View {
    HStack(spacing: 2) {
      ForEach(items, id: \.self) { item in
        Button { run(item) } label: {
          Group {
            if item == .needsClaude {
              // Napis zamiast ikony: krój i wysokość segmentu jak przyciski obok.
              Text(verbatim: item.word).font(WidgetUI.sans(12)).foregroundStyle(WidgetUI.tx2).lineLimit(1).fixedSize()
                .padding(.horizontal, 10)
                .frame(height: Self.button.height)
            } else {
              GlaukaPillIcon(item: item)
                .frame(width: 14, height: 14)
                .foregroundStyle(WidgetUI.tx)
                .frame(width: Self.button.width, height: Self.button.height)
            }
          }
            .background(RoundedRectangle(cornerRadius: Self.button.height / 2, style: .circular)
              .fill(Color.white.opacity(hot == item ? 0.14 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hot = $0 ? item : (hot == item ? nil : hot) }
        .help(item == .type ? GlaukaHotkey.writeHelp(writeKey) : item.word)
        .accessibilityLabel(item.word)
      }
    }
    .padding(.horizontal, GlaukaFloatPill.inset)
    .frame(height: GlaukaCapsuleStyle.height)
    .fixedSize()
    .background(Capsule().fill(Color.black))
  }

  private func run(_ item: GlaukaFloatPillItem) {
    switch item {
    case .talk: actions.talk()
    case .type: actions.type()
    case .look: actions.look()
    case .hide: actions.hide()
    case .needsClaude: actions.type()
    }
  }
}

/// Ikony pigułki 14 × 14 pt ze ścieżek symboli makiety (`makiety.html`: `i-wave`, `i-pen`, `i-look`, `i-hide`).
struct GlaukaPillIcon: View {
  let item: GlaukaFloatPillItem

  var body: some View {
    Canvas { g, size in
      let k = size.width / 14
      func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
      var p = Path()
      var lw: CGFloat = 1.3
      switch item {
      case .talk:
        lw = 1.5
        for (x, a, b) in [(2.0, 5.5, 8.5), (4.5, 3.5, 10.5), (7.0, 1.5, 12.5), (9.5, 4.0, 10.0), (12.0, 5.5, 8.5)] as [(CGFloat, CGFloat, CGFloat)] {
          p.move(to: pt(x, a)); p.addLine(to: pt(x, b))
        }
      case .type:
        // M6 2.5H3.3A1.3 1.3 0 0 0 2 3.8v6.9A1.3 1.3 0 0 0 3.3 12h6.9a1.3 1.3 0 0 0 1.3-1.3V8
        p.move(to: pt(6, 2.5)); p.addLine(to: pt(3.3, 2.5))
        p.addQuadCurve(to: pt(2, 3.8), control: pt(2, 2.5))
        p.addLine(to: pt(2, 10.7))
        p.addQuadCurve(to: pt(3.3, 12), control: pt(2, 12))
        p.addLine(to: pt(10.2, 12))
        p.addQuadCurve(to: pt(11.5, 10.7), control: pt(11.5, 12))
        p.addLine(to: pt(11.5, 8))
        // M10.3 1.8l1.9 1.9L7.5 8.4l-2.4.5.5-2.4z
        p.move(to: pt(10.3, 1.8)); p.addLine(to: pt(12.2, 3.7)); p.addLine(to: pt(7.5, 8.4))
        p.addLine(to: pt(5.1, 8.9)); p.addLine(to: pt(5.6, 6.5)); p.closeSubpath()
      case .look:
        p.move(to: pt(1.5, 4.5)); p.addLine(to: pt(1.5, 2.5)); p.addQuadCurve(to: pt(2.5, 1.5), control: pt(1.5, 1.5)); p.addLine(to: pt(4.5, 1.5))
        p.move(to: pt(9.5, 1.5)); p.addLine(to: pt(11.5, 1.5)); p.addQuadCurve(to: pt(12.5, 2.5), control: pt(12.5, 1.5)); p.addLine(to: pt(12.5, 4.5))
        p.move(to: pt(12.5, 9.5)); p.addLine(to: pt(12.5, 11.5)); p.addQuadCurve(to: pt(11.5, 12.5), control: pt(12.5, 12.5)); p.addLine(to: pt(9.5, 12.5))
        p.move(to: pt(4.5, 12.5)); p.addLine(to: pt(2.5, 12.5)); p.addQuadCurve(to: pt(1.5, 11.5), control: pt(1.5, 12.5)); p.addLine(to: pt(1.5, 9.5))
        g.fill(Path(ellipseIn: CGRect(x: 5.3 * k, y: 5.3 * k, width: 3.4 * k, height: 3.4 * k)), with: .foreground)
      case .hide:
        lw = 1.4
        p.move(to: pt(3, 4.5)); p.addLine(to: pt(7, 8.5)); p.addLine(to: pt(11, 4.5))
        p.move(to: pt(3, 11)); p.addLine(to: pt(11, 11))
      case .needsClaude:
        break
      }
      g.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: lw * k, lineCap: .round, lineJoin: .round))
    }
    .accessibilityHidden(true)
  }
}

/// Runda 3 (K3): przejście postaci 180 ms (opadanie i wschodzenie o 6 pt); przy Reduce Motion przenikanie 120 ms.
enum GlaukaFigureTransition {
  static let seconds = 0.18
  static let reducedSeconds = 0.12
  static let drop: CGFloat = 6
  static func make(reduceMotion: Bool) -> AnyTransition {
    reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: drop)),
                                          removal: .opacity.combined(with: .offset(y: drop)))
  }
}
