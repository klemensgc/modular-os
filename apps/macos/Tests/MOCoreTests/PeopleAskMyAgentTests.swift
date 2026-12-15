// „Ask my agent” w polu People (WP-SUPERAGENT-CC §1.2, §10.1): tekst z pola idzie trasą sesji dnia z `from: "people"`
// i `peerId`, pole czyści się wyłącznie po przyjęciu przez sesję, przy `busy`/`needs-you` tekst zostaje i stoi „Your
// Superagent is busy · Open”. Enter w polu wysyła wiadomość do osoby, nigdy „Ask my agent” (P-3 A). Atrapa trasy bez sieci; nic nie startuje.
import Foundation
import Testing
@testable import MOCore

private let nora = "peer_0000000000000001"
private let t0: Double = 1_800_000_000_000

@MainActor @Suite struct PeopleAskMyAgentTests {
  private func body(_ p: SessionPoster, _ i: Int = 0) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: p.calls[i].body) as? [String: Any])
  }

  @Test func przyjetyTekstCzyscPoleIZdanieZnikaPo5s() throws {
    let p = SessionPoster(status: 200, body: ["ok": true, "result": "sent"])
    var now = t0
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { now })
    var cleared = 0
    a.ask(text: "  check the billing export  ", peerId: nora) { cleared += 1 }
    #expect(p.calls.count == 1 && p.calls[0].path == "/api/superagent/session")
    let b = try body(p)
    #expect(b["from"] as? String == "people" && b["text"] as? String == "check the billing export" && b["peerId"] as? String == nora)
    // Nazwa osoby nie wychodzi w poleceniu: prefiks dokłada usługa z `peerId`.
    #expect(Set(b.keys) == ["from", "text", "peerId"])
    #expect(cleared == 1 && !a.busy)
    #expect(a.line(for: nora, now: now)?.text == "Sent to your Superagent" && a.line(for: nora, now: now)?.open == true)
    #expect(a.line(for: "peer_other", now: now) == nil)
    now += 5_001
    #expect(a.line(for: nora, now: now) == nil)
  }

  @Test func zajetySuperagentZostawiaTekstIOpen() {
    for code in ["busy", "needs-you"] {
      let p = SessionPoster(status: 409, body: ["ok": false, "error": code])
      let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
      var cleared = 0
      a.ask(text: "check it", peerId: nora) { cleared += 1 }
      #expect(cleared == 0)
      let l = a.line(for: nora, now: t0 + 60_000)
      #expect(l?.text == "Your Superagent is busy" && l?.open == true && l?.until == nil)
    }
    // Inne odmowy też zostawiają tekst.
    for (status, code) in [(409, "unsafe-mode"), (409, "no-claude"), (429, "rate-limit"), (501, "superagent-session-unavailable"),
                           (502, "host-error")] {
      let p = SessionPoster(status: status, body: ["ok": false, "error": code])
      let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
      var cleared = 0
      a.ask(text: "check it", peerId: nora) { cleared += 1 }
      #expect(cleared == 0 && a.line(for: nora, now: t0) != nil)
    }
  }

  @Test func pustyAlboZaDlugiTekstNicNieWysyla() {
    let p = SessionPoster(status: 200, body: ["ok": true, "result": "sent"])
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
    a.ask(text: "   ", peerId: nora) {}
    a.ask(text: String(repeating: "x", count: PeopleCompose.textMax + 1), peerId: nora) {}
    a.ask(text: "ok", peerId: "") {}
    #expect(p.calls.isEmpty)
    let ask = RightPeopleAsk(peerId: nora, name: "Nora", text: String(repeating: "x", count: PeopleCompose.textMax + 1),
                             placeholder: "", editable: true, canAsk: true)
    #expect(!ask.canAskAgent)
  }

  @Test func openToSamaSesjaBezTekstu() throws {
    let p = SessionPoster(status: 200, body: ["ok": true, "result": "focused"])
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
    a.open()
    #expect(try body(p)["from"] as? String == "menu" && (try body(p)).count == 1)
  }

  @Test func pisanieKasujeZdanie() {
    let p = SessionPoster(status: 409, body: ["ok": false, "error": "busy"])
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
    a.ask(text: "check it", peerId: nora) {}
    #expect(a.line != nil)
    a.forget()
    #expect(a.line == nil)
  }

  /// P-3 = A: Enter w polu wysyła wiadomość do osoby (`.ask` = gest „Send”, `ask-person`), nigdy
  /// „Ask my agent” — trasa klawiszy nie ma takiego wyniku, a Enter nie dotyka trasy sesji dnia.
  @Test func enterWPoluWysylaDoOsobyNieDoAgenta() {
    #expect(PeopleCompose.enterSends == true)
    for code: UInt16 in [36, 76] {
      for cmd in [false, true] {
        #expect(RightPeopleKeys.route(keyCode: code, field: true, command: cmd, shift: false, option: false, control: false,
                                      isRepeat: false) == .ask)
        #expect(RightPeopleKeys.route(keyCode: code, field: true, command: cmd, shift: false, option: false, control: false,
                                      isRepeat: true) == .swallow, "powtórzenie nic nie wysyła")
        #expect(RightPeopleKeys.route(keyCode: code, field: true, command: cmd, shift: false, option: false, control: false,
                                      isRepeat: false, composing: true) == .pass, "IME: Enter należy do metody wprowadzania")
      }
    }
    #expect(RightPeopleKeys.route(keyCode: 36, field: true, command: false, shift: false, option: false, control: false,
                                  isRepeat: false, enterSends: false) == .swallow)
    // Spacja w polu to znak, nie „Ask my agent”.
    #expect(RightPeopleKeys.route(keyCode: 49, field: true, command: false, shift: false, option: false, control: false,
                                  isRepeat: false) == .field)
  }
}
