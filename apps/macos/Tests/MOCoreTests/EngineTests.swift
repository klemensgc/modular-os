// Silnik oczami aplikacji (WP-3.0 §2, §3, §8): `app.json` z przykładu w kontrakcie, reguła świeżości, obserwacja
// katalogu, który pojawia się później albo zmienia nazwę, trzy polecenia bez powłoki i wiersze ludzi przy wcięciu.
import Foundation
import Testing
@testable import MOCore

/// Przykład z WP-3.0 §2, słowo w słowo.
let engineExample = """
{ "v": 1, "engine": "3.0.0", "at": "2026-12-22T21:04:10.000Z",
  "network": "ok",
  "alertStyle": "banner",
  "superagent": { "open": true, "client": "claude", "session": "5f0c…" },
  "waiting": [ { "id": "a1b2c3d4e5f6", "kind": "question", "from": { "slug": "ann-lee", "name": "Ann Lee", "device": "Ann's MacBook" },
                 "text": "Which contract version is current?", "at": "2026-12-22T21:01:00.000Z", "state": "waiting" } ],
  "sent": [ { "id": "0f1e2d3c4b5a", "kind": "question", "to": { "slug": "tom-reed", "name": "Tom Reed", "device": "Tom's mini" },
              "text": "Did the staging deploy finish?", "at": "2026-12-22T20:10:00.000Z",
              "state": "undelivered", "online": true, "canResend": true, "auto": false } ],
  "back": [ { "slug": "tom-reed", "name": "Tom Reed", "ids": ["0f1e2d3c4b5a"] } ],
  "trusted": ["ann-lee"],
  "said": { "id": "77aa88bb99cc", "text": "Three agents are working; Deck waits for you.", "at": "2026-12-22T21:03:00.000Z" },
  "people": 2, "base": { "nodes": 41 }, "update": null }
"""

private let at = ISO8601DateFormatter().date(from: "2026-12-22T21:04:10Z")!

private func state(_ patch: [String: Any] = [:]) throws -> EngineState {
  var o = try #require(try JSONSerialization.jsonObject(with: Data(engineExample.utf8)) as? [String: Any])
  o.merge(patch) { $1 }
  guard case let .state(s)? = EngineState.decode(try JSONSerialization.data(withJSONObject: o)) else { throw CocoaError(.coderInvalidValue) }
  return s
}

private func person(_ name: String, _ device: String? = nil) -> [String: Any] {
  var p = ["slug": name.lowercased().replacingOccurrences(of: " ", with: "-"), "name": name]
  p["device"] = device
  return p
}

private func sent(_ id: String, _ stage: String, kind: String = "question", auto: Bool = false, to name: String = "Tom Reed",
                  on device: String? = nil, text: String = "Ready?", _ more: [String: Any] = [:]) -> [String: Any] {
  ["id": id, "kind": kind, "to": person(name, device), "text": text, "at": "2026-12-22T20:10:00.000Z", "state": stage,
   "canResend": stage == "undelivered", "auto": auto].merging(more) { $1 }
}

