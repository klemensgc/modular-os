// Testy negatywne WP-SUPERAGENT-CC §11.2: N1 — żaden klawisz z `MPStroke.neverConsent` (↵, ⌘↵, spacja, ⌘G) nie
// prowadzi do zgody, wysyłki ani włączenia (D10); N2 — przyciski zgody i wysyłki nie biorą fokusu klawiatury i nie
// mają skrótów; N3 — w kodzie aplikacji nie ma usuniętych napisów i tras (wybór sesji, „Give to my agent”,
// `start-agent`, `owner-reply`, `outbox/{id}/give`). Czytają źródła z dysku i modele na atrapach; bez sieci.
import Foundation
import Testing
@testable import MOCore

private let macos = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func sources(_ dirs: [String]) throws -> [(String, String)] {
  var out: [(String, String)] = []
  for d in dirs {
    let root = macos.appendingPathComponent(d)
    let e = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
    for case let u as URL in e where u.pathExtension == "swift" {
      out.append((u.path.replacingOccurrences(of: macos.path + "/", with: ""), try String(contentsOf: u, encoding: .utf8)))
    }
  }
  return out
}

/// Akcje zgody, wysyłki i włączenia po nazwie przypadku (tak, jak stoją w źródłach po `MPKey(.klawisz, …, .akcja`).
private let consentNames: Set<String> = [
  "turnOn", "accept", "grantRole", "confirmKey", "confirmPair", "resume", "invite", "invitePerson", "sendAnswer", "sendAsShown",
  "sendDecline", "decline", "sendQuestion", "sendQuestionAsShown", "askAgain", "allowAgent", "chooseProject", "keepReadOnly",
  "allowChanges", "reconnect", "askUpdate", "allowSuperagent", "alwaysAllowSuperagent", "sendHeldAnswer", "sendSelfAnswer",
  "dontSend",
]

