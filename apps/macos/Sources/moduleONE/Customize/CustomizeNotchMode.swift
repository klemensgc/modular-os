// Tryb dopasowania wcięcia „Customize your notch” (WP-NOTCH-DOPASOWANIE §8, decyzja 6a): bez osobnego
// okna. „Customize notch…” (menu sygnetu, krok „Get started”, „What's new”, Settings › Notch) włącza tryb na PRAWDZIWYM
// wcięciu: wcięcie rozwija się i pokazuje sesje przykładowe (`CustomizeNotchDemo`, ta sama logika i te same wiersze co
// sesje usługi, z cichym podpisem „Sample sessions”), a obok niego (domyślnie po prawej, góra na górze skorupy, po
// lewej, gdy po prawej brak miejsca; zawsze w `visibleFrame`) stoi panel z pytaniami. Zmiana odpowiedzi idzie od razu
// do `NotchLayoutStore` i przebudowuje sesje przykładowe; podświetlenia pytanie ↔ część wiersza działają między
// panelem a wcięciem. „Done” i „×” kończą tryb: wcięcie wraca do prawdziwych sesji, panel znika.
//
// Panel: `NSPanel` nieaktywujący, nigdy kluczowy (żadnej klawiatury, żadnych skrótów), przyciski `.focusable(false)`,
// pierwszy klik działa bez aktywacji aplikacji; nigdy `NSApp.activate`. Nie jest w `WindowRegistry` (aplikacja zostaje
// `.accessory`). Stan trybu żyje tylko w pamięci: restart aplikacji zaczyna bez trybu. W testach panel nie powstaje
// (nic na ekranie); tryb i jego model działają tak samo.
import AppKit
import Combine
import MOCore
import SwiftUI

/// Stan trybu dla widoków: ustawienia z magazynu, stan pytań i wcięcia, sekcja „Visible in the notch”, liczba
/// prawdziwych sesji czekających na człowieka.
final class CustomizeNotchModel: ObservableObject {
  @Published private(set) var layout: NotchLayout { didSet { changed() } }
  @Published private(set) var state: CustomizeState { didSet { if state != oldValue { changed() } } }
  @Published private(set) var visibility: NotchMenu?
  /// Stan z geometrii widżetu. Bez fizycznego wcięcia i podczas onboardingu pomijamy przełącznik.
  @Published var fitToNotch: Bool?
  /// Prawdziwe sesje czekające na człowieka (pytanie, zgoda, błąd) w czasie trybu; ustawia kontroler wcięcia.
  @Published var waiting = 0
  let store: NotchLayoutStore
  /// Codex włączony w aplikacji (menu silnika w pigułce pytania 4 przy „New agent in a project”).
  var codexOn: () -> Bool = { Plugins.codexOn() }
  /// Sekcja „Visible in the notch” (nil = bez Multiplayera albo bez par); przy budowie czyści martwe wpisy ukrycia.
  var buildVisibility: () -> NotchMenu? = { nil }
  var toggleVisible: (NotchMenuItem.Target) -> Void = { NotchVisibilityStore.shared.toggle($0) }
  /// Koniec trybu („Done” z menu albo ekranu końcowego, „×”).
  var close: () -> Void = {}
  /// Po „Done” w kroku 4 (lista „Get started” odświeża krok).
  var onOnboarded: () -> Void = {}
  /// Zmiana tego, co rysuje wcięcie (ustawienia, wskazanie, podgląd, szuflada): kontroler przelicza sesje przykładowe.
  var changed: () -> Void = {}

  /// Elementy pod kursorem (klucz → wskazanie, głębokość, kolejność wejścia): wskazanie = najgłębszy, najświeższy.
  private var hovered: [String: (link: CustomizeLink, depth: Int, order: Int)] = [:]
  private var tick = 0
  private var token: UUID?

  init(mode: CustomizeMode, store: NotchLayoutStore) {
    self.store = store
    layout = store.value
    state = CustomizeState(mode: mode)
    token = store.observe { [weak self] in
      guard let self, self.layout != self.store.value else { return }
      withAnimation(.easeInOut(duration: CustomizeNotchStyle.rows)) { self.layout = self.store.value }
    }
  }

