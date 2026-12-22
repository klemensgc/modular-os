// Plugins wired into the app: the launch step that turns plugins off once after an update, switches in Settings ›
// Plugins that reach the wiring at once, Secrets that stays idle without its plugin, the ElevenLabs key that is never
// read without Voice, the Agents page switch for automatic file reads, the first click on an inactive Settings window
// and the restored window frame. Everything on stand-ins: flags in memory, a temporary widget settings file, a
// counting secret store, no real keychain and no service.
import AppKit
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

private final class MemFlags: FlagStorage {
  /// Multiplayer is on by default; these tests keep it off so the window never builds the app's Multiplayer panel,
  /// which reads the real keychain.
  var d: [String: Any] = ["experimental.otherMacs": false]
  func object(forKey k: String) -> Any? { d[k] }
  func set(_ v: Any?, forKey k: String) { d[k] = v }
  func removeObject(forKey k: String) { d[k] = nil }
}

/// Keychain stand-in that counts every call (each read could show a keychain prompt).
private final class CountingSecrets: SecretStore {
  var items: [String: Data] = [:]
  var calls = 0
  func read(account: String) -> SecretRead { calls += 1; return items[account].map { .found($0) } ?? .missing }
  func replace(account: String, label: String, data: Data) -> Bool { calls += 1; items[account] = data; return true }
  func update(account: String, data: Data) -> Bool { calls += 1; items[account] = data; return true }
  func delete(account: String) -> Bool { calls += 1; items[account] = nil; return true }
}

private final class NoHTTP: RemoteHTTPClient {
  func get(path: String, headers: [String: String], completion: @escaping (Int?, Data) -> Void) { completion(nil, Data()) }
}

private final class NoProc: VaultProcReader {
  func startTime(pid: Int32) -> Int64? { nil }
  func cwd(pid: Int32) -> String? { nil }
  func bootTime() -> Int64 { 0 }
  func chain(pid: Int32) -> [Int32] { [pid] }
}

private func tempStore() -> WidgetSettingsStore {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-wiring-\(UUID().uuidString)")
  try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  return WidgetSettingsStore(path: WidgetSettingsStore.path(inDockDir: dir.path))
}

private func source(_ path: String) throws -> String {
  let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Sources/moduleONE")
  return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
}

/// Body of `func name` up to the next line that starts a declaration at the same indent.
private func body(_ src: String, _ signature: String) -> String {
  guard let r = src.range(of: signature) else { return "" }
  let rest = src[r.lowerBound...]
  let end = rest.range(of: "\n  func ", range: rest.index(after: rest.startIndex)..<rest.endIndex)?.lowerBound
    ?? rest.range(of: "\n  private func ", range: rest.index(after: rest.startIndex)..<rest.endIndex)?.lowerBound
    ?? rest.endIndex
  return String(rest[..<end])
}

@Suite struct PluginWiringAppTests {
  // MARK: launch

  /// The one-time reset runs before anything reads plugins or wires Multiplayer, Phone, Secrets and Voice.
  @Test func launchPreparesPluginsBeforeAnyWiring() throws {
    let src = try source("App/AppDelegate.swift")
    let launch = body(src, "func applicationDidFinishLaunching(")
    let prep = try #require(launch.range(of: "AppDelegate.preparePlugins()")).lowerBound
    for later in ["startLoginEnvAndDaemon()", "installStatusMenu()", "AppModeWiring.shared.install()", "startModule()",
                  "DesktopWiring.shared.install()"] {
      let at = try #require(launch.range(of: later), "\(later)").lowerBound
      #expect(prep < at, "\(later) runs before the plugin reset")
    }
    let p = body(src, "static func preparePlugins()")
    let store = try #require(p.range(of: "Plugins.widgetStore = .app")).lowerBound
    let codex = try #require(p.range(of: "Plugins.detectCodex = ")).lowerBound
    let reset = try #require(p.range(of: "Plugins.standard.disableAllOnce()")).lowerBound
    #expect(store < reset && codex < reset, "the registry gets the app's settings file before its first use")
    #expect(p.contains("SurfaceUI.keyHints = { WidgetSettingsStore.app.value.keyHints }"))
    // Multiplayer, Phone and Secrets are wired only inside the daemon start, after step 3a.
    let daemon = body(src, "private func startDaemon(")
    for w in ["RemoteWiring.shared.attach(sup)", "VaultWiring.shared.attach(sup)", "MultiplayerWiring.shared.attach("] {
      #expect(daemon.contains(w), "\(w)")
    }
  }

  // MARK: Settings › Plugins

  @Test func pluginSwitchReachesTheWiringAtOnce() {
    let flags = MemFlags()
    flags.d = ["experimental.remote": true, "experimental.otherMacs": true]
    let c = SettingsController(store: tempStore(), plugins: Plugins(storage: flags))
    var wired: [PluginID] = []
    c.pluginWiring = { wired.append($0) }
    var s = c.state
    s.page = .plugins
    s.section = .plugins
    // The real click path: the row the window draws, its switch.
    func row(_ id: PluginID) -> SettingsItem? {
      SettingsRows.plugins(s, c.actions).items.first { $0.id == "plugin:\(id.rawValue)" }
    }
    s.plugins = c.state.plugins
    row(.phone)?.set?(false)
    #expect(wired == [.phone])
    #expect(!Plugins(storage: flags).isOn(.phone))
    row(.otherMacs)?.set?(false)
    #expect(wired == [.phone, .otherMacs])
    #expect(!Plugins(storage: flags).isOn(.otherMacs))
    row(.secrets)?.set?(true)
    #expect(wired == [.phone, .otherMacs, .secrets])
  }