@Suite struct EngineStateTests {
  @Test func przykladZKontraktu() throws {
    let s = try state()
    #expect(s.engine == "3.0.0" && s.at == at && s.network == "ok" && s.alertStyle == "banner")
    #expect(s.superagent == .init(open: true, client: "claude", session: "5f0c…"))
    #expect(s.waiting.map(\.id) == ["a1b2c3d4e5f6"] && s.waiting[0].person.name == "Ann Lee" && s.waiting[0].stage == .waiting)
    #expect(s.sent[0].stage == .undelivered && s.sent[0].canResend && !s.sent[0].auto)
    #expect(s.back[0].ids == ["0f1e2d3c4b5a"] && s.trusted == ["ann-lee"] && s.people == 2 && s.nodes == 41 && s.update == nil)
    #expect(s.said?.text == "Three agents are working; Deck waits for you.")
    // Człowiek widzi nazwę, nie identyfikator: znaną z pytań, a bez nich złożoną z identyfikatora.
    #expect(s.trustedNames == ["Ann Lee"])
    #expect(try state(["trusted": ["tom-reed", "sam-w"], "back": [["slug": "tom-reed", "name": "Tom Réed", "ids": ["aa"]]], "sent": []])
      .trustedNames == ["Tom Réed", "Sam W"])
  }

  @Test func obceIZleRzeczyOdpadajaBezPsuciaReszty() throws {
    let long = String(repeating: "a", count: 500)
    let s = try state(["przyszle": ["x": 1], "sent": [
      sent("--from", "delivered"), sent("aa", "teleported"), sent("bb", "approved", kind: "hologram"), ["id": "cc"],
      sent("dd", "approved", text: "a\u{202E}b\nc\u{1B}" + long)]])
    #expect(s.sent.map(\.id) == ["dd"], "identyfikator-flaga, nieznany stan i rodzaj, brak osoby")
    #expect(s.sent[0].text.hasPrefix("ab c") && s.sent[0].text.count == 200)
    #expect(EngineState.decode(Data("nie json".utf8)) == nil && EngineState.decode(Data("{}".utf8)) == nil)
    #expect(EngineState.decode(Data(#"{"v":2}"#.utf8)) == .newer)
  }

  /// §2: stary `at` w dwóch odczytach odległych o ≥ 30 s = nie działa; jeden po wybudzeniu to za mało.
  @Test func swiezosc() {
    let file = Data(engineExample.utf8)
    var r = EngineReader()
    #expect(r.read(nil, now: at) == .absent && !r.callable(now: at))
    r.read(file, now: at.addingTimeInterval(60))
    #expect(r.state != nil && r.callable(now: at.addingTimeInterval(60)))
    // Mac się obudził: lista zostaje, ale polecenia czekają na świeży plik.
    r.read(file, now: at.addingTimeInterval(3600))
    #expect(r.state != nil && !r.callable(now: at.addingTimeInterval(3600)))
    r.read(file, now: at.addingTimeInterval(3625))
    #expect(r.state != nil)
    #expect(r.read(file, now: at.addingTimeInterval(3630)) == .stopped && r.state == nil)
    r.read(file, now: at.addingTimeInterval(10))
    #expect(r.state != nil, "silnik ruszył")
    // Aplikacja zastała stary plik: nic nie pokazuje, zanim wie.
    var late = EngineReader()
    #expect(late.read(file, now: at.addingTimeInterval(500)) == .checking && late.state == nil)
    #expect(late.read(file, now: at.addingTimeInterval(531)) == .stopped)
    #expect(late.read(nil, now: at) == .absent && late.read(Data(#"{"v":9}"#.utf8), now: at) == .newer)
  }
}

@Suite struct EngineWatchTests {
  private final class Box: @unchecked Sendable { var last: Data?; var reads = 0 }

  @MainActor private func wait(_ ok: () -> Bool) async -> Bool {
    for _ in 0..<200 where !ok() { try? await Task.sleep(for: .milliseconds(20)) }
    return ok()
  }

  /// Katalogu nie ma → pojawia się → zostaje przemianowany w trakcie → wraca nowy: za każdym razem widać prawdę.
  @MainActor @Test func katalogPozniejIPrzemianowany() async throws {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: "/private/tmp/mo-engine-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let dir = root.appendingPathComponent("modularos-engine")
    let file = dir.appendingPathComponent("app.json")
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let box = Box()
    let w = EngineWatch(dir: dir, interval: 0.1) { box.last = $0; box.reads += 1 }
    w.start()
    defer { w.stop() }
    #expect(await wait { box.reads > 1 } && box.last == nil)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("1".utf8).write(to: file, options: .atomic)
    #expect(await wait { box.last == Data("1".utf8) })
    try fm.moveItem(at: dir, to: root.appendingPathComponent("stary"))
    #expect(await wait { box.last == nil })
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data("2".utf8).write(to: file, options: .atomic)
    #expect(await wait { box.last == Data("2".utf8) })
  }