  deinit { if let token { store.removeObserver(token) } }

  /// Wejście (albo ponowne wejście) w trybie `mode`: sekcja „Visible in the notch” liczona od nowa (z czyszczeniem).
  func open(_ mode: CustomizeMode) {
    state.open(mode)
    hovered = [:]
    state.leaveAll()
    refreshVisibility()
  }

  func refreshVisibility() { visibility = state.mode == .full ? buildVisibility() : nil }

  // MARK: odpowiedzi

  func choose(_ q: CustomizeQuestion, _ value: String) { store.set(q.choosing(value, in: store.value)) }

  /// Przełącznik części wiersza (pytanie 5): bez podglądu na próbę do następnego ruchu kursora.
  func toggle(_ p: NotchLayout.Part) {
    state.toggled()
    store.update { $0.row = $0.row.toggling(p) }
  }

  func reset() { store.reset() }

  func pickEngine(_ e: WidgetEngine) { store.set(CustomizeNotch.pickEngine(e, in: store.value)) }

  func toggleVisible(_ item: NotchMenuItem) {
    guard item.enabled else { return }
    toggleVisible(item.target)
    refreshVisibility()
  }

  // MARK: stopka i kroki

  func primary() {
    var effects: [CustomizeState.Effect] = []
    withAnimation(.easeOut(duration: 0.15)) { effects = state.primaryTap() }
    hovered = [:]
    for e in effects {
      switch e {
      case .markOnboarded:
        store.setOnboarded()
        onOnboarded()
      case .close: close()
      }
    }
  }

  func back() {
    withAnimation(.easeOut(duration: 0.15)) { state.back() }
    hovered = [:]
  }

  func go(to step: Int) {
    withAnimation(.easeOut(duration: 0.15)) { state.go(to: step) }
    hovered = [:]
  }

  /// „Others · N” w sesjach przykładowych: szuflada w miejscu (jedyny klik w wierszach przykładowych, który coś robi).
  func toggleDrawer() {
    withAnimation(.easeInOut(duration: CustomizeNotchStyle.rows)) { state.drawerOpen.toggle() }
  }

  // MARK: najechanie

  /// Wejście albo wyjście kursora z elementu (pytanie, odpowiedź, część wcięcia). Kolejność zdarzeń między elementem
  /// a jego rodzicem bywa dowolna, więc wskazanie liczy się ze zbioru elementów pod kursorem.
  func hover(_ key: String, _ link: CustomizeLink, depth: Int, _ inside: Bool) {
    if inside {
      tick += 1
      hovered[key] = (link, depth, tick)
    } else {
      hovered[key] = nil
    }
    settle()
  }

  /// Kursor wyszedł z panelu (`pane`) albo ze skorupy wcięcia (`notch`): zdjęte wskazania tej strony (zdarzenie wyjścia
  /// elementu bywa zgubione przy szybkim ruchu).
  func leave(_ source: CustomizeLink.Source) {
    let before = hovered.count
    hovered = hovered.filter { $0.value.link.source != source }
    if hovered.count != before || state.link?.source == source { settle() }
  }

  private func settle() {
    let top = hovered.values.max { ($0.depth, $0.order) < ($1.depth, $1.order) }
    withAnimation(.easeInOut(duration: CustomizeNotchStyle.rows)) { _ = state.hover(top?.link) }
  }

  // MARK: widok

  /// Ustawienia, które pokazuje wcięcie (z podglądem na próbę).
  var shown: NotchLayout { state.preview(layout) }
  var mark: CustomizeMark? { state.mark(layout) }
  var link: CustomizeLink? { state.shown(layout) }

  /// Rozmiar panelu (tryb, sekcja „Visible in the notch”, linia czekających).
  var panelSize: CGSize {
    CustomizeNotchLayout.panelSize(mode: state.mode, visible: CustomizeNotchView.visibleHeight(visibility),
                                   waiting: CustomizeNotchCopy.waiting(waiting) != nil)
  }
}

