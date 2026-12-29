// Rozmowa z osobą i kropka superagenta (WP-ROZMOWA §1–§3): dekoder `app thread` i `recent`, dymki i ich małe wiersze,
// sowy w spoczynku i po najechaniu, pole „+” z osobą, polecenia bez powłoki. JSON-y mają kształt z §3.
import Foundation
import Testing
@testable import MOCore

private let now = ISO8601DateFormatter().date(from: "2026-12-23T12:30:00Z")!
private func iso(_ ago: TimeInterval) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(-ago)) }

private func item(_ id: String, _ kind: String, mine: Bool, _ text: String, _ state: String, ago: TimeInterval = 60, _ more: [String: Any] = [:]) -> [String: Any] {
  ["id": id, "kind": kind, "mine": mine, "text": text, "state": state, "at": iso(ago)].merging(more) { $1 }
}

private func thread(_ items: [[String: Any]], online: Bool = true) throws -> EngineThread {
  let o: [String: Any] = ["ok": true, "person": ["slug": "alex-w", "name": "Alex Winter", "device": "Mac", "online": online], "items": items]
  return try #require(EngineThread.decode(try JSONSerialization.data(withJSONObject: o)))
}

private func state(_ patch: [String: Any]) throws -> EngineState {
  let o: [String: Any] = ["v": 1, "engine": "3.3.0", "at": iso(0), "network": "ok", "superagent": ["open": true, "client": "claude"]]
  guard case let .state(s)? = EngineState.decode(try JSONSerialization.data(withJSONObject: o.merging(patch) { $1 })) else { throw CocoaError(.coderInvalidValue) }
  return s
}

private func near(_ slug: String, ago: TimeInterval, unread: Bool = false) -> [String: Any] {
  ["slug": slug, "name": slug.capitalized, "device": "Mac", "at": iso(ago), "online": true, "unread": unread]
}

private func asks(_ id: String, _ slug: String, kind: String = "question") -> [String: Any] {
  ["id": id, "kind": kind, "from": ["slug": slug, "name": slug.capitalized], "text": "Ready?", "state": "waiting"]
}

@Suite struct RozmowaWatekTests {
  @Test func dekoder() throws {
    let t = try thread([
      item("q1", "question", mine: false, "One\nTwo\u{7}", "opened", ["draft": "Yes."]), item("q2", "question", mine: true, "Hi", "sending", ["said": "q2"]),
      item("f1", "file", mine: false, "a.png", "received", ["path": "/x/a.png"]), item("../x", "question", mine: false, "Zły", "waiting"),
      item("n1", "dance", mine: false, "Nowy rodzaj", "waiting"), item("q3", "question", mine: true, "Ho", "teleported"),
    ])
    #expect(t.items.map(\.id) == ["q1", "q2", "f1", "q3"], "zły identyfikator i nieznany rodzaj są pomijane")
    #expect(t.items[0].text == "One\nTwo" && t.items[0].draft == "Yes." && t.items[2].path == "/x/a.png")
    #expect(t.items[1].sending && t.items[3].stage == nil && !t.items[3].sending)
    #expect(EngineThread.decode(Data(#"{"ok":false,"error":"unknown-person"}"#.utf8)) == nil && EngineThread.decode(nil) == nil)
  }

  @Test func odpowiedzIdzieDoNajstarszegoPytaniaBezOdpowiedzi() throws {
    var items = [item("q1", "question", mine: false, "One?", "waiting"), item("q2", "question", mine: false, "Two?", "waiting")]
    #expect(try thread(items).asks?.id == "q1")
    #expect(PersonThread(try thread(items)).bubbles.map(\.asks) == [true, false])
    items.append(item("a1", "answer", mine: true, "Yes", "approved", ["re": "q1"]))
    #expect(try thread(items).asks?.id == "q2", "odpowiedź w drodze też jest odpowiedzią")
    items[1] = item("q2", "question", mine: false, "Two?", "declined")
    #expect(try thread(items).asks == nil)
  }

  /// Jeden mały wiersz: pod ostatnią własną wiadomością i pod każdą, która nie doszła.
  @Test func wierszPodDymkiem() throws {
    let t = try thread([
      item("q0", "question", mine: true, "Lost?", "undelivered", ago: 900, ["canResend": true]), item("q1", "question", mine: false, "Go?", "answered", ago: 800),
      item("a1", "answer", mine: true, "Go.", "delivered", ago: 700, ["re": "q1", "shownAt": iso(690)]),
      item("q2", "question", mine: true, "How?", "answered", ago: 600, ["session": "S1"]),
      item("answer-q2", "answer", mine: false, "Fine.", "answered", ago: 500, ["re": "q2"]),
    ])
    let b = PersonThread(t, now: now, place: { $0 == "S1" ? "In Terminal" : nil }).bubbles
    #expect(b[0].line == "Not delivered" && b[0].action == .resend("q0") && b[0].action?.title == "Send again")
    #expect(b[1].line == nil && b[2].line == "Shown in Alex's conversation, \(PersonThread.clock(now.addingTimeInterval(-690), now: now))")
    #expect(b[3].line == nil, "pytanie z odpowiedzią nie potrzebuje wiersza")
    #expect(b[4].line == "In Terminal" && b[4].action == .session("S1") && b[4].action?.title == "Open")
    #expect(PersonThread(t, now: now).bubbles[4].line == nil, "rozmowy nie da się otworzyć: nic o niej nie mówimy")
    let again = PersonThread(t, sending: ["q0"], now: now).bubbles[0]
    #expect(again.line == "Sending…" && again.action == nil, "drugi klik niczego nie wyśle")
  }

