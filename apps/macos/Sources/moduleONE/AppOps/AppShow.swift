// `app.show` (polecenie `modularos show SCREEN`): aplikacja otwiera swój ekran i niczego na nim nie zmienia. Okno
// dostaje znacznik `AgentShowRequest` (zdanie o wołającym zamiast stałego tekstu); otwarcie nie jest zgodą.
// Przełącznik sterowania sprawdza wykonawca przed tym typem (`AppOpsExecutor`), więc przy wyłączonym nic się nie otwiera.
//   · strony Settings → `SettingsWindow.show(section:)` (strona dodatku przy wyłączonym dodatku: Settings › Plugins);
//   · `tailscale` → Settings › Plugins › Other Macs, gdzie stoi krok Tailscale z przyciskiem Install; instaluje
//     i loguje człowiek;
//   · `report` → formularz zgłoszenia;
//   · `add-folder` → najpierw karta aplikacji przy wcięciu w wierszu wołającego („Choose folder…” / „Not now”, bez
//     klawiszy, przycisk czynny po przerwie), systemowe okno wyboru folderu dopiero po kliknięciu „Choose folder…”
//     (`AgentAddFolder`): projekt powstaje wyłącznie z folderu wybranego przez człowieka; ramka nie niesie ścieżki,
//     a wynik (`plus.add-folder`) to sam stan. Limity: najwyżej raz na 10 minut,
//     przez 7 dni po „Not now” na karcie `declined`; przy stojącej karcie albo otwartym oknie `declined`; karta bez
//     miejsca (widget wyłączony, kolejka pełna) = `failed`;
// Każdy ekran to okno albo karta tej aplikacji: nic tu nie otwiera pliku, adresu ani innej aplikacji wprost
// (systemowym otwieraniem plików). Otwarcie Maca na zewnątrz idzie wyłącznie przez kartę z kliknięciem człowieka
// (jak `add-folder`).
// Wątek główny.
import AppKit
import MOCore

/// Ekran aplikacji z listy operacji (`screens`).
enum AppScreen: Equatable {
  case settings(SettingsSection)
  case report, tailscale, addFolder

  /// Ekran z identyfikatora listy; nil = spoza listy.
  init?(id: String) {
    switch id {
    case "notch": self = .settings(.customize)
    case "notifications": self = .settings(.notifications)
    case "agents": self = .settings(.claude)
    case "plugins": self = .settings(.plugins)
    case "glauka": self = .settings(.glauka)
    case "voice": self = .settings(.voice)
    case "phone": self = .settings(.remote)
    case "other-macs": self = .settings(.otherMacs)
    case "general": self = .settings(.general)
    case "about": self = .settings(.about)
    case "report": self = .report
    case "tailscale": self = .tailscale
    case "add-folder": self = .addFolder
    default: return nil
    }
  }

}

/// Kto otwiera okna (w aplikacji `AppWindowsOpener`, w testach atrapa).
protocol AppScreenOpening: AnyObject {
  func open(_ screen: AppScreen, request: AgentShowRequest)
}

final class AppShow {
  /// Najwyżej jedna karta „Choose folder…” na tyle sekund.
  static let addFolderEvery: TimeInterval = 600
  /// Po „Not now” na karcie tyle dni odmowy.
  static let notNowDays = 7

  let opener: AppScreenOpening
  /// Pamięć znaczników karty folderu.
  let storage: FlagStorage
  let now: () -> Date
  /// Wybór folderu dla `add-folder` (jedno okno naraz).
  let addFolder: AgentAddFolder
  /// Kto stawia kartę „Choose folder…” przy wcięciu (nil = nie ma gdzie zapytać).
  let presenter: () -> AppAskPresenting?

  static let addFolderAtKey = "agents.show.addFolder.at"
  static let addFolderNotNowAtKey = "agents.show.addFolder.notNowAt"

  init(opener: AppScreenOpening = AppWindowsOpener(), storage: FlagStorage = UserDefaults.standard,
       now: @escaping () -> Date = Date.init,
       addFolder: AgentAddFolder = AppShow.liveAddFolder,
       presenter: @escaping () -> AppAskPresenting? = { WidgetController.shared }) {
    self.opener = opener
    self.storage = storage
    self.now = now
    self.addFolder = addFolder
    self.presenter = presenter
  }

