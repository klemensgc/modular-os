// Oprowadzenie przy wcięciu (WP-ONBOARDING-WCIECIE, K0-130…K0-134): kiedy się otwiera, która karta stoi i co robi
// kliknięcie. Karty liczy `TourCopy` ze stanu silnika i ustawień, więc zmieniają się same, gdy zmieni się ten Mac.
// Ten sam panel pyta raz, gdzie otwierać superagenta (`whereToOpen`). Wątek główny.
import AppKit
import MOCore

final class TourController {
  static let shared = TourController()

  // Wszystko, co testy podmieniają.
  var flags: FlagStorage = TestRun.isActive ? MemoryFlagStorage() : UserDefaults.standard
  var engine: () -> EngineLink = { .shared }
  var widget: () -> WidgetController = { .shared }
  var notchOn: () -> Bool = { WidgetSettingsStore.app.value.widgetEnabled }
  var setNotch: (Bool) -> Void = { SettingsApply.shared.setWidget($0) }
  /// Ekran wcięcia także wtedy, gdy wcięcie jest wyłączone.
  var geometry: () -> NotchGeometry? = { WidgetController.shared.geometry ?? WidgetScreenWatcher.geometry(WidgetScreenWatcher.snapshot()) }
  lazy var moment: () -> TourPolicy.Moment = { [weak self] in self?.readMoment() ?? TourPolicy.Moment() }
  var installEngine: () -> String? = { TestRun.isActive ? SuperagentSay.notSetUp : SetupReader.installEngine() }
  var openURL: (URL) -> Void = { if !TestRun.isActive { NSWorkspace.shared.open($0) } }
  /// Panel na ekranie (w testach false: liczy się tylko karta).
  var showsPanel = !TestRun.isActive

  static let firstCheck: TimeInterval = 5, checkEvery: TimeInterval = 30, lookEvery: TimeInterval = 2
  static let tailscale = URL(string: "https://tailscale.com/download")!

  /// Karta, która teraz obowiązuje; nil = nic nie stoi.
  private(set) var card: TourCard?
  /// Karta czeka schowana, bo wcięcie się rozwinęło.
  private(set) var yields = false
  /// Karta otwarła się sama, więc ustępuje udostępnianiu i pełnemu ekranowi także wtedy, gdy już stoi.
  private var auto = false
  private(set) var hushed = false
  private var look: DispatchWorkItem?
  /// Oprowadzenie w toku (nil = zamknięte).
  private(set) var step: TourStep?
  /// Zdanie po ostatnim kliknięciu, które się nie udało.
  private var note: String?
  /// Kliknięcie, które czeka na wybór miejsca.
  private var pending: (go: () -> Void, cancel: () -> Void)?
  /// Pytanie o miejsce właśnie zamknięto: kliknięcie skończyło się niczym, a nie otwartą rozmową.
  private var dropping = false
  private var choosing = false
  /// Ostatni znany stan silnika: gdy na chwilę milknie, karta nie zmienia zdania.
  private var known: EngineState?
  /// Pas wcięcia w spoczynku (nil = wcięcie wyłączone): karta nie jest od niego węższa.
  private var band: CGRect?
  private var panel: TourPanel?
  private var model: TourPanelModel?
  private var timer: DispatchWorkItem?
  private var attached = false
  private var lastWait: TourPolicy.Wait?

  /// Start razem z aplikacją: podpięcie i pierwsze sprawdzenie, czy wolno się pokazać.
  func install() {
    attach()
    if !TourPolicy.seen(flags) { schedule(Self.firstCheck) }
  }