  @Test func slowaStanowNieMowiaWiecejNizSilnik() throws {
    func line(_ state: String, _ more: [String: Any] = [:], kind: String = "question") throws -> String? {
      PersonThread(try thread([item("q1", kind, mine: true, "Hi", state, more)]), now: now).bubbles[0].line
    }
    #expect(try line("delivered") == "On Alex's Mac")
    #expect(try line("approved") == "On its way")
    #expect(try line("approved", ["hold": "offline"]) == "Alex's Mac is offline. It goes out as soon as it's back.")
    #expect(try line("approved", ["hold": "self"]) == "You're offline. It goes out as soon as you're back.")
    // Plik: miejsce krótko pod nazwą, a zdanie o drodze pod dymkiem, gdzie się zawija.
    let there = PersonThread(try thread([item("f1", "file", mine: true, "a.pdf", "delivered")]), now: now).bubbles[0]
    let waits = PersonThread(try thread([item("f1", "file", mine: true, "a.pdf", "approved", ["hold": "silent"])]), now: now).bubbles[0]
    #expect(there.place == "In Alex's modularos-received" && there.line == nil)
    #expect(waits.place == nil && waits.line == "modularOS isn't answering on Alex's Mac. It goes out as soon as it does.")
    #expect(try line("withdrawn", ["note": "Taken back."]) == "Taken back.")
    #expect(try line("teleported") == nil)
    #expect(PersonThread.clock(now.addingTimeInterval(-3 * 86_400), now: now) == "Dec 20")
  }

  @Test func plikPrzychodzacy() throws {
    let b = PersonThread(try thread([item("f1", "file", mine: false, "a.png", "received", ["path": "/x/a.png"]), item("f2", "file", mine: false, "b.zip", "waiting")]), now: now).bubbles
    #expect(b[0].file && b[0].place == "In modularos-received" && b[0].path == "/x/a.png" && b[0].action == nil)
    #expect(b[1].place == "Waiting for your OK" && b[1].action == .superagent("f2") && b[1].path == nil, "zgoda pada w rozmowie superagenta")
  }

  /// Wspólny komputer nie jest Makiem jednej osoby, a jego prośba o zgodę nie jest plikiem.
  @Test func wspolnyKomputer() throws {
    func talk(_ items: [[String: Any]], computer: Bool = true) throws -> PersonThread {
      var t = try thread(items)
      t.person = .init(slug: "studio-box", name: "studio-box", device: "studio-box", computer: computer)
      return PersonThread(t, now: now)
    }
    func line(_ state: String, _ more: [String: Any] = [:]) throws -> String? { try talk([item("q1", "question", mine: true, "Hi", state, more)]).bubbles[0].line }
    #expect(try line("delivered") == "On studio-box" && line("approved", ["hold": "silent"]) == "modularOS isn't answering on studio-box. It goes out as soon as it does.")
    #expect(try line("approved", ["hold": "old", "why": "It needs an update."]) == "It needs an update." && line("approved", ["hold": "old"]) == "studio-box needs modularOS 3.4.0 to get this.")
    for flagged in [true, false] {
      let b = try talk([item("f1", "file", mine: false, WspolnyKomputerTests.request, "waiting", flagged ? ["computer": true] : [:])], computer: !flagged).bubbles[0]
      #expect(!b.file && b.text == WspolnyKomputerTests.request && b.line == "Waiting for your OK" && b.action == .superagent("f1") && b.action?.title == "Open")
    }
    let file = try talk([item("f1", "file", mine: false, "a.pdf", "received", ["path": "/x/a.pdf"])])
    #expect(file.computer && file.bubbles[0].file && file.bubbles[0].place == "In modularos-received")
  }

  @Test func plikiPrzyOdpowiedzi() throws {
    let b = PersonThread(try thread([item("answer-q1", "answer", mine: false, "Here it is.", "answered", ["re": "q1", "files": ["/in/q1/attachment.zip"]])]), now: now).bubbles
    #expect(b.map(\.text) == ["Here it is.", "attachment.zip"] && b[1].file && b[1].path == "/in/q1/attachment.zip" && !b[1].mine)
  }

