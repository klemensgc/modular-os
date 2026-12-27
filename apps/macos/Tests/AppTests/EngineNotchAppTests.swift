// Ludzie przy wcięciu prawdziwą drogą (WP-3.0 §2 „Klik w pytanie”, §3 „Send again”): `app.json` → `EngineLink` →
// `WidgetController` → akcje widoku → polecenie silnika. Polecenie to skrypt w tymczasowym domu, który zapisuje swoje
// argumenty; usługa agentów podmieniona; bez okien na ekranie i bez dźwięku.
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import MOCore
@testable import moduleONE

@MainActor
@Suite(.serialized) struct EngineNotchAppTests {
  nonisolated private static let sid = "S-SUPER-0001"

  private final class Rig {
    let home = "/private/tmp/mo-engine-\(UUID().uuidString)"
    let c = WidgetController()
    var clock = Date(timeIntervalSince1970: 1_800_000_000)
    var focused: [String] = []
    var focusReply: (Int?, String) = (200, #"{"result":"focused","app":"other"}"#)

    init() throws {
      try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
      try answer(#"{"ok":true}"#)
      let link = EngineLink(commands: EngineCommands(home: home), now: { [unowned self] in self.clock })
      link.observe { [weak c] in c?.peopleChanged() }
      c.engine = link
      c.hiddenAgents = WidgetHiddenAgentsStore(path: nil, nowMs: 0)
      c.commands = WidgetCommandClient { _, _, done in done(200, Data(#"{"ok":true}"#.utf8)) }
      c.focusClient = AgentFocusClient { [unowned self] _, body, done in
        self.focused.append(((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["id"] as? String ?? "")
        done(self.focusReply.0, Data(self.focusReply.1.utf8))
      }
      c.linkChanged(.up)
    }

    deinit { try? FileManager.default.removeItem(atPath: home) }

    func answer(_ json: String) throws {
      let tool = home + "/.local/bin/modularos"
      try "#!/bin/bash\n# silnik\necho \"$*\" >> \"${0%/*}/calls\"\necho '\(json)'\n".write(toFile: tool, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
    }

    var calls: [String] {
      ((try? String(contentsOfFile: home + "/.local/bin/calls", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func engine(open: Bool = false, waiting: Bool = true, back: Bool = true) {
      let at = clock.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
      let tom: [String: Any] = ["slug": "tom-reed", "name": "Tom Reed"]
      let o: [String: Any] = [
        "v": 1, "engine": "3.0.0", "at": at, "network": "ok",
        "superagent": ["open": open, "client": "claude", "session": EngineNotchAppTests.sid],
        "waiting": waiting ? [["id": "ask1", "kind": "question", "from": ["slug": "ann-lee", "name": "Ann Lee"],
                               "text": "Which contract version is current?", "state": "waiting"]] : [],
        "sent": [["id": "out1", "kind": "question", "to": tom, "text": "Did the staging deploy finish?",
                  "state": back ? "undelivered" : "approved", "canResend": back]],
        "back": back ? [["slug": "tom-reed", "name": "Tom Reed", "ids": ["out1"]]] : [],
      ]
      c.engine.received(try! JSONSerialization.data(withJSONObject: o))
    }

    func sent(_ list: [(id: String, state: String, name: String, device: String, more: [String: Any])]) {
      let at = clock.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
      let sent = list.map { i -> [String: Any] in
        ["id": i.id, "kind": i.more["hold"] as? String == "accept" ? "file" : "question", "text": "Did the staging deploy finish?", "state": i.state,
         "to": ["slug": i.name.lowercased().replacingOccurrences(of: " ", with: "-"), "name": i.name, "device": i.device]].merging(i.more) { $1 }
      }
      c.engine.received(try! JSONSerialization.data(withJSONObject: ["v": 1, "engine": "3.0.0", "at": at, "sent": sent] as [String: Any]))
    }

    func agents(_ sid: String) {
      var a = WidgetAgent(id: "p:9", name: "Superagent", group: "working", detailKind: "doing", detailText: "Working",
                          lastActive: 39_990_000, inPlugin: true)
      a.sessionId = sid
      var s = AgentsSnapshot(now: 40_000_000, agents: [a])
      s.mine = WidgetMine(visible: ["p:9"], others: [])
      c.received(s)
    }

    func wait(_ ok: () -> Bool) async -> Bool {
      for _ in 0..<200 where !ok() { try? await Task.sleep(for: .milliseconds(20)) }
      return ok()
    }

    var head: MultiplayerBandAsk? {
      guard case let .macs(w)? = c.viewState.right.last(where: { if case .macs = $0 { return true }; return false }),
            case let .person(p)? = w.cells.last else { return nil }
      return p
    }
  }

  @Test func bezSilnikaZadnegoSladuLudzi() throws {
    let r = try Rig()
    r.agents("S-X")
    let before = r.c.viewState
    r.engine()
    #expect(r.head?.questionId == "ask1" && r.head?.back == false)
    r.engine(waiting: false)
    #expect(r.head?.back == true)
    r.c.engine.received(nil)
    #expect(r.head == nil && r.c.viewState == before && r.c.engine.rows.isEmpty)
    // Pytanie samo niczego nie rozwija.
    r.engine()
    #expect(r.c.machine.presentation == .resting)
  }

  @Test func pytanieOtwieraRozmowePoleceniemSilnika() async throws {
    let r = try Rig()
    r.agents("S-INNA")
    r.engine(open: true)
    let a = r.c.makeActions()
    a.personRow(try #require(r.c.engine.rows.first))
    a.personRow(try #require(r.c.engine.rows.first))
    #expect(await r.wait { !r.c.engine.opening } && r.calls == ["app open ask1"], "dwuklik to jedna rozmowa: \(r.calls)")
    a.personAsk("ask1")
    #expect(await r.wait { r.calls.count == 2 } && r.focused.isEmpty)
  }

  @Test func pytanieIdzieDoDzialajacejRozmowyAGdySkokPadnieDoNowej() async throws {
    let r = try Rig()
    r.agents(Self.sid)
    r.engine(open: true)
    let a = r.c.makeActions()
    let rows = r.c.engine.rows
    a.personRow(rows[0])
    #expect(r.focused == ["p:9"] && r.calls.isEmpty)
    // Rzecz wysłana przeze mnie zawsze otwiera się osobno.
    a.personRow(rows[1])
    #expect(await r.wait { !r.c.engine.opening } && r.calls == ["app open out1"])
    r.focusReply = (404, "{}")
    a.personRow(rows[0])
    #expect(await r.wait { !r.c.engine.opening } && r.calls.last == "app open ask1")
    // Aplikacja Claude na wierzchu: bez drugiej rozmowy.
    r.focusReply = (200, #"{"result":"elsewhere","reason":"claude-app"}"#)
    a.personRow(rows[0])
    try await Task.sleep(for: .milliseconds(200))
    #expect(r.calls.count == 2 && r.focused.count == 3)
  }

  /// Wiersz w menu paska idzie tą samą drogą co głowa przy wcięciu: jedno pytanie nie ma dwóch rozmów.
  @Test func menuPaskaSkaczeDoDzialajacejRozmowy() async throws {
    let r = try Rig()
    r.agents(Self.sid)
    r.engine(open: true)
    r.c.openWaiting { _ in }
    #expect(r.focused == ["p:9"] && r.calls.isEmpty)
    r.engine(open: false)
    r.c.openWaiting { _ in }
    #expect(await r.wait { !r.c.engine.opening } && r.calls == ["app open ask1"] && r.focused.count == 1)
    r.engine(open: false, waiting: false)
    r.c.openWaiting { _ in }
    #expect(await r.wait { !r.c.engine.opening } && r.calls.last == "app open", "nic już nie czeka: sama rozmowa")
  }

  /// Wyłączony widżet nie ma migawki agentów: menu pyta usługę raz i skacze do rozmowy, która już jest.
  @Test func menuPaskaBezWidzetuSkaczeDoDzialajacejRozmowy() async throws {
    let r = try Rig()
    var a = WidgetAgent(id: "p:9", name: "Superagent", group: "working", detailKind: "doing", detailText: "Working",
                        lastActive: 39_990_000, inPlugin: true)
    a.sessionId = Self.sid
    var listed: [WidgetAgent]? = [a]
    var reads = 0
    r.c.readAgents = { done in reads += 1; done(listed) }
    r.engine(open: true)
    var said: [String?] = []
    r.c.openSuperagent(from: .menu) { said.append($0) }
    r.c.openWaiting { said.append($0) }
    #expect(r.focused == ["p:9", "p:9"] && r.calls.isEmpty && said == [nil, nil] && reads == 2)
    // Aplikacja Claude na wierzchu: zdanie idzie do pytającego, bo przy wcięciu nikt go nie zobaczy.
    r.focusReply = (200, #"{"result":"elsewhere","reason":"claude-app"}"#)
    r.c.openWaiting { said.append($0) }
    #expect(said.last == .some(AgentFocus.claudeAppText) && r.calls.isEmpty)
    // Nie ma karty tej sesji, usługa milczy albo skok padł: nowa rozmowa.
    listed = []
    r.c.openWaiting { said.append($0) }
    #expect(await r.wait { said.count == 4 } && r.calls == ["app open ask1"])
    listed = nil
    r.c.openSuperagent(from: .menu) { said.append($0) }
    #expect(await r.wait { said.count == 5 } && r.calls.last == "app open")
    listed = [a]
    r.c.focusClient = nil
    r.c.openSuperagent(from: .menu) { said.append($0) }
    #expect(await r.wait { said.count == 6 } && r.calls.count == 3)
    // Superagent zamknięty: usługi nie ma o co pytać.
    r.engine(open: false)
    r.c.openSuperagent(from: .menu) { said.append($0) }
    #expect(await r.wait { said.count == 7 } && reads == 6 && r.calls.count == 4)
  }

  /// Zdanie o błędzie wraca do menu także z „N questions are waiting”, a menu trzyma je do obejrzenia.
  @Test func zdanieOBledzieWMenuPaska() async throws {
    let r = try Rig()
    r.engine()
    try r.answer(#"{"ok":false,"error":"no-client"}"#)
    var said: [String?] = []
    r.c.openWaiting { said.append($0) }
    #expect(await r.wait { said.count == 1 } && said == [SuperagentSay.noClient])
    r.clock += 3600
    r.c.openWaiting { said.append($0) }
    #expect(said.last == .some(SuperagentSay.notReady))
    let m = StatusMenu.shared
    #expect(WidgetController.shared.geometry == nil, "w testach nie ma wcięcia")
    m.note(SuperagentSay.noClient)
    #expect(m.jumpNotice == SuperagentSay.noClient)
    m.note(nil)
    #expect(m.jumpNotice == nil, "udany klik zdejmuje stare zdanie")
    m.note(SuperagentSay.notReady)
    m.menuDidClose(NSMenu())
    #expect(m.jumpNotice == nil, "obejrzane znika")
  }

  /// „Ask your team from Claude”: klik zaczyna instalację silnika, krzyżyk zamyka wiersz na zawsze i niczego nie otwiera.
  @Test func podpowiedzPytanDoLudzi() throws {
    let r = try Rig()
    let flags = Flagi()
    flags.set(true, forKey: NotchSetup.askTeamKey)
    var installs = 0
    r.c.plus.installEngine = { installs += 1; return nil }
    r.c.setupFlags = flags
    let a = r.c.makeActions()
    a.setup(.askTeam)
    #expect(installs == 1 && NotchSetup.askTeamPending(flags), "klik nie zamyka: instalację można zacząć drugi raz")
    a.setupClose(.connect)
    #expect(NotchSetup.askTeamPending(flags), "krzyżyk ma tylko ta propozycja")
    a.setupClose(.askTeam)
    #expect(installs == 1 && !NotchSetup.askTeamPending(flags))
  }

  private final class Flagi: FlagStorage {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values[key] = nil }
  }

  /// Wspólny komputer rysuje się bez sowy: znak nie zależy od barwy głowy i jest jednobarwny.
  @Test func komputerBezSowy() throws {
    func image(_ metal: String, _ computer: Bool) throws -> NSBitmapImageRep {
      let host = NSHostingView(rootView: PersonAskMark(metal: metal, count: 0, computer: computer).padding(6).background(Color.black).environment(\.colorScheme, .dark))
      host.frame = NSRect(origin: .zero, size: host.fittingSize)
      host.layoutSubtreeIfNeeded()
      let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: rep)
      if let dir = ProcessInfo.processInfo.environment["MO_ENGINE_ZRZUTY"], !dir.isEmpty {
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/znak-\(metal)-\(computer).png"))
      }
      return rep
    }
    let a = try image("copper", true), b = try image("moss", true), owl = try image("copper", false)
    #expect(a.size == owl.size && a.tiffRepresentation == b.tiffRepresentation && a.tiffRepresentation != owl.tiffRepresentation)
    let lit = (0..<a.pixelsWide).flatMap { x in (0..<a.pixelsHigh).compactMap { a.colorAt(x: x, y: $0)?.usingColorSpace(.deviceRGB) } }.filter { $0.brightnessComponent > 0.5 }
    #expect(lit.count > 20 && lit.allSatisfy { $0.saturationComponent < 0.15 })
  }

  /// Sam plik nie jest dla czytnika ekranu pytaniem.
  @Test func glowaMowiCoCzeka() {
    func ask(_ n: Int, _ files: Int) -> String { MultiplayerBandAsk(peerId: "a", metal: "steel", count: n, files: files, questionId: "q").spoken }
    #expect([ask(1, 0), ask(1, 1), ask(2, 0), ask(2, 2), ask(3, 1)] == [
      "A question from a person", "A file from a person", "2 questions from people", "2 files from people", "3 things from people"])
  }

  /// Klik w „closed your question” otwiera ją w superagencie i, jak odpowiedź, chowa wiersz.
  @Test func otwarteZamknieteZnika() async throws {
    let r = try Rig()
    r.sent([("a1", "closed", "Ann Lee", "mini", ["told": false])])
    #expect(r.c.engine.rows.map(\.title) == ["Ann closed your question"])
    r.c.engine.open("a1", from: .card) { _ in }
    #expect(await r.wait { r.c.engine.rows.isEmpty })
    #expect(r.calls == ["app open a1"])
  }

  @Test func krzyzykIPrzelacznikZostajaPoRestarcie() throws {
    let r = try Rig()
    r.sent([("a1", "answered", "Tom Reed", "mini", [:]), ("a2", "approved", "Ann Lee", "nova", [:])])
    let a = r.c.makeActions()
    a.hidePerson(try #require(r.c.engine.rows.first))
    #expect(r.c.engine.rows.map(\.id) == ["a2"])
    // Schowane niedoręczenie milczy tylko do ponownej wysyłki.
    let lost = { (stage: String) in r.sent([("a3", stage, "Tom Reed", "mini", [:])]) }
    lost("undelivered")
    a.hidePerson(try #require(r.c.engine.rows.first))
    #expect(r.c.engine.rows.isEmpty)
    lost("approved"); lost("undelivered")
    #expect(r.c.engine.rows.map(\.id) == ["a3"])
    let flags = MemoryFlagStorage(), one = EngineLink(flags: flags)
    one.hide(["a1:answered"]); one.showsOwn = false
    let two = EngineLink(flags: flags)
    #expect(!two.showsOwn && flags.object(forKey: EngineLink.hiddenKey) as? [String] == ["a1:answered"])
    two.hide((0..<400).map { "x\($0):sent" })
    #expect((flags.object(forKey: EngineLink.hiddenKey) as? [String])?.count == EngineLink.hiddenMax)
  }

  @Test func sendAgainRazIZnikaPoPrzestawieniu() async throws {
    let r = try Rig()
    r.agents("S-X")
    r.engine(waiting: false)
    let a = r.c.makeActions()
    let row = try #require(r.c.engine.rows.first)
    #expect(row.title == "Tom is back" && row.resend == ["out1"])
    a.sendAgain(row)
    #expect(r.c.engine.rows[0].text == EngineRows.sending && r.c.engine.rows[0].resend.isEmpty, "od razu bez przycisku")
    #expect(await r.wait { r.calls == ["app resend out1"] })
    r.engine(waiting: false, back: false)
    #expect(r.c.engine.rows.map(\.title) == ["To Tom"] && r.head == nil)
    // Odmowa oddaje przycisk i mówi dlaczego.
    r.clock += 60
    r.engine(waiting: false)
    try r.answer(#"{"ok":false,"error":"not-resendable"}"#)
    var said: String??
    r.c.engine.resend(["out1"]) { said = $0 }
    #expect(await r.wait { said != nil })
    #expect(said == .some(EngineLink.changed) && r.c.engine.rows[0].resend == ["out1"])
  }

  @Test func staryPlikNieWolaPolecen() async throws {
    let r = try Rig()
    r.engine()
    r.clock += 3600
    var said: [String?] = []
    r.c.engine.open("ask1", from: .card) { said.append($0) }
    r.c.engine.resend(["out1"]) { said.append($0) }
    #expect(said == [SuperagentSay.notReady, SuperagentSay.notReady] && r.calls.isEmpty)
  }

  /// Wiersz narysowany w wąskiej karcie: długi tekst ustępuje, „Send again” zostaje. Kadr do obejrzenia tylko
  /// z MO_ENGINE_ZRZUTY=<katalog>.
  @Test func wierszNarysowany() throws {
    let r = try Rig()
    r.agents("S-X")
    r.engine()
    var rows = r.c.engine.rows
    rows[1].text = String(repeating: "Did the staging deploy finish? ", count: 6)
    rows.append(EngineRow(id: "x", title: "To Ann", text: "on its way · Which port does staging use?", hue: .dim, item: "x"))
    try draw(rows, more: 2, to: "ludzie", marks: true)
    // Przyczyny niedoręczenia i imiennicy.
    r.sent([("a", "approved", "Tom Reed", "Tom's mini", ["hold": "silent"]), ("b", "undelivered", "Tom Novak", "nova", ["hold": "offline"]),
            ("c", "undelivered", "Tom Reed", "MacBook-Pro-of-the-second-floor-2", ["hold": "accept"])])
    try draw(r.c.engine.rows, to: "ludzie-przyczyny")
    r.sent([("a", "approved", "Ann Lee", "mini", ["hold": "offline"]), ("b", "approved", "Sam Wood", "sam", ["hold": "self"]),
            ("c", "withdrawn", "Tom Reed", "nova", ["note": "Not sent: Tom Reed left your network (nova)."])])
    try draw(r.c.engine.rows, to: "ludzie-wycofane")
    r.sent([("a", "answered", "Tom Reed", "nova", [:]), ("b", "closed", "Ann Lee", "mini", ["told": false]), ("c", "opened", "Sam Wood", "sam", [:])])
    #expect(r.c.engine.rows.map(\.title) == ["Tom answered", "Ann closed your question", "To Sam"])
    try draw(r.c.engine.rows, to: "ludzie-zamkniete")
    try draw([EngineRow(id: "c", title: "studio-box wants to write to you", text: "Shared computer. Anyone who uses it could.", hue: .amber, item: "c")], to: "ludzie-komputer")
    // Najdłuższe nazwy: wiersz zostaje w karcie, a „Send again” na miejscu.
    let long = String(repeating: "Maximiliana ", count: 6)
    try draw([EngineRow(id: "l", title: "\(long)(studio) is back", text: "Ready?", hue: .green, item: "l", resend: ["l"])], to: "ludzie-dlugie")
  }

  /// Krzyżyk pod kursorem; pytanie do człowieka go nie ma.
  @Test func krzyzykNarysowany() throws {
    let r = try Rig()
    r.agents("S-X")
    r.engine()
    var rows = r.c.engine.rows
    rows.append(EngineRow(id: "x", title: "Tom answered", text: "Yes, it finished at noon.", hue: .green, item: "x", keys: ["x:answered"]))
    let v = VStack(spacing: 0) { ForEach(rows) { EngineRowView(row: $0, actions: WidgetActions(), hovered: true) } }
      .frame(width: 440).background(Color.black)
    let host = NSHostingView(rootView: v)
    host.frame = NSRect(x: 0, y: 0, width: 440, height: CGFloat(rows.count) * WidgetLineLayout.line)
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let dir = ProcessInfo.processInfo.environment["MO_ENGINE_ZRZUTY"], !dir.isEmpty else { return }
    try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir + "/krzyzyk.png"))
  }

  private func draw(_ rows: [EngineRow], more: Int = 0, to file: String, marks: Bool = false) throws {
    var b = WidgetLinesBody(mode: .lines)
    b.people = rows
    b.peopleMore = more
    b.setup = marks ? .askTeam : nil
    b.lines = [WidgetLine(id: "p:9", kind: .agent, agentId: "p:9", name: "Kiln", hue: .cu, sentence: "Writing tests")]
    b.lines[0].listRow = true
    b.linesHeight = WidgetLineLayout.listRow
    b.height = CGFloat(rows.count + (marks ? 1 : 0)) * WidgetLineLayout.line + b.linesHeight + WidgetLineLayout.listPadBottom
    let head = PersonAskMark(metal: EngineRows.metal("ann-lee")).padding(8)
    let green = PersonAskMark(metal: EngineRows.metal("tom-reed"), green: true).padding(8)
    let v = VStack(alignment: .trailing, spacing: 0) {
      if marks { HStack(spacing: 8) { head; green } }
      WidgetLinesView(body_: b, animate: false, actions: WidgetActions())
    }
    let host = NSHostingView(rootView: v.frame(width: 400).background(Color.black).environment(\.colorScheme, .dark))
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    #expect(host.fittingSize.width == 400)
    host.layoutSubtreeIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let dir = ProcessInfo.processInfo.environment["MO_ENGINE_ZRZUTY"], !dir.isEmpty else { return }
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir + "/\(file).png"))
  }
}
