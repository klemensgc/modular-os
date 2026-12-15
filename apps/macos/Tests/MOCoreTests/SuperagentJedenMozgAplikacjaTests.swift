// WP-SUPERAGENT-CC §16 (paczka A, aplikacja): strażnicy granic „jednego mózgu” po 2.10.0.
// A-N1: w źródłach aplikacji nie ma tras wycofanego autopilota, szkicu Glauki ani doradcy z opinią, a ciała żądań nie
//       niosą persony (`"persona"`, `spawnFor`).
// A-N2: Look nie ma skrótu — sterownik Glauki rejestruje wyłącznie skróty pokazania, pisania i Esc; zrzut rusza tylko
//       z kliknięcia (`lookPressed`).
// A-T4: „Ask” na karcie doradcy w Agent Gallery działa wyłącznie kliknięciem (Enter i spacja nic nie robią).
import Foundation
import Testing
@testable import MOCore

private let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent().appendingPathComponent("Sources")

private func swiftFiles(_ sub: String) -> [URL] {
  let e = FileManager.default.enumerator(at: sources.appendingPathComponent(sub), includingPropertiesForKeys: nil)
  return (e?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
}

@Suite struct SuperagentJedenMozgAplikacjaTests {
  /// A-N1: zero trafień w całym `Sources/` (MOCore i aplikacja). Pliki generowane (`*.generated.swift`) należą do
  /// kroku I i niosą tylko nazwy typów, nie trasy — też są skanowane.
  @Test func aN1BezTrasWycofanychIPersony() throws {
    let route = try NSRegularExpression(
      pattern: #"/api/superagent/(auto|goal|send|cancel|extend|stop|log|settings)\b|/api/glauka/draft|/api/glauka/advisor/ask|/api/glauka/advisors/context|advisors/context|"persona"|spawnFor"#)
    var hits: [String] = []
    let files = swiftFiles("MOCore") + swiftFiles("moduleONE")
    #expect(files.count > 100, "skan widzi źródła")
    for f in files {
      let s = try String(contentsOf: f, encoding: .utf8)
      let n = route.numberOfMatches(in: s, range: NSRange(s.startIndex..., in: s))
      if n > 0 { hits.append("\(f.lastPathComponent)×\(n)") }
    }
    #expect(hits.isEmpty, "\(hits)")
    // Klient komendanta nie zna planu Glauki.
    #expect(!CommanderRoute.allCases.map(\.rawValue).contains("/api/commander/plan"))
  }

  /// A-N2: jedyne rejestracje skrótów Glauki to pokazanie, pisanie i Esc; Look nie ma identyfikatora ani ustawienia.
  @Test func aN2LookBezSkrotu() throws {
    let ctl = try String(contentsOf: sources.appendingPathComponent("moduleONE/Widget/GlaukaPetController.swift"), encoding: .utf8)
    let regs = ctl.components(separatedBy: "GlaukaHotkeyRegistrar(id: ").dropFirst().map { $0.prefix(while: { $0 != ")" }) }
    #expect(regs.sorted() == ["GlaukaHotkey.escapeId", "GlaukaHotkey.toggleId", "GlaukaHotkey.writeId"], "\(regs)")
    #expect(!ctl.contains("lookId") && !ctl.contains("lookHotkey") && !ctl.contains("lookKeys"))
    // Zrzut: jedno wywołanie, w `lookPressed` (menu sowy i oko w kapsule).
    let captures = ctl.components(separatedBy: "GlaukaLook.capture(").count - 1
    #expect(captures == 1)
    if let press = ctl.range(of: "func lookPressed("), let cap = ctl.range(of: "GlaukaLook.capture("),
       let next = ctl.range(of: "\n  func ", range: press.upperBound..<ctl.endIndex) ?? ctl.range(of: "\n  private func ", range: press.upperBound..<ctl.endIndex) {
      #expect(cap.lowerBound > press.lowerBound && cap.lowerBound < next.lowerBound, "zrzut tylko w lookPressed")
    } else {
      Issue.record("brak lookPressed albo GlaukaLook.capture")
    }
    // Ustawienia: żadnego wiersza skrótu Look ani bębna; wartości z 2.9 zostają tylko na dysku.
    for f in ["moduleONE/Settings/SettingsRows.swift", "moduleONE/Settings/SettingsView.swift",
              "moduleONE/Settings/SettingsWindow.swift"] {
      let s = try String(contentsOf: sources.appendingPathComponent(f), encoding: .utf8)
      #expect(!s.contains("setLookHotkey") && !s.contains("lookHotkeyTypes") && !s.contains("setDrumTab"), "\(f)")
    }
    var w = WidgetSettings.decode(Data(#"{"lookHotkey":"optionL","drumTab":true}"#.utf8))
    w.hideGlaukaFromCapture = false
    let o = try #require(try JSONSerialization.jsonObject(with: w.encoded()) as? [String: Any])
    #expect(o["lookHotkey"] as? String == "optionL" && o["drumTab"] as? Bool == true, "§16.4: wartość zostaje na dysku")
  }

  /// A-T4: wiersz „Ask” tylko dla włączonego, gotowego doradcy (nie Glauki), i tylko kliknięciem.
  @Test func aT4AskWGaleriiTylkoKlikiem() throws {
    let on = Advisor(id: "first-principles", name: "The Physicist", perspective: "p", kind: "builtin", enabled: true)
    var g = GalleryModel()
    let rows = GalleryRows.card(on, g, home: "/Users/demo")
    let ask = try #require(rows.first { $0.kind == .ask })
    var nav = GalleryNav()
    nav.open(.agent(on.id), rows: rows)
    nav.focus = ask.id
    #expect(GalleryKeys.activate(ask, nav: nav, gallery: g, click: true) == .ask(on.id))
    #expect(GalleryKeys.activate(ask, nav: nav, gallery: g) == nil, "Enter nic nie robi")
    #expect(GalleryKeys.route(.enter, isRepeat: false, nav: &nav, rows: rows, gallery: g, editing: false) == nil)
    #expect(GalleryKeys.route(.space, isRepeat: false, nav: &nav, rows: rows, gallery: g, editing: false) == nil)
    #expect(GalleryKeys.route(.commandEnter, isRepeat: false, nav: &nav, rows: rows, gallery: g, editing: false) == nil)
    #expect(!GalleryKeys.line(nav: nav, rows: rows, gallery: g).text.contains("↵"), "linia klawiszy bez ↵ przy Ask")
    // Bez wiersza: wyłączony, Glauka, wstrzymany, brak Claude Code.
    let off = Advisor(id: "x", name: "X", perspective: "p", kind: "builtin", enabled: false)
    #expect(!GalleryRows.card(off, g, home: "/Users/demo").contains { $0.kind == .ask })
    #expect(!GalleryRows.card(Advisor.host, g, home: "/Users/demo").contains { $0.kind == .ask })
    let paused = Advisor(id: "y", name: "Y", perspective: "p", kind: "builtin", enabled: true, state: .pausedChanged)
    #expect(!GalleryRows.card(paused, g, home: "/Users/demo").contains { $0.kind == .ask })
    g.needsClaude = true
    #expect(!GalleryRows.card(on, g, home: "/Users/demo").contains { $0.kind == .ask })
  }
}