  /// Czeka kilka pytań: pole mówi, na które idzie odpowiedź; przy jednym nic nie dopowiada.
  @Test func poczatekPytaniaGdyJestIchKilka() throws {
    let one = item("q1", "question", mine: false, "**How many** come\non Friday?", "waiting"), two = item("q2", "question", mine: false, "Badges?", "waiting")
    #expect(try thread([one]).quote == nil)
    let t = try thread([one, two])
    #expect(t.quote?.hasPrefix("How many come") == true && t.open.map(\.id) == ["q1", "q2"])
  }

  /// Dymek pokazuje tekst bez samych znaków formatowania, a adresy http i https są linkami.
  @Test(arguments: [
    ("**Yes**, see [poster](https://example.com/p) or https://modularos.ai/film.", "Yes, see poster or https://modularos.ai/film.", ["poster|https://example.com/p", "https://modularos.ai/film|https://modularos.ai/film"]),
    ("## Plan\n1. `npm test`\n```sh\nls\n```", "Plan\n1. npm test\nls", []),
    ("2**3**4, a_b_c, **/*.js and #1 stay", "2**3**4, a_b_c, **/*.js and #1 stay", []),
    ("write to a@b.pl or ftp://x.pl/a", "write to a@b.pl or ftp://x.pl/a", []),
    ("[https://bank.pl](https://evil.com/x)", "https://evil.com/x", ["https://evil.com/x|https://evil.com/x"]),
    ("🦉 **[a](https://x.pl/a)** 🦉", "🦉 a 🦉", ["a|https://x.pl/a"]), ("**", "**", []),
  ]) func linkiIZnaki(_ raw: String, _ shown: String, _ links: [String]) throws {
    let b = PersonThread(try thread([item("q1", "question", mine: false, raw, "answered")]), now: now).bubbles[0]
    #expect(b.text == shown)
    #expect(b.links.map { (b.text as NSString).substring(with: $0.range) + "|" + $0.url.absoluteString } == links)
  }

  /// Dymek od razu, prawdziwa treść po wysłaniu, zdanie po 2 minutach; tekst nie ginie po cichu.
  @Test func slowaWDrodze() throws {
    var p = ThreadPending(slug: "alex-w", id: "s1", text: "Ready?", at: now.addingTimeInterval(-10))
    let empty = try thread([])
    func last(_ t: EngineThread, _ at: Date = now) -> ThreadBubble? { PersonThread(t, pending: [p], now: at).bubbles.last }
    #expect(last(empty)?.line == "Sending…" && last(empty)?.mine == true && last(empty)?.action == nil && !p.settled(by: empty))
    let late = last(empty, now.addingTimeInterval(111))
    #expect(late?.line == "Your superagent hasn't sent it yet." && late?.action == .superagent(nil))
    p.word = "I need to know which file you mean."
    #expect(last(empty)?.line == p.word && last(empty)?.action == .superagent(nil))
    // Silnik trzyma słowa sam: jeden dymek, także bez wpisu aplikacji (po restarcie).
    let held = try thread([item("s1", "question", mine: true, "Ready?", "sending", ago: 200, ["said": "s1"])])
    #expect(PersonThread(held, pending: [p], now: now).bubbles.count == 1 && last(held)?.line == p.word && !p.settled(by: held))
    #expect(PersonThread(held, now: now).bubbles[0].line == PersonThread.late)
    let sent = try thread([item("q9", "question", mine: true, "Ready? The 3.3 one.", "approved", ["said": "s1"])])
    #expect(p.settled(by: sent))
    #expect(PersonThread(empty, pending: [ThreadPending(slug: "tom", id: "s2", text: "Hi", at: now)], now: now).bubbles.isEmpty, "cudza rozmowa")
  }

  /// Silnik zapisuje słowa, zanim odpowie na `app say`: ten sam tekst nie stoi dwa razy.
  @Test func jedenDymekZanimSilnikOdpowie() throws {
    let p = ThreadPending(slug: "alex-w", id: "tymczasowy", text: "Tea?", at: now)
    let held = try thread([item("s1", "question", mine: true, "Tea?", "sending", ago: 1, ["said": "s1"])])
    #expect(PersonThread(held, pending: [p], now: now).bubbles.map(\.id) == ["s1"])
    #expect(PersonThread(held, pending: [p, ThreadPending(slug: "alex-w", id: "s2", text: "Cake?", at: now)], now: now).bubbles.map(\.text) == ["Tea?", "Cake?"])
  }

  /// Rozmowa superagenta sprzed aktualizacji wysyła bez `said`: po wysłanym pytaniu nic już nie zachęca do drugiego.
  @Test func pytanieBezSaidTezZalatwia() throws {
    let p = ThreadPending(slug: "alex-w", id: "s1", text: "Lunch?", at: now.addingTimeInterval(-100))
    #expect(p.settled(by: try thread([item("q9", "question", mine: true, "Lunch at one?", "delivered", ago: 50)])))
    #expect(!p.settled(by: try thread([item("q8", "question", mine: true, "Earlier", "delivered", ago: 200)])))
    #expect(!p.settled(by: try thread([item("s1", "question", mine: true, "Lunch?", "sending", ago: 99, ["said": "s1"]), item("q9", "question", mine: true, "Other", "delivered", ago: 50)])), "silnik jeszcze trzyma słowa")
  }

