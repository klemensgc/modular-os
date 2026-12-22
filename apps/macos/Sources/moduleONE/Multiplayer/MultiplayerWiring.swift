// „Other Macs” w aplikacji: jedna instancja `MultiplayerController` (MOCore) na prawdziwych zależnościach — sejf
// w pęku kluczy (`MultiplayerKeychain`), ramki do stdin dziecka przez `DaemonSupervisor.sendToChild` (ta sama rura co
// `remote.hello`, nie `host.sock`), bramka klucza z faktów o bundlu (`SecBundleChecker`, poza wątkiem głównym) i login
// z lokalnego `tailscale status --json` (`TailscaleProbe`, bez żadnej zmiany konfiguracji Tailscale).
// Bez dodatku Other Macs (`Plugins`) nic tu nie działa: ani ramki, ani odczyt sejfu, ani sonda Tailscale. Pary i klucz
// zostają w pęku i w usłudze nietknięte; po ponownym włączeniu (`pluginChanged`) wraca ten sam klucz.
// Cichy start (`MultiplayerArming`): dodatek jest włączony od razu, ale dopóki na tym Macu nie było pierwszego gestu
// (Turn on, Pair, przyjęcie pary w panelu) ani śladu wcześniejszego użycia, start aplikacji i wybudzenie nie
// uruchamiają sondy Tailscale i nie czytają pęku kluczy. Ramka `remote.hello` czeka wtedy w pamięci; pierwszy gest albo
// otwarcie strony w Ustawieniach przekazuje ją kontrolerowi.
// Bez przełącznika zapisanego gestem w panelu wychodzi najwyżej `enabled:false`. Log tylko klasami. Wątek główny;
// odczyt pęku kluczy kontrolera biegnie na własnej kolejce szeregowej (`MultiplayerVaultQueue.background`), więc
// systemowe okno pęku nie zatrzymuje wcięcia, menu paska ani zamykania aplikacji (`close()`).
// Strażnik wejścia (`MultiplayerServeGuard`) stoi obok kontrolera: dostaje każdą zmianę kontrolera (`onChange`),
// wybudzenie, zmianę sieci (`NWPathMonitor`) i takt co 30 s i odtwarza brakujące `tailscale serve`. Gdy usługa mówi
// `entranceHeld` (po aktualizacji nie został żaden własny Mac), wejście zostaje zdjęte do następnego parowania.
// W przebiegu testów stoi na atrapie, więc testy aplikacji nigdy nie wołają Tailscale.
import AppKit
import MOCore
import Network

/// Czy na tym Macu był już świadomy gest w Other Macs. Liczy się wyłącznie to, co leży poza pękiem kluczy (pęku przy
/// starcie nie czytamy): własny znacznik pierwszego gestu, flaga dodatku włączona ręcznie, pamięć par z wersji 2
/// (barwy głów, zamiary) oraz niezapisane wyłączenie. Wcześniejsze `switch-v1` bez żadnego z tych śladów wraca
/// przy pierwszym otwarciu strony w Ustawieniach (wtedy znacznik zapisuje się sam).
enum MultiplayerArming {
  /// Znacznik pierwszego gestu (UserDefaults, nie pęk kluczy).
  static let gestureKey = "multiplayer.gesture"

  static func armed(_ d: FlagStorage) -> Bool {
    if d.object(forKey: gestureKey) as? Bool == true { return true }
    if d.object(forKey: Flags.Key.multiplayer.rawValue) as? Bool == true { return true }
    for k in [MultiplayerPeopleLook.metalKey, MultiplayerPeopleLook.intentKey, MultiplayerController.pendingKey]
    where d.object(forKey: k) != nil { return true }
    return false
  }
}