  /// Obserwatorzy i pytanie o miejsce; bez zegara (testy wołają `check` same).
  func attach() {
    guard !attached else { return }
    attached = true
    engine().observe { [weak self] in self?.refresh() }
    engine().askWhere = { [weak self] go, cancel in
      guard let self else { return go() }
      self.askWhere(go: go, cancel: cancel)
    }
    widget().onRest = { [weak self] in self?.restChanged() }
    WidgetSettingsStore.app.observe { [weak self] _ in DispatchQueue.main.async { self?.refresh() } }
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300)) { self?.layout() }
    }
  }

  // MARK: otwieranie

  private func schedule(_ after: TimeInterval) {
    timer?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.timer = nil
      if !self.check() { self.schedule(Self.checkEvery) }
    }
    timer = item
    DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: item)
  }

  /// Samoczynne otwarcie. true = nie ma już na co czekać (właśnie się otwarło albo było obejrzane).
  @discardableResult
  func check() -> Bool {
    let rest = TourPolicy.seen(flags)
    // Obejrzane bez silnika: resztę wznawia jego pojawienie się (`refresh`).
    guard !rest || (TourPolicy.owesRest(flags) && engine().running) else { return true }
    guard step == nil else { return true }
    // Pytanie o miejsce stoi w tym samym panelu.
    guard pending == nil else { return false }
    var m = moment()
    m.engineLate = TourPolicy.awaitsEngine(engine().reader.status, flags, now: Date())
    if let w = TourPolicy.wait(m) {
      if w != lastWait { log("tour.wait \(w.rawValue)") }
      lastWait = w
      return false
    }
    show(rest ? .skills : .dots, by: "auto", auto: true)
    return true
  }

  /// Jest ekran, na którym panel może stanąć (bez niego pozycja menu jest wyszarzona).
  var available: Bool { geometry() != nil }

  /// „See how it works”: od pierwszej karty, od razu.
  func open() {
    clearNotch()
    show(.dots, by: "again")
  }

  /// Karta bazy: wiersz „Your knowledge base needs you” i Settings.
  func openBase() {
    clearNotch()
    show(.base, by: "base")
  }

  private func show(_ s: TourStep, by: String, auto: Bool = false) {
    guard available else { return }
    drop()
    // Sama karta bazy (z ustawień) to nie oprowadzenie: karty 1–4 otworzą się jeszcze raz same.
    if by != "base" { TourPolicy.markSeen(flags, engine: !engine().absent) }
    timer?.cancel()
    timer = nil
    note = nil
    step = s
    (self.auto, hushed) = (auto, false)
    log("tour.show \(by)")
    refresh()
    // Ta sama karta mogła być schowana na czas udostępniania: kliknięcie pokazuje ją także bez zmiany treści.
    layout()
    lookAround()
  }

  /// Co chwilę, dopóki stoi karta, o którą nikt nie prosił: schować ją na czas udostępniania i pełnego ekranu.
  func lookAround() {
    look?.cancel()
    look = nil
    guard auto, step != nil else { return }
    let h = TourPolicy.hushes(moment())
    if h != hushed {
      hushed = h
      layout()
    }
    let item = DispatchWorkItem { [weak self] in self?.lookAround() }
    look = item
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.lookEvery, execute: item)
  }

  /// Zmiana Space: pełny ekran to też Space, więc najpierw sprawdzenie, potem wysunięcie.
  func spaceChanged() {
    lookAround()
    layout()
  }

  /// Otwarcie na życzenie: rozwinięte wcięcie i tryb dopasowania ustępują, bo zasłoniłyby kartę.
  private func clearNotch() {
    if CustomizeNotchMode.isOn { CustomizeNotchMode.end() }
    if !widget().atRest { widget().collapse() }
  }

  // MARK: pytanie o miejsce (K0-132)

  /// Pierwszy klik, który otworzyłby nową rozmowę. Nowszy klik zastępuje starszy; bez ekranu nie ma gdzie zapytać.
  private func askWhere(go: @escaping () -> Void, cancel: @escaping () -> Void) {
    guard available else { return go() }
    drop()
    pending = (go, cancel)
    clearNotch()
    log("tour.where")
    refresh()
  }

  /// Krzyżyk: nic się nie otwiera, zapyta następny klik.
  private func drop() {
    guard let p = pending else { return }
    pending = nil
    dropping = true
    p.cancel()
    dropping = false
  }

  private func choose(_ place: TourPlace) {
    guard !choosing else { return }
    choosing = true
    engine().choose(place) { [weak self] _ in
      guard let self else { return }
      self.choosing = false
      // Gdy wybór się nie zapisał, rozmowa i tak się otwiera, a następny klik zapyta jeszcze raz.
      guard let p = self.pending else { return }
      self.pending = nil
      self.refresh()
      p.go()
    }
  }

  // MARK: kliknięcia

  func act(_ a: TourAction) {
    note = nil
    switch a {
    case .next: next()
    case .close:
      if pending != nil { drop() } else { step = nil }
      refresh()
    case let .widget(on):
      setNotch(on)
      refresh()
    case .getTailscale: openURL(Self.tailscale)
    case let .open(place): choose(place)
    case .build:
      engine().build { [weak self] error in
        guard let self else { return }
        // Rozmowa superagenta właśnie analizuje: ona dokończy.
        if error == EngineLink.inConversation { self.openSuperagent() } else { self.say(error) }
      }
      refresh()
    case .stopBuild: engine().stopBuild { [weak self] in self?.say($0) }
    case .openSuperagent: openSuperagent()
    case .setUpEngine: say(installEngine() ?? TourCopy.pressEnter)
    }
  }

  private func next() {
    let steps = TourStep.list(engineAbsent: engine().absent)
    step = step.flatMap { s in steps.firstIndex(of: s) }.flatMap { $0 + 1 < steps.count ? steps[$0 + 1] : nil }
    refresh()
  }

  /// Otwarta rozmowa kończy oprowadzenie; nieudana zostawia zdanie na karcie.
  private func openSuperagent() {
    widget().openSuperagent(from: .notch) { [weak self] sentence in
      guard let self, !self.dropping else { return }
      if let sentence { return self.say(sentence) }
      self.step = nil
      self.refresh()
    }
  }

  private func say(_ sentence: String?) {
    note = sentence
    refresh()
  }

  // MARK: karta i panel

  func refresh() {
    let link = engine()
    if link.absent { known = nil } else if let s = link.reader.state { known = s }
    // Silnik właśnie się pojawił: polecenia, Tailscale i sowa już tu działają, więc oprowadzenie idzie dalej od nich.
    if step == .base, card?.kind == .base(.noEngine), !link.absent {
      step = .skills
      note = nil
    } else if step == nil, timer == nil, attached, link.running, TourPolicy.owesRest(flags) {
      schedule(Self.firstCheck)
    }
    // Silnik jest, a oprowadzenie stoi (na dowolnej karcie): reszta już się pokazuje, nic nie wraca drugi raz.
    if step != nil, !link.absent, TourPolicy.owesRest(flags) { TourPolicy.markSeen(flags) }
    var next: TourCard?
    if pending != nil {
      next = TourCopy.whereToOpen
    } else if let s = step {
      var c = TourContext(engineAbsent: link.absent, state: known, notchOn: notchOn())
      if let b = link.base { c.base = b }
      c.stopping = link.stopping
      // Silnik zniknął w trakcie: karty, których już nie ma, ustępują ostatniej.
      let shown = TourStep.list(engineAbsent: c.engineAbsent).contains(s) ? s : .base
      step = shown
      next = TourCopy.card(shown, c, note: note)
    }
    if step == nil { auto = false }
    guard next != card else { return }
    card = next
    layout()
  }

  private func restChanged() {
    let y = !widget().atRest, b = widget().restingShell
    guard y != yields || b != band else { return }
    (yields, band) = (y, b)
    if card != nil { layout() }
  }

  /// Panel według karty: nowa ramka, schowany w trakcie ustępowania, zniknięty bez karty.
  func layout() {
    guard showsPanel else { return }
    guard let card, let g = geometry() else {
      if card == nil { panel?.hide(); panel = nil; model = nil } else { panel?.orderOut(nil) }
      return
    }
    let model = self.model ?? TourPanelModel(card: card, bandHeight: g.bandHeight) { [weak self] in self?.act($0) }
    self.model = model
    if model.card != card { model.card = card }
    if model.bandHeight != g.bandHeight { model.bandHeight = g.bandHeight }
    let camera = !g.isVirtual || g.showsBlackNotch
    if model.camera != camera { model.camera = camera }
    // O miejsce pyta kliknięcie człowieka, więc tej karty nic nie chowa.
    guard !yields, !hushed || pending != nil else { panel?.orderOut(nil); return }
    let panel = self.panel ?? TourPanel(model: model)
    self.panel = panel
    band = widget().restingShell
    panel.fit(g, band: band)
    if !panel.isVisible { panel.grow { $0.stageFrontRegardless() } } else if !panel.isOnActiveSpace { panel.stageFrontRegardless() }
  }

  // MARK: chwila na ekranie

  private func readMoment() -> TourPolicy.Moment {
    var m = TourPolicy.Moment()
    let w = widget(), g = geometry()
    m.testRun = TestRun.isActive
    m.hasScreen = g != nil
    m.choosesApp = ReadyAppWiring.shared.showsChoice
    m.restartsForUpdate = GitUpdater.shared.readyToRestart || AppUpdater.shared.pendingInstallVersion != nil
    m.notchAtRest = w.atRest
    m.appAsks = !w.appAsks.queue.isEmpty
    m.autoLine = w.hasAutoLine
    m.plusOpen = w.plus.state.open
    m.customizes = CustomizeNotchMode.isOn
    guard let g else { return m }
    let id = g.screen.displayID
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    m.screenLocked = session?["CGSSessionScreenIsLocked"] as? Bool == true || CGDisplayIsAsleep(id) != 0
    m.screenShared = CGDisplayIsInMirrorSet(id) != 0 || Self.screenIsWatched()
    m.fullScreen = TourPolicy.fullScreen(Self.windows(), screen: CGDisplayBounds(id), cameraHeight: g.screen.safeAreaTop)
    return m
  }

  /// Same warstwy i ramki: tytuły wymagałyby zgody na nagrywanie ekranu.
  private static func windows() -> [TourPolicy.Window] {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
      guard let layer = w[kCGWindowLayer as String] as? Int, let bounds = w[kCGWindowBounds as String] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
      return TourPolicy.Window(layer: layer, frame: frame)
    }
  }

  /// Czy ktoś ogląda ekran. Symbol systemowy bez publicznego nagłówka: gdy go nie ma, odpowiedź brzmi „nie wiadomo”,
  /// czyli brak udostępniania.
  private static func screenIsWatched() -> Bool {
    guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSIsScreenWatcherPresent") else { return false }
    return unsafeBitCast(f, to: (@convention(c) () -> Bool).self)()
  }
}
