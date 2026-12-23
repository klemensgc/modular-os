// Prawa powierzchnia pod wcięciem: jedno okno za prawą krawędzią skorupy z listą agentów wybranego Twojego Maca
// (wybór adresata szkicu po lewej), z podglądem pracy agenta tam (`RightSurfaceLiveView`) albo, na Macu docelowym,
// z kartą sterowania (`RightSurfaceControlCard`); jedna rzecz naraz (`RightContent.pick`). Modele, położenie i odczyty:
// `RightSurface` i `OwnLive` (MOCore). Tu tylko okno, wiersze, klawisze i spięcie z szkicem (`OwnDraftStore`).
// Szkic do agenta na innym Macu stoi tu tylko przy wyłączonej postaci sowy (`RightSurfaceDraftView`): bez postaci nie
// byłoby gdzie pisać. Z postacią rysuje go lewa powierzchnia i nigdy oba miejsca naraz.
//
// Fokus ma jedna powierzchnia naraz: prawa dostaje go, gdy jej okno staje się kluczowe, i oddaje razem z nim. Bez
// dodatku Other Macs okno nie powstaje i nic nie jest odpytywane.
import AppKit
import Combine
import MOCore
import SwiftUI

// MARK: - stan w aplikacji

/// Prawa powierzchnia na kliencie tras usługi w procesie aplikacji (ten sam klient co panel i szkic). Takt raz
/// na sekundę tylko wtedy, gdy powierzchnia stoi. Wątek główny.
final class RightSurfaceStore: ObservableObject {
  static let shared = RightSurfaceStore()

  @Published private(set) var surface = RightSurface()
  /// Podgląd pracy agenta na innym Macu (po `↵` albo po kliku w linię w rozmowie).
  @Published private(set) var live: OwnLive?
  /// Chwila rysunku (zegar, odliczanie, czas bez kontaktu): odświeżana co sekundę, dopóki coś stoi.
  @Published private(set) var now = Date().timeIntervalSince1970 * 1000
  /// Wołane po każdej zmianie (położenie okna).
  var changed: () -> Void = {}
  let driver: RightSurfaceDriver
  let liveDriver: OwnLiveDriver
  /// Znaki Twoich Maków w pasie: odczyty co 30 s, co 10 s przy otwartej powierzchni.
  let band: OwnBandDriver
  /// Mac docelowy: ślady z `/api/agents` i karta sterowania.
  let control: OwnControlDriver
  @Published private(set) var controlModel = OwnControl()
  private var timer: Timer?
  /// Takt znaków w pasie (co sekundę) przy włączonym dodatku Other Macs; rusza też po włączeniu dodatku w czasie
  /// działania (`pluginChanged`), bez restartu aplikacji.
  private(set) lazy var bandClock = RightBandClock(isOn: { Plugins.standard.isOn(.otherMacs) },
                                                   tick: { [weak self] in self?.bandTick() })
  private var desk: AnyCancellable?
  var content: RightContent {
    RightContent.pick(list: surface, live: live, control: controlModel.open != nil, draft: draftShown)
  }

  /// Szkic do innego Maca stoi po prawej: postać Glauki wyłączona (inaczej rysuje go lewa powierzchnia).
  static var draftHere: Bool { !WidgetSettingsStore.app.value.glaukaCharacter }

  /// Szkic stoi po prawej teraz: jest, jego wysyłka nie jest w drodze (wtedy stoi podgląd) i Other Macs jest włączone.
  var draftShown: Bool {
    guard Self.draftHere, let d = OwnDraftStore.shared.driver.desk.draft, !d.sending else { return false }
    return OwnDraftStore.multiplayerOn()
  }

  /// Szkic po prawej chce klawiatury (wybór adresata, „Ask for context”, „Send another”); gaśnie, gdy okno odda klawiaturę
  /// przy stojącym szkicu (klik gdzie indziej).
  @Published var draftWantsKey = false
  /// Wysokość szkicu zmierzona przez widok (okno idzie za nią).
  @Published private(set) var draftHeight: CGFloat = SurfaceTokens.rowHeight * 4

