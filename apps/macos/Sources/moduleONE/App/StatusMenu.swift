// Menu paska stanu (K0-09, K0-27, K0-32b; DT-14 → UX1 → **WP-ONBOARDING2 §2–§3**): czytelne pozycje menu, sygnet jako
// ikona paska.
//
// Ikona (§2, D1–D2): sygnet receptionOS z `Resources/StatusIcon.pdf` (szablon 12×18 pt, rozmiar strony PDF, bez
// wymuszania 18×18) w dwóch stanach z `StatusIconRule` (MOCore): spokój / przygaszona przez system „usługa nie działa”
// (`failed` albo `starting` > 10 s). Białej kropki „coś na ciebie czeka” nie ma od 16.11 (AKTUALIZACJE): czekający
// agenci, decyzje (`pending`), hooki i aktualizacje są pozycjami menu.
// Czekające prośby Multiplayera oznacza kropka w ikonie przy „Fit to notch” albo liczba obok ikony
// (`StatusMenuLayout.badge`, `MultiplayerWiring.waitingCount`: pytania i prośby ze skrzynki plus karta osoby
// w „Waiting for you”, także przy ukrytej sowie People); `routines.due` z `/api/health` zostaje ukryte. Podpowiedź
// i etykieta dostępności = „modularOS — ” + nagłówek menu (+ „ · N requests are waiting for you”).
//
// Menu (§3): układ i teksty liczy `StatusMenuLayout` (MOCore, testy `StatusMenuLayoutTests`), pozycje buduje
// `StatusMenuItems`. Nagłówek liczy MOICH agentów (`MenuAgents`, D3); czekający agenci są pozycjami (klik = skok do
// terminala, `POST /api/focus {"id","open":false}`, jak w widgecie; D4); pozycje naprawy (usługa, hooki, aktualizacja)
// tylko gdy trzeba (D6); `Sounds: Off|On` jednym kliknięciem; podmenu Focus (`POST /api/focus-mode`); podmenu „Mode”
// usunięte — tryb zmienia się w Settings › moduleONE, w menu zostaje tylko „Restart to Apply Mode” (D5).
//
// Skąd agenci (§3.5): (1) widget działa → hak `WidgetController.onSnapshotForMenu` (każda migawka, nil przy zerwaniu
// łącza i zatrzymaniu); (2) widget nie działa (wyłączony, ekran bez wcięcia, onboarding) → po każdej udanej odpowiedzi
// `/api/health`, jeśli ostatnia migawka jest starsza niż 6 s, jedno `GET /api/agents?monitor=1` (limit 1500 ms, bez
// `X-MC-Dock`) i dekoder `AgentsSnapshot`; dodatkowo jedno takie żądanie przy otwarciu menu (tytuły w otwartym menu
// odświeżają się po odpowiedzi). `/api/health` zostaje źródłem `pending`, `routines.due` i stanu demona
// (`sessions.count` nie jest już używane). Odpytywanie co 2 s, gdy żadna powierzchnia tablicy nie jest widoczna, inaczej
// co 10 s. Log tylko klasami (K0-32): `menu.focus ok|no-terminal|unreachable`, `menu.focusmode on|off <klasa>`.
// Tylko wątek główny.
import Cocoa
import MOCore

final class StatusMenu: NSObject, NSMenuDelegate, NSMenuItemValidation, StatusMenuActions {
  static let shared = StatusMenu()

  /// Znaczniki z `/api/health` i aktualizatora.
  struct Badges: Equatable {
    /// Oczekujące decyzje na tablicy (`/api/health` → `pending`).
    var pending = 0
    /// Hooki nieaktualne (ustawia `AppDelegate` z `HooksMonitor`; stan ikony bierze pełny stan hooków z obserwatora
    /// w `install()`, to pole zostaje dla zgodności).
    var hooksOutdated = false
    /// Przypomnienie Sparkle o aktualizacji (K0-07; WP2-21a) — w menu jako „Install Update X…”.
    var updateReminder = false
    var updateReminderVersion = ""
    /// Zaległe przypomnienia rutyn (`/api/health` → `routines.due`).
    var routinesDue = 0
  }

