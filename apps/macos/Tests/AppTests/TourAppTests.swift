// Oprowadzenie i pytanie o miejsce prawdziwą drogą: `app.json` → `EngineLink` → `TourController` / `WidgetController` →
// polecenie silnika na niby (`FakeEngine`). Panel nie powstaje, wcięcie ma geometrię testową, nic nie pojawia się na ekranie.
import AppKit
import Foundation
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite("Oprowadzenie przy wcięciu", .serialized)
struct TourAppTests {
  init() { _ = NSApplication.shared }

  private static let screen = NotchScreenInfo(
    displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
    auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
    auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 37)

  @MainActor private final class Rig {
    let e: FakeEngine
    let w = WidgetController()
    let t = TourController()
    var notch = true
    var moment = TourPolicy.Moment()
    var urls: [URL] = []

    init(running: Bool = true) throws {
      e = FakeEngine(running: running)
      e.answer(#"{"ok":true}"#)
      w.engine = e.link
      w.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
      w.commands = WidgetCommandClient { _, _, done in done(200, Data(#"{"ok":true}"#.utf8)) }
      let g = try #require(NotchGeometry(screen: TourAppTests.screen))
      w.useGeometryForTests(g)
      t.engine = { [unowned self] in self.e.link }
      t.widget = { [unowned self] in self.w }
      t.geometry = { g }
      t.notchOn = { [unowned self] in self.notch }
      t.setNotch = { [unowned self] in self.notch = $0 }
      t.moment = { [unowned self] in self.moment }
      t.openURL = { [unowned self] in self.urls.append($0) }
      t.attach()
    }

    func agents() {
      var a = WidgetAgent(id: "p:9", name: "Kiln", group: "working", detailKind: "doing", detailText: "Working", lastActive: 39_990_000, inPlugin: true)
      a.sessionId = "S-X"
      var s = AgentsSnapshot(now: 40_000_000, agents: [a])
      s.mine = WidgetMine(visible: ["p:9"], others: [])
      w.linkChanged(.up)
      w.received(s)
    }

    func press(_ title: String) throws {
      t.act(try #require(t.card?.buttons.first { $0.title == title }, "\(title) w \(t.card?.buttons.map(\.title) ?? [])").action)
    }
  }

  private static func ask(_ id: String, kind: String = "question") -> [String: Any] {
    ["id": id, "kind": kind, "from": ["slug": "ann-lee", "name": "Ann Lee"], "text": "Which one?", "state": "waiting"]
  }

  private static let idle: [String: Any] = ["base": ["nodes": 1, "build": ["state": "idle"]]]
  private static let both: [String: Any] = ["open": false, "client": "claude", "where": NSNull(), "apps": ["terminal", "claude"]]

  // MARK: otwieranie

  @Test func otwieraSieRazGdyJestCisza() throws {
    let r = try Rig()
    r.e.state(more: Self.idle)
    r.moment.fullScreen = true
    #expect(!r.t.check() && r.t.card == nil && !TourPolicy.seen(r.t.flags), "czekanie nie zapisuje klucza")
    r.moment.fullScreen = false
    #expect(r.t.check() && r.t.card?.kind == .dots(on: true) && TourPolicy.seen(r.t.flags))
    try r.press("Keep them")
    r.t.act(.close)
    #expect(r.t.card == nil && r.t.check() && r.t.card == nil, "zamknięte w połowie nie wraca")
    r.t.open()
    #expect(r.t.card?.kind == .dots(on: true), "„See how it works” zaczyna od początku")
  }

  /// Karta, o którą nikt nie prosił, schodzi z udostępnianego ekranu i sprzed filmu, a potem wraca ta sama.
  @Test func ustepujeUdostepnianiuIPelnemuEkranowi() throws {
    let r = try Rig()
    r.e.state(more: Self.idle)
    #expect(r.t.check())
    try r.press("Keep them")
    for path in [\TourPolicy.Moment.screenShared, \.fullScreen] {
      r.moment[keyPath: path] = true
      r.t.spaceChanged()
      #expect(r.t.hushed && r.t.card?.kind == .skills)
      r.moment[keyPath: path] = false
      r.t.lookAround()
      #expect(!r.t.hushed && r.t.card?.kind == .skills)
    }
    // Otwartej na życzenie nic nie chowa.
    r.t.open()
    r.moment.screenShared = true
    r.t.spaceChanged()
    #expect(!r.t.hushed && r.t.card?.kind == .dots(on: true))
  }

  /// Aplikacja nowsza od silnika: jedyne samoczynne oprowadzenie czeka na silnik, który umie zbudować bazę.
  @Test func poAktualizacjiCzekaNaSilnik() throws {
    let r = try Rig()
    #expect(!r.t.check() && r.t.card == nil && !TourPolicy.seen(r.t.flags))
    r.e.state(more: Self.idle)
    #expect(r.t.check() && r.t.card?.kind == .dots(on: true))
  }

  /// Prawdziwy odczyt ekranu (blokada, lista okien, prywatny symbol) przechodzi; w testach i tak nic się nie otwiera.
  @Test func wTestachNigdySamo() {
    let t = TourController(), w = WidgetController()
    t.widget = { w }
    #expect(TourPolicy.wait(t.moment()) == .testRun && !t.check() && t.card == nil)
  }

  @Test func piecKartIKoniec() throws {
    let r = try Rig()
    r.t.open()
    var kinds: [TourCardKind] = []
    while let c = r.t.card, kinds.count < 9 { kinds.append(c.kind); r.t.act(.next) }
    #expect(kinds == [.dots(on: true), .skills, .tailscale(.on), .owl(.notch), .base(.legacy)] && r.t.card == nil)
  }

  @Test func bezSilnikaDwieKartyAGdyPrzyjdzieIdzieDalejOdPolecen() throws {
    let r = try Rig(running: false)
    r.t.installEngine = { nil }
    r.t.open()
    #expect(r.t.card?.steps == 2)
    try r.press("Keep them")
    #expect(r.t.card?.kind == .base(.noEngine))
    try r.press("Set up")
    #expect(r.t.card?.note == TourCopy.pressEnter, "w aplikacji Claude czeka wpisane zdanie")
    r.t.installEngine = { "Copied." }
    try r.press("Set up")
    #expect(r.t.card?.note == "Copied.")
    r.e.state(more: Self.idle)
    #expect(r.t.card?.kind == .skills && r.t.card?.step == 1 && r.t.card?.steps == 5 && r.t.card?.note == nil)
    #expect(!TourPolicy.owesRest(r.t.flags))
    // Zamknięte bez silnika: reszta raz, gdy się pojawi.
    let s = try Rig(running: false)
    #expect(s.t.check() && s.t.card?.steps == 2)
    s.t.act(.close)
    #expect(s.t.check() && s.t.card == nil, "bez silnika nic nie wraca")
    s.e.state(more: Self.idle)
    #expect(s.t.check() && s.t.card?.kind == .skills)
    s.t.act(.close)
    #expect(s.t.check() && s.t.card == nil)
    // Silnik przychodzi na pierwszej karcie: całe oprowadzenie idzie raz i nie wraca po zamknięciu.
    let p = try Rig(running: false)
    #expect(p.t.check() && p.t.card?.steps == 2)
    p.e.state(more: Self.idle)
    #expect(p.t.card?.steps == 5 && p.t.card?.step == 0)
    try p.press("Keep them")
    #expect(p.t.card?.kind == .skills)
    p.t.act(.close)
    #expect(!TourPolicy.owesRest(p.t.flags) && p.t.check() && p.t.card == nil)
  }

  @Test func ustepujeRozwinietemuWcieciuIWracaNaTeSamaKarte() throws {
    let r = try Rig()
    r.agents()
    r.t.open()
    try r.press("Keep them")
    r.w.showAgentsFromMenu()
    #expect(!r.w.atRest && r.t.yields && r.t.card?.kind == .skills)
    r.w.collapse()
    #expect(r.w.atRest && !r.t.yields && r.t.card?.kind == .skills)
    // Otwarcie na życzenie zwija wcięcie, które zasłoniłoby kartę.
    r.w.showAgentsFromMenu()
    r.t.open()
    #expect(r.w.atRest && !r.t.yields && r.t.card?.kind == .dots(on: true))
  }

  @Test func notNowWylaczaWciecieAKartaZostaje() throws {
    let r = try Rig()
    r.t.open()
    try r.press("Not now")
    #expect(!r.notch && r.t.card?.kind == .dots(on: false))
    try r.press("Turn on")
    #expect(r.notch && r.t.card?.kind == .dots(on: true))
    try r.press("Not now")
    r.t.act(.next); r.t.act(.next); r.t.act(.next)
    #expect(r.t.card?.kind == .owl(.superagentOnly), "bez zgody na powiadomienia karta ich nie obiecuje")
  }

  @Test func tailscaleDoPobrania() throws {
    let r = try Rig()
    r.e.state(more: ["network": "no-tailscale"])
    r.t.open()
    r.t.act(.next); r.t.act(.next)
    try r.press("Get Tailscale")
    #expect(r.urls == [TourController.tailscale] && r.t.card?.kind == .tailscale(.missing))
  }

  // MARK: baza

  @Test func budowaRuszaDopieroPoKliknieciu() async throws {
    let r = try Rig()
    let idle: [String: Any] = ["base": ["nodes": 1, "build": ["state": "idle"]]]
    r.e.state(more: idle)
    r.t.open()
    for _ in 0..<4 { r.t.act(.next) }
    #expect(r.t.card?.kind == .base(.idle) && r.e.calls.isEmpty, "samo oglądanie niczego nie woła")
    try r.press("Build my knowledge base")
    #expect(r.t.card?.kind == .base(.building(done: 0, total: 0)), "od razu widać, że ruszyło")
    r.t.act(.build)
    #expect(await FakeEngine.wait { r.e.calls.count == 1 } && r.e.calls[0].hasPrefix("app build|"))
    r.e.state(more: idle)
    #expect(r.t.card?.kind == .base(.building(done: 0, total: 0)), "stary plik nie cofa karty")
    r.e.state(more: ["base": ["nodes": 9, "build": ["state": "building", "done": 3, "total": 10]]])
    #expect(r.t.card?.text.hasPrefix("3 of 10") == true)
    try r.press("Stop")
    #expect(r.t.card?.note == TourCopy.stopping && r.t.card?.buttons.map(\.title) == ["Done"])
    #expect(await FakeEngine.wait { r.e.calls.count == 2 } && r.e.calls[1].hasPrefix("app build --stop|"))
    r.e.state(more: ["base": ["nodes": 9, "build": ["state": "ready"]]])
    #expect(r.t.card?.kind == .base(.ready) && r.t.card?.note == nil)
    r.e.state(more: ["base": ["nodes": 9, "build": ["state": "ready", "done": 3, "total": 10]]])
    try r.press("Continue")
    #expect(r.t.card?.kind == .base(.building(done: 0, total: 0)))
    #expect(await FakeEngine.wait { r.e.calls.count == 3 } && r.e.calls[2].hasPrefix("app build|"))
    r.e.state(more: ["base": ["nodes": 9, "build": ["state": "ready"]]])
    try r.press("Done")
    #expect(r.t.card == nil)
  }

  @Test func odmowaBudowyIRozmowaWTrakcie() async throws {
    let r = try Rig()
    r.e.state(more: ["base": ["nodes": 0, "build": ["state": "needs", "need": "limit"]]])
    #expect(r.e.link.baseNeedsYou)
    r.e.link.closeBaseRow()
    #expect(!r.e.link.baseNeedsYou)
    r.t.openBase()
    r.e.answer(#"{"ok":false,"error":"unavailable"}"#)
    try r.press("Continue")
    #expect(await FakeEngine.wait { r.t.card?.note == SuperagentSay.failed } && r.t.card?.kind == .base(.needs(.limit, saved: false)))
    #expect(r.e.link.baseNeedsYou, "nowa próba przywraca wiersz")
    // Bazę buduje właśnie rozmowa: karta prowadzi do niej i znika.
    r.e.answer(#"{"ok":false,"error":"in-conversation"}"#)
    try r.press("Continue")
    #expect(await FakeEngine.wait { r.e.calls.count == 3 } && r.e.calls[2].hasPrefix("app open|"))
  }

  @Test func samaKartaBazyNieZabieraOprowadzenia() throws {
    let r = try Rig()
    r.e.state(more: Self.idle)
    r.t.openBase()
    r.t.act(.close)
    #expect(!TourPolicy.seen(r.t.flags) && r.t.card == nil)
    #expect(r.t.check() && r.t.card?.step == 0 && r.t.card?.steps == 5)
    r.t.act(.close)
    #expect(TourPolicy.seen(r.t.flags) && r.t.check() && r.t.card == nil)
  }

  @Test func otwartaRozmowaKonczyOprowadzenie() async throws {
    let r = try Rig()
    r.t.openBase()
    r.e.answer(#"{"ok":false,"error":"no-client"}"#)
    try r.press("Open my superagent")
    #expect(await FakeEngine.wait { r.t.card?.note == SuperagentSay.noClient })
    r.e.answer(#"{"ok":true}"#)
    try r.press("Open my superagent")
    #expect(await FakeEngine.wait { r.t.card == nil })
  }

  // MARK: miejsce

  @Test func pytanieOMiejscePadaRaz() async throws {
    let r = try Rig()
    r.agents()
    r.e.state(more: ["superagent": Self.both, "waiting": [Self.ask("ask1")]])
    let a = r.w.makeActions()
    // Krzyżyk: nic się nie otwiera, następny klik pyta znowu.
    a.personAsk("ask1")
    #expect(r.t.card == TourCopy.whereToOpen && r.e.calls.isEmpty)
    r.t.act(.close)
    #expect(r.t.card == nil && r.e.calls.isEmpty && !r.e.link.opening)
    // Klik z rozwiniętej listy: lista się zwija, żeby nie zasłonić pytania.
    r.w.showAgentsFromMenu()
    a.personAsk("ask1")
    #expect(r.w.atRest && !r.t.yields && r.t.card == TourCopy.whereToOpen)
    try r.press("Terminal")
    #expect(await FakeEngine.wait { r.e.calls.count == 2 && !r.e.link.opening })
    #expect(r.e.calls.map { $0.split(separator: "|")[0] } == ["app where terminal", "app open ask1"] && r.t.card == nil)
    // Silnik jeszcze nie powtórzył wyboru w pliku, a drugi klik już nie pyta.
    a.personAsk("ask1")
    #expect(await FakeEngine.wait { r.e.calls.count == 3 } && r.t.card == nil)
    #expect(!TourPolicy.seen(r.t.flags), "to nie jest oprowadzenie")
  }

  @Test func bezWyboruAlboStarszySilnikNiePyta() async throws {
    let r = try Rig()
    var one = Self.both
    one["apps"] = ["terminal"]
    for (n, agent) in [["open": false, "client": "claude"], one].enumerated() {
      r.e.state(more: ["superagent": agent])
      r.w.openSuperagent(from: .menu) { _ in }
      #expect(await FakeEngine.wait { r.e.calls.count == n + 1 && !r.e.link.opening } && r.t.card == nil)
    }
  }

  /// Pytanie o miejsce w środku oprowadzenia oddaje kartę, na której stało.
  @Test func miejsceWOprowadzeniu() throws {
    let r = try Rig()
    r.e.state(more: ["superagent": Self.both])
    r.t.open()
    r.t.act(.next)
    r.w.openSuperagent(from: .menu) { _ in }
    #expect(r.t.card == TourCopy.whereToOpen)
    r.t.act(.close)
    #expect(r.t.card?.kind == .skills)
    // Rozmowa z ostatniej karty: krzyżyk przy pytaniu wraca na nią, nie zamyka oprowadzenia.
    r.t.openBase()
    r.t.act(.openSuperagent)
    #expect(r.t.card == TourCopy.whereToOpen)
    r.t.act(.close)
    #expect(r.t.card?.kind == .base(.legacy) && r.e.calls.isEmpty)
    r.t.open()
    for _ in 0..<3 { r.t.act(.next) }
    #expect(r.t.card?.buttons.map(\.title) == ["Next"], "jedna myśl na kartę: o miejsce pyta dopiero pierwszy klik")
  }

  // MARK: głowa osoby (K0-133)

  @Test func glowaJednoPytanieRozmowaKilkaLista() async throws {
    let r = try Rig()
    r.agents()
    r.e.state(more: ["superagent": ["open": false, "client": "claude"], "waiting": [Self.ask("ask1"), Self.ask("f1", kind: "file"), Self.ask("ask2")]])
    let a = r.w.makeActions()
    a.personAsk("ask1")
    #expect(!r.w.atRest && r.w.interaction.mode == .lines, "trzy rzeczy: lista")
    a.personAsk("ask1")
    try await Task.sleep(for: .milliseconds(100))
    #expect(!r.w.atRest && r.e.calls.isEmpty, "drugi klik jej nie zwija i nic nie otwiera")
    r.w.collapse()
    r.e.state(more: ["superagent": ["open": false, "client": "claude"], "waiting": [Self.ask("ask2")]])
    a.personAsk("ask2")
    #expect(await FakeEngine.wait { r.e.calls.count == 1 } && r.e.calls[0].hasPrefix("app open ask2|"))
  }

  // MARK: Settings i panel

  @Test func wierszeWSettings() throws {
    let r = try Rig()
    func items(_ more: [String: Any]) -> [SettingsItem] {
      r.e.state(more: more)
      var s = SettingsState()
      s.setup.engine = r.e.link.reader.status
      (s.setup.place, s.setup.base) = (r.e.link.place, r.e.link.base)
      return SettingsRows.thisMac(s, SettingsActions()).items
    }
    #expect(items([:]).map(\.id) == ["superagent", "service", "hooks", "terminal"], "starszy silnik: bez nowych wierszy")
    var rows = items(["superagent": Self.both, "base": ["nodes": 1, "build": ["state": "building", "done": 3, "total": 10]]])
    #expect(rows.map(\.id).prefix(3) == ["superagent", "opensIn", "knowledgeBase"])
    #expect(rows[1].help.first?.text == "It asks you the first time." && rows[2].value == "building, 3 of 10" && rows[2].run?.word == "stop")
    rows = items(["base": ["nodes": 1, "build": ["state": "needs", "need": "sign-in"]]])
    #expect(rows[1].id == "knowledgeBase" && rows[1].help.first?.text == "Claude Code in Terminal is not signed in. Type claude there, sign in, then try again." && rows[1].run?.word == "Try again")
    rows = items(["superagent": ["open": false, "client": "claude", "apps": ["claude"]], "base": ["nodes": 9, "build": ["state": "ready", "done": 3, "total": 10]]])
    #expect(rows[1].id == "knowledgeBase" && rows[1].value == "paused, 3 of 10" && rows[1].run?.word == "continue", "jedno miejsce: nie ma czego wybierać")
    #expect(SettingsRows.general(SettingsState(), SettingsActions()).items.last?.label == "See how it works")
  }

  @Test func ramkaPaneluWisiPodWcieciem() throws {
    let g = try #require(NotchGeometry(screen: Self.screen))
    let f = TourPanel.frame(height: 330.4, g)
    #expect(f.maxY == 982 && f.width == 558 && abs(f.midX - g.notch.midX) <= 1 && f.height == 331)
    let model = TourPanelModel(card: TourCopy.card(.dots, TourContext()), bandHeight: g.bandHeight) { _ in }
    let p = TourPanel(model: model)
    p.fit(g)
    let first = p.frame.height
    #expect(first > 250 && first < 500 && p.frame.maxY == 982, "\(p.frame)")
    model.card = TourCopy.whereToOpen
    p.fit(g)
    #expect(p.frame.height < first && p.frame.width == 558 && p.frame.maxY == 982, "krótsza karta, niższy panel: \(p.frame)")
    // Pas z kropkami szerszy z jednej strony: karta symetryczna i nie węższa; bardzo szeroki pas wystaje.
    let (left, right) = (g.restingShell(left: 200, right: 0), g.restingShell(left: 400, right: 0))
    p.fit(g, band: left)
    #expect(p.frame.minX <= left.minX - 8 && p.frame.maxX >= left.maxX && p.frame.width > 558, "\(p.frame) \(left)")
    #expect(TourPanel.width(right, g) == 640)
    #expect(p.level.rawValue == NotchPanel.level.rawValue - 1)
    #expect(!p.canBecomeKey && !p.canBecomeMain && !p.isVisible)
  }
}
