// Kolejność odpowiedzi na rzeczywistym panelu. Usługa i pęk kluczy pochodzą z AskHarness.
import Foundation
import Testing
@testable import MOCore

@Suite struct MultiplayerAskDraftsTests {
  private let nora = "peer_0000000000000001"

  private func reopen(_ a: AskHarness) {
    a.panel.closed(keepingAskDrafts: true)
    a.panel.opened(refresh: false)
    a.panel.openPerson(nora)
    #expect(a.panel.input.person?.text == "")
  }

  private func startSend(_ a: AskHarness) {
    a.open()
    a.keys("first")
    let preview: [String: Any] = ["previewToken": "token-one", "exact": ["quote": "first"], "masked": ["hits": 0]]
    a.t.ok("POST outbox/preview", ["ok": true, "preview": preview])
    a.panel.press(.enter)
    a.t.held = ["POST outbox/send"]
    a.panel.tap(.cmdEnter)
    #expect(a.sends.count == 1 && a.panel.input.person?.sending == true)
  }

  @Test func odmowaStarejWysylkiNieNadpisujeTekstuZAskAgain() {
    let a = AskHarness()
    startSend(a)
    reopen(a)
    a.t.ok("GET outbox/mpo_1", ["ok": true, "task": ["id": "mpo_1", "quote": "another question"]])
    a.panel.perform(.askAgain("mpo_1"))
    #expect(a.field == "another question")
    a.t.refuse("POST outbox/send", 503, "not-saved")
    a.t.release()
    #expect(a.field == "another question")
    #expect(a.panel.input.person?.sentence == nil)
    #expect(a.panel.input.person?.preview == nil)
    #expect(a.sends.count == 1)
  }

  @Test func spoznioneAskAgainNieZastepujeNowegoSzkicuNawetPoSkasowaniuZnaku() {
    let a = AskHarness()
    a.open()
    a.t.held = ["GET outbox/mpo_1"]
    a.t.ok("GET outbox/mpo_1", ["ok": true, "task": ["id": "mpo_1", "quote": "old"]])
    a.panel.perform(.askAgain("mpo_1"))
    #expect(a.t.gets("outbox/mpo_1") == 1)
    a.keys("x")
    a.panel.backspace()
    a.t.release()
    #expect(a.field == "")
    #expect(a.posts.isEmpty)
  }

  @Test func nowySzkicOtwartyNaPotwierdzenieNieZnikaPrzyKonczeniuWysylki() {
    let a = AskHarness()
    startSend(a)
    let row: [String: Any] = ["id": "mpo_1", "to": ["peerId": nora], "kind": "ask-person", "state": "queued",
                              "ladder": [], "createdAt": a.clock]
    a.t.ok("POST outbox/send", ["ok": true, "task": row])
    a.panel.onSent = { [unowned a] _, _ in
      self.reopen(a)
      a.keys("next")
    }
    a.t.release()
    #expect(a.field == "next")
    #expect(a.panel.input.person?.sending == false)
    #expect(a.sends.count == 1)
  }
}
