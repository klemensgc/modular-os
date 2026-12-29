// Podłączenie i stan tego Maca w Ustawieniach (WP-3.0 §8): „Connect” z podglądem i „Undo” (Agents), grupa „This Mac”,
// „Superagent”, „Use this app” i dawne notatki (General), „Keep questions on screen” (Notifications). Wiersze są czystą
// funkcją stanu (`SetupState`); czyta go i wykonuje kliknięcia `SetupReader`.
import AppKit
import MOCore

struct SetupState: Equatable {
  enum Service: Equatable { case running, starting, stopped }

  var connect: HooksConnectFlow.Phase = .idle
  /// nil = jeszcze nie sprawdzone.
  var hooks: HooksState?
  var service: Service = .starting
  var terminal: PermissionStatus = .unknown
  var engine: EngineStatus = .absent
  /// Zdanie po ostatnim kliknięciu w wierszu Superagent.
  var engineNote: String?
  /// Gdzie otwiera się superagent; nil = jeszcze nie wybrano.
  var place: TourPlace?
  /// Baza wiedzy; nil = silnik nie działa.
  var base: TourBase?
  var baseStopping = false
  /// „Your questions at the notch”.
  var ownRows = true
  /// Wybór przy budowie ze źródeł obok tej kopii; nil = nie ma czego wybierać.
  var choice: SourceChoiceFlow.Phase?
  var oldNotes = false
  /// Wtyczka Obsidiana połączona z usługą.
  var obsidian = false

  /// Superagent działa w Codexie: polecenia zaczynają się od `$`.
  var codex: Bool { if case let .running(e) = engine { return e.superagent.client == "codex" }; return false }
}

struct SetupActions {
  var connect: (HooksConnectFlow.Event) -> Void = { _ in }
  var choice: (SourceChoiceFlow.Input) -> Void = { _ in }
  var restartService: () -> Void = {}
  var openTerminalSettings: () -> Void = {}
  var openEngine: () -> Void = {}
  var installEngine: () -> Void = {}
  var restartEngine: () -> Void = {}
  var showOldNotes: () -> Void = {}
  var openNotificationSettings: () -> Void = {}
  var setOwnRows: (Bool) -> Void = { _ in }
  var openObsidianGuide: () -> Void = {}
  var setPlace: (TourPlace) -> Void = { _ in }
  /// Karta oprowadzenia o bazie: tam człowiek czyta, co będzie czytane, i klika „Build my knowledge base”.
  var openBase: () -> Void = {}
  /// Ponowienie budowy, na którą człowiek już się zgodził.
  var buildBase: () -> Void = {}
  var stopBase: () -> Void = {}
  var openTour: () -> Void = {}
}

/// „Connect · podgląd · Undo”: automat `HooksConnectFlow`, pliki zmienia CLI usługi poza wątkiem głównym.
final class HooksConnectController {
  static let shared = HooksConnectController()

  private(set) var flow = HooksConnectFlow()
  var onChange: (() -> Void)?
  /// CLI usługi; nil = usługa jeszcze nie wstała (testy podmieniają obie funkcje).
  var hooks: (HooksCall) -> HooksConnectFlow.Output = { call in
    guard let cli = HooksMonitor.shared.cli else { return .failure(.launchFailed("no-supervisor")) }
    return cli.hooks(call).map(\.document)
  }
  var link: (AgentLinkCall) -> HooksConnectFlow.Output = { call in
    guard let cli = HooksMonitor.shared.cli else { return .failure(.launchFailed("no-supervisor")) }
    return cli.agentLink(call)
  }
  var codex: () -> Bool = { CodexChoice.selected(storage: UserDefaults.standard, detected: CodexPresence.known) }
  private let queue = DispatchQueue(label: "com.receptionos.moduleone.connect", qos: .userInitiated)

  func send(_ e: HooksConnectFlow.Event) {
    let effects = flow.handle(e)
    onChange?()
    effects.forEach(run)
  }

  private func run(_ e: HooksConnectFlow.Effect) {
    let codex = codex()
    switch e {
    case .preview:
      work { [hooks, link] in
        .previewed(hooks: hooks(.install(dryRun: true, expect: nil, codex: codex)), link: link(.install(dryRun: true, expect: nil)))
      }
    case let .installHooks(expect):
      work { [hooks] in .hooksInstalled(hooks(.install(dryRun: false, expect: expect, codex: codex))) }
    case let .installLink(expect):
      CodexChoice.save(codex, storage: UserDefaults.standard)
      work { [link] in .linkInstalled(link(.install(dryRun: false, expect: expect))) }
    case .uninstall:
      // Zdjęcie też dotyczy tylko stanu z własnego podglądu.
      work { [hooks, link] in
        func remove(_ preview: HooksConnectFlow.Output, _ real: (String?) -> HooksConnectFlow.Output) -> HooksConnectFlow.Output {
          guard case let .success(d) = preview, d.result == .preview else { return preview }
          return real(d.expect)
        }
        return .undone(hooks: remove(hooks(.uninstall(dryRun: true, expect: nil))) { hooks(.uninstall(dryRun: false, expect: $0)) },
                       link: remove(link(.uninstall(dryRun: true, expect: nil))) { link(.uninstall(dryRun: false, expect: $0)) })
      }
    case let .gesture(on): AgentSwitch.standard.installedByGesture = on
    case .recheck: HooksMonitor.shared.recheck()
    }
  }