  /// Zdarzenie katalogu przyspiesza odczyt: przy odstępie godziny zmiana i tak przychodzi od razu.
  @MainActor @Test func zdarzenieKataloguPrzyspiesza() async throws {
    let dir = URL(fileURLWithPath: "/private/tmp/mo-engine-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let box = Box()
    let w = EngineWatch(dir: dir, interval: 3600) { box.last = $0; box.reads += 1 }
    w.start()
    defer { w.stop() }
    #expect(await wait { box.reads == 1 })
    try Data("1".utf8).write(to: dir.appendingPathComponent("app.json"), options: .atomic)
    #expect(await wait { box.last == Data("1".utf8) })
  }
}

@Suite struct EngineCommandsTests {
  /// Tymczasowy dom z poleceniem, które zapisuje argumenty i stdin obok siebie.
  private func home(_ body: String) throws -> String {
    let h = "/private/tmp/mo-engine-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: h + "/.local/bin", withIntermediateDirectories: true)
    try body.write(toFile: h + "/.local/bin/modularos", atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: h + "/.local/bin/modularos")
    return h
  }

  private func say(_ c: EngineCommands, _ text: String, from: EngineCommands.Origin = .owl, image: String? = nil) async -> SuperagentSay {
    await withCheckedContinuation { k in c.say(text, from: from, image: image) { k.resume(returning: $0) } }
  }

  private func reply(_ call: (@escaping (EngineCommands.Reply) -> Void) -> Void) async -> EngineCommands.Reply {
    await withCheckedContinuation { c in call { c.resume(returning: $0) } }
  }

  @Test func argumentyOsobnoITekstPrzezStdin() async throws {
    let h = try home("#!/bin/bash\n# silnik\nprintf '%s\\n' \"$@\" > \"${0%/*}/args\"\ncat > \"${0%/*}/stdin\"\necho '{\"ok\":true}'\n")
    defer { try? FileManager.default.removeItem(atPath: h) }
    let c = EngineCommands(home: h)
    let args = { try String(contentsOfFile: h + "/.local/bin/args", encoding: .utf8).split(separator: "\n").map(String.init) }
    #expect(await reply { c.resend(["aa", "--x", "bb"], done: $0) } == .ok)
    #expect(try args() == ["app", "resend", "aa", "bb"])
    #expect(await reply { c.open("aa", done: $0) } == .ok)
    #expect(try args() == ["app", "open", "aa"])
    #expect(await reply { c.open(done: $0) } == .ok)
    #expect(try args() == ["app", "open"])
    #expect(await say(c, "$(whoami) \"hi\"", from: .look, image: "/tmp/a b.png") == .new)
    #expect(try args() == ["app", "say", "--from", "look", "--image", "/tmp/a b.png"])
    #expect(try String(contentsOfFile: h + "/.local/bin/stdin", encoding: .utf8) == "$(whoami) \"hi\"")
  }