  private init() {
    let client = MultiplayerClient(transport: LocalMultiplayerTransport(port: { AppConfig.paths.port }))
    let clock = { Date().timeIntervalSince1970 * 1000 }
    driver = RightSurfaceDriver(client: client, isOn: { OwnDraftStore.multiplayerOn() }, clock: clock)
    liveDriver = OwnLiveDriver(client: client, own: OwnDraftStore.shared.driver, isOn: { OwnDraftStore.multiplayerOn() },
                               clock: clock, copy: { s in
                                 NSPasteboard.general.clearContents()
                                 NSPasteboard.general.setString(s, forType: .string)
                               })
    // Ponowny odczyt pęku po geście (Enter w polu wątku, okno pęku): znaki Maków przeczekują zamiast mrugać.
    let holding = { MultiplayerWiring.shared.controller.inboxHolds }
    band = OwnBandDriver(client: client, isOn: { OwnDraftStore.multiplayerOn() }, holding: holding, clock: clock)
    control = OwnControlDriver(client: client, isOn: { OwnDraftStore.multiplayerOn() }, clock: clock)
    control.changed = { [weak self] in self?.controlChanged() }
    // `open terminal` przy stopie bez potwierdzenia: terminal agenta tutaj.
    control.terminal = { id in WidgetController.shared.focusAgent(id, ackKey: nil) }
    driver.changed = { [weak self] in self?.sync() }
    liveDriver.changed = { [weak self] in self?.sync() }
    band.changed = { [weak self] in self?.bandSync() }
    // `↵ send another`, `↵ send again` i `esc` przy szkicu: klawiatura wraca na szkic (lewa powierzchnia albo, bez
    // postaci Glauki, ta sama prawa).
    liveDriver.left = { RightSurfaceStore.shared.focusDraft() }
    // `↵ pick`, „Ask for context”, `esc back` i klawiatura listy idą do szkicu jedną trasą z MOCore.
    RightSurfaceLink.wire(driver, to: OwnDraftStore.shared.driver, left: { RightSurfaceStore.shared.focusDraft() })
    // Włączenie albo wyłączenie postaci przenosi szkic między stronami.
    _ = WidgetSettingsStore.app.observe { [weak self] _ in DispatchQueue.main.async { self?.changed() } }
  }

  /// Klawiatura na szkic: przy postaci Glauki jej powierzchnia (jak dotąd), bez niej szkic po prawej.
  func focusDraft() {
    guard Self.draftHere else { OwnDraftStore.shared.onFocus(); return }
    // Stan szkicu od razu (bez czekania na publikację magazynu), żeby okno nie znikało między listą a szkicem.
    deskChanged(OwnDraftStore.shared.driver.desk)
    draftWantsKey = true
    changed()
  }

  func draftMeasured(_ h: CGFloat) {
    let v = min(SurfaceTokens.maxHeight, max(SurfaceTokens.rowHeight, h.rounded(.up)))
    guard abs(v - draftHeight) >= 0.5 else { return }
    draftHeight = v
    changed()
  }

  /// Szkic po lewej mówi, czyj wiersz ma pierścień i którego Maca rozwinąć; odpowiedzi do otwarcia dają zielone
  /// kropki. Raz, przy spięciu aplikacji.
  func install() {
    guard desk == nil else { return }
    // Liczba Twoich Maków dla menu pasa (tylko przy włączonym dodatku).
    driver.probe()
    // Znaki w pasie: takt co sekundę, odczyt dopiero po swoim czasie; bez dodatku Other Macs taktu nie ma i nic
    // nie jest czytane.
    bandClock.sync()
    desk = OwnDraftStore.shared.$desk.sink { [weak self] d in
      DispatchQueue.main.async { self?.deskChanged(d) }
    }
  }

  /// Dodatek Other Macs włączony albo wyłączony w Settings › Plugins: takt znaków rusza albo staje od razu. Przed spięciem aplikacji (`install`) nic nie robi.
  func pluginChanged() {
    guard desk != nil else { return }
    bandClock.sync()
  }

  private func deskChanged(_ d: OwnDesk) {
    // Szkic z wysyłką w drodze nie wybiera już adresata: po prawej stoi wtedy podgląd tej wysyłki.
    let picking = d.draft.flatMap { $0.sending ? nil : $0.addressee }
    driver.draft(OwnDraftStore.multiplayerOn() ? picking : nil)
    driver.setDone(Set(d.lines.filter { $0.final && $0.word.hasPrefix("answer") }.map(\.addressee.sid)))
    liveDriver.desk(d)
    bandSync()
  }

  /// Mac, którego powierzchnia stoi teraz po prawej (obrys jego znaku).
  var openPeer: String? {
    switch content {
    case .list: return surface.current?.peerId
    case .live: return live?.addressee.peerId
    case .control: return controlModel.open.flatMap { controlModel.cards[$0]?.peerId }
    case .draft: return OwnDraftStore.shared.driver.desk.draft?.addressee.peerId
    case .none: return nil
    }
  }

