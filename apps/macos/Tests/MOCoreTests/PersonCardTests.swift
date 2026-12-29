// Karta pytania od osoby (WP-KARTA-PYTANIA), część bez widoków: odczyt `proposals`, polecenia, teksty i wymiary karty,
// która karta stoi na liście, i droga polecenia do sesji.
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

private func proposal(_ more: [String: Any] = [:]) -> [String: Any] {
  ["id": "q1", "kind": "answer", "sum": "aa11", "from": ["slug": "ann-lee", "name": "Ann Lee", "device": "Ann's MacBook"],
   "at": "2026-12-22T21:01:00.000Z", "question": "Which version?\r\nAnd since when?", "text": "3.5.\n\nSince Monday.", "state": "ready"].merging(more) { $1 }
}

private func state(_ patch: [String: Any]) throws -> EngineState {
  var o = try #require(try JSONSerialization.jsonObject(with: Data(engineExample.utf8)) as? [String: Any])
  o.merge(patch) { $1 }
  guard case let .state(s)? = EngineState.decode(try JSONSerialization.data(withJSONObject: o)) else { throw CocoaError(.coderInvalidValue) }
  return s
}

private func one(_ more: [String: Any] = [:]) throws -> EngineState.Proposal {
  try #require(try state(["cards": true, "proposals": [proposal(more)]]).proposals?.first)
}

private let now = ISO8601DateFormatter().date(from: "2026-12-22T21:05:10Z")!
private let pass: [String: Any] = ["kind": "pass", "to": "S1", "tail": "Send it back.", "text": "Check the log."]

@Suite("Karta osoby · silnik") struct PersonCardEngineTests {
  @Test func starszySilnikZostajeJakBylo() throws {
    let s = try state([:])
    #expect(s.cards == nil && s.proposals == nil)
    #expect(EngineRows.rows(s).contains { $0.slug == nil && $0.item == "a1b2c3d4e5f6" } || EngineRows.rows(s).contains { $0.item == "a1b2c3d4e5f6" })
  }

  @Test func zlyWpisNiePsujeReszty() throws {
    let bad: [Any] = ["x", proposal(["kind": "new-kind"]), proposal(["id": "../x"]), proposal(["sum": ""]), proposal(["text": "  "]),
                      proposal(["kind": "pass"]), proposal(["from": ["name": "x"]]), proposal(["state": "later"])]
    let s = try state(["cards": true, "proposals": bad + [proposal(["id": "ok"])]])
    #expect(s.proposals?.map(\.id) == ["ok"])
    #expect(s.proposals?.first?.question == "Which version?\nAnd since when?")
    #expect(try state(["proposals": "x"]).proposals == nil)
  }

  @Test func pytanieZKartaNieMaWiersza() throws {
    let recent: [String: Any] = ["recent": [["slug": "ann-lee", "name": "Ann Lee", "device": "Mac", "online": true]]]
    let file: [String: Any] = ["id": "f1", "kind": "file", "from": ["slug": "ann-lee", "name": "Ann Lee"], "text": "plan.pdf", "file": "plan.pdf", "state": "waiting"]
    let q: [String: Any] = ["id": "q1", "kind": "question", "from": ["slug": "ann-lee", "name": "Ann Lee"], "text": "Go?", "state": "waiting"]
    let old = EngineRows.rows(try state(recent.merging(["waiting": [q, file]]) { $1 }))
    let new = EngineRows.rows(try state(recent.merging(["waiting": [q, file], "cards": true, "proposals": [Any]()]) { $1 }))
    #expect(new.count == old.count - 1 && !new.contains { $0.item == "q1" } && new.contains { $0.item == "f1" })
  }

  @Test func rozmowaZaczynaOdPytaniaZKarty() throws {
    let q = { (id: String) -> [String: Any] in ["id": id, "kind": "question", "mine": false, "text": id, "state": "waiting"] }
    let o: [String: Any] = ["ok": true, "person": ["slug": "ann-lee", "name": "Ann Lee"], "items": [q("q0"), q("q1"), q("q2")]]
    var t = try #require(EngineThread.decode(try JSONSerialization.data(withJSONObject: o)))
    #expect(t.open.map(\.id) == ["q0", "q1", "q2"])
    t.first = "q1"
    #expect(t.open.map(\.id) == ["q1", "q0", "q2"])
  }

