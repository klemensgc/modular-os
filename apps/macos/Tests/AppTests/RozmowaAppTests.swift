// Rozmowa z osobą prawdziwą drogą (WP-ROZMOWA §1, §2): `app.json` → `EngineLink` → `WidgetController` → akcje widoku →
// polecenie silnika na niby. Usługa agentów podmieniona; bez okien na ekranie, dźwięku i sieci.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite(.serialized) struct RozmowaAppTests {
  private final class Engine: @unchecked Sendable {
    private let lock = NSLock()
    private var _slow = false
    /// Odczyt rozmowy trwa długo.
    var slow: Bool { get { lock.withLock { _slow } } set { lock.withLock { _slow = newValue } } }
    private var _calls: [String] = [], _items: [[String: Any]] = [], _reply = #"{"ok":true,"to":"running","id":"s1"}"#
    var calls: [String] { lock.withLock { _calls } }
    var items: [[String: Any]] { get { lock.withLock { _items } } set { lock.withLock { _items = newValue } } }
    var reply: String { get { lock.withLock { _reply } } set { lock.withLock { _reply = newValue } } }

    func run(_ args: [String], _ input: Data?) -> Data {
      for _ in 0..<200 where args[1] == "thread" && slow { usleep(10_000) }
      return lock.withLock {
        _calls.append((args + (input.map { [String(decoding: $0, as: UTF8.self)] } ?? [])).joined(separator: "|"))
        guard args[1] == "thread" else { return Data(_reply.utf8) }
        let person: [String: Any] = ["slug": args[2], "name": "Alex Winter", "device": "Mac", "online": true]
        return try! JSONSerialization.data(withJSONObject: ["ok": true, "person": person, "items": _items] as [String: Any])
      }
    }
    /// Bez odczytów rozmowy.
    var words: [String] { calls.filter { !$0.hasPrefix("app|thread") } }
  }

  @MainActor private final class Rig {
    let home = "/private/tmp/mo-engine-\(UUID().uuidString)"
    let engine = Engine()
    let c = WidgetController()
    let panel = NotchPanel()
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var focused: [String] = []

    init() throws {
      try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
      FileManager.default.createFile(atPath: home + "/.local/bin/modularos", contents: Data("#!/bin/bash\n# silnik\n".utf8), attributes: [.posixPermissions: 0o755])
      let link = EngineLink(commands: EngineCommands(home: home, runner: { [engine] _, a, i in engine.run(a, i) }), now: { [unowned self] in self.clock })
      link.observe { [weak c] in c?.peopleChanged() }
      c.engine = link
      c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
      c.focusClient = AgentFocusClient { [unowned self] _, body, done in
        self.focused.append(((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["id"] as? String ?? "")
        done(200, Data(#"{"result":"focused","app":"other"}"#.utf8))
      }
      let screen = NotchScreenInfo(displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                   auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                   auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 37)
      c.useGeometryForTests(try #require(NotchGeometry(screen: screen)), panel: panel)
      c.linkChanged(.up)
    }

    deinit { try? FileManager.default.removeItem(atPath: home) }

    func iso(_ ago: TimeInterval = 0) -> String { clock.addingTimeInterval(-ago).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    func item(_ id: String, _ kind: String, mine: Bool, _ text: String, _ state: String, _ more: [String: Any] = [:]) -> [String: Any] {
      ["id": id, "kind": kind, "mine": mine, "text": text, "state": state, "at": iso(60)].merging(more) { $1 }
    }

    func state(open: Bool = true, waiting: Bool = false, unread: Bool = false, _ more: [String: Any] = [:]) {
      let alex: [String: Any] = ["slug": "alex-w", "name": "Alex Winter"]
      let o: [String: Any] = [
        "v": 1, "engine": "3.3.0", "at": iso(), "network": "ok", "superagent": ["open": open, "client": "claude", "session": open ? "SUPER" : NSNull()] as [String: Any],
        "waiting": waiting ? [["id": "q1", "kind": "question", "from": alex, "text": "Go?", "state": "waiting"]] : [], "sent": [Any](), "back": [Any](),
        "recent": [["slug": "alex-w", "name": "Alex Winter", "device": "Mac", "at": iso(60), "online": true, "unread": unread]],
      ]
      c.engine.received(try! JSONSerialization.data(withJSONObject: o.merging(more) { $1 }))
    }

    func agents(_ group: String = "working", superagent: Bool = true, sid: String = "SUPER", client: String = "terminal") {
      func one(_ id: String, _ group: String, _ sid: String) -> WidgetAgent {
        var a = WidgetAgent(id: id, name: id, group: group, detailKind: "doing", detailText: "Working", lastActive: 39_990_000, inPlugin: true)
        a.sessionId = sid
        a.client = client
        return a
      }
      let list = [one("p:1", "working", "S1")] + (superagent ? [one("p:9", group, sid)] : [])
      var s = AgentsSnapshot(now: 40_000_000, agents: list)
      s.mine = WidgetMine(visible: list.map(\.id), others: [])
      c.received(s)
    }

    func wait(_ ok: () -> Bool) async -> Bool {
      for _ in 0..<200 where !ok() { try? await Task.sleep(for: .milliseconds(10)) }
      return ok()
    }

    var owls: [MultiplayerBandAsk] {
      c.viewState.right.flatMap { i -> [MultiplayerBandAsk] in
        guard case let .macs(w) = i else { return [] }
        return w.cells.compactMap { if case let .person(p) = $0 { return p }; return nil }
      }
    }
    var dot: WidgetHue? {
      (c.viewState.left + c.viewState.right).compactMap { if case let .tab(id, _, hue, _) = $0, id == SuperagentDot.id { return hue }; return nil }.first
    }
    var bubbles: [ThreadBubble] { c.store.thread?.bubbles ?? [] }
  }

  @Test func sowaOtwieraRozmoweNaMiejscuListy() async throws {
    let r = try Rig()
    r.agents()
    r.state()
    #expect(r.owls.isEmpty && r.dot == .blue, "w spoczynku sama kropka superagenta")
    r.state(unread: true)
    #expect(r.owls.isEmpty, "odpowiedź nie wystawia sowy w spoczynku")
    let a = r.c.makeActions()
    r.engine.items = [r.item("q2", "question", mine: true, "How?", "answered", ["session": "S1"]), r.item("answer-q2", "answer", mine: false, "Fine.", "answered", ["re": "q2"])]
    a.toggleKeepOpen()
    #expect(r.owls.map(\.peerId) == ["alex-w"] && r.owls[0].green)
    a.toggleKeepOpen()
    a.talk("alex-w")
    #expect(r.c.viewState.presentation == .expanded && r.c.store.thread?.name == "Alex Winter", "nagłówek od razu, zanim silnik odda wymianę")
    #expect(await r.wait { r.bubbles.count == 2 } && r.engine.calls == ["app|thread|alex-w|--read"])
    #expect(r.c.store.plus?.placeholder == "Ask Alex…" && r.c.store.threadHeight > PersonThreadLayout.header && r.c.store.glauka == nil)
    #expect(r.bubbles[1].line == "In Terminal" && r.bubbles[1].action == .session("S1"))
    a.threadAction(.session("S1"))
    #expect(r.focused == ["p:1"])
    #expect(!r.panel.isVisible)
  }

  /// Osoba w pasie nad pełnym widokiem: rozmowę otwiera strona, a gdy jej nie zna, lista jak dotąd.
  @Test func sowaNadPelnymWidokiem() async throws {
    struct Mute: DaemonPoster {
      func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {}
    }
    let r = try Rig()
    r.agents()
    r.state()
    r.c.makeFullPage = { FullViewPage(daemon: Mute()) }
    r.c.reduceMotion = { true }
    let a = r.c.makeActions()
    a.toggleKeepOpen()
    a.window()
    let page = try #require(r.c.fullPage)
    _ = try await page.web.evaluateJavaScript("window.got = []; window.__moDo = (...a) => { got.push(a.join()); return true; }; 1")
    a.talk("alex-w")
    try await Task.sleep(for: .milliseconds(800))
    #expect(try await page.web.evaluateJavaScript("got") as? [String] == ["person,alex-w"])
    #expect(r.c.machine.full && !r.c.plus.state.open)
    _ = try await page.web.evaluateJavaScript("window.__moDo = () => false; 1")
    a.talk("alex-w")
    #expect(await r.wait { !r.c.machine.full && r.c.store.thread?.name == "Alex Winter" })
  }

  @Test func zamkniecieWracaDoListyAAwariaUslugiNieZamyka() async throws {
    let r = try Rig()
    r.agents()
    r.state()
    let a = r.c.makeActions()
    a.talk("alex-w")
    r.c.linkChanged(.down(failures: 3))
    #expect(r.c.store.thread != nil && r.c.store.plus?.person != nil)
    a.plusCancel()
    #expect(r.c.store.thread == nil && r.c.store.plus == nil && r.c.engine.talking == nil)
    r.c.linkChanged(.up)
    a.talk("alex-w")
    a.talk("alex-w")
    #expect(r.c.store.thread == nil, "drugi klik w sowę zamyka")
    a.talk("nie-ma")
    #expect(r.c.store.thread == nil)
  }

  /// „Send”: dymek od razu, prawdziwa treść po wysłaniu, zdanie po 2 minutach.
  @Test func pytanieZTegoSamegoPola() async throws {
    let r = try Rig()
    r.agents()
    r.state()
    let a = r.c.makeActions()
    a.talk("alex-w")
    #expect(await r.wait { r.engine.calls.count == 1 })
    a.plusType("Is the film ready?")
    a.plusSend()
    #expect(r.bubbles.map(\.text) == ["Is the film ready?"] && r.bubbles[0].line == "Sending…" && r.c.store.plus?.draft == "", "dymek przed odpowiedzią silnika")
    #expect(await r.wait { r.c.store.plus?.phase == .compose } && r.engine.words == ["app|say|--from|person|--to|alex-w|Is the film ready?"])
    r.engine.items = [r.item("s1", "question", mine: true, "Is the film ready?", "sending", ["said": "s1"])]
    r.clock += 121
    r.state()
    #expect(await r.wait { r.bubbles.first?.line == PersonThread.late } && r.bubbles.count == 1 && r.bubbles[0].action == .superagent(nil))
    r.engine.items = [r.item("q7", "question", mine: true, "Is the launch film ready? The one for modularOS.", "approved", ["said": "s1"])]
    r.state(["people": 3])
    #expect(await r.wait { r.bubbles.first?.line == "On its way" } && r.bubbles.count == 1)
  }

  @Test func odmowaOddajeTekstAPowodOknaStoiPodDymkiem() async throws {
    let r = try Rig()
    r.agents()
    r.state(open: false)
    let a = r.c.makeActions()
    a.talk("alex-w")
    r.engine.reply = #"{"ok":false,"error":"rate-limited"}"#
    a.plusType("Hi")
    a.plusSubmit()
    #expect(await r.wait { r.c.store.plus?.phase == .compose } && r.bubbles.isEmpty && r.c.store.plus?.draft == "Hi" && r.c.store.plus?.sentence == SuperagentSay.tooMany)
    r.engine.reply = #"{"ok":true,"to":"new","id":"s1","why":"Claude Code isn't signed in. Sign in where the window opened."}"#
    a.plusSend()
    #expect(await r.wait { r.bubbles.first?.line?.hasPrefix("Claude Code isn't signed in.") == true })
  }

  /// Osoba czeka: tekst człowieka wychodzi od razu i bez zmian; szkic staje w polu i sam nie wychodzi.
  @Test func odpowiedzISzkic() async throws {
    let r = try Rig()
    r.agents()
    let q = r.item("q1", "question", mine: false, "Go?", "waiting")
    r.engine.items = [q]
    r.state(waiting: true)
    #expect(r.owls.map(\.count) == [1], "czekający stoi w spoczynku")
    let a = r.c.makeActions()
    a.personRow(try #require(r.c.engine.rows.first))
    #expect(await r.wait { r.bubbles.count == 1 } && r.bubbles[0].asks && r.c.store.plus?.placeholder == "Answer Alex…", "wiersz prowadzi do rozmowy")
    a.plusDraft()
    #expect(await r.wait { r.c.store.plus?.phase == .compose } && r.engine.words == ["app|say|--from|person|--to|alex-w|--re|q1|"] && r.bubbles.count == 1)
    #expect(r.c.store.plus?.person?.drafting == true)
    r.engine.items = [q.merging(["draft": "Go at noon."]) { $1 }]
    r.state(waiting: true, ["people": 3])
    #expect(await r.wait { r.c.store.plus?.draft == "Go at noon." } && r.engine.words.count == 1 && r.c.store.plus?.person?.drafting == false)
    a.plusType("Go at one.")
    r.engine.reply = #"{"ok":true,"id":"a1"}"#
    r.engine.items = [q, r.item("a1", "answer", mine: true, "Go at one.", "delivered", ["re": "q1"])]
    a.plusSend()
    #expect(await r.wait { r.bubbles.count == 2 } && r.engine.words.last == "app|answer|q1|Go at one." && r.bubbles[1].line == "On Alex's Mac")
    #expect(r.c.store.plus?.placeholder == "Ask Alex…" && !r.bubbles[0].asks)
  }

  @Test func ponowienieIPlik() async throws {
    let r = try Rig()
    r.agents()
    r.engine.items = [r.item("q3", "question", mine: true, "Lost?", "undelivered", ["canResend": true]), r.item("f1", "file", mine: false, "a.png", "received", ["path": "/nie/ma/a.png"])]
    r.state()
    let a = r.c.makeActions()
    a.talk("alex-w")
    #expect(await r.wait { r.bubbles.count == 2 })
    a.threadAction(try #require(r.bubbles[0].action))
    #expect(r.bubbles[0].line == "Sending…")
    #expect(await r.wait { r.engine.words == ["app|resend|q3"] })
    a.showFile(try #require(r.bubbles[1].path))
    #expect(r.c.store.plus?.sentence == EngineLink.fileGone, "pliku już nie ma: jedno zdanie pod polem")
  }

  /// Komputer z `team` ma znak komputera, także gdy sama rozmowa z silnika tego nie mówi; „Open” prowadzi do superagenta.
  @Test func wspolnyKomputer() async throws {
    let r = try Rig()
    r.agents()
    let box: [String: Any] = ["slug": "studio-box", "name": "studio-box", "device": "studio-box"], ask = "studio-box, a shared computer on Tom Baker's account, wants to write to you."
    r.engine.items = [r.item("f1", "file", mine: false, ask, "waiting")]
    r.state(["waiting": [["id": "f1", "kind": "file", "from": box, "text": ask, "state": "waiting", "computer": true]], "recent": [Any]()])
    #expect(r.owls.map(\.computer) == [true] && r.owls.map(\.name) == ["studio-box · shared computer"])
    let row = try #require(r.c.engine.rows.first)
    r.c.makeActions().personRow(row)
    #expect(await r.wait { r.bubbles.count == 1 && r.c.store.thread?.computer == true })
    #expect(!r.bubbles[0].file && r.bubbles[0].action == .superagent("f1"))
    r.c.makeActions().threadAction(.superagent("f1"))
    #expect(await r.wait { r.focused == ["p:9"] || r.engine.words == ["app|open|f1"] })
  }

  /// Dwa kliknięcia w „Send” pod rząd: wychodzi jedna odpowiedź, a szkic do następnego pytania czeka na przeczytanie.
  @Test func dwaKliknieciaWysylajaJednaOdpowiedz() async throws {
    let r = try Rig(), a = r.c.makeActions()
    let q1 = r.item("q1", "question", mine: false, "Is lunch at one?", "waiting", ["draft": "Yes."]), q2 = r.item("q2", "question", mine: false, "Delete the backups?", "waiting", ["draft": "Yes, all of them."])
    r.agents()
    r.engine.items = [q1, q2]
    r.state(waiting: true)
    a.talk("alex-w")
    #expect(await r.wait { r.c.store.plus?.draft == "Yes." && r.c.store.plus?.primaryEnabled == true })
    r.engine.reply = #"{"ok":true,"id":"a1"}"#
    a.plusSend()
    #expect(await r.wait { r.c.store.plus?.draft == "Yes, all of them." })
    let p = try #require(r.c.store.plus)
    #expect(PlusAgentLayout.composeButtons(p).last == .send(sending: false) && !p.primaryEnabled, "przycisk stoi w miejscu, wyłączony")
    try await Task.sleep(for: .milliseconds(200))
    a.plusSend()
    a.plusSubmit()
    #expect(r.engine.words == ["app|answer|q1|Yes."] && r.c.store.plus?.phase == .compose)
    #expect(await r.wait { r.c.store.plus?.primaryEnabled == true })
    a.plusSend()
    #expect(await r.wait { r.engine.words.count == 2 } && r.engine.words[1] == "app|answer|q2|Yes, all of them.")
  }

  /// Klawiatura zostaje w polu, gdy słowa wychodzą: następne litery nie idą do aplikacji pod spodem.
  @Test func klawiaturaZostajeWPoluPoWyslaniu() async throws {
    let r = try Rig(), a = r.c.makeActions()
    r.agents()
    r.state()
    a.talk("alex-w")
    let w = window(WidgetHostRoot(store: r.c.store, actions: a), CGSize(width: 520, height: 420)), ed = try await editor(w)
    #expect(r.panel.acceptsKeys && !r.panel.swallowsKeys)
    ed.insertText("Ready?", replacementRange: ed.selectedRange())
    #expect(await r.wait { r.c.store.plus?.draft == "Ready?" })
    // Pole musi narysować litery, zanim znikną: wyczyszczone w tej samej klatce zostałyby w edytorze systemu.
    try await Task.sleep(for: .milliseconds(300))
    a.plusSend()
    #expect(r.c.store.plus?.phase == .starting && r.panel.acceptsKeys && r.panel.swallowsKeys)
    #expect(await r.wait { r.c.store.plus?.phase == .compose } && r.panel.acceptsKeys && !r.panel.swallowsKeys)
    try await Task.sleep(for: .milliseconds(200))
    // Pole stawia fokus w następnym obiegu pętli, a ta przy całym zestawie bywa zajęta dłużej niż 200 ms.
    #expect(await r.wait { w.firstResponder is NSTextView })
    let now = try #require(w.firstResponder as? NSTextView, "fokus został w polu")
    now.insertText("And", replacementRange: now.selectedRange())
    #expect(await r.wait { r.c.store.plus?.draft == "And" })
  }

  /// Prośba o szkic bez skutku: po dwóch minutach wskazówki wracają do pola razem z powodem.
  @Test func wskazowkiDoSzkicuWracaja() async throws {
    let r = try Rig(), a = r.c.makeActions(), q = r.item("q1", "question", mine: false, "How many?", "waiting")
    r.agents()
    r.engine.items = [q]
    r.state(waiting: true)
    a.talk("alex-w")
    #expect(await r.wait { r.bubbles.count == 1 })
    a.plusType("about forty")
    a.plusDraft()
    #expect(await r.wait { r.c.store.plus?.phase == .compose } && r.c.store.plus?.draft == "" && r.engine.words == ["app|say|--from|person|--to|alex-w|--re|q1|about forty"])
    r.clock += 121
    r.state(waiting: true)
    #expect(await r.wait { r.c.store.plus?.draft == "about forty" } && r.c.store.plus?.sentence == PersonThread.lateDraft)
  }

  /// Dwie osoby o tej samej nazwie: nagłówek i sowa mówią, która to.
  @Test func imiennicyZMakiem() async throws {
    let r = try Rig(), a = r.c.makeActions()
    func one(_ slug: String, _ name: String, _ device: String) -> [String: Any] { ["slug": slug, "name": name, "device": device, "at": r.iso(60), "online": true, "unread": false] }
    r.agents()
    r.state(["recent": [one("alex-w", "Alex Winter", "Mac"), one("alex-w-1f2e3d", "Alex Winter", "Alex's MacBook"), one("ann", "Ann Lee", "Mac")]])
    a.toggleKeepOpen()
    #expect(r.owls.map(\.name) == ["Alex Winter (Mac)", "Alex Winter (MacBook)", "Ann Lee"])
    a.talk("alex-w")
    #expect(r.c.store.thread?.name == "Alex Winter (Mac)")
    #expect(await r.wait { r.engine.calls.count == 1 } && r.c.store.thread?.name == "Alex Winter (Mac)")
  }

  // MARK: dokąd idzie tekst z pola

  /// Prawdziwą drogą: w trakcie pisania przychodzi pytanie, a potem ktoś je rozstrzyga. Podświetlenie idzie za tekstem.
  @Test func tekstNieZmieniaPrzeznaczenia() async throws {
    let r = try Rig(), a = r.c.makeActions(), q = r.item("q1", "question", mine: false, "Go?", "waiting"), q2 = r.item("q2", "question", mine: false, "Delete the backups?", "waiting")
    r.agents()
    r.state()
    a.talk("alex-w")
    #expect(await r.wait { r.engine.calls.count == 1 })
    a.plusType("Can you send me the contract?")
    r.engine.items = [q]
    r.state(waiting: true)
    #expect(await r.wait { r.bubbles.count == 1 } && !r.bubbles[0].asks && r.c.store.plus?.showsDraft == false)
    a.plusSend()
    #expect(await r.wait { r.c.store.plus?.phase == .compose } && r.engine.words == ["app|say|--from|person|--to|alex-w|Can you send me the contract?"])
    #expect(r.bubbles[0].asks && r.c.store.plus?.placeholder == "Answer Alex…")
    a.plusType("Yes.")
    r.engine.items = [q.merging(["state": "answered"]) { $1 }, q2]
    r.state(waiting: true)
    #expect(await r.wait { r.c.store.plus?.answers == nil } && r.bubbles.allSatisfy { !$0.asks })
    a.plusSend()
    a.plusSubmit()
    #expect(r.engine.words.count == 1 && r.c.store.plus?.draft == "Yes." && r.c.store.plus?.sentence?.hasPrefix("That question is already settled.") == true)
  }

  /// Zaraz po wysłaniu odpowiedzi człowiek pisze dalej: to już nie jest odpowiedź na to samo pytanie.
  @Test func nastepneSlowaPoOdpowiedzi() async throws {
    let r = try Rig(), a = r.c.makeActions()
    r.agents()
    r.engine.items = [r.item("q1", "question", mine: false, "Go?", "waiting")]
    r.state(waiting: true)
    a.talk("alex-w")
    #expect(await r.wait { r.bubbles.count == 1 })
    r.engine.reply = #"{"ok":true,"id":"a1"}"#
    r.engine.slow = true
    a.plusType("Go.")
    a.plusSend()
    #expect(await r.wait { r.c.store.plus?.phase == .compose } && r.c.store.plus?.placeholder == "Ask Alex…", "bez czekania na odczyt rozmowy")
    r.engine.slow = false
  }

  /// Pole, w którym człowiek właśnie pisze, przechodzi na inną osobę puste, także gdy edytor systemu oddaje stary tekst.
  @Test func pisaneSlowaNiePrzechodzaNaInnaOsobe() async throws {
    let r = try Rig(), a = r.c.makeActions(), ann: [String: Any] = ["slug": "ann", "name": "Ann Lee", "device": "Mac", "at": r.iso(60), "online": true, "unread": false]
    r.agents()
    r.state(["recent": [["slug": "alex-w", "name": "Alex Winter", "device": "Mac", "at": r.iso(60), "online": true, "unread": false], ann]])
    a.talk("alex-w")
    let w = window(WidgetHostRoot(store: r.c.store, actions: a), CGSize(width: 520, height: 420)), ed = try await editor(w)
    ed.insertText("Only for Alex", replacementRange: ed.selectedRange())
    #expect(await r.wait { r.c.store.plus?.draft == "Only for Alex" })
    // Pole musi narysować litery, zanim znikną: wyczyszczone w tej samej klatce zostałyby w edytorze systemu.
    try await Task.sleep(for: .milliseconds(300))
    a.talk("ann")
    #expect(await r.wait { all(w.contentView!, NSTextField.self).allSatisfy { !$0.stringValue.contains("Alex") } })
    try await Task.sleep(for: .milliseconds(300))
    #expect(r.c.store.plus?.person?.slug == "ann" && r.c.store.plus?.draft == "")
    a.talk("ann")
    a.talk("alex-w")
    try await Task.sleep(for: .milliseconds(300))
    #expect(r.c.store.plus?.draft == "Only for Alex")
  }

  /// Zgoda agenta przychodzi przy otwartej rozmowie: jego kropka żółknie, a karta z „Allow” (także z długim poleceniem,
  /// K0-143) czeka pod rozmową, nie przyjmuje klawiszy i po zamknięciu uzbraja się od nowa.
  @Test(arguments: [true, false]) func zgodaPodRozmowaCzekaNaZamkniecie(_ stays: Bool) throws {
    let r = try Rig(), a = r.c.makeActions()
    r.agents()
    r.state()
    if stays { a.toggleKeepOpen() }
    a.talk("alex-w")
    var ask = WidgetAgent(id: "p:1", name: "p:1", group: "needs", detailKind: "confirm", detailText: "Wants to run Bash", lastActive: 39_990_000, inPlugin: true)
    ask.sessionId = "S1"
    ask.permission = WidgetPermission(tool: "Bash", command: (1...20).map { "step-\($0) --flag" }.joined(separator: "\n"), requestId: "r1")
    var s = AgentsSnapshot(now: 40_000_000, agents: [ask])
    s.mine = WidgetMine(visible: ["p:1"], others: [], othersWaiting: ["p:1"])
    s.asks = [WidgetAsk(id: "p:1", key: "p:1#r1")]
    r.c.received(s)
    #expect(r.c.store.thread != nil && r.c.shownCard == nil, "rozmowa zostaje, zasłonięta karta milczy")
    #expect(r.c.store.state.body?.lines?.open?.row.id == "p:1")
    a.plusCancel()
    #expect(r.c.viewState.presentation == .expanded && r.c.store.thread == nil, "bez „Keep open” pytanie, które czekało pod rozmową, staje samo")
    let card = try #require(r.c.shownCard)
    #expect(OpenLineView.shownCommand(card).map { WidgetOpenCard.approveTitle($0) == "Allow" && $0.scrolls } == true)
  }

  // MARK: kropka superagenta

  @Test func kropkaSuperagentaSkaczeDoRozmowy() async throws {
    let r = try Rig()
    r.agents()
    #expect(r.dot == nil && r.c.viewState.left.count + r.c.viewState.right.count > 0)
    r.state()
    let a = r.c.makeActions()
    a.toggleKeepOpen()
    #expect(r.dot == .blue && r.c.viewState.body?.lines?.lines.map(\.id) == ["p:1"], "bez drugiej kropki i wiersza, zanim przyjdzie nowa migawka")
    r.c.dotTapped(SuperagentDot.id)
    #expect(r.focused == ["p:9"] && r.engine.words.isEmpty)
    r.agents("needs")
    #expect(r.dot == .amber && r.c.viewState.body?.lines?.lines.map(\.name).contains("Superagent") == true)
    // Rozmowy superagenta nie ma na liście usługi: otwiera ją silnik.
    r.agents(superagent: false)
    r.c.dotTapped(SuperagentDot.id)
    #expect(await r.wait { r.engine.words == ["app|open"] } && r.focused.count == 1)
    r.state(open: false)
    #expect(r.dot == nil)
  }

  /// Odpowiedź na pytanie zadane tutaj jest już tutaj: rozmowy superagenta ani rozmowy w tle pod nią nie widać.
  @Test(arguments: [("SUPER", "terminal"), ("S9", "background"), ("S9", "nowy-program")]) func miejsceTylkoNazwane(_ sid: String, _ client: String) async throws {
    let r = try Rig()
    r.agents(sid: sid, client: client)
    r.engine.items = [r.item("answer-q2", "answer", mine: false, "Fine.", "answered", ["session": sid])]
    r.state()
    r.c.makeActions().talk("alex-w")
    #expect(await r.wait { r.bubbles.count == 1 } && r.bubbles[0].line == nil && r.bubbles[0].action == nil)
  }

  /// Zaraz po starcie w tle silnik zna początek numeru rozmowy: jedna kropka i skok do niej, nie drugi superagent.
  @Test func kropkaZarazPoStarcieWTle() throws {
    let r = try Rig()
    r.agents(sid: "0123abcd-a7df-4ab0-9bb1-3df95cb83fa0")
    r.state(["superagent": ["open": true, "client": "claude", "session": "0123abcd"] as [String: Any]])
    r.c.makeActions().toggleKeepOpen()
    #expect(r.dot == .blue && r.c.viewState.body?.lines?.lines.map(\.id) == ["p:1"])
    r.c.dotTapped(SuperagentDot.id)
    #expect(r.focused == ["p:9"] && r.engine.words.isEmpty)
  }

  /// „Shown” i szkic nie zmieniają `app.json`: otwarta rozmowa odświeża się mimo tego samego stanu.
  @Test func otwartaRozmowaCzytaSieSama() async throws {
    let r = try Rig()
    r.agents()
    r.engine.items = [r.item("a1", "answer", mine: true, "Go.", "delivered", ["re": "q1"])]
    r.state()
    r.c.makeActions().talk("alex-w")
    #expect(await r.wait { r.bubbles.first?.line == "On Alex's Mac" })
    r.engine.items = [r.item("a1", "answer", mine: true, "Go.", "delivered", ["re": "q1", "shownAt": r.iso(5)])]
    r.state()
    #expect(await r.wait { r.bubbles.first?.line?.hasPrefix("Shown in Alex's conversation") == true })
    r.c.makeActions().plusCancel()
    let calls = r.engine.calls.count
    r.state()
    #expect(r.engine.calls.count == calls, "zamknięta rozmowa o nic nie pyta")
  }

  /// Starszy silnik nie zna `recent`: ani kropki, ani rozmowy.
  @Test func starszySilnikBezZmian() throws {
    let r = try Rig()
    r.agents()
    r.state(waiting: true, ["recent": NSNull()])
    #expect(r.dot == nil && r.owls.count == 1 && r.owls[0].name.isEmpty && !r.c.engine.talks)
    let a = r.c.makeActions()
    a.toggleKeepOpen()
    #expect(r.c.viewState.body?.lines?.lines.map(\.id).contains("p:9") == true)
  }

  // MARK: rysunek

  /// Wysokość z pomiaru zgadza się z tym, co narysuje SwiftUI: dymek nie jest ucięty i nie ma dziur.
  @Test(arguments: [360, 430] as [CGFloat]) func pomiarDymkow(_ width: CGFloat) throws {
    let long = "The landing page says 3.2, the installer page says 3.1 and the release notes say both, so I need to know which one people should read first."
    let all = [ThreadBubble(id: "1", mine: false, text: "Go?"), ThreadBubble(id: "2", mine: true, text: long, line: "On Alex's Mac"),
               ThreadBubble(id: "3", mine: false, text: "One\n\nTwo\nThree 🦉", asks: true), ThreadBubble(id: "4", mine: true, text: long + long, line: long, action: .superagent(nil)),
               ThreadBubble(id: "5", mine: false, text: String(repeating: "bardzo-dluga-nazwa", count: 9) + ".mov", file: true, path: "/x.mov", place: "In modularos-received"),
               ThreadBubble(id: "6", mine: true, text: "plan.pdf", file: true, path: "/x.pdf", line: "modularOS isn't answering on Małgorzata's Mac. It goes out as soon as it does.")]
    for b in all {
      let v = ThreadBubbleView(bubble: b, name: "Alex", width: width, actions: WidgetActions()).frame(width: PlusAgentLayout.inner(width))
      let host = NSHostingView(rootView: v.fixedSize(horizontal: false, vertical: true))
      #expect(abs(host.fittingSize.height - PersonThreadLayout.height(b, width: width)) <= 3, "dymek \(b.id): \(host.fittingSize.height) i \(PersonThreadLayout.height(b, width: width))")
      #expect(host.fittingSize.width <= PlusAgentLayout.inner(width))
    }
  }

  /// Rozmowa staje na pytaniu, na które idzie odpowiedź, choć pod nim jest dłuższe; bez niego na samym dole.
  @Test(arguments: [true, false]) func rozmowaStajeNaPytaniu(_ asks: Bool) async throws {
    let long = String(repeating: "And before that I need to know which one people should read first. ", count: 14)
    let old = (0..<6).map { ThreadBubble(id: "o\($0)", mine: true, text: "Earlier \($0)") }
    var t = PersonThread(try #require(EngineThread.decode(Data(#"{"ok":true,"person":{"slug":"alex-w","name":"Alex"},"items":[]}"#.utf8))))
    t.bubbles = old + [ThreadBubble(id: "q1", mine: false, text: "How many?", asks: asks), ThreadBubble(id: "q2", mine: false, text: long)]
    let w = window(PersonThreadView(thread: t, width: 400, height: 260, actions: WidgetActions()), CGSize(width: 400, height: 260))
    try await Task.sleep(for: .milliseconds(300))
    let s = try #require(all(w.contentView!, NSScrollView.self).first), seen = s.documentVisibleRect, end = try #require(s.documentView).frame.height
    let top = t.bubbles.prefix(6).reduce(0) { $0 + PersonThreadLayout.height($1, width: 400) + PersonThreadLayout.gap }
    if asks { #expect(abs(seen.minY - top) < 20, "\(seen) i \(top)") } else { #expect(abs(seen.maxY - end) < 2, "\(seen) i \(end)") }
  }

  /// Dymek przecięty na brzegu gaśnie, a cały stoi w pełnym kolorze zaraz pod nagłówkiem: nad nim nic nie zostaje z poprzedniego.
  @Test func przecietyDymekGasnie() async throws {
    var t = PersonThread(try #require(EngineThread.decode(Data(#"{"ok":true,"person":{"slug":"alex-w","name":"Alex"},"items":[]}"#.utf8))))
    t.bubbles = [ThreadBubble(id: "q0", mine: false, text: String(repeating: "Earlier words. ", count: 60)), ThreadBubble(id: "q1", mine: false, text: String(repeating: "Read this first. ", count: 60), asks: true)]
    let size = CGSize(width: 400, height: 260), v = try #require(window(PersonThreadView(thread: t, width: 400, height: 260, actions: WidgetActions()), size).contentView)
    try await Task.sleep(for: .milliseconds(300))
    func shot() throws -> (CGFloat) -> CGFloat {
      let r = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
      v.cacheDisplay(in: v.bounds, to: r)
      let k = CGFloat(r.pixelsHigh) / size.height
      // Lewy margines dymka, bez liter.
      return { y in r.colorAt(x: Int((PlusAgentLayout.edge + 5) * k), y: Int(y * k))?.alphaComponent ?? -1 }
    }
    let top = PersonThreadLayout.header, a = try shot()
    #expect(a(top - 4) < 0.05 && a(top + 16) > 0.95 && a(220) > 0.95 && a(258) < 0.2, "\(a(top - 4)) \(a(top + 16)) \(a(220)) \(a(258))")
    let s = try #require(all(v, NSScrollView.self).first), doc = try #require(s.documentView)
    // Kółko myszy podane wprost temu polu.
    s.scrollWheel(with: try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 300, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:))))
    try await Task.sleep(for: .milliseconds(300))
    let b = try shot()
    #expect(b(top + 1) < 0.2 && b(top + 30) > 0.95, "\(b(top + 1)) \(b(top + 30)) \(doc.frame)")
  }

  /// Długi szkic do osoby: do 12 linii, a dłuższy kończy się w pół linii i daje się przewinąć bez klikania w pole.
  @Test func dlugiSzkicWidac() async throws {
    func plus(_ lines: Int) -> WidgetPlus {
      var p = WidgetPlus()
      _ = p.toggle(WidgetPlusPerson(slug: "a", first: "Alex", open: ["q1"], draft: (1...lines).map { "Line \($0)" }.joined(separator: "\n")))
      return p
    }
    #expect(PlusAgentLayout.fieldLines(plus(10), width: 400) == 10 && PlusAgentLayout.fieldLines(plus(30), width: 400) == 12)
    let line = PlusAgentLayout.lineHeight(PlusAgentLayout.fieldSize) - PlusAgentLayout.spacing
    #expect((PlusAgentLayout.fieldHeight(plus(30), width: 400) - PlusAgentLayout.fieldPadV) / line == 12.5, "ostatnia linia jest przecięta")
    let p = plus(30), h = PlusAgentLayout.fieldHeight(p, width: 400)
    let w = window(PlusField(text: p.draft, lines: 12, scrolls: true, actions: WidgetActions()), CGSize(width: 372, height: h))
    try await Task.sleep(for: .milliseconds(200))
    let s = try #require(all(w.contentView!, NSScrollView.self).first)
    #expect(try #require(s.documentView).frame.height > 510 && s.documentVisibleRect.minY == 0, "cały tekst, od początku: \(s.documentView!.frame) \(s.documentVisibleRect) \(h)")
    #expect(PlusAgentLayout.composeButtons(p) == [.close, .word("Superagent's draft"), .send(sending: false)])
    #expect(PlusAgentLayout.composeButtons(plusEmpty()) == [.close], "bez tekstu nie ma „Send”")
  }

  private func plusEmpty() -> WidgetPlus {
    var p = WidgetPlus()
    _ = p.toggle(WidgetPlusPerson(slug: "a", first: "Alex"))
    return p
  }

  private final class Pole: ObservableObject { @Published var text = "" }
  private struct PoleView: View {
    @ObservedObject var m: Pole
    var body: some View {
      var a = WidgetActions()
      a.plusType = { m.text = $0 }
      return PlusField(text: m.text, lines: 12, scrolls: true, actions: a)
    }
  }

  /// Przewijane pole idzie za kursorem, w dół i w górę.
  @Test func poleIdzieZaKursorem() async throws {
    let m = Pole(), w = window(PoleView(m: m), CGSize(width: 320, height: 266)), ed = try await editor(w)
    ed.insertText((0..<40).map { "Line \($0)" }.joined(separator: "\n"), replacementRange: ed.selectedRange())
    let s = try #require(all(w.contentView!, NSScrollView.self).first), doc = try #require(s.documentView)
    func seen() throws -> Bool { s.documentVisibleRect.contains(doc.convert(try #require(PlusFieldHost.caret(ed)), from: ed).insetBy(dx: 0, dy: 1)) }
    // Zajęty Mac rysuje pole później niż po stałej chwili, więc test czeka na stan, nie na zegar.
    func until(_ ok: () throws -> Bool) async throws -> Bool {
      for _ in 0..<60 { if try ok() { return true }; try await Task.sleep(for: .milliseconds(50)) }
      return try ok()
    }
    #expect(try await until { try seen() && s.documentVisibleRect.minY > 200 }, "\(s.documentVisibleRect)")
    ed.setSelectedRange(NSRange(location: 0, length: 0))
    #expect(try await until { try seen() && s.documentVisibleRect.minY < 20 }, "\(s.documentVisibleRect)")
  }

  /// Okno, które nigdy nie staje na ekranie.
  private func window(_ v: some View, _ size: CGSize) -> NSWindow {
    let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
    w.isReleasedWhenClosed = false
    w.contentView = NSHostingView(rootView: v.frame(width: size.width, height: size.height, alignment: .top))
    w.contentView?.layoutSubtreeIfNeeded()
    return w
  }
  private func all<V: NSView>(_ v: NSView, _: V.Type) -> [V] { (v as? V).map { [$0] } ?? [] + v.subviews.flatMap { all($0, V.self) } }
  private func editor(_ w: NSWindow) async throws -> NSTextView {
    try await Task.sleep(for: .milliseconds(300))
    _ = w.makeFirstResponder(try #require(all(w.contentView!, NSTextField.self).first { $0.isEditable }))
    return try #require(w.firstResponder as? NSTextView)
  }
}