/// Zależności, których wiring dotyka przy starcie i wybudzeniu (w testach atrapy z licznikami).
struct MultiplayerWiringDeps {
  var secrets: SecretStore
  var memory: FlagStorage
  var isOn: () -> Bool
  /// Sonda `tailscale status --json` (tylko odczyt; poza wątkiem głównym) z PATH powłoki logowania.
  var detect: @Sendable (_ pathEnv: String?) -> TailscaleSelfIdentity?
  var wake: NotificationCenter
  /// Strażnik wejścia i odczyt statusu usługi (w testach wyłączone).
  var watches: Bool
  /// Dodatek włączony albo wyłączony w czasie działania: takt znaków Maców przy wcięciu rusza albo staje bez restartu
  /// (`RightSurfaceStore.pluginChanged`).
  var band: () -> Void = {}
  /// `GET status` usługi.
  var status: (@escaping (MultiplayerStatus?) -> Void) -> Void = { $0(nil) }

  static var app: MultiplayerWiringDeps {
    MultiplayerWiringDeps(
      secrets: MultiplayerKeychain.store(log: { log($0) }), memory: UserDefaults.standard,
      isOn: { Plugins.standard.isOn(.otherMacs) }, detect: { TailscaleProbe(runner: ProcessTailscaleRunner(), pathEnv: $0).detectIdentity() },
      wake: NSWorkspace.shared.notificationCenter, watches: true, band: { RightSurfaceStore.shared.pluginChanged() },
      status: { done in
        MultiplayerClient(transport: LocalMultiplayerTransport(port: { AppConfig.paths.port })).status { done(try? $0.get()) }
      })
  }
}

final class MultiplayerWiring {
  static let shared = MultiplayerWiring(.app)

  let controller: MultiplayerController
  /// Strażnik wejścia z Tailscale (port 8443).
  let entrance: MultiplayerServeGuard
  /// Takt strażnika (co `entranceTick` s) i obserwator sieci: stoją od aktywacji do wyłączenia dodatku.
  private var entranceTimer: Timer?
  private var pathMonitor: NWPathMonitor?
  static let entranceTick: TimeInterval = 30
  private let deps: MultiplayerWiringDeps
  private let sink = SupervisorFrameSink()
  private var probing = false
  private var wakeObserver: NSObjectProtocol?
  /// PATH powłoki logowania (AppDelegate po sondzie środowiska) — sonda szuka tam `tailscale`.
  var loginPath: String?
  /// Ten przebieg aplikacji działa już w pełni (gest, ślad wcześniejszego użycia albo strona w Ustawieniach).
  private(set) var active = false
  /// Strażnik wejścia i obserwator wybudzenia stoją (do wyłączenia dodatku).
  private var running = false
  /// `remote.hello` przyszło, zanim przebieg ruszył: kontroler dostaje je przy aktywacji.
  private var helloWaiting = false
  /// Po aktualizacji z wersji 2 nie został żaden własny Mac: wejście zamknięte do następnego parowania.
  private(set) var entranceHeld = false
  /// Aktualizacja zdjęła pary z ludźmi (jedno zdanie na stronie Other Macs).
  private(set) var peopleRetired = false

  init(_ deps: MultiplayerWiringDeps) {
    self.deps = deps
    let vault = MultiplayerVault(store: deps.secrets, log: { log($0) })
    let checker = SecBundleChecker()
    let isOn = deps.isOn
    controller = MultiplayerController(
      vault: vault, sink: sink, flag: isOn,
      displayName: { Host.current().localizedName ?? "Mac" },
      checkBundle: { done in
        DispatchQueue.global(qos: .userInitiated).async {
          let d = MultiplayerKeyGate.decide(checker.facts())
          DispatchQueue.main.async { done(d) }
        }
      },
      log: { log($0) }, panelShipped: true, pendingStore: deps.memory, vaultQueue: .background())
    let c = controller
    // Włączony na tym Macu tak, jak to widać (ponowny odczyt pęku przy włączonym nie gasi strażnika).
    var held: () -> Bool = { false }
    let enabled = { [weak c] in (c?.shownOnThisMac ?? false) && !held() }
    entrance = TestRun.isActive
      ? MultiplayerServeGuard(runner: NoTailscale(), isExecutable: { _ in false }, isEnabled: enabled)
      : MultiplayerServeGuard(store: deps.memory, log: { log($0) }, isEnabled: enabled)
    held = { [weak self] in self?.entranceHeld ?? false }
    controller.onVaultRead = { [weak self] st in
      guard let self, self.rememberSwitch, st.switchedOn else { return }
      self.deps.memory.set(true, forKey: MultiplayerArming.gestureKey)
    }
    controller.onChange = { [weak self] in self?.entrance.update() }
  }