  @Test func poleceniaKarty() async throws {
    final class Box: @unchecked Sendable { let lock = NSLock(); var calls: [[String]] = [] }
    let home = "/private/tmp/mo-card-\(UUID().uuidString)", box = Box()
    defer { try? FileManager.default.removeItem(atPath: home) }
    try FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: home + "/.local/bin/modularos", contents: Data("#!/bin/bash\n".utf8), attributes: [.posixPermissions: 0o755])
    let c = EngineCommands(home: home, runner: { _, a, _ in
      box.lock.withLock { box.calls.append(a) }
      return Data((a[1] == "allow" ? #"{"ok":false,"error":"changed"}"# : a[1] == "later" ? #"{"ok":false,"error":"not-sent","note":"Ann is not connected."}"# : #"{"ok":true}"#).utf8)
    })
    func ask(_ f: (@escaping (EngineCommands.Reply) -> Void) -> Void) async -> EngineCommands.Reply {
      await withCheckedContinuation { k in f { k.resume(returning: $0) } }
    }
    #expect(await ask { c.card(.allow, "q1", "aa11", done: $0) } == .failed("changed"))
    #expect(await ask { c.card(.later, "q1", "aa11", done: $0) } == .refused("Ann is not connected."))
    #expect(await ask { c.card(.passed(.gone), "q1", "aa11", done: $0) } == .ok)
    #expect(await ask { c.cards(77, done: $0) } == .ok)
    #expect(await ask { c.card(.allow, "--x", "aa11", done: $0) } == .failed("unknown-id"))
    #expect(box.calls == [["app", "allow", "q1", "aa11"], ["app", "later", "q1", "aa11"], ["app", "passed", "q1", "aa11", "gone"], ["app", "cards", "77"]])
  }
}

@Suite("Karta osoby · teksty") struct PersonCardFaceTests {
  private func face(_ p: EngineState.Proposal, _ t: PersonCardFace.Target = .open(title: "Nightly build", project: "billing-app"),
                    _ w: PassDelivery.Wait? = nil) -> PersonCardFace {
    PersonCardFace.make(p, title: "Ann Lee", target: t, wait: w, now: now)
  }

  @Test func czteryRodzaje() throws {
    let a = face(try one(["files": ["plan.pdf", "costs.xlsx"]]))
    #expect(a.headline == "Ann Lee asks" && a.body == "3.5.\n\nSince Monday." && a.files == "With plan.pdf, costs.xlsx" && a.age == "4m")
    #expect(a.buttons.map(\.title) == ["Allow", "Edit", "Not now"] && a.line == nil)
    let p = face(try one(pass))
    #expect(p.target == "For “Nightly build” · billing-app" && p.line == "Its answer comes back here for your OK.")
    #expect(p.buttons.map(\.title) == ["Allow", "Not now"])
    let file = face(try one(["kind": "pass", "to": "S1", "file": "plan.pdf", "question": ""]))
    #expect(file.headline == "Ann Lee sent plan.pdf" && file.line == nil)
    let long = "a-very-long-plan-name-for-the-next-quarter.pdf"
    let named = face(try one(["kind": "pass", "to": "S1", "file": long, "question": "", "files": ["a", "b", "c"]]))
    #expect(named.headline == "Ann Lee sent a file" && named.question == long && named.files == "With 3 files: a, b, c")
    let m = face(try one(["kind": "admit", "text": ""]))
    #expect(m.headline == "Ann Lee asks you for the first time" && m.line == "Let your superagent look into questions from Ann?")
    #expect(m.body == nil && m.buttons.map(\.title) == ["Allow", "Not now"])
    let s = face(try one(["kind": "stuck", "text": ""]))
    #expect(s.line == "Your superagent has no answer yet." && s.buttons.map(\.title) == ["Answer", "Open conversation", "Not now"])
    #expect(face(try one(["kind": "stuck", "text": "", "why": "Codex cannot do that here"])).line == "Codex cannot do that here.")
  }