  /// Wiersz demona — z `SupervisorState` (`row(for:)`) albo z `/api/health` (`daemonFromHealth`).
  enum DaemonRow: Equatable {
    case running, starting, stopped, failed
  }

  var badges = Badges() { didSet { if badges != oldValue { render() } } }
  var daemonRow: DaemonRow = .starting {
    didSet {
      guard daemonRow != oldValue else { return }
      if daemonRow == .starting { startingSince = Date() }
      render()
    }
  }
  /// Tryb deweloperski bez `MO_NODE`/`MO_DOCKD`: wiersz demona z wyniku odpytywania `/api/health` (200 → `running`,
  /// inaczej `failed`; akcji ponowienia brak, bo nie ma nadzorcy).
  var daemonFromHealth = false
  /// Źródło wiersza modułu (domyślnie koordynator + dowód obrazu; podmiana tylko dla testów ręcznych).
  var moduleRow: () -> DisplayIndicator = { StatusMenu.liveModuleRow() }
  /// Czy widać którąś powierzchnię tablicy (okno Maca albo panel modułu) — rzadsze odpytywanie.
  var boardVisible: () -> Bool = { false }

  /// Moi agenci, taby i dzwonki z ostatniej migawki; nil = jeszcze nie wiadomo albo łącze zerwane.
  private(set) var agents: MenuAgents?
  /// Ostatnie zdarzenie sesji Codexa z tej samej migawki (wiersz „Codex” w Set Up › This Mac); poza `agents`, żeby
  /// każde zdarzenie nie przebudowywało menu. nil = brak sesji Codexa w migawce albo łącze zerwane.
  private(set) var codexLastEvent: CodexLastEvent?
  /// Stan hooków z `HooksMonitor` (nil = jeszcze nie sprawdzono).
  private(set) var hooksState: HooksState?

  private var item: NSStatusItem?
  private let menu = NSMenu()
  private var baseIcon: NSImage?
  private var waitingIcon: NSImage?
  private var pollPort: Int?
  private var pollTimer: Timer?
  private var pollGen = 0
  private var startingSince = Date()
  private var snapshotAt: Date?
  private var agentsInFlight = false
  private var menuOpen = false
  private var shownEntries: [StatusMenuEntry] = []
  private var headerLinked = false
  private var lastJump = 0
  private var jumpNotice: String?
  private var hooksToken: UUID?
  private var observers: [UUID: () -> Void] = [:]

  private override init() { super.init() }

