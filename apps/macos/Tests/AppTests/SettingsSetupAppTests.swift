// Settings › Agents i General › This Mac (WP-3.0 §8): wiersze mówią, co jest podłączone, i mają najwyżej jeden przycisk
// naprawy. Automat „Connect” na podstawionym CLI usługi: bez prawdziwej usługi i bez plików w domu.
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

private func engineState(alert: String? = nil) -> EngineState? {
  let json = """
  {"v":1,"engine":"3.0.0","at":"2026-12-22T10:00:00Z","people":2,"trusted":["ann-lee"],"superagent":{"open":true},
   "alertStyle":\(alert.map { "\"\($0)\"" } ?? "null")}
  """
  var r = EngineReader()
  r.read(Data(json.utf8), now: ISO8601DateFormatter().date(from: "2026-12-22T10:00:10Z")!)
  return r.state
}

@MainActor @Suite struct SettingsSetupAppTests {
  @Test func podlaczenieAgentow() throws {
    var s = SetupState(), events: [HooksConnectFlow.Event] = []
    var a = SetupActions()
    a.connect = { events.append($0) }
    s.hooks = .missing
    var it = SettingsRows.connect(s, a)
    #expect(it.run?.word == "Connect" && it.remove == nil)
    it.run?.run()
    #expect(events == [.connect])
    s.hooks = .current
    it = SettingsRows.connect(s, a)
    #expect(it.value == "connected" && it.run == nil && it.remove?.word == "Undo")
    s.connect = .failed("No.")
    #expect(SettingsRows.connect(s, a).run?.word == "Try again")
  }

  @Test func tenMac() {
    var s = SettingsState()
    s.setup.hooks = .missing
    s.setup.service = .stopped
    let items = SettingsRows.thisMac(s, SettingsActions()).items
    #expect(items.map(\.id) == ["superagent", "service", "hooks", "terminal"])
    #expect(items.map { $0.run?.word } == ["install…", "restart", "Connect", nil])
    s.setup.oldNotes = true
    #expect(SettingsRows.thisMac(s, SettingsActions()).items.last?.id == "oldNotes", "dawny folder: tylko „show in Finder”")
  }

  @Test func superagentIPowiadomienia() throws {
    var m = SetupState()
    let e = try #require(engineState(alert: "banner"))
    m.engine = .running(e)
    let it = SettingsRows.engine(m, SettingsActions())
    #expect(it.value == "version 3.0.0" && it.help.first?.text == "2 people · Trusted: Ann Lee" && it.run?.word == "open")
    #expect(SettingsRows.keepOnScreen(m, SetupActions())?.id == "keepOnScreen")
    m.engine = .running(try #require(engineState(alert: "alert")))
    #expect(SettingsRows.keepOnScreen(m, SetupActions()) == nil, "powiadomienia już zostają na ekranie")
    m.engine = .absent
    #expect(SettingsRows.keepOnScreen(m, SetupActions()) == nil)
  }

  /// Wtyczkę włącza się w Obsidianie: wiersz mówi, czy jest połączona, i prowadzi do instrukcji.
  @Test func obsidianMaStanIDrogeZamiastPrzelacznika() throws {
    var s = SettingsState(), opened = 0
    var a = SettingsActions()
    a.setup.openObsidianGuide = { opened += 1 }
    var it = try #require(SettingsRows.plugins(s, a).items.first { $0.id == "plugin:obsidian" })
    #expect(it.set == nil && it.value == "not connected" && it.run?.word == "how to install")
    it.run?.run()
    #expect(opened == 1)
    s.setup.obsidian = true
    it = try #require(SettingsRows.plugins(s, a).items.first { $0.id == "plugin:obsidian" })
    #expect(it.value == "connected" && it.run == nil)
  }

  /// „Install Tailscale” na stronie Other Macs: zdanie na każdym etapie, bez klas błędów.
  @Test func instalacjaTailscale() {
    #expect(TailscaleInstallRow.text(.idle) == nil)
    #expect(TailscaleInstallRow.text(.downloading(percent: 40)) == "Downloading… 40%")
    #expect(TailscaleInstallRow.text(.done(.handedToInstaller)) == "Finish in the installer window.")
    #expect(TailscaleInstallRow.text(.failed(.network)) == "The download didn’t work.")
  }
}
