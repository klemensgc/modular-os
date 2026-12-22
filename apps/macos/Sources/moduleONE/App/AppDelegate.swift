// Cykl życia moduleONE (D3 v2 §3.1–3.2, K0-02, K0-03c, K0-09, K0-30; WP2-07 — pierwszy pisarz tego pliku).
// Kolejka pisarzy (WP2.md): WP2-07 → 06, 08, 11 → 09 → 12 → 24 → 20 → 25 → 16 → 21a → 21b → 27 → 22; każdy pakiet
// dopina swoją usługę w miejscu oznaczonym „WP2-xx” poniżej, w kolejności kroków D3 §3.1. Wpięcia 24 i 20 (z ich
// dzienników) dopisał pakiet scalający WP2-wpiecie (K0-40f): most strona ↔ host (`BoardBridge`: pid dziecka, takt
// zaufanego demona od startu modułu, świeża kontrola po zmianie stanu nadzorcy, panel modułu schowany na czas
// Ustawień systemowych) i zamykanie z czekaniem na `DisplayCoordinator.stop(deadlineMs:completion:)` (K0-35c).
// Wpięcie 27 (most zrzutu ekranu zaraz po starcie `BoardBridge`, K0-21c) dopisał pakiet WP2-wpiecie-2 (K0-40h).
// Wpięcie 25 (most głosu po moście zrzutu, odczyt ustawień głosu po każdym `running`) dopisał pakiet WP2-25.
// Wpięcia 16 i 21a dopisał pakiet WP2-wpiecie-3 (K0-40i): okno „Stan” z menu statusu (`AppActions.openStatus`),
// aktualizator w kroku 12 (bramka startu w `AppUpdater`: Sparkle, Team ID, klucz G1, kanał https), bez drugiego pytania
// o pracę w toku przy restarcie z aktualizacji, historia stanów nadzorcy i stan dotyku dla Stanu (K0-32c).
//
// `applicationDidFinishLaunching` — kolejność jest kontraktem (D3 §3.1), każdy krok loguje `lifecycle.<krok>`:
//   1 log · 2 jedna instancja · 3 miejsce aplikacji (poza Aplikacjami tylko okno „Przenieś”, koniec startu) ·
//   4 starsze instalacje (WP2-15) · 5 środowisko z powłoki logowania (w tle, ≤5 s) → 6 demon (`DaemonSupervisor`,
//   zdrowie w tle, UI nie czeka) → 7 `host.sock` po każdym `running` (`HostLink.follow`, WP2-09) ·
//   8 menu główne i menu statusu ·
//   9 moduł (dotyk, sterownik, obecność USB + przycisk, `DisplayCoordinator` z backendem z flagi — dziś Compat;
//   Evict, odbijacz; WP2-11; lease widza obu powierzchni `ViewerLease`, WP2-08) ·
//   10 hooki po `running` albo po 10 s bez niego (WP2-06) · 11 kreator (WP2-12) albo okno tablicy na Macu, jeśli było
//   otwarte przy wyjściu (`MacBoardWindow`, WP2-08) · 12 aktualizacje (WP2-21a).
// `applicationShouldTerminate`: liczniki pracy w toku (`DaemonClient.busySnapshot`) → przy > 0 pytanie „N zadań
// w toku zostanie przerwanych…” [Zakończ] [Anuluj] → `.terminateLater`: `DisplayCoordinator.stop(deadlineMs: 2000)`
// i dopiero w jego completion (urządzenie zwolnione — DirectUSB zamyka się z kolejki tła, K0-35c — albo 2 s bez
// potwierdzenia) dotyk i panel → `HostLink.close` → `DaemonSupervisor.stop` (SIGTERM, ≤6 s, SIGKILL) →
// `reply(toApplicationShouldTerminate: true)` dopiero w completion stopu (K0-03c: stan `.stopped` jest już wtedy
// opublikowany); zabezpieczenie 10 s. Bez nadzorcy (tryb deweloperski) też `.terminateLater` z odpowiedzią po
// completion koordynatora. Bez pytania przy SIGTERM i po `Relaunch` (pytanie już padło). Wszystko na wątku głównym
// poza sondą powłoki.
import ApplicationServices
import Cocoa
import IOKit.hid
import MOCore

final class AppDelegate: NSObject, NSApplicationDelegate {
  /// Nadzorca demona; nil w trybie deweloperskim bez `MO_NODE`/`MO_DOCKD`, w trybie „Przenieś” i przed krokiem 6.
  private(set) var supervisor: DaemonSupervisor?
  /// Wynik kroku 5 (Stan, WP2-16: ostrzeżenie przy zapasie).
  private(set) var loginEnv: LoginShellResult?
  /// Werdykt kroku 3.
  private(set) var location: AppLocationVerdict = .development
  /// Język interfejsu i `LANG` zapasowego (`language` z settings.json demona; przed startem demona tylko odczyt).
  private(set) var language = "en"