  @Test func przekazanieCzekaNaSesje() throws {
    let p = try one(pass.merging(["state": "allowed"]) { $1 })
    let first = face(p)
    #expect(first.busy && first.buttons.map(\.title) == ["Allow", "Not now"], "pierwsza próba nie zmienia karty")
    let busy = face(p, .open(title: "Nightly build", project: nil), .busy)
    #expect(!busy.busy && busy.line == "Goes in as soon as “Nightly build” is free." && busy.buttons.map(\.title) == ["Stop"] && busy.buttons[0].action == .later)
    #expect(face(p, .open(title: "Nightly build", project: nil), .never).line == "modularOS can't type into “Nightly build”.")
    // Człowiek nie zgadza się na cel, którego nazwy nie widzi.
    #expect(face(try one(pass), .unknown).buttons.map(\.title) == ["Not now"])
    #expect(face(try one(pass), .gone).line == "That conversation is closed.")
  }

  @Test func niewidoczneZnakiStojaNaKarcie() throws {
    let f = face(try one(["text": "ok\u{202E}txt\u{200B}\u{07}\tend\r\nnext"]))
    #expect(f.body == "ok\u{FFFD}txt\u{FFFD}\u{FFFD} end\nnext")
  }

  /// Pytanie jak w karcie pytania, propozycja jak polecenie w karcie zgody; za mało miejsca oddaje blok, nigdy przyciski.
  @Test func wymiary() throws {
    var f = face(try one(["files": ["a.pdf"], "text": String(repeating: "word ", count: 400)]))
    f.lines = PersonCardLines(question: 40, files: 1)
    func geo(_ full: Bool, _ room: CGFloat) -> WidgetCardGeometry { R2CardLayout.personGeometry(f, listWidth: 332, cellWidth: nil, full: full, room: room).card }
    let g = geo(false, 480)
    #expect(g.questionLines == 3 && g.questionMore && g.commandLines == 8 && g.card == R2CardLayout.header + g.body + R2CardLayout.pad)
    let full = geo(true, 400)
    #expect(full.questionLines > 8 && !full.questionMore && full.commandLines == 3 && full.card <= 400)
    #expect(geo(false, 290).commandLines < 8 && geo(false, 290).card <= 290 && geo(false, 290).questionLines == 3)
  }

  @Test func bezKlawiszy() throws {
    let o = WidgetLines.personCard(face(try one()), r3: WidgetR3Context(), alone: true)
    for k in ["↵", "⌘↵", "1", "esc", "space"] { #expect(WidgetOpenCard.route(k, open: o) == .none) }
    var other = o
    if case var .person(f) = other.content { f.sum = "bb22"; other.content = .person(f) }
    #expect(WidgetOpenCard.identity(o) != WidgetOpenCard.identity(other), "nowa treść uzbraja się od nowa")
  }
}

@Suite("Karta osoby · miejsce") struct PersonCardSlotTests {
  @Test func stojacaKartaZostaje() {
    var s = PersonCardSlot()
    #expect(s.pick(first: "a", alive: ["a"], agentCard: true, holds: true) == "a", "świeżo rozwinięta lista")
    #expect(s.pick(first: "b", alive: ["a", "b"], agentCard: true, holds: true) == "a")
    #expect(s.pick(first: "b", alive: ["b"], agentCard: true, holds: true) == "b", "następna na miejsce tej, która zeszła")
    #expect(s.pick(first: nil, alive: [], agentCard: true, holds: true) == nil)
    #expect(s.pick(first: "c", alive: ["c"], agentCard: true, holds: true) == nil, "stoi karta agenta")
    #expect(s.pick(first: "c", alive: ["c"], agentCard: false, holds: true) == "c")
  }

  /// Świeża lista z czekającym agentem i samym zatwierdzonym poleceniem (`first` = nil).
  @Test func poAgencieWracaCzekajacePolecenie() {
    var s = PersonCardSlot()
    #expect(s.pick(first: nil, alive: ["a"], agentCard: true, holds: true) == nil)
    #expect(s.pick(first: "a", alive: ["a"], agentCard: false, holds: true) == "a", "od razu po odpowiedzi agentowi, także pod kursorem")
  }