  /// Strona Other Macs była otwarta: włączony przełącznik z odczytu pęku zostaje zapamiętany jako gest.
  private var rememberSwitch = false

  /// Zamykanie aplikacji: kontroler nie czyta już pęku i nie wysyła ramek; wiszący odczyt nie jest oczekiwany.
  func close() { controller.close() }

  /// Logika panelu Settings › Other Macs: klient tras w procesie aplikacji (`LocalHTTP`), kopiowanie komendy
  /// do schowka (aplikacja jej nie wykonuje), potwierdzenia usunięcia oknem systemowym z „Cancel” jako przyciskiem
  /// domyślnym (Enter nie usuwa).
  /// Okno, przy którym potwierdzenie staje jako arkusz: klasyczne okno aplikacji (Settings) na ekranie, najpierw to
  /// z klawiaturą. nil (kliknięcie z sowy, okna schowane) = osobne okno na bieżącym pulpicie.
  static func sheetHost() -> NSWindow? {
    let ok = { (w: NSWindow?) -> Bool in
      guard let w = w as? SettingsPanelWindow else { return false }
      return w.isVisible && w.isOnActiveSpace && !w.isMiniaturized && w.attachedSheet == nil
    }
    if ok(NSApp.keyWindow) { return NSApp.keyWindow }
    if ok(NSApp.mainWindow) { return NSApp.mainWindow }
    return NSApp.orderedWindows.first { ok($0) && $0.title == "Settings" }
  }

  func makePanel(port: @escaping () -> Int, serviceTooOld: Bool) -> MultiplayerPanel {
    let name = TailscaleProbe.commandName(TailscaleProbe.install(pathEnv: loginPath))
    return MultiplayerPanel(
      controller: controller, client: MultiplayerClient(transport: LocalMultiplayerTransport(port: port)),
      command: MultiplayerPane.command(name), thisMac: Host.current().localizedName ?? "Mac", serviceTooOld: serviceTooOld,
      copy: { s in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
      },
      confirm: { title, detail, button, done in
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        a.alertStyle = .warning
        a.addButton(withTitle: "Cancel")
        let b = a.addButton(withTitle: button)
        b.hasDestructiveAction = true
        b.keyEquivalent = ""
        // Arkusz przy oknie Settings; bez okna alert modalny na bieżącym pulpicie (`Modals`, #343).
        Modals.present(a, on: MultiplayerWiring.sheetHost(), .multiplayerRemove) { r in done(r == .alertSecondButtonReturn) }
      },
      log: { log($0) },
      gesture: { [weak self] in self?.gesture() })
  }

  /// Status usługi: czy wejście ma zostać zamknięte i czy aktualizacja zdjęła pary z ludźmi.
  private func readStatus() {
    deps.status { [weak self] st in
      guard let self, let st, self.running else { return }
      self.peopleRetired = st.peopleRetired
      guard st.entranceHeld != self.entranceHeld else { return }
      self.entranceHeld = st.entranceHeld
      if st.entranceHeld { self.entrance.switched(false) } else { self.entrance.kick() }
    }
  }

  /// Spięcie z nadzorcą i zdalnym dostępem (AppDelegate, przed `sup.start()`): ramki po każdym `remote.hello`.
  func attach(_ sup: DaemonSupervisor, remote: RemoteController) {
    sink.supervisor = sup
    remote.onHello = { [weak self] in self?.helloSent() }
    pluginChanged()
  }

  /// `remote.hello` wysłane do nowego dziecka usługi. Przed pierwszym gestem kontroler go nie widzi (nie czyta sejfu
  /// i nie wysyła ramek); wiadomość czeka do aktywacji.
  func helloSent() {
    guard active else { helloWaiting = true; return }
    controller.helloSent()
  }