  private var hid: IOHIDManager?
  private var hidAccessTimer: Timer?
  private var signalSources: [DispatchSourceSignal] = []
  private var daemonReadyFired = false
  private var daemonReadyTimer: Timer?

  /// Zamknięcie w toku (pytanie albo zatrzymywanie).
  private var terminating = false
  private var replied = false
  /// Pytanie o pracę w toku już padło (Relaunch) albo nie ma komu go zadać (SIGTERM).
  private var skipBusyQuestion = false

  /// Restarty i ostatni znany kod wyjścia demona (Stan, D3 §6.1) — ze stanów nadzorcy, bo `DaemonSupervisor` nie
  /// wystawia licznika ani kodu (K0-32c).
  private(set) var supervisorHistory = SupervisorHistory()
  /// Dotyk modułu uruchomiony (`Touch.start` z menedżerem HID; Stan, wiersz dotyku).
  var touchStarted: Bool { hid != nil }

  // MARK: start

  /// Przyczyna okien startowych: `.launch` (start przez człowieka: Finder, Dock, Spotlight, restart z pytania
  /// o aktualizację) albo `.programmatic` przy starcie z logowania, gdy nikt na okno nie czeka: okno widoczne, ale bez
  /// zabierania klawiatury (wzorzec `wasLaunchedAtLogin` z biblioteki LaunchAtLogin).
  private var launchCause: WindowRaiseCause = .launch

  /// Start jako rzecz otwierana przy logowaniu: zdarzenie `kAEOpenApplication` z `keyAELaunchedAsLogInItem`
  /// (ważne tylko w czasie `applicationDidFinishLaunching`; działa też przy `SMAppService.mainApp`).
  static func launchedAtLogin(_ event: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent) -> Bool {
    guard let e = event, e.eventID == kAEOpenApplication else { return false }
    return e.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    launchCause = AppDelegate.launchedAtLogin() ? .programmatic : .launch
    // 1. Dziennik (`App/Log.swift`: stderr + `moduleone-app.log`, K0-32b). Język przed pierwszym tekstem.
    language = AppDelegate.storedLanguage(settingsFile: AppConfig.paths.settings)
    L10n.language = language
    BoardWebConfig.setInitialLanguage(language)          // `__mo.lang` obu widoków tablicy (WP2-08)
    let info = Bundle.main.infoDictionary ?? [:]
    lifecycleLog("log", "start \(launchCause == .launch ? "przez człowieka" : "z logowania") pid \(getpid()) wersja \(info["CFBundleShortVersionString"] as? String ?? "-") (\(info["CFBundleVersion"] as? String ?? "-")) język \(language)")

    // 2. Jedna instancja.
    switch SingleInstance.acquire() {
    case .acquired: lifecycleLog("single-instance", "blokada przejęta")
    case .busy: SingleInstance.handOffAndExit()
    case let .unavailable(cls): lifecycleLog("single-instance", "blokada niedostępna (\(cls)) — start bez niej")
    }

    // 3. Miejsce aplikacji (K0-02). Poza Aplikacjami: tylko okno „Przenieś” i menu z ⌘Q — dalsze kroki nie ruszają.
    location = AppLocation.check()
    lifecycleLog("location", location.logDescription)
    installSignalHandlers()
    WindowPlacement.install()
    // Okno wywołane gestem człowieka wychodzi nad okna innych aplikacji (`WindowRegistry`, `WindowRaise`).
    WindowRegistry.shared.watchInput()
    Relaunch.willTerminate = { [weak self] in self?.skipBusyQuestion = true }
    if case let .mustMove(problem) = location {
      MainMenu.install()
      WindowRegistry.shared.raising(launchCause, source: .launch) { AppLocation.showMoveScreen(problem) }
      return
    }

    // 3a. Dodatki (Settings › Plugins) przed ich pierwszym odczytem: rejestr na tym samym pliku ustawień widgetu co
    //     okno i widget, jednorazowe wyłączenie dodatków po aktualizacji PRZED okablowaniem Multiplayera, zdalnego
    //     dostępu, Sejfu i głosu (kroki 5–9) i przed menu paska. Legendy klawiszy pozostałych okien z ustawienia.
    AppDelegate.preparePlugins()

    // 4. Starsze instalacje (Installer/LegacyMigration.swift, tylko odczyt) — WP2-15 tutaj.

    // 5–6. Środowisko z powłoki logowania (≤5 s, poza wątkiem głównym), potem demon. UI nie czeka.
    startLoginEnvAndDaemon()

    // 8. Menu główne i menu statusu.
    MainMenu.install()
    installStatusMenu()
    lifecycleLog("menu", "menu główne i pasek stanu")

    // 9. Moduł: dotyk, sterownik, obecność USB, koordynator transportu (WP2-11), Evict, odbijacz — tylko w trybie
    //    `device` (UX1 P2; domyślnie „Notch only”: bez sterownika, ekranu modułu i okna tablicy).
    AppModeWiring.shared.install()
    startModule()

    // 9a. Widget przy wcięciu z głosem do Glauki (WP-DESKTOP DT-22, `DesktopWiring`): po moście głosu z kroku 9,
    //     przed aktualizatorem. Widget startuje dopiero po onboardingu i tylko, gdy nie jest wyłączony w Ustawieniach.
    DesktopWiring.shared.install()
    lifecycleLog("widget", "wpięty")

    // 11. Żadne okno nie otwiera się samo: aplikację prowadzi wcięcie i Settings. Wyjątkiem jest okno tablicy w trybie
    //     testowym, jeśli było otwarte przy poprzednim wyjściu (`window.board.wasOpen`).
    if MacBoardWindow.wasOpen, AppModeWiring.shared.current.showsBoardWindow {
      // Odtworzenie okna przy starcie bez gestu (np. po cichej aktualizacji): bez kradzieży klawiatury. Start z Findera
      // albo Docka i tak aktywuje aplikację (LaunchServices), wtedy okno wychodzi zwykłą drogą.
      WindowRegistry.shared.raising(.programmatic, source: .launch) { MacBoardWindow.show() }
      lifecycleLog("board-window", "okno tablicy otwarte przy wyjściu — pokazane")
    }
    // 12. Aktualizacje (`Updates/Updater.swift`, WP2-21a): `AppUpdater` sam sprawdza bramkę (Sparkle wkompilowany,
    //     podpis z Team ID, `SUPublicEDKey` z G1, `SUFeedURL` https); przy zamkniętej bramce kontroler Sparkle nie
    //     powstaje, a pozycja „Sprawdź aktualizacje…” w menu statusu jest ukryta (powód w Stanie).
    AppUpdater.shared.start()
    let updater = AppUpdater.shared
    lifecycleLog("updates", updater.started ? "aktualizator uruchomiony"
                                            : "wyłączone (\(updater.gate.map(\.rawValue).joined(separator: ",")))")
    // 12a. Build lokalny (Sparkle wyłączony): aktualizacja jednym przyciskiem z gita (`Updates/GitUpdater.swift`,
    //      AKTUALIZACJE) — sprawdzenie minutę po starcie i co 6 h, wynik poprzedniej aktualizacji po restarcie.
    GitUpdater.shared.start()
  }

