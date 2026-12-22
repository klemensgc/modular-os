// Każde okno aplikacji narysowane do obrazu (bez pokazywania na ekranie): strony Settings, dodatki, aktualizacja,
// zgłoszenie, sejf, About, przeniesienie do Applications i panel Customize. Test pilnuje, że żadna strona nie jest pusta;
// obrazy do obejrzenia tylko z MO_ZRZUTY=<katalog>. Dane zmyślone, nic do usługi ani do katalogu domowego.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

private final class PustySejf: SecretStore {
  func read(account: String) -> SecretRead { .missing }
  func replace(account: String, label: String, data: Data) -> Bool { true }
  func update(account: String, data: Data) -> Bool { true }
  func delete(account: String) -> Bool { true }
}
private final class BezHTTP: RemoteHTTPClient {
  func get(path: String, headers: [String: String], completion: @escaping (Int?, Data) -> Void) { completion(nil, Data()) }
}
private final class BezProcesow: VaultProcReader {
  func startTime(pid: Int32) -> Int64? { nil }
  func cwd(pid: Int32) -> String? { nil }
  func bootTime() -> Int64 { 0 }
  func chain(pid: Int32) -> [Int32] { [pid] }
}
private final class BezZapisu: RemoteFrameSink {
  func send(_ line: Data) {}
}