/// Akcje wcięcia w trybie dopasowania: kliknięcia w przykładowe wiersze, pas, „+” i karty niczego nie robią (żadnego
/// terminala, pinezki, odpowiedzi, usługi); jedyny klik, który działa, to „Others · N” (szuflada przykładowa).
enum CustomizeNotchActions {
  static func make(_ model: CustomizeNotchModel) -> WidgetActions {
    var a = WidgetActions()
    a.more = { [weak model] in model?.toggleDrawer() }
    return a
  }
}

/// Włączony tryb dopasowania (jeden na aplikację): model, panel obok wcięcia, kontroler wcięcia w trybie.
final class CustomizeNotchMode {
  private(set) static var current: CustomizeNotchMode?
  /// Ustawienia trybu (magazyn). Testy podmieniają na magazyn w pamięci.
  static var store: NotchLayoutStore = .shared
  /// Kontroler wcięcia (testy podmieniają na własny z geometrią testową).
  static var widget: () -> WidgetController = { .shared }
  /// Panel na ekranie (w testach false: nic się nie pokazuje).
  static var showsPanel = !TestRun.isActive
  /// Widget wyłączony w Ustawieniach albo przed końcem onboardingu: start na czas trybu (jak „Show me in the notch”).
  static var startWidget: (WidgetController) -> Void = { $0.start(port: { AppConfig.paths.port }) }
  /// Po trybie: widget zostaje tylko, gdy ustawienia go chcą (nil = brak okablowania, zostaje).
  static var widgetWanted: () -> Bool? = { DesktopWiring.shared.applier?.widgetIsOn }

  static var isOn: Bool { current != nil }
  /// Jest ekran dla wcięcia albo pasa zastępczego (`NotchScreenPick.choose`). Bez niego tryb się nie włącza, więc
  /// pozycja „Customize notch…” w menu sygnetu jest wyszarzona (np. zamknięta klapa i tylko ekran węższy niż 1024 pt).
  static var available: () -> Bool = { NotchScreenPick.choose(WidgetScreenWatcher.snapshot()) != nil }

  let model: CustomizeNotchModel
  let widget: WidgetController
  private var panel: CustomizeNotchPanel?
  private var startedHere = false
  private var shell: (frame: CGRect, visible: CGRect)?
  private var subs: [AnyCancellable] = []

  /// Włącza tryb w trybie panelu `mode` (już włączony: przełącza tryb panelu). Wyłącznie po kliknięciu człowieka.
  /// false = brak ekranu dla wcięcia (nic się nie zmienia).
  @discardableResult
  static func show(_ mode: CustomizeMode) -> Bool {
    if let c = current {
      c.model.open(mode)
      c.fit()
      log("notch.customize mode=\(mode.rawValue)")
      return true
    }
    let w = widget()
    var startedHere = false
    if !w.isStarted {
      startWidget(w)
      startedHere = true
    }
    let model = CustomizeNotchModel(mode: mode, store: store)
    let c = CustomizeNotchMode(model: model, widget: w)
    c.startedHere = startedHere
    model.buildVisibility = { Self.visibility() }
    model.close = { Self.end() }
    // Krok „Customize your notch” w otwartym „Get started” staje się zrobiony od razu po „Done”.
    model.onOnboarded = { HubWindow.openController?.serviceChanged() }
    model.open(mode)
    w.onCustomizeShell = { [weak c] frame, visible in c?.follow(frame, visible) }
    w.onCustomizeLost = { Self.end() }
    current = c
    guard w.enterCustomize(model) else {
      current = nil
      w.onCustomizeShell = nil
      w.onCustomizeLost = nil
      if startedHere, widgetWanted() == false { w.stop() }
      log("notch.customize skip no-notch")
      return false
    }
    c.subs.append(model.objectWillChange.sink { [weak c] in DispatchQueue.main.async { c?.fit() } })
    log("notch.customize on mode=\(mode.rawValue)")
    return true
  }