  @Test func podKursoremNicNieWchodzi() {
    var s = PersonCardSlot()
    #expect(s.pick(first: nil, alive: [], agentCard: false, holds: true) == nil)
    #expect(s.pick(first: "a", alive: ["a"], agentCard: false, holds: true) == nil)
    #expect(s.pick(first: "a", alive: ["a"], agentCard: false, holds: false) == "a", "„Keep open” bez kursora")
    s.alone(nil)
    #expect(s.pick(first: "b", alive: ["b"], agentCard: false, holds: true) == "b", "po karcie agenta")
  }

  @Test func kazdaTrescRozkladaSieRaz() {
    var n = PersonCardNews()
    #expect(!n.waits([]) && n.waits(["a 1"]))
    n.showed("a 1", of: ["a 1", "b 1"])
    #expect(!n.waits(["a 1", "b 1"]))
    #expect(n.waits(["a 2", "b 1"]) && n.waits(["b 1"]) && n.waits(["a 1", "b 1", "c 1"]))
  }
}

@Suite("Karta osoby · droga do sesji") struct PassDeliveryTests {
  private let open: (String) -> PassDelivery.Place = { .open(id: $0, codex: false, title: "Nightly build") }
  private func allowed(_ id: String = "q1", to: String = "S1") throws -> EngineState.Proposal {
    try one(pass.merging(["id": id, "to": to, "state": "allowed"]) { $1 })
  }
  private func replied(_ d: inout PassDelivery, _ p: EngineState.Proposal, _ r: PassDelivery.Reply, at t: Int) -> [PassDelivery.Effect] {
    d.replied(p.key, r, codex: false, title: "Nightly build", session: "S1", now: t)
  }

  @Test func dopieroPoAllowIRaz() throws {
    var d = PassDelivery()
    #expect(d.tick([try one(pass)], now: 0, place: open).isEmpty)
    let p = try allowed()
    #expect(d.tick([p], now: 0, place: open) == [.send(key: p.key, session: "S1", text: "Check the log.\n\nSend it back.")])
    #expect(d.tick([p], now: 60_000, place: open).isEmpty, "wysyłka trwa")
    #expect(replied(&d, p, .sent, at: 100) == [.passed(key: p.key, .claude)])
    d.told(p.key, ok: true, now: 200)
    #expect(d.tick([p], now: 300, place: open).isEmpty, "silnik jeszcze nie zdjął karty")
    #expect(d.tick([], now: 400, place: open).isEmpty && d.marked.isEmpty)
    #expect(d.tick([p], now: 500, place: open).count == 1, "ta sama propozycja później to nowa zgoda")
  }

  @Test func zajetaSesjaPonawiaCoPiecSekundINieTrzymaInnych() throws {
    var d = PassDelivery()
    let a = try allowed(), b = try allowed("q2", to: "S2")
    #expect(d.tick([a, b], now: 0, place: open).count == 1, "raz naraz")
    #expect(replied(&d, a, .again(ms: 0), at: 10).isEmpty && d.waits[a.key] == .busy)
    guard case let .send(key, _, _)? = d.tick([a, b], now: 20, place: open).first else { Issue.record("brak wysyłki"); return }
    #expect(key == b.key)
    #expect(d.replied(b.key, .again(ms: 9_000), codex: false, title: "x", session: "S2", now: 30).isEmpty)
    #expect(d.tick([a, b], now: 5_000, place: open).isEmpty)
    #expect(d.tick([a, b], now: 5_010, place: open).count == 1)
  }

  @Test func wpisaneBezEnteraNieIdzieDrugiRaz() throws {
    var d = PassDelivery()
    let p = try allowed()
    _ = d.tick([p], now: 0, place: open)
    #expect(replied(&d, p, .typed, at: 10) == [.passed(key: p.key, .claude), .say("Press Enter in “Nightly build” to send it.", session: "S1")])
    // Silnik nie odpowiedział: od nowa idzie sam meldunek.
    d.told(p.key, ok: false, now: 20)
    #expect(d.tick([p], now: 100, place: open).isEmpty)
    #expect(d.tick([p], now: 5_020, place: open) == [.passed(key: p.key, .claude)])
  }

