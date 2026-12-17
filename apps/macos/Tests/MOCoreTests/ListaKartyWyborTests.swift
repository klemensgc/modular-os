// ListaKartyWyborTests: tryb kart wtyczki po prototypie B (WP-NOTCH-DOPASOWANIE §6.3). Dawniej przy kartach
// więcej niż pięć miejsc decydował wybór (czekający, pracujący, śledzeni, reszta), a reszta szła pod „Others”. Teraz
// limitu nie ma: wszystkie niecichy karty stoją na liście (dłuższa przewija się pod sufitem), kolejność „Newest”
// (remis: przypięty, potem kolejność usługi = kolejność kart), pod „Others” tylko ciche, ukryte gestem i tło.
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

private let now: Double = 30_000_000

private let q = WidgetAgentQuestion(text: "Which test runner?", options: [
  WidgetQuestionOption(label: "Vitest"), WidgetQuestionOption(label: "Jest")])

/// Karta wtyczki z agentem: `card` = pozycja karty (nil = wiersz spoza kart).
private func agent(_ id: String, _ group: String, card: Int?, question: WidgetAgentQuestion? = nil) -> WidgetAgent {
  var a = WidgetAgent(id: id, name: id.capitalized, group: group, elapsedMs: group == "working" ? 300_000 : nil,
                      lastActive: now - 10_000, inPlugin: true)
  a.cardOrder = card
  a.question = question
  return a
}

/// Karty w kolejności tablicy `spec` (pozycja karty = indeks); `pinned` = śledzeni wprost (pinezka).
private func model(_ spec: [(String, String)], pinned: [String] = [], cards: Bool = true,
                   question: String? = nil) -> WidgetModel {
  let rows = spec.enumerated().map { n, s in
    agent(s.0, s.1, card: cards ? n : nil, question: s.0 == question ? q : nil)
  }
  var s = AgentsSnapshot(now: now, agents: rows)
  s.mine = WidgetMine(visible: rows.map(\.id),
                      pins: Dictionary(uniqueKeysWithValues: pinned.map { ($0, WidgetPin(pinned: true, bell: false)) }))
  s.mine?.unseenKnown = true
  return WidgetModel(snapshot: s)
}

private func build(_ m: WidgetModel, _ i: WidgetInteraction = WidgetInteraction(),
                   r3: WidgetR3Context = .twoMacs) -> WidgetLinesBody {
  WidgetLines.body(model: m, interaction: i, link: .up, follow: nil, r3: r3, keepOpen: false)
}

/// Siedem kart, ten sam ostatni ruch: ostatnia karta pracuje i jest przypięta.
private let seven: [(String, String)] = [("a", "idle"), ("b", "done"), ("c", "idle"), ("d", "done"), ("e", "idle"),
                                         ("f", "idle"), ("g", "working")]

@Suite("Lista w trybie kart: bez limitu wierszy")
struct ListaKartyWyborTests {
  @Test func wszystkieKartyNaLiscieBezOthers() {
    let b = build(model(seven, pinned: ["g"]))
    // Remis ostatniego ruchu: przypięty pierwszy, potem kolejność kart.
    #expect(b.lines.map(\.id) == ["g", "a", "b", "c", "d", "e", "f"], "\(b.lines.map(\.id))")
    #expect(b.more == nil && !b.linesScrolls)
  }

  @Test func czekajacyWSwoimMiejscuAlboPierwszyPrzyNeedsYou() {
    let spec: [(String, String)] = [("a", "idle"), ("b", "idle"), ("c", "idle"), ("d", "idle"), ("e", "idle"),
                                    ("f", "working"), ("g", "needs")]
    let b = build(model(spec, question: "g"))
    #expect(b.lines.map(\.id) == ["a", "b", "c", "d", "e", "f", "g"], "\(b.lines.map(\.id))")
    #expect(b.inlineCardId == "g" && b.more == nil)
    var r3 = WidgetR3Context.twoMacs
    r3.layout = NotchLayout(order: .needs)
    #expect(build(model(spec, question: "g"), r3: r3).lines.map(\.id).first == "g")
  }

  @Test func bezTrybuKartTakSamo() {
    // Ta sama siódemka bez pozycji kart: ta sama reguła (tryb kart niczego już nie zmienia).
    let b = build(model(seven, pinned: ["e"], cards: false))
    #expect(b.lines.map(\.id) == ["e", "a", "b", "c", "d", "f", "g"], "\(b.lines.map(\.id))")
    #expect(b.more == nil)
  }

  @Test func zamrozonaListaBezZmian() {
    var i = WidgetInteraction()
    let b0 = build(model(seven, pinned: ["g"]), i)
    i.freeze.hold(b0)
    #expect(i.freeze.lines?.map(\.id) == ["g", "a", "b", "c", "d", "e", "f"])
    // Następna migawka: „f” zaczyna pracować, „g” kończy — te same wiersze w tych samych miejscach.
    var next = seven
    next[5] = ("f", "working")
    next[6] = ("g", "done")
    let b1 = build(model(next, pinned: ["g"]), i)
    #expect(b1.lines.map(\.id) == ["g", "a", "b", "c", "d", "e", "f"], "\(b1.lines.map(\.id))")
    #expect(b1.more == nil)
  }
}
