// „Ask my agent” w polu People (WP-SUPERAGENT-CC §1.2, §10.1): tekst z pola idzie trasą sesji dnia z `from: "people"`
// i `peerId`, pole czyści się wyłącznie po przyjęciu przez sesję. Przy `busy`/`needs-you` tekst zostaje.
// Enter w polu wysyła wiadomość do osoby, nigdy „Ask my agent” (P-3 A). Atrapa trasy bez sieci, nic nie startuje.
import Foundation
import Testing
@testable import MOCore

private let nora = "peer_0000000000000001"
private let t0: Double = 1_800_000_000_000

@MainActor @Suite struct PeopleAskMyAgentTests {
  @Test func poznaOdpowiedzNieKasujeKolejnegoSzkicu() {
    final class Delayed: DaemonPoster, @unchecked Sendable {
      var finish: (@Sendable (LocalHTTPResult) -> Void)?
      func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
        finish = completion
      }
    }
    let p = Delayed()
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
    var cleared = false
    a.ask(text: "first", peerId: nora) { cleared = true }
    #expect(a.busy)
    a.forget()
    p.finish?(.response(status: 200, body: Data(#"{"ok":true,"result":"sent"}"#.utf8)))
    // Nowszy szkic zostaje, ale zdanie mówi, że polecenie doszło (bez niego drugi klik wysłałby je drugi raz).
    #expect(!a.busy && !cleared)
    #expect(a.line(for: nora, now: t0)?.text == "Sent to your Superagent")
    // Dalsze pisanie nie zjada potwierdzenia; gaśnie samo po `sentMs`.
    a.forget()
    #expect(a.line(for: nora, now: t0)?.text == "Sent to your Superagent")
    #expect(a.line(for: nora, now: t0 + PeopleCompose.sentMs + 1) == nil)
  }

  /// Odmowa po zmianie pola też zostaje zdaniem (tekst nie zniknął, więc nic nie poszło dwa razy).
  @Test func poznaOdmowaPoZmianiePolaZostajeZdaniem() {
    final class Delayed: DaemonPoster, @unchecked Sendable {
      var finish: (@Sendable (LocalHTTPResult) -> Void)?
      func postJSON(path: String, body: Data, timeoutMs: Int, completion: @escaping @Sendable (LocalHTTPResult) -> Void) {
        finish = completion
      }
    }
    let p = Delayed()
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
    var cleared = false
    a.ask(text: "first", peerId: nora) { cleared = true }
    a.forget()
    p.finish?(.response(status: 409, body: Data(#"{"ok":false,"error":"busy"}"#.utf8)))
    #expect(!cleared && a.line(for: nora, now: t0)?.text == "Your Superagent is busy")
    a.forget()
    #expect(a.line == nil)
  }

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
    for (code, message) in [("busy", "Your Superagent is busy"), ("needs-you", "Not sent. Your agent needs you in Terminal.")] {
      let p = SessionPoster(status: 409, body: ["ok": false, "error": code])
      let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
      var cleared = 0
      a.ask(text: "check it", peerId: nora) { cleared += 1 }
      #expect(cleared == 0)
      let l = a.line(for: nora, now: t0 + 60_000)
      #expect(l?.text == message && l?.open == true && l?.until == nil)
    }
    #expect(!PeopleCompose.line("mode-unknown").open)
    #expect(PeopleCompose.line("unsafe-mode").open)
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

// §19 (2.10.4): „Ask my agent” na karcie wiadomości od osoby: ta sama trasa z `inboxId`, słowa z pola (puste = brak
// pola `text`), pole czyści się tylko po przyjęciu; zdanie należy do wiadomości, nie do wątku.
@MainActor @Suite struct MessageAskMyAgentTests {
  private let msg = "mpt_000000000000000000000001"

  @Test func cialoZInboxIdISlowamiZPola() throws {
    let p = SessionPoster(status: 200, body: ["ok": true, "result": "sent"])
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
    var cleared = 0
    a.ask(message: msg, text: "  what should I answer?  ", peerId: nora) { cleared += 1 }
    let b = try #require(try JSONSerialization.jsonObject(with: p.calls[0].body) as? [String: Any])
    #expect(b["from"] as? String == "people" && b["peerId"] as? String == nora && b["inboxId"] as? String == msg
            && b["text"] as? String == "what should I answer?")
    #expect(Set(b.keys) == ["from", "peerId", "inboxId", "text"], "ani imię, ani treść wiadomości nie wychodzą z aplikacji")
    #expect(cleared == 1)
    #expect(a.line(message: msg, now: t0)?.text == "Sent to your Superagent" && a.line(message: msg, now: t0)?.open == true)
    #expect(a.line(for: nora, now: t0) == nil, "zdanie karty nie staje w polu wątku")
    #expect(a.line(message: msg, now: t0 + 5_001) == nil)
    // Puste pole: bez `text` (słowa domyślne dokłada usługa).
    a.ask(message: msg, text: "   ", peerId: nora) {}
    let e = try #require(try JSONSerialization.jsonObject(with: p.calls[1].body) as? [String: Any])
    #expect(Set(e.keys) == ["from", "peerId", "inboxId"])
  }

  @Test func odmowaZostawiaTekstIMowiCoZrobic() {
    for (status, body, want, open) in [
      (409, ["ok": false, "error": "needs-you", "reason": "draft"] as [String: Any], SuperagentSessionCopy.draftWaiting, true),
      (409, ["ok": false, "error": "needs-you", "reason": "screen-unknown"], SuperagentSessionCopy.screenUnknown, true),
      (409, ["ok": false, "error": "busy"], PeopleCompose.busyLine, true),
      (409, ["ok": false, "error": "message-unknown"], PeopleCompose.messageGoneLine, false),
      (409, ["ok": false, "error": "mode-unknown"], "Not sent. Can’t verify agent mode yet. Try again.", false),
      (409, ["ok": false, "error": "unsafe-mode"], "Not sent. Switch your agent to Default or Plan.", true)] {
      let p = SessionPoster(status: status, body: body)
      let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
      var cleared = 0
      a.ask(message: msg, text: "help", peerId: nora) { cleared += 1 }
      let l = a.line(message: msg, now: t0 + 60_000)
      #expect(cleared == 0 && l?.text == want && l?.open == open && l?.until == nil, "\(body)")
    }
  }

  @Test func zleIdAlboPustaParaNicNieWysyla() {
    let p = SessionPoster(status: 200, body: ["ok": true, "result": "sent"])
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
    for (id, peer) in [("a b", nora), ("", nora), (String(repeating: "x", count: 65), nora), (msg, ""), ("mpt_ü", nora)] {
      a.ask(message: id, text: "x", peerId: peer) {}
    }
    a.ask(message: msg, text: String(repeating: "x", count: PeopleCompose.textMax + 1), peerId: nora) {}
    #expect(p.calls.isEmpty)
  }

  @Test func draftWPoluPeopleTezMowiCoZrobic() {
    let p = SessionPoster(status: 409, body: ["ok": false, "error": "needs-you", "reason": "draft"])
    let a = PeopleAskMyAgent(session: PeopleSuperagentSession(poster: p), clock: { t0 })
    a.ask(text: "check it", peerId: nora) {}
    #expect(a.line(for: nora, now: t0)?.text == SuperagentSessionCopy.draftWaiting)
  }
}