  private func work(_ f: @escaping () -> HooksConnectFlow.Event) {
    queue.async {
      let e = f()
      DispatchQueue.main.async { self.send(e) }
    }
  }
}

/// Odczyt stanu i kliknięcia wierszy.
enum SetupReader {
  static let engineLabel = "ai.modularos.engine"
  static let helperId = "ai.modularos.helper"
  static let installText = "Install https://github.com/klemensgc/modular-os"
  static let copied = "Copied. Paste it into Claude Code or Codex."
  static var oldNotesFolder: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("modularOS-guide") }

  static func read(_ before: SetupState) -> SetupState {
    var s = before
    s.connect = HooksConnectController.shared.flow.phase
    s.hooks = HooksMonitor.shared.snapshot.verdict?.state
    switch StatusModel.supervisor?.state {
    case .running?: s.service = .running
    case .starting?: s.service = .starting
    default: s.service = .stopped
    }
    s.terminal = Permissions.shared.status(.automation)
    s.engine = EngineLink.shared.reader.status
    s.ownRows = EngineLink.shared.showsOwn
    s.place = EngineLink.shared.place
    s.base = EngineLink.shared.base
    s.baseStopping = EngineLink.shared.stopping
    s.choice = ReadyAppWiring.shared.showsChoice ? ReadyAppWiring.shared.flow.phase : nil
    s.obsidian = StatusMenu.shared.agents?.pluginConnected ?? false
    s.oldNotes = FileManager.default.fileExists(atPath: oldNotesFolder.path)
    return s
  }

  /// Rozmowa z tekstem instalacji silnika; bez aplikacji Claude tekst idzie do schowka. Zdanie dla człowieka albo nil.
  static func installEngine() -> String? {
    var c = URLComponents(string: "claude://code/new")
    c?.queryItems = [URLQueryItem(name: "q", value: installText)]
    if let u = c?.url, NSWorkspace.shared.urlForApplication(toOpen: u) != nil, NSWorkspace.shared.open(u) { return nil }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(installText, forType: .string)
    return copied
  }

  static func restartEngine() {
    DispatchQueue.global(qos: .userInitiated).async {
      _ = BoundedProcess.run(executable: "/bin/launchctl", arguments: ["kickstart", "-k", "gui/\(getuid())/\(engineLabel)"],
                             environment: ["PATH": "/usr/bin:/bin"], timeoutMs: 10_000, maxBytes: 64 * 1024)
    }
  }

  static func openObsidianGuide() {
    if let u = URL(string: "https://github.com/klemensgc/modular-os/blob/main/INSTALL.md#obsidian") { NSWorkspace.shared.open(u) }
  }

  static func openNotificationSettings() {
    if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(helperId)") {
      NSWorkspace.shared.open(u)
    }
  }
}

extension SettingsRows {
  // MARK: Agents › Connect

  static func connect(_ s: SetupState, _ a: SetupActions) -> SettingsItem {
    typealias C = HooksConnectFlow.Copy
    let on = s.hooks == .current || s.hooks == .outdated
    var it = action("connect", C.title, value: s.hooks == .current ? "connected" : s.hooks == .outdated ? "needs an update" : "",
                    help: [AboutHelpLine(on ? C.connectedHelp : C.notConnected)], nil)
    func buttons() {
      if s.hooks != .current { it.run = SettingsAct(s.hooks == .outdated ? "update" : C.connect) { a.connect(.connect) } }
      if on { it.remove = SettingsAct(C.undo) { a.connect(.undo) } }
    }
    switch s.connect {
    case .idle: buttons()
    case .previewing: it.help = [AboutHelpLine(C.previewing)]
    case .connecting: it.help = [AboutHelpLine(C.connecting)]
    case .undoing: it.help = [AboutHelpLine(C.undoing)]
    case let .preview(p):
      it.help = [AboutHelpLine(C.willChange)] + p.lines.map { AboutHelpLine($0, .tx) }
      it.details = p.diff
      it.run = SettingsAct(C.connect) { a.connect(.confirm) }
      it.remove = SettingsAct(C.cancel) { a.connect(.cancel) }
    case let .done(t):
      it.help = [AboutHelpLine(t)]
      buttons()
    case let .failed(t):
      it.help = [AboutHelpLine(t, .red)]
      it.run = SettingsAct(C.tryAgain) { a.connect(.connect) }
      if on { it.remove = SettingsAct(C.undo) { a.connect(.undo) } }
    }
    return it
  }

