// 2.10.2 (przeklikanie Codexa 14.12): Agent Gallery po §16 „Jeden mózg”.
//   · P1a: galeria zależy wyłącznie od `glauka.gallery` (2.10.0 zdjęło `glauka.prompt` razem z warstwami);
//   · P1b: sowa pyta o możliwości, dopóki usługa raz nie odpowie z blokiem `glauka` (aplikacja wstaje przed usługą);
//   · P2: pierwszy wiersz listy to „Superagent” z Open (sesja dnia, tylko klik), bez Glauki z warstwami.
import Foundation
import Testing
@testable import MOCore

@Suite struct Poprawki2102GaleriaTests {
  static func caps(_ glauka: [String: Any]?) -> Data {
    var commander: [String: Any] = ["name": "Glauka", "plannerAvailable": true]
    if let glauka { commander["glauka"] = glauka }
    return try! JSONSerialization.data(withJSONObject: ["commander": commander])
  }

  /// Usługa 2.10.x: `gallery` i `advisors` bez `prompt` — galeria włączona, warstwy nie.
  @Test func p1aGaleriaBezMozliwosciPrompt() {
    let d = Self.caps(["v": 1, "journal": "on", "gallery": 1, "advisors": 1, "prompts": 1, "recent": 1, "vault": 1])
    #expect(GalleryCapability.state(fromCapabilities: d) == .on)
    #expect(GalleryCapability.gallery(fromCapabilities: d))
    #expect(GlaukaDeskCapability.prompt(fromCapabilities: d) == false)
    // Komendant bez galerii = starsza usługa; bez bloku `glauka` (komendant jeszcze wstaje) albo śmieci = nie wiadomo.
    #expect(GalleryCapability.state(fromCapabilities: Self.caps(["v": 1, "journal": "on"])) == .off)
    #expect(GalleryCapability.state(fromCapabilities: Self.caps(nil)) == .notReady)
    #expect(GalleryCapability.state(fromCapabilities: Data("nope".utf8)) == .notReady)
  }

  /// Pierwsze pytanie pada (usługa jeszcze wstaje): ponowienie po 5 s, nie dopiero bez Claude Code.
  @Test func p1bSowaPytaDoPierwszejOdpowiedzi() {
    #expect(!GlaukaCapabilityRetry.due(known: false, needsClaude: false, lastAt: 1_000, now: 5_000))
    #expect(GlaukaCapabilityRetry.due(known: false, needsClaude: false, lastAt: 1_000, now: 6_001))
    // Po odpowiedzi: tylko bez Claude Code, co minutę.
    #expect(!GlaukaCapabilityRetry.due(known: true, needsClaude: false, lastAt: 0, now: 3_600_000))
    #expect(!GlaukaCapabilityRetry.due(known: true, needsClaude: true, lastAt: 0, now: 60_000))
    #expect(GlaukaCapabilityRetry.due(known: true, needsClaude: true, lastAt: 0, now: 60_001))
  }

  static func model(_ availability: GalleryModel.Availability = .ready) -> GalleryModel {
    var g = GalleryModel()
    g.apply(list: AdvisorList(advisors: [
      Advisor.host,
      Advisor(id: "first-principles", name: "The Physicist", perspective: "p", kind: "builtin", enabled: true),
      Advisor(id: "skeptic", name: "Skeptic", perspective: "q", kind: "custom", enabled: false),
    ]))
    g.availability = availability
    return g
  }

  /// Lista: „Superagent” pierwszy przy każdym stanie usługi; Glauka (host) nie jest wierszem; brak wierszy warstw.
  @Test func p2WierszSuperagentaZamiastGlauki() throws {
    for a in [GalleryModel.Availability.loading, .ready, .unreachable, .oldService] {
      let rows = GalleryRows.list(Self.model(a), work: nil, workAvailable: nil)
      #expect(rows.first?.kind == .superagent && rows.first?.id == "superagent", "\(a)")
      #expect(rows.first?.help == GalleryRows.superagentHelp)
      #expect(!rows.contains { $0.kind == .agent(Advisor.hostId) }, "\(a)")
      #expect(!rows.contains { $0.label.lowercased() == "glauka" }, "\(a)")
    }
    let g = Self.model()
    #expect(g.advisorRows.map(\.id) == ["first-principles", "skeptic"])
    let rows = GalleryRows.list(g, work: nil, workAvailable: nil)
    #expect(rows.map(\.id).prefix(3) == ["superagent", "a:first-principles", "a:skeptic"])
    #expect(GalleryClassic.title(rows[0]) == "Superagent")
    #expect(GalleryRows.newAgentHelp.contains("Glauka") == false)
  }

  /// Open przy Superagencie tylko kliknięciem: Enter, spacja i ⌘↵ nic nie robią, linia klawiszy bez ↵.
  @Test func p2OpenSuperagentaTylkoKlikiem() throws {
    let g = Self.model()
    let rows = GalleryRows.list(g, work: nil, workAvailable: nil)
    let row = try #require(rows.first { $0.kind == .superagent })
    var nav = GalleryNav()
    nav.focus = row.id
    #expect(GalleryKeys.activate(row, nav: nav, gallery: g, click: true) == .openSuperagent)
    #expect(GalleryKeys.activate(row, nav: nav, gallery: g) == nil, "Enter nic nie robi")
    #expect(GalleryKeys.route(.enter, isRepeat: false, nav: &nav, rows: rows, gallery: g, editing: false) == nil)
    #expect(GalleryKeys.route(.space, isRepeat: false, nav: &nav, rows: rows, gallery: g, editing: false) == nil)
    #expect(GalleryKeys.route(.commandEnter, isRepeat: false, nav: &nav, rows: rows, gallery: g, editing: false) == nil)
    #expect(nav.screen == .list)
    #expect(!GalleryKeys.line(nav: nav, rows: rows, gallery: g).text.contains("↵"))
  }
}