  @Test func odmowyIStarePolecenieAplikacji() async throws {
    let refused = try home("#!/bin/bash\n# silnik\necho '{\"ok\":false,\"error\":\"no-client\"}'\nexit 1\n")
    let old = try home("#!/bin/bash\n# modularOS command for agents\ntouch \"${0%/*}/ran\"\necho '{\"ok\":true}'\n")
    let mute = try home("#!/bin/bash\n# silnik\necho nic\n")
    defer { for h in [refused, old, mute] { try? FileManager.default.removeItem(atPath: h) } }
    #expect(await reply { EngineCommands(home: refused).open(done: $0) } == .failed("no-client"))
    #expect(await reply { EngineCommands(home: old).open(done: $0) } == .failed("unavailable"))
    #expect(!FileManager.default.fileExists(atPath: old + "/.local/bin/ran"), "stare polecenie aplikacji nie rusza")
    #expect(await reply { EngineCommands(home: mute).open(done: $0) } == .failed("unavailable"))
    #expect(await reply { EngineCommands(home: "/private/tmp/nie-ma").open(done: $0) } == .failed("unavailable"))
    #expect(await reply { EngineCommands(home: refused).open("--help", done: $0) } == .failed("unknown-id"))
  }
}

extension EngineCommandsTests {
  /// Do działającej rozmowy wraca id, na które czeka zdanie; dziwne id nie obiecuje odpowiedzi. Kody §7 mają zdania.
  @Test func losWiadomosci() async throws {
    for (json, want) in [(#"{"ok":true,"to":"running","id":"s-1"}"#, SuperagentSay.running(id: "s-1")),
                         (#"{"ok":true,"to":"running","id":"../x"}"#, .new), (#"{"ok":true,"to":"new"}"#, .new),
                         (#"{"ok":false,"error":"too-long"}"#, .refused(SuperagentSay.tooLong)),
                         (#"{"ok":false,"error":"rate-limited"}"#, .refused(SuperagentSay.tooMany)),
                         (#"{"ok":false,"error":"no-client"}"#, .refused(SuperagentSay.noClient)),
                         ("nic", .refused(SuperagentSay.failed))] {
      let h = try home("#!/bin/bash\n# silnik\necho '\(json)'\n")
      defer { try? FileManager.default.removeItem(atPath: h) }
      #expect(await say(EngineCommands(home: h), "Hi") == want, "\(json)")
    }
  }
}

@Suite struct EngineRowsTests {
  @Test func wierszeZPrzykladu() throws {
    let r = EngineRows.rows(try state())
    #expect(r.map(\.title) == ["Ann Lee asks", "Tom is back"], "niedostarczone rzeczy osoby, która wróciła, nie stoją drugi raz")
    #expect(r[0].text == "Which contract version is current?" && r[0].incoming && r[0].resend.isEmpty)
    #expect(r[1].text == "Did the staging deploy finish?" && r[1].resend == ["0f1e2d3c4b5a"])
    let busy = EngineRows.rows(try state(), sending: ["0f1e2d3c4b5a"])[1]
    #expect(busy.text == EngineRows.sending && busy.resend.isEmpty, "drugi klik niczego nie wyśle")
  }

  @Test func slowaStanowIKolejnosc() throws {
    let s = try state(["waiting": [], "back": [], "sent": [
      sent("a1", "delivered"), sent("a2", "approved"), sent("a3", "undelivered"), sent("a4", "answered"), sent("a5", "withdrawn"),
      sent("a6", "opened"), sent("a7", "delivered", kind: "file"), sent("a8", "delivered", kind: "answer"),
      sent("b1", "delivered", kind: "answer", auto: true, to: "Ann Lee"), sent("b2", "opened", kind: "answer", auto: true, to: "Ann Lee"),
      sent("b3", "undelivered", kind: "answer", auto: true, to: "Ann Lee")]])
    let r = EngineRows.rows(s)
    #expect(r.map { "\($0.title) · \($0.text)" } == [
      "Ann · answered for you 2 times · Ready?", "Tom answered · Ready?", "To Tom · not delivered · Ready?",
      "To Ann · not delivered · Ready?", "To Tom · on its way · Ready?", "To Tom · not sent · Ready?",
      "To Tom · opened · Ready?", "To Tom · delivered · Ready?"])
    #expect(!EngineRows.rows(s, hidden: ["a4:answered"]).contains { $0.id == "a4" }, "otwarta odpowiedź znika")
    #expect(EngineRows.steady(r, held: ["a3"]).map(\.id) == ["a3"] && EngineRows.steady(r, held: nil) == r)
  }

  /// Wiersz „Ann answered” nie wisi przy wcięciu, gdy odpowiedź stoi już w rozmowie.
  @Test func odpowiedzZRozmowyNieWisiAKrzyzykChowaTylkoTeWiadomosc() throws {
    let one = { (stage: String, more: [String: Any]) in try state(["waiting": [], "back": [], "sent": [sent("a1", stage, more)]]) }
    #expect(EngineRows.rows(try one("answered", ["told": true])).isEmpty)
    #expect(EngineRows.rows(try one("answered", ["told": false])).map(\.keys) == [["a1:answered"]])
    // Schowane „w drodze” milczy do odpowiedzi albo niedoręczenia.
    for stage in ["approved", "delivered", "opened"] { #expect(EngineRows.rows(try one(stage, [:]), hidden: ["a1:sent"]).isEmpty, "\(stage)") }
    for stage in ["answered", "undelivered", "withdrawn"] { #expect(EngineRows.rows(try one(stage, [:]), hidden: ["a1:sent"]).count == 1, "\(stage)") }
    let s = try state()
    let r = EngineRows.rows(s)
    #expect(r[0].incoming && r[0].keys.isEmpty, "pytania do człowieka nie da się schować")
    #expect(EngineRows.rows(s, hidden: Set(r[1].keys)).map(\.id) == [r[0].id], "schowany powrót nie zostawia wiersza „To …”")
    #expect(EngineRows.rows(s, own: false).map(\.id) == [r[0].id])
    let back = try state(["waiting": []])
    #expect(EngineRows.mark(back) != nil && EngineRows.mark(back, own: false) == nil && EngineRows.mark(back, hidden: Set(r[1].keys)) == nil)
  }

  /// Zamknięte bez odpowiedzi: sam fakt i tekst pytania, bez powodu; znika jak odpowiedź, gdy stoi już w rozmowie.
  @Test func zamknieteBezOdpowiedzi() throws {
    let one = { (more: [String: Any]) in try state(["waiting": [], "back": [], "sent": [
      sent("a0", "approved"), sent("a1", "closed", to: "Ann Lee", on: "nova", more)]]) }
    let r = EngineRows.rows(try one(["told": false, "note": "x", "hold": "busy"]))
    #expect(r.map(\.title) == ["Ann closed your question", "To Tom"], "nad rzeczami w drodze")
    #expect(r[0].text == "Ready?" && r[0].hue == .dim && r[0].keys == ["a1:closed"] && !r[0].incoming && r[0].resend.isEmpty)
    #expect(r[0].tip == "Ann Lee · nova\nReady?\nOpen in your superagent")
    #expect(EngineRows.rows(try one(["told": true])).map(\.id) == ["a0"])
    #expect(EngineRows.rows(try one([:]), hidden: ["a1:sent"]).count == 2, "schowane „w drodze” nie chowa zamknięcia")
    #expect(EngineRows.rows(try one([:]), hidden: ["a1:closed"]).map(\.id) == ["a0"])
    #expect(EngineRows.rows(try one([:]), own: false).isEmpty)
    #expect(EngineRows.rows(try state(["waiting": [], "back": [], "sent": [sent("a1", "answered")]]), hidden: ["a1:closed"]).count == 1, "spóźniona odpowiedź to nowa wiadomość")
  }

  /// Dlaczego rzecz nie doszła (`hold`): w drodze mówi, na co czeka, po dobie co się stało. Obca wartość = brak pola.
  @Test func przyczynaNiedoreczenia() throws {
    let text = { (stage: String, hold: Any) -> String in
      EngineRows.rows(try state(["waiting": [], "back": [], "sent": [sent("a1", stage, ["hold": hold])]]))[0].text
    }
    let want = [("offline", "waiting, Tom is offline", "not delivered, Tom was offline"),
                ("silent", "waiting, modularOS isn't answering there", "not delivered, modularOS wasn't answering there"),
                ("accept", "waiting to be accepted", "not accepted"),
                ("box", "waiting in your team's mailbox", "not picked up"),
                ("busy", "waiting, too many open questions there", "not delivered, too many open questions there"),
                ("self", "waiting, you're offline", "not delivered, you were offline")]
    for (hold, approved, undelivered) in want {
      #expect(try text("approved", hold) == approved + " · Ready?")
      #expect(try text("undelivered", hold) == undelivered + " · Ready?")
    }
    for odd in ["teleported", 7, NSNull()] as [Any] {
      #expect(try text("approved", odd) == "on its way · Ready?" && text("undelivered", odd) == "not delivered · Ready?")
    }
    #expect(try text("delivered", "offline") == "delivered · Ready?", "doręczone nie ma przyczyny")
  }

  /// Odpowiedź bez czytania, która nie doszła, nie udaje wysłanej: „answered for you” dopiero, gdy nic jej nie trzyma.
  @Test func automatycznaKtoraNieDoszla() throws {
    let auto = { (id: String, stage: String, more: [String: Any]) in sent(id, stage, kind: "answer", auto: true, more) }
    let r = EngineRows.rows(try state(["waiting": [], "back": [], "sent": [
      auto("a", "delivered", [:]), auto("b", "approved", ["hold": "offline"]), auto("d", "approved", ["hold": "box"]), auto("c", "withdrawn", ["note": "Not sent: x."])]]))
    #expect(r.map { "\($0.title) · \($0.text)" } == [
      "Tom · answered for you · Ready?", "To Tom · waiting, Tom is offline · Ready?",
      "To Tom · waiting in your team's mailbox · Ready?", "To Tom · Not sent: x · Ready?"])
  }

  /// Wycofane mówi prawdziwy powód z silnika; aplikacja żadnego nie zgaduje.
  @Test func powodWycofania() throws {
    let row = { (note: Any) in
      EngineRows.rows(try state(["waiting": [], "back": [], "sent": [sent("a1", "withdrawn", ["note": note])]]))[0]
    }
    let r = try row("Not sent: your question to Tom Reed\nchanged after Send.")
    #expect(r.title == "To Tom" && r.text == "Not sent: your question to Tom Reed changed after Send · Ready?")
    // Tekst wycofanego pytania silnik oddaje do szkiców i podaje pusty: zostaje sam powód.
    let bare = try state(["waiting": [], "back": [], "sent": [sent("a1", "withdrawn", text: "", ["note": "Not sent: x."])]])
    #expect(EngineRows.rows(bare)[0].text == "Not sent: x")
    #expect(try row("  ").text == "not sent · Ready?" && row(3).text == "not sent · Ready?")
    #expect(try state(["sent": [sent("a1", "approved", ["note": "x"])]]).sent[0].note == nil)
  }

  /// Dwie osoby o tym samym imieniu dostają nazwisko, dwa Maki jednej osoby (albo pełni imiennicy) urządzenie.
  @Test func imiennicyIDwaMaki() throws {
    let titles = { (waiting: [[String: Any]], sent: [[String: Any]], back: [[String: Any]]) in
      EngineRows.rows(try state(["waiting": waiting, "sent": sent, "back": back])).map(\.title)
    }
    let ask = { (id: String, name: String, device: String) -> [String: Any] in
      ["id": id, "kind": "question", "from": person(name, device), "text": "?", "state": "waiting"]
    }
    #expect(try titles([], [sent("a", "approved", to: "Tom Reed", on: "Tom's mini"), sent("b", "approved", to: "Tom Novak", on: "nova")], [])
      == ["To Tom Reed", "To Tom Novak"])
    #expect(try titles([], [sent("a", "approved", on: "Tom's mini"), sent("b", "answered", on: "Tom’s MacBook")], [])
      == ["Tom (MacBook) answered", "To Tom (mini)"])
    #expect(try titles([], [sent("a", "approved", on: "mini"), sent("b", "approved", on: "studio"), sent("c", "approved", to: "Tom Novak", on: "nova")], [])
      == ["To Tom Reed (mini)", "To Tom Reed (studio)", "To Tom Novak"])
    #expect(try titles([ask("q", "Ann Lee", "Ann's mini"), ask("r", "Ann Lee", "Ann's Air")], [], [])
      == ["Ann Lee (mini) asks", "Ann Lee (Air) asks"])
    // Ta sama osoba na jednym Macu, także gdy silnik nie podał urządzenia: samo imię.
    #expect(try titles([ask("q", "Tom Reed", "mini")], [sent("a", "approved", on: "mini"), sent("b", "opened")], [])
      == ["Tom Reed asks", "To Tom", "To Tom"])
    // „is back” bierze urządzenie z rzeczy, które mają pójść jeszcze raz.
    #expect(try titles([], [sent("a", "undelivered", on: "mini"), sent("b", "undelivered", on: "studio")],
                       [person("Tom Reed").merging(["ids": ["a"]]) { $1 }, person("Tom Reed").merging(["ids": ["b"]]) { $1 }])
      == ["Tom (mini) is back", "Tom (studio) is back"])
    // Odpowiedzi bez czytania z dwóch Maków nie sumują się pod jednym.
    #expect(try titles([], [sent("a", "delivered", kind: "answer", auto: true, on: "mini"), sent("b", "delivered", kind: "answer", auto: true, on: "studio")], [])
      == ["Tom (mini)", "Tom (studio)"])
    let long = try titles([], [sent("a", "approved", on: "MacBook-Pro-of-the-second-floor-2"), sent("b", "approved", on: "MacBook-Pro-of-the-second-floor-3")], [])
    #expect(long == ["To Tom (MacBook-P…nd-floor-2)", "To Tom (MacBook-P…nd-floor-3)"], "koniec nazwy zostaje, bo on je różni")
  }

  @Test func podpowiedzNiesieOsobeIUrzadzenie() throws {
    let r = EngineRows.rows(try state())
    #expect(r[0].tip == "Ann Lee · Ann's MacBook\nWhich contract version is current?\nOpen in your superagent")
    #expect(r[1].tip.hasPrefix("Tom Reed · Tom's mini\n"))
    let all = ["approved", "undelivered", "answered", "withdrawn", "opened", "delivered"].map { sent($0, $0, on: "mini") }
      + [sent("auto", "delivered", kind: "answer", auto: true, on: "mini")]
    #expect(EngineRows.rows(try state(["sent": all, "back": [], "waiting": []])).allSatisfy { $0.tip.hasPrefix("Tom Reed · mini\n") })
    #expect(EngineRows.rows(try state(["sent": [sent("a", "approved")], "back": [], "waiting": []]))[0].tip.hasPrefix("Tom Reed\n"))
  }

  @Test func glowaPrzyWcieciu() throws {
    #expect(EngineRows.mark(try state())?.questionId == "a1b2c3d4e5f6")
    let back = try #require(EngineRows.mark(try state(["waiting": []])))
    #expect(back.back && back.peerId == "tom-reed" && back.questionId == "0f1e2d3c4b5a")
    #expect(EngineRows.mark(try state(["waiting": [], "back": []])) == nil)
    #expect(MultiplayerPeopleLook.metals.contains(EngineRows.metal("żaneta")) && EngineRows.metal("a") != EngineRows.metal("b"))
  }

  /// Wiersze stoją nad agentami, także gdy usługa nie działa; bez silnika treść jest dokładnie taka jak bez tej funkcji.
  @Test func wTresciWciecia() throws {
    let body = { (link: AgentsLink, people: [EngineRow]) -> WidgetLinesBody in
      var r3 = WidgetR3Context(focus: nil, petActive: false)
      r3.people = people
      return WidgetLines.body(model: WidgetModel(), interaction: WidgetInteraction(), link: link, follow: nil, r3: r3, keepOpen: false)
    }
    let rows = EngineRows.rows(try state(["waiting": (1...5).map {
      ["id": "q\($0)", "kind": "question", "from": ["slug": "ann-lee", "name": "Ann Lee"], "text": "?", "state": "waiting"] }]))
    for link in [AgentsLink.up, .connecting] {
      let (with, without) = (body(link, rows), body(link, []))
      #expect(with.people.count == EngineRows.shown && with.peopleMore == rows.count - EngineRows.shown)
      #expect(without.people.isEmpty && without.peopleMore == 0)
      let agents = with.lines.map(\.height).reduce(0, +) - without.lines.map(\.height).reduce(0, +)
      #expect(with.height == without.height + CGFloat(EngineRows.shown) * WidgetLineLayout.line + agents)
    }
  }
}