  @Test func aplikacjaZamknietaWPolowieWysylki() throws {
    let p = try allowed()
    var d = PassDelivery(marked: [p.key])
    #expect(d.tick([p], now: 0, place: open) == [.passed(key: p.key, .claude), .say("Look into “Nightly build”. It may be there already.", session: "S1")])
  }

  @Test func zamknietaSesja() throws {
    var d = PassDelivery()
    let p = try allowed()
    #expect(d.tick([p], now: 0, place: { _ in .unknown }).isEmpty)
    #expect(d.tick([p], now: 1_000, place: { _ in .gone }).isEmpty)
    #expect(d.tick([p], now: 9_000, place: { _ in .unknown }).isEmpty, "bez listy nic nie wiemy")
    #expect(d.tick([p], now: 12_000, place: { _ in .gone }).isEmpty)
    #expect(d.tick([p], now: 22_000, place: { _ in .gone }) == [.passed(key: p.key, .gone), .say("That conversation is closed.", session: nil)])
  }

  /// „Stop” w chwili wysyłki: silnik i tak dostaje wynik, a człowiek jedno zdanie.
  @Test func stopWTrakcieWysylki() throws {
    let p = try allowed()
    for (r, say) in [(PassDelivery.Reply.sent, "Too late to stop. It's already in “Nightly build”."),
                     (.typed, "Too late to stop. It's typed into “Nightly build”, not sent."),
                     (.lost, "Look into “Nightly build”. It may be there already.")] {
      var d = PassDelivery()
      _ = d.tick([p], now: 0, place: open)
      d.stop(p.key)
      #expect(d.tick([], now: 10, place: open).isEmpty)
      #expect(replied(&d, p, r, at: 20) == [.passed(key: p.key, .claude), .say(say, session: "S1")])
      // Karty już nie ma, a silnik nie potwierdził: sam meldunek idzie od nowa.
      d.told(p.key, ok: false, now: 30)
      #expect(d.tick([], now: 100, place: open).isEmpty)
      #expect(d.tick([], now: 5_030, place: open) == [.passed(key: p.key, .claude)])
      d.told(p.key, ok: true, now: 5_040)
      #expect(d.tick([], now: 60_000, place: open).isEmpty && d.marked.isEmpty)
    }
  }

  @Test func poStopTekstNieWyrusza() throws {
    var d = PassDelivery()
    let p = try allowed()
    _ = d.tick([p], now: 0, place: open)
    d.stop(p.key)
    #expect(replied(&d, p, .again(ms: 0), at: 10).isEmpty)
    #expect(d.tick([p], now: 60_000, place: open).isEmpty, "silnik jeszcze nie zdjął karty")
    d.stop(p.key, false)
    #expect(d.tick([p], now: 60_001, place: open).count == 1, "silnik nie przyjął „Stop”")
  }

  /// Prawdziwe gniazdo: odmowa połączenia to co innego niż zerwanie po przyjęciu żądania.
  @Test func odmowaToNieZerwanie() async throws {
    var port = try freePort()
    func post() async -> LocalHTTPResult {
      await withCheckedContinuation { c in
        LocalHTTP.shared.request(method: "POST", port: port, path: PassDelivery.path, body: Data("{}".utf8), timeoutMs: 5_000) { c.resume(returning: $0) }
      }
    }
    #expect(await post() == .failed(timeout: false, refused: true))
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    port = try freePort()
    var a = sockaddr_in()
    a.sin_family = sa_family_t(AF_INET)
    a.sin_port = in_port_t(port).bigEndian
    a.sin_addr.s_addr = inet_addr("127.0.0.1")
    let up = withUnsafePointer(to: &a) { p in
      p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 && listen(fd, 4) == 0 }
    }
    try #require(up)
    Thread.detachNewThread {
      let s = accept(fd, nil, nil)
      var b = [UInt8](repeating: 0, count: 4096)
      _ = read(s, &b, b.count)
      close(s)
    }
    #expect(await post() == .failed(timeout: false))
  }

