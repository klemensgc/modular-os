// Settings: separate Notifications page with short descriptions, no
// "Approve file reads automatically" row and no removed rows on Agents, and the word "superagent" instead of the persona's name in every text of the window. Actions go the real way: the row model
// the window draws, the controller's actions, a stand-in service that records every request.
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

private final class MemFlags: FlagStorage {
  /// Multiplayer is on by default; these tests keep it off so the window never builds the app's Multiplayer panel,
  /// which reads the real keychain.
  var d: [String: Any] = ["experimental.multiplayer": false]
  func object(forKey k: String) -> Any? { d[k] }
  func set(_ v: Any?, forKey k: String) { d[k] = v }
  func removeObject(forKey k: String) { d[k] = nil }
}

private func tempStore() -> WidgetSettingsStore {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("settings-poprawki-\(UUID().uuidString)")
  try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  return WidgetSettingsStore(path: WidgetSettingsStore.path(inDockDir: dir.path))
}

private func classicState(_ page: SettingsPage) -> SettingsState {
  var s = SettingsState()
  s.page = page
  return s
}

// MARK: pasek boczny i strona Notifications

@Test func sidebarOpensNotificationsDirectly() {
  #expect(SettingsPage.sidebar == [.notch, .notifications, .agents, .plugins, .general, .about])
  #expect(SettingsPage.allCases.contains(.notifications))
  #expect(SettingsState.place(.notifications).page == .notifications)
}

@Test func bannersAndWelcomeBackSummaryWorkFromNotifications() throws {
  var s = classicState(.notifications)
  s.section = .notifications
  s.notifications.reachable = true
  var banners: [Bool] = []
  var away: [Int] = []
  var a = SettingsActions()
  a.notifications.setBanners = { banners.append($0) }
  a.notifications.setAway = { away.append($0) }
  let m = SettingsRows.model(s, a)
  let b = try #require(m.items.first { $0.id == "banners" })
  #expect(b.label == "banners")
  #expect(b.help.map(\.text) == [NotificationsPane.bannersNotch])
  b.set?(!b.on)
  #expect(banners == [!NotificationRules.defaults.banners])
  let w = try #require(m.items.first { $0.id == "away" })
  guard case let .menu(opts, _) = w.control else { Issue.record("no menu: \(w.control)"); return }
  let pick = try #require(opts.last)
  w.choose?(pick.id)
  #expect(away == [Int(pick.id)])
  // The rule with numbered conditions is not shown anywhere, and the descriptions do not say "follow".
  let texts = (m.lead + m.notes + m.items.flatMap(\.help)).map(\.text)
  for t in texts {
    #expect(!t.contains("You follow it"))
  }
  #expect(!(b.help + w.help).map(\.text).joined().lowercased().contains("follow"))
  // A failed save says so under the row, as before.
  s.notifications.failed = "banners"
  let failed = try #require(SettingsRows.model(s, a).items.first { $0.id == "banners" })
  #expect(failed.help.last?.text == NotificationsPane.saveFailed)
}

@MainActor @Test func notificationsSectionFromOutsideOpensNotifications() {
  let store = tempStore()
  let c = SettingsController(store: store, plugins: Plugins(storage: MemFlags(), widget: store))
  c.actions.select(.notifications)
  #expect(c.state.page == .notifications && c.state.shown == [.notifications])
}

// MARK: Agents

@Test func agentsPageHasNoAutoApproveRowAndNoRemovedRows() {
  var s = classicState(.agents)
  s.section = .claude
  let ids = SettingsRows.model(s, SettingsActions()).items.map(\.id)
  #expect(ids.contains("agentsSwitch") && ids.contains("agentsTerminalApp") && ids.contains("agentsChanges"), "\(ids)")
  for gone in ["agentsSetUp", "superagentFile", "yourPrompts", "learned", "autoApproveReads"] {
    #expect(!ids.contains(gone), "\(gone)")
  }
}

// MARK: nazwy