  @Test func prosbaOSzkic() throws {
    let q = item("q1", "question", mine: false, "Go?", "waiting"), old = q.merging(["draft": "No."]) { $1 }
    let wish = ThreadPending(slug: "alex-w", id: "s1", text: "", at: now, re: "q1"), again = ThreadPending(slug: "alex-w", id: "s1", text: "No.", at: now, re: "q1")
    let (bare, drafted, newer, gone) = (try thread([q]), try thread([old]), try thread([q.merging(["draft": "Yes."]) { $1 }]), try thread([]))
    #expect(!wish.settled(by: bare) && wish.settled(by: drafted) && !again.settled(by: drafted) && again.settled(by: newer) && wish.settled(by: gone))
    #expect(PersonThread(try thread([q]), pending: [wish], now: now).bubbles.count == 1, "prośba o szkic nie jest wiadomością")
  }
}

@Suite struct RozmowaSowyTests {
  @Test func starszySilnikBezZmian() throws {
    let s = try state(["waiting": [asks("a1", "ann")], "sent": [["id": "o1", "kind": "question", "to": ["slug": "tom", "name": "Tom"], "text": "Hi", "state": "delivered"]]])
    #expect(s.recent == nil && EngineRows.owls(s, expanded: true, quietMs: nil, now: now) == nil)
    #expect(EngineRows.rows(s).count == 2 && EngineRows.rows(s).allSatisfy { $0.slug == nil } && EngineRows.mark(s)?.questionId == "a1")
  }

  /// Spoczynek: tylko ten, kto czeka. Najechanie: osoby z wymianą krótszą niż „Quiet after”, najwyżej trzy.
  @Test func spoczynekINajechanie() throws {
    let s = try state(["recent": [near("ann", ago: 60, unread: true), near("tom", ago: 600), near("eve", ago: 7000), near("joe", ago: 8000), near("sam", ago: 9000)],
                       "waiting": [asks("a1", "joe"), asks("f1", "joe", kind: "file")]])
    let rest = try #require(EngineRows.owls(s, expanded: false, quietMs: nil, now: now))
    #expect(rest.map(\.peerId) == ["joe"] && rest[0].count == 2 && rest[0].questionId == "a1" && !rest[0].green)
    let all = try #require(EngineRows.owls(s, expanded: true, quietMs: nil, now: now))
    #expect(all.map(\.peerId) == ["joe", "ann", "tom"], "czekający pierwszy, najwyżej trzy")
    #expect(all[1].green && all[1].count == 0 && all[1].spoken == "Ann, new answer" && all[2].spoken == "Tom")
    #expect(EngineRows.owls(s, expanded: true, quietMs: 900_000, now: now)?.map(\.peerId) == ["joe", "ann", "tom"])
    #expect(EngineRows.owls(s, expanded: true, quietMs: 300_000, now: now)?.map(\.peerId) == ["joe", "ann"])
    #expect(EngineRows.owls(s, expanded: true, quietMs: nil, held: ["tom", "ann"], now: now)?.map(\.peerId) == ["tom", "ann", "joe"], "sowa nie ucieka spod kursora")
    let late = try state(["recent": [near("ann", ago: 5 * 3600, unread: true), near("tom", ago: 5 * 3600)]])
    #expect(EngineRows.owls(late, expanded: true, quietMs: 4 * 3_600_000, now: now)?.map(\.peerId) == ["ann"], "nieprzeczytana odpowiedź nie znika po „Quiet after”")
    #expect(EngineRows.owls(late, expanded: false, quietMs: nil, now: now) == [])
    #expect(EngineRows.owls(try state(["recent": [Any]()]), expanded: true, quietMs: nil, now: now) == [], "bez pustych sów")
  }

  /// Lista: tylko to, co czeka na człowieka albo nie doszło; klik prowadzi do rozmowy.
  @Test func wierszeLudzi() throws {
    let to: [String: Any] = ["slug": "tom", "name": "Tom Reed"]
    func sent(_ id: String, _ state: String) -> [String: Any] { ["id": id, "kind": "question", "to": to, "text": "Hi \(id)", "state": state, "canResend": state == "undelivered"] }
    let s = try state(["recent": [near("tom", ago: 60)], "waiting": [asks("a1", "ann")], "sent": [sent("o1", "delivered"), sent("o2", "answered"), sent("o3", "undelivered"), sent("o4", "approved")]])
    #expect(EngineRows.rows(s).map(\.slug) == ["ann", "tom"] && EngineRows.rows(s).last?.item == "o3")
  }
}

@Suite struct RozmowaPoleTests {
  private func open(asks: String? = nil, draft: String? = nil) -> WidgetPlus {
    var p = WidgetPlus()
    _ = p.toggle(alex(asks.map { [$0] } ?? [], draft: draft))
    return p
  }
  private func alex(_ open: [String], draft: String? = nil) -> WidgetPlusPerson { WidgetPlusPerson(slug: "alex-w", first: "Alex", open: open, draft: draft) }
  private static let settled = "That question is already settled. Clear this to write something new."
  private static let own = "Alex asked you something. This still goes out as your own question."