  private func bandTick() {
    band.tick(open: content != .none)
    control.tick()
  }

  /// Komórki znaków do pasa (z kropką przy Macu, który steruje agentem tutaj); widget przelicza się tylko przy zmianie.
  private func bandSync() {
    WidgetController.shared.setMacCells(band.cells(desk: OwnDraftStore.shared.driver.desk, openPeer: openPeer,
                                                   control: controlModel.marks))
  }

  /// Wiersze pochodzenia do listy w skorupie (etykieta i rodzaj znaku z pasa).
  func origins() -> [String: WidgetLineOrigin] {
    controlModel.origins(cells: band.cells(desk: nil, openPeer: nil), now: Date().timeIntervalSince1970 * 1000)
  }

  private func controlChanged() {
    controlModel = control.model
    sync()
    WidgetController.shared.trailsChanged()
  }

  private func sync() {
    surface = driver.surface
    live = liveDriver.live
    now = Date().timeIntervalSince1970 * 1000
    let stands = surface.visible || live != nil || controlModel.open != nil
    if stands, timer == nil {
      timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
        self?.driver.tick()
        self?.liveDriver.tick()
      }
    } else if !stands, let t = timer {
      t.invalidate()
      timer = nil
    }
    bandSync()
    changed()
  }
}

/// Takt co sekundę, który stoi wtedy i tylko wtedy, gdy `isOn` (dodatek Other Macs): `sync` przy starcie i przy
/// każdej zmianie dodatku. Pierwszy takt od razu po starcie; wyłączenie zatrzymuje go bez śladu.
final class RightBandClock {
  private let isOn: () -> Bool
  private let tick: () -> Void
  private var timer: Timer?

  init(isOn: @escaping () -> Bool, tick: @escaping () -> Void) {
    self.isOn = isOn
    self.tick = tick
  }

  var running: Bool { timer != nil }

  func sync() {
    if isOn() {
      guard timer == nil else { return }
      let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
      RunLoop.main.add(t, forMode: .common)
      timer = t
      tick()
    } else {
      timer?.invalidate()
      timer = nil
    }
  }

  deinit { timer?.invalidate() }
}

// MARK: - okno

/// Okno prawej powierzchni: nieaktywujące, kluczowe tylko po to, by strzałki, ↵ i esc trafiały do listy. Ten sam
/// poziom co postać Glauki (pod skorupą widgetu).
final class RightSurfacePanel: NSPanel {
  /// Zapas okna na cień powierzchni (przesunięcie 10 pt + rozmycie 28 pt).
  static let shadowRoom = SurfaceTokens.shadowBlur + SurfaceTokens.shadowY
  /// Klawisz z okna; true = obsłużony.
  var onKey: ((NSEvent) -> Bool)?
  var onKeyStatus: ((Bool) -> Void)?
  /// Kółko myszy albo gładzik: o ile wierszy przesunąć okno listy (`RightSurfaceRoute.wheel`).
  var onWheel: ((Int) -> Void)?
  /// Kółko idzie do widoku (szkic przewija się w SwiftUI), nie do modelu listy.
  var passWheel: () -> Bool = { false }
  /// Szkic po prawej (postać Glauki wyłączona): klawisz okna (`RightDraft.route`) i fokus szkicu.
  var draftKey: ((NSEvent) -> Bool)?
  var draftFocus: ((Bool) -> Void)?
  private var wheelCarry: CGFloat = 0