  // MARK: General › This Mac

  static func thisMac(_ s: SettingsState, _ a: SettingsActions) -> SettingsRowsModel {
    let m = s.setup
    var service = action("service", "agents service", help: [AboutHelpLine("Watches your agents and keeps the notch up to date.")], nil)
    switch m.service {
    case .running: service.value = "running"
    case .starting: service.value = "starting…"
    case .stopped:
      service.value = "not running"
      service.run = SettingsAct("restart", a.setup.restartService)
    }
    var hooks = action("hooks", HooksConnectFlow.Copy.title,
                       value: m.hooks == .current ? "connected" : m.hooks == .outdated ? "needs an update" : "not connected",
                       help: [AboutHelpLine(m.hooks == .current ? HooksConnectFlow.Copy.connectedHelp : HooksConnectFlow.Copy.notConnected)], nil)
    if m.hooks != .current { hooks.run = SettingsAct(HooksConnectFlow.Copy.connect) { a.select(.claude) } }
    var terminal = action("terminal", "Jump to terminal", help: [AboutHelpLine("Click an agent to bring its terminal window to the front.")], nil)
    switch m.terminal {
    case .allowed: terminal.value = "allowed"
    case .denied, .notAllowed, .restricted:
      terminal.value = "not allowed"
      terminal.run = SettingsAct("open System Settings", a.setup.openTerminalSettings)
    default:
      terminal.value = "not asked"
      terminal.help.append(AboutHelpLine("macOS asks the first time you use it."))
    }
    var items = [engine(m, a)] + [opensIn(m, a.setup), knowledgeBase(m, a.setup)].compactMap { $0 } + [service, hooks, terminal]
    if m.oldNotes {
      items.append(action("oldNotes", "Old notes from modularOS 2", help: [AboutHelpLine("The folder stays as you left it.")],
                          SettingsAct("show in Finder", a.setup.showOldNotes)))
    }
    return SettingsRowsModel(items: items)
  }

  /// Silnik pytań i bazy wiedzy; aplikacja pokazuje tylko jego stan i prowadzi do rozmowy.
  static func engine(_ m: SetupState, _ a: SettingsActions) -> SettingsItem {
    var it = action("superagent", "Superagent", nil)
    switch m.engine {
    case .absent:
      it.help = [AboutHelpLine("Ask people on your team and answer them from Claude Code or Codex.")]
      it.run = SettingsAct("install…", a.setup.installEngine)
    case .checking: it.value = "checking…"
    case let .running(e):
      it.value = "version " + e.engine
      it.help = [AboutHelpLine((["\(e.people) \(e.people == 1 ? "person" : "people")"]
        + (e.trusted.isEmpty ? [] : ["Trusted: " + e.trustedNames.joined(separator: ", ")])).joined(separator: " · "))]
      it.run = SettingsAct("open", a.setup.openEngine)
    case .stopped:
      it.value = "not running"
      it.help = [AboutHelpLine("Questions from people wait until it runs again.")]
      it.run = SettingsAct("restart", a.setup.restartEngine)
    case .newer:
      it.help = [AboutHelpLine("It is newer than this app.")]
      it.run = SettingsAct("update the app") { a.selectPage(.about) }
    }
    if let n = m.engineNote { it.help.append(AboutHelpLine(n, .amber)) }
    return it
  }

  /// Gdzie otwiera się nowa rozmowa (K0-132). Wiersza nie ma, gdy nie ma z czego wybierać: starszy silnik, Codex, brak
  /// aplikacji Claude. Przed wyborem stoi to, co silnik zrobi sam.
  static func opensIn(_ m: SetupState, _ a: SetupActions) -> SettingsItem? {
    guard case let .running(e) = m.engine, e.superagent.hasBothPlaces else { return nil }
    return choice("opensIn", "Opens in", [SettingsOption(id: TourPlace.terminal.rawValue, word: "Terminal"), SettingsOption(id: TourPlace.claude.rawValue, word: "Claude app")],
                  selected: (m.place ?? .claude).rawValue,
                  help: [AboutHelpLine(m.place == nil ? "It asks you the first time." : m.place == .claude ? "Press Enter there to start." : "It starts by itself.")]) {
      TourPlace(rawValue: $0).map(a.setPlace)
    }
  }