  /// A new install has the Glauka row in Plugins with the switch off, a short description and her owl; the person
  /// turns her on with one click on that switch (no app question: the click is theirs), and then "Settings" opens her
  /// page. Turning her off keeps the row.
  @MainActor @Test func glaukaRowIsAlwaysThereAndTheClickTurnsHerOn() throws {
    let store = tempStore()
    let reg = Plugins(storage: MemFlags(), widget: store)
    let c = SettingsController(store: store, plugins: reg)
    var wired: [PluginID] = []
    c.pluginWiring = { wired.append($0) }
    c.actions.selectPage(.plugins)
    func row() throws -> SettingsItem {
      try #require(SettingsRows.model(c.state, c.actions).items.first { $0.id == "plugin:glauka" })
    }
    #expect(!store.value.glaukaCharacter, "a new install starts without Glauka")
    let off = try row()
    #expect(off.label == "Owl" && off.owl && off.enabled)
    #expect(off.control == .toggle(false))
    #expect(off.help.map(\.text) == [Plugins.info(.glauka).help])
    #expect(off.detail == nil, "no Settings button while she is off")
    // The click on the switch.
    off.set?(true)
    #expect(store.value.glaukaCharacter, "the click writes the same file the widget and the owl watch")
    #expect(reg.isOn(.glauka) && c.state.plugins[.glauka] == true)
    #expect(wired == [.glauka])
    let on = try row()
    #expect(on.control == .toggle(true) && on.detail?.word == "settings")
    on.set?(false)
    #expect(!store.value.glaukaCharacter)
    #expect(try row().control == .toggle(false), "the row stays after she is turned off")
  }

  @Test func wiringMapsEachPluginToItsService() throws {
    let src = try source("Settings/SettingsWindow.swift")
    let w = body(src, "static func wirePlugin(")
    #expect(w.contains("case .phone: RemoteWiring.shared.pluginChanged()"))
    #expect(w.contains("case .otherMacs: MultiplayerWiring.shared.pluginChanged()"))
    #expect(w.contains("case .secrets: VaultWiring.shared.pluginChanged()"))
    #expect(body(src, "private func setPlugin(").contains("pluginWiring(id)"))
  }

  // MARK: Secrets

  @Test func secretsStayIdleWithoutThePluginAndStartWithoutRestart() {
    var on = false
    var made = 0
    let secrets = CountingSecrets()
    let w = VaultWiring(isOn: { on }, make: { sink in
      made += 1
      return VaultController(secrets: secrets, sink: sink, http: NoHTTP(), proc: NoProc())
    })
    w.appChanged = {}
    w.attachedToSupervisor()
    w.childStarted()
    #expect(made == 0 && secrets.calls == 0, "no vault and no keychain read without the plugin")
    #expect(!w.running && w.activeCount == 0)

    on = true
    w.pluginChanged()                                  // the switch in Settings › Plugins
    #expect(made == 1 && w.running)
    #expect(secrets.calls > 0)

    on = false
    w.pluginChanged()
    #expect(!w.running)
    let calls = secrets.calls
    w.childStarted()
    #expect(secrets.calls == calls && made == 1, "a new service child gets nothing while the plugin is off")
  }

  // MARK: Voice key

  @Test func elevenLabsChoiceWithMacVoiceSpeaksAndCountsAsMac() {
    var s = WidgetSettings()
    s.replyVoice = .cloud
    s.cloudVoice = false
    #expect(WidgetVoice.replyVoice(s, hasKey: true) == .mac)
    s.cloudVoice = true
    #expect(WidgetVoice.replyVoice(s, hasKey: true) == .cloud)
    s.replyVoice = .off
    #expect(WidgetVoice.replyVoice(s, hasKey: true) == .off)
  }

  // MARK: window

  @MainActor @Test func firstClickOnInactiveSettingsOnlyActivatesTheWindow() {
    let c = SettingsController(store: tempStore(), plugins: Plugins(storage: MemFlags()))
    let host = SettingsClassicHost(rootView: SettingsRoot(controller: c))
    #expect(!host.acceptsFirstMouse(for: nil))
  }

  @Test func restoredFrameOffEveryScreenIsCentered() {
    let main = NSRect(x: 0, y: 0, width: 1512, height: 944)
    #expect(SettingsWindow.onScreen(NSRect(x: 200, y: 200, width: 760, height: 520), screens: [main]))
    // Saved on a monitor that is gone now.
    #expect(!SettingsWindow.onScreen(NSRect(x: 2200, y: 300, width: 760, height: 520), screens: [main]))
    // Title bar above the top of the screen.
    #expect(!SettingsWindow.onScreen(NSRect(x: 200, y: 900, width: 760, height: 520), screens: [main]))
    let side = NSRect(x: 1512, y: 0, width: 1920, height: 1080)
    #expect(SettingsWindow.onScreen(NSRect(x: 2200, y: 300, width: 760, height: 520), screens: [main, side]))
  }
}
