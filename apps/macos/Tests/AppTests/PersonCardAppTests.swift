// Karta pytania od osoby prawdziwą drogą (WP-KARTA-PYTANIA): `app.json` → `EngineLink` → `WidgetController` → klik →
// polecenie silnika na niby i wysyłka do sesji na niby. Bez okien na ekranie, dźwięku i sieci. Kadry PNG tylko z
// MO_KARTA_RENDERY=<katalog>. Wszystkie nazwy zmyślone.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite(.serialized) struct PersonCardAppTests {
  private final class Engine: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = [], _reply: [String: String] = [:]
    var calls: [String] { lock.withLock { _calls.filter { !$0.hasPrefix("app|thread") } } }
    func reply(_ cmd: String, _ json: String) { lock.withLock { _reply[cmd] = json } }
    func run(_ args: [String]) -> Data {
      lock.withLock {
        _calls.append(args.joined(separator: "|"))
        guard args[1] == "thread" else { return Data((_reply[args[1]] ?? #"{"ok":true}"#).utf8) }
        let q = { (id: String, text: String) -> [String: Any] in
          ["id": id, "kind": "question", "mine": false, "text": text, "state": "waiting", "at": "2027-01-15T08:00:00.000Z"]
        }
        let o: [String: Any] = ["ok": true, "person": ["slug": args[2], "name": "Ann Lee", "device": "Mac", "online": true] as [String: Any],
                                "items": [q("q0", "An older one?"), q("q1", "Which version?")]]
        return try! JSONSerialization.data(withJSONObject: o)
      }
    }
  }

  private final class Service: DaemonPoster, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [String] = [], _reply = #"{"ok":true,"outcome":"sent"}"#
    var sent: [String] { lock.withLock { _sent } }
    var reply: String { get { lock.withLock { _reply } } set { lock.withLock { _reply = newValue } } }
    /// Odpowiedź czeka, aż test ją puści.
    private var _holds = false, _held: [@Sendable (LocalHTTPResult) -> Void] = []
    func hold() { lock.withLock { _holds = true } }
    func release(_ r: LocalHTTPResult) { lock.withLock { let h = _held; _held = []; return h }.forEach { $0(r) } }
    func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
      let held = lock.withLock { () -> Bool in
        _sent.append(path + " " + String(decoding: body, as: UTF8.self))
        if _holds { _held.append(completion) }
        return _holds
      }
      if held { return }
      completion(.response(status: 200, body: Data(reply.utf8)))
    }
  }

  @MainActor private final class Rig {
    let home = "/private/tmp/mo-card-\(UUID().uuidString)"
    let engine = Engine(), service = Service(), c = WidgetController(), panel = NotchPanel()
    let geometry: NotchGeometry
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var asking = false, target = true
    /// Ostatnie zdanie dla człowieka.
    var said: String?

    init() throws {
      let screen = NotchScreenInfo(displayID: 1, isBuiltin: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                   auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                   auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 37)
      geometry = try #require(NotchGeometry(screen: screen))
      try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
      FileManager.default.createFile(atPath: home + "/.local/bin/modularos", contents: Data("#!/bin/bash\n".utf8), attributes: [.posixPermissions: 0o755])
      let link = EngineLink(commands: EngineCommands(home: home, runner: { [engine] _, a, _ in engine.run(a) }), now: { [unowned self] in self.clock })
      link.observe { [weak c] in c?.peopleChanged() }
      c.engine = link
      c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
      c.personCards.now = { [unowned self] in self.clock }
      c.personCards.poster = { [service] in service }
      let say = c.personCards.onSay
      c.personCards.onSay = { [unowned self] in self.said = $0; say($0, $1) }
      c.useGeometryForTests(geometry, panel: panel)
      c.linkChanged(.up)
    }

    deinit { try? FileManager.default.removeItem(atPath: home) }

    func iso(_ ago: TimeInterval = 0) -> String { clock.addingTimeInterval(-ago).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }

    func card(_ kind: String, id: String = "q1", sum: String = "aa11", _ more: [String: Any] = [:]) -> [String: Any] {
      ["id": id, "kind": kind, "sum": sum, "from": ["slug": "ann-lee", "name": "Ann Lee", "device": "Mac"], "at": iso(240),
       "question": "Which version of the app do we ship on Monday?", "text": "We ship 3.5.0 on Monday.", "state": "ready"].merging(more) { $1 }
    }

    func state(_ cards: [[String: Any]]?, showing: Bool = true) {
      let ann: [String: Any] = ["slug": "ann-lee", "name": "Ann Lee", "device": "Mac"]
      var o: [String: Any] = [
        "v": 1, "engine": "3.6.0", "at": iso(), "network": "ok", "superagent": ["open": false],
        "waiting": [["id": "q1", "kind": "question", "from": ann, "text": "Which version?", "state": "waiting"]], "sent": [Any](), "back": [Any](),
        "recent": [ann.merging(["at": iso(60), "online": true, "unread": false]) { $1 }],
      ]
      if let cards { o["cards"] = showing; if showing { o["proposals"] = cards } }
      c.engine.received(try! JSONSerialization.data(withJSONObject: o))
    }

    func agents() {
      func one(_ id: String, _ name: String, _ group: String, _ sid: String, _ project: String) -> WidgetAgent {
        var a = WidgetAgent(id: id, name: name, group: group, detailKind: "doing", detailText: "Working", lastActive: 39_990_000, inPlugin: true)
        a.sessionId = sid
        a.project = WidgetProjectRef(id: project, label: project)
        return a
      }
      var list = target ? [one("p:1", "Nightly build", "working", "S1", "billing-app")] : []
      list.append(one("p:2", "Pricing page", "working", "S2", "website"))
      if asking {
        var a = one("p:3", "Release notes", "needs", "S3", "docs")
        a.question = WidgetAgentQuestion(text: "Which tone?", options: [WidgetQuestionOption(label: "Short"), WidgetQuestionOption(label: "Friendly")], requestId: "r1")
        a.detailKind = "question"
        list.append(a)
      }
      var s = AgentsSnapshot(now: 40_000_000, agents: list)
      s.mine = WidgetMine(visible: list.map(\.id), others: [])
      c.received(s)
    }

    func wait(_ ok: () -> Bool) async -> Bool {
      for _ in 0..<300 where !ok() { try? await Task.sleep(for: .milliseconds(10)) }
      return ok()
    }
    /// Przerwa, w której karta nie przyjmuje kliknięć.
    func arm() async { try? await Task.sleep(for: .milliseconds(WidgetLineTiming.autoOpenArmMs + 60)) }

    var lines: WidgetLinesBody? { c.viewState.body?.lines }
    var face: PersonCardFace? { if case let .person(f)? = lines?.open?.content { return f }; return nil }
    func tap(_ a: PersonCardAction) { if let f = face { c.makeActions().personCard(f, a) } }
  }

  @Test func starszySilnikNiePytaINieMaKart() throws {
    let r = try Rig()
    r.agents()
    r.state(nil)
    #expect(r.c.viewState.presentation == .resting && r.engine.calls.isEmpty)
    r.c.makeActions().toggleKeepOpen()
    #expect(r.lines?.people.count == 1 && r.face == nil)
  }

  @Test func mowiSilnikowiZePokazujeKarty() async throws {
    let r = try Rig()
    r.agents()
    r.state([], showing: false)
    r.state([], showing: false)
    let say = "app|cards|\(ProcessInfo.processInfo.processIdentifier)"
    #expect(await r.wait { r.engine.calls == [say] })
    r.clock += 31
    r.state([], showing: false)
    #expect(await r.wait { r.engine.calls == [say, say] })
    r.clock += 31
    r.state([])
    try await Task.sleep(for: .milliseconds(50))
    #expect(r.engine.calls.count == 2)
    r.c.engine.noCards()
    #expect(await r.wait { r.engine.calls == [say, say, "app|cards|0"] }, "wcięcie wyłączone")
  }

  @Test func rozkladaSieSamaIKlikaRaz() async throws {
    let r = try Rig()
    r.agents()
    r.state([r.card("answer")])
    #expect(r.c.viewState.presentation == .expanded && r.lines?.mode == .open("person:q1") && r.face?.headline == "Ann Lee asks")
    r.tap(.allow)
    #expect(r.engine.calls.isEmpty, "przed przerwą klik nic nie robi")
    await r.arm()
    r.tap(.allow)
    r.tap(.allow)
    #expect(await r.wait { r.face == nil })
    #expect(r.engine.calls == ["app|allow|q1|aa11"])
    #expect(!r.panel.isVisible)
  }

  @Test func poCzasieTaSamaKartaStoiNaGorzeListy() async throws {
    let r = try Rig()
    r.asking = true
    r.agents()
    r.state([r.card("answer")])
    let a = r.c.makeActions()
    a.toggleKeepOpen()
    a.back()
    #expect(r.lines?.mode == .lines && r.lines?.personOnTop == true && r.face?.id == "q1" && r.lines?.people.isEmpty == true)
    #expect(r.lines?.inlineCardId == nil && r.lines?.lines.count == 3, "agent zwykłym wierszem")
    #expect((r.lines?.height ?? 999) <= WidgetLineLayout.bodyMax(band: r.geometry.bandHeight, ceiling: WidgetLineLayout.listCeiling))
    // Karta schodzi, wraca karta agenta.
    r.state([])
    #expect(r.face == nil && r.lines?.inlineCardId == "p:3")
  }

  @Test func nowaTrescUzbrajaSieOdNowa() async throws {
    let r = try Rig()
    r.agents()
    r.state([r.card("answer")])
    // Bez kursora skorupa zwinęłaby się po kliknięciu.
    r.c.makeActions().toggleKeepOpen()
    await r.arm()
    r.engine.reply("allow", #"{"ok":false,"error":"changed"}"#)
    r.tap(.allow)
    #expect(await r.wait { r.engine.calls.count == 1 })
    #expect(r.face?.busy == true)
    r.state([r.card("answer", sum: "bb22", ["text": "We ship 3.6.0."])])
    #expect(r.face?.body == "We ship 3.6.0." && r.face?.busy == false)
    r.tap(.allow)
    try await Task.sleep(for: .milliseconds(50))
    #expect(r.engine.calls.count == 1)
    await r.arm()
    r.engine.reply("allow", #"{"ok":false,"error":"not-sent","note":"Ann is not connected."}"#)
    r.tap(.allow)
    #expect(await r.wait { r.face?.line == "Ann is not connected." })
    #expect(r.face?.busy == false && r.face?.buttons.first?.title == "Allow")
    r.engine.reply("allow", #"{"ok":false,"error":"unknown-id"}"#)
    r.tap(.allow)
    #expect(await r.wait { r.face == nil } && r.c.viewState.body?.lines?.looseNote == nil)
  }

  @Test func editOtwieraRozmoweZTymPytaniem() async throws {
    let r = try Rig()
    r.agents()
    r.state([r.card("answer")])
    await r.arm()
    r.tap(.edit)
    #expect(r.c.plus.state.person?.slug == "ann-lee" && r.c.store.thread != nil)
    #expect(await r.wait { (r.c.store.thread?.bubbles.count ?? 0) == 2 })
    #expect(r.c.engine.person("ann-lee")?.open.first == "q1", "starsze q0 nie wchodzi przed pytanie z karty")
    #expect(r.engine.calls.isEmpty)
  }

  @Test func przekazanieWchodziDoSesjiRaz() async throws {
    let r = try Rig()
    r.agents()
    let more: [String: Any] = ["to": "S1", "text": "Check the log.", "tail": "Send it back."]
    r.state([r.card("pass", more)])
    #expect(r.face?.target == "For “Nightly build” · billing-app" && r.service.sent.isEmpty)
    r.service.reply = #"{"ok":true,"outcome":"refused","reason":"not-idle"}"#
    await r.arm()
    r.tap(.allow)
    #expect(await r.wait { r.face?.line == "Goes in as soon as “Nightly build” is free." })
    #expect(r.face?.buttons.map(\.title) == ["Stop"] && r.service.sent.count == 1)
    r.state([r.card("pass", more.merging(["state": "allowed"]) { $1 })])
    r.agents()
    #expect(r.service.sent.count == 1, "nie częściej niż co 5 s")
    r.clock += 5
    r.service.reply = #"{"ok":true,"outcome":"sent"}"#
    r.agents()
    #expect(await r.wait { r.engine.calls.last == "app|passed|q1|aa11|claude" })
    #expect(await r.wait { r.face == nil })
    r.clock += 5
    r.agents()
    try await Task.sleep(for: .milliseconds(50))
    #expect(r.service.sent.count == 2 && r.engine.calls == ["app|allow|q1|aa11", "app|passed|q1|aa11|claude"])
    #expect(r.service.sent[1] == #"/api/terminal/send {"id":"S1","mode":"commander","text":"Check the log.\n\nSend it back."}"#)
  }

  /// Druga próba jest już w drodze, gdy człowiek klika „Stop”.
  @Test func stopZaPoznoMowiPrawde() async throws {
    let r = try Rig()
    r.agents()
    let more: [String: Any] = ["to": "S1", "text": "Check the log.", "state": "allowed"]
    r.service.reply = #"{"ok":true,"outcome":"refused","reason":"not-idle"}"#
    r.state([r.card("pass", more)])
    #expect(r.service.sent.count == 1)
    try await Task.sleep(for: .milliseconds(50))
    r.service.hold()
    r.clock += 5
    r.agents()
    #expect(r.service.sent.count == 2)
    let c = r.c.makeActions()
    c.toggleKeepOpen()
    c.back()
    #expect(r.face?.buttons.map(\.title) == ["Stop"])
    await r.arm()
    r.tap(.later)
    #expect(await r.wait { r.engine.calls == ["app|later|q1|aa11"] && r.face == nil })
    r.state([])
    r.service.release(.failed(timeout: false))
    #expect(await r.wait { r.engine.calls.last == "app|passed|q1|aa11|claude" })
    #expect(await r.wait { r.said == "Look into “Nightly build”. It may be there already." }, "\(r.said ?? "")")
    r.clock += 30
    r.agents()
    #expect(r.service.sent.count == 2)
  }

  @Test func zamknietaSesjaZdejmujeKarte() async throws {
    let r = try Rig()
    r.target = false
    r.agents()
    r.state([r.card("pass", ["to": "S1", "state": "allowed"])])
    #expect(r.c.viewState.presentation == .resting, "polecenie po zgodzie nie wyskakuje")
    r.clock += 11
    r.agents()
    #expect(await r.wait { r.engine.calls == ["app|passed|q1|aa11|gone"] })
    #expect(r.service.sent.isEmpty)
    #expect(r.lines?.auto?.sentence == "That conversation is closed.")
  }

  /// Karta agenta, która już stoi, nie jest podmieniana; po niej na jej miejsce wchodzi karta osoby.
  @Test func stojacaKartaAgentaMaPierwszenstwo() async throws {
    let r = try Rig()
    r.asking = true
    r.agents()
    r.state([])
    r.c.makeActions().toggleKeepOpen()
    r.c.makeActions().back()
    #expect(r.lines?.inlineCardId == "p:3")
    r.state([r.card("answer")])
    #expect(r.lines?.inlineCardId == "p:3" && r.face == nil)
    r.asking = false
    r.agents()
    #expect(r.face?.id == "q1" && r.lines?.personOnTop == true)
  }

  /// Polecenie po „Allow” czeka na wolną sesję, agent na człowieka: przy rozwinięciu pierwszy jest agent.
  @Test func zatwierdzonePolecenieNieZaslaniaAgenta() async throws {
    let waits: [String: Any] = ["to": "S1", "text": "Check the log.", "state": "allowed"]
    for asking in [true, false] {
      let r = try Rig()
      r.asking = asking
      r.agents()
      r.service.reply = #"{"ok":true,"outcome":"refused","reason":"not-idle"}"#
      r.state([r.card("pass", waits)])
      r.c.makeActions().toggleKeepOpen()
      r.c.makeActions().back()
      #expect(r.lines?.inlineCardId == (asking ? "p:3" : nil) && r.face?.id == (asking ? nil : "q1"))
      guard asking else { continue }
      r.asking = false
      r.agents()
      #expect(r.face?.id == "q1" && r.lines?.personOnTop == true, "po odpowiedzi agentowi wraca")
    }
    // Karta, która sama czeka na klik, stoi nad agentem jak dotąd, choć polecenie jest starsze.
    let r = try Rig()
    r.asking = true
    r.agents()
    r.state([r.card("pass", waits), r.card("answer", id: "q2")])
    r.c.makeActions().toggleKeepOpen()
    r.c.makeActions().back()
    #expect(r.face?.id == "q2")
  }

  @Test func pelnyWidokMowiJednymZdaniem() async throws {
    struct Mute: DaemonPoster {
      func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {}
    }
    let r = try Rig()
    r.agents()
    r.state([])
    r.c.makeFullPage = { FullViewPage(daemon: Mute()) }
    r.c.reduceMotion = { true }
    let a = r.c.makeActions()
    a.toggleKeepOpen()
    a.window()
    r.state([r.card("answer")])
    #expect(r.c.machine.full && r.face == nil && r.c.store.fullNote == FullViewNote(text: "Ann Lee asks", asks: true))
    a.showAsk()
    #expect(!r.c.machine.full && r.face?.id == "q1")
  }

  /// Karta pod „+” i w pełnym widoku nie stoi; tam mówi o niej jedno zdanie.
  @Test func podPolemPlusKartyNieMa() async throws {
    let r = try Rig()
    r.agents()
    r.state([r.card("admit", ["text": ""])])
    #expect(r.face?.headline == "Ann Lee asks you for the first time")
    #expect(r.c.personCards.headline == "Ann Lee asks you for the first time")
    r.c.makeActions().talk("ann-lee")
    #expect(r.face == nil && r.c.store.thread != nil)
  }

  @Test func pomiarTymSamymUkladem() {
    for n in [1, 2, 3, 8, 40] {
      let s = (1...n).map { "Line \($0)" }.joined(separator: "\n")
      #expect(PersonCards.lines(s, 13, .regular, 300) == n && PersonCards.lines(s, 15, .medium, 300) == n)
    }
    #expect(PersonCards.lines(nil, 13, .regular, 300) == 0)
  }

  /// Otwarta rozmowa z tą osobą ma szkic w polu, więc karta z odpowiedzią czeka na jej zamknięcie.
  @Test func rozmowaZOsobaWstrzymujeJejOdpowiedz() throws {
    let r = try Rig()
    r.agents()
    r.state([])
    let a = r.c.makeActions()
    a.toggleKeepOpen()
    a.talk("ann-lee")
    r.state([r.card("answer"), r.card("stuck", id: "q2", ["text": ""])])
    #expect(r.c.personCards.all.map(\.id) == ["q2"] && r.face == nil)
    a.talk("ann-lee")
    #expect(!r.c.plus.state.open && r.face?.id == "q1")
  }

  // MARK: kadry

  private func image(_ r: Rig) throws -> NSBitmapImageRep {
    let g = r.geometry, st = r.c.viewState
    let (lw, rw) = (g.wingWidth(st.leftWing), g.wingWidth(st.rightWing))
    let shell = g.expandedShell(bodyHeight: st.bodyHeight, left: lw, right: rw), panel = g.panelFrame(forShell: shell)
    let anchors = g.wingAnchors(left: lw, right: rw)
    let canvas = WidgetCanvas(shellWidth: shell.width, shellHeight: shell.height, bandHeight: g.bandHeight, radius: 14, ear: 9,
                              leftWing: lw, rightWing: rw, bandPadding: g.metrics.bandPadding, shellX: shell.minX - panel.minX,
                              leftWingX: anchors.left.minX - panel.minX, rightWingX: anchors.right.minX - panel.minX)
    let v = ZStack(alignment: .top) {
      Color(white: 0.16)
      WidgetView(state: st, canvas: canvas, animate: false).frame(width: panel.width, height: canvas.shellHeight)
    }
    .frame(width: 600, height: canvas.shellHeight + 24)
    .environment(\.colorScheme, .dark)
    // `ImageRenderer` nie rysuje przewijanych bloków ani podpowiedzi wierszy listy: taki kadr bierze się z widoku AppKit poza ekranem.
    if let f = r.face, let o = r.lines?.open, r.lines?.personOnTop == false, (o.command?.lines.count ?? 0) <= o.card.commandLines, o.card.questionLines <= 3,
       f.lines.files <= R2CardLayout.personFilesMax {
      let i = ImageRenderer(content: v)
      i.scale = 2
      return NSBitmapImageRep(cgImage: try #require(i.cgImage))
    }
    // `cacheDisplay` dokłada cienkie kreski po bokach przycisków z obrysem; na ekranie ich nie ma.
    let host = NSHostingView(rootView: v)
    host.frame = CGRect(x: 0, y: 0, width: 600, height: canvas.shellHeight + 24)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 0))
    rep.size = host.bounds.size
    host.cacheDisplay(in: host.bounds, to: rep)
    return rep
  }

  @Test func kadry() async throws {
    let dir = ProcessInfo.processInfo.environment["MO_KARTA_RENDERY"] ?? ""
    if !dir.isEmpty { try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
    let long = "Yes, Monday. Three things changed since you last looked.\n\n1. The export runs in the background, so the page no longer waits for it.\n2. Old invoices keep their numbers; only new ones use the new format.\n3. The report email goes out at 8:00 instead of midnight.\n\nIf you want to try it before Monday, the test site already has all of it. Sign in with your usual account and open Reports. Tell me if the totals differ from yours, because I compared only the last two months.\n\nOne open point: the price list for next year is not in yet."
    let ask = String(repeating: "Here is the whole story from the start, with every detail I could remember about it. ", count: 95)
    let pass: [String: Any] = ["to": "S1", "text": "Find out why the nightly export of 12 May has no totals and say what to fix.", "tail": "Send it back.", "question": "Why does last night's export have no totals?"]
    func of(_ name: String, _ device: String = "Mac") -> [String: Any] { ["from": ["slug": "tom", "name": name, "device": device] as [String: Any]] }
    let r0 = try Rig()
    let scenes: [(String, [String: Any], Bool)] = [
      ("1-odpowiedz", r0.card("answer"), false),
      ("2-przekazanie", r0.card("pass", pass), false),
      ("3-pierwszy-raz", r0.card("admit", ["text": ""]), false),
      ("4-bez-odpowiedzi", r0.card("stuck", ["text": ""]), false),
      ("4b-bez-odpowiedzi-powod", r0.card("stuck", ["text": "", "why": "The conversation it was meant for is closed."]), false),
      ("5-dluga-odpowiedz", r0.card("answer", ["text": long]), false),
      ("6-odpowiedz-z-plikami", r0.card("answer", ["files": ["release-plan.pdf", "costs-2027.xlsx"], "text": "Here is the plan with the costs."]), false),
      ("6b-wiele-plikow", r0.card("answer", ["files": (1...9).map { "monthly-report-with-a-long-name-\($0).pdf" }, "text": long]), false),
      ("7-pytanie-8000", r0.card("answer", ["question": ask]), false),
      ("8-dlugie-nazwisko", r0.card("answer", of("Maximiliana Konstantinopoulou-Featherstonehaugh de Montmorency")), false),
      ("8b-dlugie-nazwisko-plik", r0.card("pass", pass.merging(of("Maximiliana Konstantinopoulou-Featherstonehaugh")) { $1 }.merging(["question": "", "file": "a-very-long-plan-name-for-the-next-quarter-final-2.pdf"]) { $1 }), false),
      ("9-przekazanie-czeka", r0.card("pass", pass.merging(["state": "allowed"]) { $1 }), true),
      ("10-przekazany-plik", r0.card("pass", pass.merging(of("Tom")) { $1 }.merging(["question": "", "file": "plan.pdf", "text": "Compare this plan with ours and list the differences."]) { $1 }), false),
    ]
    for (name, card, waits) in scenes {
      // Obok biegną testy fokusu, które czekają na klatkę: wątek główny wraca do nich po każdej scenie.
      try await Task.sleep(for: .milliseconds(20))
      let r = try Rig()
      // Czekające polecenie ustępuje agentowi, który pyta.
      r.asking = !waits
      r.agents()
      r.service.reply = #"{"ok":true,"outcome":"refused","reason":"not-idle"}"#
      r.state([card])
      if waits { #expect(await r.wait { r.c.personCards.all.first.map { _ in r.service.sent.count == 1 } ?? false }); try await Task.sleep(for: .milliseconds(50)) }
      for list in [false, true] {
        if list { r.c.makeActions().toggleKeepOpen(); r.c.makeActions().back() } else if waits { continue }
        let f = try #require(r.face, "\(name)")
        #expect(r.lines?.personOnTop == list)
        #expect(r.c.viewState.bodyHeight <= WidgetLineLayout.bodyMax(band: r.geometry.bandHeight, ceiling: WidgetLineLayout.listCeiling), "\(name)")
        #expect(!f.buttons.isEmpty)
        guard !dir.isEmpty else { continue }
        let png = try #require(try image(r).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: "\(dir)/\(name)\(list ? "-lista" : "").png"))
        guard name.hasPrefix("7-"), !list else { continue }
        r.c.makeActions().showMore(f.rowId)
        #expect(r.lines?.open?.card.questionMore == false && r.lines?.open?.card.questionLines ?? 0 > 3)
        try #require(try image(r).representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(dir)/7b-pytanie-8000-rozwiniete.png"))
      }
    }
  }
}