  // MARK: tekst nie zmienia adresata ani znaczenia

  /// Człowiek pyta, a w tym czasie ta osoba pyta jego: jego słowa dalej są pytaniem, nie odpowiedzią.
  @Test func wlasnePytanieZostajePytaniem() {
    var p = open()
    p.type("Ask him politely if he can pay today")
    p.update(person: alex(["q1"]))
    #expect(p.sentence == Self.own && p.answers == nil && !p.showsDraft && p.primaryEnabled)
    #expect(p.askDraft().isEmpty, "te słowa nie są wskazówką do odpowiedzi")
    p.type("Ask him politely if he can pay today, he is late")
    #expect(p.sentence == Self.own, "zdanie stoi, dopóki stoi tekst")
    #expect(p.send().last == .askPerson(token: 2, slug: "alex-w", text: "Ask him politely if he can pay today, he is late"))
    _ = p.sent(token: 2, .running(id: "s1"))
    #expect(p.answers == "q1" && p.showsDraft && p.sentence == nil, "puste pole czeka na odpowiedź")
    p.type("At noon.")
    #expect(p.send().last == .answerPerson(token: 3, question: "q1", text: "At noon."))
  }

  /// Pytanie rozstrzygnięto gdzie indziej: odpowiedź nie idzie ani na następne, ani jako nowe pytanie.
  @Test(arguments: [["q2"], []]) func odpowiedzNaRozstrzygnieteNieIdzieNigdzie(_ left: [String]) {
    var p = open(asks: "q1")
    p.type("Yes, go ahead.")
    p.update(person: alex(["q1", "q2"]))
    #expect(p.sentence == nil && p.answers == "q1", "nowe pytanie niczego tu nie zmienia")
    p.update(person: alex(left))
    #expect(p.sentence == Self.settled && p.answers == nil && !p.primaryEnabled && !p.showsDraft && p.draft == "Yes, go ahead.")
    #expect(p.send().isEmpty && p.submit().isEmpty && p.askDraft().isEmpty && p.phase == .compose, "także drugi klik i Enter")
    p.type("Yes, go ahead")
    #expect(p.send().isEmpty)
    p.type("")
    p.type("New words")
    #expect(p.sentence == nil && p.answers == left.first)
    #expect(p.send().last == (left.first.map { .answerPerson(token: 2, question: $0, text: "New words") } ?? .askPerson(token: 2, slug: "alex-w", text: "New words")))
  }

  /// Szkic „Yes.” na „Is lunch at one?” nie odpowie na „Delete the backups?”.
  @Test func nietknietySzkicZnikaZeSwoimPytaniem() {
    var p = open(asks: "q1", draft: "Yes.")
    #expect(p.draft == "Yes." && p.holdsDraft && p.answers == "q1")
    p.update(person: alex(["q2"]))
    #expect(p.draft.isEmpty && p.send().isEmpty)
    p = open(asks: "q1", draft: "Yes.")
    p.type("Yes!")
    #expect(!p.holdsDraft)
    p.update(person: alex(["q2"]))
    #expect(p.draft == "Yes!" && p.sentence == Self.settled && p.send().isEmpty, "poprawiony tekst człowieka zostaje, ale nie wychodzi")
  }

  /// Odmowa oddaje tekst razem z jego przeznaczeniem, a zdanie o niej nie zasłania zmiany.
  @Test func odmowaNieZmieniaPrzeznaczenia() {
    var p = open(asks: "q1")
    p.type("Yes.")
    _ = p.send()
    p.update(person: alex(["q2"]))
    _ = p.sent(token: 2, .refused(SuperagentSay.settled))
    #expect(p.draft == "Yes." && p.sentence == SuperagentSay.settled)
    p.update(person: alex(["q2"]))
    #expect(p.sentence == Self.settled && p.send().isEmpty)
  }

  /// Niewysłany tekst czeka przy swojej osobie, razem z tym, dokąd był pisany.
  @Test func niewyslanyTekstWracaDoTejSamejOsoby() {
    var p = open(asks: "q1")
    p.type("Yes, but")
    _ = p.toggle(WidgetPlusPerson(slug: "ann", first: "Ann", open: ["a1"]))
    #expect(p.draft.isEmpty && p.answers == "a1", "u kogoś innego pole jest puste")
    p.type("Hi Ann")
    _ = p.cancel()
    _ = p.toggle(.superagent)
    #expect(p.draft.isEmpty)
    _ = p.toggle(alex(["q1"]))
    #expect(p.draft == "Yes, but" && p.answers == "q1")
    _ = p.toggle(alex(["q1"]))
    _ = p.toggle(alex(["q2"]))
    #expect(p.draft == "Yes, but" && p.sentence == Self.settled && p.send().isEmpty, "po powrocie też nie idzie na inne pytanie")
    p.type("")
    _ = p.cancel()
    _ = p.toggle(alex(["q2"], draft: "Szkic"))
    #expect(p.draft == "Szkic", "wyczyszczone nie wraca")
    _ = p.cancel()
    _ = p.toggle(alex([]))
    #expect(p.draft.isEmpty, "szkic superagenta nie jest tekstem człowieka")
  }

