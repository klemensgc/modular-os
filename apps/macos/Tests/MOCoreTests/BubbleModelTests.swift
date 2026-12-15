// Dymek widgetu (WP-DESKTOP DT-11; K0-84) po WP-SUPERAGENT-CC §16.2 (A-T5): mikrofon widżetu pisze do sesji dnia
// Superagenta — „Sent to your Superagent.”, potem pierwsza linia `lastReply` w dymku i na głos (raz, tylko odpowiedź
// późniejsza niż wysłanie); odmowa trasy jednym zdaniem; stany błędu po angielsku; wynik bez karty pomijany. Plan
// Glauki (`/api/commander/plan`) i jego karty nie mają już nadawcy w aplikacji (§16.3).
import Foundation
import Testing
@testable import MOCore

private func view(_ reply: String?, at: Double?) -> SuperagentSessionView {
  SuperagentSessionView(day: "d", sid: "s", live: true, state: .idle, mode: "default", lastReply: reply, lastReplyAt: at)
}

struct BubbleModelTests {
  @Test func glosDoSesjiPotemOdpowiedzRazNaGlos() {
    var m = BubbleModel()
    m.asking(now: 0, text: "what is on today")
    _ = m.superagentSent(now: 1, at: 1_000)
    #expect(m.state?.text == SuperagentSessionCopy.sent + "." && m.superagentSentAt == 1_000)
    // Odpowiedź sprzed wysłania i pusta: nic.
    #expect(m.superagentReply(view("old", at: 900), now: 2).isEmpty)
    #expect(m.superagentReply(view("   ", at: 1_200), now: 2).isEmpty)
    #expect(m.superagentReply(nil, now: 2).isEmpty)
    let fx = m.superagentReply(view("Two agents are working.\nDetails in the window.", at: 1_500), now: 3)
    #expect(fx.contains { if case let .speak(t) = $0 { return t.hasPrefix("Two agents are working.") }; return false }, "\(fx)")
    #expect(m.state?.tone == .reply && m.superagentSentAt == nil)
    // Raz na wysłanie: kolejna migawka z tą samą albo nowszą odpowiedzią niczego nie czyta.
    #expect(m.superagentReply(view("Later.", at: 2_000), now: 4).isEmpty)
  }

  @Test func wyslanieBezChwiliNieCzeka() {
    var m = BubbleModel()
    _ = m.superagentSent(now: 1)
    #expect(m.superagentSentAt == nil)
    #expect(m.superagentReply(view("Hi.", at: 5_000), now: 2).isEmpty)
  }

  @Test func odmowaTrasyJednymZdaniem() {
    var m = BubbleModel()
    _ = m.superagentFailed(.noClaude, now: 0)
    #expect(m.state?.text == NeedsClaude.glaukaNothingSent && m.superagentSentAt == nil)
  }

  @Test func bledyPlanuPoAngielsku() {
    let cases: [(CommanderFailure, String)] = [
      (.busy, "Glauka is still answering. Try again in a moment."),
      (.unavailable, "Glauka isn't available right now."),
      (.unreachable, "The board isn't running."),
      (.timeout, "The board didn't answer in time."),
      (.tooLong(max: 4000), "Too long for Glauka (max 4000 characters)."),
      (.forbidden, "modularOS can't talk to the board. Update the app."),
      (.status(500), "Glauka couldn't answer. Nothing was done."),
    ]
    for (f, text) in cases {
      var m = BubbleModel()
      m.asking(now: 0)
      let e = m.planFailed(f, now: 1)
      #expect(m.state?.text == text && m.state?.tone == .error, "\(f)")
      #expect(!e.contains { if case .speak = $0 { return true }; return false })   // błędy nie są czytane
      #expect(text.unicodeScalars.allSatisfy { $0.isASCII })
    }
  }

  @Test func wynikBezKartyPomijany() {
    var m = BubbleModel()
    #expect(m.sent(.failure(.expired), now: 0) == [])
    #expect(m.spawned(.failure(.unavailable), now: 0) == [])
    #expect(m.undone(.failure(.tooLate), now: 0) == [])
    #expect(m.tapUndo(now: 0) == [])
    #expect(m.tapConfirm(now: 0) == [])
    #expect(m.state == nil)
  }

  @Test func dismissChowa() {
    var m = BubbleModel()
    _ = m.superagentSent(now: 0, at: 10)
    m.dismiss()
    #expect(m.state == nil && !m.needsTick)
  }
}