@Suite(.serialized) @MainActor struct OknaRenderTests {
  /// Rysuje widok i zwraca udział pikseli innych niż tło; przy MO_ZRZUTY zapisuje PNG.
  @discardableResult private func draw(_ v: NSView, _ name: String) throws -> Double {
    for _ in 0..<4 { v.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
    v.cacheDisplay(in: v.bounds, to: rep)
    if let dir = ProcessInfo.processInfo.environment["MO_ZRZUTY"], !dir.isEmpty {
      try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
      try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
    let bg = rep.colorAt(x: rep.pixelsWide - 3, y: rep.pixelsHigh / 2)
    var ink = 0, all = 0
    for y in stride(from: 0, to: rep.pixelsHigh, by: 6) {
      for x in stride(from: 0, to: rep.pixelsWide, by: 6) {
        all += 1
        if rep.colorAt(x: x, y: y) != bg { ink += 1 }
      }
    }
    return Double(ink) / Double(max(1, all))
  }

  @discardableResult private func draw(_ view: some View, _ size: CGSize?, _ name: String) throws -> Double {
    let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
    host.appearance = NSAppearance(named: .darkAqua)
    host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
    return try draw(host, name)
  }

  private func engine() throws -> EngineStatus {
    let json = #"{"v":1,"at":"2026-12-22T10:00:00.000Z","engine":"3.0.0","network":"ok","superagent":{"open":true,"client":"claude"},"trusted":["ann-lee"],"people":2,"base":{"nodes":40}}"#
    guard case let .state(s)? = EngineState.decode(Data(json.utf8)) else { throw CancellationError() }
    return .running(s)
  }

  private func state(on: Bool) throws -> SettingsState {
    var conds: Set<String> = []
    if on { conds = ["plugin:glauka", "plugin:voice", "plugin:phone", "plugin:other-macs", "install-id", "remote-on"] }
    var (s, about) = AgentOpsWindowTests.state(conds)
    s.physicalNotch = true
    s.loginItem = on
    about.autoInstall = true
    s.aboutClassic = AboutPane.classic(about)
    s.setup.service = on ? .running : .stopped
    s.setup.hooks = on ? .current : .missing
    s.setup.terminal = on ? .allowed : .notDetermined
    if on {
      s.multiplayerFlag = true
      let id = MultiplayerIdentityRecord(jwk: .generate(), createdAt: 1)
      let mini = Data(#"[{"peerId":"peer_0000000000000003","login":"owner@example.test","displayName":"Studio","address":"https://studio.example.ts.net:8443","state":"active","role":"own","sameLogin":true}]"#.utf8)
      s.multiplayer = MultiplayerPane.make(MultiplayerPaneInput(
        vault: .ready(id, MultiplayerSwitchRecord(enabled: true, keyId: id.jwk.keyId)),
        status: MultiplayerStatus(enabled: true, listening: true, gate: "listening", selfAddress: "https://laptop.example.ts.net:8443",
                                  keyId: id.jwk.keyId, words: "cedar · violin · 27", selfLogin: "owner@example.test"),
        peers: try JSONDecoder().decode([MultiplayerPeer].self, from: mini), command: "tailscale serve", thisMac: "Laptop"))
      s.setup.engine = try engine()
      s.setup.oldNotes = true
      s.ownerName = "Nora"
      s.plugins[.codex] = true
      s.models = ModelsPane(snapshot: ModelsSnapshot(reading: ModelsPane.defaultReading,
                                                     calls: ModelsCalls(hour: 4, limit: 60, day: 40, dayLimit: 800, categories: ["card": 31])))
      s.agents.terminalApp = true
      s.agents.changes = [AgentChangeEntry(at: Date(timeIntervalSince1970: 1_800_000_000), agent: .claude, key: .notchSound, value: "on", result: .applied)]
    }
    return s
  }

  @Test func stronySettings() throws {
    for on in [true, false] {
      var s = try state(on: on)
      for p in SettingsPage.sidebar {
        s.page = p
        let ink = try draw(SettingsView(state: s, actions: SettingsActions()), CGSize(width: 760, height: 900), "settings-\(p.rawValue)-\(on ? "on" : "new")")
        #expect(ink > 0.02, "\(p) pusta")
      }
    }
    var s = try state(on: true)
    s.page = .plugins
    for p in PluginID.allCases where !SettingsState.detailSections(p).isEmpty {
      s.pluginDetail = p
      _ = try draw(SettingsView(state: s, actions: SettingsActions()), CGSize(width: 760, height: 900), "plugin-\(p.rawValue)")
      #expect(!s.shown.isEmpty, "\(p): „Settings” prowadzi donikąd")
    }
    s.pluginDetail = nil; s.page = .agents; s.models.showsCalls = true
    _ = try draw(SettingsView(state: s, actions: SettingsActions()), CGSize(width: 760, height: 900), "settings-calls")
  }

  @Test func pozostaleOkna() throws {
    let check = GitUpdateCheck(state: .available, installed: "a1b2c3d", target: "c4f81d6", changes: 1,
                               titles: ["c4f81d6 Fix: hooks status after sleep"])
    let screens: [(String, GitUpdateScreen)] = [
      ("confirm", .confirm(check)), ("restart", .restart(.update(changes: 2, impact: RestartImpact(working: 1, waiting: 0, tasks: 0)))),
      ("failed", .failed(sentence: "The build stopped.", errorClass: "build", log: "/tmp/build.log", lines: ["error: x"])),
      ("message", .message(title: "modularOS is up to date", text: "You have the newest version.")),
    ]
    for (name, screen) in screens {
      let w = GitUpdater.makeWindow(model: GitUpdateModel(screen)) { _ in }
      try draw(try #require(w.contentView), "update-\(name)")
      w.close()
    }
    let move = MoveToApplicationsWindow(problem: .diskImage)
    try draw(try #require(move.window.contentView), "move")
    let about = AboutWindow()
    try draw(try #require(about.window.contentView), "about")

    let vault = VaultWindowModel(controller: VaultController(secrets: PustySejf(), sink: BezZapisu(), http: BezHTTP(), proc: BezProcesow()))
    #expect(try draw(VaultRootView(model: vault), CGSize(width: WindowTokens.frameWidth, height: 360), "vault") > 0.02)
    vault.screen = VaultTab.access.screen
    #expect(try draw(VaultRootView(model: vault), CGSize(width: WindowTokens.frameWidth, height: 360), "vault-access") > 0.02)

    let m = CustomizeNotchModel(store: NotchLayoutStore(storage: nil))
    #expect(try draw(CustomizeNotchView(model: m), CustomizeNotchLayout.panelSize(visible: 0, waiting: false), "customize") > 0.02)
  }

  /// Rozwinięte wcięcie prawdziwą drogą kontrolera: ludzie z silnika nad agentami, potem otwarte „+”.
  @Test func wciecie() throws {
    let engine = FakeEngine()
    let c = WidgetController()
    c.engine = engine.link
    engine.link.observe { [weak c] in c?.peopleChanged() }
    c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
    let screen = NotchScreenInfo(displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                 auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                 auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 37)
    let panel = NotchPanel()
    c.useGeometryForTests(try #require(NotchGeometry(screen: screen)), panel: panel)
    c.linkChanged(.up)
    let agents = [("Kiln · tests", "working"), ("Site · copy", "done")].map {
      WidgetAgent(id: $0.0, name: $0.0, group: $0.1, detailKind: "doing", detailText: "Running the checks", lastActive: 999_000, inPlugin: true)
    }
    var snap = AgentsSnapshot(now: 1_000_000, agents: agents)
    snap.mine = WidgetMine(visible: agents.map(\.id), others: [], pins: [:])
    c.received(snap)
    let at = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    let file = #"{"v":1,"at":"\#(at)","engine":"3.0.0","network":"ok","superagent":{"open":true},"waiting":[{"id":"a1","kind":"question","from":{"slug":"ann-lee","name":"Ann Lee"},"text":"Which contract version is current?","state":"waiting"}],"sent":[{"id":"o1","kind":"question","to":{"slug":"tom-reed","name":"Tom Reed"},"text":"Did the staging deploy finish?","state":"undelivered","canResend":true}],"back":[{"slug":"tom-reed","name":"Tom Reed","ids":["o1"]}]}"#
    engine.link.received(Data(file.utf8))
    let actions = c.makeActions()
    func shot(_ name: String) throws {
      let host = NSHostingView(rootView: WidgetHostRoot(store: c.store, actions: actions))
      host.frame = NSRect(origin: .zero, size: panel.frame.size)
      panel.shell.install(content: host)
      try draw(host, name)
    }
    try shot("notch-resting")
    actions.toggleKeepOpen()
    #expect(c.viewState.presentation == .expanded)
    try shot("notch-people")
    actions.plus()
    try shot("notch-plus")
    #expect(!panel.isVisible)
  }

  /// Sowa z jednym zdaniem superagenta.
  @Test func sowaZOdpowiedzia() throws {
    var talk = GlaukaConversation()
    _ = talk.tapOwl()
    _ = talk.pencil()
    talk.draft = "What should I look at first?"
    _ = talk.submit(now: 1)
    try draw(GlaukaConversationSurface(conversation: talk, actions: GlaukaPetActions()), CGSize(width: 360, height: 220), "owl-asked")
    talk.superagent(.running(id: "say1"), now: 2)
    try draw(GlaukaConversationSurface(conversation: talk, actions: GlaukaPetActions()), CGSize(width: 360, height: 220), "owl-sent")
    _ = talk.said(EngineState.Said(id: "say1", text: "Start with the site: its copy is ready for you.", at: nil), now: 3)
    #expect(talk.exchanges.last?.say == "Start with the site: its copy is ready for you.")
    #expect(try draw(GlaukaConversationSurface(conversation: talk, actions: GlaukaPetActions()), CGSize(width: 360, height: 220), "owl-said") > 0.01)
  }
}
