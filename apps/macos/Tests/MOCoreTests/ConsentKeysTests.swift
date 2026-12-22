// Testy negatywne WP-SUPERAGENT-CC §11.2: N1 — żaden klawisz z `MPStroke.neverConsent` (↵, ⌘↵, spacja, ⌘G) nie
// prowadzi do zgody, wysyłki ani włączenia (D10); N3 — w kodzie aplikacji nie ma usuniętych napisów i tras (wybór sesji, „Give to my agent”,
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
  "turnOn", "accept", "grantRole", "confirmKey", "confirmPair", "resume", "invite", "decline", "reconnect",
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
                           .resume("p"), .acceptRequests(true), .invite,
                           .decline("p"), .reconnect("p")]
    for a in all {
      #expect(a.consents, "\(a)")
      for s in MPStroke.neverConsent { #expect(!MultiplayerPanel.keyMay(s, a), "\(s) → \(a)") }
      #expect(MultiplayerPanel.keyMay(.click, a))
    }
    #expect(MPStroke.neverConsent == [.enter, .cmdEnter, .space, .cmdG])
    // Akcje bez zgody zostają na klawiszach (wyłączenie, podgląd, wyjście).
    for a: MPAction in [.turnOff, .cancel, .acceptRequests(false)] {
      #expect(!a.consents && MultiplayerPanel.keyMay(.enter, a))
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
        Issue.record("\(path) zawiera \(b)")
      }
    }
  }
}