  init<Root: View>(root: Root) {
    super.init(contentRect: NSRect(x: 0, y: 0, width: SurfaceTokens.width, height: 100),
               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    hidesOnDeactivate = false
    isMovable = false
    becomesKeyOnlyIfNeeded = false
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    isReleasedWhenClosed = false
    animationBehavior = .none
    contentView = RightSurfaceHostingView(rootView: root)
    level = GlaukaPetPanel.level
    GlaukaShareGuard.shared.register(self, as: .owl)
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

  override func becomeKey() {
    super.becomeKey()
    log("widget.keyboard take right")
    onKeyStatus?(true)
  }

  override func resignKey() {
    super.resignKey()
    log("widget.keyboard give right")
    onKeyStatus?(false)
  }

  override func sendEvent(_ e: NSEvent) {
    if e.type == .keyDown, onKey?(e) == true { return }
    if e.type == .scrollWheel, !passWheel() {
      if e.phase == .began { wheelCarry = 0 }
      let w = RightSurfaceRoute.wheel(carry: wheelCarry, delta: e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas)
      wheelCarry = w.carry
      if w.rows != 0 { onWheel?(w.rows) }
      return
    }
    super.sendEvent(e)
  }

  /// Okno wokół prostokąta czarnej powierzchni (układ ekranu) z zapasem na cień.
  func place(surface r: CGRect) {
    let m = Self.shadowRoom
    let f = r.insetBy(dx: -m, dy: -m)
    if frame != f { setFrame(f, display: true) }
  }

  /// Klawisze, fokus i kółko okna. Co dostaje klawiaturę, rozstrzyga to, co stoi po prawej (`content`): przy podglądzie
  /// trasa `OwnLive.route` i `OwnLiveDriver`, przy liście `RightSurfaceRoute` i `RightSurfaceDriver`. Jedno spięcie
  /// dla aplikacji i uprzęży (droga zdarzeń okna sprawdzana na prawdziwych `NSEvent`).
  func wire(content: @escaping () -> RightContent, list: RightSurfaceDriver, live: OwnLiveDriver, own: OwnDraftDriver,
            control: OwnControlDriver? = nil) {
    passWheel = { [weak self] in content() == .draft && self?.draftKey != nil }
    // Jedna powierzchnia z fokusem: sterownik zgłasza klawiaturę listy szkicowi po lewej (`RightSurfaceLink`).
    onKeyStatus = { [weak self] on in
      if content() == .draft, let f = self?.draftFocus {
        // Szkic po prawej: klawiatura okna to fokus szkicu (lista jej wtedy nie ma).
        own.listFocus(false)
        f(on)
      } else if content() == .control, let control {
        control.focus(on)
        own.listFocus(on)
      } else if content() == .live {
        live.focus(on)
        // Fokus jednej powierzchni naraz: szkic po lewej traci go razem z oknem podglądu.
        own.listFocus(on)
      } else {
        list.keyWindow(on)
      }
    }
    // Długa lista przewija się w środku: kółko przesuwa okno wierszy z modelu (tytuł, Maki i klawisze stoją).
    onWheel = { n in list.scroll(n) }
    let keyboard = RightSurfaceKeyboard(list: list.press, live: live.press, control: control?.press)
    onKey = { [weak self] e in keyboard.handle(e, content: content(), draft: self?.draftKey) }
  }
}

final class RightSurfaceHostingView<Root: View>: NSHostingView<Root> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct RightSurfaceHost: View {
  @ObservedObject var store: RightSurfaceStore
  @ObservedObject var place: RightSurfaceController.Place
  /// Szkic (tekst, maska) bez czekania na odczyt magazynu prawej powierzchni.
  @ObservedObject var own: OwnDraftStore = .shared
  var body: some View {
    Group {
      if store.content == .draft, let d = own.desk.draft {
        RightSurfaceDraftView(draft: d, width: place.width, actions: RightSurfaceController.shared.draftActions,
                              measured: { store.draftMeasured($0) })
      } else if store.content == .control, let sc = store.controlModel.screen(width: place.width, now: store.now) {
        RightSurfaceControlCard(screen: sc, width: place.width, focused: store.controlModel.focused,
                                actions: RightSurfaceController.shared.controlActions)
      } else if store.content == .live, let v = store.live {
        RightSurfaceLiveView(screen: v.screen(width: place.width, now: store.now), width: place.width, focused: v.focused,
                             actions: RightSurfaceController.shared.liveActions)
      } else if store.content == .draft {
        // Szkic zniknął między odczytami: nic (okno schowa się przy następnym położeniu).
        Color.clear.frame(width: place.width, height: SurfaceTokens.rowHeight)
      } else {
        RightSurfaceView(surface: store.surface, width: place.width, actions: RightSurfaceController.shared.actions)
      }
    }
    .padding(RightSurfacePanel.shadowRoom)
    .environment(\.colorScheme, .dark)
  }
}

// MARK: - sterownik okna

/// Położenie okna z ramki skorupy widgetu (`WidgetController.onSurfaceAnchor`) i wysokości listy. Okno powstaje
/// dopiero przy pierwszym pokazaniu.
final class RightSurfaceController {
  static let shared = RightSurfaceController()

  /// Szerokość powierzchni dla widoku (300…360 pt z miejsca na ekranie).
  final class Place: ObservableObject {
    @Published var width: CGFloat = SurfaceTokens.width
  }

  let store = RightSurfaceStore.shared
  let place = Place()
  private var panel: RightSurfacePanel?
  private var anchor: RightSurfaceAnchor?
  /// Co stało po prawej przy ostatnim położeniu (przejście na szkic przy kluczowym oknie oddaje mu fokus).
  private var lastShown: RightContent?

  private init() {}

  /// Spięcie z widgetem; raz, przy starcie aplikacji.
  func install(widget: WidgetController) {
    widget.onSurfaceAnchor = { [weak self] a in
      guard let self, self.anchor != a else { return }
      self.anchor = a
      self.layout()
    }
    // Mac docelowy: ślady z migawki agentów, wiersze pochodzenia z powrotem do listy w skorupie.
    widget.onAgents = { [weak self] a in
      self?.store.control.agents(a)
    }
    widget.trailOrigins = { [weak self] in self?.store.origins() ?? [:] }
    store.changed = { [weak self] in self?.layout() }
    store.install()
  }

  /// Lista Maca `peerId` (albo pierwszego); z fokusem okno bierze klawiaturę.
  func showList(peerId: String?, focus: Bool) {
    store.control.close()
    store.driver.show(peerId: peerId, focus: focus)
  }

  /// Karta sterowania zadania `taskId` (klik w znak sterującego Maca albo w wiersz `From <Mac>`), z fokusem. Nic nie
  /// wysyła; jedna rzecz po prawej naraz.
  func showControl(taskId: String) {
    if store.surface.opened { store.driver.close() }
    store.liveDriver.close()
    store.control.show(taskId)
  }

  /// Podgląd pracy dla linii z rozmowy (klik w linię `✓ mini › Deploy typed · 14:02`), z fokusem. Odpowiedź albo
  /// odmowa tej linii liczy się jako otwarta (zielona i czerwona przy znaku gasną).
  func showLive(line id: Int) {
    if store.surface.opened { store.driver.close() }
    store.control.close()
    if let l = OwnDraftStore.shared.driver.desk.lines.first(where: { $0.id == id }), l.final, let t = l.taskId {
      store.band.opened(t)
    }
    store.liveDriver.show(line: id, focus: true)
  }

  /// Klik w znak Twojego Maca w pasie (`MacSignCell.click`): podgląd promptu, który niesie znak stanu, albo lista tego
  /// Maca. Prompt wysłany inną drogą niż rozmowa po lewej nie ma podglądu: wtedy lista. Nic nie wysyła.
  func openSign(_ c: MacSignCell) {
    // Ten Mac steruje agentem tutaj: karta sterowania (śladu nie wolno zgubić; podgląd własnego promptu do niego
    // zostaje dostępny z linii w rozmowie po lewej).
    if let t = c.control {
      showControl(taskId: t)
      return
    }
    let desk = OwnDraftStore.shared.driver.desk
    let r = c.click(draftToThisMac: desk.draft?.addressee.peerId == c.peerId)
    if r.clears, let t = c.mark?.taskId { store.band.opened(t) }
    if r.opens != .list, let id = c.mark?.line, desk.lines.contains(where: { $0.id == id }) {
      showLive(line: id)
    } else {
      showList(peerId: c.peerId, focus: true)
    }
  }

  var liveActions: RightSurfaceLiveActions { RightSurfaceLiveActions.wired(store.liveDriver) }

  var controlActions: RightSurfaceControlActions {
    let d = store.control
    return RightSurfaceControlActions(
      stop: { d.press(.stop) },
      toggle: { d.press(d.model.switchOn == false ? .on : .off) },
      run: { k in if let key = OwnControl.click(k) { d.press(key) } })
  }

  var actions: RightSurfaceActions { .wired(store.driver) }

  /// Przyciski szkicu po prawej: ten sam sterownik co szkic po lewej (`RightDraft.press`); „Other agents” i klik w
  /// adresata otwierają listę tamtego Maca.
  var draftActions: RightSurfaceDraftActions {
    let own = OwnDraftStore.shared.driver
    return .over(own, agents: { [weak self] in self?.showList(peerId: own.desk.draft?.addressee.peerId, focus: true) })
  }

  /// Klawisz okna przy szkicu po prawej (`RightDraft.route`); składanie znaków metodą wprowadzania należy do pola.
  private func draftKey(_ e: NSEvent) -> Bool {
    RightSurfaceDraftKeys.handle(e, own: OwnDraftStore.shared.driver,
                                 composing: (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true)
  }

  /// Fokus szkicu po prawej: z klawiaturą okna szkic ma fokus i jest na ekranie (przerwa przed drugą zgodą liczy się
  /// od tej chwili); bez niej druga zgoda nic nie wysyła, a okno nie bierze klawiatury z powrotem samo.
  private func draftFocus(_ on: Bool) {
    let own = OwnDraftStore.shared.driver
    if on { own.screen(true) }
    own.focus(on)
    if !on { store.draftWantsKey = false }
  }

  /// Okno stoi tylko tam, gdzie wskaże `RightSurfacePlacement.window` (widoczna powierzchnia, włączone Other
  /// Macs, widget na ekranie).
  enum LayoutCause {
    case refresh, spaceChange

    func raise(visible: Bool, active: @autoclosure () -> Bool, covered: @autoclosure () -> Bool) -> Bool {
      !visible || (self == .spaceChange && (!active() || covered()))
    }

    func takeKeyboard(requested: Bool) -> Bool {
      self == .refresh && requested
    }
  }

  func restoreAfterSpaceChange() {
    guard panel != nil, lastShown == store.content else { return }
    layout(cause: .spaceChange)
  }

  private func layout(cause: LayoutCause = .refresh) {
    let s = store.surface
    let height: ((CGFloat) -> CGFloat)?
    switch store.content {
    case .list: height = { s.height(width: $0) }
    case .live:
      // Bez legendy klawiszy przyciski stoją w miejscu linii klawiszy (`plainHeight`).
      let hints = SurfaceUI.keyHints()
      height = store.live.map { v in { let sc = v.screen(width: $0, now: self.store.now); return hints ? sc.height : sc.plainHeight } }
    case .draft:
      let h = store.draftHeight
      height = { _ in h }
    case .control:
      let m = store.controlModel, now = store.now
      height = m.open == nil ? nil : { w in m.screen(width: w, now: now)?.height ?? SurfaceTokens.rowHeight }
    case .none: height = nil
    }
    guard let h = height,
          let w = RightSurfacePlacement.window(height: h, multiplayer: OwnDraftStore.multiplayerShown(), anchor: anchor) else {
      if let p = panel, p.isVisible { p.orderOut(nil) }
      lastShown = nil
      return
    }
    if place.width != w.width { place.width = w.width }
    let p = panel ?? makePanel()
    p.place(surface: w.rect)
    if cause.raise(visible: p.isVisible, active: p.isOnActiveSpace, covered: !p.occlusionState.contains(.visible)) {
      p.stageFrontRegardless()
    }
    // Przejście na szkic przy kluczowym oknie (lista → szkic po wyborze adresata): zdarzenia kluczowości nie będzie,
    // więc fokus dostaje szkic teraz.
    let shownNow = store.content
    if shownNow == .draft, lastShown != shownNow, p.isKeyWindow { p.onKeyStatus?(true) }
    let wantsKey: Bool
    switch shownNow {
    case .draft: wantsKey = store.draftWantsKey
    case .list: wantsKey = s.focused
    case .control: wantsKey = store.controlModel.focused
    default: wantsKey = store.live?.focused == true
    }
    lastShown = shownNow
    if cause.takeKeyboard(requested: wantsKey), !p.isKeyWindow { p.makeKey() }
  }

  private func makePanel() -> RightSurfacePanel {
    let p = RightSurfacePanel(root: RightSurfaceHost(store: store, place: place))
    p.wire(content: { [weak self] in self?.store.content ?? .none }, list: store.driver, live: store.liveDriver,
           own: OwnDraftStore.shared.driver, control: store.control)
    p.draftKey = { [weak self] e in self?.draftKey(e) ?? false }
    p.draftFocus = { [weak self] on in self?.draftFocus(on) }
    panel = p
    return p
  }
}

// MARK: - widok

extension RightSurfaceLiveActions {
  /// Klik w ikonę hamulca i w pozycje linii klawiszy idzie do sterownika podglądu tą samą drogą co klawisze okna.
  static func wired(_ d: OwnLiveDriver) -> RightSurfaceLiveActions {
    RightSurfaceLiveActions(stop: { d.press(.stop) },
                            run: { k in if let key = OwnLive.click(k) { d.press(key) } },
                            hover: { d.hover($0) },
                            press: { d.press($0) })
  }
}

struct RightSurfaceActions {
  /// Klik w wiersz agenta: jeden gest wybiera adresata (`RightSurfaceDriver.choose`).
  var choose: (String) -> Void = { _ in }
  /// Klik w wiersz innego Maca: rozwija go.
  var expand: (Int) -> Void = { _ in }
  /// Klik w pozycję linii klawiszy.
  var run: (GlaukaSurface.Key) -> Void = { _ in }
  /// Klik w „Ask for context” przy agencie: szkic z gotowym zdaniem, bez wysyłki.
  var ask: (String) -> Void = { _ in }
  /// „Hide from the notch” w wierszu tytułu: ukrywa ten Mac przy wcięciu (`peerId`) i zamyka listę.
  var hide: (String) -> Void = { _ in }
}

extension RightSurfaceActions {
  /// Kliki listy idą do sterownika listy; „Hide from the notch” zapisuje ukrycie tego Maca (znak schodzi z pasa,
  /// przywraca podmenu „Visible in the notch” w menu ikony modularOS) i zamyka listę.
  static func wired(_ d: RightSurfaceDriver, visibility: NotchVisibilityStore = .shared) -> RightSurfaceActions {
    RightSurfaceActions(
      choose: { sid in d.choose(sid) },
      expand: { i in d.expandMac(i) },
      run: { k in if let key = RightSurfaceRoute.click(k) { d.press(key) } },
      ask: { sid in d.askContext(sid) },
      hide: { peerId in
        visibility.setMac(peerId, hidden: true)
        d.close()
      })
  }
}

/// Lista agentów wybranego Maca: wiersz tytułu z wartością po prawej, wiersze agentów 22 pt, zdania stanu, pozostałe
/// Maki i (tylko przy fokusie) jedna linia klawiszy. Czarna powierzchnia bez obrysu; jedyne wypełnienie w środku to
/// podświetlony wiersz.
struct RightSurfaceView: View {
  let surface: RightSurface
  var width: CGFloat = SurfaceTokens.width
  var actions = RightSurfaceActions()
  @State private var hover: String?

  var body: some View {
    let rows = surface.rows(width: width)
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(rows.main.enumerated()), id: \.offset) { _, r in row(r) }
      if !rows.others.isEmpty {
        Color.clear.frame(height: SurfaceTokens.partGap)
        ForEach(Array(rows.others.enumerated()), id: \.offset) { _, r in row(r) }
      }
      if let k = surface.keys {
        SurfaceKeyLine(line: SurfaceYield.keyLine(k, width: width), focused: true, singleGap: true, run: actions.run)
          .padding(.top, SurfaceTokens.keyLineTop)
      }
    }
    .padding(EdgeInsets(top: SurfaceTokens.titleTop, leading: SurfaceTokens.padSide, bottom: SurfaceTokens.padBottom,
                        trailing: SurfaceTokens.padSide))
    .frame(width: width, height: surface.height(width: width), alignment: .topLeading)
    .background(SurfaceUI.shape().fill(SurfaceUI.fill)
      .shadow(color: .black.opacity(SurfaceTokens.shadowAlpha), radius: SurfaceTokens.shadowBlur / 2,
              y: SurfaceTokens.shadowY))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Agents on \(surface.current?.name ?? "your Mac")")
  }

  @ViewBuilder private func row(_ r: RightRow) -> some View {
    switch r {
    case let .title(name, value):
      VStack(spacing: 0) {
        // Bez odstępów poza 8 pt przed wartością i przyciskiem: rachunek cięcia w `RightSurface.title` liczy dokładnie
        // tyle (`titleHideRoom`). Przy wąskiej powierzchni ustępuje nazwa, przycisk zostaje cały.
        SurfaceTitleRow(spacing: 0) {
          SurfaceName(text: name)
        } trailing: {
          if !value.isEmpty {
            Text(verbatim: value).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.value).lineLimit(1).fixedSize()
              .padding(.trailing, SurfaceTokens.dotToName)
          }
          if let id = surface.current?.peerId {
            // Cichy przycisk ze słowami (zwykły klik), ta sama zmiana co prawy klik na znaku.
            Button(NotchVisibilityCopy.hide) { actions.hide(id) }
              .moButton(.quiet, size: .small)
              .focusable(false)
              .fixedSize()
              .layoutPriority(1)
              .help("Hide this Mac from the notch. Show it again under Visible in the notch in the modularOS menu.")
          }
        }
        Color.clear.frame(height: SurfaceTokens.titleGap)
      }
    case let .agent(a):
      agent(a)
    case let .note(text, strong):
      Text(verbatim: text).font(SurfaceUI.body()).foregroundStyle(strong ? SurfaceUI.text : SurfaceUI.value)
        .lineLimit(1).padding(.leading, SurfaceTokens.signColumn)
        .frame(height: SurfaceTokens.bodyLeading, alignment: .leading)
    case let .mac(index, label, name, value):
      Button { actions.expand(index) } label: {
        HStack(spacing: SurfaceTokens.dotToName) {
          RightSurfaceMacSign(label: label, kind: MachineKind.guess(name))
          Text(verbatim: name).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.text).lineLimit(1)
          Spacer(minLength: SurfaceTokens.dotToName)
          Text(verbatim: value).font(SurfaceUI.body()).foregroundStyle(SurfaceUI.value).lineLimit(1).fixedSize()
        }
        .frame(height: SurfaceTokens.rowHeight)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("\(name): \(value)")
    }
  }