  /// Szkic przyszedł, gdy człowiek pisał: wyczyszczone pole go pokazuje, raz.
  @Test func szkicWchodziPoWyczyszczeniuPola() {
    var p = open(asks: "q1")
    p.type("hm")
    p.update(person: alex(["q1"], draft: "Go at noon."))
    #expect(p.draft == "hm" && p.showsDraft && !p.holdsDraft)
    p.type("")
    #expect(p.draft == "Go at noon." && p.holdsDraft && p.answers == "q1")
    p.type("")
    #expect(p.draft.isEmpty)
  }

  // MARK: tekst, który sam stanął w polu

  /// Podwójny „Send”: pierwszy klik wysyła odpowiedź, a drugi trafia w szkic do następnego pytania, którego nikt nie czytał.
  @Test func drugiKlikNieWysylaNastepnegoSzkicu() throws {
    var p = open(asks: "q1", draft: "Yes.")
    #expect(p.send().isEmpty && p.submit().isEmpty && !p.primaryEnabled, "dopiero co stanął")
    p.seen(try #require(p.unseen))
    #expect(p.primaryEnabled && p.send().last == .answerPerson(token: 2, question: "q1", text: "Yes."))
    _ = p.sent(token: 2, .running(id: "q1"))
    p.update(person: alex(["q2"], draft: "Delete them all."))
    let n = try #require(p.unseen)
    #expect(p.draft == "Delete them all." && p.send().isEmpty && p.submit().isEmpty && p.phase == .compose)
    p.seen(n - 1)
    #expect(p.send().isEmpty, "czas poprzedniego szkicu nie odblokowuje nowego")
    p.seen(n)
    #expect(p.send().last == .answerPerson(token: 3, question: "q2", text: "Delete them all."))
    p = open(asks: "q1", draft: "Yes.")
    p.type("Yes!")
    #expect(!p.send().isEmpty, "poprawiony tekst człowiek widział")
    p = open(asks: "q1", draft: "Yes.")
    p.seen(try #require(p.unseen))
    p.update(person: alex(["q2"], draft: "Yes."))
    #expect(p.draft == "Yes." && p.answers == "q2" && p.send().isEmpty, "podmiana pod kursorem, choćby na te same słowa")
  }

  /// Szkic przyszedł, gdy człowiek pisał własne pytanie: po jego wysłaniu staje w pustym polu, choć nic nowego nie przyszło.
  @Test func szkicStajePoWyslaniuWlasnegoPytania() {
    var p = open(), him = alex(["q1"], draft: "At noon.")
    p.type("Where are you?")
    p.update(person: him)
    #expect(p.draft == "Where are you?")
    _ = p.send()
    _ = p.sent(token: 2, .running(id: "s1"))
    p.update(person: him)
    #expect(p.draft == "At noon." && p.holdsDraft && p.answers == "q1")
    p.type("")
    him.note = "x"
    p.update(person: him)
    #expect(p.draft.isEmpty)
  }

  /// „Draft it” bez szkicu: wskazówki wracają z powodem, raz, a spóźniony szkic wchodzi na ich miejsce, dopóki są nietknięte.
  @Test func wskazowkiWracajaDoPola() {
    func him(_ hint: String?, draft: String? = nil) -> WidgetPlusPerson {
      WidgetPlusPerson(slug: "alex-w", first: "Alex", open: ["q1"], draft: draft, note: hint == nil ? nil : "late", hint: hint)
    }
    var p = open(asks: "q1")
    p.type("about forty, ask Eve")
    #expect(p.askDraft().last == .draftAnswer(token: 2, slug: "alex-w", question: "q1", text: "about forty, ask Eve"))
    _ = p.sent(token: 2, .running(id: "s1"))
    p.update(person: him("about forty, ask Eve"))
    #expect(p.draft == "about forty, ask Eve" && p.sentence == "late" && !p.holdsDraft && p.send().isEmpty, "notatki nie wychodzą drugim kliknięciem")
    p.update(person: him(nil, draft: "About forty."))
    #expect(p.draft == "About forty." && p.holdsDraft)

    p = open(asks: "q1")
    p.update(person: him("about forty"))
    p.type("about forty!")
    p.update(person: him(nil, draft: "About forty."))
    #expect(p.draft == "about forty!", "poprawione zostają")
    p.type("")
    #expect(p.draft == "About forty.")
    p = open(asks: "q1")
    p.update(person: him("about forty"))
    p.type("")
    p.update(person: him("about forty"))
    #expect(p.draft.isEmpty, "wyczyszczone nie wracają")
  }

  @Test func pytanieDoOsoby() {
    var p = open()
    #expect(p.open && p.placeholder == "Ask Alex…" && p.primary == .send && !p.primaryEnabled && !p.showsDraft)
    #expect(p.submit().isEmpty && p.send().isEmpty, "puste pole nic nie robi")
    p.type(" Ready? ")
    #expect(p.submit().last == .askPerson(token: 2, slug: "alex-w", text: "Ready?") && p.draft.isEmpty && p.phase == .starting)
    #expect(p.sent(token: 2, .running(id: "s1")) == [.log("plus.sent")] && p.open && p.phase == .compose && p.sentence == nil, "rozmowa zostaje, dymek mówi resztę")
    p.type("Again")
    _ = p.send()
    _ = p.sent(token: 3, .refused(SuperagentSay.tooMany))
    #expect(p.draft == "Again" && p.sentence == SuperagentSay.tooMany, "odmowa oddaje tekst")
    p.type(String(repeating: "x", count: SuperagentSay.maxText + 1))
    #expect(p.send().isEmpty && p.sentence == SuperagentSay.tooLong)
  }

  @Test func odpowiedzISzkic() {
    var p = open(asks: "q1")
    #expect(p.placeholder == "Answer Alex…" && p.showsDraft)
    #expect(p.askDraft().last == .draftAnswer(token: 2, slug: "alex-w", question: "q1", text: "") && p.person?.drafting == true)
    _ = p.sent(token: 2, .running(id: "s1"))
    p.update(person: WidgetPlusPerson(slug: "alex-w", first: "Alex", open: ["q1"], drafting: true))
    #expect(p.askDraft().isEmpty, "jedna prośba naraz")
    p.update(person: WidgetPlusPerson(slug: "alex-w", first: "Alex", open: ["q1"], draft: "Yes, at noon."))
    #expect(p.draft == "Yes, at noon." && p.phase == .compose, "szkic stoi w polu i sam nie wychodzi")
    p.type("")
    p.update(person: WidgetPlusPerson(slug: "alex-w", first: "Alex", open: ["q1"], draft: "Yes, at noon.", note: "x"))
    #expect(p.draft.isEmpty, "wyczyszczony szkic nie wraca")
    p.type("At one.")
    p.update(person: WidgetPlusPerson(slug: "alex-w", first: "Alex", open: ["q1"], draft: "Nowszy"))
    #expect(p.draft == "At one.", "tekstu człowieka szkic nie zastępuje")
    #expect(p.send().last == .answerPerson(token: 3, question: "q1", text: "At one."))
    _ = p.sent(token: 3, .refused("x"))
    p.type(String(repeating: "x", count: SuperagentSay.maxAnswer))
    #expect(p.askDraft().isEmpty && p.sentence == SuperagentSay.tooLong, "do superagenta mniej niż do osoby")
    p.type(String(repeating: "x", count: SuperagentSay.maxAnswer + 1))
    #expect(p.send().isEmpty && p.sentence == SuperagentSay.answerTooLong)
    p.type(String(repeating: "x", count: SuperagentSay.maxAnswer))
    #expect(!p.send().isEmpty)
  }

  @Test func przelaczanie() {
    var p = open()
    p.type("Do Alexa")
    _ = p.toggle(WidgetPlusPerson(slug: "ann", first: "Ann"))
    #expect(p.person?.slug == "ann" && p.draft.isEmpty, "tekst do kogoś innego nie przechodzi")
    _ = p.linkLost()
    #expect(p.open, "rozmowa z osobą nie potrzebuje usługi agentów")
    _ = p.toggle(.superagent)
    #expect(p.open && p.person == nil && p.placeholder == WidgetPlusCopy.placeholderSuperagent, "„+” daje zwykłe pole")
    _ = p.toggle(WidgetPlusPerson(slug: "ann", first: "Ann"))
    _ = p.toggle(WidgetPlusPerson(slug: "ann", first: "Ann"))
    #expect(!p.open, "drugi klik w tę samą sowę zamyka")
  }
}

@Suite struct RozmowaPoleceniaTests {
  private final class Zapis: @unchecked Sendable { var calls: [([String], String?)] = [] }

  /// Polecenie silnika na niby: plik jest, odpowiada `reply`.
  private func engine(_ z: Zapis, _ reply: String) throws -> (EngineCommands, String) {
    let h = "/private/tmp/mo-engine-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: h + "/.local/bin", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: h + "/.local/bin/modularos", contents: Data("#!/bin/bash\n# silnik\n".utf8), attributes: [.posixPermissions: 0o755])
    return (EngineCommands(home: h, runner: { _, args, input in z.calls.append((args, input.map { String(decoding: $0, as: UTF8.self) })); return Data(reply.utf8) }), h)
  }

  private func say(_ c: EngineCommands, _ text: String, re: String? = nil) async -> (SuperagentSay, String?, String?) {
    await withCheckedContinuation { k in c.say(text, to: "alex-w", re: re) { k.resume(returning: ($0, $1, $2)) } }
  }

  @Test func argumentyITekstPrzezStdin() async throws {
    let z = Zapis(), (c, h) = try engine(z, #"{"ok":true,"to":"background","id":"s1"}"#)
    defer { try? FileManager.default.removeItem(atPath: h) }
    let r = await say(c, "$(whoami)")
    #expect(r.0 == .running(id: "s1") && r.1 == "s1" && r.2 == nil, "ruszył w tle: jego zdanie wróci tak samo")
    _ = await say(c, "", re: "q1")
    let a: EngineCommands.Reply = await withCheckedContinuation { k in c.answer("q1", "Yes\nnow") { k.resume(returning: $0) } }
    let t: EngineThread? = await withCheckedContinuation { k in c.thread("alex-w", read: true) { k.resume(returning: $0) } }
    #expect(a == .ok && t == nil)
    #expect(z.calls.map(\.0) == [["app", "say", "--from", "person", "--to", "alex-w"], ["app", "say", "--from", "person", "--to", "alex-w", "--re", "q1"],
                                 ["app", "answer", "q1"], ["app", "thread", "alex-w", "--read"]])
    #expect(z.calls.map(\.1) == ["$(whoami)", "", "Yes\nnow", nil])
    let bad: EngineThread? = await withCheckedContinuation { k in c.thread("--help", read: true) { k.resume(returning: $0) } }
    #expect(bad == nil && z.calls.count == 4, "dziwny identyfikator nie rusza polecenia")
  }

  @Test func powodOknaIOdmowaZeZdaniem() async throws {
    let z = Zapis(), (c, h) = try engine(z, #"{"ok":true,"to":"new","id":"s1","why":"Claude Code isn't signed in."}"#), (no, h2) = try engine(z, #"{"ok":false,"error":"not-sent","note":"the text is empty"}"#)
    defer { for x in [h, h2] { try? FileManager.default.removeItem(atPath: x) } }
    let r = await say(c, "Hi")
    #expect(r.0 == .new && r.1 == "s1" && r.2 == "Claude Code isn't signed in.")
    let a: EngineCommands.Reply = await withCheckedContinuation { k in no.answer("q1", " ") { k.resume(returning: $0) } }
    #expect(a == .refused("the text is empty"))
  }
}

@Suite struct KropkaSuperagentaTests {
  private func agent(_ id: String, _ group: String, sid: String) -> WidgetAgent {
    var a = WidgetAgent(id: id, name: id, group: group, lastActive: 900_000, inPlugin: true)
    a.sessionId = sid
    return a
  }
  private func snapshot(_ group: String) -> AgentsSnapshot {
    var s = AgentsSnapshot(now: 1_000_000, agents: [agent("sup", group, sid: "SUPER"), agent("deck", "working", sid: "D")])
    s.mine = WidgetMine(visible: ["sup", "deck"], others: [])
    return s
  }

  @Test func bezDrugiejKropkiIWiersza() {
    let s = snapshot("working")
    #expect(s.withSuperagent(nil) == s && s.withSuperagent("INNA") == s, "bez kropki lista bez zmian")
    let quiet = s.withSuperagent("SUPER")
    #expect(quiet.agents.map(\.id) == ["deck"] && quiet.mine?.visible == ["deck"] && !s.superagentWaits("SUPER"))
    let waits = snapshot("needs")
    #expect(waits.superagentWaits("SUPER") && !waits.superagentWaits(nil))
    let m = WidgetModel(snapshot: waits.withSuperagent("SUPER"))
    let v = WidgetViewState.make(model: m, reason: .hover, flow: AlarmFlow(), link: .up)
    #expect(v.body?.lines?.lines.map(\.name) == ["Superagent", "deck"], "gdy czeka na człowieka, ma wiersz")
    // Kropki liczy usługa (`groups`): superagent znika z nich i cicho, i gdy czeka; wspólna grupa zostaje.
    for var s in [snapshot("working"), snapshot("needs")] {
      s.groups = WidgetGroupsState(source: .projects, items: [["sup"], ["deck"], ["sup", "deck"]].map { WidgetGroup(id: $0.joined(), kind: .project, agents: $0) })
      #expect(s.withSuperagent("SUPER").groups?.items.map(\.id) == ["deck", "supdeck"])
    }
  }

  @Test func pierwszaZLewej() {
    let v = WidgetViewState.make(model: WidgetModel(snapshot: snapshot("working").withSuperagent("SUPER")), reason: nil, flow: AlarmFlow(), link: .up)
    let on = v.withSuperagent(.blue).withPlus(true, visible: true)
    let dots = on.sides.followOnLeft ? on.right : on.left
    let first = dots.first { if case .plus = $0 { return false }; return true }
    #expect(first == .tab(id: SuperagentDot.id, name: "Superagent", hue: .blue, dimmed: false))
    #expect(on.rightWing + on.leftWing > v.rightWing + v.leftWing && v.withSuperagent(nil) == v)
    #expect(WidgetDotTarget.followId(dotId: SuperagentDot.id, groups: nil) == nil, "kropki superagenta nie da się przypiąć")
    #expect(v.withSuperagent(.blue, hovered: true).tabHover?.name == "Superagent")
  }
}
