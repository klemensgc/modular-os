// Projekt 2026-11-18: karta szkicu jako rozszerzenie (Z2) — czysta logika z MOCore. Pigułka perspektywy (Z3) usunięta
// w 2.10.0 (WP-SUPERAGENT-CC §16.3).
import CoreGraphics
import Foundation
import Testing
@testable import MOCore

@Suite struct GlaukaExtensionTests {
  typealias L = GlaukaExtensionLayout

  @Test func listWidthFollowsExpandedWidgetOrWiderShell() {
    #expect(L.listWidth(expandedWidth: 400, shellWidth: 320) == 400)
    #expect(L.listWidth(expandedWidth: 400, shellWidth: 460) == 460)
    #expect(L.listWidth(expandedWidth: 400, shellWidth: nil) == 400)
  }

  /// Runda 3, test 9 i przypadki 13″ z 5.1 (forma wspólna: 300…360 pt): obok postaci, węższa, pod postacią.
  @Test func surfaceFitsBesideThenNarrowsThenDropsBelowFigure() {
    #expect(L.fit(room: 526) == (360, false), "1470 pt, skorupa 400")
    #expect(L.fit(room: 431) == (359, false), "1280 pt, skorupa 400")
    #expect(L.fit(room: 372) == (300, false), "najwęższa obok postaci")
    #expect(L.fit(room: 346) == (334, true), "1280 pt, skorupa 560: pod postacią")
    #expect(L.fit(room: 100).below && L.fit(room: 100).width == 300)
  }

  @Test func besideGeometry() {
    let l = L(listWidth: 400, width: 360, below: false)
    #expect(l.extensionX == 0 && l.listX == 360 + 12 + 60, "między powierzchnią a listą: 12 + postać 52 + 8")
    #expect(l.windowWidth == l.listX + 400)
    #expect(l.windowX(notchMidX: 756) + l.listX + l.listWidth / 2 == 756, "środek listy na środku wcięcia")
    #expect(l.extensionFrame(height: 500) == CGRect(x: 0, y: 0, width: 360, height: 320), "najwyżej 320 pt")
    #expect(l.dotX == l.listX + 14)
    let b = L(listWidth: 560, width: 334, below: true)
    #expect(b.listX == 346 && b.extensionTop == 62, "pod postacią: 56 + 6 pt niżej")
    #expect(b.windowHeight(list: 100, extension: 200) == 262)
  }

  @Test func layoutCentersListOnShell() {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let shell = CGRect(x: 535, y: 920, width: 400, height: 36)
    let l = L.make(shell: shell, cardScene: true, expandedWidth: nil, visible: screen)
    #expect(l != nil && l?.below == false && l?.width == 360)
    if let l { #expect(l.windowX(notchMidX: shell.midX) + l.listX + l.listWidth / 2 == shell.midX) }
    #expect(L.make(shell: shell, cardScene: false, expandedWidth: nil, visible: screen) == nil)
  }

  @Test func dimmedRowKeepsContrast() {
    let r = GlaukaContrast.ratio(GlaukaContrast.dimmedText, on: GlaukaContrast.cardBackground,
                                 alpha: GlaukaContrast.dimmedRowOpacity)
    #expect(r >= GlaukaContrast.minimum, "kontrast \(r)")
    // dawne krycie 0,55 nie spełniało progu
    #expect(GlaukaContrast.ratio(GlaukaContrast.dimmedText, on: 0x000000, alpha: 0.55) < 4.5)
    #expect(abs(GlaukaContrast.ratio(0xFFFFFF, on: 0x000000) - 21) < 0.01)
  }

  @Test func motionSlidesFromUnderTheFigure() {
    #expect(GlaukaExtensionMotion.offset(progress: 0, reduceMotion: false) == 12)
    #expect(GlaukaExtensionMotion.offset(progress: 1, reduceMotion: false) == 0)
    #expect(GlaukaExtensionMotion.offset(progress: 0, reduceMotion: true) == 0, "Reduce Motion: samo przenikanie")
    #expect(GlaukaExtensionMotion.opacity(progress: 0) == 0 && GlaukaExtensionMotion.opacity(progress: 2) == 1)
    #expect(GlaukaExtensionMotion.seconds == 0.18)
  }
}