@Test func settingsSaysSuperagentAndOwl() {
  var s = classicState(.notch)
  s.plugins = Dictionary(uniqueKeysWithValues: PluginID.allCases.map { ($0, true) })
  s.pluginAvailable = Dictionary(uniqueKeysWithValues: PluginID.allCases.map { ($0, true) })
  s.remoteFlag = true
  s.multiplayerFlag = true
  s.glauka = true
  s.journal = true
  s.glaukaNeedsClaude = true
  s.widget.glaukaCharacter = true
  s.widget.replyVoice = .cloud
  s.voiceText = "Speech on this Mac."
  var texts: [String] = []
  func collect(_ st: SettingsState, _ sec: SettingsSection) {
    texts.append(sec.title)
    let m = SettingsRows.model(st.with(section: sec), SettingsActions())
    texts += (m.lead + m.notes).map(\.text)
    for it in m.items {
      texts.append(it.label)
      texts += [it.value] + it.help.map(\.text) + it.buttons(SettingsActions()).map(\.word)
      if case let .choice(o, _) = it.kind { texts += o.map(\.word) }
    }
  }
  for page in SettingsPage.allCases {
    var st = s
    st.page = page
    texts.append(page.title)
    for sec in st.shown { collect(st, sec) }
  }
  for p in PluginID.allCases where !SettingsState.detailSections(p).isEmpty {
    var st = s
    st.page = .plugins
    st.pluginDetail = p
    texts.append(Plugins.info(p).title)
    for sec in st.shown { collect(st, sec) }
  }
  // Models (shown with the superagent's plugin): every line, help and notice.
  var models = ModelsPane(snapshot: ModelsSnapshot(reading: ModelsPane.defaultReading, rejectedReading: true,
                                                   calls: ModelsCalls(hour: 60, limit: 60, day: 700, dayLimit: 800, categories: [:],
                                                                      readingBlocked: "day", readingResumesAt: nil)))
  texts += [models.help(.model), models.help(.effort)]
  models.saved(nil, ok: false)
  texts += [models.failure ?? "", models.limitNotice ?? ""] + ModelsPane.categories.map(\.help)
  texts += AboutPane.classic(AboutPaneInput(version: "1", update: nil, telemetry: TelemetryAboutInput(status: nil, vault: .none)))
    .rows.flatMap { [$0.title] + $0.help.map(\.text) }
  for t in texts { #expect(!t.contains("Glauka"), "\(t)") }
  #expect(texts.contains("Superagent") && texts.contains("Owl"))
}

// MARK: Models na stronie Agents

/// Models in the classic window are rows with menus: picking a value sends the same change to the service as the
/// column did, and "Details" opens the calls screen.
@MainActor @Test func modelsRowsChangeTheModelWithTheMouse() throws {
  let store = tempStore()
  let c = SettingsController(store: store, plugins: Plugins(storage: MemFlags(), widget: store))
  var posts: [(String, String)] = []
  let snapshot = #"{"models":{"conversation":{"model":"sonnet","effort":"medium"},"reading":{"model":"sonnet","effort":"low"}},"calls":{"hour":3,"limit":60,"day":40,"dayLimit":800,"categories":{"talk":2}},"claude":true}"#
  c.poster = { path, body, done in posts.append((path, String(data: body, encoding: .utf8) ?? "")); done(200, Data(snapshot.utf8)) }
  c.actions.setPlugin(.glauka, true)
  c.actions.selectPage(.agents)
  #expect(c.state.shown.contains(.models))
  let rows = SettingsRows.model(c.state.with(section: .models), c.actions).items
  #expect(rows.map(\.id) == ["models:model", "models:effort", "models:calls"])
  let model = try #require(rows.first)
  guard case let .menu(opts, sel) = model.control else { Issue.record("no menu: \(model.control)"); return }
  #expect(sel == "sonnet" && opts.map(\.id) == ModelsPane.models)
  model.choose?("opus")
  let set = try #require(posts.last { $0.1.contains("\"op\":\"set\"") })
  #expect(set.0 == "/api/glauka/models" && set.1.contains("\"reading\"") && set.1.contains("opus"))
  let calls = try #require(SettingsRows.model(c.state.with(section: .models), c.actions).items.last)
  try #require(calls.buttons(c.actions).first { $0.word == "Details" }).run()
  #expect(c.state.models.showsCalls)
  #expect(SettingsRows.model(c.state.with(section: .models), c.actions).items.first?.id == "calls:card")
}