/// Wspólny komputer (WP-OKNO-2 §5): własna nazwa i znak, nigdy sowa ani imię właściciela konta. Kształt z `team.json#app`.
@Suite struct WspolnyKomputerTests {
  static let request = "studio-box, a shared computer on Tom Baker's account, wants to write to you. Anyone who uses it could."
  private let box: [String: Any] = ["slug": "studio-box", "name": "studio-box", "device": "studio-box"]

  private func shared(_ patch: [String: Any] = [:]) throws -> EngineState {
    try state(["team": [box.merging(["online": true, "mine": false, "computer": true]) { $1 }, person("Ann Lee").merging(["computer": false]) { $1 }],
               "waiting": [], "sent": [], "back": [], "recent": [box.merging(["at": "2026-12-22T21:01:00.000Z", "online": true]) { $1 }]].merging(patch) { $1 })
  }

  @Test func znakINazwaWszedzie() throws {
    let s = try shared(["waiting": [["id": "q1", "kind": "question", "from": box, "text": "Ready?", "state": "waiting"]]])
    #expect(s.computers == ["studio-box"] && s.waiting[0].person.computer && s.recent?[0].person.computer == true)
    let owl = try #require(EngineRows.owls(s, expanded: true, quietMs: nil, now: at)?.first)
    #expect(owl.computer && owl.name == "studio-box · shared computer" && owl.spoken == "studio-box · shared computer, 1 question is waiting for you")
    #expect(EngineRows.rows(s)[0].title == "studio-box asks" && EngineRows.rows(s)[0].who == "studio-box · shared computer")
    let ann = try state(["recent": [person("Ann Lee").merging(["at": "2026-12-22T21:01:00.000Z"]) { $1 }]])
    #expect(EngineRows.owls(ann, expanded: true, quietMs: nil, now: at)?.map(\.computer) == [false], "osoba zostaje sową")
  }

