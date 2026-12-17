// Parser ścieżek SVG (`SVGPathData`) i logo silników (`EngineLogoPaths`, WP-NOTCH-DOPASOWANIE §6.1): obie ścieżki
// z prototypu B parsują się bez błędu i leżą w polu 0…24, łuki są zamienione na krzywe, komendy względne
// i bezwzględne, zapis zwarty liczb i flag łuku, złe dane = błąd (nie wyjątek w widoku).
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

@Suite("Wcięcie · logo silnika (SVGPathData)")
struct SvgPathTests {
  private func box(_ d: String) throws -> CGRect { try SVGPathData.path(d).boundingBoxOfPath }

  @Test func obieSciezkiWPoluLogo() throws {
    for e in WidgetEngine.allCases {
      let b = try box(EngineLogoPaths.d(e))
      #expect(b.minX >= -0.01 && b.minY >= -0.01 && b.maxX <= 24.01 && b.maxY <= 24.01, "\(e): \(b)")
      // Znak wypełnia większość pola (nie zgubione podścieżki ani skala).
      #expect(b.width > 18 && b.height > 18, "\(e): \(b)")
    }
  }

  @Test func lukiZamienione() throws {
    let codex = try SVGPathData.elements(EngineLogoPaths.codex)
    #expect(EngineLogoPaths.codex.contains("a") || EngineLogoPaths.codex.contains("A"))
    #expect(codex.contains { if case .cubic = $0 { return true }; return false })
    #expect(codex.first.map { if case .move = $0 { return true }; return false } == true)
    // Półokrąg o promieniu 1: dwa odcinki ≤ 90°, koniec dokładnie w punkcie docelowym.
    let half = try SVGPathData.elements("M0 0A1 1 0 0 1 2 0")
    #expect(half.count == 3)
    if case let .cubic(_, _, end)? = half.last { #expect(abs(end.x - 2) < 1e-9 && abs(end.y) < 1e-9) }
    let hb = try box("M0 0A1 1 0 0 1 2 0")
    #expect(abs(hb.minY + 1) < 0.01 || abs(hb.maxY - 1) < 0.01, "łuk wybrzusza się na promień: \(hb)")
  }

  @Test func komendyIZapisZwarty() throws {
    // Względne, H/V, S/T, liczby sklejone („-2.647.08”), wykładnik i flagi bez separatora.
    let e = try SVGPathData.elements("M1 1h2v2H1zm4 0l1-1.5.5.5c0 1 1 1 1 0s1-1 1 0q1 1 2 0t2 0a1 1 0 011 1L1e1 1e0")
    #expect(e.first == .move(CGPoint(x: 1, y: 1)))
    #expect(e[1] == .line(CGPoint(x: 3, y: 1)) && e[2] == .line(CGPoint(x: 3, y: 3)) && e[3] == .line(CGPoint(x: 1, y: 3)))
    #expect(e[4] == .close && e[5] == .move(CGPoint(x: 5, y: 1)))
    #expect(e[6] == .line(CGPoint(x: 6, y: -0.5)) && e[7] == .line(CGPoint(x: 6.5, y: 0)))
    // `S` odbija poprzedni punkt kontrolny.
    if case let .cubic(c1, _, _) = e[9] { #expect(c1 == CGPoint(x: 7.5, y: -1)) } else { Issue.record("S") }
    #expect(e.last == .line(CGPoint(x: 10, y: 1)))
  }

  @Test func zleDaneToBlad() {
    #expect(throws: SVGPathData.Failure.self) { try SVGPathData.elements("L1 1") }
    #expect(throws: SVGPathData.Failure.self) { try SVGPathData.elements("M1 1 X2") }
    #expect(throws: SVGPathData.Failure.self) { try SVGPathData.elements("M1") }
    #expect(throws: SVGPathData.Failure.self) { try SVGPathData.elements("M0 0A1 1 0 2 1 2 0") }
    #expect((try? SVGPathData.elements("")) == [])
  }
}