  @Test func bezSzansNieProbujeWKolko() throws {
    var d = PassDelivery()
    let p = try allowed()
    _ = d.tick([p], now: 0, place: open)
    #expect(replied(&d, p, .never, at: 5).isEmpty && d.waits[p.key] == .never && d.marked.isEmpty)
    #expect(d.tick([p], now: 90_000, place: open).isEmpty)
  }

  /// Zaraz po restarcie usługa nie zna jeszcze terminala: karta mówi to samo, a próba wraca co 30 s.
  @Test func nieznanyTerminalWracaCo30Sekund() throws {
    for reason in ["unsupported-terminal", "no-session"] {
      #expect(PassDelivery.reply(.response(status: 200, body: Data(#"{"outcome":"refused","reason":"\#(reason)"}"#.utf8))) == .unready)
    }
    var d = PassDelivery()
    let p = try allowed()
    _ = d.tick([p], now: 0, place: open)
    for t in [10, 30_010] {
      #expect(replied(&d, p, .unready, at: t).isEmpty && d.waits[p.key] == .never && d.marked.isEmpty)
      #expect(d.tick([p], now: t + 29_999, place: open).isEmpty)
      #expect(d.tick([p], now: t + 30_000, place: open).count == 1 && d.waits[p.key] == .never)
    }
    #expect(replied(&d, p, .sent, at: 60_020) == [.passed(key: p.key, .claude)])
    // Chwilowa odmowa, a po niej trwała: koniec prób.
    var e = PassDelivery()
    _ = e.tick([p], now: 0, place: open)
    _ = replied(&e, p, .unready, at: 0)
    _ = e.tick([p], now: 30_000, place: open)
    _ = replied(&e, p, .never, at: 30_001)
    #expect(e.tick([p], now: 900_000, place: open).isEmpty)
  }

  @Test func odpowiedziUslugi() {
    func r(_ s: Int, _ b: String) -> PassDelivery.Reply { PassDelivery.reply(.response(status: s, body: Data(b.utf8))) }
    #expect(r(200, #"{"outcome":"sent"}"#) == .sent)
    #expect(r(200, #"{"outcome":"typed-not-submitted"}"#) == .typed)
    #expect(r(200, #"{"outcome":"refused","reason":"not-idle"}"#) == .again(ms: 0))
    #expect(r(200, #"{"outcome":"refused","reason":"rate-limited","retryAfterMs":8000}"#) == .again(ms: 8_000))
    #expect(r(200, #"{"outcome":"refused","reason":"not-submitted","uncertain":true}"#) == .lost)
    for x in ["unsupported", "too-long", "bad-text", "host-bad-text", "tcc", "terminal-app-disabled", "osascript"] { #expect(r(200, #"{"outcome":"refused","reason":"\#(x)"}"#) == .never) }
    for x in ["host-gone", "host-write-failed", "host-cancelled", "error"] { #expect(r(200, #"{"outcome":"refused","reason":"\#(x)"}"#) == .lost) }
    for x in ["host-busy", "draft", "restored", "stale-cli"] { #expect(r(200, #"{"outcome":"refused","reason":"\#(x)"}"#) == .again(ms: 0)) }
    #expect(r(404, "{}") == .again(ms: 0) && r(400, "{}") == .never && r(500, "") == .lost)
    #expect(r(403, #"{"error":"peer-unknown"}"#) == .again(ms: 0))
    #expect(PassDelivery.reply(.failed(timeout: true)) == .lost && PassDelivery.reply(.failed(timeout: false)) == .lost)
    #expect(PassDelivery.reply(.failed(timeout: false, refused: true)) == .again(ms: 0))
    #expect(String(decoding: PassDelivery.body(session: "S1", text: "a\n\nb"), as: UTF8.self) == #"{"id":"S1","mode":"commander","text":"a\n\nb"}"#)
  }
}