  /// Wybór folderu aplikacji: okno systemowe, potem projekt tą samą drogą co „Choose folder…” przy „+”. W przebiegu
  /// testów okno się nie otwiera (wynik `cancelled`).
  static let liveAddFolder = AgentAddFolder(
    pick: { done in
      guard !TestRun.isActive else { return done(nil) }
      PlusAgentDriver.openPanel(message: AgentWorkplaceCopy.addFolderMessage, done)
    },
    add: { path, done in
      PlusAgentDriver.addProject(path, poster: LocalDaemonPoster(port: AppConfig.paths.port)) { folder in
        DispatchQueue.main.async {
          if folder != nil { StatusMenu.shared.refreshAgents() }
          done(folder != nil)
        }
      }
    })

  /// Wynik `app.show`: `shown`, `declined` albo `failed` z powodem.
  func show(_ r: AppOpsShowRequest) -> (result: String, reason: AppOpsReason?) {
    guard let screen = AppScreen(id: r.screen) else { return ("failed", .noScreen) }
    if screen == .addFolder { return showAddFolder(r) }
    let req = AgentShowRequest(screen: r.screen, caller: r.from.agent, at: now())
    AgentShowRequests.shared.mark(req)
    opener.open(screen, request: req)
    return ("shown", nil)
  }

  /// Karta „Choose folder…” w wierszu wołającego; systemowe okno dopiero po kliknięciu (`AgentAddFolder`).
  private func showAddFolder(_ r: AppOpsShowRequest) -> (result: String, reason: AppOpsReason?) {
    // Karta albo okno już stoi: nic nowego.
    guard !addFolder.open else { return ("declined", nil) }
    let t = now().timeIntervalSince1970
    if let n = storage.object(forKey: Self.addFolderNotNowAtKey) as? Double, t - n < Double(Self.notNowDays) * 86_400 {
      return ("declined", nil)
    }
    if let at = storage.object(forKey: Self.addFolderAtKey) as? Double, t - at < Self.addFolderEvery {
      return ("declined", .coolingDown)
    }
    guard let p = presenter() else { return ("failed", nil) }
    let ask = AppAsk(addFolderId: "add-folder-\(UUID().uuidString.prefix(8))", from: r.from)
    let storage = self.storage, clock = now
    var immediate: AppAskAnswer?
    addFolder.onDeclined = { answer in
      immediate = answer
      if answer == .notNow { storage.set(clock().timeIntervalSince1970, forKey: Self.addFolderNotNowAtKey) }
    }
    addFolder.start { done in p.ask(ask, done: done) }
    // Karta nie stanęła (widget wyłączony, kolejka pełna, sesja świeżo po „Not now”): bez okna i bez limitu.
    guard addFolder.open else { return immediate == .coolingDown ? ("declined", .coolingDown) : ("failed", nil) }
    storage.set(t, forKey: Self.addFolderAtKey)
    return ("shown", nil)
  }

}

/// Prawdziwe okna aplikacji. W przebiegu testów nic się nie otwiera.
final class AppWindowsOpener: AppScreenOpening {
  func open(_ screen: AppScreen, request: AgentShowRequest) {
    guard !TestRun.isActive else { return }
    switch screen {
    case let .settings(section):
      showSettings(section, request)
    case .tailscale:
      showSettings(.otherMacs, request)
    case .report:
      ReportWindow.show(entry: .settings)
    case .addFolder:
      // Otwiera `AppShow` przez `AgentAddFolder` (jedno okno naraz), nie ten typ.
      break
    }
  }

  /// Strona Settings; strona dodatku przy wyłączonym dodatku prowadzi na Settings › Plugins.
  private func showSettings(_ section: SettingsSection, _ request: AgentShowRequest) {
    let shown = section.plugin.map { Plugins.standard.isOn($0) } ?? true
    SettingsWindow.show(section: shown ? section : .plugins).controller.showAgentRequest(request)
  }
}