  /// Baza budowana w tle (K0-134). Starszy silnik jej tak nie buduje, więc nie ma wiersza.
  static func knowledgeBase(_ m: SetupState, _ a: SetupActions) -> SettingsItem? {
    guard case let .running(e) = m.engine, e.build != nil, let base = m.base else { return nil }
    var it = action("knowledgeBase", "Knowledge base", nil)
    switch base {
    case .idle, .legacy, .noEngine:
      it.value = "not built yet"
      it.run = SettingsAct("build…", a.openBase)
    case let .building(done, total):
      it.value = total > 0 ? "building, \(done) of \(total)" : "building"
      if m.baseStopping { it.help = [AboutHelpLine(TourCopy.stopping)] } else { it.run = SettingsAct("stop", a.stopBase) }
    case .ready: it.value = "ready"
    case let .paused(done, total):
      it.value = done > 0 ? "paused, \(done) of \(total)" : "paused"
      it.run = SettingsAct("continue", a.buildBase)
    case let .needs(n, saved):
      it.help = [AboutHelpLine(TourCopy.sentence(n, codex: m.codex, saved: saved, onlyClaudeApp: e.superagent.onlyClaudeApp), .amber)]
      let b = TourCopy.button(n)
      switch b.action {
      case .build: it.run = SettingsAct(b.title, a.buildBase)
      case .openSuperagent: it.run = SettingsAct(b.title, a.openEngine)
      default: it.run = SettingsAct("try again", a.buildBase)
      }
    }
    return it
  }

  /// General: oprowadzenie jeszcze raz (K0-130).
  static func tour(_ a: SetupActions) -> SettingsItem {
    action("tour", TourCopy.again, help: [AboutHelpLine(TourCopy.againHelp)], SettingsAct("open", a.openTour))
  }

  /// „Use this app”: budowa ze źródeł i ta kopia nie działają naraz.
  static func useThisApp(_ s: SetupState, _ a: SetupActions) -> SettingsItem? {
    guard let phase = s.choice else { return nil }
    var it = action("useThisApp", "Use this app",
                    help: [AboutHelpLine("Another build of modularOS runs your agents on this Mac. Only one can.")], nil)
    let use = SettingsAct("use this app") { a.choice(.useThisApp) }
    let keep = SettingsAct("keep the source build") { a.choice(.keepSource) }
    switch phase {
    case .ask, .kept: it.run = use; it.remove = keep
    case .previewing: it.help = [AboutHelpLine("Checking your files…")]
    case let .confirm(p):
      it.help = [AboutHelpLine("These change. A copy is kept, so you can go back.")]
      it.details = p.shownPaths.map { HooksPreview.tilde($0, home: NSHomeDirectory()) }.joined(separator: "\n")
      it.run = SettingsAct("switch") { a.choice(.confirm) }
      it.remove = SettingsAct("cancel") { a.choice(.cancel) }
    case .switching: it.help = [AboutHelpLine("Switching…")]
    case .reverting: it.help = [AboutHelpLine("Going back…")]
    case .switched:
      it.help = [AboutHelpLine("This app runs your agents now.")]
      it.remove = SettingsAct("go back to the source build") { a.choice(.revert) }
    case let .failed(e):
      it.help = [AboutHelpLine(sourceProblem(e), .red)]
      it.run = use
      it.remove = keep
    }
    return it
  }

  static func sourceProblem(_ e: SourceSwitchError) -> String {
    switch e {
    case .blocked(.serviceRunningElsewhere): return "The other build is running. Quit it, then try again."
    case .blocked: return "modularOS could not check your files. Nothing changed; try again."
    case .backupFailed: return "The backup could not be saved, so nothing changed."
    case let .switchFailed(_, restored):
      return restored ? "The switch did not work. Everything is as it was." : "The switch stopped halfway. The backup is in ~/Library/Application Support/moduleONE/source-switch."
    case .changedSince: return "Those files changed since the switch, so nothing was put back."
    case .restoreFailed: return "Some files were not put back. The backup is in ~/Library/Application Support/moduleONE/source-switch."
    }
  }

  // MARK: Notifications › Keep questions on screen

  /// Wiersze o tym, co człowiek sam wysłał; pytania do niego stoją zawsze. Bez działającego silnika nie ma czego pokazać.
  static func ownRows(_ s: SetupState, _ a: SetupActions) -> SettingsItem? {
    guard case .running = s.engine else { return nil }
    return toggle("ownRows", "your questions at the notch", s.ownRows,
                  help: "What you sent that did not arrive. Questions from other people always show.", a.setOwnRows)
  }

  /// Tylko gdy powiadomienia silnika znikają same (styl inny niż „alert”).
  static func keepOnScreen(_ s: SetupState, _ a: SetupActions) -> SettingsItem? {
    guard case let .running(e) = s.engine, let style = e.alertStyle, style != "alert" else { return nil }
    return action("keepOnScreen", "Keep questions on screen",
                  help: [AboutHelpLine("Set modularOS to Persistent in System Settings and a question stays until you see it.")],
                  SettingsAct("open System Settings", a.openNotificationSettings))
  }
}