@Suite struct ConsentKeysTests {
  /// N1 (źródła): każda pozycja linii na ↵, ⌘↵, spacji albo ⌘G niesie akcję spoza zgody; `ownControl(true)` i
  /// `acceptRequests(true)` (włączenia) też nie stoją na tych klawiszach.
  @Test func n1ZadnaPozycjaNaEnterSpacjiCmdEnterCmdGNieJestZgoda() throws {
    let re = try NSRegularExpression(pattern: #"MPKey\(\.(enter|cmdEnter|space|cmdG),\s*"[^"]*",\s*"[^"]*",\s*\.([A-Za-z]+)(\((true|false)\))?"#)
    var found = 0
    for (path, text) in try sources(["Sources/MOCore", "Sources/moduleONE"]) {
      let ns = text as NSString
      for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        found += 1
        let action = ns.substring(with: m.range(at: 2))
        let arg = m.range(at: 4).location == NSNotFound ? nil : ns.substring(with: m.range(at: 4))
        #expect(!consentNames.contains(action), "\(path): \(action) na klawiszu \(ns.substring(with: m.range(at: 1)))")
        if action == "ownControl" || action == "acceptRequests" { #expect(arg != "true", "\(path): włączenie \(action) na klawiszu") }
      }
    }
    #expect(found > 0, "wzorzec musi coś znaleźć, inaczej test nic nie sprawdza")
  }

  /// N1 (druga linia obrony): panel odrzuca akcję zgody z każdego klawisza `neverConsent`.
  @Test func n1PanelOdrzucaZgodeZKlawisza() {
    let all: [MPAction] = [.turnOn, .accept("p"), .grantRole("p"), .ownControl(true), .confirmKey("p"), .confirmPair("p"),
                           .resume("p"), .acceptRequests(true), .invite, .invitePerson, .sendAnswer, .sendAsShown, .sendDecline,
                           .decline("p"), .sendQuestion, .sendQuestionAsShown, .askAgain("p"), .allowAgent, .chooseProject("p"),
                           .keepReadOnly, .allowChanges, .reconnect("p"), .askUpdate("x"), .allowSuperagent, .alwaysAllowSuperagent,
                           .sendHeldAnswer, .sendSelfAnswer, .dontSend]
    for a in all {
      #expect(a.consents, "\(a)")
      for s in MPStroke.neverConsent { #expect(!MultiplayerPanel.keyMay(s, a), "\(s) → \(a)") }
      #expect(MultiplayerPanel.keyMay(.click, a))
    }
    #expect(MPStroke.neverConsent == [.enter, .cmdEnter, .space, .cmdG])
    // Akcje bez zgody zostają na klawiszach (wyłączenie, podgląd, wyjście).
    for a: MPAction in [.turnOff, .previewQuestion, .later, .back, .acceptRequests(false), .editHeldAnswer, .armSelfAnswer] {
      #expect(!a.consents && MultiplayerPanel.keyMay(.enter, a))
    }
  }

  /// N1 (modele): karta prośby w każdym stanie (przed decyzją, powód, praca, szkic, „nie wiem”, własna odpowiedź) nie
  /// ma pozycji zgody na klawiszu; pozycje zgody to wyłącznie `MPStroke.click`.
  @Test func n1KartaProsbyWKazdymStanie() throws {
    let base: [String: Any] = ["available": true, "why": NSNull(), "scope": ["Only reads."], "contentHash": String(repeating: "S", count: 43),
                               "alwaysAllow": false, "auto": false, "holdAnswers": true, "stage": NSNull(), "since": NSNull(),
                               "steps": 0, "answer": NSNull()]
    func card(_ state: String, stage: String?, answer: [String: Any]?) throws -> MultiplayerInboxCard {
      var sa = base
      sa["stage"] = stage ?? NSNull()
      sa["answer"] = answer ?? NSNull()
      let c: [String: Any] = ["id": "mpt_1", "peerId": "peer_1", "from": ["displayName": "Nora", "login": "nora@example.test", "verified": true],
                              "kind": "ask-agent", "scope": [], "quote": "Which endpoint?", "remainingMs": 600_000, "state": state,
                              "contentHash": String(repeating: "H", count: 43), "deliveredAt": 0,
                              "executor": stage == nil ? NSNull() : ["kind": "superagent"], "superagent": sa]
      return try MultiplayerDecode.card(try JSONSerialization.data(withJSONObject: ["ok": true, "card": c]))
    }
    let cards = [try card("received", stage: nil, answer: nil),
                 try card("working", stage: "working", answer: nil),
                 try card("allowed", stage: "review", answer: ["text": "v2", "knows": true]),
                 try card("allowed", stage: "needs-owner", answer: ["text": "?", "knows": false])]
    let steps: [MPAgentRequestState.Step] = [.card, .reason, .editHeld, .answerSelf]
    var checked = 0
    for c in cards {
      for st in steps {
        var r = MPAgentRequestState(id: "mpt_1")
        r.card = c
        r.cardAt = 0
        r.step = st
        r.reason = "text"
        let m = MultiplayerAgentRequestPane.make(r, now: 10_000)
        for k in m.keys {
          checked += 1
          if k.action.consents { #expect(k.stroke == .click, "\(c.state)/\(st): \(k.word) na \(k.stroke)") }
          #expect(!(MPStroke.neverConsent.contains(k.stroke) && k.action.consents))
        }
      }
    }
    #expect(checked > 10)
  }

  /// N2: przyciski zgody i wysyłki pod wcięciem nie biorą fokusu klawiatury; żaden widok nie ma skrótu klawiszowego.
  @Test func n2PrzyciskiZgodyBezFokusuIBezSkrotow() throws {
    for a: MPAction in [.allowSuperagent, .alwaysAllowSuperagent, .sendHeldAnswer, .sendSelfAnswer, .dontSend, .armDecline,
                        .sendDecline, .sendQuestion] {
      #expect(!RightQuestion.takesKeyboardFocus(a), "\(a)")
    }
    let files = ["Sources/moduleONE/Widget/RightSurfacePeopleView.swift", "Sources/moduleONE/Widget/RightSurfaceQuestionCard.swift",
                 "Sources/moduleONE/Settings/MultiplayerAgentAnswerView.swift"]
    for f in files {
      let text = try String(contentsOf: macos.appendingPathComponent(f), encoding: .utf8)
      #expect(!text.contains(".keyboardShortcut("), "\(f)")
    }
    // Każdy przycisk z napisem zgody albo wysyłki w rozmowie People ma `.focusable(false)` w swoim łańcuchu.
    let people = try String(contentsOf: macos.appendingPathComponent(files[0]), encoding: .utf8)
    let words = ["RightThreadConsentView.allowWord", "RightThreadConsentView.alwaysWord", "RightThreadConsentView.sendWord",
                 "RightThreadConsentView.dontSendWord", "RightThreadConsentView.declineWord", "PeopleCompose.askMyAgent",
                 "RightThread.continueWord"]
    for w in words {
      var rest = people[...]
      var hits = 0
      while let r = rest.range(of: "Button(" + w) {
        hits += 1
        let tail = rest[r.upperBound...].prefix(400)
        #expect(tail.contains(".focusable(false)"), "\(w) bez .focusable(false)")
        rest = rest[r.upperBound...]
      }
      #expect(hits > 0, "\(w) nie stoi w widoku")
    }
  }

  /// N3: usunięte napisy i trasy nie wracają do aplikacji.
  @Test func n3BezUsunietychNapisowITras() throws {
    let banned = ["\"Ask it\"", "\"Start session\"", "Give to my agent", "start an agent", "\"start-agent\"", "/start-agent",
                  "owner-reply", "/give\"", "inbox/\\(id)/agents", "\"Choose another\"", "Send without review\""]
    for (path, text) in try sources(["Sources/MOCore/Multiplayer", "Sources/moduleONE/Widget", "Sources/moduleONE/Settings",
                                     "Sources/moduleONE/Multiplayer"]) {
      // Komentarze opisują historię; liczy się kod.
      let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
      for b in banned where code.contains(b) {
        // Klasyczne Ustawienia (poza P2) trzymają jeszcze etykietę dawnego przełącznika: wyjątek nazwany w raporcie.
        if b == "Send without review\"", path.hasSuffix("MultiplayerSettingsClassic.swift") { continue }
        Issue.record("\(path) zawiera \(b)")
      }
    }
  }
}
