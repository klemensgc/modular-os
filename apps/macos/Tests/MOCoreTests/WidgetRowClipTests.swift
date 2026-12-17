// Ramki wierszy w przewijanym oknie (szuflada „Others”, a od prototypu B także lista główna bez limitu wierszy):
// przewinięty wiersz poza oknem nie ma ramki, wiersz na krawędzi okna ma tylko część widoczną, a punkt nad widocznymi
// wierszami nie rozwiązuje się do agenta z szuflady ani do wiersza przewiniętego nad listą.
import CoreGraphics
import Testing
@testable import MOCore

@Suite("Wcięcie · ramki wierszy przycięte do okna szuflady")
struct WidgetRowClipTests {
  @Test func przycinanieDoOkna() {
    let window = CGRect(x: 0, y: 170, width: 400, height: 102)
    #expect(WidgetRowClip.visible(CGRect(x: 0, y: 34, width: 400, height: 34), window: window) == nil)
    #expect(WidgetRowClip.visible(CGRect(x: 0, y: 300, width: 400, height: 34), window: window) == nil)
    #expect(WidgetRowClip.visible(CGRect(x: 0, y: 150, width: 400, height: 34), window: window)
      == CGRect(x: 0, y: 170, width: 400, height: 14))
    #expect(WidgetRowClip.visible(CGRect(x: 0, y: 204, width: 400, height: 34), window: window)
      == CGRect(x: 0, y: 204, width: 400, height: 34))
    // Okno jeszcze niezmierzone: bez ramki (bezpieczniej nie trafić w nic niż w niewidocznego agenta).
    #expect(WidgetRowClip.visible(CGRect(x: 0, y: 204, width: 400, height: 34), window: nil) == nil)
  }

  /// Przewinięte o trzy wiersze: dawne ramki szuflady 0/34/68 nakładały się na widoczne wiersze listy.
  @Test func punktNadSzufladaNieTrafiaWUkrytegoAgenta() {
    let window = CGRect(x: 0, y: 170, width: 400, height: 102)
    var frames: [String: CGRect] = [:]
    for (i, id) in ["a", "b", "c", "d", "e"].enumerated() {
      frames[id] = CGRect(x: 0, y: CGFloat(i) * 34, width: 400, height: 34)
    }
    for i in 0..<9 {
      let raw = CGRect(x: 0, y: CGFloat(i) * 34 - 102 + 170 - 102, width: 400, height: 34)
      if let v = WidgetRowClip.visible(raw, window: window) { frames["x\(i)"] = v }
    }
    for (i, id) in ["a", "b", "c", "d", "e"].enumerated() {
      let p = CGPoint(x: 200, y: CGFloat(i) * 34 + 17)
      #expect(WidgetHoverIntent.hit(point: p, headers: frames, preferred: nil) == id)
    }
    #expect(WidgetHoverIntent.hit(point: CGPoint(x: 200, y: 190), headers: frames, preferred: nil)?.hasPrefix("x") == true)
  }

  /// Lista główna dłuższa niż sufit: okno listy z MOCore (`linesHeight`) pod sufitem, wiersze przewinięte nad nim bez
  /// ramek, więc kursor u góry listy trafia w pierwszy widoczny wiersz.
  @Test func listaGlownaPrzewinietaBezRamekNadOknem() {
    var s = AgentsSnapshot(now: 10_000_000, agents: (0..<20).map {
      WidgetAgent(id: "w\($0)", name: "W\($0)", group: "working", lastActive: 10_000_000 - Double($0) * 1_000, inPlugin: true)
    })
    s.mine = WidgetMine(visible: (0..<20).map { "w\($0)" })
    var r3 = WidgetR3Context()
    r3.ceiling = 340
    let b = WidgetLines.body(model: WidgetModel(snapshot: s), interaction: WidgetInteraction(), link: .up, follow: nil,
                             r3: r3, keepOpen: false)
    #expect(b.linesScrolls && b.lines.count == 20 && b.more == nil)
    let window = CGRect(x: 0, y: WidgetLineLayout.listPadTop, width: 400, height: b.linesHeight)
    // Przewinięte o pięć wierszy.
    var frames: [String: CGRect] = [:]
    for (n, l) in b.lines.enumerated() {
      let raw = CGRect(x: 0, y: window.minY + CGFloat(n - 5) * WidgetLineLayout.listRow, width: 400, height: WidgetLineLayout.listRow)
      if let v = WidgetRowClip.visible(raw, window: window) { frames[l.id] = v }
    }
    #expect((0..<5).allSatisfy { frames["w\($0)"] == nil })
    #expect(WidgetHoverIntent.hit(point: CGPoint(x: 200, y: window.minY + 5), headers: frames, preferred: nil) == "w5")
    #expect(frames.values.allSatisfy { $0.maxY <= window.maxY + 0.5 })
  }
}