  private func agent(_ a: RightAgentRow) -> some View {
    let lit = a.usable && (a.cursor || hover == a.sid)
    let tone = a.usable ? SurfaceUI.text : SurfaceUI.muted
    return HStack(spacing: 0) {
      Button { actions.choose(a.sid) } label: {
        HStack(spacing: 0) {
          SurfaceDot(color: SurfaceUI.dot(a.dot)).opacity(a.usable ? 1 : SurfaceTokens.unusableDotAlpha)
            .overlay {
              if a.ring {
                Circle().stroke(SurfaceUI.ring, lineWidth: SurfaceTokens.ringWidth)
                  .frame(width: SurfaceTokens.dot + 2 * (SurfaceTokens.ringGap + SurfaceTokens.ringWidth),
                         height: SurfaceTokens.dot + 2 * (SurfaceTokens.ringGap + SurfaceTokens.ringWidth))
              }
            }
            .padding(.trailing, SurfaceTokens.dotToName)
          Text(verbatim: a.name).font(SurfaceUI.body(a.usable ? .semibold : .regular)).foregroundStyle(tone).lineLimit(1)
          if let p = a.project {
            Text(verbatim: " " + p).font(SurfaceUI.body()).foregroundStyle(a.usable ? SurfaceUI.value : SurfaceUI.muted)
              .lineLimit(1)
          }
          Spacer(minLength: SurfaceTokens.dotToName)
          if !a.askable {
            Text(verbatim: a.word).font(SurfaceUI.body()).foregroundStyle(a.usable ? SurfaceUI.value : SurfaceUI.muted)
              .lineLimit(1).fixedSize()
          }
        }
        .frame(height: SurfaceTokens.rowHeight)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!a.usable)
      .accessibilityLabel("\(a.name)\(a.project.map { " " + $0 } ?? ""): \(a.word)")
      if a.askable {
        // „Ask for context” w miejscu słowa stanu (stan mówi kropka): otwiera szkic z gotowym zdaniem, niczego nie
        // wysyła. Osobny przycisk obok wiersza, nie w nim.
        Button { actions.ask(a.sid) } label: {
          Text(verbatim: OwnContextPrompt.button).font(SurfaceUI.body(.semibold)).foregroundStyle(SurfaceUI.text)
            .lineLimit(1).fixedSize().frame(height: SurfaceTokens.rowHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help("Ask \(a.name) to sum up its session for you")
        .accessibilityLabel("\(OwnContextPrompt.button) from \(a.name)")
      }
    }
    .frame(height: SurfaceTokens.rowHeight)
    .background(
      RoundedRectangle(cornerRadius: SurfaceTokens.highlightRadius, style: .continuous)
        .fill(lit ? SurfaceUI.highlight : .clear)
        .padding(.horizontal, -SurfaceTokens.highlightOutset))
    .onHover { h in hover = h ? a.sid : (hover == a.sid ? nil : hover) }
  }
}

/// Znak Maca z pasa w skali listy (`macSignListScale`) w komórce 22 × 18 pt (`MachineSign`).
struct RightSurfaceMacSign: View {
  let label: String
  var kind: MachineKind = .mini

  var body: some View {
    MachineSign(kind: kind, label: label, scale: SurfaceTokens.macSignListScale)
      .frame(width: SurfaceTokens.rowHeight, height: SurfaceTokens.macCell.height * SurfaceTokens.macSignListScale)
  }
}