  /// Prośba o zgodę przychodzi, zanim komputer jest w `team`. To nie plik, a imię właściciela konta nie stoi przy wcięciu.
  @Test func prosbaOZgode() throws {
    let s = try shared(["team": [], "waiting": [["id": "4e5f60718293", "kind": "file", "from": box, "text": Self.request, "state": "waiting", "computer": true]]])
    let r = try #require(EngineRows.rows(s).first), owl = try #require(EngineRows.owls(s, expanded: false, quietMs: nil, now: at)?.first)
    #expect(s.waiting[0].kind == .computer && owl.computer && owl.files == 0)
    #expect(r.title == "studio-box wants to write to you" && r.text == "Shared computer. Anyone who uses it could.")
    #expect(r.slug == "studio-box" && r.incoming && r.keys.isEmpty)
    #expect(![r.title, r.text, r.tip, r.who, owl.name, owl.spoken].contains { $0.contains("Tom") })
  }

  @Test func zaStarySilnikTamtejOsoby() throws {
    let why = "Tom Reed needs modularOS 3.4.0 to get this. It goes out as soon as it is there."
    let s = try state(["waiting": [], "back": [], "sent": [sent("a", "approved", ["hold": "old", "why": why]), sent("b", "undelivered", ["hold": "old"])]])
    #expect(s.sent[0].hold == .old && s.sent[0].why == String(why.dropLast()))
    #expect(EngineRows.rows(s).map(\.text) == ["not delivered, Tom needs a newer modularOS · Ready?", "waiting, Tom needs modularOS 3.4.0 · Ready?"])
  }

  /// Nowe pola silnika 3.4 niczego nie zmieniają tam, gdzie nie ma wspólnego komputera.
  @Test func nowePolaBezZmianWeWcieciu() throws {
    var o = try #require(try JSONSerialization.jsonObject(with: Data(engineExample.utf8)) as? [String: Any])
    o["recent"] = [person("Tom Reed", "Tom's mini").merging(["at": "2026-12-22T21:01:00.000Z"]) { $1 }]
    func look(_ o: [String: Any]) throws -> ([EngineRow], [MultiplayerBandAsk]?) {
      guard case let .state(s)? = EngineState.decode(try JSONSerialization.data(withJSONObject: o)) else { throw CocoaError(.coderInvalidValue) }
      return (EngineRows.rows(s), EngineRows.owls(s, expanded: true, quietMs: nil, now: at))
    }
    let old = try look(o)
    o["team"] = [person("Ann Lee").merging(["online": true, "mine": false, "computer": false]) { $1 }]
    o["sent"] = (o["sent"] as? [[String: Any]])?.map { $0.merging(["why": "Not delivered: something new."]) { $1 } }
    let new = try look(o)
    #expect(old.0 == new.0 && old.1 == new.1 && !old.0.isEmpty && old.1?.count == 2)
  }
}
