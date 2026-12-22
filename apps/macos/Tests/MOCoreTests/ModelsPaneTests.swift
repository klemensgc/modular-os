// Settings › models (`ModelsPane`): wybór z listy i ciało zapisu dla usługi, odpowiedź usługi i błąd zapisu, zdanie
// o poziomie nieprzyjętym, licznik wywołań z budżetem. Dane zmyślone.
import Foundation
import Testing
@testable import MOCore

private func body(_ reading: [String: String] = ["model": "sonnet", "effort": "low"], rejected: Bool = false,
                  calls: [String: Any]? = nil, claude: Bool = true) -> Data {
  var o: [String: Any] = ["ok": true, "models": ["conversation": ["model": "opus", "effort": "high"], "reading": reading],
                          "rejected": ["conversation": false, "reading": rejected], "claude": claude]
  if let calls { o["calls"] = calls }
  return try! JSONSerialization.data(withJSONObject: o)
}
private let calls: [String: Any] = ["hour": 38, "limit": 60, "day": 212, "dayLimit": 800, "categories": ["card": 118, "light": 41]]

@Suite struct ModelsPaneTests {
  @Test func wyborZListyZapisujeTylkoZmiane() {
    var p = ModelsPane()
    #expect(p.pick(.model, "opus") == nil, "bez odczytu z usługi nic nie wychodzi")
    p.loaded(ModelsSnapshot.decode(body(calls: calls)))
    #expect(p.current(.model) == "sonnet" && p.current(.effort) == "low")
    #expect(p.pick(.model, "sonnet") == nil && p.pick(.effort, "max") == nil, "ta sama wartość i wartość spoza listy")
    let patch = p.pick(.effort, "high")
    #expect(patch.map { NSDictionary(dictionary: $0.json) } == NSDictionary(dictionary: ["op": "set", "reading": ["effort": "high"]]))
    #expect(p.current(.effort) == "high", "widok pokazuje zmianę od razu")
  }

  @Test func bladZapisuWracaDoOstatniegoPotwierdzonegoStanu() {
    var p = ModelsPane()
    p.loaded(ModelsSnapshot.decode(body()))
    _ = p.pick(.model, "opus")
    p.loaded(ModelsSnapshot.decode(body(calls: calls)))
    #expect(p.current(.model) == "opus" && p.snapshot?.calls?.day == 212, "odczyt w trakcie zapisu nie cofa wyboru")
    p.saved(nil, ok: false)   // usługa nie odpowiedziała
    #expect(p.current(.model) == "sonnet")
    #expect(p.failure == "modularOS could not save this. The usual model stays.")
  }

  @Test func zdaniaPodWierszami() {
    var p = ModelsPane()
    p.loaded(ModelsSnapshot.decode(body(["model": "opus", "effort": "high"], rejected: true)))
    #expect(p.help(.effort) == "Opus did not take this effort level. modularOS answered without it. Pick another level.")
    p.loaded(ModelsSnapshot.decode(body(claude: false)))
    #expect(p.disabled && p.help(.model) == NeedsClaude.settings && p.pick(.model, "opus") == nil)
    p.loaded(nil, tooOld: true)
    #expect(p.disabled && p.help(.model) == "Needs a newer modularOS background service.")
  }

  @Test func limitZGodzinaWznowienia() {
    func pane(_ change: [String: Any]) -> ModelsPane {
      var p = ModelsPane()
      p.timeZone = TimeZone(identifier: "UTC")!
      p.loaded(ModelsSnapshot.decode(body(calls: calls.merging(change) { $1 })))
      return p
    }
    // 38 z 60: samoczynne czytanie stoi (połowa godziny), limit nie jest zużyty — bez „calls are used” (2.10.2).
    let half = pane(["readingBlocked": "hour", "readingResumesAt": 1_900_000_800_000.0]).limitNotice
    #expect(half?.hasPrefix("modularOS read agents enough for this hour. It reads them on its own again at ") == true)
    let full = pane(["hour": 60, "readingBlocked": "hour", "readingResumesAt": 1_900_000_800_000.0]).limitNotice
    #expect(full?.hasPrefix("This hour’s calls are used. modularOS reads agents again at ") == true, "60 z 60: zużyte")
    #expect(pane(["day": 640, "readingBlocked": "day"]).limitNotice?.contains("budget is used") == false, "640 z 800: budżet zostaje")
    #expect(pane([:]).limitNotice == nil)
  }
}