  /// Dodatek włączony albo wyłączony (start aplikacji, przełącznik w Settings › Plugins). Włączony u osoby po
  /// pierwszym geście (albo ze śladem wcześniejszego użycia): sonda, strażnik wejścia, obserwator wybudzenia
  /// i ponowne wyliczenie stanu. Włączony bez gestu: nic z tego (cichy start). Wyłączony: wszystko to stoi, a usługa,
  /// która dostała wcześniej `enabled:true`, dostaje jedno `enabled:false`.
  func pluginChanged() {
    deps.band()
    if deps.isOn() {
      if active || MultiplayerArming.armed(deps.memory) { activate() }
    } else {
      running = false
      stopEntrance()
      if let o = wakeObserver {
        deps.wake.removeObserver(o)
        wakeObserver = nil
      }
    }
    controller.refresh()
    entrance.update()
  }

  /// Pierwszy świadomy gest w panelu (Turn on, Pair, przyjęcie albo potwierdzenie pary): znacznik zostaje na
  /// następne starty, a ten przebieg rusza od razu, zanim gest dotknie sejfu. Parowanie otwiera też wejście.
  func gesture() {
    deps.memory.set(true, forKey: MultiplayerArming.gestureKey)
    entranceHeld = false
    guard deps.isOn() else { return }
    activate()
  }

  /// Ten przebieg działa w pełni: kontroler dostaje czekające `remote.hello`, sonda, strażnik
  /// wejścia i obserwator wybudzenia. Drugie wywołanie nic nie powtarza poza sondą.
  private func activate() {
    if !active {
      active = true
      if helloWaiting {
        helloWaiting = false
        controller.helloSent()
      }
    }
    runProbe()
    guard !running else { return }
    running = true
    if deps.watches {
      startEntrance()
    }
    if wakeObserver == nil {
      wakeObserver = deps.wake.addObserver(
        forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.woke() }
    }
  }

  /// Wybudzenie: sonda i odczyt wejścia z wyzerowaną przerwą (strażnik odtwarza wejście, gdy go brak).
  private func woke() {
    runProbe()
    entrance.woke()
  }

  /// Takt strażnika wejścia i obserwator zmian sieci (sam strażnik nic nie robi przy wyłączonym dodatku).
  private func startEntrance() {
    if entranceTimer == nil {
      let t = Timer(timeInterval: Self.entranceTick, repeats: true) { [weak self] _ in
        self?.readStatus()
        self?.entrance.tick()
      }
      RunLoop.main.add(t, forMode: .common)
      entranceTimer = t
    }
    if pathMonitor == nil {
      let m = NWPathMonitor()
      m.pathUpdateHandler = { [weak self] _ in DispatchQueue.main.async { self?.entrance.networkChanged() } }
      m.start(queue: DispatchQueue(label: "com.receptionos.moduleone.multiplayer.path", qos: .utility))
      pathMonitor = m
    }
    readStatus()
    entrance.update()
  }

  private func stopEntrance() {
    entranceTimer?.invalidate()
    entranceTimer = nil
    pathMonitor?.cancel()
    pathMonitor = nil
  }

  /// Otwarcie strony Other Macs w Ustawieniach: sonda i, przy włączonym dodatku,
  /// ten przebieg rusza, żeby stan usługi zgadzał się z tym, co pokazuje panel. Zapisany wcześniej włączony
  /// przełącznik (`switch-v1`) zapisuje wtedy znacznik gestu na następne starty.
  func probe() {
    guard deps.isOn() else { return }
    rememberSwitch = true
    activate()
    // Odczyt pęku biegnie w tle: wynik zapisuje znacznik w `onVaultRead`; ostatni znany stan od razu.
    if controller.vaultState.switchedOn { deps.memory.set(true, forKey: MultiplayerArming.gestureKey) }
  }

  /// Adres i login tego Maca z lokalnego Tailscale (tylko przy fladze i aktywnym przebiegu; wynik do kontrolera,
  /// ramka tylko przy zmianie).
  private func runProbe() {
    guard deps.isOn(), active, !probing else { return }
    probing = true
    let detect = deps.detect, path = loginPath
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let id = detect(path)
      log("mp.tailscale \(id == nil ? "none" : (id?.login == nil ? "no-login" : "ok"))")
      DispatchQueue.main.async {
        guard let self else { return }
        self.probing = false
        self.controller.setSelf(address: id?.address, login: id?.login)
      }
    }
  }
}