  // MARK: kroki 5–7, 10: demon

  private func startLoginEnvAndDaemon() {
    let lang = language
    lifecycleLog("login-env", "sonda powłoki logowania w tle")
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let env = LoginShellEnv.current(language: lang)
      // 5a. Gotowa aplikacja z obrazu .dmg: migawka instalacji ze źródeł i decyzja startu (≤3 s, tylko odczyt).
      //     Budowa ze źródeł: zawsze `.normal`, bez odczytów.
      let start = ReadyAppWiring.shared.evaluate()
      DispatchQueue.main.async { self?.startDaemon(loginEnv: env, start: start) }
    }
  }

  private func startDaemon(loginEnv env: LoginShellResult, start: ReadyAppStart = .normal) {
    loginEnv = env
    guard !terminating else { lifecycleLog("daemon", "pominięty — zamykanie w toku"); return }
    let daemon: DaemonLocation
    if Bundle.main.bundleURL.pathExtension.lowercased() == "app" {
      daemon = .bundle(Bundle.main.bundlePath)
    } else if let dev = DaemonLocation.development(env: ProcessInfo.processInfo.environment) {
      daemon = dev
    } else {
      lifecycleLog("daemon", "tryb deweloperski bez MO_NODE/MO_DOCKD — tablica z demona spoza aplikacji")
      StatusMenu.shared.daemonFromHealth = true           // wiersz demona z `/api/health` (D3 §3.2: trzy teksty)
      StatusMenu.shared.startPolling(port: AppConfig.paths.port)
      scheduleDaemonReadyFallback()
      return
    }
    // Telemetria: klient przed nadzorcą (błąd startu usługi też ma gdzie trafić); budowa bez tokenu nic nie zbiera.
    TelemetryWiring.shared.install(paths: AppConfig.paths, loginEnv: env.env)
    do {
      let sup = try DaemonSupervisor(location: daemon, loginEnv: env.env,
                                     appVersion: DaemonSupervisor.appVersion(info: Bundle.main.infoDictionary), log: { log($0) })
      supervisor = sup
      // WP-REMOTE §11: po każdym starcie dziecka `remote.hello` + `remote.state` (rekord z pęku kluczy).
      RemoteWiring.shared.loginPath = env.env["PATH"]
      RemoteWiring.shared.attach(sup)
      VaultWiring.shared.attach(sup)   // sejf (2A): po RemoteWiring — łańcuch onChildStarted
      // Multiplayer: ramki tą samą rurą po `remote.hello`; bez flagi `experimental.multiplayer` nic nie wychodzi.
      MultiplayerWiring.shared.loginPath = env.env["PATH"]
      MultiplayerWiring.shared.attach(sup, remote: RemoteWiring.shared.controller)
      // Telemetria: ramki `telemetry.state` i `telemetry.key` tą samą rurą, po ramkach Multiplayera.
      TelemetryWiring.shared.attach(sup, remote: RemoteWiring.shared.controller)
      // Zaufany demon (WP2-24, K0-31b): pid dziecka wprost z nadzorcy (bez odczytu przez `NSApp.delegate`).
      BoardBridge.shared.childPID = { [weak sup] in sup?.childPID }
      sup.onStateChange = { [weak self] s in DispatchQueue.main.async { self?.daemonStateChanged(s) } }
      ReadyAppWiring.shared.attach(sup)
      // Usługa rusza razem z aplikacją. Wyjątek: na tym Macu jest też budowa ze źródeł i nikt nie wybrał tej kopii
      // (`ReadyAppStart.chooseFirst`): wtedy każde „uruchom” prowadzi do wiersza „Use this app” w Settings › General.
      AppActions.shared.retryDaemon = { [weak sup] in
        guard let sup else { return }
        guard ReadyAppWiring.shared.start.startsService else { SettingsWindow.show(section: .general); return }
        if case .stopped = sup.state { sup.start() } else { sup.retry() }
      }
      ReadyAppWiring.shared.onServiceAllowed = { [weak sup] in
        sup?.start()
        lifecycleLog("daemon", "usługa po wyborze tej kopii")
      }
      // Praca w toku liczy się tylko u własnego demona: obcy (`foreign`, `portConflict`) nie kończy się z aplikacją.
      Relaunch.busyProbe = { [weak sup] done in
        guard let sup, case .running = sup.state else { done(.unreachable); return }
        DaemonClient(port: sup.paths.port).busySnapshot(completion: done)
      }
      StatusMenu.shared.startPolling(port: sup.paths.port)
      scheduleDaemonReadyFallback()
      guard start.startsService else {
        StatusMenu.shared.daemonRow = .stopped
        lifecycleLog("daemon", "obok budowa ze źródeł: usługa czeka na wybór")
        return
      }
      sup.start()
      lifecycleLog("daemon", "nadzorca uruchomiony (\(Bundle.main.bundleURL.pathExtension == "app" ? "bundel" : "MO_NODE/MO_DOCKD"))")
    } catch {
      lifecycleLog("daemon", "nadzorca nie wystartował: \(error)")        // DockPathsError: bez ścieżek w opisie
      StatusMenu.shared.daemonRow = .failed
      TelemetryWiring.shared.client?.noteError(site: .supervisorStart, class: Telemetry.errorClass(error))
      TelemetryWiring.shared.serviceDown()
    }
  }

  private func daemonStateChanged(_ s: SupervisorState) {
    supervisorHistory.observe(s)
    TelemetryWiring.shared.supervisorChanged(s)
    StatusMenu.shared.daemonRow = StatusMenu.row(for: s)
    // 7. Host `host.sock` (WP2-09, D3 §4.7): przy każdym `running` klient gniazda tego dziecka (peer pid = dziecko),
    //    przy każdym innym stanie rozłączenie — także po restarcie demona, nie tylko przy pierwszym `running`.
    if let sup = supervisor { HostLink.shared.follow(s, supervisor: sup) }
    if case .running = s {
      daemonReady(running: true)
      VoiceBridge.shared.refreshSettings()                 // WP2-25: `voice.*` i `transcriptionWav` nowego demona
      WidgetVoice.shared.refreshDaemonInfo()               // DT-9/DT-10: limit wiadomości, język czytania
      if let sup = supervisor { AppModeWiring.shared.pushSounds(port: sup.paths.port) }  // UX1 P3: dźwięk z aplikacji
    }
    // Zaufany demon (WP2-24): restart demona = nowy pid → świeży `lsof` od razu, bez czekania na takt 30 s.
    BoardBridge.shared.daemonStateChanged()
  }

  /// Krok 10 (i 7) najpóźniej 10 s po starcie demona, także gdy `running` nie przyszło.
  private func scheduleDaemonReadyFallback() {
    daemonReadyTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
      self?.daemonReady(running: false)
    }
  }

  /// Pierwsze `running` nadzorcy albo 10 s bez niego (D3 §3.1 pkt 7 i 10).
  private func daemonReady(running: Bool) {
    guard !daemonReadyFired else { return }
    daemonReadyFired = true
    daemonReadyTimer?.invalidate()
    daemonReadyTimer = nil
    lifecycleLog("daemon-ready", running ? "running" : "10 s bez running")
    // 7. Host `host.sock` — `HostLink.shared.follow` w `daemonStateChanged` (każde `running`, WP2-09); tu nic, bo bez
    //    `running` (10 s bez niego) hosta nie ma.
    // 10. Hooki (K0-16, WP2-06): `hooks status --json` przez `DaemonCLI` (ten sam node, dockd.cjs, env i cwd co
    //     demon), bez automatycznej instalacji; „nieaktualne” → kropka na ikonie, pełny wynik dla Stanu (WP2-16).
    //     Bez nadzorcy (tryb deweloperski bez MO_NODE/MO_DOCKD) — „niedostępne”, bez kropki.
    guard !terminating else { return }
    HooksMonitor.shared.observe { StatusMenu.shared.badges.hooksOutdated = $0.badge }
    HooksMonitor.shared.start(supervisor: supervisor)
    refreshAgentLink()
  }

  /// Polecenie `modularos-app` wskazuje ten pakiet (aplikacja mogła zmienić miejsce): raz przy starcie, w tle,
  /// `dockd agent-link refresh`. Usługa przepisuje tylko własny skrypt i niczego nie zakłada.
  private func refreshAgentLink() {
    let app = Bundle.main.bundlePath
    guard AgentLinkRefresh.shouldRun(appPath: app),
          let cli = HooksMonitor.shared.cli else { return }
    DispatchQueue.global(qos: .utility).async {
      switch cli.agentLinkRefresh(app: app) {
      case let .success(result): log("agent-link.refresh result=\(result)")
      case .failure: log("agent-link.refresh błąd")
      }
    }
  }

  // MARK: krok 8: menu statusu

  private func installStatusMenu() {
    let m = StatusMenu.shared
    // Wiersz modułu liczy `StatusMenu.liveModuleRow()` sam (WP2-24, K0-32b) — bez podmiany źródła tutaj.
    // Okno tablicy na Macu (WP2-08): menu Okno → Tablica ⌘1, menu statusu, ponowne otwarcie aplikacji — od UX1 P1/P2
    // wyłącznie w trybie z tablicą testową; `AppActions.openBoard` ustawia `AppModeWiring` (krok 9).
    // „Settings…” ⌘, (WP-DESKTOP DT-19): minimalne Ustawienia (General, Voice, Claude Code, moduleONE).
    AppActions.shared.openSettings = { _ = SettingsWindow.show() }
    // „Moduł: brak sterownika — napraw…” (wiersz tylko przy podłączonym module i Compat w `fault(.driver*)`):
    // jedno polecenie administratora z bundla (K0-34); przy błędzie innym niż odmowa/anulowanie — instalator systemu.
    AppActions.shared.repairDriver = { [weak self] in
      UsbDisplayDriver.shared.install(language: self?.language ?? "en") { r in
        if case .failed = r { UsbDisplayDriver.shared.openInstaller() }
      }
    }
    m.boardVisible = {
      ModuleBoardController.shared.board?.panel.isVisible == true || WindowRegistry.shared.isVisible(.board)
    }
    m.install()
  }

  // MARK: krok 9: moduł

  private func startModule() {
    // UX1 P2: sterownik, ekran modułu, dotyk, Evict i płot kursora tylko w trybie `device`; w pozostałych zostają
    // powierzchnie tablicy dla trybu testowego (lease widza, most strony) i mosty zrzutu i głosu (widget ich używa).
    let device = AppModeWiring.shared.launched.runsDevice
    var modulePresent = false
    if device {
      // Transport obrazu (WP2-11): pamięć ekranu modułu (przed Pulpitem — jego wywołanie zwrotne ekranów widzi już
      // unieważnioną pamięć), sterownik (stan D3 §7.1), obecność USB z IORegistry + przycisk HID, koordynator. Compat
      // robi to, co dawniej `ensureUsbDisplay` + `syncScreen` + obserwator ekranów tutaj: UsbDisplay raz na
      // podłączenie, panel przy każdej zmianie ekranów.
      ModuleScreen.startCache()
      UsbDisplayDriver.shared.start()
      ModuleDevice.start()
      // Monitorowanie wejścia: dotyk na wyłączność tylko z nadaną zgodą (D3 §3.1 pkt 9); po nadaniu — Relaunch
      // (H-D3-04: samo ponowne otwarcie HID może nie wystarczyć). Monit tylko przy podłączonym module (WP-DESKTOP,
      // zwiad §0 pkt 12: aplikacja działa bez modułu) — bez modułu monity czekają na jego podłączenie
      // (`awaitModuleForPermissions`).
      modulePresent = ModuleDevice.usbPresence != .absent
      if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted {
        startTouch()
      } else if modulePresent {
        awaitInputMonitoring()
      }
      WindowPlacement.moduleScreen = { DisplayCoordinator.shared.moduleScreen }
      DisplayCoordinator.shared.start()
    }
    // Lease widza obu powierzchni (WP2-08, K0-31) do demona, który serwuje stronę tablicy.
    ViewerLease.shared.start(port: BoardWebConfig.origin.port)
    // Most strona ↔ host (WP2-24): takt zaufanego demona i obserwator koordynatora od startu (nie dopiero przy
    // pierwszym widoku); panel modułu schowany na czas głębokiego łącza do Ustawień systemowych (K0-30, D3 §3.8).
    BoardBridge.shared.start()
    if device {
      Permissions.shared.willOpenSystemSettings = { _ in ModuleBoardController.shared.suspendForSystemSettings() }
    }
    // Zrzut ekranu (WP2-27, K0-21c): most dostaje `BoardShooter` → `__mo.shot = true`, `{shot:"capture"}` → zrzut
    // (zgoda Nagrywanie ekranu tylko odczytana — prośba dopiero w ścieżce gestu).
    ScreenShot.install()
    // Głos (WP2-25, K0-22): most dostaje `BoardVoice` → `__mo.voice` z `VoiceInfo.make` (silnik z ustawień demona
    // i zgód), `{voice:"start"}` → nagrywanie w aplikacji (SF albo whisper przez demona); pierwszy odczyt ustawień.
    VoiceBridge.install()
    guard device else {
      lifecycleLog("module", "pominięty — tryb \(AppModeWiring.shared.launched.rawValue) (bez sterownika i ekranu modułu)")
      return
    }
    // Dostępność (Evict): prośba systemu tylko przy podłączonym module (zwiad §0 pkt 12); Evict sprawdza zgodę
    // i wyłącznik `settings.evictWindows` sam.
    if modulePresent, !AXIsProcessTrusted() {
      _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
    }
    if !modulePresent { awaitModuleForPermissions() }
    Evict.start()
    // Mysz nie wjeżdża na ekran modułu w trybie tablicy (Display/ModuleScreen.swift).
    ModuleScreen.installCursorFence()
    ScrollAudit.installSignal()
    log("przewijanie: zrzut stanu na żądanie — kill -USR1 \(getpid())")
    Pulpit.installSignal()
    log("tryb: tablica ↔ pulpit na żądanie — kill -USR2 \(getpid()) albo scripts/tryb.sh")
    lifecycleLog("module", "\(DisplayCoordinator.shared.activeKind?.logName ?? "-"): koordynator, usb \(ModuleDevice.usbPresence), dotyk \(hid == nil ? "czeka na zgodę" : "przejęty"), Evict, odbijacz")
  }

  /// Bez modułu przy starcie: monity Monitorowania wejścia i Dostępności dopiero po pierwszym podłączeniu modułu.
  private func awaitModuleForPermissions() {
    let needsInput = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted
    guard needsInput || !AXIsProcessTrusted() else { return }
    log("moduł nieobecny — monity Monitorowania wejścia i Dostępności czekają na podłączenie modułu")
    var token: UUID?
    token = ModuleDevice.observePresence { [weak self] in
      guard ModuleDevice.usbPresence == .present else { return }
      if let t = token { ModuleDevice.removePresenceObserver(t) }
      token = nil
      guard let self, !self.terminating else { return }
      log("moduł podłączony — monity zgód modułu")
      if self.hid == nil, IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
        self.awaitInputMonitoring()
      }
      if !AXIsProcessTrusted() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
      }
    }
  }

  private func startTouch() {
    guard hid == nil else { return }
    let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    Touch.start(manager: m)
    hid = m
  }

  private func awaitInputMonitoring() {
    log("brak zgody Monitorowanie wejścia — dotyk modułu nie zadziała. Włącz: Ustawienia systemowe → Prywatność i ochrona → Monitorowanie wejścia → moduleONE")
    _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    hidAccessTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] t in
      guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else { return }
      t.invalidate()
      self?.hidAccessTimer = nil
      log("zgoda Monitorowanie wejścia jest — uruchamiam moduleONE ponownie, żeby przejąć dotyk")
      // Stoper (człowiek siedzi w Ustawieniach systemowych): pytanie o pracę w toku bez kradzieży klawiatury.
      WindowRegistry.shared.raising(.programmatic, source: .timer) {
        Relaunch.now(reason: .inputMonitoring) { ok in
          guard !ok else { return }
          log("dotyk: bez ponownego uruchomienia — próbuję przejąć urządzenie w tym procesie")
          self?.startTouch()
        }
      }
    }
  }

  // MARK: zamknięcie

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if terminating { return .terminateCancel }        // pierwsze zamknięcie jeszcze trwa (pytanie albo stop)
    guard let sup = supervisor else {
      // Bez demona pod aplikacją też czekamy na zwolnienie urządzenia obrazu (K0-35c; completion ≤ 2 s). Odpowiedź
      // przez kolejkę główną: bez startu koordynatora (ekran „Przenieś”) completion przychodzi od razu, a `reply`
      // ma przyjść dopiero po zwróceniu `.terminateLater`.
      terminating = true
      replied = false
      stopModule { [weak self] in
        lifecycleLog("terminate", "bez demona pod aplikacją")
        DispatchQueue.main.async { self?.replyTerminate() }
      }
      return .terminateLater
    }
    terminating = true
    replied = false
    // Bez pytania: po Relaunch i SIGTERM, przy restarcie z aktualizacji (pytanie zadał `UpdatePrompt`, D3 §13.8),
    // a także gdy demon pod aplikacją nie działa (obcy demon na porcie nie kończy się razem z aplikacją, więc jego
    // zadania i pytania nie przepadną).
    // Także bez pytania, gdy o zamknięcie prosi aktualizator (`@@ zamknij` albo jego osascript quit): zgoda padła
    // przy „Update and Restart”, a pytanie bez odpowiedzi trzymało aplikację do końca czekania skryptu.
    var daemonRunning = false
    if case .running = sup.state { daemonRunning = true }
    guard UpdateQuitPolicy.asksAboutBusyWork(updaterQuitting: GitUpdater.shared.quittingForUpdate,
                                             skipRequested: skipBusyQuestion || AppUpdater.shared.relaunchingForUpdate,
                                             daemonRunning: daemonRunning) else {
      beginStop(sup)
      return .terminateLater
    }
    // Zamiar z chwili Quit (pozycja menu, ⌘Q): pytanie przychodzi po odpowiedzi usługi.
    let intent = WindowRegistry.shared.intent()
    DaemonClient(port: sup.paths.port).busySnapshot { [weak self] snap in
      DispatchQueue.main.async {
        guard let self else { return }
        var quit = true
        if snap.total > 0 { WindowRegistry.shared.raising(intent) { quit = self.confirmQuit(snap) } }
        if !quit {
          self.terminating = false
          lifecycleLog("terminate", "anulowane (praca w toku)")
          NSApp.reply(toApplicationShouldTerminate: false)
          return
        }
        self.beginStop(sup)
      }
    }
    return .terminateLater
  }

  /// „N zadań w toku zostanie przerwanych; oczekujące pytania wrócą do terminala” [Zakończ] [Anuluj] (D3 §3.1).
  private func confirmQuit(_ s: BusySnapshot) -> Bool {
    let a = NSAlert()
    a.messageText = L10n.t("quit.busy.title", "Quit modularOS?")
    a.informativeText = L10n.busyDescription(s)
    a.addButton(withTitle: L10n.t("quit.busy.confirm", "Quit"))
    a.addButton(withTitle: L10n.t("common.cancel", "Cancel"))
    return Modals.run(a, .quitBusy) == .alertFirstButtonReturn
  }

  /// Kolejność D3 §3.1: koordynator → dotyk → host (`HostLink.close`, WP2-09) → demon. Host i demon dopiero
  /// w completion `stopModule` (K0-35c: koordynator potwierdził zwolnienie urządzenia albo minęły 2 s); odpowiedź po
  /// completion stopu demona, najpóźniej po 10 s (zabezpieczenie: 2 s koordynatora + SIGKILL nadzorcy po 6 s).
  private func beginStop(_ sup: DaemonSupervisor) {
    lifecycleLog("terminate", "zatrzymuję moduł i demona")
    // Multiplayer nie zaczyna już odczytu pęku kluczy ani ramki; wiszący odczyt (okno pęku) nie jest oczekiwany.
    MultiplayerWiring.shared.close()
    // Przy zamykaniu bez ponawiania demona: wiersz „błąd — uruchom ponownie” (stan `stopping`/`stopped`) wyszarzony.
    AppActions.shared.retryDaemon = nil
    stopModule {
      // Host przed demonem: rozłączenie i SIGKILL trwających `osascript`; późniejsze stany nadzorcy go nie wznowią.
      HostLink.shared.close()
      StatusMenu.shared.stopPolling()
      sup.stop { [weak self] in
        DispatchQueue.main.async {
          lifecycleLog("terminate", "demon: \(sup.state.logDescription)")
          self?.replyTerminate()
        }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
      guard let self, !self.replied else { return }
      lifecycleLog("terminate", "demon nie potwierdził zatrzymania w 10 s — kończę")
      self.replyTerminate()
    }
  }

  private func replyTerminate() {
    guard !replied else { return }
    replied = true
    NSApp.reply(toApplicationShouldTerminate: true)
  }

  /// D3 §3.1 + K0-35c: `DisplayCoordinator.stop(deadlineMs:)` (DirectUSB zamyka się z kolejki tła; completion po
  /// zwolnieniu urządzenia, najpóźniej po 2 s) → `TouchInput.release` (zwolnienie urządzenia HID przejętego na
  /// wyłączność) → panel znika → `completion`.
  private func stopModule(completion: @escaping () -> Void) {
    ViewerLease.shared.stop()                            // obie powierzchnie ready:false od razu (K0-31)
    WidgetController.shared.stop()                       // widget i jego odczyty (WP-DESKTOP; nagranie widgetu anulowane)
    hidAccessTimer?.invalidate()
    hidAccessTimer = nil
    DisplayCoordinator.shared.stop(deadlineMs: 2000) { [weak self] released in
      lifecycleLog("terminate", released ? "koordynator: urządzenie zwolnione" : "koordynator: bez potwierdzenia w 2 s — dalej")
      if let m = self?.hid { IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone)) }
      self?.hid = nil
      ModuleBoardController.shared.board?.panel.orderOut(nil)
      completion()
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    SingleInstance.release()
    lifecycleLog("exit", "koniec")
  }

  /// SIGTERM (wylogowanie przez launchd, `kill`): zwykłe zamknięcie z zatrzymaniem demona, bez pytania.
  private func installSignalHandlers() {
    signal(SIGTERM, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    s.setEventHandler { [weak self] in
      lifecycleLog("terminate", "SIGTERM")
      self?.skipBusyQuestion = true
      Relaunch.terminateOutsideMainQueue()             // handler źródła na `.main` = wnętrze kolejki głównej
    }
    s.resume()
    signalSources.append(s)
  }

  // MARK: okna

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  /// Ponowne otwarcie (Finder, Dock, druga kopia) → okno tablicy na Macu (WP2-08), w trybie „Przenieś” — to okno.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    var handled = false
    WindowRegistry.shared.noteInput(.reopen)
    WindowRegistry.shared.raising(.gesture, source: .reopen) { handled = reopen() }
    return handled
  }

  /// Ponowne otwarcie (gest człowieka): które okno wychodzi na wierzch.
  private func reopen() -> Bool {
    if case let .mustMove(problem) = location { AppLocation.showMoveScreen(problem); return false }
    // UX1 P2: okno tablicy tylko w trybie testowym; w pozostałych ponowne otwarcie pokazuje Ustawienia.
    if let board = AppActions.shared.openBoard { board() } else { AppActions.shared.openSettings?() }
    return false
  }

  func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

  // MARK: pomocnicze

  /// Krok 3a: `Plugins.standard` czyta odtąd plik ustawień widgetu z pamięci (`WidgetSettingsStore.app`, bez odczytu
  /// z dysku przy każdym pytaniu) i Codexa z `~/.codex`; potem jednorazowe wyłączenie dodatków (same przełączniki:
  /// pary, hasło telefonu, klucze i sekrety zostają, pęk kluczy nie jest czytany). Drugi start niczego nie wyłącza.
  static func preparePlugins() {
    Plugins.widgetStore = .app
    Plugins.detectCodex = { CodexPresence.codexDir }
    SurfaceUI.keyHints = { WidgetSettingsStore.app.value.keyHints }
    let reset = Plugins.standard.disableAllOnce()
    lifecycleLog("plugins", reset ? "dodatki wyłączone jednorazowo po aktualizacji" : "bez zmian")
  }

  /// `language` z `<dir>/settings.json` (K0-13; tylko odczyt, bez blokady i bez zapisu): `pl`|`en`, inaczej `en`.
  static func storedLanguage(settingsFile: String) -> String {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: settingsFile),
          let size = attrs[.size] as? NSNumber, size.intValue <= 4 * 1024 * 1024,
          let data = FileManager.default.contents(atPath: settingsFile),
          let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let l = o["language"] as? String, l == "pl" || l == "en" else { return "en" }
    return l
  }
}

/// Linia kroku cyklu życia (`lifecycle.<krok> …`); bez treści, ścieżek i tytułów.
func lifecycleLog(_ name: String, _ detail: String) { log("lifecycle.\(name) \(detail)") }