  func install() {
    guard item == nil else { return }
    let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    baseIcon = StatusMenu.loadIcon()
    waitingIcon = baseIcon.map(StatusMenu.withWaitingDot)
    it.button?.imagePosition = .imageLeft
    it.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize - 1, weight: .regular)
    menu.delegate = self
    menu.autoenablesItems = true
    it.menu = menu
    // Przełączniki „Agents” i „First” pod „Customize notch…” (widoki pozycji, menu zostaje otwarte po kliku).
    StatusMenuNotchToggles.install()
    item = it
    hooksToken = HooksMonitor.shared.observe { [weak self] s in
      // Tylko wynik zakończonego sprawdzenia; w trakcie ponownego zostaje poprzedni (bez znikania pozycji hooków
      // przy każdym „Check again”).
      guard let self, s.phase == .done else { return }
      let next = s.verdict?.state
      guard next != self.hooksState else { return }
      self.hooksState = next
      self.render()
      self.changed()
      if self.menuOpen { self.rebuild() }
    }
    WidgetController.shared.onSnapshotForMenu = { [weak self] s in self?.snapshotFromWidget(s) }
    NotchVisibilityStore.shared.observe { [weak self] in self?.waitingChanged() }
    // Kropka zamiast liczby próśb tylko przy ekranie z wcięciem: podpięcie albo odpięcie monitora przelicza ikonę.
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                           queue: .main) { [weak self] _ in self?.render() }
    GuideBridge.openSettings = { raw in
      SettingsWindow.show(section: SettingsSection(rawValue: raw) ?? .general)
    }
    render()
  }

  // MARK: obserwatorzy (Health Check, Settings › Notifications)

  /// Zmiana agentów albo hooków (wątek główny).
  @discardableResult
  func observe(_ f: @escaping () -> Void) -> UUID {
    let id = UUID()
    observers[id] = f
    return id
  }

  func removeObserver(_ id: UUID) { observers[id] = nil }

  private func changed() { for o in observers.values { o() } }

  // MARK: odpytywanie /api/health

  /// Odpytywanie zdrowia demona na porcie tablicy (po starcie nadzorcy albo w trybie deweloperskim).
  func startPolling(port: Int) {
    pollPort = port
    pollGen += 1
    schedule(after: 0.5, gen: pollGen)
  }

  func stopPolling() {
    pollGen += 1
    pollTimer?.invalidate()
    pollTimer = nil
    pollPort = nil
  }

  /// Port demona (odpytywany albo z konfiguracji aplikacji).
  var port: Int { pollPort ?? AppConfig.paths.port }

  private func schedule(after seconds: TimeInterval, gen: Int) {
    pollTimer?.invalidate()
    let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in self?.poll(gen: gen) }
    RunLoop.main.add(t, forMode: .common)          // także przy otwartym menu
    pollTimer = t
  }

  private func poll(gen: Int) {
    guard gen == pollGen, let port = pollPort else { return }
    LocalHTTP.shared.get(port: port, path: "/api/health", timeoutMs: 1000) { [weak self] r in
      var pending = 0, due = 0, ok = false
      if case let .response(200, body) = r, body.count <= LocalHTTP.maxBody {
        (pending, due) = StatusMenu.counts(fromHealth: body)
        ok = true
      }
      DispatchQueue.main.async {
        guard let self, gen == self.pollGen else { return }
        if self.daemonFromHealth { self.daemonRow = ok ? .running : .failed }
        self.badges.pending = pending
        self.badges.routinesDue = due
        if ok, self.snapshotStale { self.fetchAgents() }
        self.render()                                 // próg 10 s „starting” mija bez zmiany znaczników
        self.schedule(after: self.boardVisible() ? 10 : 2, gen: gen)
      }
    }
  }

  /// `pending` i `routines.due` z ciała `/api/health`; brak pola, zły typ albo wartość ujemna → 0.
  static func counts(fromHealth body: Data) -> (pending: Int, routinesDue: Int) {
    guard let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return (0, 0) }
    func count(_ v: Any?) -> Int {
      guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return 0 }
      let d = n.doubleValue
      return d.isFinite && d > 0 && d < 1e6 ? Int(d) : 0
    }
    let routines = o["routines"] as? [String: Any]
    return (count(o["pending"]), count(routines?["due"]))
  }

  // MARK: agenci (§3.5)

  private var snapshotStale: Bool { snapshotAt.map { Date().timeIntervalSince($0) > 6 } ?? true }

  /// nil = łącze widgetu zerwane albo widget zatrzymany: agenci są NIEZNANI (nie ostatnia migawka — Health Check
  /// nie może pokazywać na zielono tabów Obsidiana przy stojącej usłudze). Od razu zapasowy odczyt: gdy demon żyje,
  /// a tylko widget się zatrzymał (onboarding, wyłączenie), dane wracają po jednej odpowiedzi.
  private func snapshotFromWidget(_ s: AgentsSnapshot?) {
    guard let s else {
      snapshotAt = nil
      codexLastEvent = nil
      if agents != nil {
        agents = nil
        render()
        changed()
        if menuOpen { rebuild() }
      }
      if pollPort != nil { fetchAgents() }
      return
    }
    snapshotAt = Date()
    codexLastEvent = CodexLastEvent.from(s, receivedAt: Date())
    apply(MenuAgents.from(s))
  }

  /// Świeża migawka teraz (po zmianie projektów w Settings › Customize).
  func refreshAgents() {
    snapshotAt = nil
    fetchAgents()
  }

  /// Zapasowy odczyt, gdy widget nie dostarcza migawek (ścieżka wyłącznie z `AgentsSnapshot.path`).
  private func fetchAgents() {
    guard !agentsInFlight else { return }
    agentsInFlight = true
    LocalHTTP.shared.get(port: port, path: AgentsSnapshot.path, timeoutMs: 1500) { [weak self] r in
      var snap: AgentsSnapshot?
      if case let .response(200, body) = r, body.count <= LocalHTTP.maxBody {
        snap = (try? AgentsSnapshot.decode(body))?.withPlugins(codex: Plugins.codexOn())
      }
      DispatchQueue.main.async {
        guard let self else { return }
        self.agentsInFlight = false
        guard let snap else { return }
        self.snapshotAt = Date()
        self.codexLastEvent = CodexLastEvent.from(snap, receivedAt: Date())
        // Własne nazwy sesji (2.14.1) z tego samego magazynu co wcięcie: w menu ta sama nazwa co w wierszu.
        self.apply(MenuAgents.from(snap.withNames(WidgetController.shared.sessionNames.value)))
      }
    }
  }

  private func apply(_ a: MenuAgents) {
    guard a != agents else { return }
    agents = a
    render()
    changed()
    if menuOpen { rebuild() }
  }

  // MARK: ikona

  private var layoutDaemon: StatusMenuDaemon { StatusMenu.layoutDaemon(daemonRow) }

  /// Stan ikony (§2.2): spokój albo przygaszona.
  var iconState: StatusIconState {
    StatusIconRule.state(daemon: layoutDaemon, startingForMs: Int(Date().timeIntervalSince(startingSince) * 1000))
  }

  private func render() {
    guard let button = item?.button else { return }
    let disabled = iconState == .down
    let i = iconInput()
    let image = i.keepMenuBarClear && i.waitingCount > 0 ? waitingIcon : baseIcon
    let title = StatusMenuLayout.badge(i)
    let line = StatusMenuLayout.iconLine(i)
    if button.appearsDisabled != disabled { button.appearsDisabled = disabled }
    if button.image !== image { button.image = image }
    if button.title != title { button.title = title }
    if button.toolTip != line {
      button.setAccessibilityLabel(line)
      button.toolTip = line
    }
  }

  /// Odświeżane także przy zamkniętym menu. Bez sprawdzania aktualizacji, katalogów narzędzi czy budowy podmenu.
  func iconInput() -> StatusMenuInput {
    var i = StatusMenuInput(daemon: layoutDaemon, agents: agents ?? .empty, hooks: hooksState)
    i.keepMenuBarClear = NotchVisibilityStore.shared.fitsNotch(physicalNotch: WidgetScreenWatcher.hasPhysicalNotch())
    i.waitingCount = MultiplayerWiring.shared.waitingCount
    i.routinesDue = badges.routinesDue
    return i
  }

  /// Zmiana czekających próśb Multiplayera (odczyt skrzynki albo kart osób): sygnał na pasku i wiersz w otwartym menu.
  func waitingChanged() {
    render()
    if menuOpen { rebuild() }
  }
  /// Wiersze biurka superagenta w menu (postęp nauki, „Your notes are ready”): ukryte, nauka jest na liście startowej.
  static let showsDeskLines = false

  /// Sygnet z `StatusIcon.pdf` w rozmiarze strony PDF (12×18 pt), szablon; bez pliku — symbol zapasowy.
  /// Nowa prośba nie może wypchnąć sąsiednich ikon. Liczba pozostaje w etykiecie, podpowiedzi i samym menu.
  static func withWaitingDot(_ base: NSImage) -> NSImage {
    let img = NSImage(size: base.size, flipped: false) { rect in
      base.draw(in: rect)
      let d = min(rect.width, rect.height) * 0.32
      let dot = CGRect(x: rect.maxX - d, y: rect.maxY - d, width: d, height: d)
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).addClip()
      rect.fill(using: .clear)
      NSGraphicsContext.restoreGraphicsState()
      NSColor.black.setFill()
      NSBezierPath(ovalIn: dot).fill()
      return true
    }
    img.isTemplate = true
    return img
  }

  static func loadIcon() -> NSImage {
    if let url = Bundle.main.url(forResource: "StatusIcon", withExtension: "pdf"), let img = NSImage(contentsOf: url) {
      img.isTemplate = true
      return img
    }
    let img = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "modularOS") ?? NSImage(size: NSSize(width: 18, height: 18))
    img.isTemplate = true
    return img
  }

  // MARK: menu

  func menuNeedsUpdate(_ menu: NSMenu) {
    rebuild()
    fetchAgents()
  }

  func menuWillOpen(_ menu: NSMenu) { menuOpen = true }

  func menuDidClose(_ menu: NSMenu) {
    menuOpen = false
    // Wynik skoku, który przyszedł po zamknięciu menu, czeka do następnego otwarcia.
    jumpNotice = nil
  }

  /// Wejście układu z bieżącego stanu.
  func input() -> StatusMenuInput {
    let mode = AppModeWiring.shared
    var i = iconInput()
    i.update = updateEntry()
    i.runsDevice = mode.launched.runsDevice
    i.module = i.runsDevice ? moduleRow() : .absent
    i.modulePresent = ModuleDevice.usbPresence == .absent ? false : nil
    i.soundsOn = mode.soundsOn
    i.restartNeeded = mode.restartNeeded
    i.pending = daemonRow == .running ? badges.pending : 0
    i.version = GitUpdater.versionLabel
    // Wyłączony dodatek nie zostawia pozycji w menu i nie budzi swojego okablowania (sejf Secrets czyta pęk kluczy).
    let plugins = Plugins.standard
    i.remoteSignIn = plugins.isOn(.phone) && RemoteWiring.shared.menuLine
    i.glauka = plugins.isOn(.glauka)
    i.gallery = plugins.isOn(.gallery)
    i.secretsActive = plugins.isOn(.secrets) ? VaultWiring.shared.activeCount : nil
    i.notchLayout = NotchLayoutStore.shared.value
    i.multiplayer = plugins.isOn(.multiplayer)
    i.widgetShown = widgetShown
    i.focusNotice = jumpNotice
    i.agentSwitch = AgentSwitch.standard.enabled
    i.claudeCode = i.agentSwitch && HubController.claudeOnDisk(home: NSHomeDirectory())
    if Self.showsDeskLines {
      i.learnProgress = HubMenuState.shared.learnPercent
      i.notesReady = HubMenuState.shared.notesReady
    }
    return i
  }


  /// Klik w wiersz „N requests are waiting for you”: otwiera czekającą prośbę (People pod wcięciem albo Settings ›
  /// Multiplayer). Ukrytej sowy nie przywraca.
  @objc func openWaiting(_ sender: Any?) { MultiplayerWiring.shared.openWaiting() }

  /// Ta sama powierzchnia co przy sowie, także przed pierwszą parą i przy wyłączonym widgecie.
  @objc func openPeople(_ sender: Any?) { MultiplayerWiring.shared.openPeople() }

  /// „Customize notch…”: tryb dopasowania na prawdziwym wcięciu z pięcioma pytaniami w panelu obok (włącza się
  /// wyłącznie tym kliknięciem; bez osobnego okna).
  @objc func customizeNotch(_ sender: Any?) { CustomizeNotchMode.show(.full) }

  /// WP-REMOTE: zmiana oczekujących urządzeń albo otwarcie Ustawień — linia „A device wants to sign in”.
  func refreshRemote() { rebuild() }

  private func rebuild() {
    let entries = StatusMenuLayout.entries(input())
    guard entries != shownEntries || menu.items.isEmpty || headerLinked != widgetShown else { return }
    headerLinked = widgetShown
    shownEntries = entries
    menu.removeAllItems()
    let settings = L10n.t("menu.settings", "Settings…"), quit = L10n.t("menu.quit", "Quit modularOS")
    for e in entries {
      let item = StatusMenuItems.make(e, target: self, settingsTitle: settings, quitTitle: quit)
      // Nagłówek prowadzi do listy agentów: klik rozwija widget, gdy ten stoi przy wcięciu.
      if case let .header(status) = e, widgetShown {
        item.title = "Show agents"
        if #available(macOS 14.4, *) { item.subtitle = status } else { item.toolTip = status }
        item.action = #selector(openWidget(_:))
        item.target = self
        item.isEnabled = true
      }
      menu.addItem(item)
    }
  }

  /// Widget działa przy wcięciu (włączony i ma geometrię ekranu).
  private var widgetShown: Bool {
    WidgetSettingsStore.app.value.widgetEnabled && WidgetController.shared.geometry != nil
  }

  /// Lista otwarta z menu pozostaje dostępna aż do zamknięcia przez użytkownika.
  @objc func openWidget(_ sender: Any?) { WidgetController.shared.showAgentsFromMenu() }

  // MARK: akcje (StatusMenuActions)

  @objc func restartService(_ sender: Any?) { AppActions.shared.retryDaemon?() }

  /// Pozycja hooków = okno Health Check z kartą hooków (podgląd → zapis z `--expect`, `StatusModel`); bez hooków —
  /// karta instalacji. Woła ją też przewodnik (`StatusMenu.shared.updateHooks(nil)`).
  /// Onboarding 2 (projekt §2): pozycje hooków otwierają Set Up na kroku Connect.
  @objc func updateHooks(_ sender: Any?) { HubWindow.show(.connect) }

  /// Ta sama ścieżka co „Install now” w wierszu aktualizacji Health Check (`StatusFix.installUpdate`); przy samym
  /// przypomnieniu Sparkle (bez odłożonej instalacji) — okno Sparkle przez „Check for Updates”.
  @objc func installUpdate(_ sender: Any?) {
    if AppUpdater.shared.pendingInstallVersion != nil { AppUpdater.shared.resumePendingInstall() } else { AppUpdater.shared.checkNow() }
  }

  /// „Update modularOS… · N changes”: okno potwierdzenia z listą zmian (AKTUALIZACJE).
  /// „Update modularOS…”, „Restart to update…” albo „Couldn't prepare the update · Details” — `GitUpdater` wie, co pokazać.
  @objc func updateApp(_ sender: Any?) { GitUpdater.shared.menuAction() }

  /// Skok do sesji z podmenu albo z wiersza czekającego agenta, także do rozmowy w aplikacji Codex.
  @objc func jumpToAgent(_ sender: NSMenuItem) {
    lastJump &+= 1
    let jump = lastJump
    Self.focus(sender, via: .live(port: { [weak self] in self?.port ?? AppConfig.paths.port })) { [weak self] o in
      guard let self, self.lastJump == jump else { return }
      self.jumpNotice = AgentFocus.notice(o)
      if self.menuOpen { self.rebuild() }
      switch o {
      case .focused:
        log("menu.focus ok")
        if let b = AgentFocus.bundleToActivate(o) { WidgetController.activate(bundleId: b) }
      case .noTerminal, .declined:
        log("menu.focus \(AgentFocus.logClass(o))")
        TestRun.beep()
      case .unreachable:
        log("menu.focus unreachable")
        TestRun.beep()
      }
    }
  }

  /// Test i menu wybierają tę samą sesję. Link do rozmowy, uprawnienia oraz aktywowanie Codexa obsługuje usługa.
  static func focus(_ sender: NSMenuItem, via client: AgentFocusClient, done: @escaping (AgentFocusOutcome) -> Void) {
    guard let id = sender.representedObject as? String, !id.isEmpty else { return }
    client.focus(agentId: id, done: done)
  }

  @objc func repairDriver(_ sender: Any?) { AppActions.shared.repairDriver?() }

  @objc func toggleSounds(_ sender: Any?) { AppModeWiring.shared.toggleSounds() }

  @objc func toggleFocusTab(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    setFocus([id], on: sender.state != .on)
  }

  /// FOLLOW: pozycja podmenu „Following” — przez widget (zmiana widoczna od razu, nadpisanie 4 s).
  @objc func toggleFollow(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    let on = sender.state != .on
    WidgetController.shared.setFollow(id, on: on, kind: id.hasPrefix("agent:") || id.hasPrefix("p:") || id.hasPrefix("c:")
                                      ? .agent : .group, name: sender.title)
    snapshotAt = nil
  }

  /// FOLLOW: „Unfollow All” (`POST /api/follow/clear`).
  @objc func unfollowAll(_ sender: Any?) { unfollowAll(done: nil) }

  func unfollowAll(done: ((Bool) -> Void)?) {
    WidgetCommandClient.live(port: { [weak self] in self?.port ?? AppConfig.paths.port }).followClear { [weak self] o in
      log("menu.follow clear \(StatusMenu.outcomeClass(o))")
      DispatchQueue.main.async {
        self?.snapshotAt = nil
        self?.fetchAgents()
        done?(o == .ok)
      }
    }
  }

  /// „Clear Focus”: zdejmuje wszystkie skupione taby po kolei.
  @objc func clearFocus(_ sender: Any?) {
    setFocus((agents?.focusedTabs ?? []).map(\.id), on: false)
  }

  /// `POST /api/focus-mode` (limit 3 pilnuje demon: czwarty zastępuje najstarszy), po kolei; potem świeża migawka.
  /// `done(true)` = wszystkie zapisy przyjęte (Settings › Notifications pokazuje błąd przy „Clear”).
  func setFocus(_ ids: [String], on: Bool, allOk: Bool = true, done: ((Bool) -> Void)? = nil) {
    guard let id = ids.first else {
      fetchAgents()
      done?(allOk)
      return
    }
    WidgetCommandClient.live(port: { [weak self] in self?.port ?? AppConfig.paths.port }).focusMode(tabId: id, on: on) { [weak self] o in
      log("menu.focusmode \(on ? "on" : "off") \(StatusMenu.outcomeClass(o))")
      DispatchQueue.main.async {
        guard let self else { return }
        self.snapshotAt = nil
        var ok = allOk
        if case .ok = o {} else { ok = false }
        self.setFocus(Array(ids.dropFirst()), on: on, allOk: ok, done: done)
      }
    }
  }

  static func outcomeClass(_ o: WidgetCommandOutcome) -> String {
    switch o {
    case .ok: return "ok"
    case .refused: return "refused"
    case .unsupported: return "unsupported"
    case .unreachable: return "unreachable"
    }
  }

  @objc func restartForMode(_ sender: Any?) { AppModeWiring.shared.restartNow() }

  // Onboarding 2: dawne wejścia (Guide, Set Up This Mac, Health Check) prowadzą do jednego okna Set Up.
  @objc func showGuide(_ sender: Any?) { HubWindow.showHowItWorks() }

  @objc func setupMac(_ sender: Any?) { HubWindow.show(nil) }

  @objc func openNotes(_ sender: Any?) { HubWindow.show(.learn) }

  /// „Open Superagent…”: sesja dnia Superagenta w Terminal.app (otwarcie, wznowienie albo wysunięcie okna).
  @objc func askClaude(_ sender: Any?) { HubController.askClaudeFromMenu() }

  @objc func healthCheck(_ sender: Any?) { HubWindow.show(.thisMac) }
  @objc func openSecrets(_ sender: Any?) { VaultWiring.shared.openWindow(tab: .access) }

  @objc func openSettings(_ sender: Any?) { AppActions.shared.openSettings?() }

  @objc func checkUpdates(_ sender: Any?) {
    if GitUpdater.shared.enabled { GitUpdater.shared.checkNow(manual: true) } else { AppUpdater.shared.checkNow() }
  }

  /// Pozycja wyszarzona, gdy jej akcja nie ma wykonawcy (§3.3, kolumna „Wyłączona”).
  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(restartService(_:)): return AppActions.shared.retryDaemon != nil
    case #selector(updateHooks(_:)), #selector(healthCheck(_:)), #selector(showGuide(_:)), #selector(setupMac(_:)):
      return true
    case #selector(openSettings(_:)): return AppActions.shared.openSettings != nil
    case #selector(checkUpdates(_:)):
      return GitUpdater.shared.enabled ? !GitUpdater.shared.busy : AppUpdater.shared.canCheck
    case #selector(updateApp(_:)): return GitUpdater.shared.enabled && !GitUpdater.shared.checking
    case #selector(openWidget(_:)): return widgetShown
    case #selector(customizeNotch(_:)): return CustomizeNotchMode.available()
    case #selector(repairDriver(_:)): return AppActions.shared.repairDriver != nil
    default: return true
    }
  }

  // MARK: aktualizacje (WP2-21a)

  /// Sparkle: „Install Update X.Y.Z…” po „Później” albo przy przypomnieniu, inaczej „Check for Updates…” przy działającym
  /// aktualizatorze. Build lokalny (Sparkle wyłączony): „Update modularOS… · N changes”, gdy na main jest coś nowszego,
  /// inaczej „Check for Updates…” (`GitUpdater`, AKTUALIZACJE). nil = pozycji nie ma.
  private func updateEntry() -> StatusMenuUpdate? {
    let u = AppUpdater.shared
    if u.pendingInstallVersion != nil { return .install(version: u.pendingInstallVersion) }
    if badges.updateReminder { return .install(version: badges.updateReminderVersion) }
    if u.started { return .check }
    let g = GitUpdater.shared
    guard g.enabled else { return nil }
    // 17.11 aktualizacja w tle: gotowa > budowa > porażka > dostępna > sprawdź (`GitMenuUpdate.make`, testy w MOCore).
    let bg = GitMenuUpdate.make(enabled: true, background: g.prepareInBackground, state: g.backgroundState, check: g.lastCheck)
    if case .available = bg, let c = g.lastCheck { return .available(changes: c.changes) }
    return StatusMenuUpdate.from(bg)
  }

  /// Wynik sprawdzenia aktualizacji się zmienił (`GitUpdater`): przebudowa otwartego menu.
  func updatesChanged() {
    render()
    if menuOpen { rebuild() }
  }

  /// Wiersz modułu z `DisplayCoordinator` (WP2-11: backend, stan, brak sterownika) i dowodu obrazu `ViewerLease`
  /// (WP2-08, K0-31: dotyk w ostatnich 30 min albo „Widzę tablicę” po podłączeniu).
  static func liveModuleRow() -> DisplayIndicator {
    DisplayCoordinator.shared.indicator(imageProof: ViewerLease.shared.imageProof)
  }

  /// Wiersz demona aplikacji → stan dla `StatusMenuLayout` (`stopped` = błąd z ponowieniem).
  static func layoutDaemon(_ r: DaemonRow) -> StatusMenuDaemon {
    switch r {
    case .running: return .running
    case .starting: return .starting
    case .stopped, .failed: return .failed
    }
  }

  /// Stan nadzorcy → wiersz demona (`foreign`/`portConflict`/`fault` = błąd z „Restart Agents Service”; szczegóły
  /// w Health Check). `stopping` (tylko przy zamykaniu aplikacji, K0-03c) = wiersz stanu docelowego `stopped`.
  static func row(for s: SupervisorState) -> DaemonRow {
    switch s {
    case .running: return .running
    case .starting, .restarting, .unhealthy: return .starting
    case .stopping, .stopped: return .stopped
    case .fault, .foreign, .portConflict: return .failed
    }
  }
}

/// Łagodne przypomnienie o aktualizacji Sparkle (D4 v2 §10.2, D3 v2 §13.8): od 16.11 pozycja „Install Update X…”
/// w menu (wcześniej kropka na ikonie); wiersz „Dostępna wersja …” pokazuje Health Check (`AppUpdater.rowState`).
/// Woła wyłącznie `AppUpdater` (wątek główny).
enum UpdateBadge {
  static func show(version: String) {
    StatusMenu.shared.badges.updateReminderVersion = version
    StatusMenu.shared.badges.updateReminder = true
  }

  static func hide() { StatusMenu.shared.badges.updateReminder = false }
}