  /// Koniec trybu: wcięcie wraca do prawdziwych sesji i zwykłego zachowania, panel znika.
  static func end() {
    guard let c = current else { return }
    current = nil
    c.subs = []
    c.model.close = {}
    c.widget.onCustomizeShell = nil
    c.widget.onCustomizeLost = nil
    c.widget.exitCustomize()
    c.panel?.orderOut(nil)
    c.panel = nil
    if c.startedHere, widgetWanted() == false { c.widget.stop() }
    log("notch.customize off")
  }

  private init(model: CustomizeNotchModel, widget: WidgetController) {
    self.model = model
    self.widget = widget
  }

  /// Nowa skorupa wcięcia (ramka ekranu) i widoczny obszar jego ekranu: panel staje obok.
  private func follow(_ frame: CGRect, _ visible: CGRect) {
    shell = (frame, visible)
    fit()
  }

  /// Ramka panelu (`CustomizeNotchLayout.place`) i pokazanie bez aktywacji; w testach tylko liczona.
  private(set) var placed: (frame: CGRect, side: CustomizeNotchLayout.Side)?

  func fit(afterSpaceChange: Bool = false) {
    guard let s = shell else { return }
    let p = CustomizeNotchLayout.place(size: model.panelSize, shell: s.frame, visible: s.visible)
    placed = p
    guard Self.showsPanel else { return }
    let panel = self.panel ?? {
      let x = CustomizeNotchPanel(model: model)
      self.panel = x
      return x
    }()
    if panel.frame != p.frame { panel.setFrame(p.frame, display: true) }
    if !panel.isVisible || (afterSpaceChange && (!panel.isOnActiveSpace || !panel.occlusionState.contains(.visible))) {
      panel.stageFrontRegardless()
    }
  }

  /// Sekcja „Visible in the notch” (dawne podmenu w menu ikony, §8.4): sowa People przy parze z osobą i Twoje aktywne
  /// Maki (z odczytu znaków, a przy wyłączonym dodatku Other Macs z listy par). Bez Multiplayera i bez par nil. Przy
  /// każdym wejściu w tryb z menu `build` czyści wpisy ukrycia par, których już nie ma.
  static func visibility() -> NotchMenu? {
    guard OwnDraftStore.multiplayerOn() else { return nil }
    let s = RightSurfaceStore.shared
    return NotchMenu.build(multiplayerOn: true, macsPlugin: s.band.macsPlugin,
                           bandMacs: s.band.band.macs.map { NotchMenu.Mac(peerId: $0.peerId, name: $0.name) },
                           peers: s.peopleModel.peers, intents: s.peopleModel.intents, people: s.peopleModel.hasPair,
                           store: NotchVisibilityStore.shared)
  }
}

/// Panel z pytaniami obok wcięcia: nieaktywujący, bez ramki, nigdy kluczowy ani główny, na wszystkich Spaces i obok
/// aplikacji pełnoekranowych, na poziomie panelu wcięcia. Czerń wcięcia, rogi jak dolne rogi rozwiniętego wcięcia.
final class CustomizeNotchPanel: NSPanel {
  init(model: CustomizeNotchModel) {
    super.init(contentRect: NSRect(origin: .zero, size: model.panelSize), styleMask: [.borderless, .nonactivatingPanel],
               backing: .buffered, defer: true)
    collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    hidesOnDeactivate = false
    isMovable = false
    isMovableByWindowBackground = false
    becomesKeyOnlyIfNeeded = true
    backgroundColor = .clear
    isOpaque = false
    hasShadow = true
    isReleasedWhenClosed = false
    animationBehavior = .none
    appearance = NSAppearance(named: .darkAqua)
    contentView = CustomizePanelHostingView(rootView: CustomizeNotchView(model: model))
    // Na końcu i bez `isFloatingPanel = true` (ten setter przestawia poziom, jak w `NotchPanel`).
    level = NotchPanel.level
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  /// Ramka bez poprawek AppKit (liczona z `visibleFrame` w MOCore).
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Host SwiftUI panelu: pierwszy klik działa bez aktywacji aplikacji.
final class CustomizePanelHostingView: NSHostingView<CustomizeNotchView> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
